extends RefCounted
## Economy lane L4 (the state): public payroll, benefits and income tax (conservation, accounts, progressive
## schedule), borrowing and the fiscal crisis path (bank refusing -> arrears, who goes unpaid first, the cause, the
## recovery), the state trading office against host stock, land tax and subsidies, privatise / nationalise, news text
## for every kind, headline ranking, the FIN_CRISIS scan (once per episode), save/load idempotence, determinism.
## Contracts are in test_econ_l4_contracts.gd. Where L3's firms/bank are still stubs, small test doubles below stand
## in for exactly the IFACE calls named (marked "stand-in"); the real L3 paths are listed in the L4 report.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Defs = preload("res://sim/defs.gd")
const N = preload("res://sim/econ/news.gd")

## Stand-in for L3's pay-day totals and daily sales (IFACE: wages_paid_day, dividends_paid_day, sales_day).
class FakeFirms extends "res://sim/econ/firms.gd":
	var wpd := [0, 0, 0]
	var dpd := 0
	var sales := 0
	func wages_paid_day(c: int) -> int:
		return int(wpd[c]) if c >= 0 and c < 3 else 0
	func dividends_paid_day() -> int:
		return dpd
	func sales_day(_fid: int) -> int:
		return sales

## A bank that refuses every loan (L3's bank decides; this one always says no).
class RefuseBank extends "res://sim/econ/bank.gd":
	func lend_to(_acct: int, _amt: int, _cause: int) -> int:
		return 0

## The real bank, watching every bond it buys: none may take the debt past GOV_DEBT_MAX_BP of GDP (model 5.2).
class WatchBank extends "res://sim/econ/bank.gd":
	var over := 0
	var over_msg := ""
	func lend_to(acct: int, amt: int, cause: int) -> int:
		var x: int = super.lend_to(acct, amt, cause)
		var debt: int = econ().ledger.loan(DE.ACC_GOV)
		if acct == DE.ACC_GOV and x > 0 and debt > F.mulbp(gdp_base(), GOV_DEBT_MAX_BP):
			over += 1
			over_msg = "lent %d, debt %d, GDP %d" % [x, debt, gdp_base()]
		return x

func _new(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

## Fails cleanly (instead of a script error the runner would count as a pass) on the L1 stubs.
func _api(t, e) -> void:
	t.check(e.gov.has_method("pay_bill") and e.gov.has_method("appraisal") and e.news.has_method("_importance"), "L4 API present (the stub lacks it)")

func _swap(e, key: String, obj):
	var old = e.get(key)
	obj.bind(e)
	obj.reset()
	var i: int = e._mods.find(old)
	if i >= 0:
		e._mods[i] = obj
	e.set(key, obj)
	return obj

func _days(e, host, n: int) -> void:
	for i in n * DE.HOURS_PER_DAY:
		e.hour(host)

## What firms.pay_day does before the state's payroll: the day's wages and dividends land in the households' accounts.
func _pay_private(e, ff) -> void:
	for c in DE.WORK_CLS:
		e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_HH + c, int(ff.wpd[c]), DE.Tag.WAGE, DE.Cause.NONE)
	e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_HH + DE.Cls.OWN, int(ff.dpd), DE.Tag.DIVIDEND, DE.Cause.NONE)

func _drain_gov(e, keep: int) -> void:
	var x: int = e.ledger.bal(DE.ACC_GOV) - keep
	if x >= 0:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_FOREIGN, x, DE.Tag.MISC, DE.Cause.NONE)
	else:
		e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, -x, DE.Tag.MISC, DE.Cause.NONE)

## News records of kind (and subject when >= 0) logged since seq s.
func _logged(e, s: int, kind: int, subject: int = -1) -> Array:
	var out: Array = []
	for r in e.news.since(s):
		if int(r.kind) == kind and (subject < 0 or int(r.subject) == subject):
			out.append(r)
	return out

# --- Payroll, benefits, income tax -------------------------------------------------------------------------------

