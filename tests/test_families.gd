extends RefCounted
## Lane families: ages, children, old age, migrants (sim/families.gd + its hooks in colony.gd / sim.gd).
## Most tests drive only the families pass (colony.tick advanced by hand, families.step once a "second"),
## so whole game days run in milliseconds; the save tests run the real Sim.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Families = preload("res://sim/families.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const R = Defs.Res

func _sim(seed: int):
	var s = Sim.new()
	s.new_game(seed)
	return s

## A finished building of `kind` on the first free spot near the crate; its id (0 = none found).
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

## Only the families pass: `days` game days, one families.step per 30 ticks (as in Sim.step).
func _days(s, days: int) -> void:
	var c = s.colony
	for i in days * (Defs.DAY_TICKS / 30):
		c.tick += 30
		s.families.step(c)

## A home of `kind` with `adults` of the landing colonists living in it and `food` plain food in store.
func _nursery(seed: int, kind: String = "stone_house", adults: int = 4, food: int = 3000) -> Array:
	var s = _sim(seed)
	var c = s.colony
	var hid := _place_done(s, kind)
	var n := 0
	for a in c.agents:
		a.sh = hid if n < adults else 0
		n += 1
	c._beds_tick = -1
	c.stock[R.FOOD] = food
	c.hunger = 0
	return [s, hid]

func _has_event(s, part: String) -> bool:
	for e in s.events:
		if String(e).contains(part):
			return true
	return false

func _ages(c) -> Array:
	var out: Array = []
	for a in c.agents:
		out.append([int(a.id), int(a.born), int(a.ls), int(a.sh)])
	return out

# --- Ages ------------------------------------------------------------------------------------

func test_families_arrivals_are_adults_with_spread_ages(t) -> void:
	var s = _sim(31)
	var f = s.families
	t.check(f != null and s.colony.families == f, "Sim and colony share the families object")
	var seen := {}
	for a in s.colony.agents:
		var d := Families.age_days(a, s.tick)
		t.check(a.has("born") and int(a.ls) == Families.ADULT, "landing colonist %d is an adult with a birth tick" % a.id)
		t.check(d >= Families.ARRIVAL_AGE_MIN_DAYS and d <= Families.ARRIVAL_AGE_MIN_DAYS + Families.ARRIVAL_AGE_SPAN_DAYS,
			"arrival age %d days in range" % d)
		seen[d] = true
	t.check(seen.size() >= 3, "landing ages are spread (%d distinct)" % seen.size())
	t.check(f.policy == "open", "default immigration policy is open")
	t.check(f.pull_score() >= 0 and f.pull_score() <= 100, "pull score in 0..100: %d" % f.pull_score())

func test_families_children_grow_up_at_two_years(t) -> void:
	t.check(Families.ADULT_AGE_DAYS == 2 * Families.YEAR_DAYS, "grow-up age is 2 game years")
	t.check(Families.YEAR_DAYS * Defs.DAY_TICKS == 30 * 60 * 120, "a game year is 2 h at 1x")
	var s = _sim(12)
	var c = s.colony
	var k1: Dictionary = c.agents[0]
	k1.born = c.tick - (Families.ADULT_AGE_DAYS * Defs.DAY_TICKS - Defs.DAY_TICKS / 2)   # half a day from grown
	k1.ls = Families.CHILD
	var k2: Dictionary = c.agents[1]
	k2.born = c.tick - 10 * Defs.DAY_TICKS
	k2.ls = Families.CHILD
	_days(s, 2)
	t.check(int(k1.ls) == Families.ADULT, "a child past 2 game years is an adult (ls %d)" % k1.ls)
	t.check(int(k2.ls) == Families.CHILD, "a 12-day-old child is still a child")
	t.check(Families.age_days(k2, c.tick) == 12, "age is derived from the birth tick: %d" % Families.age_days(k2, c.tick))
	t.check(_has_event(s, "grown up"), "a grow-up toast")

# --- Children: no jobs, eat less, play near home ---------------------------------------------

