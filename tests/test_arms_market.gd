extends RefCounted
## Arms market tests (v0.2.1 lane L18: sim/army/arms_market.gd) over a stub host and an injected crafts table:
## empty market / old saves; price formula, busy margin, material cost and tech gating; the want list; an offer ->
## accept -> made (mixed grades) -> cart -> barter payment -> delivery; held surplus re-offered at the minimum
## margin; decline cooldown, offer expiry and idle margins; requests: bids, the 3-bid cap, auto pick (bid wins /
## public row wins), misses and demand_vp, too-slow reason; late pay; payment waits not counted as lateness; money
## mode and vp deals paid after the charter; cancel_deal rules; loot; save round trip through JSON (same canonical,
## same future); two-run determinism; no floats in the save; a micro-timing print for a busy market.

const ArmsScr = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const Defs = preload("res://sim/defs.gd")
const A = ArmsScr.Arms
const DAY := Defs.DAY_TICKS

## The duck-typed host L5 implements (see the header of arms_market.gd), with plain knobs for the tests.
class Host:
	var now := 0
	var owner := {}            # bid -> household id
	var kind := {}             # bid -> kind
	var staff := {}            # bid -> staff (default 2)
	var speed := {}            # bid -> speed bp (default 10000)
	var grade := 0
	var techs := {}
	var inputs := true
	var dist := 10
	var money := false
	var prices := PackedInt32Array()
	var wage := 40
	var gaps := PackedInt32Array()
	var burn := {}
	var pub_ready := -1
	var arms = ArmsScr.new()
	var wants := {}            # hid -> Array of Res ids
	var stock := PackedInt32Array()
	var transfers: Array = []
	var treasury := 0
	var paid: Array = []
	var news: Array = []
	func _init() -> void:
		prices.resize(Defs.RES_COUNT)
		prices.fill(10)
		stock.resize(Defs.RES_COUNT)
		gaps.resize(ArmsScr.ARMS_COUNT)
	func am_now() -> int:
		return now
	func am_owner(bid: int) -> int:
		return int(owner.get(bid, -1))
	func am_kind(bid: int) -> String:
		return String(kind.get(bid, ""))
	func am_staffed(bid: int) -> int:
		return int(staff.get(bid, 2))
	func am_speed_bp(bid: int) -> int:
		return int(speed.get(bid, 10000))
	func am_grade(_bid: int) -> int:
		return grade
	func am_has_tech(node: String) -> bool:
		return techs.has(node)
	func am_has_inputs(_bid: int, _item: int) -> bool:
		return inputs
	func am_dist(_bid: int) -> int:
		return dist
	func am_money() -> bool:
		return money
	func am_price(r: int) -> int:
		return prices[r]
	func am_wage_day() -> int:
		return wage
	func am_vp_to_money(v: int) -> int:
		return v * 2
	func am_kit_gaps() -> PackedInt32Array:
		return gaps
	func am_burn(item: int) -> int:
		return int(burn.get(item, 0))
	func am_public_ready(_item: int, _count: int) -> int:
		return pub_ready
	func am_arms():
		return arms
	func am_wants(hid: int) -> Array:
		return wants.get(hid, [])
	func am_spendable(r: int) -> int:
		return stock[r]
	func am_transfer(hid: int, r: int, n: int) -> void:
		stock[r] -= n
		transfers.append([hid, r, n])
	func am_treasury() -> int:
		return treasury
	func am_pay_money(bid: int, hid: int, amt: int) -> void:
		treasury -= amt
		paid.append([bid, hid, amt])
	func am_news(text: String) -> void:
		news.append(text)

