extends RefCounted
## Self-running citizens: the facade (CITIZENS_CONTRACT.md section 2). The game (phase 1) and the stub call only this.
##
## Households run themselves (plan section 1): each reviews its needs about every REVIEW_TICKS (an accumulator, at
## most one review a tick plus one queued event review) and decides who works where and what to build (choices.gd);
## the planner sites its project (sliced); a daily market day swaps surplus for wants (barter.gd, sliced). Owen's
## laws, crew, grants and petitions live in gov.gd. Goods ownership is a claims ledger over the colony's shared
## stock: stock[r] == public[r] + sum of household claims[r] (+ goods held in the market day's escrow while it
## clears), kept by the ledger hooks below and checked by check_ledger(). Integer only; ascending ids; no shared RNG.

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Households = preload("res://sim/citizens/households.gd")
const Choices = preload("res://sim/citizens/choices.gd")
const Weddings = preload("res://sim/citizens/weddings.gd")   # lane births
const PAR_BITS := 26                  # births-fix: a person's two parents in one number (_set_parents)
const PAR_MASK := (1 << PAR_BITS) - 1
const HomeGrowth = preload("res://sim/citizens/home_growth.gd")   # lane births
const Gov = preload("res://sim/citizens/gov.gd")
const Planner = preload("res://sim/citizens/planner.gd")
const Land = preload("res://sim/citizens/land.gd")
const Barter = preload("res://sim/citizens/barter.gd")
const Skills = preload("res://sim/citizens/skills.gd")
const Jobs = preload("res://sim/citizens/jobs.gd")
const Schools = preload("res://sim/citizens/schools.gd")

const RES := DC.RES
const BP := DC.BP

var host = null
var seed := 0
var difficulty := 1
var hh = null            # Households
var ch = null            # Choices
var gov = null           # Gov
var planner = null
var land = null
var barter = null
# v0.2.1 jobs (lane v021-J1, research/jobs-plan.md): OFF by default. Off = no state, no save key, no hash row, no
# decision changed (every hook below is behind `if jobs_on`). jobs_switch_on() turns it on for good.
var jobs_on := false
var sk = null            # Skills (only while jobs_on)
var jobs = null          # Jobs (only while jobs_on); sim/army/arms.gd reads jobs.quality_of(bid)
var schools = null       # Schools (lane v021-J3a; only while jobs_on): schools, university, clinic
var pub := PackedInt64Array()          # the public stockpile's share of stock
var short_days := PackedInt32Array()   # market days running each good was short
var short_bp := PackedInt32Array()     # the value signal that gives (choices.gd)
var _short: Array = []                 # last shortage list
var _log := PackedStringArray()
var _stats: Dictionary = {}
var _tick := 0
var _gift_logs := 0                     # lane first-hour: logs the landing's shelter grants took (one news line; view only, unsaved)
var _gift_tick := 0
var _gift_open := false
var _acc := 0                          # review accumulator
var _cursor := 0                       # last hid reviewed on the clock
var _evq := PackedInt32Array()         # households waiting for an event review (FIFO)
## Lane v021-citperf (plan 1.7 worst-tick budget, jobs on only): a clock review runs in phases, one a tick (pair / grants /
## crew trim + jobs.credit, then housing, the work pass, the project pick, its work pass, the owner review + gov),
## each phase on a fresh snapshot (no choices scratch is held between ticks), never on the host's staff tick.
## A whole review measured 0.4-1.7 ms in one tick; a phase is about a fifth of that. Jobs off: one-shot _review.
const CREW_REFILL_DAYS := 2            # _crew_refill: days of the crew's pay the public food must hold
const RV_STAFF := 150                  # host_colony.STAFF_TICKS: the host's _staff_step runs at tick % 150 == 149
var _rv_hid := -1                      # the household under a phased review (-1: none)
var _rv_ph := 0                        # its next phase (1..5)
const RV_PROF := [15, 16, 17, 18, 23, 19]  # prof slot of each phase (housing, work pass, project pick, its work pass, owner)
var _crew := PackedInt32Array()        # crew agent ids, ascending
## Lane cit-idle r2 (Owen: a volunteer hired for the day stays till paid): the game day each crew member was hired or
## last chose to stay, parallel to _crew. While gov.pay_day <= it they are held (choices._work_pass skips them unless
## their family goes hungry or the public cannot pay): no quitting mid-day when a dry mark lapses. Saved; 0 = free.
var _crew_day := PackedInt32Array()
var _siting := PackedInt32Array()      # households waiting for a site
# indexes rebuilt from the host on load (never saved)
var _hh_of := PackedInt32Array()       # agent id -> household id
var _owned: Array = []                 # hid -> PackedInt32Array of building ids, ascending
var _bown := PackedInt32Array()        # building id -> owner + 1 (0 = not indexed)
var _bkind := PackedStringArray()      # building id -> kind
var _kind_n: Dictionary = {}           # kind -> buildings indexed (counts only, never iterated in a decision)
var _kind_own: Dictionary = {}         # lane cit-herd: kind -> household-owned buildings indexed (counts only)
var _campfires := PackedInt32Array()
# market day
var _mk_state := 0                     # 0 idle, 1 preparing (one household a tick), 2 clearing, 3 the town store sells (lane store-fix)
var _mk_day := 0                       # last day a market day started
var _mk_i := 0
var _mk_ids := PackedInt32Array()
var _mk_offer := PackedInt64Array()
var _mk_want := PackedInt64Array()
var _mk_value := PackedInt64Array()
var _mk_escrow := PackedInt64Array()   # offered goods held aside while the day clears (part of the ledger)
var _mk_to := PackedInt32Array()       # lane store-fix: [family that ended during it, its heir] pairs; saved and hashed only when there are any
## Lane estate-fix: [family that ended during it, value it still owes the town store, its places in _mk_ids ...] rows: its goods
## in the market pay that when they come back. Saved and hashed only when there are any.
var _mk_debt: Array = []
# Lane store-fix: the store's sale while it runs over more than one tick (_store_sale), [] = it does not; saved and hashed
# only then: [what each family may still pay with (families * RES), spare, sold, lent, who asks for credit, how many of
# them were served]. _mk_i is the next family to buy.
var _mk_sale := []
var _mk_more := false                  # the sale stopped at its limit for this tick (set by _store_sale, read by _mk_sell)
var store_sales := DC.STORE_SALES_PER_TICK   # tests set it lower
# Lane charter-handover (CITIZENS_CONTRACT 4.4): the town signed its charter. The money economy runs it now: every good
# is public (claims, carry and escrow went to `pub` at the handover), no market day, no family projects, no reviews;
# the levers the economy replaces (rations, levy, shelter grant, bounties, petitions) are refused. Saved and hashed
# only when set, so an unchartered town's save and hash are unchanged.
var chartered := false
## Lane econ-owed: units of each food the families got from the market and ate at home since load (pantry_add,
## _pantry_meal). For tests and diagnostics only: not saved, not hashed, nothing in the sim reads them.
var pantry_in := PackedInt64Array()
var pantry_eaten := PackedInt64Array()
# Profiling (lane cit-perf-2, bench only: tools/perf/cit_tick_bench.gd --prof): the host sets prof_clock (a usec
# counter; nothing here reads a clock itself) while its prof_on is set; usec summed into `prof` per part of step:
# [pay_crew, clock review, event reviews, planner.step, poll_siting, land.step, market, reviews run, the host's
# _staff_step, jobs.step, schools.step] (the last two are also inside slot 6); inside a review (lane v021-citperf):
# [11 pair / grant / crew trim, 12 jobs.credit, 13 ch.review, 14 gov approval + petition], inside ch.review
# [15 snapshot, 16 housing review, 17 work pass, 18 project pick (+ its work pass), 19 owner review], inside the work
# passes [20 jobs.seek, 21 notes, 22 set_job], phased reviews [23 the project's work pass, 24 each phase's snapshot +
# needs + values (taken out of the phase's own slot)]. Never saved.
var prof_clock := Callable()
var prof := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])

func setup(p_host, p_seed: int, p_difficulty: int, saved: Dictionary = {}) -> void:
	host = p_host
	seed = p_seed
	difficulty = p_difficulty
	hh = Households.new()
	ch = Choices.new()
	gov = Gov.new()
	land = Land.new()
	land.setup(host)
	planner = Planner.new()
	planner.setup(host, land)
	barter = Barter.new()
	pub.resize(RES)
	pub.fill(0)
	short_days.resize(RES)
	short_days.fill(0)
	short_bp.resize(RES)
	short_bp.fill(0)
	if not saved.is_empty():
		from_save(saved)
	_rebuild_index()
	if hh.housing != null:
		hh.housing.fix_old_prices(self)

## Lane cit-bal: an old world switches to citizens at load (host_colony.adopt, plan section 6 "Old saves"). groups =
## one Array of agent ids per household, homes[i] = its home building (0 = none; it becomes theirs), crew = agents who
## keep their public jobs as the works crew (ascending), crew_slots = the crew places, stock = the colony's stock
## (all public). Laws stay the defaults (Balanced). Deterministic: everything in the given (ascending) order.
func adopt(tick: int, groups: Array, homes: PackedInt32Array, crew: PackedInt32Array, crew_slots: int, stock: PackedInt64Array) -> void:
	_tick = tick
	for r in mini(RES, stock.size()):
		pub[r] = stock[r]
	var people := 0
	var housed := 0
	for i in groups.size():
		var hid: int = hh.create(tick)
		_grow_owned()
		for aid in groups[i]:
			_join(int(aid), hid)
			people += 1
		if homes[i] > 0:
			_set_owner(homes[i], hid)
			hh.home[hid] = homes[i]
			for aid in groups[i]:
				host.cit_set_home(int(aid), homes[i])
			housed += 1
		_queue(hid)
	gov.crew_slots = crew_slots
	for aid in crew:
		set_job(aid, DC.Job.CREW, 0)
	_rebuild_index()
	log_line("The families take over: %d families (%d in their own homes), %d people, a works crew of %d" % [
		groups.size(), housed, people, crew.size()])

## The landing party: one household per group of agent ids (the host spawned them; supplies are deposited by the host).
func form_landing(groups: Array) -> void:
	var people := 0
	for g in groups:
		var hid: int = hh.create(_tick)
		_grow_owned()
		for aid in g:
			_join(int(aid), hid)
			people += 1
		_queue(hid)
	_rebuild_index()
	if jobs_on:
		jobs.seed_landing(self, groups, int(host.cit_day()))
	log_line("Landing: %d families, %d people" % [groups.size(), people])

## v0.2.1 jobs: switch wage jobs and skills on (idempotent; never off again). A new game calls it with
## seed_old = false before form_landing (the landing seeds by hash); a world that ran without jobs (an old save, or a
## game started before the switch) calls it with seed_old = true: skills come from the work everyone is doing now.
func jobs_switch_on(seed_old: bool = true) -> void:
	if jobs_on:
		return
	jobs_on = true
	sk = Skills.new()
	jobs = Jobs.new()
	jobs.sk = sk
	var day: int = int(host.cit_day())
	jobs.last_day = day
	schools = Schools.new()
	schools.start(self, day)
	_tech_jobs_on()
	if seed_old and hh != null:
		jobs.seed_old(self, day)
	log_line("Wage jobs and skills are on: families may hire hands for their businesses")

## Lane v021-J3a: the jobs tech block (Writing, Medicine, Higher learning) is listed only with jobs on. The colony
## host exposes its colony as host.c (the test stub has none); the colony's own load also calls this (J2 hook).
func _tech_jobs_on() -> void:
	var col = host.get("c") if host != null else null
	if col == null:
		return
	var t = col.get("tech")
	if t != null and t.has_method("jobs_switch_on"):
		t.jobs_switch_on()

## v0.2.1 jobs, view read: {} with jobs off, else skills (level, label per family), credentials, employer, wage,
## notice day and the open application.
func jobs_info(aid: int) -> Dictionary:
	if not jobs_on:
		return {}
	var lv: Array = []
	for s in DC.SK_COUNT:
		lv.append(sk.level(aid, s))
	return {"levels": lv, "cred": sk.cred_of(aid), "emp": jobs.employer(aid), "wage": jobs.wage_of(aid),
		"notice": jobs.notice[aid] if aid > 0 and aid < jobs.na else 0,
		"app": jobs.app[aid] if aid > 0 and aid < jobs.na else 0}

## v0.2.1 jobs: may aid work a building of `kind` (DC.QUAL_OF_KIND)? Always true with jobs off.
func jobs_qualifies(aid: int, kind: String) -> bool:
	return not jobs_on or jobs.qualifies(aid, kind)

# --- Tick -------------------------------------------------------------------------------------------------------

func step(tick: int) -> void:
	if chartered:
		_step_chartered(tick)
		return
	if prof_clock.is_valid():
		_step_prof(tick)
		return
	_tick = tick
	if hh == null:
		return
	var day: int = int(host.cit_day())
	gov.pay_crew(self, day)
	var n: int = hh.count()
	# CPU (plan 1.7 worst-tick budget): one heavy job a tick. A review is the biggest; a tick that ran one leaves the
	# event queue, the planner slice and the market day's next household to the following tick (a one-tick delay).
	var heavy := false
	if jobs_on:
		heavy = _phased_step(n, tick)
	else:
		if n > 0:
			_acc += n
			if _acc >= DC.REVIEW_TICKS:
				_acc -= DC.REVIEW_TICKS
				if _acc >= DC.REVIEW_TICKS:
					_acc = DC.REVIEW_TICKS - 1      # at most one clock review a tick
				heavy = _review(_next_hid(), false)
		for _i in DC.EVENT_REVIEWS_PER_TICK:
			if heavy or _evq.size() == 0:
				break
			var e: int = _evq[0]
			_evq.remove_at(0)
			heavy = _review(e, true)
	if not heavy:
		planner.step(tick)
	if _siting.size() > 0:
		_poll_siting(tick)
	land.step(tick)
	_market_step(day, heavy)
	if jobs_on:
		jobs.step(self, day, heavy)
		schools.step(self, day, heavy)
	if _gift_open and tick - _gift_tick >= GIFT_QUIET:
		_gift_news()

