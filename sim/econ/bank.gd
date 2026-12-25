extends "res://sim/econ/econ_module.gd"
## L3 (firms) owns this file.
## National Bank (model 3.4, 4.6, 4.7): policy rate (manual or Taylor), credit conditions, spreads, interest,
## lending through ledger.lend (the only way money is created after the charter). Bank equity is derived from
## ledger.bal(ACC_BANK) and ledger.written_off_total (ECON_CONTRACT 9: money = charter + loans + written_off, so the
## bank's own account minus the losses it has written off is what it is worth).
## Flows it moves: loan interest (firms in their daily slice via charge_interest, the treasury in day_close),
## deposit interest to households, the bank's payout to owners (DIVIDEND). Every refusal is counted (why_rate).
## Deposit interest (policy rate - 200 bp on positive household balances) is capped at DEP_PASS_BP of the interest
## the bank earned that day: a monopoly bank cannot pay out more than its loans earn, so the charter's large deposit
## float (owners hold ~80 days of the town's needs) cannot bleed the bank into a permanent credit crunch.
## The rate rule (Taylor) is ON from the charter (lead decision A); a hand-set rate (set_rate) switches it off.
## Government bonds: the treasury pays their interest itself after its public wages (government.day_payroll_tax via
## gov_interest_due / note_gov_interest), so interest never strands the public staff. No new government credit at or
## above GOV_DEBT_MAX_BP of GDP (model 5.2). A debt restructuring (government) writes bonds off through write_off_gov:
## the bank's equity takes the loss (depositors get less deposit interest, owners no dividend, credit tightens) and
## the banking-crisis headline names the state's restructuring (news.scan_hour) when it is most of the bank's losses.

const News = preload("res://sim/econ/news.gd")

# --- tunables (move to defs_econ)
const R_STAR_BP := 200               # neutral real rate (Taylor)
const PI_STAR_BP := 200              # inflation target
const RATE_STEP_BP := 25             # meeting decisions in steps of 25 bp
const RATE_MOVE_MAX_BP := 100        # at most +-100 bp per meeting
const RATE_AUTO_MAX_BP := 2000
const FIRM_SPREAD_BP := 300
const LEVER_FREE_BP := 5000          # loan / collateral above this pays a premium
const LEVER_PREM_MAX_BP := 1000
const GOV_DEBT_FREE_BP := 6000       # debt / GDP above this pays a premium
const GOV_PREM_MAX_BP := 1500
const GOV_DEBT_MAX_BP := 15000       # no new government credit above this debt / GDP
const CAP_TARGET_BP := 800           # equity / loans the bank aims for
const COND_MIN := 3000
const COND_MAX := 12000
const COND_EMA_BP := 2000
const LTM_SOFT_BP := 7000            # loans / money above this tightens credit
const LTM_MAX_BP := 9000             # loans never exceed this share of money
const LTV_BP := 6000                 # firm credit: collateral x LTV
const LTV_PROJ_BP := 7000            # project finance: capex x LTV
const PROFIT_DAYS := 60              # firm credit: + 60 days of positive profit
const DEP_SPREAD_BP := 200           # deposit rate = policy rate - this
const PAYOUT_ABOVE_BP := 15000       # pay out half the equity above 1.5 x target capital
const DEP_PASS_BP := 9000            # deposit interest <= 90 % of the day's loan interest income (at the capital target;
                                     # below it the bank keeps more: pro rata to equity / target, 0 at equity <= 0)
const LOSS_PRICE_MAX_BP := 1500      # firm loans carry the bank's loss rate (write-offs of the last 4 quarters / loans)