## smithy: SPEAR (2 x res0, 600 ticks) and ARROWS (10 per cycle, 1 x res0); arsenal: MUSKET / SHOT behind "muskets".
static func _crafts() -> Dictionary:
	return {
		"smithy": [
			{"out": A.SPEAR, "arms": true, "n": 1, "in": [[0, 2]], "ticks": 600, "tech": ""},
			{"out": A.ARROWS, "arms": true, "n": 10, "in": [[0, 1]], "ticks": 300, "tech": ""},
			{"out": 0, "arms": false, "n": 1, "in": [[0, 1]], "ticks": 100, "tech": ""}],
		"arsenal": [
			{"out": A.MUSKET, "arms": true, "n": 1, "in": [[0, 3], [1, 1]], "ticks": 1200, "tech": "muskets"},
			{"out": A.SHOT, "arms": true, "n": 20, "in": [[1, 1]], "ticks": 600, "tech": "muskets"}],
		"farm": [],
	}

static func _mk(h) -> RefCounted:
	var m = MarketScr.new(h)
	m.crafts_override = _crafts()
	return m

## Host with smithy 5 owned by household 7 (and more shops on request).
static func _host() -> Host:
	var h := Host.new()
	h.owner[5] = 7
	h.kind[5] = "smithy"
	return h

## Runs every slow tick in (h.now, to].
static func _run(m, h, to: int) -> void:
	var t: int = h.now + 1
	var r := t % MarketScr.SLOW_TICKS
	t += (MarketScr.SLOW_PHASE - r + MarketScr.SLOW_TICKS) % MarketScr.SLOW_TICKS
	while t <= to:
		h.now = t
		m.slow_tick(t)
		t += MarketScr.SLOW_TICKS
	h.now = to

static func _no_floats(v) -> bool:
	match typeof(v):
		TYPE_FLOAT:
			return false
		TYPE_DICTIONARY:
			for k in v:
				if not _no_floats(v[k]):
					return false
		TYPE_ARRAY:
			for e in v:
				if not _no_floats(e):
					return false
	return true

# --- empty / old saves --------------------------------------------------------------------------------------------

func test_arms_market_empty(t) -> void:
	var h := _host()
	var m = _mk(h)
	t.check(m.is_empty() and m.to_save().is_empty() and m.canonical().is_empty(), "new market: no save key, empty canonical")
	for tt in [15, 45, 750, 765]:
		m.slow_tick(tt)
	t.check(m.is_empty() and h.news.is_empty(), "slow tick on an empty market does nothing")
	t.check(m.demand_vp("smithy") == 0 and m.next_job(5) == -1 and m.loot(5).is_empty(), "empty queries")
	m.from_save(null)
	t.check(m.is_empty(), "null save -> empty")
	m.from_save({})
	t.check(m.is_empty() and m.canonical().is_empty(), "old save (no key) -> empty market")
	t.check(not m.accept(1) and not m.decline(1) and not m.cancel(1) and not m.pick(1, 0) and not m.cancel_deal(1), "unknown ids refused")
	t.check(m.post(99, 1, 3) == -1 and m.post(A.SPEAR, 0, 3) == -1 and m.post(A.SPEAR, 1, 0) == -1, "bad posts refused")
	t.check(m.post(A.MUSKET, 1, 3) == -1 and m.can_post(A.MUSKET, 1, 3) != "", "locked recipe refused")
	t.check(not m.add_maker(77) and m.is_empty(), "unknown building is no maker")
	h.owner[8] = 3
	h.kind[8] = "farm"
	t.check(not m.add_maker(8), "non-arms kind is no maker")
	h.owner[9] = -1
	h.kind[9] = "smithy"
	t.check(not m.add_maker(9), "public smithy is no maker")
	t.check(MarketScr.SLOW_PHASE % 750 > 12 and 750 % MarketScr.SLOW_TICKS == 0, "slow tick never on an econ slot")

# --- prices / want list ---------------------------------------------------------------------------------------------