## Lane charter-handover: a chartered town's step. The works crew is still paid (it staffs the public buildings) and
## the land still grows back; families no longer review, plan, build or trade (the economy does).
func _step_chartered(tick: int) -> void:
	_tick = tick
	if hh == null:
		return
	var day0: int = int(gov.pay_day)
	gov.pay_crew(self, int(host.cit_day()))
	if jobs_on and int(gov.pay_day) != day0:
		_charter_crew_day()   # lane v021-crewwage: the sunrise after that day's pay (fired members were paid one last day)
	if int(gov.pay_day) != day0:
		var fams: Array = Weddings.day(self)   # lane births: no family reviews any more: the town's weddings, once a day
		HomeGrowth.day(self, fams)             # and a full family home can grow, paid by the family
		if not jobs_on:
			_crew_refill()    # lane space-crew: wage jobs off, the crew is paid in meals; after the day's weddings and moves
		host.hungry_hands()   # lane econ-food: people still out of work gather food while the store is low
	land.step(tick)
	if jobs_on and schools.charter_on:   # v021-edminister: the Education minister's schools keep teaching children
		schools.step(self, int(host.cit_day()), false)

## Lane charter-handover: the town signs its charter (the host calls this right after the economy accepted it). The
## families' goods (claims, the levy carry, a market day's escrow) become public stock (the economy pays the families
## their value in money: ECON_CONTRACT 3.1a); open bounties close; the market day stops. Stock is unchanged.
func handover() -> void:
	if chartered or hh == null:
		return
	if _mk_state != 0:
		for i in _mk_ids.size():
			for r in RES:
				pub[r] += _mk_escrow[i * RES + r]
	_mk_state = 0
	_mk_sale = []
	_mk_i = 0
	_mk_ids = PackedInt32Array()
	_mk_to = PackedInt32Array()
	hh.market_ids = PackedInt32Array()
	_mk_offer = PackedInt64Array()
	_mk_want = PackedInt64Array()
	_mk_value = PackedInt64Array()
	_mk_escrow = PackedInt64Array()
	for h in hh.ids():
		for r in RES:
			var k: int = h * RES + r
			var c: int = hh.claims[k]
			if c > 0:
				pub[r] += c
			hh.claims[k] = 0
			hh.carry[k] = 0
	_let_debts_off()
	var open: Array = []
	for b in gov.bounties:
		open.append(int(b.id))
	for id in open:
		gov._bounty_cmd({"op": "cancel", "id": id}, self)
		bounty_closed(id)
	_siting = PackedInt32Array()
	_evq = PackedInt32Array()
	if hh.stores != null:          # lane v022-storage: every good is the town's now, so storage leases end
		hh.stores.on_charter(self)
	chartered = true
	log_line("The town signed its charter: the families' goods went to the public stores, paid for in money")

## step() with each part timed into `prof` (same calls, same order; attribution only).
func _step_prof(tick: int) -> void:
	_tick = tick
	if hh == null:
		return
	var t := int(prof_clock.call())
	var day: int = int(host.cit_day())
	gov.pay_crew(self, day)
	t = _lap(0, t)
	var n: int = hh.count()
	var heavy := false
	if jobs_on:
		heavy = _phased_step(n, tick)
		t = _lap(1, t)
		t = _lap(2, t)
	else:
		if n > 0:
			_acc += n
			if _acc >= DC.REVIEW_TICKS:
				_acc -= DC.REVIEW_TICKS
				if _acc >= DC.REVIEW_TICKS:
					_acc = DC.REVIEW_TICKS - 1
				heavy = _review(_next_hid(), false)
				if heavy:
					prof[7] += 1
		t = _lap(1, t)
		for _i in DC.EVENT_REVIEWS_PER_TICK:
			if heavy or _evq.size() == 0:
				break
			var e: int = _evq[0]
			_evq.remove_at(0)
			heavy = _review(e, true)
			if heavy:
				prof[7] += 1
		t = _lap(2, t)
	if not heavy:
		planner.prof_clock = prof_clock
		planner.step(tick)
	t = _lap(3, t)
	if _siting.size() > 0:
		_poll_siting(tick)
	t = _lap(4, t)
	land.step(tick)
	t = _lap(5, t)
	_market_step(day, heavy)
	if jobs_on:
		var j0 := int(prof_clock.call())
		jobs.step(self, day, heavy)
		var j1 := int(prof_clock.call())
		schools.step(self, day, heavy)
		prof[9] += j1 - j0
		prof[10] += int(prof_clock.call()) - j1
	_lap(6, t)
	if _gift_open and tick - _gift_tick >= GIFT_QUIET:
		_gift_news()

func _lap(k: int, t: int) -> int:
	var now := int(prof_clock.call())
	prof[k] += now - t
	return now

func _next_hid() -> int:
	var ids: PackedInt32Array = hh.ids()
	for h in ids:
		if h > _cursor:
			_cursor = h
			return h
	_cursor = ids[0] if ids.size() > 0 else 0
	return _cursor

func _queue(hid: int) -> void:
	if hid > 0 and not _evq.has(hid):
		_evq.append(hid)

## Lane v021-citperf, jobs on: the review clock starts phased reviews; a review in progress runs its next phase, one
## a tick, never on the host's staff tick (that tick already carries the staff step; with 6 families the clock lands
## on it every time). True only on the project-pick phase (3): that tick's heavy job, so the planner slice, the
## market's next household and the jobs fill wait a tick, once per review as with the one-tick review.
## Event reviews stay one-shot (_review, as with jobs off) and wait only while a phased clock review is in progress.
## Why (lane v021-citperf2, 12-11): the clock reviews were the over-budget ticks (measure 4604fa: 0.5-1.0 ms each, on
## the staff tick; event reviews over budget 12-33 ticks in 60 days), while phasing the event queue too cut its
## drain from one review a tick to one per ~6 ticks, which slowed young towns' crew calls and site hand-offs (soak
## 7e81c0 and 456e20: no family shelter by tick 900, test_jobs_balance_town_hires' day-7 hires; the base d6ab42ea
## passes all three). Only phase 3 is heavy: the other phases cost ~0.1 ms on average (measure 2d1efe).
func _phased_step(n: int, tick: int) -> bool:
	if n > 0:
		_acc += n
		if _acc >= 2 * DC.REVIEW_TICKS:
			_acc = 2 * DC.REVIEW_TICKS - 1          # a review in progress delays the clock, it never stacks reviews
	var staff := tick % RV_STAFF == RV_STAFF - 1
	var pon := prof_clock.is_valid()
	if _rv_hid >= 0:
		if staff:
			return false
		if pon:
			prof[7] += 1
		var ph := _rv_ph
		return _rv_phase() and ph == 3
	if n > 0 and _acc >= DC.REVIEW_TICKS and not staff:
		_acc -= DC.REVIEW_TICKS
		if _rv_begin(_next_hid(), false):
			if pon:
				prof[7] += 1
			return false
	for _i in DC.EVENT_REVIEWS_PER_TICK:
		if _evq.size() == 0:
			break
		var e: int = _evq[0]
		_evq.remove_at(0)
		if _review(e, true):
			if pon:
				prof[7] += 1
			return true
	return false

## Phase 0 of a phased review: what _review does before ch.review (pair, plan site check, grant, crew trim, the
## members' work credit). False for a dead household (nothing ran).
func _rv_begin(hid: int, event: bool) -> bool:
	if not hh.is_alive(hid):
		return false
	count_stat("event_reviews" if event else "reviews")
	var pon := prof_clock.is_valid()
	var pt := int(prof_clock.call()) if pon else 0
	_pair(hid)
	if not hh.is_alive(hid):
		return true
	var st: int = hh.plan_state[hid]
	if st == DC.Plan.SUPPLYING or st == DC.Plan.BUILDING:
		var sb: Dictionary = host.cit_building(hh.plan_site[hid])
		if sb.is_empty():
			_end_plan(hid, "its %s site is gone" % hh.plan_kind[hid])
		elif st == DC.Plan.SUPPLYING and int(sb.get("need", 0)) == 0:
			hh.plan_state[hid] = DC.Plan.BUILDING
		_grant(hid)
	_crew_trim(hid)
	if pon:
		pt = _lap(11, pt)
	var dj: int = int(host.cit_day())
	for aid in hh.members[hid]:
		jobs.credit(self, aid, dj)
	if pon:
		_lap(12, pt)
	_rv_hid = hid
	_rv_ph = 1
	return true

## The next phase of the review in progress (choices.review_phase); the last one also runs the gov updates.
func _rv_phase() -> bool:
	var hid := _rv_hid
	if not hh.is_alive(hid):
		_rv_hid = -1
		_rv_ph = 0
		return false
	var pon := prof_clock.is_valid()
	var pt := int(prof_clock.call()) if pon else 0
	var ph := _rv_ph
	var s0: int = prof[24] if pon else 0
	var nx: int = ch.review_phase(self, hid, _tick, ph)
	if pon:
		var rk: int = RV_PROF[clampi(ph, 0, 5)]
		pt = _lap(rk, pt)
		prof[rk] -= prof[24] - s0
	if nx > 0:
		_rv_ph = nx
		return true
	gov.update_approval(self, hid)
	gov.update_petition(self, hid)
	hh.rations[hid] = 0
	_rv_hid = -1
	_rv_ph = 0
	if pon:
		_lap(14, pt)
	return true

## One household review; true if it ran (a dead household's queued event is dropped at no cost).
func _review(hid: int, event: bool) -> bool:
	if not hh.is_alive(hid):
		return false
	count_stat("event_reviews" if event else "reviews")
	var pon := prof_clock.is_valid()
	var pt := int(prof_clock.call()) if pon else 0
	_pair(hid)
	if not hh.is_alive(hid):
		return true
	var st: int = hh.plan_state[hid]
	if st == DC.Plan.SUPPLYING or st == DC.Plan.BUILDING:
		var sb: Dictionary = host.cit_building(hh.plan_site[hid])
		if sb.is_empty():
			_end_plan(hid, "its %s site is gone" % hh.plan_kind[hid])
		elif st == DC.Plan.SUPPLYING and int(sb.get("need", 0)) == 0:
			hh.plan_state[hid] = DC.Plan.BUILDING
		_grant(hid)
	_crew_trim(hid)
	if pon:
		pt = _lap(11, pt)
	if jobs_on:
		var dj: int = int(host.cit_day())
		for aid in hh.members[hid]:
			jobs.credit(self, aid, dj)
	if pon:
		pt = _lap(12, pt)
	ch.review(self, hid, _tick)
	if pon:
		pt = _lap(13, pt)
	gov.update_approval(self, hid)
	gov.update_petition(self, hid)
	hh.rations[hid] = 0
	if pon:
		_lap(14, pt)
	return true

# --- Sites ------------------------------------------------------------------------------------------------------

func request_site(hid: int, kind: String, home_pos: Vector2i, tick: int) -> void:
	planner.request(hid, kind, home_pos, tick)
	if not _siting.has(hid):
		_siting.append(hid)

func _poll_siting(tick: int) -> void:
	var i := 0
	while i < _siting.size():
		var hid: int = _siting[i]
		if not hh.is_alive(hid) or hh.plan_state[hid] != DC.Plan.SITING:
			_siting.remove_at(i)
			continue
		var res: Dictionary = planner.result(hid)
		if res.is_empty():
			i += 1
			continue
		_siting.remove_at(i)
		var kind: String = hh.plan_kind[hid]
		var reason: String = str(res.get("reason", ""))
		var bid := 0
		if bool(res.get("ok", false)):
			bid = int(host.cit_place(kind, int(res.get("x", 0)), int(res.get("y", 0)), hid))
		if bid > 0:
			hh.plan_site[hid] = bid
			hh.plan_state[hid] = DC.Plan.SUPPLYING
			hh.plan_reason[hid] = "%s; %s" % [hh.plan_reason[hid], reason]
			_index(bid)
			note(hid, "sites its %s: %s" % [kind, reason])
			log_line("Family %d plans a %s: %s" % [hh.crest[hid], kind, reason])
			_grant(hid)
			_queue(hid)
		else:
			hh.fail_kind[hid] = kind
			hh.fail_until[hid] = tick + DC.REVIEW_TICKS * 2
			count_stat("sites_failed")
			_end_plan(hid, reason if reason != "" else "no room for a %s" % kind)

func _end_plan(hid: int, why: String) -> void:
	note(hid, "drops its %s plan: %s" % [hh.plan_kind[hid], why])
	planner.cancel(hid)
	hh.plan_kind[hid] = ""
	hh.plan_state[hid] = DC.Plan.NONE
	hh.plan_site[hid] = 0

