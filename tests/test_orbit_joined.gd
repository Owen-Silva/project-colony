extends RefCounted
## The lanes of the orbit step together: what the screen sends does what it says, with every real part in its place (the pad,
## the ships, the fights, the soldiers on the ground, the launchers). No stand-ins here.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Tech = preload("res://sim/tech.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const Combat = preload("res://sim/army/combat.gd")
const Lockstep = preload("res://net/lockstep.gd")
const PadPanel = preload("res://ui/pad_panel.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const Craft = preload("res://tests/test_orbit_craft.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const Fights = preload("res://tests/test_orbit_drops.gd")
const TF = preload("res://tests/test_town_fight.gd")
const Player = preload("res://sim/player.gd")
const Landing = preload("res://sim/space/landing.gd")

const FIGHTER := Ships.Kind.FIGHTER
const TRANSPORT := Ships.Kind.TRANSPORT
const PLATFORM := Ships.Kind.PLATFORM
const ATTACK := Orbit.Task.ATTACK

## Away._war in a world where players may fight: the game these tests start from is Peaceful, and the other planet knows it.
## One difficulty for every planet, as in the game.
static func _war(stay := true) -> Array:
	var g := Away._war(stay)
	for s in g[0].bodies.values():
		s.difficulty = Defs.Difficulty.CHILL
		s._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(s)                               # leaving Peaceful gives the notice once more
	return g

## Ground where soldiers may come down, well away from every building.
static func _open_ground(s, pid: int) -> Vector2i:
	var h: Vector2i = s.player(pid).colony.home
	for dx in [60, 75, 90, 105, -60, -75, -90]:
		var at := NC._land(s, h, dx)
		if Drops.error(s, pid, at.x, at.y) == "":
			return at
	return Vector2i(-1, -1)

## A real piece of the wall tool, its gun loaded.
static func _piece(t, s, pid: int, kind: int, at: Vector2i) -> Vector2i:
	at.x = posmod(at.x, Defs.WORLD_W)
	var no: String = s.player(pid).colony.walls.place(at.x, at.y, kind, AD.player_faction(pid), pid)
	s._walls_view()
	if no == "" and Walls.is_gun(kind):
		no = s.defences.add_turret(at.x, at.y, pid, s.tick)
	t.check(no == "", "%s stands: '%s'" % [Walls.kind_name(kind), no])
	return at

# --- The pad ---------------------------------------------------------------------------------------------------------

## Each of the three buttons builds its own kind: from the press through the game's own order queue to the pad's row.
func scene_test_joined_each_button_builds_its_kind(t) -> void:
	for k in 3:
		var s = Rig._town(0, true)
		var b := Rig._pad(s)
		var p = PadPanel.new()
		t.root.add_child(p)
		p.command.connect(func(cmd: Dictionary): s.enqueue(cmd))
		p.show_building(s, int(b.id))
		(p.kind_row.get_child(k) as Button).pressed.emit()
		p.build_btn.pressed.emit()
		s.step()
		t.check(b.has("rk") and Pad.kind_of(b) == k, "%s: on the pad: %s" % [PadPanel.KINDS[k][1], b.get("rk")])
		p.show_building(s, int(b.id))
		t.check(p.info.text.begins_with(Pad.NAMES[k]), "%s: and the panel says so: %s" % [PadPanel.KINDS[k][1], p.info.text])
		p.queue_free()

const Orders = preload("res://tests/test_space_orders_ui.gd")

## The pad's own Go up button, pressed in the real game: a ship of each kind leaves the pad for orbit over the planet it is on.
func scene_test_joined_go_up_button(t) -> void:
	for k in 3:
		Orders.new()._with_town(t, "orbit_up%d/" % k, _go_up.bind(k))

func _go_up(t, m, s, pad: int, k: int) -> void:
	var row = m.hud_colony.pad_row
	var b: Dictionary = s.colony.building(pad)
	b.rk["k"] = k
	var n: String = Pad.NAMES[k]
	for i in (Orbit.MOST_PLATFORMS if k == PLATFORM else Orbit.MOST_SHIPS):
		Away.Frame._up(m.uni, 0, m.uni.HOME, k)
	row.show_building(s, pad)
	t.check(row.flight.visible and row.up_btn.visible and row.load_btn.visible == (k != PLATFORM) and row.launch_btn.visible == (k != PLATFORM), "%s: Go up is there, and for a platform nothing else" % n)
	t.check(row.up_btn.disabled and row.up_btn.tooltip_text == (Orbit.E_ONE if k == PLATFORM else Orbit.E_FULL), "%s: no room up there: '%s'" % [n, row.up_btn.tooltip_text])
	m.uni.fleet.rows.clear()
	row.show_building(s, pad)
	t.check(not row.up_btn.disabled and row.up_btn.tooltip_text.contains(m.uni.body_name(0)), "%s: now it can: '%s'" % [n, row.up_btn.tooltip_text])
	row.up_btn.pressed.emit()
	m.uni.step()
	var rows: Array = m.uni.fleet.rows
	t.check(rows.size() == 1 and int(rows[0].kind) == k and int(rows[0].ph) == Ships.Ph.WAY and int(rows[0].to) == m.uni.HOME and rows[0].has("stay"), "%s: on its way up: %s" % [n, rows])
	t.check(not b.has("rk"), "%s: and off the pad" % n)

## "Send up" in the view of the orbit, over the planet away: the order names that planet, and the rules there take it.
func scene_test_joined_send_up_away_from_home(t) -> void:
	Orders.new()._with_town(t, "orbit_send/", _send_up)

func _send_up(t, m, _s, _pad: int) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	m._attach(u)
	m._process(0.016)
	t.check(m.uni == u and m.me == 0 and int(u.fleet.ship(1).ph) == Ships.Ph.LOADING, "setup: my ship stands on the planet away")
	m.space_ui.open_orbit(to)
	var up := m.space_ui.orbit.root.find_child("OrbitUp1", true, false) as Button
	t.check(up != null and up.is_visible_in_tree() and not up.disabled, "Send up can be pressed: '%s'" % (String(m.space_ui.orbit._tips.get("OrbitUp1", "")) if up != null else "no button"))
	if up == null:
		return
	up.pressed.emit()
	# My hero stands there and no other ship can fetch him: since space-small-2 it asks first, as Launch does.
	t.check(u.where(0) == to and m.mp_confirm.is_open() and int(u.fleet.ship(1).ph) == Ships.Ph.LOADING, "it asks before it leaves him there")
	m.mp_confirm.yes_btn.pressed.emit()
	u.step()
	var r: Dictionary = u.fleet.ship(1)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == to and int(r.from) == to and r.has("stay"), "on its way up there: %s" % [r])

