extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file. Firm lifecycle (model 3.3, 4.2, 4.3, 7): SoA arrays indexed by fid with free-list reuse,
## never a Dictionary keyed by id. Cash and debt are NOT stored here: they are ledger.bal / ledger.loan of
## DE.ACC_FIRM + fid.
##
## Life: create() -> FS_BUILDING, INERT (no jobs, no production, no money moves) until its first construction is done
## (on_project_done) or activate(). ACTIVE firms produce every BATCH_H hours (bucket fid % BATCH_H) and take every daily
## decision in their own daily slice (fid % 24): sales, payroll (borrowing working capital when short), interest,
## profit, the quarter review (profit tax, dividends, mothball / shrink), distress, the production plan (jobs, wages,
## input bids) and repayments. DISTRESS (cash < 0 or wages short) for GRACE_DAYS, or equity far below zero, ends in
## bankruptcy: the bank absorbs an overdraft, the loan is repaid from what is left and the rest written off, the
## owners get any remainder, workers are released and a built firm leaves a vacant asset entry can buy back.
## Profit = change in cash - financing (loans, equity in, capex, repayments made between slices) - depreciation.

const Market = preload("res://sim/econ/market.gd")
const Levels = preload("res://sim/levels.gd")

# --- tunables (move to defs_econ)
const BATCH_H := 4                   # production runs every 4 hours per firm
const RESERVE_DAYS := 5              # working capital the firm keeps / borrows up to (days of costs)
const COVER_TARGET_D := 3            # goods firms aim for 3 days of sales on offer
const MAX_COVER_D := 8               # above 8 days of sales in stock: stop (GLUT)
const SERVICE_SLACK_BP := 1000
const SHORT_HIRE_BP := 300           # sold out and the market is this short: grow faster
const NEW_FIRM_DAYS := 3
const GRACE_HOLD_D := 3              # v0.2.4 merge-cd: grace held this much longer while a charter firm's expansion runs
const TAPER_PER_DAY := 1             # merge-cd: after its grace a charter firm above its posts lets at least this many go a day (taper)
const NEW_FIRM_RUN_BP := 6000        # a new firm with no sales yet runs at >= 60 % of capacity
const SHUTDOWN_TOL_BP := 1000        # price below unit cost by more than 10 % ...
const SHUTDOWN_RUN_BP := 5000        # ... halves the output plan
const HIRE_STEP_BP := 2500
const FIRE_STEP_BP := 1000
const WAGE_UP := 80
const WAGE_DOWN := 20
const WAGE_MULT_MIN := 9000
const WAGE_MULT_MAX := 20000
const FILL_LOW_BP := 9000
const FILL_HIGH_BP := 9900
const U_SLACK_BP := 900
const INPUT_DAYS := 2
const DEPREC_Q_BP := 250             # capital depreciates 2.5 % per quarter (10 %/yr: plant, tools, the building)
const DEPREC_SLOW_Q_BP := 75         # rental housing is the building alone: 0.75 % per quarter (3 %/yr)
const SLOW_DEPREC_KINDS := ["housing"]
const EMA_BP := 3333
const PAYOUT_BP := 5000
const EXCESS_DAYS := 20
const AMORT_DAYS := 60
const GRACE_DAYS := 6
const EQUITY_FLOOR_DAYS := 10
const MOTHBALL_LOSS_Q := 3
const MOTHBALL_UTIL_BP := 2500
const SHRINK_UTIL_BP := 4000
const SHRINK_Q := 2
const REOPEN_MARGIN_BP := 1000
const CREW_WAGE_BP := 10000
const CREW_UNPAID_D := 2
const CREW_BACK_D := 2                 # a crew that left unpaid is asked back when the cash covers this many days of it
const VACANT_MAX := 8
const EMPTY_D := 6                   # v0.2.4 LV-C: a let with no tenants this many days running is given up (VACANT)
const DECAY_D := 60                  # an empty building nobody re-lets in this many days is pulled down (DECAYED)
const LOSS_MAX_BP := 9000
const TECH_MAX_BP := 15000
const CONTROL_BP := 5000             # directives apply only while the government holds this stake

var n := 0                           # high-water mark: fids 0..n-1 have been used
var free := PackedInt32Array()       # reusable fids (LIFO)
var status := PackedInt64Array()     # DE.FS_*
var kind := PackedInt64Array()       # DE.SECTORS index
var level := PackedInt64Array()      # 1..5
var cell := PackedInt64Array()       # map cell (tile key) of the main site, -1 = abstract
var owner_pool := PackedInt64Array() # account that founded it (owners' equity came from there)
var trait_eff := PackedInt64Array()  # bp 8500..11500, fixed at founding by hash
var trait_risk := PackedInt64Array() # bp, expansion aggressiveness
var wage_mult := PackedInt64Array()  # bp relative to the class market wage
var workers_c := PackedInt64Array()  # flat fid * 4 + class
var want_c := PackedInt64Array()     # flat fid * 4 + class
var wage_c := PackedInt64Array()     # flat fid * 4 + class: wage offered (mills/day)
var inv_out := PackedInt64Array()    # units held back (contract deliveries); the rest is on the market
var inv_in := PackedInt64Array()     # flat fid * DE.MAX_INPUTS + k, units
var prod_acc := PackedInt64Array()   # milli-units carry
var rev_d := PackedInt64Array()      # sales revenue of the last closed firm day, mills
var cost_d := PackedInt64Array()     # costs of the last closed firm day (payroll + interest + inputs planned), mills
var age_d := PackedInt64Array()      # days since it opened its doors
var distress_d := PackedInt64Array() # days in distress
var serial := PackedInt64Array()     # founding serial (never reused)
var gov_bp := PackedInt64Array()     # government stake bp
var dir_kind := PackedInt64Array()
var dir_arg := PackedInt64Array()
var loss_bp := PackedInt64Array()    # capacity lost to a shock, bp
var loss_d := PackedInt64Array()     # days left (-1 = permanent)
var loss_cause := PackedInt64Array()
var tech_bp := PackedInt64Array()    # productivity multiplier, bp
var rate_mu := PackedInt64Array()    # planned output, milli-units per hour
var last_off := PackedInt64Array()   # units on offer at the last sales sync
var cons_since := PackedInt64Array() # units consigned since the last sync
var sold_acc := PackedInt64Array()   # units sold since the last firm day
var rev_acc := PackedInt64Array()    # revenue since the last firm day
var prod_d := PackedInt64Array()     # units made since the last firm day
var sales_ema := PackedInt64Array()  # units per day
var vc_unit := PackedInt64Array()    # variable cost per unit (EMA), mills
var vc_lab := PackedInt64Array()
var vc_mat := PackedInt64Array()
var util_ema := PackedInt64Array()   # output / capacity, bp
var profit_ema := PackedInt64Array() # mills per day
var prof_qa := PackedInt64Array()    # profit this quarter so far
var rev_qa := PackedInt64Array()
var cap_book := PackedInt64Array()    # book capital (capex sunk, depreciated)
var cash_mark := PackedInt64Array()  # cash at the end of the last firm day
var fin_since := PackedInt64Array()  # financing flows since then (loans, equity in, capex as negative)
var proj := PackedInt64Array()       # pid of its project, -1 none
var proj_lvl := PackedInt64Array()
var proj_cause := PackedInt64Array()
var proj_val := PackedInt64Array()
var in_pend := PackedInt64Array()    # hour + 1 of the last input bid (0 = none)
var keep_q := PackedInt64Array()     # units kept back for contract deliveries
var low_util_q := PackedInt64Array()
var loss_q := PackedInt64Array()
var q_seen := PackedInt64Array()     # q_closed at its last quarter review
var refused_d := PackedInt64Array()  # days in a row it could not pay in full / got no credit
var ref_sales := PackedInt64Array()  # references from its last profitable quarter (why_firm)
var ref_price := PackedInt64Array()
var ref_lab := PackedInt64Array()
var ref_mat := PackedInt64Array()
var ref_int := PackedInt64Array()
var ref_msales := PackedInt64Array()
var int_d := PackedInt64Array()      # interest charged at the last firm day
var tax_last := PackedInt64Array()   # profit tax of the last review
var pay_d := PackedInt64Array()      # payroll due at the last firm day
var crew_n := PackedInt64Array()     # in-house construction crew size
var liq_h := PackedInt64Array()      # hour it went into liquidation
var prof_q := PackedInt64Array()     # flat fid * 4 ring of closed-quarter profits (q_head)
var rev_qr := PackedInt64Array()

var next_serial := 0
var q_head := 0
var q_closed := 0
var wage_acc := PackedInt64Array()   # wages paid by all firms per class since the last pay day
var wage_day := PackedInt64Array()   # ... of the last pay day (income tax base)
var div_acc := 0
var div_day := 0
var vacant: Array = []               # [[si, cell, level, day empty], ...] built assets of bankrupt firms, oldest first
var vacated := 0                     # LV-C run stats (not saved; reset on load): built assets left empty since start
var razed := 0                       # ... and empty assets pulled down (decayed, or pushed off the vacant list)
var occ := {}                        # v0.2.4 LV-C: housing fid -> [tenants, days empty] (levels_day; saved when set)
var _si_house := -1
# v0.2.4 merge-cd (lead decision b, charter firm level): the citizens charter's family firms. Not saved: econ derives
# both from its saved cit_hand (grace_sync, at the handover and on load), so they cost no save key and no hash.
var grace_h := -1                    # econ hour the charter grace ends (-1: none); see in_grace
var grace := {}                      # charter fid -> [serial, building cell] (cell -1: off the map)
var _day_plan := false               # transient: _plan runs from the firm's own daily review (the taper's one cut a day)
# The player's orders for a fully state-owned firm (econ_set_state_firm): fid -> [jobs, pay]; jobs -1 = Auto else the
# posts it keeps, pay 0 = Auto else bp of the class market wage. Sparse and saved only when set, so a game that never
# uses them hashes and saves exactly as before (and an old save loads as Auto).
var ovr := {}
## Lane old-lvl: fid -> [serial, posts], companies of a world from before building levels that had more posts than their
## level has now. They keep those posts while people sit on them (sim/econ/old_firms.gd fills it, once, at that load;
## _keep_day lowers it). Saved when set: absent in every other world.
var kept := {}

const _FIELDS := ["status", "kind", "level", "cell", "owner_pool", "trait_eff", "trait_risk", "wage_mult", "inv_out",
	"prod_acc", "rev_d", "cost_d", "age_d", "distress_d", "serial", "gov_bp", "dir_kind", "dir_arg", "loss_bp", "loss_d",
	"loss_cause", "tech_bp", "rate_mu", "last_off", "cons_since", "sold_acc", "rev_acc", "prod_d", "sales_ema", "vc_unit",
	"vc_lab", "vc_mat", "util_ema", "profit_ema", "prof_qa", "rev_qa", "cap_book", "cash_mark", "fin_since", "proj",
	"proj_lvl", "proj_cause", "proj_val", "in_pend", "keep_q", "low_util_q", "loss_q", "q_seen", "refused_d", "ref_sales",
	"ref_price", "ref_lab", "ref_mat", "ref_int", "ref_msales", "int_d", "tax_last", "pay_d", "crew_n", "liq_h"]
const _STRIDED := [["workers_c", 4], ["want_c", 4], ["wage_c", 4], ["inv_in", 3], ["prof_q", 4], ["rev_qr", 4]]

