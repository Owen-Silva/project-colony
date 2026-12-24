extends RefCounted
## Lane orbit-3: soldiers who come down from orbit on a planet where their player may have no town.
## 1. a player with no town: his twelve men stand, march, fight, rout, hold a retreat order and die, with the world saved
##    and loaded on the way; he is knocked out, and on Hard he dies of it.
## 2. out of a town, down, up again and home: every man, his kit, his training and the food in the packs once.
## 3. who fights whom: the two of a pair and nobody else; at peace the tick either leaves; PvP off, a pact.
## 4. saved in the middle of the fight; nothing in the save while nobody is down.
## 5. what they rob waits for the ship; anti-air on the way down; left behind and sent home.
## 6. a player who is out of the game for 20,000 ticks loses nobody and nothing. What it costs.
## 7. they live on what they carry and what they rob, guard the place they came down on, and a new town is left alone.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Commands = preload("res://sim/commands.gd")
const Core = preload("res://tests/test_mp_core.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const TF = preload("res://tests/test_town_fight.gd")
const SS = preload("res://tests/test_space_ship.gd")
const Rel = preload("res://sim/army/relations.gd")
const Drops = preload("res://sim/space/drops.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Supply = preload("res://sim/army/supply.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Rest = preload("res://sim/space/rest.gd")
const OF = preload("res://tests/test_orbit_frame.gd")

const SEED := 424242

# --- Helpers -------------------------------------------------------------------------------------------------------

## Player 0 has a town, player 1 is here and has none: [sim, player 0's home].
static func _guest() -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var home: Vector2i = s.colony.home
	s.add_visitor("Sam", "Free Folk", 1, NC._land(s, home, 60))
	return [s, home]

## Saved and loaded: the same world. Says its hash, so that Linux and Windows can be laid side by side
## (tools/qa/cloud_orbit_drops_xplat.sh).
static func _trip(t, s, what: String) -> void:
	NC._round_trip(t, s, what)
	print("  HASH drops %s, tick %d: %d %d" % [what, int(s.tick), int(s.state_hash()), int(NC.Lockstep.state_hash(s))])

static func _men(s, sq: int) -> Array:
	return Array(s.army.squads.members[sq]) if s.army.squads.is_live(sq) else []

## Living men of a faction on the map.
static func _alive(s, fac: int) -> int:
	var n := 0
	for u in s.army.n:
		if s.army.faction[u] == fac and s.army.state[u] != AD.St.FREE:
			n += 1
	return n

static func _in_state(s, fac: int, st: int) -> int:
	var n := 0
	for u in s.army.n:
		if s.army.faction[u] == fac and s.army.state[u] == st:
			n += 1
	return n

static func _at(s, u: int) -> Vector2i:
	return Vector2i(s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB)

static func _order(s, pid: int, sq: int, op: String, at: Vector2i) -> void:
	Core._apply_now(s, [Core._by(CA.army_order(s.tick, [sq], op, at.x, at.y), pid)])

# --- 1. No town ----------------------------------------------------------------------------------------------------

func test_twelve_men_without_a_town(t) -> void:
	var w := _guest()
	var s = w[0]
	var home: Vector2i = w[1]
	var p = s.player(1)
	t.check(p != null and p.colony == null, "player 1 has no town")
	var fac: int = AD.player_faction(1)
	var spot := NC._land(s, home, 60)
	var sq: int = TF._troops(s, 12, spot.x, spot.y, 1)[0]
	TF._steps(s, 90)
	t.check(_men(s, sq).size() == 12, "%d of 12 stand after three seconds" % _men(s, sq).size())

	# He gives the order as any client does.
	var lead: int = s.army.squads.leader[sq]
	var from := _at(s, lead)
	var goal := NC._land(s, home, 40)
	_order(s, 1, sq, "move", goal)
	t.check(int(s.army.squads.op[sq]) == AD.Op.MOVE, "the march order was not taken: op %d" % int(s.army.squads.op[sq]))
	TF._steps(s, 900)
	var went := Defs.tile_dist(from, _at(s, s.army.squads.leader[sq]))
	print("  no town: marched %d tiles of %d, out of food %s" % [went, Defs.tile_dist(from, goal), s.army.supply.is_away(sq)])
	t.check(went >= 8, "marched %d tiles" % went)
	_trip(t, s, "on the march")

	# Someone else's order does nothing to them, and he can't order the town's men.
	var guards: int = TF._troops(s, 4, home.x + 6, home.y, 0)[0]
	var was_op := int(s.army.squads.op[guards])
	_order(s, 1, guards, "move", goal)
	t.check(int(s.army.squads.op[guards]) == was_op, "a guest ordered the town's men")

	# A fight.
	var at := _at(s, s.army.squads.leader[sq])
	var bandits := _bandits(s, 5, at + Vector2i(6, 0))
	_order(s, 1, sq, "engage", at + Vector2i(6, 0))
	var fought := 0
	for i in 1200:
		s.step()
		fought = maxi(fought, _in_state(s, fac, AD.St.FIGHT))
		if i == 60:
			_trip(t, s, "in the fight")
		if not s.army.squads.is_live(bandits):
			break
	print("  no town: %d fought at once, %d of 12 left, %d bandits left" % [fought, _men(s, sq).size(), _men(s, bandits).size()])
	t.check(fought > 0, "nobody fought")
	t.check(_men(s, bandits).size() < 5, "no bandit fell")
	t.check(not _men(s, sq).is_empty(), "five bandits killed all twelve")
	TF._gone(s, [bandits])

	# They lose heart and run; then the order to go back.
	var ran := 0
	_bandits(s, 12, _at(s, s.army.squads.leader[sq]) + Vector2i(5, 0))
	for u in _men(s, sq):
		s.army.morale[u] = 0
	for i in 300:
		s.step()
		ran = maxi(ran, _in_state(s, fac, AD.St.ROUT))
	print("  no town: %d ran" % ran)
	t.check(ran > 0, "nobody ran with no morale left")
	if s.army.squads.is_live(sq):
		_order(s, 1, sq, "retreat", spot)
	TF._steps(s, 300)
	_trip(t, s, "after the rout")

	# And they die, to the last man.
	var last := spot
	if s.army.squads.is_live(sq):
		last = _at(s, s.army.squads.leader[sq])
	for i in 3:
		_bandits(s, 12, last + Vector2i(4, i * 2))
	for i in 3000:
		s.step()
		if _alive(s, fac) == 0:
			break
	print("  no town: %d men left at the end" % _alive(s, fac))
	for u in s.army.n:                          # whoever got away dies here: the hook runs for each of them
		if s.army.faction[u] == fac and s.army.state[u] != AD.St.FREE:
			s.army.kill(u)
	t.check(_alive(s, fac) == 0 and not s.army.squads.is_live(sq), "the squad is still there")
	TF._steps(s, 120)
	t.check(p.colony == null, "a town came from nowhere")
	_trip(t, s, "after the last man")

## n bandits round `at`, all told to attack there. The squad.
static func _bandits(s, n: int, at: Vector2i) -> int:
	var sq: int = s.army.squads.create(AD.Faction.BANDIT)
	var left := n
	for r in 12:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(at.x + dx, Defs.WORLD_W)
				if left > 0 and maxi(absi(dx), absi(dy)) == r and s.world.passable(x, at.y + dy):
					s.army.spawn("bandit_thug", AD.Faction.BANDIT, x * AD.SUB + AD.SUB / 2, (at.y + dy) * AD.SUB + AD.SUB / 2, sq)
					left -= 1
	s.army.set_order(sq, AD.Op.ENGAGE, posmod(at.x, Defs.WORLD_W), at.y)
	return sq

## Two men's armies side by side: the first few fields that differ ("" = the same).
static func _apart(s, q) -> String:
	var out: Array = []
	for f in s.army.FIELDS:
		var x = s.army.get(f)
		var y = q.army.get(f)
		for u in mini(s.army.n, q.army.n):
			if (s.army.state[u] != AD.St.FREE or q.army.state[u] != AD.St.FREE) and x[u] != y[u] and out.size() < 12:
				out.append("%s[%d of %d] %d/%d" % [f, u, s.army.faction[u], x[u], y[u]])
	for f in s.army.squads.FIELDS:
		var x = s.army.squads.get(f)
		var y = q.army.squads.get(f)
		for i in mini(s.army.squads.n, q.army.squads.n):
			if (s.army.squads.alive[i] != 0 or q.army.squads.alive[i] != 0) and x[i] != y[i] and out.size() < 12:
				out.append("squad.%s[%d] %d/%d" % [f, i, x[i], y[i]])
	if out.is_empty() and s.army.canonical() != q.army.canonical():
		out.append("something beside the rows and the squads")
	return ", ".join(out)

## Loads a copy of s and steps both n ticks: the tick and the fields where they part first ("" = never).
static func _parts(s, n: int) -> String:
	var q = Sim.new()
	var err := String(SS.SaveSystem.from_json(SS.SaveSystem.to_json(s, 1), q))
	if err != "":
		return "load: " + err
	for i in n + 1:
		var d := _apart(s, q)
		if d != "":
			return "%d ticks after the load: %s" % [i, d]
		s.step()
		q.step()
	return ""

static func _hard(s) -> void:
	Core._apply_now(s, [Core._by(Commands.set_difficulty(s.tick, Defs.Difficulty.HARD), -1)])

## Hard, four weak men killed by twelve bandits, with and without a row, saved in the tick the last one dies and
## 120 ticks later: does a loaded world go on the same?
func test_the_last_man_dies_saved(t) -> void:
	for row in [false, true]:
		for later in [0, 120]:
			var w := _guest()
			var s = w[0]
			_hard(s)
			t.check(s.difficulty == Defs.Difficulty.HARD, "Hard")
			var spot := NC._land(s, w[1], 60)
			if row:
				Drops.land(s, 1, 0, [_made(4)], spot)
			else:
				TF._troops(s, 4, spot.x, spot.y, 1)
			var fac: int = AD.player_faction(1)
			for u in s.army.n:
				if s.army.faction[u] == fac:
					s.army.hp[u] = 1
			_bandits(s, 12, spot)
			for i in 1500:
				s.step()
				if _alive(s, fac) == 0:
					break
			t.check(_alive(s, fac) == 0, "row %s: they are dead" % row)
			TF._steps(s, later)
			var d := _parts(s, 60)
			print("  last man dead, row %s, saved %d ticks later: %s" % [row, later, d if d != "" else "goes on the same"])
			t.check(d == "", "row %s, saved %d ticks later: %s" % [row, later, d])

## Knocked out by a blow in the fight, not by the test; on Hard the next blow kills, and the row knows.
func test_knocked_out_and_dead(t) -> void:
	for hard in [false, true]:
		var w := _guest()
		var s = w[0]
		if hard:
			_hard(s)
		var spot := NC._land(s, w[1], 60)
		t.check(Drops.land(s, 1, 0, [_made(4)], spot) == "", "they land")
		var fac: int = AD.player_faction(1)
		for u in _row_men(s, 0):
			s.army.hp[u] = 1
		_bandits(s, 12, spot)
		var down := 0
		for i in 1500:
			s.step()
			down = maxi(down, _in_state(s, fac, AD.St.DOWNED))
			if _alive(s, fac) == 0:
				break
		print("  hard %s: %d lay knocked out, %d of 4 alive, %d rows, came %d" % [hard, down, _alive(s, fac), s.drops.rows.size(), s.relations.came])
		t.check(down > 0, "hard %s: nobody was knocked out" % hard)
		var left: int = 0 if s.drops.is_empty() else s.drops.rows[0].men.size()
		t.check(left == _alive(s, fac), "hard %s: the row has %d men, the map %d" % [hard, left, _alive(s, fac)])
		if hard:
			t.check(_alive(s, fac) == 0 and s.drops.is_empty() and s.relations.came == 0, "the last man takes the row and the war with him")
		_trip(t, s, "hard %s, after the fight" % hard)

# --- 2. Down, up, home -----------------------------------------------------------------------------------------------

## A squad of n guards as a ship's load holds it, for tests that need no town behind it.
static func _made(n: int) -> Dictionary:
	var s = Sim.new()
	s.new_game(SEED + 1)
	var h: Vector2i = s.colony.home
	var sq: int = TF._troops(s, n, h.x + 8, h.y, 0)[0]
	var out := Manifest.squad_out(s, sq, [])
	for u in s.army.squads.members[sq]:
		out.men.append({"cls": 1, "ago": 100, "left": -1, "kit": [0, 1], "unit": Manifest.unit_out(s.army, u), "who": {"a": {"id": 1}, "age": 9000}})
	return out

static func _row_men(s, row: int) -> Array:
	return Drops._ids(s.drops.rows[row].men) if row < s.drops.rows.size() else []

static func _online(s, pid: int, on: bool) -> void:
	Core._apply_now(s, [Core._by(Commands.player_online(s.tick, pid) if on else Commands.player_offline(s.tick, pid), -1)])

## New-town protection of these players is over.
static func _open(s, pids: Array) -> void:
	for pid: int in pids:
		s.relations.cols[pid * Rel.K_N + Rel.K_PROT_UNTIL] = s.tick

static func _food(squads: Array) -> Dictionary:
	var d := {}
	for s in squads:
		for f in s.food:
			d[f[0]] = int(d.get(f[0], 0)) + int(f[1])
	return d

func test_down_up_home(t) -> void:
	var a = SS._world(9101, true, true)
	SS._step(a, 60)
	SS._grow(a, 1, 16)
	var c = a.player(1).colony
	var people: int = c.population()
	var sq := SS._squad(a, 1, 1, 8, 700, [0, 1])
	t.check(sq >= 0, "a squad")
	var load_ := {}
	var why := Manifest.lift(a, 1, {"squads": [sq]}, load_)
	t.check(why == "" and Manifest.soldiers_in(load_) == 8, "aboard: '%s'" % why)
	var was: Array = load_.squads.duplicate(true)

	var w := _guest()
	var s = w[0]
	var home: Vector2i = w[1]
	t.check(Drops.error(s, 1, home.x, home.y + 3) != "", "in the middle of a town")
	t.check(Drops.error(s, 1, home.x, -1) == Drops.E_EDGE and Drops.error(s, 1, home.x, Defs.WORLD_H) == Drops.E_EDGE, "off the map")
	var wet := Vector2i(-1, -1)
	for x in Defs.WORLD_W:
		if wet.x < 0 and int(s.world.tile(x, home.y)) == Defs.Terrain.WATER:
			wet = Vector2i(x, home.y)
	if wet.x >= 0:
		t.check(Drops.error(s, 1, wet.x, wet.y) == Drops.E_WATER, "in the water")
	var spot := NC._land(s, home, 60)
	t.check(Drops.error(s, 1, spot.x, spot.y) == "", "60 tiles away: '%s'" % Drops.error(s, 1, spot.x, spot.y))
	t.check(Drops.land(s, 1, 0, [], spot) == Drops.E_NOBODY and Drops.land(s, 5, 0, load_.squads, spot) != "" and s.drops.is_empty(), "nobody, and nobody's")

	t.check(Drops.land(s, 1, 0, load_.squads, spot) == "", "they land")
	var t0: int = s.tick
	t.check(load_.squads == was, "landing does not write into the ship's load")
	var us := _row_men(s, 0)
	t.check(us.size() == 8 and s.relations.came_pair(0, 1), "8 men and a war: %d" % us.size())
	t.check(us.all(func(u): return Defs.tile_dist(_at(s, u), spot) <= Drops.RINGS * 2), "near the place")
	_trip(t, s, "just landed")
	TF._steps(s, 60)

	# Not in a fight, not somebody else's, not too many.
	var st0: int = s.army.state[us[0]]
	s.army.state[us[0]] = AD.St.FIGHT
	t.check(Drops.up_error(s, 1, 0) == Drops.E_FIGHT and Drops.lift(s, 1, 0, {}) == Drops.E_FIGHT and _row_men(s, 0).size() == 8, "fighting men stay")
	s.army.state[us[0]] = st0
	t.check(Drops.up_error(s, 0, 0) == Drops.E_ROW and Drops.up_error(s, 1, 1) == Drops.E_ROW and Drops.up_error(s, 1, -1) == Drops.E_ROW, "not yours")
	t.check(Drops.up_error(s, 1, 0, {"squads": [_made(12)]}) != "", "a full ship")

	# One falls, five go up, then the two left.
	var packs := Manifest.squad_out(s, int(s.army.squad[us[0]]), [])
	s.army.kill(us[0])
	t.check(_row_men(s, 0).size() == 7, "a dead man left the row")
	var full := _food([Manifest.squad_out(s, int(s.army.squad[us[1]]), [])])
	var part := {"squads": [_made(7)]}
	t.check(Drops.lift(s, 1, 0, part) == "", "room for five")
	var first: Array = part.squads.slice(1)
	var dt: int = s.tick - t0
	t.check(Manifest.soldiers_in({"squads": first}) == 5 and _row_men(s, 0).size() == 2 and s.relations.came_pair(0, 1), "five up, two stay")
	var rest := _food(first)
	var stay := _food([Manifest.squad_out(s, int(s.army.squad[_row_men(s, 0)[0]]), [])])
	for id in full:
		t.check(int(rest.get(id, 0)) + int(stay.get(id, 0)) == full[id], "%s: %d aboard, %d with those who stay, %d before" % [id, int(rest.get(id, 0)), int(stay.get(id, 0)), full[id]])
	_trip(t, s, "two left behind")
	var last := {}
	t.check(Drops.lift(s, 1, 0, last) == "", "room for all")
	var second: Array = last.get("squads", [])
	t.check(Manifest.soldiers_in({"squads": second}) == 2 and s.drops.is_empty() and s.relations.came == 0, "the last two take the row and the war with them")
	t.check(_alive(s, AD.player_faction(1)) == 0, "nobody is on the map and aboard at once")
	t.check(packs.food.size() == was[0].food.size(), "the packs")

	var up := {}
	t.check(Manifest.take_up(up, first) == "" and Manifest.take_up(up, second) == "" and Manifest.soldiers_in(up) == 7, "in = out + dead: %d" % Manifest.soldiers_in(up))
	t.check(Manifest.take_up(up, [_made(6)]) != "" and Manifest.soldiers_in(up) == 7, "six more do not fit")
	var m0: Dictionary = was[0].men[1]
	var m1: Dictionary = first[0].men[0]
	t.check(m1.cls == m0.cls and m1.kit == m0.kit and m1.ago == int(m0.ago) + dt and m1.left == int(m0.left) - dt and m1.who.a == m0.who.a, "he is who he was after %d ticks: %s" % [dt, str([m1.cls, m1.kit, m1.ago, m1.left])])
	t.check(first[0].lo == was[0].lo and first[0].form == was[0].form, "and stands as he stood")

	why = Manifest.put(a, 1, up, c.home, {}, Manifest.SURE | Manifest.ROOM)
	t.check(why == "" and c.mil != null and c.mil.sol.size() == 7, "home: '%s'" % why)
	t.check(c.population() == people - 1 or c.population() == people - 8, "the town counts them: %d, %d before" % [c.population(), people])
	SS._step(a, 800)
	t.check(c.mil.sol.values().all(func(r): return int(r[3]) == -1), "their training ends at home")
	for u in c.mil.sol:
		var q := int(a.army.squad[u])
		t.check(not a.army.supply.is_away(q) and a.army.supply.amount(q, "food", a.tick) == a.army.supply.cap_of(q, "food"), "home and fed: man %d" % u)

## One place aboard, two men on the ground, the second seven tiles off on the diagonal (another row): the ship takes one
## and the other is still there. Nobody is lost, whoever does the counting, and a ship with no room changes nothing.
func test_pick_up_loses_nobody(t) -> void:
	var w := _guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var off := Vector2i(-1, -1)
	for d in [Vector2i(7, 7), Vector2i(-7, 7), Vector2i(7, -7), Vector2i(-7, -7)]:
		if off.x < 0 and s.world.passable(posmod(spot.x + d.x, Defs.WORLD_W), spot.y + d.y):
			off = Vector2i(posmod(spot.x + d.x, Defs.WORLD_W), spot.y + d.y)
	t.check(off.x >= 0 and s.world.passable(spot.x, spot.y), "ground for both")
	Drops.land(s, 1, 0, [_made(1)], spot)
	Drops.land(s, 1, 0, [_made(1)], off)
	var one: int = _row_men(s, 0)[0]
	var two: int = _row_men(s, 1)[0]
	t.check(_at(s, one) == spot and _at(s, two) == off, "where they were put")
	t.check(Drops.pick(s, 1, spot.x, spot.y, 12) == [one, two] and Drops.pick(s, 1, spot.x, spot.y, 1) == [one], "both are near enough, one goes: %s" % str(Drops.pick(s, 1, spot.x, spot.y, 12)))
	t.check(Drops.pick(s, 1, spot.x, spot.y, 0) == [] and Drops.pick(s, 0, spot.x, spot.y, 12) == [], "no room, somebody else's")
	t.check(Drops.pick(s, 1, posmod(spot.x + 40, Defs.WORLD_W), spot.y, 12) == [], "nobody there")
	var full := {"squads": [_made(12)]}
	var h: int = s.state_hash()
	t.check(Drops.lift(s, 1, 0, full) != "" and Manifest.soldiers_in(full) == 12 and s.state_hash() == h, "a full ship: nothing has changed")
	var load_ := {"squads": [_made(11)]}
	var why := Drops.lift(s, 1, 0, load_)
	t.check(why == "" and Manifest.soldiers_in(load_) == 12, "one goes up: '%s', %d aboard" % [why, Manifest.soldiers_in(load_)])
	t.check(s.drops.rows.size() == 1 and _row_men(s, 0) == [two] and s.army.is_live(two) and not s.army.is_live(one), "the other is still there")
	_trip(t, s, "one of two")
	# From where the first came down nobody is left to ask for; from the other place he goes up too.
	var rest := {}
	t.check(Drops.lift(s, 1, 0, rest) == "" and Manifest.soldiers_in(rest) == 1 and s.drops.is_empty(), "the next ship takes him")

## The rounds in the packs come out of the town's armoury, one for one: nothing is made and nothing is lost.
func test_rounds_come_from_the_armoury(t) -> void:
	var a = SS._world(9101, true, true)
	SS._step(a, 60)
	SS._grow(a, 1, 16)
	var c = a.player(1).colony
	var cls := -1
	for i in SS.B.CLASSES.size():
		if cls < 0 and Supply.kind_ammo_row(AD.kind_index(SS.B.CLASSES[i].unit)) == "shot":
			cls = i
	t.check(cls >= 0, "a soldier who shoots")
	var sq := SS._squad(a, 1, cls, 4, -1, [])
	t.check(sq >= 0 and c.arms != null, "a squad and an armoury")
	var room := 0
	for u in _men(a, sq):
		room += int(a.army.ammomax[u])
	c.arms.add(AD.Arm.SHOT, 0, room / 2)
	var had: int = c.arms.count(AD.Arm.SHOT, 0)
	var was := Census.of_sim(a)
	t.check(int(was.get("supply room shot", 0)) == room and had > 0 and had < room, "room for %d, counted before they go: %d" % [room, int(was.get("supply room shot", 0))])
	var load_ := {}
	var why := Manifest.lift(a, 1, {"squads": [sq]}, load_)
	t.check(why == "", "aboard: '%s'" % why)
	t.check(int(c.arms.count(AD.Arm.SHOT, 0)) == 0 and int(_food(load_.squads).get("shot", 0)) == had, "%d rounds went into the packs: %d" % [had, int(_food(load_.squads).get("shot", 0))])
	var now := Census.add(Census.of_sim(a), Census.of_load(load_))
	t.check(Census.diff(was, now).is_empty(), "nothing made or lost: %s" % str(Census.diff(was, now)))

## With a town of his own there they join its army: no row, no war of their own.
func test_own_town_there(t) -> void:
	var d := Core._duo(t, SEED)
	if d.is_empty():
		return
	var s = d[0]
	var squads := [_made(3)]
	var spot := NC._land(s, s.player(0).colony.home, 60)
	t.check(Drops.land(s, 1, 0, _whole_people(squads), spot) == "", "they land")
	t.check(s.drops.is_empty() and s.relations.came == 0, "no row")
	t.check(s.player(1).colony.mil != null and s.player(1).colony.mil.sol.size() == 3, "they are the town's soldiers")
	for u in s.player(1).colony.mil.sol:
		t.check(s.army.orders.pvp_intent(int(s.army.squad[u])) and s.army.supply.is_away(int(s.army.squad[u])), "man %d guards the place, out of town" % u)
	_trip(t, s, "joined the town's army")

## The colonists behind made-up soldiers, as a town writes them.
static func _whole_people(squads: Array) -> Array:
	var a = SS._world(9103, true, true)
	SS._grow(a, 0, 16)
	var sq := SS._squad(a, 0, 1, 3, -1, [0, 1])
	var load_ := {}
	Manifest.lift(a, 0, {"squads": [sq]}, load_)
	for i in mini(squads[0].men.size(), 3):
		squads[0].men[i].who = load_.squads[0].men[i].who
	return squads

# --- 3. Who fights whom ----------------------------------------------------------------------------------------------

static func _hp(s, us: Array) -> int:
	var n := 0
	for u: int in us:
		if s.army.is_live(u) and s.army.state[u] != AD.St.DOWNED:
			n += int(s.army.hp[u])
	return n

## Their player tells them to guard the place (an order that lasts, and lets them strike another player's men).
static func _guard(t, s, pid: int, us: Array, at: Vector2i) -> void:
	var sq := int(s.army.squad[us[0]])
	_order(s, pid, sq, "guard", at)
	t.check(s.army.orders.pvp_intent(sq), "player %d's men guard the place" % pid)

## Player 2 without a town comes down against player 0; player 1's town is not in it.
func test_only_the_two(t) -> void:
	var d := Core._duo(t, SEED)
	if d.is_empty():
		return
	var s = d[0]
	var home: Vector2i = s.player(0).colony.home
	s.add_visitor("Ada", "Free Folk", 2, NC._land(s, home, 60))
	_open(s, [0, 1])
	var rel = s.relations
	t.check(rel.war(s.tick) and not rel.pair_war(2, 0, s.tick), "a visitor is at war with nobody")
	# (The two towns are at peace, so that who hurts whom here is only the matter of player 2.)
	rel.pact(0, 1, "offer", Rel.PACT_PEACE, s.tick)
	t.check(not rel.pact(1, 0, "accept", Rel.PACT_PEACE, s.tick).has("err"), "the two towns make peace")
	var spot := NC._land(s, home, 60)
	Drops.land(s, 2, 0, [_made(12)], spot)
	var us := _row_men(s, 0)
	t.check(rel.can_damage(2, 0, s.tick) and rel.can_damage(0, 2, s.tick) and rel.can_rob(2, 0, s.tick), "the two fight")
	t.check(not rel.can_damage(2, 1, s.tick) and not rel.can_damage(1, 2, s.tick) and not rel.pair_war(1, 2, s.tick), "the third does not")

	# The third town's men stand among them, and both guard the place: whoever is a foe is struck.
	var third: Array = _men(s, TF._troops(s, 6, spot.x + 1, spot.y, 1)[0])
	_guard(t, s, 1, third, spot)
	_guard(t, s, 2, us, spot)
	var h0 := _hp(s, us)
	var h1 := _hp(s, third)
	TF._steps(s, 300)
	t.check(_hp(s, us) == h0 and _hp(s, third) == h1, "the third town was drawn in: %d of %d, %d of %d" % [_hp(s, us), h0, _hp(s, third), h1])

	# The foe's men do fight them.
	var foes: Array = _men(s, TF._troops(s, 12, spot.x - 2, spot.y, 0)[0])
	_guard(t, s, 0, foes, spot)
	var f0 := _hp(s, foes)
	TF._steps(s, 90)
	print("  the two: health %d -> %d and %d -> %d in 90 ticks" % [h0, _hp(s, us), f0, _hp(s, foes)])
	t.check(_hp(s, us) < h0 and _hp(s, foes) < f0, "nobody was hurt")
	t.check(_hp(s, third) == h1, "the third was hurt")
	_trip(t, s, "three armies in one place")

	# In the very tick either leaves nobody of the two is hurt; back within five minutes it goes on.
	for pid in [2, 0]:
		_online(s, pid, false)
		t.check(not rel.pair_war(2, 0, s.tick) and not rel.pair_war(0, 2, s.tick), "player %d left: still at war" % pid)
		var x := _hp(s, us)
		var y := _hp(s, foes)
		s.step()
		t.check(_hp(s, us) == x and _hp(s, foes) == y, "player %d left: hurt in the first tick" % pid)
		TF._steps(s, 60)
		t.check(_hp(s, us) >= x and _hp(s, foes) >= y, "player %d left: hurt while he was away" % pid)
		_trip(t, s, "player %d is out of the game" % pid)
		_online(s, pid, true)
		t.check(rel.pair_war(2, 0, s.tick), "player %d is back: it goes on" % pid)
	var z := _hp(s, us) + _hp(s, foes)
	t.check(_hp(s, us) > 0 and _hp(s, foes) > 0, "both still have men: %d, %d" % [_hp(s, us), _hp(s, foes)])
	TF._steps(s, 90)
	t.check(_hp(s, us) + _hp(s, foes) < z, "nobody fights after both came back")
	t.check(_hp(s, third) == h1, "the third was hurt in the end")

func test_pvp_off_and_pact(t) -> void:
	for way in ["off", "peace", "away", "protected"]:
		var w := _guest()
		var s = w[0]
		var rel = s.relations
		var spot := NC._land(s, w[1], 60)
		if way != "protected":
			_open(s, [0])
		if way == "away":
			_online(s, 1, false)
		t.check(Drops.land(s, 1, 0, [_made(4)], spot) == "", "%s: they land" % way)
		if way == "away":
			t.check(not rel.pair_war(0, 1, s.tick) and rel.came_pair(0, 1), "dropped for a player who left: nobody fights")
			var foes: Array = _men(s, TF._troops(s, 8, spot.x, spot.y, 0)[0])
			var us := _row_men(s, 0)
			_guard(t, s, 0, foes, spot)
			t.check(s.army.orders.pvp_intent(int(s.army.squad[us[0]])), "they guard the place without a word from him")
			var h := _hp(s, us)
			var hf := _hp(s, foes)
			TF._steps(s, 120)
			t.check(_hp(s, us) == h and _row_men(s, 0).size() == 4 and _hp(s, foes) == hf, "hurt while their player is away")
			_online(s, 1, true)                     # he comes back: two more minutes of peace, then they fight
			TF._steps(s, Rel.RETURN_WINDOW_TICKS - 1)
			t.check(_hp(s, us) == h and _hp(s, foes) == hf, "hurt before he could look round")
			TF._steps(s, 200)
			t.check(_hp(s, us) + _hp(s, foes) < h + hf, "back in the game and nobody fights")
			continue
		if way == "protected":
			t.check(rel.pair_war(1, 0, s.tick) and not rel.can_damage(1, 0, s.tick), "a new town is still safe")
			continue
		t.check(rel.pair_war(0, 1, s.tick), "%s: war first" % way)
		if way == "off":
			rel.set_pvp(false, 0, s.tick)
		else:
			rel.pact(1, 0, "offer", Rel.PACT_PEACE, s.tick)
			var r: Dictionary = rel.pact(0, 1, "offer", Rel.PACT_PEACE, s.tick)
			t.check(not r.has("err"), "the pact: %s" % str(r))
		t.check(rel.came_pair(0, 1) and not rel.pair_war(0, 1, s.tick) and not rel.pair_war(1, 0, s.tick), "%s: nobody fights" % way)
		t.check(_row_men(s, 0).size() == 4 and Drops.up_error(s, 1, 0) == "", "%s: they wait for the ship" % way)
		_trip(t, s, way)
		if way == "peace":                          # it outlasts the soldiers, and either may end it
			Drops.lift(s, 1, 0, {})
			t.check(s.drops.is_empty() and rel.pact_of(0, 1) == Rel.PACT_PEACE, "the peace stands when they have gone")
			_trip(t, s, "peace, nobody down")
			var b: Dictionary = rel.pact(1, 0, "break", Rel.PACT_PEACE, s.tick)
			t.check(not b.has("err") and rel.pact_left(0, 1, s.tick) > 0, "he breaks it: %s" % str(b))
			rel.pacts[Rel._sr(0, 1) + Rel.S_END] = s.tick + 30      # (its day of notice, cut short)
			rel._pact_derive()
			_trip(t, s, "peace, on notice")
			t.check(rel.pacts.is_empty() and not rel.pair_war(0, 1, s.tick), "the notice ran out, and nobody is here to fight")
			t.check(rel.pact(1, 0, "offer", Rel.PACT_PEACE, s.tick).has("err"), "with nobody down there is nothing to offer")

## The order itself, as it comes over the network (until orbit-join the sim took it from town to town only): with nobody
## down it changes nothing; the player with only soldiers here offers or accepts, and ends it when they have gone.
func test_the_pact_order_without_a_town(t) -> void:
	for first: int in [0, 1]:
		var w := _guest()
		var s = w[0]
		var rel = s.relations
		_open(s, [0])
		var order := func(by: int, op: String) -> void:
			Core._apply_now(s, [Core._by(Commands.pact(s.tick, 1 - by, op, "peace"), by)])
		order.call(first, "offer")
		order.call(1 - first, "accept")
		t.check(rel.pacts.is_empty(), "%d first: nobody is down, so there is nothing to agree" % first)
		t.check(Drops.land(s, 1, 0, [_made(4)], NC._land(s, w[1], 60)) == "" and rel.pair_war(0, 1, s.tick), "%d first: they land, war" % first)
		order.call(first, "offer")
		t.check(rel.offer_of(first, 1 - first) == Rel.PACT_PEACE, "%d offers peace" % first)
		order.call(1 - first, "accept")
		t.check(rel.pact_of(0, 1) == Rel.PACT_PEACE and not rel.pair_war(0, 1, s.tick), "%d first: the other one accepts" % first)
		_trip(t, s, "a peace by order, %d first" % first)
		Drops.lift(s, 1, 0, {})
		order.call(1, "break")
		t.check(rel.pact_left(0, 1, s.tick) > 0, "%d first: his men are gone, and the order still ends it" % first)

## Who is down against whom follows the men alone. A peace and the PvP switch stop the fighting; when that is over the
## same men are at war again, can be hurt again and can be offered peace again.
func test_war_goes_on_after_a_peace(t) -> void:
	for way in ["peace", "off", "off before they land"]:
		var w := _guest()
		var s = w[0]
		var rel = s.relations
		var spot := NC._land(s, w[1], 60)
		_open(s, [0])
		if way == "off before they land":
			rel.set_pvp(false, 0, s.tick)
		t.check(Drops.land(s, 1, 0, [_made(12)], spot) == "", "%s: they land" % way)
		var us := _row_men(s, 0)
		var foes: Array = _men(s, TF._troops(s, 12, spot.x - 2, spot.y, 0)[0])
		_guard(t, s, 1, us, spot)
		_guard(t, s, 0, foes, spot)
		if way == "peace":
			rel.pact(1, 0, "offer", Rel.PACT_PEACE, s.tick)
			t.check(rel.pact(0, 1, "accept", Rel.PACT_PEACE, s.tick).get("did", "") == "accept", "they make peace")
			_online(s, 0, false)
			t.check((rel.shield_mask(s.tick) & 1) == 0, "at peace, leaving the game puts no shield over his walls")
			_online(s, 0, true)
		elif way == "off":
			rel.set_pvp(false, 0, s.tick)
		t.check(rel.came_pair(0, 1) and not rel.pair_war(0, 1, s.tick) and not rel.pair_war(1, 0, s.tick), "%s: down, and no war" % way)
		var h := _hp(s, us)
		var hf := _hp(s, foes)
		TF._steps(s, 120)
		t.check(_hp(s, us) >= h and _hp(s, foes) >= hf and _row_men(s, 0).size() == 12, "%s: somebody was hurt" % way)
		_trip(t, s, "%s, twelve men down" % way)
		if way == "peace":
			t.check(rel.pact(0, 1, "break", Rel.PACT_PEACE, s.tick).get("did", "") == "break", "he breaks it")
			rel.pacts[Rel._sr(0, 1) + Rel.S_END] = s.tick + 30      # (its day of notice, cut short)
			rel._pact_derive()
		else:
			rel.set_pvp(true, 0, s.tick)
			t.check(not rel.pair_war(0, 1, s.tick), "%s: PvP on again gives the notice first" % way)
			rel.armed_at = s.tick + 30                              # (cut short as well)
		TF._steps(s, 31)
		t.check(rel.can_damage(0, 1, s.tick) and rel.can_damage(1, 0, s.tick), "%s: over, and the two are at war again" % way)
		h = _hp(s, us)
		hf = _hp(s, foes)
		TF._steps(s, 120)
		t.check(_hp(s, us) < h and _hp(s, foes) < hf, "%s: both are hurt again: %d -> %d, %d -> %d" % [way, h, _hp(s, us), hf, _hp(s, foes)])
		t.check(not rel.pact(0, 1, "offer", Rel.PACT_PEACE, s.tick).has("err"), "%s: he can offer a new peace" % way)
		rel.pact(0, 1, "withdraw", Rel.PACT_PEACE, s.tick)
		_trip(t, s, "%s, at war again" % way)
		for u: int in _row_men(s, 0):
			t.check(rel.came_pair(0, 1), "%s: as long as one of them is here" % way)
			s.army.kill(u)
		t.check(rel.came == 0 and s.drops.is_empty() and not rel.pair_war(0, 1, s.tick), "%s: it ends with the last man" % way)

## A peace offered to a player who is out of the game waits for him, also when his last man here dies meanwhile.
func test_an_offer_waits_when_nobody_is_down(t) -> void:
	var w := _guest()
	var s = w[0]
	var rel = s.relations
	_open(s, [0])
	Drops.land(s, 1, 0, [_made(2)], NC._land(s, w[1], 60))
	_online(s, 1, false)
	t.check(not rel.pact(0, 1, "offer", Rel.PACT_PEACE, s.tick).has("err") and rel.offer_rests(0, 1), "the offer waits for him")
	for u: int in _row_men(s, 0):
		s.army.kill(u)
	t.check(rel.came == 0 and rel.offer_rests(0, 1) and not rel.is_on(1), "his men are gone: it waits, and he is still out of the game")
	_trip(t, s, "an offer waits, nobody down")
	TF._steps(s, 60)
	_online(s, 1, true)
	t.check(rel.is_on(1) and not rel.offer_rests(0, 1) and rel.offer_left(0, 1, s.tick) == Rel.PACT_OFFER_TICKS, "he is back: its time runs: %d" % rel.offer_left(0, 1, s.tick))
	t.check(rel.pact(1, 0, "accept", Rel.PACT_PEACE, s.tick).get("did", "") == "accept", "he takes it")
	_online(s, 1, false)
	t.check(not rel.pact(0, 1, "offer", Rel.PACT_ALLY, s.tick).has("err") and rel.offer_rests(0, 1), "one made under a peace waits as well")
	_trip(t, s, "at peace, a second offer waits")
	_online(s, 1, true)
	rel.pact(0, 1, "break", Rel.PACT_PEACE, s.tick)
	rel.pacts[Rel._sr(0, 1) + Rel.S_END] = s.tick + 30          # (its day of notice, cut short)
	rel._pact_derive()
	_online(s, 1, false)
	TF._steps(s, 31)
	t.check(rel.pacts.is_empty() and rel.is_on(1), "nothing of his is left here: his place is as if he had never come")
	_trip(t, s, "nothing agreed any more")

## The town they came for falls: they are at war with nobody, and with the next town its player founds here.
func test_the_town_they_came_for_falls(t) -> void:
	var w := _guest()
	var s = w[0]
	var rel = s.relations
	_open(s, [0])
	Drops.land(s, 1, 0, [_made(2)], NC._land(s, w[1], 60))
	_online(s, 0, false)
	rel.remove_colony(0)
	t.check(rel.came_pair(0, 1) and not rel.pair_war(1, 0, s.tick) and not rel.is_on(0), "no town, no war; he is still out of the game")
	rel.set_presence(0, true, s.tick)
	rel.colony_founded(0, s.tick)
	t.check(rel.pair_war(1, 0, s.tick) and not rel.can_damage(1, 0, s.tick) and rel.can_damage(0, 1, s.tick), "his next town is new, and may drive them out")
	for u: int in _row_men(s, 0):
		s.army.kill(u)
	t.check(rel.came == 0, "it ends with the last man")

# --- 4. Saves --------------------------------------------------------------------------------------------------------

func test_saved_in_the_fight(t) -> void:
	var w := _guest()
	var s = w[0]
	_open(s, [0])
	var bare: Dictionary = JSON.parse_string(SS.SaveSystem.to_json(s, 1))
	t.check(not JSON.stringify(bare).contains("\"drops\"") and not JSON.stringify(bare).contains("\"came\""), "nobody down: nothing in the save")
	var spot := NC._land(s, w[1], 60)
	Drops.land(s, 1, 0, [_made(12)], spot)
	var good: Dictionary = s.drops.to_dict()
	var us := _row_men(s, 0)
	var foes: Array = _men(s, TF._troops(s, 8, spot.x + 2, spot.y, 0)[0])
	_guard(t, s, 1, us, spot)
	_guard(t, s, 0, foes, spot)
	var h := [_hp(s, us), _hp(s, foes)]
	var sum: int = s.state_hash()
	s.drops.rows[0].x += 1
	t.check(s.state_hash() != sum, "where they came down is not in the hash")
	s.drops.rows[0].x -= 1
	var came: int = s.relations.came
	s.relations.came |= Rel._came_bit(2, 0)
	t.check(s.state_hash() != sum, "who came down against whom is not in the hash")
	s.relations.came = came
	t.check(s.state_hash() == sum, "put back, the hash is the old one")
	for i in 6:
		TF._steps(s, 20)
		_trip(t, s, "fight, %d ticks in" % ((i + 1) * 20 + i * 60))
	print("  saved in the fight: health %s -> %s" % [h, [_hp(s, us), _hp(s, foes)]])
	t.check(_hp(s, us) < h[0] and _hp(s, foes) < h[1], "there was no fight to save")
	t.check(not good.is_empty() and Drops.problem(good) == "" and Drops.problem(JSON.parse_string(JSON.stringify(good))) == "", "its own save is fine")
	for bad in [["kit", 3], ["cls", "x"], ["who", []], ["down", null]]:
		var x: Dictionary = JSON.parse_string(JSON.stringify(good))
		x.rows[0].men[0][1][bad[0]] = bad[1]
		t.check(Drops.problem(x) != "", "a record with %s = %s" % bad)
	for g in [[[0, 401]], [[-1, 5]], [[0, 0]], [[Defs.RES_COUNT, 1]], 7, [[0]]]:
		var x: Dictionary = JSON.parse_string(JSON.stringify(good))
		x.rows[0]["goods"] = g
		t.check(Drops.problem(x) != "", "goods %s" % str(g))

# --- 5. Robbing, guns, left behind -----------------------------------------------------------------------------------

## What the last of them can't carry aboard is lost, and he is told how much; while some of them stay, it stays with them.
func test_robbed_goods_a_full_ship_leaves(t) -> void:
	for q in [["there is room", {}, 0, 0], ["room for ten", {"goods": [[0, 390]]}, 40, 0], ["no room at all", {"goods": [[1, 400]]}, 50, 0],
			["four stay down", {"goods": [[0, 390]], "squads": [_made(4)]}, 0, 40]]:
		var w := _guest()
		var s = w[0]
		var no := Drops.land(s, 1, 0, [_made(12)], NC._land(s, w[1], 60))
		t.check(no == "" and s.drops.rows.size() == 1, "%s: they land: '%s'" % [q[0], no])
		if s.drops.rows.is_empty():
			return
		s.drops.rows[0]["goods"] = [[0, 30], [1, 20]]
		var load_: Dictionary = q[1]
		var had := Manifest.goods_in(load_)
		s.events.clear()
		s.event_to.clear()
		var h: int = s.state_hash()
		t.check(Drops.left_behind(s, 1, 0, load_) == q[2] and s.state_hash() == h, "%s: he can know before: %d" % [q[0], Drops.left_behind(s, 1, 0, load_)])
		t.check(Drops.lift(s, 1, 0, load_) == "", "%s: up they go" % q[0])
		var down := 0 if s.drops.is_empty() else Manifest.goods_in(s.drops.rows[0])
		t.check(down == q[3] and Manifest.goods_in(load_) - had == 50 - q[2] - q[3], "%s: %d aboard, %d with those who stay" % [q[0], Manifest.goods_in(load_) - had, down])
		var told: Array = s.events.filter(func(e): return String(e).contains("stayed behind"))
		t.check(told == ([Drops.LEFT % q[2]] if q[2] > 0 else []), "%s: he is told %s" % [q[0], told])
		if not told.is_empty():
			t.check(int(s.event_to[s.events.find(told[0])]) == 1, "%s: he alone" % q[0])

func test_robbed_goods(t) -> void:
	var w := _guest()
	var s = w[0]
	_open(s, [0])
	var c = s.colony
	var b = null
	for q in c.buildings:
		if b == null and q.done and c.def(q.kind).has("store"):
			b = q
	t.check(b != null, "a store")
	if b == null:
		return
	var at: Vector2i = s._raid_spawn_tile(int(b.x), int(b.y) + 3)
	Drops.land(s, 1, 0, [_made(12)], at)
	var sq := int(s.army.squad[_row_men(s, 0)[0]])
	_order(s, 1, sq, "guard", at)
	for i in c.stock.size():
		c.stock[i] = 0
	c.stock[0] = 6000
	c.stock[1] = 2000
	for i in 200:
		s._rel_rob()
	var got := Manifest.goods_in(s.drops.rows[0])
	print("  robbed %d of 8000" % got)
	t.check(got == Manifest.MAX_GOODS and c.stock_total() == 8000 - got, "%d with the men, %d left in the town" % [got, c.stock_total()])
	_trip(t, s, "with robbed goods")
	var load_ := {"goods": [[0, 390]]}
	t.check(Drops.lift(s, 1, 0, load_) == "" and Manifest.goods_in(load_) == 400 and Manifest.soldiers_in(load_) == 12, "aboard: %d goods, %d men" % [Manifest.goods_in(load_), Manifest.soldiers_in(load_)])
	t.check(not load_.squads.any(func(x): return x.has("goods")), "the goods are the ship's, not the squad's")

class Guns extends RefCounted:
	var n := 0
	func fall_guns(_pid: int, _x: int, _y: int, _now: int) -> int:
		return n

func test_guns_on_the_way_down(t) -> void:
	var w := _guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var real = s.defences
	var g := Guns.new()
	s.defences = g
	for e in [[0, 0], [3, 30], [5, 50], [9, 50]]:
		g.n = e[0]
		t.check(Drops._shot_at(s, 1, 0, spot) == e[1], "%d guns: %d percent" % [e[0], Drops._shot_at(s, 1, 0, spot)])
	_online(s, 0, false)
	t.check(Drops._shot_at(s, 1, 0, spot) == 0, "nobody shoots for a player who left")
	s.defences = real
	var men := _made(3)
	var full: int = int(AD.UNITS[int(men.men[0].unit.kind)].hp) * AD.MILLI
	men.men[1].unit.hp = 5
	var hit := Drops._wounded(men, 30)
	t.check(int(hit.men[0].unit.hp) == int(men.men[0].unit.hp) - full * 30 / 100 and int(hit.men[1].unit.hp) == 1, "30 percent of full health, and nobody dies of it: %s" % str(hit.men.map(func(m): return m.unit.hp)))

func test_left_behind(t) -> void:
	var a = SS._world(9104, true, true)
	SS._step(a, 60)
	SS._grow(a, 1, 16)
	var load_ := {}
	Manifest.lift(a, 1, {"squads": [SS._squad(a, 1, 1, 6, -1, [0, 1])]}, load_)
	var w := _guest()
	var s = w[0]
	_open(s, [0])
	var spot := NC._land(s, w[1], 60)
	Drops.land(s, 1, 0, load_.squads, spot)
	s.drops.rows[0]["goods"] = [[0, 50]]
	t.check(Drops.overdue(s).is_empty(), "he is in the game")
	TF._steps(s, 30)
	_online(s, 1, false)
	TF._steps(s, Rel.OFFLINE_GRACE_TICKS - 1)
	t.check(Drops.overdue(s).is_empty(), "not after 5 minutes less a tick")
	s.step()
	t.check(Drops.overdue(s) == [0], "after 5 minutes: %s" % str(Drops.overdue(s)))
	_online(s, 1, true)
	t.check(Drops.overdue(s).is_empty(), "back in the game: they are his again")
	_online(s, 1, false)
	var n := _row_men(s, 0).size()
	var gal := Galaxy.new(4242, 40)
	var ids: Array = Array(gal.body_ids(0))
	var had: int = a.player(1).colony.stock_total()
	var why := Drops.send_home(gal, {ids[0]: s, ids[1]: a}, ids[0], 0)
	var mil = a.player(1).colony.mil
	t.check(why == "" and s.drops.is_empty() and mil != null and mil.sol.size() == n and n == 6, "home: '%s', %d men" % [why, n])
	t.check(a.player(1).colony.stock_total() == had and s.relations.came == 0, "without what they robbed")
	t.check(_alive(s, AD.player_faction(1)) == 0, "none stayed")
	# Without a town anywhere they stay where they are.
	Drops.land(s, 1, 0, [_made(2)], spot)
	t.check(Drops.send_home(gal, {ids[0]: s}, ids[0], 0) != "" and _row_men(s, 0).size() == 2, "nowhere to go")

## He left the game while the planet slept: when it wakes nobody may hurt his soldiers there, though he has no town on it.
func test_waking_planet_knows_who_left(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	for w in [u.home, s]:                       # (the space tests' world is Peaceful: no player hurts another there)
		w.difficulty = Defs.Difficulty.CHILL
		w._set_difficulty(Defs.Difficulty.CHILL)
		w.relations.armed_at = 0
	_open(s, [0])
	t.check(Drops.land(s, 1, 0, [_made(2)], NC._land(s, s.player(0).colony.home, 60), {"name": "Sam"}) == "", "they land")
	t.check(u.online(1) and s.relations.came_pair(0, 1) and s.relations.cols[Rel.K_N + Rel.K_ONLINE] == 1, "down, in the game")
	t.check(s.relations.pair_war(0, 1, s.tick), "while he is there they fight")
	Rest.put_to_sleep(u, to)
	u.enqueue_net(Core._by(Commands.player_offline(u.tick, 1), -1))
	R._steps(u, 2)
	t.check(u.asleep(to) and not u.online(1), "he left, it sleeps")
	s = u.open_body(to)
	t.check(s != null and s.relations.came_pair(0, 1) and _row_men(s, 0).size() == 2, "awake, they are there")
	t.check(s.relations.cols[Rel.K_N + Rel.K_ONLINE] == 0 and not s.relations.pair_war(0, 1, s.tick) and not s.relations.can_damage(0, 1, s.tick), "it knows that he left")
	var b := R._reload(u)
	t.check(String(b[0]) == "" and F._hash(b[1]) == F._hash(u), "saved there: '%s'" % b[0])

## A planet with soldiers from orbit stays awake until they are gone, and that ends: a day without a ship and they go home.
func test_planet_stays_awake_for_them(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	t.check(Rest.why_awake(u, to) == "", "nobody needs it: '%s'" % Rest.why_awake(u, to))
	var spot := NC._land(s, s.player(0).colony.home, 60)
	Drops.land(s, 1, 0, _whole_people([_made(2)]), spot, {"name": "Sam"})
	t.check(Rest.why_awake(u, to) == "soldiers from orbit", "awake for them: '%s'" % Rest.why_awake(u, to))
	R._steps(u, Rest.LOOK)
	t.check(u.bodies.has(to), "still awake")
	if not u.bodies.has(to):
		return
	for m in s.drops.rows[0].men.values():
		m.down = int(m.down) - Defs.DAY_TICKS
	_to_day(u, 1)
	t.check(u.bodies.has(to) and s.drops.rows.size() == 1, "until the day change")
	R._steps(u, 1 + Rest.LOOK)
	t.check(s.drops.is_empty() and u.asleep(to), "they went home, and it sleeps")

	# Somebody with no town anywhere: awake while he is in the game, asleep while he is not.
	var kim = u.home.add_absent("Kim", "", 2)
	s = u.open_body(to)
	if kim == null or s == null:
		t.check(false, "a third player and a planet")
		return
	Drops.land(s, 2, 0, [_made(2)], spot, {"name": "Kim"})
	u.awake_rows[to].stay = 0
	t.check(_row_men(s, 0).size() == 2 and not u.online(2) and Drops.home_of(u, 2, to) < 0, "nowhere to go, not in the game")
	R._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "it sleeps without him")
	if not u.asleep(to):
		return
	var b := R._reload(u)
	t.check(String(b[0]) == "" and F._hash(b[1]) == F._hash(u), "saved asleep: '%s'" % b[0])
	u.enqueue_net(Core._by(Commands.player_online(u.tick, 2), -1))
	R._steps(u, 2 * Rest.LOOK + Rest.CALL)
	t.check(u.online(2) and u.bodies.has(to) and Rest.why_awake(u, to) == "soldiers from orbit", "he is back, and so are they")

## His only town is on a planet that sleeps: it wakes to take them in.
func test_home_to_a_sleeping_town(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	R._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "his town sleeps")
	var far := -1
	for sys in 60:
		for id: int in u.gal().body_ids(sys):
			if far < 0 and id != u.HOME and id != to and bool(u.gal().body(id).get("landable", false)):
				far = id
	var s = u.open_body(far) if far >= 0 else null
	if s == null or not u.asleep(to):
		t.check(false, "a third planet: %d" % far)
		return
	Drops.land(s, 0, 1, _whole_people([_made(2)]), u.good_spots(far, 0)[0])
	_to_day(u)
	t.check(u.asleep(to) and s.drops.rows.size() == 1 and _row_men(s, 0).size() == 2, "their first day")
	if not u.asleep(to) or s.drops.is_empty():
		return
	for m in s.drops.rows[0].men.values():
		m.down = int(m.down) - Defs.DAY_TICKS
	u.home.player(0).defeated = true            # (nothing is left of his town at home)
	t.check(Drops.home_of(u, 0, far) == to, "the sleeping town is all he has")
	Drops.day(u)
	u.home.player(0).defeated = false
	var there = u.bodies.get(to)
	t.check(s.drops.is_empty() and there != null and there.player(0).colony.mil != null and there.player(0).colony.mil.sol.size() == 2, "it woke for them, and they are home")

## Two machines that disagree about one man's record must notice it at once, not on the day he goes home.
func test_hash_holds_the_whole_record(t) -> void:
	var w := _guest()
	var s = w[0]
	Drops.land(s, 1, 0, _whole_people([_made(2)]), NC._land(s, w[1], 60))
	var u: int = _row_men(s, 0)[1]
	var m: Dictionary = s.drops.rows[0].men[u]
	var h: int = s.state_hash()
	for k in ["cls", "t0", "grad", "down"]:
		m[k] = int(m[k]) + 1
		t.check(s.state_hash() != h, "%s is in the hash" % k)
		m[k] = int(m[k]) - 1
	m.who["age"] = int(m.who.age) + 1
	t.check(s.state_hash() != h, "the colonist is in the hash")
	m.who["age"] = int(m.who.age) - 1
	t.check(s.state_hash() == h, "as it was")
	var turned := {}
	var ks: Array = m.keys()
	ks.reverse()
	for k in ks:
		turned[k] = m[k]
	s.drops.rows[0].men[u] = turned
	t.check(s.state_hash() == h, "the order of the keys says nothing")
	_trip(t, s, "whole records")

# --- 6. Out of the game ----------------------------------------------------------------------------------------------

func test_away_20000_ticks(t) -> void:
	for gone in [0, 1]:
		var w := _guest()
		var s = w[0]
		_open(s, [0])
		var c = s.colony
		var home: Vector2i = w[1]
		var at := NC._land(s, home, 12)
		var guards: Array = _men(s, TF._troops(s, 6, at.x + 1, at.y, 0)[0])
		_guard(t, s, 0, guards, at)             # (a player who is out of the game gives no orders)
		_online(s, gone, false)
		Drops.land(s, 1, 0, [_made(12)], at)
		var was := [_hp(s, guards), _hp(s, _row_men(s, 0)), c.buildings.size(), c.population()]
		var t0 := Time.get_ticks_usec()
		TF._steps(s, 20000)
		var us := Time.get_ticks_usec() - t0
		var now := [_hp(s, guards), _hp(s, _row_men(s, 0)), c.buildings.size(), c.population()]
		print("  player %d away 20000 ticks: guards' health, soldiers' health, buildings, people %s -> %s, %d us a tick" % [gone, was, now, us / 20000])
		t.check(now[0] >= was[0] and _row_men(s, 0).size() == 12 and now[1] >= was[1], "player %d away: someone was hurt" % gone)
		t.check(now[2] >= was[2] and s.relations.bdmg.is_empty(), "player %d away: a building was hit" % gone)
		var robbed := 0
		for i in Rel.PLAYERS * Rel.PLAYERS:
			robbed += int(s.relations.pairs[i * Rel.P_N + Rel.P_AS_TAKEN])
		t.check(robbed == 0 and not s.drops.rows[0].has("goods"), "player %d away: robbed %d" % [gone, robbed])
		# The same men with both players in the game do fight: the peace above was the rule's, not theirs.
		_online(s, gone, true)
		TF._steps(s, Rel.RETURN_WINDOW_TICKS + 300)
		var then := [_hp(s, guards), _hp(s, _row_men(s, 0))]
		print("  player %d back: %s -> %s" % [gone, now.slice(0, 2), then])
		t.check(then[0] + then[1] < now[0] + now[1], "player %d is back and nobody fights" % gone)
	# What a landed squad costs beside the same twelve men without a row (the same army work).
	var cost := []
	for row in [false, true]:
		var w := _guest()
		var s = w[0]
		var spot := NC._land(s, w[1], 60)
		if row:
			Drops.land(s, 1, 0, [_made(12)], spot)
		else:
			TF._troops(s, 12, spot.x, spot.y, 1)
		TF._steps(s, 300)
		var t0 := Time.get_ticks_usec()
		TF._steps(s, 3000)
		cost.append((Time.get_ticks_usec() - t0) / 3000)
	print("  us a tick: 12 men without a row %d, with one %d" % cost)

# --- 7. Food, their first order, a new town, unit 0 ------------------------------------------------------------------

func test_they_live_on_what_they_carry(t) -> void:
	var w := _guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var squads := [_made(6)]
	for f: Array in squads[0].food:
		f[1] = int(f[1]) / 3
		if String(f[0]) == "food":
			f[1] = 100
			t.check(int(f[2]) == 3000, "a squad carries three days: %d" % int(f[2]))
	var had := _food(squads)
	t.check(had.get("food", 0) == 100, "packs: %s" % str(had))
	Drops.land(s, 1, 0, squads, spot)
	var sq := int(s.army.squad[_row_men(s, 0)[0]])
	var P = s.army.supply
	t.check(_food([Manifest.squad_out(s, sq, [])]) == had, "nothing for free on the way down: %s of %s" % [str(_food([Manifest.squad_out(s, sq, [])])), str(had)])
	t.check(P.is_away(sq), "in the field from the first tick")
	TF._steps(s, 900)
	var half: int = P.amount(sq, "food", s.tick)
	_trip(t, s, "eating")
	TF._steps(s, 1000)
	print("  packs: 100, %d after 900 ticks, %d after 1960; hungry %d" % [half, P.amount(sq, "food", s.tick), int(s.army.squads.hungry[sq])])
	t.check(P.is_away(sq) and half >= 49 and half <= 51, "a day's food lasts a day: %d of 100 after 900 ticks" % half)
	t.check(P.amount(sq, "food", s.tick) == 0 and int(s.army.squads.hungry[sq]) == 1, "the packs are empty and they are hungry")
	_trip(t, s, "hungry")

	# What they rob and can eat fills the packs, never over the top; what nobody eats stays for the ship.
	var r: Dictionary = s.drops.rows[0]
	r["goods"] = [[Defs.Res.BREAD, 5], [0, 7]]
	Drops.eat(s, r)
	var got: int = P.amount(sq, "food", s.tick)
	var day: int = 6 * Drops.MEALS
	t.check(r.goods == [[0, 7]] and got == 5 * int(Defs.MEAL_VALUE[Defs.Res.BREAD]) * Drops.PACK_DAY / day, "five loaves: %d, goods %s" % [got, str(r.goods)])
	TF._steps(s, 90)
	t.check(int(s.army.squads.hungry[sq]) == 0, "fed")
	_trip(t, s, "fed")
	r["goods"] = [[Defs.Res.BREAD, 390]]
	Drops.eat(s, r)
	var full: int = P.amount(sq, "food", s.tick)
	t.check(full <= 3000 and full > 2000 and r.has("goods") and Manifest.goods_in(r) < 390, "full packs %d, %d loaves left" % [full, Manifest.goods_in(r)])
	var left := Manifest.goods_in(r)
	Drops.eat(s, r)
	t.check(Manifest.goods_in(r) == left, "nobody eats with full packs")

## They guard the place until told otherwise; a town still under its first protection can't be picked as a foe.
func test_first_order_and_a_new_town(t) -> void:
	var w := _guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	t.check(Drops.error(s, 1, spot.x, spot.y, 0) == Drops.E_SAFE and Drops.error(s, 1, spot.x, spot.y) == "", "a new town: '%s'" % Drops.error(s, 1, spot.x, spot.y, 0))
	_open(s, [0])
	t.check(Drops.error(s, 1, spot.x, spot.y, 0) == "", "no longer new: '%s'" % Drops.error(s, 1, spot.x, spot.y, 0))
	Drops.land(s, 1, 0, [_made(4), _made(4)], spot)
	var us := _row_men(s, 0)
	t.check(us.size() == 8 and us.all(func(u): return s.army.orders.pvp_intent(int(s.army.squad[u]))), "both squads guard the place")
	var foes: Array = _men(s, TF._troops(s, 6, spot.x + 2, spot.y, 0)[0])
	var h := _hp(s, foes)
	TF._steps(s, 120)
	t.check(_hp(s, foes) < h, "they defend it without a word from their player: %d -> %d" % [h, _hp(s, foes)])

## The first soldier on a planet has the number 0, and he is as good as any.
func test_unit_number_0(t) -> void:
	var w := _guest()
	var s = w[0]
	Drops.land(s, 1, 0, [_made(2)], NC._land(s, w[1], 60))
	t.check(_row_men(s, 0).has(0), "numbers %s" % str(_row_men(s, 0)))
	t.check(Drops.problem(JSON.parse_string(JSON.stringify(s.drops.to_dict()))) == "", "his save is fine")
	_trip(t, s, "man number 0")
	s.army.kill(0)
	t.check(not _row_men(s, 0).has(0) and _row_men(s, 0).size() == 1, "he falls like any other")

# --- 8. The day change -----------------------------------------------------------------------------------------------

static func _to_day(u, less := 0) -> void:
	R._steps(u, Defs.DAY_TICKS - int(u.tick) % Defs.DAY_TICKS - less)

func test_day_change_sends_home(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var squads := _whole_people([_made(3)])
	var near: Vector2i = s.player(0).colony.home if s.player(0).colony != null else Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
	var spot := NC._land(s, near, 60)
	R._steps(u, 10)
	t.check(Drops.land(s, 1, 0, squads.duplicate(true), spot, {"name": "Sam"}) == "", "they land")
	t.check(s.online(1), "he is in the game, on another planet")
	var sq := int(s.army.squad[_row_men(s, 0)[0]])
	Manifest.packs_in(s.army, sq, [["food", 0, 3000]], s.tick)
	s.drops.rows[0]["goods"] = [[Defs.Res.BREAD, 2], [0, 9]]
	_to_day(u, 1)
	t.check(Manifest.goods_in(s.drops.rows[0]) == 11, "not before the day change")
	u.step()
	t.check(s.drops.rows.size() == 1 and Manifest.goods_in(s.drops.rows[0]) == 9, "the day change: they ate, and stay for their first day")
	if s.drops.rows.size() != 1 or Manifest.goods_in(s.drops.rows[0]) != 9:
		return                              # (what follows reads that row)

	# A day later: what still holds them there, one by one.
	for m in s.drops.rows[0].men.values():
		m.down = int(m.down) - Defs.DAY_TICKS
	t.check(Drops.stranded(u, to, 0), "nothing holds them")
	var ship := OF._up(u, 1, to)
	t.check(not Drops.stranded(u, to, 0), "his ship is up there")
	ship.ph = Drops.Ships.Ph.WAY
	t.check(not Drops.stranded(u, to, 0), "his ship is on its way")
	ship.pid = 0
	t.check(Drops.stranded(u, to, 0), "somebody else's ship")
	u.fleet.rows.erase(ship)
	for f in [[5, 0, 0], [0, 50, 0], [0, 0, 50]]:
		var row := OF._row(to, 1, 0, f[0], int(u.tick) + f[1] if f[1] > 0 else 0)
		row.rest = int(u.tick) + f[2] if f[2] > 0 else 0
		u.orbit.rows.append(row)
		t.check(not Drops.stranded(u, to, 0), "the attack or the day after it still runs: %s" % str(f))
		row.by = 0
		row.foe = 1
		t.check(Drops.stranded(u, to, 0), "somebody else's attack: %s" % str(f))
		u.orbit.rows.erase(row)
	_to_day(u, 1)
	var n := _row_men(s, 0).size()
	var c = u.home.player(1).colony
	var had: int = 0 if c.mil == null else c.mil.sol.size()
	u.step()
	print("  day change: %d men on the planet, %d soldiers at home before, %d after" % [n, had, 0 if c.mil == null else c.mil.sol.size()])
	t.check(n == 3 and s.drops.is_empty() and s.relations.came == 0 and c.mil != null and c.mil.sol.size() == had + n, "the day change sends them home")
	if c.mil == null or not s.drops.is_empty():
		return
	var b := R._reload(u)
	t.check(String(b[0]) == "" and F._hash(b[1]) == F._hash(u), "saved there: '%s'" % b[0])

	# Out of the game for over five minutes: the next day change, though his ship is up there.
	R._steps(u, 10)
	Drops.land(s, 1, 0, squads.duplicate(true), spot)
	OF._up(u, 1, to)
	u.enqueue_net(Core._by(Commands.player_offline(u.tick, 1), -1))
	_to_day(u, 1)
	t.check(not s.online(1) and s.drops.rows.size() == 1, "he left; they wait")
	n = _row_men(s, 0).size()
	had = c.mil.sol.size()
	u.step()
	t.check(n > 0 and s.drops.is_empty() and c.mil.sol.size() == had + n, "gone home without him: %d and %d, %d" % [had, n, c.mil.sol.size()])
