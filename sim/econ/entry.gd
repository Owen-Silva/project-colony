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
## still reaches the input's sector, so the chain fills from raw materials up.
## Builders: while founding projects are built by in-house crews (construction.gd BOOTSTRAP) nobody bids for "constr",
## so the crews' remaining builder-hours (per CREW_SPREAD_D days) count as unmet construction demand: that is what
## founds the first builder firm in a town that starts with none. That latent demand is priced at what the owners pay
## for it now, their crews' cost per builder-hour (wage x firms.CREW_WAGE_BP / construction.CREW_H_PER_DAY): with no
## trade in "constr" its market price never moves (no bids, no shortage), so wages would outgrow it and no builder
## would ever see a margin.

# --- tunables (move to defs_econ)
const ENTRY_FIRST_Q := 1
const INVEST_SHARE_BP := 400         # owners invest up to 4 % of their deposits per quarter
const PIPELINE_SEEN_BP := 7500
const STEAL_BP := 15000              # no gap: enter only when price > unit cost x 1.5 (take a share)
const P_EXP_CAP_BP := 15000          # expected price at most unit cost x 1.5
const SPREAD_BP := 300
const RISK_PREMIUM_BP := 500
const RISK_LOW_BP := 300             # rental housing: a steady tenant market, 3 % less risk premium
const RISK_LOW_KINDS := ["housing"]
const RISK_SHIFT_BP := 300
const LEVEL_MAX_NEW := 3
const LEVEL_FILL_BP := 8000          # a level is chosen only if the gap fills 80 % of its capacity
const PAYROLL_DAYS := 10             # founding budget = capex + 10 days of payroll
const LOAN_SHARE_BP := 7000
const MAX_ENTRIES := 3
const MAX_PER_SECTOR := 2
const MAX_EXPANSIONS := 8
const DEPOSIT_MAX_FIRMS := 4
const EXP_UTIL_BP := 8000
const EXP_SHORT_BP := 300
const EXP_MARGIN_BP := 3000
const VACANT_PRICE_BP := 5000
const DEPREC_Q_BP := 250             # = firms.DEPREC_Q_BP
const CREW_SPREAD_D := 6             # crew backlog (builder-hours) / 6 = builder-hours a day a builder could sell
const SPARE_SPREAD_D := 3            # input on offer and unsold counts as offer / 3 units a day an entrant could buy
const BOOK_MAX_D := 30               # builders booked more than 30 days ahead: only builders are founded (they self-build)

var last_q := -1
var gap := PackedInt64Array()        # per sector, units/day, as of the last quarter
var roi := PackedInt64Array()        # per sector, expected after-tax return bp (0 = not evaluated)
var blocked := PackedInt64Array()    # per sector, 1 = input-blocked, 2 = builders booked beyond BOOK_MAX_D days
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
	_crew_px = 0
	_cg = DE.good("constr")
	if _sec_of.is_empty():
		_sec_of = F.filled(DE.G, -1)
		for si in ns:
			var g := DE.good(String(DE.SECTORS[si].out))
			if g >= 0 and _sec_of[g] < 0:
				_sec_of[g] = si

