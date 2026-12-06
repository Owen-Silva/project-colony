extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. Budget, taxes, public payroll, benefits, the state trading office and the debt
## (model 3.4, 3.5, 4.6, 7.4). The treasury is ledger.bal(ACC_GOV); government debt is ledger.loan(ACC_GOV) (bonds held
## by the bank: the bank decides in bank.lend_to whether to lend; interest is collected by bank.day_close).
##
## Day end, slot 5 (day_payroll_tax): income tax on the wages firms just paid (firms.wages_paid_day) and on owners'
## dividends, then public wages (wages owed from earlier days first), income tax withheld on them, then benefits.
## Day end, slot 7 (day_close): land tax, subsidies, the state trading office, borrowing / repaying, the year roll.
##
## Fiscal crisis (no dice, every difficulty): when a bill is due and the treasury is short the state asks the bank for
## the gap (one request per phase). If the bank refuses, bills are paid in a fixed order with what is left and the rest
## goes into ARREARS, logged at the moment it starts (POLICY_CHANGE POL_ARREARS, a = unpaid, b = the bill's tag, cause
## = what drove the deficit, or CREDIT_TIGHT when the bank itself is weak). Paid first .. unpaid first:
## officials' salaries (L7, slot 4) > public wages (owed, paid first when cash returns) > benefits (lost) >
## contract payments (owed in the contract, contracts.gd) > state office purchases (stop) > subsidies (suspended).
## While in arrears no new contracts are accepted and no debt is repaid. Arrears clear (logged, a = 0) the first day
## a group is paid in full with nothing still owed.

const Defs = preload("res://sim/defs.gd")
const News = preload("res://sim/econ/news.gd")

# --- tunables (move to defs_econ)
const LOW_DAYS := 5                  # borrow when the treasury holds fewer days of spending than this ...
const TARGET_DAYS := 10              # ... back up to this many days
const REPAY_DAYS := 30               # repay debt with cash above this many days of spending ...
const REPAY_SHARE_BP := 2500         # ... a quarter of that excess per day
const LAND_VALUE_DAYS := 60          # land value of a level-1 site = 60 days of the labour wage (x DE.LEVEL_MULT)
const LAND_STAGGER := 3              # land tax billed to a third of the firms each day (3 days' worth at once)
const SLICE_H := 23                  # hour() slices: land tax and state office in hours 0..22, what is left at day end
const STATE_BAND_BP := 1000          # the state office sells only stock above reserve + 10 % (no churn)
const STATE_SELL_BP := 2500          # and keeps at most a quarter of the surplus on offer at a time
const STATE_BUY_BP := 5000           # open-market buys cover at most half a shortfall per day
const TENDER_MIN_UNITS := 20         # a shortfall >= 20 units and >= half its reserve goes to a supply tender
const TENDER_SHARE_BP := 5000
const TENDER_DAYS := 3               # delivery deadline of a state tender
const TENDER_BUDGET_BP := 13000      # tender budget = units x market price x 1.3
const PRIV_WORKING_DAYS := 20        # a privatised firm starts with 20 days of its payroll as owners' equity
const NAT_PREMIUM_BP := 1500         # nationalisation pays fair value + 15 % (bounded: a fixed share, never more)
const PUB_LAG_BP := 2500             # public posts are refilled only while public pay >= 75 % of the class market wage;
const PUB_ATTRITION_BP := 0          # below that the posts freeze at today's headcount (+ this bp a day left unfilled)
const PUB_LF_MAX_BP := 10000         # the state never staffs more than a class's whole natural labour force (pop x participation)
const PUB_SHED_BP := 100             # above it, 1 % of the class's public headcount a day is not kept on (cause POLICY)

## Arrears groups (bit k of arrears_on) and the ledger tag each group's bill carries.
const ARR_TAGS := [DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.CONTRACT_PAY, DE.Tag.STATE_BUY, DE.Tag.SUBSIDY]
## Government-only ledger tags (the budget reads them straight from the ledger's flows).
const REV_TAGS := [DE.Tag.TAX_INCOME, DE.Tag.TAX_PROFIT, DE.Tag.TAX_SALES, DE.Tag.TAX_LAND, DE.Tag.STATE_SALE,
	DE.Tag.CONTRACT_PENALTY, DE.Tag.SEIZURE]
const SPEND_TAGS := [DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.SALE_GOV, DE.Tag.CONTRACT_PAY, DE.Tag.SUBSIDY,
	DE.Tag.STATE_BUY, DE.Tag.OFFICIAL_SALARY]

var tax := PackedInt64Array()        # bp by DE.TAX_WHICH (income, profit, sales, land)
var tax_cls := PackedInt64Array()    # income tax bp per class (progressive schedule)
var benefit := 0                     # mills/day per unemployed
var min_wage := 0                    # mills/day, labour class; 0 = off
var pub_wage := PackedInt64Array()   # mills/day per class for public jobs
var pub_cpi := 0                     # CPI at the last public pay review (pay follows the cost of living; 0 = none yet)
var reserve := PackedInt64Array()    # per Defs resource: the state office keeps this much in colony stock
var subsidy := PackedInt64Array()    # bp per good
var pub_jobs: Array = []             # [bldg_id, sector_index, lab, skl, pro] per public building, id order
var owed_w := PackedInt64Array()     # public wages owed (arrears) per class, mills
var arrears_on := 0                  # bit k = group ARR_TAGS[k] is in arrears
var arrears_cause := 0               # DE.Cause logged when the arrears started
var tax_q := -1                      # quarter of the last tax change (why_treasury says TAX instead of demand)
var borrowed_y := 0                  # this year / last year: borrowed from and repaid to the bank, mills
var repaid_y := 0
var borrowed_py := 0
var repaid_py := 0
var bal_y0 := 0                      # treasury at the start of this year

