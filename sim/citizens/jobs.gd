extends RefCounted
## Wage jobs (v0.2.1, lane v021-J1; research/jobs-plan.md sections 2, 4, 5, 7). Exists only while citizens.jobs_on.
##
## A family that owns a finished business posts an opening (one slot) when it lacks hands and the hand pays for itself;
## adults of other families apply to the best opening they qualify for (choices.gd calls seek()); one opening a tick is
## filled by the best applicant (score = level * 4 + days at the skill, capped, + a credential bonus; ties -> the lower
## aid). The hire's job becomes Job.HIRED at the employer's building; the employer pays the wage in meals at sunrise
## (the works crew's pattern, gov.pay_crew). Two unpaid days and the worker quits; two no-shows (sick leave excused)
## and they are fired; a loss-making hand is laid off with a day's notice; a much better applicant replaces the worst
## hand past probation. Everything integer; ids visited in ascending order; no RNG; no Dictionary iterated for state.
##
## The cit facade is passed into every call (never stored: no reference cycle). `sk` is the Skills object.
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const FOOD := Defs.Res.FOOD
const PAY_SLICE := 8               # hires paid per tick after sunrise

var sk = null                      # Skills (set by the facade)

# Per agent (grown on demand, index = aid).
var emp := PackedInt32Array()      # employer building id (0 = not hired)
var wage := PackedInt32Array()     # meals a day
var hired := PackedInt32Array()    # day hired
var unpaid := PackedInt32Array()   # sunrises in a row not paid in full
var notice := PackedInt32Array()   # the day the notice ends (0 = none)
var miss := PackedInt32Array()     # no-shows in a row
var sick := PackedInt32Array()     # sick-leave days used in a row
var wk := PackedInt64Array()       # worked ticks since the last sunrise (hires)
var app := PackedInt32Array()      # building applied to (0 = none)
var app_day := PackedInt32Array()
var tk := PackedInt64Array()       # fallback clock: tick of the last worked-ticks take (-1 = never)
var na := 0

# Per building (grown on demand, index = bid).
var b_loss := PackedInt32Array()   # loss days in a row
var b_loss_day := PackedInt32Array()
var b_fire := PackedInt32Array()   # last day a hand was let go (-FIRE_GAP = never)
var q := PackedInt32Array()        # output quality 0..100, yesterday's worked-tick weighted mean level (+ engineer)
var qn := PackedInt64Array()       # today's sum level * ticks
var qd := PackedInt64Array()       # today's ticks
var qe := PackedByteArray()        # an engineer worked here today
var bmax := PackedInt32Array()     # yesterday's best level here (an expert teaches: apprentice bonus)
var bmax_new := PackedInt32Array()
var nb := 0
var touched := PackedInt32Array()  # bids with qd > 0 today, ascending

# Openings: one slot each, ascending bid (a building has at most one open slot at a time).
var op_bid := PackedInt32Array()
var op_wage := PackedInt32Array()
var op_day := PackedInt32Array()
var op_skill := PackedInt32Array()
var apps := PackedInt64Array()     # bid << 32 | aid, ascending
var going := PackedInt32Array()    # going wage per skill family (meals a day)

var last_day := -1
var pay := PackedInt32Array()      # hires to pay for pay_day, ascending
var pay_i := 0
var pay_day := 0
var hr_i := 0                      # hiring cursor into the openings

# Derived (never saved; rebuilt from emp).
var _staff := {}                   # bid -> PackedInt32Array of hires, ascending
# Diagnostics (never saved or hashed; the balance test reads them): counts by D_* index.
var dbg := PackedInt32Array()
enum { D_OR_CALL, D_OR_NOTDONE, D_OR_HAS, D_OR_IDLE, D_OR_FULL, D_OR_VAL0, D_OR_VALLOW, D_OR_FOOD, D_OR_OPEN,
	D_OR_CLOSE, D_SK_STAY, D_SK_NONE, D_SK_NOTBETTER, D_SK_APPLY, D_SK_RENEW, D_FILL, D_FILL_NOAPP, D_QUIT,
	D_RELEASE, D_HB_TRY, D_HB_HOME, D_HB_FOOD, D_HB_LOCK, D_HB_COST, D_HB_SPARE, D_HB_LVL, D_HB_OK,
	D_OR_SWAP, D_HANDOVER, D_FIRE_NOSHOW, D_FIRE_LOSS, D_FIRE_BETTER, D_PAY, D_PAY_LOW, D_COUNT }
var dbg_pay := PackedInt32Array()  # first pays of hires: worked * 1000 + job * 10 + (1 if at the employer's building)

func _init() -> void:
	going.resize(DC.SK_COUNT)
	going.fill(DC.CREW_PAY_DEFAULT)
	dbg.resize(D_COUNT)

func tally(i: int) -> void:
	dbg[i] += 1