var rate := DE.RATE_START_BP         # policy rate, bp per year
var auto := true                     # Taylor mode (ON by default; set_rate switches it off)
var credit_cond := DE.BP             # lending standard bp 3000..12000
var wo_ring := PackedInt64Array()    # write-offs per quarter (4-ring)
var wo_head := 0
var wo_mark := 0                     # ledger.written_off_total at the last meeting
var last_infl := 0
var last_gap := 0
var last_target := DE.RATE_START_BP
var last_cause := DE.Cause.NONE
var refused_q := 0                   # credit asked for but refused, this quarter (mills)
var lent_q := 0                      # lent this quarter
var int_q := 0                       # loan interest earned this quarter
var int_day := 0                     # loan interest earned since the last day close
var refused_pq := 0                  # the same, last quarter
var lent_pq := 0
var int_pq := 0
var gov_wo_total := 0                # government bonds written off in restructurings, mills (part of written_off_total)

func reset() -> void:
	rate = DE.RATE_START_BP
	auto = true
	credit_cond = DE.BP
	wo_ring = F.zeros(4)
	wo_head = 0
	wo_mark = 0
	last_infl = 0
	last_gap = 0
	last_target = DE.RATE_START_BP
	last_cause = DE.Cause.NONE
	refused_q = 0
	lent_q = 0
	int_q = 0
	int_day = 0
	refused_pq = 0
	lent_pq = 0
	int_pq = 0
	gov_wo_total = 0

func rate_bp() -> int:
	return rate

## The player's rate decision (an official's goes the same way, cause OFFICIAL). A hand-set rate switches the rule
## off (lead decision A): the meeting then leaves the rate where it was set.
func set_rate(bp: int, cause: int = DE.Cause.PLAYER) -> void:
	set_rate_auto(false, cause)
	var old := rate
	rate = clampi(bp, 0, DE.RATE_MAX_BP)
	if rate != old:
		last_cause = cause
		econ().news.log(DE.NewsKind.RATE_CHANGE, 0, cause, rate - old, old, rate)

## The rate rule on / off (news POLICY_CHANGE POL_RATE_AUTO on a change, a = 1 on / 0 off).
func set_rate_auto(on: bool, cause: int = DE.Cause.PLAYER) -> void:
	if on == auto:
		return
	auto = on
	var e = econ()
	if e != null:
		e.news.log(DE.NewsKind.POLICY_CHANGE, News.POL_RATE_AUTO, cause, 0, 1 if on else 0, rate)

## Lend up to amt to account acct within its credit limit (ledger.lend mints it). Returns the amount lent.
func lend_to(acct: int, amt: int, cause: int) -> int:
	if amt <= 0:
		return 0
	var e = econ()
	var x: int = mini(amt, credit_limit(acct))
	if x < amt:
		refused_q += amt - maxi(0, x)
	if x <= 0:
		return 0
	x = e.ledger.lend(acct, x, cause)
	lent_q += x
	if acct >= DE.ACC_FIRM:
		e.firms.note_capital(acct - DE.ACC_FIRM, x)
	return x

## Lane site-finish: amt for the last hours of a building worth `value` to company account acct whose own credit is used up:
## all of it or nothing, never more than the bank would finance of such a building (project_limit) or has room for.
## Nothing for a company that credit_limit shuts out altogether. A loan as any other. Returns the amount lent.
func lend_finish(acct: int, amt: int, value: int, cause: int) -> int:
	var e = econ()
	if amt <= 0 or amt > mini(project_limit(value), _room(e.ledger)) or _shut_out(e, acct - DE.ACC_FIRM):
		return 0
	var x: int = e.ledger.lend(acct, amt, cause)
	lent_q += x
	e.firms.note_capital(acct - DE.ACC_FIRM, x)
	return x

func loans_gov() -> int:
	return econ().ledger.loan(DE.ACC_GOV)

## Loans to firms = all loans minus those of the fixed accounts (government, households ...).
func loans_firm() -> int:
	var lg = econ().ledger
	var fixed := 0
	for a in DE.ACC_FIXED:
		fixed += lg.loan(a)
	return lg.loans_total - fixed