var _unpaid_d := PackedInt64Array()  # today's unpaid bills per arrears group (not saved: reset at every day close)
var _g_of_r := PackedInt64Array()    # derived: DE good of each Defs resource (-1 = none), built on first use
var land_next := -1                  # next land-tax hour slice to bill (day * 24 + hour; saved)
var office_next := -1                # next state-office hour slice to run (day * 24 + hour; saved)

func reset() -> void:
	tax = F.pack(DE.TAX_START_BP)
	pub_cpi = 0
	tax_cls = F.pack(DE.TAX_INCOME_CLS_START_BP)
	benefit = 0
	min_wage = 0
	pub_wage = F.zeros(DE.CLS_COUNT)
	reserve = F.zeros(Defs.RES_COUNT)
	subsidy = F.zeros(DE.G)
	pub_jobs = []
	owed_w = F.zeros(DE.CLS_COUNT)
	arrears_on = 0
	arrears_cause = 0
	tax_q = -1
	borrowed_y = 0
	repaid_y = 0
	borrowed_py = 0
	repaid_py = 0
	bal_y0 = 0
	_unpaid_d = F.zeros(ARR_TAGS.size())

## Charter: public jobs from the stage 1-3 buildings, public wages = market wage guess, benefit ON (DESIGN default).
## (labor.charter_init posts the same jobs for ACC_GOV at the same wages.)
func charter_init(inp: Dictionary) -> void:
	pub_jobs = _int_rows(inp.get("pub_jobs", []))
	for c in DE.CLS_COUNT:
		pub_wage[c] = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[c]) / DE.BP
	benefit = F.mulbp(DE.WAGE_LAB_START, DE.BENEFIT_START_BP)
	var rs: Array = inp.get("reserve", [])
	for r in Defs.RES_COUNT:
		reserve[r] = int(rs[r]) if r < rs.size() else 0
	bal_y0 = public_payroll_day() * DE.CHARTER_GOV_DAYS     # the charter grant (econ.charter mints it next)

## Daily cost of every public job at the public wages (mills/day).
func public_payroll_day() -> int:
	var total := 0
	for row in pub_jobs:
		for c in DE.WORK_CLS:
			total += int(row[2 + c]) * pub_wage[c]
	return total

## Pay amt from the treasury (may overdraw; L4's own bills go through pay_bill). Returns amt.
func pay(to_acct: int, amt: int, tag: int, cause: int) -> int:
	return econ().ledger.transfer(DE.ACC_GOV, to_acct, amt, tag, cause)

## Collect up to amt into the treasury from an account (never overdraws the payer). Returns collected.
func collect(from_acct: int, amt: int, tag: int, cause: int) -> int:
	return econ().ledger.pay_upto(from_acct, DE.ACC_GOV, amt, tag, cause)

## Revenue under a tag so far this year (mills).
func revenue(tag: int) -> int:
	return econ().ledger.flow(tag, DE.PER_YEAR)

# --- Bills, borrowing, arrears -------------------------------------------------------------------------------------

## Make sure the treasury holds amt: borrow the gap from the bank (the bank may refuse or lend part). Returns the
## treasury balance afterwards. cause < 0: the deficit's own cause (why_treasury), worked out only when borrowing.
func ensure_cash(amt: int, cause: int) -> int:
	var led = econ().ledger
	var bal: int = led.bal(DE.ACC_GOV)
	if amt > bal:
		_borrow(amt - bal, cause if cause >= 0 else _deficit_cause())
		bal = led.bal(DE.ACC_GOV)
	return bal

## Pay a bill from what the treasury holds (never overdraws); the unpaid rest is arrears of the bill's group.
## Call ensure_cash first for the phase's total. Returns the amount paid.
func pay_bill(to_acct: int, amt: int, tag: int, cause: int) -> int:
	if amt <= 0:
		return 0
	var led = econ().ledger
	var x: int = clampi(led.bal(DE.ACC_GOV), 0, amt)
	if x > 0:
		led.transfer(DE.ACC_GOV, to_acct, x, tag, cause)
	if x < amt:
		_arrears(tag, amt - x)
	return x

func in_arrears() -> bool:
	return arrears_on != 0

## Everything the state owes and has not paid (public wages + contract payments), mills.
func arrears_owed() -> int:
	var s := 0
	for c in DE.CLS_COUNT:
		s += owed_w[c]
	var ct = econ().contracts
	if ct.has_method("owed_total"):
		s += int(ct.owed_total())
	return s

## How much more the bank would lend the state now (0 while the bank stub has no credit model).
func debt_room() -> int:
	return maxi(0, int(econ().bank.credit_limit(DE.ACC_GOV)))

func _borrow(need: int, cause: int) -> int:
	if need <= 0:
		return 0
	var e = econ()
	var before: int = e.ledger.loan(DE.ACC_GOV)
	var got: int = maxi(0, int(e.bank.lend_to(DE.ACC_GOV, need, cause)))
	if got > 0:
		borrowed_y += got
		e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, cause, F.ratio_bp(got, before), got, e.ledger.loan(DE.ACC_GOV))
	return got

func _arrears(tag: int, amt: int) -> void:
	var k := ARR_TAGS.find(tag)
	if k < 0:
		k = 2
	_unpaid_d[k] += amt
	if arrears_on & (1 << k) == 0:
		if arrears_on == 0:
			arrears_cause = _crisis_cause()
		arrears_on |= 1 << k
		econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_ARREARS, arrears_cause, -DE.BP, amt, tag)

## Why the state ran short: the bank itself is weak, else the biggest thing that worsened the budget.
func _crisis_cause() -> int:
	var bk = econ().bank
	if int(bk.equity()) < 0 or int(bk.credit_cond_bp()) < 6000:
		return DE.Cause.CREDIT_TIGHT
	return _deficit_cause()