# Derived (never saved): per-sector static tables, producer buckets, name cache.
var s_dep := PackedInt64Array()      # depreciation bp per quarter (dep_q_bp)
var s_upd := PackedInt64Array()      # units per worker-day
var s_jobs := PackedInt64Array()
var s_mult := PackedInt64Array()     # LV-C: flat si * (LEVEL_TOP + 1) + lvl -> DE.level_mult_bp (bp of level 1)
var s_lvmax := PackedInt64Array()    # LV-C: DE.level_max(si)
var s_g := PackedInt64Array()        # output good
var s_nin := PackedInt64Array()
var s_in_g := PackedInt64Array()     # flat si * MAX_INPUTS + k
var s_in_mu := PackedInt64Array()
var s_cls := PackedInt64Array()      # flat si * 3 + c, bp
var s_service := PackedInt64Array()
var _buckets: Array = []             # BATCH_H x PackedInt32Array of producing fids (ACTIVE, DISTRESS)
var _by_sec: Array = []              # per sector: PackedInt32Array of producing fids
var _alive_sec := PackedInt64Array() # per sector: ACTIVE + DISTRESS + MOTHBALL
var _names: Array = []
var _dirty := true

const SURNAMES := ["Ashford", "Barrow", "Calder", "Dunmore", "Ellery", "Fenwick", "Garrow", "Hale", "Ingram", "Jessop",
	"Kettle", "Lowry", "Marsh", "Norrell", "Oakes", "Pryor", "Quill", "Rowan", "Stroud", "Thorne", "Upton", "Vance",
	"Wexley", "Yarrow", "Abbott", "Bramble", "Corwin", "Dale", "Everett", "Frost", "Greaves", "Holloway"]
const NOUNS := ["Timber", "Stoneworks", "Provisions", "Grain", "Wool", "Meats", "Sawmill", "Milling", "Bakery",
	"Weavers", "Masonry", "Mining", "Collieries", "Ironworks", "Machine", "Furnishers", "Atelier", "Housing",
	"Builders", "Stores", "Tavern"]
const SUFFIXES := [" & Sons", " Co.", " Works", " Ltd.", " Brothers", " Guild"]

func reset() -> void:
	n = 0
	occ = {}
	kept = {}
	grace_h = -1
	grace = {}
	free = PackedInt32Array()
	for f in _FIELDS:
		set(f, PackedInt64Array())
	for p in _STRIDED:
		set(p[0], PackedInt64Array())
	next_serial = 0
	q_head = 0
	q_closed = 0
	wage_acc = F.zeros(DE.WORK_CLS)
	wage_day = F.zeros(DE.WORK_CLS)
	div_acc = 0
	div_day = 0
	vacant = []
	ovr = {}
	_names = []
	_dirty = true
	if s_upd.is_empty():
		_build_tables()

## Depreciation of sector si's capital, bp per quarter (entry prices new firms with the same rate).
static func dep_q_bp(si: int) -> int:
	return DEPREC_SLOW_Q_BP if si >= 0 and si < DE.SECTORS.size() and String(DE.SECTORS[si].kind) in SLOW_DEPREC_KINDS else DEPREC_Q_BP

func _build_tables() -> void:
	var ns := DE.SECTORS.size()
	s_dep = F.zeros(ns)
	for si in ns:
		s_dep[si] = dep_q_bp(si)
	s_upd = F.zeros(ns)
	s_jobs = F.zeros(ns)
	s_mult = F.zeros(ns * (DE.LEVEL_TOP + 1))
	s_lvmax = F.zeros(ns)
	s_g = F.zeros(ns)
	s_nin = F.zeros(ns)
	s_in_g = F.filled(ns * DE.MAX_INPUTS, -1)
	s_in_mu = F.zeros(ns * DE.MAX_INPUTS)
	s_cls = F.zeros(ns * DE.WORK_CLS)
	s_service = F.zeros(ns)
	for si in ns:
		var s: Dictionary = DE.SECTORS[si]
		s_upd[si] = maxi(1, Market.upd(si))
		s_jobs[si] = int(s.jobs)
		s_lvmax[si] = DE.level_max(si)
		for l in DE.LEVEL_TOP + 1:
			s_mult[si * (DE.LEVEL_TOP + 1) + l] = DE.level_mult_bp(si, l)
		s_g[si] = DE.good(String(s.out))
		s_service[si] = 1 if DE.GOOD_SERVICE[s_g[si]] else 0
		var ins: Array = DE.sector_inputs(si)
		var k := 0
		for pair in ins:
			if int(pair[0]) >= 0 and k < DE.MAX_INPUTS:
				s_in_g[si * DE.MAX_INPUTS + k] = int(pair[0])
				s_in_mu[si * DE.MAX_INPUTS + k] = int(pair[1])
				k += 1
		s_nin[si] = k
		for c in DE.WORK_CLS:
			s_cls[si * DE.WORK_CLS + c] = int(s.cls_bp[c])

func _grow(need: int) -> void:
	var old := status.size()
	if need <= old:
		return
	var cap := maxi(need, maxi(DE.FIRMS_CAP_START, old * 2))
	# Each field is taken out of the member before it is written (set(f, empty)): the local is then the only
	# reference, so the write does not copy the whole array first (copy-on-write).
	for f in _FIELDS:
		var a: PackedInt64Array = get(f)
		set(f, PackedInt64Array())
		a.resize(cap)
		for i in range(old, cap):
			a[i] = 0
		set(f, a)
	for p in _STRIDED:
		var a2: PackedInt64Array = get(p[0])
		set(p[0], PackedInt64Array())
		var st: int = int(p[1])
		a2.resize(cap * st)
		for i in range(old * st, cap * st):
			a2[i] = 0
		set(p[0], a2)
	while _names.size() < cap:
		_names.append("")

## Zero every field of a (re)used fid (each array taken out of its member first, as in _grow: no whole-array copy).
func _clear(fid: int) -> void:
	ovr.erase(fid)
	for f in _FIELDS:
		var a: PackedInt64Array = get(f)
		set(f, PackedInt64Array())
		a[fid] = 0
		set(f, a)
	for p in _STRIDED:
		var a2: PackedInt64Array = get(p[0])
		set(p[0], PackedInt64Array())
		var st: int = int(p[1])
		for k in st:
			a2[fid * st + k] = 0
		set(p[0], a2)

## Found a firm of building kind `kind` at map cell `cell`, funded by account owner_pool. Returns fid or -1.
## The firm starts in FS_BUILDING and is INERT until on_project_done() or activate() (IFACE B).
func create(p_kind: String, p_cell: int, p_owner_pool: int) -> int:
	var si := DE.sector(p_kind)
	if si < 0:
		return -1
	var e = econ()
	var fid: int
	var reused := false
	if free.size() > 0:
		fid = free[free.size() - 1]
		free.resize(free.size() - 1)
		reused = true
	else:
		fid = n
		n += 1
		_grow(n)
	if e.ledger.open_firm(fid) < 0:
		if reused:
			free.append(fid)
		return -1
	_clear(fid)
	var sr := next_serial
	next_serial += 1
	var seed: int = e.world_seed
	serial[fid] = sr
	status[fid] = DE.FS_BUILDING
	kind[fid] = si
	level[fid] = 1
	cell[fid] = p_cell
	owner_pool[fid] = p_owner_pool
	trait_eff[fid] = F.hash_range(seed, sr, DE.NS_FIRM_TRAIT, DE.TRAIT_EFF_MIN, DE.TRAIT_EFF_MAX)
	trait_risk[fid] = F.hash_range(seed, sr, DE.NS_FIRM_RISK, 0, DE.BP)
	wage_mult[fid] = DE.BP
	tech_bp[fid] = DE.BP
	proj[fid] = -1
	q_seen[fid] = q_closed
	_names[fid] = ""
	# No _dirty: a BUILDING firm is in none of the rebuilt lists (buckets, by sector, alive by sector), and neither
	# was the FREE fid it may reuse, so a rebuild would give the same lists (it used to run once per founding).
	return fid

## Freight round 2: an account for a module that is not a firm (a carrier company, a family wallet, the booking
## escrow). Takes a fresh fid past the high-water mark and opens its ledger account; the fid stays FS_FREE and never
## goes on the free list, so every firm loop skips it and create() never reuses it. Returns the account or -1.
func reserve_acct() -> int:
	var fid := n
	n += 1
	_grow(n)
	_clear(fid)
	var a: int = econ().ledger.open_firm(fid)
	if a < 0:
		n -= 1
	return a

func workers(fid: int, c: int) -> int:
	return workers_c[fid * DE.CLS_COUNT + c] if fid >= 0 and fid < n else 0

## Does a company here (founding, running or mothballed; not one being wound up) own a works of building kind `kind`?
func has_works(kind: String) -> bool:
	for f in n:
		if status[f] != DE.FS_FREE and status[f] != DE.FS_LIQUIDATING and String(DE.SECTORS[self.kind[f]].kind) == kind:
			return true
	return false

func status_of(fid: int) -> int:
	return status[fid] if fid >= 0 and fid < n else DE.FS_FREE

## Main cause behind the firm's state (DE.Cause): the top of why_firm().
func diagnose(fid: int) -> int:
	var w := why_firm(fid)
	return int(w[0].cause) if not w.is_empty() else DE.Cause.NONE

## Fids of firms that exist (any status but FREE), ascending.
func active_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for fid in n:
		if status[fid] != DE.FS_FREE:
			out.append(fid)
	return out

func count() -> int:
	var k := 0
	for fid in n:
		if status[fid] != DE.FS_FREE:
			k += 1
	return k

func _rebuild() -> void:
	_buckets = []
	for b in BATCH_H:
		_buckets.append(PackedInt32Array())
	_by_sec = []
	var ns := DE.SECTORS.size()
	for si in ns:
		_by_sec.append(PackedInt32Array())
	_alive_sec = F.zeros(ns)
	# Filled as plain Arrays (appends in place), packed once at the end: appending to a PackedInt32Array read out
	# of _buckets / _by_sec copied it on every append.
	var bl: Array = []
	for b in BATCH_H:
		bl.append([])
	var sl: Array = []
	for si in ns:
		sl.append([])
	for fid in n:
		var st: int = status[fid]
		if st == DE.FS_ACTIVE or st == DE.FS_DISTRESS:
			(bl[fid % BATCH_H] as Array).append(fid)
			(sl[kind[fid]] as Array).append(fid)
		if st == DE.FS_ACTIVE or st == DE.FS_DISTRESS or st == DE.FS_MOTHBALL:
			_alive_sec[kind[fid]] += 1
	for b in BATCH_H:
		_buckets[b] = PackedInt32Array(bl[b])
	for si in ns:
		_by_sec[si] = PackedInt32Array(sl[si])
	_dirty = false

# --- Phase hooks (ECON_CONTRACT 4) ----------------------------------------------------------------------------------

## Exogenous shock: subject >= 0 a firm, -1 every live firm, <= -2 sector -(subject + 2). TECH moves productivity
## for good; a negative magnitude knocks out capacity for `days` (<= 0 = permanent).
func apply_shock(p_kind: int, subject: int, mag_bp: int, days: int, cause: int) -> void:
	if p_kind == DE.SHOCK_POP:
		return
	var lo := 0
	var hi := n
	var sec := -1
	if subject >= 0:
		lo = subject
		hi = mini(n, subject + 1)
	elif subject <= -2:
		sec = -(subject + 2)
	for fid in range(lo, hi):
		var st: int = status[fid]
		if st == DE.FS_FREE or st == DE.FS_LIQUIDATING or (sec >= 0 and kind[fid] != sec):
			continue
		if p_kind == DE.SHOCK_TECH:
			tech_bp[fid] = clampi(tech_bp[fid] + mag_bp, DE.BP / 2, TECH_MAX_BP)
			continue
		if mag_bp >= 0:
			continue
		var old: int = loss_bp[fid]
		var nl: int = mini(LOSS_MAX_BP, old + absi(mag_bp))
		loss_bp[fid] = nl
		if days <= 0 or loss_d[fid] < 0:
			loss_d[fid] = -1
		else:
			loss_d[fid] = maxi(loss_d[fid], days)
		loss_cause[fid] = cause
		rate_mu[fid] = rate_mu[fid] * (DE.BP - nl) / maxi(1, DE.BP - old)

