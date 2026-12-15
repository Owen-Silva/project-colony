extends RefCounted
## Freight round 4 (lane v023-freight4), Job B: families found freight companies. When booked freight has waited for
## crew at a port on FREIGHT_FOUND_RUN day closes in a row and the national freight price pays the route's cost floor
## by FREIGHT_FOUND_MARGIN_PCT, the richest family that can pay a vessel + 30 days of its crew's wages (else a new
## family from the owners' households) founds a carrier company at that port. The company buys a real vessel (the
## town store sells it the goods it has, the rest come from abroad, all at the national price), opens a company line
## on the busiest unmet route and the news says so. Caps: one per port per FREIGHT_FOUND_GAP_DAYS, FREIGHT_FOUND_MAX
## per town; chartered citizens towns only. World and fakes: tests/test_freight_crew.gd.
## Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const FR = preload("res://sim/econ/freight.gd")
const TT = preload("res://tests/test_transport.gd")
const FC = preload("res://tests/test_freight_crew.gd")

const TOP := DE.ACC_HH + DE.CLS_COUNT - 1

## A crew-short barge line A -> B in a chartered citizens town (no free adults): returns [s, tr, a, e, v, need, price].
## money: the owners' households get the founding money (else they are emptied); price_x: the national freight price
## is set to price_x times the line's cost floor (once the vessel is linked at tick 361).
func _setup(money: bool, price_x: int) -> Array:
	var fc = FC.new()
	var w: Array = fc._world(true, true, 0)
	var s = w[0]
	var tr = w[1]
	var e = w[4]
	var v: Dictionary = fc._line(w)
	var price: int = e.freight.vessel_price(DT.vdef(DT.V_BARGE).get("cost", []))
	var need: int = e.freight.found_need(0, price)
	var have: int = e.ledger.bal(TOP)
	if money and have < 2 * need:
		e.ledger.transfer(DE.ACC_FOREIGN, TOP, 2 * need - have, DE.Tag.MISC, DE.Cause.NONE)
	elif not money and have > 0:
		e.ledger.transfer(TOP, DE.ACC_FOREIGN, have, DE.Tag.MISC, DE.Cause.NONE)
	TT._run_to(s, tr, 361)
	_price(e, v, price_x)
	return [s, tr, w[2], e, v, need, price]

func _price(e, v: Dictionary, x: int) -> void:
	var a: PackedInt64Array = e.market.prices
	a[DE.FREIGHT] = maxi(1, e.freight.unit_cost(int(v.fl)) * x)
	e.market.prices = a

## Run to the end of day d (0-based) and close it.
func _close(r: Array, d: int, price_x: int) -> void:
	TT._run_to(r[0], r[1], (d + 1) * Defs.DAY_TICKS - 1)
	r[3].freight.day_close(d + 1)
	_price(r[3], r[4], price_x)

## Run into day d far enough for the waiting vessel to try (and count its unmet freight) once.
func _into(r: Array, d: int) -> void:
	TT._run_to(r[0], r[1], d * Defs.DAY_TICKS + DT.RETRY + 1)

func _ok(t, e, what: String) -> void:
	var bad: Array = e.check_invariants()
	t.check(bad.is_empty(), "%s: econ invariants hold: %s" % [what, bad])
	var fb: Array = e.freight.check()
	t.check(fb.is_empty(), "%s: freight escrow = open bookings: %s" % [what, fb])

func _founded_news(e, s0: int) -> Array:
	var out: Array = []
	for rec in e.news.since(s0):
		if int(rec.kind) == DE.NewsKind.POLICY_CHANGE and String(rec.text).contains(" founded "):
			out.append(String(rec.text))
	return out

func test_constants(t) -> void:
	t.check(DE.FREIGHT_FOUND_RUN == 3 and DE.FREIGHT_FOUND_MARGIN_PCT == 115 and DE.FREIGHT_FOUND_GAP_DAYS == 10
		and DE.FREIGHT_FOUND_MAX == 6 and DE.FREIGHT_FOUND_WAGE_DAYS == 30, "the founding rule's numbers")