func test_arms_market_prices(t) -> void:
	var h := _host()
	var m = _mk(h)
	t.check(m.quote(5, A.SPEAR) == -1, "no quote before the maker registers")
	t.check(m.add_maker(5) and m.add_maker(5) and m.makers_n() == 1, "add_maker idempotent")
	# inputs 2 x 10 = 20; labour 600 x 2 x 40 / 12600 = 3; cost 23; x (10000 + 2000) / 10000 = 27
	t.check(m.quote(5, A.SPEAR) == 27, "standard price 27 (got %d)" % m.quote(5, A.SPEAR))
	h.grade = 1
	t.check(m.quote(5, A.SPEAR) == 31, "fine premium 15%% -> 31 (got %d)" % m.quote(5, A.SPEAR))
	h.grade = 0
	t.check(m.material_cost(A.SPEAR) == 20 and m.material_cost(A.ARROWS) == 1, "material cost = inputs / n")
	t.check(m.material_cost(A.MUSKET) == -1 and m.quote(5, A.MUSKET) == -1, "musket locked")
	h.techs["muskets"] = true
	t.check(m.material_cost(A.MUSKET) == 40, "musket unlocked: 3 x 10 + 1 x 10")
	t.check(m.quote(5, A.MUSKET) == -1, "a smithy has no musket recipe")
	# busy margin: two accepted offers -> margin 3000, +250 x 2 open deals -> 3500 -> 23 x 13500 / 10000 = 31
	h.gaps[A.SPEAR] = 15
	m.maker_review(5)
	t.check(m.offers_n() == 1 and m.accept(m.offers_view()[0]["id"]), "first offer accepted")
	h.gaps[A.SPEAR] = 30
	m.maker_review(5)
	t.check(m.offers_n() == 1 and m.accept(m.offers_view()[0]["id"]), "second offer accepted")
	t.check(m.maker_view(5)["margin_bp"] == 3000 and m.quote(5, A.SPEAR) == 31, "busy margin (got %d)" % m.quote(5, A.SPEAR))

func test_arms_market_want_list(t) -> void:
	var h := _host()
	var m = _mk(h)
	h.techs["muskets"] = true
	h.gaps[A.SPEAR] = 4
	h.arms.add(A.SPEAR, 0, 1)
	h.arms.queue_add(A.ARROWS, 5, 20)
	var w: PackedInt32Array = m.want_list()
	t.check(w[A.SPEAR] == 3 and w[A.ARROWS] == 20 and w[A.MUSKET] == 0, "gaps + keep-N - stock")
	t.check(m.post(A.MUSKET, 3, 2) > 0, "post musket")
	w = m.want_list()
	t.check(w[A.MUSKET] == 3, "open request counts")
	m.maker_review(5)        # offers the most wanted item it can make: arrows (20 > 3)
	var o: Dictionary = m.offers_view()[0]
	t.check(o["item"] == A.ARROWS and o["count"] == 20, "offer = most wanted, capped by want")
	m.accept(o["id"])
	w = m.want_list()
	t.check(w[A.ARROWS] == 0 and w[A.SPEAR] == 3, "incoming deals subtract")

# --- the full offer life ------------------------------------------------------------------------------------------