## Shelter grant (law on by default): the public pays what a homeless family's shelter still lacks, once, while
## the public stock lasts (plan 3: "first shelters rise within 2 minutes of landing"). The first woodcutter's logs go
## before it (_woodcutter_waits).
func _grant(hid: int) -> void:
	if not gov.grants_on() or hh.home[hid] != 0 or hh.granted[hid] == 1 or hh.plan_kind[hid] != "shelter":
		return
	var sb: Dictionary = host.cit_building(hh.plan_site[hid])
	if sb.is_empty():
		return
	var nr: Array = sb.get("need_res", [])
	if _woodcutter_waits(int(nr[Defs.Res.LOGS]) - hh.claim(hid, Defs.Res.LOGS) if nr.size() > Defs.Res.LOGS else 0):
		return
	var given := 0
	var logs := 0
	var what := ""
	for r in mini(nr.size(), RES):
		var miss: int = int(nr[r]) - hh.claim(hid, r)
		if miss > 0:
			var x := transfer(0, hid, r, miss)
			if x > 0:
				given += x
				if r == Defs.Res.LOGS:
					logs += x
				what = "%s%s%d %s" % [what, ", " if what != "" else "", x, Defs.RES_NAMES[r]]
	if given > 0:
		hh.granted[hid] = 1
		count_stat("grants")
		note(hid, "receives a shelter grant: %s from the public stock" % what)
		log_line("Shelter grant: %s to Family %d" % [what, hh.crest[hid]])
		if int(_stats.grants) == 1:
			_gift_open = true             # the landing's grants: one line of news once they stop (a later migrant's is silent)
		if _gift_open:
			_gift_logs += logs
			_gift_tick = _tick

## Lane first-hour: a shelter grant of n logs would take what the first woodcutter still needs. The landing's grants took
## every log within 36 seconds, so the woodcutter (what the goal card asks for, and what brings more logs) could not be
## paid. Such a family gets nothing now, not the odd log that is over (a grant comes once), and asks again at its next review.
func _woodcutter_waits(n: int) -> bool:
	if n <= 0 or int(pub[Defs.Res.LOGS]) >= n + int(Defs.bdef("woodcutter").cost[Defs.Res.LOGS]):
		return false
	var keep := _woodcutter_keep()
	return keep > 0 and int(pub[Defs.Res.LOGS]) < n + keep

## The logs the town's first woodcutter still needs: 0 once one is built, or is a site with its logs in.
func _woodcutter_keep() -> int:
	var keep: int = int(Defs.bdef("woodcutter").cost[Defs.Res.LOGS])
	for bid in host.cit_building_ids():
		var at: Dictionary = host.cit_building_pos(bid)
		if str(at.get("kind", "")) != "woodcutter":
			continue
		if bool(at.get("done", false)):
			return 0
		var nr: Array = host.cit_building(bid).get("need_res", [])
		if nr.size() > Defs.Res.LOGS:
			keep = mini(keep, int(nr[Defs.Res.LOGS]))
	return keep

const GIFT_QUIET := 30 * Defs.TICK_RATE    # no grant for this long: the landing's shelters are paid

## Lane first-hour: most of the landing's logs went to the families' own shelters within the first minute and nobody
## said so. Told once a world, as news (never saved, never hashed).
func _gift_news() -> void:
	_gift_open = false
	if _gift_logs > 0:
		host.cit_news("Your families took %d logs for their first shelters. A woodcutter brings more." % _gift_logs)

## Lane first-hour: the market's news as the player reads it. Before the charter the town store sells only what a
## family's site lacks (_store_sale; sold = its words, "" = nothing today), so when it sold nothing and the good the
## families lack most lies there, the news says what opens it. The town's log keeps the market's own line.
## Lane rel-032: a good that lies there but is all held back (store_keeps): the news says from how much on the store sells.
func _store_news(news: String, sold: String) -> String:
	if _short.is_empty():
		return news if sold == "" else "%s %s" % [news, sold]
	var row: Array = _short[0]
	var r: int = int(row[0])
	if sold != "":
		return "Families are short of %s (want %d, offer %d). %s" % [Defs.RES_NAMES[r], int(row[1]), int(row[2]), sold]
	if not chartered and int(DC.GOOD_TIER[r]) != DC.Tier.FOOD and int(pub[r]) > 0:
		var keep: int = store_keeps(r)
		if int(pub[r]) <= keep:
			return "Families are short of %s (want %d, offer %d). The town store sells only what it has above %d: make more, or sign the town charter." % [
				Defs.RES_NAMES[r], int(row[1]), int(row[2]), keep]
	if int(pub[r]) < int(row[1]) - int(row[2]):
		return news
	return "Families are short of %s (want %d, offer %d). A town charter opens the town store to them." % [
		Defs.RES_NAMES[r], int(row[1]), int(row[2])]

## Lane first-hour: what household hid's unfinished building still lacks beyond what the family holds or has on the
## way ([[good, n]] by good; [] = nothing). View only.
func site_lacks(bid: int) -> Array:
	var out: Array = []
	var b: Dictionary = host.cit_building(bid)
	return out if b.is_empty() else _lacks_of(bid, b)

func _lacks_of(bid: int, b: Dictionary) -> Array:
	var out: Array = []
	if bool(b.get("done", false)):
		return out
	var nr: Array = b.get("need_res", [])
	var own: int = int(b.get("own", 0))
	for r in mini(nr.size(), RES):
		if int(nr[r]) <= 0:
			continue
		var miss: int = int(nr[r]) - held(own, r) - int(host.cit_incoming(bid, r))
		if miss > 0:
			out.append([r, miss])
	return out

## Lane store-sells: the market day's last step before the charter. A family with an unfinished site buys what the site
## still lacks from the town store, down to the store's floor (_store_spare), and pays with goods it offered this
## morning that no family took. Base values both ways: the store has plenty, so the market's
## scarcity prices do not apply; a family pays what it gets, rounded up by less than one unit of the last good. No food
## is sold. Then the store lends: what a workshop's family could not pay goes to it on credit (_store_loan), out of what
## the buyers left. Returns the words for the news ("" = neither).
## Lane store-fix: at most store_sales sites a tick; when more wait, _mk_more is set, the sale lies in _mk_sale and the next
## tick goes on. By then goods may have moved: a family pays only with what it still holds, the spare is never more than
## the store has over its floor now, and who asked for credit must still be building and owe nothing.
## d = what each family offered and no family took.
func _store_sale(d: PackedInt64Array) -> String:
	if chartered:                  # the economy runs the store then
		return ""
	var sold := PackedInt64Array()
	sold.resize(RES)
	var lent := PackedInt64Array()
	lent.resize(RES)
	var asks := PackedInt32Array()
	var spare := PackedInt64Array()
	var lend := 0
	var again: bool = not _mk_sale.is_empty()
	if again:
		spare = _mk_sale[1]
		sold = _mk_sale[2]
		lent = _mk_sale[3]
		asks = _mk_sale[4]
		lend = int(_mk_sale[5])
		if not spare.is_empty():
			var now := _store_spare()
			for r in RES:
				spare[r] = mini(spare[r], now[r])
	var units := 0
	var left: int = store_sales
	for i in range(_mk_i, _mk_ids.size()):
		if left <= 0:              # the other buyers: next tick
			_mk_more = true
			break
		_mk_i = i + 1
		var hid: int = _mk_ids[i]
		if not _store_buyer(hid):
			continue
		left -= 1
		var b: Dictionary = host.cit_building(hh.plan_site[hid])
		if int(b.get("own", 0)) != hid:
			continue
		var lacks: Array = _lacks_of(hh.plan_site[hid], b)
		if lacks.is_empty():
			continue
		if spare.is_empty():
			spare = _store_spare()      # counted once a day, and only when a family lacks something
		var purse := PackedInt64Array()
		purse.resize(RES)
		var worth := 0
		for r in RES:
			purse[r] = d[i * RES + r]
			if purse[r] <= 0:
				continue
			purse[r] = mini(purse[r], held(hid, r))      # it may have used some since
			if r == Defs.Res.FOOD:      # lane estate-fix: and its food for DC.RESERVE_FOOD_DAYS stays, counted now
				purse[r] = clampi(held(hid, r) - _eat_half(hid) * DC.MEALS_PER_DAY / 2 * DC.RESERVE_FOOD_DAYS, 0, purse[r])
			purse[r] = clampi(held(hid, r) - _sites_need(hid, r), 0, purse[r])      # never what its sites need (lane store-fix; cross-fix a5: also one it inherited)
			worth += purse[r] * int(DC.BASE_VP[r])
		for e in lacks:
			var r: int = int(e[0])
			var n: int = mini(int(e[1]), mini(int(spare[r]), worth / int(DC.BASE_VP[r])))
			if n <= 0:
				continue
			worth -= _store_paid(hid, purse, n * int(DC.BASE_VP[r]))
			transfer(0, hid, r, n)
			spare[r] -= n
			sold[r] += n
			units += n
		if hh.debt[hid] == 0 and DC.is_business(hh.plan_kind[hid]):
			asks.append(hid)
	var loaned := 0
	for hid in asks.slice(asks.size() if _mk_more else lend):      # credit only when every buyer was served
		if left <= 0:              # the other loans: next tick
			_mk_more = true
			break
		left -= 1
		lend += 1
		if again and not (_store_buyer(hid) and hh.debt[hid] == 0 and DC.is_business(hh.plan_kind[hid])):
			continue
		loaned += _store_loan(hid, spare, lent)
	if loaned > 0:
		_stats["store_lent"] = int(_stats.get("store_lent", 0)) + loaned
	if units > 0 or loaned > 0:
		_stats["store_sold"] = int(_stats.get("store_sold", 0)) + units
	if _mk_more:
		_mk_sale = [d, spare, sold, lent, asks, lend]
		return ""
	units = 0                      # from here the whole sale, for its words
	loaned = 0
	for r in RES:
		units += sold[r]
		loaned += lent[r]
	if units == 0 and loaned == 0:
		return ""
	if loaned == 0:
		return "The town store sold families %s for their building sites." % _goods_words(sold)
	if units == 0:
		return "The town store lent families %s for their building sites." % _goods_words(lent)
	return "The town store sold families %s and lent families %s for their sites." % [_goods_words(sold), _goods_words(lent)]

## Household hid lives and builds: the store looks at its site.
func _store_buyer(hid: int) -> bool:
	return hh.is_alive(hid) and hh.plan_site[hid] > 0 \
			and (hh.plan_state[hid] == DC.Plan.SUPPLYING or hh.plan_state[hid] == DC.Plan.BUILDING)

static func _goods_words(n: PackedInt64Array) -> String:
	var what := PackedStringArray()
	for r in RES:
		if n[r] > 0:
			what.append(Defs.amount(n[r], r))
	return ", ".join(what)

## Lane store-sells, the credit: household hid owes the store nothing and its workshop site still lacks goods it could
## not pay for. The store lends them, as far as its spare goes, and the family owes their base value (hh.debt). One open
## debt a family. Returns the value lent.
func _store_loan(hid: int, spare: PackedInt64Array, lent: PackedInt64Array) -> int:
	var v := 0
	for e in site_lacks(hh.plan_site[hid]):
		var r: int = int(e[0])
		var n: int = mini(int(e[1]), int(spare[r]))
		if n <= 0:
			continue
		transfer(0, hid, r, n)
		spare[r] -= n
		lent[r] += n
		v += n * int(DC.BASE_VP[r])
	if v > 0:
		hh.debt[hid] += v
		note(hid, "the town store lent it %s for its %s" % [DC.worth_words(v), hh.plan_kind[hid]])
	return v

## A load of n units of r household hid brought home (after the levy) pays its debt first, but never the family's food for
## the day and never what its own site still lacks. Whole units, rounded up by less than one. Returns the units that went
## to the store; the caller books the rest to the family.
func _debt_paid(hid: int, r: int, n: int) -> int:
	var free := n
	var meal: int = int(Defs.MEAL_VALUE[r])
	if meal > 0:
		var over: int = _meals_held(hid) + n * meal - _eat_half(hid) * DC.MEALS_PER_DAY / 2
		free = clampi(over, 0, n * meal) / meal
	var miss: int = _sites_need(hid, r) - held(hid, r)
	if miss > 0:
		free = mini(free, n - miss)
	var vp: int = int(DC.BASE_VP[r])
	var x: int = mini(free, (hh.debt[hid] + vp - 1) / vp)
	if x <= 0:
		return 0
	pub[r] += x
	if meal > 0:
		gov.food_in[0] += x
	_debt_less(hid, x * vp)
	return x

## Lane estate-fix: units of r that every unfinished site of household hid still needs brought from storage: its plan's,
## and one it inherited while it was building something else.
func _sites_need(hid: int, r: int) -> int:
	var n := 0
	var sites: PackedInt32Array = owned(hid)
	if hh.plan_site[hid] > 0 and not sites.has(hh.plan_site[hid]):
		sites = sites.duplicate()
		sites.append(hh.plan_site[hid])
	for bid in sites:
		var b: Dictionary = host.cit_building(bid)
		if b.is_empty() or bool(b.get("done", false)):
			continue
		var nr: Array = b.get("need_res", [])
		if r < nr.size() and int(nr[r]) > 0:
			n += maxi(0, int(nr[r]) - int(host.cit_incoming(bid, r)))
	return n

## Lane store-fix: n units of r out of household hid's cancelled site found no room in storage. They pay what it owes the
## town store, at the same price as a load brought home, before the rest is lost.
func site_lost(hid: int, r: int, n: int) -> void:
	if n <= 0 or hh.debt[hid] <= 0:
		return
	var vp: int = int(DC.BASE_VP[r])
	_debt_less(hid, mini(n, (hh.debt[hid] + vp - 1) / vp) * vp)

func _debt_less(hid: int, v: int) -> void:
	var paid: int = mini(v, hh.debt[hid])
	hh.debt[hid] -= paid
	_stats["store_repaid"] = int(_stats.get("store_repaid", 0)) + paid
	if hh.debt[hid] == 0:
		note(hid, "paid the town store back")

