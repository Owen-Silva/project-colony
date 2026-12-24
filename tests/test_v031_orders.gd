extends RefCounted
## Lane orders-hard (v0.3.1): what one player may ask for in one order.
## Contracts: a sane quantity and deadline, money that never wraps, sector buildings only, at most 64 running.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Contracts = preload("res://sim/econ/contracts.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Officials = preload("res://sim/econ/officials.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const TestEconUI = preload("res://tests/test_econ_ui.gd")

# --- Contracts ----------------------------------------------------------------------------------------------------

func _econ() -> Array:
	var host = Host.new(7, 2000)
	var e = Econ.new()
	e.debug_checks = true
	e.charter(host.colony.econ_charter_input(), 0)
	return [e, host]

func _firm(e, kind: String, lvl: int, stock: int) -> int:
	var fid: int = e.firms.create(kind, 0, DE.ACC_HH + DE.Cls.OWN)
	e.firms.activate(fid, lvl)
	e.firms.inv_out[fid] = stock
	return fid

func _supply(more := {}) -> Dictionary:
	var sp := {"kind": "supply", "budget": 50000, "good": "planks", "qty": 10, "days": 3}
	sp.merge(more, true)
	return sp

func _build(more := {}) -> Dictionary:
	var sp := {"kind": "build", "budget": 50000, "bkind": String(DE.SECTORS[0].kind), "cell": -1, "days": 30}
	sp.merge(more, true)
	return sp

func _why(sp) -> String:
	return CE.validate(CE.normalize({"type": "econ_post_contract", "tick": 1, "spec": sp}))

func test_contract_quantity_and_days(t) -> void:
	for ok in [_supply(), _supply({"days": 3650, "qty": 1000000000}), _supply({"days": 0}), _supply({"qty": 1}),
			_build(), _build({"days": 3650})]:
		t.check(_why(ok) == "", "taken: %s (%s)" % [ok, _why(ok)])
	for bad in [_supply({"days": 3651}), _supply({"days": 100000}), _supply({"days": -1}), _supply({"days": 1 << 62}),
			_supply({"qty": 1000000001}), _supply({"qty": 0}), _supply({"qty": -5}), _supply({"qty": 1 << 62}),
			_supply({"qty": "9"}), _supply({"good": 5}), _supply({"good": null}), _supply({"kind": 5}), _supply({"kind": "road"}),
			_supply({"days": []}), _build({"days": 3651})]:
		t.check(_why(bad) != "", "refused: %s" % bad)
	var p := _econ()
	t.check(p[0].apply_command(CE.post_contract(0, _supply({"days": 100000})), null) != "" and p[0].contracts.items.is_empty(),
		"the economy itself refuses it, and nothing is posted")

## The money sums at the corners of what may be asked: never negative, and today's result wherever the plain sum fits.
func test_contract_money_never_wraps(t) -> void:
	var top: int = DE.MONEY_LIMIT
	for a in [0, 1, 9999, 10000, 10001, 123456789, 1 << 38]:
		for bp in [1, 1000, 9999, 10000, 14999, 46500]:
			t.check(Contracts._scaled(a, bp) == a * bp / DE.BP, "scaled %d %d" % [a, bp])
			t.check(Contracts._bp(a, bp) == F.mulbp(a, bp), "bp %d %d" % [a, bp])
		for w in [[0, 7], [3, 7], [7, 7], [999, 1000], [1, 3000]]:
			t.check(Contracts._share(a, w[0], w[1]) == F.muldiv(a, w[0], w[1]), "share %d %s" % [a, w])
		for n in [0, 1, 1000]:
			t.check(Contracts._times(a, n) == a * n, "times %d %d" % [a, n])
	for a in [top - 1, top]:
		for bp in [10000, 14999, 46500]:       # 46500: best value with the longest deadline
			var v: int = Contracts._scaled(a, bp)
			t.check(v >= a and v < a * 5, "scaled at the top: %d" % v)
		t.check(Contracts._share(a, 1000000000, 1000000000) == a, "all delivered is all paid")
		t.check(Contracts._share(a, 999999999, 1000000000) < a and Contracts._share(a, 999999999, 1000000000) > a / 2, "nearly all")
		t.check(Contracts._bp(a, 1000) == a / 10 or Contracts._bp(a, 1000) == a / 10 + 1, "a tenth")
	for unit in [1, 1000, top / 1000000000, top / 1000000000 + 1, 1 << 40, top]:
		for n in [1, 1000000000]:
			var v: int = Contracts._times(unit, n)
			t.check(v > 0 and v <= top, "a price of %d x %d is %d" % [unit, n, v])

