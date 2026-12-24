extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file.
## Firm entry and expansion (model 7.1), quarterly (slot 5 at quarter end). Per sector: the gap = unmet demand
## (market demand EMA x shortage) + the input demand of downstream gaps (propagated raw-ward in reverse chain order)
## - the capacity already being built (firms under construction, expansions in flight). A candidate entrant's expected
## return (units it would sell x margin - depreciation, after profit tax) must beat the hurdle (policy rate + spread +
## credit conditions + risk premium + the founder's own appetite, a hash of the next firm serial). Funding: owners'
## equity from the owners' deposits (a share of ACC_HH + OWN each quarter) plus project finance from the bank.
## The first entry runs at the end of quarter 1: the market's demand and shortage EMAs start from zero at the charter
## and need one quarter to mean something.
## A sector whose input nobody makes or sells (and nobody is building) is input-blocked: no entrant there, but its gap
## still reaches the input's sector, so the chain fills from raw materials up. Derived demand is priced at what the
## downstream can pay (_wtp): a ranch is founded for the weaver that will buy its wool at what cloth sells for, less the
## weaver's wages and capital charge, not at today's price of wool nobody buys yet. Once an upstream firm is founded,
## its downstream is unblocked in the same quarter (its capacity in the pipeline is input the downstream can count on).
## Only flows count as spare input: a stock on offer (the state selling a charter reserve) is worth stock / STOCK_SPREAD_D
## a day, so a weaver is not founded on wool that runs out in a week.
## An entrant must beat the hurdle (expected after-tax return > hurdle); the best scores enter first.
## Builders: while founding projects are built by in-house crews (construction.gd BOOTSTRAP) nobody bids for "constr",
## so the crews' remaining builder-hours (per CREW_SPREAD_D days) count as unmet construction demand: that is what
## founds the first builder firm in a town that starts with none. That latent demand is priced at what the owners pay
## for it now, their crews' cost per builder-hour (wage x firms.CREW_WAGE_BP / construction.CREW_H_PER_DAY): with no
## trade in "constr" its market price never moves (no bids, no shortage), so wages would outgrow it and no builder
## would ever see a margin.

# --- tunables (move to defs_econ)
const Levels = preload("res://sim/levels.gd")
const LevelsGrowth = preload("res://sim/levels_growth.gd")
const ENTRY_FIRST_Q := 1
const INVEST_SHARE_BP := 400         # owners invest up to 4 % of their deposits per quarter
const PIPELINE_SEEN_BP := 7500
const STEAL_BP := 15000              # no gap: enter only when price > unit cost x 1.5 (take a share)
const P_EXP_CAP_BP := 15000          # expected price at most unit cost x 1.5
const SHORT_SEEN_BP := 2500          # a market this short (25 % of demand unmet) is expected to rise to that cap
const SPREAD_BP := 300
const RISK_PREMIUM_BP := 500
const RISK_LOW_BP := 300             # rental housing: a steady tenant market, 3 % less risk premium
const RISK_LOW_KINDS := ["housing"]
const RISK_SHIFT_BP := 300
const LEVEL_MAX_NEW := 3
const LEVEL_FILL_BP := 8000          # a level is chosen only if the gap fills 80 % of its capacity
const PAYROLL_DAYS := 10             # founding budget = capex + 10 days of payroll
const LOAN_SHARE_BP := 7000
const MAX_ENTRIES := 8
const MAX_PER_SECTOR := 2
const MAX_EXPANSIONS := 8
const DEPOSIT_MAX_FIRMS := 4
const EXP_UTIL_BP := 8000
const EXP_SHORT_BP := 300
const RECAP_SHORT_BP := 2000         # owners refinance a producer in distress whose good is >= 20 % short ...
const RECAP_MARGIN_BP := 1000        # ... and sells >= 10 % over its unit cost (L2b stand-in _recap, lead decision C)
const RECAP_DAYS := 20               # equity for 20 days of its payroll, at most a quarter of the pool left per firm
const EXP_MARGIN_BP := 3000
const VACANT_PRICE_BP := 5000
const DEPREC_Q_BP := 250             # = firms.DEPREC_Q_BP
const CREW_SPREAD_D := 6             # crew backlog (builder-hours) / 6 = builder-hours a day a builder could sell
const STOCK_SPREAD_D := 30           # input on offer (a stock, not a flow) counts as offer / 30 units a day an entrant could buy
const STAFF_GATE_BP := 7500         # a sector whose producers fill under 75 % of their posts gets no entrant (blocked 3; not a food in short supply: meal_short)
const BOOK_MAX_D := 30               # builders booked more than 30 days ahead: few non-builders are founded (builders self-build)
const BOOKED_ENTRIES := 1            # ... one entrant a quarter besides builders

var last_q := -1
var gap := PackedInt64Array()        # per sector, units/day, as of the last quarter
var roi := PackedInt64Array()        # per sector, expected after-tax return bp (0 = not evaluated)
var blocked := PackedInt64Array()    # per sector, 1 = input-blocked, 3 = its
                                     # producers cannot staff their posts (a new firm would only bid for the same workers)
var hurdle := 0
var born := 0                        # firms founded (new builds)
var bought := 0                      # vacant assets bought back
var expanded := 0                    # expansions started
var no_site := 0                     # entries skipped: zoned land full / no deposit
var booked := 0                      # quarters in which the builders' order book held back every non-builder entry

var _sec_of := PackedInt64Array()    # good -> first sector making it, -1
var _cg := -1                        # "constr" good
var _capx := PackedInt64Array()     # this quarter: founding capex per sector x level, filled on first use (0 = not yet)
var _crew_px := 0                    # this quarter: crews' cost per builder-hour while crews build (0 = none)
var _in_units := PackedInt64Array()  # per sector, this quarter: output a day an entrant's inputs allow (spare input)
var _wtp := PackedInt64Array()       # per good, this quarter: what the downstream gap could pay a unit (derived demand)
var _unstaffed := PackedInt64Array() # per sector, this quarter: 1 = its producers fill under STAFF_GATE_BP of their posts
var _est := PackedInt64Array()       # lane fs-econ-4 #3: charter_round's unmet demand estimate for _scan (synchronous, never saved)
var _at_charter := false              # lane fs-econ-4 #3: charter_round's scan (synchronous, never saved): no staffing gate
# The quarter's work runs as a pipeline, one stage per hour in slot 0 (hour()), so no tick carries it all (one call at the
# quarter end was ~1000 us): 1 = scan due (gaps, blocks, hurdle), 2 = founding rounds (one entrant a round), 3 = the
# expansion scan, 4 = expansions (EXP_PER_HOUR an hour). Its state is saved (to_dict "run") while it runs.
const EXP_PER_HOUR := 2
var _st := 0
var _left := PackedInt64Array()      # per sector: the gap left after this quarter's entrants (and expansions)
var _prod_n := PackedInt64Array()    # per sector: producing firms at the scan
var _build_n := PackedInt64Array()   # per sector: firms being built (+ this quarter's entrants)
var _drv := PackedInt64Array()       # per sector: 1 = its good has unmet demand at the scan (a shortage-driven entry)
var _wmx := PackedInt64Array()       # per sector: payroll mix at the scan
var _chosen := PackedInt64Array()    # per sector: entrants this quarter (MAX_PER_SECTOR = closed)
var _pool := 0                       # owners' equity left to invest this quarter
var _tax := 0                        # profit tax bp at the scan
var _ent := 0                        # entrants founded this quarter
var _guard := 0                      # founding rounds run
var _cand := PackedInt64Array()      # expansion candidates, best first: fid, serial, fid, serial ...
var _ci := 0                         # next candidate (pairs index)
var _done := 0                       # expansions started this quarter
var _capx_d := -1                    # day _capx was filled (prices and wages move only at day ends)
var _rnd := 0                        # founding round (a sector gets its n-th entrant only in round n)
var _others := 0                     # non-builder entrants this quarter (BOOKED_ENTRIES while the builders are booked)
var _bk := 0                         # 1 = the builders' book is over BOOK_MAX_D days at the scan
var _bsi := -1                       # builder sector
var _pipe := PackedInt64Array()      # per sector: capacity in the pipeline (+ this quarter's entrants)
var _idle := PackedInt64Array()      # per sector: idle producer capacity at the scan
# space-open Q: what a quarter leaves for the next one when a good trade had no money (_keep). Saved only while set.
static var KEEP := 0                 # trial switch of tools/qa/space_chain.gd: 1 = keep the money, 2 = first in line, 3 = both
var _kept := 0                       # owners' equity not used last quarter, for this quarter's pool
var _wait := -1                      # sector turned away for want of money alone: founded first in the next quarter