## A household that owes the store ends with nobody to take the debt over: its goods pay as far as they go, the rest is
## written off. Lane estate-fix: goods of its that lie in the market pay when they come back, before heir gets them.
func _debt_closed(hid: int, heir: int) -> void:
	var purse := PackedInt64Array()
	for r in RES:
		purse.append(maxi(0, hh.claim(hid, r)))
	_debt_less(hid, _store_paid(hid, purse, hh.debt[hid]))
	var rest: int = hh.debt[hid]
	hh.debt[hid] = 0
	var row: Array = [hid, rest]
	if heir > 0 and (_mk_state == 1 or _mk_state == 2):
		for i in _mk_ids.size():
			if _mk_owner(_mk_ids[i]) == hid and _mk_offers(i):
				row.append(i)
	if rest > 0 and row.size() > 2:
		_mk_debt.append(row)
	else:
		_write_off(hid, rest)

## Does the family at place i of the market have goods in it?
func _mk_offers(i: int) -> bool:
	for r in RES:
		if _mk_escrow[i * RES + r] > 0:
			return true
	return false

## Lane estate-fix: the goods are back (back: what each place in the market got): those of a family that ended owing the
## store pay it first, then what is left is written off.
func _mk_pay_debts(back: PackedInt64Array) -> void:
	for row in _mk_debt:
		var rest: int = int(row[1])
		for i: int in row.slice(2):
			var heir: int = _mk_owner(_mk_ids[i])
			var purse := PackedInt64Array()
			for r in RES:
				purse.append(clampi(back[i * RES + r], 0, maxi(0, held(heir, r))))
			var paid: int = mini(rest, _store_paid(heir, purse, rest))
			for r in RES:
				back[i * RES + r] = purse[r]       # two families' debts never take the same goods
			rest -= paid
			_stats["store_repaid"] = int(_stats.get("store_repaid", 0)) + paid
		_write_off(int(row[0]), rest)
	_mk_debt = []

func _write_off(hid: int, rest: int) -> void:
	if rest > 0:
		_stats["store_written_off"] = int(_stats.get("store_written_off", 0)) + rest
		log_line("The town store wrote off what Family %d still owed: %s" % [hh.crest[hid], DC.worth_words(rest)])

## The charter: what families still owe is let off, and the news says so when there was anything.
func _let_debts_off() -> void:
	var v := 0
	for h in hh.ids():
		v += hh.debt[h]
		hh.debt[h] = 0
	for row in _mk_debt:
		v += int(row[1])
	_mk_debt = []
	if v > 0:
		_stats["store_let_off"] = v
		host.cit_news("The town store let the families off what they still owed it: %s." % DC.worth_words(v))

## Every good, the cheapest first (ties: the lower good).
static var _pay_order := _cheapest_first()
static func _cheapest_first() -> PackedInt32Array:
	var out: Array = range(RES)
	out.sort_custom(func(a: int, b: int) -> bool:
		return int(DC.BASE_VP[a]) < int(DC.BASE_VP[b]) or (int(DC.BASE_VP[a]) == int(DC.BASE_VP[b]) and a < b))
	return PackedInt32Array(out)

## Household hid pays `due` value out of its purse to the store, the cheapest goods first (ties: the lower good), so the
## rounding is small. Returns the value paid (at least `due`: the caller never asks for more than the purse holds).
func _store_paid(hid: int, purse: PackedInt64Array, due: int) -> int:
	var paid := 0
	for pay in _pay_order:
		if paid >= due:
			break
		if purse[pay] <= 0:
			continue
		var vp: int = int(DC.BASE_VP[pay])
		var n: int = mini(int(purse[pay]), (due - paid + vp - 1) / vp)
		purse[pay] -= n
		transfer(hid, 0, pay, n)
		paid += n * vp
	return paid

## What the town store may sell families of each good: its stock over what every open public site and level up still
## needs, the first woodcutter's logs, the shelter grants still owed and the base stock (DC.store_base). Food: none.
func _store_spare() -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(RES)
	for r in RES:
		if int(DC.GOOD_TIER[r]) == DC.Tier.FOOD or int(pub[r]) <= DC.store_base(r):
			continue
		out[r] = maxi(0, int(pub[r]) - _keeps(r, int(host.cit_public_need(r))))
	return out

## What the store holds back of good r (no food), with `need` for the open public sites and level ups.
func _keeps(r: int, need: int) -> int:
	var keep: int = DC.store_base(r) + need
	if r == Defs.Res.LOGS:
		keep += _woodcutter_keep()
	var owed: Array = Defs.bdef("shelter").cost if gov.grants_on() else []
	if r < owed.size() and int(owed[r]) > 0:
		for h in hh.ids():
			if hh.home[h] == 0 and hh.granted[h] != 1:
				keep += maxi(0, int(owed[r]) - hh.claim(h, r))
	return keep

## The same for the news and a site's card. It counts the public need anew and leaves the once-a-tick answer alone: words
## must never decide when in a tick the sim counts it.
func store_keeps(r: int) -> int:
	return _keeps(r, int(host.cit_public_need_now(r)))

# --- Market day (plan 1.5) --------------------------------------------------------------------------------------

func _market_step(day: int, heavy: bool) -> void:
	if _mk_state == 0:
		if day >= DC.MARKET_FROM_DAY and day > _mk_day and int(host.cit_day_time()) >= DC.MARKET_TIME and hh.count() > 0:
			_mk_day = day
			_mk_state = 1
			_mk_i = 0
			_mk_ids = hh.ids().duplicate()
			hh.market_ids = _mk_ids    # lane store-fix: a family that ends today: its number waits for its goods
			var n: int = _mk_ids.size() * RES
			_mk_offer.resize(n)
			_mk_want.resize(n)
			_mk_value.resize(n)
			_mk_escrow.resize(n)
			_mk_offer.fill(0)
			_mk_want.fill(0)
			_mk_value.fill(0)
			_mk_escrow.fill(0)
		return
	if heavy:
		return            # one heavy job a tick (see step)
	if _mk_state == 1:
		if _mk_i < _mk_ids.size():
			_mk_prepare(_mk_i)
			_mk_i += 1
			return
		barter.begin(day, _mk_ids, _mk_offer, _mk_want, _mk_value)
		_mk_state = 2
		return
	if _mk_state == 3:
		_mk_sell(_mk_sale[0])
		return
	if barter.step():
		_mk_finish()

## One household's offers (surplus above its keep), wants (deficits) and values; offers move into escrow.
func _mk_prepare(i: int) -> void:
	var hid: int = _mk_ids[i]
	if not hh.is_alive(hid):
		return
	ch.value_snapshot(self, hid)
	var food_keep: int = ch.need_day * DC.RESERVE_FOOD_DAYS
	for r in RES:
		var held: int = hh.claim(hid, r)
		var offer := 0
		var want := 0
		if r == Defs.Res.FOOD:
			offer = maxi(0, held - food_keep)
			want = maxi(0, food_keep - ch.held_meals)
		elif int(DC.GOOD_TIER[r]) == DC.Tier.FOOD:
			offer = 0                                # bread and meat are eaten, not swapped (phase 0)
		elif ch.need_r[r] > 0:
			offer = maxi(0, held - int(ch.need_r[r]))
			want = int(ch.lack[r])
		else:
			offer = held
		var k := i * RES + r
		_mk_offer[k] = offer
		_mk_want[k] = want
		_mk_value[k] = ch.v[r]
		if offer > 0:
			hh.add_claim(hid, r, -offer)
			_mk_escrow[k] = offer

## Lane estate-fix: how much of good r lies in the running market (in the town's stock, in nobody's claim).
func in_market(r: int) -> int:
	var n := 0
	if _mk_state != 0:
		for i in _mk_ids.size():
			n += _mk_escrow[i * RES + r]
	return n

## Lane store-fix: who gets the market goods of family hid: itself, or its heir when it ended since the morning (0 = the
## public).
func _mk_owner(hid: int) -> int:
	if hh.is_alive(hid):
		return hid
	for j in range(0, _mk_to.size(), 2):
		if _mk_to[j] == hid:
			return _mk_to[j + 1]
	return 0

## Family hid ends while the market runs: its goods there are heir's, and so are those it had from a family before it.
func _mk_heir(hid: int, heir: int) -> void:
	if _mk_state == 0:
		return
	for j in range(0, _mk_to.size(), 2):
		if _mk_to[j + 1] == hid:
			_mk_to[j + 1] = heir
	if heir > 0 and _mk_ids.has(hid):
		_mk_to.append(hid)
		_mk_to.append(heir)

## The clearing is over: every family gets its goods back, with what it swapped. Then the town store sells.
func _mk_finish() -> void:
	var d: PackedInt64Array = barter.delta()
	var free := PackedInt64Array()             # what each family offered and no family took
	free.resize(_mk_escrow.size())
	var got := PackedInt64Array()              # what each gets back
	got.resize(_mk_escrow.size())
	for i in _mk_ids.size():
		var hid: int = _mk_owner(_mk_ids[i])
		for r in RES:
			var k := i * RES + r
			var back: int = _mk_escrow[k] + d[k]
			free[k] = maxi(0, _mk_escrow[k] + mini(0, d[k]))
			if back == 0:
				continue
			got[k] = back
			if hid > 0:
				hh.add_claim(hid, r, back)
			else:
				pub[r] += back
	_mk_escrow.fill(0)
	_mk_pay_debts(got)
	_mk_state = 3
	_mk_i = 0
	_mk_sell(free)

## The town store's sale, as many ticks as it takes, then the end of the market day.
func _mk_sell(d: PackedInt64Array) -> void:
	_mk_more = false
	var sold := _store_sale(d)
	if _mk_more:
		return
	_mk_sale = []
	_mk_i = _mk_ids.size()
	var moved := 0
	for x in barter.delta():
		moved += maxi(0, x)
	_mk_state = 0
	_mk_to = PackedInt32Array()
	hh.market_ids = PackedInt32Array()
	_short = barter.shortage()
	for r in RES:
		var is_short := false
		for row in _short:
			if int(row[0]) == r:
				is_short = true
				break
		short_days[r] = short_days[r] + 1 if is_short else 0
		short_bp[r] = mini(DC.SHORT_CAP_BP - BP, short_days[r] * DC.SHORT_BP_PER_DAY)
	count_stat("market_days")
	_stats["swapped_units"] = int(_stats.get("swapped_units", 0)) + moved
	var news: String = barter.news()
	if news == "":
		news = "Market day: %d goods changed hands." % moved
	log_line(news)
	if sold != "":
		log_line(sold)
	host.cit_news(_store_news(news, sold))

# --- Weddings and households ------------------------------------------------------------------------------------

func _join(aid: int, hid: int) -> void:
	if aid >= _hh_of.size():
		_hh_of.resize(aid + 64)
	_hh_of[aid] = hid
	hh.add_member(hid, aid)
	host.cit_set_hh(aid, hid)

func household_of(aid: int) -> int:
	return _hh_of[aid] if aid > 0 and aid < _hh_of.size() else 0

## births-fix: a baby born to household hid keeps who its parents are, in one whole number: the two lowest member ids in
## it, without children and without anybody whose own parents live there too. People who came from outside have none.
func _set_parents(kid: int, hid: int) -> void:
	var m: PackedInt32Array = hh.members[hid]
	var p1 := 0
	for aid in m:
		if aid == kid or aid > PAR_MASK or host.cit_ls(aid) == 1:
			continue
		var par: int = host.cit_par(aid)
		if par != 0 and (m.has(par & PAR_MASK) or m.has(par >> PAR_BITS)):
			continue
		if p1 != 0:
			host.cit_set_par(kid, (aid << PAR_BITS) + p1)
			return
		p1 = aid
	if p1 != 0:
		host.cit_set_par(kid, p1)

## births-fix: brothers and sisters, or a parent and his own child: never a pair. Nothing known (0) = strangers.
func kin(x: int, y: int) -> bool:
	var a: int = host.cit_par(x)
	var b: int = host.cit_par(y)
	if a == 0 and b == 0:
		return false
	var a1 := a & PAR_MASK
	var a2 := a >> PAR_BITS
	var b1 := b & PAR_MASK
	var b2 := b >> PAR_BITS
	return a1 == y or a2 == y or b1 == x or b2 == x \
		or (a1 != 0 and (a1 == b1 or a1 == b2)) or (a2 != 0 and (a2 == b1 or a2 == b2))

## Two single adults of different households pair up (lowest ids first): the higher household joins the lower.
func _pair(hid: int) -> void:
	if not _single_adult(hid):
		return
	for h2 in hh.ids():
		if h2 != hid and _single_adult(h2) and not kin(hh.members[hid][0], hh.members[h2][0]):
			var keep: int = mini(hid, h2)
			var gone: int = maxi(hid, h2)
			var gm: PackedInt32Array = hh.members[gone]
			var aid: int = gm[0]
			hh.remove_member(gone, aid)
			_join(aid, keep)
			if hh.home[keep] > 0:
				host.cit_set_home(aid, hh.home[keep])
			log_line("Wedding: Families %d and %d are one family now" % [hh.crest[keep], hh.crest[gone]])
			note(keep, "a wedding: #%d joins the family" % aid)
			count_stat("weddings")
			_dissolve(gone, keep)
			_queue(keep)
			return

## Lane births (weddings.gd): aid moves from one household to another. The caller sets its home and dissolves a
## household left empty.
func move_member(aid: int, from: int, to: int) -> void:
	hh.remove_member(from, aid)
	_join(aid, to)

## Lane births: a grown child starts its own household (no home yet). Returns its id.
func leave_family(aid: int) -> int:
	var from: int = household_of(aid)
	var hid: int = hh.create(_tick)
	_grow_owned()
	move_member(aid, from, hid)
	host.cit_set_home(aid, 0)
	note(from, "#%d is grown up and moved out" % aid)
	count_stat("moved_out")
	return hid