func _ga(aid: int) -> void:
	if aid < na:
		return
	var m: int = maxi(aid + 1, na * 2 if na > 0 else 64)
	emp.resize(m); wage.resize(m); hired.resize(m); unpaid.resize(m); notice.resize(m)
	miss.resize(m); sick.resize(m); wk.resize(m); app.resize(m); app_day.resize(m); tk.resize(m)
	for a in range(na, m):
		emp[a] = 0; wage[a] = 0; hired[a] = 0; unpaid[a] = 0; notice[a] = 0
		miss[a] = 0; sick[a] = 0; wk[a] = 0; app[a] = 0; app_day[a] = 0; tk[a] = -1
	na = m

func _gb(bid: int) -> void:
	if bid < nb:
		return
	var m: int = maxi(bid + 1, nb * 2 if nb > 0 else 64)
	b_loss.resize(m); b_loss_day.resize(m); b_fire.resize(m); q.resize(m); qn.resize(m); qd.resize(m)
	qe.resize(m); bmax.resize(m); bmax_new.resize(m)
	for b in range(nb, m):
		b_loss[b] = 0; b_loss_day[b] = -1; b_fire[b] = -DC.FIRE_GAP_DAYS; q[b] = 0; qn[b] = 0; qd[b] = 0
		qe[b] = 0; bmax[b] = 0; bmax_new[b] = 0
	nb = m

# --- Reads (view, arms, choices) ----------------------------------------------------------------------------------

func employer(aid: int) -> int:
	return emp[aid] if aid > 0 and aid < na else 0

func wage_of(aid: int) -> int:
	return wage[aid] if aid > 0 and aid < na else 0

func on_notice(aid: int) -> bool:
	return aid > 0 and aid < na and notice[aid] > 0

## The value a day of aid's hired job to its family: the wage in meals at the family's meal value.
func wage_value(aid: int, meal: int) -> int:
	return wage_of(aid) * meal

## What a held hire counts for in the family's work pass (lane v021-jobsbal): its wage at the meal value, times
## DC.HIRE_HOLD_BP while in good standing (not on notice, paid in full). A family keeps a steady wage over goods it
## could only sell while the market is short, and leaves it only for work truly better (its own project short of a
## good, hunger, its own business). Measured: valued at the plain wage, a 5-meal hire lost to 42 spare logs by hand
## (214 a day) at the family's next review, so the hand quit before the first sunrise and towns showed 0 hires.
func hold_value(aid: int, meal: int) -> int:
	var w := wage_value(aid, meal)
	if aid <= 0 or aid >= na or emp[aid] <= 0 or notice[aid] > 0 or unpaid[aid] > 0:
		return w
	return w * DC.HIRE_HOLD_BP / DC.BP

## Output quality of a building (0..100): yesterday's worked-tick weighted mean skill level of whoever worked it, plus
## QUALITY_ENG_BONUS if an engineer worked an engineering kind. Arms read it (sim/army/arms.gd grade_for).
func quality_of(bid: int) -> int:
	return q[bid] if bid > 0 and bid < nb else 0

## Arms grade of a building's output (arms.gd grade_of_q: >= 75 -> 2, >= 50 -> 1, else 0).
func grade_for(bid: int) -> int:
	var x := quality_of(bid)
	return 2 if x >= 75 else (1 if x >= 50 else 0)

func hires_of(bid: int) -> PackedInt32Array:
	return _staff.get(bid, PackedInt32Array())

func opening_index(bid: int) -> int:
	var i := op_bid.bsearch(bid)
	return i if i < op_bid.size() and op_bid[i] == bid else -1

## Hire score (4.3): level * SCORE_PER_LEVEL + days at the skill (capped) + SCORE_CRED if a required credential is held.
func score(aid: int, kind: String) -> int:
	var s := DC.skill_of_kind(kind)
	var sc: int = sk.level(aid, s) * DC.SCORE_PER_LEVEL + mini(sk.days(aid, s), DC.SCORE_DAYS_CAP)
	var qk: Array = DC.qual_of_kind(kind)
	if qk.size() >= 3 and int(qk[2]) != 0 and (sk.cred_of(aid) & int(qk[2])) != 0:
		sc += DC.SCORE_CRED
	return sc

func qualifies(aid: int, kind: String) -> bool:
	return DC.qual_ok(kind, sk.level(aid, DC.skill_of_kind(kind)), sk.cred_of(aid))

## The wage a given worker would get at an opening: the posted wage, stepped up for a skilled or expert hand.
func offer_for(aid: int, base: int, s: int) -> int:
	var lv: int = sk.level(aid, s)
	var step := DC.WAGE_STEP_EXPERT if lv >= DC.LVL_EXPERT else (DC.WAGE_STEP_SKILLED if lv >= DC.LVL_SKILLED else 0)
	return base + base * step / 100

static func owner_of(c, bid: int) -> int:
	return c._bown[bid] - 1 if bid > 0 and bid < c._bown.size() and c._bown[bid] > 0 else 0

static func kind_of(c, bid: int) -> String:
	return c._bkind[bid] if bid > 0 and bid < c._bkind.size() else ""

# --- Worked ticks and skills --------------------------------------------------------------------------------------

