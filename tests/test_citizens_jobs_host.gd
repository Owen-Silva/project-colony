extends RefCounted
## v0.2.1 jobs, lane J2 (host wiring): wage jobs on the REAL Sim + host_colony. A world landed with the jobs setting
## on: the hire walks to the employer's building and works there (Job.HIRED like Job.BUILDING), its worked ticks
## reach jobs (cit_take_worked), the sunrise wage is paid in full with the claims ledger holding, the skill pct scales
## Colony._work output (cit_set_skill_pct, work_jobs) and a lead-engineer factory runs at LEAD_MISSING_PCT without
## one; a student sits at the school and counts attended ticks without being a worker; the study-grant / post-bonus
## laws refuse with jobs off; two runs hash the same, a save / load keeps the hash and the loaded world runs on
## identically; jobs off (the default) = the plain game, hash and save byte for byte; jobs_after_load switches an old
## world on only on a disk load. Prints CITJOBSHOST (host + citizens cost per tick, jobs on). Auto-discovered.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Families = preload("res://sim/families.gd")
const Schools = preload("res://sim/citizens/schools.gd")

const BUSINESS_TRY := ["woodcutter", "forager", "farm", "quarry"]
const HIRE_WAGE := 6

## A Chill citizens world; jobs: the jobs setting at landing (restored after, as main.new_sim does).
func _world(seed: int, jobs: bool):
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = jobs
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	return s

func _steps(s, n: int) -> void:
	for _i in n:
		s.step()

func _json(s) -> String:
	return JSON.stringify(s.to_dict())

## The first free spot for a family business near the landing: [bid, kind] (0 = none found). Owned by `own`, done.
func _business(s, own: int) -> Array:
	return _place_owned(s, own, BUSINESS_TRY)

## The first of `kinds` that fits near the landing, owned by `own` and finished: [bid, kind] (0 = none found).
func _place_owned(s, own: int, kinds: Array) -> Array:
	var c = s.colony
	for kind in kinds:
		for off: Vector2i in c._rings(14):
			if maxi(absi(off.x), absi(off.y)) < 3:
				continue
			var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
			var y: int = c.home.y + off.y
			if c.placement_error(kind, x, y) != "":
				continue
			var bid: int = c.cit_host.cit_place(kind, x, y, own)
			if bid > 0:
				c.debug_complete(bid)
				return [bid, kind]
	return [0, ""]

## An adult (ls 0) outside household `not_hid`, not crew, ascending aid (0 = none).
func _worker(s, not_hid: int) -> int:
	var c = s.colony
	var ids: Array = []
	for a in c.agents:
		ids.append(int(a.id))
	ids.sort()
	for aid in ids:
		var a = c.agent(aid)
		var hid: int = c.cit.household_of(aid)
		if int(a.get("ls", 1)) == 0 and int(a.get("gov", 0)) == 0 and hid > 0 and hid != not_hid:
			return aid
	return 0

func _hire_setup(s) -> Dictionary:
	var c = s.colony
	var cit = c.cit
	var own: int = cit.hh.ids()[0]
	var bz: Array = _business(s, own)
	var bid: int = int(bz[0])
	var aid: int = _worker(s, own) if bid > 0 else 0
	if bid > 0 and aid > 0:
		cit.transfer(0, own, Defs.Res.FOOD, 40)      # the owner can pay (from the public food, ledger kept)
		# A generous wage: the worker's family weighs the hired job at wage x meal value each review (choices.gd) and
		# would leave a 1-meal job for its own work, which ends the employment before the first sunrise.
		cit.jobs.hire(cit, aid, bid, HIRE_WAGE, int(c.cit_host.cit_day()))
	return {"own": own, "bid": bid, "kind": bz[1], "aid": aid}

# --- Jobs on: hires, worked ticks, wages ------------------------------------------------------------------------

