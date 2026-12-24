extends RefCounted
## Lane orbit-3: soldiers who come down from orbit on a planet where their player may have no town.
## 1. a player with no town: his twelve men stand, march, fight, rout, hold a retreat order and die, with the world saved
##    and loaded on the way; he is knocked out, and on Hard he dies of it.
## 2. out of a town, down, up again and home: every man, his kit, his training and the food in the packs once.
## 3. who fights whom: the two of a pair and nobody else; at peace the tick either leaves; PvP off, a pact.
## 4. saved in the middle of the fight; nothing in the save while nobody is down.
## 5. what they rob waits for the ship; anti-air on the way down; left behind and sent home.
## 6. a player who is out of the game for 20,000 ticks loses nobody and nothing. What it costs.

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
const Galaxy = preload("res://sim/space/galaxy.gd")

const SEED := 424242

# --- Helpers -------------------------------------------------------------------------------------------------------

## Player 0 has a town, player 1 is here and has none: [sim, player 0's home].
static func _guest() -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var home: Vector2i = s.colony.home
	s.add_visitor("Sam", "Free Folk", 1, NC._land(s, home, 60))
	return [s, home]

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
	NC._round_trip(t, s, "on the march")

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
			NC._round_trip(t, s, "in the fight")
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
	NC._round_trip(t, s, "after the rout")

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
	NC._round_trip(t, s, "after the last man")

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

## Knocked out by a blow in the fight, not by the test; on Hard the next blow kills, and the row knows.
func test_knocked_out_and_dead(t) -> void:
	for hard in [false, true]:
		var w := _guest()
		var s = w[0]
		if hard:
			s.difficulty = Defs.Difficulty.HARD
			s._set_difficulty(Defs.Difficulty.HARD)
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
		NC._round_trip(t, s, "hard %s, after the fight" % hard)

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
	t.check(load_.squads == was, "landing does not write into the ship's load")
	var us := _row_men(s, 0)
	t.check(us.size() == 8 and s.relations.came_pair(0, 1), "8 men and a war: %d" % us.size())
	t.check(us.all(func(u): return Defs.tile_dist(_at(s, u), spot) <= Drops.RINGS * 2), "near the place")
	NC._round_trip(t, s, "just landed")
	TF._steps(s, 60)

	# Not in a fight, not somebody else's, not too many.
	var st0: int = s.army.state[us[0]]
	s.army.state[us[0]] = AD.St.FIGHT
	t.check(Drops.up_error(s, 1, 0) == Drops.E_FIGHT and Drops.lift(s, 1, 0).is_empty(), "fighting men stay")
	s.army.state[us[0]] = st0
	t.check(Drops.up_error(s, 0, 0) == Drops.E_ROW and Drops.up_error(s, 1, 1) == Drops.E_ROW and Drops.up_error(s, 1, -1) == Drops.E_ROW, "not yours")
	t.check(Drops.up_error(s, 1, 0, {"squads": [_made(12)]}) != "", "a full ship")

	# One falls, five go up, then the two left.
	var packs := Manifest.squad_out(s, int(s.army.squad[us[0]]), [])
	s.army.kill(us[0])
	t.check(_row_men(s, 0).size() == 7, "a dead man left the row")
	var full := _food([Manifest.squad_out(s, int(s.army.squad[us[1]]), [])])
	var first := Drops.lift(s, 1, 0, 5)
	t.check(Manifest.soldiers_in({"squads": first}) == 5 and _row_men(s, 0).size() == 2 and s.relations.came_pair(0, 1), "five up, two stay")
	var rest := _food(first)
	var stay := _food([Manifest.squad_out(s, int(s.army.squad[_row_men(s, 0)[0]]), [])])
	for id in full:
		t.check(int(rest.get(id, 0)) + int(stay.get(id, 0)) == full[id], "%s: %d aboard, %d with those who stay, %d before" % [id, int(rest.get(id, 0)), int(stay.get(id, 0)), full[id]])
	NC._round_trip(t, s, "two left behind")
	var second := Drops.lift(s, 1, 0)
	t.check(Manifest.soldiers_in({"squads": second}) == 2 and s.drops.is_empty() and s.relations.came == 0, "the last two take the row and the war with them")
	t.check(_alive(s, AD.player_faction(1)) == 0, "nobody is on the map and aboard at once")
	t.check(packs.food.size() == was[0].food.size(), "the packs")

	var up := {}
	t.check(Manifest.take_up(up, first) == "" and Manifest.take_up(up, second) == "" and Manifest.soldiers_in(up) == 7, "in = out + dead: %d" % Manifest.soldiers_in(up))
	t.check(Manifest.take_up(up, [_made(6)]) != "" and Manifest.soldiers_in(up) == 7, "six more do not fit")
	var m0: Dictionary = was[0].men[1]
	var m1: Dictionary = first[0].men[0]
	t.check(m1.cls == m0.cls and m1.kit == m0.kit and m1.ago == int(m0.ago) + 60 and m1.left == int(m0.left) - 60 and m1.who.a.id == m0.who.a.id, "he is who he was: %s" % str([m1.cls, m1.kit, m1.ago, m1.left]))
	t.check(first[0].lo == was[0].lo and first[0].form == was[0].form, "and stands as he stood")

	why = Manifest.put(a, 1, up, c.home, {}, Manifest.SURE | Manifest.ROOM)
	t.check(why == "" and c.mil != null and c.mil.sol.size() == 7, "home: '%s'" % why)
	t.check(c.population() == people - 1 or c.population() == people - 8, "the town counts them: %d, %d before" % [c.population(), people])
	SS._step(a, 800)
	t.check(c.mil.sol.values().all(func(r): return int(r[3]) == -1), "their training ends at home")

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
	NC._round_trip(t, s, "joined the town's army")

