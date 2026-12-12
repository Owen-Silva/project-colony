extends RefCounted
## Lane v021-govborrow (Owen 12-11: "how would i go about borrowing money as the government?"): the player's Borrow /
## Pay back commands (econ_gov_borrow / econ_gov_repay), the bank's partial lend and refusal at the limit, the kept
## cash the day-end repay pass leaves alone, save/load of the kept cash (only when not 0), the budget's true yearly
## rate (rate_days, rev_rate / spend_rate / bal_rate) and the Borrowing box's preview numbers.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const N = preload("res://sim/econ/news.gd")

## A bank that refuses every loan (puts the state in arrears when its treasury runs dry).
class RefuseBank extends "res://sim/econ/bank.gd":
	func credit_limit(_acct: int) -> int:
		return 0

func _new(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

func _days(e, host, n: int) -> void:
	for i in n * DE.HOURS_PER_DAY:
		e.hour(host)

func _swap(e, key: String, obj):
	var old = e.get(key)
	obj.bind(e)
	obj.reset()
	var i: int = e._mods.find(old)
	if i >= 0:
		e._mods[i] = obj
	e.set(key, obj)
	return obj

func _logged(e, s: int, subject: int) -> Array:
	var out: Array = []
	for r in e.news.since(s):
		if int(r.kind) == DE.NewsKind.POLICY_CHANGE and int(r.subject) == subject:
			out.append(r)
	return out

func _drain_gov(e, keep: int) -> void:
	var x: int = e.ledger.bal(DE.ACC_GOV) - keep
	if x >= 0:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_FOREIGN, x, DE.Tag.MISC, DE.Cause.NONE)
	else:
		e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, -x, DE.Tag.MISC, DE.Cause.NONE)

func _api(t, e) -> bool:
	# CE.gov_borrow / gov_repay are static: the calls below fail to parse if they are missing (CE.has_method on the
	# class constant is itself a parse error: "Cannot call non-static function has_method()").
	var ok: bool = e.gov.has_method("borrow_cmd") and e.gov.has_method("repay_cmd")
	t.check(ok, "the borrow / pay back API is present")
	return ok

func test_gov_borrow_command_lends_keeps_and_logs(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 3)
	t.check(CE.validate(CE.normalize(CE.gov_borrow(0, 0))) != "", "a borrow of 0 is refused by validate")
	t.check(CE.validate(CE.normalize(CE.gov_borrow(0, 25000 * DE.MILLS))) == "", "a borrow of 25k validates")
	var led = e.ledger
	var bal0: int = led.bal(DE.ACC_GOV)
	var debt0: int = led.loan(DE.ACC_GOV)
	var m0: int = led.money_supply()
	var room: int = e.gov.debt_room()
	var amt: int = mini(room / 4, 10000 * DE.MILLS)
	t.check(amt > 0, "the bank has room to lend the state (%d)" % room)
	var s0: int = e.news.seq()
	var why: String = e.apply_command(CE.gov_borrow(0, amt), host)      # n = mills
	var got: int = amt
	t.check(why == "", "Borrow goes through (%s)" % why)
	t.check(led.loan(DE.ACC_GOV) == debt0 + got and led.bal(DE.ACC_GOV) == bal0 + got,
		"debt and treasury both grow by the amount (%d: debt %d -> %d, cash %d -> %d)" % [got, debt0,
		led.loan(DE.ACC_GOV), bal0, led.bal(DE.ACC_GOV)])
	t.check(led.money_supply() == m0 + got and e.check_invariants().is_empty(), "the loan creates the money; I1 holds")
	t.check(e.gov.keep_cash == got, "the borrowed cash is kept (%d)" % e.gov.keep_cash)
	var r := _logged(e, s0, N.POL_BORROW)
	t.check(r.size() == 1 and int(r[0].a) == got and int(r[0].b) == led.loan(DE.ACC_GOV) and int(r[0].cause) == DE.Cause.PLAYER,
		"one POL_BORROW news line: a = borrowed, b = debt, cause = the player (%s)" % [r])
	var headline := "The state borrowed %s from the bank (debt now %s): your decision." % [
		e.currency.format(got), e.currency.format(led.loan(DE.ACC_GOV))]
	t.check(r.size() == 1 and r[0].text == headline, "Borrow keeps the player's headline: %s" % [r])
	t.check(String(e.gov.last_note).contains(e.gov._fmt(got)) and String(e.gov.last_note).contains(e.gov._fmt(led.loan(DE.ACC_GOV))),
		"the toast gives the real amount and the debt: %s" % e.gov.last_note)
	# A second borrowing (debt already > 0) logs its own line too.
	var s1: int = e.news.seq()
	t.check(e.gov.borrow_cmd(DE.MILLS * 1000, DE.Cause.PLAYER) == "" and _logged(e, s1, N.POL_BORROW).size() == 1,
		"a second Borrow logs one more news line")
	t.check(e.gov.keep_cash == got + DE.MILLS * 1000, "the kept cash adds up (%d)" % e.gov.keep_cash)

