extends RefCounted
## Self-running citizens: the household review (plan 1.3 needs and values, 1.4 work and build choices).
##
## review(c, hid, tick) takes a snapshot of one household (members, own buildings, open project), recomputes its six
## need satisfactions, values every good for it (integer value points per unit), then:
##   1. work: each working member (ascending id) picks the option worth the most a work-day: an own building, gathering
##      by hand (commons), building its own project, or the works crew. Values are MARGINAL: a person's own food output
##      is left out while their options are scored, so a family keeps exactly as many on food as it needs. A person
##      changes job only for SWITCH_BP more value (no flapping); ties keep the lower option index.
##   2. build: with no open project, the household picks one: a home first when it has none (roofs before the first
##      night), else the best of home upgrade / food building / raw building / workshop by
##      gain_day * PAYBACK_DAYS - cost_vp; no non-food project while food is under FOOD_FIRST_BP. A started project
##      goes to the planner for a site, and the work pass runs again so hands move to it at once.
## Every change writes one reason line (households.note). `c` is the facade (citizens.gd); this file never touches
## the colony except through c.host. Integer only.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const Jobs = preload("res://sim/citizens/jobs.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-CIT: upgrade costs and levels (static tables only)

const RES := DC.RES
const BP := DC.BP
const FOOD := Defs.Res.FOOD

var v := PackedInt64Array()       # value per unit to the household under review (vp)
var lack := PackedInt64Array()    # goods its project (open, or being chosen) still lacks
var need_r := PackedInt64Array()  # the project's whole remaining need per good (lack = need_r - held, floored at 0)
var _c = null                     # the facade, during a review
# snapshot of the household under review
var hid := 0
var workers := PackedInt32Array()     # members who work (adults, elders), ascending
var wls := PackedInt32Array()         # their life stage
var wjob := PackedInt32Array()        # their job (DC.Job) and target
var wjt := PackedInt32Array()
var n_members := 0
var eat_half := 0
var need_day := 0                     # meals a day
var need_2d := 0                      # meals for FOOD_DAYS_FULL days
var held_meals := 0
var prod_day := 0                     # food a day from its members' current jobs
var home_bid := 0
var beds := 0
## Beds the family wants: n_members, or one more when its home is full and it has a couple (lane cit-grow: a full
## home could never have a child, and beds < n_members alone never asked for a bigger one).
var want := 0
var home_level := 0
var home_up := false                   # v0.2.4 LV-CIT: the home is mid-upgrade (no new bigger home meanwhile)
var home_pos := Vector2i.ZERO
var own_ids := PackedInt32Array()
var own_kind := PackedStringArray()
var own_done := PackedByteArray()
var own_workers := PackedInt32Array()
var own_cap := PackedInt32Array()
var levy := 0
var wpct := 100
var site := 0
var site_on_hand := false
var site_left := 0
var project_gain := 0
var stage := 1
## Lane cit-herd: per good, a day of output of the household's own finished businesses making it (sale stock: it
## keeps working for the market past its keep while the good is short there, up to this much more).
var sell_cap := PackedInt32Array()
# the town's business pipeline, by DC.BUSINESS_KINDS index (filled by _pipeline during a project choice)
var _pn_plan := PackedInt32Array()    # other households' open plans of the kind (siting, supplying, building)
var _pn_fail := PackedInt32Array()    # 1 while any household's siting of the kind failed lately (fail_until)
var _pn_all := PackedInt32Array()     # buildings of the kind (built or under construction) + sites still being chosen
# best option bookkeeping during one person's choice
var _bj := 0
var _bjt := 0
var _bv := -1
var _bn := PackedInt32Array([0, 0])   # the best option's name as [job, target] (lane cit-perf: named only for a note)
var _sv := -1
var _sn := PackedInt32Array([0, 0])   # the next best's
var _cv := -1
var _spec := false                    # lane v021-H1: the next _start is a housebuilder's house (to sell or let)

func _init() -> void:
	v.resize(RES)
	lack.resize(RES)
	need_r.resize(RES)
	sell_cap.resize(RES)
	_pn_plan.resize(DC.BUSINESS_KINDS.size())
	_pn_fail.resize(DC.BUSINESS_KINDS.size())
	_pn_all.resize(DC.BUSINESS_KINDS.size())

## One household review. Returns the number of decisions made (job changes + a project started).
func review(c, h: int, tick: int) -> int:
	_c = c
	var pon: bool = c.prof_clock.is_valid()       # lane v021-citperf: attribution only (c.prof 15..19)
	var pt: int = int(c.prof_clock.call()) if pon else 0
	_snapshot(h)
	_needs(-1)
	_values()
	if pon:
		pt = c._lap(15, pt)
	# v0.2.1 housing (lane v021-H1): rent, sales, finished home plans and moves, once per review (never per tick)
	if c.jobs_on and c.hh.housing != null and c.hh.housing.review(c, self, h, tick) != 0:
		_snapshot(h)
		_needs(-1)
		_values()
	if c.jobs_on and not c.chartered:   # v0.2.2 storage (lane v022-storage): own stores, rent paid, room rented
		c.hh.st().review(c, self, h, tick)
	if pon:
		pt = c._lap(16, pt)
	var made := _work_pass(tick)
	if pon:
		pt = c._lap(17, pt)
	if _upgrade_pass(tick):            # v0.2.4 LV-CIT (building-levels 4.3): grow a building in place first
		made += 1
	if c.hh.plan_state[h] == DC.Plan.NONE and _choose_project(tick):
		made += 1
		_snapshot(h)
		_needs(-1)
		_values()
		made += _work_pass(tick)
	if pon:
		pt = c._lap(18, pt)
	if c.jobs_on:        # v0.2.1 jobs (J1): the owner posts openings / lets hands go with this family's values
		c.jobs.owner_review(c, self, h, maxi(v[FOOD], int(DC.BASE_VP[FOOD])), int(c.host.cit_day()))
	if pon:
		c._lap(19, pt)
	_c = null
	return made

## Lane v021-citperf (jobs on): one phase of a phased review (citizens._phased_step), on a fresh snapshot. Phases:
## 1 housing, 2 the work pass, 3 the project pick (only with no plan), 4 the new project's work pass, 5 the owner
## review. Returns the next phase, or 0 when the review is done.
func review_phase(c, h: int, tick: int, ph: int) -> int:
	_c = c
	var pon: bool = c.prof_clock.is_valid()       # bench only (citizens.prof slot 24)
	var pt: int = int(c.prof_clock.call()) if pon else 0
	_snapshot(h)
	_needs(-1)
	_values()
	if pon:
		c._lap(24, pt)
	var nx := 0
	match ph:
		1:
			if c.hh.housing != null:
				c.hh.housing.review(c, self, h, tick)
			if not c.chartered:           # lane v022-storage (phased reviews run with jobs on only)
				c.hh.st().review(c, self, h, tick)
			nx = 2
		2:
			_work_pass(tick)
			nx = 3
		3:
			_upgrade_pass(tick)           # v0.2.4 LV-CIT (building-levels 4.3)
			nx = 4 if c.hh.plan_state[h] == DC.Plan.NONE and _choose_project(tick) else 5
		4:
			_work_pass(tick)
			nx = 5
		_:
			c.jobs.owner_review(c, self, h, maxi(v[FOOD], int(DC.BASE_VP[FOOD])), int(c.host.cit_day()))
	_c = null
	return nx

## Values only (market day offers and wants use the same numbers as the review).
func value_snapshot(c, h: int) -> void:
	_c = c
	_snapshot(h)
	_needs(-1)
	_values()
	_c = null

# --- Snapshot ---------------------------------------------------------------------------------------------------

