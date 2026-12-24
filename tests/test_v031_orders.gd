extends RefCounted
## Lane orders-hard (v0.3.1): what one player may ask for in one order, and how many costly orders the host takes.
## Contracts: a sane quantity and deadline, money that never wraps, sector buildings only, at most 64 running.

const DE = preload("res://sim/econ/defs_econ.gd")
const F = preload("res://sim/econ/fixed.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Contracts = preload("res://sim/econ/contracts.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Host = preload("res://sim/econ/host_stub.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Commands = preload("res://sim/commands.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")
const Officials = preload("res://sim/econ/officials.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const TestEconUI = preload("res://tests/test_econ_ui.gd")
const ArmsMarket = preload("res://sim/army/arms_market.gd")
const TestMarket = preload("res://tests/test_arms_market.gd")
const Barracks = preload("res://sim/army/barracks.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Trade = preload("res://sim/trade.gd")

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

# --- Dates and lists (S6, S7) ----------------------------------------------------------------------------------------

## A date the ledger cannot hold wrapped to one long past. The furthest one taken is kept as asked.
func test_arms_request_latest_day(t) -> void:
	var h = TestMarket.Host.new()
	h.now = 41 * ArmsMarket.DAY + 5
	var m = ArmsMarket.new(h)
	var last: int = 41 + ArmsMarket.DUE_DAYS_MAX
	for d in [last + 1, 119305, 238609, 1 << 31, 1 << 62]:
		t.check(m.can_post(0, 1, d) == ArmsMarket.E_DUE_FAR and m.post(0, 1, d) == -1 and m.rq.is_empty(), "day %d: %s" % [d, m.can_post(0, 1, d)])
	t.check(m.can_post(0, 1, last) != ArmsMarket.E_DUE_FAR and (last + 1) * ArmsMarket.DAY < 1 << 31, "day %d fits" % last)

func test_discharge_list_has_an_end(t) -> void:
	var most: int = Barracks.DISCHARGE_MAX
	t.check(most >= 4 * AD.SQUAD_MAX, "a whole squad and more: %d" % most)
	t.check(Barracks.validate(Commands.discharge(0, range(most))) == "", "%d at once" % most)
	t.check(Barracks.validate(Commands.discharge(0, range(most + 1))) == Barracks.E_MANY, "one more is refused")
	t.check(Barracks.validate(Commands.discharge(0, range(200000), 1)) == Barracks.E_MANY, "a squad's number does not help")

# --- Costly orders (F3) --------------------------------------------------------------------------------------------

## What the guest's part of each bundle holds: [turn, commands].
class Bundles extends RefCounted:
	var got: Array = []
	var dropped: Array = []
	func add(text: String) -> void:
		var b: Dictionary = JSON.parse_string(text)
		for e in b.get("c", []):
			if int(e[0]) == 1:
				got.append([int(b.u), e[1]])
	func drop(_pid: int, why: String) -> void:
		dropped.append(why)

func _guest(b: Bundles):
	var L = TestLockstep.Loop.new(4242)
	L.run(20)
	L.join()
	L.run(60)
	L.host.bundle_out.connect(b.add)
	L.host.letter_dropped.connect(b.drop)
	return L

func _lines(from: int, n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(Commands.line(0, 1, 2, 2, [], 2, [[5, 900], [40, 900]], from + i))
	return out

func _patrol(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append(Commands.army_order(0, [0], "patrol", 5 + i, 900, -1, i > 0))
	return out

## 60 water routes at once: at most a turn's worth goes into each bundle, the rest follows in order, with what was
## ordered after them; both worlds stay the same.
func test_costly_orders_wait_their_turn(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var fit: int = Lockstep.COST_PER_TURN / Lockstep.COST_ROUTE
	t.check(fit >= 2, "two routes fit in one turn: %d" % fit)
	var cmds := _lines(1, 30) + [Commands.set_target(0, 7, 5)] + _lines(31, 30)
	L.host.host_input(1, L.host.turn + 1, JSON.parse_string(JSON.stringify(cmds)))
	L.run(60)
	var seen: Array = []
	for e in b.got:
		var here := 0
		for c in e[1]:
			here += 1 if c.type == "line" else 0
			seen.append(int(c.n))
		t.check(here <= fit, "turn %d holds %d routes" % [e[0], here])
	var want: Array = range(1, 31) + [5] + range(31, 61)
	t.check(seen == want, "every order came once, in order: %s" % [seen])
	t.check(b.dropped.is_empty() and L.host._wait.is_empty(), "none dropped, none left: %s" % [b.dropped])
	t.check(L.desyncs.is_empty(), "both worlds the same: %s" % [L.desyncs])
	L.dispose()

## A way the simulation has to plan takes a whole turn; the quickest hand (two routes in one turn, or a patrol
## of eight points for the army) never waits.
func test_costly_orders_by_hand_never_wait(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	for i in 20:
		L.host.host_input(1, L.host.turn, JSON.parse_string(JSON.stringify(_lines(1, 2) if i % 2 == 0 else _patrol(8))))
		L.run(1)
		t.check(L.host._wait.is_empty(), "turn %d: nothing waits" % i)
	b.got.clear()
	L.host.host_input(1, L.host.turn + 1, JSON.parse_string(JSON.stringify([Commands.unload_at(0, 1, 5, 900),
		Commands.unload_at(0, 1, 6, 900), Commands.return_to_base(0, 1)])))
	L.run(12)
	var turns: Array = []
	for e in b.got:
		t.check(e[1].size() == 1, "one planned way a turn: %s" % [e])
		turns.append(e[0])
	t.check(turns.size() == 3, "all three came: %s" % [turns])
	t.check(L.desyncs.is_empty(), "both worlds the same: %s" % [L.desyncs])
	L.dispose()

## A flood of them, with cheap orders between: what waits is gone WAIT_TURNS after the last order, and the sender is told.
func test_costly_orders_flood_is_told(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var flood: Array = []
	for i in 2000:
		flood.append(Commands.unload_at(0, 1, 5, 900))
		flood.append(Commands.set_target(0, 7, i))
	_send(L, flood)
	L.run(1)
	t.check(b.dropped == ["many"], "the sender is told: %s" % [b.dropped])
	for i in 12:
		_send(L, _lines(1, Lockstep.CMD_PER_TURN))
		L.run(1)
		t.check(L.host._wait[1].size() <= 2 * Lockstep.WAIT_TURNS + 2, "%d wait" % L.host._wait[1].size())
	t.check(b.dropped.count("many") == b.dropped.size(), "for no other reason: %s" % [b.dropped])
	var last: int = L.host.turn
	L.run(Lockstep.WAIT_TURNS + 2)
	t.check(L.host.turn > last + Lockstep.WAIT_TURNS, "the host went on: %d turns" % (L.host.turn - last))
	t.check(L.host._wait.is_empty() and int(b.got[-1][0]) <= last + Lockstep.WAIT_TURNS, "the last one %d turns later" % (int(b.got[-1][0]) - last))
	t.check(L.desyncs.is_empty(), "both worlds the same: %s" % [L.desyncs])
	_send(L, _lines(1, 60))
	L.run(1)
	t.check(L.host._wait.has(1), "some wait again")
	L.host.host_remove_player(1)
	t.check(not L.host._wait.has(1), "a player who left leaves none behind")
	L.dispose()

## The pile a client sends after the world stood still for a load: cheap orders, as many as one burst. None is dropped.
func test_costly_orders_after_a_load(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var pile: Array = _lines(0, 3)
	for i in Lockstep.CMD_BURST - 3:
		pile.append(Commands.set_target(0, 7, i))
	_send(L, pile)
	L.run(30)
	var n := 0
	for e in b.got:
		n += e[1].size()
	t.check(n == Lockstep.CMD_BURST and b.dropped.is_empty() and L.host._wait.is_empty(), "%d came: %s" % [n, b.dropped])
	L.dispose()

## From the guest, for the next turn, as the wire brings it: read from text, with its real size.
func _send(L, cmds: Array) -> int:
	var text := JSON.stringify(cmds)
	var bytes := text.to_utf8_buffer().size()
	L.host.host_input(1, L.host.turn, JSON.parse_string(text), bytes)
	return bytes

## A cheap order of about 7 KB as sent, 9 KB as the bundle writes it.
func _big(tag: int) -> Dictionary:
	return Commands.garrison(0, tag, 900, range(100000, 101000))

func _written(cmds: Array) -> int:
	var n := 0
	for c in cmds:
		n += JSON.stringify(c).to_utf8_buffer().size()
	return n

## Big cheap orders behind costly ones pile up while the costly ones leave one a turn. They must not leave all at once:
## by price alone 210 fit in a turn, whatever their size, and the bundle would outgrow the send buffer.
func test_waiting_orders_leave_by_size(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var refused: Array = []
	L.host.input_refused.connect(func(_s, why): refused.append(why))
	var pile: Array = []
	for i in 35:
		pile.append(Commands.unload_at(0, 1, 5, 900))
	for i in 70:
		pile.append(_big(i))
	var first := _send(L, pile)
	t.check(first > Lockstep.BYTES_BURST * 9 / 10 and first <= Lockstep.BYTES_BURST, "nearly a whole burst: %d" % first)
	L.run(1)
	for i in 30:
		var more := _send(L, [_big(70 + i)])
		t.check(more <= Lockstep.BYTES_PER_TURN, "within what a turn may bring: %d" % more)
		L.run(1)
	L.run(20)
	var tags: Array = []
	var most := 0
	for e in b.got:
		most = maxi(most, _written(e[1]))
		for c in e[1]:
			if c.type == "garrison":
				tags.append(int(c.x))
	print("  [v031-orders] most bytes of one player in a bundle: %d" % most)
	t.check(most <= Lockstep.BYTES_BURST, "one bundle holds %d bytes of one player" % most)
	t.check(tags == range(100), "every order came once, in order: %s" % [tags])
	t.check(refused.is_empty() and b.dropped.is_empty() and L.host._wait.is_empty(), "none refused, none left: %s %s" % [refused, b.dropped])
	t.check(L.desyncs.is_empty(), "both worlds the same: %s" % [L.desyncs])
	L.dispose()

## The bytes that wait have an end too, and the sender is told.
func test_waiting_orders_have_a_size_limit(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var pile: Array = []
	for i in 250:
		pile.append(Commands.unload_at(0, 1, 5, 900))
	for i in 68:
		pile.append(_big(i))
	t.check(_send(L, pile) <= Lockstep.BYTES_BURST, "one burst")
	var most := 0
	for i in 70:
		L.run(1)
		var n := 0
		for e in L.host._wait.get(1, []):
			n += JSON.stringify(e[0]).to_utf8_buffer().size()
		most = maxi(most, n)
		_send(L, [_big(i)])
	t.check(most <= Lockstep.BYTES_WAIT and most > Lockstep.BYTES_WAIT * 9 / 10, "%d bytes waited" % most)
	t.check(b.dropped.size() > 0 and b.dropped.count("many") == b.dropped.size(), "the sender is told: %s" % [b.dropped])
	L.dispose()

## What a quick hand really does: every order comes, none is refused, and none waits longer than half a second.
func test_quick_hands_wait_half_a_second_at_most(t) -> void:
	var all: Array = range(1, 201)
	var ways: Array = []
	for i in 3:
		ways.append(Trade.cmd_route(0, 1, 9001 + i, [[5, 900], [40, 900]]))
	var army: Array = [Commands.wall(0, 5, 900, 205, 900, 0)]
	for i in 5:
		army.append(Commands.army_order(0, [0, 1, 2, 3], "move", 20 + i, 900))
	var clicks: Array = []
	for i in 10:
		clicks.append(Commands.order(0, "move", all, 20 + i, 900))
	for c in [["200 people, ten clicks in a second", clicks, 3], ["200 people, ten clicks at once", clicks, 0],
			["a long wall and five army orders", army, 3], ["the same at once", army, 0],
			["three trade routes right after each other", ways, 3], ["the same at once", ways, 0],
			["all of it at once", clicks + army + ways, 0]]:
		var b := Bundles.new()
		var L = _guest(b)
		var refused: Array = []
		L.host.input_refused.connect(func(_s, why): refused.append(why))
		var sent: Array = []
		for cmd in c[1]:
			sent.append(L.host.turn)
			_send(L, [cmd])
			if c[2] > 0:
				L.run(c[2])
		L.run(30)
		var came: Array = []
		for e in b.got:
			for cmd in e[1]:
				came.append([int(e[0]), JSON.stringify(cmd)])
		t.check(came.size() == sent.size(), "%s: %d of %d came" % [c[0], came.size(), sent.size()])
		var worst := 0
		for i in mini(came.size(), sent.size()):
			t.check(came[i][1] == JSON.stringify(JSON.parse_string(JSON.stringify(c[1][i]))), "%s: number %d in its place" % [c[0], i])
			worst = maxi(worst, came[i][0] - sent[i])
		print("  [v031-orders] %s: longest wait %d turns" % [c[0], worst])
		t.check(worst <= Lockstep.TURN_HZ / 2, "%s: %d turns" % [c[0], worst])
		t.check(refused.is_empty() and b.dropped.is_empty(), "%s: nothing refused: %s %s" % [c[0], refused, b.dropped])
		t.check(L.desyncs.is_empty(), "%s: both worlds the same" % c[0])
		L.dispose()

## The price of an order reads fields of any type.
func test_costly_orders_price(t) -> void:
	for ty in ["unload_at", "return_to_base", "trade", "line", "order", "attack", "", "nonsense"]:
		for v in ["", [], {}, -1, 1 << 62, 1e308, null, [5], "route"]:
			var c := Lockstep.cost_of({"type": ty, "pts": v, "op": v})
			t.check(c > 0 and c <= Lockstep.COST_PER_TURN, "%s %s costs %d" % [ty, v, c])
	for ty in Lockstep.COST:
		t.check(Commands.scope_of(ty) == Commands.PLAYER, "%s is an order players give" % ty)

func _zone(x0, y0, x1, y1) -> Dictionary:
	return {"type": "cit_zone", "zone": "homes", "x0": x0, "y0": y0, "x1": x1, "y1": y1}

## Land use is priced by the size of its box: the whole colony took 4.5 ms (tools/qa/orders_cost.gd), a small box 0.1.
func test_land_use_price_follows_the_box(t) -> void:
	var whole := Lockstep.cost_of(_zone(0, 0, 128, 128))
	t.check(whole >= 45 and whole <= 60, "the whole colony costs %d" % whole)
	t.check(Lockstep.cost_of(_zone(-20000, -9000, 20000, 9000)) == whole, "a box beyond the colony costs no more")
	for b in [[1, 1, 1], [3, 3, 1], [11, 11, 2], [21, 21, 3], [65, 65, 13], [129, 3, 2], [3, 129, 8]]:   # wide, high, measured
		var c := Lockstep.cost_of(_zone(100, 900, 99 + b[0], 899 + b[1]))
		t.check(c >= b[2] and c < whole, "%d x %d costs %d, it took %d" % [b[0], b[1], c, b[2]])
		t.check(Lockstep.cost_of(_zone(99 + b[0], 899 + b[1], 100, 900)) == c, "%d x %d from the other corner" % [b[0], b[1]])
	t.check(Lockstep.cost_of(_zone(100, 900, 110, 910)) <= 3, "a small box is cheap")
	for v in ["", "7", [], {}, -1, 1 << 62, -(1 << 63), 1e308, -1e308, null, true]:
		for f in ["x0", "y0", "x1", "y1"]:
			var cmd := _zone(100, 900, 110, 910)
			cmd[f] = v
			var c := Lockstep.cost_of(cmd)
			t.check(c > 0 and c <= whole, "%s = %s costs %d" % [f, v, c])
	t.check(Lockstep.cost_of({"type": "cit_zone"}) > 0, "a box without corners has a price")

## Painting a district by hand never waits: small boxes as fast as a mouse makes them, and the whole colony each turn.
func test_land_use_by_hand_never_waits(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	for i in 30:
		var cmds: Array = [_zone(0, 0, 128, 128)] if i % 3 == 0 else []
		for k in 8:
			cmds.append(_zone(100 + i, 890 + k, 110 + i, 900 + k))
		L.host.host_input(1, L.host.turn, JSON.parse_string(JSON.stringify(cmds)))
		L.run(1)
		t.check(L.host._wait.is_empty(), "turn %d: nothing waits" % i)
	t.check(b.dropped.is_empty() and L.desyncs.is_empty(), "none dropped, both worlds the same: %s %s" % [b.dropped, L.desyncs])
	L.dispose()

## A flood of whole-colony boxes is spread out: no turn holds more than COST_PER_TURN pays for.
func test_land_use_flood_is_spread(t) -> void:
	var b := Bundles.new()
	var L = _guest(b)
	var cmds: Array = []
	for i in 40:
		cmds.append(_zone(0, 0, 128, 128))
	L.host.host_input(1, L.host.turn + 1, JSON.parse_string(JSON.stringify(cmds)))
	L.run(30)
	var came := 0
	for e in b.got:
		came += e[1].size()
		t.check(e[1].size() <= 9, "turn %d holds %d" % [e[0], e[1].size()])
	t.check(came == 40, "all came: %d" % came)
	L.dispose()
