extends RefCounted
## Lane CIT-LAND: the market day clearing (sim/citizens/barter.gd, CITIZENS_CONTRACT.md section 5). Pure: no host.
## Guarantees checked on every clearing: per good the deltas sum to 0; nobody gives more than it offered or gets more
## than it wanted; per participant |value in - value out| <= the largest market_vp of a good it traded.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")
const Barter = preload("res://sim/citizens/barter.gd")

const RES := DefsCit.RES
const MAX_STEPS := Barter.MAX_STEPS     # passes, then sliced settle steps (barter.gd)

var steps_used := 0

func _zeros(n: int) -> PackedInt64Array:
	var a := PackedInt64Array()
	a.resize(n * RES)
	a.fill(0)
	return a

func _ids(list: Array) -> PackedInt32Array:
	var a := PackedInt32Array()
	for v in list:
		a.append(int(v))
	return a

## Runs a whole day; steps_used = step() calls until it returned true.
func _run(ids: PackedInt32Array, offer: PackedInt64Array, want: PackedInt64Array):
	var b = Barter.new()
	b.begin(3, ids, offer, want, _zeros(ids.size()))
	steps_used = 0
	while steps_used < 10000:
		steps_used += 1
		if b.step():
			break
	return b

## "" when every guarantee holds, else what broke.
func _verify(b, n: int, offer: PackedInt64Array, want: PackedInt64Array) -> String:
	var d: PackedInt64Array = b.delta()
	var vp: PackedInt64Array = b.market_vp()
	if d.size() != n * RES or vp.size() != RES:
		return "sizes %d %d" % [d.size(), vp.size()]
	for r in RES:
		var sum := 0
		for i in n:
			sum += d[i * RES + r]
		if sum != 0:
			return "good %d sums to %d" % [r, sum]
	for i in n:
		var bal := 0
		var mx := 0
		for r in RES:
			var k := i * RES + r
			var dv: int = d[k]
			if dv < 0 and -dv > offer[k]:
				return "p%d gives %d of good %d, offered %d" % [i, -dv, r, offer[k]]
			if dv > 0 and dv > want[k]:
				return "p%d gets %d of good %d, wanted %d" % [i, dv, r, want[k]]
			bal += dv * vp[r]
			if dv != 0:
				mx = maxi(mx, vp[r])
		if absi(bal) > mx:
			return "p%d value off by %d (largest traded vp %d)" % [i, bal, mx]
	return ""

## Returns the array with one cell set (packed arrays are values: callers assign the result back).
func _put_at(a: PackedInt64Array, i: int, r: int, v: int) -> PackedInt64Array:
	a[i * RES + r] = v
	return a

func test_citizens_barter_simple_swap(t) -> void:
	var offer := _zeros(2)
	var want := _zeros(2)
	offer = _put_at(offer, 0, Defs.Res.LOGS, 10)
	want = _put_at(want, 0, Defs.Res.FOOD, 10)
	offer = _put_at(offer, 1, Defs.Res.FOOD, 10)
	want = _put_at(want, 1, Defs.Res.LOGS, 10)
	var b = _run(_ids([4, 9]), offer, want)
	var d: PackedInt64Array = b.delta()
	t.check(_verify(b, 2, offer, want) == "", "simple swap guarantees: %s" % _verify(b, 2, offer, want))
	t.check(d[Defs.Res.LOGS] == -10 and d[Defs.Res.FOOD] == 10 and d[RES + Defs.Res.LOGS] == 10
		and d[RES + Defs.Res.FOOD] == -10, "a full 10-for-10 swap: %s" % [d])
	var vp: PackedInt64Array = b.market_vp()
	t.check(vp[Defs.Res.LOGS] == int(DefsCit.BASE_VP[Defs.Res.LOGS]), "balanced good at base value: %d" % vp[Defs.Res.LOGS])
	t.check(not b.busy(), "not busy after the day")
	t.check(b.shortage().is_empty() and b.news() == "", "no shortage: %s" % [b.shortage()])

func test_citizens_barter_prices_zero_offer_and_want(t) -> void:
	var offer := _zeros(2)
	var want := _zeros(2)
	want = _put_at(want, 0, Defs.Res.FOOD, 5)        # food wanted, nobody offers
	offer = _put_at(offer, 1, Defs.Res.STONE, 7)      # stone offered, nobody wants
	var b = _run(_ids([1, 2]), offer, want)
	var vp: PackedInt64Array = b.market_vp()
	t.check(vp[Defs.Res.FOOD] == int(DefsCit.BASE_VP[Defs.Res.FOOD]) * DefsCit.MARKET_MAX_BP / DefsCit.BP,
		"offered 0 -> max price: %d" % vp[Defs.Res.FOOD])
	t.check(vp[Defs.Res.STONE] == int(DefsCit.BASE_VP[Defs.Res.STONE]) * DefsCit.MARKET_MIN_BP / DefsCit.BP,
		"wanted 0 -> min price: %d" % vp[Defs.Res.STONE])
	var d: PackedInt64Array = b.delta()
	var moved := 0
	for v in d:
		moved += absi(v)
	t.check(moved == 0, "nothing trades: %s" % [d])
	t.check(_verify(b, 2, offer, want) == "", _verify(b, 2, offer, want))
	var sh: Array = b.shortage()
	t.check(sh.size() == 1 and int(sh[0][0]) == Defs.Res.FOOD and int(sh[0][1]) == 5 and int(sh[0][2]) == 0,
		"food short: %s" % [sh])

