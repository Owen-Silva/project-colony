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
## and what the public paid. Lane cit-idle r2: `depots` finished public storage depots placed by the crate once the
## landing party is in (room for the families' gathering, so their goods are not marked dry for a full store);
## `dry_all`: at HIRE_TICK every family's commons goods are marked dry for the whole run (nothing to gather).
func _run(seed: int, minutes: int, slots: int, pay: int, keep: Array = [], depots: int = 0,
		dry_all: bool = false) -> Dictionary:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	# Lane cit-progress: new worlds open with START_CREW places; these runs measure a hire from an empty crew.
	s.enqueue({"type": "cit_crew", "tick": 0, "slots": 0, "pay": DC.CREW_PAY_DEFAULT})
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
	var placed := 0
	var dry_at_hire := -1
	while s.tick < end:
		var cit = s.colony.cit
		if placed < depots and not cit.household_ids().is_empty():
			placed += 1 if _place_done(s, "storage") > 0 else depots
		if s.tick == HIRE_TICK:
			if dry_all:
				for hid in cit.household_ids():
					for k in DC.COMMONS.size():
						cit.mark_dry(int(hid), int(DC.COMMONS[k][0]), end, true)
			dry_at_hire = cit._dry.size()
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
		"pub_food": _pub_food(s), "ledger": s.colony.cit.check_ledger(), "hash": s.state_hash(), "placed": placed,
		"dry_at_hire": dry_at_hire, "cap": s.colony.capacity(), "free": s.colony.storage_free()}

## A finished building of `kind` on the first free spot near the crate (owner public); its id (0 = none found).
func _place_done(s, kind: String) -> int:
	var c = s.colony
	for off: Vector2i in c._rings(16):
		if maxi(absi(off.x), absi(off.y)) < 2:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0

func _pub_food(s) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(s.colony.cit.pub[r])
	return n

## The default wage fills the crew: 3 places at 5 meals, hired at minute 1, are full by minute 6 (seed 1); the pay
## leaves the public food at sunrise; the families that gave a member stay fed; the ledger holds.
func test_citizens_crew_default_pay_fills(t) -> void:
	var r := _run(1, 11, 3, DC.CREW_PAY_DEFAULT)     # past the first sunrise (minute 10)
	print("CITCREW pay %d seed 1, 11 min: %s" % [DC.CREW_PAY_DEFAULT, r])
	t.check(int(r.filled_at_s) >= 0 and int(r.filled_at_s) <= 6 * 60, "3 places at 5 meals full by minute 6: %ds %s" % [
		int(r.filled_at_s), r.per_min])
	t.check(int(r.paid_days) >= 1 and bool(r.paid_ok) and int(r.paid_meals) >= DC.CREW_PAY_DEFAULT,
		"sunrise pay from the public food: %d days, %d meals, ok %s" % [int(r.paid_days), int(r.paid_meals), r.paid_ok])
	t.check(int(r.max_hungry_crew_fam) == 0 and int(r.deaths) == 0 and int(r.fed) == int(r.pop),
		"nobody hungry for the crew: crew families hungry %d, fed %d of %d, deaths %d" % [int(r.max_hungry_crew_fam),
		int(r.fed), int(r.pop), int(r.deaths)])
	t.check(r.ledger == "", "claims ledger: %s" % r.ledger)

## A token wage of 1 meal a day: nobody leaves work worth more for it (the plan's "No volunteers at 1 meal a day").
## Lane cit-idle r2 (lead, decision C): the families must have real work, so the town gets room to store what they
## gather (two public depots: on round 1 seed 1's families had their gathered goods marked dry by minute 1, which left
## the crew as their only work). With real work, nobody volunteers at 1 meal.
func test_citizens_crew_token_pay_stays_empty(t) -> void:
	var r := _run(1, 8, 3, 1, [], 2)
	print("CITCREW pay 1 seed 1, 8 min, 2 depots: %s" % r)
	t.check(int(r.placed) == 2, "two public depots placed: %d (storage %d, free %d)" % [int(r.placed), int(r.cap),
		int(r.free)])
	t.check(int(r.crew_max) == 0, "1 meal a day with real work: crew stays empty: max %d %s (dry marks at hire %d)" % [
		int(r.crew_max), r.per_min, int(r.dry_at_hire)])