## The words on a pad say what stands on it.
func test_joined_pad_words_by_kind(t) -> void:
	for k in 3:
		var s = Rig._town(0, true)
		var b := Rig._pad(s)
		var n := ["rocket", "space fighter", "platform"][k] as String
		t.check(Pad.command(s.colony, int(b.id), true, k) == "", "%s: ordered" % n)
		t.check(Pad.command(s.colony, int(b.id), true, k) == "There is already a %s on this pad." % n, "%s: one at a time: '%s'" % [n, Pad.command(s.colony, int(b.id), true, k)])
		t.check(Pad.ready(s, b) == "The %s is not built yet." % n, "%s: '%s'" % [n, Pad.ready(s, b)])
		b.rk = {"s": Pad.STEPS.size(), "n": 0, "k": k}
		t.check(Pad.command(s.colony, int(b.id), false) == "The %s is already built." % n, "%s: '%s'" % [n, Pad.command(s.colony, int(b.id), false)])

# --- Up from the ground ------------------------------------------------------------------------------------------------

## By the game's own order: with the pad named (nothing is loaded yet) or with the ship that loads there.
func test_joined_up_from_the_ground(t) -> void:
	for kind in 3:
		for by_ship in ([false, true] if kind == TRANSPORT else [false]):
			var g := Craft._game(kind)
			var u = g[0]
			var n := "kind %d, %s" % [kind, "by its ship" if by_ship else "by its pad"]
			if by_ship:
				F._do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 10]]}))
			var cmd := Commands.orbit_go(0, int(u.fleet.rows[0].id), 0) if by_ship else Commands.orbit_up(0, g[1], 0)
			t.check(u.orbit_why(0, cmd) == "" and u.orbit_why(1, cmd) != "", "%s: his to send up, nobody else's: '%s'" % [n, u.orbit_why(0, cmd)])
			F._do(u, cmd.duplicate())
			t.check(u.fleet.rows.size() == 1 and int(u.fleet.rows[0].ph) == Ships.Ph.WAY and int(u.fleet.rows[0].kind) == kind, "%s: on its way: %s" % [n, u.fleet.rows])
			if u.fleet.rows.is_empty():
				continue
			R._steps(u, Orbit.UP + 1)
			t.check(int(u.fleet.rows[0].ph) == Ships.Ph.ORBIT and int(u.fleet.rows[0].to) == u.HOME, "%s: up there: %s" % [n, u.fleet.rows[0]])

## Eight ships of his over a planet, however they come and go: from another planet and from the ground it is one count.
func test_joined_one_count_of_eight(t) -> void:
	for how in ["up there", "on its way up", "on its way down", "told to come", "told to leave"]:
		var g := Away._war(true)
		var u = g[0]
		var to: int = g[1]
		F._rocket(u)
		for i in 7:
			Away._ship(u, 0, u.HOME, i % 2)
		var go := Commands.orbit_go(0, int(Away._ship(u, 0, to, FIGHTER).id), u.HOME)
		var up := Commands.orbit_up(0, int(Rig._pad(u.home).id), u.HOME)
		t.check(u.orbit_why(0, go) == "" and u.orbit_why(0, up) == "", "seven there: room for one more")
		var r := Away._ship(u, 0, to if how == "told to come" else u.HOME, TRANSPORT)
		if how == "on its way up":
			r.ph = Ships.Ph.WAY
			r.t1 = u.tick + 9
		elif how == "on its way down":
			r.ph = Ships.Ph.WAY
			r.t1 = u.tick + 9
			r.erase("stay")
			r["down"] = 1
		elif how.begins_with("told"):
			r["exit"] = u.tick + 9
			r["go"] = u.HOME if how == "told to come" else to
		t.check(u.orbit_why(0, go) == Orbit.E_FULL, "%s: no room from the other planet: '%s'" % [how, u.orbit_why(0, go)])
		t.check(u.orbit_why(0, up) == Orbit.E_FULL, "%s: nor from the pad: '%s'" % [how, u.orbit_why(0, up)])

# --- The ground against ships ------------------------------------------------------------------------------------------

