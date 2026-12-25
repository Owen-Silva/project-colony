extends "res://sim/econ/econ_module.gd"
## L4 (state) owns this file. Budget, taxes, public payroll, benefits, the state trading office and the debt
## (model 3.4, 3.5, 4.6, 5.2, 7.4). The treasury is ledger.bal(ACC_GOV); government debt is ledger.loan(ACC_GOV)
## (bonds held by the bank: the bank decides in bank.lend_to whether to lend; the treasury pays their interest itself).
##
## Day end, slot 5 (day_payroll_tax): income tax on the wages firms just paid (firms.wages_paid_day) and on owners'
## dividends, then public wages (wages owed from earlier days first), income tax withheld on them, then the day's bond
## interest, then benefits.
## Day end, slot 11 (day_close): land tax, subsidies, the state trading office, borrowing / repaying, the year roll;
## at quarter end the bond news edge and the restructuring test.
## Fiscal rules (model 4.6 / 5.2, inherited from L2b's stand-in Synth in tools/econ_sim.gd, lead decision C): a deficit
## is borrowed from the bank as it falls due (ledger.lend: new money); cash above CASH_DAYS of outlays repays bonds
## (ledger.repay: money burnt); bonds pay the policy rate + the debt premium (bank.loan_rate_bp); at GOV_DEBT_MAX_BP
## (150 %) of GDP the bank buys no new bonds and public pay prorates (the labour board sees the share really paid, so
## unpaid staff can leave for paying jobs). Profit tax is L3's (firms._review, quarterly, at tax_bp("profit")).
## Debt restructuring (lead decision B): at quarter end, when the state is at the bank's stop and the quarter's bond
## interest is at least RESTRUCT_INT_BP of its taxes, bonds are written off down to RESTRUCT_TO_BP of GDP
## (bank.write_off_gov: the bank's equity takes the loss; unpaid interest is forgiven); news POLICY_CHANGE
## POL_RESTRUCTURE, cause RATE (the interest burden), a = written off, b = debt after.
##
## Fiscal crisis (no dice, every difficulty): when a bill is due and the treasury is short the state asks the bank for
## the gap (one request per phase). If the bank refuses, bills are paid in a fixed order with what is left and the rest
## goes into ARREARS, logged at the moment it starts (POLICY_CHANGE POL_ARREARS, a = unpaid, b = the bill's tag, cause
## = what drove the deficit, or CREDIT_TIGHT when the bank itself is weak). Paid first .. unpaid first:
## officials' salaries (L7, slot 4) > public wages (owed, paid first when cash returns; prorated over the classes) >
## bond interest (owed to the bank, paid first from the next cash; forgiven in a restructuring) > benefits (lost) >
## contract payments (owed in the contract, contracts.gd) > state office purchases (stop) > subsidies (suspended).
## While in arrears no new contracts are accepted and no debt is repaid. Arrears clear (logged, a = 0) the first day
## a group is paid in full with nothing still owed.

const Defs = preload("res://sim/defs.gd")
const News = preload("res://sim/econ/news.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

# --- tunables (move to defs_econ)
const CASH_DAYS := 1                 # deficits borrow what falls due; cash above this many days of outlays ...
const REPAY_SHARE_BP := 10000        # ... repays bonds (all of it: model 4.6, the L2b stand-in's rule)
const RESTRUCT_INT_BP := 5000        # restructure when the quarter's bond interest >= half the quarter's taxes ...
const RESTRUCT_TO_BP := 10000        # ... at the bank's debt stop: bonds written off down to 100 % of GDP
const STOP_SLACK_BP := 10            # a refusal with debt within 0.1 point of the stop is "at the stop" (rounding)
const WAGE_ROUNDS := 32              # bound on the withheld-tax rounds of a short public payroll (each pays its tax rate)
const BOND_NEWS_BP := 100            # a quarter's net borrowing (or repaying) of >= 1 % of GDP is news when it turns
const LAND_VALUE_DAYS := 60          # land value of a level-1 site = 60 days of the labour wage (x firms.mult_bp)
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
const PUB_YIELD_BP := 1000           # lane econ-balance: citizens town, at most 10 % of a class's public headcount a day
                                    # gives way to family firms' unfilled posts (ECON_CONTRACT 3.1a step 5)
const PUB_KEEP_BP := 5000            # ... never below half the class's public posts (the rows the handover left)

## Arrears groups (bit k of arrears_on) and the ledger tag each group's bill carries.
const ARR_TAGS := [DE.Tag.WAGE_PUBLIC, DE.Tag.BENEFIT, DE.Tag.CONTRACT_PAY, DE.Tag.STATE_BUY, DE.Tag.SUBSIDY,
	DE.Tag.INTEREST_LOAN]
const ARR_INTEREST := 5              # ARR_TAGS index of bond interest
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
var reserve_own := {}                # Defs resource -> true: the player set that reserve himself (reserve_kept); no entry: the
                                     # charter's. Saved only when there is one: a save without it has the charter's only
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
var owed_i := 0                      # bond interest owed to the bank and not paid yet (arrears), mills
var paid_bp := DE.BP                 # share of today's public pay the treasury could pay (posted to the labour board)
var q_bonds := 0                     # bonds issued minus repaid this quarter, mills
var bond_dir := 0                    # +1 deficits financed by bonds, -1 surpluses repay them, 0 neither (news edge)
var int_due_q := 0                   # bond interest due this quarter, mills (the restructuring test)
var stop_q := false                  # the bank refused the state at its debt stop this quarter
var restructures := 0                # debt restructurings so far
var restruct_h := -1                 # hour of the last one
var keep_cash := 0                   # v021-govborrow: cash the player chose to borrow (mills). The day-end repay pass
                                     # leaves it; it shrinks as the treasury spends below it or the player pays back
var last_note := ""                  # the toast of the last Borrow / Pay back (not saved: read right after the command)

var _unpaid_d := PackedInt64Array()  # today's unpaid bills per arrears group (saved; reset at every day close)
var _g_of_r := PackedInt64Array()    # derived: DE good of each Defs resource (-1 = none), built on first use
var _bres := {}                       # derived (lane fs-fix-econ #1): Defs resource -> true for building materials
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
	reserve_own = {}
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
	owed_i = 0
	paid_bp = DE.BP
	q_bonds = 0
	bond_dir = 0
	int_due_q = 0
	stop_q = false
	restructures = 0
	restruct_h = -1
	keep_cash = 0
	_unpaid_d = F.zeros(ARR_TAGS.size())

## Charter: public jobs from the stage 1-3 buildings, public wages = market wage guess, benefit ON (DESIGN default).
## (labor.charter_init posts the same jobs for ACC_GOV at the same wages.)
func charter_init(inp: Dictionary) -> void:
	pub_jobs = _int_rows(inp.get("pub_jobs", []))
	for c in DE.CLS_COUNT:
		pub_wage[c] = DE.WAGE_LAB_START * int(DE.CLS_WAGE_MULT_BP[c]) / DE.BP
	benefit = F.mulbp(DE.WAGE_LAB_START, DE.BENEFIT_START_BP)
	var rs: Array = inp.get("reserve", [])
	reserve_own = {}
	for r in Defs.RES_COUNT:
		reserve[r] = int(rs[r]) if r < rs.size() else 0
	# Lane fs-econ (qa-1216 #7, run1 charter_store_kept: stone 74 -> 69 at signing; run2 s23: the office offered the
	# store's 23 stone at hour 2, unsold 5 days, while the barracks waited on stone 0): the colony's reserve named only
	# food, so every building material the public store held was "surplus" and went on sale, never bought back. In a
	# citizens town the office now keeps the public store's building materials at signing (any good a building costs),
	# and buys back what building draws down: the state's own demand for the firms' logs, stone and planks.
	var ps: Array = inp.get("public_stock", [])
	if not ps.is_empty():
		for r in _build_res():
			if r < ps.size():
				reserve[r] = maxi(reserve[r], int(ps[r]))
	bal_y0 =public_payroll_day() * DE.CHARTER_GOV_DAYS     # the charter grant (econ.charter mints it next)

## Lane fs-econ-4 (Owen 12-16, "Balanced start + warning"): a citizens town's starting taxes cover the public payroll.
## Run by econ.charter after the handover. At signing the handed-over firms hold no workers yet (they hire from the
## next hours) and the firms entry.charter_round founds hold none either, so the wage base here is almost all the
## state's own payroll and k comes out the same before or after charter_round; the state knows its daily bills:
##     S   = public wages (GOV workers x pub_wage) + benefits (unemployed x benefit) + officials' salaries, a day
##     W_c = class-c wages paid a day (the state's and every firm's workers x the wage each pays)
## Sales, profit and land taxes have no base yet (nothing sold, no profit booked), so the income tax carries it: the
## whole progressive schedule (and the headline rate) is scaled by the smallest k >= 1 with
##     sum_c min(cap, tax_cls[c] x k) x W_c >= S
## (public wages are taxed at source, so the state's net cost of its staff is what the private wages' tax must cover).
## A class at the cap (60 %) stops there; if the cap still leaves a gap, the Tax rates card says so (page_levers).
## The player can change every rate afterwards. Returns k in bp (BP = the defaults were enough). Logged as a
## TAX_CHANGE, cause CHARTER, when it raises the rate.
func balanced_start() -> int:
	var e = econ()
	var lab = e.labor
	var hh = e.households
	var wc := F.zeros(DE.CLS_COUNT)
	var need := 0
	var nacct: int = lab.em_work.size() / DE.WORK_CLS
	for a in nacct:
		for c in DE.WORK_CLS:
			var i: int = a * DE.WORK_CLS + c
			var w: int = int(lab.em_work[i]) * (pub_wage[c] if a == DE.ACC_GOV else int(lab.em_wage[i]))
			wc[c] += w
			if a == DE.ACC_GOV:
				need += w
	for c in DE.WORK_CLS:
		need += int(hh.unemp(c)) * benefit
	var off = e.officials
	if off != null and off.salary.size() > 0:
		for r in off.salary.size():
			need += int(off.salary[r])
	var cap := int(DE.TAX_CAP_BP[0])
	if need <= 0 or _income_at(wc, DE.BP, cap) >= need:
		return DE.BP
	var lo := DE.BP
	var hi := DE.BP
	var low_rate := cap
	for c in DE.CLS_COUNT:
		if tax_cls[c] > 0:
			low_rate = mini(low_rate, int(tax_cls[c]))
	hi = maxi(DE.BP, F.muldiv(cap, DE.BP, maxi(1, low_rate)) + 1)    # every class at the cap
	if _income_at(wc, hi, cap) < need:
		lo = hi
	else:
		while hi - lo > 1:
			var mid := (lo + hi) / 2
			if _income_at(wc, mid, cap) >= need:
				hi = mid
			else:
				lo = mid
		lo = hi
	var old := int(tax[0])
	for c in DE.CLS_COUNT:
		tax_cls[c] = mini(cap, F.mulbp(int(tax_cls[c]), lo))
	tax[0] = mini(cap, F.mulbp(old, lo))
	if int(tax[0]) != old:
		e.news.log(DE.NewsKind.TAX_CHANGE, 0, DE.Cause.CHARTER, int(tax[0]) - old, int(tax[0]), -1)
	return lo

## Income tax a day on the class wage bills wc with the schedule scaled by k (bp), each class capped.
func _income_at(wc: PackedInt64Array, k: int, cap: int) -> int:
	var t := 0
	for c in DE.WORK_CLS:
		t += F.mulbp(wc[c], mini(cap, F.mulbp(int(tax_cls[c]), k)))
	return t

## Lane fs-econ: the resources any buildable building costs (ascending; Defs.BUILDINGS, read once at the charter),
## less the goods households buy for a need (DE.NEEDS: meals, cloth): those stay on the office's surplus rule.
static func _build_res() -> Array:
	var need := {}
	for row in DE.NEEDS:
		for gid in row.goods:
			need[String(gid)] = true
	var out: Array = []
	for k in Defs.BUILDINGS:
		var d: Dictionary = Defs.BUILDINGS[k]
		if not bool(d.get("buildable", true)):
			continue
		var cost: Array = d.get("cost", [])
		for r in cost.size():
			if int(cost[r]) > 0 and not out.has(r) and r < Defs.RES_IDS.size() and not need.has(String(Defs.RES_IDS[r])):
				out.append(r)
	out.sort()
	return out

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
## treasury balance afterwards.
func ensure_cash(amt: int, cause: int) -> int:
	var led = econ().ledger
	var bal: int = led.bal(DE.ACC_GOV)
	if amt > bal:
		_borrow(amt - bal, cause)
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

## Everything the state owes and has not paid (public wages + bond interest + contract payments), mills.
func arrears_owed() -> int:
	var s := owed_i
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
	if got < need and int(e.bank.debt_gdp_bp()) >= int(e.bank.GOV_DEBT_MAX_BP) - STOP_SLACK_BP:
		stop_q = true
	if got > 0:
		borrowed_y += got
		q_bonds += got
		# News when the state goes into debt; after that once a quarter when the direction turns (_bond_news).
		if before == 0:
			e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, cause, DE.BP, got, e.ledger.loan(DE.ACC_GOV))
			bond_dir = 1
	return got