func _snapshot(h: int) -> void:
	hid = h
	var host = _c.host
	var hh = _c.hh
	workers.resize(0)
	wls.resize(0)
	wjob.resize(0)
	wjt.resize(0)
	var mem: PackedInt32Array = hh.members[h]
	n_members = mem.size()
	eat_half = 0
	var hungry := 0
	var adults := 0
	for aid in mem:
		var a: Dictionary = host.cit_agent(aid)
		var ls: int = int(a.get("ls", 0))
		if int(a.get("hunger", 0)) > 0:
			hungry += 1
		eat_half += int(DC.EAT_HALF[clampi(ls, 0, 2)])
		if ls == 0:
			adults += 1
		if ls != 1:
			workers.append(aid)
			wls.append(ls)
			wjob.append(int(a.get("job", 0)))
			wjt.append(int(a.get("jt", 0)))
	hh.hungry[h] = hungry
	need_day = eat_half * DC.MEALS_PER_DAY / 2
	need_2d = need_day * DC.FOOD_DAYS_FULL
	held_meals = 0
	for r in Defs.FOOD_EAT_ORDER:
		held_meals += hh.claim(h, r) * int(Defs.MEAL_VALUE[r])
	levy = _c.gov.levy_bp()
	wpct = _c.gov.work_pct()
	stage = int(host.cit_stage())
	own_ids.resize(0)
	own_kind.resize(0)
	own_done.resize(0)
	own_workers.resize(0)
	own_cap.resize(0)
	home_bid = hh.home[h]
	beds = 0
	home_level = 0
	home_up = false
	home_pos = host.cit_center()
	for bid in _c.owned(h):
		var b: Dictionary = host.cit_building(bid)
		if b.is_empty():
			continue
		var kind: String = str(b.get("kind", ""))
		own_ids.append(bid)
		own_kind.append(kind)
		own_done.append(1 if bool(b.get("done", false)) else 0)
		own_workers.append(int(b.get("workers", 0)))
		own_cap.append(int(b.get("cap", 0)))
		if bid == home_bid:
			beds = int(b.get("beds", 0))
			home_level = int(DC.HOME_LEVEL.get(kind, 0))
			home_up = int(b.get("up", 0)) > 0
			home_pos = Vector2i(int(b.get("x", 0)), int(b.get("y", 0)))
	if _c.jobs_on and home_bid != 0 and home_level == 0:   # lane v021-H1: a rented home (another family owns it)
		var rh: Dictionary = host.cit_building(home_bid)
		if not rh.is_empty():
			beds = int(rh.get("beds", 0))
			home_level = int(DC.HOME_LEVEL.get(str(rh.get("kind", "")), 0))
			home_pos = Vector2i(int(rh.get("x", 0)), int(rh.get("y", 0)))
	want = n_members + 1 if home_bid != 0 and beds <= n_members and adults >= 2 else n_members
	sell_cap.fill(0)
	for j in own_ids.size():
		if own_done[j] == 1 and DC.UNITS_DAY.has(own_kind[j]):
			var su: Array = DC.UNITS_DAY[own_kind[j]]
			sell_cap[int(su[0])] += int(su[1]) * own_cap[j] * (DC.FOOD_SELL_DAYS if int(su[0]) == FOOD else 1)
	lack.fill(0)
	need_r.fill(0)
	site = 0
	site_on_hand = false
	site_left = 0
	var st: int = hh.plan_state[h]
	if st == DC.Plan.SUPPLYING or st == DC.Plan.BUILDING:
		site = hh.plan_site[h]
		var sb: Dictionary = host.cit_building(site)
		if not sb.is_empty():
			site_left = int(sb.get("left", 0))
			var nr: Array = sb.get("need_res", [])
			site_on_hand = true
			for r in mini(nr.size(), RES):
				need_r[r] = int(nr[r])
				var miss: int = int(nr[r]) - hh.claim(h, r)
				if miss > 0:
					lack[r] = miss
					site_on_hand = false
	elif st == DC.Plan.SITING:
		_cost_lack(hh.plan_kind[h])

## lack[r] = what the household still needs of a kind's cost.
func _cost_lack(kind: String) -> void:
	lack.fill(0)
	need_r.fill(0)
	if not Defs.has_kind(kind):
		return
	var cost: Array = Defs.bdef(kind)["cost"]
	for r in mini(cost.size(), RES):
		need_r[r] = int(cost[r])
		var miss: int = int(cost[r]) - _c.hh.claim(hid, r)
		if miss > 0:
			lack[r] = miss

func _holds_cost(kind: String) -> bool:
	var cost: Array = Defs.bdef(kind)["cost"]
	for r in mini(cost.size(), RES):
		if _c.hh.claim(hid, r) < int(cost[r]):
			return false
	return true

# --- Needs and values (plan 1.3) --------------------------------------------------------------------------------

func need_mult(k: int) -> int:
	return BP + int(DC.MULT_BP[k]) * (BP - _c.hh.get_sat(hid, k)) / BP

## Recompute the six satisfactions; `skip` = a worker index whose own food output is left out (marginal value).
func _needs(skip: int) -> void:
	var hh = _c.hh
	_food_sat(skip)
	var shelter := DC.SAT_ROUGH
	var fire: bool = _c.has_campfire()
	if home_bid > 0:
		shelter = BP if beds >= n_members else BP * beds / maxi(1, n_members)
	elif fire:
		shelter = DC.SAT_CAMPFIRE
	hh.set_sat(hid, DC.Tier.SHELTER, shelter)
	hh.set_sat(hid, DC.Tier.WARMTH, BP if home_bid > 0 or fire else 0)
	var tools := BP
	if stage >= 3 and workers.size() > 0:
		tools = mini(BP, hh.claim(hid, Defs.Res.PARTS) * BP / workers.size())
	hh.set_sat(hid, DC.Tier.TOOLS, tools)
	var kinds := 0
	for r in Defs.FOOD_EAT_ORDER:
		if hh.claim(hid, r) > 0:
			kinds += 1
	var comfort: int = home_level * DC.HOME_COMFORT_BP + (2000 if hh.claim(hid, Defs.Res.CLOTH) > 0 else 0) \
		+ (1500 if kinds >= 2 else 0)
	hh.set_sat(hid, DC.Tier.COMFORT, comfort)
	hh.set_sat(hid, DC.Tier.WANTS, BP)

## Tier 1 alone: the only tier a member's own job moves, so the per-person pass recomputes just this (CPU: the
## other five tiers and the non-food values cannot change while one household's jobs are being chosen).
func _food_sat(skip: int) -> void:
	prod_day = _food_prod(skip)
	var food := BP
	if need_2d > 0:
		food = mini(BP, (held_meals + prod_day * DC.FOOD_DAYS_FULL) * BP / need_2d)
	_c.hh.set_sat(hid, DC.Tier.FOOD, food)

func _values() -> void:
	var m_food := _food_mult()
	for r in RES:
		v[r] = _value_of(r, m_food)
	_project_floor()

func _project_floor() -> void:
	# TUNING (cit0, shadow run): a good the open project still lacks is worth at least the project's payback spread
	# over the units still missing (the same sum the build option uses: gain_day x PAYBACK_DAYS). With the flat x2
	# alone, a family 1 log short of its forager valued that log at 40 vp while food (70 % covered) beat it, so it
	# never fetched the log and its project held a colony-wide slot for the whole hour.
	var pk: String = _c.hh.plan_kind[hid]
	if pk == "":
		return
	if not DC.FOOD_KINDS.has(pk) and _c.hh.get_sat(hid, DC.Tier.FOOD) < DC.FLOOR_FOOD_BP:
		return                     # lane cit-herd: food first (FLOOR_FOOD_BP); a food project keeps its floor (cit-bal)
	var tl := 0
	for r in RES:
		tl += lack[r]
	if tl <= 0:
		return
	var pu: int = maxi(_gain_day(pk), DC.cost_vp(pk) / DC.PAYBACK_DAYS + 1) * DC.PAYBACK_DAYS / tl
	for r in RES:
		if lack[r] > 0 and int(DC.GOOD_TIER[r]) != DC.Tier.FOOD:
			v[r] = maxi(v[r], pu)