func test_arms_market_offer_to_delivery(t) -> void:
	var h := _host()
	var m = _mk(h)
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	t.check(m.offers_n() == 1 and h.news.size() == 1, "one offer + news line")
	var o: Dictionary = m.offers_view()[0]
	# unit = ceil(600 x 18000 / 12600) = 858; ready = 4 x 858 + cart 300 + 6 x 10
	t.check(o["item"] == A.SPEAR and o["count"] == 4 and o["price_each"] == 27 and o["ready_tick"] == 3792 and o["hid"] == 7,
		"offer terms %s" % str(o))
	m.maker_review(5)
	t.check(m.offers_n() == 1, "one open offer per maker")
	t.check(m.accept(o["id"]) and m.offers_n() == 0 and m.deals_n() == 1, "accept -> deal")
	t.check(not m.accept(o["id"]), "accept twice refused")
	t.check(m.maker_view(5)["margin_bp"] == 2500, "accept raises margin")
	t.check(m.next_job(5) == A.SPEAR and m.next_job(6) == -1, "next_job")
	t.check(m.made(5, A.SPEAR, 1, 3) == 3, "3 fine")
	t.check(m.made(5, A.SPEAR, 0, 2) == 1, "1 standard into the deal, 1 surplus held")
	var d: Dictionary = m.deals_view()[0]
	t.check(d["state"] == MarketScr.HELD and d["made"] == 4 and d["by_grade"] == [1, 3, 0], "deal held, mixed grades")
	t.check(m.maker_view(5)["held"] == [1, 0, 0] and m.next_job(5) == -1, "surplus held")
	h.wants[7] = [1]
	h.stock[1] = 5
	h.stock[2] = 100
	_run(m, h, 15)
	d = m.deals_view()[0]
	t.check(d["state"] == MarketScr.CART and d["cart_tick"] == 375 and h.transfers.is_empty(), "on the cart, arrives at 375, pays on arrival")
	_run(m, h, 374)
	t.check(m.deals_n() == 1 and h.arms.total(A.SPEAR) == 0, "not before arrival")
	_run(m, h, 375)
	# pay 1 x 27 + 3 x min(27, 31) = 108: wants first (5 x res1 = 50), then food (5 x 10), credit 8
	t.check(m.deals_n() == 0 and h.arms.total(A.SPEAR) == 4 and h.arms.count(A.SPEAR, 1) == 3, "delivered at grades")
	t.check(h.stock[1] == 0 and h.stock[2] == 95 and h.transfers.size() == 2, "barter: wants first, then food %s" % str(h.transfers))
	var mv: Dictionary = m.maker_view(5)
	t.check(mv["credit"] == 8 and mv["on_time"] == 1 and mv["late"] == 0 and mv["idle_since"] == 375, "credit / record / idle")
	# held surplus re-offered first at the minimum margin: 23 x 10500 / 10000 = 24, ready when the cart arrives
	h.gaps[A.SPEAR] = 0
	m.maker_review(5)
	o = m.offers_view()[0]
	t.check(o["held"] and o["count"] == 1 and o["price_each"] == 24 and o["ready_tick"] == 375 + 360, "held re-offer %s" % str(o))
	t.check(m.accept(o["id"]), "accept held offer")
	d = m.deals_view()[0]
	t.check(d["state"] == MarketScr.HELD and d["made"] == 1 and m.maker_view(5)["held"] == [0, 0, 0], "held offer -> held deal")

func test_arms_market_decline_expiry_idle(t) -> void:
	var h := _host()
	var m = _mk(h)
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	t.check(m.decline(m.offers_view()[0]["id"]) and m.offers_n() == 0, "decline")
	t.check(m.maker_view(5)["margin_bp"] == 1500, "decline lowers margin")
	h.now = DAY / 2 - 1
	m.maker_review(5)
	t.check(m.offers_n() == 0, "cooldown: no offer")
	h.now = DAY / 2
	m.maker_review(5)
	t.check(m.offers_n() == 1, "offer after the cooldown")
	_run(m, h, DAY + 15)
	t.check(m.maker_view(5)["margin_bp"] == 1000, "a full idle day lowers margin")
	_run(m, h, DAY / 2 + 2 * DAY + 30)
	t.check(m.offers_n() == 0, "offer expired after 2 days")
	t.check(m.maker_view(5)["margin_bp"] == MarketScr.MARGIN_MIN, "expiry + idle, clamped at the minimum")
	# nothing wanted: an idle shop offers the ammo the army burns most
	h.gaps[A.SPEAR] = 0
	h.burn[A.ARROWS] = 5
	h.now = 3 * DAY - 1
	m.maker_review(5)
	t.check(m.offers_n() == 0, "idle less than a day since the last idle penalty: no ammo offer")
	h.now = 3 * DAY
	m.maker_review(5)
	t.check(m.offers_n() == 1 and m.offers_view()[0]["item"] == A.ARROWS and m.offers_view()[0]["grade"] == 0, "idle ammo offer")

# --- requests ---------------------------------------------------------------------------------------------------

func _four_smiths(h) -> void:
	for i in 4:
		h.owner[101 + i] = 201 + i
		h.kind[101 + i] = "smithy"
		h.staff[101 + i] = i + 1