## A sky launcher with a radar post shoots at the ship that attacks its owner, every 10 seconds, and never at one that only flies there.
func test_joined_launcher_shoots_at_the_attacker(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var at := NC._land(s, s.player(0).colony.home, 12)
	_piece(t, s, 0, Walls.RADAR, at)
	var gun := _piece(t, s, 0, Walls.SKY_LAUNCHER, at + Vector2i(1, 0))
	var full: int = s.defences.turret_ammo(gun.x, gun.y)
	var r := Away._ship(u, 1, to, FIGHTER)
	R._steps(u, Orbit.ROUND)
	t.check(full > 2 and s.defences.turret_ammo(gun.x, gun.y) == full and Orbit.health(r) == Ships.HP_MAX[FIGHTER], "he only flies there: not a shot")
	r.merge({"task": ATTACK, "foe": 0}, true)
	Away._attack(u, to, 1, 0)
	for n in [1, 2]:
		R._steps(u, Orbit.ROUND)
		t.check(Orbit.health(r) == Ships.HP_MAX[FIGHTER] - n * Orbit.SKY_DMG and s.defences.turret_ammo(gun.x, gun.y) == full - n,
			"shot %d: %d health left, %d rounds of %d" % [n, Orbit.health(r), s.defences.turret_ammo(gun.x, gun.y), full])
		R._steps(u, Defences.G_CD[Defences.GUN_SKY] - Orbit.ROUND)
		t.check(s.defences.turret_ammo(gun.x, gun.y) == full - n, "then it loads for 10 seconds")

## Dropped by the order a player gives: each anti-air gun of the player they attack takes 10 percent of everyone's full health
## on the way down and spends one round. Without guns they land unhurt, on the very tile.
func test_joined_guns_shoot_at_who_comes_down(t) -> void:
	for guns in [0, 2]:
		var g := _war()
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		var spot := _open_ground(s, 0)
		var at: Array = range(guns).map(func(i): return _piece(t, s, 0, Walls.AA_GUN, spot + Vector2i(4, i)))
		var rounds: Array = at.map(func(q): return s.defences.turret_ammo(q.x, q.y))
		var r := Away._laden(Away._ship(u, 1, to, TRANSPORT, ATTACK, 0))
		var was: Array = r.load.squads[0].men.map(func(m): return int(m.unit.hp))
		var full: int = int(AD.UNITS[int(r.load.squads[0].men[0].unit.kind)].hp) * AD.MILLI
		Away._attack(u, to, 1, 0)
		var drop := Commands.orbit_drop(0, int(r.id), spot.x, spot.y)
		t.check(u.orbit_why(1, drop) == "", "they may come down there: '%s'" % u.orbit_why(1, drop))
		F._do(u, drop, 1)
		R._steps(u, Orbit.FALL)
		t.check(s.drops.rows.size() == 1 and Manifest.soldiers_in(r.load) == 0, "%d guns: they are down: %s" % [guns, s.drops.rows.size()])
		if s.drops.rows.is_empty():
			continue
		var row: Dictionary = s.drops.rows[0]
		var men: Array = row.men.keys()
		men.sort()
		t.check([int(row.x), int(row.y), int(row.foe)] == [spot.x, spot.y, 0] and men.size() == was.size(), "where he said, all of them")
		t.check(men.map(func(m: int): return int(s.army.hp[m])) == was.map(func(h: int): return h - full * Drops.GUN_PCT * guns / 100),
			"%d guns: health %s of %s" % [guns, men.map(func(m: int): return int(s.army.hp[m])), was])
		t.check(at.map(func(q): return s.defences.turret_ammo(q.x, q.y)) == rounds.map(func(n: int): return n - 1), "one round each")

# --- Up again and home -------------------------------------------------------------------------------------------------

## A town that can't take them in: they are still where they were, every man and all they robbed, and none is in that town.
func test_joined_a_town_that_refuses_them(t) -> void:
	var g := _war()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var spot := _open_ground(s, 0)
	var no := Drops.land(s, 1, 0, [Away._squad(3)], spot)
	t.check(no == "" and s.drops.rows.size() == 1, "three are down: '%s'" % no)
	s.drops.rows[0]["goods"] = [[Defs.Res.BREAD, 50]]
	var c = u.home.player(1).colony
	var home: Vector2i = c.home
	var had: int = c.population()
	var was: Array = s.drops.canonical().duplicate(true)
	c.home = Vector2i(-1, home.y)                   # a town with no place to step out
	no = Drops.send_home(u.gal(), u.bodies, to, 0)
	t.check(no == Manifest.E_PICK, "it says why: '%s'" % no)
	t.check(s.drops.canonical() == was and Away._down(u, to, 1) == 3 and _men(s, 1).size() == 3 and c.population() == had, "all three stay, with what they robbed: %s" % [s.drops.rows.size()])
	t.check(s.relations.came_pair(0, 1), "and they are still there to fight")
	c.home = home
	no = Drops.send_home(u.gal(), u.bodies, to, 0)
	t.check(no == "" and s.drops.is_empty() and c.population() == had + 3 and not s.relations.came_pair(0, 1), "a town that can: home, all three: '%s'" % no)

# --- Shots from orbit --------------------------------------------------------------------------------------------------

## Sam attacks player 0's town from orbit, past the warning, and has nobody on the ground yet: [u, planet, its Sim, his fighter].
## Without `stay` player 0's hero is at home, so the planet may fall asleep.
static func _over(stay := true) -> Array:
	var g := _war(stay)
	var u = g[0]
	var to: int = g[1]
	var r := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	Away._attack(u, to, 1, 0)
	R._steps(u, Orbit.ROUND)
	return [u, to, u.bodies[to], r]

static func _men(s, pid: int) -> Array:
	var f := AD.player_faction(pid)
	return range(s.army.n).filter(func(i): return s.army.faction[i] == f and s.army.state[i] != AD.St.FREE)

static func _health(s, pid: int) -> int:
	return _men(s, pid).reduce(func(sum, i): return sum + int(s.army.hp[i]), 0)

## The soldier who saw for the shot dies while it falls: it hurts those it was meant for all the same, by a real order in a real
## war. The same when the game is saved and loaded in between.
func test_joined_a_shell_lands_without_him(t) -> void:
	var g := _over()
	var u = g[0]
	var to: int = g[1]
	var s = g[2]
	var spot := _open_ground(s, 0)
	TF._troops(s, 6, spot.x + 6, spot.y, 0)
	var no := Drops.land(s, 1, 0, [Away._squad(1)], spot)
	t.check(no == "" and _men(s, 0).size() == 6 and _men(s, 1).size() == 1, "six against one: '%s'" % no)
	var fire := Commands.orbit_fire(0, int(g[3].id), posmod(spot.x + 6, Defs.WORLD_W), spot.y)
	t.check(u.orbit_why(1, fire) == "", "he may fire: '%s'" % u.orbit_why(1, fire))
	F._do(u, fire, 1)
	t.check(u.orbit.marks.size() == 1, "a shot is on its way: %s" % [u.orbit.marks])
	s.army.kill(_men(s, 1)[0])
	t.check(_men(s, 1).is_empty() and s.drops.is_empty() and s.relations.came_on(1, 0), "his only man is dead, his ship still attacks: they are at war")
	var two := R._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved and loaded: the same game (%s)" % two[0])
	var was := _health(s, 0)
	R._steps(u, Orbit.MARK + 5)
	R._steps(two[1], Orbit.MARK + 5)
	t.check(u.orbit.marks.is_empty() and _health(s, 0) < was, "it hurt them: %d of %d left" % [_health(s, 0), was])
	t.check(F._hash(two[1]) == F._hash(u) and _health(two[1].bodies[to], 0) == _health(s, 0), "and in the loaded game just as much")

## Only one machine looked at the shot before the order came (its player had the button before him), and an order just before it
## changed how old a town is. The army notes everybody's age once a tick: a look that filled in the old one there must not
## change the answer on that machine.
func test_joined_a_look_changes_no_order(t) -> void:
	for goes in [true, false]:                      # the enemy grows up in time, or Sam does
		var g := _over()
		var u = g[0]
		var s = g[2]
		var from: Vector2i = Player.land_point(s.seed, 1, s.world.gen)
		Manifest._found(s, s.players[1], Landing.find(s.world, from.x, from.y).spot)
		var spot := _open_ground(s, 0)
		TF._troops(s, 1, spot.x, spot.y, 1)
		var town = s.player(0 if goes else 1).colony
		for pid in 2:                               # both start in the first era: a town in the war tests has more
			for id: String in Tech.ERA_1_NODES + Tech.ERA_2_NODES:
				s.player(pid).colony.tech.done.erase(id)
		if goes:
			s.player(1).colony.tech.done["motor_vehicles"] = 0
		var v = F._copy(u)
		var fire := Commands.orbit_fire(0, int(g[3].id), spot.x, spot.y)
		var saw: String = u.orbit_why(1, fire)
		t.check(saw == (Orbit.E_ERA if goes else "") and F._hash(v) == F._hash(u), "the one looks: '%s'" % saw)
		var said := []
		for w in [u, v]:
			w.bodies[g[1]].player(0 if goes else 1).colony.tech.done["motor_vehicles"] = 0
			said.append(w.orbit_why(1, fire))
			var c := fire.duplicate()
			c["by"] = 1
			Orbit.order(w, c)
		t.check(said == (["", ""] if goes else [Orbit.E_ERA, Orbit.E_ERA]), "%s: both say the same: %s" % [town.tech.era(), said])
		t.check(u.orbit.marks.size() == int(goes) and u.orbit.marks == v.orbit.marks and F._hash(u) == F._hash(v),
			"and do the same: %s, %s" % [u.orbit.marks, v.orbit.marks])

## The war on the ground has two reasons, the attack and the men, and ends with the later one.
func test_joined_the_war_ends_with_the_later(t) -> void:
	for first in ["the men", "the attack"]:
		var g := _over()
		var u = g[0]
		var s = g[2]
		var rel = s.relations
		t.check(rel.came_on(1, 0) and not rel.came_on(0, 1) and rel.at_odds(1, 0, s.tick), "%s: an attack that runs is a war" % first)
		var no := Drops.land(s, 1, 0, [Away._squad(1)], _open_ground(s, 0))
		t.check(no == "" and _men(s, 1).size() == 1, "%s: one is down: '%s'" % [first, no])
		if first == "the men":
			s.army.kill(_men(s, 1)[0])
			t.check(rel.came_on(1, 0), "he is dead, the ship still attacks")
			Orbit._close(u, u.orbit.rows[0])
		else:
			Orbit._close(u, u.orbit.rows[0])
			t.check(int(u.orbit.rows[0].rest) > 0 and rel.came_on(1, 0), "the attack is over, he is still there")
			R._steps(u, 2 * Orbit.ROUND)
			t.check(rel.came_on(1, 0), "and a while later too")
			s.army.kill(_men(s, 1)[0])
		t.check(not rel.came_on(1, 0) and not rel.at_odds(1, 0, s.tick), "%s first: both are gone, no war" % first)
		var two := R._reload(u)
		R._steps(u, Orbit.ROUND)
		R._steps(two[1], Orbit.ROUND)
		t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "%s first: a loaded game plays on alike (%s)" % [first, two[0]])