func _deficit_cause() -> int:
	for w in why_treasury():
		if int(w.evidence.get("effect", 0)) < 0:
			return int(w.cause)
	return DE.Cause.GOV_SPEND

# --- Levers (commands; officials use the same setters: the facade passes cause OFFICIAL when cmd.by is set) -----------

func set_tax(which: String, cls: int, bp: int, cause: int = DE.Cause.PLAYER) -> void:
	var i := DE.TAX_WHICH.find(which)
	if i < 0:
		return
	bp = clampi(bp, 0, int(DE.TAX_CAP_BP[i]))
	var old: int
	if i == 0 and cls >= 0 and cls < DE.CLS_COUNT:
		old = tax_cls[cls]
		tax_cls[cls] = bp
	else:
		cls = -1
		old = tax[i]
		tax[i] = bp
		if i == 0:
			# The headline income rate scales the whole schedule, so it stays progressive.
			for c in DE.CLS_COUNT:
				tax_cls[c] = clampi(F.muldiv(tax_cls[c], bp, old) if old > 0 else bp, 0, int(DE.TAX_CAP_BP[0]))
	if old != bp:
		tax_q = _q()
		econ().news.log(DE.NewsKind.TAX_CHANGE, i, cause, bp - old, bp, cls)

func set_benefit(n: int, cause: int = DE.Cause.PLAYER) -> void:
	var old := benefit
	benefit = maxi(0, n)
	_policy(News.POL_BENEFIT, cause, old, benefit, 0)

func set_min_wage(n: int, cause: int = DE.Cause.PLAYER) -> void:
	var old := min_wage
	min_wage = maxi(0, n)
	_policy(News.POL_MIN_WAGE, cause, old, min_wage, 0)

## New public wage for class cls: every public post of that class is re-offered at it (labour market, next match).
func set_pub_wage(cls: int, n: int, cause: int = DE.Cause.PLAYER) -> void:
	if cls < 0 or cls >= DE.CLS_COUNT:
		return
	var old: int = pub_wage[cls]
	pub_wage[cls] = maxi(0, n)
	if cls < DE.WORK_CLS:
		var lab = econ().labor
		lab.post(DE.ACC_GOV, cls, maxi(lab.wanted_at(DE.ACC_GOV, cls), _pub_auth(cls)), pub_wage[cls],
			DE.Cause.GOV_CUT if pub_wage[cls] < old else DE.Cause.GOV_SPEND)
	_policy(News.POL_PUB_WAGE, cause, old, pub_wage[cls], cls)

## Jobs at public building bldg: n split by the building's class mix; the public sector's posts change by the
## difference (cuts are layoffs now, cause GOV_CUT; new posts fill at the next match).
func set_jobs(bldg: int, n: int, cause: int = DE.Cause.PLAYER) -> void:
	var i := _row(bldg)
	if i < 0:
		return
	var row: Array = pub_jobs[i]
	var si := int(row[1])
	var mix: Array = DE.SECTORS[si].cls_bp if si >= 0 else DE.PUBLIC_DEFAULT_CLS_BP
	var split := F.alloc_largest_remainder(maxi(0, n), F.pack(mix))
	var old := 0
	var lab = econ().labor
	for c in DE.WORK_CLS:
		var d: int = split[c] - int(row[2 + c])
		old += int(row[2 + c])
		row[2 + c] = split[c]
		if d != 0:
			lab.post(DE.ACC_GOV, c, maxi(0, lab.wanted_at(DE.ACC_GOV, c) + d), pub_wage[c],
				DE.Cause.GOV_CUT if d < 0 else DE.Cause.GOV_SPEND)
	if old != maxi(0, n):
		econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_JOBS, cause, F.ratio_bp(maxi(0, n) - old, old), maxi(0, n), bldg)

func set_reserve(r: int, n: int, cause: int = DE.Cause.PLAYER) -> void:
	if r >= 0 and r < reserve.size():
		var old: int = reserve[r]
		reserve[r] = maxi(0, n)
		_policy(News.POL_RESERVE, cause, old, reserve[r], r)

func set_subsidy(g: int, bp: int, cause: int = DE.Cause.PLAYER) -> void:
	if g >= 0 and g < DE.G:
		var old: int = subsidy[g]
		subsidy[g] = clampi(bp, 0, DE.SUBSIDY_MAX_BP)
		if old != subsidy[g]:
			econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_SUBSIDY, cause, subsidy[g] - old, subsidy[g], g)

func _policy(sub: int, cause: int, old: int, now: int, detail: int) -> void:
	if old != now:
		econ().news.log(DE.NewsKind.POLICY_CHANGE, sub, cause, F.ratio_bp(now - old, old) if old > 0 else DE.BP, now, detail)

# --- Privatise / nationalise (model 7.4) ----------------------------------------------------------------------------

## Sale price of public building bldg: replacement cost at today's prices (construction.cost_estimate), condition 100 %.
## Until L3's estimate exists: builder-hours x the construction price (one unit per builder-hour). -1 = not public.
func appraisal(bldg: int) -> int:
	var i := _row(bldg)
	if i < 0 or int(pub_jobs[i][1]) < 0:
		return -1
	var e = econ()
	var si := int(pub_jobs[i][1])
	var kind := String(DE.SECTORS[si].kind)
	var lvl := _level_for(si, _row_jobs(pub_jobs[i]))
	var v := int(e.construction.cost_estimate(kind, lvl))
	if v <= 0:
		v = int(e.construction.work_hours_for(kind, lvl)) * e.market.price(DE.good("constr"))
	return maxi(0, v)