func test_arms_market_bids_and_pick(t) -> void:
	var h := _host()
	var m = _mk(h)
	_four_smiths(h)
	var rid: int = m.post(A.SPEAR, 3, 1, 0, true)
	t.check(rid > 0 and m.requests_n() == 1, "post")
	for i in [3, 2, 1, 0]:
		m.maker_review(101 + i)
	m.maker_review(101)
	var r: Dictionary = m.requests_view()[0]
	var bids: Array = r["bids"]
	# staff 1..4 -> cost 21 / 23 / 25 / 27 -> 25 / 27 / 30 / 32; the 4th bid (32) is pushed out
	t.check(bids.size() == 3 and bids[0]["bid"] == 101 and bids[1]["bid"] == 102 and bids[2]["bid"] == 103, "3 best bids, view order %s" % str(bids))
	t.check(bids[0]["price_each"] == 25 and bids[2]["price_each"] == 30 and r["window_open"] and r["public"].is_empty(), "bid prices")
	t.check(m.can_pick(rid, 0) and not m.can_pick(rid, 3) and not m.can_pick(rid, -1), "can_pick")
	_run(m, h, DAY + 15)
	t.check(m.requests_n() == 0 and m.deals_n() == 1, "auto pick at window close")
	var d: Dictionary = m.deals_view()[0]
	t.check(d["bid"] == 101 and d["price_each"] == 25 and d["count"] == 3, "cheapest on-time bid won")
	t.check(m.maker_view(101)["margin_bp"] == 2500, "winner +500")
	# 102 and 103 lost (-500) and sat idle a day (-500); 104's bid was pushed out (idle only)
	t.check(m.maker_view(102)["margin_bp"] == 1000 and m.maker_view(104)["margin_bp"] == 1500, "losers -500")
	# the public row wins when it is cheaper (material cost 20) and on time
	h.pub_ready = h.now + 100
	var rid2: int = m.post(A.SPEAR, 2, 3, 0, true)
	m.maker_review(102)
	t.check(m.requests_view()[0]["bids"].size() == 1 and m.requests_view()[0]["public"]["cost_each"] == 20, "public row shown")
	_run(m, h, h.now + DAY + 30)
	t.check(not m.request_open(rid2) and h.arms.qn == 1 and h.arms.q[0] == A.SPEAR and h.arms.q[1] == 2, "public pick -> order queue")
	# manual pick of a bid, auto off
	var rid3: int = m.post(A.ARROWS, 10, 4, 0, false)
	m.maker_review(103)
	t.check(m.set_auto(rid3, false) and m.pick(rid3, 0) and m.deals_n() == 2, "manual pick")
	t.check(not m.pick(rid3, 0), "picked request is gone")

func test_arms_market_miss_and_demand(t) -> void:
	var h := _host()
	var m = _mk(h)
	h.techs["muskets"] = true
	var rid: int = m.post(A.MUSKET, 2, 2, 0, true)
	_run(m, h, DAY + 15)
	var r: Dictionary = m.requests_view()[0]
	t.check(not r["window_open"] and r["reason"] == MarketScr.MISS_NO_MAKER and r["bids"].is_empty(), "no maker")
	# missed 2 x 40 = 80, plus half the want list (2 muskets x 40 / 2)
	t.check(m.demand_vp("arsenal") == 120, "demand_vp arsenal (got %d)" % m.demand_vp("arsenal"))
	t.check(m.demand_vp("smithy") == 0, "smithy can't make muskets")
	_run(m, h, 3 * DAY + 15)
	t.check(not m.request_open(rid), "request removed after its latest day")
	t.check(m.demand_vp("arsenal") == 80, "miss still counts inside 2 days")
	_run(m, h, 4 * DAY)
	t.check(m.demand_vp("arsenal") == 0 and m.is_empty(), "miss pruned after 2 days; market empty again")
	t.check(m.post(A.SPEAR, 1, 5) == 1, "ids restart at 1 when the market is empty")
	# too slow: a very slow shop can't make the latest day
	m.cancel(1)
	h.speed[5] = 100
	var rid2: int = m.post(A.SPEAR, 50, 5, 0, true)
	m.maker_review(5)
	_run(m, h, h.now + DAY + 30)
	t.check(m.requests_view()[0]["reason"] == MarketScr.MISS_TOO_SLOW and m.request_open(rid2), "too slow")
	t.check(m.demand_vp("smithy") > 0, "too slow counts as demand")
	h.speed[5] = 10000
	var rid3: int = m.post(A.SPEAR, 1, 8, 5, true)
	_run(m, h, h.now + DAY + 30)
	t.check(m.requests_view().back()["reason"] == MarketScr.MISS_PRICE and m.request_open(rid3), "max price too low")

