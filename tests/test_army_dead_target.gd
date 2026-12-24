extends RefCounted
## A man who fell stays the target of a chaser until that man's next think. His row is free by then and no save holds
## where he lay, so nothing may read his place: a loaded world must turn a squad's front as the running one does.

const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const D = preload("res://tests/test_orbit_drops.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const TF = preload("res://tests/test_town_fight.gd")
const SS = preload("res://tests/test_space_ship.gd")

func test_front_after_the_target_fell(t) -> void:
	var w := D._guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var men: Array = D._men(s, TF._troops(s, 4, spot.x, spot.y, 1)[0])
	var sq := D._bandits(s, 12, spot)
	TF._steps(s, 40)
	var a = s.army
	var dead: int = men[0]
	a.kill(dead)
	t.check(not a.is_live(dead), "he is dead")
	var on := 0
	for u: int in D._men(s, sq):
		if a.state[u] == AD.St.FIGHT:
			a.release_target(u)
			a.target[u] = dead
			on += 1
	t.check(on > 0, "nobody was fighting")
	var q = Sim.new()
	t.check(String(SS.SaveSystem.from_json(SS.SaveSystem.to_json(s, 1), q)) == "", "it loads")
	t.check(D._apart(s, q) == "", "the same after the load: %s" % D._apart(s, q))
	a._squad_front(sq)
	q.army._squad_front(sq)
	print("  %d men after a dead one: front %d and %d, span %d and %d" % [on, a.squads.front[sq], q.army.squads.front[sq], a.squads.span[sq], q.army.squads.span[sq]])
	t.check(D._apart(s, q) == "", "a second later: %s" % D._apart(s, q))
	t.check(a.squads.span[sq] == -1 and a.squads.flank[sq] == 0, "a squad that fights nobody has a line")

## A landing sets a man down on the tile where a foe stands. Whose tile it is must follow from who stands there: it used
## to stay with whoever came first, also after he fell, so his foes stood stuck round an empty tile until a load.
func test_two_sides_on_one_tile(t) -> void:
	var w := D._guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var man: int = D._men(s, TF._troops(s, 1, spot.x, spot.y, 1)[0])[0]
	var them: Array = D._men(s, D._bandits(s, 3, spot))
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
	var w := D._guest()
	var s = w[0]
	var spot := NC._land(s, w[1], 60)
	var man: int = D._men(s, TF._troops(s, 1, spot.x, spot.y, 1)[0])[0]
	var them: Array = D._men(s, D._bandits(s, 3, spot))
	s.army.kill(man)
	t.check(TF._copy(s).army.occ == s.army.occ, "the same tiles taken after a load")
	t.check(s.army._enter(them[1], spot.x * AD.SUB + AD.SUB / 2, spot.y * AD.SUB + AD.SUB / 2), "his foe steps onto the tile")
