extends RefCounted
## Lane site-queue: when a building good is short, what the company sites win together goes to them in a line, not evenly:
## the site that will make the good first, then the one that misses the least of it, the older, the lower number. Demand,
## price and every other bidder's share stay as they were; everybody pays for exactly what he gets.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Con = preload("res://sim/econ/construction.gd")
const L3 = preload("res://tests/test_econ_l3.gd")
const R = Defs.Res
const OWN := DE.ACC_HH + DE.Cls.OWN
const RICH := 100000                 # units a site can pay for unless a test says otherwise

var _host = null                     # (keeps the town's host alive)

func _town() -> Array:
	var r: Array = L3.new()._new_econ(7, 2000)
	_host = r[1]
	return [r[0], DE.good_of_res(R.PLANKS)]

## A company with cash for `units` of g; nothing else on its account.
func _firm(e, kind: String, g: int, units: int) -> int:
	var fid: int = e.firms.create(kind, -1, OWN)
	e.ledger.transfer(DE.ACC_GOV, DE.ACC_FIRM + fid, units * int(e.market.prices[g]), DE.Tag.EQUITY_IN, DE.Cause.POLICY)
	return fid

## A site of company fid that misses `miss` of g.
func _more(e, fid: int, kind: String, g: int, miss: int) -> int:
	var pid: int = e.construction.post(DE.ACC_FIRM + fid, kind, -1, 5000, [[g, miss]])
	e.construction.approve(pid, true)
	return pid

func _site(e, kind: String, g: int, miss: int, units: int = RICH) -> int:
	return _more(e, _firm(e, kind, g, units), kind, g, miss)

func _row(e, pid: int) -> Array:
	return e.construction._by_pid[pid].mats[0]

func _has(e, pids: Array) -> Array:
	return pids.map(func(p): return int(_row(e, p)[2]))

func _cash(e, pid: int) -> int:
	return int(e.ledger.bal(e.construction._by_pid[pid].owner))

## Only `units` of g on the market, all from one seller; returns its account.
func _offer(e, g: int, units: int, seller: int = -1) -> int:
	var m = e.market
	for a in (m.sel[g] as PackedInt64Array).duplicate():
		m.withdraw(a, g, 1 << 40)
	if seller < 0:
		seller = DE.ACC_FIRM + int(e.firms.create("tavern", -1, OWN))
	m.supply_add(seller, g, units)
	return seller

## One round as the hours do it: `asks` bid (slot 4), the market clears (slot 2), the sites take their goods in (slot 4).
func _round(e, asks: Array, more_bids: Array = []) -> void:
	var c = e.construction
	e.market.bq = PackedInt64Array()
	for pid in asks:
		var p: Dictionary = c._by_pid[pid]
		var py: int = c._payer(p)
		if c._materials(e, p, py, e.h):
			c._bidders.append(int(pid) * Con.PY_SPAN + py)
	for b in more_bids:
		e.market.bid(b[0], b[1], b[2], b[3])
	e.market.clear_b2b_hour(e.h)
	c._take_fills(e, e.h)

