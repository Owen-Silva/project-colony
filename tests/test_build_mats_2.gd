extends RefCounted
## Lane build-mats-2: a town short of building materials gets out of it. A full raw material maker counts the shortage when
## it judges an upgrade, as a founder does. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const EL = preload("res://tests/test_econ_levels.gd")
const FG = preload("res://tests/test_firm_grow.gd")

const H := DE.HOURS_PER_DAY
const OWN := DE.ACC_HH + DE.Cls.OWN

## A full, earning level 1 company of this kind with the money for its next level, its good selling at its unit cost.
static func _full(e, kind: String) -> int:
	var fm = e.firms
	var f: int = fm.create(kind, -1, OWN)
	fm.activate(f, 1)
	e.ledger.transfer(OWN, DE.ACC_FIRM + f, e.construction.expansion_cost(kind, 1, 2) * 2 + fm.reserve(f), DE.Tag.EQUITY_IN, DE.Cause.NONE)
	fm.age_d[f] = 30
	fm.util_ema[f] = DE.BP
	fm.profit_ema[f] = 1000
	fm.vc_unit[f] = e.market.prices[fm.s_g[fm.kind[f]]]
	return f

## What the scan does with company f while its good is this short, and the reason the panel gives: [starts, reason].
static func _judged(e, f: int, short: int, left: int) -> Array:
	var en = e.entry
	e.market.short_bp[e.firms.s_g[e.firms.kind[f]]] = short
	en.hurdle = 800
	en._tax = 0
	var starts: bool = FG._scanned(e, f)     # it fills _left with 1000
	en._left.fill(left)
	if left != 1000:
		en._pool = 0
		en._exp_scan(e)
		starts = false
		for i in range(0, en._cand.size(), 2):
			starts = starts or int(en._cand[i]) == f
	en._st = 4
	return [starts, en.why_not(e, f)]

func test_build_mats_2_full_quarry_counts_the_shortage(t) -> void:
	var r: Array = EL.new()._new_econ(31, 2000)
	var e = r[0]
	for kind: String in ["quarry", "woodcutter"]:
		var f := _full(e, kind)
		var got := _judged(e, f, 6000, 1000)
		t.check(got == [true, ""], "%s full, 60%% short: it grows (%s)" % [kind, str(got)])
		got = _judged(e, f, 2000, 1000)
		t.check(got == [false, "low_return"], "%s full, 20%% short: as before (%s)" % [kind, str(got)])
		got = _judged(e, f, 6000, 0)
		t.check(got == [false, "low_return"], "%s full, no gap left: as before (%s)" % [kind, str(got)])
	var s := _full(e, "sawmill")
	var g2 := _judged(e, s, 6000, 1000)
	t.check(g2 == [false, "low_return"], "a sawmill buys its logs: as before (%s)" % str(g2))

## A stub town with no builder company selling hours, everything on offer withdrawn, and one site each of these kinds,
## owned by companies with money, posted in this order: 720 builder-hours and 100 planks each. [econ, host, sites].
static func _sites(seed: int, kinds: Array) -> Array:
	var r: Array = EL.new()._new_econ(seed, 2000)
	var e = r[0]
	var fm = e.firms
	var ps: Array = []
	for kind: String in kinds:
		var f := _full(e, kind)
		e.ledger.transfer(OWN, DE.ACC_FIRM + f, 100 * e.market.prices[DE.good("planks")] * 2, DE.Tag.EQUITY_IN, DE.Cause.NONE)
		var pid: int = e.construction.post(DE.ACC_FIRM + f, kind, -1, 720, [[DE.good("planks"), 100]])
		ps.append(e.construction._find(pid))
	for f in fm.n:
		if fm.kind[f] == DE.sector("builder") and fm.status[f] == DE.FS_ACTIVE:
			fm.status[f] = DE.FS_BUILDING
	fm._dirty = true
	for g: int in [DE.good("planks"), DE.good("constr")]:
		_offer(e, g, 0)
	return [e, r[1], ps]

## Exactly n units of good g on offer, by the town's owners.
static func _offer(e, g: int, n: int) -> void:
	var m = e.market
	m.sel[g] = PackedInt64Array()
	m.selq[g] = PackedInt64Array()
	m.sup_tot[g] = 0
	if n > 0:
		m._consign(OWN, g, n)