## A warning is no war yet, and neither is an attack on somebody who has no town there.
func test_joined_a_warning_is_no_war(t) -> void:
	var g := _war()
	var u = g[0]
	var rel = u.bodies[g[1]].relations
	while u.tick % Orbit.ROUND != 0:
		u.step()
	Away._ship(u, 1, g[1], FIGHTER, ATTACK, 0)
	u.orbit.rows.append(Away.Frame._row(g[1], 1, 0, u.tick + 2 * Orbit.ROUND, u.tick + 2 * Orbit.ROUND + Orbit.ATTACK_MAX))
	R._steps(u, Orbit.ROUND)
	t.check(int(u.orbit.rows[0].warn) > 0 and rel.came == 0, "warned: no war on the ground")
	R._steps(u, Orbit.ROUND)
	t.check(int(u.orbit.rows[0].warn) == 0 and rel.came_on(1, 0), "it begins: now there is")
	Away._ship(u, 0, g[1], FIGHTER, ATTACK, 1)
	Away._attack(u, g[1], 0, 1)
	R._steps(u, Orbit.ROUND)
	t.check(not rel.came_on(0, 1), "he has a town there: he fights by the ordinary rules, not as one who came down")

## The planet sleeps when the attack over it ends: once it is awake again, no war is left on the ground.
func test_joined_over_while_it_sleeps(t) -> void:
	var g := _over(false)
	var u = g[0]
	var to: int = g[1]
	t.check(g[2].relations.came_on(1, 0), "at war")
	Away._leave(u, 1)
	R.Rest.put_to_sleep(u, to)
	u.orbit.rows[0].off = u.tick - Orbit.BACK_WITHIN - 1
	R._steps(u, Orbit.ROUND)
	t.check(u.asleep(to) and int(u.orbit.rows[0].rest) > 0, "he is gone for good, the attack is over: %s" % [u.orbit.rows])
	t.check(R.Rest.wake(u, to) == "", "it wakes")
	t.check(u.bodies[to].relations.came == 0, "no war is left")

