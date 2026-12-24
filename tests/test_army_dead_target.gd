extends RefCounted
## A man who fell stays the target of a chaser until that man's next think. His row is free by then and no save holds
## where he lay, so nothing may read his place: a loaded world must turn a squad's front as the running one does.

const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const TF = preload("res://tests/test_town_fight.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const SEED := 424242

## [sim, home] of a new world. The fights stand on free ground 60 tiles from home.
static func _new() -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	return [s, s.colony.home]

static func _land(s, at: Vector2i, dx: int) -> Vector2i:
	return s.find_landing(posmod(at.x + dx, Defs.WORLD_W), at.y)

static func _men(s, sq: int) -> Array:
	return Array(s.army.squads.members[sq]) if s.army.squads.is_live(sq) else []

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

## What differs between two armies, "" = nothing.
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

func test_front_after_the_target_fell(t) -> void:
	var w := _new()
	var s = w[0]
	var spot := _land(s, w[1], 60)
	var men: Array = _men(s, TF._troops(s, 4, spot.x, spot.y)[0])
	var sq := _bandits(s, 12, spot)
	TF._steps(s, 40)
	var a = s.army
	var dead: int = men[0]
	a.kill(dead)
	t.check(not a.is_live(dead), "he is dead")
	var on := 0
	for u: int in _men(s, sq):
		if a.state[u] == AD.St.FIGHT:
			a.release_target(u)
			a.target[u] = dead
			on += 1
	t.check(on > 0, "nobody was fighting")
	var q = Sim.new()
	t.check(String(SaveSystem.from_json(SaveSystem.to_json(s, 1), q)) == "", "it loads")
	t.check(_apart(s, q) == "", "the same after the load: %s" % _apart(s, q))
	a._squad_front(sq)
	q.army._squad_front(sq)
	print("  %d men after a dead one: front %d and %d, span %d and %d" % [on, a.squads.front[sq], q.army.squads.front[sq], a.squads.span[sq], q.army.squads.span[sq]])
	t.check(_apart(s, q) == "", "a second later: %s" % _apart(s, q))
	t.check(a.squads.span[sq] == -1 and a.squads.flank[sq] == 0, "a squad that fights nobody has a line")

## A landing sets a man down on the tile where a foe stands. Whose tile it is must follow from who stands there: it used
## to stay with whoever came first, also after he fell, so his foes stood stuck round an empty tile until a load.
func test_two_sides_on_one_tile(t) -> void:
	var w := _new()
	var s = w[0]
	# a man of the second player: the tile counts as the lower faction number's, so the bandits' while they stand on it
	t.check(s.add_player("Sam", "Free Folk", 1, _land(s, w[1], 60)) != null, "a second player lands")
	var spot := _land(s, w[1], 120)
	var man: int = _men(s, TF._troops(s, 1, spot.x, spot.y, 1)[0])[0]
	var them: Array = _men(s, _bandits(s, 3, spot))
	var a = s.army
	var k := Defs.tkey(spot.x, spot.y)
	var bandit := AD.Faction.BANDIT + 1
	t.check(int(a.tk[man]) == k and int(a.tk[them[0]]) == k, "both stand on one tile")
	t.check(int(a.occ[k]) == ((bandit << 16) | 2) and TF._copy(s).army.occ == a.occ, "two men, as after a load: %d" % int(a.occ[k]))
	var cx := spot.x * AD.SUB + AD.SUB / 2
	var cy := spot.y * AD.SUB + AD.SUB / 2
	var beside := Vector2i(int(a.x[them[1]]), int(a.y[them[1]]))
	t.check(a._enter(them[0], beside.x, beside.y), "one steps off")
	t.check(int(a.occ[k]) == ((int(a.faction[man]) + 1) << 16 | 1) and a._mix.is_empty(), "now it is the man's: %d" % int(a.occ[k]))
	t.check(TF._copy(s).army.occ == a.occ, "as after a load, one side left")
	t.check(not a._enter(them[0], cx, cy), "and closed to his foes")
	a._occ_inc(k, AD.Faction.BANDIT)         # he is set down there once more
	a._occ_dec(int(a.tk[them[0]]), AD.Faction.BANDIT)
	a.x[them[0]] = cx
	a.y[them[0]] = cy
	a.tk[them[0]] = k
	t.check(a._enter(them[1], cx, cy) and int(a.occ[k]) == ((bandit << 16) | 3), "a second one steps onto a tile of two sides: %d" % int(a.occ[k]))
	t.check(TF._copy(s).army.occ == a.occ, "three men, as after a load")
	a.kill(man)
	t.check(int(a.occ[k]) == ((bandit << 16) | 2) and a._mix.is_empty(), "the man fell, the tile is theirs: %d" % int(a.occ[k]))
	t.check(TF._copy(s).army.occ == a.occ, "as after a load, the man dead")
	a.kill(them[0])
	a.kill(them[1])
	t.check(not a.occ.has(k), "nobody there")

## The first one there falls: his foes may step onto the tile at once.
func test_the_first_one_there_falls(t) -> void:
	var w := _new()
	var s = w[0]
	var spot := _land(s, w[1], 60)
	var man: int = _men(s, TF._troops(s, 1, spot.x, spot.y)[0])[0]
	var them: Array = _men(s, _bandits(s, 3, spot))
	s.army.kill(man)
	t.check(TF._copy(s).army.occ == s.army.occ, "the same tiles taken after a load")
	t.check(s.army._enter(them[1], spot.x * AD.SUB + AD.SUB / 2, spot.y * AD.SUB + AD.SUB / 2), "his foe steps onto the tile")