func reset() -> void:
	var ns := DE.SECTORS.size()
	last_q = -1
	gap = F.zeros(ns)
	roi = F.zeros(ns)
	blocked = F.zeros(ns)
	hurdle = 0
	born = 0
	bought = 0
	expanded = 0
	no_site = 0
	booked = 0
	_st = 0
	_kept = 0
	_wait = -1
	_clear_run()
	_capx_d = -1
	_cg = DE.good("constr")
	if _sec_of.is_empty():
		_sec_of = F.filled(DE.G, -1)
		for si in ns:
			var g := DE.good(String(DE.SECTORS[si].out))
			if g >= 0 and _sec_of[g] < 0:
				_sec_of[g] = si

## The working numbers of a quarter (what to_dict saves under "run") back to nothing. They are not saved while no work
## runs, so a new quarter must not start with the last one's: a game joined or loaded in between does not have them, and
## the players' checksums would differ until the scan has replaced them (_cand, _ci, _done: until the expansion scan).
func _clear_run() -> void:
	_crew_px = 0
	_in_units = PackedInt64Array()
	_wtp = PackedInt64Array()
	_unstaffed = PackedInt64Array()
	_pipe = PackedInt64Array()
	_idle = PackedInt64Array()
	_rnd = 0
	_others = 0
	_bk = 0
	_bsi = -1
	_left = PackedInt64Array()
	_prod_n = PackedInt64Array()
	_build_n = PackedInt64Array()
	_drv = PackedInt64Array()
	_wmx = PackedInt64Array()
	_chosen = PackedInt64Array()
	_pool = 0
	_tax = 0
	_ent = 0
	_guard = 0
	_cand = PackedInt64Array()
	_ci = 0
	_done = 0

## Slot 5 at quarter end: starts the quarter's entry pipeline (its stages run in the next hours, hour()).
func quarter(q: int) -> void:
	var e = econ()
	# Lane fs-econ (qa-1216 #6): a citizens town's charter hands over working firms, prices and wages, so its first
	# entry round runs at the first quarter's end (day 3), not the second (day 6): waiting left 17-25 % unemployed and
	# 0 firms founded for the first six days.
	if q < ENTRY_FIRST_Q and e.cit_hand.is_empty():
		return
	while _st != 0:        # last quarter's pipeline still running (it ends hours after it starts): finish it first
		_step(e)
	last_q = q
	_clear_run()
	_st = 1

## Lane fs-econ-4 #3 (Owen: firms "open on charter day"): a citizens town's charter runs its first entry scan at once,
## so the founding rounds start in the charter's first hours, not at the end of day 3. The market's demand and shortage
## EMAs start from zero at the charter, so this one scan works on an estimate of unmet demand (charter_unmet): the
## households' needs a day (tiers 1-3, meals at the cheapest goods per meal first, as households buy them) less what the
## town can supply a day. The rest of the pipeline (hurdle, funding, sites, input blocks, the staffing gate) is the
## quarterly one, except the staffing gate: at signing no firm has hired yet (the labour market first matches in the
## charter's first hour), so every sector with firms would read as understaffed (blocked 3) and only empty sectors could
## take an entrant. The quarter-end rounds then run as before on the market's own numbers.
func charter_round(e) -> void:
	while _st != 0:
		_step(e)
	_clear_run()
	_at_charter = true
	_est = charter_unmet(e)
	_scan(e)
	_at_charter = false
	_est = PackedInt64Array()

## Unmet household demand a day per good at the charter (units): needs (tiers 1-3) for the whole population less the
## supply a day = producing firms' capacity x their staffing + stock on offer / STOCK_SPREAD_D (as _inputs counts a
## stock). Meals: the goods in the households' order (cheapest per meal first) each cover what they can supply; the
## meals left are wanted as the cheapest good. Deterministic: integer maths on the charter state only.
func charter_unmet(e) -> PackedInt64Array:
	var fm = e.firms
	var m = e.market
	var hh = e.households
	var sup := F.zeros(DE.G)
	for fid in fm.n:
		var st: int = fm.status[fid]
		if st != DE.FS_ACTIVE and st != DE.FS_DISTRESS:
			continue
		var si: int = fm.kind[fid]
		# At signing the firms have not hired yet (workers 0): they count at their full posts (the town's jobless fill them in
		# the first hours), so the estimate is only what the families' workplaces cannot make even when fully staffed.
		sup[fm.s_g[si]] += fm.cap_units(si, fm.level[fid])
	for g in DE.G:
		sup[g] += m.supply(g) / STOCK_SPREAD_D
	var out := F.zeros(DE.G)
	var pop: int = hh.pop_total()
	for row in DE.NEEDS:
		if int(row.tier) > 3:
			continue
		var want: int = pop * int(row.per_cap_mu) / 1000
		if bool(row.meals):
			var ord: PackedInt64Array = hh._meal_order(m)
			for k in ord:
				want -= mini(want, sup[hh._meal_g[k]] * hh._meal_v[k])
			var k0: int = ord[0]
			out[hh._meal_g[k0]] += (want + hh._meal_v[k0] - 1) / hh._meal_v[k0]
		else:
			var g := DE.good(String(row.goods[0]))
			out[g] += maxi(0, want - sup[g])
	return out

## Slot 0 every hour (interim: called from firms.refresh_capacity): one stage of the entry pipeline, if one is running.
## Timing: the scan reads the state of the first hour after the quarter end (was: the quarter-end hour, before its day
## end), the founding rounds run one an hour from the second hour, then the expansion scan, then EXP_PER_HOUR
## expansions an hour (a quarter's work ends within about 3 + MAX_ENTRIES + MAX_EXPANSIONS / 2 hours).
func hour(_h: int) -> void:
	if _st != 0:
		_step(econ())

func _step(e) -> void:
	match _st:
		1:
			_scan(e)
		2:
			_round(e)
		3:
			_exp_scan(e)
		_:
			_exp_run(e)

