extends RefCounted
## Lane firm-goods: what a company leaves behind when it closes. Its number goes to the next company within a day, so
## nothing of the old one may still hang on it: not a signed contract, not a bid, not goods it had paid for.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const SQ = preload("res://tests/test_site_queue.gd")      # its town, companies, sites and offers
const RICH := SQ.RICH
const OWNERS := DE.ACC_HH + DE.Cls.OWN
const LOT := 7777

var q := SQ.new()

func _bids_of(e, acct: int) -> int:
	var n := 0
	for i in range(0, e.market.bq.size(), 4):
		n += int(int(e.market.bq[i + 1]) == acct)
	return n

## A town where builder fid offers to build a public sawmill: [e, planks, fid, the tender's number].
func _tender(t) -> Array:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, "builder", g, RICH)
	while fid % DE.HOURS_PER_DAY < 4 or fid % DE.HOURS_PER_DAY > 20:      # its own hour comes after hour 0 (contract 0's)
		fid = q._firm(e, "builder", g, RICH)
	e.firms.activate(fid, 1)
	e.firms.cell[fid] = LOT
	var ct = e.contracts
	var cid: int = ct.post({"kind": "build", "budget": int(e.ledger.bal(DE.ACC_GOV)) / 2, "bkind": "sawmill", "cell": -1, "days": 30})
	t.check(cid >= 0, "setup: posted (%s)" % ct.last_error())
	return [e, g, fid, cid]

## The same, and it has signed: [e, planks, fid, contract, its project].
func _signed(t) -> Array:
	var a := _tender(t)
	var ct = a[0].contracts
	var why: String = ct.award(a[3], a[2])
	t.check(why == "", "setup: signed (%s)" % why)
	var it: Dictionary = ct._find(a[3])
	return [a[0], a[1], a[2], it, int(it.pid)]

## The hour of the bankruptcy itself: the contract fails, its site ends, its bids go, the rest is tendered without it.
func test_firmgone_contract_fails_at_once(t) -> void:
	var a := _signed(t)
	var e = a[0]
	var fid: int = a[2]
	var it: Dictionary = a[3]
	var py := DE.ACC_FIRM + fid
	var p: Dictionary = e.construction._by_pid[a[4]]
	t.check(e.construction._payer(p) == py, "setup: the builder pays for the town's site")
	var other := q._firm(e, "shop", a[1], RICH)
	e.market.bq = PackedInt64Array()
	e.market.bid(DE.ACC_FIRM + other, a[1], 3, DE.CAT_INPUT)
	e.market.bid(py, a[1], 5, DE.CAT_CONSTRUCTION)
	e.market.bid(DE.ACC_FIRM + other, a[1], 4, DE.CAT_INPUT)
	var n: int = e.contracts.items.size()
	var owed: int = e.contracts._earned(it) - int(it.paid)
	var own: int = e.ledger.bal(OWNERS)
	var cash: int = e.ledger.bal(py)
	t.check(owed > 0, "setup: the state owes it the advance (%d)" % owed)
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	t.check(e.firms.status_of(fid) == DE.FS_LIQUIDATING, "setup: it closes")
	t.check(String(it.state) == "failed", "the contract fails at the bankruptcy: %s" % it.state)
	t.check(String(p.state) == "cancelled", "its site ends with it: %s" % p.state)
	t.check(_bids_of(e, py) == 0 and e.market.bq == PackedInt64Array([a[1], DE.ACC_FIRM + other, 3, DE.CAT_INPUT, a[1], DE.ACC_FIRM + other, 4, DE.CAT_INPUT]),
		"its bids are gone, the others' stand: %s" % str(e.market.bq))
	t.check(e.contracts.items.size() == n + 1 and int(e.contracts.items[n].excl) == fid, "the rest is tendered again without it")
	t.check(int(it.paid) == e.contracts._earned(it) and int(e.ledger.bal(OWNERS)) - own == cash + owed, "what was earned is paid to it, so to its owners: %d of %d" % [int(e.ledger.bal(OWNERS)) - own - cash, owed])
	t.check(int(e.ledger.bal(py)) == 0 and e.ledger.check().is_empty(), "its account is empty, the books balance")