func test_families_children_dont_take_jobs(t) -> void:
	var s = _sim(11)
	var c = s.colony
	var mid := _place_done(s, "sawmill")
	t.check(mid != 0, "sawmill placed")
	for a in c.agents:
		a.ls = Families.CHILD
	c.set_workers(mid, 2)
	t.check(int(c.building(mid).workers) == 0, "set_workers skips children (workers %d)" % c.building(mid).workers)
	t.check(c.idle_count() == 0, "children are not idle workers (idle %d)" % c.idle_count())
	var site: int = c.place("shelter", c.home.x + 6, c.home.y + 6)   # a site to supply: an adult would haul to it
	var a: Dictionary = c.agents[0]
	a.task = {}
	c._think(a)
	t.check(String(a.task.get("k", "")) == "wander" or int(a.wait) > 0, "a child plays instead of working (task %s, site %d)" % [a.task, site])
	if String(a.task.get("k", "")) == "wander":
		var p := Defs.key_tile(int(a.task.t))
		t.check(Defs.tile_dist(p, c.home) <= Families.PLAY_RADIUS, "plays near home")
	c.agents[1].ls = Families.ADULT
	c.set_workers(mid, 2)
	t.check(int(c.building(mid).workers) == 1 and int(c.agents[1].b) == mid, "an adult still takes the job")
	t.check(s.families.eat_weight(c) == 100 + (c.agents.size() - 1) * Families.CHILD_MEAL_PCT, "children eat half")

# --- Births ----------------------------------------------------------------------------------

func test_families_birth_needs_home_bed_and_food(t) -> void:
	# All causes met: a stone house (12 beds), two couples, plenty of food.
	var r := _nursery(77)
	var s = r[0]
	var hid: int = r[1]
	t.check(hid != 0, "stone house placed")
	var pop0: int = s.colony.population()
	var t0: int = s.colony.tick
	_days(s, 30)
	var f = s.families
	t.check(f.births_total >= 1, "home + free beds + food: children are born (%d)" % f.births_total)
	var kids := 0
	for a in s.colony.agents:
		if int(a.born) >= t0:
			kids += 1
			t.check(int(a.sh) == hid, "a newborn lives in its parents' home")
			t.check(int(a.ls) == (Families.CHILD if Families.age_days(a, s.colony.tick) < Families.ADULT_AGE_DAYS else Families.ADULT), "a newborn's stage follows its age")
	t.check(kids == f.births_total and s.colony.population() == pop0 + f.births_total - f.deaths_year,
		"population follows births (kids %d, pop %d)" % [kids, s.colony.population()])
	t.check(_has_event(s, "child was born"), "a birth toast")
	# No home: nobody shares a home.
	var r2 := _nursery(77, "stone_house", 0)
	_days(r2[0], 30)
	t.check(r2[0].families.births_total == 0, "no home: no children")
	# A full home: a shelter (4 beds) with 4 adults in it.
	var r3 := _nursery(77, "shelter", 4)
	_days(r3[0], 30)
	t.check(r3[0].families.births_total == 0, "no free bed: no children")
	# No food.
	var r4 := _nursery(77, "stone_house", 4, 0)
	for rr in Defs.RES_COUNT:
		if r4[0].colony.is_food(rr):
			r4[0].colony.stock[rr] = 0
	r4[0].colony.meal_credit = 0
	_days(r4[0], 30)
	t.check(r4[0].families.births_total == 0, "no food: no children")
	# Food per head falls below the line: births stop (5 adults x 10 meals = 50 needed).
	var r5 := _nursery(77, "stone_house", 4, 40)
	_days(r5[0], 30)
	t.check(r5[0].families.births_total == 0, "too little food per head: no children")

func test_families_births_deterministic(t) -> void:
	var a := _nursery(78)
	var b := _nursery(78)
	_days(a[0], 40)
	_days(b[0], 40)
	t.check(a[0].families.canonical() == b[0].families.canonical(), "same seed, same families state")
	t.check(_ages(a[0].colony) == _ages(b[0].colony), "same seed, same people (ids, births, stages, homes)")
	t.check(a[0].families.births_total >= 1, "the run had births (%d)" % a[0].families.births_total)
	# The whole Sim stays deterministic with the families pass in the tick.
	var s1 = _sim(4242)
	var s2 = _sim(4242)
	for i in 2400:
		s1.step()
		s2.step()
	t.check(s1.state_hash() == s2.state_hash() and s1.families.canonical() == s2.families.canonical(), "Sim replay identical")

# --- Old age ---------------------------------------------------------------------------------