# --- payment -------------------------------------------------------------------------------------------------------

func _deal_of_4(m, h) -> void:
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	m.accept(m.offers_view()[0]["id"])
	h.gaps[A.SPEAR] = 0

func test_arms_market_late_pay(t) -> void:
	var h := _host()
	var m = _mk(h)
	_deal_of_4(m, h)
	t.check(m.deals_view()[0]["due_day"] == 0, "due the day it is ready")
	h.stock[2] = 100
	h.now = 20000
	m.made(5, A.SPEAR, 0, 4)
	_run(m, h, 20385)
	# 4 x 27 = 108 x 75 % = 81: 8 food, credit 1
	t.check(m.deals_n() == 0 and h.stock[2] == 92 and m.maker_view(5)["late"] == 1 and m.maker_view(5)["credit"] == 1, "late: 25 % less")

func test_arms_market_pay_wait(t) -> void:
	var h := _host()
	var m = _mk(h)
	_deal_of_4(m, h)
	h.now = 15000
	m.made(5, A.SPEAR, 0, 4)
	_run(m, h, 30015)
	var d: Dictionary = m.deals_view()[0]
	t.check(d["state"] == MarketScr.HELD and d["waiting_pay"] and d["short"] == 108, "can't pay: waits %s" % str(d))
	h.stock[2] = 100
	_run(m, h, 30045)
	d = m.deals_view()[0]
	t.check(d["state"] == MarketScr.CART and not d["late"], "pays, departs; the wait doesn't count as late")
	_run(m, h, 30405)
	t.check(m.deals_n() == 0 and m.maker_view(5)["on_time"] == 1 and h.arms.total(A.SPEAR) == 4, "on time")

func test_arms_market_money(t) -> void:
	var h := _host()
	var m = _mk(h)
	h.money = true
	h.treasury = 1000
	_deal_of_4(m, h)
	t.check(m.deals_view()[0]["cur"] == 1, "money deal")
	m.made(5, A.SPEAR, 0, 4)
	_run(m, h, 15)
	t.check(h.paid.is_empty() and m.deals_view()[0]["state"] == MarketScr.CART, "departs; pays on arrival")
	_run(m, h, 375)
	t.check(h.paid == [[5, 7, 108]] and h.treasury == 892 and m.deals_n() == 0, "paid from the treasury %s" % str(h.paid))
	# a vp deal paid after the charter converts at the charter rate (x2 here)
	var h2 := _host()
	var m2 = _mk(h2)
	_deal_of_4(m2, h2)
	m2.made(5, A.SPEAR, 0, 4)
	h2.money = true
	h2.treasury = 100
	_run(m2, h2, 45)
	t.check(m2.deals_view()[0]["waiting_pay"] and m2.deals_view()[0]["short"] == 116, "treasury short: waits")
	h2.treasury = 1000
	_run(m2, h2, 434)
	t.check(h2.paid.is_empty() and m2.deals_view()[0]["state"] == MarketScr.CART, "left at 75 once payable, arrives 435")
	_run(m2, h2, 435)
	t.check(h2.paid == [[5, 7, 216]], "vp deal converted %s" % str(h2.paid))

# --- cancel / loot ---------------------------------------------------------------------------------------------------

func test_arms_market_cancel_deal(t) -> void:
	var h := _host()
	var m = _mk(h)
	_deal_of_4(m, h)
	var id: int = m.deals_view()[0]["id"]
	t.check(m.can_cancel_deal(id) and m.cancel_deal(id) and m.deals_n() == 0, "free before work starts")
	_deal_of_4(m, h)
	id = m.deals_view()[0]["id"]
	m.made(5, A.SPEAR, 0, 2)
	t.check(not m.can_cancel_deal(id), "started and not late: no")
	h.now = DAY - 1 + 2 * DAY
	t.check(not m.can_cancel_deal(id), "exactly 2 days late: no")
	h.now += 1
	t.check(m.cancel_deal(id) and m.maker_view(5)["held"] == [2, 0, 0], "2 days late: cancel; made units become held stock")
	m.maker_review(5)
	t.check(m.offers_view()[0]["held"] and m.offers_view()[0]["count"] == 2, "held stock re-offered")