func refresh_capacity(h: int) -> void:
	if _dirty:
		_rebuild()

## Slot 1: bucket h % BATCH_H produces BATCH_H hours of output, limited by inputs, and consigns it.
func produce_hour(h: int) -> void:
	if _dirty:
		_rebuild()
	if _buckets.is_empty():
		return
	var b: PackedInt32Array = _buckets[h % BATCH_H]
	if b.is_empty():
		return
	var m = econ().market
	for fid in b:
		var si: int = kind[fid]
		var nin: int = s_nin[si]
		var acct: int = DE.ACC_FIRM + fid
		if in_pend[fid] != 0 and h > in_pend[fid]:
			in_pend[fid] = 0
			for k in nin:
				inv_in[fid * DE.MAX_INPUTS + k] += m.take_filled(acct, s_in_g[si * DE.MAX_INPUTS + k])
		var r: int = rate_mu[fid]
		if r <= 0:
			continue
		var acc: int = prod_acc[fid] + r * BATCH_H
		var u: int = acc / 1000
		for k in nin:
			var mu: int = s_in_mu[si * DE.MAX_INPUTS + k]
			if mu > 0:
				u = mini(u, inv_in[fid * DE.MAX_INPUTS + k] * 1000 / mu)
		prod_acc[fid] = mini(acc - u * 1000, r * BATCH_H)
		if u <= 0:
			continue
		for k in nin:
			var j: int = fid * DE.MAX_INPUTS + k
			inv_in[j] = maxi(0, inv_in[j] - (u * s_in_mu[si * DE.MAX_INPUTS + k] + 999) / 1000)
		prod_d[fid] += u
		var x: int = inv_out[fid] + u - keep_q[fid]
		if x > 0:
			m.supply_add(acct, s_g[si], x)
			inv_out[fid] += u - x
			cons_since[fid] += x
		else:
			inv_out[fid] += u

## Slot 5 every hour: the firms whose fid % 24 == slot take their daily decisions.
func daily_slice(slot: int) -> void:
	if n <= slot:
		return
	if _dirty:
		_rebuild()
	var e = econ()
	var ctx := PackedInt64Array()
	var have_ctx := false
	var fid := slot
	while fid < n:
		var st: int = status[fid]
		if st == DE.FS_BUILDING:
			if proj[fid] >= 0:
				_crew_day(e, fid)
		elif st == DE.FS_LIQUIDATING:
			if e.h >= liq_h[fid] + 2:
				_finish_liq(e, fid)
		elif st != DE.FS_FREE:
			if not have_ctx:
				ctx = _ctx(e)
				have_ctx = true
			_firm_day(e, fid, slot, ctx)
		fid += DE.HOURS_PER_DAY

## Values shared by every firm in one slice: market wages per class, minimum wage, unemployment.
func _ctx(e) -> PackedInt64Array:
	var c := PackedInt64Array()
	c.resize(5)
	for k in DE.WORK_CLS:
		c[k] = e.labor.wage(k)
	c[3] = e.gov.min_wage_now()
	c[4] = e.indicator(DE.Ind.U_BP)
	return c

## Units since the last sync = what was on offer + what was consigned - what is still on offer.
func _sync(m, fid: int, g: int) -> void:
	var off: int = m.offered(DE.ACC_FIRM + fid, g)
	var sold: int = maxi(0, last_off[fid] + cons_since[fid] - off)
	if sold > 0:
		sold_acc[fid] += sold
		rev_acc[fid] += sold * m.prices[g]
	last_off[fid] = off
	cons_since[fid] = 0

## Payroll due today and pay it (pro rata per class when cash is short). Returns [due, paid, workers].
func _payroll(e, fid: int, acct: int, si: int) -> PackedInt64Array:
	var lb = e.labor
	var due := PackedInt64Array([0, 0, 0])
	var tot := 0
	var wk := 0
	for c in DE.WORK_CLS:
		var i := fid * DE.CLS_COUNT + c
		if s_cls[si * DE.WORK_CLS + c] > 0 or workers_c[i] > 0 or want_c[i] > 0:
			var w: int = lb.workers_at(acct, c)
			workers_c[i] = w
			due[c] = w * wage_c[i]
			tot += due[c]
			wk += w
	return PackedInt64Array([tot, wk, due[0], due[1], due[2]])

func _pay(e, acct: int, pr: PackedInt64Array, cause: int) -> int:
	var tot: int = pr[0]
	if tot <= 0:
		return 0
	var lg = e.ledger
	var cash: int = lg.bal(acct)
	var due := PackedInt64Array([pr[2], pr[3], pr[4]])
	if cash < tot:
		# Shift the weights so cash x weight stays inside int64 (payrolls reach 1e9+ mills after long inflations).
		var sh := 0
		while (tot >> sh) > 1 and (tot >> sh) > (1 << 62) / maxi(1, cash):
			sh += 1
		for c in DE.WORK_CLS:
			due[c] = due[c] >> sh
		due = F.alloc_largest_remainder(maxi(0, cash), due)
	var paid := 0
	for c in DE.WORK_CLS:
		if due[c] > 0:
			var x: int = lg.pay_upto(acct, DE.ACC_HH + c, due[c], DE.Tag.WAGE, cause)
			wage_acc[c] += x
			paid += x
	return paid

## A BUILDING firm with a project: pays its in-house crew (wages are capex), borrows when short, interest is
## capitalised; an unpaid crew walks off after CREW_UNPAID_D days (the project then stalls). A project bought from the
## builders draws its construction loan as it goes: when the cash no longer covers what the build still needs at today's
## prices (a long queue, inflation, materials made do with builder-hours), the firm borrows the shortfall within its
## credit line (collateral = the work done + the project's value), so a site is not abandoned an hour from completion.
## Lane site-order: a crew that has had nothing to do for want of goods goes home, unpaid (it used to be paid every day of
## the wait: that, not its place in the line, is what most given-up founding sites spent their money on). It is asked back
## once goods are there. Nothing is kept for it: crew_n and the project's crew stay, the site says it (waits_for_goods).
## While it is at home its company borrows for the goods as one without a crew does.
## A crew that walked off unpaid is asked back once its site has work for it and the cash covers CREW_BACK_D days of its
## wages: nobody else ever works on a site with a crew of its own, so without this such a site stood until it was given up.
## For the last hours the cash for just those is enough (_last_hours).
func _crew_day(e, fid: int) -> void:
	var acct := DE.ACC_FIRM + fid
	var si: int = kind[fid]
	var pr := _payroll(e, fid, acct, si)
	var lg = e.ledger
	if pr[0] > 0 and lg.bal(acct) < pr[0] * 2:
		e.bank.lend_to(acct, pr[0] * RESERVE_DAYS - lg.bal(acct), DE.Cause.WAGE_COST)
	elif crew_n[fid] <= 0 or e.construction.waits_for_goods(proj[fid]):
		var left: int = e.construction.remaining_cost(proj[fid])
		if left > lg.bal(acct):
			e.bank.lend_to(acct, left - lg.bal(acct), proj_cause[fid])
	var paid := _pay(e, acct, pr, DE.Cause.NONE)
	cap_book[fid] += paid
	pay_d[fid] = pr[0]
	refused_d[fid] = refused_d[fid] + 1 if paid < pr[0] else 0
	var it: int = e.bank.charge_interest(acct)
	int_d[fid] = it
	cap_book[fid] += it
	if crew_n[fid] <= 0:
		_last_hours(e, fid)
		var back: int = e.construction.crew_wanted(proj[fid])
		if back <= 0 or lg.bal(acct) < mini(_crew_wages(e, back) * CREW_BACK_D, e.construction.remaining_cost(proj[fid])):
			return
		crew_n[fid] = back
	if refused_d[fid] >= CREW_UNPAID_D:
		crew_n[fid] = 0
		for c in DE.WORK_CLS:
			want_c[fid * DE.CLS_COUNT + c] = 0
			e.labor.post(acct, c, 0, wage_c[fid * DE.CLS_COUNT + c], DE.Cause.CREDIT_TIGHT)
		return
	if e.construction.waits_for_goods(proj[fid]):
		_post_crew(e, fid, 0, false, DE.Cause.SHORTAGE)
	else:
		_post_crew(e, fid, crew_n[fid], false)

## Lane site-finish: a site that has all its goods and stands still because its company's money AND credit are used up (goods
## bought dear, wages, interest) gets what its last hours cost, once per site (construction.finish_cost, bank.lend_finish):
## the finished building is worth more to the bank than a ruin. While its own credit covers it, that is used.
func _last_hours(e, fid: int) -> void:
	var acct := DE.ACC_FIRM + fid
	var left: int = e.construction.finish_cost(proj[fid])
	var miss: int = left - e.ledger.bal(acct)
	if left <= 0 or miss <= 0:
		return
	if e.bank.credit_limit(acct) >= miss:
		e.bank.lend_to(acct, miss, proj_cause[fid])
	elif e.bank.lend_finish(acct, miss, proj_val[fid], proj_cause[fid]) > 0:
		e.construction.finish_paid(proj[fid])

## An in-house crew of cnt by the builder sector's class mix.
func _crew_split(cnt: int) -> PackedInt64Array:
	var sb := DE.sector("builder")
	var w := PackedInt64Array()
	for c in DE.WORK_CLS:
		w.append(s_cls[sb * DE.WORK_CLS + c])
	return F.alloc_largest_remainder(maxi(0, cnt), w)

## What such a crew costs a day at today's wages, mills.
func _crew_wages(e, cnt: int) -> int:
	var split := _crew_split(cnt)
	var s := 0
	for c in DE.WORK_CLS:
		s += split[c] * (e.labor.wage(c) * CREW_WAGE_BP / DE.BP)
	return s

## Post an in-house crew of n by the builder sector's class mix at the market wage x CREW_WAGE_BP.
func _post_crew(e, fid: int, cnt: int, force: bool, cause: int = DE.Cause.DEMAND_UP) -> void:
	var acct := DE.ACC_FIRM + fid
	var split := _crew_split(cnt)
	for c in DE.WORK_CLS:
		var i := fid * DE.CLS_COUNT + c
		var wage: int = e.labor.wage(c) * CREW_WAGE_BP / DE.BP
		if force or split[c] != want_c[i] or absi(wage - wage_c[i]) * 100 > wage_c[i]:
			want_c[i] = split[c]
			wage_c[i] = wage
			e.labor.post(acct, c, split[c], wage, cause)

## Milli-units one worker makes per day now (trait, technology, shock losses).
func _upw(fid: int, si: int) -> int:
	return s_upd[si] * trait_eff[fid] / 10 * tech_bp[fid] / DE.BP * (DE.BP - loss_bp[fid]) / DE.BP

