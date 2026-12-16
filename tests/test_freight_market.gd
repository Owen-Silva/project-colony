extends RefCounted
## Freight round 1 (lane v023-freight1): freight is good DE.FREIGHT (the 22nd good), sold only as line slots of
## DE.FREIGHT_SLOT crates at one national daily price per player with a hard cost floor. Covers: stock paths refuse it,
## slot rounding, unmet demand raises the price, idle slots lower it (never under the floor), a line's quote never
## beats the national price, the quote holds while nobody trades freight, and the forward-only save upgrade of a
## chartered pre-freight (21-good) save, built here from a fresh charter (never one of Owen's saves).
## Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Market = preload("res://sim/econ/market.gd")

const H := 24

func _new_econ(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	return [e, host, why]

func _run_day(e, host) -> void:
	for i in H:
		e.hour(host)

func test_freight_market_tables_and_refusals(t) -> void:
	t.check(DE.G_V2 == 22 and DE.G >= DE.G_V2 and DE.FREIGHT == 21 and DE.GOOD_IDS[DE.FREIGHT] == "freight", "freight is the 22nd good")
	t.check(DE.GOOD_IDS[DE.G_V1 - 1] == "leisure" and DE.GOOD_IDS[DE.G_V1 - 2] == "retail", "appended after retail and leisure")
	t.check(DE.GOOD_SERVICE[DE.FREIGHT] and int(DE.GOOD_CHAIN[DE.FREIGHT]) == 3, "freight is a service (cannot be stored)")
	t.check(DE.FREIGHT_SLOT == 20, "a slot is 20 crates")
	t.check(DE.good_shown(DE.FREIGHT) == DE.FREIGHT_SHOWN and DE.good_shown(0) and DE.good_shown(DE.FREIGHT - 1), "freight shown on screens exactly when DE.FREIGHT_SHOWN")
	var r := _new_econ()
	var e = r[0]
	t.check(r[2] == "", "charter ok (%s)" % r[2])
	var m = e.market
	m.supply_add(DE.ACC_GOV, DE.FREIGHT, 50)
	t.check(m.supply(DE.FREIGHT) == 0, "supply_add refuses freight (stock path)")
	t.check(m.order(DE.ACC_GOV, DE.FREIGHT, 5, DE.CAT_INPUT) == 0, "order refuses freight")
	var bq0: int = m.bq.size()
	m.bid(DE.ACC_GOV, DE.FREIGHT, 5, DE.CAT_INPUT)
	t.check(m.bq.size() == bq0, "bid on freight is a no-op")
	t.check(int(m.ordered_d[DE.FREIGHT]) == 0, "no freight demand from the stock paths")
	t.check(Market.freight_slots(41) == 3 and Market.freight_slots(40) == 2 and Market.freight_slots(1) == 1
		and Market.freight_slots(0) == 0 and Market.freight_slots(-7) == 0, "crates round up to whole slots")

func test_freight_market_offer_and_book(t) -> void:
	var r := _new_econ()
	var m = r[0].market
	var a := DE.ACC_GOV
	m.freight_offer(a, 10)
	t.check(m.supply(DE.FREIGHT) == 10 and m.offered(a, DE.FREIGHT) == 10, "a line offers 10 slots")
	m.freight_want(4, DE.CAT_INPUT)
	t.check(m.freight_book(a, 4, DE.CAT_INPUT) == 4 and m.offered(a, DE.FREIGHT) == 6, "booking 4 leaves 6")
	m.freight_want(20, DE.CAT_HOUSEHOLD)
	t.check(m.freight_book(a, 20, DE.CAT_HOUSEHOLD) == 6 and m.supply(DE.FREIGHT) == 0, "booking more than offered books what is left")
	t.check(int(m.sold_d[DE.FREIGHT]) == 10 and int(m.ordered_d[DE.FREIGHT]) == 24 and int(m.hh_d[DE.FREIGHT]) == 6,
		"sold %d / wanted %d / households %d" % [m.sold_d[DE.FREIGHT], m.ordered_d[DE.FREIGHT], m.hh_d[DE.FREIGHT]])
	var p: int = m.freight_price()
	t.check(m.freight_line_quote(p * 2, 0) == p, "a line never quotes above the national price")
	t.check(m.freight_line_quote(1000, 2000) == mini(p, 1200), "cost 1000 + 20 %% margin = 1200 (or the national cap)")
	t.check(m.freight_line_quote(0, 0) == DE.PRICE_MIN, "a free line still quotes the minimum price")

func test_freight_market_dormant_quote_holds(t) -> void:
	var r := _new_econ(5)
	var e = r[0]
	var host = r[1]
	var p0: int = e.market.freight_price()
	var seq0: int = 0
	for day in 6:
		_run_day(e, host)
	var m = e.market
	t.check(m.freight_price() == maxi(p0, int(m.ref_cost[DE.FREIGHT])), "nobody trades freight: the quote holds (%d -> %d)" % [p0, m.freight_price()])
	t.check(int(m.move_bp[DE.FREIGHT]) == 0 and int(m.sold_pd[DE.FREIGHT]) == 0, "no move, no sales")
	var news := 0
	for n in e.news.since(seq0):
		if int(n.subject) == DE.FREIGHT and int(n.kind) == DE.NewsKind.PRICE_MOVE:
			news += 1
	t.check(news == 0, "no freight price news while dormant (%d)" % news)
	t.check(e.check_invariants().is_empty(), "invariants hold: %s" % str(e.check_invariants()))

func test_freight_market_shortage_raises_glut_lowers_floor_holds(t) -> void:
	# Unmet demand: lines want slots every day, none on offer.
	var r := _new_econ(3)
	var e = r[0]
	var host = r[1]
	var m = e.market
	var p0: int = m.freight_price()
	var prev := p0
	var bad := ""
	for day in 5:
		m.freight_want(30, DE.CAT_INPUT)
		_run_day(e, host)
		var p: int = m.freight_price()
		if p > F.mulbp(prev, DE.BP + int(DE.MAX_STEP_BP[3])) and bad == "":
			bad = "day %d %d -> %d exceeds the service step" % [day, prev, p]
		prev = p
	t.check(bad == "", bad)
	t.check(m.freight_price() > p0, "unmet freight demand raises the price (%d -> %d)" % [p0, m.freight_price()])
	t.check(int(m.short_bp[DE.FREIGHT]) > 0, "shortage recorded")
	# Idle capacity: lines offer slots every day, nobody books; the price falls but never under the cost floor.
	var r2 := _new_econ(4)
	var e2 = r2[0]
	var h2 = r2[1]
	var m2 = e2.market
	var q0: int = m2.freight_price()
	var under := ""
	for day in 40:
		m2.freight_offer(DE.ACC_GOV, 50)
		_run_day(e2, h2)
		if m2.freight_price() < int(m2.ref_cost[DE.FREIGHT]) and under == "":
			under = "day %d price %d < floor %d" % [day, m2.freight_price(), m2.ref_cost[DE.FREIGHT]]
		if m2.supply(DE.FREIGHT) != 0 and under == "":
			under = "day %d: %d unsold slots did not expire" % [day, m2.supply(DE.FREIGHT)]
	t.check(under == "", under)
	t.check(m2.freight_price() < q0, "idle slots lower the price (%d -> %d)" % [q0, m2.freight_price()])
	t.check(int(m2.idle_bp[DE.FREIGHT]) == DE.BP, "all offered slots idle")
	# The freight lane raises the fleet cost: the floor (and the price) follow it up.
	m2.freight_cost_set(4000)
	for day in 30:
		m2.freight_offer(DE.ACC_GOV, 50)
		_run_day(e2, h2)
	t.check(int(m2.ref_cost[DE.FREIGHT]) > 2000 and m2.freight_price() >= int(m2.ref_cost[DE.FREIGHT]),
		"a higher fleet cost lifts the floor (%d) and the price (%d)" % [m2.ref_cost[DE.FREIGHT], m2.freight_price()])
	t.check(e2.check_invariants().is_empty(), "invariants hold: %s" % str(e2.check_invariants()))

# --- Save upgrade: a chartered save from before freight (21 goods) ---------------------------------------------------

## Drops the freight entry from every good-indexed array of a saved econ, giving the pre-freight (v1) format.
func _to_v1(d: Dictionary) -> Dictionary:
	var o: Dictionary = d.duplicate(true)
	var mk: Dictionary = o.market
	for k in mk.keys():
		var v = mk[k]
		if v is Array and (v as Array).size() == DE.G:
			mk[k] = (v as Array).slice(0, DE.G_V1)
	mk.dem_cat = (mk.dem_cat as Array).slice(0, DE.G_V1 * DE.CAT_COUNT)
	mk.dcat_d = (mk.dcat_d as Array).slice(0, DE.G_V1 * DE.CAT_COUNT)
	mk.terms = (mk.terms as Array).slice(0, DE.G_V1 * 4)
	var ph: Array = mk.ph
	var old: Array = []
	for slot in DE.PH_DAYS:
		old.append_array(ph.slice(slot * DE.G, slot * DE.G + DE.G_V1))
	mk.ph = old
	mk.erase("fc")
	for key in ["stats", "gov", "entry", "contracts"]:
		o[key] = _drop_g(o.get(key, {}))
	return o

func _drop_g(v):
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _drop_g(v[k])
		return out
	if v is Array and (v as Array).size() == DE.G:
		return (v as Array).slice(0, DE.G_V1)
	return v

func test_freight_market_v1_save_upgrade(t) -> void:
	var r := _new_econ(11)
	var e = r[0]
	var host = r[1]
	for day in 9:
		_run_day(e, host)
	var m = e.market
	var cur: Dictionary = JSON.parse_string(JSON.stringify(e.to_dict()))
	var v1 := _to_v1(cur)
	t.check((v1.market.price as Array).size() == DE.G_V1 and (v1.market.ph as Array).size() == DE.PH_DAYS * DE.G_V1
		and not v1.market.has("fc"), "fixture is in the 21-good format")
	var e2 = Econ.new()
	e2.debug_checks = true
	e2.from_dict(v1)
	var m2 = e2.market
	t.check(e2.chartered(), "the old chartered save loads chartered")
	var same := ""
	for g in DE.G_V1:
		if (m2.price(g) != m.price(g) or int(m2.ref_cost[g]) != int(m.ref_cost[g])) and same == "":
			same = "%s price %d/%d" % [DE.GOOD_IDS[g], m2.price(g), m.price(g)]
		for k in m.ph_n:
			if m2.price_ago(g, k) != m.price_ago(g, k) and same == "":
				same = "%s close %d days ago %d != %d" % [DE.GOOD_IDS[g], k, m2.price_ago(g, k), m.price_ago(g, k)]
		for c in DE.CAT_COUNT:
			if int(m2.dem_cat[g * DE.CAT_COUNT + c]) != int(m.dem_cat[g * DE.CAT_COUNT + c]) and same == "":
				same = "%s demand cat %d" % [DE.GOOD_IDS[g], c]
	t.check(same == "", "old goods keep prices, history and demand: %s" % same)
	t.check(m2.ph_n == m.ph_n and m2.ph_head == m.ph_head and e2.h == e.h, "same day and ring position")
	var open: int = int(DE.GOOD_BASE[DE.FREIGHT])
	t.check(m2.freight_price() == open and int(m2.ref_cost[DE.FREIGHT]) > 0
		and int(m2.ref_cost[DE.FREIGHT]) <= open, "freight opens at %d (got %d, floor %d)" % [open, m2.freight_price(), m2.ref_cost[DE.FREIGHT]])
	var hist := ""
	for k in m2.ph_n:
		if m2.price_ago(DE.FREIGHT, k) != open and hist == "":
			hist = "close %d days ago = %d" % [k, m2.price_ago(DE.FREIGHT, k)]
	t.check(hist == "", "past closes read the opening quote: %s" % hist)
	t.check(int(m2.sold_d[DE.FREIGHT]) == 0 and int(m2.sold_pd[DE.FREIGHT]) == 0 and m2.supply(DE.FREIGHT) == 0
		and int(m2.ordered_d[DE.FREIGHT]) == 0 and m2.freight_cost == 0, "no old trip is billed or booked")
	t.check(e2.check_invariants().is_empty(), "invariants after the upgrade: %s" % str(e2.check_invariants()))
	t.check((e2.stats.basket as PackedInt64Array).size() == DE.G and (e2.gov.subsidy as PackedInt64Array).size() == DE.G,
		"good-sized tables padded to 22")
	# Idempotent: the upgraded save saves in the new format and reloads to the same state.
	var d2: Dictionary = JSON.parse_string(JSON.stringify(e2.to_dict()))
	t.check((d2.market.price as Array).size() == DE.G and d2.market.has("fc"), "re-saved in the 22-good format")
	var e3 = Econ.new()
	e3.from_dict(d2)
	t.check(e3.canonical() == e2.canonical(), "a second load changes nothing")
	# It plays on: a day later the old goods still trade and freight holds its quote.
	_run_day(e2, host)
	t.check(e2.check_invariants().is_empty() and e2.market.freight_price() >= open, "plays a day after the upgrade")
	# The current format round-trips unchanged (no upgrade on a 22-good save).
	var e4 = Econ.new()
	e4.from_dict(cur)
	t.check(e4.canonical() == e.canonical(), "a 22-good save reloads unchanged")

func test_freight_market_unchartered_save_unchanged(t) -> void:
	var e = Econ.new()
	var d: Dictionary = e.to_dict()
	t.check(not bool(d.get("chartered", true)) and not d.has("market"), "an unchartered econ saves no market")
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(not e2.chartered() and e2.canonical() == e.canonical(), "an unchartered save loads unchanged")