func test_citizens_barter_shortage_order_and_news(t) -> void:
	var offer := _zeros(3)
	var want := _zeros(3)
	want = _put_at(want, 0, Defs.Res.LOGS, 80)
	offer = _put_at(offer, 1, Defs.Res.LOGS, 30)
	want = _put_at(want, 1, Defs.Res.FOOD, 40)       # deficit 40
	want = _put_at(want, 2, Defs.Res.STONE, 50)      # deficit 50, ties with logs (80 - 30): logs (lower r) first
	offer = _put_at(offer, 0, Defs.Res.PLANKS, 60)
	var b = _run(_ids([1, 2, 3]), offer, want)
	var sh: Array = b.shortage()
	var order: Array = []
	for e in sh:
		order.append(int(e[0]))
	t.check(order == [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.FOOD], "largest deficit first, ties lower r: %s" % [sh])
	t.check(b.news().begins_with("Family market: logs short (families wanted 80, offered 30)"), "news: %s" % b.news())
	t.check(_verify(b, 3, offer, want) == "", _verify(b, 3, offer, want))

func test_citizens_barter_stall_participant(t) -> void:
	# The public stall (id 0) sells food and buys logs; two families sell logs and want food and planks.
	var offer := _zeros(3)
	var want := _zeros(3)
	offer = _put_at(offer, 0, Defs.Res.FOOD, 50)
	want = _put_at(want, 0, Defs.Res.LOGS, 40)
	offer = _put_at(offer, 1, Defs.Res.LOGS, 25)
	want = _put_at(want, 1, Defs.Res.FOOD, 30)
	offer = _put_at(offer, 2, Defs.Res.LOGS, 25)
	want = _put_at(want, 2, Defs.Res.FOOD, 10)
	want = _put_at(want, 2, Defs.Res.PLANKS, 10)
	var b = _run(_ids([0, 5, 6]), offer, want)
	t.check(_verify(b, 3, offer, want) == "", "stall guarantees: %s" % _verify(b, 3, offer, want))
	var d: PackedInt64Array = b.delta()
	t.check(d[Defs.Res.FOOD] < 0 and d[Defs.Res.LOGS] > 0, "the stall traded food for logs: %s" % [d])

func test_citizens_barter_own_offer_and_want_net(t) -> void:
	var offer := _zeros(2)
	var want := _zeros(2)
	offer = _put_at(offer, 0, Defs.Res.LOGS, 10)
	want = _put_at(want, 0, Defs.Res.LOGS, 4)        # nets to an offer of 6
	want = _put_at(want, 0, Defs.Res.STONE, 20)
	offer = _put_at(offer, 1, Defs.Res.STONE, 20)
	want = _put_at(want, 1, Defs.Res.LOGS, 20)
	var b = _run(_ids([1, 2]), offer, want)
	var d: PackedInt64Array = b.delta()
	t.check(d[Defs.Res.LOGS] >= -6, "gives at most its net offer: %d" % d[Defs.Res.LOGS])
	t.check(_verify(b, 2, offer, want) == "", _verify(b, 2, offer, want))

func test_citizens_barter_determinism_and_slicing(t) -> void:
	var n := 6
	var offer := _zeros(n)
	var want := _zeros(n)
	for i in n:
		for r in RES:
			var h := DefsCit.hash3(77, i, r)
			if h % 3 == 0:
				offer[i * RES + r] = h % 41
			elif h % 3 == 1:
				want[i * RES + r] = (h / 3) % 41
	var b1 = _run(_ids([0, 1, 2, 3, 4, 5]), offer, want)
	var s1 := steps_used
	var b2 = _run(_ids([0, 1, 2, 3, 4, 5]), offer, want)
	t.check(b1.delta() == b2.delta() and b1.market_vp() == b2.market_vp(), "same inputs, same day")
	t.check(s1 <= MAX_STEPS, "steps %d <= %d" % [s1, MAX_STEPS])
	t.check(s1 >= RES * DefsCit.MARKET_PASSES, "one good per step: %d steps" % s1)
	t.check(b1.step() == true and not b1.busy(), "cleared stays cleared")
	t.check(_verify(b1, n, offer, want) == "", _verify(b1, n, offer, want))