## Why Borrow would lend nothing ("" even for a partial lend). The box and borrow_cmd already know the room.
func borrow_why(amt: int, room: int = -1) -> String:
	if room < 0:
		room = debt_room()
	if amt > 0 and room > 0:
		return ""
	var e = econ()
	if int(e.bank.debt_gdp_bp()) >= int(e.bank.GOV_DEBT_MAX_BP) - STOP_SLACK_BP:
		return "The bank will not lend the state more: debt %s is at its limit of %s of GDP." % [_fmt(e.ledger.loan(DE.ACC_GOV)),
			_pct(int(e.bank.GOV_DEBT_MAX_BP))]
	return "The bank has nothing to lend the state right now (its lending is at its limit)."

## v021-govborrow (Owen 12-11): the player borrows amt for the state through the same lend path as a deficit (the bank
## lends up to its credit limit: part, or nothing). What is lent is kept (keep_cash) so the day-end repay pass does not
## pay it straight back. News POL_BORROW (cause PLAYER). Returns "" (last_note = the toast) or why nothing was lent.
func borrow_cmd(amt: int, cause: int) -> String:
	var room := debt_room()
	var why := borrow_why(amt, room)
	if why != "":
		return why
	var e = econ()
	var led = e.ledger
	var before: int = led.loan(DE.ACC_GOV)
	# Ask only for what the bank will lend: a player's borrowing past the limit is a partial lend, not a refused bill
	# (asking more would count as refused credit and could set the debt stop, which is for bills the bank refuses).
	var got := _borrow(mini(amt, room), cause)
	if got <= 0:
		return borrow_why(amt, 0)
	keep_cash += got
	var after: int = led.loan(DE.ACC_GOV)
	if before > 0:      # _borrow logs the first borrowing itself
		e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, cause, DE.BP, got, after)
	if got < amt:
		last_note = "The bank lent only %s of the %s asked: that is all it will lend the state now. Debt %s." % [
			_fmt(got), _fmt(amt), _fmt(after)]
	else:
		last_note = "The state borrowed %s. Debt %s. The cash stays in the treasury until it is spent or paid back." % [
			_fmt(got), _fmt(after)]
	return ""

