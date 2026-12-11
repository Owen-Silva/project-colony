extends RefCounted
## Citizens phase 1 (CIT-HOOK + CIT-FAM, lane cit1): the real Sim with citizens on. A Normal (Chill) landing of 20 people
## in 6 families, no input at all, 30 game minutes on seeds 1-3: nobody starves, every family has a roof, the claims
## ledger holds at every check, and the households really chose (homes and food buildings were family-built).
## Plus the flag-off guard: a world landed with the flag off carries no citizens state at all.
## Long: run through cloudtest (tools/cloud_cit_integ.sh) or COLONY_CIT_INTEG=1; the suite runs the 1-seed smoke only.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const MINUTES := 30
const CHECK_EVERY := 300               # ledger check and samples every 10 s of game time

## crew_slots > 0 (lane cit-crew): Owen hires that many crew places at crew_pay meals at minute 1 (plan 4's first hour).
func _run(seed: int, minutes: int, keep: Array = [], crew_slots: int = 0, crew_pay: int = 0) -> Dictionary:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	if crew_slots > 0:
		s.enqueue({"type": "cit_crew", "tick": 1800, "slots": crew_slots, "pay": crew_pay})
	var crew_full_at := -1
	var crew_max := 0
	var end: int = minutes * 60 * Defs.TICK_RATE
	var ledger_bad := ""
	var max_hungry := 0
	var seen := {}
	var roofed := {}
	var housed_at := -1
	var us_sum := 0
	var us_worst := 0
	var us_worst_t := 0
	while s.tick < end:
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		us_sum += dt
		if dt > us_worst:
			us_worst = dt
			us_worst_t = s.tick
		if s.tick % CHECK_EVERY == 0:
			var e: String = s.colony.cit.check_ledger()
			if e != "" and ledger_bad == "":
				ledger_bad = "tick %d: %s" % [s.tick, e]
			var h := 0
			for a in s.colony.agents:
				if int(a.get("hun", 0)) > 0:
					h += 1
			max_hungry = maxi(max_hungry, h)
			var nc: int = s.colony.cit.crew_ids().size()
			crew_max = maxi(crew_max, nc)
			if crew_slots > 0 and crew_full_at < 0 and nc >= crew_slots:
				crew_full_at = s.tick
			if housed_at < 0 and _housed(s) == s.colony.agents.size():
				housed_at = s.tick
			for a in s.colony.agents:      # roof wait per person: first seen -> first seen with a roof
				var id := int(a.id)
				if not seen.has(id):
					seen[id] = s.tick
				if not roofed.has(id) and _has_roof(s, a):
					roofed[id] = s.tick
	var st: Dictionary = s.colony.cit.stats()
	var fed := 0
	for a in s.colony.agents:
		if int(a.get("hun", 0)) == 0:
			fed += 1
	var fam_built := 0
	var homes := 0
	for b in s.colony.buildings:
		if int(b.get("own", 0)) > 0 and b.done:
			fam_built += 1
			if DC.is_home(b.kind):
				homes += 1
	var wait_max := 0                  # longest roof wait of anyone (still waiting: counted to the end)
	for a in s.colony.agents:
		var id := int(a.id)
		wait_max = maxi(wait_max, int(roofed.get(id, s.tick)) - int(seen.get(id, s.tick)))
	var food := 0
	for r in Defs.FOOD_EAT_ORDER:
		food += int(s.colony.stock[r])
	return {"pop": s.colony.agents.size(), "fed": fed, "housed": _housed(s), "housed_at_min": housed_at / 1800 if housed_at >= 0 else -1,
		"deaths": int(st.get("deaths", 0)), "births": int(st.get("births", 0)), "arrivals": int(st.get("arrivals", 0)),
		"households": s.colony.cit.household_ids().size(), "homes": homes, "fam_built": fam_built,
		"max_hungry": max_hungry, "rations": int(st.get("rations", 0)), "food": food, "ledger": ledger_bad,
		"hash": s.state_hash(), "projects_done": int(st.get("projects_done", 0)),
		"step_us_avg": us_sum / maxi(1, end), "step_us_worst": us_worst, "worst_tick": us_worst_t,
		"roof_wait_max_min": wait_max / 1800, "crew": s.colony.cit.crew_ids().size(), "crew_max": crew_max,
		"crew_full_min": crew_full_at / 1800 if crew_full_at >= 0 else -1}