func test_sitequeue_sawmill_first(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var m = e.market
	var shop := _site(e, "shop", g, 10)
	var mill := _site(e, "sawmill", g, 100)
	var sel := _offer(e, g, 6)
	var k: int = g * DE.CAT_COUNT + DE.CAT_CONSTRUCTION
	var was := [int(m.ordered_d[g]), int(m.sold_d[g]), int(m.dcat_d[k]), _cash(e, mill), _cash(e, shop), int(e.ledger.bal(sel))]
	_round(e, [shop])
	t.check(_has(e, [mill, shop]) == [6, 0], "a sawmill is the first in the line for planks, also when it is not its hour to ask: %s" % str(_has(e, [mill, shop])))
	t.check([int(m.ordered_d[g]) - was[0], int(m.sold_d[g]) - was[1], int(m.dcat_d[k]) - was[2]] == [10, 6, 10], "the market sees the demand it saw: 10 wanted, 6 sold")
	var cost: int = 6 * int(m.prices[g])
	t.check(cost > 0 and was[3] - _cash(e, mill) == cost and _cash(e, shop) == was[4], "who gets them pays for them, nobody else does")
	t.check(int(e.ledger.bal(sel)) - was[5] == cost and int(e.construction._by_pid[mill].spent) == cost, "the seller has the same money, the site's book says it")
	t.check(int(m.take_filled(e.construction._by_pid[mill].owner, g)) == 0 and int(_row(e, mill)[3]) == 0 and int(_row(e, shop)[3]) == 0, "nothing paid for is left lying")

func test_sitequeue_kiln_first_for_bricks(t) -> void:
	var e = _town()[0]
	var g: int = DE.good_of_res(R.BRICKS)
	var a := [_site(e, "shop", g, 10), _site(e, "kiln", g, 50), _site(e, "sawmill", g, 20)]
	_offer(e, g, 55)
	_round(e, a)
	t.check(_has(e, a) == [5, 50, 0], "bricks: the brickworks, then who misses the least: %s" % str(_has(e, a)))

func test_sitequeue_nearly_done_first(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_site(e, "shop", g, 50), _site(e, "tavern", g, 30)]
	_row(e, a[1])[2] = 22
	_offer(e, g, 20)
	_round(e, a)
	t.check(_has(e, a) == [12, 30], "the site that misses 8 is done before the one that misses 50: %s" % str(_has(e, a)))
	_offer(e, g, 5)
	_round(e, a)
	t.check(_has(e, a) == [17, 30], "then it is the other one's turn: %s" % str(_has(e, a)))

func test_sitequeue_ties(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_site(e, "shop", g, 10), _site(e, "shop", g, 10), _site(e, "shop", g, 10)]
	for i in 3:
		e.construction._by_pid[a[i]].h0 = [5, 3, 3][i]
	_offer(e, g, 15)
	_round(e, a)
	t.check(_has(e, a) == [0, 10, 5], "all miss the same: the older first, then the lower number: %s" % str(_has(e, a)))

func test_sitequeue_enough_for_all(t) -> void:
	for units: int in [100, 30]:
		var r := _town()
		var e = r[0]
		var g: int = r[1]
		var a := [_site(e, "shop", g, 30), _site(e, "sawmill", g, 30)]
		_offer(e, g, units)
		_round(e, [a[0]])
		t.check(_has(e, a) == [30, 0] and int(e.market.supply(g)) == units - 30, "%d there for 30 asked: as always, who asks gets all: %s" % [units, str(_has(e, a))])

## A public site and a factory's own need beside company sites: their even shares to the unit.
func test_sitequeue_others_keep_their_share(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var pub: int = e.construction.post(DE.ACC_GOV, "house", -1, 100, [[g, 40]])
	var a := [_site(e, "shop", g, 30), _site(e, "sawmill", g, 30)]
	var z: int = DE.ACC_FIRM + _firm(e, "atelier", g, RICH)
	_offer(e, g, 70)
	_round(e, [pub] + a, [[z, g, 40, DE.CAT_INPUT]])
	t.check(_has(e, [pub]) == [20] and int(e.market.take_filled(z, g)) == 20, "70 for 140 asked: the public site has its 20 of 40, the factory its 20 of 40 (%s)" % str(_has(e, [pub])))
	t.check(_has(e, a) == [0, 30], "the companies' 15 and 15 go to the sawmill: %s" % str(_has(e, a)))

## A builder who buys for the town's site and for his own: his shares could not be told apart, so he stays out of the line.
func test_sitequeue_contractor(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var c := _firm(e, "shop", g, RICH)
	var pub: int = e.construction.post(DE.ACC_GOV, "house", -1, 100, [[g, 30]])
	e.construction._by_pid[pub].contractor = c
	var own := _more(e, c, "sawmill", g, 30)
	var shop := _site(e, "shop", g, 30)
	_offer(e, g, 60)
	_round(e, [pub, own, shop])
	var h := _has(e, [pub, own, shop])
	t.check(int(h[0]) + int(h[1]) == 40 and int(h[2]) == 20, "his two sites 40, the shop 20, as shared evenly: %s" % str(h))

## A company that buys the same good for its work and for its own site: left out of the line for that hour too.
func test_sitequeue_own_need_beside_a_site(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var c := _firm(e, "atelier", g, RICH)
	var own := _more(e, c, "sawmill", g, 30)
	var shop := _site(e, "shop", g, 30)
	_offer(e, g, 60)
	_round(e, [own, shop], [[DE.ACC_FIRM + c, g, 30, DE.CAT_INPUT]])
	t.check(_has(e, [shop]) == [20], "60 for 90 asked: the shop keeps its even 20: %s" % str(_has(e, [own, shop])))

func test_sitequeue_little_cash(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_site(e, "sawmill", g, 30, 7), _site(e, "shop", g, 30)]
	_offer(e, g, 20)
	_round(e, a)
	t.check(_has(e, a) == [7, 13] and _cash(e, a[0]) == 0, "it takes what it can pay for, the rest goes to the next: %s, cash %d" % [str(_has(e, a)), _cash(e, a[0])])
	# Two sites of one company share its cash.
	r = _town()
	e = r[0]
	var f := _firm(e, "sawmill", g, 7)
	a = [_more(e, f, "sawmill", g, 5), _more(e, f, "shop", g, 5), _site(e, "shop", g, 30)]
	_offer(e, g, 10)
	_round(e, a)
	t.check(_has(e, a) == [5, 2, 3] and _cash(e, a[0]) == 0, "two sites of one company, cash for 7: %s, cash %d" % [str(_has(e, a)), _cash(e, a[0])])

## A woodcutter goes first for planks only while the sawmills lack logs.
func test_sitequeue_feeds_the_maker(t) -> void:
	for short: int in [0, 5000]:
		var r := _town()
		var e = r[0]
		var g: int = r[1]
		e.market.short_bp[DE.good_of_res(R.LOGS)] = short
		var a := [_site(e, "shop", g, 10), _site(e, "woodcutter", g, 30)]
		_offer(e, g, 10)
		_round(e, a)
		t.check(_has(e, a) == ([0, 10] if short > 0 else [10, 0]), "logs short by %d bp: %s" % [short, str(_has(e, a))])

## Days of waiting with a few planks an hour, once unbroken and once saved and loaded again and again between the clear
## (slot 2) and the taking in (slot 4).
func test_sitequeue_save_load(t) -> void:
	var runs: Array = []
	var held := 0
	for reload: bool in [false, true]:
		var l3 = L3.new()
		var r: Array = l3._new_econ(7, 2000)
		var e = r[0]
		var g: int = DE.good_of_res(R.PLANKS)
		var a: Array = []
		for k in ["shop", "sawmill", "tavern", "shop", "woodcutter"]:
			a.append(_site(e, k, g, 60 + a.size() * 7, 2000))
		var sel := DE.ACC_FIRM + int(e.firms.create("tavern", -1, OWN))
		for i in 36:
			_offer(e, g, 4, sel)             # (4 an hour and nothing else: the town's own stock is off the market)
			if reload and i % 2 == 1:
				var before := int(_row(e, a[1])[3]) if e.construction._by_pid.has(a[1]) else 1
				for s in 4:
					e.run_next_slot(r[1])
				if before == 0 and int(_row(e, a[1])[3]) > 0:
					held += 1                # (the sawmill had not asked this time, the line gave it some)
				e = l3._reload(e)
				for s in 24:
					if int(e.phase_next) != 0:
						e.run_next_slot(r[1])
			else:
				e.hour(r[1])
		runs.append([e.state_hash(), _has(e, a), e.canonical()])
	print("SITEQUEUE after 36 hours of waiting: %s, reloads with goods on the way to a sawmill that had not asked %d" % [str(runs[0][1]), held])
	t.check(held > 2, "setup: some saves fall between paid and taken in (%d)" % held)
	t.check(int(runs[0][1][3]) < 81, "setup: they do wait: %s" % str(runs[0][1]))
	t.check(int(runs[0][1][1]) > int(runs[0][1][3]), "the sawmill is ahead of a shop: %s" % str(runs[0][1]))
	t.check(runs[0][1] == runs[1][1] and runs[0][0] == runs[1][0] and runs[0][2] == runs[1][2], "saved and loaded in the middle of the wait: the same run (%s and %s)" % [str(runs[0][1]), str(runs[1][1])])

## Lane site-order, a site that waits long: LINE_OLD_D days after it was posted it goes before the ones that miss less.
const OLD_H := Con.LINE_OLD_D * DE.HOURS_PER_DAY

func _aged(e, pid: int, hours: int) -> int:
	e.construction._by_pid[pid].h0 = int(e.h) - hours
	return pid

func test_sitequeue_old_big_one(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_aged(e, _site(e, "tavern", g, 50), OLD_H), _site(e, "shop", g, 10), _site(e, "shop", g, 10)]
	_offer(e, g, 20)
	_round(e, a)
	t.check(_has(e, a) == [20, 0, 0], "it has waited long enough: before the small ones: %s" % str(_has(e, a)))
	_offer(e, g, 40)
	_round(e, a)
	t.check(_has(e, a) == [50, 10, 0], "it stays in front until it has all, then the small ones as before: %s" % str(_has(e, a)))

func test_sitequeue_not_old_yet(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_aged(e, _site(e, "tavern", g, 50), OLD_H - 1), _site(e, "shop", g, 10), _site(e, "shop", g, 10)]
	_offer(e, g, 15)
	_round(e, a)
	t.check(_has(e, a) == [0, 10, 5], "an hour before that the small ones still go first: %s" % str(_has(e, a)))

func test_sitequeue_one_old_at_a_time(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_aged(e, _site(e, "tavern", g, 30), OLD_H), _aged(e, _site(e, "tavern", g, 50), OLD_H + 5), _site(e, "shop", g, 10)]
	_offer(e, g, 55)
	_round(e, a)
	t.check(_has(e, a) == [0, 50, 5], "only the oldest goes before the small one: %s" % str(_has(e, a)))
	_offer(e, g, 20)
	_round(e, a)
	t.check(_has(e, a) == [20, 50, 5], "that one has all: the next old one's turn: %s" % str(_has(e, a)))
	# The same age: the lower number.
	r = _town()
	e = r[0]
	a = [_aged(e, _site(e, "tavern", g, 50), OLD_H), _aged(e, _site(e, "tavern", g, 40), OLD_H)]
	_offer(e, g, 20)
	_round(e, a)
	t.check(_has(e, a) == [20, 0], "two of the same age: the lower number: %s" % str(_has(e, a)))

func test_sitequeue_old_without_money(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_aged(e, _site(e, "tavern", g, 50, 7), OLD_H + 9), _aged(e, _site(e, "tavern", g, 30), OLD_H), _site(e, "shop", g, 10)]
	_offer(e, g, 25)
	_round(e, a)
	t.check(_has(e, a) == [0, 25, 0], "the oldest cannot pay for what it misses: it does not hold the place, the next old one has it: %s" % str(_has(e, a)))
	r = _town()
	e = r[0]
	a = [_aged(e, _site(e, "tavern", g, 50, 0), OLD_H), _site(e, "shop", g, 30), _site(e, "shop", g, 10)]
	_offer(e, g, 25)
	_round(e, a)
	t.check(_has(e, a) == [0, 15, 10], "no other old one: the line is as it was: %s" % str(_has(e, a)))

func test_sitequeue_old_behind_the_makers(t) -> void:
	var r := _town()
	var e = r[0]
	var g: int = r[1]
	var a := [_aged(e, _site(e, "sawmill", g, 30), OLD_H + 9), _aged(e, _site(e, "tavern", g, 50), OLD_H), _site(e, "shop", g, 10)]
	_offer(e, g, 40)
	_round(e, a)
	t.check(_has(e, a) == [30, 10, 0], "the sawmill first, old or not; it does not use up the old one's place: %s" % str(_has(e, a)))

## The day comes in the middle of the wait; once unbroken, once saved and loaded every other hour between the clear and the
## taking in.
func test_sitequeue_old_save_load(t) -> void:
	var runs: Array = []
	for reload: bool in [false, true]:
		var l3 = L3.new()
		var r: Array = l3._new_econ(7, 2000)
		var e = r[0]
		var g: int = DE.good_of_res(R.PLANKS)
		var a := [_aged(e, _site(e, "tavern", g, 90, 2000), OLD_H - 12), _site(e, "shop", g, 60, 2000), _site(e, "shop", g, 70, 2000)]
		var sel := DE.ACC_FIRM + int(e.firms.create("tavern", -1, OWN))
		var at_12: Array = []
		for i in 30:
			if i == 10:
				at_12 = _has(e, a)
			_offer(e, g, 4, sel)
			if reload and i % 2 == 1:
				for s in 4:
					e.run_next_slot(r[1])
				e = l3._reload(e)
				for s in 24:
					if int(e.phase_next) != 0:
						e.run_next_slot(r[1])
			else:
				e.hour(r[1])
		runs.append([e.state_hash(), at_12, _has(e, a), e.canonical(), int(_row(e, a[0])[1])])
	print("SITEQUEUE old site: after 10 hours %s, after 30 hours %s" % [str(runs[0][1]), str(runs[0][2])])
	t.check(int(runs[0][4]) == 90, "setup: the old site still wants its 90 (%d)" % int(runs[0][4]))
	t.check(int(runs[0][1][0]) == 0 and int(runs[0][1][1]) > 0, "before its day the small ones get them: %s" % str(runs[0][1]))
	# (Planks change hands only in some of the hours, 4 at a time; two hours of the last twenty are still before its day.)
	t.check(int(runs[0][2][0]) >= 12, "from its day on the old one gets them: %s" % str(runs[0][2]))
	t.check(int(runs[0][2][1]) + int(runs[0][2][2]) <= int(runs[0][1][1]) + int(runs[0][1][2]) + 8, "and the small ones no more: %s, then %s" % [str(runs[0][1]), str(runs[0][2])])
	t.check(runs[0] == runs[1], "saved and loaded in the middle of the wait: the same run (%s and %s)" % [str(runs[0][2]), str(runs[1][2])])