## The colonists behind made-up soldiers, as a town writes them.
static func _whole_people(squads: Array) -> Array:
	var a = SS._world(9103, true, true)
	SS._grow(a, 0, 16)
	var sq := SS._squad(a, 0, 1, 3, -1, [0, 1])
	var load_ := {}
	Manifest.lift(a, 0, {"squads": [sq]}, load_)
	for i in 3:
		squads[0].men[i].who = load_.squads[0].men[i].who
	return squads

# --- 3. Who fights whom ----------------------------------------------------------------------------------------------

static func _hp(s, us: Array) -> int:
	var n := 0
	for u: int in us:
		if s.army.is_live(u) and s.army.state[u] != AD.St.DOWNED:
			n += int(s.army.hp[u])
	return n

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
	var spot := NC._land(s, home, 60)
	Drops.land(s, 2, 0, [_made(12)], spot)
	var us := _row_men(s, 0)
	t.check(rel.can_damage(2, 0, s.tick) and rel.can_damage(0, 2, s.tick) and rel.can_rob(2, 0, s.tick), "the two fight")
	t.check(not rel.can_damage(2, 1, s.tick) and not rel.can_damage(1, 2, s.tick) and not rel.pair_war(1, 2, s.tick), "the third does not")

	# The third town's men stand among them.
	var third: Array = _men(s, TF._troops(s, 6, spot.x + 1, spot.y, 1)[0])
	_order(s, 2, int(s.army.squad[us[0]]), "engage", spot)
	var h0 := _hp(s, us)
	var h1 := _hp(s, third)
	TF._steps(s, 300)
	t.check(_hp(s, us) == h0 and _hp(s, third) == h1, "the third town was drawn in: %d of %d, %d of %d" % [_hp(s, us), h0, _hp(s, third), h1])

	# The foe's men do fight them.
	var foes: Array = _men(s, TF._troops(s, 12, spot.x - 2, spot.y, 0)[0])
	TF._steps(s, 90)
	t.check(_hp(s, us) < h0 and _hp(s, foes) > 0, "nobody was hurt")
	t.check(_hp(s, third) == h1, "the third was hurt")
	NC._round_trip(t, s, "three armies in one place")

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
		NC._round_trip(t, s, "player %d is out of the game" % pid)
		_online(s, pid, true)
		t.check(rel.pair_war(2, 0, s.tick), "player %d is back: it goes on" % pid)
	var z := _hp(s, us) + _hp(s, foes)
	TF._steps(s, 90)
	t.check(_hp(s, us) + _hp(s, foes) < z, "nobody fights after both came back")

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
			var h := _hp(s, us)
			TF._steps(s, 120)
			t.check(_hp(s, us) == h and _row_men(s, 0).size() == 4 and _hp(s, foes) > 0, "hurt while their player is away")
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
		t.check(rel.came == 0 and not rel.pair_war(0, 1, s.tick) and not rel.pair_war(1, 0, s.tick), "%s: the war is over" % way)
		t.check(_row_men(s, 0).size() == 4 and Drops.up_error(s, 1, 0) == "", "%s: they wait for the ship" % way)
		NC._round_trip(t, s, way)

# --- 4. Saves --------------------------------------------------------------------------------------------------------

func test_saved_in_the_fight(t) -> void:
	var w := _guest()
	var s = w[0]
	_open(s, [0])
	var bare: Dictionary = JSON.parse_string(SS.SaveSystem.to_json(s, 1))
	t.check(not JSON.stringify(bare).contains("\"drops\"") and not JSON.stringify(bare).contains("\"came\""), "nobody down: nothing in the save")
	var spot := NC._land(s, w[1], 60)
	Drops.land(s, 1, 0, [_made(8)], spot)
	TF._troops(s, 8, spot.x + 2, spot.y, 0)
	_order(s, 1, int(s.army.squad[_row_men(s, 0)[0]]), "engage", spot)
	for i in 6:
		TF._steps(s, 20)
		NC._round_trip(t, s, "fight, %d ticks in" % ((i + 1) * 20 + i * 60))
	var good: Dictionary = s.drops.to_dict() if not s.drops.is_empty() else {}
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
	NC._round_trip(t, s, "with robbed goods")
	var load_ := {"goods": [[0, 390]]}
	var up := Drops.lift(s, 1, 0)
	t.check(Manifest.take_up(load_, up) == "" and Manifest.goods_in(load_) == 400 and Manifest.soldiers_in(load_) == 12, "aboard: %d goods, %d men" % [Manifest.goods_in(load_), Manifest.soldiers_in(load_)])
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
		_online(s, gone, false)
		Drops.land(s, 1, 0, [_made(12)], at)
		_order(s, 1, int(s.army.squad[_row_men(s, 0)[0]]), "engage", at)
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
