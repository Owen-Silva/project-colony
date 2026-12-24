extends RefCounted
## Lane orbit-3: soldiers who come down from orbit on a planet where their player may have no town.
## 1. a player with no town: his twelve men stand, march, fight, rout, hold a retreat order and die, with the world saved
##    and loaded on the way.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")
const Commands = preload("res://sim/commands.gd")
const Core = preload("res://tests/test_mp_core.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const TF = preload("res://tests/test_town_fight.gd")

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