## Lane econ-food: g is something people eat and the shops run SHORT_SEEN_BP or more short of it. The staffing gate then
## does not hold its founders back: it never held back the first firm of a new sector, so in a town short of hands and of
## food (seed 7) workshops, builders and taverns were founded and took the free hands while no forager was, for as long
## as the foragers there could not fill 75 % of their posts.
## The same holds for what such a food is made of while that is short too (flour for bread, wheat for flour).
static func meal_short(e, g: int) -> bool:
	if e.market.short_bp[g] < SHORT_SEEN_BP:
		return false
	if e.households._meal_g.has(g):
		return true
	var fm = e.firms
	for si in fm.s_g.size():
		for k in fm.s_nin[si]:
			if fm.s_in_g[si * DE.MAX_INPUTS + k] == g and meal_short(e, fm.s_g[si]):
				return true
	return false

## Stage 1: pipeline, gaps, input blocks, the builders' book, spare input, hurdle, the owners' pool.
func _scan(e) -> void:
	var fm = e.firms
	var m = e.market
	var ns := DE.SECTORS.size()
	# Capacity in the pipeline, producers and their idle capacity per sector.
	var pipe := F.zeros(ns)
	var prod_n := F.zeros(ns)
	var build_n := F.zeros(ns)
	var idle := F.zeros(ns)
	var wk := F.zeros(ns)
	var wn := F.zeros(ns)
	var f_st: PackedInt64Array = fm.status
	var f_kind: PackedInt64Array = fm.kind
	var f_proj: PackedInt64Array = fm.proj
	for fid in fm.n:
		var st: int = f_st[fid]
		var si: int = f_kind[fid]
		if st == DE.FS_BUILDING and f_proj[fid] >= 0:
			pipe[si] += fm.cap_units(si, fm.proj_lvl[fid])
			build_n[si] += 1
		elif st == DE.FS_ACTIVE or st == DE.FS_DISTRESS or st == DE.FS_MOTHBALL:
			prod_n[si] += 1
			idle[si] += maxi(0, fm.posts(fid) * fm.s_upd[si] - fm.rate_mu[fid] * DE.HOURS_PER_DAY / 1000)
			if st != DE.FS_MOTHBALL:
				for c in DE.WORK_CLS:
					wk[si] += fm.workers_c[fid * DE.CLS_COUNT + c]
					wn[si] += fm.want_c[fid * DE.CLS_COUNT + c]
			if f_proj[fid] >= 0:
				pipe[si] += fm.cap_units(si, fm.proj_lvl[fid]) - fm.cap_units(si, fm.level[fid])
	hurdle = e.bank.rate_bp() + SPREAD_BP + (DE.BP - e.bank.credit_cond_bp()) / 10 + RISK_PREMIUM_BP 		+ F.hash_range(e.world_seed, fm.next_serial, DE.NS_FIRM_RISK, -RISK_SHIFT_BP, RISK_SHIFT_BP)
	# Per quarter: founding capex per sector and level (1..LEVEL_MAX_NEW; computed when first needed: prices do not
	# move during this call), payroll mix per sector.
	_capx = F.zeros(ns * 4)
	_capx_d = e.h / DE.HOURS_PER_DAY
	var wmx := F.zeros(ns)
	for si in ns:
		wmx[si] = _wage_mix(e, si)
	# Gaps: unmet demand plus downstream input demand, minus the pipeline (reverse chain order).
	var unmet := F.zeros(DE.G)
	for g in DE.G:
		var dsum := 0
		for k in DE.CAT_COUNT:
			dsum += m.dem_cat[g * DE.CAT_COUNT + k]
		unmet[g] = _est[g] if _est.size() == DE.G else dsum * m.short_bp[g] / DE.BP
	# Work the in-house crews are doing is latent demand for a builder firm (spread over CREW_DAYS).
	var cg := DE.good("constr")
	var backlog: int = e.construction.crew_backlog_h()
	unmet[cg] += backlog / CREW_SPREAD_D
	_crew_px = 0
	if backlog > 0:
		_crew_px = _wage_mix(e, _sec_of[cg]) * int(fm.CREW_WAGE_BP) / DE.BP / maxi(1, int(e.construction.CREW_H_PER_DAY))
	var derived := F.zeros(DE.G)
	_wtp = F.zeros(DE.G)
	var order := DE.chain_order()
	for i in range(order.size() - 1, -1, -1):
		var g: int = order[i]
		var si: int = _sec_of[g]
		if si < 0:
			continue
		var gp: int = unmet[g] + derived[g] - pipe[si] * PIPELINE_SEEN_BP / DE.BP
		gap[si] = gp
		if gp > 0:
			for k in fm.s_nin[si]:
				var gi: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
				derived[gi] += gp * fm.s_in_mu[si * DE.MAX_INPUTS + k] / 1000
			_pass_wtp(e, si, g, wmx[si], prod_n, build_n)
	blocked = F.zeros(ns)
	_unstaffed = F.zeros(ns)
	for si in ns:
		if wn[si] > 0 and wk[si] * DE.BP < wn[si] * STAFF_GATE_BP and not _at_charter and not meal_short(e, fm.s_g[si]):
			_unstaffed[si] = 1
	# The builders' order book: founding into a queue of months only ties the owners' money up in a stalled site (and
	# the founder gives up after construction.QUEUE_D days). Builders themselves self-build; with no builder firm yet
	# every founding project gets an in-house crew, so nothing waits.
	var bsi: int = _sec_of[cg]
	var bk := false
	if bsi >= 0 and fm.active_in(bsi) > 0:
		var book_d: int = e.construction.queue_h() / maxi(1, fm.sector_rate_h(bsi) * DE.HOURS_PER_DAY)
		if book_d > BOOK_MAX_D:
			bk = true
			booked += 1
	_inputs(e, pipe, idle, prod_n, build_n, bk, bsi)
	var tax_bp: int = int(e.gov.tax_bp("profit", -1))
	var pool: int = F.mulbp(maxi(0, e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)), INVEST_SHARE_BP)
	_left = gap.duplicate()
	_chosen = F.zeros(ns)
	for si in ns:
		roi[si] = 0
	# Per quarter: payroll mix and shortage flag per sector (founding capex per sector and level: _capx, filled when
	# _eval first needs it, kept for the day). The founding rounds run one an hour (_round) on this scan's state.
	_wmx = wmx
	_drv = F.zeros(ns)
	for si in ns:
		_drv[si] = 1 if unmet[fm.s_g[si]] > 0 else 0
	_prod_n = prod_n
	_build_n = build_n
	_pipe = pipe
	_idle = idle
	_bk = 1 if bk else 0
	_bsi = bsi
	_pool = pool + _kept
	_kept = 0
	_tax = tax_bp
	_ent = 0
	_others = 0
	_rnd = 0
	_guard = 0
	_st = 2

## The founding capex cache holds for one day (prices move at day ends); a fresh one after a load (same prices).
func _capx_today(e) -> void:
	var d: int = e.h / DE.HOURS_PER_DAY
	if _capx_d != d or _capx.size() != DE.SECTORS.size() * 4:
		_capx = F.zeros(DE.SECTORS.size() * 4)
		_capx_d = d