## The order as the screen on planet `to` sends it: a peace between player 0 and Sam holds on every planet.
static func _agree(u, to: int) -> void:
	F._do(u, Commands.pact(0, 1, "offer", "peace"), 0, to)
	F._do(u, Commands.pact(0, 0, "accept", "peace"), 1, to)

## Peace made on the planet they fight over ends it there, awake or asleep, saved or not.
func test_joined_a_peace_made_there_counts(t) -> void:
	for asleep in [false, true]:
		for peace in [false, true]:
			var what := "%s, planet %s" % ["peace" if peace else "no peace", "asleep" if asleep else "awake"]
			var g := _over(not asleep)
			var u = g[0]
			var to: int = g[1]
			var s = g[2]
			if peace:
				_agree(u, to)
				t.check(s.relations.pact_of(0, 1) == 1 and u.home.relations.pact_of(0, 1) == 1, "%s: they agree, there and at home" % what)
			if asleep:
				R.Rest.put_to_sleep(u, to)
				u.orbit.rows[0].end = 0                 # a blockade: it lets the planet sleep
				g[3].task = Orbit.Task.BLOCK
			t.check(u.asleep(to) == asleep, what)
			for v in [F._copy(u), u]:
				t.check(v.space_hash() == u.space_hash() and Orbit.may_hurt(v, to, 1, 0) == not peace and Orbit.may_hurt(v, to, 0, 1) == not peace, "%s: may they hurt each other?" % what)
			R._steps(u, Orbit.ROUND)
			t.check(u.asleep(to) == asleep and u.orbit.rows.any(func(r): return int(r.rest) == 0) == not peace, "%s: it goes on only without: %s" % [what, u.orbit.rows])
			u.orbit.rows.clear()
			var no: String = u.orbit_why(1, Commands.orbit_task(0, [int(g[3].id)], Orbit.Task.BLOCK, 0))
			t.check(no == (Orbit.E_PEACE if peace else ""), "%s: a new order: '%s'" % [what, no])
	var g := _over(false)
	R.Rest.put_to_sleep(g[0], g[1])
	for bad in [["x"], [8], [0 * 8 + 6], [-1], "x", [1.5]]:
		t.check(Away.Frame._broken(g[0], func(sp): sp.naps[0][1]["pact"] = bad) != "", "a save with the pacts %s is refused" % [bad])

## Sam has no town anywhere any more, only two men who came down: he may still agree with who he fights, on both planets the
## same table answers, and it stands while the planet sleeps. When his last man is gone, so is the peace.
func test_joined_a_peace_without_a_town(t) -> void:
	for asleep in [false, true]:
		var what := "planet %s" % ("asleep" if asleep else "awake")
		var g := _over(not asleep)
		var u = g[0]
		var to: int = g[1]
		var s = g[2]
		var no := Drops.land(s, 1, 0, [Away._squad(2)], _open_ground(s, 0))
		var old = u.home.players[1].colony
		if old != null:
			u.home._town_gone(u.home.players[1], old)
		R._steps(u, 1)
		var rel = u.home.relations
		t.check(no == "" and _men(s, 1).size() == 2 and u.population(1, u.HOME) < 0 and u.population(1, to) < 0 and not rel.has_town(1), "%s: setup: two men, no town: '%s'" % [what, no])
		t.check(rel.may_deal(0, 1) and s.relations.may_deal(1, 0) and rel.pact_of(0, 1) == 0, "%s: they may agree" % what)
		_agree(u, to)
		t.check(s.relations.pact_of(0, 1) == 1 and rel.pact_of(0, 1) == 1 and not Orbit.may_hurt(u, to, 1, 0), "%s: they do, there and at home" % what)
		R._steps(u, 2)
		t.check(rel.pact_of(0, 1) == 1, "%s: it stands: %d" % [what, rel.pact_of(0, 1)])
		if asleep:
			R.Rest.put_to_sleep(u, to)
			R._steps(u, 1)
			t.check(rel.pact_of(0, 1) == 1 and rel.may_deal(0, 1), "asleep it stands too: %s" % [u.naps[to].war if u.naps.has(to) else "awake"])
			if u.asleep(to):
				t.check(R.Rest.wake(u, to) == "", "it wakes")
			s = u.bodies[to]
		var two := R._reload(u)
		t.check(two[0] == "" and F._hash(two[1]) == F._hash(u) and two[1].home.relations.pact_of(0, 1) == 1, "%s: the same after a load (%s)" % [what, two[0]])
		for v in [u, two[1]]:
			for i in _men(v.bodies[to], 1):
				v.bodies[to].army.kill(i)
			t.check(_men(v.bodies[to], 1).is_empty(), "%s: nobody left" % what)
			R._steps(v, Orbit.ROUND)             # his ship's attack, which the peace ended, closes with its next round
			t.check(not v.home.relations.men_between(0, 1) and v.home.relations.pact_of(0, 1) == 0, "%s: nobody left, no treaty: %d" % [what, v.home.relations.pact_of(0, 1)])
		t.check(F._hash(two[1]) == F._hash(u), "%s: on both alike" % what)