## Slot 5 at quarter end.
func quarter(q: int) -> void:
	if q < ENTRY_FIRST_Q:
		return
	last_q = q
	var e = econ()
	var fm = e.firms
	var m = e.market
	var ns := DE.SECTORS.size()
	# Capacity in the pipeline and producers per sector.
	var pipe := F.zeros(ns)
	var prod_n := F.zeros(ns)
	var build_n := F.zeros(ns)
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
			if f_proj[fid] >= 0:
				pipe[si] += fm.cap_units(si, fm.proj_lvl[fid]) - fm.cap_units(si, fm.level[fid])
	# Gaps: unmet demand plus downstream input demand, minus the pipeline (reverse chain order).
	var unmet := F.zeros(DE.G)
	for g in DE.G:
		var dsum := 0
		for k in DE.CAT_COUNT:
			dsum += m.dem_cat[g * DE.CAT_COUNT + k]
		unmet[g] = dsum * m.short_bp[g] / DE.BP
	# Work the in-house crews are doing is latent demand for a builder firm (spread over CREW_DAYS).
	var cg := DE.good("constr")
	var backlog: int = e.construction.crew_backlog_h()
	unmet[cg] += backlog / CREW_SPREAD_D
	_crew_px = 0
	if backlog > 0:
		_crew_px = _wage_mix(e, _sec_of[cg]) * int(fm.CREW_WAGE_BP) / DE.BP / maxi(1, int(e.construction.CREW_H_PER_DAY))
	var derived := F.zeros(DE.G)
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
	for si in ns:
		blocked[si] = 0
		for k in fm.s_nin[si]:
			var gi: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
			var sj: int = _sec_of[gi]
			var makers: int = (prod_n[sj] + build_n[sj]) if sj >= 0 else 0
			if m.supply(gi) == 0 and m.sales_ema[gi] == 0 and makers == 0:
				blocked[si] = 1
	# The builders' order book: founding into a queue of months only ties the owners' money up in a stalled site (and
	# the founder gives up after construction.QUEUE_D days). Builders themselves self-build; with no builder firm yet
	# every founding project gets an in-house crew, so nothing waits.
	var bsi: int = _sec_of[cg]
	if bsi >= 0 and fm.active_in(bsi) > 0:
		var book_d: int = e.construction.queue_h() / maxi(1, fm.sector_rate_h(bsi) * DE.HOURS_PER_DAY)
		if book_d > BOOK_MAX_D:
			for si in ns:
				if si != bsi and blocked[si] == 0:
					blocked[si] = 2
			booked += 1
	# Spare input (on offer unsold, a surplus of supply over sales, upstream capacity being built) caps what an entrant
	# could make: a weaver is not founded on the hope of wool nobody sells or makes (its gap still reaches the ranch).
	_in_units = F.filled(ns, 1 << 40)
	for si in ns:
		for k in fm.s_nin[si]:
			var gi: int = fm.s_in_g[si * DE.MAX_INPUTS + k]
			var sj: int = _sec_of[gi]
			var spare: int = m.supply(gi) / SPARE_SPREAD_D + maxi(0, m.supply_ema[gi] - m.sales_ema[gi])
			if sj >= 0:
				spare += pipe[sj] * PIPELINE_SEEN_BP / DE.BP
			_in_units[si] = mini(_in_units[si], spare * 1000 / maxi(1, fm.s_in_mu[si * DE.MAX_INPUTS + k]))
	hurdle = e.bank.rate_bp() + SPREAD_BP + (DE.BP - e.bank.credit_cond_bp()) / 10 + RISK_PREMIUM_BP \
		+ F.hash_range(e.world_seed, fm.next_serial, DE.NS_FIRM_RISK, -RISK_SHIFT_BP, RISK_SHIFT_BP)
	var tax_bp: int = int(e.gov.tax_bp("profit", -1))
	var pool: int = F.mulbp(maxi(0, e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)), INVEST_SHARE_BP)
	var left := gap.duplicate()
	var chosen := F.zeros(ns)
	for si in ns:
		roi[si] = 0
	# Per quarter: founding capex per sector and level (1..LEVEL_MAX_NEW; computed when _eval first needs it: prices
	# do not move during this call), payroll mix per sector.
	_capx = F.zeros(ns * 4)
	var wmx := F.zeros(ns)
	for si in ns:
		wmx[si] = _wage_mix(e, si)
	var entries := 0
	var guard := 0
	while entries < MAX_ENTRIES and guard < ns:
		guard += 1
		var best := -1
		var best_ev := PackedInt64Array()
		for si in ns:
			if chosen[si] >= MAX_PER_SECTOR or blocked[si] != 0:
				continue
			var ev := _eval(e, si, left[si], prod_n[si], pool, tax_bp, unmet[fm.s_g[si]] > 0, wmx[si])
			if ev.is_empty():
				continue
			if roi[si] == 0:
				roi[si] = ev[6]
			if best < 0 or ev[0] > best_ev[0]:
				best = si
				best_ev = ev
		if best < 0:
			break
		var cellk := _site(e, best, prod_n[best] + build_n[best])
		if cellk == -2:
			chosen[best] = MAX_PER_SECTOR
			no_site += 1
			continue
		var used := _enter(e, best, best_ev, cellk, pool)
		if used <= 0:
			chosen[best] = MAX_PER_SECTOR
			continue
		pool -= used
		left[best] -= fm.cap_units(best, int(best_ev[1])) * PIPELINE_SEEN_BP / DE.BP
		chosen[best] += 1
		build_n[best] += 1
		entries += 1
	_expansions(e, left, prod_n, tax_bp)