func test_jobs_host_hire_works_and_is_paid(t) -> void:
	var s = _world(7, true)
	var c = s.colony
	t.check(c.cit != null and not c.cit.jobs_on and not c.cit_jobs, "jobs wait for the landing (the party lands later)")
	_steps(s, 900)
	t.check(c.cit.jobs_on and c.cit_jobs, "jobs on after the landing (cit.jobs_on and colony.cit_jobs)")
	var hs := _hire_setup(s)
	var bid: int = int(hs.bid)
	var aid: int = int(hs.aid)
	t.check(bid > 0 and aid > 0, "a family business (%s %d) and a worker from another family (%d)" % [hs.kind, bid, aid])
	if bid <= 0 or aid <= 0:
		return
	var a = c.agent(aid)
	var b = c.building(bid)
	t.check(int(a.job) == DC.Job.HIRED and int(a.b) == bid, "the hire's job is HIRED at the business (job %d b %d)" % [int(a.job), int(a.b)])
	t.check(int(b.workers) >= 1, "the hire counts as the building's worker: %d" % int(b.workers))
	var wk_max := 0
	for _i in 300:                                  # phase 1: the hire works (Colony._work -> work_jobs -> a.wk)
		s.step()
		if c.cit.jobs.employer(aid) == bid:
			wk_max = maxi(wk_max, int(c.agent(aid).get("wk", 0)))
	t.check(wk_max > 0, "the hire's worked ticks reached the agent (a.wk peak %d)" % wk_max)
	# Phase 2: the sunrise pay. The worker's family reviews its work in the day and may leave a wage job for its own
	# (choices.gd; J1's balance, not the host's), so the hire is made again at the end of the night if it was left,
	# with the wage handed to the owner then, and the pay is watched through the sunrise.
	var day0: int = int(s.day)
	var guard: int = Defs.DAY_TICKS
	while int(s.day_time) < Defs.DAY_TICKS - 40 and int(s.day) == day0 and guard > 0:
		s.step()
		guard -= 1
	var left_day: bool = c.cit.jobs.employer(aid) != bid
	var a_end = c.agent(aid)
	var left_job: int = int(a_end.job) if a_end != null else -1
	var j = c.cit.jobs
	var own: int = int(hs.own)
	var funded: int = c.cit.transfer(0, own, Defs.Res.FOOD, HIRE_WAGE * 2)
	t.check(funded >= HIRE_WAGE, "the owner holds the wage for the sunrise (%d food)" % funded)
	if left_day and a_end != null:
		j.hire(c.cit, aid, bid, HIRE_WAGE, int(c.cit_host.cit_day()))
	c.agent(aid)["wk"] = 50                         # a known count the pay's cit_take_worked must take
	guard = 200
	while int(s.day) == day0 and guard > 0:
		s.step()
		guard -= 1
	_steps(s, 120)                                  # the sunrise pay slices (PAY_SLICE a tick)
	var still: bool = j.employer(aid) == bid
	print("CITJOBSHOST hire seed 7: kind %s left in the day %s (job %d) still %s wk_max %d pay %d/%d pay_day %d unpaid %d wk %d sk %s hires %d openings %d" % [
		hs.kind, left_day, left_job, still, wk_max, j.pay_i, j.pay.size(), j.pay_day, j.unpaid[aid] if aid < j.na else -1,
		int(c.agent(aid).get("wk", -1)), str(c.agent(aid).get("sk", "-")), int(c.cit.stats().get("hires", 0)),
		int(c.cit.stats().get("openings", 0))])
	t.check(int(c.cit.stats().get("hires", 0)) > 0, "hires > 0 by day %d" % int(s.day))
	t.check(int(s.day) == day0 + 1, "the sunrise came (day %d -> %d)" % [day0, int(s.day)])
	t.check(j.pay.has(aid) and j.pay_i >= j.pay.size() and j.pay_day == day0, "the sunrise pay ran for the hire (day %d)" % day0)
	t.check(still, "the hire kept the job through the sunrise pay")
	if still:
		t.check(j.unpaid[aid] == 0, "the wage was paid in full (unpaid %d)" % j.unpaid[aid])
		t.check(int(c.agent(aid).get("wk", 0)) <= 120, "the pay took the worked ticks (cit_take_worked resets): %d" % int(c.agent(aid).get("wk", 0)))
	var lerr: String = c.cit.check_ledger()
	t.check(lerr == "", "claims ledger after the wages: %s" % lerr)