## Slot 4 at quarter end: the rate meeting (Taylor when auto).
func quarter_meeting(_q: int) -> void:
	var e = econ()
	var wo: int = e.ledger.written_off_total - wo_mark
	wo_mark = e.ledger.written_off_total
	wo_head = (wo_head + 1) % 4
	wo_ring[wo_head] = maxi(0, wo)
	refused_pq = refused_q
	lent_pq = lent_q
	int_pq = int_q
	refused_q = 0
	lent_q = 0
	int_q = 0
	var infl: int = e.stats.indicator(DE.Ind.INFL_BP)
	var gap: int = e.stats.indicator(e.stats.X_GAP_BP)
	last_infl = infl
	last_gap = gap
	var target: int = infl + R_STAR_BP + (infl - PI_STAR_BP) / 2 + gap / 2
	last_target = target
	if not auto:
		return
	var nr: int = F.divr(8 * rate + 2 * target, 10)
	nr = F.divr(nr, RATE_STEP_BP) * RATE_STEP_BP
	nr = clampi(nr, rate - RATE_MOVE_MAX_BP, rate + RATE_MOVE_MAX_BP)
	nr = clampi(nr, 0, RATE_AUTO_MAX_BP)
	if nr == rate:
		return
	var old := rate
	rate = nr
	last_cause = DE.Cause.DEMAND_UP if nr > old else DE.Cause.DEMAND_DOWN
	e.news.log(DE.NewsKind.RATE_CHANGE, 0, last_cause, nr - old, old, nr)

## Slot 7 at day end: credit conditions, the treasury's interest, deposit interest, the bank's payout.
func day_close(_d: int) -> void:
	var e = econ()
	var lg = e.ledger
	var loans: int = lg.loans_total
	var money: int = _money(lg)
	var eqty := equity()
	var target := DE.BP
	if loans > 0:
		var eq_bp: int = clampi(F.ratio_bp(eqty, loans) if eqty >= 0 else -F.ratio_bp(-eqty, loans), -DE.BP, 4000)
		target += 2 * (eq_bp - CAP_TARGET_BP)
		target -= 3 * loss_bp()
		target -= 2 * maxi(0, F.ratio_bp(loans, money) - LTM_SOFT_BP)
	target = clampi(target, COND_MIN, COND_MAX)
	credit_cond = clampi(F.ema(credit_cond, target, COND_EMA_BP), COND_MIN, COND_MAX)
	# The treasury's bonds: it pays their interest itself, after its public wages (gov.day_payroll_tax, slot 5).
	# Deposit interest on positive household deposits, split by balance, capped by the day's interest income.
	var dr: int = dep_rate_bp()
	var income: int = int_day * dep_pass_bp() / DE.BP
	int_day = 0
	if dr > 0 and income > 0:
		var w := PackedInt64Array()
		w.resize(DE.CLS_COUNT)
		var dep := 0
		for c in DE.CLS_COUNT:
			w[c] = maxi(0, lg.bal(DE.ACC_HH + c))
			dep += w[c]
		var total: int = mini(F.muldiv(dep, dr, DE.BP * DE.YEAR_DAYS), income)
		if total > 0 and dep > 0:
			# Weights only matter relative to each other: scale them so total x weight stays inside int64 (deposits
			# reach 1e12+ mills after decades of inflation; alloc_largest_remainder multiplies them by total).
			var sh := 0
			while (dep >> sh) > 1 and (dep >> sh) > (1 << 62) / total:
				sh += 1
			for c in DE.CLS_COUNT:
				w[c] = w[c] >> sh
			var split := F.alloc_largest_remainder(total, w)
			for c in DE.CLS_COUNT:
				if split[c] > 0:
					lg.transfer(DE.ACC_BANK, DE.ACC_HH + c, split[c], DE.Tag.INTEREST_DEP, DE.Cause.RATE)
	# Payout: half the equity above 1.5 x the capital target, cash permitting.
	eqty = equity()
	var cap_t: int = F.mulbp(loans, CAP_TARGET_BP)
	var above: int = eqty - F.mulbp(cap_t, PAYOUT_ABOVE_BP)
	if above > 0:
		var pay: int = mini(above / 2, lg.bal(DE.ACC_BANK))
		if pay > 0:
			lg.transfer(DE.ACC_BANK, DE.ACC_HH + DE.Cls.OWN, pay, DE.Tag.DIVIDEND, DE.Cause.EARNINGS)
			e.firms.note_dividend(pay)