## v021-govborrow: the player pays amt of the debt back from the treasury, never below one day of outlays
## (CASH_DAYS x day_need, the same floor as the day-end repay pass) and never while in arrears. The kept cash shrinks
## by what is paid. News POL_BORROW (cause PLAYER). Returns "" (last_note = the toast) or why nothing was paid.
func repay_cmd(amt: int, cause: int) -> String:
	var e = econ()
	var led = e.ledger
	var debt: int = led.loan(DE.ACC_GOV)
	if debt <= 0:
		return "The state has no debt to pay back."
	if in_arrears():
		return "The state is behind on its bills (%s owed): it pays those before it pays back the bank." % _fmt(arrears_owed())
	var bal: int = led.bal(DE.ACC_GOV)
	var floor_c := day_need() * CASH_DAYS
	var can := mini(mini(amt, debt), maxi(0, bal - floor_c))
	if can <= 0:
		return "Nothing spare to pay back: the treasury (%s) keeps %s for a day of bills." % [_fmt(bal), _fmt(floor_c)]
	var x: int = led.repay(DE.ACC_GOV, can, cause)
	repaid_y += x
	q_bonds -= x
	keep_cash = maxi(0, keep_cash - x)
	var after: int = led.loan(DE.ACC_GOV)
	e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, cause, -DE.BP, -x, after)
	if after == 0:
		bond_dir = 0
		keep_cash = 0
	if x >= amt:
		last_note = "Paid back %s. Debt %s." % [_fmt(x), _fmt(after)]
	elif after == 0:
		last_note = "Paid back %s: the whole debt." % _fmt(x)
	else:
		last_note = "Paid back %s of the %s asked: the treasury keeps %s for a day of bills. Debt %s." % [_fmt(x),
			_fmt(amt), _fmt(floor_c), _fmt(after)]
	return ""

## One day of the state's outlays (the day-end repay floor): today's spending or the public payroll, whichever is
## more, plus today's bond interest (>= 1 mill).
func day_need() -> int:
	var e = econ()
	var spend := 0
	for t in SPEND_TAGS:
		spend += e.ledger.flow(t, DE.PER_DAY)
	return maxi(1, maxi(spend, public_payroll_day()) + int(e.bank.gov_interest_due()))

static func _pct(bp: int) -> String:
	return ("%d%%" % (bp / 100)) if bp % 100 == 0 else ("%d.%d%%" % [bp / 100, (bp % 100) / 10])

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
		lab.post(DE.ACC_GOV, cls, maxi(lab.wanted_at(DE.ACC_GOV, cls), _pub_auth(cls)), _pub_pay(cls),
			DE.Cause.GOV_CUT if pub_wage[cls] < old else DE.Cause.GOV_SPEND)
	_policy(News.POL_PUB_WAGE, cause, old, pub_wage[cls], cls)

## Jobs at public building bldg: n split by the building's class mix; the public sector's posts change by the
## difference (cuts are layoffs now, cause GOV_CUT; new posts fill at the next match).
func set_jobs(bldg: int, n: int, cause: int = DE.Cause.PLAYER) -> void:
	# Lane v021-crewsim: in a chartered citizens town with jobs on the sunrise's sync_crew_rows sets every row from the
	# works crew, so a row set here was gone by morning (the Labour minister's lever was dead). There the lever sets
	# the building's staff count (the Works crew -/+ path); the next sunrise hires or trims to it and the rows follow.
	var col = econ().host()
	var cit = col.get("cit") if col != null else null
	if cit != null and col.get("cit_host") != null and cit.crew_money():
		# The news reports a change of the setting (the staff count kept), not of who is at work right now: a
		# building at 0 of 2 set to 0 is still a lever pulled.
		var sc: int = col.cit_host.pub_jobs_scale()
		var was: int = int(col.cit_host.pub_staff_want(bldg)) * sc
		if col.cit_host.pub_jobs_set(bldg, n) != "":
			return
		var now: int = int(col.cit_host.pub_staff_want(bldg)) * sc
		if now != was:
			econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_JOBS, cause, F.ratio_bp(now - was, was), now, bldg)
		return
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

## Lane v021-crewwage (a chartered citizens town with jobs on; host_colony.crew_posts_sync calls it at each sunrise):
## the public posts follow the town's works crew with the charter's own rule (econ_charter_input: a building's
## visible workers x scale; the crew with no public building of its own are booked to the camp row, the supply
## crate). at = {bldg: crew members working there}, crew_n = the whole crew, camp = the crate's id. Every row is
## set; a row of a building nobody of the crew works goes to 0 posts. The camp row is the crate's row, else the first
## row with no sector, else a new [camp, -1, 0, 0, 0] row. The class posts change by the difference (as set_jobs:
## cuts are layoffs, new posts fill at the next match), quietly (a daily sync is not a policy change for the news).
## So the whole public payroll is the crew x scale: hiring adds public wages, firing takes them away.
func sync_crew_rows(at: Dictionary, crew_n: int, camp: int, scale: int) -> void:
	var ci := -1
	for i in pub_jobs.size():
		if int(pub_jobs[i][0]) == camp and camp != 0:
			ci = i
			break
	if ci < 0:
		for i in pub_jobs.size():
			if int(pub_jobs[i][1]) < 0:
				ci = i
				break
	if ci < 0 and crew_n > 0:
		pub_jobs.append([camp, -1, 0, 0, 0])
		ci = pub_jobs.size() - 1
	var rowed := 0
	for i in pub_jobs.size():
		if i != ci:
			rowed += int(at.get(int(pub_jobs[i][0]), 0))
	var d := F.zeros(DE.WORK_CLS)
	for i in pub_jobs.size():
		var row: Array = pub_jobs[i]
		var n: int = int(at.get(int(row[0]), 0)) if i != ci else maxi(0, crew_n - rowed)
		var si := int(row[1])
		var mix: Array = DE.SECTORS[si].cls_bp if si >= 0 else DE.PUBLIC_DEFAULT_CLS_BP
		var split := F.alloc_largest_remainder(n * scale, F.pack(mix))
		for c in DE.WORK_CLS:
			d[c] += split[c] - int(row[2 + c])
			row[2 + c] = split[c]
	var tot := F.zeros(DE.WORK_CLS)
	for row in pub_jobs:
		for c in DE.WORK_CLS:
			tot[c] += int(row[2 + c])
	var lab = econ().labor
	for c in DE.WORK_CLS:
		var was: int = lab.wanted_at(DE.ACC_GOV, c)
		if d[c] != 0 or was > tot[c]:
			# Lane v021-oldpay: the posts the state let go (_pub_posts: the labour-force shed, _cit_yield) are carried as
			# the gap between its rows and its wanted posts. A gap wider than the new rows (a save from before the crew
			# sync: the camp's handover row of 607 posts with ~315 wanted, then a crew of 10 = 50 posts) used to post 0,
			# so the crew's posts stayed empty and unpaid for good; the posts then start again from the rows (the daily
			# shed / yield rules apply to them as before). Never above the rows: such a save can also want more of a
			# class than its rows hold (2 professionals on 0 rows), which hired workers nobody sees. Unchanged while
			# the wanted posts fit the rows.
			var want: int = was + d[c]
			if want < 0:
				want = tot[c]
			want = mini(want, tot[c])
			lab.post(DE.ACC_GOV, c, want, _pub_pay(c), DE.Cause.GOV_CUT if want < was else DE.Cause.GOV_SPEND)

## Lane v021-crewwage: today's public wage bill at the staff the state has (heads x the public wage, mills), the
## heads, and the treasury balance: what the Works crew tab says after the charter. Read only.
func crew_wage_day() -> Dictionary:
	var lab = econ().labor
	var heads := 0
	var bill := 0
	var cls: Array = []
	for c in DE.WORK_CLS:
		var w: int = int(lab.workers_at(DE.ACC_GOV, c))
		heads += w
		bill += w * pub_wage[c]
		cls.append([w, int(pub_wage[c])])
	var posts := 0
	for row in pub_jobs:
		posts += _row_jobs(row)
	return {"heads": heads, "bill": bill, "posts": posts, "cls": cls, "treasury": int(econ().ledger.bal(DE.ACC_GOV))}

func set_reserve(r: int, n: int, cause: int = DE.Cause.PLAYER) -> void:
	if r >= 0 and r < reserve.size():
		var old: int = reserve[r]
		reserve[r] = maxi(0, n)
		if cause == DE.Cause.PLAYER:
			reserve_own[r] = true
		else:
			reserve_own.erase(r)
		_policy(News.POL_RESERVE, cause, old, reserve[r], r)