func test_citizens_barter_save_mid_day(t) -> void:
	var n := 5
	var offer := _zeros(n)
	var want := _zeros(n)
	for i in n:
		for r in RES:
			var h := DefsCit.hash3(4242, i, r)
			if h % 2 == 0:
				offer[i * RES + r] = h % 30
			else:
				want[i * RES + r] = (h / 2) % 30
	var ids := _ids([0, 2, 4, 6, 8])
	var whole = _run(ids, offer, want)
	var b = Barter.new()
	b.begin(3, ids, offer, want, _zeros(n))
	for k in 7:
		b.step()
	var saved: Dictionary = JSON.parse_string(JSON.stringify(b.to_save()))
	var c = Barter.new()
	c.from_save(saved)
	var guard := 0
	while not c.step() and guard < 1000:
		guard += 1
	t.check(c.delta() == whole.delta(), "a day saved after 7 steps ends the same")
	t.check(c.canonical() == whole.canonical(), "canonical matches after the round trip")

func test_citizens_barter_property_200(t) -> void:
	var bad: Array = []
	var worst_steps := 0
	var traded := 0
	for c in 200:
		var n := 1 + DefsCit.hash3(9001, c, 0) % 8
		var offer := _zeros(n)
		var want := _zeros(n)
		var ids := PackedInt32Array()
		var next_id := DefsCit.hash3(9001, c, 1) % 2     # half the cases start with the stall (id 0)
		for i in n:
			ids.append(next_id)
			next_id += 1 + DefsCit.hash3(9001, c, 2 + i) % 3
			for r in RES:
				var h := DefsCit.hash3(c * 31 + i, r, 7)
				var amt := h % 60
				if h % 5 == 0:
					offer[i * RES + r] = amt
				elif h % 5 == 1:
					want[i * RES + r] = amt
				elif h % 5 == 2:
					offer[i * RES + r] = amt
					want[i * RES + r] = (h / 7) % 60
		var b = _run(ids, offer, want)
		worst_steps = maxi(worst_steps, steps_used)
		var e := _verify(b, n, offer, want)
		if e != "" and bad.size() < 5:
			bad.append("case %d: %s" % [c, e])
		var d: PackedInt64Array = b.delta()
		for v in d:
			traded += absi(v)
	t.check(bad.is_empty(), "200 random days keep every guarantee: %s" % [bad])
	t.check(worst_steps <= MAX_STEPS, "worst steps %d <= %d" % [worst_steps, MAX_STEPS])
	t.check(traded > 0, "the random days trade something: %d units moved" % traded)

# --- Lane left-fix: saves from before v0.2.1 (15 goods), v0.2.4 (22) -------------------------------------------------

## A flat rows * RES array as a build with `wide` goods wrote it.
static func _narrow(a: Array, wide: int) -> Array:
	var out: Array = []
	for i in a.size() / RES:
		for r in wide:
			out.append(a[i * RES + r])
	return out

func test_barter_old_saves_keep_their_rows(t) -> void:
	for wide: int in [15, 22, RES]:
		for rows: int in [1, 2, 16]:
			var a: Array = []
			for i in rows * RES:
				a.append(i + 1 if i % RES < wide else 0)
			t.check(DefsCit.restride(_narrow(a, wide), rows) == a, "%d goods, %d rows: every number at its place" % [wide, rows])

## A whole town of families saved by v0.1.x: each family owns after the load what it owned before.
func test_barter_old_town_families_keep_their_goods(t) -> void:
	var SaveSystem = preload("res://sim/save_system.gd")
	var Sim = preload("res://sim/sim.gd")
	var s = preload("res://tests/test_words_1222.gd")._town(true)
	var c = s.colony
	var hh = c.cit_host.cit.hh
	var hids: Array = Array(c.cit.household_ids())
	t.check(hids.size() >= 2, "a town with families: %d" % hids.size())
	for i in hids.size():
		for r: int in [Defs.Res.LOGS, Defs.Res.STONE]:
			hh.add_claim(int(hids[i]), r, 10 * (i + 1) + r)
			c.stock[r] = int(c.stock[r]) + 10 * (i + 1) + r
	var d: Dictionary = SaveSystem.to_save_copy(s, 1)
	var now = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_text(d), now) == "", "today's save loads")
	for wide: int in [15, 22]:
		var o: Dictionary = d.duplicate(true)
		var cit: Dictionary = o.sim.citizens
		var rows: int = (cit.mk_ids as Array).size()
		cit.hh["claims"] = _narrow(cit.hh.claims, wide)
		cit.hh["carry"] = _narrow(cit.hh.carry, wide)
		t.check((cit.hh.claims as Array).size() == int(cit.hh.cap) * wide, "the old layout: %d goods a family" % wide)
		for k: String in ["mk_offer", "mk_want", "mk_value", "mk_escrow"]:
			cit[k] = _narrow(cit[k], wide) if rows > 0 else cit[k]
		var s2 = Sim.new()
		var e: String = SaveSystem.from_json(SaveSystem.to_text(o), s2)
		t.check(e == "", "a town of %d goods loads: '%s'" % [wide, e])
		if e != "":
			continue
		var bad: Array = []
		for hid in hids:
			for r in wide:
				var was: int = now.colony.cit.hh.claims[int(hid) * RES + r]
				var got: int = s2.colony.cit.hh.claims[int(hid) * RES + r]
				if was != got and bad.size() < 4:
					bad.append([hid, r, was, got])
		t.check(bad.is_empty(), "%d goods: each family has its own goods [family, good, had, has]: %s" % [wide, bad])