func test_l4_payroll_benefits_income_tax_conserve(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff = _swap(e, "firms", FakeFirms.new())
	ff.wpd = [100000, 60000, 30000]
	ff.dpd = 50000
	var gv = e.gov
	var led = e.ledger
	_pay_private(e, ff)
	var m0: int = led.money_supply()
	var g0: int = led.bal(DE.ACC_GOV)
	var hh0 := []
	var wage := []
	var ben := []
	var tax := []
	for c in DE.CLS_COUNT:
		hh0.append(led.bal(DE.ACC_HH + c))
	var wt := 0
	var bt := 0
	var tt := 0
	for c in DE.WORK_CLS:
		var w: int = e.labor.workers_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
		var b: int = e.households.unemp(c) * gv.benefit
		var x: int = F.mulbp(int(ff.wpd[c]), int(gv.tax_cls[c])) + F.mulbp(w, int(gv.tax_cls[c]))
		wage.append(w)
		ben.append(b)
		tax.append(x)
		wt += w
		bt += b
		tt += x
	var town: int = F.mulbp(ff.dpd, int(gv.tax_cls[DE.Cls.OWN]))
	tt += town
	t.check(wt > 0 and bt > 0, "the charter town has public workers (%d) and unemployed on benefit (%d)" % [wt, bt])
	gv.day_payroll_tax(0)
	t.check(led.flow(DE.Tag.WAGE_PUBLIC, DE.PER_DAY) == wt, "public wages = workers x public wage: %d vs %d" % [led.flow(DE.Tag.WAGE_PUBLIC, DE.PER_DAY), wt])
	t.check(led.flow(DE.Tag.BENEFIT, DE.PER_DAY) == bt, "benefits = unemployed x benefit: %d vs %d" % [led.flow(DE.Tag.BENEFIT, DE.PER_DAY), bt])
	t.check(led.flow(DE.Tag.TAX_INCOME, DE.PER_DAY) == tt, "income tax on private + public wages + dividends: %d vs %d" % [led.flow(DE.Tag.TAX_INCOME, DE.PER_DAY), tt])
	t.check(led.bal(DE.ACC_GOV) - g0 == tt - wt - bt, "treasury moved by tax - wages - benefits")
	var ok := true
	for c in DE.WORK_CLS:
		ok = ok and led.bal(DE.ACC_HH + c) - int(hh0[c]) == int(wage[c]) + int(ben[c]) - int(tax[c])
	t.check(ok, "each working class got its wages + benefits - its income tax")
	t.check(led.bal(DE.ACC_HH + DE.Cls.OWN) - int(hh0[DE.Cls.OWN]) == -town, "owners pay tax on dividends")
	t.check(led.money_supply() == m0 and led.loan(DE.ACC_GOV) == 0, "no money created (rich treasury, no borrowing)")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

func test_l4_progressive_schedule_and_tax_news(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var gv = e.gov
	var ff = _swap(e, "firms", FakeFirms.new())
	ff.wpd = [1000000, 1000000, 1000000]
	var ascend := func(a) -> bool: return int(a[0]) < int(a[1]) and int(a[1]) < int(a[2]) and int(a[2]) < int(a[3])
	t.check(ascend.call(gv.tax_cls), "the charter schedule is progressive: %s" % [gv.tax_cls])
	var s0: int = e.news.seq()
	gv.set_tax("income", -1, 3000)
	t.check(ascend.call(gv.tax_cls) and int(gv.tax_cls[1]) == 3000 and int(gv.tax_cls[3]) == 6000 and gv.tax_bp("income", -1) == 3000,
		"the headline rate scales every class and keeps the order: %s" % [gv.tax_cls])
	var r := _logged(e, s0, DE.NewsKind.TAX_CHANGE)
	t.check(r.size() == 1 and int(r[0].a) == 3000 and int(r[0].b) == -1 and int(r[0].cause) == DE.Cause.PLAYER and int(r[0].mag_bp) == 1500,
		"TAX_CHANGE: a = new bp, b = -1, cause PLAYER, mag = change: %s" % [r])
	gv.set_tax("income", 2, 4400, DE.Cause.OFFICIAL)
	r = _logged(e, s0, DE.NewsKind.TAX_CHANGE)
	t.check(r.size() == 2 and int(r[1].b) == 2 and int(r[1].cause) == DE.Cause.OFFICIAL, "an official's change carries cause OFFICIAL")
	gv.set_tax("sales", -1, 9999)
	t.check(gv.tax_bp("sales", -1) == 3000, "rates are capped (sales 30 %)")
	_pay_private(e, ff)
	var hh0 := []
	for c in DE.WORK_CLS:
		hh0.append(e.ledger.bal(DE.ACC_HH + c))
	e.labor.release(DE.ACC_GOV, DE.Cause.NONE)
	gv.benefit = 0
	gv.day_payroll_tax(0)
	var paid := []
	for c in DE.WORK_CLS:
		paid.append(int(hh0[c]) - e.ledger.bal(DE.ACC_HH + c))
	t.check(int(paid[0]) < int(paid[1]) and int(paid[1]) < int(paid[2]) and int(paid[2]) == F.mulbp(1000000, 4400),
		"on equal pay a higher class pays more: %s" % [paid])

# --- Borrowing and the fiscal crisis --------------------------------------------------------------------------------

func _check_deficit_news(t, e, s0: int, borrowed: int) -> void:
	var r := _logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_BORROW)
	var debt: int = e.ledger.loan(DE.ACC_GOV)
	t.check(r.size() == 1 and int(r[0].a) == borrowed and int(r[0].b) == debt and int(r[0].cause) == DE.Cause.DEFICIT,
		"one POL_BORROW record: a = borrowed, b = debt, cause = DEFICIT (%s)" % [r])
	var headline := "The state borrowed %s from the bank to cover a budget deficit (debt now %s)." % [
		e.currency.format(borrowed), e.currency.format(debt)]
	t.check(r.size() == 1 and r[0].text == headline, "deficit headline: %s" % [r])

func test_l4_low_treasury_borrows_from_the_bank(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	_drain_gov(e, 1000)
	var s0: int = e.news.seq()
	e.gov.day_payroll_tax(0)
	t.check(e.ledger.loan(DE.ACC_GOV) > 0 and e.ledger.bal(DE.ACC_GOV) >= 0, "the state borrowed for its payroll: debt %d" % e.ledger.loan(DE.ACC_GOV))
	_check_deficit_news(t, e, s0, e.ledger.loan(DE.ACC_GOV))
	t.check(_logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_ARREARS).is_empty() and not e.gov.in_arrears(), "no arrears while the bank lends")
	e.gov.day_close(0)
	# Model 4.6 / the L2b stand-in rule: the state borrows what falls due and holds no idle borrowed cash (it used to
	# borrow ten days of spending ahead: with 12-day years that was most of a year's budget held idle on interest).
	var spend := 0
	for tg in e.gov.SPEND_TAGS:
		spend += e.ledger.flow(tg, DE.PER_DAY)
	var day_need: int = maxi(spend, e.gov.public_payroll_day()) + int(e.bank.gov_interest_due())
	var bal: int = e.ledger.bal(DE.ACC_GOV)
	t.check(bal >= 0 and bal <= day_need * e.gov.CASH_DAYS, "day close: no overdraft, at most %d day(s) of outlays held (%d of %d)" % [e.gov.CASH_DAYS, bal, day_need])
	t.check(e.gov.budget().get("borrowed", 0) == e.ledger.loan(DE.ACC_GOV) and e.check_invariants().is_empty(), "budget shows the borrowing; I1 holds")
	# A surplus repays bonds: a windfall lands in the treasury; day close keeps a day of outlays and repays the rest.
	var debt0: int = e.ledger.loan(DE.ACC_GOV)
	var m0: int = e.ledger.money_supply()
	var gift: int = day_need * e.gov.CASH_DAYS + debt0 / 2
	e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, gift, DE.Tag.MISC, DE.Cause.NONE)
	e.gov.day_close(1)
	var rep: int = debt0 - e.ledger.loan(DE.ACC_GOV)
	t.check(rep >= debt0 / 2 and e.gov.budget().get("repaid", 0) == rep and e.ledger.money_supply() == m0 - rep,
		"the surplus repays bonds (%d of %d; repaying burns the money)" % [rep, debt0])
	t.check(e.ledger.bal(DE.ACC_GOV) <= day_need * e.gov.CASH_DAYS + 1 and e.check_invariants().is_empty(), "only a day of outlays kept; I1 holds")