## Per person in the work pass: only the food-tier goods change value with whose output is left out.
func _values_food() -> void:
	var m_food := _food_mult()
	for r in Defs.FOOD_EAT_ORDER:
		v[r] = _value_of(r, m_food)

## Food's multiplier: steep while tier 1 is short; surplus (what it fetches at market) once covered; nothing once
## the family holds FOOD_DAYS_FULL days of meals in hand. TUNING (cit0, from the stub's numbers before any run):
## with spare goods always worth 30 %, a covered family gathers food, logs and stone for ever (any positive value
## beats resting); the depots fill, ALL output pauses (food included) and logs that nobody eats can fill the store
## until the town starves. Nobody works for goods it can neither eat, use nor sell, so past the keep it rests.
## Lane cit-herd: food is a market good like any other now that families no longer each build their own food: while
## food was short at the last market day, food past the keep is worth its surplus value up to SURPLUS_KEEP meals (by
## hand, like a spare log), or a day of its output for a food business (a finished farm or forager of its own). The
## market day offers what is held past RESERVE_FOOD_DAYS, so the extra goes to the families short of it.
func _food_mult() -> int:
	if _c.hh.get_sat(hid, DC.Tier.FOOD) < BP:
		return need_mult(DC.Tier.FOOD)
	if held_meals >= need_2d:
		if _c.short_days[FOOD] > 0 and held_meals < need_2d + maxi(DC.SURPLUS_KEEP, sell_cap[FOOD]):
			return DC.SURPLUS_BP
		return 0
	return DC.SURPLUS_BP

func _value_of(r: int, m_food: int) -> int:
	var tier: int = DC.GOOD_TIER[r]
	var m := DC.SURPLUS_BP
	if tier == DC.Tier.FOOD:
		m = m_food
	elif lack[r] > 0:
		m = maxi(need_mult(tier if tier >= 0 else DC.Tier.SHELTER), BP) * DC.PROJECT_BONUS_BP / BP
	elif _c.hh.claim(hid, r) >= maxi(DC.SURPLUS_KEEP, sell_cap[r]) or _c.short_days[r] <= 0:
		# TUNING (cit0): spare goods past a market day's worth are worth nothing (see _food_mult); and (shadow run) a
		# spare good fetches its 30 % only while the market wants it (short at the last market day): unwanted stone
		# and logs gathered "to sell" filled the crate, and a full crate pauses all output, food included.
		# Lane cit-herd: a business keeps a day of its own output for sale (sell_cap), since one sawmill now serves the
		# town's planks gap instead of nine each stocking 20.
		m = 0
	var sb: int = _c.short_bp[r]
	if sb > 0:
		m = m * mini(DC.SHORT_CAP_BP, BP + sb) / BP
	return int(DC.BASE_VP[r]) * m / BP

## Food a day from the members' current jobs (own food buildings, food by hand, crew pay in meals). TUNING (cit0):
## what they make counts net of the levy (the public's share is not theirs to eat); counted gross, a family's food
## looked covered while it ate 15 % more than it kept, so its buffer sat at zero and every night ran on rations.
func _food_prod(skip: int) -> int:
	var made := 0
	var paid := 0
	for i in workers.size():
		if i == skip:
			continue
		var job: int = wjob[i]
		if job == DC.Job.CREW:
			paid += _crew_pay_can(true)
		elif job == DC.Job.BOUNTY:             # lane gov-laws: a bounty pays meals
			paid += _bounty_meals(wjt[i], wls[i])
		elif _job_out(job, wjt[i]) == FOOD:
			made += _job_units(job, wjt[i], wls[i])
	return made * (BP - levy) / BP + paid

func _pct(ls: int) -> int:
	return (DC.ELDER_WORK_PCT if ls == 2 else 100) * wpct / 100

func _own_index(bid: int) -> int:
	return own_ids.find(bid)

## The good a job produces (-1 none) and how many a day for a person of life stage ls.
func _job_out(job: int, jt: int) -> int:
	if job == DC.Job.COMMONS:
		return jt
	if job == DC.Job.BUILDING:
		var j := _own_index(jt)
		if j >= 0 and DC.UNITS_DAY.has(own_kind[j]):
			return int(DC.UNITS_DAY[own_kind[j]][0])
	return -1

func _job_units(job: int, jt: int, ls: int) -> int:
	if job == DC.Job.COMMONS:
		for k in DC.COMMONS.size():
			if int(DC.COMMONS[k][0]) == jt:
				return int(DC.UNITS_DAY[str(DC.COMMONS[k][1])][1]) * DC.COMMONS_PCT / 100 * _pct(ls) / 100
		return 0
	if job == DC.Job.BUILDING:
		var j := _own_index(jt)
		if j >= 0 and own_done[j] == 1 and DC.UNITS_DAY.has(own_kind[j]):
			return int(DC.UNITS_DAY[own_kind[j]][1]) * _pct(ls) / 100
	return 0

# --- Work (plan 1.4) --------------------------------------------------------------------------------------------