## small-5: reserve r is the town's own number again, by the charter's rule (Colony.econ_reserve_auto): reserve_kept
## counts it like the charter's, and a player's number no longer stands for good.
func auto_reserve(r: int, cause: int = DE.Cause.PLAYER) -> void:
	if r < 0 or r >= reserve.size():
		return
	var hst = econ().host()
	var old: int = reserve[r]
	var was_own: bool = reserve_own.has(r)
	reserve_own.erase(r)
	reserve[r] = maxi(0, int(hst.econ_reserve_auto(r, _is_bres(r)))) if hst != null and hst.has_method("econ_reserve_auto") else 0
	# small-6: a line of its own, also where the number stays: the last one said "your decision", and that is over
	if was_own or old != reserve[r]:
		econ().news.log(DE.NewsKind.POLICY_CHANGE, News.POL_RESERVE_AUTO, cause,
			F.ratio_bp(reserve[r] - old, old) if old > 0 else DE.BP, reserve[r], r)

## Lane reserve-cap (space-032 seeds 5 and 7: the charter's reserve of a building material is all the public store held
## that day, workshops and research huts never went under it, and two towns of twelve stood still for good): what counts of
## good r's reserve. One the player set himself: all of it. The charter's: at most one building's worth (host
## econ_build_floor), in a citizens town and for the building materials the charter sets; any other reserve as it stands.
func reserve_kept(e, hst, r: int) -> int:
	if r < 0 or r >= reserve.size():
		return 0
	var n: int = reserve[r]
	if n <= 0 or reserve_own.has(r) or e.cit_hand.is_empty() or not hst.has_method("econ_build_floor"):
		return n
	return mini(n, int(hst.econ_build_floor(r))) if _is_bres(r) else n

## Is r a building material (_build_res, read once)?
func _is_bres(r: int) -> bool:
	if _bres.is_empty():
		for q in _build_res():
			_bres[int(q)] = true
	return _bres.has(r)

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

## Lane v021-statefirm: the player's jobs or pay order for company fid (CE.set_state_firm). Only a fully state-owned
## company takes one. It still pays from its own cash and bank loans under the usual distress and bankruptcy rules.
func set_state_firm(fid: int, what: String, n: int) -> String:
	var e = econ()
	var st: int = e.firms.status_of(fid)
	if st == DE.FS_FREE or st == DE.FS_LIQUIDATING:
		return "There is no such company."
	var nm: String = e.firms.name_of(fid)
	var stake := int(e.firms.gov_stake(fid))
	if stake < DE.BP:
		return "The state holds %d %% of %s: only a fully state-owned company takes jobs and pay orders. Nationalise it first." % [stake / 100, nm]
	e.firms.set_state_plan(fid, what, n)
	return ""

## Lane v021-govfix G4: sell the state's stake in company fid back to the owners' pool at fair value (no premium; the
## inverse of nationalize). The treasury gets the price; the company, its jobs and its wages stay as they are. A listed
## company's state shares trade on the exchange instead (exchange keeps the stake in step with its shares).
func privatize_firm(fid: int, cause: int = DE.Cause.PLAYER) -> String:
	var e = econ()
	var st: int = e.firms.status_of(fid)
	if st == DE.FS_FREE or st == DE.FS_LIQUIDATING:
		return "There is no such company."
	var nm: String = e.firms.name_of(fid)
	var stake := int(e.firms.gov_stake(fid))
	if stake <= 0:
		return "The state holds no part of %s." % nm
	if e.exchange.listed(fid):
		return "%s is listed: sell the state's shares on the Exchange page." % nm
	var price := F.muldiv(fair_value(fid), stake, DE.BP)
	var own: int = e.ledger.bal(DE.ACC_HH + DE.Cls.OWN)
	if own < price:
		return "The owners cannot raise %s for %s (they hold %s)." % [_fmt(price), nm, _fmt(own)]
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_GOV, price, DE.Tag.STATE_SALE, cause)
	e.firms.set_gov_stake(fid, 0, DE.Cause.CONTROL)
	e.news.log(DE.NewsKind.PRIVATIZED, -1, cause, 0, fid, price)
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
	var wt := 0
	var bt := 0
	var i_due: int = int(e.bank.gov_interest_due())
	int_due_q += i_due
	var it: int = i_due + owed_i
	for c in DE.WORK_CLS:
		wb[c] = int(lab.workers_at(DE.ACC_GOV, c)) * pub_wage[c] + owed_w[c]
		bb[c] = int(hh.unemp(c)) * benefit
		wt += wb[c]
		bt += bb[c]
	if wt + it + bt <= 0:
		return
	var led = e.ledger
	ensure_cash(wt + it + bt, DE.Cause.DEFICIT)
	# 1. Public wages (owed first), prorated over the classes when the treasury is short (the rest is owed). The income
	# tax withheld on them comes back to the treasury at once; while wages are still unpaid it goes to the wages too
	# (rounds shrink by the tax rate; the last one withholds 0 mills), never to the bonds.
	var wpay := F.zeros(DE.WORK_CLS)
	var left := wb.duplicate()
	var lt := wt
	for rnd in WAGE_ROUNDS:
		var cash: int = led.bal(DE.ACC_GOV)
		if lt <= 0 or cash <= 0:
			break
		var x := _prorate(left, lt, cash)
		for c in DE.WORK_CLS:
			if x[c] > 0:
				led.transfer(DE.ACC_GOV, DE.ACC_HH + c, x[c], DE.Tag.WAGE_PUBLIC, DE.Cause.GOV_SPEND)
				collect(DE.ACC_HH + c, F.mulbp(x[c], tax_cls[c]), DE.Tag.TAX_INCOME, DE.Cause.TAX)
				wpay[c] += x[c]
				left[c] -= x[c]
				lt -= x[c]
	for c in DE.WORK_CLS:
		if left[c] > 0:
			_arrears(DE.Tag.WAGE_PUBLIC, left[c])
		owed_w[c] = left[c]
	_set_paid(lab, DE.BP if lt <= 0 else F.ratio_bp(wt - lt, wt))
	# 2. Bond interest (after the public wages: interest never strands the public staff); the unpaid rest is owed.
	if it > 0:
		var pi: int = pay_bill(DE.ACC_BANK, it, DE.Tag.INTEREST_LOAN, DE.Cause.RATE)
		e.bank.note_gov_interest(pi)
		owed_i = it - pi
	# 3. Benefits, prorated over the classes from what is left (the unpaid rest is lost).
	var bpay := _prorate(bb, bt, led.bal(DE.ACC_GOV))
	for c in DE.WORK_CLS:
		if bpay[c] > 0:
			led.transfer(DE.ACC_GOV, DE.ACC_HH + c, bpay[c], DE.Tag.BENEFIT, DE.Cause.GOV_SPEND)
		if bpay[c] < bb[c]:
			_arrears(DE.Tag.BENEFIT, bb[c] - bpay[c])

## Split cash (>= 0) over the bills (total = their sum) pro rata, never more than a bill: largest remainder, no mill
## lost or made. All bills in full when the cash covers the total.
static func _prorate(bills: PackedInt64Array, total: int, cash: int) -> PackedInt64Array:
	if cash >= total:
		return bills.duplicate()
	if cash <= 0 or total <= 0:
		return F.zeros(bills.size())
	# Weights in bp of the total (bills x cash would overflow int64 at decades of inflation).
	var w := F.zeros(bills.size())
	for i in bills.size():
		w[i] = F.ratio_bp(bills[i], total)
	var out := F.alloc_largest_remainder(cash, w)
	for i in bills.size():
		out[i] = mini(out[i], bills[i])
	return out

## Public pay actually paid today, as the labour board sees it: the public wage x the share the treasury paid.
func _pub_pay(c: int) -> int:
	return pub_wage[c] if paid_bp >= DE.BP else maxi(1, F.mulbp(pub_wage[c], paid_bp))