func test_l4_overdraft_and_quarterly_deficit_news(t) -> void:
	var p := _new()
	var e = p[0]
	var gap: int = e.bank.gdp_base() / 20
	# Rising benefits still point to falling demand in the budget breakdown.
	_drain_gov(e, 0)
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_HH, gap, DE.Tag.BENEFIT, DE.Cause.POLICY)
	var why: Array = e.gov.why_treasury()
	t.check(not why.is_empty() and int(why[0].cause) == DE.Cause.DEMAND_DOWN, "benefits lead the budget change")
	var s0: int = e.news.seq()
	e.gov._treasury(e)
	_check_deficit_news(t, e, s0, gap)
	# After a quarter of repayments the state borrows again, this time with bonds still outstanding.
	e.gov.bond_dir = -1
	e.gov.q_bonds = 0
	_drain_gov(e, -gap)
	s0 = e.news.seq()
	e.gov._treasury(e)
	e.gov._bond_news(e)
	_check_deficit_news(t, e, s0, gap)

## Bills in the order the lead set (decision C): public wages first, then bond interest, then benefits; a short
## treasury prorates public pay over the classes and the labour board sees the share really paid.
func test_l4_interest_after_public_wages_and_payroll_prorates(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var gv = e.gov
	var led = e.ledger
	_swap(e, "bank", RefuseBank.new())                 # the bank buys no new bonds (as at the debt stop)
	var wt := 0
	for c in DE.WORK_CLS:
		wt += e.labor.workers_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
	led.lend(DE.ACC_GOV, wt * 100, DE.Cause.GOV_SPEND)  # bonds outstanding: interest (> the tax withheld) due daily
	var due: int = e.bank.gov_interest_due()
	t.check(wt > 0 and due > wt / 3, "public payroll %d and bond interest %d due" % [wt, due])
	_drain_gov(e, wt)                                  # enough for the wages, nothing for interest or benefits
	var s0: int = e.news.seq()
	var bank0: int = led.bal(DE.ACC_BANK)
	gv.day_payroll_tax(0)
	var owed := 0
	for c in DE.CLS_COUNT:
		owed += int(gv.owed_w[c])
	t.check(owed == 0 and led.flow(DE.Tag.WAGE_PUBLIC, DE.PER_DAY) == wt and gv.paid_bp == DE.BP, "public wages first, in full")
	var got: int = led.bal(DE.ACC_BANK) - bank0
	t.check(int(gv.owed_i) > 0 and got + int(gv.owed_i) == due and got <= led.flow(DE.Tag.TAX_INCOME, DE.PER_DAY),
		"bond interest waits behind the wages: only the tax withheld on the paid wages reached the bank (%d), %d owed of %d" % [got, gv.owed_i, due])
	var arr := _logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_ARREARS)
	var tags := []
	for r in arr:
		tags.append(int(r.b))
	t.check(tags.has(DE.Tag.INTEREST_LOAN) and tags.has(DE.Tag.BENEFIT) and not tags.has(DE.Tag.WAGE_PUBLIC), "arrears: interest and benefits, not wages: %s" % [tags])
	t.check(e.news.text_of(arr[0]).contains("interest on its bonds") or e.news.text_of(arr[-1]).contains("interest on its bonds"), "interest arrears text names the bonds")
	# Next day the treasury holds half the wages: every class gets the same share, the board sees the pay really paid.
	_drain_gov(e, wt / 2)
	var bank1: int = led.bal(DE.ACC_BANK)
	gv.day_payroll_tax(1)
	t.check(led.bal(DE.ACC_BANK) == bank1 and led.bal(DE.ACC_GOV) == 0, "wages short: every mill (the tax withheld on them too) went to the wages, none to the bonds")
	var ok := true
	for c in DE.WORK_CLS:
		if e.labor.workers_at(DE.ACC_GOV, c) > 0:
			ok = ok and int(e.labor.offered_wage(DE.ACC_GOV, c)) == maxi(1, F.mulbp(int(gv.pub_wage[c]), int(gv.paid_bp)))
	t.check(gv.paid_bp > 3000 and gv.paid_bp < 7000, "about half the public pay is paid (%d bp)" % gv.paid_bp)
	t.check(ok, "public posts are offered at the share really paid (pub_wage x %d bp)" % gv.paid_bp)
	var ow := []
	var all_owed := true
	for c in DE.WORK_CLS:
		ow.append(int(gv.owed_w[c]))
		if e.labor.workers_at(DE.ACC_GOV, c) > 0:
			all_owed = all_owed and int(gv.owed_w[c]) > 0 and int(gv.owed_w[c]) < e.labor.workers_at(DE.ACC_GOV, c) * int(gv.pub_wage[c])
	t.check(all_owed, "every class with public staff is paid part and owed part (prorated, not class by class): %s" % [ow])
	t.check(led.bal(DE.ACC_GOV) >= 0 and int(gv.owed_i) > due, "never overdrawn; interest arrears grow (%d)" % gv.owed_i)
	# Money comes back: wages owed first, then the interest owed; full pay offered again.
	led.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, 1000000000, DE.Tag.MISC, DE.Cause.NONE)
	var b0: int = led.bal(DE.ACC_BANK)
	var oi: int = int(gv.owed_i) + int(e.bank.gov_interest_due())
	gv.day_payroll_tax(2)
	owed = 0
	for c in DE.CLS_COUNT:
		owed += int(gv.owed_w[c])
	t.check(owed == 0 and int(gv.owed_i) == 0 and gv.paid_bp == DE.BP, "wages and interest owed paid back; full pay")
	t.check(led.bal(DE.ACC_BANK) - b0 == oi and int(e.labor.offered_wage(DE.ACC_GOV, 0)) == int(gv.pub_wage[0]), "the bank got the interest owed + today's (%d of %d); public pay offered in full again" % [led.bal(DE.ACC_BANK) - b0, oi])
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

