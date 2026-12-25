extends RefCounted
## Lane site-order: a founding site's own crew is not paid for standing about. When goods are missing and a day has gone
## by without work, it goes home; when goods are there it comes back and the site gets done.

const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const SQ = preload("res://tests/test_site_queue.gd")      # its town, companies and sites
const RICH := SQ.RICH
const FAR := 20000                   # planks: at A_FEW an hour a tenth of them is not reached in these tests
const A_FEW := 20                    # planks on offer every hour: with none at all the site makes do with builder-hours
const WORK_H := 600                  # its crew does this in about CREW_DAYS days

var q := SQ.new()

## A founding shop with its own crew that misses `miss` planks: [e, the host, company, site].
func _site(t, miss: int) -> Array:
	var r := q._town()
	var e = r[0]
	var fid := q._firm(e, "shop", r[1], RICH)
	var pid: int = e.construction.post(DE.ACC_FIRM + fid, "shop", -1, WORK_H, [[r[1], miss]] if miss > 0 else [])
	e.construction.approve(pid, true)
	e.firms.start_project(fid, pid, 1, DE.Cause.POLICY, 0)
	var p: Dictionary = e.construction._by_pid[pid]
	t.check(int(p.crew) > 0 and int(e.firms.crew_n[fid]) == int(p.crew), "setup: it has its own crew (%d)" % int(p.crew))
	return [e, q._host, fid, p]

## An hour of a town with planks for sale, but far too few.
func _hour(e, host) -> void:
	q._offer(e, DE.good_of_res(SQ.R.PLANKS), A_FEW, SQ.OWN)
	e.hour(host)

func _hands(e, fid: int) -> int:
	var n := 0
	for c in DE.WORK_CLS:
		n += int(e.labor.workers_at(DE.ACC_FIRM + fid, c))
	return n

## All the goods are on the site now.
func _deliver(e, p: Dictionary) -> void:
	for mt in p.mats:
		mt[2] = mt[1]
	p.materials_bp = e.construction._mat_calc(p)
	e.construction._touch[int(p.pid)] = p

## Up to `days` days until the crew has come and gone again: the hour it was gone, or -1.
func _until_home(a: Array, days: int) -> int:
	var came := false
	for i in days * DE.HOURS_PER_DAY:
		_hour(a[0], a[1])
		var n := _hands(a[0], a[2])
		came = came or n > 0
		if came and n == 0:
			return a[0].h - 1
	return -1

func test_sitecrew_goes_home(t) -> void:
	var a := _site(t, FAR)
	var e = a[0]
	var p: Dictionary = a[3]
	var gone := _until_home(a, 12)
	t.check(gone >= 0, "a crew with nothing to do for want of goods goes home (%d hands after 12 days)" % _hands(e, a[2]))
	if gone < 0:
		return
	var idle: int = gone - int(p.last_h)
	t.check(int(p.made) == 0 and int(p.work_h) == WORK_H, "setup: nothing was made do with builder-hours")
	t.check(int(p.done_mh) == WORK_H * 1000 * Con.MAT_HEADSTART_BP / DE.BP, "it did all it could first: %d" % int(p.done_mh))
	t.check(idle >= Con.CREW_WAIT_H and idle < Con.CREW_WAIT_H + DE.HOURS_PER_DAY, "after a day without work, at the company's next hour: %d hours" % idle)
	var said := 0
	for c in DE.WORK_CLS:
		said += int(e.labor.lay_d[c * DE.CAUSE_COUNT + DE.Cause.SHORTAGE])
	t.check(said > 0, "the layoffs are told as a shortage")
	var pay := 0
	for i in 3 * DE.HOURS_PER_DAY:
		_hour(e, a[1])
		if i >= DE.HOURS_PER_DAY:
			pay += int(e.firms.pay_d[a[2]]) + _hands(e, a[2])
	t.check(pay == 0, "nobody is hired or paid while it waits: %d" % pay)
	t.check(e.construction._live(p) and int(p.crew) > 0 and int(e.firms.crew_n[a[2]]) == int(p.crew), "the site waits on, its crew is still its crew")
	t.check(e.ledger.check().is_empty(), "the books balance")