## The treasury paid share bp of today's public pay: when it changes, every public post is re-offered at the pay
## really paid (staff who go unpaid leave for paying jobs; full pay again re-offers the public wage).
func _set_paid(lab, share: int) -> void:
	share = clampi(share, 0, DE.BP)
	if share == paid_bp:
		return
	paid_bp = share
	var why := DE.Cause.CREDIT_TIGHT if share < DE.BP else DE.Cause.CREDIT_EASY
	for c in DE.WORK_CLS:
		lab.post(DE.ACC_GOV, c, lab.wanted_at(DE.ACC_GOV, c), _pub_pay(c), why)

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
	var y: int = _cit_yield(lab, c, have)
	var tb: int = _cit_takeback(lab, c, posted, have, cap) if y == 0 and have <= cap else 0
	# Lane fs-econ-4: in the charter's first quarter (3 days) these cuts are the charter's own doing (the camp posts meet
	# the new labour market and the family firms; the 20-family test town still sheds 7 labourers at the second day
	# close), so the news names it: "...lost their job: the town charter." Never "a policy change" nobody made.
	var cut_cause := DE.Cause.CHARTER if int(econ().h) < DE.QUARTER_DAYS * DE.HOURS_PER_DAY else DE.Cause.POLICY
	if have > cap:
		want = mini(posted, maxi(cap, have - maxi(1, have * PUB_SHED_BP / DE.BP)))
		cause = cut_cause
	elif y > 0:
		want = mini(posted, have) - y
		cause = cut_cause
	elif tb > 0:
		want = posted + tb
		cause = DE.Cause.GOV_SPEND
	elif _pub_pay(c) * DE.BP < int(lab.wage(c)) * (DE.BP - PUB_LAG_BP):
		want = mini(posted, have - have * PUB_ATTRITION_BP / DE.BP)     # freeze (never a cut below headcount at 0)
	if want != posted:
		lab.post(DE.ACC_GOV, c, want, _pub_pay(c), cause)

## Quarterly public pay review: public pay follows the class market wage (raises only, cause WAGE_COST): pay fixed at
## the charter level fell to a tenth of market pay within decades and the state's posts drained away; pay indexed to the
## CPI instead ran to 3x the market wage within 10 years (shortage inflation fed the CPI), so the state held ~80 % of the
## labour force and private firms could not hire (econint-econ3 A/B: hands_off pop end 2008/1815 -> 2100/2200).
func _pay_review(e) -> void:
	var cpi: int = e.stats.indicator(DE.Ind.CPI)
	var lab = e.labor
	for c in DE.WORK_CLS:
		var mw: int = int(lab.wage(c))
		if mw > pub_wage[c]:
			pub_wage[c] = mw
			lab.post(DE.ACC_GOV, c, lab.wanted_at(DE.ACC_GOV, c), _pub_pay(c), DE.Cause.WAGE_COST)
	pub_cpi = maxi(pub_cpi, cpi)

## Public posts of class c at the public buildings (pub_jobs).
## Lane econ-balance (ECON_CONTRACT 3.1a step 5): in a citizens town (econ.cit_hand set by the handover) the state's
## posts give way to the family firms. Public headcount never quits (QUIT_BP x 54 workers truncates to 0 a day) and
## its posts were the camp's, so the skilled class sat in the state while the mill and the bakery (half skilled) could
## not hire. When the firms' class-c posts left open after the day's match exceed the unemployed, the state lets go
## of that many workers (at most PUB_YIELD_BP of its headcount a day, at least 1, never below PUB_KEEP_BP of its
## posts); they are in the pool at the next match. Integer, account order; no new saved state. Elsewhere 0.
func _cit_yield(lab, c: int, have: int) -> int:
	var e = econ()
	if e.cit_hand.is_empty():
		return 0
	var keep: int = _pub_auth(c) * PUB_KEEP_BP / DE.BP
	if have <= keep:
		return 0
	var vac_n := 0
	var n_acct: int = lab.em_want.size() / DE.WORK_CLS
	for a in n_acct:
		if a == DE.ACC_GOV:
			continue
		var i: int = a * DE.WORK_CLS + c
		vac_n += maxi(0, int(lab.em_want[i]) - int(lab.em_work[i]))
	var hh = e.households
	vac_n -= maxi(0, int(hh.lf_c[c]) - int(hh.emp_c[c]))
	if vac_n <= 0:
		return 0
	return mini(mini(vac_n, maxi(1, have * PUB_YIELD_BP / DE.BP)), have - keep)

## Lane fs-econ: _cit_yield's way back. The posts the state yielded to the family firms were never posted again, so
## once those firms shed staff (or never hired them) the class sat unemployed beside the empty public buildings: in
## the --cit harness a day-3 entry round left ~80 public posts empty for years (u 28-34 % vs 22 %). When the class's
## unemployed exceed the firms' open class-c posts, the state posts back up to that slack (at most PUB_YIELD_BP of
## its headcount a day, at least 1), never above its buildings' rows (_pub_auth) or the labour-force cap; they fill
## from the unemployed at the next match. Integer, account order; no new saved state. Elsewhere 0.
func _cit_takeback(lab, c: int, posted: int, have: int, cap: int) -> int:
	var e = econ()
	if e.cit_hand.is_empty():
		return 0
	var room: int = mini(_pub_auth(c), cap) - posted
	if room <= 0 or posted > have:
		return 0
	var hh = e.households
	var slack: int = maxi(0, int(hh.lf_c[c]) - int(hh.emp_c[c]))
	var n_acct: int = lab.em_want.size() / DE.WORK_CLS
	for a in n_acct:
		if a == DE.ACC_GOV:
			continue
		var i: int = a * DE.WORK_CLS + c
		slack -= maxi(0, int(lab.em_want[i]) - int(lab.em_work[i]))
	if slack <= 0:
		return 0
	return mini(mini(slack, maxi(1, have * PUB_YIELD_BP / DE.BP)), room)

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
	if (d + 1) % DE.QUARTER_DAYS == 0:
		_bond_news(e)
		_restructure(e)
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
		elif k == ARR_INTEREST:
			still = owed_i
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
## land-tax slice (the firms of today's third with fid % 24 == the hour) and state-office slice (resource index % 24 ==
## the hour), so the day end carries little; day_close runs the slices not run today (all of them when nothing calls
## hour(), as before: the same bills and purchases).
func hour(h: int) -> void:
	var k := h % DE.HOURS_PER_DAY
	if k >= SLICE_H:
		return
	var e = econ()
	var d := h / DE.HOURS_PER_DAY
	_land_to(e, d, k)
	var hst = e.host()
	if hst != null:
		_ww_hour = hst.econ_works_want() if hst.has_method("econ_works_want") else null
		_deliver_hour(e, hst)
		_office_to(e, hst, d, k)
		_ww_hour = null

## What the town's level ups and works want from the market (Colony.econ_works_want walks every building), asked once
## for the whole hour. Only set inside hour(): never kept, saved or hashed.
var _ww_hour = null
func _works_want(hst) -> PackedInt64Array:
	return _ww_hour if _ww_hour != null else hst.econ_works_want()

## Land-tax slices of day d not billed yet, up to hour k.
func _land_to(e, d: int, k: int) -> void:
	var a := maxi(land_next, d * DE.HOURS_PER_DAY)
	var b := d * DE.HOURS_PER_DAY + k
	land_next = maxi(land_next, b + 1)
	for sl in range(a, b + 1):
		var sk := sl % DE.HOURS_PER_DAY
		if sk % LAND_STAGGER == d % LAND_STAGGER:
			_land_tax(e, d, sk)