## Lead decision B: a deficit (here an unemployment benefit 20x the labour wage: the player's decision) is financed by
## bonds up to the bank's stop at 150 % of GDP, public pay prorates there, and once the bond interest is at least half
## the taxes the state restructures down to 100 % of GDP: the bank takes the loss (I1 holds), a POLICY_CHANGE
## POL_RESTRUCTURE line gives the cause (RATE), and the state is not stuck at the limit afterwards.
func test_l4_debt_stop_and_restructuring(t) -> void:
	var p := _new(5)
	var e = p[0]
	var host = p[1]
	_api(t, e)
	var gv = e.gov
	var led = e.ledger
	var bk = _swap(e, "bank", WatchBank.new())
	_days(e, host, DE.YEAR_DAYS)                        # a year of GDP on the books
	led.lend(DE.ACC_GOV, F.mulbp(bk.gdp_base(), 14000), DE.Cause.GOV_SPEND)   # bonds from earlier deficits: 140 % of GDP,
	_drain_gov(e, 0)                                    # long spent
	gv.set_benefit(DE.WAGE_LAB_START * 20)              # the player's benefit: a deficit the taxes cannot carry
	var s0: int = e.news.seq()
	var stop_d := -1
	var short_days := 0
	var int_on_short := 0
	var restr_d := -1
	var dg_after := 0
	var eq0 := 0
	var debt0 := 0
	var d := 0
	while d < 30 and restr_d < 0:
		for k in DE.HOURS_PER_DAY * DE.SLOTS:
			var before: int = gv.restructures
			var eqb: int = bk.equity()
			var debtb: int = led.loan(DE.ACC_GOV)
			var oi0: int = gv.owed_i
			var due: int = bk.gov_interest_due()
			var sl: int = e.run_next_slot(host)
			if gv.stop_q and stop_d < 0:
				stop_d = d
			if sl == 5 and e.h % DE.HOURS_PER_DAY == DE.HOURS_PER_DAY - 1 and gv.paid_bp < DE.BP:
				short_days += 1
				if int(gv.owed_i) != oi0 + due:
					int_on_short += 1
			if gv.restructures > before:
				restr_d = d
				dg_after = bk.debt_gdp_bp()                # right after the write-off (before stats move GDP)
				eq0 = eqb
				debt0 = debtb
		d += 1
	t.check(stop_d >= 0, "the deficit is financed by bonds up to the bank's stop (day %d)" % stop_d)
	t.check(bk.over == 0, "no bond bought past 150 %% of GDP (%d; %s)" % [bk.over, bk.over_msg])
	t.check(short_days > 0 and int_on_short == 0, "on the %d days public pay was short no bond interest was paid (%d days it was)" % [short_days, int_on_short])
	t.check(restr_d >= 0, "the state restructures (day %d; debt/GDP %d bp)" % [restr_d, bk.debt_gdp_bp()])
	var r := _logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_RESTRUCTURE)
	t.check(r.size() == 1 and int(r[0].cause) == DE.Cause.RATE and int(r[0].a) > 0 and int(r[0].b) == led.loan(DE.ACC_GOV),
		"one restructuring headline, cause RATE, a = written off, b = debt after: %s" % [r])
	var x: int = int(bk.gov_wo_total)
	t.check(x > 0 and x <= debt0 and dg_after >= gv.RESTRUCT_TO_BP - 10 and dg_after <= gv.RESTRUCT_TO_BP + 10,
		"bonds written off down to 100 %% of GDP (%d bp, %d of %d written off)" % [dg_after, x, debt0])
	t.check(e.inv_fail == 0 and e.check_invariants().is_empty(), "I1 holds through the write-off: %s" % [e.check_invariants()])
	t.check(int(bk.equity()) <= eq0 - x / 2, "the bank's equity took the loss (%d -> %d, %d written off)" % [eq0, bk.equity(), x])
	t.check(int(gv.owed_i) == 0, "unpaid interest forgiven")
	var tx: String = e.news.text_of(r[0]) if r.size() > 0 else ""
	t.check(tx.contains("restructured") and tx.ends_with("the interest rate."), "restructuring text: %s" % tx)
	# Not stuck at the limit: the bank buys bonds again at once; with the benefit back at the charter level (the
	# player's fix) the state pays in full and stays off the stop for two quarters. (Kept at 20x, the state is back at
	# the stop within days and restructures again each time interest outweighs half its taxes: the cause is still on.)
	var room: int = bk.credit_limit(DE.ACC_GOV)
	var debt1: int = led.loan(DE.ACC_GOV)
	gv.set_benefit(F.mulbp(DE.WAGE_LAB_START, DE.BENEFIT_START_BP))
	var full_d := -1
	for k in 2 * DE.QUARTER_DAYS:
		_days(e, host, 1)
		var ow := 0
		for c in DE.CLS_COUNT:
			ow += int(gv.owed_w[c])
		if full_d < 0 and ow == 0 and gv.paid_bp == DE.BP and led.loan(DE.ACC_GOV) > debt1:
			full_d = k
	t.check(room > 0 and full_d >= 0, "after the restructuring the bank lends again (room %d) and the state pays all it owes, in full, on new bonds (day %d)" % [room, full_d])
	if int(bk.equity()) < 0:
		var bc := _logged(e, s0, DE.NewsKind.FIN_CRISIS, 0)
		t.check(bc.size() >= 1 and int(bc[-1].cause) == DE.Cause.POLICY, "the bank's crisis names the state's restructuring: %s" % [bc])
	# Save round-trip of the fiscal state.
	var g2 = load("res://sim/econ/government.gd").new()
	g2.from_dict(gv.to_dict())
	var b2 = load("res://sim/econ/bank.gd").new()
	b2.from_dict(bk.to_dict())
	t.check(g2.to_dict() == gv.to_dict() and b2.to_dict() == bk.to_dict(), "gov and bank save round-trip")
	t.check(e.inv_fail == 0, "no invariant failure (%d %s)" % [e.inv_fail, e.inv_first])