## Stage 2, one round step an hour. Rounds: every sector with a positive score gets its first entrant (best score first)
## before any sector gets a second, so a capital-heavy sector (housing) is not crowded out by labour-heavy ones whose
## 50 % markup on wages scores higher. A step either founds one entrant (or closes a sector: no site, no money) or, when
## no sector scores above 0 in this round, opens the next round (the next hour).
func _round(e) -> void:
	var fm = e.firms
	var ns := DE.SECTORS.size()
	if _ent >= MAX_ENTRIES or _guard >= ns * MAX_PER_SECTOR:
		_st = 3
		return
	_capx_today(e)
	_guard += 1
	var best := -1
	var best_ev := PackedInt64Array()
	var ho = e.host()
	var ask: bool = ho != null and ho.has_method("econ_may_found")
	for si in ns:
		if _chosen[si] > _rnd or _chosen[si] >= MAX_PER_SECTOR or blocked[si] != 0:
			continue
		if ask and not ho.econ_may_found(String(DE.SECTORS[si].kind)):   # space-open: the town builds these itself
			continue
		if _bk != 0 and si != _bsi and _others >= BOOKED_ENTRIES:
			continue
		var ev := _eval(e, si, _left[si], _prod_n[si], _pool, _tax, _drv[si] != 0, _wmx[si])
		if ev.is_empty():
			continue
		if roi[si] == 0:
			roi[si] = ev[6]
		if si == _wait and _rnd == 0 and ev[0] > 0:    # it stood first in line when the money ran out
			best = si
			best_ev = ev
			break
		if best < 0 or ev[0] > best_ev[0]:
			best = si
			best_ev = ev
	if best < 0 or best_ev[0] <= 0:
		if _rnd + 1 < MAX_PER_SECTOR:
			_rnd += 1
		else:
			_st = 3
		return
	var cellk := _site(e, best, _prod_n[best] + _build_n[best])
	if cellk == -2:
		_chosen[best] = MAX_PER_SECTOR
		no_site += 1
	else:
		var used := _enter(e, best, best_ev, cellk, _pool)
		if used <= 0:
			_chosen[best] = MAX_PER_SECTOR
		else:
			_pool -= used
			_left[best] -= fm.cap_units(best, int(best_ev[1])) * PIPELINE_SEEN_BP / DE.BP
			_chosen[best] += 1
			_build_n[best] += 1
			_ent += 1
			if best != _bsi:
				_others += 1
			# The new firm's capacity is input its downstream can count on: unblock it this quarter.
			_pipe[best] += fm.cap_units(best, int(best_ev[1]))
			_inputs(e, _pipe, _idle, _prod_n, _build_n, _bk != 0, _bsi)
	if _ent >= MAX_ENTRIES or _guard >= ns * MAX_PER_SECTOR:
		_st = 3

## space-open Q: the quarter's foundings are over. The trade with the best score that got no company only because its
## owners' share is more than what is left stands first in line next quarter, and what is left waits with it (always less
## than that share, so nothing piles up). No such trade: nothing is kept.
func _keep(e) -> void:
	_kept = 0
	_wait = -1
	if KEEP == 0:
		return
	_capx_today(e)
	var ho = e.host()
	var ask: bool = ho != null and ho.has_method("econ_may_found")
	var top := 0
	var share := 0
	for si in DE.SECTORS.size():
		if _chosen[si] > 0 or blocked[si] != 0 or (ask and not ho.econ_may_found(String(DE.SECTORS[si].kind))):
			continue
		var ev := _eval(e, si, _left[si], _prod_n[si], 1 << 60, _tax, _drv[si] != 0, _wmx[si])
		if ev.is_empty() or ev[0] <= top or ev[3] - ev[4] <= _pool:
			continue
		top = ev[0]
		share = ev[3] - ev[4]
		_wait = si
	if KEEP & 1 != 0:
		_kept = clampi(_pool, 0, share)
	if KEEP & 2 == 0:
		_wait = -1

## Owners refinance producers in distress whose price covers cost (lead decision C, from L2b's stand-in _recap): the
## good is RECAP_SHORT_BP short and sells RECAP_MARGIN_BP over the firm's unit cost, so it lacks cash, not customers.
## Owners put in equity for RECAP_DAYS of its payroll (EQUITY_IN, cause SHORTAGE) from this quarter's pool, at most a
## quarter of what is left per firm (firm id order). Without it such a firm went bankrupt after GRACE_DAYS and its good
## stayed short until an entrant bought the vacant site. Returns the equity used.
func _recaps(e, pool: int) -> int:
	var fm = e.firms
	var m = e.market
	var lg = e.ledger
	var used := 0
	for fid in fm.n:
		if pool - used <= 0:
			break
		if fm.status[fid] != DE.FS_DISTRESS or fm.vc_unit[fid] <= 0:
			continue
		var si: int = fm.kind[fid]
		var g: int = DE.good(String(DE.SECTORS[si].out))
		if m.short_bp[g] < RECAP_SHORT_BP or m.prices[g] * DE.BP < fm.vc_unit[fid] * (DE.BP + RECAP_MARGIN_BP):
			continue
		var acct: int = DE.ACC_FIRM + fid
		var amt: int = mini(maxi(1, fm.pay_d[fid]) * RECAP_DAYS - lg.bal(acct), (pool - used) / 4)
		if amt <= 0:
			continue
		lg.transfer(DE.ACC_HH + DE.Cls.OWN, acct, amt, DE.Tag.EQUITY_IN, DE.Cause.SHORTAGE)
		fm.note_capital(fid, amt)
		used += amt
	return used

## Input availability per sector (blocked: 1 = an input nobody makes, sells or builds; 3 = its producers are
## understaffed; builders booked beyond BOOK_MAX_D days limit the quarter to BOOKED_ENTRIES non-builders) and _in_units: the output a day an entrant's spare input allows.
## Spare input = the unsold flow (supply EMA over sales EMA), idle producer capacity, the pipeline (PIPELINE_SEEN_BP)
## and a stock on offer spread over STOCK_SPREAD_D days.
func _inputs(e, pipe: PackedInt64Array, idle: PackedInt64Array, prod_n: PackedInt64Array, build_n: PackedInt64Array,
		bk: bool, bsi: int) -> void:
	var fm = e.firms
	var m = e.market
	var ns := DE.SECTORS.size()
	_in_units = F.filled(ns, 1 << 40)
	for si in ns:
		var ib := false
		for k in fm.s_nin[si]:
			var gi: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
			var sj: int = _sec_of[gi]
			var makers: int = (prod_n[sj] + build_n[sj]) if sj >= 0 else 0
			if m.supply(gi) == 0 and m.sales_ema[gi] == 0 and makers == 0:
				ib = true
			var spare: int = m.supply(gi) / STOCK_SPREAD_D + maxi(0, m.supply_ema[gi] - m.sales_ema[gi])
			if sj >= 0:
				spare += pipe[sj] * PIPELINE_SEEN_BP / DE.BP + idle[sj]
			_in_units[si] = mini(_in_units[si], spare * 1000 / maxi(1, fm.s_in_mu[si * DE.MAX_INPUTS + k]))
		blocked[si] = 1 if ib else (3 if _unstaffed[si] != 0 else 0)