func test_families_old_age_hazard(t) -> void:
	t.check(Families.old_age_hazard(Families.ELDER_AGE_DAYS - 1) == 0 and Families.old_age_hazard(30) == 0, "adults never die of old age")
	t.check(Families.old_age_hazard(Families.ELDER_AGE_DAYS + 10) == 10 * Families.OLD_AGE_HAZARD, "linear ramp past elder age")
	t.check(Families.old_age_hazard(Families.MAX_AGE_DAYS) == 10000, "certain at the maximum age")
	var prev := -1
	var ok := true
	for d in range(Families.ELDER_AGE_DAYS, Families.MAX_AGE_DAYS + 1):
		ok = ok and Families.old_age_hazard(d) >= prev
		prev = Families.old_age_hazard(d)
	t.check(ok, "the hazard never falls with age")
	# Very old: dies within a day, of old age, counted.
	var s = _sim(13)
	var c = s.colony
	var old: Dictionary = c.agents[0]
	old.born = c.tick - Families.MAX_AGE_DAYS * Defs.DAY_TICKS
	old.ls = Families.ELDER
	var id: int = old.id
	_days(s, 1)
	_days(s, 1)
	t.check(c.agent(id) == null, "a 12-year-old elder died")
	t.check(s.families.deaths_old_total == 1 and s.families.deaths_year >= 1, "counted as an old-age death")
	t.check(_has_event(s, "old age"), "a death toast (old age)")
	# Same seed, same elder: the same day of death (a hazard over causes, not a timer, and replayable).
	var when: Array = []
	for k in 2:
		var s2 = _sim(14)
		var c2 = s2.colony
		var e: Dictionary = c2.agents[1]
		e.born = c2.tick - (Families.ELDER_AGE_DAYS + 20) * Defs.DAY_TICKS
		var eid: int = e.id
		var died := -1
		for i in 60 * (Defs.DAY_TICKS / 30):
			c2.tick += 30
			s2.families.step(c2)
			if c2.agent(eid) == null:
				died = c2.tick
				break
		when.append(died)
		t.check(int(e.ls) == Families.ELDER, "20 days past elder age is an elder")
	t.check(when[0] == when[1] and when[0] > 0, "deterministic old-age death tick (%s)" % [when])

# --- Immigration -----------------------------------------------------------------------------

func test_families_accept_migrants_policies(t) -> void:
	var s = _sim(5)
	var c = s.colony
	var f = s.families
	_place_done(s, "stone_house")
	var cid: int = s.civs.civ_ids()[0] if s.civs != null and not s.civs.civ_ids().is_empty() else -1
	var cap: int = c.housing_capacity()
	var pop0: int = c.population()
	f.policy = "closed"
	t.check(f.accept_migrants({"from": cid, "adults": 3}) == 0 and c.population() == pop0, "closed: nobody")
	f.policy = "limited"
	var n1: int = f.accept_migrants({"from": cid, "adults": 3, "children": 2, "elders": 1})
	var want1 := mini(6, mini(cap - pop0, Families.LIMITED_PER_DAY))
	t.check(n1 == want1 and c.population() == pop0 + n1, "limited: free beds, at most %d a day (%d of %d)" % [Families.LIMITED_PER_DAY, n1, want1])
	var kids := 0
	for a in c.agents.slice(pop0):
		kids += 1 if int(a.ls) == Families.CHILD else 0
		t.check(String(a.task.get("k", "")) == "wander", "a migrant walks in to the crate")
	t.check(kids == maxi(0, n1 - 3), "adults first, then children (%d kids)" % kids)
	t.check(f.accept_migrants({"from": cid, "adults": 5}) == 0 or n1 < Families.LIMITED_PER_DAY, "limited: the day's quota is spent")
	c.tick += Defs.DAY_TICKS
	var pop1: int = c.population()
	var n2: int = f.accept_migrants({"from": cid, "adults": 1, "elders": 1})
	t.check(n2 == mini(2, maxi(0, cap - pop1)), "limited: a new day, a new quota (%d)" % n2)
	f.policy = "open"
	var pop2: int = c.population()
	var n3: int = f.accept_migrants({"from": cid, "adults": 30, "reason": "famine"})
	t.check(n3 == maxi(0, cap + Families.MIGRANT_OVERFLOW - pop2), "open: free beds + %d sleeping rough (%d)" % [Families.MIGRANT_OVERFLOW, n3])
	t.check(c.population() <= cap + Families.MIGRANT_OVERFLOW, "open never overfills past the overflow")
	t.check(f.accept_migrants({"from": cid, "adults": 3}) == 0, "open: no room left, nobody")
	if cid >= 0:
		t.check(_has_event(s, "arrived from %s, fleeing famine" % s.civs.civ_name(cid)), "arrival toast names the civ and the reason")
	var elders := 0
	for a in c.agents:
		elders += 1 if int(a.ls) == Families.ELDER else 0
	t.check(elders == (1 if n2 == 2 else 0), "a migrant elder arrives an elder (%d)" % elders)
	t.check(f.migrants_total == n1 + n2 + n3, "migrants counted")

