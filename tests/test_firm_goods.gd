extends RefCounted
## Lane firm-goods: a company that builds and also needs the building good for its work (a workshop: planks) has ONE entry
## for what it bought. Its sites took the whole entry: what they did not need was paid for and gone. Now they leave it
## for the work.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Con = preload("res://sim/econ/construction.gd")
const L3 = preload("res://tests/test_econ_l3.gd")
const SQ = preload("res://tests/test_site_queue.gd")      # its town, companies, sites and hours
const SHOP := "workshop"
const RICH := SQ.RICH

var q := SQ.new()

func _kept(e, py: int, g: int) -> int:
	return int(e.market.fl[py * DE.G + g]) if py * DE.G + g < e.market.fl.size() else 0

## Own site 30, own work 40, plenty there: 70 paid, 30 to the site, 40 left for the work.
func test_firmgoods_work_beside_a_site(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, SHOP, g, RICH)
	var py := DE.ACC_FIRM + fid
	var own := q._more(e, fid, SHOP, g, 30)
	var sel := q._offer(e, g, 200)
	var was := [int(e.ledger.bal(py)), int(e.ledger.bal(sel)), int(e.firms.cap_book[fid]), int(e.market.supply(g))]
	q._round(e, [own], [[py, g, 40, DE.CAT_INPUT]])
	var pr: int = e.market.prices[g]
	t.check(q._has(e, [own]) == [30], "the site has its 30: %s" % str(q._has(e, [own])))
	t.check(_kept(e, py, g) == 40, "the 40 for its work are still there: %d" % _kept(e, py, g))
	t.check(was[3] - int(e.market.supply(g)) == 70 and was[0] - int(e.ledger.bal(py)) == 70 * pr and int(e.ledger.bal(sel)) - was[1] == 70 * pr, "70 sold, 70 paid, the seller has the money")
	t.check(int(e.firms.cap_book[fid]) - was[2] == 30 * pr, "only what the site took is booked as building: %d of %d" % [(int(e.firms.cap_book[fid]) - was[2]) / pr, 30])
	e.construction._bidders.append(own * Con.PY_SPAN + py)
	e.construction._take_fills(e, e.h)
	t.check(q._has(e, [own]) == [30] and int(e.market.take_filled(py, g)) == 40 and int(e.market.take_filled(py, g)) == 0, "asked again nothing comes twice")

## The good is short: the line (lane site-queue) sends the site some while the goods for the work lie there from before.
func test_firmgoods_line_beside_bought_goods(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, SHOP, g, RICH)
	var py := DE.ACC_FIRM + fid
	var own := q._more(e, fid, SHOP, g, 10)
	var shop := q._site(e, "shop", g, 30)
	q._offer(e, g, 40)
	q._round(e, [], [[py, g, 40, DE.CAT_INPUT]])
	t.check(_kept(e, py, g) == 40, "setup: 40 bought for the work")
	q._offer(e, g, 6)
	q._round(e, [shop])
	t.check(q._has(e, [own, shop]) == [6, 0], "setup: the line gives its site 6: %s" % str(q._has(e, [own, shop])))
	t.check(_kept(e, py, g) == 40, "the 40 for the work are untouched: %d" % _kept(e, py, g))

## Too little for both: every unit paid for is at the site or left for the work.
func test_firmgoods_short_hour(t) -> void:
	for units: int in [70, 35, 13, 1]:
		var r := q._town()
		var e = r[0]
		var g: int = r[1]
		var fid := q._firm(e, SHOP, g, RICH)
		var py := DE.ACC_FIRM + fid
		var own := q._more(e, fid, SHOP, g, 10)
		var cash := int(e.ledger.bal(py))
		q._offer(e, g, units)
		q._round(e, [own], [[py, g, 60, DE.CAT_INPUT]])
		var got: int = int(q._has(e, [own])[0])
		t.check(got + _kept(e, py, g) == units and cash - int(e.ledger.bal(py)) == units * int(e.market.prices[g]), "%d bought: %d at the site, %d for the work" % [units, got, _kept(e, py, g)])