## People with a roof: their family's finished home, or a bed (sh) in a finished housing building.
static func _housed(s) -> int:
	var n := 0
	for a in s.colony.agents:
		if _has_roof(s, a):
			n += 1
	return n

static func _has_roof(s, a: Dictionary) -> bool:
	var b = s.colony.building(int(a.sh)) if int(a.sh) != 0 else null
	return s.colony.cit_host.home_of(a) != null or (b != null and b.done and int(Defs.bdef(b.kind).get("beds", 0)) > 0)

func _check(t, seed: int, r: Dictionary) -> void:
	print("CITINTEG seed %d: %s" % [seed, r])
	t.check(r.ledger == "", "seed %d: claims ledger: %s" % [seed, r.ledger])
	t.check(int(r.deaths) == 0, "seed %d: %d deaths" % [seed, int(r.deaths)])
	t.check(int(r.pop) >= 20, "seed %d: population %d (landed 20)" % [seed, int(r.pop)])
	# Housing gate (plan section 5: "every family is housed by minute 20"): nobody waits more than 20 game minutes
	# for a roof from landing or arrival (a settler who came in the last 20 minutes may still be waiting).
	t.check(int(r.roof_wait_max_min) <= 20, "seed %d: longest roof wait %d min (housed %d of %d)" % [seed,
		int(r.roof_wait_max_min), int(r.housed), int(r.pop)])
	t.check(int(r.housed) >= 20, "seed %d: the landing party is housed: %d" % [seed, int(r.housed)])
	t.check(int(r.fed) == int(r.pop), "seed %d: fed %d of %d" % [seed, int(r.fed), int(r.pop)])
	t.check(int(r.homes) >= 6, "seed %d: family homes %d (6 families)" % [seed, int(r.homes)])

## The long gate (plan section 7, CIT-HOOK): seeds 1-3, 30 game minutes each. Cloud only (COLONY_CIT_INTEG=1).
func test_citizens_integ_normal_30_minutes(t) -> void:
	if OS.get_environment("COLONY_CIT_INTEG") != "1":
		print("SKIP test_citizens_integ.gd:test_citizens_integ_normal_30_minutes (COLONY_CIT_INTEG=1 or tools/cloud_cit_integ.sh runs it)")
		return
	for seed in [1, 2, 3]:
		_check(t, seed, _run(seed, MINUTES))

## The same gate with a works crew of 3 at the default 5 meals hired at minute 1 (lane cit-crew): the crew fills, and
## taking adults off family work starves nobody and still houses everyone. Cloud only (COLONY_CIT_INTEG=1).
func test_citizens_integ_crew_30_minutes(t) -> void:
	if OS.get_environment("COLONY_CIT_INTEG") != "1":
		print("SKIP test_citizens_integ.gd:test_citizens_integ_crew_30_minutes (COLONY_CIT_INTEG=1 or tools/cloud_cit_integ.sh runs it)")
		return
	for seed in [1, 2, 3]:
		var r := _run(seed, MINUTES, [], 3, DC.CREW_PAY_DEFAULT)
		print("CITINTEG crew seed %d" % seed)
		_check(t, seed, r)
		t.check(int(r.crew_full_min) >= 0, "seed %d: 3 crew places at 5 meals filled: max %d" % [seed, int(r.crew_max)])