func test_gov_borrow_partial_then_refused_at_limit(t) -> void:
	var p := _new(5)
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, DE.YEAR_DAYS)
	var led = e.ledger
	var room: int = e.gov.debt_room()
	t.check(room > 0, "room to borrow after a year (%d)" % room)
	var ask: int = room + 1000 * DE.MILLS
	var debt0: int = led.loan(DE.ACC_GOV)
	var why: String = e.gov.borrow_cmd(ask, DE.Cause.PLAYER)
	var got: int = led.loan(DE.ACC_GOV) - debt0
	t.check(why == "" and got == room, "asking past the limit lends the room only (%d of %d)" % [got, ask])
	t.check(String(e.gov.last_note).contains("lent only") and String(e.gov.last_note).contains(e.gov._fmt(got)),
		"the toast says only part was lent, with the real amount: %s" % e.gov.last_note)
	t.check(not e.gov.stop_q, "a player's partial lend does not set the bank's debt stop")
	var debt1: int = led.loan(DE.ACC_GOV)
	var s0: int = e.news.seq()
	why = e.gov.borrow_cmd(1000 * DE.MILLS, DE.Cause.PLAYER)
	t.check(why != "" and led.loan(DE.ACC_GOV) == debt1 and _logged(e, s0, N.POL_BORROW).is_empty(),
		"at the limit the bank refuses: nothing lent, no news (%s)" % why)
	t.check(why.contains("limit"), "the refusal says why (%s)" % why)
	var b: Dictionary = e.gov.budget()
	t.check(int(b.room) == 0 and int((b.borrow_at as Array)[0][0]) == 0, "the box shows no room left and a preview of 0")

func _check_borrow_why(t, e, amt: int, want: int) -> void:
	var debt: int = e.ledger.loan(DE.ACC_GOV)
	var h0: int = e.state_hash()
	var note: String = e.gov.last_note
	var why: String = e.gov.borrow_why(amt)
	t.check(e.state_hash() == h0 and e.gov.last_note == note, "asking why leaves the sim and toast alone")
	var actual: String = e.gov.borrow_cmd(amt, DE.Cause.PLAYER)
	t.check(why == actual and (why != "") == (want == 0) and e.ledger.loan(DE.ACC_GOV) - debt == want,
		"Borrow %d expecting %d: preview '%s', command '%s'" % [amt, want, why, actual])

func test_gov_borrow_why_matches_command(t) -> void:
	var p := _new()
	var e = p[0]
	var amt := int(CE.BORROW_STEPS[0]) * DE.MILLS
	# At 150% of this GDP the same press lends in full, then in part, then nothing.
	e.stats.ind[DE.Ind.GDP_Y] = amt
	_check_borrow_why(t, e, 0, 0)
	_check_borrow_why(t, e, amt, amt)
	_check_borrow_why(t, e, amt, amt / 2)
	_check_borrow_why(t, e, amt, 0)
	# Below the debt limit, but the bank itself has nothing to lend.
	e.stats.ind[DE.Ind.GDP_Y] = 2 * amt
	_swap(e, "bank", RefuseBank.new())
	_check_borrow_why(t, e, amt, 0)