## The real hours: burned down after the contract's own hour, the number is given to a new company before the next one.
func test_firmgone_replacement_pays_nothing(t) -> void:
	var a := _signed(t)
	var e = a[0]
	var g: int = a[1]
	var fid: int = a[2]
	var it: Dictionary = a[3]
	var host = q._host
	var n := 0
	while n < 48 and int(e.h) % DE.HOURS_PER_DAY != 2:
		e.hour(host)
		n += 1
	t.check(e.firms.status_of(fid) == DE.FS_ACTIVE and String(it.state) == "awarded", "setup: at work")
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	n = 0
	while n < 24 and e.firms.status_of(fid) != DE.FS_FREE:
		e.hour(host)
		n += 1
	t.check(e.firms.status_of(fid) == DE.FS_FREE and int(e.h) % DE.HOURS_PER_DAY != 0 and n < 22, "setup: its number is free after %d hours, before the contract's hour" % n)
	var sel := DE.ACC_FIRM + fid
	var now := q._firm(e, "tavern", g, RICH)
	t.check(now == fid, "setup: the next company has its number (%d, %d)" % [now, fid])
	e.firms.inv_out[now] = 500
	var cash: int = e.ledger.bal(sel)
	var other := q._firm(e, "tavern", g, 1)
	for mt in e.construction._by_pid[a[4]].mats:
		e.market.supply_add(DE.ACC_FIRM + other, int(mt[0]), 5000)
	n = 0
	while n < 30 and int(e.h) % DE.HOURS_PER_DAY != 1:
		e.hour(host)
		n += 1
	t.check(int(e.ledger.bal(sel)) == cash, "the new company paid nothing for a site it never signed: %d of %d left" % [int(e.ledger.bal(sel)), cash])
	t.check(int(e.firms.inv_out[now]) == 500, "and gave nothing: %d of 500 left" % int(e.firms.inv_out[now]))
	var bought := 0
	for i in DE.G:
		bought += e.market.take_filled(sel, i)
	t.check(bought == 0, "nothing was bought in its name: %d" % bought)

## What the state could not pay at the bankruptcy goes to the owners later, not to the company that has the number now.
func test_firmgone_late_pay(t) -> void:
	var a := _signed(t)
	var e = a[0]
	var fid: int = a[2]
	var it: Dictionary = a[3]
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	e.firms._finish_liq(e, fid)
	var now := q._firm(e, "tavern", a[1], 10)
	t.check(now == fid, "setup: the next company has its number")
	it.paid = e.contracts._earned(it) - 1000                    # (as if the treasury had been 1000 short)
	var cash: int = e.ledger.bal(DE.ACC_FIRM + now)
	var own: int = e.ledger.bal(OWNERS)
	e.contracts.day(0)
	t.check(int(e.ledger.bal(DE.ACC_FIRM + now)) == cash and int(e.ledger.bal(OWNERS)) - own == 1000, "the 1000 go to the old one's owners: %+d for them, %+d for the new company" % [
		int(e.ledger.bal(OWNERS)) - own, int(e.ledger.bal(DE.ACC_FIRM + now)) - cash])

## Its offer for a tender that is still open ends with it: the next company with its number did not make it.
func test_firmgone_offer_ends(t) -> void:
	for auto in [false, true]:
		var a := _tender(t)
		var e = a[0]
		var fid: int = a[2]
		var ct = e.contracts
		var it: Dictionary = ct._find(a[3])
		var rows: int = it.bids.size()
		t.check(it.bids.any(func(b): return int(b.fid) == fid), "setup: it made an offer")
		e.firms.building_gone(e, LOT, DE.Cause.FIRE)
		e.firms._finish_liq(e, fid)
		t.check(q._firm(e, "tavern", a[1], RICH) == fid, "setup: a tavern has its number")
		e.firms.activate(fid, 1)
		t.check(it.bids.size() == rows - 1, "only its own offer is gone: %d of %d left" % [it.bids.size(), rows])
		if auto:
			ct.auto_on = true
			it["bd"] = ct._today()                             # (the tender had its hour today)
			ct.day(0)
		else:
			t.check(ct.award(a[3], fid) != "", "the tavern cannot be given the job")
		t.check(int(it.fid) != fid, "auto %s: the tavern does not build a sawmill (%s)" % [auto, it.state])

