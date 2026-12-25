extends RefCounted
## Lane site-finish: a site that has all its goods gets the money for its last hours, once, also when its company's own
## credit is used up. Before, the crew was gone two hours from the end and the site was given up eight days later.

const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const SC = preload("res://tests/test_site_crew.gd")      # a founding site with its own crew that walked off unpaid
const SQ = preload("res://tests/test_site_queue.gd")
const LEFT := 20                     # builder-hours the site still wants

var c := SC.new()

## The company's credit is used up and its cash gone; everything else about the bank is normal.
func _used_up(t, e, fid: int) -> void:
	var acct := DE.ACC_FIRM + fid
	e.bank.credit_cond = DE.BP
	for i in 2:
		e.ledger.transfer(acct, DE.ACC_GOV, int(e.ledger.bal(acct)), DE.Tag.EQUITY_IN, DE.Cause.POLICY)
		e.bank.lend_to(acct, 1 << 40, DE.Cause.POLICY)
	e.ledger.transfer(acct, DE.ACC_GOV, int(e.ledger.bal(acct)), DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	t.check(int(e.bank.credit_limit(acct)) == 0 and int(e.ledger.loan(acct)) > 0 and int(e.ledger.bal(acct)) == 0, "setup: no cash, no credit")

## A founding site with all its goods, LEFT hours from the end, its crew gone: [e, the host, company, site].
func _stuck(t) -> Array:
	var a := c._walked_off(t)
	var e = a[0]
	e.construction._set_done(a[3], (SC.WORK_H - LEFT) * 1000)
	e.firms.proj_val[a[2]] = e.construction.remaining_cost(int(a[3].pid)) * SC.WORK_H / LEFT
	_used_up(t, e, a[2])
	t.check(e.h - int(a[3].last_h) >= Con.CREW_WAIT_H, "setup: nobody has worked for a day")
	return a

## The company's daily hour now: what it borrowed beyond its interest.
func _day(a: Array) -> int:
	var lg = a[0].ledger
	var acct: int = DE.ACC_FIRM + a[2]
	var owed: int = lg.loan(acct)
	a[0].firms._crew_day(a[0], a[2])
	return int(lg.loan(acct)) - owed - int(a[0].firms.int_d[a[2]])

func _left(a: Array) -> int:
	return int(a[0].construction.remaining_cost(int(a[3].pid)))

func test_sitefin_own_crew(t) -> void:
	var a := _stuck(t)
	var e = a[0]
	var from: int = e.h
	while e.h < from + 15 * DE.HOURS_PER_DAY and e.construction._live(a[3]):
		c._hour(e, a[1])
	t.check(String(a[3].state) == "done", "%d hours from the end, all goods there, no credit: it is finished, not given up: %s" % [LEFT, a[3].state])
	t.check(int(e.firms.status_of(a[2])) == DE.FS_ACTIVE, "and its company opens")
	t.check(e.ledger.check().is_empty(), "the books balance")

func test_sitefin_goods_missing(t) -> void:
	var a := _stuck(t)
	a[3].mats.append([DE.good_of_res(SQ.R.PLANKS), 1000, 999, 0])
	a[3].materials_bp = a[0].construction._mat_calc(a[3])
	var got := _day(a)
	t.check(got == 0 and not a[3].has("fin"), "one plank missing: nothing extra: %d" % got)

func test_sitefin_not_while_working(t) -> void:
	var a := _stuck(t)
	a[3].last_h = a[0].h - Con.CREW_WAIT_H + 1
	t.check(_day(a) == 0, "worked on within the last day: nothing yet")
	a[3].last_h = a[0].h - Con.CREW_WAIT_H
	var left := _left(a)
	var got := _day(a)
	t.check(got == left, "a day without work: what the last hours cost, %d of %d" % [got, left])

func test_sitefin_once(t) -> void:
	var a := _stuck(t)
	var e = a[0]
	var left := _left(a)
	var got := _day(a)
	t.check(left > 0 and got == left and int(a[3].get("fin", 0)) == 1, "the bank lends what is left to pay: %d of %d" % [got, left])
	t.check(int(e.ledger.bal(DE.ACC_FIRM + a[2])) == left, "and the company has it")
	e.ledger.transfer(DE.ACC_FIRM + a[2], DE.ACC_GOV, left, DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	e.firms.crew_n[a[2]] = 0
	got = _day(a)
	t.check(got == 0, "the money is gone and the site still not done: no second time: %d" % got)
	t.check(e.ledger.check().is_empty(), "the books balance")

## Its own credit first: that does not use up the one time.
func test_sitefin_own_credit_first(t) -> void:
	var a := _stuck(t)
	a[0].firms.cap_book[a[2]] += _left(a) * 10
	var left := _left(a)
	var got := _day(a)
	t.check(got == left and not a[3].has("fin"), "with credit of its own it borrows as ever: %d of %d" % [got, left])

func test_sitefin_value(t) -> void:
	var a := _stuck(t)
	var left := _left(a)
	a[0].firms.proj_val[a[2]] = left
	t.check(int(a[0].bank.project_limit(left)) < left, "setup: the building is worth less to the bank than its last hours cost")
	var got := _day(a)
	t.check(got == 0 and not a[3].has("fin"), "then it lends nothing: %d" % got)
	a[0].firms.proj_val[a[2]] = left * 2
	got = _day(a)
	t.check(got == left, "and all of it for one worth enough: %d of %d" % [got, left])

func test_sitefin_save_load(t) -> void:
	var a := _stuck(t)
	var e = a[0]
	var pid := int(a[3].pid)
	var lent := _day(a)
	var joined = SQ.L3.new()._reload(e)
	var p: Dictionary = joined.construction._by_pid[pid]
	t.check(lent > 0 and joined.state_hash() == e.state_hash() and int(p.get("fin", 0)) == 1, "a friend who joins knows the bank has paid")
	p.erase("fin")
	t.check(joined.state_hash() != e.state_hash(), "and would be told apart if he did not")
	p["fin"] = 1
	var host = c._walked_off(t)[1]
	for i in 12 * DE.HOURS_PER_DAY:
		c._hour(e, a[1])
		c._hour(joined, host)
		if joined.state_hash() != e.state_hash():
			t.check(false, "%d hours after the load the two are not the same" % (i + 1))
			return
	t.check(String(a[3].state) == "done", "and it is built: %s" % a[3].state)

## A shop that is growing: open, all goods for the bigger building there, no cash, no credit.
func _growing(t) -> Array:
	var r := c.q._town()
	var e = r[0]
	var fid := c.q._firm(e, "shop", r[1], SQ.RICH)
	e.firms.activate(fid, 1)
	var pid: int = e.construction.post(DE.ACC_FIRM + fid, "shop", -1, SC.WORK_H, [], 2, true)
	e.construction.approve(pid, true)
	var p: Dictionary = e.construction._by_pid[pid]
	e.firms.start_project(fid, pid, 2, DE.Cause.POLICY, int(e.construction.remaining_cost(pid)))
	e.construction._set_done(p, (SC.WORK_H - LEFT) * 1000)
	_used_up(t, e, fid)
	return [e, c.q._host, fid, p]

## Hours pass, with builders for hire, until the site is done or gone.
func _build(a: Array, days: int) -> void:
	var e = a[0]
	var from: int = e.h
	while e.h < from + days * DE.HOURS_PER_DAY and e.construction._live(a[3]):
		c.q._offer(e, DE.good("constr"), 50, SQ.OWN)
		e.hour(a[1])

func test_sitefin_growing(t) -> void:
	var a := _growing(t)
	var e = a[0]
	_build(a, 12)
	t.check(String(a[3].state) == "done" and int(e.firms.level[a[2]]) == 2, "the bigger building is finished: %s, level %d" % [a[3].state, int(e.firms.level[a[2]])])
	t.check(int(a[3].get("fin", 0)) == 1, "with the bank's money")
	t.check(e.ledger.check().is_empty(), "the books balance")
	# paid back as every loan
	var acct: int = DE.ACC_FIRM + a[2]
	e.ledger.transfer(DE.ACC_GOV, acct, int(e.ledger.loan(acct)) * 3, DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	var owed: int = e.ledger.loan(acct)
	for i in 3 * DE.HOURS_PER_DAY:
		e.hour(a[1])
	t.check(int(e.ledger.loan(acct)) < owed, "and it pays back what it owes: %d of %d left" % [e.ledger.loan(acct), owed])
	t.check(e.ledger.check().is_empty(), "the books still balance")

## The daily repayment leaves what the last hours cost alone.
func test_sitefin_kept(t) -> void:
	var a := _growing(t)
	var e = a[0]
	var acct: int = DE.ACC_FIRM + a[2]
	a[3].last_h = e.h - Con.CREW_WAIT_H
	e.firms._firm_day(e, a[2], a[2] % DE.HOURS_PER_DAY, e.firms._ctx(e))
	t.check(int(a[3].get("fin", 0)) == 1, "setup: the bank has lent")
	t.check(int(e.ledger.bal(acct)) >= _left(a), "it is not paid back before it is used: %d of %d" % [e.ledger.bal(acct), _left(a)])

## A company in distress that is worth less than nothing gets nothing, as before; one that goes under loses the bank its loan.
func test_sitefin_shut_out(t) -> void:
	var a := _growing(t)
	var e = a[0]
	var fid: int = a[2]
	var acct: int = DE.ACC_FIRM + fid
	a[3].last_h = e.h - Con.CREW_WAIT_H
	e.firms.status[fid] = DE.FS_DISTRESS
	var worth: int = e.firms.cap_book[fid]
	e.firms.cap_book[fid] = 0
	var owed: int = e.ledger.loan(acct)
	e.firms._last_hours(e, fid)
	t.check(int(e.firms.equity(fid)) < 0 and int(e.ledger.loan(acct)) == owed, "worth less than nothing: no loan")
	e.firms.cap_book[fid] = worth
	e.firms._last_hours(e, fid)
	t.check(int(e.firms.equity(fid)) > 0 and int(e.ledger.loan(acct)) > owed, "in distress but sound: it gets it")
	var lost: int = e.ledger.written_off_total
	e.firms._bankrupt(e, fid, DE.Cause.CREDIT_TIGHT)
	for i in 3 * DE.HOURS_PER_DAY:
		e.hour(a[1])
	t.check(int(e.ledger.loan(acct)) == 0 and int(e.ledger.written_off_total) > lost, "it goes under: the bank loses the rest")
	t.check(String(a[3].state) == "cancelled" and e.ledger.check().is_empty(), "and the books balance")