## [skill, bonus pct, building id] of a job (-1 skill = no skill work).
func job_skill(c, aid: int, job: int, jt: int) -> PackedInt32Array:
	match job:
		DC.Job.BUILDING, DC.Job.HIRED:
			return PackedInt32Array([DC.skill_of_kind(kind_of(c, jt)), 100, jt])
		DC.Job.COMMONS, DC.Job.BOUNTY:
			return PackedInt32Array([DC.SK_GATHER, 100, 0])
		DC.Job.SITE, DC.Job.CREW:
			return PackedInt32Array([DC.SK_BUILD, 100, 0])
		DC.Job.STUDY:
			return PackedInt32Array([DC.SK_LEARN, DC.STUDY_GAIN_PCT, 0])
	return PackedInt32Array([-1, 0, 0])

## Worked ticks of aid since the last take: the host's counter (J2: host.cit_take_worked) or, without one, the elapsed
## ticks scaled to the work day while the job is a working one.
func take_worked(c, aid: int, job: int) -> int:
	if c.host.has_method("cit_take_worked"):
		return int(c.host.cit_take_worked(aid))
	_ga(aid)
	var t0: int = tk[aid]
	tk[aid] = c._tick
	if t0 < 0 or job == DC.Job.NONE:
		return 0
	return int((c._tick - t0) * DC.DAY_WORK_TICKS / Defs.DAY_TICKS)

## Credit aid's work since the last take (review and sunrise): skill gain, the hire's day counter, the building's
## quality sums; with no work, lazy decay. Then the output pct the host applies (J2: host.cit_set_skill_pct).
func credit(c, aid: int, day: int) -> void:
	var a: Dictionary = c.host.cit_agent(aid)
	if a.is_empty() or int(a.get("ls", 0)) == 1:
		return
	var job: int = int(a.get("job", 0))
	var jt: int = int(a.get("jt", 0))
	var js := job_skill(c, aid, job, jt)
	var worked := take_worked(c, aid, job)
	var s: int = js[0]
	if s < 0 or worked <= 0:
		sk.decay(aid, day)
	else:
		var bonus: int = js[1]
		var bid: int = js[2]
		if bid > 0:
			_gb(bid)
			if bmax[bid] >= DC.LVL_EXPERT and sk.level(aid, s) < DC.LVL_EXPERT:
				bonus = bonus * DC.APPRENTICE_PCT / 100
		var lv: int = sk.gain(aid, s, worked, day, bonus)
		if bid > 0:
			if qd[bid] == 0:
				var ti := touched.bsearch(bid)
				if ti >= touched.size() or touched[ti] != bid:
					touched.insert(ti, bid)
			qn[bid] += lv * worked
			qd[bid] += worked
			if lv > bmax_new[bid]:
				bmax_new[bid] = lv
			if sk.has_cred(aid, DC.CRED_ENG) and DC.LEAD_ENG_KINDS.has(kind_of(c, bid)):
				qe[bid] = 1
		if aid < na and emp[aid] > 0:
			wk[aid] += worked
	if s >= 0 and c.host.has_method("cit_set_skill_pct"):
		var p: int = sk.out_pct(aid, s)
		if aid < sk.n and sk.pct[aid] != p:
			sk.pct[aid] = p
			c.host.cit_set_skill_pct(aid, p)

## Sunrise: yesterday's quality per building worked (ascending), then today's sums reset.
func _close_quality() -> void:
	for bid in touched:
		if qd[bid] > 0:
			q[bid] = mini(100, int(qn[bid] / qd[bid]) + (DC.QUALITY_ENG_BONUS if qe[bid] == 1 else 0))
		bmax[bid] = bmax_new[bid]
		qn[bid] = 0
		qd[bid] = 0
		qe[bid] = 0
		bmax_new[bid] = 0
	touched = PackedInt32Array()

# --- Seeding (3.6) ------------------------------------------------------------------------------------------------

## The landing party: every member seeded by hash, then LANDING_SCHOOLED[difficulty] adults (ascending aid) schooled.
func seed_landing(c, groups: Array, day: int) -> void:
	var ids := PackedInt32Array()
	for g in groups:
		for aid in g:
			ids.append(int(aid))
	ids.sort()
	var school: int = int(DC.LANDING_SCHOOLED[clampi(c.difficulty, 0, DC.LANDING_SCHOOLED.size() - 1)])
	for aid in ids:
		sk.seed_new(aid, c.seed, 0, day)
		var a: Dictionary = c.host.cit_agent(aid)
		if school > 0 and int(a.get("ls", 0)) == 0:
			sk.give_cred(aid, DC.CRED_SCHOOL)
			school -= 1

## An arrival (not a birth): seeded by hash at the arrival tick.
func seed_arrival(c, aid: int, day: int) -> void:
	sk.seed_new(aid, c.seed, c._tick, day)