## One bidding hour of the sites ps with this many builder-hours on offer: the builder-hours each asked for.
static func _hours_asked(e, ps: Array, offer: int, short: int) -> Array:
	e.market.short_bp[DE.good("planks")] = short
	e.market.short_bp[DE.good("cut_stone")] = 0
	e.market.short_bp[DE.good("bricks")] = 0
	e.market.bq = PackedInt64Array()
	_offer(e, DE.good("constr"), offer)
	e.construction.work_hour(e.h)
	var out: Array = []
	for p in ps:
		out.append(int(p.bid_c))
	return out

## The sites ask for their planks with n on offer, the market clears: [planks each got, builder-hours each got].
static func _cleared(e, ps: Array, n: int) -> Array:
	var con = e.construction
	var pl := DE.good("planks")
	var bq: PackedInt64Array = e.market.bq
	var hours := PackedInt64Array()
	for i in range(0, bq.size(), 4):         # a site whose turn it was has bid for its planks already
		if int(bq[i]) != pl:
			hours.append_array(bq.slice(i, i + 4))
	e.market.bq = hours
	for p in ps:
		con._materials(e, p, int(p.owner), e.h)
	_offer(e, pl, n)
	e.market.clear_b2b_hour(e.h)
	var a: Array = []
	var b: Array = []
	for p in ps:
		a.append(e.market.take_filled(int(p.owner), pl))
		b.append(e.market.take_filled(int(p.owner), DE.good("constr")))
	return [a, b]

func test_build_mats_2_supply_makers_first(t) -> void:
	var r := _sites(32, ["bakery", "sawmill", "bakery"])
	var e = r[0]
	var ps: Array = r[2]
	var one: int = 720 / 36 + 1
	var ask := _hours_asked(e, ps, one, 6000)
	t.check(ask == [one / 4, one, one / 4], "planks short, builders for one site: the sawmill's is booked in full (%s)" % str(ask))
	var got := _cleared(e, ps, 110)
	t.check(got[0] == [5, 100, 5], "110 planks: the sawmill's site gets all it asks for, the others share 10 (%s)" % str(got[0]))
	t.check(got[1] == [0, one, 0], "and it gets the builder-hours (%s)" % str(got[1]))
	r = _sites(32, ["bakery", "sawmill", "bakery"])
	e = r[0]
	ps = r[2]
	ask = _hours_asked(e, ps, one, 2000)
	t.check(ask == [one, one / 4, one / 4], "planks not short: first come, first served (%s)" % str(ask))
	got = _cleared(e, ps, 150)
	t.check(got[0] == [50, 50, 50], "and 150 planks are shared evenly (%s)" % str(got[0]))

func test_build_mats_2_no_site_starves(t) -> void:
	var r := _sites(33, ["bakery", "bakery", "sawmill"])
	var e = r[0]
	var ps: Array = r[2]
	var one: int = 720 / 36 + 1
	ps[1].last_h = e.h - 3 * H + 1
	var ask := _hours_asked(e, ps, one, 6000)
	t.check(ask == [one / 4, one / 4, one], "it waited 3 days less an hour: not yet first (%s)" % str(ask))
	ps[1].last_h = e.h - 3 * H
	ask = _hours_asked(e, ps, one, 6000)
	t.check(ask == [one / 4, one, one / 4], "a bakery's site that waited 3 days is first too (%s)" % str(ask))
	var got := _cleared(e, ps, 100)
	t.check(got[0] == [0, 50, 50], "and shares the planks with the sawmill's (%s)" % str(got[0]))

## The hour from h on in which site p asks for its materials when nothing goes first.
static func _own_hour(p: Dictionary, h: int) -> int:
	return h + posmod(int(p.h0) + int(p.pid) - h, 12)

## The sites' hour h with the building materials this short: what they ask for is all that is queued.
static func _bid_hour(e, h: int, short: int) -> void:
	for g: String in ["planks", "cut_stone", "bricks"]:
		e.market.short_bp[DE.good(g)] = short
	e.market.bq = PackedInt64Array()
	e.construction.work_hour(h)

## build-mats-3: two sites of one payer, the later one waited 3 days. It gets builder-hours and planks in the same hour:
## the builder-hours end its wait, and its planks are still its own.
func test_build_mats_3_first_all_hour(t) -> void:
	var r := _sites(36, [])
	var e = r[0]
	var con = e.construction
	var pl := DE.good("planks")
	var a: Dictionary = con._find(con.post(DE.ACC_GOV, "bakery", -1, 720, [[pl, 100]]))
	var b: Dictionary = con._find(con.post(DE.ACC_GOV, "bakery", -1, 720, [[pl, 100]]))
	b.h0 = int(b.h0) - 1                     # both ask in the same hour
	var h := _own_hour(a, e.h)
	b.last_h = h - 3 * H
	_offer(e, DE.good("constr"), 100)
	_bid_hour(e, h, 6000)
	_offer(e, pl, 100)
	e.market.clear_b2b_hour(h + 1)
	con.work_hour(h + 1)
	t.check(int(b.last_h) == h + 1, "the site that waited got builder-hours (%d, %d)" % [int(b.last_h), h + 1])
	t.check([int(a.mats[0][2]), int(b.mats[0][2])] == [0, 100], "and all 100 planks bought for it (%d, %d)" % [int(a.mats[0][2]), int(b.mats[0][2])])