## State-office slices of day d not run yet, up to hour k. Slice r = resource r, and the one 24 above it: there are more
## goods than hours (glass, electronics and alloy, 24 to 26, had no slice, so the town never asked for them).
func _office_to(e, hst, d: int, k: int) -> void:
	var a := maxi(office_next, d * DE.HOURS_PER_DAY)
	var b := d * DE.HOURS_PER_DAY + k
	office_next = maxi(office_next, b + 1)
	for sl in range(a, b + 1):
		for r in range(sl % DE.HOURS_PER_DAY, Defs.RES_COUNT, DE.HOURS_PER_DAY):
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
	var bill1: int = F.mulbp(LAND_VALUE_DAYS * w, tax[3]) * LAND_STAGGER   # one level-1 site's bill x YEAR_DAYS
	var fk: PackedInt64Array = fi.kind
	var sta: PackedInt64Array = fi.status
	var lva: PackedInt64Array = fi.level
	for fid in range(sk, int(fi.n), DE.HOURS_PER_DAY):
		var st: int = sta[fid]
		if st != DE.FS_ACTIVE and st != DE.FS_MOTHBALL and st != DE.FS_DISTRESS:
			continue
		var amt: int = bill1 * fi.mult_bp(int(fk[fid]), int(lva[fid])) / DE.BP / DE.YEAR_DAYS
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
## Lane reserve-cap: under the charter's own reserve it takes its offer back as before, but buys only up to what of that
## reserve counts (reserve_kept) or the public works want, whichever is more.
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
	if _cit_private(e, g):
		# Lane econ-balance (3.5a): what is still on sale from an earlier day comes back down to today's unmet demand
		# whichever branch runs below (the reserve and band branches never trim the offer).
		var over0: int = int(m.offered(DE.ACC_GOV, g)) - cit_unmet(e, g)
		if over0 > 0:
			var back0: int = m.withdraw(DE.ACC_GOV, g, over0)
			if back0 > 0:
				_store(m, hst, r, g, back0)
	# Lane econ-owed: storage counts host units, the market its own: div market units of a meal good are one host unit
	# (Households._meal_div; 1 for every other good and without the meal bridge). The office thinks in market units
	# here; before, it sold a stored meal as one market meal, of which a family's purchase landed a third.
	var div := host_div(e, g)
	var stock: int = hst.econ_stock(r) * div
	var want: int = _build_want(e, hst, r)
	var buy: int = maxi(reserve_kept(e, hst, r) * div, want)
	var tgt: int = _sells_to(r, div, want)
	if stock < tgt:
		var back: int = m.withdraw(DE.ACC_GOV, g, tgt - stock)
		if back > 0:
			_store(m, hst, r, g, back)
			stock = hst.econ_stock(r) * div
		var pending := int(ct.state_pending(g)) if ct.has_method("state_pending") else 0
		var short: int = buy - stock - pending
		if short <= 0:
			return
		if in_arrears():
			_arrears(DE.Tag.STATE_BUY, short * m.price(g))
			return
		if want > 0:
			# Lane fs-fix-econ #1 (R7): a public build short of a material others have on offer is bought now, at market
			# price from the treasury (market._afford caps it at the cash the state has), the whole gap up to what is
			# on offer; it lands in the public store at the next hour (deliver_hour). A tender covers only the rest.
			# Capped at the storage room (host econ_room), the tender and bid below too: goods bought into a full store
			# went back on sale as the state's own offer and the office bought the same gap again every day.
			if hst.has_method("econ_room"):
				short = mini(short, int(hst.econ_room(r)))
				if short <= 0:
					return
			var on: int = int(m.supply(g)) - int(m.offered(DE.ACC_GOV, g))
			var now: int = mini(short, on)
			if now > 0:
				m.bid(DE.ACC_GOV, g, now, DE.CAT_GOV)
				short -= now
				if short <= 0:
					return
		var own: bool = _bres.has(r)           # false: only the town's level ups, works and space works ask for it (Colony.econ_works_want)
		if want > 0 and not own and _only_town(e, hst, g):
			return                             # nobody else may make it: nobody would answer
		if pending == 0 and (want <= 0 or own or _makers(e, g)) and short >= TENDER_MIN_UNITS and short * DE.BP >= buy * TENDER_SHARE_BP and ct.has_method("post_state"):
			if int(ct.post_state(g, short, TENDER_DAYS, F.mulbp(short * m.price(g), TENDER_BUDGET_BP))) >= 0:
				return
		m.bid(DE.ACC_GOV, g, maxi(div, F.mulbp(short, STATE_BUY_BP)), DE.CAT_GOV)
	elif _past_band(stock, tgt):
		if m.price(g) < int(m.ref_cost[g]):
			var back2: int = m.withdraw(DE.ACC_GOV, g, int(m.offered(DE.ACC_GOV, g)))
			if back2 > 0:
				_store(m, hst, r, g, back2)
			return
		var keep: int = maxi(1, F.mulbp(stock - tgt, STATE_SELL_BP))
		if _cit_private(e, g):
			# Lane econ-balance (ECON_CONTRACT 3.5a): in a citizens town the office never undercuts the families' own
			# firms. Sales split pro rata by units on offer, so the public stockpile took most of every sale and its
			# cover sank the price: farms, mill, woodcutters and the rest mothballed. It offers only the demand the
			# firms leave unmet (a day's demand less what they have on offer and plan to make in a day).
			keep = mini(keep, cit_unmet(e, g))
			var over: int = int(m.offered(DE.ACC_GOV, g)) - keep
			if over > 0:
				var back3: int = m.withdraw(DE.ACC_GOV, g, over)
				if back3 > 0:
					_store(m, hst, r, g, back3)
		var add: int = mini(keep - int(m.offered(DE.ACC_GOV, g)), stock - tgt)
		if add >= div:
			var x: int = hst.econ_remove(r, add / div)
			if x > 0:
				m.supply_add(DE.ACC_GOV, g, x * div)

## Lane econ-owed: market units of good g in one unit of the host's storage (see _state_office).
func host_div(e, g: int) -> int:
	var r: int = DE.res_of(g)
	if r < 0 or int(DE.Defs.MEAL_VALUE[r]) <= 0:
		return 1
	return maxi(1, int(e.households._meal_div(e)))

## The stock, in market units, the state office sells good r down to: the whole reserve or what the public works want.
func _sells_to(r: int, div: int, want: int) -> int:
	return maxi(reserve[r] * div, want)

## The office sells only from a band above that number on (lane firm-goods: one line for it and for office_above).
func _past_band(stock: int, tgt: int) -> bool:
	return stock * DE.BP > tgt * (DE.BP + STATE_BAND_BP)

## Lane home-planks: units of the public store past that number, all that companies can ever be sold of it. What companies
## wait for beyond that comes from the market, so nobody has to leave it in the store for them.
## Lane firm-goods: 0 inside the band. With 330 in store and a number of 300 the homes left 30 for companies that the
## office never put on sale: both waited for good.
func office_above(e, hst, r: int) -> int:
	var g: int = DE.good_of_res(r)
	if g < 0:
		return 0
	var div := host_div(e, g)
	var stock: int = int(hst.econ_stock(r)) * div
	var tgt := _sells_to(r, div, _build_want(e, hst, r))
	return (stock - tgt) / div if _past_band(stock, tgt) else 0

## Lane fs-fix-econ #1 (R7): what the public works want on hand of building material r (host econ_build_want: one
## building's worth plus the open public sites' need), in a chartered citizens town only; 0 for a good that is not a
## building material (_build_res: meals and cloth stay on the reserve rule) or with a host that has no such call.
func _build_want(e, hst, r: int) -> int:
	var ww := 0
	if hst.has_method("econ_works_want") and int(DE.Defs.MEAL_VALUE[r]) <= 0:   # bricks, concrete and glass for level ups; what the town's own plants and launch pad need
		var wants: PackedInt64Array = _works_want(hst)
		ww = int(wants[r]) if not wants.is_empty() else 0
	if e.cit_hand.is_empty() or not hst.has_method("econ_build_want"):
		return ww
	if not _is_bres(r):
		return ww
	return maxi(ww, int(hst.econ_build_want(r)))

## Does a company make good g today? (A tender nobody can answer would only hold the order up.)
func _makers(e, g: int) -> bool:
	var fm = e.firms
	for si in fm.s_g.size():
		if int(fm.s_g[si]) == g and fm.producers(si) > 0:
			return true
	return false

## space-plants: good g is made by the town's own plants alone (Colony.TOWN_ONLY): no company makes it or may start to.
func _only_town(e, hst, g: int) -> bool:
	if _makers(e, g) or not hst.has_method("econ_may_found"):
		return false
	for si in DE.SECTORS.size():
		if int(e.firms.s_g[si]) == g and hst.econ_may_found(String(DE.SECTORS[si].kind)):
			return false
	return true