## Derived demand (model 7.1): what sector si (making good g, its gap open) could pay per unit of each input and still
## cover its wages, its other inputs at market and its capital charge (depreciation + the hurdle on a level-1 build):
## its own price is the market's, or what its downstream could pay for it (reverse chain order: finals first).
func _pass_wtp(e, si: int, g: int, wmix: int, prod_n: PackedInt64Array, build_n: PackedInt64Array) -> void:
	var fm = e.firms
	var m = e.market
	var nin: int = fm.s_nin[si]
	if nin == 0:
		return
	var p_d: int = maxi(m.prices[g], _wtp[g])
	var cap_u_d: int = maxi(1, fm.cap_units(si, 1) * DE.YEAR_DAYS)
	var capex: int = _capx[si * 4 + 1]
	if capex == 0:
		capex = maxi(1, e.construction.cost_estimate(String(DE.SECTORS[si].kind), 1))
		_capx[si * 4 + 1] = capex
	var rest: int = p_d - wmix / maxi(1, fm.s_upd[si]) - capex * (4 * fm.dep_q_bp(si) + maxi(0, hurdle)) / DE.BP / cap_u_d
	for k in nin:
		rest -= m.prices[fm.s_in_g[si * DE.MAX_INPUTS + k]] * fm.s_in_mu[si * DE.MAX_INPUTS + k] / 1000
	# A two-input maker (smelter, workshop, atelier) pays for one input only when the other is made or sold: no wtp
	# for parts while nobody makes cloth (the atelier could not run on parts alone).
	var miss := -1
	for k in nin:
		var gi: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
		var sj: int = _sec_of[gi]
		if m.supply(gi) == 0 and m.sales_ema[gi] == 0 and (sj < 0 or prod_n[sj] + build_n[sj] == 0):
			if miss >= 0:
				return
			miss = k
	for k in nin:
		if miss >= 0 and k != miss:
			continue
		var j := si * DE.MAX_INPUTS + k
		var gi: int = fm.s_in_g[j]
		var mu: int = maxi(1, fm.s_in_mu[j])
		var w: int = (rest + m.prices[gi] * mu / 1000) * 1000 / mu
		if w > _wtp[gi]:
			_wtp[gi] = w

## Expected after-tax return of an entrant in sector si: [score, level, capex, total, loan, cause, roi] or [].
func _eval(e, si: int, gp: int, nprod: int, pool: int, tax_bp: int, unmet_driven: bool, wmix: int) -> PackedInt64Array:
	var fm = e.firms
	var m = e.market
	var g: int = fm.s_g[si]
	var price: int = m.prices[g]
	if _crew_px > price and g == _cg:
		price = _crew_px
	if not _wtp.is_empty() and _wtp[g] > price:
		price = _wtp[g]
	var vc: int = wmix / maxi(1, fm.s_upd[si])
	for k in fm.s_nin[si]:
		vc += m.prices[fm.s_in_g[si * DE.MAX_INPUTS + k]] * fm.s_in_mu[si * DE.MAX_INPUTS + k] / 1000
	# A market short of supply bids its price up (model 4.1: up to the price guard over the unit cost anchor): the
	# founder expects the capped price, not the price of a market that has not caught up with its shortage yet.
	var short_seen: bool = gp > 0 and m.short_bp[g] >= SHORT_SEEN_BP
	if price <= vc and not short_seen:
		return PackedInt64Array()
	var steal := gp <= 0
	if steal and price * DE.BP <= vc * STEAL_BP:
		return PackedInt64Array()
	var top_new: int = _host_lv_max(e, si)
	for lvl in range(LEVEL_MAX_NEW, 0, -1):
		if lvl > top_new:
			continue
		var cap_u: int = fm.cap_units(si, lvl)
		if not steal and lvl > 1 and cap_u * LEVEL_FILL_BP / DE.BP > mini(gp, _in_units[si] if not _in_units.is_empty() else gp):
			continue
		var units: int = mini(cap_u, m.sales_ema[g] / (nprod + 2)) if steal else mini(gp, cap_u)
		if not _in_units.is_empty():
			units = mini(units, _in_units[si])
		if units <= 0:
			continue
		var capex: int = _capx[si * 4 + lvl]
		if capex == 0:
			capex = maxi(1, e.construction.cost_estimate(String(DE.SECTORS[si].kind), lvl))
			_capx[si * 4 + lvl] = capex
		# Expected price: at most the full unit cost x 1.5, the capital charge included (depreciation + the hurdle on
		# the capex per unit): a capital-heavy sector (housing: one caretaker, a building's worth of capex) is priced
		# by its capital, not by a markup on its wages.
		var cap_u_d: int = cap_u * DE.YEAR_DAYS
		var dq: int = fm.dep_q_bp(si)
		var hs: int = hurdle - (RISK_LOW_BP if String(DE.SECTORS[si].kind) in RISK_LOW_KINDS else 0)
		var full: int = vc + capex * (4 * dq + maxi(0, hs)) / DE.BP / maxi(1, cap_u_d)
		var p_exp: int = full * P_EXP_CAP_BP / DE.BP
		if short_seen:
			p_exp = mini(p_exp, F.mulbp(m.ref_cost[g], DE.GUARD_HI_BP))
		var margin: int = (p_exp if short_seen else mini(price, p_exp)) - vc
		if margin <= 0:
			continue
		var total: int = capex + fm.jobs_at(si, lvl) * wmix * PAYROLL_DAYS
		var loan: int = mini(e.bank.project_limit(capex), total * LOAN_SHARE_BP / DE.BP)
		if total - loan > pool:
			continue
		var profit_d: int = units * margin - capex * dq / DE.BP / DE.QUARTER_DAYS
		var r: int = profit_d * DE.YEAR_DAYS * DE.BP / capex * (DE.BP - tax_bp) / DE.BP
		var cz: int = DE.Cause.SHORTAGE if unmet_driven and not steal else DE.Cause.DEMAND_UP
		return PackedInt64Array([r - hs, lvl, capex, total, loan, cz, r])
	return PackedInt64Array()

func _wage_mix(e, si: int) -> int:
	var w := 0
	for c in DE.WORK_CLS:
		w += e.firms.s_cls[si * DE.WORK_CLS + c] * e.labor.wage(c) / DE.BP
	return w

## A site for a sector-si entrant: a cell, -1 (abstract) or -2 (none available: skip).
func _site(e, si: int, makers: int) -> int:
	if bool(DE.SECTORS[si].deposit):
		var ho = e.host()
		if ho != null and ho.has_method("econ_deposit_sites"):
			var sites: Array = ho.econ_deposit_sites(String(DE.SECTORS[si].kind))
			var best := -1
			for c in sites:
				var k := int(c)
				if k >= 0 and not e.zoning.is_claimed(k) and (best < 0 or k < best):
					best = k
			return best if best >= 0 else -2
		if makers >= DEPOSIT_MAX_FIRMS:
			return -2
	return e.zoning.pick_site(si)