## Sell public building bldg to the owners' pool: they pay the appraisal (STATE_SALE) plus working capital
## (EQUITY_IN) into a new firm that opens at once; the building's public posts go and the firm offers the same jobs.
func privatize(bldg: int, cause: int = DE.Cause.PLAYER) -> String:
	var i := _row(bldg)
	if i < 0:
		return "Building %d is not a public building." % bldg
	var row: Array = pub_jobs[i]
	var si := int(row[1])
	if si < 0:
		return "Nobody can run this building as a business: it makes nothing the market trades."
	var e = econ()
	var led = e.ledger
	var jobs := _row_jobs(row)
	var lvl := _level_for(si, jobs)
	var price := appraisal(bldg)
	var work: int = DE.sector_wage(si, e.labor.wage(0)) * maxi(jobs, int(DE.SECTORS[si].jobs)) * PRIV_WORKING_DAYS
	var own: int = led.bal(DE.ACC_HH + DE.Cls.OWN)
	if own < price + work:
		return "The owners cannot raise %s for it (they hold %s)." % [_fmt(price + work), _fmt(own)]
	var fid: int = e.firms.create(String(DE.SECTORS[si].kind), -1, DE.ACC_HH + DE.Cls.OWN)
	if fid < 0:
		return "No company could be set up for this building."
	e.firms.activate(fid, lvl)
	led.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, price, DE.Tag.STATE_SALE, cause)
	led.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, work, DE.Tag.EQUITY_IN, cause)
	e.firms.note_capital(fid, work)   # the buyers' working capital is financing, not the firm's first-day profit
	pub_jobs.remove_at(i)
	var lab = e.labor
	for c in DE.WORK_CLS:
		var n := int(row[2 + c])
		if n > 0:
			lab.post(DE.ACC_GOV, c, maxi(0, lab.wanted_at(DE.ACC_GOV, c) - n), pub_wage[c], DE.Cause.POLICY)
			lab.post(DE.ACC_FIRM + fid, c, n, lab.wage(c), DE.Cause.POLICY)
	e.news.log(DE.NewsKind.PRIVATIZED, bldg, cause, 0, fid, price)
	if e.exchange.open():
		e.exchange.request_listing(fid)   # a privatised company floats at the next quarter (exchange's own checks)
	return ""

## Fair value of firm fid: share price x shares when listed, else book equity (never below 0).
func fair_value(fid: int) -> int:
	var e = econ()
	if e.exchange.listed(fid):
		var sh := int(e.exchange.stock(fid).get("shares", 0))
		var sp := int(e.exchange.share_price(fid))
		if sh > 0 and sp > 0:
			return sh * sp
	return maxi(0, int(e.firms.equity(fid)))

## Buy out the private owners of firm fid at fair value + NAT_PREMIUM_BP (only the part the state does not hold).
func nationalize(fid: int, cause: int = DE.Cause.PLAYER) -> String:
	var e = econ()
	var st: int = e.firms.status_of(fid)
	if st == DE.FS_FREE or st == DE.FS_LIQUIDATING:
		return "There is no such company."
	var stake := int(e.firms.gov_stake(fid))
	if stake >= DE.BP:
		return "%s is already fully state-owned." % e.firms.name_of(fid)
	var priv := F.muldiv(fair_value(fid), DE.BP - stake, DE.BP)
	var price := priv + F.mulbp(priv, NAT_PREMIUM_BP)
	if ensure_cash(price, DE.Cause.CONTROL) < price:
		return "The treasury cannot pay %s for %s (it holds %s)." % [_fmt(price), e.firms.name_of(fid), _fmt(e.ledger.bal(DE.ACC_GOV))]
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH + DE.Cls.OWN, price, DE.Tag.SHARE_TRADE, cause)
	e.firms.set_gov_stake(fid, DE.BP, DE.Cause.CONTROL)
	e.news.log(DE.NewsKind.NATIONALIZED, fid, cause, DE.BP - stake, price, 0)
	return ""

# --- Day phases -----------------------------------------------------------------------------------------------------

## Slot 5 at day end (after firms.pay_day): income tax, public payroll, benefits.
func day_payroll_tax(_d: int) -> void:
	var e = econ()
	var fi = e.firms
	var lab = e.labor
	var hh = e.households
	for c in DE.WORK_CLS:
		var w := int(fi.wages_paid_day(c))
		if w > 0:
			collect(DE.ACC_HH + c, F.mulbp(w, tax_cls[c]), DE.Tag.TAX_INCOME, DE.Cause.TAX)
	var dv := int(fi.dividends_paid_day())
	if dv > 0:
		collect(DE.ACC_HH + DE.Cls.OWN, F.mulbp(dv, tax_cls[DE.Cls.OWN]), DE.Tag.TAX_INCOME, DE.Cause.TAX)
	for c in DE.WORK_CLS:
		_pub_posts(lab, c)
	var wb := F.zeros(DE.WORK_CLS)
	var bb := F.zeros(DE.WORK_CLS)
	var total := 0
	for c in DE.WORK_CLS:
		wb[c] = int(lab.workers_at(DE.ACC_GOV, c)) * pub_wage[c] + owed_w[c]
		bb[c] = int(hh.unemp(c)) * benefit
		total += wb[c] + bb[c]
	if total <= 0:
		return
	ensure_cash(total, -1)
	for c in DE.WORK_CLS:
		var paid := pay_bill(DE.ACC_HH + c, wb[c], DE.Tag.WAGE_PUBLIC, DE.Cause.GOV_SPEND)
		owed_w[c] = wb[c] - paid
		if paid > 0:
			collect(DE.ACC_HH + c, F.mulbp(paid, tax_cls[c]), DE.Tag.TAX_INCOME, DE.Cause.TAX)
	for c in DE.WORK_CLS:
		pay_bill(DE.ACC_HH + c, bb[c], DE.Tag.BENEFIT, DE.Cause.GOV_SPEND)