## Suite smoke: one seed, 8 game minutes: the landing party lands, the ledger holds, people eat, families plan.
func test_citizens_integ_smoke(t) -> void:
	var keep: Array = []
	var r := _run(2, 8, keep)
	print("CITINTEG smoke seed 2, 8 min: %s" % r)
	t.check(r.ledger == "", "claims ledger: %s" % r.ledger)
	t.check(int(r.deaths) == 0 and int(r.pop) >= 20, "pop %d deaths %d" % [int(r.pop), int(r.deaths)])
	t.check(int(r.households) == 6, "6 households: %d" % int(r.households))
	t.check(int(r.fam_built) >= 1, "families built something: %d" % int(r.fam_built))
	# CIT-FAM: a birth joins the parent's household; a migrant group founds one household together.
	var s = keep[0]
	var c = s.colony
	var parent: Dictionary = c.agents[0]
	var n_hh: int = c.cit.household_ids().size()
	s.families._birth(c, [int(c.tick), int(parent.sh), int(parent.id)])
	var kid: Dictionary = c.agents[c.agents.size() - 1]
	t.check(int(kid.id) != int(parent.id) and int(kid.get("hh", 0)) == int(parent.hh), "baby in the parent's household: %d vs %d" % [int(kid.get("hh", 0)), int(parent.hh)])
	t.check(c.cit.household_ids().size() == n_hh, "a birth makes no household")
	s.families.policy = "open"
	var before: int = c.agents.size()
	# lane cit-idle4: idle_mode bit 256 lets in only as many as there are public beds nobody needs (none in this
	# 8-minute town; tests/test_cit_idle4.gd covers it). The household founding is under test here: the old room rule.
	c.cit.idle_mode &= ~256
	var got: int = s.families.accept_migrants({"adults": 2, "children": 1, "elders": 0})
	c.cit.idle_mode |= 256
	var hhs := {}
	for i in range(before, c.agents.size()):
		hhs[int(c.agents[i].get("hh", 0))] = true
	t.check(got >= 2 and hhs.size() == 1 and not hhs.has(0), "migrants: %d arrived in %d household(s) %s" % [got, hhs.size(), hhs.keys()])
	t.check(c.cit.household_ids().size() == n_hh + 1, "the group founded one household: %d -> %d" % [n_hh, c.cit.household_ids().size()])
	t.check(c.cit.check_ledger() == "", "ledger after the arrivals: %s" % c.cit.check_ledger())

## Same seed, same game: two flag-on runs end in the same state hash.
func test_citizens_integ_replay(t) -> void:
	var a := _run(5, 3)
	var b := _run(5, 3)
	t.check(int(a.hash) == int(b.hash), "replay: %d vs %d" % [int(a.hash), int(b.hash)])

## Flag off (the default): no citizens objects, no new agent or building keys, the old 5-person landing.
func test_citizens_integ_flag_off_is_the_old_game(t) -> void:
	t.check(Sim.citizens_new_worlds == false, "the flag defaults off")
	var s = Sim.new()
	s.new_game(3)
	for _i in 600:
		s.step()
	t.check(s.colony.cit == null and s.colony.cit_host == null, "no citizens objects")
	t.check(s.colony.agents.size() == Defs.START_COLONISTS, "old landing party: %d" % s.colony.agents.size())
	var keys := false
	for a in s.colony.agents:
		keys = keys or a.has("hh") or a.has("gov")
	for b in s.colony.buildings:
		keys = keys or b.has("own")
	t.check(not keys, "no citizens keys on agents or buildings")
	var ck = s.to_dict().get("citizens")   # lane cit-bal: only the off marker (absent = an old save, adopted at load)
	t.check(typeof(ck) == TYPE_DICTIONARY and ck.size() == 1 and ck.has("off"), "citizens save key is the off marker: %s" % str(ck))

## Save and load with citizens on: same state hash, and the loaded game keeps running identically.
func test_citizens_integ_save_round_trip(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4)
	Sim.citizens_new_worlds = false
	for _i in 2400:
		s.step()
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.colony.cit != null, "citizens back on after load")
	t.check(s.state_hash() == s2.state_hash(), "same hash after load")
	for _i in 1200:
		s.step()
		s2.step()
	t.check(s.state_hash() == s2.state_hash(), "same hash 1200 ticks after load")
	t.check(s2.colony.cit.check_ledger() == "", "ledger after load: %s" % s2.colony.cit.check_ledger())