## Lane fs-fix-econ #1 (R7): the state's market purchases of building materials land in colony storage at the hour
## they clear (before: at the good's next office slice, up to a day later), in a chartered citizens town.
func _deliver_hour(e, hst) -> void:
	if hst.has_method("econ_works_want"):          # the same for what the level ups, the town's own works and its launch pad wait for
		var wants: PackedInt64Array = _works_want(hst)
		for r in wants.size():
			var wg: int = DE.good_of_res(r) if wants[r] > 0 and int(DE.Defs.MEAL_VALUE[r]) <= 0 else -1
			var gw: int = e.market.take_filled(DE.ACC_GOV, wg) if wg >= 0 else 0
			if gw > 0:
				_store(e.market, hst, r, wg, gw)
		if hst.has_method("econ_works_asked"):
			hst.econ_works_asked(wants)
	if e.cit_hand.is_empty() or not hst.has_method("econ_build_want"):
		return
	if _bres.is_empty():
		for q in _build_res():
			_bres[int(q)] = true
	var m = e.market
	for r in _bres:
		var g: int = DE.good_of_res(int(r))
		if g < 0:
			continue
		var got: int = m.take_filled(DE.ACC_GOV, g)
		if got > 0:
			_store(m, hst, int(r), g, got)

## Lane econ-balance (ECON_CONTRACT 3.5a): units of g a day's demand leaves for the state office in a citizens town:
## the day's demand (households, inputs, building, export; the daily EMA, or today's orders so far when larger: right
## after the charter the EMA is still empty, and sales are capped by what is on offer, so neither sales nor the unfilled
## share alone can see demand that nothing supplied) less the firms' units on offer and their planned output for a day.
## Integer, reads existing fields only.
func cit_unmet(e, g: int) -> int:
	var m = e.market
	var fm = e.firms
	var dem := 0
	var today := 0
	for k in DE.CAT_COUNT:
		if k == DE.CAT_GOV:
			continue
		dem += int(m.dem_cat[g * DE.CAT_COUNT + k])
		today += int(m.dcat_d[g * DE.CAT_COUNT + k])
	dem = maxi(dem, today)
	var firm_q: int = int(m.supply(g)) - int(m.offered(DE.ACC_GOV, g))
	for si in fm.s_g.size():
		if int(fm.s_g[si]) == g:
			firm_q += int(fm.sector_rate_h(si)) * DE.HOURS_PER_DAY
	return maxi(0, dem - firm_q)

## Lane econ-balance: true in a citizens town (after the charter handover) when a private firm makes good g (live or
## mothballed: a mothballed firm reopens into the same market). Other towns keep the model 3.5 office unchanged.
func _cit_private(e, g: int) -> bool:
	if e.cit_hand.is_empty():
		return false
	var fm = e.firms
	for si in fm.s_g.size():
		if int(fm.s_g[si]) == g and fm.producers(si) > 0:
			return true
	return false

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
	var div := host_div(econ(), g)
	var added: int = int(hst.econ_add(r, n / div)) * div if n >= div else 0
	if added < n:                  # no room, or less than one stored unit: back on sale
		m.supply_add(DE.ACC_GOV, g, n - added)

## Model 4.6: a treasury overdrawn by the day's other payers borrows back to 0; cash above CASH_DAYS of the day's
## outlays (spending + bond interest) repays bonds (never while in arrears). The bills of the day borrowed what they
## needed as they fell due (ensure_cash), so the state carries no idle borrowed cash.
func _treasury(e) -> void:
	var led = e.ledger
	var bal: int = led.bal(DE.ACC_GOV)
	if bal < 0:
		keep_cash = 0
		_borrow(-bal, DE.Cause.DEFICIT)
		return
	# v021-govborrow: cash the player borrowed is kept until the treasury spends below it (then the spent part is gone
	# from the target) or it is paid back; only the cash above one day of outlays + the kept cash repays bonds.
	# The player's own loan (the kept part of the debt) is not repaid either: a treasury with idle cash of its own would
	# otherwise pay the borrowed amount straight back from that cash (the debt gone, the treasury down by the loan).
	keep_cash = mini(keep_cash, bal)
	var floor_c := day_need() * CASH_DAYS + keep_cash
	if bal > floor_c and led.loan(DE.ACC_GOV) > keep_cash and not in_arrears():
		var want: int = F.mulbp(bal - floor_c, REPAY_SHARE_BP)
		if keep_cash > 0:
			want = mini(want, led.loan(DE.ACC_GOV) - keep_cash)
		var x: int = led.repay(DE.ACC_GOV, want, DE.Cause.TAX)
		repaid_y += x
		q_bonds -= x
		if x > 0 and led.loan(DE.ACC_GOV) == 0:
			e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, _surplus_cause(), -DE.BP, -x, 0)
			bond_dir = 0
	if led.loan(DE.ACC_GOV) == 0:
		keep_cash = 0

## Quarter end: news when the budget turns from bond-financed deficits to surpluses that repay bonds, or back (the
## quarter's net bonds >= BOND_NEWS_BP of GDP; L2b's stand-in edge). POLICY_CHANGE POL_BORROW: a = the quarter's net
## bonds (< 0 repaid), b = debt after, mag = net bonds / GDP; cause = DEFICIT or what drove the surplus.
func _bond_news(e) -> void:
	var gdp: int = maxi(1, int(e.bank.gdp_base()))
	var dir := 0
	if q_bonds * DE.BP > gdp * BOND_NEWS_BP:
		dir = 1
	elif -q_bonds * DE.BP > gdp * BOND_NEWS_BP:
		dir = -1
	var debt: int = e.ledger.loan(DE.ACC_GOV)
	if dir != 0 and dir != bond_dir and debt > 0:
		e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_BORROW, DE.Cause.DEFICIT if dir > 0 else _surplus_cause(),
			F.ratio_bp(q_bonds, gdp), q_bonds, debt)
		bond_dir = dir
	q_bonds = 0

## Lead decision B: at the bank's debt stop (it refused the state at GOV_DEBT_MAX_BP of GDP this quarter: GDP moves
## daily, so the debt hovers just under the line once it binds) with the quarter's bond interest at least
## RESTRUCT_INT_BP of the quarter's taxes, the state restructures: bonds are written off down to RESTRUCT_TO_BP of GDP
## and unpaid interest is forgiven (the bank's equity takes it, then its depositors and owners through a thinner
## deposit rate and no dividend). Cause RATE: the interest burden is what makes the debt unpayable.
func _restructure(e) -> void:
	var due := int_due_q
	var at_stop := stop_q
	int_due_q = 0
	stop_q = false
	var led = e.ledger
	var bk = e.bank
	var debt: int = led.loan(DE.ACC_GOV)
	if debt <= 0 or not at_stop:
		return
	var taxes := 0
	for t in [DE.Tag.TAX_INCOME, DE.Tag.TAX_PROFIT, DE.Tag.TAX_SALES, DE.Tag.TAX_LAND]:
		taxes += led.flow(t, DE.PER_QUARTER)
	if due <= 0 or due * DE.BP < taxes * RESTRUCT_INT_BP:
		return
	var cut: int = debt - F.mulbp(int(bk.gdp_base()), RESTRUCT_TO_BP)
	var x: int = int(bk.write_off_gov(cut, DE.Cause.RATE)) if cut > 0 else 0
	var forgiven := owed_i
	owed_i = 0
	if x + forgiven <= 0:
		return
	restructures += 1
	restruct_h = e.h
	e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_RESTRUCTURE, DE.Cause.RATE, -F.ratio_bp(x, debt), x + forgiven,
		led.loan(DE.ACC_GOV))