func _single_adult(hid: int) -> bool:
	var m: PackedInt32Array = hh.members[hid]
	if m.size() != 1:
		return false
	var a: Dictionary = host.cit_agent(m[0])
	return int(a.get("ls", 0)) == 0

## A household ends: its goods and buildings pass to `heir` (-1 = find one: the household sharing its home), else
## to the public. quiet: no line in the town's log (weddings.gd says one a day for all of them).
func _dissolve(hid: int, heir: int, quiet: bool = false) -> void:
	var wed := heir > 0
	if hh.debt[hid] > 0:           # lane store-sells: a wedding takes the debt along; else the goods pay it (below)
		if wed:
			hh.debt[heir] += hh.debt[hid]
			hh.debt[hid] = 0
	if heir < 0:
		heir = 0
		var home: int = hh.home[hid]
		if home > 0:
			for h in hh.ids():
				if h == hid:
					continue
				for aid in hh.members[h]:
					if int(host.cit_agent(aid).get("sh", 0)) == home:
						heir = h
						break
				if heir > 0:
					break
	if not wed and hh.debt[hid] > 0:
		_debt_closed(hid, heir)
	host.cit_heir(hid, heir)       # lane store-fix: loads on their way home are the heir's too (0 = the town's)
	_mk_heir(hid, heir)            # and its goods in a running market
	for r in RES:
		var n: int = hh.claim(hid, r)
		if n != 0:
			hh.add_claim(hid, r, -n)
			if heir > 0:
				hh.add_claim(heir, r, n)
			else:
				pub[r] += n
	var blds: PackedInt32Array = owned(hid).duplicate()
	for bid in blds:
		_set_owner(bid, heir)
		if heir > 0 and hh.home[heir] == 0 and bid == hh.home[hid]:
			hh.home[heir] = bid
			for aid in hh.members[heir]:
				host.cit_set_home(aid, bid)
	if heir > 0:                   # lane estate-fix: and the site it was building
		_plan_over(hid, heir)
	if hh.housing != null and not quiet:    # before the number is free (weddings.gd: on_wedding does it)
		hh.housing.on_family_end(self, hid, heir)
	if hh.stores != null:
		hh.stores.on_family_end(self, hid)
	planner.cancel(hid)
	var si := _siting.find(hid)
	if si >= 0:
		_siting.remove_at(si)
	var ei := _evq.find(hid)
	if ei >= 0:
		_evq.remove_at(ei)
	var crest: int = hh.crest[hid]
	hh.dissolve(hid)
	if quiet:
		return
	log_line("Family %d is no more; what they had goes to %s" % [crest,
		("Family %d" % hh.crest[heir]) if heir > 0 else "the public"])

## Lane estate-fix: household hid ends with an unfinished site, which is heir's now. An heir without a plan of its own
## goes on with it. A home for an heir that has one: a house to sell or let when it was meant so or has no more beds than
## the heir's home, else the family moves in when it is done.
func _plan_over(hid: int, heir: int) -> void:
	var site: int = hh.plan_site[hid]
	if site <= 0 or hh.plan_state[heir] != DC.Plan.NONE or hh.plan_site[heir] != 0:
		return
	var b: Dictionary = host.cit_building(site)
	if b.is_empty() or bool(b.get("done", false)) or int(b.get("own", 0)) != heir:
		return
	var kind: String = hh.plan_kind[hid]
	var home: int = hh.home[heir]
	if DC.is_home(kind) and home > 0:
		var better: bool = int(Defs.bdef(kind).get("beds", 0)) > int(host.cit_home_beds(home))
		if jobs_on:
			if not hh.hs().plan_over(hid, heir, home, better):
				return
		elif not better:
			return
	hh.plan_kind[heir] = kind
	hh.plan_state[heir] = hh.plan_state[hid]
	hh.plan_site[heir] = site
	hh.plan_reason[heir] = hh.plan_reason[hid]

func _set_owner(bid: int, owner: int) -> void:
	host.cit_set_owner(bid, owner)
	_unindex(bid)
	_index(bid)

# --- Building index ---------------------------------------------------------------------------------------------

func _grow_owned() -> void:
	while _owned.size() < hh.cap:
		_owned.append(PackedInt32Array())

func owned(hid: int) -> PackedInt32Array:
	if hid > 0 and hid < _owned.size():
		return _owned[hid]
	return PackedInt32Array()

func _index(bid: int) -> void:
	if bid <= 0:
		return
	var b: Dictionary = host.cit_building(bid)
	if b.is_empty():
		return
	if bid >= _bown.size():
		_bown.resize(bid + 64)
		_bkind.resize(bid + 64)
	if _bown[bid] != 0:
		return
	var own: int = int(b.get("own", 0))
	var kind: String = str(b.get("kind", ""))
	_bown[bid] = own + 1
	_bkind[bid] = kind
	_kind_n[kind] = int(_kind_n.get(kind, 0)) + 1
	if own > 0:
		_kind_own[kind] = int(_kind_own.get(kind, 0)) + 1
		_grow_owned()
		var l: PackedInt32Array = _owned[own]
		var i := 0
		while i < l.size() and l[i] < bid:
			i += 1
		l.insert(i, bid)
		_owned[own] = l
	if kind == "campfire" and bool(b.get("done", false)) and not _campfires.has(bid):
		_campfires.append(bid)

func _unindex(bid: int) -> void:
	if bid <= 0 or bid >= _bown.size() or _bown[bid] == 0:
		return
	var own: int = _bown[bid] - 1
	var kind: String = _bkind[bid]
	_kind_n[kind] = maxi(0, int(_kind_n.get(kind, 0)) - 1)
	if own > 0:
		_kind_own[kind] = maxi(0, int(_kind_own.get(kind, 0)) - 1)
	if own > 0 and own < _owned.size():
		var l: PackedInt32Array = _owned[own]
		var i := l.find(bid)
		if i >= 0:
			l.remove_at(i)
			_owned[own] = l
	var ci := _campfires.find(bid)
	if ci >= 0:
		_campfires.remove_at(ci)
	_bown[bid] = 0
	_bkind[bid] = ""

func _rebuild_index() -> void:
	_bown.fill(0)
	_bkind.fill("")
	_kind_n.clear()
	_kind_own.clear()
	_campfires.resize(0)
	_owned.clear()
	_grow_owned()
	for bid in host.cit_building_ids():
		_index(bid)
	_hh_of.fill(0)
	for h in hh.ids():                    # the saved member lists: they also know who is away (soldiers, letter carriers)
		for aid in hh.members[h]:
			if aid >= _hh_of.size():
				_hh_of.resize(aid + 64)
			_hh_of[aid] = h
	for aid in host.cit_agent_ids():      # a save from before lane hh-index: somebody came home with an old number
		if int(host.cit_agent(aid).get("hh", 0)) != household_of(aid):
			host.cit_set_hh(aid, household_of(aid))

func kind_count(kind: String) -> int:
	return int(_kind_n.get(kind, 0))

## Lane cit-herd: household-owned buildings of `kind` (built or under construction). Public buildings stock the
## public store, not the market (market participants are households only), so they never cover a market gap.
func own_kind_count(kind: String) -> int:
	return int(_kind_own.get(kind, 0))

## Lane cit-herd: how many more units of good r were wanted than offered at the last market day (0 = not short).
func short_gap(r: int) -> int:
	for row in _short:
		if int(row[0]) == r:
			return maxi(0, int(row[1]) - int(row[2]))
	return 0

func has_campfire() -> bool:
	return _campfires.size() > 0

func active_projects() -> int:
	var n := 0
	for h in hh.ids():
		var st: int = hh.plan_state[h]
		if st != DC.Plan.SITING and st != DC.Plan.SUPPLYING:
			continue
		# exempt (choices._choose_project): a homeless family's first home (TUNING cit0) and a bigger home whose goods
		# the family holds (lane cit-grow: it needs nothing from the market; one bought at market stops counting then)
		if DC.is_home(hh.plan_kind[h]) and (hh.home[h] == 0 or _holds_plan_goods(h)):
			continue
		n += 1
	return n

## The household holds every good its open plan still needs: the kind's cost while siting, what the site still lacks
## while supplying (a load on its way there is neither, so the plan counts for that walk).
func _holds_plan_goods(h: int) -> bool:
	var need: Array = Defs.bdef(hh.plan_kind[h])["cost"]
	if hh.plan_state[h] == DC.Plan.SUPPLYING:
		need = host.cit_building(hh.plan_site[h]).get("need_res", need)
	for r in mini(need.size(), RES):
		if hh.claim(h, r) < int(need[r]):
			return false
	return true

# --- Jobs and crew ----------------------------------------------------------------------------------------------

func set_job(aid: int, job: int, jt: int) -> void:
	host.cit_set_job(aid, job, jt)
	if jobs_on:
		jobs.on_job_change(aid, job, jt)
	var ci := _crew.find(aid)
	if job == DC.Job.CREW and ci < 0:
		var i := 0
		while i < _crew.size() and _crew[i] < aid:
			i += 1
		_crew.insert(i, aid)
		_crew_day.insert(i, int(host.cit_day()))
		host.cit_set_gov(aid, true)
	elif job != DC.Job.CREW and ci >= 0:
		_crew.remove_at(ci)
		_crew_day.remove_at(ci)
		host.cit_set_gov(aid, false)
		if _crew.is_empty() and gov.crew_slots > 0:
			# Lane cit-progress: an empty crew stops every public building and public site, and nothing else says so.
			log_line("The works crew is empty: its last member left for better work. Public buildings stand idle; raise the pay (Government, Works crew).")
		if crew_open():
			_crew_call(household_of(aid))   # lane cit-crew2: the place they left is offered round at once
	count_stat("job_changes")

## Lane v021-crewwage: after the charter (with the jobs economy on) the works crew is paid money by the economy
## (the public wage from the treasury, WAGE_PUBLIC), not meals; the crew is set at each sunrise by _charter_crew_day.
func crew_money() -> bool:
	return chartered and jobs_on

## Lane v021-crewwage: a chartered town's sunrise for the works crew, right after that day's pay, in the same order on
## every peer. (1) Over the places: members leave, free ones (no building) first, then the rest, highest id first;
## each was on the crew all yesterday, so the state paid them one last day. (2) Under the places: the state hires
## idle grown-ups (no job, not on the crew), lowest id first; families no longer review after the charter, so this is
## how anyone joins (the public wage is at least the market wage). (3) The state's public posts follow the crew.
func _charter_crew_day() -> void:
	host.recount_places()
	var places := crew_places()
	var over: int = _crew.size() - places
	if over > 0:
		var free: Array = []
		var busy: Array = []
		for aid in _crew:
			var b := int(host.cit_agent(int(aid)).get("b", 0))
			if b == 0:
				free.append(int(aid))
			else:
				busy.append(int(aid))
		free.reverse()
		busy.reverse()
		var go: Array = free + busy
		var left := 0
		for aid in go:
			if left >= over:
				break
			var hid := household_of(aid)
			set_job(aid, DC.Job.NONE, 0)
			if hid > 0:
				note(hid, "#%d leaves the works crew: fewer places (paid one last day)" % aid)
			left += 1
		log_line("%d left the works crew at sunrise (fewer places), paid one last day" % left)
	else:
		_crew_hire(-over)
	host.crew_posts_sync()

## Lane space-crew: a chartered town with wage jobs off, once a day after the crew's pay: idle grown-ups take the open
## places. Families no longer review, so before this only a cit_crew command hired, and nobody took the place of a member
## who died (100 days: a crew of 50 went to 7, the launch pad stood at 0 of 6, 58 people idle). Never more crew than the
## public food can pay for CREW_REFILL_DAYS days; no pay, nobody.
func _crew_refill() -> void:
	host.recount_places()
	var need: int = crew_places() - _crew.size()
	var pay: int = int(gov.crew_pay)
	if need <= 0 or pay <= 0:
		return
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += int(pub[r])
	need = mini(need, pf / (pay * CREW_REFILL_DAYS) - _crew.size())
	if need > 0:
		_crew_hire(need, true)

## Lane fs-fix-econ #2: (2) of the sunrise above: the state hires `need` idle grown-ups onto the works crew (a qualified
## hand for a post that needs one first, then the lowest ids). Also run when Owen adds a place after the charter
## (cit_crew: Add crew on a building, or the Government tab), so the hand starts that tick, not the next sunrise.
## jobless (lane crew-fix, _crew_refill): only people without any work; the player's own order also takes a gatherer.
func _crew_hire(need: int, jobless := false) -> int:
	var hired := 0
	var took := {}
	# Lane v021-crewsim (research hut #63 at 0 of 2 in the crewwage shots): a post that needs a qualification
	# nobody free on the crew has (host.crew_qual_gaps) is filled first, by the qualified idle grown-up with the
	# lowest id. With every place taken, a free crew member who fits none of those posts (the highest id first)
	# makes way for them (paid one last day, as above): the lowest-id rule alone kept the crew full of people
	# who could not take the open posts while a schooled grown-up sat idle.
	for g in host.crew_qual_gaps():
		var open := int(g[2])
		for aid in host.crew_qual_idle(String(g[1])):
			if open <= 0:
				break
			if took.has(int(aid)) or _crew.has(int(aid)):
				continue
			if hired >= need:
				var out_id := _crew_spare(took)
				if out_id <= 0:
					break
				var ohid := household_of(out_id)
				set_job(out_id, DC.Job.NONE, 0)
				if ohid > 0:
					note(ohid, "#%d leaves the works crew for a qualified hand (paid one last day)" % out_id)
				took[out_id] = true
				need += 1
			set_job(int(aid), DC.Job.CREW, 0)
			took[int(aid)] = true
			hired += 1
			open -= 1
	for aid in (host.cit_jobless_adults() if jobless else host.cit_idle_adults()):
		if hired >= need:
			break
		if household_of(int(aid)) <= 0 or _crew.has(int(aid)) or took.has(int(aid)):
			continue
		set_job(int(aid), DC.Job.CREW, 0)
		hired += 1
	return hired