## Found (or buy back a vacant asset of) sector si. Returns the owners' equity used (0 = nothing happened).
func _enter(e, si: int, ev: PackedInt64Array, cellk: int, pool: int) -> int:
	var fm = e.firms
	var lg = e.ledger
	var kind_s := String(DE.SECTORS[si].kind)
	var cause: int = int(ev[5])
	var own := DE.ACC_HH + DE.Cls.OWN
	for i in fm.vacant.size():
		var a: Array = fm.vacant[i]
		if int(a[0]) != si:
			continue
		var lv := int(a[2])
		var at = e.host()
		if at != null and at.has_method("lot_waits") and at.lot_waits(int(a[1])):
			continue                     # rel-fix-net 4: a hero stands on that empty lot: not this time
		var price: int = e.construction.cost_estimate(kind_s, lv) * VACANT_PRICE_BP / DE.BP
		var total: int = price + fm.jobs_at(si, lv) * _wage_mix(e, si) * PAYROLL_DAYS
		var loan: int = mini(e.bank.project_limit(price), total * LOAN_SHARE_BP / DE.BP)
		var eq: int = total - loan
		if eq > pool:
			break
		var fid: int = fm.create(kind_s, int(a[1]), own)
		if fid < 0:
			return 0
		fm.vacant.remove_at(i)
		var acct := DE.ACC_FIRM + fid
		lg.transfer(own, acct, eq, DE.Tag.EQUITY_IN, cause)
		fm.note_capex(fid, price)
		e.bank.lend_to(acct, loan, cause)
		lg.pay_upto(acct, DE.ACC_BANK, price, DE.Tag.CAPEX, cause)
		fm.activate(fid, lv)
		# v0.2.4 LV-C: the empty building on the map is let again (its abandoned mark goes, the new firm owns it).
		var ho = e.host()
		if int(a[1]) >= 0 and ho != null and ho.has_method("econ_place"):
			ho.econ_place(DE.level_kind(si), int(a[1]), acct, lv)
		e.news.log(DE.NewsKind.FIRM_OPEN, fid, cause, 0, si, lv)
		bought += 1
		return maxi(1, eq)
	var lvl: int = int(ev[1])
	var fid2: int = fm.create(kind_s, cellk, own)
	if fid2 < 0:
		return 0
	var acct2 := DE.ACC_FIRM + fid2
	if cellk >= 0:
		e.zoning.claim(cellk)
	var eq2: int = int(ev[3]) - int(ev[4])
	lg.transfer(own, acct2, eq2, DE.Tag.EQUITY_IN, cause)
	var pid: int = e.construction.post(acct2, kind_s, cellk, e.construction.work_hours_for(kind_s, lvl),
		e.construction.materials_for(kind_s, lvl), lvl)
	fm.start_project(fid2, pid, lvl, cause, int(ev[2]))
	var got2: int = e.bank.lend_to(acct2, int(ev[4]), cause)
	if got2 < int(ev[4]):
		# The bank gave less than the pre-check: the owners top up what they can.
		var extra: int = mini(int(ev[4]) - got2, maxi(0, pool - eq2))
		if extra > 0:
			lg.transfer(own, acct2, extra, DE.Tag.EQUITY_IN, cause)
			fm.note_capital(fid2, extra)
			eq2 += extra
	e.news.log(DE.NewsKind.FIRM_OPEN, fid2, cause, 0, si, lvl)
	born += 1
	return maxi(1, eq2)

## v0.2.4 LV-C: the highest level research lets a sector-si building stand at on the map (host.econ_level_max of its
## level kind); sectors with no level ladder, or a host without the hook, keep the economy's own DE.level_max.
func _host_lv_max(e, si: int, col = null) -> int:
	var top: int = e.firms.s_lvmax[si]
	var lk := DE.level_kind(si)
	var ho = col if col != null else e.host()
	if ho == null or not Levels.has_levels(lk) or not ho.has_method("econ_level_max"):
		return top
	return clampi(int(ho.econ_level_max(lk)), 1, top)

## _grow_gate's "no" for a building without room for the bigger lot. Below 0 = no news story (the panel says it).
const NO_ROOM := -2

## v0.2.4 LV-C: may firm fid's building grow lv -> lv + 1? 0 = yes; -1 = no, quietly (research has not unlocked the
## level, or the building is burning / locked), NO_ROOM the same; else the cause the news gives (no road, no power, few
## services, or a lot whose desirability is under the level's need: low land value).
## col: the colony to ask, for a reader between ticks (why_not), when e.host() is null and the lot would go unasked.
func _grow_gate(e, fid: int, si: int, lv: int, col = null) -> int:
	if lv + 1 > _host_lv_max(e, si, col):
		return -1
	var ho = col if col != null else e.host()
	var cell: int = e.firms.site(fid)    # merge-cd: a charter firm grows its family's building
	if ho == null or cell < 0 or not Levels.has_levels(DE.level_kind(si)) or not ho.has_method("econ_desirability"):
		return 0
	var d: Dictionary = ho.econ_desirability(cell, DE.level_kind(si), lv + 1)
	match String(d.get("block", "")):
		"":
			pass
		"no_road":
			return DE.Cause.NO_ROAD
		"no_power", "low_power":
			return DE.Cause.NO_POWER
		"few_services":
			return DE.Cause.FEW_SERVICES
		"no_district":
			return DE.Cause.NO_DISTRICT
		_:
			return -1
	if int(d.get("score", 0)) < int(d.get("need", 0)):
		return DE.Cause.LOW_LAND_VALUE
	if ho.has_method("econ_lot_fits") and not ho.econ_lot_fits(cell, lv + 1):    # last: it walks the ground round the lot
		return NO_ROOM
	return 0

## The news of a firm held back at level lv: a = b = lv. Short of services: a = -(mask of the kinds it misses,
## LevelsGrowth.SVC_KINDS), so the story names them. Too little spare power: the record's mag = the load the step adds.
func _held_news(e, fid: int, si: int, cause: int, lv: int) -> void:
	var a := lv
	var mag := 0
	if cause == DE.Cause.FEW_SERVICES or cause == DE.Cause.NO_POWER:
		var d: Dictionary = e.host().econ_desirability(e.firms.site(fid), DE.level_kind(si), lv + 1)
		mag = int(d.get("add", 0))
		if int(d.get("miss", 0)) > 0:
			a = -int(d.miss)
	elif cause == DE.Cause.LOW_LAND_VALUE:   # firm-grow: mag = what would help (LevelsGrowth.help_mask)
		var kind := DE.level_kind(si)
		mag = LevelsGrowth.help_mask(kind, e.host().econ_desirability(e.firms.site(fid), kind, lv + 1).get("parts", []))
	e.news.log(DE.NewsKind.FIRM_EXPAND, fid, cause, mag, a, lv)

## The candidates start over the hours after the scan, and each start takes some of the grid's spare power: true (and
## the news says so) when none is left for this one, so it waits for the next quarter. (_exp_run asks only this of a
## company whose building is at the next level already; a real upgrade must pass the whole gate.)
func _power_gone(e, fid: int, si: int, lv: int) -> bool:
	if _grow_gate(e, fid, si, lv) != DE.Cause.NO_POWER:
		return false
	_held_news(e, fid, si, DE.Cause.NO_POWER, lv)
	return true

