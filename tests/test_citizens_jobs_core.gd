extends RefCounted
## v0.2.1 jobs, lane J1 (jobs-plan.md sections 2-7, 9-10): wage jobs and skills in the citizens sim. Pure tests on the
## host stub: hire ranking (ties to the lower aid, strictly better score wins) and the job-switch margin, notice /
## no-show with sick leave / unpaid quits at sunrise pay, skill growth (integer carry) and lazy decay (rust, floor),
## the qualification gate (the military rows), switching jobs on in an old world (skills seeded from the work being
## done), save round trips with jobs on and off, jobs off = no new save key or hash row, and a two-run hash match with
## jobs on. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const HostStub = preload("res://sim/citizens/host_stub.gd")
const Skills = preload("res://sim/citizens/skills.gd")

const FOOD := Defs.Res.FOOD

## The stub plus the two J2 host hooks: worked ticks set by the test (taken once), skill pct recorded.
class WorkHost extends "res://sim/citizens/host_stub.gd":
	var worked_set := {}
	var pct_sent := {}
	func cit_take_worked(aid: int) -> int:
		var w: int = int(worked_set.get(aid, 0))
		worked_set.erase(aid)
		return w
	func cit_set_skill_pct(aid: int, p: int) -> void:
		pct_sent[aid] = p

func _colony(seed: int, jobs: bool, work_host: bool = false) -> Array:
	var host = WorkHost.new(seed, 1, {}) if work_host else HostStub.new(seed, 1, {})
	var cit = Citizens.new()
	cit.setup(host, seed, 1)
	host.attach(cit)
	if jobs:
		cit.jobs_switch_on(false)
	cit.form_landing(host.landing_groups())
	return [host, cit]

func _hash(cit) -> String:
	return JSON.stringify(cit.canonical()).sha256_text()

func _place_done(host, kind: String, owner: int) -> int:
	var p: Vector2i = host.free_spot(kind, host.cit_center())
	if p.x < 0:
		return 0
	return host.place_done(kind, p.x, p.y, owner)