## Lane v021-crewsim: the crew member who makes way for a qualified hand at sunrise: free (no building), not hired
## this sunrise (took), and qualified for none of the open qualified posts (host.crew_qual_gaps), highest id first.
## 0 = nobody can go.
func _crew_spare(took: Dictionary) -> int:
	var kinds: Array = []
	for g in host.crew_qual_gaps():
		if not kinds.has(String(g[1])):
			kinds.append(String(g[1]))
	var best := 0
	for aid in _crew:
		var a: Dictionary = host.cit_agent(int(aid))
		if int(aid) <= best or took.has(int(aid)) or int(a.get("b", 0)) != 0:
			continue
		var fits := false
		for k in kinds:
			if host.cit_post_ok(int(aid), String(k)):
				fits = true
				break
		if not fits:
			best = int(aid)
	return best

func crew_open() -> bool:
	return _crew.size() < crew_places()

## Lane cit-idle4 (idle_mode bit 512; round 3 default s11: newcomer households hired by the auto crew worked public
## sites by day and slept outside by night, their own shelter never built): the auto crew (places never set) takes no
## one from a household with no home of its own; it keeps at its house. A crew the player (or the brain) set takes
## anyone. Bit 8192 (round 4c default s11 Hard: 20 of 31 people in homeless households idle by day in public beds,
## their home siting failing on a crowded map, beside an open crew place): the auto crew also takes a homeless family
## whose home siting failed lately (fail_kind a home kind, before fail_until) while nobody sleeps outside
## (host.rough_sleepers 0): a family that can site its home still builds it.
func crew_hires(hid: int) -> bool:
	if (idle_mode & 512) == 0 or gov.crew_set or hh.home[hid] != 0:
		return true
	return (idle_mode & 8192) != 0 and DC.HOME_KINDS.has(hh.fail_kind[hid]) and _tick < hh.fail_until[hid] \
			and int(host.rough_sleepers()) <= 0

## The works crew's places today. Lane cit-idle4 (idle_mode bit 1024): the places set are a floor; while the public
## food holds BANK_DAYS days of pay for each, the crew takes on extra hands for the public jobs there are (host
## bank_places, at most CREW_SLOTS_MAX). The auto crew (never set) grows by its own test (host._crew_auto); 0 places set
## or no pay: no crew beyond them.
func crew_places() -> int:
	if crew_money():
		# Lane v021-crewwage: after the charter the places are Owen's set places, at least the running public
		# buildings' staff (each at his + / - count, else its cap; the same max the bank rule used before). Fire all
		# (slots 0) keeps the building staff; a building's Fire staff (count 0) takes its share away. No meal or
		# public-food test: the treasury pays.
		return maxi(int(gov.crew_slots), int(host.pub_staff_jobs()))
	var n: int = int(gov.crew_slots)
	if (idle_mode & 1024) != 0 and gov.crew_set and n > 0 and int(gov.crew_pay) > 0:
		n = maxi(n, int(host.bank_places()))
	return n

## Lane cit-idle r2: crew member aid was hired (or last chose to stay) today and has not been paid since.
func crew_held(aid: int) -> bool:
	var ci := _crew.find(aid)
	return ci >= 0 and gov.pay_day <= _crew_day[ci]

## Lane cit-idle r2: a paid crew member chose to stay at their review: hired again for today.
func crew_stay(aid: int) -> void:
	var ci := _crew.find(aid)
	if ci >= 0:
		_crew_day[ci] = int(host.cit_day())

## Lane cit-idle (Owen: "half the population is just idle"; measured: 3 adults in 4 stood still by day, nearly all
## hand gatherers whose job was worth something to the family but could not happen: the town storage had no room for
## the good, or no tile of it lay within reach of home). The host marks such a family's good "dry" for a while when a
## hand-gathering think fails; the work pass then values that good at 0, so the person takes the next work. Keyed
## hid * 8 + r (hid 0 = the crew), value = the tick it lapses. Saved and hashed only when any is set.
var _dry := {}
## Lane cit-idle tuning knob for tools/cit_idle_measure.gd --mode (never saved, never set by the game): bit 1 dry marks,
## bit 2 choices._next_work: nothing worth doing -> gather food while the public food is short (round 2), bit 4 host._crew_auto, bit 8 a "storage full" mark waits
## for the family's clock review (off: it asks for a review at once, which churned jobs 3x), bit 16 host.pub_stocked
## (a public camp or workshop stops at its good's public stock), bit 32 families pull: the open-jobs part only as far
## as free beds, bit 64 (lane cit-idle3) host: free crew fill the public food jobs that pay for themselves first while the
## public food is short, and the auto crew opens a place for one (host._food_fill, _crew_auto), bit 128 (lane cit-idle3;
## round 3 measure: s1 public food 22 -> 1212, hunger peak 45 -> 0) host._commons_task: a family with no berries
## near home looks as far as COMMONS_FAR_RADIUS. Lane cit-idle4 (round 3: default s11 deaths 18 vs herd 9, newcomers
## asleep outside; player s1 work 10.90 vs 15.59, the crew full and public food banked): bit 256 families pull and
## accept_migrants count only beds a newcomer could sleep in (host.newcomer_beds; safety part too), bit 512
## choices._work_pass: the auto crew never hires a family with no home of its own, bit 1024 crew_places(): the places
## set are a floor, the banked public food opens more (host.bank_places); bit 256 also stops the colony's growth
## settlers while anyone has no bed tonight (Colony.growth_rate, host.rough_sleepers). Round 4 measure (player s1: ~7 of
## the crew stood still with no public site open and no log tile near the crate): bit 2048 host._crew_hand: the free crew
## look as far as COMMONS_FAR_RADIUS, then take the next good with a tile and room (logs, stone, food). Round 4b
## (default s11 Hard: a settler let in with nobody outside but no bed for him, a family that could site no home, dead
## in the next storm, 9 times over): bit 4096 (with 256) Colony.growth_rate: a growth settler comes only while a
## newcomer bed waits (host.newcomer_beds), as migrants do. Round 4c (default s11 Hard: 20 of 31 people in homeless
## households that could site no home, all in public beds, idle by day beside an open crew place): bit 8192
## crew_hires: the auto crew also takes a homeless family whose home siting failed lately while nobody sleeps outside;
## (player s1, s7: free crew hands piled 4,380 and 15,941 public logs, the storage stood full all game and every hand
## gathering went dry) bit 16384 host._crew_hand skips a building good the public holds PUB_KEEP of over the open
## sites' need; bit 32768 choices._next_work: an adult with nothing worth doing gathers food by hand while the town's
## storage is under three quarters full (host.hand_food_room), not only while the public food is short.
## Default 65535; 0 = the herd behaviour.
var idle_mode := 65535

## review: the family looks again soon (an event review), not at its next clock review.
func mark_dry(hid: int, r: int, ticks: int, review: bool = true) -> void:
	if (idle_mode & 1) == 0:
		return
	var key := hid * 8 + r
	if int(_dry.get(key, 0)) > _tick:
		return
	var gone: Array = []
	for k in _dry:
		if int(_dry[k]) <= _tick:
			gone.append(k)
	for k in gone:
		_dry.erase(k)
	_dry[key] = _tick + ticks
	if hid > 0 and (review or (idle_mode & 8) == 0):
		_queue(hid)                   # the family looks again soon, not at its next clock review

func commons_dry(hid: int, r: int) -> bool:
	return not _dry.is_empty() and int(_dry.get(hid * 8 + r, 0)) > _tick

func crew_ids() -> PackedInt32Array:
	return _crew

## Fewer crew places than crew: this household's crew members leave first-come at its review.
func _crew_trim(hid: int) -> void:
	for aid in hh.members[hid]:
		if _crew.size() <= crew_places():
			return
		if _crew.has(aid):
			set_job(aid, DC.Job.NONE, 0)
			note(hid, "#%d leaves the works crew: fewer places" % aid)

# --- Ledger hooks (CITIZENS_CONTRACT section 4) -----------------------------------------------------------------

func deposit(owner: int, r: int, n: int) -> void:
	if n <= 0 or r < 0 or r >= RES:
		return
	if chartered:                  # lane charter-handover: every good is public after the charter
		pub[r] += n
		return
	if owner < 0:                  # lane gov-laws: a bounty taker's load: public goods, the bounty pays the family
		pub[r] += n
		if int(Defs.MEAL_VALUE[r]) > 0:
			gov.food_in[0] += n         # lane cit-idle r2: public food income (host._crew_auto)
		gov.bounty_delivered(self, (-owner) / DC.BOUNTY_CO, (-owner) % DC.BOUNTY_CO, r, n)
		return
	if owner <= 0 or not hh.is_alive(owner):
		pub[r] += n
		if int(Defs.MEAL_VALUE[r]) > 0:
			gov.food_in[0] += n
		return
	var k: int = owner * RES + r
	var owed: int = n * gov.levy_bp() + hh.carry[k]
	var p: int = owed / BP
	hh.carry[k] = owed % BP
	pub[r] += p
	if p > 0 and int(Defs.MEAL_VALUE[r]) > 0:
		gov.food_in[0] += p
	n -= p
	if hh.debt[owner] > 0 and n > 0:      # lane store-sells: a load brought home pays the town store first
		n -= _debt_paid(owner, r, n)
	hh.claims[k] += n

## Goods that left storage out of `owner`'s own claim (take) and come back unused: credited in full, no levy (lane
## cit1b: the levy is paid once, when the goods first came in; deposit() here charged it again, a leak to public).
func redeposit(owner: int, r: int, n: int) -> void:
	if n <= 0 or r < 0 or r >= RES:
		return
	if chartered or owner <= 0 or not hh.is_alive(owner):
		pub[r] += n
		return
	hh.claims[owner * RES + r] += n

func take(owner: int, r: int, n: int) -> int:
	if n <= 0 or r < 0 or r >= RES:
		return 0
	if chartered or owner <= 0 or not hh.is_alive(owner):
		var x: int = mini(n, pub[r])
		pub[r] -= x
		return x
	var y: int = mini(n, hh.claim(owner, r))
	hh.add_claim(owner, r, -y)
	return y

func held(owner: int, r: int) -> int:
	if r < 0 or r >= RES:
		return 0
	if chartered or owner <= 0:
		return pub[r]
	return hh.claim(owner, r) if hh.is_alive(owner) else 0

## Move goods between owners (0 = public); stock is unchanged. Returns what moved.
func transfer(from: int, to: int, r: int, n: int) -> int:
	var x := take(from, r, n)
	if x <= 0:
		return 0
	if chartered or to <= 0 or not hh.is_alive(to):
		pub[r] += x
	else:
		hh.add_claim(to, r, x)
	return x

func take_meal(aid: int) -> int:
	if chartered:                  # lane econ-owed: the food the family bought at market first, then the public store
		return _pantry_meal(aid)
	var hid := household_of(aid)
	var mode: int = gov.ration_mode()
	if mode == 2:
		var r0 := _public_meal()
		if r0 >= 0:
			_ration(hid)
			return r0
	if hid > 0 and hh.is_alive(hid):
		for r in Defs.FOOD_EAT_ORDER:
			if hh.claim(hid, r) > 0:
				hh.add_claim(hid, r, -1)
				return r
	if mode >= 1:
		var r1 := _public_meal()
		if r1 >= 0:
			_ration(hid)
			return r1
	return -1

## Lane econ-owed: a chartered town's meal: the eater's own family's food (what it bought at market, pantry_add), else
## the public store's. One unit from one of the two.
func _pantry_meal(aid: int) -> int:
	var hid := household_of(aid)
	if hid > 0 and hh.is_alive(hid):
		for r in Defs.FOOD_EAT_ORDER:
			if hh.claim(hid, r) > 0:
				hh.add_claim(hid, r, -1)
				if pantry_eaten.size() != RES:
					pantry_eaten.resize(RES)
				pantry_eaten[r] += 1
				return r
	return _public_meal()

## Lane econ-owed: meals (Defs.MEAL_VALUE) the families of a chartered town still want at home: DC.FOOD_DAYS_FULL days
## of what each family eats (children eat half), less what it holds. The market sells them no more than this.
func pantry_gap() -> int:
	var gap := 0
	if chartered:
		for h in hh.ids():
			gap += maxi(0, _eat_half(h) * DC.MEALS_PER_DAY / 2 * DC.FOOD_DAYS_FULL - _meals_held(h))
	return gap

func _eat_half(h: int) -> int:
	var w := 0
	for aid in hh.members[h]:
		w += int(DC.EAT_HALF[clampi(int(host.cit_agent(aid).get("ls", 0)), 0, 2)])
	return w

func _meals_held(h: int) -> int:
	var m := 0
	for r in Defs.FOOD_EAT_ORDER:
		m += hh.claim(h, r) * int(Defs.MEAL_VALUE[r])
	return m

