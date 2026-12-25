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

## Where a loaded two-player world parts from its host: hard = the difficulty written into the sim only (as the test
## does), level = written everywhere (as the game does); hand = the clock moved by hand, walk = played until dusk.
func test_probe_night(t) -> void:
	for live in [false, true]:
		for mode in ["hard hand bare", "hard hand", "level hand", "level walk"]:
			for sd in [424242, 7]:
				Skies.under(live, func(_l): _night(t, live, mode, sd))

func _night(t, live: bool, mode: String, sd: int) -> void:
	var r: Array = MC._duo(t, sd)
	var s = r[0]
	var d0: Array = [s.difficulty, s.players[0].colony.difficulty, s.players[1].colony.difficulty]
	if mode.contains("bare"):
		s.creatures.raids = null
	if mode.contains("level"):
		TT._level(s, s.difficulty)
	if mode.contains("hand"):
		Skies.clock(s, Defs.NIGHT_START - 600)
	else:
		while Skies.hour(s) < Defs.NIGHT_START - 600:
			s.step()
	var n: int = Defs.DAY_TICKS - Defs.NIGHT_START + 1800
	for i in n / 2:
		if i == n / 3:
			s.set_present(1, false)
		s.step()
	var l = FT._load(SaveSystem.to_json(s, 1))
	if mode.contains("bare"):
		l.creatures.raids = null
	var parted := ""
	for i in range(n / 2, n):
		if i == 2 * n / 3:
			s.set_present(1, true)
			l.set_present(1, true)
		s.step()
		l.step()
		if s.state_hash() != l.state_hash():
			parted = "%d ticks after the load: %s" % [i - n / 2, FT._apart(s, l)]
			break
	print("PROBE night live=%s %s seed %d: difficulty sim/colonies %s, loaded colonies %s; %s" % [live, mode, sd, d0,
		[l.players[0].colony.difficulty, l.players[1].colony.difficulty], "the same to the end" if parted == "" else "PARTED " + parted])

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
		s.step()
		for sq in guests:
			for u in S2.members[sq]:
				s.army.hp[u] = s.army.hpmax[u]