func _work_pass(tick: int) -> int:
	var made := 0
	var pon: bool = _c.prof_clock.is_valid()       # lane v021-citperf: attribution only (c.prof 20..22)
	var pt := 0
	var builders := 0
	for i in workers.size():
		if wjob[i] == DC.Job.SITE and site > 0 and wjt[i] == site:
			builders += 1
	project_gain = 0
	if site > 0:
		project_gain = maxi(_gain_day(_c.hh.plan_kind[hid]), DC.cost_vp(_c.hh.plan_kind[hid]) / DC.PAYBACK_DAYS + 1)
	# Lane cit-idle r2 (lead, decision C): a token pay (no more than a comfortable family's ask, 1 meal a day) draws
	# only a family with nothing it can gather: every commons good marked dry. A family with real work keeps at it.
	var crew_join: bool = _c.gov.crew_pay > DC.CREW_ASK_MEALS or _all_dry()
	if crew_join and not _c.crew_hires(hid):
		crew_join = false            # lane cit-idle4 (bit 512): the auto crew never hires a family with no home
	for i in workers.size():
		var aid: int = workers[i]
		var ls: int = wls[i]
		var cur_job: int = wjob[i]
		var cur_jt: int = wjt[i]
		if cur_job == DC.Job.STUDY:
			continue     # v0.2.1 jobs: a student's day belongs to the school (J3a), not the family's work pass
		if cur_job == DC.Job.CREW and _c.crew_held(aid) and _c.hh.hungry[hid] == 0 and _crew_pay_can(true) > 0:
			continue     # lane cit-idle r2: hired for the day, stays till paid at sunrise (unless hungry or unpaid)
		_food_sat(i)
		_values_food()
		var pg := project_gain
		if site > 0 and DC.FOOD_KINDS.has(_c.hh.plan_kind[hid]):
			# TUNING (cit-bal, harness Easy s10): a food project's gain is judged with food as short as it is for
			# this worker (the satisfaction without their output, as the food options above). Judged with the
			# household's, which counts the members' hand gathering as covering food, the farm looked worth little
			# while each member's by-hand food looked urgent: nobody fetched its 32 logs for the whole hour.
			for r in RES:
				if lack[r] > 0 and int(DC.GOOD_TIER[r]) != DC.Tier.FOOD:
					v[r] = _value_of(r, 0)
			_project_floor()
			pg = maxi(_gain_day(_c.hh.plan_kind[hid]), DC.cost_vp(_c.hh.plan_kind[hid]) / DC.PAYBACK_DAYS + 1)
		_bj = DC.Job.NONE
		_bjt = 0
		_bv = 0
		_bn[0] = DC.Job.NONE
		_sv = 0
		_sn[0] = DC.Job.NONE
		_cv = 0 if cur_job == DC.Job.NONE else -1
		for j in own_ids.size():
			var kind: String = own_kind[j]
			if own_done[j] == 0 or not DC.UNITS_DAY.has(kind):
				continue
			var mine: bool = cur_job == DC.Job.BUILDING and cur_jt == own_ids[j]
			if not mine and own_workers[j] >= own_cap[j]:
				continue
			if not mine and _c.jobs_on and not _c.jobs.qualifies(aid, kind):
				continue     # v0.2.1 jobs: the qualification gate (DC.QUAL_OF_KIND) holds for family hands too
			_consider(DC.Job.BUILDING, own_ids[j], _bld_value(kind, ls), cur_job, cur_jt)
		for k in DC.COMMONS.size():
			var r: int = int(DC.COMMONS[k][0])
			_consider(DC.Job.COMMONS, r, _commons_value(k, ls), cur_job, cur_jt)
		if site > 0 and site_on_hand and site_left > 0:
			var mine2: bool = cur_job == DC.Job.SITE and cur_jt == site
			if mine2 or builders < DC.MAX_BUILDERS:
				var sv: int = pg * DC.PAYBACK_DAYS * DC.DAY_WORK_TICKS / maxi(1, site_left) * _pct(ls) / 100
				_consider(DC.Job.SITE, site, sv, cur_job, cur_jt)
		if cur_job == DC.Job.CREW or (crew_join and _c.crew_open()):
			_consider(DC.Job.CREW, 0, _crew_value(cur_job == DC.Job.CREW), cur_job, cur_jt)
		for b in _c.gov.bounties:              # lane gov-laws: Owen's bounties, ascending id
			if _c.commons_dry(hid, int(b.res)):
				_consider(DC.Job.BOUNTY, int(b.id), 0, cur_job, cur_jt)
				continue
			_consider(DC.Job.BOUNTY, int(b.id), _bounty_meals(int(b.id), ls) * maxi(v[FOOD], int(DC.BASE_VP[FOOD])),
				cur_job, cur_jt)
		if cur_job == DC.Job.HIRED and _c.jobs_on:   # v0.2.1 jobs: the hired job is worth its wage to the family
			# lane v021-jobsbal: held at more than the plain wage while in good standing (jobs.hold_value)
			_consider(DC.Job.HIRED, cur_jt, _c.jobs.hold_value(aid, maxi(v[FOOD], int(DC.BASE_VP[FOOD]))), cur_job, cur_jt)
		if _bj == DC.Job.NONE:
			_next_work(cur_job, cur_jt, builders)
		var same: bool = _bj == cur_job and _bjt == cur_jt
		var go := false
		if not same:
			if _cv < 0 or cur_job == DC.Job.NONE:
				go = _bj != DC.Job.NONE or cur_job != DC.Job.NONE
			elif _cv == 0:
				go = true     # its job is worth nothing to the family now: take the best, or rest (no friction)
			else:
				go = _bv * BP > _cv * (BP + DC.SWITCH_BP)
		if not go and cur_job == DC.Job.CREW:
			_c.crew_stay(aid)   # lane cit-idle r2: paid and staying: hired again for today
		if go:
			if pon:
				pt = int(_c.prof_clock.call())
			_c.set_job(aid, _bj, _bjt)
			if pon:
				pt = _c._lap(22, pt)
			if cur_job == DC.Job.BUILDING:
				var oj := _own_index(cur_jt)
				if oj >= 0:
					own_workers[oj] -= 1
			if _bj == DC.Job.BUILDING:
				var nj := _own_index(_bjt)
				if nj >= 0:
					own_workers[nj] += 1
			if cur_job == DC.Job.SITE:
				builders -= 1
			if _bj == DC.Job.SITE:
				builders += 1
			wjob[i] = _bj
			wjt[i] = _bjt
			made += 1
			if pon:
				pt = int(_c.prof_clock.call())
			var who := "elder" if ls == 2 else "adult"
			if _bj == DC.Job.NONE:
				_c.note(hid, "%s #%d rests: needs met, and nothing they could make is short at market. Food %d%% covered." % [
					who, aid, _c.hh.get_sat(hid, DC.Tier.FOOD) / 100])
			elif _bv == 0:
				_c.note(hid, "%s #%d: nothing they could make is short at market; meanwhile %s. Food %d%% covered." % [
					who, aid, _job_name(_bn), _c.hh.get_sat(hid, DC.Tier.FOOD) / 100])
			else:
				_c.note(hid, "%s #%d: %s, worth %d a day (next best: %s, %d). Food %d%% covered without them." % [who,
					aid, _job_name(_bn), _bv, _job_name(_sn), _sv, _c.hh.get_sat(hid, DC.Tier.FOOD) / 100])
			if pon:
				_c._lap(21, pt)
		if _c.jobs_on:   # v0.2.1 jobs: apply to a better-paid opening (jobs.gd fills it; this never sets a job)
			if pon:
				pt = int(_c.prof_clock.call())
			_c.jobs.seek(_c, aid, ls, wjob[i], _bv if go else maxi(_cv, 0), maxi(v[FOOD], int(DC.BASE_VP[FOOD])),
				int(_c.host.cit_day()))
			if pon:
				_c._lap(20, pt)
	_needs(-1)
	_values()
	return made

## Lane cit-idle, the hook for an able adult or elder whose every option is worth 0 to the family (J1 slots in here).
## The step-2 order is already kept by the values above: the family's own business or site, then a bounty, then the
## works crew (always worth its pay while a place is open and the public food can pay it; host._crew_auto opens places
## while public jobs stand empty), then hand gathering of a good not marked dry; else no job, and the colony's idle
## think hauls and feeds workshops (Colony._think_idle). Measured (cit-idle ablation, s1/s11 180 min): picking work
## worth 0 here (own business, the dearest commons good) filled the town storage with goods nobody needed, crowded out
## the food and ran the public food down (s1 pop 54 vs 56, public food 165 vs 583), so nothing is picked at 0 today.
## J1 (v0.2.1 wage jobs): after the charter a posted wage job paid in coins is picked here (_pick0, value left at 0
## so any option worth something still wins at the next review).
## Lane cit-idle2 (bit 2, round 2 measure): an adult with nothing worth doing gathers food by hand while the public
## food could not pay one more crew place (host.pub_food_short): the levy on it is what pays the works crew (herd got
## its public food this way). Food only (the dearest good filled the storage, above); never a good marked dry (no
## room, or none in reach of home), so the old idle stander with no food in reach still rests.
## Lane cit-idle4 (bit 32768; round 4c player s1: work 11.96 vs herd 15.59, 13 adults a day resting with the public food
## banked): also while the town's storage is under three quarters full (host.hand_food_room). Food is eaten, so it
## never piles like the dearest good did; the last quarter stays for the goods the sites and workshops need.
func _next_work(_cur_job: int, _cur_jt: int, _builders: int) -> void:
	if (_c.idle_mode & 2) != 0 and not _c.commons_dry(hid, FOOD) and (_c.host.pub_food_short() \
			or ((_c.idle_mode & 32768) != 0 and _c.host.hand_food_room())):
		_pick0(DC.Job.COMMONS, FOOD)