func test_l4_bank_refuses_arrears_with_cause_and_order(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var host = p[1]
	_swap(e, "bank", RefuseBank.new())
	_days(e, host, 3)                                  # one normal quarter: revenue and spending on the books
	t.check(e.ledger.loan(DE.ACC_GOV) == 0 and not e.gov.in_arrears(), "a rich treasury needs no credit")
	e.gov.set_tax("income", -1, 0)                     # quarter 1: income tax scrapped, revenue collapses
	var wt := 0
	for c in DE.WORK_CLS:
		wt += e.labor.workers_at(DE.ACC_GOV, c) * int(e.gov.pub_wage[c])
	_drain_gov(e, wt)                                  # enough for public wages, not for benefits
	var s0: int = e.news.seq()
	e.gov.day_payroll_tax(3)
	var owed := 0
	for c in DE.CLS_COUNT:
		owed += int(e.gov.owed_w[c])
	t.check(owed == 0 and e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_DAY) >= wt, "public wages are paid first, in full")
	var r := _logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_ARREARS)
	t.check(r.size() == 1 and int(r[0].b) == DE.Tag.BENEFIT and int(r[0].a) > 0, "benefits go unpaid first: %s" % [r])
	t.check(r.size() == 1 and int(r[0].cause) == DE.Cause.TAX, "the cause is the tax cut that emptied the treasury: %s" % [r])
	t.check(e.ledger.bal(DE.ACC_GOV) >= 0 and e.gov.in_arrears(), "the treasury is never overdrawn by its bills; state in arrears")
	t.check(e.contracts.post({"kind": "supply", "budget": 1000, "good": "planks", "qty": 1, "days": 3}) == -1
		and e.contracts.last_error() != "", "no new contracts while in arrears")
	# Next day nothing at all: public wages go into arrears too and are owed.
	_drain_gov(e, 0)
	e.gov.day_payroll_tax(4)
	owed = 0
	for c in DE.CLS_COUNT:
		owed += int(e.gov.owed_w[c])
	t.check(owed > 0 and e.gov.arrears_owed() >= owed, "unpaid public wages are owed: %d" % owed)
	t.check(_logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_ARREARS).size() == 2, "wage arrears logged once at onset")
	e.gov.day_close(4)
	e.news.scan_hour(4 * 24 + 23)
	var fc := _logged(e, s0, DE.NewsKind.FIN_CRISIS, 1)
	t.check(fc.size() == 1 and int(fc[0].a) > 0, "fiscal crisis headline once, a = owed")
	# Money comes back (e.g. taxes restored): wages owed are paid first, arrears clear, crisis ends after 3 calm days.
	e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, 1000000000, DE.Tag.MISC, DE.Cause.NONE)
	var hh0: int = e.ledger.bal(DE.ACC_HH)
	var owed0: int = e.gov.owed_w[0]
	e.gov.day_payroll_tax(5)
	t.check(owed0 > 0 and int(e.gov.owed_w[0]) == 0 and e.ledger.bal(DE.ACC_HH) - hh0 >= owed0, "owed wages paid back first")
	e.gov.day_close(5)
	t.check(not e.gov.in_arrears(), "arrears cleared")
	var cl := _logged(e, s0, DE.NewsKind.POLICY_CHANGE, N.POL_ARREARS)
	t.check(cl.size() == 4 and int(cl[2].a) == 0 and int(cl[3].a) == 0, "both clearances logged (a = 0)")
	for d in range(5, 10):
		e.news.scan_hour(d * 24 + 23)
	t.check(_logged(e, s0, DE.NewsKind.FIN_CRISIS, 1).size() == 1 and _logged(e, s0, DE.NewsKind.FIN_CRISIS, 3).size() == 1,
		"no second crisis headline; one 'crisis over'")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

# --- State trading office ------------------------------------------------------------------------------------------

func test_l4_state_office_keeps_reserves_with_host_stock(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var host = p[1]
	var g := DE.good("planks")
	var r := Defs.RES_IDS.find("planks")
	var st0: int = host.colony.econ_stock(r)
	_days(e, host, 1)
	var st1: int = host.colony.econ_stock(r)
	t.check(st1 < st0 and st1 > int(e.gov.reserve[r]), "surplus above the reserve goes on sale, gradually: %d -> %d" % [st0, st1])
	t.check(e.market.offered(DE.ACC_GOV, g) > 0 and e.market.offered(DE.ACC_GOV, g) <= st0 - st1, "the office's offer came out of colony stock")
	# Reserve raised to the old stock: the unsold offer comes back first.
	var off: int = e.market.offered(DE.ACC_GOV, g)
	e.gov.set_reserve(r, st0)
	_days(e, host, 1)
	t.check(host.colony.econ_stock(r) >= st1 + off - 1 and e.market.offered(DE.ACC_GOV, g) == 0, "a shortfall takes the office's own offer back")
	# A small shortfall is bought on the market (CAT_GOV) from a seller.
	var fid: int = e.firms.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	e.market.supply_add(DE.ACC_FIRM + fid, g, 500)
	var st2: int = host.colony.econ_stock(r)
	e.gov.set_reserve(r, st2 + 10)
	_days(e, host, 2)
	t.check(host.colony.econ_stock(r) > st2 and e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_PREV_DAY) + e.ledger.flow(DE.Tag.SALE_GOV, DE.PER_DAY) > 0,
		"the state bought planks on the market into storage: %d -> %d" % [st2, host.colony.econ_stock(r)])
	# A big shortfall becomes a supply tender (procurement).
	var rs := Defs.RES_IDS.find("stone")
	e.market.withdraw(DE.ACC_GOV, DE.good("stone"), 1000000)
	host.colony.stock[rs] = 10
	var s0: int = e.news.seq()
	e.gov.set_reserve(rs, 100)
	_days(e, host, 1)
	var po := _logged(e, s0, DE.NewsKind.CONTRACT_POSTED)
	var tq := 0                     # the tender may have had its first bid round already (posted in the stone hour)
	for it in e.contracts.items:
		if bool(it.by_state) and int(it.kind) == 0 and String(it.spec.good) == "stone":
			tq += int(it.spec.qty)
	t.check(po.size() >= 1 and int(po[0].cause) == DE.Cause.SHORTAGE and tq == 90,
		"a big shortfall posts a supply tender for the gap (90 stone): %s" % [po])
	t.check(e.check_invariants().is_empty(), "stock and money invariants: %s" % [e.check_invariants()])

## The state's day close alone (the facade hands the host to the modules only inside hour()), as on a day whose
## hourly state-office slices did not run (gov.hour): the office does the whole day at the close.
func _day_close(e, host) -> void:
	e.gov.office_next = -1
	e.sim = host
	e.gov.day_close(e.h / DE.HOURS_PER_DAY)
	e.sim = null