## The skill pct scales Colony._work output; a lead-engineer factory without an Engineering hand runs at
## LEAD_MISSING_PCT. Checked on a copy of an agent (the world is not stepped afterwards).
func test_jobs_host_skill_pct_and_lead_engineer(t) -> void:
	var s = _world(8, true)
	var c = s.colony
	_steps(s, 300)
	var a0: Dictionary = c.agents[0]
	var aid := int(a0.id)
	var had: bool = a0.has("sk")
	var old = a0.get("sk", 0)
	c.cit_host.cit_set_skill_pct(aid, 50)
	t.check(int(a0.get("sk", -1)) == 50, "cit_set_skill_pct keeps the pct on the agent")
	var a: Dictionary = a0.duplicate(true)
	a.b = 0
	a.erase("wk")
	var task := {"k": "gather"}
	t.check(c.cit_host.work_jobs(a, task, 100) == 50, "skill 50%%: output 100 -> 50")
	a.sk = 150
	t.check(c.cit_host.work_jobs(a, task, 100) == 150, "skill 150%%: output 100 -> 150")
	t.check(int(a.wk) == 2, "each worked tick counted: %d" % int(a.wk))
	a.erase("sk")
	t.check(c.cit_host.work_jobs(a, task, 100) == 100, "no pct yet: the old output")
	if had:
		a0["sk"] = old
	else:
		a0.erase("sk")
	# Lead engineer: a building of a LEAD_ENG_KINDS kind (the kind swapped in for the check, then restored).
	var bid := 0
	for bb in c.buildings:
		if bool(bb.done):
			bid = int(bb.id)
			break
	t.check(bid > 0 and DC.LEAD_ENG_KINDS.size() > 0, "a done building to check the factory rule on")
	if bid > 0 and DC.LEAD_ENG_KINDS.size() > 0:
		var fb = c.building(bid)
		var kind0: String = String(fb.kind)
		fb.kind = String(DC.LEAD_ENG_KINDS[0])
		a.b = bid
		var got: int = c.cit_host.work_jobs(a, task, 100)
		var built: int = c.cit_host.work_jobs(a, {"k": "build"}, 100)
		fb.kind = kind0
		t.check(got == 100 * DC.LEAD_MISSING_PCT / 100, "no Engineering hand: %d%% output (%d)" % [DC.LEAD_MISSING_PCT, got])
		t.check(built == 100, "building it is not the factory's output: %d" % built)

## Job.STUDY: the student walks to the school and sits there in work hours; attended ticks count (cit_take_worked),
## no output, not the building's worker. jt = 0 = at home: nothing counted.
func test_jobs_host_study(t) -> void:
	var s = _world(9, true)
	var c = s.colony
	_steps(s, 600)
	var school := 0
	for bb in c.buildings:
		if bool(bb.done) and int(bb.get("own", 0)) == 0:
			school = int(bb.id)
			break
	var aid := _worker(s, -1)
	t.check(school > 0 and aid > 0, "a public building (%d) stands in for the school; a student (%d)" % [school, aid])
	if school <= 0 or aid <= 0:
		return
	var b = c.building(school)
	var w0: int = int(b.workers)
	var a = c.agent(aid)
	c.cit_host.cit_take_worked(aid)
	a.erase("wk")
	# At the school's ring: the sit counts.
	var g: Dictionary = c._ring_goals(b)
	var to := -1
	for k in g:
		if to < 0 or int(k) < to:
			to = int(k)
	t.check(to >= 0, "the school has a free ring tile")
	if to < 0:
		return
	var p: Vector2i = Defs.key_tile(to)
	a.x = p.x * Defs.SUB + Defs.SUB / 2
	a.y = p.y * Defs.SUB + Defs.SUB / 2
	t.check(c.cit_host._study(a, school), "_study handles the student")
	var credit: int = HostColony.STUDY_SIT / DC.WORK_DAY_DIV
	t.check(int(a.wait) == HostColony.STUDY_SIT and int(a.get("wk", 0)) == credit,
		"at school: sits %d ticks, counted %d (credit %d per sit)" % [int(a.wait), int(a.get("wk", 0)), credit])
	t.check(c.cit_host.cit_take_worked(aid) == credit and c.cit_host.cit_take_worked(aid) == 0,
		"cit_take_worked takes the attended credit once")
	# Away from it: a walk to the lowest ring tile, nothing counted.
	a.x = (int(b.x) + Defs.WORLD_W / 2) % Defs.WORLD_W * Defs.SUB
	a.wait = 0
	t.check(c.cit_host._study(a, school), "_study handles the walk")
	t.check(String(a.task.get("k", "")) == "wander" and int(a.task.get("t", -1)) == to and int(a.get("wk", 0)) == 0,
		"away: walks to the lowest ring tile %d (task %s)" % [to, str(a.task)])
	# jt = 0: stays home, nothing counted.
	a.wait = 0
	c.cit_host._study(a, 0)
	t.check(int(a.get("wk", 0)) == 0, "jt 0: home, no attended ticks")
	t.check(int(b.workers) == w0, "a student is not the school's worker (%d -> %d)" % [w0, int(b.workers)])
	# Through the host: cit_set_job(STUDY) leaves the student off every building.
	c.cit_host.cit_set_job(aid, DC.Job.STUDY, school)
	t.check(int(c.agent(aid).b) == 0 and int(c.agent(aid).jt) == school, "STUDY: jt = the school, b = 0")