func _pick0(job: int, jt: int) -> void:
	_bj = job
	_bjt = jt
	_bn[0] = job
	_bn[1] = jt

func _consider(job: int, jt: int, val: int, cur_job: int, cur_jt: int) -> void:
	if job == cur_job and jt == cur_jt:
		_cv = val
	if val > _bv:
		if _bj != DC.Job.NONE or _bv > 0:
			_sv = _bv
			_sn[0] = _bn[0]
			_sn[1] = _bn[1]
		_bj = job
		_bjt = jt
		_bv = val
		_bn[0] = job
		_bn[1] = jt
	elif val > _sv:
		_sv = val
		_sn[0] = job
		_sn[1] = jt

## An option's words for the family's notes (lane cit-perf: built only when a note is written; the work pass used
## to format one per option per person). Same text as before.
func _job_name(n: PackedInt32Array) -> String:
	match n[0]:
		DC.Job.BUILDING:
			var j := _own_index(n[1])
			return "work their %s" % (own_kind[j] if j >= 0 else "")
		DC.Job.COMMONS:
			return "gather %s by hand" % Defs.RES_NAMES[n[1]]
		DC.Job.SITE:
			return "build their %s" % _c.hh.plan_kind[hid]
		DC.Job.CREW:
			return "join the works crew"
		DC.Job.HIRED:
			return "keep their hired job at the %s" % (_c._bkind[n[1]] if n[1] > 0 and n[1] < _c._bkind.size() else "")
		DC.Job.BOUNTY:
			var b: Dictionary = _c.gov.bounty(n[1])
			return "take bounty %d on %s" % [n[1], Defs.RES_NAMES[int(b.res)] if not b.is_empty() else "goods"]
	return "rest"

## The works crew (plan 1.4 "the posted pay in kind at v", plan 3 "adults volunteer when the pay beats their best
## option"; lane cit-crew). Before: pay * v[FOOD] * work pct, so a family with its food covered valued a meal of pay at
## the 30 % surplus price (or 0 with 2 days in hand) and 5 meals scored ~30-100 a day against 51+ for berries by hand:
## the crew never filled at any pay. Now, in the same units as the other options (vp a day to this family):
##   pay  = the posted meals a day, flat per person (a wage: elders and the work-day law do not cut it), but only what
##          the public food can cover today across the crew (an empty public stock pays nothing, so nobody joins);
##   each meal counts at the family's value of food (high when it is short) and never below the meal's base value
##          (the public pays the posted wage every sunrise whatever the family holds; surplus berries only fetch 30 %);
##   less the family's ask: CREW_ASK_MEALS at full comfort (food, shelter, warmth met), less as they fall short.
## Who volunteers first: families whose food is covered without this person and with no project short of goods (their
## other work is worth little); a family short of food values meals highly, but a day by hand yields more of them than
## the default pay, so it keeps its own hands on food (the starvation guard falls out of the same marginal values).
func _crew_value(on_crew: bool) -> int:
	var pay := _crew_pay_can(on_crew)
	if pay <= 0:
		return 0
	var meal: int = maxi(v[FOOD], int(DC.BASE_VP[FOOD]))
	var hh = _c.hh
	var comfort: int = (hh.get_sat(hid, DC.Tier.FOOD) + hh.get_sat(hid, DC.Tier.SHELTER)
		+ hh.get_sat(hid, DC.Tier.WARMTH)) / 3
	var ask: int = DC.CREW_ASK_MEALS * int(DC.BASE_VP[FOOD]) * comfort / BP
	return maxi(0, pay * meal - ask)

## Lane cit-idle r2: every commons good of this family is marked dry (no room in storage, or none in reach of home).
func _all_dry() -> bool:
	for k in DC.COMMONS.size():
		if not _c.commons_dry(hid, int(DC.COMMONS[k][0])):
			return false
	return true

## Meals a day the public can pay one crew member (the posted pay, capped by public food over the crew incl. them).
func _crew_pay_can(on_crew: bool) -> int:
	var pay: int = _c.gov.crew_pay
	if pay <= 0:
		return 0
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += int(_c.pub[r])
	var n: int = _c.crew_ids().size() + (0 if on_crew else 1)
	return mini(pay, pf / maxi(1, n))

## Lane gov-laws: meals a day bounty `id` pays one taker of life stage ls: what they gather by hand a day (the commons
## rate, cut by age and the work day; at most what the bounty still asks) times the reward per 10, capped by the
## public food that pays it. 0 = no such open bounty. The work pass values it at a meal's worth (never below base).
func _bounty_meals(id: int, ls: int) -> int:
	var b: Dictionary = _c.gov.bounty(id)
	if b.is_empty():
		return 0
	var units := 0
	for k in DC.COMMONS.size():
		if int(DC.COMMONS[k][0]) == int(b.res):
			units = int(DC.UNITS_DAY[str(DC.COMMONS[k][1])][1]) * DC.COMMONS_PCT / 100 * _pct(ls) / 100
	units = mini(units, int(b.units) - int(b.done))
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += int(_c.pub[r])
	return mini(units * int(b.reward) / 10, pf)

func _bld_value(kind: String, ls: int) -> int:
	var u: Array = DC.UNITS_DAY[kind]
	var out: int = int(u[0])
	var units: int = int(u[1]) * _pct(ls) / 100
	# Lane cit-herd: a food business sells. While food was short at the last market day (wanted > offered, so the
	# clearing price heads to its cap) its output below the sale stock is worth that price, not the 30 % a spare
	# hand-gathered meal fetches: at 30 % a farm's 15 a day lost to 42 logs by hand, so built farms stood idle
	# while families went hungry (no-player seed 2: 3 farms, nobody on them).
	var vo: int = v[out]
	if out == FOOD and vo > 0 and _c.short_days[FOOD] > 0:
		vo = maxi(vo, int(DC.BASE_VP[FOOD]) * DC.MARKET_MAX_BP / BP)
	var val: int = units * vo * (BP - levy) / BP
	var inr: int = int(u[2])
	if inr >= 0:
		var inn: int = int(u[3]) * _pct(ls) / 100
		var have: int = _c.hh.claim(hid, inr)
		if have <= 0 or inn <= 0:
			return 0
		if have < inn:
			val = val * have / inn
			inn = have
		val -= inn * v[inr]
	return maxi(0, val)

func _commons_value(k: int, ls: int) -> int:
	var r: int = int(DC.COMMONS[k][0])
	if _c.commons_dry(hid, r):
		return 0                     # lane cit-idle: no room for it, or none in reach of home (citizens.mark_dry)
	var units: int = int(DC.UNITS_DAY[str(DC.COMMONS[k][1])][1]) * DC.COMMONS_PCT / 100 * _pct(ls) / 100
	return units * v[r] * (BP - levy) / BP

# --- Upgrades (v0.2.4 LV-CIT, building-levels 4.3) ----------------------------------------------------------------

const UPG_ADULTS_PER := 15     # colony-wide: at most max(1, adults / this) households' upgrades under way
const UPG_SPEND_PCT := 75      # a household spends at most this share of each claim on a step (keeps 25 %)
const UPG_MARGIN_BIG := 1000   # sort key base (margins are 0..100)