func test_families_migrants_walk_in_from_the_edge(t) -> void:
	var s = _sim(21)
	var c = s.colony
	var f = s.families
	_place_done(s, "stone_house")
	var pop0: int = c.population()
	var n: int = f.accept_migrants({"from": -1, "adults": 4})
	t.check(n == 4, "4 accepted (%d)" % n)
	var far := 0
	for a in c.agents.slice(pop0):
		far = maxi(far, Defs.tile_dist(c._agent_tile(a), c.home))
	t.check(far >= 8, "they appear out at the colony edge, not at the crate (%d tiles)" % far)
	for i in 1500:
		s.step()
	var near := 0
	for a in c.agents.slice(pop0):
		if Defs.tile_dist(c._agent_tile(a), c.home) <= 12:
			near += 1
	t.check(near == 4, "after 50 s they have walked in (%d near)" % near)

func test_families_policy_command_and_save(t) -> void:
	var s = _sim(6)
	s.enqueue({"type": "set_immigration_policy", "policy": "limited", "tick": s.tick})
	s.step()
	t.check(s.families.policy == "limited", "command sets the policy")
	s.enqueue({"type": "set_immigration_policy", "policy": "maybe", "tick": s.tick})
	s.step()
	t.check(s.families.policy == "limited" and _has_event(s, "Can't set the immigration policy"), "a bad policy is refused")
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "save loads")
	t.check(s2.families.policy == "limited" and s2.colony.families == s2.families, "the policy is saved")

func test_families_pull_score(t) -> void:
	var s = _sim(8)
	var c = s.colony
	var f = s.families
	var p0: int = f.pull_score()
	_place_done(s, "stone_house")
	c.stock[R.FOOD] = 2000
	c.tick = (c.tick / Defs.DAY_TICKS + 1) * Defs.DAY_TICKS
	f.step(c)
	var p1: int = f.pull_score()
	t.check(p1 > p0, "free beds and food raise the pull (%d -> %d)" % [p0, p1])
	for i in 3:
		f.on_death(c, {"id": -1}, "cold")
	c.tick += Defs.DAY_TICKS
	f.step(c)
	t.check(f.pull_score() < p1 and f.pull_score() <= 100 and f.pull_score() >= 0, "recent deaths lower it (%d)" % f.pull_score())
	t.check(Families.pull_words(70) == "high" and Families.pull_words(5) == "very low", "pull in words")

# --- Saves -----------------------------------------------------------------------------------

func test_families_save_mid_pregnancy_and_childhood(t) -> void:
	var r := _nursery(79)
	var s = r[0]
	var hid: int = r[1]
	var c = s.colony
	var parent: Dictionary = c.agents[0]
	s.families.pregnant.append([s.tick + 600, hid, int(parent.id)])
	var kid: Dictionary = c.agents[4]
	kid.born = s.tick - 5 * Defs.DAY_TICKS
	kid.ls = Families.CHILD
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "save loads")
	t.check(s2.families.pending_births() == 1, "the pregnancy is saved")
	var k2 = s2.colony.agent(int(kid.id))
	t.check(k2 != null and int(k2.ls) == Families.CHILD and int(k2.born) == int(kid.born), "the child is saved a child")
	t.check(s2.families.canonical() == s.families.canonical(), "families state round-trips")
	for i in 900:
		s.step()
		s2.step()
	t.check(s.families.births_total == 1 and s2.families.births_total == 1, "the baby is born after the load too (%d, %d)" % [s.families.births_total, s2.families.births_total])
	t.check(s.state_hash() == s2.state_hash() and s.families.canonical() == s2.families.canonical(), "loaded run matches the unbroken one")