## Switching jobs on in a world that ran without them (an old save): skills from the work they were doing. The current
## job's skill = SEED_OLD_BASE + age in days / 2 (cap SEED_OLD_CAP; SEED_OLD_FLAT when the age is unknown); the works
## crew also gets Building SEED_CREW_BUILD; whoever works a research hut is schooled. Children get nothing.
func seed_old(c, day: int) -> void:
	var ids: PackedInt32Array = c.host.cit_agent_ids().duplicate()
	ids.sort()
	for aid in ids:
		var a: Dictionary = c.host.cit_agent(aid)
		if a.is_empty() or int(a.get("ls", 0)) == 1:
			continue
		_ga(aid)
		tk[aid] = c._tick
		var job: int = int(a.get("job", 0))
		var jt: int = int(a.get("jt", 0))
		var lv: int = DC.SEED_OLD_FLAT
		if a.has("born"):
			lv = mini(DC.SEED_OLD_BASE + maxi(0, (c._tick - int(a["born"])) / Defs.DAY_TICKS) / 2, DC.SEED_OLD_CAP)
		var s: int = job_skill(c, aid, job, jt)[0]
		if s >= 0:
			sk.set_level(aid, s, lv, day)
		if job == DC.Job.CREW and sk.level(aid, DC.SK_BUILD) < DC.SEED_CREW_BUILD:
			sk.set_level(aid, DC.SK_BUILD, DC.SEED_CREW_BUILD, day)
		if job == DC.Job.BUILDING and kind_of(c, jt) == "research_hut":
			sk.give_cred(aid, DC.CRED_SCHOOL)

# --- Tick ---------------------------------------------------------------------------------------------------------

## Called by the facade every tick after gov.pay_crew (and after the clock review decided `heavy`).
func step(c, day: int, heavy: bool) -> void:
	if last_day < 0:
		last_day = day
	if day != last_day:
		_close_quality()
		pay = PackedInt32Array()
		for a in range(1, na):
			if emp[a] > 0:
				pay.append(a)
		pay_i = 0
		pay_day = last_day
		last_day = day
	var k := 0
	while pay_i < pay.size() and k < PAY_SLICE:
		_pay_one(c, pay[pay_i], day)
		pay_i += 1
		k += 1
	if heavy or c._mk_state != 0 or pay_i < pay.size() or op_bid.is_empty():
		return
	if hr_i >= op_bid.size():
		hr_i = 0
	_fill(c, hr_i, day)
	hr_i += 1

## Sunrise pay of one hire (for pay_day): validate the employer, credit the day's work, no-show / sick leave, pay the
## wage from the owner's food, unpaid quits, notice ends.
func _pay_one(c, aid: int, day: int) -> void:
	if aid >= na or emp[aid] <= 0:
		return
	var bid: int = emp[aid]
	var own := owner_of(c, bid)
	var mine: int = c.household_of(aid)
	if own <= 0 or not c.hh.is_alive(own) or own == mine or c.host.cit_building(bid).is_empty():
		release(c, aid, "their employer is gone")
		return
	credit(c, aid, day)
	var worked: int = int(wk[aid])
	wk[aid] = 0
	dbg[D_PAY] += 1
	if worked * 100 < DC.NOSHOW_PCT * DC.DAY_WORK_TICKS:
		dbg[D_PAY_LOW] += 1
	if dbg_pay.size() < 24:
		var pa: Dictionary = c.host.cit_agent(aid)
		dbg_pay.append(worked * 1000 + int(pa.get("job", 0)) * 10 + (1 if int(pa.get("b", 0)) == bid else 0))
	if hired[aid] < pay_day and worked * 100 < DC.NOSHOW_PCT * DC.DAY_WORK_TICKS:
		var a: Dictionary = c.host.cit_agent(aid)
		if (int(a.get("sick", 0)) > 0 or int(a.get("hurt", 0)) > 0) and sick[aid] < DC.SICK_DAYS:
			sick[aid] += 1
		else:
			miss[aid] += 1
			if miss[aid] >= DC.NOSHOW_DAYS:
				c.log_line("Family %d let a hand go from their %s: missed %d days of work" % [
					c.hh.crest[own], kind_of(c, bid), miss[aid]])
				dbg[D_FIRE_NOSHOW] += 1
				_fired(c, bid, day)
				release(c, aid, "")
				return
	elif worked * 100 >= DC.NOSHOW_PCT * DC.DAY_WORK_TICKS:
		miss[aid] = 0
		sick[aid] = 0
	var want: int = wage[aid]
	var paid := 0
	for r in Defs.FOOD_EAT_ORDER:
		if paid >= want:
			break
		paid += c.transfer(own, mine, r, want - paid)
	if paid < want:
		unpaid[aid] += 1
		if unpaid[aid] >= DC.UNPAID_QUIT_DAYS:
			c.log_line("A hand quit Family %d's %s: unpaid %d days" % [c.hh.crest[own], kind_of(c, bid), unpaid[aid]])
			release(c, aid, "")
			return
	else:
		unpaid[aid] = 0
	if notice[aid] > 0 and day >= notice[aid]:
		release(c, aid, "")