## Before the charter a household grows one of its own finished buildings one level in place: every candidate is
## desirable (LevelsGrowth: no block, score >= need), its step's goods are covered by the claims with a quarter of
## each kept, and the step pays back (gain a day x PAYBACK_DAYS > the goods' value to it). The best margin
## (score - need) wins, ties to the lower id (own_ids ascend). At most one a review, never past the colony-wide cap.
## Integers only, ascending ids, no RNG: two runs choose the same. True = an upgrade started.
func _upgrade_pass(tick: int) -> bool:
	if _c.chartered or own_ids.is_empty():
		return false
	var host = _c.host
	var keys := PackedInt64Array()     # (BIG - margin) << 32 | j: best margin first, ties to the lower id
	var ds: Array = []
	ds.resize(own_ids.size())
	for j in own_ids.size():
		if own_done[j] == 0 or not Levels.has_levels(own_kind[j]):
			continue
		var d: Dictionary = host.cit_desirability(own_ids[j])
		if d.is_empty() or str(d.get("block", "")) != "" or int(d.get("score", 0)) < int(d.get("need", 0)):
			continue
		var b: Dictionary = host.cit_building(own_ids[j])
		if b.is_empty() or int(b.get("up", 0)) > 0:
			continue
		var lv: int = Levels.lv(b)
		var cost: Array = Levels.upgrade_cost(own_kind[j], lv, lv + 1)
		if cost.is_empty() or not _keeps_quarter(cost):
			continue
		if _upgrade_gain(own_kind[j], lv, b) * DC.PAYBACK_DAYS <= _goods_value(cost):
			continue
		ds[j] = d
		keys.append((int(UPG_MARGIN_BIG - (int(d.score) - int(d.need))) << 32) | j)
	if keys.is_empty() or host.cit_upgrades_running() >= maxi(1, _colony_adults() / UPG_ADULTS_PER):
		return false
	keys.sort()
	var first := ""
	for k in keys:
		var j: int = int(k & 0xFFFFFFFF)
		var bid: int = own_ids[j]
		var kind: String = own_kind[j]
		var to: int = Levels.lv(host.cit_building(bid)) + 1
		var e: String = host.cit_upgrade(bid, hid, tick)
		if e != "":
			if first == "":
				first = "its %s cannot grow: %s" % [kind, e]
			continue
		if bid == home_bid:
			home_up = true
		var d: Dictionary = ds[j]
		var why := PackedStringArray()
		var parts: Array = d.get("parts", [])
		for i in mini(3, parts.size()):
			why.append("%s %d" % [str(parts[i][0]), int(parts[i][1])])
		_c.note(hid, "upgrades its %s to level %d: %d wanted, %d needed (%s)" % [kind, to, int(d.score), int(d.need),
			", ".join(why)])
		_c.count_stat("upgrades_started")
		return true
	if first != "":
		_c.note_once(hid, first)
	return false

## Each good of the step costs at most UPG_SPEND_PCT % of the household's claim on it (a quarter stays).
func _keeps_quarter(cost: Array) -> bool:
	for r in mini(cost.size(), RES):
		var n: int = int(cost[r])
		if n > 0 and n > _c.hh.claim(hid, r) * UPG_SPEND_PCT / 100:
			return false
	return true

## The goods' value to this household (vp).
func _goods_value(cost: Array) -> int:
	var t := 0
	for r in mini(cost.size(), RES):
		t += int(cost[r]) * int(v[r])
	return t

## What one more level of `kind` (now at `lv`) adds a day for this household (vp): its own home's beds and comfort,
## or a producer's extra output at its value. A spare home (let or for sale) gains it nothing here.
func _upgrade_gain(kind: String, lv: int, b: Dictionary) -> int:
	if Levels.family(kind) == "homes":
		if int(b.get("id", 0)) != home_bid:
			return 0
		var ob: int = int(b.get("beds", 0))
		var nb: int = Levels.beds(kind, lv + 1)
		var g: int = maxi(0, mini(nb, n_members) - mini(ob, n_members)) * int(DC.NEED_VP_DAY[DC.Tier.SHELTER])
		if want > n_members and nb >= want and ob < want:
			g += DC.WANTED_BED_VP_DAY
		return g + n_members * int(DC.NEED_VP_DAY[DC.Tier.COMFORT]) * DC.HOME_COMFORT_BP / BP
	if not DC.UNITS_DAY.has(kind):
		return 0
	var u: Array = DC.UNITS_DAY[kind]
	# Lane farm-levels: what the level really gives (a farm: its fields). A chartered town's farm is a company's: its books.
	var m0: int = maxi(100, Levels.out_mult(kind, lv) * 100 if _c.chartered else Levels.out_pct(kind, lv))
	var m1: int = Levels.out_mult(kind, lv + 1) * 100 if _c.chartered else Levels.out_pct(kind, lv + 1)
	return maxi(0, int(u[1]) * (m1 - m0) / m0) * int(v[int(u[0])])

## Adults (life stage 0) in every household; only asked when an upgrade is about to start.
func _colony_adults() -> int:
	var n := 0
	for h in _c.hh.ids():
		for aid in _c.hh.members[h]:
			if int(_c.host.cit_agent(aid).get("ls", -1)) == 0:
				n += 1
	return n

# --- Build (plan 1.4) -------------------------------------------------------------------------------------------

## What a finished `kind` adds a day for this household (vp).
func _gain_day(kind: String) -> int:
	if DC.is_home(kind):
		var nb: int = int(Defs.bdef(kind).get("beds", 0))
		var lvl: int = int(DC.HOME_LEVEL.get(kind, 0))
		var g := 0
		if home_bid == 0:
			g = n_members * (int(DC.NEED_VP_DAY[DC.Tier.SHELTER]) * (BP - _c.hh.get_sat(hid, DC.Tier.SHELTER))
				+ int(DC.NEED_VP_DAY[DC.Tier.WARMTH]) * (BP - _c.hh.get_sat(hid, DC.Tier.WARMTH))) / BP
		else:
			g = maxi(0, mini(nb, n_members) - mini(beds, n_members)) * int(DC.NEED_VP_DAY[DC.Tier.SHELTER])
			if want > n_members and nb >= want:
				g += DC.WANTED_BED_VP_DAY      # the bed a full family's next child needs (lane cit-grow)
		g += n_members * int(DC.NEED_VP_DAY[DC.Tier.COMFORT]) * maxi(0, lvl - home_level) * DC.HOME_COMFORT_BP / BP
		return g
	if not DC.UNITS_DAY.has(kind):
		return 0
	var u: Array = DC.UNITS_DAY[kind]
	var out: int = int(u[0])
	var hands: int = mini(2, workers.size())
	if DC.FOOD_KINDS.has(kind):
		var commons: int = int(DC.UNITS_DAY["forager"][1]) * DC.COMMONS_PCT / 100
		# lane cit-herd: or what it fetches at market while food is short there (a food business sells to the town)
		var food_v: int = int(DC.BASE_VP[FOOD]) * maxi(need_mult(DC.Tier.FOOD), BP + _c.short_bp[FOOD]) / BP
		return maxi(0, int(u[1]) - commons) * hands * food_v
	var vpu: int = int(DC.BASE_VP[out]) * (BP + _c.short_bp[out]) / BP
	var g2: int = int(u[1]) * vpu
	var inr: int = int(u[2])
	if inr >= 0:
		g2 -= int(u[3]) * int(DC.BASE_VP[inr])
	elif DC.RAW_KINDS.has(kind):
		g2 -= int(u[1]) * DC.COMMONS_PCT / 100 * vpu   # better than gathering it by hand
	return maxi(0, g2) * mini(1, hands)

func _failed(kind: String, tick: int) -> bool:
	return _c.hh.fail_kind[hid] == kind and tick < _c.hh.fail_until[hid]

func _owns(kind: String) -> bool:
	return own_kind.has(kind)

func _unlocked(kind: String) -> bool:
	return stage >= int(DC.KIND_STAGE.get(kind, 99))