## Public posts of class c on today's labour board (before the match). While public pay keeps up with the market the
## state refills every post of its buildings; once it falls PUB_LAG_BP below the class market wage nobody takes a
## public job but for lack of anything else, and the state stops refilling: PUB_ATTRITION_BP of the class's posts a
## day go (layoff cause WAGE_COST: the market outbid public pay). Raising public pay (set_pub_wage) re-posts every
## post of the buildings (_pub_auth).
## Without this the state re-hired its own leavers every day, so lf stayed == emp (u 0) and its unfillable vacancies
## counted as labour-market tightness: wages rose at the 1 %/day cap and pushed prices ~12 %/yr (econint-diag).
## A state that keeps more than PUB_LF_MAX_BP of a class's natural labour force (its posts were set for a bigger town,
## or the private sector grew) lets PUB_SHED_BP of that headcount go each day down to the cap: without it a shrinking
## town's public posts outgrew its labour force, households clamp lf to employment, and u read 0 for decades.
func _pub_posts(lab, c: int) -> void:
	var posted: int = lab.wanted_at(DE.ACC_GOV, c)
	var have: int = lab.workers_at(DE.ACC_GOV, c)
	var want := posted
	var cause := DE.Cause.WAGE_COST
	var hh = econ().households
	var cap: int = int(hh.pop(c)) * int(hh.part_bp[c]) / DE.BP * PUB_LF_MAX_BP / DE.BP
	if have > cap:
		want = mini(posted, maxi(cap, have - maxi(1, have * PUB_SHED_BP / DE.BP)))
		cause = DE.Cause.POLICY
	elif pub_wage[c] * DE.BP < int(lab.wage(c)) * (DE.BP - PUB_LAG_BP):
		want = mini(posted, have - have * PUB_ATTRITION_BP / DE.BP)     # freeze (never a cut below headcount at 0)
	if want != posted:
		lab.post(DE.ACC_GOV, c, want, pub_wage[c], cause)

## Quarterly public pay review: public pay follows the cost of living (raises only, cause INPUT_COST): pay fixed at the
## charter level fell to a tenth of market pay within decades, and the state's posts drained away.
func _pay_review(e) -> void:
	var cpi: int = e.stats.indicator(DE.Ind.CPI)
	if pub_cpi > 0 and cpi > pub_cpi:
		var lab = e.labor
		for c in DE.WORK_CLS:
			pub_wage[c] = F.muldiv(pub_wage[c], cpi, pub_cpi)
			lab.post(DE.ACC_GOV, c, lab.wanted_at(DE.ACC_GOV, c), pub_wage[c], DE.Cause.INPUT_COST)
	pub_cpi = maxi(pub_cpi, cpi)

## Public posts of class c at the public buildings (pub_jobs).
func _pub_auth(c: int) -> int:
	var auth := 0
	for row in pub_jobs:
		auth += int(row[2 + c])
	return auth

## Slot 7 at day end: land tax, subsidies, the state trading office, borrowing / repaying, arrears bookkeeping.
func day_close(d: int) -> void:
	var e = econ()
	_land_to(e, d, DE.HOURS_PER_DAY - 1)
	_subsidies(e)
	if (d + 1) % DE.QUARTER_DAYS == 0:
		_pay_review(e)
	var hst = e.host()
	if hst != null:
		_office_to(e, hst, d, DE.HOURS_PER_DAY - 1)
	_treasury(e)
	var owed_c := 0
	if e.contracts.has_method("owed_total"):
		owed_c = int(e.contracts.owed_total())
	for k in ARR_TAGS.size():
		var still := 0
		if k == 0:
			for c in DE.CLS_COUNT:
				still += owed_w[c]
		elif k == 2:
			still = owed_c
		if arrears_on & (1 << k) != 0 and _unpaid_d[k] == 0 and still == 0:
			arrears_on &= ~(1 << k)
			e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_ARREARS, DE.Cause.POLICY, DE.BP, 0, int(ARR_TAGS[k]))
		_unpaid_d[k] = 0
	if (d + 1) % DE.YEAR_DAYS == 0:
		borrowed_py = borrowed_y
		repaid_py = repaid_y
		borrowed_y = 0
		repaid_y = 0
		bal_y0 = e.ledger.bal(DE.ACC_GOV)

## Every hour (INTERIM: news.scan_hour calls it until the facade does, frozen line F11): in hours 0..22 today's
## land-tax slice (the firms of today's third with fid % 24 == the hour) and state-office slice (resource index == the
## hour), so the day end carries little; day_close runs the slices not run today (all of them when nothing calls
## hour(), as before: the same bills and purchases, in the same resource order).
func hour(h: int) -> void:
	var k := h % DE.HOURS_PER_DAY
	if k >= SLICE_H:
		return
	var e = econ()
	var d := h / DE.HOURS_PER_DAY
	_land_to(e, d, k)
	var hst = e.host()
	if hst != null:
		_office_to(e, hst, d, k)

## Land-tax slices of day d not billed yet, up to hour k.
func _land_to(e, d: int, k: int) -> void:
	var a := maxi(land_next, d * DE.HOURS_PER_DAY)
	var b := d * DE.HOURS_PER_DAY + k
	land_next = maxi(land_next, b + 1)
	for sl in range(a, b + 1):
		var sk := sl % DE.HOURS_PER_DAY
		if sk % LAND_STAGGER == d % LAND_STAGGER:
			_land_tax(e, d, sk)