# --- Cargo routes and the orbit ----------------------------------------------------------------------------------------

const Routes = preload("res://sim/space/routes.gd")
const Trips = preload("res://tests/test_space_routes.gd")
const LOGS := [[Defs.Res.LOGS, 40, 0]]

## A cargo route is for ships that carry goods from pad to pad: a fighter and a platform get none.
func test_joined_a_route_is_for_ships_that_carry(t) -> void:
	for kind in [TRANSPORT, FIGHTER, PLATFORM]:
		var g := Trips._two()
		var u = g[0]
		var why: String = {TRANSPORT: "", FIGHTER: Flights.E_FIGHTER, PLATFORM: Flights.E_PLATFORM}[kind]
		if kind != TRANSPORT:
			u.home.player(0).colony.building(g[1]).rk["k"] = kind
		F._do(u, Commands.space_route(0, 0, g[1], Trips._rt(g[1], LOGS)))
		t.check(u.fleet.rows.size() == (1 if why == "" else 0) and (why == "" or Trips._said(u, why) == 1), "kind %d: '%s': %s" % [kind, why, u.home.events.slice(-2)])

## Up in orbit no route goes on: a ship on its route does not go up, and one that is up there or on its way gets none. On its
## way down it may have one, and then it is no ship of the orbit any more.
func test_joined_a_route_and_the_orbit(t) -> void:
	var g := Trips._two()
	var u = g[0]
	F._do(u, Commands.space_route(0, 0, g[1], Trips._rt(g[1], LOGS)))
	t.check(u.fleet.rows.size() == 1, "setup: it has a route")
	if u.fleet.rows.is_empty():
		return
	var id: int = u.fleet.rows[0].id
	var go := Commands.orbit_go(0, id, 0)
	var on := Commands.space_route(0, id, 0, Trips._rt(g[1], LOGS))
	t.check(u.orbit_why(0, go) == Routes.E_BUSY, "on its route: '%s'" % u.orbit_why(0, go))
	F._do(u, Commands.space_route(0, id, 0, Trips._rt(g[1], LOGS, [], 0, 0)))
	t.check(u.orbit_why(0, go) == "", "the route off: '%s'" % u.orbit_why(0, go))
	F._do(u, go)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and r.has("stay"), "on its way up: %s" % [r])
	F._do(u, on.duplicate(true))
	t.check(not Routes.on(r) and Trips._said(u, Flights.E_RISING) == 1, "no route on the way up: %s" % [u.home.events.slice(-2)])
	R._steps(u, Orbit.UP + 1)
	r = u.fleet.ship(id)
	F._do(u, on.duplicate(true))
	t.check(int(r.ph) == Ships.Ph.ORBIT and not Routes.on(r) and Trips._said(u, Routes.E_ORBIT) == 1, "nor up there: %s, %s" % [r, u.home.events.slice(-2)])
	var at := Manifest.near_town(u.home, 0, Routes.BARE)
	F._do(u, Commands.space_land(0, id, at.x, at.y))
	r = u.fleet.ship(id)
	t.check(int(r.get("ph", -1)) == Ships.Ph.WAY and r.has("down"), "on its way down: %s, %s" % [r, u.home.events.slice(-2)])
	F._do(u, on.duplicate(true))
	t.check(Routes.on(r) and not r.has("down"), "now it may: %s, %s" % [r, u.home.events.slice(-2)])

## Sam's fighter closes the planet: a ship on its route waits above it, says why, and lands when the way is free.
func test_joined_a_blockade_stops_a_route(t) -> void:
	var g := _war(false)
	var u = g[0]
	var to: int = g[1]
	var pad := F._rocket(u)
	Trips._stock(u, 0)[Defs.Res.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, pad, Trips._rt(pad, LOGS)))
	t.check(u.fleet.rows.size() == 1, "setup: it has a route: %s" % [u.home.events.slice(-2)])
	if u.fleet.rows.is_empty():
		return
	var id: int = u.fleet.rows[0].id
	Trips._look(u, id)
	Away._ship(u, 1, to, FIGHTER, Orbit.Task.BLOCK, 0)
	u.orbit.rows.append(Away.Frame._row(to, 1, 0))
	Trips._land(u, id)
	Trips._look(u, id, 3)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == to and r.load.goods == [[Defs.Res.LOGS, 40]], "it waits up there: %s" % [r])
	t.check(Trips._line(u, id) == "Waiting: a blockade keeps it from landing", Trips._line(u, id))
	u.orbit.rows.clear()
	Trips._look(u, id, 3)
	r = u.fleet.ship(id)
	t.check(r.load.is_empty() and Trips._line(u, id) != "Waiting: a blockade keeps it from landing", "the way is free, it lands: %s, %s" % [Trips._line(u, id), r])

# --- The network -------------------------------------------------------------------------------------------------------