## The public building was finished (slot 4) and its builder closes (slot 5) before the contract looked: fulfilled, paid.
func test_firmgone_finished_job_is_paid(t) -> void:
	var a := _signed(t)
	var e = a[0]
	var it: Dictionary = a[3]
	var p: Dictionary = e.construction._by_pid[a[4]]
	var n: int = e.contracts.items.size()
	var rep: int = e.contracts.rep_of(a[2])
	var key: String = e.contracts._rep_key(a[2], int(it.serial))
	for mt in p.mats:
		mt[2] = mt[1]
	p.materials_bp = e.construction._mat_calc(p)
	e.construction._set_done(p, int(p.work_h) * 1000)
	e.construction._finish(e, p, e.h)
	var own: int = e.ledger.bal(OWNERS)
	var cash: int = e.ledger.bal(DE.ACC_FIRM + int(a[2]))
	t.check(String(p.state) == "done" and int(it.delivered) == 0, "setup: built, and the contract has not looked yet")
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	t.check(String(it.state) == "done" and e.contracts.items.size() == n, "the contract is fulfilled (%s), nothing is tendered again (%d of %d)" % [it.state, e.contracts.items.size(), n])
	t.check(int(it.paid) == int(it.price) and int(e.ledger.bal(OWNERS)) - own == cash + int(it.price), "paid in full: %d of %d" % [it.paid, it.price])
	t.check(int(e.contracts.rep.get(key, 0)) > rep, "a job done in time counts for it: %d after %d" % [e.contracts.rep.get(key, 0), rep])
	e.contracts.day(0)
	t.check(int(it.paid) == int(it.price) and e.ledger.check().is_empty(), "and only once; the books balance")

## Not finished, but further than the contract last saw: that work is paid too.
func test_firmgone_work_since_the_last_look(t) -> void:
	var a := _signed(t)
	var e = a[0]
	var it: Dictionary = a[3]
	var p: Dictionary = e.construction._by_pid[a[4]]
	var half: int = int(p.work_h) / 2
	e.construction._set_done(p, half * 1000)
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	var ct = e.contracts
	var adv: int = ct._bp(int(it.price), ct.ADVANCE_BP)
	t.check(String(it.state) == "failed" and int(it.delivered) == half and half > 0, "half built, then it failed: %s, %d of %d hours" % [it.state, it.delivered, p.work_h])
	t.check(int(it.paid) == ct._earned(it) and int(it.paid) > adv, "the advance and the half are paid: %d, advance %d" % [it.paid, adv])

# --- Goods it had paid for (B) -------------------------------------------------------------------------------------

## A founding site whose 30 planks are bought (slot 2) and which is called off before they are delivered (slot 4):
## [e, planks, the company, its account, the seller's].
func _called_off(t, kind: String) -> Array:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, kind, g, RICH)
	var acct := DE.ACC_FIRM + fid
	var pid := q._more(e, fid, kind, g, 30)
	e.firms.start_project(fid, pid, 1, DE.Cause.POLICY, 0)
	var sel := q._offer(e, g, 200)
	var got: int = e.ledger.bal(sel)
	var c = e.construction
	e.market.bq = PackedInt64Array()
	if c._materials(e, c._by_pid[pid], acct, e.h):
		c._bidders.append(pid * Con.PY_SPAN + acct)
	e.market.clear_b2b_hour(e.h)
	t.check(int(e.market.supply(g)) == 170 and int(e.ledger.bal(sel)) > got, "setup: 30 bought and paid for, %d left" % e.market.supply(g))
	c.cancel(pid, DE.Cause.PLAYER)
	c._take_fills(e, e.h)
	t.check(e.firms.status_of(fid) == DE.FS_LIQUIDATING, "setup: %s is called off, its company closes" % kind)
	t.check(int(e.market.supply(g)) == 200 and int(e.market.offered(acct, g)) == 30, "%s: what it paid for is on sale again, for it: %d of 30, %d of 200 in all" % [
		kind, e.market.offered(acct, g), e.market.supply(g)])
	return [e, g, fid, acct, sel]

## Somebody buys everything there is.
func _buy_all(e, g: int) -> void:
	var by := DE.ACC_FIRM + q._firm(e, "tavern", g, RICH)
	e.market.bq = PackedInt64Array()
	e.market.bid(by, g, int(e.market.supply(g)), DE.CAT_INPUT)
	e.market.clear_b2b_hour(e.h)

func test_firmgone_goods_sold_before_it_closes(t) -> void:
	for kind in ["shop", "sawmill"]:             # (planks are the sawmill's own product too)
		var a := _called_off(t, kind)
		var e = a[0]
		_buy_all(e, a[1])
		var due: int = e.ledger.bal(a[3])
		var own: int = e.ledger.bal(OWNERS)
		t.check(due > 0 and int(e.market.supply(a[1])) == 0, "%s: sold, %d for it" % [kind, due])
		e.firms._finish_liq(e, a[2])
		t.check(e.firms.status_of(a[2]) == DE.FS_FREE and int(e.ledger.bal(OWNERS)) - own == due, "%s: its owners get it: %d of %d" % [kind, int(e.ledger.bal(OWNERS)) - own, due])
		t.check(e.ledger.check().is_empty(), "the books balance")