## Pick and start at most one project. True if one started.
func _choose_project(tick: int) -> bool:
	var hh = _c.hh
	var limit: int = (hh.count() + DC.PROJECTS_DIV - 1) / DC.PROJECTS_DIV
	# TUNING (cit0, shadow run): a homeless family's first home is exempt from the colony-wide limit and does not count
	# toward it (citizens.active_projects); plan 1.4 "roofs before the first night". Counted, the two granted families
	# finished their shelters in seconds, took both slots for foragers and four families stayed homeless all hour.
	# Lane cit-grow: so is a bigger home whose whole cost the family already holds (it starts at once, needs nothing
	# from the market and takes no slot the colony's food, sawmill or workshop projects need). Behind the limit a full
	# family held the house's goods all hour and never planned it: 7 households = 3 slots, nearly always all taken, and
	# the rare free one went to a forager.
	var active: int = _c.active_projects()
	var limit_hit: bool = active >= limit
	# Lane cit-idle r2 (B, full town; Owen: "half the population is just idle"): the town's storage is full for a
	# good this family gathers, so that hand work is marked dry and its members would rest. A housed, fed family
	# holding a storage's whole cost builds one (one family depot plan in the town at a time): it needs nothing from
	# the market, its members build it, and it holds 300 more goods for everyone (plan 1.2: "Full depots are
	# everyone's problem"); then they gather again. Ahead of the project limit like a funded home: it takes no goods
	# a food or workshop project is waiting on.
	if home_bid != 0 and _store_full_job(tick):
		return _start(DC.FAMILY_DEPOT, "the town's storage is full", tick)
	# v0.2.2 storage (lane v022-storage, default 1): a family with many goods and no room for them (over its pantry,
	# its own stores and its rented space), holding the cost and finding no cheaper rent in reach, builds its own store
	# near home; its goods go there first. Ahead of the limit like the town-full depot (it needs nothing from the market).
	if _c.jobs_on and not _c.chartered and home_bid != 0:
		var sk: String = _c.hh.st().build_kind(_c, self, hid, tick)
		if sk != "":
			return _start(sk, "its own storage for its goods", tick)
	if limit_hit and home_bid != 0 and beds >= want and _c.own_kind_count("farm") + _c.own_kind_count("forager") > 0 \
			and _c.short_days[FOOD] < DC.SHORT_DAYS_FOR_BUILD:
		return false        # (the starvation guard and a food business for food short days running skip the limit)
	var food_sat: int = hh.get_sat(hid, DC.Tier.FOOD)
	var food_ok: bool = food_sat >= DC.FOOD_FIRST_BP
	var best := ""
	var best_score := 0
	var why := ""
	# 1. Home: first when it has none (roofs before the first night), an upgrade when beds are short of `want` (a full
	# home with a couple wants one more: lane cit-grow). The first home, and an upgrade it holds the whole cost of, start
	# at once; an upgrade still to buy goods for competes with food and workshops below.
	if home_bid == 0 or (beds < want and not home_up):   # LV-CIT: an upgrading home is the bigger home on its way
		if not food_ok:
			_c.note_once(hid, "home waits: food only %d%% covered (food first)" % (food_sat / 100))
		else:
			var funded := ""             # the best bigger home whose whole cost it already holds (housed families)
			var funded_score := 0
			for kind in DC.HOME_KINDS:
				if not _unlocked(kind) or _failed(kind, tick):
					continue
				var nb: int = int(Defs.bdef(kind).get("beds", 0))
				if home_bid > 0 and nb <= beds:
					continue
				# Lane cit-grow: a bigger home may start before the family holds its cost (it buys the planks at market:
				# its lack is a market want, so a sawmill follows) only when a slot stays free after it, so a home
				# waiting on goods never takes the last slot the colony's food, sawmill or workshop projects need.
				if kind != "shelter" and active + 1 >= limit and not _holds_cost(kind):
					continue
				var score: int = _gain_day(kind) * DC.PAYBACK_DAYS - DC.cost_vp(kind)
				if home_bid > 0 and score > funded_score and _holds_cost(kind):
					funded = kind
					funded_score = score
				if score > best_score:
					best = kind
					best_score = score
					if home_bid == 0:
						why = "no home of its own (%d people)" % n_members
					else:
						why = "%d people, %d beds" % [n_members, beds]
			if home_bid == 0 and best != "":
				return _start(best, why, tick)
			if funded != "":
				return _start(funded, "%d people, %d beds" % [n_members, beds], tick)
	# 2. Food businesses (lane cit-herd; Owen: "every family won't have a farm", they buy from each other's businesses).
	# A family no longer builds a farm or forager to feed itself: it gathers by hand, joins the crew or buys at market,
	# and a food business opens under the same coordinated entry as any other (below) when market food is short. The
	# starvation guard: while food is short (this family's, or at market) and no family owns a food business at all,
	# finished, under construction or being sited, the family opens one at once, ahead of the project limit.
	_pipeline(tick)
	var own_food_b := false
	for j in own_ids.size():
		if DC.FOOD_KINDS.has(own_kind[j]):
			own_food_b = true
	# Food is tier 1: a food business that may open skips the project limit (homes and workshops wait behind it, food
	# never), and when the forager's entry is closed (another family's forager plan is open) a farm may open instead.
	var fk := ""
	var fk2 := ""
	if not own_food_b:
		if _pn_all[1] < DC.FORAGERS_MAX and not _failed("forager", tick) and _pn_fail[1] == 0 and _unlocked("forager"):
			fk = "forager"
		if not _failed("farm", tick) and _pn_fail[0] == 0 and _unlocked("farm"):
			if fk == "":
				fk = "farm"
			else:
				fk2 = "farm"
	if fk != "" and _pn_all[0] + _pn_all[1] == 0 and (food_sat < BP or _c.short_days[FOOD] > 0):
		return _start(fk, "nobody farms and food is short (%d%% covered)" % (food_sat / 100), tick)
	for f in [fk, fk2]:
		if f != "" and _food_entry_open(f):
			return _start(f, _food_why(), tick)
	if limit_hit:
		return false
	if _c.jobs_on and _business_count() >= DC.MAX_BUSINESSES:
		return false     # v0.2.1 jobs: a family runs at most MAX_BUSINESSES; more work is found as a hired hand
	# 3-4. Raw buildings and workshops for goods short at market day after day, under the same coordinated entry.
	if food_ok and workers.size() >= 2:
		for kind in DC.RAW_KINDS + DC.WORKSHOP_KINDS:
			if not _unlocked(kind) or _owns(kind) or _failed(kind, tick):
				continue
			var u: Array = DC.UNITS_DAY[kind]
			var out: int = int(u[0])
			if not _entry_open(kind, out):
				continue
			var inr: int = int(u[2])
			if inr >= 0 and hh.claim(hid, inr) <= 0 and _c.short_days[inr] > 0:
				continue
			var s3: int = _gain_day(kind) * DC.PAYBACK_DAYS - DC.cost_vp(kind)
			if s3 > best_score:
				best = kind
				best_score = s3
				why = _entry_why(out)
	if best == "" and _housebuilder_ok(tick):     # lane v021-H1: a house to sell or let (housebuilder business)
		_spec = true
		return _start(Housing.SPEC_KIND, "housebuilder: a house to sell or let", tick)
	if best == "":
		return false
	return _start(best, why, tick)

## v0.2.1 jobs: the family's businesses (own buildings of a business kind, finished or not).
func _business_count() -> int:
	var n := 0
	for k in own_kind:
		if DC.is_business(k):
			n += 1
	if _c.jobs_on and _c.hh.housing != null and _c.hh.housing.is_builder(hid):
		n += 1           # lane v021-H1: housebuilder (no building kind of its own; DC.BUSINESS_EXTRA hook)
	return n