## The planks queued now by each site's owner: one entry per bid, [units, category as queued].
static func _plank_bids(e, ps: Array) -> Array:
	var bq: PackedInt64Array = e.market.bq
	var out: Array = []
	for p in ps:
		var mine: Array = []
		for i in range(0, bq.size(), 4):
			if int(bq[i]) == DE.good("planks") and int(bq[i + 1]) == int(p.owner):
				mine.append([int(bq[i + 2]), int(bq[i + 3])])
		out.append(mine)
	return out

## The few planks there are come up in the hour of a bakery's site, the sawmill's own hour is two hours later.
func test_build_mats_3_first_in_every_hour(t) -> void:
	for short: int in [6000, 2000]:
		var r := _sites(37, ["bakery", "bakery", "sawmill"])
		var e = r[0]
		var ps: Array = r[2]
		var h := _own_hour(ps[0], e.h)
		t.check(_own_hour(ps[2], h) == h + 2, "the sites ask in different hours (%d, %d)" % [h, _own_hour(ps[2], h)])
		_bid_hour(e, h, short)
		_offer(e, DE.good("planks"), 100)
		e.market.clear_b2b_hour(h + 1)
		e.construction.work_hour(h + 1)
		var got: Array = ps.map(func(p): return int(p.mats[0][2]))
		var want: Array = [0, 0, 100] if short == 6000 else [100, 0, 0]
		t.check(got == want, "100 planks, %d bp short: %s (%s)" % [short, str(want), str(got)])

## Not short: every site asks once in 12 hours, in its own hour, as a plain bid (what SITES_FIRST off does). Short: the
## sawmill's asks every hour, the others as before.
func test_build_mats_3_others_keep_their_hour(t) -> void:
	for short: int in [2000, 6000]:
		var r := _sites(38, ["bakery", "sawmill", "bakery"])
		var e = r[0]
		var ps: Array = r[2]
		var wrong: Array = []
		for h in range(e.h, e.h + 12):
			_bid_hour(e, h, short)
			var bids := _plank_bids(e, ps)
			for i in ps.size():
				var own: bool = _own_hour(ps[i], h) == h
				var want: Array = [[100, DE.CAT_CONSTRUCTION]] if own else []
				if short == 6000 and i == 1:
					want = [[100, DE.CAT_CONSTRUCTION + e.market.BID_FIRST + (0 if own else e.market.BID_AGAIN)]]
				if bids[i] != want:
					wrong.append([h, i, bids[i], want])
		t.check(wrong.is_empty(), "%d bp short, 12 hours: [hour, site, asked, should ask] %s" % [short, str(wrong)])

## The same missing units asked for again an hour later are no new demand: only what is bought then counts.
func test_build_mats_3_asking_again_is_no_new_demand(t) -> void:
	var r := _sites(39, ["sawmill"])
	var e = r[0]
	var m = e.market
	var pl := DE.good("planks")
	var k := pl * DE.CAT_COUNT + DE.CAT_CONSTRUCTION
	var h := _own_hour(r[2][0], e.h)
	var d0: int = m.ordered_d[pl]
	var c0: int = m.dcat_d[k]
	_bid_hour(e, h, 6000)
	m.clear_b2b_hour(h + 1)
	var asked := [int(m.ordered_d[pl]) - d0, int(m.dcat_d[k]) - c0]
	t.check(asked == [100, 100], "its own hour: 100 planks asked for (%s)" % str(asked))
	_bid_hour(e, h + 1, 6000)
	t.check(_plank_bids(e, r[2])[0].size() == 1, "it asks again an hour later")
	_offer(e, pl, 30)
	m.clear_b2b_hour(h + 2)
	asked = [int(m.ordered_d[pl]) - d0, int(m.dcat_d[k]) - c0]
	t.check(asked == [130, 130], "30 bought: 130, not 200 (%s)" % str(asked))