## Expansions: busy, profitable firms with room in their sector (or fat margins) add a level, funded by their cash
## above the reserve plus project finance. Best expected return first, at most MAX_EXPANSIONS a quarter.
## Stage 3: the candidates, best first (the next hours start them, _exp_run).
func _exp_scan(e) -> void:
	_pool -= _recaps(e, _pool)     # owners refinance producers in distress whose price covers cost (lead decision C)
	_keep(e)
	_catch_up(e)
	var left := _left
	var prod_n := _prod_n
	var tax_bp := _tax
	var fm = e.firms
	var m = e.market
	var lg = e.ledger
	var cand_s := PackedInt64Array()
	var cand_f := PackedInt64Array()
	var xcost := {}                  # si * 8 + level -> expansion capex (prices do not move during this call)
	# Local views of the firm / market arrays (read-only here; member lookups on another object cost per access).
	var f_st: PackedInt64Array = fm.status
	var f_proj: PackedInt64Array = fm.proj
	var f_lvl: PackedInt64Array = fm.level
	var f_dir: PackedInt64Array = fm.dir_kind
	var f_gov: PackedInt64Array = fm.gov_bp
	var f_age: PackedInt64Array = fm.age_d
	var f_util: PackedInt64Array = fm.util_ema
	var f_prof: PackedInt64Array = fm.profit_ema
	var f_kind: PackedInt64Array = fm.kind
	var f_vc: PackedInt64Array = fm.vc_unit
	var s_g: PackedInt64Array = fm.s_g
	var m_px: PackedInt64Array = m.prices
	var m_sh: PackedInt64Array = m.short_bp
	var lv_top: PackedInt64Array = fm.s_lvmax
	var dir_exp: int = fm.DIR_EXPAND
	var ctl_bp: int = fm.CONTROL_BP
	for fid in fm.n:
		if f_st[fid] != DE.FS_ACTIVE or f_proj[fid] >= 0 or f_lvl[fid] >= lv_top[f_kind[fid]]:
			continue
		# merge-cd: a charter firm in its grace with more workers than its level's posts grows its building whatever
		# its age, use or profit so far (it still needs the cash, and the lot must allow the level).
		var over: bool = fm.overstaffed(e.h, fid)
		var forced: bool = over or (f_dir[fid] == dir_exp and f_gov[fid] >= ctl_bp)
		if not over and (f_age[fid] < DE.QUARTER_DAYS or (not forced and (f_util[fid] < EXP_UTIL_BP or f_prof[fid] <= 0))):
			continue
		var si: int = f_kind[fid]
		var g: int = s_g[si]
		var price: int = m_px[g]
		var vc: int = maxi(1, f_vc[fid])
		var margin_bp: int = (price - vc) * DE.BP / vc
		if not forced and m_sh[g] <= EXP_SHORT_BP and margin_bp <= EXP_MARGIN_BP:
			continue
		var lv: int = f_lvl[fid]
		var extra: int = fm.cap_units(si, lv + 1) - fm.cap_units(si, lv)
		var units: int = mini(extra, left[si]) if left[si] > 0 else (mini(extra, m.sales_ema[g] / (prod_n[si] + 2)) if margin_bp > EXP_MARGIN_BP else 0)
		var xk := si * 8 + lv
		var capex: int = int(xcost.get(xk, 0))
		if capex == 0:
			capex = maxi(1, e.construction.expansion_cost(String(DE.SECTORS[si].kind), lv, lv + 1))
			xcost[xk] = capex
		var p_exp: int = mini(price, vc * P_EXP_CAP_BP / DE.BP)
		var profit_d: int = units * (p_exp - vc) - capex * fm.dep_q_bp(si) / DE.BP / DE.QUARTER_DAYS
		var r: int = profit_d * DE.YEAR_DAYS * DE.BP / capex * (DE.BP - tax_bp) / DE.BP
		var score: int = r - hurdle
		if forced:
			score = maxi(score, 1)
		if score <= 0:
			continue
		var free_cash: int = maxi(0, lg.bal(DE.ACC_FIRM + fid) - fm.reserve(fid))
		if free_cash + e.bank.project_limit(capex) < capex:
			continue
		if si == fm._house_si() and not fm.crowded(fid):
			continue            # v0.2.4 LV-C: a let grows only once every bed is taken
		var gz: int = _grow_gate(e, fid, si, lv)
		if gz != 0:
			if gz > 0:          # the scan runs once a quarter: one story per held-back firm per quarter
				_held_news(e, fid, si, gz, lv)
			continue
		# Insert sorted: best score first, ties to the lower fid (fids arrive ascending).
		var k := cand_s.size()
		while k > 0 and cand_s[k - 1] < score:
			k -= 1
		cand_s.insert(k, score)
		cand_f.insert(k, fid)
	_cand = PackedInt64Array()
	for fid in cand_f:
		_cand.append(fid)
		_cand.append(fm.serial_of(fid))
	_ci = 0
	_done = 0
	_st = 4 if not _cand.is_empty() else 0

## firm-grow: the rule that keeps firm fid's building at its level now, in the order _exp_scan asks them ("" = none, it
## may grow at the next quarter's scan). Reads only: for the building's panel and the probe. They ask between ticks, when
## the economy has no host, so they hand in their colony (col): without it the lot is not looked at.
func why_not(e, fid: int, col = null) -> String:
	var fm = e.firms
	var si: int = fm.kind[fid]
	var lv: int = fm.level[fid]
	if fm.status[fid] != DE.FS_ACTIVE:
		return "closed"
	if int(fm.proj[fid]) >= 0:
		return "building"
	if lv >= int(fm.s_lvmax[si]):
		return "top"
	var over: bool = fm.overstaffed(e.h, fid)
	var forced: bool = over or (int(fm.dir_kind[fid]) == fm.DIR_EXPAND and int(fm.gov_bp[fid]) >= fm.CONTROL_BP)
	if not over:
		if int(fm.age_d[fid]) < DE.QUARTER_DAYS:
			return "young"
		if not forced and int(fm.util_ema[fid]) < EXP_UTIL_BP:
			return "unused"
		if not forced and int(fm.profit_ema[fid]) <= 0:
			return "no_profit"
	var m = e.market
	var g: int = fm.s_g[si]
	var price: int = m.prices[g]
	var vc: int = maxi(1, int(fm.vc_unit[fid]))
	var margin_bp: int = (price - vc) * DE.BP / vc
	if not forced and int(m.short_bp[g]) <= EXP_SHORT_BP and margin_bp <= EXP_MARGIN_BP:
		return "no_demand"
	var capex: int = maxi(1, e.construction.expansion_cost(String(DE.SECTORS[si].kind), lv, lv + 1))
	# firm-grow-2: this quarter's sums (_left, _prod_n, _tax) count only while the quarter's work runs, stages 2 to 4: the
	# save has them then. After it, and before the next scan, a running game still holds the old ones and one that joined
	# from a save has none, and the two would give different reasons.
	if not forced and _st > 1 and si < _left.size() and si < _prod_n.size():
		var extra: int = fm.cap_units(si, lv + 1) - fm.cap_units(si, lv)
		var units: int = mini(extra, _left[si]) if _left[si] > 0 else (mini(extra, m.sales_ema[g] / (_prod_n[si] + 2)) if margin_bp > EXP_MARGIN_BP else 0)
		var p_exp: int = mini(price, vc * P_EXP_CAP_BP / DE.BP)
		var profit_d: int = units * (p_exp - vc) - capex * fm.dep_q_bp(si) / DE.BP / DE.QUARTER_DAYS
		if profit_d * DE.YEAR_DAYS * DE.BP / capex * (DE.BP - _tax) / DE.BP <= hurdle:
			return "low_return"
	if maxi(0, e.ledger.bal(DE.ACC_FIRM + fid) - fm.reserve(fid)) + e.bank.project_limit(capex) < capex:
		return "no_money"
	if si == fm._house_si() and not fm.crowded(fid):
		return "beds_free"
	var gz := _grow_gate(e, fid, si, lv, col)
	if gz == NO_ROOM:
		return "no_room"
	return "" if gz == 0 else ("locked" if gz < 0 else String(DE.CAUSE_IDS[gz]))

