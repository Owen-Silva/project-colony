extends RefCounted
## Freight round 2 (lane v023-freight2): freight money moves through the econ ledger. Carrier companies (owned by
## named families) and town lines sell slots; a booking pays into escrow, the carrier is paid on delivery; crew,
## fuel and port dues are paid each day; profit tax and dividends; bankruptcy (creditors first), no-heir and
## nationalise / privatise; the Transport minister's freight price cap and the town's loss cover (Question D).
## Covers: money conserved every hour, company P&L identity, the cap's effect, save/load round trip, determinism, and
## that a world without carriers saves exactly as before. Auto-discovered by run_tests.gd.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const FR = preload("res://sim/econ/freight.gd")

const H := 24
const BARGE := 0
const SHIP := 1
const PLANE := 2

func _new_econ(seed: int = 7, pop: int = 2000) -> Array:
	var host = Host.new(seed, pop)
	var e = Econ.new()
	e.debug_checks = true
	var why: String = e.charter(host.colony.econ_charter_input(), 0)
	return [e, host, why]

func _set_price(e, p: int) -> void:
	var a: PackedInt64Array = e.market.prices
	a[DE.FREIGHT] = p
	e.market.prices = a

## A company with a barge line and a ship line, plus a town plane line; the national price well over every cost.
func _fleet(e, host) -> Dictionary:
	var fr = e.freight
	var c: int = fr.found(BARGE)
	var l0: int = fr.add_line(c, BARGE, 4, 60, true) if c >= 0 else -1
	var l1: int = fr.add_line(-1, PLANE, 3, 80, true)
	var hi := 0
	for ln in fr.ln_unit.size():
		hi = maxi(hi, int(fr.ln_unit[ln]))
	_set_price(e, hi * 3)
	e.hour(host)                     # the day's first hour: every line offers its slots at this price
	return {"co": c, "l_co": l0, "l_town": l1}

## One day: bookings at hour 3 (the state, labourers, a firm-less buyer), invariants checked after every hour.
func _day(e, host, fails: Array, book: bool = true) -> void:
	for i in H:
		if book and i == 3:
			e.freight.book(DE.ACC_GOV, 20, DE.CAT_INPUT)
			e.freight.book(DE.ACC_HH, 3, DE.CAT_INPUT)
		e.hour(host)
		var f: Array = e.check_invariants()
		if not f.is_empty() and fails.size() < 3:
			fails.append("h=%d %s" % [e.h, f[0]])

func test_freight_money_tables_match_transport(t) -> void:
	var kinds := [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE]
	for i in 3:
		t.check(int(DE.FV_SLOTS[i]) == DT.slot_cap(kinds[i]), "%s slots match transport" % DE.FV_IDS[i])
		t.check(int(DE.FV_CREW[i]) == DT.crew_of(kinds[i]), "%s crew match transport" % DE.FV_IDS[i])
		t.check(int(DE.FV_FUEL_TILES[i]) == int(DT.vdef(kinds[i]).fuel_tiles), "%s fuel rate matches transport" % DE.FV_IDS[i])
	t.check(CE.TYPES.size() >= 4 and CE.TYPES[CE.TYPES.size() - 1] == "econ_freight_privatize", "freight commands appended last")
	t.check(DE.ROLES[DE.ROLE_IDS.find("transport")].cmds.has("econ_set_freight_cap"), "the Transport minister owns the cap")

func test_freight_money_pristine_world_saves_unchanged(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	t.check(r[2] == "", "charter ok (%s)" % r[2])
	var fails: Array = []
	for _d in 2:
		_day(e, host, fails, false)
	t.check(fails.is_empty(), "invariants hold (%s)" % str(fails))
	t.check(not e.to_dict().has("freight"), "a world without carriers saves no freight key")
	t.check(e.freight.pristine() and e.freight.esc < 0, "no account reserved until freight is used")
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.canonical() == e.canonical(), "round trip unchanged")
	t.check(not e2.to_dict().has("freight"), "still no freight key after a load")