## Lane econ-owed: n units of food r the families of a chartered town bought at market go from the public share (the
## host deposited them there) to the families. The economy keeps the households' money by class, not by family, so
## the food is shared by need: the family with the fewest meals per mouth first (a water level found by bisection,
## the last units one each, lowest level first, then ascending id). With no family it stays public. Returns the units
## handed out.
func pantry_add(r: int, n: int) -> int:
	if not chartered or r < 0 or r >= RES:
		return 0
	n = mini(n, pub[r])
	var mv: int = int(Defs.MEAL_VALUE[r])
	if n <= 0 or mv <= 0:
		return 0
	var ids := PackedInt32Array()
	var w := PackedInt64Array()
	var m := PackedInt64Array()
	var top := 0
	for h in hh.ids():
		var x := _eat_half(h)
		if x > 0:
			ids.append(h)
			w.append(x)
			m.append(_meals_held(h) * BP)
			top = maxi(top, m[m.size() - 1] / x)
	if ids.is_empty():
		return 0
	var lo := 0                    # level (BP of a meal per half mouth) whose shares fit in n
	var hi: int = top + n * mv * BP + 1
	while hi - lo > 1:
		var mid: int = (lo + hi) / 2
		var s := 0
		for i in ids.size():
			s += maxi(0, mid * w[i] - m[i]) / (mv * BP)
		if s <= n:
			lo = mid
		else:
			hi = mid
	var left := n
	var order := []
	for i in ids.size():
		var u: int = maxi(0, lo * w[i] - m[i]) / (mv * BP)
		if u > 0:
			hh.add_claim(ids[i], r, u)
			left -= u
		order.append([(m[i] + u * mv * BP) / w[i], ids[i]])
	if left > 0:
		order.sort()
		var j := 0
		while left > 0:
			hh.add_claim(int(order[j][1]), r, 1)
			left -= 1
			j = (j + 1) % order.size()
	pub[r] -= n
	if pantry_in.size() != RES:
		pantry_in.resize(RES)
	pantry_in[r] += n
	return n

func _public_meal() -> int:
	for r in Defs.FOOD_EAT_ORDER:
		if pub[r] > 0:
			pub[r] -= 1
			return r
	return -1

func _ration(hid: int) -> void:
	count_stat("rations")
	if hid > 0 and hh.is_alive(hid):
		hh.rations[hid] += 1

## Goods left stock with no owner: the public loses first, then households by largest remainder of their share.
func lose(r: int, n: int) -> void:
	if n <= 0 or r < 0 or r >= RES:
		return
	var a: int = mini(n, pub[r])
	pub[r] -= a
	var rest: int = n - a
	if rest <= 0:
		return
	var ids: PackedInt32Array = hh.ids()
	var total := 0
	for h in ids:
		total += hh.claim(h, r)
	if total <= rest:
		for h in ids:
			hh.add_claim(h, r, -hh.claim(h, r))
		return
	var cut := PackedInt64Array()
	var frac := PackedInt64Array()
	cut.resize(ids.size())
	frac.resize(ids.size())
	var given := 0
	for i in ids.size():
		var c: int = hh.claim(ids[i], r)
		cut[i] = c * rest / total
		frac[i] = c * rest % total
		given += cut[i]
	while given < rest:
		var best := -1
		for i in ids.size():
			if cut[i] < hh.claim(ids[i], r) and (best < 0 or frac[i] > frac[best]):
				best = i
		if best < 0:
			break
		cut[best] += 1
		frac[best] = -1
		given += 1
	for i in ids.size():
		hh.add_claim(ids[i], r, -cut[i])

# --- Events -----------------------------------------------------------------------------------------------------

func on_agent_added(aid: int, parent_aid: int, arrival: bool = false) -> void:
	var hid := household_of(parent_aid) if parent_aid > 0 else 0
	if hid > 0 and hh.is_alive(hid):
		_join(aid, hid)
		if hh.home[hid] > 0:
			host.cit_set_home(aid, hh.home[hid])
		if arrival:              # phase 1: a migrant group is one family; the others join the first one's household
			count_stat("arrivals")
			if jobs_on:
				jobs.seed_arrival(self, aid, int(host.cit_day()))
		else:
			_set_parents(aid, hid)
			log_line("A baby was born to Family %d" % hh.crest[hid])
			count_stat("births")
	else:
		hid = hh.create(_tick)
		_grow_owned()
		_join(aid, hid)
		log_line("A settler arrived and founded Family %d" % hh.crest[hid])
		count_stat("arrivals")
		if jobs_on:
			jobs.seed_arrival(self, aid, int(host.cit_day()))
	_queue(hid)

func on_agent_removed(aid: int) -> void:
	count_stat("deaths")
	if jobs_on:
		jobs.on_agent_removed(aid)
		schools.on_agent_removed(aid)
	var hid := household_of(aid)
	var ci := _crew.find(aid)
	if ci >= 0:
		_crew.remove_at(ci)
		_crew_day.remove_at(ci)
	if hid <= 0:
		return
	_hh_of[aid] = 0
	hh.remove_member(hid, aid)
	if hh.size_of(hid) == 0:
		_dissolve(hid, -1)
	else:
		_queue(hid)

func on_building_done(bid: int) -> void:
	_index(bid)
	var b: Dictionary = host.cit_building(bid)
	if b.is_empty():
		return
	var kind: String = str(b.get("kind", ""))
	if kind == "campfire" and not _campfires.has(bid):
		_campfires.append(bid)
	if jobs_on:
		schools.on_building_done(self, bid, kind)
	var own: int = int(b.get("own", 0))
	if own <= 0 or not hh.is_alive(own):
		return
	if hh.plan_site[own] == bid:
		hh.plan_kind[own] = ""
		hh.plan_state[own] = DC.Plan.NONE
		hh.plan_site[own] = 0
		count_stat("projects_done")
	if DC.is_home(kind) and jobs_on and hh.housing != null and hh.housing.on_home_done(self, own, bid):
		pass   # lane v021-hooks (H1 hook 2): a housebuilder's house goes on the market; the family keeps its old home
	elif DC.is_home(kind):
		var old: int = hh.home[own]
		hh.home[own] = bid
		for aid in hh.members[own]:
			host.cit_set_home(aid, bid)
		if old > 0 and old != bid:
			_set_owner(old, 0)
			log_line("Family %d's old home becomes a public home" % hh.crest[own])
	note(own, "finished its %s" % kind)
	log_line("Family %d finished their %s" % [hh.crest[own], kind])
	_queue(own)

## v0.2.4 LV-B (sim/levels.gd finish_upgrade): a building changed kind in place (house -> stone house, storage ->
## warehouse). Same owner, same id; only the kind index moves, so it matches a fresh load's _rebuild_index. No
## on_building_done: the family's home, plan and market listing stay as they were.
func on_building_rekind(bid: int) -> void:
	_unindex(bid)
	_index(bid)

## Lane level-nums: building `bid` is at a new level now (same kind or not, after on_building_rekind).
func on_building_level(bid: int) -> void:
	if hh.stores != null:
		hh.stores.on_level(self, bid)
	if hh.housing != null:
		hh.housing.on_level(self, bid)   # and a spare house's beds and price

func on_building_removed(bid: int) -> void:
	var own: int = _bown[bid] - 1 if bid > 0 and bid < _bown.size() and _bown[bid] > 0 else 0
	var kind: String = _bkind[bid] if bid > 0 and bid < _bkind.size() else ""
	if jobs_on:
		jobs.on_building_removed(self, bid)
		schools.on_building_removed(self, bid)
	_unindex(bid)
	if own <= 0 or not hh.is_alive(own):
		return
	if hh.home[own] == bid:
		hh.home[own] = 0
		for aid in hh.members[own]:
			host.cit_set_home(aid, 0)
		log_line("Family %d lost their %s" % [hh.crest[own], kind])
	if hh.plan_site[own] == bid:
		_end_plan(own, "the site was removed")
	_queue(own)

func walked(x: int, y: int) -> void:
	land.walked(x, y)

# --- Commands and reads -----------------------------------------------------------------------------------------

func apply_command(cmd: Dictionary) -> String:
	var t: String = str(cmd.get("type", ""))
	if t == "cit_staff":           # lane cit-crew2: Owen's + / - on a public building (the host staffs it)
		return host.cit_set_staff(int(cmd.get("id", 0)), int(cmd.get("n", 0)))
	if t == "cit_post":            # lane crew-work: Owen puts a crew member at a public building (0 = back to auto)
		if bool(cmd.get("any", false)):
			return _post_any(int(cmd.get("aid", 0)), int(cmd.get("bid", 0)))   # lane owen-recs: Add crew
		return host.cit_set_post(int(cmd.get("aid", 0)), int(cmd.get("bid", 0)))
	if t == "cit_store":           # lane v022-storage (default 5): Owen lists a public store's spare room for rent
		if not jobs_on:
			return "Storage is rented out once families work jobs."
		return hh.st().list_public(self, int(cmd.get("id", 0)), bool(cmd.get("on", false)))
	if chartered:
		var no := _charter_refusal(t, str(cmd.get("name", cmd.get("op", ""))))
		if no != "":
			return no
	var why: String = gov.apply(cmd, self)
	if why == "" and t == "cit_law":       # lane gov-laws: the colony reads work_day / night_work off plain fields
		host.cit_laws_changed()
	if t == "cit_crew" and chartered:
		host.recount_places()
	if why == "" and t == "cit_crew" and crew_open():
		if crew_money():
			# Lane fs-fix-econ #2: after the charter Add crew (one more place) hired at the next sunrise, so the panel
			# showed one more place and the building's crew stayed 0 for up to a day: the state hires now.
			if _crew_hire(crew_places() - _crew.size()) > 0:
				host.crew_posts_sync()
		elif chartered:
			_crew_hire(crew_places() - _crew.size())   # lane econ-food: wage jobs off, no family reviews any more: hire now
		else:
			_crew_call(0)
	if why == "" and t == "cit_bounty":    # lane gov-laws: every family weighs a new bounty now; a cancelled one
		if str(cmd.get("op", "")) == "post":   # sends its takers back to choose again
			_crew_call(0)
		else:
			bounty_closed(int(cmd.get("id", 0)))
	return why

## Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): the building panel's Add crew (cit_post
## with "any"). A crew member goes whether or not they hold the job's skill or credential. Before the charter an
## idle grown-up (host cit_idle_adults: in a family, no job at a building, not hurt) joins the works crew on the
## spot and goes there; the crew's places grow by one when it is full (at most CREW_SLOTS_MAX). After the charter
## the state hires at sunrise, so the panel sends cit_crew (one more place) instead and this refuses a non-member.
## "" = done, else why not. Same order and state on every peer (lockstep).
const POST_ANY_CHARTER := "After the charter the state hires the works crew at sunrise; Add crew takes one more place."
const POST_ANY_BUSY := "They are not free to join the works crew: they work, are hurt, or are a child."
const POST_ANY_MAX := "The works crew is at its most (%d places)."
func _post_any(aid: int, bid: int) -> String:
	if bid == 0 or _crew.has(aid):
		return host.cit_set_post(aid, bid, true)
	if crew_money():
		return POST_ANY_CHARTER
	if not host.cit_idle_adults().has(aid):
		return POST_ANY_BUSY
	var why: String = host.cit_set_post(aid, bid, true, true)
	if why != "":
		return why
	if _crew.size() >= crew_places():
		if _crew.size() >= DC.CREW_SLOTS_MAX:
			return POST_ANY_MAX % DC.CREW_SLOTS_MAX
		gov.crew_slots = maxi(int(gov.crew_slots), _crew.size() + 1)   # one more place, so _crew_trim keeps them
	set_job(aid, DC.Job.CREW, 0)
	return host.cit_set_post(aid, bid, true)

## Lane charter-handover: the citizens levers the money economy replaced, refused with where to go instead.
func _charter_refusal(t: String, law: String) -> String:
	if t == "cit_law" and law == "rations":
		return "The town has a charter: the economy feeds people now. Set the unemployment benefit in Economy, Taxes & levers, instead of rations."
	if t == "cit_law" and law == "levy":
		return "The town has a charter: the economy collects taxes now. Set the tax rates in Economy, Taxes & levers, instead of the levy."
	if t == "cit_law" and law == "shelter_grant":
		return "The town has a charter: the economy builds homes now. Subsidise housing in Economy, Taxes & levers, instead of the shelter grant."
	if t == "cit_bounty" and str(law) != "cancel":
		return "The town has a charter: the economy buys goods now. Subsidise the good in Economy, Taxes & levers, instead of a bounty."
	if t == "cit_petition":
		return "The town has a charter: families bring their needs to the economy now, not by petition."
	return ""

# --- Bounties (lane gov-laws) ------------------------------------------------------------------------------------

## The open bounties for the Government screen: [{id, res, units, done, reward, paid, takers}] ascending id.
func bounty_rows() -> Array:
	return gov.bounty_rows(self)

## How many colonists work bounty `id` now (a read: one pass over the agents, nothing cached or hashed).
func bounty_takers(id: int) -> int:
	var n := 0
	for aid in host.cit_agent_ids():
		var a: Dictionary = host.cit_agent(aid)
		if int(a.get("job", 0)) == DC.Job.BOUNTY and int(a.get("jt", 0)) == id:
			n += 1
	return n

## Bounty `id` closed (filled or cancelled): its takers stop and their families choose again (event reviews).
func bounty_closed(id: int) -> void:
	for h in hh.ids():
		var left := false
		for aid in hh.members[h]:
			var a: Dictionary = host.cit_agent(aid)
			if int(a.get("job", 0)) == DC.Job.BOUNTY and int(a.get("jt", 0)) == id:
				set_job(aid, DC.Job.NONE, 0)
				left = true
		if left:
			_queue(h)