## The jobs laws: refused while jobs are off, bounded while on; hashed and saved only when set.
func test_jobs_host_laws(t) -> void:
	var off = _world(10, false)
	_steps(off, 60)
	var g0 = off.colony.cit.gov
	t.check(g0._set_law("study_grant", 2, off.colony.cit) != "", "study grant refused with jobs off")
	t.check(g0._set_law("post_bonus", 2, off.colony.cit) != "", "post bonus refused with jobs off")
	var on = _world(10, true)
	_steps(on, 60)
	var cit = on.colony.cit
	var h0: int = on.state_hash()
	t.check(cit.gov._set_law("study_grant", 99, cit) != "", "study grant over the cap refused")
	t.check(on.state_hash() == h0, "a refused law changes nothing")
	t.check(cit.gov._set_law("study_grant", 2, cit) == "" and cit.gov._set_law("post_bonus", 1, cit) == "", "laws set with jobs on")
	t.check(on.state_hash() != h0, "a set law is in the hash")
	var d: Dictionary = JSON.parse_string(_json(on))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.colony.cit.gov.study_grant == 2 and s2.colony.cit.gov.post_bonus == 1, "the laws load back")
	t.check(s2.state_hash() == on.state_hash(), "same hash after load with the laws set")
	_steps(on, Defs.DAY_TICKS)
	t.check(cit.check_ledger() == "", "ledger after a day of grants: %s" % cit.check_ledger())

# --- Determinism ----------------------------------------------------------------------------------------------------

## Jobs on: two runs end in the same hash; a save / load keeps it and the loaded world runs on identically.
## Prints the CITJOBSHOST timing line (citizens + the host's staffing per tick, and the whole step, jobs on).
func test_jobs_host_two_runs_and_round_trip(t) -> void:
	var ticks := 2400
	var ha := 0
	var hb := 0
	var s = _world(11, true)
	_steps(s, ticks)
	ha = s.state_hash()
	var s_b = _world(11, true)
	_steps(s_b, ticks)
	hb = s_b.state_hash()
	t.check(ha == hb, "jobs on: two runs hash the same (%d vs %d)" % [ha, hb])
	var d: Dictionary = JSON.parse_string(_json(s))
	var dc = d.get("citizens")
	t.check(typeof(dc) == TYPE_DICTIONARY and dc.has("jobs"), "the save carries the jobs state")
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.colony.cit.jobs_on and s2.colony.cit_jobs, "jobs back on after load (cit and colony)")
	t.check(s2.state_hash() == ha, "same hash after load (%d vs %d)" % [s2.state_hash(), ha])
	_steps(s, 1200)
	_steps(s2, 1200)
	t.check(s.state_hash() == s2.state_hash(), "same hash 1200 ticks after load")
	# Timing: jobs on, a fresh world, the host's own profile slot 0 (cit.step + _staff_step).
	var p = _world(12, true)
	_steps(p, 600)
	var was_on: bool = HostColony.prof_on
	var was_clk: Callable = HostColony.prof_clock
	HostColony.prof_on = true
	HostColony.prof_clock = Time.get_ticks_usec
	var n := 3000
	var cit_us := 0
	var mk_us := 0
	var step_us := 0
	for _i in n:
		HostColony.prof[0] = 0
		p.colony.cit.prof[6] = 0
		var t0 := Time.get_ticks_usec()
		p.step()
		step_us += Time.get_ticks_usec() - t0
		cit_us += int(HostColony.prof[0])
		mk_us += int(p.colony.cit.prof[6])
	HostColony.prof_on = was_on
	HostColony.prof_clock = was_clk
	p.colony.cit.prof_clock = Callable()
	print("CITJOBSHOST seed 12 %d ticks jobs on: citizens+market %d us/tick (market %d) step %d us/tick hires %d" % [
		n, cit_us / n, mk_us / n, step_us / n, int(p.colony.cit.stats().get("hires", 0))])