## Stage 4: up to EXP_PER_HOUR candidates an hour, best first, MAX_EXPANSIONS a quarter. A candidate that is no longer
## the same idle active firm (closed, its fid reused, a project started meanwhile) is passed over.
func _exp_run(e) -> void:
	var fm = e.firms
	var m = e.market
	var lg = e.ledger
	var tried := 0
	while _ci < _cand.size() and _done < MAX_EXPANSIONS and tried < EXP_PER_HOUR:
		var fid: int = _cand[_ci]
		var ser: int = _cand[_ci + 1]
		_ci += 2
		if fm.status_of(fid) != DE.FS_ACTIVE or fm.serial_of(fid) != ser or fm.proj[fid] >= 0:
			continue
		tried += 1
		var si: int = fm.kind[fid]
		var lv: int = fm.level[fid]
		var b = _site_building(e, fid)
		# firm-grow: somebody else's upgrade of its building began after the scan (the scan itself passes those over:
		# LevelsGrowth._block): the company does not start a second one.
		if b != null and b.has("up"):
			continue
		if b != null and Levels.lv(b) > lv:     # its building is that big already: nothing to build, nothing to pay
			if _power_gone(e, fid, si, lv):
				continue
			fm.raise_level(fid, lv + 1)
			_left[si] -= fm.cap_units(si, lv + 1) - fm.cap_units(si, lv)
			continue
		# firm-grow-2: the town went on since the scan (a road or a district erased, a service closed, the ground built
		# up): every rule of the gate is asked again before the company borrows or pays, and the news says which refused.
		var gz: int = _grow_gate(e, fid, si, lv)
		if gz != 0:
			if gz > 0:
				_held_news(e, fid, si, gz, lv)
			continue
		var kind_s := String(DE.SECTORS[si].kind)
		var capex: int = maxi(1, e.construction.expansion_cost(kind_s, lv, lv + 1))
		var acct := DE.ACC_FIRM + fid
		var need: int = capex - maxi(0, lg.bal(acct) - fm.reserve(fid))
		var cz: int = DE.Cause.SHORTAGE if m.short_bp[fm.s_g[si]] > EXP_SHORT_BP else DE.Cause.DEMAND_UP
		if need > 0 and e.bank.lend_to(acct, need, cz) < need:
			continue
		var pid: int = e.construction.post(acct, kind_s, fm.site(fid), e.construction.expansion_hours(kind_s, lv, lv + 1),
			e.construction.expansion_materials(kind_s, lv, lv + 1), lv + 1, true)
		fm.start_project(fid, pid, lv + 1, cz, capex)
		_left[si] -= fm.cap_units(si, lv + 1) - fm.cap_units(si, lv)
		expanded += 1
		_done += 1
	if _ci >= _cand.size() or _done >= MAX_EXPANSIONS:
		_st = 0
		_cand = PackedInt64Array()

## firm-grow-2: a company below the level of its own finished building goes to that level, free and without news. Saves from
## before the state's upgrades told the company hold such pairs, and at the building's top level the scan below would answer
## "locked" for ever. Done here and not at load: a joining game would do it and the host would not.
func _catch_up(e) -> void:
	var fm = e.firms
	for fid in fm.n:
		if fm.status[fid] != DE.FS_ACTIVE or fm.proj[fid] >= 0 or fm.level[fid] >= fm.s_lvmax[fm.kind[fid]]:
			continue
		var b = _site_building(e, fid)
		if b == null or not b.get("done", false) or Levels.lv(b) <= fm.level[fid] or LevelsGrowth.company_of(e, b) != fid:
			continue
		var si: int = fm.kind[fid]
		var lv: int = fm.level[fid]
		fm.raise_level(fid, Levels.lv(b))
		if si < _left.size():
			_left[si] -= fm.cap_units(si, fm.level[fid]) - fm.cap_units(si, lv)

## firm-grow: the building on the map the company works in, or null.
func _site_building(e, fid: int):
	var ho = e.host()
	return ho.econ_building_at(e.firms.site(fid)) if ho != null and ho.has_method("econ_building_at") else null

func to_dict() -> Dictionary:
	var d := {"last_q": last_q, "gap": F.unpack(gap), "roi": F.unpack(roi), "blocked": F.unpack(blocked),
		"hurdle": hurdle, "born": born, "bought": bought, "expanded": expanded, "no_site": no_site, "booked": booked}
	if _kept > 0:
		d["kept"] = _kept
	if _wait >= 0:
		d["wait"] = _wait
	if _st == 1:
		d["run"] = {"st": 1}      # the scan is due: no numbers yet (_clear_run)
	elif _st != 0:
		d["run"] = {"st": _st, "left": F.unpack(_left), "prod_n": F.unpack(_prod_n), "build_n": F.unpack(_build_n),
			"drv": F.unpack(_drv), "wmx": F.unpack(_wmx), "chosen": F.unpack(_chosen), "pool": _pool, "tax": _tax,
			"ent": _ent, "guard": _guard, "in_units": F.unpack(_in_units), "crew_px": _crew_px, "cand": F.unpack(_cand),
			"ci": _ci, "done": _done, "rnd": _rnd, "others": _others, "bk": _bk, "bsi": _bsi,
			"pipe": F.unpack(_pipe), "idle": F.unpack(_idle), "wtp": F.unpack(_wtp), "unstaffed": F.unpack(_unstaffed)}
	return d

func from_dict(d: Dictionary) -> void:
	reset()
	var ns := DE.SECTORS.size()
	last_q = int(d.get("last_q", -1))
	gap = F.pack(d.get("gap", []), ns)
	roi = F.pack(d.get("roi", []), ns)
	blocked = F.pack(d.get("blocked", []), ns)
	hurdle = int(d.get("hurdle", 0))
	born = int(d.get("born", 0))
	bought = int(d.get("bought", 0))
	expanded = int(d.get("expanded", 0))
	no_site = int(d.get("no_site", 0))
	booked = int(d.get("booked", 0))
	_kept = maxi(0, int(d.get("kept", 0)))
	_wait = int(d.get("wait", -1))
	var r: Dictionary = d.get("run", {})
	if not r.is_empty():
		_st = int(r.get("st", 0))
	if _st > 1:                       # (a save from before _clear_run has the last quarter's numbers at 1: dropped)
		_left = F.pack(r.get("left", []), ns)
		_prod_n = F.pack(r.get("prod_n", []), ns)
		_build_n = F.pack(r.get("build_n", []), ns)
		_drv = F.pack(r.get("drv", []), ns)
		_wmx = F.pack(r.get("wmx", []), ns)
		_chosen = F.pack(r.get("chosen", []), ns)
		_pool = int(r.get("pool", 0))
		_tax = int(r.get("tax", 0))
		_ent = int(r.get("ent", 0))
		_guard = int(r.get("guard", 0))
		_in_units = F.pack(r.get("in_units", []), ns)
		_crew_px = int(r.get("crew_px", 0))
		var c: Array = r.get("cand", [])
		_cand = F.pack(c, c.size())
		_ci = int(r.get("ci", 0))
		_done = int(r.get("done", 0))
		_rnd = int(r.get("rnd", 0))
		_others = int(r.get("others", 0))
		_bk = int(r.get("bk", 0))
		_bsi = int(r.get("bsi", -1))
		_pipe = F.pack(r.get("pipe", []), ns)
		_idle = F.pack(r.get("idle", []), ns)
		_wtp = F.pack(r.get("wtp", []), DE.G)
		_unstaffed = F.pack(r.get("unstaffed", []), ns)

func snapshot_part() -> Dictionary:
	var sec: Array = []
	for si in DE.SECTORS.size():
		sec.append({"kind": DE.SECTORS[si].kind, "gap": gap[si], "roi": roi[si], "blocked": blocked[si] != 0})
	return {"sectors": sec, "hurdle_bp": hurdle, "last_q": last_q, "born": born, "bought": bought,
		"expanded": expanded, "no_site": no_site}
