extends RefCounted
## The lanes of the orbit step together: what the screen sends does what it says, with every real part in its place (the pad,
## the ships, the fights, the soldiers on the ground, the launchers). No stand-ins here.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Defences = preload("res://sim/army/defences.gd")
const PadPanel = preload("res://ui/pad_panel.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const Craft = preload("res://tests/test_orbit_craft.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const Fights = preload("res://tests/test_orbit_drops.gd")

const FIGHTER := Ships.Kind.FIGHTER
const TRANSPORT := Ships.Kind.TRANSPORT
const PLATFORM := Ships.Kind.PLATFORM
const ATTACK := Orbit.Task.ATTACK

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
		var g := Away._war(true)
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
	var g := Away._war(true)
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
	t.check(s.drops.canonical() == was and Away._down(u, to, 1) == 3 and Fights._alive(s, 1) == 3 and c.population() == had, "all three stay, with what they robbed: %s" % [s.drops.rows.size()])
	t.check(s.relations.came_pair(0, 1), "and they are still there to fight")
	c.home = home
	no = Drops.send_home(u.gal(), u.bodies, to, 0)
	t.check(no == "" and s.drops.is_empty() and c.population() == had + 3 and not s.relations.came_pair(0, 1), "a town that can: home, all three: '%s'" % no)