## Jobs off (the default): byte for byte the plain game (no "jobs" key, no a.wk / a.sk, colony.cit_jobs false), and
## jobs_after_load(false) touches nothing. jobs_after_load(true) on a jobs-off world switches it on (old-save path).
func test_jobs_host_off_is_plain(t) -> void:
	t.check(HostColony.jobs_new_worlds == false, "the jobs setting defaults off")
	var plain = Sim.new()
	Sim.citizens_new_worlds = true
	plain.new_game(13)
	Sim.citizens_new_worlds = false
	plain.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var off = _world(13, false)
	_steps(plain, 1800)
	_steps(off, 1800)
	t.check(plain.state_hash() == off.state_hash(), "jobs off hash = plain run")
	t.check(_json(plain) == _json(off), "jobs off save = plain save")
	var c = off.colony
	t.check(not c.cit_jobs and not c.cit.jobs_on and c.cit.jobs == null, "jobs off: no jobs objects")
	var keys := false
	for a in c.agents:
		keys = keys or a.has("wk") or a.has("sk")
	t.check(not keys, "jobs off: no a.wk / a.sk on any agent")
	var dc = off.to_dict().get("citizens")
	t.check(typeof(dc) == TYPE_DICTIONARY and not dc.has("jobs"), "jobs off: no jobs save key")
	var h: int = off.state_hash()
	HostColony.jobs_after_load(off, false)
	t.check(off.state_hash() == h and not c.cit_jobs, "jobs_after_load(false) touches nothing")
	# The old-save path: a disk load with the setting on switches jobs on (skills seeded from the work being done).
	var d: Dictionary = JSON.parse_string(_json(off))
	var s2 = Sim.new()
	s2.from_dict(d)
	t.check(s2.state_hash() == h and not s2.colony.cit_jobs, "a plain load never switches jobs on by itself")
	HostColony.jobs_after_load(s2, true)
	t.check(s2.colony.cit.jobs_on and s2.colony.cit_jobs, "jobs_after_load(true) switches an old world on")
	t.check(s2.state_hash() != h, "switched on: the jobs row joins the hash")
	var h2: int = s2.state_hash()
	HostColony.jobs_after_load(s2, true)
	t.check(s2.state_hash() == h2, "jobs_after_load is idempotent")
	_steps(s2, 600)
	t.check(s2.colony.cit.check_ledger() == "", "switched-on world runs with the ledger holding")

# --- Lane v021-hooks: the hooks left by J3a / H1 / J6, and the work-day unit ---------------------------------------

## The lowest-id finished public building (own 0): stands in for a school or clinic row (0 = none).
func _public_bid(c) -> int:
	for bb in c.buildings:
		if bool(bb.done) and int(bb.get("own", 0)) == 0:
			return int(bb.id)
	return 0

## Registers building bid as a jobs building of `kind` in schools, staffed by one (seat / clinic room). Row or -1.
func _row_as(c, bid: int, kind: String) -> int:
	var sc = c.cit.schools
	if sc == null or bid <= 0:
		return -1
	sc.on_building_done(c.cit, bid, kind)
	var i: int = sc._row(bid)
	if i >= 0:
		sc.staff[i] = 1
	return i