## Fill opening i: the best fresh applicant who qualifies (strictly better score wins; ascending aid, so ties go to
## the lower aid). Stale applications (older than APP_LAPSE_DAYS) are dropped on the way.
func _fill(c, i: int, day: int) -> void:
	var bid: int = op_bid[i]
	var kind := kind_of(c, bid)
	var own := owner_of(c, bid)
	if own <= 0 or kind == "":
		_close(i)
		return
	var lo := apps.bsearch(bid << 32)
	var best := 0
	var bs := -1
	var j := lo
	while j < apps.size() and (apps[j] >> 32) == bid:
		var aid: int = int(apps[j] & 0xffffffff)
		if aid >= na or app[aid] != bid or day - app_day[aid] > DC.APP_LAPSE_DAYS or c.household_of(aid) == own \
				or c.household_of(aid) <= 0:
			apps.remove_at(j)
			if aid < na and app[aid] == bid:
				app[aid] = 0
			continue
		if qualifies(aid, kind):
			var s := score(aid, kind)
			if s > bs:
				bs = s
				best = aid
		j += 1
	dbg[D_FILL] += 1
	if best > 0:
		hire(c, best, bid, offer_for(best, op_wage[i], op_skill[i]), day)
	else:
		dbg[D_FILL_NOAPP] += 1

## Hire aid at bid (the opening's slot is used up): the job becomes HIRED there, applications withdrawn, the going
## wage for the skill moves toward this wage.
func hire(c, aid: int, bid: int, w: int, day: int) -> void:
	_ga(aid)
	_gb(bid)
	_withdraw(aid)
	c.set_job(aid, DC.Job.HIRED, bid)      # on_job_change drops any old employment first
	emp[aid] = bid
	wage[aid] = w
	hired[aid] = day
	unpaid[aid] = 0
	notice[aid] = 0
	miss[aid] = 0
	sick[aid] = 0
	wk[aid] = 0
	var st: PackedInt32Array = _staff.get(bid, PackedInt32Array())
	st.insert(st.bsearch(aid), aid)
	_staff[bid] = st
	var oi := opening_index(bid)
	var s := DC.skill_of_kind(kind_of(c, bid))
	if oi >= 0:
		s = op_skill[oi]
		_close(oi)
	going[s] += (w - going[s]) / DC.WAGE_EMA_DIV
	var own := owner_of(c, bid)
	c.log_line("Family %d hired a %s hand for their %s at %d meals a day" % [
		c.hh.crest[own] if own > 0 else 0, sk.label(aid, s), kind_of(c, bid), w])
	c.count_stat("hires")
	if own > 0:
		_hand_over(c, own, bid)

## Lane v021-jobsbal: a hire past the building's cap (owner_review's swap opening) takes a family hand's post: the
## owner's highest-id member working it steps off and their family reviews (the work pass sends them to the better
## work the opening was posted for; the full building keeps them from walking back).
func _hand_over(c, own: int, bid: int) -> void:
	var b: Dictionary = c.host.cit_building(bid)
	if b.is_empty() or int(b.get("workers", 0)) <= int(b.get("cap", 0)):
		return
	var who := 0
	for m in c.hh.members[own]:
		var a: Dictionary = c.host.cit_agent(m)
		if not a.is_empty() and int(a.get("job", 0)) == DC.Job.BUILDING and int(a.get("jt", 0)) == bid and m > who:
			who = m
	if who <= 0:
		return
	dbg[D_HANDOVER] += 1
	c.set_job(who, DC.Job.NONE, 0)
	c.note(own, "#%d handed their post at the %s to a hire and looks for better work" % [who, kind_of(c, bid)])
	c._queue(own)

## Employment ends (quit, fired, laid off, notice served, workplace gone): the worker is free and their family
## reviews. why != "" writes a family note.
func release(c, aid: int, why: String) -> void:
	if aid >= na or emp[aid] <= 0:
		return
	var bid: int = emp[aid]
	dbg[D_RELEASE] += 1
	_drop(aid)
	var a: Dictionary = c.host.cit_agent(aid)
	if not a.is_empty() and int(a.get("job", 0)) == DC.Job.HIRED:
		c.set_job(aid, DC.Job.NONE, 0)
	var hid: int = c.household_of(aid)
	if hid > 0:
		if why != "":
			c.note(hid, "#%d lost their job at the %s: %s" % [aid, kind_of(c, bid), why])
		c._queue(hid)

## Bookkeeping only (the job itself already changed).
func _drop(aid: int) -> void:
	var bid: int = emp[aid]
	emp[aid] = 0
	wage[aid] = 0
	notice[aid] = 0
	unpaid[aid] = 0
	miss[aid] = 0
	sick[aid] = 0
	wk[aid] = 0
	if _staff.has(bid):
		var st: PackedInt32Array = _staff[bid]
		var k := st.find(aid)
		if k >= 0:
			st.remove_at(k)
		if st.is_empty():
			_staff.erase(bid)
		else:
			_staff[bid] = st

func _close(i: int) -> void:
	op_bid.remove_at(i)
	op_wage.remove_at(i)
	op_day.remove_at(i)
	op_skill.remove_at(i)
	if hr_i > i:
		hr_i -= 1

func _withdraw(aid: int) -> void:
	if aid >= na or app[aid] == 0:
		return
	var key: int = (app[aid] << 32) | aid
	var k := apps.bsearch(key)
	if k < apps.size() and apps[k] == key:
		apps.remove_at(k)
	app[aid] = 0

func _fired(c, bid: int, day: int) -> void:
	_gb(bid)
	b_fire[bid] = day
	c.count_stat("fired")