## Lane cit-idle r2 (lead, decision C): a family whose goods are all dry (nothing it can gather or store) may take 1 meal
## a day on the crew: some work beats none. Every family's commons goods are marked dry at the hire: the places fill.
func test_citizens_crew_token_pay_all_dry_volunteers(t) -> void:
	var r := _run(1, 8, 3, 1, [], 0, true)
	print("CITCREW pay 1 seed 1, 8 min, all dry: %s" % r)
	t.check(int(r.crew_max) >= 1, "1 meal a day, every good dry: someone volunteers: max %d %s" % [int(r.crew_max),
		r.per_min])
	t.check(int(r.max_hungry_crew_fam) == 0 and int(r.deaths) == 0, "nobody hungry for the crew: %d, deaths %d" % [
		int(r.max_hungry_crew_fam), int(r.deaths)])

## The scoring itself (choices._crew_value): no public food, no pay counted; the posted pay is capped by the public
## food over the crew; a meal of pay counts at least at its base value; a short family values it at its food value;
## 1 meal a day is worth no more than a comfortable family's ask.
func test_citizens_crew_value_units(t) -> void:
	var keep: Array = []
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	keep.append(s)
	s.new_game(1)
	Sim.citizens_new_worlds = false
	var cit = s.colony.cit
	while cit.household_ids().size() == 0 and s.tick < 600:   # the landing party arrives
		s.step()
	var ch = cit.ch
	var hid: int = cit.household_ids()[0]
	cit.apply_command({"type": "cit_crew", "slots": 3, "pay": 5})
	ch.value_snapshot(cit, hid)
	ch._c = cit
	var base: int = int(DC.BASE_VP[Defs.Res.FOOD])
	var pf := _pub_food_now(cit)
	t.check(pf >= 15 and ch._crew_pay_can(false) == 5, "public food %d pays 5: %d" % [pf, ch._crew_pay_can(false)])
	var vf: int = ch.v[Defs.Res.FOOD]
	var val: int = ch._crew_value(false)
	t.check(val >= 5 * base - DC.CREW_ASK_MEALS * base and val == 5 * maxi(vf, base) - DC.CREW_ASK_MEALS * base
		* (cit.hh.get_sat(hid, DC.Tier.FOOD) + cit.hh.get_sat(hid, DC.Tier.SHELTER) + cit.hh.get_sat(hid, DC.Tier.WARMTH))
		/ 3 / DC.BP, "5 meals at max(v food %d, base %d) less the ask: %d" % [vf, base, val])
	cit.gov.crew_pay = 1
	for k in [DC.Tier.FOOD, DC.Tier.SHELTER, DC.Tier.WARMTH]:
		cit.hh.set_sat(hid, k, DC.BP)
	ch.v[Defs.Res.FOOD] = 0                 # a family with its keep full
	t.check(ch._crew_value(false) == 0, "1 meal to a comfortable family: %d" % ch._crew_value(false))
	cit.gov.crew_pay = 5
	for r in Defs.FOOD_EAT_ORDER:            # the public food goes to the family (value moves, stock stays)
		var n: int = int(cit.pub[r])
		if n > 0:
			cit.transfer(0, hid, r, n)
	t.check(ch._crew_pay_can(false) == 0 and ch._crew_value(false) == 0, "no public food, no pay: %d" %
		ch._crew_value(false))
	ch._c = null

func _pub_food_now(cit) -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += int(cit.pub[r])
	return n

## Probe (CIT_CREW_PROBE=1): seeds 1-3 at 5 and 1 meals for 12 game minutes, the per-minute crew size.
func test_citizens_crew_probe(t) -> void:
	if OS.get_environment("CIT_CREW_PROBE") != "1":
		print("SKIP test_citizens_crew.gd:test_citizens_crew_probe (CIT_CREW_PROBE=1)")
		return
	for seed in [1, 2, 3]:
		for pay in [5, 1]:
			var r := _run(seed, 12, 3, pay)
			print("CITCREW probe seed %d pay %d: %s" % [seed, pay, r])
	t.check(true, "probe")