## An adult (ls 0) in a household, not crew, standing free (a.b 0, nothing carried), ascending aid, not in `skip`.
func _free_adult(c, skip: Array) -> int:
	var ids: Array = []
	for a in c.agents:
		ids.append(int(a.id))
	ids.sort()
	for aid in ids:
		var a = c.agent(aid)
		if int(a.get("ls", 1)) == 0 and int(a.get("gov", 0)) == 0 and int(a.b) == 0 and int(a.carry) < 0 \
				and c.cit.household_of(aid) > 0 and not skip.has(aid):
			return aid
	return 0

## Sum of aid's worked ticks over every skill (skills.wt) plus the host's untaken counter (a.wk).
func _worked_total(c, aid: int) -> int:
	var sk = c.cit.sk
	var n := 0
	if aid < sk.n:
		for s in DC.SK_COUNT:
			n += int(sk.wt[aid * DC.SK_COUNT + s])
	var a = c.agent(aid)
	return n + (int(a.get("wk", 0)) if a != null else 0)

## J3a item 1 / J6: Colony.hurt asks families.clinic_save before a HARD kill, jobs on only. A staffed clinic with a
## doctor saves CLINIC_SAVE_PCT x 2 % of deaths that are not old age (hp 1, down) and counts the clinic_saves stat;
## with jobs off the same world kills every time and counts nothing. Deferred kills (hurt's defer), hp restored after.
func test_jobs_host_clinic_save(t) -> void:
	for jobs in [true, false]:
		var s = _world(21, jobs)
		var c = s.colony
		_steps(s, 900)
		t.check(bool(c.cit_jobs) == jobs, "jobs %s: colony.cit_jobs %s" % [jobs, c.cit_jobs])
		c.difficulty = Defs.Difficulty.HARD
		var bid := _public_bid(c)
		if jobs:
			var i := _row_as(c, bid, "clinic")
			t.check(i >= 0, "a public building (%d) stands in for a clinic" % bid)
			if i < 0:
				return
			c.cit.schools.doc[i] = 1
			t.check(c.cit.schools.clinic_save_pct() == Schools.CLINIC_SAVE_PCT * 2, "a doctor doubles the save chance (%d %%)" %
				c.cit.schools.clinic_save_pct())
		var tried := 0
		var saved := 0
		var down_ok := true
		var old_saved := 0
		for _r in 6:
			for a in c.agents.duplicate():
				var hp0: int = int(a.hp)
				var d0: bool = bool(a.down)
				if hp0 <= 0:
					continue
				tried += 1
				if not c.hurt(a, hp0 + 5, "wolves", true):
					saved += 1
					down_ok = down_ok and int(a.hp) == 1 and bool(a.down)
				a.hp = hp0
				a.down = d0
				if not c.hurt(a, hp0 + 5, "old age", true):
					old_saved += 1
				a.hp = hp0
				a.down = d0
			s.step()
		var stat: int = int(c.cit.stats().get("clinic_saves", 0))
		print("CITJOBSHOST clinic jobs %s: tried %d saved %d old-age saved %d stat %d" % [jobs, tried, saved, old_saved, stat])
		t.check(tried >= 12, "enough deaths tried (%d)" % tried)
		t.check(old_saved == 0, "old age is never saved (%d)" % old_saved)
		t.check(stat == saved, "clinic_saves counts every save (stat %d, saved %d)" % [stat, saved])
		if jobs:
			t.check(saved > 0 and saved < tried and down_ok, "jobs on: the clinic saves some, not all, as down at hp 1 (%d of %d)" % [saved, tried])
		else:
			t.check(saved == 0, "jobs off: no clinic call, every hard death kills (%d saved)" % saved)