func test_freight_money_conserved_and_company_pl(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var own0: int = e.ledger.bal(DE.ACC_HH + DE.CLS_COUNT - 1)
	var x := _fleet(e, host)
	var c: int = x.co
	t.check(c >= 0 and int(x.l_co) >= 0 and int(x.l_town) >= 0, "company founded, lines in service")
	if c < 0:
		return
	t.check(e.ledger.bal(DE.ACC_HH + DE.CLS_COUNT - 1) < own0, "the owners' households funded the company")
	t.check(fr.company_name(c) != "" and fr.family_name(fr.co_fam[c]) != "", "named family and company")
	# The owners put in more working capital so the cash reserve does not hold back dividends in a short test.
	e.ledger.transfer(DE.ACC_HH + DE.CLS_COUNT - 1, fr.co_acct[c], 200000, DE.Tag.EQUITY_IN, DE.Cause.NONE)
	var bal0: int = e.ledger.bal(fr.co_acct[c])
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var fails: Array = []
	for _d in 6:
		_day(e, host, fails)
	t.check(fails.is_empty(), "money conserved every hour (%s)" % str(fails))
	t.check(e.inv_fail == 0, "no invariant failure (%s)" % e.inv_first)
	t.check(fr.co_rev[c] > 0, "the company earned revenue (%d)" % fr.co_rev[c])
	t.check(fr.co_cost[c] > 0 and fr.co_wear[c] > 0, "crew/fuel/dues paid and wear booked")
	var a: int = fr.co_acct[c]
	var want: int = bal0 + fr.co_rev[c] - fr.co_cost[c] - fr.co_tax[c] - fr.co_divp[c] + fr.co_owe_w[c] + fr.co_owe_g[c]
	t.check(e.ledger.bal(a) == want, "P&L identity: cash %d == start + rev - costs - tax - dividends %d" % [e.ledger.bal(a), want])
	t.check(fr.co_tax[c] > 0 and fr.co_divp[c] > 0, "a profitable company pays profit tax and dividends")
	t.check(fr.fam_div[fr.co_fam[c]] == fr.co_divp[c], "dividends reach the family")
	t.check(e.ledger.bal(fr.esc) == fr.escrow_due() and fr.escrow_due() == 0, "unlinked lines settle: escrow empty")
	t.check(fr.fleet_cost > 0 and e.market.freight_cost == fr.fleet_cost, "fleet cost feeds the market's floor")
	t.check(int(fr.ln_value[x.l_co]) < int(DE.FV_VALUE[BARGE]), "the vessel wears")
	t.check(e.ledger.bal(DE.ACC_GOV) != gov0, "the town's money moved (fuel, dues, tax, town line)")

func test_freight_money_cap_and_cover(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var x := _fleet(e, host)
	if int(x.co) < 0:
		t.check(false, "company founded")
		return
	var lc: int = x.l_co
	var lt: int = x.l_town
	t.check(fr.why(lc) == FR.WHY_OK and fr.why(lt) == FR.WHY_OK, "both lines sell before a cap")
	var q0: int = fr.quote(lc)
	t.check(q0 <= e.market.freight_price(), "a line never quotes over the national price")
	# A cap under both lines' costs.
	var cap: int = mini(int(fr.ln_unit[lc]), int(fr.ln_unit[lt])) - 1
	t.check(e.apply_command(CE.set_freight_cap(0, cap), host) == "", "the player sets a cap")
	t.check(fr.cap == cap and e.market.freight_price() == cap, "the cap clamps the national price at once")
	t.check(fr.why(lc) == FR.WHY_CAP, "the company line stops under a binding cap")
	t.check(fr.why(lt) == FR.WHY_COVER, "the town line pauses without loss cover (Question D)")
	t.check(fr.cap_binding(), "the cap is binding")
	t.check(fr.book(DE.ACC_GOV, 5, DE.CAT_INPUT) == 0, "nothing is booked while every line is stopped")
	t.check(e.apply_command(CE.freight_cover(0, true), host) == "" and fr.why(lt) == FR.WHY_OK, "loss cover: the town line sails")
	t.check(fr.book(DE.ACC_GOV, 2, DE.CAT_INPUT) == 2 and fr.quote(lt) <= cap, "the town line sells at the cap")
	var fails: Array = []
	for _d in 3:
		_day(e, host, fails)
	t.check(fails.is_empty(), "money conserved under the cap (%s)" % str(fails))
	t.check(e.market.freight_price() <= cap, "the price stays at or under the cap")
	var s0: int = e.news.seq()
	t.check(e.apply_command(CE.set_freight_cap(0, 0), host) == "" and fr.cap == 0, "the cap is lifted")
	var found := false
	for rec in e.news.since(s0):
		if int(rec.kind) == DE.NewsKind.POLICY_CHANGE and int(rec.subject) == e.news.POL_FREIGHT_CAP:
			found = String(rec.text).contains("lifted")
	t.check(found, "the news says the cap was lifted")
	t.check(e.apply_command(CE.set_freight_cap(0, -5), host) != "", "a negative cap is refused")
	t.check(e.apply_command({"type": "econ_freight_cover", "tick": 0, "on": 3}, host) != "", "a bad cover setting is refused")

func test_freight_money_minister_caps_overcharging(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var x := _fleet(e, host)
	if int(x.co) < 0:
		t.check(false, "company founded")
		return
	var rt := DE.ROLE_IDS.find("transport")
	var list: Array = e.officials.candidates(rt)
	var why: String = "no candidates" if list.is_empty() else e.apply_command(CE.hire_official(0, "transport", int(list[0].cand)), host)
	t.check(why == "", "a Transport minister is hired (%s)" % why)
	if why != "":
		return
	var fails: Array = []
	for _d in 3:
		_day(e, host, fails)
	t.check(fails.is_empty(), "money conserved with a minister (%s)" % str(fails))
	t.check(fr.cap > 0 and fr.cap >= fr.fleet_cost, "the minister capped a price far over cost (cap %d, fleet cost %d)" % [fr.cap, fr.fleet_cost])
	t.check(e.market.freight_price() <= fr.cap, "the price is under the minister's cap")
	# The player overrules: the cap is theirs until handed back.
	t.check(e.apply_command(CE.set_freight_cap(0, 0), host) == "" and fr.cap == 0, "the player lifts the cap over the minister")
	t.check(e.officials.is_held(rt, "freight_cap"), "the player now holds the freight cap")

func test_freight_money_bankruptcy_creditors_first(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var c: int = fr.found(SHIP)
	t.check(c >= 0, "ship company founded")
	if c < 0:
		return
	var ln: int = fr.add_line(c, SHIP, 2, 300, true, 77)      # linked (round 3): bookings wait for transport
	_set_price(e, int(fr.ln_unit[ln]) * 2)
	e.hour(host)
	var buyer: int = e.firms.reserve_acct()                   # a test buyer only freight touches
	e.ledger.transfer(DE.ACC_GOV, buyer, 500000, DE.Tag.MISC, DE.Cause.NONE)
	var b0: int = e.ledger.bal(buyer)
	t.check(fr.book(buyer, 4, DE.CAT_INPUT) == 4, "4 slots booked")
	t.check(fr.book(DE.ACC_GOV, 2, DE.CAT_INPUT) == 2, "2 more slots booked")
	var id_loaded: int = fr.next_bk - 1
	t.check(fr.load(id_loaded), "the state's goods are on board")
	var paid: int = b0 - e.ledger.bal(buyer)
	t.check(paid > 0 and e.ledger.bal(fr.esc) == fr.escrow_due(), "escrow holds the open bookings")
	# The company's cash is lost (a test-only drain to the town), so it cannot pay its crew.
	e.ledger.transfer(fr.co_acct[c], DE.ACC_GOV, e.ledger.bal(fr.co_acct[c]), DE.Tag.MISC, DE.Cause.NONE)
	var fails: Array = []
	for _d in DE.FREIGHT_LATE_DAYS + 1:
		_day(e, host, fails, false)
	t.check(fails.is_empty(), "money conserved through a bankruptcy (%s)" % str(fails))
	t.check(fr.co_st[c] == FR.CO_GONE and int(fr.ln_co[ln]) == -1, "bankrupt: the town runs the ship at once")
	t.check(e.ledger.bal(buyer) == b0, "the unstarted booking was refunded in full")
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var on_board: int = e.ledger.bal(fr.esc)
	t.check(on_board > 0 and on_board == fr.escrow_due(), "only the loaded booking is still open")
	t.check(fr.deliver(id_loaded) and e.ledger.bal(DE.ACC_GOV) == gov0 + on_board, "goods on board still arrive (the town is paid)")
	t.check(e.ledger.bal(fr.esc) == 0 and fr.escrow_due() == 0, "escrow empty")
	t.check(e.ledger.bal(fr.co_acct[c]) == 0, "the failed company holds no cash")
	t.check(e.check_invariants().is_empty(), "invariants hold after")

func test_freight_money_nationalize_privatize(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var x := _fleet(e, host)
	var c: int = x.co
	if c < 0:
		t.check(false, "company founded")
		return
	var f: int = fr.co_fam[c]
	var w0: int = e.ledger.bal(fr.fam_acct[f])
	var val: int = fr.value_of(c)
	# v023-econphone: buyout_price is a pure read (state hash unchanged), the snapshot carries it, and it is what is paid.
	var h0: int = e.state_hash()
	var bo: int = fr.buyout_price(c)
	var quote2: int = fr.buyout_price(c)
	t.check(e.state_hash() == h0 and bo == quote2, "buyout_price reads only (hash %d -> %d)" % [h0, e.state_hash()])
	t.check(bo == F.mulbp(val, DE.BP + DE.FREIGHT_NAT_PREMIUM_BP) and bo > 0, "buyout_price = fair value + 20 %%: %d" % bo)
	var snap_co: Array = fr.snapshot_part().get("companies", [])
	t.check(c < snap_co.size() and int(snap_co[c].get("buyout", -1)) == bo, "the snapshot carries the buy-out price")
	t.check(e.apply_command(CE.freight_nationalize(0, c), host) == "", "the town nationalises the company")
	t.check(fr.co_st[c] == FR.CO_GONE and int(fr.ln_co[x.l_co]) == -1, "its line is a town line now")
	t.check(e.ledger.bal(fr.fam_acct[f]) - w0 == F.mulbp(val, DE.BP + DE.FREIGHT_NAT_PREMIUM_BP), "the family got fair value + 20 %")
	t.check(e.ledger.bal(fr.fam_acct[f]) - w0 == bo, "the family got exactly the price the button showed")
	t.check(e.apply_command(CE.freight_nationalize(0, c), host) != "", "a gone company cannot be nationalised again")
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var bv: int = fr.ln_value[x.l_co]
	t.check(e.apply_command(CE.freight_privatize(0, int(x.l_co)), host) == "", "the town sells the line")
	var c2: int = fr.ln_co[x.l_co]
	t.check(c2 >= 0 and c2 != c and fr.co_st[c2] == FR.CO_ACTIVE, "a new family company owns it")
	t.check(e.ledger.bal(DE.ACC_GOV) - gov0 == bv, "the town got the line's book value")
	t.check(e.apply_command(CE.freight_privatize(0, int(x.l_co)), host) != "", "a company line cannot be privatised")
	var fails: Array = []
	for _d in 2:
		_day(e, host, fails)
	t.check(fails.is_empty(), "money conserved after the sale (%s)" % str(fails))

func _scripted(seed: int):
	var r := _new_econ(seed)
	var e = r[0]
	var host = r[1]
	_fleet(e, host)
	var fails: Array = []
	for d in 4:
		if d == 2:
			e.apply_command(CE.set_freight_cap(0, e.market.freight_price() - 1), host)
		_day(e, host, fails)
	return e

func test_freight_money_save_round_trip_and_determinism(t) -> void:
	var e = _scripted(11)
	var d: Dictionary = e.to_dict()
	t.check(d.has("freight"), "a world with carriers saves the freight key")
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(e2.canonical() == e.canonical(), "save/load round trip is exact")
	t.check(e2.freight.company_name(0) == e.freight.company_name(0), "names survive the load")
	# Both play on identically.
	var host = Host.new(11, 2000)
	var host2 = Host.new(11, 2000)
	var fa: Array = []
	var fb: Array = []
	_day(e, host, fa)
	_day(e2, host2, fb)
	t.check(fa.is_empty() and fb.is_empty(), "both conserve money")
	t.check(e.state_hash() == e2.state_hash(), "a loaded world plays on identically")
	var e3 = _scripted(11)
	var e4 = _scripted(11)
	t.check(e3.state_hash() == e4.state_hash(), "same seed + commands -> same hash")
	t.check(e3.freight.company_name(0) == e4.freight.company_name(0), "same family names")

# --- v023-freightfix (rc-review-freight findings 1 and 2): no account overdrawn by a sale ------------------------------

## Test-only: move money so acct holds exactly `want` (the other side is a test account only these tests touch).
func _set_bal(e, acct: int, want: int, sink: int) -> void:
	var d: int = e.ledger.bal(acct) - want
	if d > 0:
		e.ledger.transfer(acct, sink, d, DE.Tag.MISC, DE.Cause.NONE)
	elif d < 0:
		e.ledger.transfer(DE.ACC_FOREIGN, acct, -d, DE.Tag.MISC, DE.Cause.NONE)

func _no_overdraft(e, fr) -> String:
	if e.ledger.bal(DE.ACC_GOV) < 0:
		return "treasury %d" % e.ledger.bal(DE.ACC_GOV)
	for k in DE.CLS_COUNT:
		if e.ledger.bal(DE.ACC_HH + k) < 0:
			return "households %d: %d" % [k, e.ledger.bal(DE.ACC_HH + k)]
	for c in fr.co_acct.size():
		if e.ledger.bal(fr.co_acct[c]) < 0:
			return "company %d: %d" % [c, e.ledger.bal(fr.co_acct[c])]
	for f in fr.fam_acct.size():
		if e.ledger.bal(fr.fam_acct[f]) < 0:
			return "family %d: %d" % [f, e.ledger.bal(fr.fam_acct[f])]
	return ""

## A town line bought with goods (add_line paid, as transport's founding does) is worth more than a new vessel plus
## the working capital. Privatising it: the buyers fund the real price, or the sale is refused; never an overdraft.
func test_freight_money_privatize_dear_line_never_overdraws(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var own: int = DE.ACC_HH + DE.CLS_COUNT - 1
	var wc: int = DE.FREIGHT_START_DAYS * int(DE.FV_CREW[SHIP]) * e.labor.wage(0)
	var dear: int = int(DE.FV_VALUE[SHIP]) + wc + 50000
	var ln: int = fr.add_line(-1, SHIP, 2, 300, true, -1, dear)
	t.check(ln >= 0 and int(fr.ln_value[ln]) == dear and int(fr.ln_co[ln]) == -1, "a town line worth %d (> new vessel + working capital)" % dear)
	if ln < 0:
		return
	var sink: int = e.firms.reserve_acct()
	# 1) The owners are one mill short of the real price + working capital: refused, nothing moves.
	_set_bal(e, own, dear + wc - 1, sink)
	var h0: int = e.state_hash()
	var n0: int = fr.co_acct.size()
	var why: String = e.apply_command(CE.freight_privatize(0, ln), host)
	t.check(why != "", "owners who cannot pay the real price cannot buy the line")
	t.check(int(fr.ln_co[ln]) == -1 and fr.co_acct.size() == n0, "refused: still a town line, no company founded")
	t.check(e.state_hash() == h0, "refused: no state changed")
	t.check(_no_overdraft(e, fr) == "", "refused: no account overdrawn (%s)" % _no_overdraft(e, fr))
	# 2) The owners can pay exactly the real price + working capital: sold, every account stays at or above zero.
	_set_bal(e, own, dear + wc, sink)
	var m0: int = e.ledger.money_supply()
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	t.check(e.apply_command(CE.freight_privatize(0, ln), host) == "", "owners with the real price buy the line")
	var c: int = fr.ln_co[ln]
	t.check(c >= 0 and fr.co_st[c] == FR.CO_ACTIVE, "a new family company owns it")
	if c < 0:
		return
	t.check(e.ledger.bal(DE.ACC_GOV) - gov0 == dear, "the town got the line's value %d" % dear)
	t.check(e.ledger.bal(fr.co_acct[c]) == wc, "the company keeps exactly its working capital (%d, want %d)" % [e.ledger.bal(fr.co_acct[c]), wc])
	t.check(e.ledger.bal(own) == 0, "the owners paid price + working capital")
	t.check(_no_overdraft(e, fr) == "", "no account overdrawn (%s)" % _no_overdraft(e, fr))
	t.check(e.ledger.money_supply() == m0, "money total unchanged (%d -> %d)" % [m0, e.ledger.money_supply()])
	t.check(e.check_invariants().is_empty(), "invariants hold (%s)" % str(e.check_invariants()))

## A company that owes its crew: the town pays wages first out of the company's cash, so only the rest reaches the
## treasury; the buy-out is refused unless the treasury can pay the family from that, and never ends below zero.
func test_freight_money_nationalize_owed_wages_treasury_never_negative(t) -> void:
	var r := _new_econ()
	var e = r[0]
	var host = r[1]
	var fr = e.freight
	var c: int = fr.found(BARGE)
	var ln: int = fr.add_line(c, BARGE, 4, 60, true) if c >= 0 else -1
	t.check(c >= 0 and ln >= 0, "barge company with a line")
	if ln < 0:
		return
	var cash: int = e.ledger.bal(fr.co_acct[c])
	t.check(cash > 0, "the company holds its working capital %d" % cash)
	var co_w: PackedInt64Array = fr.co_owe_w
	co_w[c] = cash                                    # it owes its crew all its cash (test-only)
	fr.co_owe_w = co_w
	var price: int = fr.buyout_price(c)
	t.check(price > 0, "buy-out price %d" % price)
	var sink: int = e.firms.reserve_acct()
	# 1) Treasury + company cash covers the price, but after the crew is paid it does not: refused, nothing moves.
	_set_bal(e, DE.ACC_GOV, price - mini(cash, price) / 2, sink)
	var h0: int = e.state_hash()
	t.check(e.apply_command(CE.freight_nationalize(0, c), host) != "", "the treasury cannot pay once the crew is paid")
	t.check(fr.co_st[c] == FR.CO_ACTIVE and e.state_hash() == h0, "refused: no state changed")
	t.check(e.ledger.bal(DE.ACC_GOV) >= 0, "refused: treasury %d not negative" % e.ledger.bal(DE.ACC_GOV))
	# 2) Treasury exactly the price: the crew is paid first, the family gets the price, the treasury ends at zero.
	_set_bal(e, DE.ACC_GOV, price, sink)
	var m0: int = e.ledger.money_supply()
	var hh0: int = e.ledger.bal(DE.ACC_HH)
	var w0: int = e.ledger.bal(fr.fam_acct[fr.co_fam[c]])
	t.check(e.apply_command(CE.freight_nationalize(0, c), host) == "", "the town nationalises the company")
	t.check(fr.co_st[c] == FR.CO_GONE, "the company is gone")
	t.check(e.ledger.bal(DE.ACC_HH) - hh0 == cash, "the crew was paid its wages first (%d)" % (e.ledger.bal(DE.ACC_HH) - hh0))
	t.check(e.ledger.bal(fr.fam_acct[fr.co_fam[c]]) - w0 == price, "the family got the buy-out price")
	t.check(e.ledger.bal(DE.ACC_GOV) == 0, "treasury %d, never below zero" % e.ledger.bal(DE.ACC_GOV))
	t.check(_no_overdraft(e, fr) == "", "no account overdrawn (%s)" % _no_overdraft(e, fr))
	t.check(e.ledger.money_supply() == m0, "money total unchanged (%d -> %d)" % [m0, e.ledger.money_supply()])
	t.check(e.check_invariants().is_empty(), "invariants hold (%s)" % str(e.check_invariants()))