func test_gov_borrow_pay_back(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 3)
	var led = e.ledger
	t.check(e.gov.repay_cmd(1000, DE.Cause.PLAYER).contains("no debt") or led.loan(DE.ACC_GOV) > 0,
		"Pay back with no debt is refused")
	var amt: int = mini(e.gov.debt_room() / 4, 20000 * DE.MILLS)
	e.gov.borrow_cmd(amt, DE.Cause.PLAYER)
	var debt0: int = led.loan(DE.ACC_GOV)
	var bal0: int = led.bal(DE.ACC_GOV)
	var m0: int = led.money_supply()
	var x: int = amt / 4
	var s0: int = e.news.seq()
	var why: String = e.apply_command(CE.gov_repay(0, x), host)
	var paid: int = x
	t.check(why == "" and led.loan(DE.ACC_GOV) == debt0 - paid and led.bal(DE.ACC_GOV) == bal0 - paid,
		"Pay back moves the amount from the treasury to the bank (%d: debt %d, cash %d)" % [paid, led.loan(DE.ACC_GOV),
		led.bal(DE.ACC_GOV)])
	t.check(led.money_supply() == m0 - paid and e.check_invariants().is_empty(), "repaying burns the money; I1 holds")
	t.check(e.gov.keep_cash == amt - paid, "the kept cash shrinks by what is paid (%d)" % e.gov.keep_cash)
	var r := _logged(e, s0, N.POL_BORROW)
	t.check(r.size() == 1 and int(r[0].a) == -paid and int(r[0].b) == led.loan(DE.ACC_GOV), "one news line: a = -paid (%s)" % [r])
	# Pay back more than is spare: limited to the cash above one day of outlays, with the reason.
	var floor_c: int = e.gov.day_need() * e.gov.CASH_DAYS
	var spare: int = mini(led.loan(DE.ACC_GOV), led.bal(DE.ACC_GOV) - floor_c)
	t.check(int(e.gov.budget().repay_max) == spare, "the box's most to pay back = cash above a day of bills (%d)" % spare)
	var debt1: int = led.loan(DE.ACC_GOV)
	why = e.gov.repay_cmd(debt1 * 10, DE.Cause.PLAYER)
	t.check(why == "" and debt1 - led.loan(DE.ACC_GOV) == spare, "a big Pay back pays only the spare cash (%d)" % (debt1 - led.loan(DE.ACC_GOV)))
	t.check(led.bal(DE.ACC_GOV) >= floor_c, "the treasury keeps a day of bills (%d >= %d)" % [led.bal(DE.ACC_GOV), floor_c])
	if led.loan(DE.ACC_GOV) > 0:
		t.check(String(e.gov.last_note).contains("keeps"), "the toast says why it was limited: %s" % e.gov.last_note)
		why = e.gov.repay_cmd(1000 * DE.MILLS, DE.Cause.PLAYER)
		t.check(why.contains("Nothing spare"), "nothing spare left: refused with the reason (%s)" % why)

func test_gov_borrow_pay_back_refused_in_arrears(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 2)
	e.ledger.lend(DE.ACC_GOV, 5000 * DE.MILLS, DE.Cause.GOV_SPEND)
	_swap(e, "bank", RefuseBank.new())
	_drain_gov(e, 0)
	e.gov.day_payroll_tax(0)
	t.check(e.gov.in_arrears(), "a dry treasury with the bank refusing: the state is in arrears")
	var debt0: int = e.ledger.loan(DE.ACC_GOV)
	e.ledger.transfer(DE.ACC_FOREIGN, DE.ACC_GOV, 100000 * DE.MILLS, DE.Tag.MISC, DE.Cause.NONE)
	var why: String = e.gov.repay_cmd(1000 * DE.MILLS, DE.Cause.PLAYER)
	t.check(why.contains("behind on its bills") and e.ledger.loan(DE.ACC_GOV) == debt0, "no Pay back while in arrears (%s)" % why)
	t.check(int(e.gov.budget().repay_max) == 0, "the box offers nothing to pay back in arrears")