## State-office slices of day d not run yet, up to hour k (slice r = resource r).
func _office_to(e, hst, d: int, k: int) -> void:
	var a := maxi(office_next, d * DE.HOURS_PER_DAY)
	var b := d * DE.HOURS_PER_DAY + k
	office_next = maxi(office_next, b + 1)
	for sl in range(a, b + 1):
		var r := sl % DE.HOURS_PER_DAY
		if r < Defs.RES_COUNT:
			_state_office(e, hst, r)

## Land tax: each site's value (LAND_VALUE_DAYS of the labour wage x the level multiple) x the land rate, a year's
## rate spread over its days; a third of the firms are billed each day (three days at once): slice sk (an hour of the
## day) bills the firms fid % 24 == sk (sk of today's third, d % LAND_STAGGER).
func _land_tax(e, d: int, sk: int) -> void:
	if tax[3] <= 0:
		return
	var fi = e.firms
	var led = e.ledger
	var w: int = e.labor.wage(0)
	var bill := PackedInt64Array()               # per level: one site's bill (same for every firm of that level)
	for lv in DE.LEVEL_MULT.size():
		bill.append(F.mulbp(LAND_VALUE_DAYS * w * int(DE.LEVEL_MULT[lv]), tax[3]) * LAND_STAGGER / DE.YEAR_DAYS)
	var sta: PackedInt64Array = fi.status
	var lva: PackedInt64Array = fi.level
	for fid in range(sk, int(fi.n), DE.HOURS_PER_DAY):
		var st: int = sta[fid]
		if st != DE.FS_ACTIVE and st != DE.FS_MOTHBALL and st != DE.FS_DISTRESS:
			continue
		var amt: int = bill[clampi(int(lva[fid]), 1, bill.size()) - 1]
		if amt > 0:
			led.pay_upto(DE.ACC_FIRM + fid, DE.ACC_GOV, amt, DE.Tag.TAX_LAND, DE.Cause.TAX)

## Subsidies: bp of each producing firm's sales of the last closed day, for subsidised goods.
func _subsidies(e) -> void:
	var any := false
	for g in DE.G:
		if subsidy[g] > 0:
			any = true
			break
	if not any:
		return
	var fi = e.firms
	var ids := PackedInt64Array()
	var amts := PackedInt64Array()
	var total := 0
	# The ACTIVE + DISTRESS firms of the subsidised goods' sectors, in fid order (as a scan over every fid).
	var cand := PackedInt32Array()
	var sg: PackedInt64Array = fi.s_g
	for si in sg.size():
		if sg[si] >= 0 and subsidy[sg[si]] > 0:
			cand.append_array(fi.sector_ids(si))
	cand.sort()
	for fid in cand:
		var st: int = fi.status[fid]
		if st != DE.FS_ACTIVE and st != DE.FS_DISTRESS:
			continue
		var g: int = sg[fi.kind[fid]]
		var amt := F.mulbp(int(fi.sales_day(fid)), subsidy[g])
		if amt > 0:
			ids.append(fid)
			amts.append(amt)
			total += amt
	if total <= 0:
		return
	if not in_arrears():
		ensure_cash(total, DE.Cause.POLICY)
	for i in ids.size():
		if in_arrears() and arrears_on & 1 != 0:
			_arrears(DE.Tag.SUBSIDY, amts[i])      # suspended while public wages are unpaid
		else:
			pay_bill(DE.ACC_FIRM + ids[i], amts[i], DE.Tag.SUBSIDY, DE.Cause.POLICY)

## State trading office (model 3.5): keep colony stock at the reserve targets. Goods bought earlier arrive first;
## a shortfall takes back the office's own unsold offer, then buys on the open market (half the gap a day) or, when
## it is big, posts a supply tender (contracts, auto-awarded to the cheapest); a surplus above reserve + 10 % goes on
## sale a quarter at a time, at market but never below the reference cost (model 3.5 default policy: while the price is
## under market.ref_cost the office's offer comes back to storage). No purchases while the state is in arrears.
func _state_office(e, hst, r: int) -> void:
	var m = e.market
	var ct = e.contracts
	if _g_of_r.size() != Defs.RES_COUNT:
		_g_of_r = F.zeros(Defs.RES_COUNT)
		for ri in Defs.RES_COUNT:
			_g_of_r[ri] = DE.good_of_res(ri)
	var g: int = _g_of_r[r]
	if g < 0:
		return
	var got: int = m.take_filled(DE.ACC_GOV, g)
	if got > 0:
		_store(m, hst, r, g, got)
	var stock: int = hst.econ_stock(r)
	var tgt: int = reserve[r]
	if stock < tgt:
		var back: int = m.withdraw(DE.ACC_GOV, g, tgt - stock)
		if back > 0:
			_store(m, hst, r, g, back)
			stock = hst.econ_stock(r)
		var pending := int(ct.state_pending(g)) if ct.has_method("state_pending") else 0
		var short: int = tgt - stock - pending
		if short <= 0:
			return
		if in_arrears():
			_arrears(DE.Tag.STATE_BUY, short * m.price(g))
			return
		if pending == 0 and short >= TENDER_MIN_UNITS and short * DE.BP >= tgt * TENDER_SHARE_BP and ct.has_method("post_state"):
			if int(ct.post_state(g, short, TENDER_DAYS, F.mulbp(short * m.price(g), TENDER_BUDGET_BP))) >= 0:
				return
		m.bid(DE.ACC_GOV, g, maxi(1, F.mulbp(short, STATE_BUY_BP)), DE.CAT_GOV)
	elif stock * DE.BP > tgt * (DE.BP + STATE_BAND_BP):
		if m.price(g) < int(m.ref_cost[g]):
			var back2: int = m.withdraw(DE.ACC_GOV, g, int(m.offered(DE.ACC_GOV, g)))
			if back2 > 0:
				_store(m, hst, r, g, back2)
			return
		var keep: int = maxi(1, F.mulbp(stock - tgt, STATE_SELL_BP))
		var add: int = mini(keep - int(m.offered(DE.ACC_GOV, g)), stock - tgt)
		if add > 0:
			var x: int = hst.econ_remove(r, add)
			if x > 0:
				m.supply_add(DE.ACC_GOV, g, x)