## Lane cit-crew2 (hiring 5 took 10 game minutes: each family weighs the crew only at its clock review, every
## REVIEW_TICKS = 2 minutes, so places posted or left open waited up to a whole round per volunteer): open crew places
## ask every household (but `skip`) for an event review now, ascending; the event queue takes one a tick.
func _crew_call(skip: int) -> void:
	for h in hh.ids():
		if h != skip:
			_queue(h)

func law(name: String) -> Variant:
	return gov.law(name)

func household_ids() -> PackedInt32Array:
	return hh.ids()

func card(hid: int) -> Dictionary:
	if not hh.is_alive(hid):
		return {}
	var a := 0
	var c := 0
	var e := 0
	var jobs := [0, 0, 0, 0, 0]
	for aid in hh.members[hid]:
		var ag: Dictionary = host.cit_agent(aid)
		var ls: int = int(ag.get("ls", 0))
		if ls == 1:
			c += 1
		elif ls == 2:
			e += 1
		else:
			a += 1
		jobs[clampi(int(ag.get("job", 0)), 0, 4)] += 1
	var s: Array = []
	for k in DC.TIERS:
		s.append(hh.get_sat(hid, k))
	var cl := {}
	for r in RES:
		if hh.claim(hid, r) != 0:
			cl[Defs.RES_IDS[r]] = hh.claim(hid, r)
	return {"hid": hid, "crest": hh.crest[hid], "adults": a, "children": c, "elders": e, "home": hh.home[hid],
		"sat": s, "claims": cl, "debt": hh.debt[hid], "job_counts": jobs, "plan": {"kind": hh.plan_kind[hid],
		"state": DC.PLAN_NAMES[hh.plan_state[hid]], "site": hh.plan_site[hid], "reason": hh.plan_reason[hid]},
		"approval": hh.approval[hid], "petition": hh.petition[hid], "reasons": Array(hh.reasons[hid])}

func reasons(hid: int) -> Array:
	return Array(hh.reasons[hid]) if hh.is_alive(hid) else []

func town_log(n: int) -> Array:
	var out: Array = []
	for i in range(maxi(0, _log.size() - n), _log.size()):
		out.append(_log[i])
	return out

func shortage() -> Array:
	return _short.duplicate(true)

func approval() -> int:
	var sum := 0
	var people := 0
	for h in hh.ids():
		var n: int = hh.size_of(h)
		sum += hh.approval[h] * n
		people += n
	return sum / people if people > 0 else DC.APPROVAL_START

func public_stock(r: int) -> int:
	return pub[r] if r >= 0 and r < RES else 0

func check_ledger() -> String:
	for r in RES:
		if pub[r] < 0:
			return "public %s is %d" % [Defs.RES_IDS[r], pub[r]]
		var sum: int = pub[r]
		for h in hh.ids():
			var c: int = hh.claim(h, r)
			if c < 0:
				return "Family %d holds %d %s" % [hh.crest[h], c, Defs.RES_IDS[r]]
			sum += c
		if _mk_state != 0:
			for i in _mk_ids.size():
				sum += _mk_escrow[i * RES + r]
		var st: int = int(host.cit_stock(r))
		if st != sum:
			return "%s: stock %d but public + claims = %d" % [Defs.RES_IDS[r], st, sum]
	return ""

func stats() -> Dictionary:
	var s: Dictionary = _stats.duplicate()
	s["households"] = hh.count()
	s["approval"] = approval()
	s["public_food"] = pub[Defs.Res.FOOD]
	s["crew"] = _crew.size()
	return s

func count_stat(name: String) -> void:
	_stats[name] = int(_stats.get(name, 0)) + 1

func note(hid: int, text: String) -> void:
	hh.note(hid, "%s %s" % [_stamp(), text])

## Note unless the newest line already says this (a waiting household does not fill its log with one sentence).
func note_once(hid: int, text: String) -> void:
	var q: PackedStringArray = hh.reasons[hid]
	if q.size() > 0 and q[q.size() - 1].ends_with(text):
		return
	note(hid, text)

func log_line(text: String) -> void:
	_log.append("%s %s" % [_stamp(), text])
	while _log.size() > DC.LOG_KEPT:
		_log.remove_at(0)

func _stamp() -> String:
	return "Day %d %s" % [int(host.cit_day()), DC.clock_text(int(host.cit_day_time()))]

# --- Save / hash ------------------------------------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"v": 1, "hh": hh.to_save(), "pub": Array(pub), "gov": gov.to_save(), "planner": planner.to_save(),
		"land": land.to_save(), "barter": barter.to_save(), "short_days": Array(short_days), "short": _short.duplicate(true),
		"log": Array(_log), "stats": _stats.duplicate(), "tick": _tick, "acc": _acc, "cursor": _cursor,
		"evq": Array(_evq), "crew": Array(_crew), "crew_day": Array(_crew_day), "siting": Array(_siting), "mk_state": _mk_state, "mk_day": _mk_day,
		"mk_i": _mk_i, "mk_ids": Array(_mk_ids), "mk_offer": Array(_mk_offer), "mk_want": Array(_mk_want),
		"mk_value": Array(_mk_value), "mk_escrow": Array(_mk_escrow)}.merged({"mk_to": Array(_mk_to)} if not _mk_to.is_empty() else {}).merged({"mk_debt": _mk_debt.duplicate(true)} if not _mk_debt.is_empty() else {}).merged(_sale_save()).merged(_dry_save()).merged({"chartered": 1} if chartered else {}).merged(_jobs_save())

## v0.2.1 jobs: the "jobs" key only while jobs are on (a save without jobs is byte-identical to before).
func _jobs_save() -> Dictionary:
	if not jobs_on:
		return {}
	return {"jobs": {"on": 1, "sk": sk.to_save(), "jb": jobs.to_save(), "sc": schools.to_save(), "rv": [_rv_hid, _rv_ph]}}

func _dry_save() -> Dictionary:
	if _dry.is_empty():
		return {}
	var flat: Array = []
	for k in _dry:
		flat.append(int(k))
		flat.append(int(_dry[k]))
	return {"dry": flat}

func from_save(d: Dictionary) -> void:
	hh.from_save(d.get("hh", {}))
	gov.from_save(d.get("gov", {}))
	planner.from_save(d.get("planner", {}))
	land.from_save(d.get("land", {}))
	barter.from_save(d.get("barter", {}))
	pub = _i64(d.get("pub", []), RES)
	short_days = PackedInt32Array(_ints(d.get("short_days", []), RES))
	for r in RES:
		short_bp[r] = mini(DC.SHORT_CAP_BP - BP, short_days[r] * DC.SHORT_BP_PER_DAY)
	_short = []
	for row in d.get("short", []):
		var rr: Array = []
		for x in row:
			rr.append(int(x))
		_short.append(rr)
	_log = PackedStringArray()
	for s in d.get("log", []):
		_log.append(str(s))
	_stats = {}
	var st: Dictionary = d.get("stats", {})
	for k in st:
		_stats[str(k)] = int(st[k])
	_tick = int(d.get("tick", 0))
	_acc = int(d.get("acc", 0))
	_cursor = int(d.get("cursor", 0))
	var ev: Array = d.get("evq", [])
	_evq = PackedInt32Array(_ints(ev, ev.size()))
	var cr: Array = d.get("crew", [])
	_crew = PackedInt32Array(_ints(cr, cr.size()))
	var cd: Array = d.get("crew_day", [])
	_crew_day = PackedInt32Array(_ints(cd, cd.size())) if cd.size() == _crew.size() else PackedInt32Array()
	if _crew_day.size() != _crew.size():
		_crew_day.resize(_crew.size())   # an older save: every member free (0)
		_crew_day.fill(0)
	var si: Array = d.get("siting", [])
	_siting = PackedInt32Array(_ints(si, si.size()))
	_mk_state = int(d.get("mk_state", 0))
	_mk_day = int(d.get("mk_day", 0))
	_mk_i = int(d.get("mk_i", 0))
	var mi: Array = d.get("mk_ids", [])
	_mk_ids = PackedInt32Array(_ints(mi, mi.size()))
	hh.market_ids = _mk_ids.duplicate() if _mk_state != 0 else PackedInt32Array()
	var mt: Array = d.get("mk_to", [])
	_mk_to = PackedInt32Array(_ints(mt, mt.size()))
	_mk_debt = []
	for row in d.get("mk_debt", []):
		_mk_debt.append(_ints(row, row.size()))
	var rows: int = _mk_ids.size()
	var n: int = rows * RES
	_mk_offer = _i64(DC.restride(d.get("mk_offer", []), rows), n)     # v0.2.4 LV-B: v0.2.3 saves are rows * 22
	_mk_want = _i64(DC.restride(d.get("mk_want", []), rows), n)
	_mk_value = _i64(DC.restride(d.get("mk_value", []), rows), n)
	_mk_escrow = _i64(DC.restride(d.get("mk_escrow", []), rows), n)
	_mk_sale = []
	var sl: Array = d.get("mk_sale", [])
	if sl.size() == 6:
		_mk_sale = [_i64(DC.restride(sl[0], rows), n), _i64(sl[1], 0 if sl[1].is_empty() else RES), _i64(sl[2], RES), _i64(sl[3], RES),
			PackedInt32Array(_ints(sl[4], sl[4].size())), int(sl[5])]
	_dry = {}
	var dr: Array = d.get("dry", [])
	for i in range(0, dr.size() - 1, 2):
		_dry[int(dr[i])] = int(dr[i + 1])
	chartered = int(d.get("chartered", 0)) == 1
	var jd: Dictionary = d.get("jobs", {})
	jobs_on = int(jd.get("on", 0)) == 1
	var rv: Array = jd.get("rv", [-1, 0])      # lane v021-citperf: a phased review in progress
	_rv_hid = int(rv[0]) if rv.size() == 2 else -1
	_rv_ph = int(rv[1]) if rv.size() == 2 else 0
	sk = null
	jobs = null
	schools = null
	if jobs_on:
		sk = Skills.new()
		sk.from_save(jd.get("sk", {}))
		jobs = Jobs.new()
		jobs.sk = sk
		jobs.from_save(jd.get("jb", {}))
		schools = Schools.new()
		schools.from_save(jd.get("sc", {}))
		_tech_jobs_on()

static func _ints(src: Array, n: int) -> Array:
	var out: Array = []
	out.resize(n)
	for i in n:
		out[i] = int(src[i]) if i < src.size() else 0
	return out

## Lane store-fix: the store's sale while it runs over several ticks ({} = it does not).
func _sale_save() -> Dictionary:
	if _mk_sale.is_empty():
		return {}
	return {"mk_sale": [Array(_mk_sale[0]), Array(_mk_sale[1]), Array(_mk_sale[2]), Array(_mk_sale[3]), Array(_mk_sale[4]),
		int(_mk_sale[5])]}

static func _i64(src: Array, n: int) -> PackedInt64Array:
	return PackedInt64Array(_ints(src, n))

## small-8: what the save keeps and canonical() does not show, for the live checkpoints alone (net/lockstep.gd _seat_more).
func rest_words() -> Array:
	var ks: Array = _stats.keys()
	ks.sort()
	return [_mk_ids, _mk_to, _mk_offer, _mk_want, _mk_value, _short, _log, ks.map(func(k): return [k, _stats[k]]), _tick,
		hh.rest_words(),
		barter.rest_words(),
		planner.rest_words(),
		land.rest_words()]

## Everything a decision depends on, for the replay hash (CITIZENS_CONTRACT 6).
func canonical() -> Array:
	var out := [Array(pub), Array(short_days), _acc, _cursor, Array(_evq), Array(_crew), Array(_siting), gov.canonical(),
		hh.canonical(), planner.canonical(), land.canonical(), barter.canonical(), _mk_state, _mk_day, _mk_i,
		Array(_mk_escrow)]
	if gov.laws_extra() or hh.pet_answered():   # lane gov-laws: bounties / answered petitions, only when there are any
		out.append(["gl", gov.bounty_canonical(), hh.pet_canonical()])
	if not _dry.is_empty():                    # lane cit-idle: only when set (hashes without it unchanged)
		var dv: Array = ["dry"]
		for k in _dry:
			dv.append([int(k), int(_dry[k])])
		out.append(dv)
	if gov.crew_set:
		out.append(["crew_set"])
	if not _crew_day.is_empty():               # lane cit-idle r2: only when there is a crew
		out.append(["crew_day", Array(_crew_day)])
	if chartered:
		out.append(["chartered"])
	if hh.has_debt():                          # lane store-sells: only when a family owes the store
		out.append(["debt", hh.debt_canonical()])
	if _mk_state != 0 and _mk_ids != hh.ids():  # lane store-fix: whose goods lie in the market, once it is not simply every family
		out.append(["mk", Array(_mk_ids), Array(_mk_to)])
	if not _mk_debt.is_empty():                # lane estate-fix: what ended families' goods in the market still have to pay
		out.append(["mkd", _mk_debt.duplicate(true)])
	if not _mk_sale.is_empty():                # lane store-fix: only while the store's sale takes more than one tick
		out.append(["sale", _sale_save()["mk_sale"]])
	if _mk_state == 1:                         # lane estate-fix: while offers are being made, what is made so far (the offer is the escrow)
		out.append(["mkp", Array(_mk_want.slice(0, _mk_i * RES)), Array(_mk_value.slice(0, _mk_i * RES))])
	if jobs_on:                                # v0.2.1 jobs: only when on (hashes with jobs off unchanged)
		# lane v021-citperf: the phased review's place gets its own row, just before the jobs row,
		# so the jobs row keeps its shape (4 entries) and stays last (tests pin both).
		out.append(["rv", _rv_hid, _rv_ph])
		out.append(["jobs", sk.canonical(), jobs.canonical(), schools.canonical()])
	return out