## Expected after-tax return of an entrant in sector si: [score, level, capex, total, loan, cause, roi] or [].
func _eval(e, si: int, gp: int, nprod: int, pool: int, tax_bp: int, unmet_driven: bool, wmix: int) -> PackedInt64Array:
	var fm = e.firms
	var m = e.market
	var g: int = fm.s_g[si]
	var price: int = m.prices[g]
	if _crew_px > price and g == _cg:
		price = _crew_px
	var vc: int = wmix / maxi(1, fm.s_upd[si])
	for k in fm.s_nin[si]:
		vc += m.prices[fm.s_in_g[si * DE.MAX_INPUTS + k]] * fm.s_in_mu[si * DE.MAX_INPUTS + k] / 1000
	if price <= vc:
		return PackedInt64Array()
	var steal := gp <= 0
	if steal and price * DE.BP <= vc * STEAL_BP:
		return PackedInt64Array()
	for lvl in range(LEVEL_MAX_NEW, 0, -1):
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
		var margin: int = mini(price, full * P_EXP_CAP_BP / DE.BP) - vc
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
		e.construction.materials_for(kind_s, lvl))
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

## Expansions: busy, profitable firms with room in their sector (or fat margins) add a level, funded by their cash
## above the reserve plus project finance. Best expected return first, at most MAX_EXPANSIONS a quarter.
func _expansions(e, left: PackedInt64Array, prod_n: PackedInt64Array, tax_bp: int) -> void:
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
	var lv_max: int = DE.LEVEL_MULT.size()
	var dir_exp: int = fm.DIR_EXPAND
	var ctl_bp: int = fm.CONTROL_BP
	for fid in fm.n:
		if f_st[fid] != DE.FS_ACTIVE or f_proj[fid] >= 0 or f_lvl[fid] >= lv_max:
			continue
		var forced: bool = f_dir[fid] == dir_exp and f_gov[fid] >= ctl_bp
		if f_age[fid] < DE.QUARTER_DAYS or (not forced and (f_util[fid] < EXP_UTIL_BP or f_prof[fid] <= 0)):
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
		# Insert sorted: best score first, ties to the lower fid (fids arrive ascending).
		var k := cand_s.size()
		while k > 0 and cand_s[k - 1] < score:
			k -= 1
		cand_s.insert(k, score)
		cand_f.insert(k, fid)
	var done := 0
	for i in cand_f.size():
		if done >= MAX_EXPANSIONS:
			break
		var fid: int = cand_f[i]
		var si: int = fm.kind[fid]
		var lv: int = fm.level[fid]
		var kind_s := String(DE.SECTORS[si].kind)
		var capex: int = int(xcost.get(si * 8 + lv, 0))
		if capex == 0:
			capex = maxi(1, e.construction.expansion_cost(kind_s, lv, lv + 1))
		var acct := DE.ACC_FIRM + fid
		var need: int = capex - maxi(0, lg.bal(acct) - fm.reserve(fid))
		var cz: int = DE.Cause.SHORTAGE if m.short_bp[fm.s_g[si]] > EXP_SHORT_BP else DE.Cause.DEMAND_UP
		if need > 0 and e.bank.lend_to(acct, need, cz) < need:
			continue
		var pid: int = e.construction.post(acct, kind_s, fm.cell[fid], e.construction.expansion_hours(kind_s, lv, lv + 1),
			e.construction.expansion_materials(kind_s, lv, lv + 1))
		fm.start_project(fid, pid, lv + 1, cz, capex)
		left[si] -= fm.cap_units(si, lv + 1) - fm.cap_units(si, lv)
		expanded += 1
		done += 1

func to_dict() -> Dictionary:
	return {"last_q": last_q, "gap": F.unpack(gap), "roi": F.unpack(roi), "blocked": F.unpack(blocked),
		"hurdle": hurdle, "born": born, "bought": bought, "expanded": expanded, "no_site": no_site, "booked": booked}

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

func snapshot_part() -> Dictionary:
	var sec: Array = []
	for si in DE.SECTORS.size():
		sec.append({"kind": DE.SECTORS[si].kind, "gap": gap[si], "roi": roi[si], "blocked": blocked[si] != 0})
	return {"sectors": sec, "hurdle_bp": hurdle, "last_q": last_q, "born": born, "bought": bought,
		"expanded": expanded, "no_site": no_site}