## Through the economy's own hours: a site that goes first has exactly what it still misses on order, and no owner has
## more in the queue than its sites noted (an owner may start another project meanwhile).
func test_build_mats_3_never_more_on_order(t) -> void:
	var r := _sites(40, ["bakery", "sawmill", "bakery"])
	var e = r[0]
	var con = e.construction
	var ps: Array = r[2]
	var pl := DE.good("planks")
	var wrong: Array = []
	var asked := 0
	for i in H:
		_short_hour(e, r[1], i)
		var bids := _plank_bids(e, ps)
		for j in ps.size():
			var mt: Array = ps[j].mats[0]
			var miss: int = int(mt[1]) - int(mt[2])
			var queued := 0
			for b in bids[j]:
				queued += int(b[0])
			var noted := 0
			for p in con.projects:
				if con._live(p) and int(p.owner) == int(ps[j].owner):
					for x in p.mats:
						noted += int(x[3]) if int(x[0]) == pl else 0
			if queued != noted or int(mt[3]) > miss or (j == 1 and int(mt[3]) != miss):
				wrong.append([i, j, queued, noted, int(mt[3]), miss])
			asked += int(j == 1 and int(mt[3]) > 0)
	t.check(wrong.is_empty(), "24 hours: [hour, site, queued, noted, on order, missing] %s" % str(wrong))
	t.check(asked > 2, "the sawmill's site asked in %d hours" % asked)
	t.check(int(ps[1].mats[0][2]) > 0, "and got planks (%d)" % int(ps[1].mats[0][2]))

## A save keeps the plain categories (a build from before the rule counts demand by them) and lists the first bids apart.
func test_build_mats_2_saved_bids_keep_their_category(t) -> void:
	var r := _sites(35, ["bakery", "sawmill"])
	var e = r[0]
	_hours_asked(e, r[2], 21, 6000)
	var d: Dictionary = e.market.to_dict()
	var plain := 0
	for i in range(3, (d.bq as Array).size(), 4):
		plain += int(int(d.bq[i]) >= 0 and int(d.bq[i]) < DE.CAT_COUNT)
	t.check(plain > 0 and plain * 4 == (d.bq as Array).size(), "every saved bid has a plain category (%s)" % str(d.bq))
	t.check(not (d.get("bqf", []) as Array).is_empty(), "the sawmill's bids are listed as first")
	var b = EL.new()._reload(e)
	t.check(b.market.bq == e.market.bq, "loaded, the queue is what it was (%s, %s)" % [str(b.market.bq), str(e.market.bq)])
	_hours_asked(e, r[2], 21, 2000)
	d = e.market.to_dict()
	t.check(not d.has("bqf") and not d.has("bqa"), "nothing goes first: the save has no new field")

## One hour of a town kept short of building materials: what its sawmills had on offer is withdrawn, else the sites have
## all their planks within hours and none asks again.
static func _short_hour(e, host, i: int) -> void:
	_offer(e, DE.good("planks"), 0)
	for g: String in ["planks", "cut_stone", "bricks"]:
		e.market.short_bp[DE.good(g)] = 6000
	e.market._consign(OWN, DE.good("constr"), 9)
	if i % 7 == 0:
		e.market._consign(OWN, DE.good("planks"), 3)
	e.hour(host)

func test_build_mats_2_reload_goes_on_the_same(t) -> void:
	var kinds := ["bakery", "sawmill", "bakery", "quarry"]
	var r := _sites(34, kinds)
	var r2 := _sites(34, kinds)
	var a = r[0]
	var b = r2[0]
	var ps: Array = r[2]
	var rushed := 0
	var apart := -1
	var again := 0
	for i in 5 * H:
		if i % 11 == 5:                      # saved and loaded with bids out
			again += int(b.market.to_dict().has("bqa"))
			b = EL.new()._reload(b)
		_short_hour(a, r[1], i)
		_short_hour(b, r2[1], i)
		rushed += int(a.construction._rush)
		if apart < 0 and a.state_hash() != b.state_hash():
			apart = i
	t.check(apart < 0, "a game loaded every 11 hours stays equal to the one that ran on (apart at hour %d)" % apart)
	t.check(rushed > 4 * H, "some sites went first in %d hours" % rushed)
	t.check(again > 1, "%d of the saves were made while a site was asking again" % again)
	t.check(int(ps[1].done_mh) > int(ps[0].done_mh), "the sawmill's site is ahead of the first bakery's (%d, %d)" % [int(ps[1].done_mh), int(ps[0].done_mh)])
	t.check(a.check_invariants().is_empty(), "invariants: %s" % str(a.check_invariants()))