## Goods the state received (purchases, contract deliveries): into colony storage when the good is a stage resource
## and there is room, else back on sale (never lost). Goods with no stage resource are used up by public services.
func receive(g: int, qty: int) -> void:
	if qty <= 0:
		return
	var e = econ()
	var hst = e.host()
	var r := DE.res_of(g)
	if hst != null and r >= 0:
		_store(e.market, hst, r, g, qty)

func _store(m, hst, r: int, g: int, n: int) -> void:
	var added: int = hst.econ_add(r, n)
	if added < n:
		m.supply_add(DE.ACC_GOV, g, n - added)

## Borrow when the treasury runs low (LOW_DAYS of spending), back up to TARGET_DAYS; repay debt from cash above
## REPAY_DAYS (never while in arrears).
func _treasury(e) -> void:
	var led = e.ledger
	var spend := 0
	for t in SPEND_TAGS:
		spend += led.flow(t, DE.PER_DAY)
	var day_need := maxi(1, maxi(spend, public_payroll_day()))
	var bal: int = led.bal(DE.ACC_GOV)
	if bal < day_need * LOW_DAYS:
		_borrow(day_need * TARGET_DAYS - bal, _deficit_cause())
	elif bal > day_need * REPAY_DAYS and led.loan(DE.ACC_GOV) > 0 and not in_arrears():
		var x: int = led.repay(DE.ACC_GOV, F.mulbp(bal - day_need * REPAY_DAYS, REPAY_SHARE_BP), DE.Cause.POLICY)
		repaid_y += x
		if x > 0 and led.loan(DE.ACC_GOV) == 0:
			e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, DE.Cause.POLICY, -DE.BP, -x, 0)

# --- Budget and why (UI) -------------------------------------------------------------------------------------------

## This year's and last year's budget: {"rev": {tag_id: int}, "spend": {tag_id: int}, "rev_prev", "spend_prev",
## "balance", "debt", "interest" (a year at today's loan rate), "borrowed", "repaid", "borrowed_prev", "repaid_prev",
## "other" (net money the budget lines do not explain this year: state office sales, dividends, interest paid ...),
## "arrears", "in_arrears"} (mills).
func budget() -> Dictionary:
	var e = econ()
	var led = e.ledger
	var rev := {}
	var spend := {}
	var rev_p := {}
	var spend_p := {}
	var net := 0
	for t in REV_TAGS:
		rev[DE.TAG_IDS[t]] = led.flow(t, DE.PER_YEAR)
		rev_p[DE.TAG_IDS[t]] = led.flow(t, DE.PER_PREV_YEAR)
		net += led.flow(t, DE.PER_YEAR)
	for t in SPEND_TAGS:
		spend[DE.TAG_IDS[t]] = led.flow(t, DE.PER_YEAR)
		spend_p[DE.TAG_IDS[t]] = led.flow(t, DE.PER_PREV_YEAR)
		net -= led.flow(t, DE.PER_YEAR)
	var bal: int = led.bal(DE.ACC_GOV)
	var debt: int = led.loan(DE.ACC_GOV)
	return {"rev": rev, "spend": spend, "rev_prev": rev_p, "spend_prev": spend_p, "balance": bal, "debt": debt,
		"interest": F.mulbp(debt, int(e.bank.loan_rate_bp(DE.ACC_GOV))), "borrowed": borrowed_y, "repaid": repaid_y,
		"borrowed_prev": borrowed_py, "repaid_prev": repaid_py,
		"other": bal - bal_y0 - net - borrowed_y + repaid_y, "arrears": arrears_owed(), "in_arrears": in_arrears()}

## Why the treasury moved: [{cause, pct_bp, evidence}], top 3. Each government-only budget line's daily rate this
## quarter vs the last quarter (levels in the first quarter); evidence.effect < 0 = it worsened the balance.
func why_treasury() -> Array:
	var e = econ()
	var led = e.ledger
	var dq: int = (int(e.h) % DE.HOURS_PER_QUARTER) / DE.HOURS_PER_DAY + 1
	var prev_any := false
	for t in REV_TAGS + SPEND_TAGS:
		if led.flow(t, DE.PER_PREV_QUARTER) != 0:
			prev_any = true
			break
	var taxed := tax_q >= 0 and _q() - tax_q <= 1
	var items: Array = []
	var tot := 0
	for t in REV_TAGS + SPEND_TAGS:
		var now: int = led.flow(t, DE.PER_QUARTER) / dq
		var was: int = led.flow(t, DE.PER_PREV_QUARTER) / DE.QUARTER_DAYS if prev_any else 0
		var sgn := 1 if REV_TAGS.has(t) else -1
		var eff: int = sgn * (now - was)
		if eff == 0:
			continue
		items.append([absi(eff), _line_cause(t, now - was, taxed), {"tag": DE.TAG_IDS[t], "per_day": now, "per_day_prev": was, "effect": eff}])
		tot += absi(eff)
	items.sort_custom(func(a, b): return a[0] > b[0] or (a[0] == b[0] and String(a[2].tag) < String(b[2].tag)))
	var out: Array = []
	for i in mini(3, items.size()):
		out.append({"cause": items[i][1], "pct_bp": F.ratio_bp(items[i][0], tot), "evidence": items[i][2]})
	return out