## Two machines that no longer play the same game must notice it: whatever a fight in orbit brings to a planet is in one of the
## parts the turns compare, and that part has a name for the players.
func test_joined_the_network_sees_all_of_it(t) -> void:
	var g := _over()
	var s = g[2]
	t.check([Lockstep.slice_hash(s, "w:defences"), Lockstep.slice_hash(s, "w:drops")] == [0, 0], "no gun and nobody down: nothing to compare")
	var at := NC._land(s, s.player(0).colony.home, 12)
	_piece(t, s, 0, Walls.RADAR, at)
	_piece(t, s, 0, Walls.SKY_LAUNCHER, at + Vector2i(1, 0))
	var spot := _open_ground(s, 0)
	var no := Drops.land(s, 1, 0, [Away._squad(1)], spot)
	s.army.shell_from_above(AD.player_faction(1), spot.x * AD.SUB, spot.y * AD.SUB, s.tick + 50, 1000, 0)
	t.check(no == "" and s.drops.rows.size() == 1 and s.army.shells_n == 1 and s.defences.t_key.size() == 1 and s.relations.came_on(1, 0),
		"a launcher, one man down, a shell in the air: '%s'" % no)
	if s.drops.rows.is_empty() or s.defences.t_key.is_empty() or s.army.shells_n == 0:
		return
	s.drops.rows[0]["goods"] = [[Defs.Res.BREAD, 50]]
	var parts := [
		["w:defences", "when the launcher shoots next", func(d: int): s.defences.t_ready[0] += d],
		["w:defences", "its rounds", func(d: int): s.defences.t_ammo[0] += d],
		["w:drops", "where they came down", func(d: int): s.drops.rows[0].x += d],
		["w:drops", "what they robbed", func(d: int): s.drops.rows[0].goods[0][1] += d],
		["w:relations", "who came for whom", func(d: int): s.relations.came += d],
		["w:army", "whom the shell is meant for", func(d: int): s.army.shells[Combat.SH_U] -= d],
	]
	var all: int = s.state_hash()
	var was := NC._slices(s)
	for p in parts:
		p[2].call(1)
		t.check(s.state_hash() != all and NC._diff(was, NC._slices(s)) == [p[0]], "%s: %s, not %s" % [p[1], NC._diff(was, NC._slices(s)), p[0]])
		p[2].call(-1)
		t.check(s.state_hash() == all and NC._diff(was, NC._slices(s)).is_empty(), "%s: put back" % p[1])
		t.check(Lockstep.new().part_name(p[0]).begins_with("the world ("), "%s has a name: %s" % [p[0], Lockstep.new().part_name(p[0])])

# --- A blockade ------------------------------------------------------------------------------------------------------

