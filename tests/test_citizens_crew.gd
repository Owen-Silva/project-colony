extends RefCounted
## Citizens works crew (lane cit-crew): the real Sim with citizens on, a Normal (Chill) landing of 20 people in 6
## families with the landing's public food. Owen hires 3 crew places at minute 1 and the families decide: at the
## default 5 meals a day the places fill within a few game minutes; at 1 meal a day only adults with nothing better to
## do take them (the plan's "spare hands"), so they fill slowly or not at all. Pay leaves the public food at sunrise;
## nobody goes hungry because a family member took the crew job.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const CHECK_EVERY := 300               # samples every 10 s of game time
const HIRE_TICK := 1800                # minute 1 (plan 4: Owen hires a crew of 3 at 1:00-3:00)

## A crew-hire run: `slots` places at `pay` meals from HIRE_TICK. Returns when the places filled, the crew over time
## and what the public paid.
func _run(seed: int, minutes: int, slots: int, pay: int, keep: Array = []) -> Dictionary:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	s.enqueue({"type": "cit_crew", "tick": HIRE_TICK, "slots": slots, "pay": pay})
	var end: int = minutes * 60 * Defs.TICK_RATE
	var filled_at := -1
	var crew_max := 0
	var crew_min_after := 999
	var per_min := []
	var max_hungry := 0
	var max_hungry_crew_fam := 0
	var paid_days := 0
	var paid_ok := true
	var paid_meals := 0
	while s.tick < end:
		var cit = s.colony.cit
		var pd0: int = cit.gov.pay_day
		var pf0 := _pub_food(s)
		var n0: int = cit.crew_ids().size()
		s.step()
		if cit.gov.pay_day != pd0 and n0 > 0 and cit.gov.crew_pay > 0:
			# sunrise: the crew's pay left the public food (what the public could cover)
			paid_days += 1
			var drop: int = pf0 - _pub_food(s)
			paid_meals += drop
			if drop < mini(pf0, n0 * cit.gov.crew_pay):
				paid_ok = false
		if s.tick % CHECK_EVERY == 0:
			var n: int = cit.crew_ids().size()
			crew_max = maxi(crew_max, n)
			if s.tick > HIRE_TICK + 3600:
				crew_min_after = mini(crew_min_after, n)
			if filled_at < 0 and n >= slots:
				filled_at = s.tick
			if s.tick % 1800 == 0:
				per_min.append(n)
			var h := 0
			var hc := 0
			var crew_fams := {}
			for aid in cit.crew_ids():
				crew_fams[cit.household_of(aid)] = true
			for a in s.colony.agents:
				if int(a.get("hun", 0)) > 0:
					h += 1
					if crew_fams.has(int(a.get("hh", 0))):
						hc += 1
			max_hungry = maxi(max_hungry, h)
			max_hungry_crew_fam = maxi(max_hungry_crew_fam, hc)
	var st: Dictionary = s.colony.cit.stats()
	var fed := 0
	for a in s.colony.agents:
		if int(a.get("hun", 0)) == 0:
			fed += 1
	return {"pop": s.colony.agents.size(), "fed": fed, "deaths": int(st.get("deaths", 0)),
		"filled_at_s": filled_at / Defs.TICK_RATE if filled_at >= 0 else -1, "crew_max": crew_max,
		"crew_min_after": crew_min_after if crew_min_after < 999 else -1, "per_min": per_min,
		"crew_end": s.colony.cit.crew_ids().size(), "max_hungry": max_hungry,
		"max_hungry_crew_fam": max_hungry_crew_fam, "paid_days": paid_days, "paid_meals": paid_meals, "paid_ok": paid_ok,
		"pub_food": _pub_food(s), "ledger": s.colony.cit.check_ledger(), "hash": s.state_hash()}

func _pub_food(s) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(s.colony.cit.pub[r])
	return n

## Probe (CIT_CREW_PROBE=1): the per-person crew scoring over 10 game minutes on seed 1 (prints CREWDBG lines from
## choices.gd while the debug flag is on).
func test_citizens_crew_probe(t) -> void:
	if OS.get_environment("CIT_CREW_PROBE") != "1":
		print("SKIP test_citizens_crew.gd:test_citizens_crew_probe (CIT_CREW_PROBE=1)")
		return
	for seed in [1, 2, 3]:
		for pay in [5, 1]:
			var r := _run(seed, 12, 3, pay)
			print("CITCREW probe seed %d pay %d: %s" % [seed, pay, r])
	t.check(true, "probe")