func test_founds_once_under_the_caps(t) -> void:
	var r := _setup(true, 2)
	var tr = r[1]
	var a: int = r[2]
	var e = r[3]
	var v: Dictionary = r[4]
	var need: int = r[5]
	var price: int = r[6]
	var s0: int = e.news.seq()
	for d in 3:
		_close(r, d, 2)
		t.check(e.freight.fo_n == 0 and e.freight.co_acct.size() == 0, "day %d: no company before 3 day closes" % d)
	t.check(e.freight.unmet_run(a) == 3, "3 day closes in a row with freight waiting for crew")
	var top0: int = e.ledger.bal(TOP)
	_into(r, 3)
	t.check(e.freight.fo_n == 1 and e.freight.co_acct.size() == 1, "day 3: one company founded (%d)" % e.freight.fo_n)
	t.check(e.freight.port_of(0) == a and int(e.freight.co_pk.get(0, -1)) == DT.P_DOCK, "founded at the home dock")
	t.check(int(e.freight.fo_last.get(a, -1)) == e.freight._day(), "the port's last founding day is kept")
	t.check(e.ledger.bal(TOP) == top0 - need, "the owners' households paid the founding money (%d)" % need)
	var c_acct: int = e.freight.co_acct[0]
	t.check(e.ledger.bal(c_acct) == need - price, "the company paid its vessel: %d left = 30 days of crew wages"
		% e.ledger.bal(c_acct))
	var vs: Array = tr.vessels_of(0)
	t.check(vs.size() == 2, "a second barge is based at the dock: %d" % vs.size())
	var nv: Dictionary = vs[1] if int(vs[1].id) != int(v.id) else vs[0]
	t.check(int(nv.home) == a and int(nv.line) == int(v.line) and int(nv.kind) == DT.V_BARGE,
		"on the busiest unmet route (the waiting barge's line)")
	t.check(nv.has("fl") and int(e.freight.ln_co[int(nv.fl)]) == 0, "it sails a company line")
	t.check(int(e.freight.ln_ext[int(nv.fl)]) == int(v.line) and int(e.freight.ln_value[int(nv.fl)]) == price,
		"the line is tied to the route; its value = what the vessel cost")
	var news := _founded_news(e, s0)
	var co: String = e.freight.company_name(0)
	var fam: String = e.freight.family_name(e.freight.co_fam[0])
	t.check(news.size() == 1 and news[0] == "%s founded %s at the dock." % [fam, co], "the news: %s" % [news])
	var snap: Dictionary = e.freight.snapshot_part()
	t.check(int(snap.companies[0].port_kind) == DT.P_DOCK and String(snap.companies[0].family) == fam,
		"the Freight page's company card knows the family and the port")
	for d in range(3, 8):
		_close(r, d, 2)
		_into(r, d + 1)
	t.check(e.freight.fo_n == 1 and tr.vessels_of(0).size() == 2, "the 10-day gap (and the dock's 2 berths): no second")
	t.check(_founded_news(e, s0).size() == 1, "one notice only")
	_ok(t, e, "founded")

func test_town_cap(t) -> void:
	var r := _setup(true, 2)
	var e = r[3]
	e.freight.fo_n = DE.FREIGHT_FOUND_MAX
	for d in 3:
		_close(r, d, 2)
	_into(r, 3)
	t.check(e.freight.co_acct.size() == 0 and r[1].vessels_of(0).size() == 1, "6 founded already: the town cap holds")

func test_refused_when_nobody_can_afford_it(t) -> void:
	var r := _setup(false, 2)
	var e = r[3]
	for d in 3:
		_close(r, d, 2)
	_into(r, 3)
	t.check(e.freight.unmet_run(r[2]) == 3, "the port qualifies")
	t.check(e.freight.fo_n == 0 and e.freight.co_acct.size() == 0,
		"no family can pay a vessel + 30 days of wages: nothing founded")
	t.check(r[1].vessels_of(0).size() == 1 and e.freight.fo_last.is_empty(), "no vessel bought, no founding day kept")
	t.check(e.freight.founder(r[2], r[5]) == -1, "founder: nobody")
	_ok(t, e, "refused")

func test_no_founding_when_the_price_does_not_pay(t) -> void:
	var r := _setup(true, 1)
	var e = r[3]
	for d in 3:
		_close(r, d, 1)
	_into(r, 3)
	t.check(e.freight.fo_n == 0 and e.freight.co_acct.size() == 0, "price = the cost floor (< 115%): nothing founded")