## Wage of one worker at the firm's offered wages, mixed by the sector's class shares.
func _wage_mix(fid: int, si: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += s_cls[si * DE.WORK_CLS + c] * wage_c[fid * DE.CLS_COUNT + c] / DE.BP
	return w

func _firm_day(e, fid: int, slot: int, ctx: PackedInt64Array) -> void:
	var si: int = kind[fid]
	var g: int = s_g[si]
	var acct := DE.ACC_FIRM + fid
	var m = e.market
	var lg = e.ledger
	# 1 shocks wear off
	if loss_d[fid] > 0:
		loss_d[fid] -= 1
		if loss_d[fid] == 0:
			loss_bp[fid] = 0
			loss_cause[fid] = DE.Cause.NONE
	# 2 sales of the day (pay_day synced service firms at slot 23 already)
	if not (s_service[si] == 1 and slot == DE.HOURS_PER_DAY - 1):
		_sync(m, fid, g)
	rev_d[fid] = rev_acc[fid]
	rev_qa[fid] += rev_acc[fid]
	sales_ema[fid] = F.ema(sales_ema[fid], sold_acc[fid], EMA_BP)
	sold_acc[fid] = 0
	rev_acc[fid] = 0
	var upw := _upw(fid, si)
	if not kept.is_empty():
		_keep_day(fid)
	var cap_mu: int = posts(fid) * upw
	util_ema[fid] = F.ema(util_ema[fid], mini(DE.BP, F.ratio_bp(prod_d[fid] * 1000, cap_mu)), EMA_BP)
	prod_d[fid] = 0
	# 3 payroll (borrow working capital when short)
	var pr := _payroll(e, fid, acct, si)
	var payroll: int = pr[0]
	if payroll > 0 and lg.bal(acct) < payroll * 2:
		e.bank.lend_to(acct, payroll * RESERVE_DAYS - lg.bal(acct), DE.Cause.WAGE_COST)
	var paid := _pay(e, acct, pr, DE.Cause.NONE)
	var short := paid < payroll
	refused_d[fid] = refused_d[fid] + 1 if short else 0
	pay_d[fid] = payroll
	# 4 interest (may overdraw: distress below)
	var it: int = e.bank.charge_interest(acct)
	int_d[fid] = it
	if proj[fid] >= 0:
		_last_hours(e, fid)
	# 5 profit
	var bal: int = lg.bal(acct)
	var dep: int = cap_book[fid] * s_dep[si] / DE.BP / DE.QUARTER_DAYS
	cap_book[fid] -= dep
	var profit: int = bal - cash_mark[fid] - fin_since[fid] - dep
	profit_ema[fid] = F.ema(profit_ema[fid], profit, EMA_BP)
	prof_qa[fid] += profit
	# 6 unit costs
	var wavg: int = payroll / pr[1] if pr[1] > 0 else _wage_mix(fid, si)
	vc_lab[fid] = wavg * 1000 / maxi(1, upw)
	var mat := 0
	for k in s_nin[si]:
		mat += m.prices[s_in_g[si * DE.MAX_INPUTS + k]] * s_in_mu[si * DE.MAX_INPUTS + k] / 1000
	vc_mat[fid] = mat
	vc_unit[fid] = vc_lab[fid] + mat if vc_unit[fid] == 0 else F.ema(vc_unit[fid], vc_lab[fid] + mat, EMA_BP)
	# 7 the quarter review, once per closed quarter
	if q_seen[fid] < q_closed:
		q_seen[fid] = q_closed
		_review(e, fid, si, g, acct)
	# 8 distress
	var st: int = status[fid]
	var cash: int = lg.bal(acct)
	if cash < 0 or short:
		if st != DE.FS_DISTRESS:
			status[fid] = DE.FS_DISTRESS
			_dirty = true
			e.news.log(DE.NewsKind.FIRM_DISTRESS, fid, diagnose(fid), 0, cash, lg.loan(acct))
		distress_d[fid] += 1
	elif st == DE.FS_DISTRESS and cash >= payroll and cash > 0:
		status[fid] = DE.FS_ACTIVE
		distress_d[fid] = 0
		_dirty = true
	if status[fid] == DE.FS_DISTRESS:
		var floor_eq: int = -EQUITY_FLOOR_DAYS * maxi(rev_d[fid], payroll)
		if distress_d[fid] >= GRACE_DAYS or (age_d[fid] >= DE.QUARTER_DAYS and floor_eq < 0 and equity(fid) < floor_eq):
			_bankrupt(e, fid, diagnose(fid))
			return
	# 9 plan
	_day_plan = true
	_plan(e, fid, si, g, ctx)
	_day_plan = false
	# 10 finance: repay from cash above the reserve
	cash = lg.bal(acct)
	var res: int = reserve(fid) + e.construction.finish_kept(proj[fid])
	var ln: int = lg.loan(acct)
	if status[fid] == DE.FS_ACTIVE and ln > 0 and cash > res:
		var amt: int = ln / AMORT_DAYS + 1 + maxi(0, cash - 3 * res) / 2
		lg.repay(acct, mini(amt, cash - res), DE.Cause.EARNINGS)
	# 11 marks
	cash_mark[fid] = lg.bal(acct)
	fin_since[fid] = 0
	age_d[fid] += 1
	cost_d[fid] = payroll + it + vc_mat[fid] * rate_mu[fid] * DE.HOURS_PER_DAY / 1000

## Once per closed quarter: profit tax, dividends, the loss / utilisation reviews, mothball or shrink.
func _review(e, fid: int, si: int, g: int, acct: int) -> void:
	var lg = e.ledger
	var pq := profit_q(fid, 0)
	var tax := 0
	if pq > 0:
		tax = e.gov.collect(acct, F.mulbp(pq, int(e.gov.tax_bp("profit", -1))), DE.Tag.TAX_PROFIT, DE.Cause.TAX)
	tax_last[fid] = tax
	var after := pq - tax
	var paid := 0
	if status[fid] == DE.FS_ACTIVE and after > 0:
		var cash: int = lg.bal(acct)
		var res := reserve(fid)
		if cash * 2 > res * 3:
			var pbp := PAYOUT_BP
			if dir_kind[fid] == DIR_PAYOUT and gov_bp[fid] >= CONTROL_BP:
				pbp = clampi(dir_arg[fid], 0, DE.BP)
			var div := F.mulbp(after, pbp)
			if lg.loan(acct) == 0:
				div += maxi(0, cash - EXCESS_DAYS * maxi(cost_d[fid], 1)) / 2
			div = mini(div, cash - res)
			if div > 0:
				_pay_out(e, fid, acct, div, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
				paid = div
	e.exchange.note_dividend(fid, paid)     # the listed stock's dividend yield (a no-op for private firms)
	loss_q[fid] = loss_q[fid] + 1 if pq < 0 else 0
	low_util_q[fid] = low_util_q[fid] + 1 if util_ema[fid] < SHRINK_UTIL_BP else 0
	# merge-cd: a charter firm still carrying more people than its posts (held in its grace, then the taper) loses
	# money on them by design; those quarters do not count towards mothballing it (that would let them all go in one
	# day). A charter firm within its posts counts its losses as any firm does, grace or not.
	if grace_h >= 0 and _charter(fid) and _staff(fid) > posts(fid):   # left-fix: kept posts are posts
		loss_q[fid] = 0
	if pq > 0:
		ref_sales[fid] = sales_ema[fid]
		ref_price[fid] = e.market.prices[g]
		ref_lab[fid] = vc_lab[fid]
		ref_mat[fid] = vc_mat[fid]
		ref_int[fid] = int_d[fid]
		ref_msales[fid] = e.market.sales_ema[g]
	if state_jobs(fid) >= 0:
		pass    # the player's jobs order holds: no mothballing or shrinking under it (Auto hands it back)
	elif status[fid] == DE.FS_ACTIVE and loss_q[fid] >= MOTHBALL_LOSS_Q and util_ema[fid] < MOTHBALL_UTIL_BP:
		# merge-cd: a charter firm with people still on it winds down instead (_plan: no posts, the taper lets
		# TAPER_PER_DAY go a day, then it mothballs empty), so a town's losing charter firms never let all go at once.
		if not (grace_h >= 0 and _charter(fid) and _staff(fid) > 0):
			_mothball(e, fid, si, acct)
	elif low_util_q[fid] >= SHRINK_Q and level[fid] > 1 and proj[fid] < 0:
		var old: int = level[fid]
		var jo := jobs_at(si, old)
		var jn := jobs_at(si, old - 1)
		level[fid] = old - 1
		cap_book[fid] = cap_book[fid] * jn / maxi(1, jo)
		low_util_q[fid] = 0
		e.news.log(DE.NewsKind.FIRM_EXPAND, fid, DE.Cause.DEMAND_DOWN, -(DE.BP - jn * DE.BP / maxi(1, jo)), old, old - 1)

## Mothball fid: every worker let go, no posts, no output (it may reopen in _plan when its good pays again).
func _mothball(e, fid: int, si: int, acct: int) -> void:
	status[fid] = DE.FS_MOTHBALL
	_dirty = true
	var why := diagnose(fid)
	e.news.log(DE.NewsKind.FIRM_MOTHBALL, fid, why, 0, si, 1)
	e.labor.release(acct, why)
	for c in DE.WORK_CLS:
		want_c[fid * DE.CLS_COUNT + c] = 0
		workers_c[fid * DE.CLS_COUNT + c] = 0
	rate_mu[fid] = 0

## merge-cd: is fid a charter firm winding down (its review found it losing and idle enough to mothball while it still
## had people)? It posts no jobs and the taper lets them go TAPER_PER_DAY a day; empty, it mothballs (_plan). A
## profitable quarter (loss_q back to 0) or the player's jobs order ends it.
func _winding(fid: int) -> bool:
	return grace_h >= 0 and status[fid] == DE.FS_ACTIVE and loss_q[fid] >= MOTHBALL_LOSS_Q \
		and util_ema[fid] < MOTHBALL_UTIL_BP and state_jobs(fid) < 0 and _charter(fid)

## Money out to the owners (dividends, liquidation): the government's stake to the treasury, the rest to the pool.
func _pay_out(e, fid: int, acct: int, amt: int, tag: int, cause: int) -> void:
	var lg = e.ledger
	var gp: int = F.mulbp(amt, gov_bp[fid])
	if gp > 0:
		lg.transfer(acct, DE.ACC_GOV, gp, tag, cause)
	var pv: int = amt - gp
	if pv > 0:
		lg.transfer(acct, owner_pool[fid], pv, tag, cause)
		if tag == DE.Tag.DIVIDEND:
			div_acc += pv

## The production plan: output target, jobs (with the hiring/firing steps and the cash limit), wages, input bids.
func _plan(e, fid: int, si: int, g: int, ctx: PackedInt64Array, rule: bool = true) -> void:
	var m = e.market
	var lg = e.ledger
	var acct := DE.ACC_FIRM + fid
	var price: int = m.prices[g]
	var st: int = status[fid]
	var oj := state_jobs(fid)
	if st == DE.FS_MOTHBALL:
		if oj > 0 or (price * DE.BP >= vc_unit[fid] * (DE.BP + REOPEN_MARGIN_BP) and m.short_bp[g] > 0):
			status[fid] = DE.FS_ACTIVE
			loss_q[fid] = 0
			_dirty = true
			e.news.log(DE.NewsKind.FIRM_MOTHBALL, fid, DE.Cause.DEMAND_UP, 0, si, 0)
		else:
			rate_mu[fid] = 0
			return
	var wind := _winding(fid)
	if wind and _staff(fid) == 0:
		_mothball(e, fid, si, acct)
		return
	var upw := maxi(1, _upw(fid, si))
	var jmax := posts(fid)
	var cap: int = jmax * upw
	var S: int = sales_ema[fid]
	var why := DE.Cause.DEMAND_UP
	var want := 0
	var stock: int = last_off[fid] + inv_out[fid]
	if s_service[si] == 1:
		want = S * 1000 * (DE.BP + SERVICE_SLACK_BP) / DE.BP
	else:
		want = S * 1000 + (COVER_TARGET_D * S - stock) * 1000 / 3
	var bl: int = e.contracts.backlog(fid)
	keep_q[fid] = maxi(0, bl)
	want += maxi(0, bl) * 1000 / 3
	var sh: int = m.short_bp[g]
	if last_off[fid] == 0 and sh > SHORT_HIRE_BP:
		want += S * 1000 * sh / DE.BP + upw
		why = DE.Cause.SHORTAGE
	if age_d[fid] <= NEW_FIRM_DAYS and S == 0:
		want = maxi(want, cap * NEW_FIRM_RUN_BP / DE.BP)
	if s_service[si] == 0 and S > 0 and stock > MAX_COVER_D * S:
		want = 0
		why = DE.Cause.GLUT
	if vc_unit[fid] > 0 and price * DE.BP < vc_unit[fid] * (DE.BP - SHUTDOWN_TOL_BP):
		want = want * SHUTDOWN_RUN_BP / DE.BP
		why = DE.Cause.WAGE_COST if vc_lab[fid] - ref_lab[fid] >= vc_mat[fid] - ref_mat[fid] else DE.Cause.INPUT_COST
	var ctl: bool = gov_bp[fid] >= CONTROL_BP
	if ctl and dir_kind[fid] == DIR_FULL_OUTPUT:
		want = cap
	want = clampi(want, 0, cap)
	# Workers
	var w_now := 0
	var w_want := 0
	for c in DE.WORK_CLS:
		w_now += workers_c[fid * DE.CLS_COUNT + c]
		w_want += want_c[fid * DE.CLS_COUNT + c]
	var tgt: int = (want + upw - 1) / upw
	var up: int = maxi(2, w_now * HIRE_STEP_BP / DE.BP)
	if age_d[fid] <= NEW_FIRM_DAYS:
		up = maxi(up, jmax * NEW_FIRM_RUN_BP / DE.BP)
	tgt = clampi(tgt, maxi(0, w_now - maxi(1, w_now * FIRE_STEP_BP / DE.BP)), w_now + up)
	# Wage rule (model 4.3); the player's pay order replaces it and leaves the board's own level for Auto to resume.
	var wm: int = wage_mult[fid]
	var op := state_pay(fid)
	if op > 0:
		wm = op
	elif rule:
		var fill: int = F.ratio_bp(w_now, w_want) if w_want > 0 else DE.BP
		if fill < FILL_LOW_BP and profit_ema[fid] > 0:
			wm += WAGE_UP
		elif fill >= FILL_HIGH_BP and ctx[4] > U_SLACK_BP and profit_ema[fid] < 0:
			wm -= WAGE_DOWN
		wm = clampi(wm, WAGE_MULT_MIN, WAGE_MULT_MAX)
		wage_mult[fid] = wm
	var wages := PackedInt64Array([0, 0, 0])
	var wmix := 0
	for c in DE.WORK_CLS:
		wages[c] = maxi(ctx[c] * wm / DE.BP, ctx[3])
		wmix += s_cls[si * DE.WORK_CLS + c] * wages[c] / DE.BP
	if tgt > w_now:
		var need: int = tgt * wmix * 2
		var budget: int = lg.bal(acct)
		if budget < need:
			budget += e.bank.credit_limit(acct)
		if budget < need:
			tgt = maxi(w_now, budget / maxi(1, 2 * wmix))
			why = DE.Cause.CREDIT_TIGHT
	if ctl and dir_kind[fid] == DIR_JOBS:
		tgt = maxi(tgt, dir_arg[fid])
	if oj >= 0:
		tgt = oj    # the player's jobs order: these posts, whatever the steps and the bank say (pay comes from its cash)
	tgt = clampi(tgt, 0, jmax)
	if wind:
		tgt = 0
		why = diagnose(fid)
	var wts := PackedInt64Array()
	for c in DE.WORK_CLS:
		wts.append(s_cls[si * DE.WORK_CLS + c])
	var split := F.alloc_largest_remainder(tgt, wts)
	if tgt == w_now and kept.has(fid) and w_now > jobs_at(si, level[fid]):
		for c in DE.WORK_CLS:      # an old company full on its kept posts: its own people, not the sector's class mix
			split[c] = workers_c[fid * DE.CLS_COUNT + c]
	# v0.2.4 merge-cd: a charter firm in its grace keeps every worker it was handed (no class's posts below its staff),
	# even above its level's posts; the player's own jobs order still rules.
	var hold: bool = oj < 0 and e.h < grace_h + GRACE_HOLD_D * DE.HOURS_PER_DAY and in_grace(e.h, fid)
	# After the grace (merge-cd, Owen: no layoff wave at the charter) a charter firm still above what it now plans
	# keeps its people too, but for taper() a day at its own daily review (the class with the most to shed, lowest
	# class first on a tie): it comes down to its level's posts over days, never all at once.
	var cut_c := -1
	if not hold and oj < 0 and grace_h >= 0 and _charter(fid):
		var most := 0
		for c in DE.WORK_CLS:
			var x: int = workers_c[fid * DE.CLS_COUNT + c] - split[c]
			if x > most:
				most = x
				cut_c = c
		hold = most > 0
		if not _day_plan:
			cut_c = -1
	for c in DE.WORK_CLS:
		var i := fid * DE.CLS_COUNT + c
		if hold:
			split[c] = maxi(split[c], workers_c[i] - (taper(w_now) if c == cut_c else 0))
		if split[c] != want_c[i] or absi(wages[c] - wage_c[i]) * 100 > wage_c[i]:
			want_c[i] = split[c]
			wage_c[i] = wages[c]
			e.labor.post(acct, c, split[c], wages[c], why if split[c] < workers_c[i] else DE.Cause.DEMAND_UP)
	rate_mu[fid] = mini(want, w_now * upw) / DE.HOURS_PER_DAY
	# Inputs for INPUT_DAYS of planned use, worth at most the cash above one day's payroll. One input bid an hour: the
	# market caps each queued bid at the firm's whole cash, so a second plan in the same hour (activate() by
	# construction, entry or a state sale, then the daily slice) bidding again could buy twice its cash (I2).
	var nin: int = s_nin[si]
	if nin > 0 and rate_mu[fid] > 0 and in_pend[fid] != e.h + 1:
		var day_mu: int = rate_mu[fid] * DE.HOURS_PER_DAY
		var needs := PackedInt64Array([0, 0, 0])
		var value := 0
		for k in nin:
			var j := si * DE.MAX_INPUTS + k
			needs[k] = maxi(0, INPUT_DAYS * day_mu * s_in_mu[j] / 1000000 + 1 - inv_in[fid * DE.MAX_INPUTS + k])
			value += needs[k] * m.prices[s_in_g[j]]
		var budget2: int = lg.bal(acct) - pay_d[fid]
		if value > budget2:
			for k in nin:
				needs[k] = needs[k] * maxi(0, budget2) / maxi(1, value)
		var any := false
		for k in nin:
			if needs[k] > 0:
				m.bid(acct, s_in_g[si * DE.MAX_INPUTS + k], needs[k], DE.CAT_INPUT)
				any = true
		if any:
			in_pend[fid] = e.h + 1

## LIQUIDATING for two hours: collect late fills, settle the money again, close the account, free the fid.
func _finish_liq(e, fid: int) -> void:
	var acct := DE.ACC_FIRM + fid
	var m = e.market
	_resell(m, acct)
	m.hand_over(acct, DE.ACC_GOV, gov_bp[fid])   # as its money (_pay_out): the state's stake to the treasury,
	m.hand_over(acct, owner_pool[fid])       # the rest to the pool (its own goods left the market with the bankruptcy: these it had bought)
	_settle(e, fid, acct)
	if e.ledger.close_firm(fid):
		status[fid] = DE.FS_FREE
		free.append(fid)
		_dirty = true

## Lane firm-goods: goods a closing company paid for and never took in go back on the market, for its account while that is
## open and then for the one that founded it. (They vanished before. A service cannot be stored: it is gone.)
func _resell(m, acct: int) -> void:
	for g in DE.G:
		var x: int = m.take_filled(acct, g)
		if x > 0 and not DE.GOOD_SERVICE[g]:
			m.supply_add(acct, g, x)

## Bankruptcy money: an overdraft is an unpaid loan (booked as one, then written off with the rest: the bank's loss
## rate and loan pricing see it), the loan is repaid from cash and the rest written off, what is left goes to the
## owners (government stake to the treasury).
func _settle(e, fid: int, acct: int) -> void:
	var lg = e.ledger
	var b: int = lg.bal(acct)
	if b < 0:
		lg.lend(acct, -b, DE.Cause.BANKRUPTCY)
	if lg.loan(acct) > 0:
		lg.repay(acct, lg.loan(acct), DE.Cause.BANKRUPTCY)
	if lg.loan(acct) > 0:
		lg.write_off(acct, lg.loan(acct), DE.Cause.BANKRUPTCY)
	b = lg.bal(acct)
	if b > 0:
		_pay_out(e, fid, acct, b, DE.Tag.LIQUIDATION, DE.Cause.BANKRUPTCY)

## `gone` (rel-fix): its building no longer stands, so nothing is left empty: the lot is free at once.
func _bankrupt(e, fid: int, cause: int, gone := false) -> void:
	var si: int = kind[fid]
	var acct := DE.ACC_FIRM + fid
	var jobs := 0
	for c in DE.WORK_CLS:
		jobs += e.labor.workers_at(acct, c)
	e.news.log(DE.NewsKind.FIRM_BANKRUPT, fid, cause, 0, si, jobs)
	kept.erase(fid)
	ovr.erase(fid)
	var built: bool = status[fid] != DE.FS_BUILDING
	status[fid] = DE.FS_LIQUIDATING
	liq_h[fid] = e.h
	_dirty = true
	var m = e.market
	var off: int = m.offered(acct, s_g[si])
	if off > 0:
		m.withdraw(acct, s_g[si], off)
	inv_out[fid] = 0
	for k in DE.MAX_INPUTS:
		inv_in[fid * DE.MAX_INPUTS + k] = 0
	last_off[fid] = 0
	cons_since[fid] = 0
	rate_mu[fid] = 0
	keep_q[fid] = 0
	e.labor.release(acct, DE.Cause.BANKRUPTCY)
	for c in DE.WORK_CLS:
		workers_c[fid * DE.CLS_COUNT + c] = 0
		want_c[fid * DE.CLS_COUNT + c] = 0
	crew_n[fid] = 0
	var p: int = proj[fid]
	proj[fid] = -1
	proj_val[fid] = 0
	if p >= 0:
		e.construction.cancel(p, DE.Cause.BANKRUPTCY)
	# Lane firm-goods: its bids and its signed contracts end with it. Its number goes to the next company within a day,
	# and until the contract's own hour of the day that one bought and worked for a site it never signed.
	m.drop_bids(acct)
	e.contracts.firm_gone(fid)
	_resell(m, acct)
	_settle(e, fid, acct)
	var c0: int = cell[fid]
	occ.erase(fid)
	if built and not gone:
		# v0.2.4 LV-C: the building stands empty on the map (abandoned) until entry re-lets it or it decays.
		var ho = e.host()
		if c0 >= 0 and ho != null and ho.has_method("econ_abandon"):
			ho.econ_abandon(c0, cause)
		vacant.append([si, c0, level[fid], e.h / DE.HOURS_PER_DAY])
		vacated += 1
		while vacant.size() > VACANT_MAX:
			_demolish(e, vacant.pop_front(), DE.Cause.DECAYED)
	else:
		e.zoning.release(c0)
	cell[fid] = -1

## rel-fix: the lots whose building the economy counts on, as a building of account `eo` stands there: a live company's own
## lot, or the lot of an empty one (`ab`).
func lots_of(eo: int, ab: bool) -> PackedInt64Array:
	var out := PackedInt64Array()
	if ab:
		for a in vacant:
			if int(a[1]) >= 0:
				out.append(int(a[1]))
		return out
	var fid := eo - DE.ACC_FIRM
	if fid >= 0 and fid < n and status[fid] != DE.FS_FREE and cell[fid] >= 0:
		out.append(cell[fid])
	return out

## rel-fix: the building on lot c burned down or was destroyed. Its company closes as any bankrupt one does (staff let
## go, loans settled, the rest to the owners); an empty one comes off the list. Either way the lot is free again.
func building_gone(e, c: int, cause: int) -> void:
	if c < 0:
		return
	for i in range(vacant.size() - 1, -1, -1):
		if int(vacant[i][1]) == c:
			vacant.remove_at(i)
			e.zoning.release(c)
	for fid in n:
		if cell[fid] == c and status[fid] != DE.FS_FREE and status[fid] != DE.FS_LIQUIDATING:
			_bankrupt(e, fid, cause, true)
			return

## v0.2.4 LV-C: an empty asset is pulled down (no refund: its value was written off at the bankruptcy); the lot is free.
func _demolish(e, a: Array, cause: int) -> void:
	var c := int(a[1])
	razed += 1
	e.zoning.release(c)
	if c < 0:
		return
	var ho = e.host()
	if ho != null and ho.has_method("econ_demolish"):
		ho.econ_demolish(c, cause)
	e.news.log(DE.NewsKind.DEMOLISHED, c, cause, 0, int(a[0]), int(a[2]))

## Beds of an active housing firm at level lvl, in econ people.
func beds_at(lvl: int) -> int:
	return Levels.beds(DE.level_kind(_house_si()), lvl) * DE.BED_SCALE

func _house_si() -> int:
	if _si_house < 0:
		_si_house = DE.sector("housing")
	return _si_house

## A housing firm whose every bed is let (entry grows only these).
func crowded(fid: int) -> bool:
	var r = occ.get(fid)
	return r != null and int(r[0]) >= beds_at(int(level[fid])) and int(r[0]) > 0

## v0.2.4 LV-C, slot 10 at day end (after the host sync, before the households' close). Tenants: the town's people
## take the housing firms' beds first, the best lots first (host desirability; ties and sites off the map to the lower
## fid), the state's own homes the rest. A let empty EMPTY_D days running is given up (bankrupt, VACANT: the building
## stands abandoned). Firms with no map site add their beds to the households' room (beds_x). Empty assets nobody has
## re-let in DECAY_D days are pulled down.
func levels_day(_d: int) -> void:
	var e = econ()
	var hs := _house_si()
	var ho = e.host()
	var pop: int = e.households.pop_total()
	var keys := PackedInt64Array()
	var tot := 0
	var bx := 0
	var lk := DE.level_kind(hs)
	var rank: bool = ho != null and ho.has_method("econ_desirability")
	var caps := {}
	for fid in n:
		if kind[fid] != hs or status[fid] != DE.FS_ACTIVE:
			continue
		var cap: int = beds_at(int(level[fid]))
		caps[fid] = cap
		tot += cap
		if cell[fid] < 0:
			bx += cap
	e.households.beds_x = bx
	for fid in occ.keys():
		if not caps.has(fid):
			occ.erase(fid)
	for fid in caps:
		var sc := 50
		if pop < tot and rank and cell[fid] >= 0:
			sc = clampi(int(ho.econ_desirability(int(cell[fid]), lk, int(level[fid])).get("score", 0)), 0, 9999)
		keys.append(((9999 - sc) << 24) | int(fid))
	keys.sort()
	var left := pop
	var gone := PackedInt64Array()
	for k in keys:
		var fid: int = k & 0xFFFFFF
		var t: int = mini(int(caps[fid]), left)
		left -= t
		var r = occ.get(fid)
		var ed: int = 0 if t > 0 else (int(r[1]) if r != null else 0) + 1
		occ[fid] = [t, ed]
		if ed >= EMPTY_D:
			gone.append(fid)
	gone.sort()
	for fid in gone:
		_bankrupt(e, fid, DE.Cause.VACANT)
	var today: int = e.h / DE.HOURS_PER_DAY
	var i := 0
	while i < vacant.size():
		var a: Array = vacant[i]
		if a.size() < 4:
			a.append(today)          # an old save's empty asset counts from the load
		if int(a[1]) >= 0 and today - int(a[3]) >= DECAY_D:
			vacant.remove_at(i)
			_demolish(e, a, DE.Cause.DECAYED)
			continue
		i += 1

## Slot 5 at day end: publish the day's wage / dividend totals (income tax base); service firms count their sales
## before the market expires unsold service units (slot 6).
func pay_day(_d: int) -> void:
	for c in DE.WORK_CLS:
		wage_day[c] = wage_acc[c]
		wage_acc[c] = 0
	div_day = div_acc
	div_acc = 0
	if n == 0:
		return
	var m = econ().market
	for fid in n:
		var st: int = status[fid]
		if (st == DE.FS_ACTIVE or st == DE.FS_DISTRESS or st == DE.FS_MOTHBALL) and s_service[kind[fid]] == 1:
			_sync(m, fid, s_g[kind[fid]])
			last_off[fid] = 0

## Slot 7 at quarter end: closed-quarter rings (array work only; the reviews run in each firm's slice).
func quarter_close(_q: int) -> void:
	q_head = (q_head + 1) % 4
	for fid in n:
		var i := fid * 4 + q_head
		if status[fid] != DE.FS_FREE:
			prof_q[i] = prof_qa[fid]
			rev_qr[i] = rev_qa[fid]
		else:
			prof_q[i] = 0
			rev_qr[i] = 0
		prof_qa[fid] = 0
		rev_qa[fid] = 0
	q_closed += 1

func to_dict() -> Dictionary:
	var d := {"n": n, "free": Array(free), "next_serial": next_serial, "q_head": q_head, "q_closed": q_closed,
		"wage_acc": F.unpack(wage_acc), "wage_day": F.unpack(wage_day), "div_acc": div_acc, "div_day": div_day,
		"vacant": vacant.duplicate(true)}
	if not ovr.is_empty():
		var keys: Array = ovr.keys()
		keys.sort()
		var rows: Array = []
		for fid in keys:
			rows.append([int(fid), int(ovr[fid][0]), int(ovr[fid][1])])
		d["ovr"] = rows
	if not occ.is_empty():
		var ok: Array = occ.keys()
		ok.sort()
		var orows: Array = []
		for fid in ok:
			orows.append([int(fid), int(occ[fid][0]), int(occ[fid][1])])
		d["occ"] = orows
	if not kept.is_empty():
		var kk: Array = kept.keys()
		kk.sort()
		var krows: Array = []
		for fid in kk:
			krows.append([int(fid), int(kept[fid][0]), int(kept[fid][1])])
		d["kept"] = krows
	for f in _FIELDS:
		var a: PackedInt64Array = get(f)
		d[f] = F.unpack(a.slice(0, n))
	for p in _STRIDED:
		var a2: PackedInt64Array = get(p[0])
		d[p[0]] = F.unpack(a2.slice(0, n * int(p[1])))
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	n = int(d.get("n", 0))
	_grow(n)
	for f in _FIELDS:
		var src: Array = d.get(f, [])
		var a: PackedInt64Array = get(f)
		for i in mini(n, src.size()):
			a[i] = int(src[i])
		set(f, a)
	for p in _STRIDED:
		var src2: Array = d.get(p[0], [])
		var a2: PackedInt64Array = get(p[0])
		for i in mini(n * int(p[1]), src2.size()):
			a2[i] = int(src2[i])
		set(p[0], a2)
	free = PackedInt32Array()
	for v in d.get("free", []):
		free.append(int(v))
	next_serial = int(d.get("next_serial", 0))
	q_head = int(d.get("q_head", 0))
	q_closed = int(d.get("q_closed", 0))
	wage_acc = F.pack(d.get("wage_acc", []), DE.WORK_CLS)
	wage_day = F.pack(d.get("wage_day", []), DE.WORK_CLS)
	div_acc = int(d.get("div_acc", 0))
	div_day = int(d.get("div_day", 0))
	vacant = F.ints(d.get("vacant", [])).duplicate(true)
	for r in d.get("ovr", []):
		var fid := int(r[0])
		if fid >= 0 and fid < n:
			ovr[fid] = PackedInt64Array([int(r[1]), int(r[2])])
	for r in d.get("occ", []):
		if int(r[0]) >= 0 and int(r[0]) < n:
			occ[int(r[0])] = [int(r[1]), int(r[2])]
	for r in d.get("kept", []):
		if int(r[0]) >= 0 and int(r[0]) < n:
			kept[int(r[0])] = [int(r[1]), int(r[2])]
	_dirty = true

func snapshot_part() -> Dictionary:
	var e = econ()
	var ids := active_ids()
	var k := PackedInt64Array(); var st := PackedInt64Array(); var lv := PackedInt64Array()
	var cash := PackedInt64Array(); var debt := PackedInt64Array()
	var names: Array = []; var ser := PackedInt64Array(); var wk := PackedInt64Array(); var wt := PackedInt64Array()
	var prof := PackedInt64Array(); var sales := PackedInt64Array(); var capd := PackedInt64Array()
	var gs := PackedInt64Array(); var pj := PackedInt64Array(); var why: Array = []
	var wg := PackedInt64Array(); var pay := PackedInt64Array(); var stt := PackedInt64Array(); var lst := PackedInt64Array()
	var oj := PackedInt64Array(); var op := PackedInt64Array(); var jm := PackedInt64Array(); var wmk := PackedInt64Array()
	for fid in ids:
		k.append(kind[fid]); st.append(status[fid]); lv.append(level[fid])
		cash.append(e.ledger.bal(DE.ACC_FIRM + fid)); debt.append(e.ledger.loan(DE.ACC_FIRM + fid))
		names.append(name_of(fid)); ser.append(serial[fid])
		var w := 0
		var wn := 0
		for c in DE.WORK_CLS:
			w += workers_c[fid * DE.CLS_COUNT + c]
			wn += want_c[fid * DE.CLS_COUNT + c]
		wk.append(w); wt.append(wn); prof.append(profit_q(fid, 0)); sales.append(sales_ema[fid])
		capd.append(capacity_day(fid)); gs.append(gov_bp[fid]); pj.append(proj[fid])
		wg.append(_wage_mix(fid, kind[fid]) if kind[fid] >= 0 else 0); pay.append(pay_d[fid])
		stt.append(1 if gov_bp[fid] >= DE.BP else 0); lst.append(1 if e.exchange.listed(fid) else 0)
		oj.append(state_jobs(fid)); op.append(state_pay(fid))
		jm.append(posts(fid) if kind[fid] >= 0 else 0)
		wmk.append(market_wage_mix(kind[fid]) if kind[fid] >= 0 else 0)
		var s: int = status[fid]
		why.append(diagnose(fid) if s == DE.FS_DISTRESS or s == DE.FS_MOTHBALL or s == DE.FS_LIQUIDATING else DE.Cause.NONE)
	return {"fid": ids, "kind": k, "status": st, "level": lv, "cash": cash, "debt": debt, "name": names,
		"serial": ser, "workers": wk, "want": wt, "profit": prof, "sales": sales, "cap": capd, "why": why,
		"gov_stake": gs, "proj": pj, "wages_day": F.unpack(wage_day), "dividends_day": div_day, "vacant": vacant.size(),
		# The Economy > Businesses columns (ui/econ/page_business.gd; tools/econ_ui_fake.gd names them): a worker's day
		# wage at the firm's offered wages (sector class mix), the payroll due at its last firm day, last closed
		# quarter's profit, the state's stake, 1 = fully state-owned, 1 = listed on the exchange.
		"wage": wg, "payroll": pay, "profit_q": prof, "gov_bp": gs, "state": stt, "listed": lst,
		# The player's orders for a state company (-1 / 0 = Auto), its most posts at this level, and the market's day
		# wage for its class mix (what "pay vs market" is measured against).
		"ov_jobs": oj, "ov_pay": op, "jmax": jm, "wage_mkt": wmk}

# --- L3-internal helpers other L3 files call (entry, construction, bank) ----------------------------------------------

## Jobs of a sector-si firm at level lvl.
func jobs_at(si: int, lvl: int) -> int:
	return s_jobs[si] * s_mult[si * (DE.LEVEL_TOP + 1) + clampi(lvl, 1, s_lvmax[si])] / DE.BP

## The posts firm fid may fill: its level's, or the more it kept from before building levels (kept).
func posts(fid: int) -> int:
	var j := jobs_at(kind[fid], level[fid])
	var r = kept.get(fid)
	return maxi(j, int(r[1])) if r != null and int(r[0]) == serial_of(fid) else j

## Lane old-lvl: posts kept from before building levels go with the people on them: never more than the staff at the
## firm's day, and forgotten once its level seats them all (or the fid is another firm's by now).
func _keep_day(fid: int) -> void:
	var r = kept.get(fid)
	if r == null:
		return
	var k := mini(int(r[1]), _staff(fid))
	if int(r[0]) != serial_of(fid) or k <= jobs_at(kind[fid], level[fid]):
		kept.erase(fid)
	else:
		kept[fid] = [int(r[0]), k]

## Jobs / output / capex weight of a sector-si firm at level lvl, bp of level 1 (LV-C: from the level tables).
func mult_bp(si: int, lvl: int) -> int:
	return s_mult[si * (DE.LEVEL_TOP + 1) + clampi(lvl, 1, s_lvmax[si])]

## Highest level a sector-si firm's ladder reaches (the host's econ_level_max gates it further by research).
func lv_max(si: int) -> int:
	return s_lvmax[si]

## Units per day a level-lvl firm of sector si makes at full staffing with an average trait (entry's planning).
func cap_units(si: int, lvl: int) -> int:
	return jobs_at(si, lvl) * s_upd[si]

## Producing firms (ACTIVE, DISTRESS, MOTHBALL) of sector si.
func producers(si: int) -> int:
	if _dirty:
		_rebuild()
	return _alive_sec[si] if si >= 0 and si < _alive_sec.size() else 0

## ACTIVE + DISTRESS firms of sector si.
func active_in(si: int) -> int:
	if _dirty:
		_rebuild()
	return (_by_sec[si] as PackedInt32Array).size() if si >= 0 and si < _by_sec.size() else 0

## ACTIVE + DISTRESS fids of sector si, ascending (shared: read only). Callers scan a sector's firms with it instead
## of every fid ever used (contracts' bid scan, the state's subsidies).
func sector_ids(si: int) -> PackedInt32Array:
	if _dirty:
		_rebuild()
	return _by_sec[si] if si >= 0 and si < _by_sec.size() else PackedInt32Array()

## Units per hour the producing firms of sector si plan to make now.
func sector_rate_h(si: int) -> int:
	if _dirty:
		_rebuild()
	if si < 0 or si >= _by_sec.size():
		return 0
	var t := 0
	for fid in _by_sec[si]:
		t += rate_mu[fid]
	return t / 1000

## A firm takes on project pid (its first build or an expansion to level lvl) worth `value` mills.
func start_project(fid: int, pid: int, lvl: int, cause: int, value: int) -> void:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return
	proj[fid] = pid
	proj_lvl[fid] = clampi(lvl, 1, s_lvmax[kind[fid]])
	proj_cause[fid] = cause
	proj_val[fid] = maxi(0, value)

## Construction gives a founding firm an in-house crew of cnt workers (construction.gd BOOTSTRAP).
func set_crew(fid: int, cnt: int) -> void:
	if fid < 0 or fid >= n or status[fid] != DE.FS_BUILDING:
		return
	crew_n[fid] = maxi(0, cnt)
	_post_crew(econ(), fid, crew_n[fid], true)

## Construction bought amt of capital goods for this firm (capex: capital, not a cost).
func note_capex(fid: int, amt: int) -> void:
	if fid >= 0 and fid < n:
		cap_book[fid] += amt
		fin_since[fid] -= amt

## Financing came in (bank loan, owners' equity): not profit.
func note_capital(fid: int, amt: int) -> void:
	if fid >= 0 and fid < n:
		fin_since[fid] += amt

## The bank paid amt of dividends to private owners (counted with the firms' for income tax).
func note_dividend(amt: int) -> void:
	div_acc += maxi(0, amt)

## What the bank lends against: capital + cash + stock at market + the project's value while BUILDING.
func collateral(fid: int) -> int:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return 0
	var e = econ()
	var c: int = cap_book[fid] + maxi(0, e.ledger.bal(DE.ACC_FIRM + fid))
	c += (inv_out[fid] + last_off[fid]) * e.market.prices[s_g[kind[fid]]]
	if status[fid] == DE.FS_BUILDING:
		c += proj_val[fid]
	return c

## Cash the firm keeps before repaying, investing or paying out (RESERVE_DAYS of its daily costs).
func reserve(fid: int) -> int:
	return RESERVE_DAYS * maxi(cost_d[fid], pay_d[fid]) if fid >= 0 and fid < n else 0

## Another layer overdrew a firm (construction.gd: the fills of a payer's bids, two of them for one good in one clear):
## it enters distress at once (I2).
func mark_distress(fid: int, cause: int) -> void:
	if fid < 0 or fid >= n:
		return
	var st: int = status[fid]
	var e = econ()
	var cash: int = e.ledger.bal(DE.ACC_FIRM + fid)
	if cash < 0 and (st == DE.FS_ACTIVE or st == DE.FS_MOTHBALL):
		status[fid] = DE.FS_DISTRESS
		_dirty = true
		e.news.log(DE.NewsKind.FIRM_DISTRESS, fid, cause, 0, cash, e.ledger.loan(DE.ACC_FIRM + fid))

## Why this firm is where it is: [{cause, pct_bp, evidence}] (top 3), from mills/day impacts against the references
## of its last profitable quarter.
func why_firm(fid: int) -> Array:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return []
	var e = econ()
	var m = e.market
	var si: int = kind[fid]
	var g: int = s_g[si]
	var price: int = m.prices[g]
	var S: int = sales_ema[fid]
	var vc: int = vc_unit[fid]
	var items: Array = []
	var ds: int = ref_sales[fid] - S
	if ds > 0:
		var cz: int = DE.Cause.COMPETITION if m.sales_ema[g] >= ref_msales[fid] and ref_msales[fid] > 0 else DE.Cause.DEMAND_DOWN
		items.append([cz, ds * maxi(1, ref_price[fid] - ref_lab[fid] - ref_mat[fid]), {"sales": S, "ref_sales": ref_sales[fid]}])
	if ref_price[fid] > price:
		items.append([DE.Cause.GLUT, (ref_price[fid] - price) * S, {"price": price, "ref_price": ref_price[fid]}])
	if vc_lab[fid] > ref_lab[fid] and ref_lab[fid] > 0:
		items.append([DE.Cause.WAGE_COST, (vc_lab[fid] - ref_lab[fid]) * S, {"unit_wage": vc_lab[fid], "ref": ref_lab[fid]}])
	if vc_mat[fid] > ref_mat[fid] and ref_mat[fid] > 0:
		items.append([DE.Cause.INPUT_COST, (vc_mat[fid] - ref_mat[fid]) * S, {"unit_input": vc_mat[fid], "ref": ref_mat[fid]}])
	if int_d[fid] > ref_int[fid]:
		items.append([DE.Cause.RATE, int_d[fid] - ref_int[fid], {"interest_day": int_d[fid], "ref": ref_int[fid]}])
	if tax_last[fid] > 0:
		items.append([DE.Cause.TAX, tax_last[fid] / DE.QUARTER_DAYS, {"profit_tax": tax_last[fid]}])
	if refused_d[fid] > 0:
		items.append([DE.Cause.CREDIT_TIGHT, pay_d[fid] * mini(refused_d[fid], 3) / 3, {"days_short": refused_d[fid]}])
	if loss_bp[fid] > 0:
		items.append([loss_cause[fid], S * price * loss_bp[fid] / DE.BP, {"capacity_lost_bp": loss_bp[fid]}])
	if items.is_empty():
		if vc > 0 and price < vc:
			var cz2: int = DE.Cause.WAGE_COST if vc_lab[fid] >= vc_mat[fid] else DE.Cause.INPUT_COST
			return [{"cause": cz2, "pct_bp": DE.BP, "evidence": {"price": price, "unit_cost": vc}}]
		return [{"cause": DE.Cause.NONE, "pct_bp": DE.BP, "evidence": {}}]
	var total := 0
	for it in items:
		total += maxi(0, int(it[1]))
	var out: Array = []
	var used := PackedInt64Array()
	used.resize(items.size())
	used.fill(0)
	for r in mini(3, items.size()):
		var best := -1
		for i in items.size():
			if used[i] == 1:
				continue
			if best < 0 or int(items[i][1]) > int(items[best][1]) or (int(items[i][1]) == int(items[best][1]) and int(items[i][0]) < int(items[best][0])):
				best = i
		used[best] = 1
		out.append({"cause": int(items[best][0]), "pct_bp": F.ratio_bp(maxi(0, int(items[best][1])), total) if total > 0 else DE.BP,
			"evidence": items[best][2]})
	return out

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L3a.
# Directive kinds (exchange.set_directive -> firms.set_directive; only while the government holds control, >= 5000 bp).
const DIR_NONE := 0
const DIR_JOBS := 1          # keep at least arg workers employed (a jobs programme), even at a loss
const DIR_FULL_OUTPUT := 2   # produce at full capacity regardless of price (supply guarantee)
const DIR_EXPAND := 3        # expand whenever financing allows (hurdle ignored)
const DIR_PAYOUT := 4        # pay out arg bp of quarterly profit as dividends
const DIR_IDS := ["none", "jobs", "full_output", "expand", "payout"]

## v0.2.4 merge-cd: is fid a charter firm still in its grace? (No staff shed in _plan; an overstaffed one may grow its
## building in entry's expansion scan.) The grace runs to grace_h, and on while the firm's own expansion it started is
## under way, up to GRACE_HOLD_D more days (so an upgrade it began can finish before planning goes back to normal).
func in_grace(h: int, fid: int) -> bool:
	if h >= grace_h + (GRACE_HOLD_D * DE.HOURS_PER_DAY if proj[fid] >= 0 else 0):
		return false
	var r = grace.get(fid)
	return r != null and int(r[0]) == serial_of(fid)

## Workers fid employs now, every class.
func _staff(fid: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += workers_c[fid * DE.CLS_COUNT + c]
	return w

## People a charter firm of w workers lets go a day after its grace: a tenth of them, as any firm that sheds staff, and
## at least TAPER_PER_DAY. One a day whatever the size (before lane econ-levels) was right for a family's ten; a works of
## 62 people on 8 posts paid 54 of them to stand idle on borrowed money until it failed, and all 62 lost their jobs at once.
static func taper(w: int) -> int:
	return maxi(TAPER_PER_DAY, w * FIRE_STEP_BP / DE.BP)

## Is fid one of the charter's family firms (the same firm, not a later one on its reused fid)?
func _charter(fid: int) -> bool:
	var r = grace.get(fid)
	return r != null and int(r[0]) == serial_of(fid)

## A charter firm in its grace with more workers than its level's posts (it keeps them; its building may grow).
func overstaffed(h: int, fid: int) -> bool:
	if h >= grace_h + GRACE_HOLD_D * DE.HOURS_PER_DAY or not in_grace(h, fid):
		return false
	return _staff(fid) > jobs_at(kind[fid], level[fid])

## The map cell a firm's building stands on: its own site, else (a charter firm, off the econ's lots) the family
## building it was handed at the charter; -1 = none. Used to level the building up with the firm (never to abandon,
## re-let or pull down a family's building: those still read cell[]).
func site(fid: int) -> int:
	if cell[fid] >= 0:
		return cell[fid]
	var r = grace.get(fid)
	if r != null and int(r[0]) == serial_of(fid):
		return int(r[1])
	return -1

## Founding serial: unique forever (fids are reused, serials never). Other modules key per-firm memory by it.
func serial_of(fid: int) -> int:
	return serial[fid] if fid >= 0 and fid < n and status[fid] != DE.FS_FREE else -1

## Generated firm name (hash of world seed + serial), shown in news and the UI.
func name_of(fid: int) -> String:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return "Firm %d" % fid
	if fid < _names.size() and String(_names[fid]) != "":
		return _names[fid]
	var hv: int = F.hash3(econ().world_seed, serial[fid], DE.NS_NAME)
	var s: String = String(SURNAMES[hv % SURNAMES.size()]) + " " + String(NOUNS[kind[fid] % NOUNS.size()]) + String(SUFFIXES[(hv / SURNAMES.size()) % SUFFIXES.size()])
	while _names.size() <= fid:
		_names.append("")
	_names[fid] = s
	return s

## DE good index of the firm's output.
func out_good(fid: int) -> int:
	return s_g[kind[fid]] if fid >= 0 and fid < n and status[fid] != DE.FS_FREE else -1

## BUILDING -> ACTIVE at level lvl (privatised building, or a test/harness firm that skips construction).
func activate(fid: int, lvl: int) -> void:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return
	var e = econ()
	var si: int = kind[fid]
	var g: int = s_g[si]
	var acct := DE.ACC_FIRM + fid
	status[fid] = DE.FS_ACTIVE
	level[fid] = clampi(lvl, 1, s_lvmax[si])
	if cap_book[fid] == 0:
		cap_book[fid] = e.construction.cost_estimate(String(DE.SECTORS[si].kind), level[fid])
	cash_mark[fid] = e.ledger.bal(acct)
	fin_since[fid] = 0
	q_seen[fid] = q_closed
	age_d[fid] = 0
	distress_d[fid] = 0
	refused_d[fid] = 0
	crew_n[fid] = 0
	var ctx := _ctx(e)
	for c in DE.WORK_CLS:
		if wage_c[fid * DE.CLS_COUNT + c] == 0:
			wage_c[fid * DE.CLS_COUNT + c] = ctx[c]
	var upw := maxi(1, _upw(fid, si))
	vc_lab[fid] = _wage_mix(fid, si) * 1000 / upw
	var mat := 0
	for k in s_nin[si]:
		mat += e.market.prices[s_in_g[si * DE.MAX_INPUTS + k]] * s_in_mu[si * DE.MAX_INPUTS + k] / 1000
	vc_mat[fid] = mat
	vc_unit[fid] = vc_lab[fid] + mat
	ref_price[fid] = e.market.prices[g]
	ref_lab[fid] = vc_lab[fid]
	ref_mat[fid] = mat
	ref_sales[fid] = 0
	ref_int[fid] = 0
	ref_msales[fid] = e.market.sales_ema[g]
	_dirty = true
	_plan(e, fid, si, g, ctx)

## Construction finished project pid owned by this firm (first build -> ACTIVE; expansion -> the new level).
func on_project_done(fid: int, pid: int) -> void:
	if fid < 0 or fid >= n or proj[fid] != pid:
		return
	var e = econ()
	var lvl: int = proj_lvl[fid]
	var cs: int = proj_cause[fid]
	proj[fid] = -1
	proj_val[fid] = 0
	if status[fid] == DE.FS_BUILDING:
		activate(fid, lvl)
		e.news.log(DE.NewsKind.FIRM_EXPAND, fid, cs, DE.BP, 0, level[fid])
		return
	var old: int = level[fid]
	if lvl <= old:
		return      # firm-grow: the state paid for this level meanwhile: a company never goes down by growing
	var si: int = kind[fid]
	level[fid] = lvl
	var jo := jobs_at(si, old)
	e.news.log(DE.NewsKind.FIRM_EXPAND, fid, cs, (jobs_at(si, lvl) - jo) * DE.BP / maxi(1, jo), old, lvl)

## Lane firm-grow: the state paid for a bigger building: the company runs it at that level from now on. Never down.
func raise_level(fid: int, to: int) -> void:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE or status[fid] == DE.FS_BUILDING:
		return
	var lv := mini(to, s_lvmax[kind[fid]])
	if lv > level[fid]:
		level[fid] = lv
		_dirty = true

## Construction dropped project pid (refused approval, cancelled): the firm unwinds it.
func on_project_failed(fid: int, pid: int, cause: int) -> void:
	if fid < 0 or fid >= n or proj[fid] != pid:
		return
	proj[fid] = -1
	proj_val[fid] = 0
	if status[fid] == DE.FS_BUILDING:
		_bankrupt(econ(), fid, cause)

## Variable cost per unit of output, mills (wages + inputs, EMA). Contracts bid from it.
func unit_cost(fid: int) -> int:
	var g := out_good(fid)
	if g < 0:
		return 0
	return vc_unit[fid] if vc_unit[fid] > 0 else econ().market.price(g)

## Units per day at full staffing at the current level.
func capacity_day(fid: int) -> int:
	if fid < 0 or fid >= n or status[fid] == DE.FS_FREE:
		return 0
	var si: int = kind[fid]
	return posts(fid) * _upw(fid, si) / 1000

## Take up to qty units of the firm's output out of inv_out for a contract delivery; returns units taken.
func deliver(fid: int, qty: int) -> int:
	if fid < 0 or fid >= n or qty <= 0:
		return 0
	var x: int = mini(qty, inv_out[fid])
	inv_out[fid] -= x
	# Short in the store: take the rest back from the firm's own market offer (not a sale: the sales sync must not
	# count the withdrawn units as sold, so the offer bookkeeping drops by the same amount).
	if x < qty and status[fid] != DE.FS_FREE:
		var w: int = econ().market.withdraw(DE.ACC_FIRM + fid, s_g[kind[fid]], qty - x)
		var dl: int = mini(w, last_off[fid])
		last_off[fid] -= dl
		cons_since[fid] = maxi(0, cons_since[fid] - (w - dl))
		x += w
	keep_q[fid] = maxi(0, keep_q[fid] - x)
	return x

## Profit / revenue of a closed quarter, mills (back 0 = the last closed quarter .. 3).
func profit_q(fid: int, back: int) -> int:
	if fid < 0 or fid >= n or back < 0 or back > 3:
		return 0
	return prof_q[fid * 4 + (q_head - back + 4) % 4]

func rev_q(fid: int, back: int) -> int:
	if fid < 0 or fid >= n or back < 0 or back > 3:
		return 0
	return rev_qr[fid * 4 + (q_head - back + 4) % 4]

## Sales revenue of the last closed day, mills.
func sales_day(fid: int) -> int:
	return rev_d[fid] if fid >= 0 and fid < n else 0

## Book capital (capex sunk, depreciated) and book equity (cash + inventory at market + capital - loan), mills.
func capital(fid: int) -> int:
	return cap_book[fid] if fid >= 0 and fid < n else 0

func equity(fid: int) -> int:
	if fid < 0 or fid >= n:
		return 0
	var e = econ()
	var m = e.market
	var si: int = kind[fid]
	var v: int = e.ledger.bal(DE.ACC_FIRM + fid) - e.ledger.loan(DE.ACC_FIRM + fid) + cap_book[fid]
	v += (inv_out[fid] + last_off[fid]) * m.prices[s_g[si]]
	for k in s_nin[si]:
		v += inv_in[fid * DE.MAX_INPUTS + k] * m.prices[s_in_g[si * DE.MAX_INPUTS + k]]
	return v

## Government stake, bp 0..10000 (dividends split by it; control at >= 5000). Set by exchange and gov.nationalize.
func gov_stake(fid: int) -> int:
	return gov_bp[fid] if fid >= 0 and fid < n else 0

func set_gov_stake(fid: int, bp: int, _cause: int) -> void:
	if fid >= 0 and fid < n and status[fid] != DE.FS_FREE:
		gov_bp[fid] = clampi(bp, 0, DE.BP)
		if gov_bp[fid] < DE.BP:
			ovr.erase(fid)    # privatised or partly sold: the player's jobs and pay orders go back to Auto

## The player's jobs order for a state firm: posts, or -1 = Auto.
func state_jobs(fid: int) -> int:
	return int(ovr[fid][0]) if ovr.has(fid) else -1

## The player's pay order: bp of the class market wage, or 0 = Auto.
func state_pay(fid: int) -> int:
	return int(ovr[fid][1]) if ovr.has(fid) else 0

## Set the player's order (what "jobs": n posts, -1 = Auto; "pay": n bp, 0 = Auto) and replan the firm now. The caller
## (gov.set_state_firm) has checked the firm is fully state-owned and running.
func set_state_plan(fid: int, what: String, v: int) -> void:
	if fid < 0 or fid >= n:
		return
	var o: PackedInt64Array = ovr[fid] if ovr.has(fid) else PackedInt64Array([-1, 0])
	if what == "jobs":
		o[0] = maxi(-1, v)
	else:
		o[1] = maxi(0, v)
	if o[0] < 0 and o[1] <= 0:
		ovr.erase(fid)
	else:
		ovr[fid] = o
	var st: int = status[fid]
	if st == DE.FS_ACTIVE or st == DE.FS_DISTRESS or st == DE.FS_MOTHBALL:
		var e = econ()
		var si: int = kind[fid]
		_plan(e, fid, si, s_g[si], _ctx(e), false)

## The market's day wage for one worker of sector si's class mix.
func market_wage_mix(si: int) -> int:
	var e = econ()
	var w := 0
	for c in DE.WORK_CLS:
		w += s_cls[si * DE.WORK_CLS + c] * int(e.labor.wage(c)) / DE.BP
	return w

## Directive {"kind": DIR_*, "arg": int}.
func directive(fid: int) -> Dictionary:
	if fid < 0 or fid >= n:
		return {"kind": DIR_NONE, "arg": 0}
	return {"kind": dir_kind[fid], "arg": dir_arg[fid]}

func set_directive(fid: int, p_kind: int, arg: int) -> void:
	if fid >= 0 and fid < n and status[fid] != DE.FS_FREE:
		dir_kind[fid] = clampi(p_kind, DIR_NONE, DIR_IDS.size() - 1)
		dir_arg[fid] = arg

## Totals of the last pay day (for income tax): wages paid by all firms to class c; dividends paid to private owners.
func wages_paid_day(c: int) -> int:
	return wage_day[c] if c >= 0 and c < DE.WORK_CLS else 0

func dividends_paid_day() -> int:
	return div_day
