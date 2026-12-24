extends RefCounted
## A man who fell stays the target of a chaser until that man's next think. His row is free by then and no save holds
## where he lay, so nothing may read his place: a loaded world must turn a squad's front as the running one does.

const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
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