## A huge quantity at a price that made qty x price wrap: no bid at or below nothing, and none above the budget.
func test_contract_no_bid_for_nothing(t) -> void:
	var p := _econ()
	var e = p[0]
	for i in 3:
		_firm(e, "sawmill", 3, 1000000000)
	e.firms.vc_unit.fill(0)                  # a maker without its own unit cost asks the market price
	var g: int = DE.good("planks")
	var bids := 0
	for unit in [1, 1000, 9223372037, 9300000000, 18446744074, 1 << 40, 1 << 52]:
		e.market.prices[g] = unit
		for days in [1, 3650]:
			var it: Dictionary = e.contracts._new_item(0, 0, _supply({"qty": 1000000000, "days": days, "budget": DE.MONEY_LIMIT - 1}), false, -1)
			for b in e.contracts._bids(it):
				bids += 1
				t.check(int(b.price) > 0 and int(b.price) < DE.MONEY_LIMIT, "price %d at %d a unit" % [int(b.price), unit])
	print("  [v031-orders] bids at the corners: %d" % bids)
	t.check(bids > 0, "somebody bids at the low prices")

## A state building is a sector's (or the house public works build) and never on a cell the player names.
func test_contract_builds_sectors_only(t) -> void:
	for s in DE.SECTORS:
		t.check(_why(_build({"bkind": String(s.kind)})) == "", "the page's own: %s" % s.kind)
	t.check(_why(_build({"bkind": Officials.WORKS_KIND})) == "", "what the works minister builds")
	for k in ["storage", "wall", "town_hall", "castle_of_dreams", "", 5, null, []]:
		t.check(_why(_build({"bkind": k})) != "", "refused: %s" % [k])
	for c in [0, 5, -2, 1 << 62, "5", []]:
		t.check(_why(_build({"cell": c})) != "", "a named cell is refused: %s" % [c])
	var p := _econ()
	t.check(p[0].apply_command(CE.post_contract(0, _build({"cell": 5})), null) != "" and p[0].contracts.items.is_empty(), "nothing posted")

## The 65th running contract is refused in words, a finished one makes room, an older save keeps what it has, and the
## rest of a failed contract is tendered again whatever the count is.
func test_contract_most_running(t) -> void:
	var p := _econ()
	var ct = p[0].contracts
	var most: int = Contracts.ACTIVE_MAX
	for i in most:
		if ct.post(_supply({"budget": 1, "qty": 1})) < 0:
			t.check(false, "contract %d refused: %s" % [i + 1, ct.last_error()])
			return
	t.check(ct.active_count() == most, "%d running" % ct.active_count())
	t.check(ct.post(_supply({"budget": 1})) == -1 and ct.last_error() == Contracts.FULL % most, "the next one: %s" % ct.last_error())
	t.check(p[0].apply_command(CE.post_contract(0, _supply({"budget": 1})), null) == Contracts.FULL % most, "the player reads why")
	t.check(ct.post_state(DE.good("planks"), 5, 3, 1) == -1 and ct.items.size() == most, "nor does the state office post one")
	ct.items[0].state = "awarded"
	t.check(ct.active_count() == most, "a signed one counts")
	ct.items[0].state = "done"
	t.check(ct.post(_supply({"budget": 1})) >= 0 and ct.active_count() == most, "a finished one makes room")
	for i in 5:
		ct._post(_supply({"budget": 1}), DE.Cause.PLAYER, false, -1)     # (as an older save may hold)
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(p[0].to_dict())))
	t.check(e2.contracts.active_count() == most + 5, "a save keeps all of its %d" % e2.contracts.active_count())
	var it: Dictionary = ct.items[3]
	it.state = "awarded"
	it.spec.budget = 1000
	it.fid = _firm(p[0], "sawmill", 1, 0)
	ct._fail(p[0], it, 0, DE.Cause.CONTRACT)
	t.check(String(it.state) == "failed" and ct.active_count() == most + 5, "a failed one's rest is tendered again")

## The Contracts page says the same words and sends nothing.
func scene_test_contract_page_says_full(t) -> void:
	var ui = TestEconUI.new()
	var s = ui._screen(t, "boom")
	s.open(null)
	for n in [Contracts.ACTIVE_MAX, Contracts.ACTIVE_MAX - 1]:
		var fk: Dictionary = Fake.make("boom")
		var one: Dictionary = (fk.contracts.items[0] as Dictionary).duplicate(true)
		one.state = "open"
		fk.contracts.items = []
		for i in n:
			var c: Dictionary = one.duplicate(true)
			c.cid = i
			fk.contracts.items.append(c)
		s.use_fake(fk)
		s.show_page("contracts")
		for hook in ["_t_post_build", "_t_post_supply"]:
			s.sent.clear()
			s.pages["contracts"].call(hook)
			var full: bool = n >= Contracts.ACTIVE_MAX
			t.check(s.sent.size() == (0 if full else 1), "%s with %d running: sent %s" % [hook, n, s.sent])
			t.check((s.status_label.text == Contracts.FULL % n) == full, "it reads: %s" % s.status_label.text)
	ui._free(s)
