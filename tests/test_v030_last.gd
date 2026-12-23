extends RefCounted
## Lane v030-last: the last repairs before v0.3.0. A number where an order's people belong, and numbers that are not
## finite. Never put a big number where a list of ids belongs in here: without the repair the machine counts up to it.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")
const TestOrders = preload("res://tests/test_orders.gd")

# --- 7: an order whose people are no list -------------------------------------------------------------------------

func _order(tick: int, ids, at: Vector2i) -> Dictionary:
	return {"type": "order", "tick": tick, "op": "target", "ids": ids, "x": at.x, "y": at.y}

## `for v in 5` runs 0..4, so without the repair a bare 5 sends the first colonists off.
func test_order_number_for_ids_orders_nobody(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	TestOrders._clear(s, -4, -5, 9, 5)
	var tree: Vector2i = TestOrders._plant(s, [Vector2i(5, 0)])[0]
	var id: int = TestOrders._ids(s)[0]
	t.check(id < 5, "a colonist a count to 5 reaches (id %d)" % id)
	s.orders.apply(s, _order(s.tick, 5, tree))
	t.check(not s.orders.has(id), "the loop itself: 5 is nobody")
	s.enqueue(_order(s.tick, 5, tree))
	s.step()
	t.check(not s.orders.has(id), "as a command: 5 is nobody")
	t.check(TestOrders._has_event(s, "Can't order that"), "and its sender reads why")
	s.enqueue(_order(s.tick, [id], tree))
	s.step()
	t.check(s.orders.has(id), "the same order with a list is carried out")

func test_order_ids_checked(t) -> void:
	var at := Vector2i(10, 10)
	var full: Array = []
	for i in CmdCheck.IDS_MAX:
		full.append(i + 1)
	for bad in [5, 5.0, "x", null, {}, [1.5], [[1]], ["1"], [-1], [NAN], full + [CmdCheck.IDS_MAX + 1]]:
		t.check(CmdCheck.refusal(_order(1, bad, at)) != "", "refused: %s" % str(bad).left(40))
	for ok in [[], [1], [1.0, 2.0], full]:
		t.check(CmdCheck.refusal(_order(1, ok, at)) == "", "taken: %s" % str(ok).left(40))
	t.check(CmdCheck.refusal({"type": "order", "tick": 1, "op": "stop"}) == "", "no ids at all is taken")
	t.check(CmdCheck.IDS_MAX > Defs.POP_MAX, "everyone in a colony can be ordered at once")
	t.check(CmdCheck.refusal(JSON.parse_string(JSON.stringify(_order(1, full, at)))) == "", "and after the trip as JSON")

# --- 7: a number that is not finite -------------------------------------------------------------------------------

## What the engine makes of such numbers is printed, not judged: the host drops the command whatever it is.
func test_not_finite_numbers_dropped(t) -> void:
	print("  [v030-last] INF and NAN as text: %s, read back: %s; 1e999 reads as: %s" % [JSON.stringify({"a": INF, "b": NAN}),
		JSON.parse_string(JSON.stringify({"a": INF, "b": NAN})), JSON.parse_string("{\"a\":1e999}")])
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(60)
	var good := Commands.attack(0, false)
	t.check(L.host._allowed(1, [{"type": "move", "x": INF}]).is_empty(), "INF in a field")
	t.check(L.host._allowed(1, [{"type": "move", "x": -INF}]).is_empty(), "minus INF in a field")
	t.check(L.host._allowed(1, [{"type": "move", "a": [1, {"b": [2.5, [NAN]]}]}]).is_empty(), "NaN deep in a list")
	t.check(L.host._allowed(1, [good, {"type": "move", "x": INF}, good]).size() == 2, "its neighbours stay")
	t.check(L.host._allowed(1, [{"type": "move", "x": 1.5, "a": [0.0, -3.25]}]).size() == 1, "an ordinary fraction is fine")
	L.dispose()