# --- Facade hooks -------------------------------------------------------------------------------------------------

## citizens.set_job: leaving the hired job (for anything else) ends the employment.
func on_job_change(aid: int, job: int, jt: int) -> void:
	if aid < na and emp[aid] > 0 and not (job == DC.Job.HIRED and jt == emp[aid]):
		dbg[D_QUIT] += 1
		_drop(aid)

func on_agent_removed(aid: int) -> void:
	if aid >= na:
		sk.clear(aid)
		return
	if emp[aid] > 0:
		_drop(aid)
	_withdraw(aid)
	tk[aid] = -1
	hired[aid] = 0
	app_day[aid] = 0
	sk.clear(aid)

func on_building_removed(c, bid: int) -> void:
	var st: PackedInt32Array = hires_of(bid).duplicate()
	for aid in st:
		release(c, aid, "the building is gone")
	var oi := opening_index(bid)
	if oi >= 0:
		_close(oi)
	var lo := apps.bsearch(bid << 32)
	while lo < apps.size() and (apps[lo] >> 32) == bid:
		var aid: int = int(apps[lo] & 0xffffffff)
		if aid < na and app[aid] == bid:
			app[aid] = 0
		apps.remove_at(lo)
	if bid < nb:
		b_loss[bid] = 0; b_loss_day[bid] = -1; b_fire[bid] = -DC.FIRE_GAP_DAYS; q[bid] = 0
		bmax[bid] = 0

# --- Choices hooks ------------------------------------------------------------------------------------------------

## A worker's job search (choices._work_pass, after their job choice): apply to the best of the first MAX_OFFERS
## openings (ascending bid) they qualify for, outside their own family, if its wage value beats what they hold by the
## switch margin (none when jobless, on notice or unpaid); a hire holds MIN_STAY_DAYS first. Openings never set jobs.
func seek(c, aid: int, ls: int, held_job: int, held_value: int, meal: int, day: int) -> void:
	if ls == 1 or op_bid.is_empty():
		return
	_ga(aid)
	var mine: int = c.household_of(aid)
	if held_job == DC.Job.HIRED and emp[aid] > 0:
		held_value = wage_value(aid, meal)    # another opening is weighed against the plain wage, not the hold
	var loose: bool = held_job == DC.Job.NONE or held_value <= 0
	if held_job == DC.Job.HIRED and emp[aid] > 0:
		if notice[aid] > 0 or unpaid[aid] > 0:
			loose = true
		elif day - hired[aid] < DC.MIN_STAY_DAYS:
			dbg[D_SK_STAY] += 1
			return
	var best := 0
	var bv := 0
	var seen := 0
	for i in op_bid.size():
		if seen >= DC.MAX_OFFERS:
			break
		var bid: int = op_bid[i]
		if bid == emp[aid] or owner_of(c, bid) == mine:
			continue
		var kind := kind_of(c, bid)
		if not qualifies(aid, kind):
			continue
		seen += 1
		var val: int = offer_for(aid, op_wage[i], op_skill[i]) * meal
		if ls == 2:
			val = val * DC.ELDER_WORK_PCT / 100
		if val > bv:
			bv = val
			best = bid
	if best == 0:
		dbg[D_SK_NONE] += 1
		return
	if not loose and bv * DC.BP <= held_value * (DC.BP + DC.JOB_SWITCH_BP):
		dbg[D_SK_NOTBETTER] += 1
		return
	if app[aid] == best:
		dbg[D_SK_RENEW] += 1
		app_day[aid] = day
		return
	dbg[D_SK_APPLY] += 1
	_withdraw(aid)
	app[aid] = best
	app_day[aid] = day
	var key: int = (best << 32) | aid
	apps.insert(apps.bsearch(key), key)