## Adults (ls 0) outside household `not_hid`, ascending aid.
func _adults(host, cit, not_hid: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var ids: PackedInt32Array = host.cit_agent_ids().duplicate()
	ids.sort()
	for aid in ids:
		var a: Dictionary = host.cit_agent(aid)
		if int(a.get("ls", 1)) == 0 and cit.household_of(aid) > 0 and cit.household_of(aid) != not_hid:
			out.append(aid)
	return out

## An opening at bid the way owner_review posts one.
func _open(j, bid: int, w: int, day: int, s: int) -> void:
	var at: int = j.op_bid.bsearch(bid)
	j.op_bid.insert(at, bid)
	j.op_wage.insert(at, w)
	j.op_day.insert(at, day)
	j.op_skill.insert(at, s)

## A business owned by the first household, plus that owner.
func _business(host, cit, kind: String) -> Array:
	var own: int = cit.hh.ids()[0]
	return [_place_done(host, kind, own), own]

# --- Skills ------------------------------------------------------------------------------------------------------

func test_jobs_skill_growth_and_decay(t) -> void:
	var s = Skills.new()
	# Growth: XP_DAY * (100 - level) / 100 a full work day, diminishing; study pays 150 %.
	var l1: int = s.gain(5, DC.SK_FARM, DC.DAY_WORK_TICKS, 1, 100)
	t.check(l1 == DC.XP_DAY / 100, "a full day from level 0 gives %d levels (got %d)" % [DC.XP_DAY / 100, l1])
	var x1: int = s.xp[5 * DC.SK_COUNT + DC.SK_FARM]
	var l2: int = s.gain(5, DC.SK_FARM, DC.DAY_WORK_TICKS, 2, 100)
	var x2: int = s.xp[5 * DC.SK_COUNT + DC.SK_FARM]
	t.check(x2 - x1 < x1 and x2 - x1 == DC.XP_DAY * (100 - l1) / 100, "the second day gains less (%d then %d xp)" % [x1, x2 - x1])
	t.check(l2 > l1, "levels grow with work (%d -> %d)" % [l1, l2])
	s.gain(6, DC.SK_LEARN, DC.DAY_WORK_TICKS, 1, DC.STUDY_GAIN_PCT)
	t.check(s.xp[6 * DC.SK_COUNT + DC.SK_LEARN] == DC.XP_DAY * DC.STUDY_GAIN_PCT / 100, "study gains 150 %")
	t.check(s.days(5, DC.SK_FARM) == 2, "two full days at the skill counted (%d)" % s.days(5, DC.SK_FARM))
	# Integer carry: a tick of work is worth a fraction of an xp; the remainder carries until it adds up.
	var den: int = 100 * DC.DAY_WORK_TICKS * 100
	var per: int = DC.XP_DAY * 100 * 1 * 100
	var need: int = (den + per - 1) / per
	for i in need - 1:
		s.gain(7, DC.SK_CRAFT, 1, 1, 100)
	t.check(s.xp[7 * DC.SK_COUNT + DC.SK_CRAFT] == 0, "single ticks below one xp gain nothing yet")
	s.gain(7, DC.SK_CRAFT, 1, 1, 100)
	t.check(s.xp[7 * DC.SK_COUNT + DC.SK_CRAFT] == 1, "the carried remainder pays out after %d ticks" % need)
	# Decay: nothing for SKILL_RUST_DAYS, then a level every SKILL_DECAY_EVERY days, floor 25 once a skill reached 50.
	s.set_level(8, DC.SK_CRAFT, 60, 10)
	s.decay(8, 10 + DC.SKILL_RUST_DAYS)
	t.check(s.level(8, DC.SK_CRAFT) == 60, "no rust before %d idle days" % DC.SKILL_RUST_DAYS)
	s.decay(8, 10 + DC.SKILL_RUST_DAYS + DC.SKILL_DECAY_EVERY)
	t.check(s.level(8, DC.SK_CRAFT) == 59, "one level lost after the rust days (%d)" % s.level(8, DC.SK_CRAFT))
	s.decay(8, 10 + DC.SKILL_RUST_DAYS + DC.SKILL_DECAY_EVERY * 200)
	t.check(s.level(8, DC.SK_CRAFT) == DC.SKILL_FLOOR, "a skill that reached %d keeps the floor %d (%d)" % [
		DC.SKILL_FLOOR_AT, DC.SKILL_FLOOR, s.level(8, DC.SK_CRAFT)])
	s.set_level(9, DC.SK_CRAFT, 40, 10)
	s.decay(9, 10 + DC.SKILL_RUST_DAYS + DC.SKILL_DECAY_EVERY * 200)
	t.check(s.level(9, DC.SK_CRAFT) == 0, "a skill that never reached %d has no floor" % DC.SKILL_FLOOR_AT)
	# Lazy decay is the same whether checked daily or once.
	s.set_level(10, DC.SK_GATHER, 45, 3)
	s.set_level(11, DC.SK_GATHER, 45, 3)
	for d in range(4, 40):
		s.decay(10, d)
	s.decay(11, 39)
	t.check(s.level(10, DC.SK_GATHER) == s.level(11, DC.SK_GATHER), "daily and one-shot decay agree (%d / %d)" % [
		s.level(10, DC.SK_GATHER), s.level(11, DC.SK_GATHER)])
	# Work resets the rust clock.
	s.set_level(12, DC.SK_BUILD, 30, 1)
	s.gain(12, DC.SK_BUILD, 100, 5, 100)
	s.decay(12, 5 + DC.SKILL_RUST_DAYS)
	t.check(s.level(12, DC.SK_BUILD) == 30, "work on day 5 restarts the rust days")

# --- Qualification gate --------------------------------------------------------------------------------------------

func test_jobs_qualification_gate(t) -> void:
	t.check(DC.qual_ok("sawmill", 0, 0), "a kind with no row is open to all")
	t.check(not DC.qual_ok("arms_factory", 49, DC.CRED_SCHOOL), "arms factory: level 49 with school is not enough")
	t.check(not DC.qual_ok("arms_factory", 80, 0), "arms factory: level 80 without school is not enough (AND)")
	t.check(DC.qual_ok("arms_factory", 50, DC.CRED_SCHOOL), "arms factory: Craft 50 and school qualifies")
	t.check(DC.qual_ok("vehicle_factory", 50, DC.CRED_SCHOOL) and not DC.qual_ok("vehicle_factory", 50, 0),
		"vehicle factory row = arms factory row")
	t.check(DC.qual_ok("smithy", 30, 0) and DC.qual_ok("smithy", 0, DC.CRED_SCHOOL) and not DC.qual_ok("smithy", 29, 0),
		"smithy: Craft 30 OR school")
	t.check(DC.qual_ok("arsenal", 0, DC.CRED_SCHOOL) and not DC.qual_ok("arsenal", 10, 0), "arsenal: Craft 30 OR school")
	for k in ["smithy", "arsenal", "arms_factory", "vehicle_factory"]:
		t.check(DC.skill_of_kind(k) == DC.SK_CRAFT, "%s works on Craft" % k)
	# The gate in the facade: off = always true; on = the table.
	var off := _colony(3, false)
	var some: int = _adults(off[0], off[1], 0)[0]
	t.check(off[1].jobs_qualifies(some, "arms_factory"), "jobs off: anyone may work an arms factory")
	var pair := _colony(3, true)
	var host = pair[0]
	var cit = pair[1]
	var j = cit.jobs
	var b: Array = _business(host, cit, "sawmill")
	var bid: int = b[0]
	t.check(bid > 0, "a sawmill placed")
	cit._bkind[bid] = "arms_factory"          # stand-in: the same building indexed as an arms factory
	var ad := _adults(host, cit, int(b[1]))
	t.check(ad.size() >= 2, "two outside adults (%d)" % ad.size())
	var lo: int = ad[0]
	var hi: int = ad[1]
	cit.sk.cred[lo] = 0
	cit.sk.cred[hi] = 0
	cit.sk.set_level(hi, DC.SK_CRAFT, 70, 1)              # best score, no school: not qualified
	cit.sk.set_level(lo, DC.SK_CRAFT, 50, 1)
	cit.sk.give_cred(lo, DC.CRED_SCHOOL)
	t.check(not cit.jobs_qualifies(hi, "arms_factory") and cit.jobs_qualifies(lo, "arms_factory"), "the gate reads skills")
	t.check(j.score(hi, "arms_factory") > j.score(lo, "arms_factory"), "the unqualified hand scores higher")
	_open(j, bid, 5, 1, DC.SK_CRAFT)
	j.seek(cit, hi, 0, DC.Job.NONE, 0, 10, 1)
	t.check(j.app[hi] == 0 if hi < j.na else true, "seek skips an opening the worker does not qualify for")
	for aid in [lo, hi]:                                  # both on file (as if the gate had changed since)
		j._ga(aid)
		j.app[aid] = bid
		j.app_day[aid] = 1
		var key: int = (bid << 32) | aid
		j.apps.insert(j.apps.bsearch(key), key)
	j._fill(cit, 0, 1)
	t.check(j.employer(lo) == bid and j.employer(hi) == 0, "the qualified hand is hired, not the higher score")
	t.check(int(host.cit_agent(lo)["job"]) == DC.Job.HIRED and int(host.cit_agent(lo)["jt"]) == bid,
		"the host job is HIRED at the factory")

# --- Hiring -----------------------------------------------------------------------------------------------------

func test_jobs_hire_ranking_and_switch_margin(t) -> void:
	var pair := _colony(5, true)
	var host = pair[0]
	var cit = pair[1]
	var j = cit.jobs
	var b: Array = _business(host, cit, "sawmill")
	var bid: int = b[0]
	t.check(bid > 0, "a sawmill placed")
	var ad := _adults(host, cit, int(b[1]))
	t.check(ad.size() >= 2, "two outside adults (%d)" % ad.size())
	var a1: int = ad[0]
	var a2: int = ad[1]
	var s := DC.skill_of_kind("sawmill")
	for aid in [a1, a2]:
		cit.sk.cred[aid] = 0
		cit.sk.set_level(aid, s, 40, 1)
	# Tie: equal scores -> the lower aid.
	_open(j, bid, 5, 1, s)
	j.seek(cit, a2, 0, DC.Job.NONE, 0, 10, 1)
	j.seek(cit, a1, 0, DC.Job.NONE, 0, 10, 1)
	t.check(j.app[a1] == bid and j.app[a2] == bid, "both applied")
	t.check(j.score(a1, "sawmill") == j.score(a2, "sawmill"), "equal scores")
	j._fill(cit, 0, 1)
	t.check(j.employer(a1) == bid and j.employer(a2) == 0, "a tie goes to the lower aid (#%d)" % a1)
	t.check(j.opening_index(bid) < 0, "the opening is used up")
	t.check(j.hires_of(bid) == PackedInt32Array([a1]), "staff list holds the hire")
	t.check(j.wage_of(a1) == 5, "paid the posted wage (level 40, no step)")
	# Strictly better wins.
	j.release(cit, a1, "")
	t.check(j.employer(a1) == 0 and int(host.cit_agent(a1)["job"]) == DC.Job.NONE, "released: job NONE")
	cit.sk.set_level(a2, s, 41, 1)
	_open(j, bid, 5, 2, s)
	j.seek(cit, a1, 0, DC.Job.NONE, 0, 10, 2)
	j.seek(cit, a2, 0, DC.Job.NONE, 0, 10, 2)
	j._fill(cit, 0, 2)
	t.check(j.employer(a2) == bid and j.employer(a1) == 0, "the strictly better score wins (#%d)" % a2)
	# Skilled step on the wage.
	cit.sk.set_level(a1, s, DC.LVL_SKILLED, 2)
	t.check(j.offer_for(a1, 10, s) == 10 + 10 * DC.WAGE_STEP_SKILLED / 100, "a skilled hand is offered more")
	cit.sk.set_level(a1, s, 40, 2)
	# Switch margin: a held job of value V moves only for more than V * (1 + JOB_SWITCH_BP / BP).
	j._withdraw(a1)
	var bid2: int = _place_done(host, "sawmill", int(b[1]))
	t.check(bid2 > 0, "a second sawmill placed")
	_open(j, bid2, 10, 3, s)
	var meal := 10
	var val := 10 * meal                                  # offer 10 meals at meal value 10
	var edge: int = val * DC.BP / (DC.BP + DC.JOB_SWITCH_BP)   # held value at or above this: stay
	if val * DC.BP > edge * (DC.BP + DC.JOB_SWITCH_BP):
		edge += 1
	j.seek(cit, a1, 0, DC.Job.BUILDING, edge, meal, 3)
	t.check(j.app[a1] == 0, "held value %d: the offer of %d does not clear the switch margin" % [edge, val])
	j.seek(cit, a1, 0, DC.Job.BUILDING, edge - 1, meal, 3)
	t.check(j.app[a1] == bid2, "held value %d: the offer clears the margin, application filed" % (edge - 1))
	j._withdraw(a1)
	j.seek(cit, a1, 0, DC.Job.NONE, 10 * val, meal, 3)
	t.check(j.app[a1] == bid2, "a jobless worker applies whatever the held value")
	# A hire holds MIN_STAY_DAYS before looking again.
	j.seek(cit, a2, 0, DC.Job.HIRED, 1, meal, 2 + DC.MIN_STAY_DAYS - 1)
	t.check(j.app[a2] == 0, "a fresh hire does not apply elsewhere")
	j.seek(cit, a2, 0, DC.Job.HIRED, 1, meal, 2 + DC.MIN_STAY_DAYS)
	t.check(j.app[a2] == bid2, "after %d days a hire may apply elsewhere" % DC.MIN_STAY_DAYS)
	# Children never apply.
	var kid := 0
	for aid in host.cit_agent_ids():
		if int(host.cit_agent(aid).get("ls", 0)) == 1 and cit.household_of(aid) != int(b[1]):
			kid = aid
			break
	if kid > 0:
		j.seek(cit, kid, 1, DC.Job.NONE, 0, meal, 3)
		t.check(kid >= j.na or j.app[kid] == 0, "a child never applies")

# --- Sunrise pay: no-show, sick leave, notice, unpaid --------------------------------------------------------------

func test_jobs_notice_noshow_sick_unpaid(t) -> void:
	var pair := _colony(6, true, true)
	var host = pair[0]
	var cit = pair[1]
	var j = cit.jobs
	var b: Array = _business(host, cit, "sawmill")
	var bid: int = b[0]
	var own: int = b[1]
	t.check(bid > 0, "a sawmill placed")
	var a: int = _adults(host, cit, own)[0]
	cit.hh.add_claim(own, FOOD, 500)
	var full := DC.DAY_WORK_TICKS
	# Hire day: no work that day is no no-show.
	j.hire(cit, a, bid, 3, 10)
	j.pay_day = 10
	host.worked_set[a] = 0
	j._pay_one(cit, a, 11)
	t.check(j.employer(a) == bid and j.miss[a] == 0, "no no-show on the hire day")
	# Sick: excused SICK_DAYS days, then no-shows count.
	host.cit_agent(a)["sick"] = 1
	for d in DC.SICK_DAYS:
		j.pay_day = 11 + d
		host.worked_set[a] = 0
		j._pay_one(cit, a, 12 + d)
	t.check(j.employer(a) == bid and j.sick[a] == DC.SICK_DAYS and j.miss[a] == 0, "sick leave covers %d days (sick %d miss %d)" % [
		DC.SICK_DAYS, j.sick[a], j.miss[a]])
	j.pay_day = 20
	host.worked_set[a] = 0
	j._pay_one(cit, a, 21)
	t.check(j.employer(a) == bid and j.miss[a] == 1, "past sick leave a missed day counts (miss %d)" % j.miss[a])
	host.cit_agent(a)["sick"] = 0
	j.pay_day = 21
	host.worked_set[a] = full
	j._pay_one(cit, a, 22)
	t.check(j.miss[a] == 0 and j.sick[a] == 0 and j.unpaid[a] == 0, "a worked day clears misses and sick days")
	t.check(host.pct_sent.get(a, 0) == DC.SKILL_PCT_BASE + cit.sk.level(a, DC.SK_CRAFT) / 2,
		"the output pct is sent to the host (%d)" % int(host.pct_sent.get(a, 0)))
	for d in DC.NOSHOW_DAYS:
		j.pay_day = 22 + d
		host.worked_set[a] = 0
		j._pay_one(cit, a, 23 + d)
	t.check(j.employer(a) == 0 and int(host.cit_agent(a)["job"]) == DC.Job.NONE, "fired after %d no-shows" % DC.NOSHOW_DAYS)
	t.check(j.b_fire[bid] == 22 + DC.NOSHOW_DAYS, "the firing is dated (gap before the next)")
	# Notice: served to the day, then released.
	j.hire(cit, a, bid, 3, 30)
	j.notice[a] = 32
	j.pay_day = 30
	host.worked_set[a] = full
	j._pay_one(cit, a, 31)
	t.check(j.employer(a) == bid, "working out the notice")
	j.pay_day = 31
	host.worked_set[a] = full
	j._pay_one(cit, a, 32)
	t.check(j.employer(a) == 0 and not j.on_notice(a), "released when the notice ends")
	# Wages: paid in meals from the owner's food to the worker's family; unpaid UNPAID_QUIT_DAYS -> quits.
	var mine: int = cit.household_of(a)
	j.hire(cit, a, bid, 3, 40)
	var before: int = cit.hh.claim(mine, FOOD)
	j.pay_day = 40
	host.worked_set[a] = full
	j._pay_one(cit, a, 41)
	t.check(cit.hh.claim(mine, FOOD) == before + 3, "3 meals paid to the worker's family")
	for r in Defs.FOOD_EAT_ORDER:
		cit.take(own, r, 1 << 30)
	j.pay_day = 41
	host.worked_set[a] = full
	j._pay_one(cit, a, 42)
	t.check(j.employer(a) == bid and j.unpaid[a] == 1, "one unpaid day: still on")
	j.pay_day = 42
	host.worked_set[a] = full
	j._pay_one(cit, a, 43)
	t.check(j.employer(a) == 0, "quit after %d unpaid days" % DC.UNPAID_QUIT_DAYS)
	# Leaving for another job ends the employment; the building going does too.
	cit.hh.add_claim(own, FOOD, 100)
	j.hire(cit, a, bid, 3, 50)
	cit.set_job(a, DC.Job.NONE, 0)
	t.check(j.employer(a) == 0 and j.hires_of(bid).is_empty(), "a job change ends the employment")

# --- Switch-on in an old world, save round trips ---------------------------------------------------------------------

func test_jobs_old_save_switch_on_seeds_from_work(t) -> void:
	var pair := _colony(4, false)
	var host = pair[0]
	var cit = pair[1]
	var own: int = cit.hh.ids()[0]
	var farm: int = _place_done(host, "farm", own)
	t.check(farm > 0, "a farm placed")
	var ad := _adults(host, cit, 0)
	var fa: int = ad[0]
	var ca: int = ad[1]
	cit.set_job(fa, DC.Job.BUILDING, farm)
	cit.set_job(ca, DC.Job.CREW, 0)
	for k in 600:
		host.step(k)
		cit.step(k)
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(not d.has("jobs"), "a jobs-off save has no jobs key")
	var cit2 = Citizens.new()
	cit2.setup(host, 4, 1, d)
	t.check(not cit2.jobs_on and cit2.jobs == null, "an old save loads with jobs off")
	t.check(_hash(cit2) == _hash(cit), "the old save hashes the same after load")
	cit2.jobs_switch_on(true)
	t.check(cit2.jobs_on, "switched on")
	var tick: int = cit2._tick
	var ids: PackedInt32Array = host.cit_agent_ids().duplicate()
	ids.sort()
	var checked := 0
	var bad := ""
	for aid in ids:
		var a: Dictionary = host.cit_agent(aid)
		var total := 0
		for s in DC.SK_COUNT:
			total += cit2.sk.level(aid, s)
		if int(a.get("ls", 0)) == 1:
			if total != 0:
				bad += " child#%d" % aid
			continue
		var job: int = int(a.get("job", 0))
		var want: int = DC.SEED_OLD_FLAT
		if a.has("born"):
			want = mini(DC.SEED_OLD_BASE + maxi(0, (tick - int(a["born"])) / Defs.DAY_TICKS) / 2, DC.SEED_OLD_CAP)
		var s0: int = cit2.jobs.job_skill(cit2, aid, job, int(a.get("jt", 0)))[0]
		if s0 < 0:
			if total != 0:
				bad += " idle#%d" % aid
			continue
		if job == DC.Job.CREW:
			want = maxi(want, DC.SEED_CREW_BUILD)
		if cit2.sk.level(aid, s0) != want or total != want:
			bad += " #%d(job %d skill %d: %d want %d)" % [aid, job, s0, cit2.sk.level(aid, s0), want]
		checked += 1
	t.check(bad == "", "skills seeded from the work being done, nothing else:%s" % bad)
	t.check(checked >= 1, "at least one working adult checked (%d)" % checked)
	if int(host.cit_agent(fa)["job"]) == DC.Job.BUILDING and int(host.cit_agent(fa)["jt"]) == farm:
		t.check(cit2.sk.level(fa, DC.SK_FARM) > 0, "the farm hand starts with Farming")
	if int(host.cit_agent(ca)["job"]) == DC.Job.CREW:
		t.check(cit2.sk.level(ca, DC.SK_BUILD) >= DC.SEED_CREW_BUILD, "the crew member starts Building >= %d" % DC.SEED_CREW_BUILD)
	var h1 := _hash(cit2)
	cit2.jobs_switch_on(true)
	t.check(_hash(cit2) == h1, "switching on twice changes nothing")
	var c2: Array = cit2.canonical()
	t.check(str(c2[c2.size() - 1][0]) == "jobs", "the jobs row is last in the hash once on")
	t.check(cit2.to_save().has("jobs"), "the save carries the jobs key once on")
	t.check(not cit2.jobs_info(fa).is_empty() and cit.jobs_info(fa).is_empty(), "jobs_info: {} only while off")

func test_jobs_off_is_hash_and_save_neutral(t) -> void:
	var pair := _colony(2, false)
	var host = pair[0]
	var cit = pair[1]
	for k in 4000:
		host.step(k)
		cit.step(k)
	t.check(not cit.jobs_on and cit.jobs == null and cit.sk == null, "jobs stay off unless switched on")
	t.check(not cit.to_save().has("jobs"), "no jobs key in the save")
	for row in cit.canonical():
		if row is Array and not row.is_empty() and str(row[0]) == "jobs":
			t.check(false, "a jobs row in the hash with jobs off")
	var ad := _adults(host, cit, 0)
	t.check(cit.jobs_info(ad[0]).is_empty() and cit.jobs_qualifies(ad[0], "arms_factory"), "reads are neutral when off")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	var cit2 = Citizens.new()
	cit2.setup(host, 2, 1, d)
	t.check(_hash(cit2) == _hash(cit) and not cit2.jobs_on, "off: save round trip hashes the same")

## Two machines, jobs on, a hire and an opening seeded, past a sunrise: same hash; save round trip mid-run.
func test_jobs_on_two_runs_match_and_round_trip(t) -> void:
	var runs: Array = []
	var ticks := Defs.DAY_TICKS + 2400
	var us := 0
	for r in 2:
		var pair := _colony(11, true)
		var host = pair[0]
		var cit = pair[1]
		var b: Array = _business(host, cit, "sawmill")
		var ad := _adults(host, cit, int(b[1]))
		var day: int = int(host.cit_day())
		if int(b[0]) > 0 and ad.size() >= 2:
			cit.jobs.hire(cit, ad[0], int(b[0]), 3, day)
			_open(cit.jobs, int(b[0]), 4, day, DC.skill_of_kind("sawmill"))
		var t0 := Time.get_ticks_usec()
		for k in ticks:
			host.step(k)
			cit.step(k)
		us = Time.get_ticks_usec() - t0
		runs.append(pair)
	var ha := _hash(runs[0][1])
	var hb := _hash(runs[1][1])
	t.check(ha == hb, "jobs on: two runs hash the same (%s)" % ha.substr(0, 12))
	var cit = runs[0][1]
	var lerr: String = cit.check_ledger()
	t.check(lerr == "", "jobs on: ledger holds after wages (%s)" % lerr)
	t.check(cit.jobs_on and str(cit.canonical()[cit.canonical().size() - 1][0]) == "jobs", "the jobs row is in the hash")
	t.check(cit.jobs.last_day == int(runs[0][0].cit_day()), "the jobs clock followed the day")
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	t.check(d.has("jobs") and int(d["jobs"]["on"]) == 1, "the save carries jobs")
	var cit2 = Citizens.new()
	cit2.setup(runs[0][0], 11, 1, d)
	t.check(cit2.jobs_on and _hash(cit2) == ha, "jobs on: save round trip hashes the same")
	var hires := 0
	for a in range(1, cit.jobs.na):
		if cit.jobs.emp[a] > 0:
			hires += 1
	print("CITJOBS lockstep seed 11 %d ticks: %s hires=%d openings=%d step %d us" % [ticks, ha.substr(0, 12), hires,
		cit.jobs.op_bid.size(), us])
