extends RefCounted
## Probe for part 1 (goes again before the lane is done).
const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Weather = preload("res://sim/weather.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const Skies = preload("res://tests/sky.gd")
const TT = preload("res://tests/test_town_fight.gd")

func test_probe_defenders(t) -> void:
	for mode in ["old", "old night", "live", "live day calm", "live night calm", "live day storm"]:
		Skies.under(mode.begins_with("live"), func(_l): _defenders(t, mode))

func _defenders(t, mode: String) -> void:
	var w: Array = TT._walled(t)
	var s = w[0]
	var sid: int = w[2]
	var lay: Dictionary = s.civs.layout(sid)
	var c := TownFight._plaza_mid(lay)
	s.civs.life.civ[w[1]].ad = 4000000
	if mode.contains("night"):
		Skies.clock(s, Defs.NIGHT_START, c[0])
	elif mode.contains("day"):
		Skies.clock(s, 1800, c[0])
	if mode.contains("calm"):
		Weather.force(s, Weather.CLEAR, c[0], c[1], 100000, 0)
	if mode.contains("storm"):
		Weather.force(s, Weather.RAIN, c[0], c[1], 100000, 3)
	var far: Array = TT._troops(s, 12, w[3], w[4])
	for sq in far:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	TT._steps(s, 30 - s.tick % 30 + 1)
	var r: Dictionary = s.town_fight.rows[sid]
	var gate := {}
	for i in r.squads.size():
		if TownFight._dist(r.posts[2 * i], r.posts[2 * i + 1], c[0], c[1]) > TownFight.MEET_TILES:
			gate[r.squads[i]] = [r.posts[2 * i], r.posts[2 * i + 1]]
	TT._steps(s, 600)
	var guests: Array = TT._troops(s, 12, c[0], c[1])
	for sq in guests:
		s.army.squads.stance[sq] = AD.Stance.HOLD_FIRE
	var came := {}
	var sky := {}
	for i in 7000:
		s.step()
		for sq in guests:
			for u in s.army.squads.members[sq]:
				s.army.hp[u] = s.army.hpmax[u]
		if i % 30 == 0:
			var k := "%s kind %d level %d" % ["night" if s.is_night_at(c[0]) else "day", Weather.kind_at(s, c[0], c[1]), Weather.level_at(s, c[0], c[1])]
			sky[k] = int(sky.get(k, 0)) + 1
			for sq in gate:
				if not came.has(sq) and s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0:
					var at: Array = TT._lead(s, sq)
					if TownFight._dist(at[0], at[1], c[0], c[1]) <= TownFight.MEET_TILES:
						came[sq] = i
	var left := []
	for sq in gate:
		if not came.has(sq):
			left.append([sq, s.army.squads.is_live(sq), s.army.squads.size(sq) if s.army.squads.is_live(sq) else 0,
				TownFight._dist(gate[sq][0], gate[sq][1], c[0], c[1]), TT._lead(s, sq) if s.army.squads.is_live(sq) and s.army.squads.size(sq) > 0 else []])
	print("PROBE defenders %s: difficulty %d, %d gates, first there at %s, never %s, sky %s" % [mode, s.difficulty, gate.size(), came, left, sky])

func test_probe_charter(_t) -> void:
	for live in [false, true]:
		Skies.under(live, _charter)

func _charter(live: bool) -> void:
	var s = load("res://tests/test_citizens_charter.gd")._town(31)
	var c = s.colony
	var line := ""
	for i in Defs.DAY_TICKS + 1:
		if i % 1500 == 0:
			var n := 0
			for a in c.agents:
				n += int(int(a.b) != 0)
			line += " | t%d hour %d wx %d storm %s call %s: %d of %d" % [s.tick, Skies.hour(s), c.wx_cell & 31, c.storm_now, c.night_call, n, c.agents.size()]
		s.step()
	print("PROBE charter live=%s planet %d%s" % [live, s.day_time, line])