## Model 3.5 default policy: the office sells the colony's surplus at market, never below the reference cost.
func test_l4_state_office_never_sells_below_ref_cost(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var host = p[1]
	var g := DE.good("planks")
	var r := Defs.RES_IDS.find("planks")
	_days(e, host, 1)
	var off: int = e.market.offered(DE.ACC_GOV, g)
	var st1: int = host.colony.econ_stock(r)
	t.check(off > 0 and e.market.price(g) >= int(e.market.ref_cost[g]), "surplus on sale while the price covers the reference cost")
	var p0: int = e.market.prices[g]
	e.market.prices[g] = int(e.market.ref_cost[g]) - 1          # a glut pushed planks under the reference cost
	_day_close(e, host)
	t.check(e.market.offered(DE.ACC_GOV, g) == 0 and host.colony.econ_stock(r) == st1 + off,
		"under the reference cost the office takes its offer back into storage: offer %d, stock %d -> %d" % [e.market.offered(DE.ACC_GOV, g), st1, host.colony.econ_stock(r)])
	e.market.prices[g] = p0
	_day_close(e, host)
	t.check(e.market.offered(DE.ACC_GOV, g) > 0, "back above it, the surplus goes on sale again")
	t.check(e.check_invariants().is_empty(), "stock and money invariants: %s" % [e.check_invariants()])

# --- Land tax, subsidies -------------------------------------------------------------------------------------------

func test_l4_land_tax_and_subsidy(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var ff = _swap(e, "firms", FakeFirms.new())
	var fid: int = ff.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	ff.activate(fid, 2)
	e.ledger.transfer(DE.ACC_HH + DE.Cls.OWN, DE.ACC_FIRM + fid, 10000000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	e.gov.set_tax("land", -1, 500)
	for d in 3:
		e.gov.day_close(d)
	var want: int = F.mulbp(e.gov.LAND_VALUE_DAYS * e.labor.wage(0), 500) * 3 * ff.mult_bp(DE.sector("sawmill"), 2) / DE.BP / DE.YEAR_DAYS
	t.check(e.ledger.flow(DE.Tag.TAX_LAND, DE.PER_DAY) == want and want > 0, "land tax by level: %d vs %d" % [e.ledger.flow(DE.Tag.TAX_LAND, DE.PER_DAY), want])
	ff.sales = 200000
	e.gov.set_subsidy(DE.good("planks"), 1000)
	var c0: int = e.ledger.bal(DE.ACC_FIRM + fid)
	var l0: int = e.ledger.flow(DE.Tag.TAX_LAND, DE.PER_DAY)
	e.gov.day_close(3)
	t.check(e.ledger.flow(DE.Tag.SUBSIDY, DE.PER_DAY) == 20000, "subsidy = 10 %% of the day's sales: %d" % e.ledger.flow(DE.Tag.SUBSIDY, DE.PER_DAY))
	t.check(e.ledger.bal(DE.ACC_FIRM + fid) - c0 == 20000 - (e.ledger.flow(DE.Tag.TAX_LAND, DE.PER_DAY) - l0), "firm cash moved by subsidy - land tax")
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

# --- Privatise / nationalise ---------------------------------------------------------------------------------------

func test_l4_privatize_and_nationalize(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var led = e.ledger
	var gv = e.gov
	var m0: int = led.money_supply()
	t.check(gv.privatize(999) != "", "unknown building refused")
	var store := -1
	for row in gv.pub_jobs:
		if int(row[1]) < 0:
			store = int(row[0])
	t.check(store >= 0 and gv.privatize(store) != "", "a building that makes no market good cannot be sold")
	var row: Array = gv.pub_jobs[0].duplicate()
	var bldg := int(row[0])
	var jobs := int(row[2]) + int(row[3]) + int(row[4])
	var w0: int = e.labor.wanted_at(DE.ACC_GOV, 0)
	var price: int = gv.appraisal(bldg)
	var g0: int = led.bal(DE.ACC_GOV)
	var s0: int = e.news.seq()
	t.check(gv.privatize(bldg) == "", "privatise building %d" % bldg)
	var pr := _logged(e, s0, DE.NewsKind.PRIVATIZED, bldg)
	t.check(pr.size() == 1 and int(pr[0].b) == price and price > 0, "PRIVATIZED news: b = appraisal %d: %s" % [price, pr])
	var fid := int(pr[0].a) if pr.size() == 1 else -1
	t.check(fid >= 0 and e.firms.status_of(fid) == DE.FS_ACTIVE and e.firms.kind[fid] == int(row[1]), "a new firm runs it at once")
	t.check(led.bal(DE.ACC_GOV) - g0 == price and led.flow(DE.Tag.STATE_SALE, DE.PER_DAY) == price, "treasury got the price (STATE_SALE)")
	t.check(led.bal(DE.ACC_FIRM + fid) > 0 and led.flow(DE.Tag.EQUITY_IN, DE.PER_DAY) == led.bal(DE.ACC_FIRM + fid), "owners put in working capital")
	t.check(gv._row(bldg) < 0 and e.labor.wanted_at(DE.ACC_GOV, 0) == w0 - int(row[2]), "the building's public posts are gone")
	t.check(e.labor.wanted_at(DE.ACC_FIRM + fid, 0) == int(row[2]) and jobs > 0, "the firm offers the same jobs")
	t.check(gv.privatize(bldg) != "", "sold buildings cannot be sold twice")
	# Nationalise it back: fair value (book equity, not listed) + 15 % premium to the owners.
	var fair: int = gv.fair_value(fid)
	var o0: int = led.bal(DE.ACC_HH + DE.Cls.OWN)
	s0 = e.news.seq()
	t.check(gv.nationalize(fid) == "", "nationalise")
	var paid := fair + F.mulbp(fair, gv.NAT_PREMIUM_BP)
	t.check(led.bal(DE.ACC_HH + DE.Cls.OWN) - o0 == paid and led.flow(DE.Tag.SHARE_TRADE, DE.PER_DAY) == paid, "owners paid fair value + premium: %d" % paid)
	var na := _logged(e, s0, DE.NewsKind.NATIONALIZED, fid)
	t.check(na.size() == 1 and int(na[0].a) == paid, "NATIONALIZED news: a = price")
	t.check(gv.nationalize(9999) != "", "no such company refused")
	t.check(led.money_supply() == m0 and e.check_invariants().is_empty(), "no money created")
	# needs L3: the stake itself (firms.set_gov_stake / gov_stake are stubs at the base).
	t.check(int(e.firms.gov_stake(fid)) == DE.BP, "needs L3: the state holds 100 %% after nationalising (gov_stake %d)" % int(e.firms.gov_stake(fid)))

## Lane v021-govfix G4: a state company with no public building sells the state's stake back at fair value (the
## inverse of nationalise, no premium); the command validates as econ_privatize with bldg -1 + fid.
func test_l4_privatize_firm_sells_the_stake(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var led = e.ledger
	var gv = e.gov
	var m0: int = led.money_supply()
	var bldg := int(gv.pub_jobs[0][0])
	var s0: int = e.news.seq()
	t.check(gv.privatize(bldg) == "", "privatise building %d" % bldg)
	var pr := _logged(e, s0, DE.NewsKind.PRIVATIZED, bldg)
	var fid := int(pr[0].a) if pr.size() == 1 else -1
	t.check(fid >= 0, "a firm runs the sold building")
	t.check(gv.privatize_firm(fid) != "", "a company the state holds no part of is refused")
	t.check(gv.nationalize(fid) == "", "nationalise it")
	t.check(int(e.firms.gov_stake(fid)) == DE.BP, "the state holds it all")
	var fair: int = gv.fair_value(fid)
	var g0: int = led.bal(DE.ACC_GOV)
	var o0: int = led.bal(DE.ACC_HH + DE.Cls.OWN)
	s0 = e.news.seq()
	t.check(gv.privatize_firm(fid) == "", "sell the state's stake")
	t.check(led.bal(DE.ACC_GOV) - g0 == fair and o0 - led.bal(DE.ACC_HH + DE.Cls.OWN) == fair, "owners paid fair value %d to the treasury" % fair)
	t.check(int(e.firms.gov_stake(fid)) == 0 and e.firms.status_of(fid) == DE.FS_ACTIVE, "private again, still running")
	var pz := _logged(e, s0, DE.NewsKind.PRIVATIZED, -1)
	t.check(pz.size() == 1 and int(pz[0].a) == fid and int(pz[0].b) == fair, "PRIVATIZED news names the company: %s" % [pz])
	t.check(gv.privatize_firm(fid) != "" and gv.privatize_firm(9999) != "", "twice / no such company refused")
	t.check(led.money_supply() == m0 and e.check_invariants().is_empty(), "no money created")
	var c: Dictionary = CE.privatize_firm(5, fid)
	t.check(CE.validate(c) == "" and int(c.bldg) == -1 and int(c.fid) == fid, "privatize_firm command validates: %s" % [CE.validate(c)])
	t.check(CE.validate({"type": "econ_privatize", "tick": 5, "bldg": 3, "fid": fid}) != "", "bldg and fid together refused")
	t.check(CE.validate(CE.privatize(5, bldg)) == "", "the building form still validates")

## The buyers' working capital is financing, not the new firm's first-day profit (else the first quarter shows a
## windfall, pays profit tax and dividends on it, and the exchange's earnings read it as income).
func test_l4_privatized_capital_not_profit(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	_api(t, e)
	var led = e.ledger
	var row: Array = e.gov.pub_jobs[0].duplicate()
	var s0: int = e.news.seq()
	t.check(e.gov.privatize(int(row[0])) == "", "privatise building %d" % int(row[0]))
	var pr := _logged(e, s0, DE.NewsKind.PRIVATIZED, int(row[0]))
	var fid := int(pr[0].a) if pr.size() == 1 else -1
	var work: int = led.bal(DE.ACC_FIRM + fid) if fid >= 0 else 0
	t.check(fid >= 0 and work > 0, "the firm holds the owners' working capital (%d)" % work)
	t.check(fid >= 0 and int(e.firms.fin_since[fid]) == work, "booked as financing (fin_since %d)" % (int(e.firms.fin_since[fid]) if fid >= 0 else 0))
	_days(e, host, 2)
	var pe: int = int(e.firms.profit_ema[fid]) if fid >= 0 else 0
	t.check(fid >= 0 and pe < work / 10, "two days later the profit EMA (%d) holds no share of the capital (%d)" % [pe, work])
	t.check(e.check_invariants().is_empty(), "invariants: %s" % [e.check_invariants()])

# --- News ----------------------------------------------------------------------------------------------------------

func test_l4_news_text_every_kind(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	t.check(N.CAUSE_WORDS.size() == DE.CAUSE_COUNT and N.CAUSE_WORDS[DE.Cause.DEFICIT] == "a budget deficit",
		"news has words for every cause")
	var fid: int = e.firms.create("sawmill", 0, DE.ACC_HH + DE.Cls.OWN)
	var bad: Array = []
	for k in DE.NEWS_IDS.size():
		for v in [[0, 0, 0, 0], [fid, 1500, 3, 12], [1, -800, -500, 2], [N.POL_ARREARS, 300, 25000, DE.Tag.WAGE_PUBLIC], [2, 25, 1825, 1850]]:
			for cause in [DE.Cause.NONE, DE.Cause.INPUT_COST, DE.Cause.PLAYER]:
				var rec := {"seq": 0, "h": 0, "kind": k, "subject": v[0], "cause": cause, "mag_bp": v[1], "a": v[2], "b": v[3]}
				var s: String = e.news.text_of(rec)
				var ok := s.length() >= 12 and s.ends_with(".") and s.substr(0, 1) == s.substr(0, 1).to_upper() \
					and not s.contains("%") and not s.contains("  ") or (s.contains("%") and not s.contains("%s") and not s.contains("%d"))
				if not ok or s.contains("%s") or s.contains("%d"):
					bad.append([DE.NEWS_IDS[k], s])
	t.check(bad.is_empty(), "every kind has sane text: %s" % [bad.slice(0, 4)])
	var name: String = e.firms.name_of(fid)
	var tb: String = e.news.text_of({"kind": DE.NewsKind.FIRM_BANKRUPT, "subject": fid, "cause": DE.Cause.INPUT_COST, "mag_bp": 0, "a": 6, "b": 12})
	t.check(tb == "%s went bankrupt: input costs rose; 12 jobs lost." % name, "bankruptcy headline: %s" % tb)
	var tp: String = e.news.text_of({"kind": DE.NewsKind.PRICE_MOVE, "subject": DE.good("planks"), "cause": DE.Cause.SHORTAGE, "mag_bp": 3000, "a": 1000, "b": 1300})
	t.check(tp.begins_with("Planks up 30% to ") and tp.ends_with(": supply ran short."), "price headline: %s" % tp)
	var ta: String = e.news.text_of({"kind": DE.NewsKind.POLICY_CHANGE, "subject": N.POL_ARREARS, "cause": DE.Cause.TAX, "mag_bp": -DE.BP, "a": 5000, "b": DE.Tag.WAGE_PUBLIC})
	t.check(ta.contains("could not pay") and ta.contains("public wages") and ta.ends_with("taxes."), "arrears headline: %s" % ta)
	var old: String = e.news.text_of({"kind": DE.NewsKind.POLICY_CHANGE, "subject": N.POL_BORROW,
		"cause": DE.Cause.DEMAND_DOWN, "a": 1000, "b": 2000})
	t.check(old.ends_with("): demand fell."), "old borrow records keep their cause: %s" % old)
	e.news.log(DE.NewsKind.FIRM_BANKRUPT, fid, DE.Cause.DEMAND_DOWN, 0, 6, 3)
	var it: Array = e.snapshot().news.items
	t.check(it.size() >= 1 and String(it[0].text).contains(name), "snapshot items carry text")
	t.check(String(e.news.since(e.news.seq() - 1)[0].text).contains("3 jobs lost"), "since() carries text")

func test_l4_headlines_by_importance_then_recency(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var nw = e.news
	nw.log(DE.NewsKind.PRICE_MOVE, 3, DE.Cause.SHORTAGE, 300, 1000, 1030)
	nw.log(DE.NewsKind.FIRM_BANKRUPT, 0, DE.Cause.DEMAND_DOWN, 0, 6, 2)
	nw.log(DE.NewsKind.HIRE, 0, DE.Cause.DEMAND_UP, 100, 5, 0)
	nw.log(DE.NewsKind.TAX_CHANGE, 2, DE.Cause.PLAYER, 100, 600, -1)
	nw.log(DE.NewsKind.PRICE_MOVE, 5, DE.Cause.SHORTAGE, 2500, 1000, 1250)
	var hl: Array = nw.headlines(6)
	var kinds: Array = []
	for r in hl:
		kinds.append(int(r.kind))
	t.check(kinds == [DE.NewsKind.FIRM_BANKRUPT, DE.NewsKind.PRICE_MOVE, DE.NewsKind.TAX_CHANGE, DE.NewsKind.CHARTER,
		DE.NewsKind.HIRE, DE.NewsKind.PRICE_MOVE], "crisis first, then decisions/big moves newest first, then routine: %s" % [kinds])
	t.check(int(hl[1].mag_bp) == 2500 and int(hl[5].mag_bp) == 300, "a 25 % price move ranks above a 3 % one")
	e.h = 500                                            # three days later: older news only fills the tail
	nw.log(DE.NewsKind.HIRE, 1, DE.Cause.DEMAND_UP, 100, 7, 0)
	hl = nw.headlines(2)
	t.check(int(hl[0].kind) == DE.NewsKind.HIRE and int(hl[1].kind) == DE.NewsKind.PRICE_MOVE, "outside the window: newest first")

func test_l4_fin_crisis_once_per_episode(t) -> void:
	var p := _new()
	var e = p[0]
	_api(t, e)
	var s0: int = e.news.seq()
	e.ledger.transfer(DE.ACC_BANK, DE.ACC_FOREIGN, 5000000, DE.Tag.MISC, DE.Cause.NONE)   # the bank's capital is gone
	for d in 6:
		e.news.scan_hour(d * 24 + 23)
		e.news.scan_hour(d * 24 + 5)                      # mid-day scans never log
	var fc := _logged(e, s0, DE.NewsKind.FIN_CRISIS)
	t.check(fc.size() == 1 and int(fc[0].subject) == 0 and int(fc[0].a) < 0, "one banking-crisis headline for the whole episode: %s" % [fc])
	e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_BANK, 5000000, DE.Tag.MISC, DE.Cause.NONE)
	for d in range(6, 9):
		e.news.scan_hour(d * 24 + 23)
	fc = _logged(e, s0, DE.NewsKind.FIN_CRISIS)
	t.check(fc.size() == 2 and int(fc[1].subject) == 2, "one 'crisis over' when capital is back")
	t.check(_logged(e, s0, DE.NewsKind.RECESSION).is_empty() and _logged(e, s0, DE.NewsKind.INFLATION).is_empty(),
		"scan_hour leaves recession/inflation to L2's stats")

# --- Save / load, determinism ---------------------------------------------------------------------------------------

func _busy_run(seed: int, reload_at: int) -> Array:
	var p := _new(seed, 1500)
	var e = p[0]
	var host = p[1]
	e.apply_command(CE.set_tax(0, "land", -1, 200), host)
	e.apply_command(CE.set_subsidy(0, "bread", 500), host)
	e.apply_command(CE.privatize(0, 2), host)
	e.apply_command(CE.set_reserve(0, "planks", 900), host)
	var hashes: Array = []
	for d in 8:
		if d == reload_at:
			var e2 = Econ.new()
			e2.debug_checks = true
			e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
			e = e2
		_days(e, host, 1)
		hashes.append(e.state_hash())
	return [e, hashes]

func test_l4_save_load_idempotent(t) -> void:
	var r := _busy_run(11, -1)
	var e = r[0]
	_api(t, e)
	for key in ["gov", "contracts", "news"]:
		var d: Dictionary = e.to_dict()[key]
		var m = e.get(key)
		var copy = m.get_script().new()
		copy.bind(e)
		copy.from_dict(JSON.parse_string(JSON.stringify(d)))
		t.check(JSON.stringify(copy.to_dict(), "", true) == JSON.stringify(d, "", true), "%s: load -> save identical" % key)
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.state_hash() == e.state_hash(), "whole economy hash survives a JSON round trip")

func test_l4_determinism_with_reload(t) -> void:
	var a := _busy_run(5, -1)
	var b := _busy_run(5, 4)
	t.check(a[0].ledger.flow(DE.Tag.STATE_SALE, DE.PER_YEAR) > 0 and a[0].ledger.flow(DE.Tag.TAX_LAND, DE.PER_YEAR) > 0,
		"the run privatised a building and collected land tax")
	t.check(a[1] == b[1], "same seed, same commands, reload mid-run: same hashes %s vs %s" % [a[1], b[1]])
	t.check(a[0].inv_fail == 0 and b[0].inv_fail == 0, "no invariant failures: %s" % a[0].inv_first)