func test_families_old_save_everyone_adult(t) -> void:
	var s = _sim(99)
	var d: Dictionary = s.to_dict()
	d.erase("families")
	for a in d.colony.agents:
		a.erase("born")
		a.erase("ls")
	var txt := JSON.stringify({"format": SaveSystem.SAVE_FORMAT, "version": SaveSystem.SAVE_VERSION, "sim": d})
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(txt, s2) == "", "an older save loads")
	var seen := {}
	for a in s2.colony.agents:
		var days := Families.age_days(a, s2.tick)
		t.check(int(a.get("ls", -1)) == Families.ADULT and days >= Families.ARRIVAL_AGE_MIN_DAYS
			and days <= Families.ARRIVAL_AGE_MIN_DAYS + Families.ARRIVAL_AGE_SPAN_DAYS, "an old-save colonist is an adult (%d days)" % days)
		seen[days] = true
	t.check(seen.size() >= 3, "with a spread of ages (%d distinct)" % seen.size())
	t.check(s2.families.policy == "open" and s2.families.births_total == 0, "families start fresh")
	for i in 60:
		s2.step()
	t.check(s2.colony.population() == s.colony.population(), "the old save runs on")

# --- With hauling and the determinism hash (integration with main 7da3644) -------------------

## A passable tile near the crate, not the crate's own square (for a ground pile).
func _free_near_home(s) -> Vector2i:
	var c = s.colony
	for off: Vector2i in c._rings(8):
		if maxi(absi(off.x), absi(off.y)) < 3:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.world.passable(p.x, p.y):
			return p
	return Vector2i(-1, -1)

func test_families_children_never_haul(t) -> void:
	var s = _sim(21)
	var c = s.colony
	for a in c.agents:
		a.ls = Families.CHILD
	var p := _free_near_home(s)
	t.check(p.x >= 0, "a free tile near the crate (test setup)")
	if p.x < 0:
		return
	c.ground.drop(c, R.COAL, 6, p)
	var coal0: int = c.stock[R.COAL]
	var bad := ""
	for i in 900:
		s.step()
		for a in c.agents:
			if int(a.carry) >= 0 or String(a.task.get("k", "")) == "haul":
				bad = "agent %d carry %d task %s" % [a.id, a.carry, a.task]
	t.check(bad == "", "a child took a haul job / carried a ground item: " + bad)
	t.check(c.stock[R.COAL] == coal0 and c.ground.unit_count() >= 6, "the pile waits for an adult")
	# Control: one adult carries it in (proves the setup could catch a child hauling).
	c.agents[0].ls = Families.ADULT
	var done := false
	for i in 2400:
		s.step()
		if c.stock[R.COAL] >= coal0 + 6:
			done = true
			break
	t.check(done, "an adult hauls the pile in (coal %d, want %d)" % [c.stock[R.COAL], coal0 + 6])

func test_families_elders_buck_and_haul_slower(t) -> void:
	var s = _sim(22)
	var c = s.colony
	var a: Dictionary = c.agents[0]
	var spent := []
	for ls in [Families.ADULT, Families.ELDER]:
		a.ls = ls
		a.task = {"k": "haul", "s": "work", "w": true, "g": -1, "buck": true}   # cutting a trunk where it lay
		a.work = 1000000
		c._work(a)
		spent.append(1000000 - int(a.work))
	t.check(spent[0] > 0 and spent[1] == spent[0] * Families.ELDER_WORK_PCT / 100,
		"elder bucks at %d%% (adult %d, elder %d)" % [Families.ELDER_WORK_PCT, spent[0], spent[1]])
	a.task = {}
	a.ls = Families.ADULT

func test_families_state_in_hash(t) -> void:
	var s1 = _sim(23)
	var s2 = _sim(23)
	t.check(not s1.families.has_state(), "a fresh landing has no families state (old hash shape)")
	t.check(s1.state_array().size() == s2.state_array().size(), "same shape")
	for i in 90:
		s1.step()
		s2.step()
	t.check(s1.families.has_state(), "the families pass ran (state now in the hash)")
	t.check(s1.state_hash() == s2.state_hash(), "same seed, same hash")
	s2.families.births_total += 1
	t.check(s1.state_hash() != s2.state_hash(), "families state is part of the hash")
	s2.families.births_total -= 1
	s2.families.policy = "closed"
	t.check(s1.state_hash() != s2.state_hash(), "the immigration policy is part of the hash")