## The day-end repay pass (government._treasury) leaves the borrowed cash alone (twin runs: kept vs not kept, exact
## numbers), the cash is still there after a whole day, and the kept amount follows the treasury down when spent.
func test_gov_borrow_kept_cash_survives_day_end(t) -> void:
	var K: int = 30000 * DE.MILLS
	var spare: int = 500 * DE.MILLS
	var runs: Array = []
	for keep in [true, false]:
		var p := _new(9)
		var e = p[0]
		var host = p[1]
		if not _api(t, e):
			return
		_days(e, host, 3)
		e.ledger.lend(DE.ACC_GOV, 40000 * DE.MILLS, DE.Cause.GOV_SPEND)   # an old debt the surplus could repay
		var why: String = e.gov.borrow_cmd(K, DE.Cause.PLAYER)
		var got: int = e.gov.keep_cash                                    # what the bank lent (all of K, or part)
		t.check(why == "" and got > 0, "the bank lends for the kept-cash twin (%s, %d)" % [why, got])
		var floor0: int = e.gov.day_need() * e.gov.CASH_DAYS            # (the interest due includes the new loan)
		_drain_gov(e, floor0 + spare + got)                               # a day of bills + a little spare + the loan
		if not keep:
			e.gov.keep_cash = 0
		var debt0: int = e.ledger.loan(DE.ACC_GOV)
		e.gov._treasury(e)
		runs.append({"paid": debt0 - e.ledger.loan(DE.ACC_GOV), "bal": e.ledger.bal(DE.ACC_GOV), "keep": e.gov.keep_cash,
			"floor": floor0, "got": got, "e": e, "host": host})
	var a: Dictionary = runs[0]
	var b: Dictionary = runs[1]
	print("GOVBORROW kept: keep=%s nokeep=%s" % [[a.paid, a.bal, a.keep], [b.paid, b.bal, b.keep]])
	t.check(int(a.paid) == spare and int(a.keep) == int(a.got) and int(a.bal) == int(a.floor) + int(a.got),
		"day end with the borrowed cash kept: only the spare above a day of bills + the kept cash repays (%d), %d kept" % [
		int(a.paid), int(a.keep)])
	t.check(int(b.paid) == spare + int(b.got) and int(b.bal) == int(b.floor), "the twin without the rule pays the borrowed cash straight back (%d)" % int(b.paid))
	# A whole day on: the borrowed cash is still in the treasury next morning (kept = what is left of it).
	var e = a.e
	var debt1: int = e.ledger.loan(DE.ACC_GOV)
	_days(e, a.host, 1)
	t.check(e.gov.keep_cash > 0 and e.ledger.bal(DE.ACC_GOV) >= e.gov.keep_cash,
		"next morning: cash %d, kept %d" % [e.ledger.bal(DE.ACC_GOV), e.gov.keep_cash])
	t.check(e.ledger.loan(DE.ACC_GOV) >= debt1 - maxi(0, e.ledger.bal(DE.ACC_GOV) - e.gov.keep_cash),
		"the day end repaid at most the cash above the kept amount (debt %d -> %d)" % [debt1, e.ledger.loan(DE.ACC_GOV)])
	# Spending below the kept cash: the kept amount follows the treasury down.
	_drain_gov(e, 10000 * DE.MILLS)
	e.gov._treasury(e)
	t.check(e.gov.keep_cash <= 10000 * DE.MILLS, "spent cash leaves the kept amount (%d)" % e.gov.keep_cash)

## A treasury with idle cash of its own: the day-end pass repays at most the old debt, never the player's own loan from
## that cash (else the borrowed amount is paid straight back overnight: debt gone, treasury down by the loan).
func test_gov_borrow_kept_with_idle_cash(t) -> void:
	var p := _new(11)
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 3)
	var K: int = 25000 * DE.MILLS
	var idle: int = 100000 * DE.MILLS
	var d0: int = e.ledger.loan(DE.ACC_GOV)                              # whatever the town borrowed by itself
	var why: String = e.gov.borrow_cmd(K, DE.Cause.PLAYER)
	var got: int = e.gov.keep_cash
	t.check(why == "" and got > 0, "the bank lends (%s, %d)" % [why, got])
	var floor0: int = e.gov.day_need() * e.gov.CASH_DAYS
	_drain_gov(e, floor0 + got + idle)
	e.gov._treasury(e)
	var paid: int = d0 + got - e.ledger.loan(DE.ACC_GOV)
	print("GOVBORROW idle: d0=%d got=%d paid=%d bal=%d keep=%d" % [d0, got, paid, e.ledger.bal(DE.ACC_GOV), e.gov.keep_cash])
	t.check(paid == mini(idle, d0) and e.gov.keep_cash == got and e.ledger.loan(DE.ACC_GOV) >= got,
		"idle cash repays only the old debt (%d of %d), the player's loan %d stays (debt %d)" % [paid, d0, got,
		e.ledger.loan(DE.ACC_GOV)])
	t.check(e.ledger.bal(DE.ACC_GOV) == floor0 + got + idle - paid, "the treasury keeps the borrowed cash (%d)" % e.ledger.bal(DE.ACC_GOV))