## J3a items 3 + 4: cit_agent carries "born", so a newborn is not seated at school and a child of school age is
## (child Job.STUDY at the school). Then the work-day unit under the colony host: over one game day the seated child
## and an adult student each count about DC.WORK_DAY (one school day), and the working adults' worked ticks a day
## (every skill's wt + a.wk) sit around WORK_DAY too, so skills grow at the design rate (XP_DAY at WORK_DAY worked).
## Prints CITWORKDAY (worked ticks per game day, by job and building kind).
func test_jobs_host_work_day_unit(t) -> void:
	var s = _world(22, true)
	var c = s.colony
	var cit = c.cit
	_steps(s, 900)
	t.check(c.cit_jobs, "jobs on after the landing")
	var sc = cit.schools
	var school := _public_bid(c)
	var row := _row_as(c, school, "school")
	t.check(row >= 0, "a public building (%d) stands in for the school" % school)
	var parent_id := 0
	for aid in cit.hh.ids():
		for m in cit.hh.members[aid]:
			var pa = c.agent(int(m))
			if pa != null and parent_id == 0 and int(pa.get("ls", 1)) == 0 and int(pa.get("sh", 0)) != 0:
				parent_id = int(m)
	t.check(parent_id > 0, "a parent with a home (%d)" % parent_id)
	if row < 0 or parent_id <= 0:
		return
	var n0: int = c.agents.size()
	c.families._birth(c, [0, int(c.agent(parent_id).sh), parent_id])
	t.check(c.agents.size() == n0 + 1, "a child was born")
	if c.agents.size() != n0 + 1:
		return
	var kid = c.agents[c.agents.size() - 1]
	var kid_id: int = int(kid.id)
	var ca: Dictionary = c.cit_host.cit_agent(kid_id)
	t.check(int(ca.get("ls", 0)) == Families.CHILD and ca.has("born") and int(ca.born) == int(kid.born),
		"cit_agent carries the child's born tick (%s)" % str(ca.get("born", "-")))
	var day: int = int(c.cit_host.cit_day())
	sc._enrol_child(cit, kid_id, day)
	t.check(sc.seat_of(kid_id) == 0 and int(kid.get("job", 0)) != DC.Job.STUDY, "a newborn is not seated at school")
	kid.born = int(c.tick) - (Schools.SCHOOL_AGE_DAYS + 1) * Defs.DAY_TICKS
	sc._enrol_child(cit, kid_id, day)
	t.check(sc.seat_of(kid_id) == school and int(kid.get("job", 0)) == DC.Job.STUDY and int(kid.get("jt", 0)) == school,
		"a child of school age is seated, child Job.STUDY at the school (seat %d job %d jt %d)" % [
		sc.seat_of(kid_id), int(kid.get("job", 0)), int(kid.get("jt", 0))])
	var adult := _free_adult(c, [parent_id])
	t.check(adult > 0, "an adult student (%d)" % adult)
	if adult <= 0 or sc.seat_of(kid_id) != school:
		return
	sc._seat(cit, adult, row, DC.CRED_SCHOOL, false, day)
	t.check(int(c.agent(adult).get("job", 0)) == DC.Job.STUDY, "the adult studies (Job.STUDY)")
	kid.erase("wk")
	c.agent(adult).erase("wk")
	var lw0: int = sc._wt(cit, adult)
	var lv0: int = cit.sk.level(kid_id, DC.SK_LEARN)
	var base := {}
	for a in c.agents:
		if int(a.get("ls", 1)) == 0 and int(a.id) != adult:
			base[int(a.id)] = _worked_total(c, int(a.id))
	_steps(s, Defs.DAY_TICKS)                       # one whole game day: one working day whatever the start
	kid = c.agent(kid_id)
	var kid_n: int = (int(sc.att[kid_id]) + int(kid.get("wk", 0))) if kid != null and sc.seat_of(kid_id) == school else -1
	var ad = c.agent(adult)
	var ad_seated: bool = ad != null and sc.seat_of(adult) == school and int(ad.get("job", 0)) == DC.Job.STUDY
	var ad_n: int = (sc._wt(cit, adult) - lw0 + int(ad.get("wk", 0))) if ad != null else -1
	var lv1: int = cit.sk.level(kid_id, DC.SK_LEARN) if kid != null else -1
	t.check(kid_n >= DC.WORK_DAY / 2 and kid_n <= DC.WORK_DAY * 3 / 2,
		"the child completes about one school day in a game day: %d of WORK_DAY %d" % [kid_n, DC.WORK_DAY])
	t.check(lv1 > lv0, "the child's Learning grows at school (%d -> %d)" % [lv0, lv1])
	if ad_seated:
		t.check(ad_n >= DC.WORK_DAY / 2 and ad_n <= DC.WORK_DAY * 3 / 2,
			"the adult student completes about one school day in a game day: %d of %d" % [ad_n, DC.WORK_DAY])
	# Working adults: worked ticks over the day, by job / building kind.
	var by := {}
	var vals: Array = []
	for aid in base:
		var a = c.agent(int(aid))
		if a == null:
			continue
		var n: int = _worked_total(c, int(aid)) - int(base[aid])
		if n <= 0:
			continue
		var bk: String = String(c.building(int(a.b)).kind) if int(a.b) != 0 and c.building(int(a.b)) != null else "-"
		var key := "job%d/%s" % [int(a.get("job", 0)), bk]
		if not by.has(key):
			by[key] = []
		by[key].append(n)
		vals.append(n)
	vals.sort()
	var med: int = int(vals[vals.size() / 2]) if not vals.is_empty() else 0
	var parts: Array = []
	var keys: Array = by.keys()
	keys.sort()
	for k in keys:
		var v: Array = by[k]
		v.sort()
		parts.append("%s n%d med %d [%d..%d]" % [k, v.size(), int(v[v.size() / 2]), int(v[0]), int(v[v.size() - 1])])
	print("CITWORKDAY seed 22: WORK_DAY %d; child student %d, adult student %d (seated %s); workers n%d median %d (%d permille of a design day, xp/day at level 0: %d); %s" % [
		DC.WORK_DAY, kid_n, ad_n, ad_seated, vals.size(), med, med * 1000 / DC.WORK_DAY, DC.XP_DAY * med / DC.WORK_DAY, ", ".join(PackedStringArray(parts))])
	t.check(vals.size() > 0, "working adults logged worked ticks over the day (%d)" % vals.size())
	t.check(med >= DC.WORK_DAY / 3 and med <= DC.WORK_DAY * 3,
		"a working adult's day is about one design day of skill growth: median %d worked vs WORK_DAY %d" % [med, DC.WORK_DAY])
	t.check(cit.check_ledger() == "", "claims ledger after the school day")