func to_dict() -> Dictionary:
	return {"rate": rate, "auto": auto, "credit_cond": credit_cond, "wo_ring": F.unpack(wo_ring), "wo_head": wo_head,
		"wo_mark": wo_mark, "last_infl": last_infl, "last_gap": last_gap, "last_target": last_target,
		"last_cause": last_cause, "refused_q": refused_q, "lent_q": lent_q, "int_q": int_q, "int_day": int_day, "refused_pq": refused_pq,
		"lent_pq": lent_pq, "int_pq": int_pq, "gov_wo_total": gov_wo_total}

func from_dict(d: Dictionary) -> void:
	reset()
	rate = int(d.get("rate", rate))
	auto = bool(d.get("auto", true))
	credit_cond = int(d.get("credit_cond", credit_cond))
	wo_ring = F.pack(d.get("wo_ring", []), 4)
	wo_head = int(d.get("wo_head", 0))
	wo_mark = int(d.get("wo_mark", 0))
	last_infl = int(d.get("last_infl", 0))
	last_gap = int(d.get("last_gap", 0))
	last_target = int(d.get("last_target", rate))
	last_cause = int(d.get("last_cause", DE.Cause.NONE))
	refused_q = int(d.get("refused_q", 0))
	lent_q = int(d.get("lent_q", 0))
	int_q = int(d.get("int_q", 0))
	int_day = int(d.get("int_day", 0))
	refused_pq = int(d.get("refused_pq", 0))
	lent_pq = int(d.get("lent_pq", 0))
	int_pq = int(d.get("int_pq", 0))
	gov_wo_total = int(d.get("gov_wo_total", 0))

func snapshot_part() -> Dictionary:
	return {"rate_bp": rate, "auto": auto, "credit_cond": credit_cond, "equity": equity(), "loans_firm": loans_firm(),
		"loans_gov": loans_gov(), "dep_rate": dep_rate_bp(), "loss_bp": loss_bp(), "target_bp": last_target,
		"why": why_rate()}

## Deposit rate, bp per year.
func dep_rate_bp() -> int:
	return maxi(0, rate - DEP_SPREAD_BP)

## Share of the day's loan interest the bank may pass on as deposit interest, bp: DEP_PASS_BP at or above its capital
## target (equity CAP_TARGET_BP of the loans), pro rata below, 0 while equity <= 0. A bank short of capital retains
## its margin (and pays no dividend, day_close) until its equity is rebuilt: the hands-off way out of a banking crisis.
func dep_pass_bp() -> int:
	var loans: int = econ().ledger.loans_total
	var eq := equity()
	if loans <= 0:
		return DEP_PASS_BP
	if eq <= 0:
		return 0
	var cap_t: int = maxi(1, F.mulbp(loans, CAP_TARGET_BP))
	return DEP_PASS_BP if eq >= cap_t else F.muldiv(DEP_PASS_BP, eq, cap_t)

## Write-offs of the last 4 quarters as an annual share of the loan book, bp.
func loss_bp() -> int:
	var lg = econ().ledger
	return F.ratio_bp(F.sum(wo_ring), maxi(1, lg.loans_total)) if lg.loans_total > 0 else 0

