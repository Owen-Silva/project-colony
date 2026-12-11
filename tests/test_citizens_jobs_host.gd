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
	var c = s.colony
	for kind in BUSINESS_TRY:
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