## Lane v021-H1: a housed, fed family with room for itself, a member who has built before and the house's whole cost
## in hand builds a house to sell or let, while it holds fewer than MAX_SPARE spares and the town has fewer than
## Housing.VACANT_MAX houses standing empty on the market.
func _housebuilder_ok(tick: int) -> bool:
	if not _c.jobs_on:
		return false
	_c.jobs.tally(Jobs.D_HB_TRY)
	if home_bid == 0 or home_level == 0 or beds < want or _own_index(home_bid) < 0:
		_c.jobs.tally(Jobs.D_HB_HOME)
		return false
	if _c.hh.get_sat(hid, DC.Tier.FOOD) < DC.FOOD_FIRST_BP or workers.size() < 2:
		_c.jobs.tally(Jobs.D_HB_FOOD)
		return false
	var kind: String = Housing.SPEC_KIND
	if not _unlocked(kind) or _failed(kind, tick):
		_c.jobs.tally(Jobs.D_HB_LOCK)
		return false
	if not _holds_cost(kind):
		_c.jobs.tally(Jobs.D_HB_COST)
		return false
	var hs = _c.hh.housing
	if hs != null and (hs.spares_of(hid) >= Housing.MAX_SPARE or hs.vacant() >= Housing.VACANT_MAX):
		_c.jobs.tally(Jobs.D_HB_SPARE)
		return false
	for aid in workers:
		if _c.sk.level(aid, DC.SK_BUILD) >= Housing.BUILDER_LVL:
			_c.jobs.tally(Jobs.D_HB_OK)
			return true
	_c.jobs.tally(Jobs.D_HB_LVL)
	return false

## Lane cit-idle r2 (B): a family storage is worth building now (see _choose_project).
func _store_full_job(tick: int) -> bool:
	var kind: String = DC.FAMILY_DEPOT
	if _failed(kind, tick) or _c.hh.get_sat(hid, DC.Tier.FOOD) < DC.FOOD_FIRST_BP or not _holds_cost(kind):
		return false
	var full := false
	for k in DC.COMMONS.size():
		var r: int = int(DC.COMMONS[k][0])
		if _c.commons_dry(hid, r) and _c.host.cit_room(r) <= 0:
			full = true
			break
	if not full:
		return false
	var hh = _c.hh
	for h in hh.ids():
		if h != hid and hh.plan_state[h] != DC.Plan.NONE and hh.plan_kind[h] == kind:
			return false
	return true

## Lane cit-herd: the town's business pipeline, once per project choice (households ascending; the one choosing has no
## open plan, so it never counts itself). Sites are indexed when placed, so own_kind_count is built + under
## construction. Only household-owned buildings count: a public one stocks the public store, never the market.
func _pipeline(tick: int) -> void:
	_pn_plan.fill(0)
	_pn_fail.fill(0)
	for k in DC.BUSINESS_KINDS.size():
		_pn_all[k] = _c.own_kind_count(DC.BUSINESS_KINDS[k])
	var hh = _c.hh
	for h in hh.ids():
		# A kind whose siting failed for any family lately waits out that family's retry time town-wide: the site
		# search is the town's, so the next family would fail the same way (seed 11: 435 quarry plans, 1175 failed).
		if tick < hh.fail_until[h]:
			var fk: int = DC.BUSINESS_KINDS.find(hh.fail_kind[h])
			if fk >= 0:
				_pn_fail[fk] = 1
		var st: int = hh.plan_state[h]
		if st == DC.Plan.NONE or h == hid:
			continue
		var k: int = DC.BUSINESS_KINDS.find(hh.plan_kind[h])
		if k < 0:
			continue
		_pn_plan[k] += 1
		if st == DC.Plan.SITING:
			_pn_all[k] += 1

## Coordinated entry (lane cit-herd, CITIZENS_CONTRACT 9): `kind` may open for good `out` only when no other family's
## plan of it is open, the good was short SHORT_DAYS_FOR_BUILD market days running, and the last market's gap (wanted -
## offered) is more than the whole pipeline of the good's kinds can make in ENTRY_COVER_DAYS at ENTRY_HANDS each.
## Among families that qualify, the first reviewed takes it (the review cursor walks households in ascending id; the
## best score wins within one family's choice); the next waits until the gap outgrows what is built.
func _entry_open(kind: String, out: int) -> bool:
	var k: int = DC.BUSINESS_KINDS.find(kind)
	if k < 0 or _pn_plan[k] > 0 or _pn_fail[k] > 0:
		return false
	if _c.short_days[out] < DC.SHORT_DAYS_FOR_BUILD:
		return false
	return _c.short_gap(out) > _cover(out)

## Food entry (lane cit-herd): a food kind opens under _entry_open, or, food short SHORT_DAYS_FOR_BUILD market days
## running, while the town's food businesses (ENTRY_HANDS each) make less a day than the town eats (FOOD_ENTRY_PCT of
## every household's need_day). The market gap alone counts what households lack in stock (at most RESERVE_FOOD_DAYS
## of eating each), not the daily eating that a food business has to keep up with, so on it alone a town with no
## public food stayed hungry: three businesses for 25 people, each making ~36 meals a day of the ~100 eaten.
func _food_entry_open(kind: String) -> bool:
	if _entry_open(kind, FOOD):
		return true
	var k: int = DC.BUSINESS_KINDS.find(kind)
	if k < 0 or _pn_plan[k] > 0 or _pn_fail[k] > 0 or _c.short_days[FOOD] < DC.SHORT_DAYS_FOR_BUILD:
		return false
	return _cover(FOOD) * 100 < _town_need_day() * DC.ENTRY_COVER_DAYS * DC.FOOD_ENTRY_PCT

func _food_why() -> String:
	var cap: int = _cover(FOOD) / DC.ENTRY_COVER_DAYS
	if _c.short_gap(FOOD) > _cover(FOOD):
		return _entry_why(FOOD)
	return "food short %d market days running, the town eats %d meals a day and its food businesses make %d" % [
		_c.short_days[FOOD], _town_need_day(), cap]

## Meals every household eats a day (need_day summed; only asked when a food entry is in question).
func _town_need_day() -> int:
	var hh = _c.hh
	var half := 0
	for h in hh.ids():
		for aid in hh.members[h]:
			half += int(DC.EAT_HALF[clampi(int(_c.host.cit_agent(aid).get("ls", 0)), 0, 2)])
	return half * DC.MEALS_PER_DAY / 2

## Units of good `out` the pipeline makes in ENTRY_COVER_DAYS (every business kind making it, ENTRY_HANDS each).
func _cover(out: int) -> int:
	var n := 0
	for k in DC.BUSINESS_KINDS.size():
		var u: Array = DC.UNITS_DAY[DC.BUSINESS_KINDS[k]]
		if int(u[0]) == out:
			n += _pn_all[k] * int(u[1])
	return n * DC.ENTRY_HANDS * DC.ENTRY_COVER_DAYS

func _entry_why(out: int) -> String:
	return "%s short %d market days running, %d more wanted than the town's %d can cover" % [Defs.RES_NAMES[out],
		_c.short_days[out], _c.short_gap(out) - _cover(out), _cover(out)]

func _start(kind: String, why: String, tick: int) -> bool:
	var hh = _c.hh
	if _c.jobs_on and DC.is_home(kind) and home_bid != 0:   # lane v021-H1: keep the old home (or build to sell)
		hh.hs().plan_started(hid, home_bid, _spec)
	_spec = false
	hh.plan_kind[hid] = kind
	hh.plan_state[hid] = DC.Plan.SITING
	hh.plan_site[hid] = 0
	hh.plan_reason[hid] = why
	_cost_lack(kind)
	_c.request_site(hid, kind, home_pos, tick)
	_c.note(hid, "plans a %s: %s" % [kind, why])
	_c.count_stat("projects_started")
	return true