## Loan interest due today from acct (firms call it from their daily slice). A BUILDING firm pays what its cash
## allows and the rest is capitalised (added to its loan, then paid); anyone else pays in full (may overdraw: the
## firm's distress logic follows). Returns the interest charged.
func charge_interest(acct: int) -> int:
	var e = econ()
	var lg = e.ledger
	var l: int = lg.loan(acct)
	if l <= 0:
		return 0
	var due: int = F.muldiv(l, loan_rate_bp(acct), DE.BP * DE.YEAR_DAYS)
	if due <= 0:
		return 0
	if acct >= DE.ACC_FIRM and e.firms.status_of(acct - DE.ACC_FIRM) == DE.FS_BUILDING:
		var paid: int = lg.pay_upto(acct, DE.ACC_BANK, due, DE.Tag.INTEREST_LOAN, DE.Cause.RATE)
		var rest: int = due - paid
		if rest > 0:
			lg.lend(acct, rest, DE.Cause.RATE)
			lg.transfer(acct, DE.ACC_BANK, rest, DE.Tag.INTEREST_LOAN, DE.Cause.RATE)
	else:
		lg.transfer(acct, DE.ACC_BANK, due, DE.Tag.INTEREST_LOAN, DE.Cause.RATE)
	int_q += due
	int_day += due
	return due

## Project finance the bank would provide for a capex of this size now (entry's pre-check), mills.
func project_limit(capex: int) -> int:
	return maxi(0, capex) * LTV_PROJ_BP / DE.BP * credit_cond / DE.BP

## Interest due today on the government's bonds (policy rate + the debt premium), mills.
func gov_interest_due() -> int:
	var gl: int = econ().ledger.loan(DE.ACC_GOV)
	return F.muldiv(gl, loan_rate_bp(DE.ACC_GOV), DE.BP * DE.YEAR_DAYS) if gl > 0 else 0

## The treasury paid amt of bond interest (it moved the money itself): count it as the bank's interest income.
func note_gov_interest(amt: int) -> void:
	if amt > 0:
		int_q += amt
		int_day += amt

## Debt restructuring (government): write amt of the state's bonds off. I1 holds (ledger.write_off: the money stays
## in circulation, written_off_total rises), the bank's equity falls by the amount. The sovereign loss is kept out of
## the firm-loan loss rate (loss_bp prices firm risk; the equity hit already tightens credit). Returns the amount.
func write_off_gov(amt: int, cause: int) -> int:
	var x: int = econ().ledger.write_off(DE.ACC_GOV, amt, cause)
	wo_mark += x
	gov_wo_total += x
	return x

# --- Cross-lane interface (econrest IFACE, raised to the lead as a contract addition). L3b.
## Annual loan rate this borrower would pay now (policy rate + spread / gov premium), bp.
func loan_rate_bp(acct: int) -> int:
	var e = econ()
	if acct >= DE.ACC_FIRM:
		var fid := acct - DE.ACC_FIRM
		var l: int = e.ledger.loan(acct)
		var col: int = maxi(1, e.firms.collateral(fid))
		var lev: int = F.ratio_bp(l, col)
		var prem: int = 0
		if lev > LEVER_FREE_BP:
			prem = mini(LEVER_PREM_MAX_BP, (lev - LEVER_FREE_BP) * LEVER_PREM_MAX_BP / LEVER_FREE_BP)
		return rate + FIRM_SPREAD_BP + prem + (DE.BP - credit_cond) / 10 + mini(LOSS_PRICE_MAX_BP, loss_bp())
	if acct == DE.ACC_GOV:
		return rate + clampi((_debt_gdp_bp() - GOV_DEBT_FREE_BP) / 20, 0, GOV_PREM_MAX_BP)
	return rate

## Money in circulation by the I1 identity (O(1); ledger.money_supply() sums every account).
static func _money(lg) -> int:
	return lg.charter_total + lg.loans_total + lg.written_off_total

func _gdp() -> int:
	var e = econ()
	var g: int = e.stats.indicator(DE.Ind.GDP_Y)
	return g if g > 0 else _money(e.ledger) / 2

func _debt_gdp_bp() -> int:
	return F.ratio_bp(econ().ledger.loan(DE.ACC_GOV), maxi(1, _gdp()))

## Government debt / GDP, bp (GDP = stats' GDP_Y; half the money stock until the first GDP reading).
func debt_gdp_bp() -> int:
	return _debt_gdp_bp()

## GDP the bank measures debt against, mills.
func gdp_base() -> int:
	return _gdp()