## The owner's review of its businesses (end of choices.review; ch's values are this family's). Per finished business
## building, ascending: open a slot when hands are short and a hand pays for itself with WAGE_RESERVE_DAYS of wages
## in food; count loss days (a hand's output worth less than the lowest wage); lay off after LOSS_DAYS with notice;
## replace the worst hand past probation by an applicant BETTER_SCORE better. At most one let go per FIRE_GAP_DAYS.
func owner_review(c, ch, hid: int, meal: int, day: int) -> void:
	var owned: PackedInt32Array = c.owned(hid)
	if owned.is_empty():
		return
	var idle_ad := PackedInt32Array()     # resting adults, ascending (lane v021-jobsbal: a free hand per kind)
	var fam_at := {}
	var n_work := 0                       # working adults of the family (lane v021-jobsbal: the swap's loss test)
	for aid in c.hh.members[hid]:
		var a: Dictionary = c.host.cit_agent(aid)
		if a.is_empty() or int(a.get("ls", 0)) == 1:
			continue
		var job: int = int(a.get("job", 0))
		if job != DC.Job.NONE and int(a.get("ls", 0)) == 0:
			n_work += 1
		if job == DC.Job.NONE:
			if int(a.get("ls", 0)) == 0:
				idle_ad.append(aid)
		elif job == DC.Job.BUILDING:
			fam_at[int(a.get("jt", 0))] = int(fam_at.get(int(a.get("jt", 0)), 0)) + 1
	var food := 0
	for r in Defs.FOOD_EAT_ORDER:
		food += c.hh.claim(hid, r)
	var bill := 0
	for bid in owned:
		for aid in hires_of(bid):
			bill += wage[aid]
	var alt := 0                          # lane v021-jobsbal: what a freed adult hand earns gathering (vp a day)
	for k in DC.COMMONS.size():
		alt = maxi(alt, ch._commons_value(k, 0))
	for bid in owned:
		var kind := kind_of(c, bid)
		if not DC.is_business(kind):
			continue
		dbg[D_OR_CALL] += 1
		var b: Dictionary = c.host.cit_building(bid)
		if b.is_empty() or int(b.get("done", 0)) == 0:
			dbg[D_OR_NOTDONE] += 1
			continue
		_gb(bid)
		var st: PackedInt32Array = hires_of(bid)
		var s := DC.skill_of_kind(kind)
		var val: int = ch._bld_value(kind, 0)
		var base: int = maxi(1, going[s])
		var oi := opening_index(bid)
		var staff: int = int(fam_at.get(bid, 0)) + st.size() + (1 if oi >= 0 else 0)
		# Lane v021-jobsbal: a hand of its own is one that could take this post today: a resting adult who qualifies
		# for the kind. A resting elder, or an adult kept off it by the qualification gate, no longer blocks every
		# opening the family has (and no longer closes a posted one at each review).
		var free_hand := false
		for aid in idle_ad:
			if qualifies(aid, kind):
				free_hand = true
				break
		var cap: int = int(b.get("cap", 0))
		# Lane v021-jobsbal: a business its own family fills is still worth a hire when a family hand could earn more
		# than the wage elsewhere (alt: the best hand gathering, plus the margin) and the post pays its wage too. The
		# hire takes the post and one family hand steps off it (hire -> _hand_over). Measured on seed 12: of ~110
		# reviews of finished businesses, 106 found them full of family hands, so a town of 15 adults posted 1-2
		# openings in 10 days and hired almost nobody.
		var pays: bool = val * 100 >= base * meal * (100 + DC.OWNER_MARGIN) \
			and food >= (bill + base) * DC.WAGE_RESERVE_DAYS
		var swap_ok: bool = pays and int(fam_at.get(bid, 0)) > 0 and st.size() < cap \
			and alt * 100 >= base * meal * (100 + DC.OWNER_MARGIN)
		var swap: bool = swap_ok and staff >= cap
		if oi >= 0:
			dbg[D_OR_HAS] += 1
		elif free_hand:
			dbg[D_OR_IDLE] += 1
		elif staff >= cap and not swap:
			dbg[D_OR_FULL] += 1
		elif val <= 0:
			dbg[D_OR_VAL0] += 1
		elif val * 100 < base * meal * (100 + DC.OWNER_MARGIN):
			dbg[D_OR_VALLOW] += 1
		elif food < (bill + base) * DC.WAGE_RESERVE_DAYS:
			dbg[D_OR_FOOD] += 1
		else:
			dbg[D_OR_SWAP if swap else D_OR_OPEN] += 1
			var at := op_bid.bsearch(bid)
			op_bid.insert(at, bid)
			op_wage.insert(at, base)
			op_day.insert(at, day)
			op_skill.insert(at, s)
			if hr_i > at:
				hr_i += 1
			c.count_stat("openings")
		if oi >= 0 and (free_hand or (staff - 1 >= cap and not swap_ok)):
			dbg[D_OR_CLOSE] += 1
			_close(oi)            # the family has hands of its own again, or the building is full (no swap)
		if st.is_empty():
			b_loss[bid] = 0
			continue
		var low := 1 << 30
		for aid in st:
			low = mini(low, wage[aid])
		# Lane v021-jobsbal: a hire that frees a family hand pays when either covers its wage: its own output, or what
		# the freed hand earns gathering (alt) while a family adult works off this business. Measured (probe 2):
		# judged on output alone, both swap hires were laid off within 2 days when food stopped being short (a
		# forager's spare food fell to 30 %) and the family hands walked back to the business.
		var cover: int = val
		if n_work > int(fam_at.get(bid, 0)):
			cover = maxi(val, alt)
		if cover < low * meal:
			if b_loss_day[bid] != day:
				b_loss_day[bid] = day
				b_loss[bid] += 1
		else:
			b_loss[bid] = 0
		if day - b_fire[bid] < DC.FIRE_GAP_DAYS:
			continue
		var worst := 0
		var ws := 1 << 30
		var any_notice := false
		for aid in st:
			if notice[aid] > 0:
				any_notice = true
				continue
			var sc := score(aid, kind)
			if sc < ws:
				ws = sc
				worst = aid
		if any_notice or worst == 0:
			continue
		var why := ""
		if b_loss[bid] >= DC.LOSS_DAYS:
			dbg[D_FIRE_LOSS] += 1
			why = "the %s is losing money" % kind
			b_loss[bid] = 0
		elif day - hired[worst] >= DC.PROBATION_DAYS:
			var lo := apps.bsearch(bid << 32)
			while lo < apps.size() and (apps[lo] >> 32) == bid:
				var x: int = int(apps[lo] & 0xffffffff)
				if x < na and app[x] == bid and day - app_day[x] <= DC.APP_LAPSE_DAYS and qualifies(x, kind) \
						and score(x, kind) >= ws + DC.BETTER_SCORE:
					dbg[D_FIRE_BETTER] += 1
					why = "a better hand applied"
					break
				lo += 1
		if why != "":
			notice[worst] = day + DC.NOTICE_DAYS
			_fired(c, bid, day)
			var wh: int = c.household_of(worst)
			if wh > 0:
				c.note(wh, "#%d was given notice at the %s: %s" % [worst, kind, why])
			c.log_line("Family %d gave a hand notice at their %s: %s" % [c.hh.crest[hid], kind, why])