func test_firmgone_goods_sold_after_it_closed(t) -> void:
	for kind in ["shop", "sawmill"]:
		var a := _called_off(t, kind)
		var e = a[0]
		var g: int = a[1]
		var added: int = e.market.added_d[g]
		e.firms._finish_liq(e, a[2])
		t.check(e.firms.status_of(a[2]) == DE.FS_FREE, "setup: closed")
		t.check(int(e.market.offered(a[3], g)) == 0 and int(e.market.offered(OWNERS, g)) == 30 and int(e.market.supply(g)) == 200,
			"%s: its owners sell them on: %d of 30, %d of 200 in all" % [kind, e.market.offered(OWNERS, g), e.market.supply(g)])
		t.check(int(e.market.added_d[g]) == added, "handed over, not made: %d of %d" % [e.market.added_d[g], added])
		var now := q._firm(e, "tavern", g, 10)
		t.check(now == int(a[2]), "setup: the next company has its number")
		var cash: int = e.ledger.bal(a[3])
		var own: int = e.ledger.bal(OWNERS)
		_buy_all(e, g)
		t.check(int(e.ledger.bal(OWNERS)) > own and int(e.ledger.bal(a[3])) == cash, "%s: sold, %+d for the owners, %+d for the new company" % [
			kind, int(e.ledger.bal(OWNERS)) - own, int(e.ledger.bal(a[3])) - cash])
		t.check(e.ledger.check().is_empty(), "the books balance")

## A working company burns down with its inputs bought and not yet fetched; what it had only asked for is not bought.
func test_firmgone_inputs_and_open_bids(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, "shop", g, RICH)
	e.firms.activate(fid, 1)
	e.firms.cell[fid] = LOT
	var acct := DE.ACC_FIRM + fid
	q._offer(e, g, 200)
	e.market.bq = PackedInt64Array()
	e.market.bid(acct, g, 12, DE.CAT_INPUT)
	e.market.clear_b2b_hour(e.h)
	e.market.bid(acct, g, 50, DE.CAT_INPUT)
	t.check(int(e.market.supply(g)) == 188, "setup: 12 bought, 50 more asked for")
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	t.check(int(e.market.offered(acct, g)) == 12 and int(e.market.supply(g)) == 200, "the 12 are on sale again: %d, %d in all" % [e.market.offered(acct, g), e.market.supply(g)])
	e.market.clear_b2b_hour(e.h)
	t.check(int(e.market.supply(g)) == 200 and int(e.market.take_filled(acct, g)) == 0, "the 50 are not bought any more: %d on sale" % e.market.supply(g))

## The same, and a part of its goods is sold before the hour's bids are cleared: it has money again, and buys nothing.
func test_firmgone_open_bids_with_money(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, "shop", g, RICH)
	e.firms.activate(fid, 1)
	e.firms.cell[fid] = LOT
	var acct := DE.ACC_FIRM + fid
	var by := DE.ACC_FIRM + q._firm(e, "tavern", g, RICH)
	q._offer(e, g, 200)
	e.market.bq = PackedInt64Array()
	e.market.bid(acct, g, 100, DE.CAT_INPUT)
	e.market.clear_b2b_hour(e.h)
	e.market.bid(acct, g, 50, DE.CAT_INPUT)
	e.firms.building_gone(e, LOT, DE.Cause.FIRE)
	t.check(e.market.order(by, g, 100, DE.CAT_INPUT) == 100 and int(e.market.supply(g)) == 100, "setup: half of all planks sold, %d left" % e.market.supply(g))
	t.check(int(e.ledger.bal(acct)) >= 10 * int(e.market.price(g)), "setup: the closing company was paid for its part: %d" % e.ledger.bal(acct))
	var due: int = e.ledger.bal(acct)
	e.market.clear_b2b_hour(e.h)
	t.check(int(e.market.supply(g)) == 100 and int(e.market.take_filled(acct, g)) == 0 and int(e.ledger.bal(acct)) == due, "and it buys none of the 50: %d on sale, %d of %d coins left" % [
		e.market.supply(g), e.ledger.bal(acct), due])

# --- A site that stands still (E) ----------------------------------------------------------------------------------

## A founding site that has stood still for just STALL_D days, its company still with money: [e, its host, the site].
func _idle_site(t) -> Array:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, "shop", g, RICH)
	var pid := q._more(e, fid, "shop", g, 1000000000)          # (never enough planks to go on)
	e.firms.start_project(fid, pid, 1, DE.Cause.POLICY, 0)
	var c = e.construction
	var p: Dictionary = c._by_pid[pid]
	c._set_done(p, int(p.work_h) * 1000 * Con.MAT_HEADSTART_BP / DE.BP)   # all the work it can do without them
	p.last_h = int(e.h) - Con.STALL_D * DE.HOURS_PER_DAY
	c._dirty = true
	return [e, q._host, p]