## What the bank can still lend to everybody together, mills.
func _room(lg) -> int:
	return maxi(0, F.mulbp(_money(lg), LTM_MAX_BP) - lg.loans_total)

## True for a company nobody lends to: gone, closing, or in distress and worth less than nothing.
func _shut_out(e, fid: int) -> bool:
	var st: int = e.firms.status_of(fid)
	return st == DE.FS_FREE or st == DE.FS_LIQUIDATING or (st == DE.FS_DISTRESS and e.firms.equity(fid) < 0)

## How much more the bank would lend this borrower now, mills (0 = no credit).
func credit_limit(acct: int) -> int:
	var e = econ()
	var lg = e.ledger
	var room: int = _room(lg)
	var lim := 0
	if acct >= DE.ACC_FIRM:
		var fid := acct - DE.ACC_FIRM
		if _shut_out(e, fid):
			return 0
		var col: int = e.firms.collateral(fid)
		var max_debt: int = (F.mulbp(col, LTV_BP) + maxi(0, e.firms.profit_ema[fid]) * PROFIT_DAYS) * credit_cond / DE.BP
		lim = max_debt - lg.loan(acct)
	elif acct == DE.ACC_GOV:
		# Model 5.2: at or above GOV_DEBT_MAX_BP of GDP the bank buys no new bonds (the treasury prorates its payroll).
		lim = F.mulbp(_gdp(), GOV_DEBT_MAX_BP) - lg.loan(DE.ACC_GOV)
	return clampi(lim, 0, room)

## Bank equity, mills (derived: bal(BANK) minus the losses written off; ECON_CONTRACT 9).
func equity() -> int:
	var lg = econ().ledger
	return lg.bal(DE.ACC_BANK) - lg.written_off_total

## Lending standard, bp 3000..12000 (10000 = normal).
func credit_cond_bp() -> int:
	return credit_cond

## Why the policy rate / credit conditions are where they are: [{cause, pct_bp, evidence}], top 3.
func why_rate() -> Array:
	var items: Array = []
	var cond_dev: int = credit_cond - DE.BP
	var c_cause: int = DE.Cause.CREDIT_EASY if cond_dev >= 0 else DE.Cause.CREDIT_TIGHT
	var ev := {"rate_bp": rate, "infl_bp": last_infl, "gap_bp": last_gap, "target_bp": last_target,
		"credit_cond": credit_cond, "loss_bp": loss_bp(), "refused": refused_pq, "lent": lent_pq}
	if auto:
		var t_inf: int = (last_infl - PI_STAR_BP) * 3 / 2
		var t_gap: int = last_gap / 2
		items.append([DE.Cause.DEMAND_UP if t_inf >= 0 else DE.Cause.DEMAND_DOWN, absi(t_inf)])
		items.append([DE.Cause.DEMAND_UP if t_gap >= 0 else DE.Cause.DEMAND_DOWN, absi(t_gap)])
	else:
		items.append([DE.Cause.PLAYER, maxi(1, absi(rate - last_target))])
	items.append([c_cause, absi(cond_dev) / 10])
	# Merge equal causes, then rank (largest first, ties to the lower cause id).
	var causes := PackedInt64Array()
	var wts := PackedInt64Array()
	for it in items:
		var k: int = causes.find(int(it[0]))
		if k < 0:
			causes.append(int(it[0]))
			wts.append(int(it[1]))
		else:
			wts[k] += int(it[1])
	var total: int = F.sum(wts)
	var out: Array = []
	var used := PackedInt64Array()
	used.resize(causes.size())
	used.fill(0)
	for r in mini(3, causes.size()):
		var best := -1
		for i in causes.size():
			if used[i] == 1:
				continue
			if best < 0 or wts[i] > wts[best] or (wts[i] == wts[best] and causes[i] < causes[best]):
				best = i
		if best < 0 or (wts[best] <= 0 and r > 0):
			break
		used[best] = 1
		out.append({"cause": int(causes[best]), "pct_bp": F.ratio_bp(wts[best], total) if total > 0 else DE.BP,
			"evidence": ev})
	return out