# --- Save / hash (only while jobs are on) ------------------------------------------------------------------------

func _agent_rows() -> Array:
	var out: Array = []
	for a in range(1, na):
		if emp[a] == 0 and app[a] == 0 and tk[a] < 0 and hired[a] == 0 and miss[a] == 0 and sick[a] == 0:
			continue
		out.append([a, emp[a], wage[a], hired[a], unpaid[a], notice[a], miss[a], sick[a], wk[a], app[a], app_day[a], tk[a]])
	return out

func _bld_rows() -> Array:
	var out: Array = []
	for b in range(1, nb):
		if b_loss[b] == 0 and b_loss_day[b] < 0 and b_fire[b] == -DC.FIRE_GAP_DAYS and q[b] == 0 and qd[b] == 0 \
				and bmax[b] == 0:
			continue
		out.append([b, b_loss[b], b_loss_day[b], b_fire[b], q[b], qn[b], qd[b], qe[b], bmax[b], bmax_new[b]])
	return out

func _op_rows() -> Array:
	var out: Array = []
	for i in op_bid.size():
		out.append([op_bid[i], op_wage[i], op_day[i], op_skill[i]])
	return out

func to_save() -> Dictionary:
	return {"ag": _agent_rows(), "bd": _bld_rows(), "op": _op_rows(), "ap": Array(apps), "gw": Array(going),
		"t": Array(touched), "pay": Array(pay), "pi": pay_i, "pd": pay_day, "ld": last_day, "hr": hr_i}

func from_save(d: Dictionary) -> void:
	na = 0
	nb = 0
	for arr_name in ["emp", "wage", "hired", "unpaid", "notice", "miss", "sick", "app", "app_day", "b_loss",
			"b_loss_day", "b_fire", "q", "bmax", "bmax_new", "op_bid", "op_wage", "op_day", "op_skill", "touched", "pay"]:
		set(arr_name, PackedInt32Array())
	wk = PackedInt64Array(); tk = PackedInt64Array(); qn = PackedInt64Array(); qd = PackedInt64Array()
	qe = PackedByteArray(); apps = PackedInt64Array()
	_staff = {}
	for r in d.get("ag", []):
		var a: int = int(r[0])
		_ga(a)
		emp[a] = int(r[1]); wage[a] = int(r[2]); hired[a] = int(r[3]); unpaid[a] = int(r[4]); notice[a] = int(r[5])
		miss[a] = int(r[6]); sick[a] = int(r[7]); wk[a] = int(r[8]); app[a] = int(r[9]); app_day[a] = int(r[10])
		tk[a] = int(r[11])
	for r in d.get("bd", []):
		var b: int = int(r[0])
		_gb(b)
		b_loss[b] = int(r[1]); b_loss_day[b] = int(r[2]); b_fire[b] = int(r[3]); q[b] = int(r[4]); qn[b] = int(r[5])
		qd[b] = int(r[6]); qe[b] = int(r[7]); bmax[b] = int(r[8]); bmax_new[b] = int(r[9])
	for r in d.get("op", []):
		op_bid.append(int(r[0])); op_wage.append(int(r[1])); op_day.append(int(r[2])); op_skill.append(int(r[3]))
	for x in d.get("ap", []):
		apps.append(int(x))
	var gw: Array = d.get("gw", [])
	going.resize(DC.SK_COUNT)
	for s in DC.SK_COUNT:
		going[s] = int(gw[s]) if s < gw.size() else DC.CREW_PAY_DEFAULT
	for x in d.get("t", []):
		touched.append(int(x))
	for x in d.get("pay", []):
		pay.append(int(x))
	pay_i = int(d.get("pi", 0))
	pay_day = int(d.get("pd", 0))
	last_day = int(d.get("ld", -1))
	hr_i = int(d.get("hr", 0))
	_rebuild_staff()

func _rebuild_staff() -> void:
	_staff = {}
	for a in range(1, na):
		if emp[a] > 0:
			var st: PackedInt32Array = _staff.get(emp[a], PackedInt32Array())
			st.append(a)          # ascending a: stays sorted
			_staff[emp[a]] = st

func canonical() -> Array:
	return [_agent_rows(), _bld_rows(), _op_rows(), Array(apps), Array(going), Array(touched), Array(pay), pay_i,
		pay_day, last_day, hr_i]