func test_arms_market_loot(t) -> void:
	var h := _host()
	var m = _mk(h)
	_deal_of_4(m, h)
	m.made(5, A.SPEAR, 1, 2)
	m.made(5, A.SPEAR, 0, 3)
	var got: Array = m.loot(5)
	t.check(got == [[A.SPEAR, 0, 1], [A.SPEAR, 0, 2], [A.SPEAR, 1, 2]], "held + made units %s" % str(got))
	var d: Dictionary = m.deals_view()[0]
	t.check(d["state"] == MarketScr.MAKING and d["made"] == 0 and m.next_job(5) == A.SPEAR, "deal back to making")
	t.check(m.loot(5).is_empty(), "nothing left")

func test_arms_market_remove_maker(t) -> void:
	var h := _host()
	var m = _mk(h)
	_deal_of_4(m, h)
	m.made(5, A.SPEAR, 0, 4)
	h.stock[2] = 100
	_run(m, h, 45)
	h.gaps[A.SPEAR] = 6
	m.maker_review(5)
	m.accept(m.offers_view()[0]["id"])
	h.owner[5] = -1
	_run(m, h, 405)
	t.check(m.makers_n() == 0 and m.deals_n() == 0 and h.arms.total(A.SPEAR) == 4, "family gone: cart still arrives, other deals cancelled")

# --- save / determinism / perf -------------------------------------------------------------------------------------

## A busy market: a deal on the cart, an open offer, a request with bids. Same calls -> same state.
static func _scenario(m, h) -> void:
	h.techs["muskets"] = true
	h.owner[6] = 8
	h.kind[6] = "smithy"
	h.owner[9] = 9
	h.kind[9] = "arsenal"
	h.staff[6] = 1
	h.stock[2] = 200
	h.wants[7] = [1, 0]
	h.stock[1] = 3
	h.gaps[A.SPEAR] = 4
	m.maker_review(5)
	m.accept(m.offers_view()[0]["id"])
	m.made(5, A.SPEAR, 1, 4)
	_run(m, h, 45)
	h.gaps[A.MUSKET] = 2
	m.maker_review(9)
	m.post(A.ARROWS, 30, 1, 0, true)
	m.maker_review(6)
	m.maker_review(5)

static func _continue(m, h) -> void:
	_run(m, h, 9000)
	m.maker_review(6)
	m.maker_review(9)
	_run(m, h, 20000)
	m.made(5, A.ARROWS, 0, 30)       # whoever won the arrows request fills it; the other holds stock
	m.made(6, A.ARROWS, 0, 30)
	m.maker_review(5)
	_run(m, h, 40000)

