extends RefCounted
## Probe for part 1 (goes again before the lane is done).
const Defs = preload("res://sim/defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Skies = preload("res://tests/sky.gd")
const FT = preload("res://tests/test_first_turn.gd")
const MC = preload("res://tests/test_mp_creatures.gd")
const TT = preload("res://tests/test_town_fight.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const AD = preload("res://sim/army/army_defs.gd")

## Defenders: what the two squads that never come back do on a live day.
func test_probe_stay(t) -> void:
	for live in [false, true]:
		Skies.under(live, func(_l): _stay(t, live))

func _stay(t, live: bool) -> void:
	var w: Array = TT._walled(t)
	var s = w[0]
	var sid: int = w[2]
	var c := TownFight._plaza_mid(s.civs.layout(sid))
	s.civs.life.civ[w[1]].ad = 4000000
	Skies.clock(s, 1800, c[0])
	Skies.calm(s, 6000)
	print("PROBE5 live=%s calm: storm %s" % [live, Skies.stormy(s)])
	var far: Array = TT._troops(s, 12, w[3], w[4])
	for sq in far:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	TT._steps(s, 631 - s.tick % 30)
	var r: Dictionary = s.town_fight.rows[sid]
	print("PROBE stay live=%s: plaza %s, far men at %s, rally %d, sight pct %s" % [live, c, [w[3], w[4]], r.rally, [s.army.get("_sun_sight_n"), s.army.get("_sun_hit_n")]])
	var guests: Array = TT._troops(s, 12, c[0], c[1])
	for sq in guests:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	var S2 = s.army.squads
	var hurt := 0
	for i in 1801:
		if i % 300 == 0 or i == 30:
			var line := ""
			for j in r.squads.size():
				var sq: int = r.squads[j]
				if sq in [12, 14, 13] and S2.is_live(sq) and S2.size(sq) > 0:
					var u: int = S2.leader[sq] if S2.leader[sq] >= 0 else S2.members[sq][0]
					var f: int = s.army.target[u] if s.army.get("target") != null else -9
					line += " | sq %d men %d at %s post %s op %s stance %s state %s foe %s at %s goal %s wavers %s" % [sq, S2.size(sq), TT._lead(s, sq), [r.posts[2 * j], r.posts[2 * j + 1]],
						S2.op[sq] if S2.get("op") != null else "?", S2.stance[sq], s.army.state[u], f, [s.army.x[f] / AD.SUB, s.army.y[f] / AD.SUB] if f >= 0 else [], [s.army.gx[u] / AD.SUB, s.army.gy[u] / AD.SUB], s.army._wavers(u)]
			print("PROBE stay live=%s t%d rally %d%s" % [live, i, r.rally, line])
		if i in [30, 60, 90, 120, 150, 300, 900, 1800]:
			var A = s.army
			for sq in r.squads:
				if S2.is_live(sq) and S2.size(sq) > 0:
					var u: int = S2.leader[sq] if S2.leader[sq] >= 0 else S2.members[sq][0]
					var f: int = A.target[u]
					var out := []
					for m in S2.members[sq]:
						out.append([A.target[m], A.state[m], A.stand[m], A.wait_t[m] - s.tick])
					print("PROBE2 live=%s t%d sq %d type %s ranged %s rng %d reach %d sight %d pct %s dist_foe %d dist_plaza %d men %s" % [live, i, sq, A.kind[u],
						(A.flags[u] & AD.F_RANGED) != 0, A.rng[u] / AD.SUB, A.reach_of(u, A.elev[f]) / AD.SUB if f >= 0 else -1, A.sight[u] / AD.SUB, [A.env_sight_pct, A.env_sun, A.env_wx, A.sun_sight(A.x[u]), A.wx_sight(A.x[u], A.y[u]) if A.env_wx else -1],
						TownFight._dist(A.x[f] / AD.SUB, A.y[f] / AD.SUB, A.x[u] / AD.SUB, A.y[u] / AD.SUB) if f >= 0 else -1, TownFight._dist(TT._lead(s, sq)[0], TT._lead(s, sq)[1], c[0], c[1]), out])
		s.step()
		for sq in guests:
			for u in S2.members[sq]:
				hurt += s.army.hpmax[u] - s.army.hp[u]
				s.army.hp[u] = s.army.hpmax[u]
	for sq in [12, 14]:
		for u in S2.members[sq]:
			print("PROBE5 live=%s sq %d man %d fired at tick %d of %d, at a guest %s, shoots %s" % [live, sq, u, s.army.fired[u], s.tick, s.army.target[u] >= 0 and guests.has(s.army.squad[s.army.target[u]]), TT._shoots(s, sq, guests, s.tick - 1800)])
	print("PROBE2 live=%s guests lost %d hp in all" % [live, hurt])