func _line_cause(t: int, delta: int, taxed: bool) -> int:
	match t:
		DE.Tag.TAX_INCOME, DE.Tag.TAX_PROFIT, DE.Tag.TAX_SALES, DE.Tag.TAX_LAND:
			if taxed:
				return DE.Cause.TAX
			return DE.Cause.DEMAND_UP if delta > 0 else DE.Cause.DEMAND_DOWN
		DE.Tag.WAGE_PUBLIC:
			return DE.Cause.GOV_SPEND if delta > 0 else DE.Cause.GOV_CUT
		DE.Tag.BENEFIT:
			return DE.Cause.DEMAND_DOWN if delta > 0 else DE.Cause.DEMAND_UP
		DE.Tag.CONTRACT_PAY, DE.Tag.CONTRACT_PENALTY:
			return DE.Cause.CONTRACT
		DE.Tag.SALE_GOV, DE.Tag.STATE_BUY:
			return DE.Cause.SHORTAGE
		DE.Tag.OFFICIAL_SALARY:
			return DE.Cause.OFFICIAL
		DE.Tag.SEIZURE:
			return DE.Cause.CORRUPTION
	return DE.Cause.POLICY

# --- Helpers -------------------------------------------------------------------------------------------------------

func _q() -> int:
	var e = econ()
	return int(e.h) / DE.HOURS_PER_QUARTER if e != null else 0

func _row(bldg: int) -> int:
	for i in pub_jobs.size():
		if int(pub_jobs[i][0]) == bldg:
			return i
	return -1

func _row_jobs(row: Array) -> int:
	return int(row[2]) + int(row[3]) + int(row[4])

## Highest level whose staffing the building's jobs reach (level 1 at least).
func _level_for(si: int, jobs: int) -> int:
	var lvl := 1
	for l in DE.LEVEL_MULT.size():
		if jobs >= int(DE.SECTORS[si].jobs) * int(DE.LEVEL_MULT[l]):
			lvl = l + 1
	return lvl

func _fmt(mills: int) -> String:
	return econ().currency.format(mills)

static func _int_rows(src: Array) -> Array:
	var out: Array = []
	for row in src:
		var r: Array = []
		for v in row:
			r.append(int(v))
		out.append(r)
	return out

# --- Save / snapshot -----------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"tax": F.unpack(tax), "tax_cls": F.unpack(tax_cls), "benefit": benefit, "min_wage": min_wage,
		"pub_wage": F.unpack(pub_wage), "reserve": F.unpack(reserve), "subsidy": F.unpack(subsidy),
		"pub_jobs": pub_jobs.duplicate(true), "owed_w": F.unpack(owed_w), "arrears_on": arrears_on,
		"arrears_cause": arrears_cause, "tax_q": tax_q, "borrowed_y": borrowed_y, "repaid_y": repaid_y,
		"borrowed_py": borrowed_py, "repaid_py": repaid_py, "bal_y0": bal_y0, "pub_cpi": pub_cpi, "land_next": land_next,
		"office_next": office_next, "unpaid_d": F.unpack(_unpaid_d)}

func from_dict(d: Dictionary) -> void:
	reset()
	tax = F.pack(d.get("tax", F.unpack(tax)), DE.TAX_WHICH.size())
	tax_cls = F.pack(d.get("tax_cls", F.unpack(tax_cls)), DE.CLS_COUNT)
	benefit = int(d.get("benefit", 0))
	min_wage = int(d.get("min_wage", 0))
	pub_wage = F.pack(d.get("pub_wage", []), DE.CLS_COUNT)
	reserve = F.pack(d.get("reserve", []), Defs.RES_COUNT)
	subsidy = F.pack(d.get("subsidy", []), DE.G)
	pub_jobs = _int_rows(d.get("pub_jobs", []))
	owed_w = F.pack(d.get("owed_w", []), DE.CLS_COUNT)
	arrears_on = int(d.get("arrears_on", 0))
	arrears_cause = int(d.get("arrears_cause", 0))
	tax_q = int(d.get("tax_q", -1))
	borrowed_y = int(d.get("borrowed_y", 0))
	repaid_y = int(d.get("repaid_y", 0))
	borrowed_py = int(d.get("borrowed_py", 0))
	repaid_py = int(d.get("repaid_py", 0))
	bal_y0 = int(d.get("bal_y0", 0))
	pub_cpi = int(d.get("pub_cpi", 0))
	land_next = int(d.get("land_next", -1))
	office_next = int(d.get("office_next", -1))
	if d.has("unpaid_d"):
		_unpaid_d = F.pack(d.unpaid_d, ARR_TAGS.size())

func snapshot_part() -> Dictionary:
	var e = econ()
	return {"tax": {"income": tax[0], "profit": tax[1], "sales": tax[2], "land": tax[3], "income_cls": tax_cls.duplicate()},
		"benefit": benefit, "min_wage": min_wage, "pub_wage": pub_wage.duplicate(),
		"cash": e.ledger.bal(DE.ACC_GOV), "debt": e.ledger.loan(DE.ACC_GOV), "payroll_day": public_payroll_day(),
		"budget": budget(), "why": why_treasury(), "reserve": reserve.duplicate(), "subsidy": subsidy.duplicate(),
		"pub_jobs": pub_jobs.duplicate(true)}

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L4 bodies.
## Effective tax rate, bp. which in DE.TAX_WHICH; cls -1 = the headline rate, 0..3 = that class's income rate.
## (L2's market already calls tax_bp("sales", -1) when present.)
func tax_bp(which: String, cls: int) -> int:
	var i := DE.TAX_WHICH.find(which)
	if i < 0:
		return 0
	if i == 0 and cls >= 0 and cls < DE.CLS_COUNT:
		return tax_cls[cls]
	return tax[i]

## Minimum wage in force today, mills/day (L2's labour calls it when present). 0 = off.
func min_wage_now() -> int:
	return min_wage