## What company fid borrows in its daily hour with `cash` in hand: [borrowed, the most the bank would have lent].
func _borrows(e, fid: int, cash: int) -> Array:
	var acct := DE.ACC_FIRM + fid
	e.ledger.transfer(acct, DE.ACC_GOV, int(e.ledger.bal(acct)), DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	e.ledger.transfer(DE.ACC_GOV, acct, cash, DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	var most: int = e.bank.credit_limit(acct)
	var owed: int = e.ledger.loan(acct)
	e.firms._crew_day(e, fid)
	return [int(e.ledger.loan(acct)) - owed, most]

## While its crew is at home a company borrows for the goods its site misses, exactly as one without a crew.
func test_sitecrew_waiting_borrows(t) -> void:
	var a := _site(t, FAR)
	var a_host = q._host                  # (keeps the first town's host alive)
	var b := _site(t, FAR)
	t.check(_until_home(a, 12) >= 0 and _until_home(b, 12) >= 0 and a_host != null, "setup: both gone home")
	var e = a[0]
	var fid: int = a[2]
	t.check(int(e.firms.crew_n[fid]) > 0, "setup: the crew at home is still its crew")
	b[0].firms.crew_n[fid] = 0
	var left: int = e.construction.remaining_cost(int(a[3].pid))
	var got := _borrows(e, fid, 0)
	var twin := _borrows(b[0], fid, 0)
	t.check(int(got[1]) > 0 and left > 0, "setup: it has credit (%d) and misses goods for %d" % [got[1], left])
	t.check(int(got[0]) == mini(left, int(got[1])), "no cash: it borrows what is missing, within its limit: %d of %d, limit %d" % [got[0], left, got[1]])
	t.check(got == twin, "as a site without a crew does: %s, %s" % [got, twin])
	t.check(_hands(e, fid) == 0, "and nobody is called back for it")
	got = _borrows(e, fid, left)
	t.check(int(got[0]) == 0, "with the cash for all of it, it borrows nothing: %d" % got[0])
	t.check(e.ledger.check().is_empty(), "the books balance")

func test_sitecrew_comes_back(t) -> void:
	var a := _site(t, FAR)
	var e = a[0]
	var p: Dictionary = a[3]
	t.check(_until_home(a, 12) >= 0, "setup: gone home")
	_deliver(e, p)
	var from: int = e.h
	var back := -1
	while e.h < from + 20 * DE.HOURS_PER_DAY and String(p.state) != "done":
		_hour(e, a[1])
		if back < 0 and _hands(e, a[2]) > 0:
			back = e.h - from
	t.check(back > 0 and back <= 2 * DE.HOURS_PER_DAY, "the goods are there: the crew is back within two days (%d hours)" % back)
	t.check(String(p.state) == "done", "and the site gets done: %s, %d of %d" % [p.state, int(p.done_mh) / 1000, int(p.work_h)])

## Who is not waiting for goods keeps his crew: a site with all its goods, one that still has work, one idle for less
## than a day, one without a hand.
func test_sitecrew_who_waits(t) -> void:
	var a := _site(t, FAR)
	var e = a[0]
	var c = e.construction
	var p: Dictionary = a[3]
	var pid := int(p.pid)
	var cap: int = WORK_H * 1000 * Con.MAT_HEADSTART_BP / DE.BP
	e.h = 100
	c._set_done(p, cap)
	p.last_h = 100 - Con.CREW_WAIT_H
	t.check(c.waits_for_goods(pid), "a day without work, goods missing: it waits")
	p.last_h = 101 - Con.CREW_WAIT_H
	t.check(not c.waits_for_goods(pid), "an hour less: not yet")
	p.last_h = 0
	c._set_done(p, cap - 1)
	t.check(not c.waits_for_goods(pid), "work left, but no hands: that is no want of goods")
	c._set_done(p, cap)
	p.approved = false
	t.check(not c.waits_for_goods(pid), "no permit yet")
	p.approved = true
	_deliver(e, p)
	t.check(not c.waits_for_goods(pid), "all its goods there")
	c._set_done(p, WORK_H * 1000)
	t.check(not c.waits_for_goods(pid), "all done, only the lot is not free")
	t.check(not c.waits_for_goods(-1) and not c.waits_for_goods(999999), "no such site")

func test_sitecrew_nothing_short(t) -> void:
	var a := _site(t, 0)
	var e = a[0]
	var p: Dictionary = a[3]
	var came := false
	while e.h < 20 * DE.HOURS_PER_DAY and String(p.state) != "done":
		e.hour(a[1])
		if String(p.state) != "done":
			var n := _hands(e, a[2])
			if came and n == 0:
				t.check(false, "its crew left in hour %d" % e.h)
				return
			came = came or n > 0
	t.check(came and String(p.state) == "done", "with its goods there the crew stays until it is done: %s" % p.state)

## Takes all the cash of company fid away, and lets the bank lend nobody anything until `credit_cond` is back.
func _broke(e, fid: int) -> void:
	var acct := DE.ACC_FIRM + fid
	e.ledger.transfer(acct, DE.ACC_GOV, int(e.ledger.bal(acct)), DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	e.bank.credit_cond = 0

## A site with all its goods whose company has just lost its crew for want of money: [e, the host, company, site].
func _walked_off(t) -> Array:
	var a := _site(t, 0)
	var e = a[0]
	for i in 10 * DE.HOURS_PER_DAY:
		if _hands(e, a[2]) > 0:
			break
		_hour(e, a[1])
	t.check(_hands(e, a[2]) > 0, "setup: the crew came")
	for i in 5 * DE.HOURS_PER_DAY:
		_broke(e, a[2])
		_hour(e, a[1])
	_broke(e, a[2])
	t.check(int(e.firms.crew_n[a[2]]) == 0 and _hands(e, a[2]) == 0, "setup: unpaid, it walked off")
	t.check(e.construction._live(a[3]) and int(a[3].done_mh) < WORK_H * 1000, "setup: the site is not done")
	return a

## Cash for `bp` ten-thousandths of a day of the whole crew's wages.
func _give(e, a: Array, bp: int) -> void:
	var day: int = e.firms._crew_wages(e, int(a[3].crew))
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_FIRM + a[2], (day * bp + DE.BP - 1) / DE.BP, DE.Tag.EQUITY_IN, DE.Cause.POLICY)

## A crew that walked off unpaid comes back when the money is there, and the site gets done.
func test_sitecrew_paid_again(t) -> void:
	var a := _walked_off(t)
	var e = a[0]
	_give(e, a, 100 * DE.BP)
	var from: int = e.h
	var back := -1
	while e.h < from + 7 * DE.HOURS_PER_DAY and e.construction._live(a[3]):
		_hour(e, a[1])
		if back < 0 and _hands(e, a[2]) > 0:
			back = e.h - from
	t.check(back > 0 and back <= 2 * DE.HOURS_PER_DAY, "the money is there: the crew is back within two days (%d hours)" % back)
	t.check(String(a[3].state) == "done", "and the site gets done: %s, %d of %d" % [a[3].state, int(a[3].done_mh) / 1000, int(a[3].work_h)])
	t.check(e.ledger.check().is_empty(), "the books balance")

## The company has its daily hour with `bp` of a day's wages in cash: the crew it asks for then.
func _asked(a: Array, bp: int) -> int:
	var e = a[0]
	_broke(e, a[2])
	_give(e, a, bp)
	e.firms._crew_day(e, a[2])
	return int(e.firms.crew_n[a[2]])

## Not for less than two days of wages, and not when it would have nothing to do.
func test_sitecrew_not_before(t) -> void:
	var a := _walked_off(t)
	var p: Dictionary = a[3]
	t.check(_asked(a, 19000) == 0, "money for less than two days: nobody is asked back")
	var done := int(p.done_mh)
	a[0].construction._set_done(p, WORK_H * 1000)
	t.check(_asked(a, 100 * DE.BP) == 0, "nothing left to build: nobody is asked back")
	a[0].construction._set_done(p, done)
	p.approved = false
	t.check(_asked(a, 100 * DE.BP) == 0, "no permit: nobody is asked back")
	p.approved = true
	t.check(_asked(a, 21000) == int(p.crew), "money for two days and work to do: the whole crew is asked back")

## A friend who joins after the crew walked off sees the same when the money comes.
func test_sitecrew_paid_again_save_load(t) -> void:
	var a := _walked_off(t)
	var e = a[0]
	var joined = SQ.L3.new()._reload(e)
	t.check(joined.state_hash() == e.state_hash(), "setup: the same after the load")
	var b := [joined, _walked_off(t)[1], a[2], joined.construction._by_pid[int(a[3].pid)]]
	for i in 10 * DE.HOURS_PER_DAY:                          # money after 20 hours, the crew back within two days, then the work
		if i == 20:
			_give(e, a, 100 * DE.BP)
			_give(joined, b, 100 * DE.BP)
		_hour(e, a[1])
		_hour(joined, b[1])
		if joined.state_hash() != e.state_hash():
			t.check(false, "%d hours after the load the two are not the same" % (i + 1))
			return
	t.check(String(a[3].state) == "done", "and it is built: %s" % a[3].state)

## A friend who joins while the crew is at home sees the same: until the goods come, and until it is built.
func test_sitecrew_save_load(t) -> void:
	var a := _site(t, FAR)
	var b := _site(t, FAR)
	t.check(_until_home(a, 12) >= 0 and _until_home(b, 12) >= 0, "setup: both gone home")
	var e = a[0]
	var joined = SQ.L3.new()._reload(b[0])
	t.check(joined.state_hash() == e.state_hash(), "setup: the same after the load")
	var pid := int(a[3].pid)
	for i in 12 * DE.HOURS_PER_DAY:
		if i == 30:
			_deliver(e, a[3])
			_deliver(joined, joined.construction._by_pid[pid])
		_hour(e, a[1])
		_hour(joined, b[1])
		if joined.state_hash() != e.state_hash():
			t.check(false, "%d hours after the load the two are not the same" % (i + 1))
			return
	t.check(String(a[3].state) == "done", "and it is built: %s" % a[3].state)