func test_richest_family_founds(t) -> void:
	var r := _setup(true, 2)
	var e = r[3]
	var fr = e.freight
	var f0: int = fr._new_family(0)
	var f1: int = fr._new_family(0)
	e.ledger.transfer(DE.ACC_FOREIGN, fr.fam_acct[f0], 3 * r[5], DE.Tag.MISC, DE.Cause.NONE)
	e.ledger.transfer(DE.ACC_FOREIGN, fr.fam_acct[f1], 3 * r[5], DE.Tag.MISC, DE.Cause.NONE)
	t.check(fr.founder(r[2], r[5]) == f0, "a tie goes to the lowest id")
	e.ledger.transfer(DE.ACC_FOREIGN, fr.fam_acct[f1], 1, DE.Tag.MISC, DE.Cause.NONE)
	t.check(fr.founder(r[2], r[5]) == f1, "the richest family that can pay")
	for d in 3:
		_close(r, d, 2)
	var top0: int = e.ledger.bal(TOP)
	_into(r, 3)
	t.check(fr.co_acct.size() == 1 and fr.co_fam[0] == f1, "family %d founded it" % f1)
	t.check(e.ledger.bal(TOP) == top0, "from its own wallet, not the households")
	e.ledger.transfer(DE.ACC_FOREIGN, fr.fam_acct[f1], 5 * r[5], DE.Tag.MISC, DE.Cause.NONE)
	t.check(fr.founder(r[2], r[5]) == f0, "the richer family with a company at this port is passed over next time")
	_ok(t, e, "family")

func test_save_load_after_founding(t) -> void:
	var r := _setup(true, 2)
	var tr = r[1]
	var e = r[3]
	for d in 3:
		_close(r, d, 2)
	_into(r, 3)
	t.check(e.freight.fo_n == 1, "founded")
	var t2 = TT._reload(tr)
	t.check(TT._js(t2) == TT._js(tr), "transport JSON round trip equal")
	t.check(str(t2.canonical()) == str(tr.canonical()), "canonical equal after load")
	var fd: Dictionary = e.freight.to_dict()
	t.check(fd.has("cpt") and fd.has("cpk") and fd.has("fol") and int(fd.get("fon", 0)) == 1,
		"freight saves the founding state: %s" % [fd.keys()])
	var f2 = FR.new()
	f2.from_dict(JSON.parse_string(JSON.stringify(fd)))
	t.check(JSON.stringify(f2.to_dict()) == JSON.stringify(fd), "freight JSON round trip equal")
	t.check(f2.port_of(0) == r[2] and f2.fo_n == 1 and int(f2.co_pk.get(0, -1)) == DT.P_DOCK, "values survive")
	var old := FR.new()
	old.from_dict({})
	t.check(old.fo_n == 0 and old.co_port.is_empty() and old.port_of(0) == -1, "an older save: nothing founded")

func test_same_seed_same_hash(t) -> void:
	var outs: Array = []
	for i in 2:
		var r := _setup(true, 2)
		for d in 4:
			_close(r, d, 2)
		_into(r, 4)
		outs.append([str(r[1].canonical()), JSON.stringify(r[3].freight.to_dict()), r[3].ledger.bal(TOP), r[3].freight.fo_n])
	t.check(int(outs[0][3]) == 1, "founded")
	t.check(outs[0][0] == outs[1][0], "same transport canonical")
	t.check(outs[0][1] == outs[1][1] and outs[0][2] == outs[1][2], "same freight state and money")

func test_citizens_off_and_unchartered_never_found(t) -> void:
	var fc = FC.new()
	# Citizens off: crew stay abstract, nothing waits for crew, nobody founds.
	var w: Array = fc._world(true, false, 0)
	var e = w[4]
	var v: Dictionary = fc._line(w)
	e.ledger.transfer(DE.ACC_FOREIGN, TOP, 100000000, DE.Tag.MISC, DE.Cause.NONE)
	TT._run_to(w[0], w[1], 361)
	_price(e, v, 2)
	for d in 4:
		TT._run_to(w[0], w[1], (d + 1) * Defs.DAY_TICKS - 1)
		e.freight.day_close(d + 1)
	t.check(e.freight.fo_n == 0 and e.freight.co_acct.size() == 0 and e.freight.pu_run.is_empty(),
		"citizens off: no founding")
	# Unchartered (citizens on): no economy, no founding, the vessel sails as before.
	var w2: Array = fc._world(false, true, 0)
	fc._line(w2)
	TT._run_to(w2[0], w2[1], 4 * Defs.DAY_TICKS)
	t.check(w2[1].vessels_of(0).size() == 1, "unchartered: one barge, nothing bought")