## The view of the orbit, the flight and the ship on its way down ask one question: do his ships stand in my way?
func test_joined_a_blockade_is_seen_from_above(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	Away._ship(u, 0, to, TRANSPORT)
	Away._ship(u, 1, to, FIGHTER, Orbit.Task.BLOCK, 0)
	t.check(u.orbit_view(0, to).why == "", "no row: nobody stands in the way")
	u.orbit.rows.append(Away.Frame._row(to, 1, 0))
	t.check(u.orbit_view(0, to).why == Orbit.E_BLOCKED, "my ship up there can't land: '%s'" % u.orbit_view(0, to).why)
	t.check(u.orbit_view(1, to).why == "", "his own can")
	u.orbit.rows[0].warn = 100
	t.check(u.orbit_view(0, to).why == "", "not in the warning")
	u.orbit.rows[0].warn = 0
	Away._leave(u, 1)
	t.check(u.orbit_view(0, to).why == "", "nor while he is out of the game")

# --- The words -------------------------------------------------------------------------------------------------------

## Every order has its real answer now: nothing in the orbit step says any more that it can't be done yet.
func test_joined_no_order_is_for_later(t) -> void:
	for p in ["res://sim/space/orbit.gd", "res://sim/space/flights.gd", "res://sim/space/drops.gd", "res://sim/space/manifest.gd", "res://ui/orbit_view.gd"]:
		var all: Dictionary = (load(p) as Script).get_script_constant_map()
		for n: String in all:
			t.check(not (all[n] is String and String(all[n]).contains("do that yet")), "%s: %s '%s'" % [p, n, all[n]])

# --- He commands the men he dropped --------------------------------------------------------------------------------------------------

const ArmyScreen = preload("res://ui/army_screen.gd")
const SquadChips = preload("res://ui/squad_chips.gd")
const Overlay = preload("res://ui/map_overlays.gd")
const Maps = preload("res://tests/test_map_overlays.gd")
const Core = preload("res://tests/test_mp_core.gd")

## Player 1 has no town here, but six men who came down against player 0's: [sim, his squad, where they stand].
static func _dropped() -> Array:
	var g := Fights._guest()
	var s = g[0]
	Fights._open(s, [0])
	var spot := NC._land(s, g[1], 60)
	Drops.land(s, 1, 0, [Fights._made(6)], spot)
	TF._steps(s, 3)
	return [s, int(s.army.squad[Fights._row_men(s, 0)[0]]), spot]

## What a control sent goes into the world as player 1's, the way the net takes it.
static func _sent(s, c: Dictionary) -> void:
	Core._apply_now(s, [Core._by(c, 1)])

## The Army screen of a player with soldiers here and no town: his squads, their supply and whom he fights; what needs a town is
## not on it. Every button that is there does its work.
func scene_test_joined_army_screen_without_a_town(t) -> void:
	var w := _dropped()
	var s = w[0]
	var sq: int = w[1]
	t.check(s.player(1).colony == null and s.drops.rows.size() == 1, "setup: no town, soldiers down")
	var scr = ArmyScreen.new()
	scr.me = 1
	t.root.add_child(scr)
	scr.command.connect(func(c): _sent(s, c))
	var chosen := []
	scr.select_squads.connect(func(ids): chosen.append(ids))
	scr.open(s)
	var line = scr.root.find_child("NoColonyLine", true, false)
	t.check(line == null or not line.visible, "the screen says he has no colony and hides his soldiers")
	t.check(scr.tab == ArmyScreen.T_SQUADS, "it opens on tab %d" % scr.tab)
	var tabs: Array = range(scr.tab_buttons.size()).filter(func(i): return scr.tab_buttons[i].visible)
	t.check(tabs == [ArmyScreen.T_SQUADS, ArmyScreen.T_SUPPLY, ArmyScreen.T_RELATIONS], "tabs %s" % [tabs])
	for k in [AD.FORMS.size() - 1, 0]:
		var b = scr.root.find_child("Form_%d_%d" % [sq, k], true, false)
		t.check(b != null, "no button for formation %d" % k)
		if b != null:
			b.pressed.emit()
			t.check(int(s.army.squads.form[sq]) == k, "formation %d pressed, he stands in %d" % [k, int(s.army.squads.form[sq])])
	for k in ArmyScreen.STANCE_NAMES.size():
		var b = scr.root.find_child("Stance_%d_%d" % [sq, k], true, false)
		t.check(b != null, "no button for stance %d" % k)
		if b != null:
			b.pressed.emit()
			t.check(int(s.army.squads.stance[sq]) == k, "stance %d pressed, he keeps to %d" % [k, int(s.army.squads.stance[sq])])
	var was: int = scr.builds
	s.army.squads.form[sq] = 1
	scr._process(1.0)
	t.check(scr.builds > was, "his squad changed under the open page, and the page did not")
	for no: String in ["Discharge_%d" % sq, "Loadout_%d" % sq, "PickRow"]:
		t.check(scr.root.find_child(no, true, false) == null, "%s is there, and needs a town" % no)
	for u: int in Fights._row_men(s, 0):
		t.check(scr.root.find_child("Soldier_%d" % u, true, false) != null, "soldier %d is not listed" % u)
	(scr.tab_buttons[ArmyScreen.T_SUPPLY] as Button).pressed.emit()
	var food = scr.root.find_child("Supply_%d" % sq, true, false)
	t.check(food != null and String(food.text).contains("in the field"), "supply says %s" % ["nothing" if food == null else food.text])
	(scr.tab_buttons[ArmyScreen.T_RELATIONS] as Button).pressed.emit()
	var foe = scr.root.find_child("Rel_0", true, false)
	t.check(foe != null and String(foe.text).contains("HOSTILE"), "relations say %s" % ["nothing" if foe == null else foe.text])
	(scr.tab_buttons[ArmyScreen.T_SQUADS] as Button).pressed.emit()
	for name: String in ["Select_%d" % sq, "SelectAll"]:
		scr.open(s)
		var b = scr.root.find_child(name, true, false)
		t.check(b != null, "no %s" % name)
		if b != null:
			b.pressed.emit()
			t.check(chosen.size() == 1 and chosen[0] == [sq] and not scr.is_open(), "%s: %s" % [name, chosen])
		chosen.clear()
	# They are gone: nothing of his is here any more, and the screen says so.
	scr.open(s)
	TF._gone(s, [sq])
	s.step()
	scr._process(1.0)
	line = scr.root.find_child("NoColonyLine", true, false)
	t.check(line != null and line.visible, "no soldiers and no town, and the screen is not covered")
	scr.queue_free()

## The town's side of it: the player whose soldiers are at his door is a foe on the list, not somebody who is gone.
func scene_test_joined_the_army_screen_names_the_foe(t) -> void:
	var s = _dropped()[0]
	var scr = ArmyScreen.new()
	t.root.add_child(scr)
	scr.open(s)
	scr.show_tab(ArmyScreen.T_RELATIONS)
	var row = scr.root.find_child("Rel_1", true, false)
	t.check(row != null and String(row.text).contains("HOSTILE") and not String(row.text).contains("gone"),
		"his row says %s" % ["nothing" if row == null else row.text])
	t.check(row != null and String(row.text).contains("no town here"), "his row does not say that he has no town here")
	scr.queue_free()

## The map, by mouse: click his man, send the squad, attack a soldier of the town; and the world does it.
func scene_test_joined_orders_on_the_map_without_a_town(t) -> void:
	var w := _dropped()
	var s = w[0]
	var sq: int = w[1]
	var chips = SquadChips.new()
	t.root.add_child(chips)
	chips.setup(s, 1)
	var m := Maps.StubMain.new()
	m.map_view = Maps.StubMap.new()
	t.root.add_child(m)
	var ov = Overlay.new()
	t.root.add_child(ov)
	ov.setup(m, chips, s, 1)
	ov.command.connect(func(c): _sent(s, c))
	var u: int = s.army.squads.leader[sq]
	m.map_view.origin = Vector2(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB))
	var sp: Vector2 = ov.to_screen(s.army.x[u] / float(Defs.SUB), s.army.y[u] / float(Defs.SUB))
	t.check(ov.map_input(Maps._btn(MOUSE_BUTTON_LEFT, true, sp)) and chips.selected == PackedInt32Array([sq]), "a click on his man selects %s" % [chips.selected])
	var at: Vector2i = w[2]
	var goal := Vector2i(posmod(at.x + 5, Defs.WORLD_W), at.y)
	var dst: Vector2 = Maps._at(ov, goal.x, goal.y)
	ov.map_input(Maps._btn(MOUSE_BUTTON_RIGHT, true, dst))
	ov.map_input(Maps._btn(MOUSE_BUTTON_RIGHT, false, dst))
	t.check(int(s.army.squads.op[sq]) == AD.Op.MOVE, "sent there, his squad's order is %d" % int(s.army.squads.op[sq]))
	var e := Vector2i(posmod(at.x - 7, Defs.WORLD_W), at.y + 5)
	var foe: int = s.army.spawn("militia", AD.player_faction(0), e.x * Defs.SUB + Defs.SUB / 2, e.y * Defs.SUB + Defs.SUB / 2)
	var fp: Vector2 = Maps._at(ov, e.x, e.y)
	t.check(ov.unit_at(fp, false) == foe, "the town's soldier can't be clicked")
	ov.map_input(Maps._btn(MOUSE_BUTTON_RIGHT, true, fp))
	ov.map_input(Maps._btn(MOUSE_BUTTON_RIGHT, false, fp))
	t.check(int(s.army.squads.op[sq]) == AD.Op.ATTACK, "clicked a foe, his squad's order is %d" % int(s.army.squads.op[sq]))
	for n in [ov, chips, m]:
		n.queue_free()