func _broke(e, p: Dictionary) -> void:
	e.ledger.transfer(int(p.owner), DE.ACC_GOV, int(e.ledger.bal(int(p.owner))), DE.Tag.LIQUIDATION, DE.Cause.POLICY)

## Looked at and put off, then its company is out of money: it has until its next turn, whatever is rebuilt meanwhile.
func test_firmgone_stall_turn(t) -> void:
	var a := _idle_site(t)
	var e = a[0]
	var p: Dictionary = a[2]
	var c = e.construction
	var h0: int = e.h
	c.work_hour(h0)
	t.check(c._live(p), "setup: it can pay, so it waits")
	_broke(e, p)
	for i in range(1, DE.HOURS_PER_DAY):
		c._dirty = true
		c.work_hour(h0 + i)
		if not c._live(p):
			t.check(false, "given up %d hours after the look, not 24" % i)
			return
	c.work_hour(h0 + DE.HOURS_PER_DAY)
	t.check(not c._live(p), "given up at its next turn, a day later: %s" % p.state)

## The same in the real hours, on a host and on a friend who joins (a save that is loaded) right after the look.
func test_firmgone_stall_same_after_load(t) -> void:
	var a := _idle_site(t)
	var b := _idle_site(t)
	for x in [a, b]:
		x[0].hour(x[1])
		t.check(x[0].construction._live(x[2]) and int(x[0].ledger.bal(int(x[2].owner))) > 0, "setup: looked at, it waits")
		_broke(x[0], x[2])
	var e = a[0]
	var joined = SQ.L3.new()._reload(b[0])
	t.check(joined.state_hash() == e.state_hash(), "setup: the same after the load")
	for i in 30:
		e.hour(a[1])
		joined.hour(b[1])
		if joined.state_hash() != e.state_hash():
			t.check(false, "%d hours after the load the two are not the same: %s here, %s there" % [i + 1, a[2].state, joined.construction.status(int(a[2].pid)).get("state", "")])
			return
	t.check(String(a[2].state) == "cancelled" and int(a[2].end_h) - int(a[2].last_h) == (Con.STALL_D + 1) * DE.HOURS_PER_DAY,
		"given up a day after the look: %s, %d hours idle" % [a[2].state, int(a[2].end_h) - int(a[2].last_h)])

## The state's part of a company is the state's to the end: its goods are shared as its money is.
## A quarter of 30 is 7.5: halves go up (F.mulbp), for the goods as for the cash in _pay_out.
func test_firmgone_state_goods(t) -> void:
	for x in [[DE.BP, 30], [2500, 8], [0, 0]]:
		var a := _called_off(t, "shop")
		var e = a[0]
		var g: int = a[1]
		e.firms.set_gov_stake(a[2], x[0], DE.Cause.POLICY)
		var gov: int = e.market.offered(DE.ACC_GOV, g)
		var own: int = e.market.offered(OWNERS, g)
		e.firms._finish_liq(e, a[2])
		t.check(int(e.market.offered(DE.ACC_GOV, g)) - gov == x[1] and int(e.market.offered(OWNERS, g)) - own == 30 - x[1], "stake %d: %d of the 30 are the treasury's, %d the owners'" % [
			x[0], int(e.market.offered(DE.ACC_GOV, g)) - gov, int(e.market.offered(OWNERS, g)) - own])
		t.check(int(e.market.supply(g)) == 200 and int(e.market.offered(a[3], g)) == 0, "all 200 are still on sale: %d" % e.market.supply(g))

# --- One look at the producers per good and pass (D) -----------------------------------------------------------------

func test_firmgone_made_rate_once(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var c = e.construction
	for a in (e.market.sel[g] as PackedInt64Array).duplicate():
		e.market.withdraw(a, g, 1 << 40)
	var made := {}
	var rate: int = c._made_rate_h(e, g, {})
	for i in 3:
		var pid := q._site(e, "shop", g, 30)
		var p: Dictionary = c._by_pid[pid]
		c._materials(e, p, c._payer(p), int(p.h0) + Con.MAKE_DO_H, made)
		t.check((int(p.made) > 0) == (rate == 0), "site %d makes do only if nobody makes it (%d per hour)" % [i, rate])
	t.check(made == {g: rate}, "one answer for all three: %s" % str(made))