func test_arms_market_save_round_trip(t) -> void:
	var h1 := _host()
	var m1 = _mk(h1)
	_scenario(m1, h1)
	t.check(m1.offers_n() >= 1 and m1.requests_n() == 1 and m1.requests_view()[0]["bids"].size() == 2, "busy: offers, request with 2 bids")
	t.check(m1.deals_view()[0]["state"] == MarketScr.CART, "a deal on the cart")
	var sv: Dictionary = m1.to_save()
	var c_p: PackedInt32Array = m1.canonical()
	t.check(_no_floats(sv) and sv.has("v"), "save is ints")
	var h2 := _host()
	var m2 = _mk(h2)
	_scenario(m2, h2)
	var m3 = _mk(h2)
	m3.from_save(JSON.parse_string(JSON.stringify(m2.to_save())))
	t.check(m3.canonical() == m1.canonical() and not m1.canonical().is_empty(), "round trip through JSON: same canonical")
	t.check(m3.to_save() == m2.to_save(), "same save")
	m2 = null
	_continue(m1, h1)
	_continue(m3, h2)
	t.check(m3.canonical() == m1.canonical() and h1.news == h2.news, "same future after load")
	t.check(h1.arms.canonical() == h2.arms.canonical() and h1.stock == h2.stock, "same deliveries and payments")
	t.check(h1.arms.total(A.SPEAR) == 4 and h1.arms.total(A.ARROWS) == 30, "spears and arrows delivered")
	# a save from a later build with an extra deal column loads its known columns
	var wide: Dictionary = JSON.parse_string(JSON.stringify(sv))
	var dc: int = int(wide["dc"])
	var rows: Array = []
	for i in int(wide["d"].size()) / dc:
		rows.append_array(wide["d"].slice(i * dc, i * dc + dc))
		rows.append(77)
	wide["d"] = rows
	wide["dc"] = dc + 1
	var m4 = _mk(h1)
	m4.from_save(wide)
	t.check(m4.canonical() == c_p and m4.deals_n() == 1, "extra column ignored")

func test_arms_market_two_runs(t) -> void:
	var out: Array = []
	for run in 2:
		var h := _host()
		var m = _mk(h)
		_scenario(m, h)
		_continue(m, h)
		out.append([m.canonical(), h.news, h.transfers, h.arms.canonical()])
	t.check(out[0] == out[1], "two runs, same canonical / news / payments / armoury")

func test_arms_market_perf(t) -> void:
	var h := Host.new()
	var m = _mk(h)
	h.gaps[A.SPEAR] = 2000
	h.gaps[A.ARROWS] = 2000
	h.inputs = true
	for i in 20:
		h.owner[100 + i] = 300 + i
		h.kind[100 + i] = "smithy"
	# deals through picked requests (one per loop; margins move so winners rotate), offers from the want list
	var guard := 0
	while m.deals_n() < MarketScr.DEALS_MAX and guard < 200:
		guard += 1
		var rid: int = m.post(A.SPEAR, 2, 10, 0, false)
		for i in 20:
			m.maker_review(100 + i)
		m.pick(rid, 0)
		m.cancel(rid)
	for k in 8:
		m.post(A.SPEAR if k % 2 == 0 else A.ARROWS, 5 + k, 10, 0, false)
	for i in 20:
		m.maker_review(100 + i)
	t.check(m.deals_n() == MarketScr.DEALS_MAX and m.requests_n() == 8 and m.offers_n() >= 1 and m.bids_n() >= 8,
		"busy market: makers %d offers %d requests %d bids %d deals %d" % [m.makers_n(), m.offers_n(), m.requests_n(), m.bids_n(), m.deals_n()])
	var n := 0
	var t0 := Time.get_ticks_usec()
	var tt := 15
	while tt < 15 + 400 * MarketScr.SLOW_TICKS:
		h.now = tt
		m.slow_tick(tt)
		tt += MarketScr.SLOW_TICKS
		n += 1
	var busy := (Time.get_ticks_usec() - t0) / n
	t0 = Time.get_ticks_usec()
	for k in 10000:
		m.slow_tick(16 + k * 30)       # off-phase calls: one modulo
	var off := (Time.get_ticks_usec() - t0) * 1000 / 10000
	var e = _mk(h)
	t0 = Time.get_ticks_usec()
	for k in 10000:
		e.slow_tick(15 + k * 30)       # empty market on phase
	var empty := (Time.get_ticks_usec() - t0) * 1000 / 10000
	t0 = Time.get_ticks_usec()
	for i in 20:
		m.maker_review(100 + i)
	var rev := (Time.get_ticks_usec() - t0) / 20
	print("  arms_market perf: busy slow_tick %d us (every 30 ticks; makers %d offers %d requests %d bids %d deals %d), maker_review %d us, off-phase %d ns, empty %d ns"
		% [busy, m.makers_n(), m.offers_n(), m.requests_n(), m.bids_n(), m.deals_n(), rev, off, empty])
	t.check(m.deals_n() == MarketScr.DEALS_MAX, "still busy after timing")