## H1 hook 2: a home finished by a family with a housebuilder plan (housing.plan_started spec) goes on the housing
## registry and the family keeps its old home; a home finished without one is moved into (the old switch).
func test_jobs_host_housebuilder_keeps_home(t) -> void:
	var s = _world(23, true)
	var c = s.colony
	var cit = c.cit
	_steps(s, 900)
	var hs = cit.hh.housing
	t.check(c.cit_jobs and hs != null, "jobs on, housing on")
	if hs == null:
		return
	var own: int = cit.hh.ids()[0]
	var p1: Array = _place_owned(s, own, ["shelter", "house"])
	var b1: int = int(p1[0])
	t.check(b1 > 0 and cit.hh.home[own] == b1, "a plain home build: family %d moves into %s %d (home %d)" % [
		own, p1[1], b1, cit.hh.home[own]])
	if b1 <= 0:
		return
	var n0: int = hs.n_spec
	hs.plan_started(own, b1, true)
	var p2: Array = _place_owned(s, own, ["shelter", "house"])
	var b2: int = int(p2[0])
	t.check(b2 > 0 and b2 != b1, "a housebuilder's house finished (%s %d)" % [p2[1], b2])
	if b2 <= 0:
		return
	t.check(cit.hh.home[own] == b1, "the family keeps its old home %d (home %d)" % [b1, cit.hh.home[own]])
	var moved := 0
	for m in cit.hh.members[own]:
		var a = c.agent(int(m))
		if a != null and int(a.get("sh", 0)) == b2:
			moved += 1
	t.check(moved == 0, "no member sleeps in the new house (%d)" % moved)
	t.check(hs.has_house(b2) and hs.owner_of(b2) == own and hs.n_spec == n0 + 1,
		"the new house is on the registry, owned by the family (n_spec %d -> %d)" % [n0, hs.n_spec])
	t.check(hs.check(cit) == "" and cit.check_ledger() == "", "housing and the ledger check out")
	_steps(s, 300)
	t.check(cit.hh.home[own] == b1 and hs.has_house(b2), "still so after 300 ticks")