## Several sites, one of them the town's that it builds: nothing lost, and only its own site's goods are its building.
func test_firmgoods_builder_with_own_site(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var fid := q._firm(e, SHOP, g, RICH)
	var py := DE.ACC_FIRM + fid
	var pub: int = e.construction.post(DE.ACC_GOV, "house", -1, 100, [[g, 12]])
	e.construction._by_pid[pub].contractor = fid
	var a := [pub, q._more(e, fid, SHOP, g, 10), q._more(e, fid, SHOP, g, 7)]
	q._offer(e, g, 200)
	var book := int(e.firms.cap_book[fid])
	q._round(e, a, [[py, g, 20, DE.CAT_INPUT]])
	t.check(q._has(e, a) == [12, 10, 7] and _kept(e, py, g) == 20, "all three have theirs and 20 are left: %s, %d" % [str(q._has(e, a)), _kept(e, py, g)])
	t.check(int(e.firms.cap_book[fid]) - book == 17 * int(e.market.prices[g]), "17 are its own building: %d" % ((int(e.firms.cap_book[fid]) - book) / int(e.market.prices[g])))

## The town buys for its store and for a site nobody builds for it yet: the same one entry.
func test_firmgoods_the_town_too(t) -> void:
	var r := q._town()
	var e = r[0]
	var g: int = r[1]
	var pub: int = e.construction.post(DE.ACC_GOV, "house", -1, 100, [[g, 10]])
	q._offer(e, g, 200)
	q._round(e, [pub], [[DE.ACC_GOV, g, 25, DE.CAT_GOV]])
	t.check(q._has(e, [pub]) == [10] and _kept(e, DE.ACC_GOV, g) == 25, "10 at the site, 25 for the store: %s, %d" % [str(q._has(e, [pub])), _kept(e, DE.ACC_GOV, g)])

## The real hours: a running workshop with sites of its own buys planks for its work; 4 hours later, when it works again,
## all of them are in its stock. Once unbroken, once saved and loaded in every hour of the wait.
func test_firmgoods_real_hours(t) -> void:
	var runs: Array = []
	for reload: bool in [false, true]:
		var l3 = L3.new()
		var r: Array = l3._new_econ(7, 2000)
		var e = r[0]
		var g: int = DE.good_of_res(Defs.Res.PLANKS)
		var fid := q._firm(e, SHOP, g, RICH)
		var py := DE.ACC_FIRM + fid
		e.firms.activate(fid, 1)
		var sel := DE.ACC_FIRM + int(e.firms.create("tavern", -1, SQ.OWN))
		var n := 0
		while n < 60 and (n < 24 or (int(e.h) - 1 - fid) % DE.HOURS_PER_DAY != 0):   # up to its own hour of the day
			q._offer(e, g, 5000, sel)
			e.hour(r[1])
			n += 1
		var a: Array = []
		for i in Con.MAT_EVERY_H:                # one of them bids in every hour
			a.append(q._more(e, fid, SHOP, g, 5))
		var asked := 0
		for i in range(0, e.market.bq.size(), 4):
			if e.market.bq[i] == g and e.market.bq[i + 1] == py and e.market.bq[i + 3] == DE.CAT_INPUT:
				asked += int(e.market.bq[i + 2])
		if asked == 0:
			asked = 40
			e.market.bid(py, g, asked, DE.CAT_INPUT)
			e.firms.in_pend[fid] = e.h
		var k := -1
		var si: int = e.firms.kind[fid]
		for i in int(e.firms.s_nin[si]):
			if int(e.firms.s_in_g[si * DE.MAX_INPUTS + i]) == g:
				k = fid * DE.MAX_INPUTS + i
		var stock := int(e.firms.inv_in[k])
		var h0 := int(e.h)
		var in_sites := 0
		while int(e.firms.in_pend[fid]) != 0 and int(e.h) < h0 + 9:
			e.firms.rate_mu[fid] = 0             # (it uses none meanwhile, so that its stock can be counted)
			q._offer(e, g, 5000, sel)
			if reload:
				for s in 4:
					e.run_next_slot(r[1])
				e = l3._reload(e)
				for s in 24:
					if int(e.phase_next) != 0:
						e.run_next_slot(r[1])
			else:
				e.hour(r[1])
			for pid in a:
				if e.construction._by_pid.has(pid):
					in_sites += int(int(q._row(e, pid)[2]) >= 5)
		runs.append([e.state_hash(), int(e.firms.inv_in[k]) - stock, e.canonical()])
		t.check(in_sites > 0, "setup: some of its sites took goods in meanwhile (%d)" % in_sites)
		t.check(int(e.firms.in_pend[fid]) == 0 and int(e.h) > h0 + 1, "setup: it collected after %d hours" % (int(e.h) - h0))
		t.check(asked > 0 and int(e.firms.inv_in[k]) - stock == asked, "%d bought for its work, %d arrived (reload %s)" % [asked, int(e.firms.inv_in[k]) - stock, reload])
	t.check(runs[0] == runs[1], "saved and loaded while the goods wait: the same run")