## The budget line that improved the balance most this quarter (why_treasury), else TAX.
func _surplus_cause() -> int:
	for w in why_treasury():
		if int(w.evidence.get("effect", 0)) > 0:
			return int(w.cause)
	return DE.Cause.TAX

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
	var interest: int = F.mulbp(debt, int(e.bank.loan_rate_bp(DE.ACC_GOV)))
	# v021-govborrow: the true yearly rate (rev / spend above are this year so far). rate_days = closed days behind it
	# (0 = no full day yet: the UI waits). After the first year: the closed days of this year + last year's share for
	# the rest (a trailing 12 days). In the charter year: the closed days so far x YEAR_DAYS / days. Today's part-day
	# flows are left out (they are hourly slices; the payroll lands at day end). Integer only.
	var dy: int = (int(e.h) % DE.HOURS_PER_YEAR) / DE.HOURS_PER_DAY
	var first_year: bool = int(e.h) < DE.HOURS_PER_YEAR
	var rate_days: int = dy if first_year else DE.YEAR_DAYS
	var rev_r := {}
	var spend_r := {}
	var net_r := 0
	for t in REV_TAGS + SPEND_TAGS:
		var v := _rate_y(led, t, dy, first_year)
		if REV_TAGS.has(t):
			rev_r[DE.TAG_IDS[t]] = v
			net_r += v
		else:
			spend_r[DE.TAG_IDS[t]] = v
			net_r -= v
	# The Borrowing box: rate, room, kept cash, the most a Pay back can pay now, and per amount step the cash moved
	# and the interest a year after it (the bank's government rate at the new debt). Borrow also says why it would refuse.
	var room := debt_room()
	var repay_max := 0
	if debt > 0 and not in_arrears():
		repay_max = mini(debt, maxi(0, bal - day_need() * CASH_DAYS))
	var b_at: Array = []
	var r_at: Array = []
	for n in CE.BORROW_STEPS:
		var amt: int = int(n) * DE.MILLS
		var got := mini(amt, room)
		var paid := mini(amt, repay_max)
		b_at.append([got, _interest_at(debt + got), borrow_why(amt, room)])
		r_at.append([paid, _interest_at(debt - paid)])
	return {"rev": rev, "spend": spend, "rev_prev": rev_p, "spend_prev": spend_p, "balance": bal, "debt": debt,
		"interest": interest, "borrowed": borrowed_y, "repaid": repaid_y,
		"borrowed_prev": borrowed_py, "repaid_prev": repaid_py,
		"other": bal - bal_y0 - net - borrowed_y + repaid_y, "arrears": arrears_owed(), "in_arrears": in_arrears(),
		"owed_interest": owed_i, "paid_bp": paid_bp, "restructures": restructures,
		"rate_days": rate_days, "rev_rate": rev_r, "spend_rate": spend_r, "bal_rate": net_r - interest,
		"rate_bp": int(e.bank.loan_rate_bp(DE.ACC_GOV)), "room": room, "keep": keep_cash, "repay_max": repay_max,
		"day_need": day_need() * CASH_DAYS, "borrow_at": b_at, "repay_at": r_at}

## One budget line a year (see budget): closed days of this year (+ last year's share of the rest after year 1).
static func _rate_y(led, t: int, dy: int, first_year: bool) -> int:
	var closed: int = led.flow(t, DE.PER_YEAR) - led.flow(t, DE.PER_DAY)
	if first_year:
		return closed * DE.YEAR_DAYS / dy if dy > 0 else 0
	return closed + led.flow(t, DE.PER_PREV_YEAR) * (DE.YEAR_DAYS - dy) / DE.YEAR_DAYS

## Bond interest a year at this debt (the bank's government rate: policy rate + the debt premium, bank.loan_rate_bp).
func _interest_at(debt: int) -> int:
	var e = econ()
	if debt <= 0:
		return 0
	# The bank's GDP base (bank._gdp): GDP_Y, or half the money stock before the first reading (a loan adds to it).
	var g: int = int(e.stats.indicator(DE.Ind.GDP_Y))
	if g <= 0:
		g = (int(e.bank._money(e.ledger)) + debt - int(e.ledger.loan(DE.ACC_GOV))) / 2
	var dg: int = F.ratio_bp(debt, maxi(1, g))
	var r: int = int(e.bank.rate) + clampi((dg - int(e.bank.GOV_DEBT_FREE_BP)) / 20, 0, int(e.bank.GOV_PREM_MAX_BP))
	return F.mulbp(debt, r)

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
	for l in range(1, DE.level_max(si) + 1):
		if jobs >= int(DE.SECTORS[si].jobs) * DE.level_mult_bp(si, l) / DE.BP:
			lvl = l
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
		"office_next": office_next, "unpaid_d": F.unpack(_unpaid_d), "owed_i": owed_i, "paid_bp": paid_bp,
		"q_bonds": q_bonds, "bond_dir": bond_dir, "int_due_q": int_due_q, "stop_q": stop_q, "restructures": restructures,
		"restruct_h": restruct_h}.merged({"keep_cash": keep_cash} if keep_cash != 0 else {}).merged(
		{"reserve_own": _own_list()} if not reserve_own.is_empty() or not _own_guess(true).is_empty() else {})

func _own_list() -> Array:
	var out: Array = reserve_own.keys()
	out.sort()
	return out

## small-5: the goods whose reserve the player changed last, read from the news the save keeps (the last NEWS_RING
## things), oldest first. A save from v0.3.0 to v0.3.2 does not say whose a number is, but it has this; a change that has
## left the news is told by _own_guess's second look, or stays the town's.
## small-6: a reserve put back on Auto is the town's, whatever came before. `auto`: count it as well (to_dict's question,
## "is there anything a reader could take for the player's?", so a save after Auto still says that nothing is his).
func _own_by_news(auto := false) -> Array:
	var news = econ().news
	var by := {}
	for i in news.count:
		var j: int = posmod(news.head - news.count + i, DE.NEWS_RING) * DE.NEWS_FIELDS
		if news.ring[j + 2] != DE.NewsKind.POLICY_CHANGE:
			continue
		if news.ring[j + 3] == News.POL_RESERVE or (auto and news.ring[j + 3] == News.POL_RESERVE_AUTO):
			by[int(news.ring[j + 7])] = [int(news.ring[j + 4]), int(news.ring[j + 6])]
		elif news.ring[j + 3] == News.POL_RESERVE_AUTO:
			by.erase(int(news.ring[j + 7]))
	var out: Array = []
	for r in reserve.size():
		if by.has(r) and by[r][0] == DE.Cause.PLAYER and by[r][1] == reserve[r]:
			out.append(r)
	return out

## The goods whose reserve is the player's by all that a save without `reserve_own` tells, sorted: by the news, and those he
## holds from a minister (officials.holds: he overruled one on it and has not handed it back). to_dict writes an empty
## list where this would guess wrong (after Auto). A module on its own, with no economy round it, has nothing to tell by.
func _own_guess(auto := false) -> Array:
	if econ() == null:
		return []
	var out := _own_by_news(auto)
	for r in reserve.size():
		if not out.has(r) and econ().officials.held_by("reserve:" + String(Defs.RES_IDS[r])) >= 0:
			out.append(r)
	out.sort()
	return out

## After the whole economy is loaded (econ.from_dict; the news and the officials come after this module).
func loaded(d: Dictionary) -> void:
	if not d.has("reserve_own"):
		for r in _own_guess():
			reserve_own[r] = true

func from_dict(d: Dictionary) -> void:
	reset()
	tax = F.pack(d.get("tax", F.unpack(tax)), DE.TAX_WHICH.size())
	tax_cls = F.pack(d.get("tax_cls", F.unpack(tax_cls)), DE.CLS_COUNT)
	benefit = int(d.get("benefit", 0))
	min_wage = int(d.get("min_wage", 0))
	pub_wage = F.pack(d.get("pub_wage", []), DE.CLS_COUNT)
	reserve = F.pack(d.get("reserve", []), Defs.RES_COUNT)
	for r in d.get("reserve_own", []):
		if int(r) >= 0 and int(r) < Defs.RES_COUNT:
			reserve_own[int(r)] = true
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
	owed_i = int(d.get("owed_i", 0))
	paid_bp = int(d.get("paid_bp", DE.BP))
	q_bonds = int(d.get("q_bonds", 0))
	bond_dir = int(d.get("bond_dir", 0))
	int_due_q = int(d.get("int_due_q", 0))
	stop_q = bool(d.get("stop_q", false))
	restructures = int(d.get("restructures", 0))
	restruct_h = int(d.get("restruct_h", -1))
	keep_cash = int(d.get("keep_cash", 0))

func snapshot_part() -> Dictionary:
	var e = econ()
	return {"tax": {"income": tax[0], "profit": tax[1], "sales": tax[2], "land": tax[3], "income_cls": tax_cls.duplicate()},
		"benefit": benefit, "min_wage": min_wage, "pub_wage": pub_wage.duplicate(),
		"cash": e.ledger.bal(DE.ACC_GOV), "debt": e.ledger.loan(DE.ACC_GOV), "payroll_day": public_payroll_day(),
		"budget": budget(), "why": why_treasury(), "reserve": reserve.duplicate(), "reserve_own": _own_list(), "subsidy": subsidy.duplicate(),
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