func test_gov_borrow_save_load(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 2)
	t.check(not (e.gov.to_dict() as Dictionary).has("keep_cash"), "no keep_cash field while it is 0")
	e.gov.borrow_cmd(12000 * DE.MILLS, DE.Cause.PLAYER)
	var d: Dictionary = e.gov.to_dict()
	t.check(int(d.get("keep_cash", -1)) == 12000 * DE.MILLS, "keep_cash saved when not 0")
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.gov.keep_cash == 12000 * DE.MILLS and e2.state_hash() == e.state_hash(), "keep_cash survives a JSON round trip")
	t.check(JSON.stringify(e2.gov.to_dict(), "", true) == JSON.stringify(e.gov.to_dict(), "", true), "load -> save identical")

## The budget's yearly rate: nothing before the first full day, closed days x 12 / days in the charter year, a trailing
## year after it; balance = revenue - spending - interest; the crew's public wage is in the spending.
func test_gov_budget_yearly_rate(t) -> void:
	var p := _new(3)
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	var b: Dictionary = e.gov.budget()
	t.check(int(b.rate_days) == 0 and int(b.bal_rate) == 0, "day 0: no rate yet (the UI waits)")
	_days(e, host, 3)
	b = e.gov.budget()
	var led = e.ledger
	t.check(int(b.rate_days) == 3, "after 3 days: 3 closed days (%d)" % int(b.rate_days))
	var net := 0
	var ok := true
	for tg in e.gov.REV_TAGS + e.gov.SPEND_TAGS:
		var id: String = DE.TAG_IDS[tg]
		var want: int = (led.flow(tg, DE.PER_YEAR) - led.flow(tg, DE.PER_DAY)) * DE.YEAR_DAYS / 3
		var got: int = int((b.rev_rate if e.gov.REV_TAGS.has(tg) else b.spend_rate)[id])
		ok = ok and got == want
		net += got if e.gov.REV_TAGS.has(tg) else -got
	t.check(ok, "every line = closed days x 12 / 3")
	t.check(int(b.bal_rate) == net - int(b.interest), "balance a year = revenue - spending - interest")
	var wp: String = DE.TAG_IDS[DE.Tag.WAGE_PUBLIC]
	var ytd: int = int(b.spend[wp])
	t.check(int(b.spend_rate[wp]) > ytd or ytd == 0, "the public wage a year is the rate, not the year so far (%d vs %d)" % [
		int(b.spend_rate[wp]), ytd])
	if e.gov.public_payroll_day() > 0:
		t.check(int(b.spend_rate[wp]) > 0, "the public wage (crew included) is in the yearly spending")
	_days(e, host, DE.YEAR_DAYS - 3 + 2)    # into the second year: day 2
	b = e.gov.budget()
	t.check(int(b.rate_days) == DE.YEAR_DAYS, "after the first year: a trailing year (%d)" % int(b.rate_days))
	var tg2: int = DE.Tag.WAGE_PUBLIC
	var want2: int = led.flow(tg2, DE.PER_YEAR) - led.flow(tg2, DE.PER_DAY) + led.flow(tg2, DE.PER_PREV_YEAR) * (DE.YEAR_DAYS - 2) / DE.YEAR_DAYS
	t.check(int(b.spend_rate[wp]) == want2, "year 2: closed days + last year's share of the rest (%d vs %d)" % [int(b.spend_rate[wp]), want2])

func test_gov_borrow_preview_matches_the_bank(t) -> void:
	var p := _new()
	var e = p[0]
	var host = p[1]
	if not _api(t, e):
		return
	_days(e, host, 4)
	var b: Dictionary = e.gov.budget()
	var i := 1
	var amt: int = int(CE.BORROW_STEPS[i]) * DE.MILLS
	var pre: Array = (b.borrow_at as Array)[i]
	t.check(int(pre[0]) == mini(amt, int(b.room)), "the preview lends min(amount, room)")
	e.gov.borrow_cmd(amt, DE.Cause.PLAYER)
	var b2: Dictionary = e.gov.budget()
	t.check(int(b2.interest) == int(pre[1]), "interest a year after Borrow = the preview (%d vs %d)" % [int(b2.interest), int(pre[1])])
	t.check(int(b2.keep) == int(pre[0]) and int(b2.rate_bp) == int(e.bank.loan_rate_bp(DE.ACC_GOV)), "the box's kept cash and rate are the sim's")
