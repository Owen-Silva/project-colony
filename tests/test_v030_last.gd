extends RefCounted
## Lane v030-last: the last repairs before v0.3.0. A number where an order's people belong, and numbers that are not
## finite. Never put a big number where a list of ids belongs in here: without the repair the machine counts up to it.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")
const TestOrders = preload("res://tests/test_orders.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const JobsCore = preload("res://tests/test_citizens_jobs_core.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const L5 = preload("res://tests/test_econ_l5.gd")
const Households = preload("res://sim/econ/households.gd")
const DevCity = preload("res://sim/dev_city.gd")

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

# --- 5: the skill the screens name is the skill the job asks for --------------------------------------------------

## For every job with a requirement: a worker with exactly the named skill (and the credential where both are needed,
## without it where one is enough) is taken, one level below is not. The teaching and healing posts take anybody on the
## works crew (HostColony.OPEN_POST_KINDS); their rule still holds for a family's own hires, so it is checked too.
func test_named_skill_is_the_one_asked_for(t) -> void:
	var pair: Array = JobsCore.new()._colony(3, true)
	var cit = pair[1]
	var aid: int = JobsCore.new()._adults(pair[0], cit, 0)[0]
	for kind: String in DC.QUAL_OF_KIND:
		var q: Array = DC.QUAL_OF_KIND[kind]
		var nm: String = DC.SKILL_NAMES[int(q[0])]
		for s in DC.SK_COUNT:
			cit.sk.set_level(aid, s, 0, 1)
		cit.sk.cred[aid] = int(q[2]) if int(q[3]) == DC.QM_AND else 0
		cit.sk.set_level(aid, int(q[0]), int(q[1]), 1)
		t.check(cit.jobs_qualifies(aid, kind), "%s: %s %d is taken" % [kind, nm, int(q[1])])
		if int(q[1]) > 0:
			cit.sk.set_level(aid, int(q[0]), int(q[1]) - 1, 1)
			t.check(not cit.jobs_qualifies(aid, kind), "%s: %s %d is not" % [kind, nm, int(q[1]) - 1])
			var need := "%s %d" % [nm, int(q[1])]
			t.check(HostColony.qual_why(kind).contains(need) and UiApi.needs_text(kind).contains(need), "%s: both texts name it" % kind)
		else:
			cit.sk.cred[aid] = 0
			t.check(not cit.jobs_qualifies(aid, kind), "%s: not without the credential" % kind)
	for kind: String in ["school", "university", "clinic"]:
		t.check(HostColony.OPEN_POST_KINDS.has(kind), "%s: a post open to the whole crew" % kind)
	t.check(UiApi.needs_text("mine") == "Gathering 40 or School", "the mine: '%s'" % UiApi.needs_text("mine"))

# --- 1: the exchange's count of companies --------------------------------------------------------------------------

## Three new companies in the middle of a quarter, then a save and a load. The loaded exchange counts its companies anew;
## the one that ran on must work with the same count, or the market's mood (bankruptcies per company) parts from day 1.
func test_mirror_exchange_company_count(t) -> void:
	var l5 = L5.new()
	var h = l5._open_econ(13)[0]
	t.check(h.exchange.is_open, "the case is set up: the exchange is open")
	h.stats.force[DE.Ind.BANKRUPT_Y] = 3
	for i in 3:                          # one of them is looked at on each day of the quarter
		l5._firm(h, "bakery", 3000000, 50000000)
	l5._days(h, 27, 28)
	var l = l5._econ(13, 3000)[0]
	for k in ["pq", "rq", "eq", "ser", "dead", "stake", "dirs", "next_ser"]:
		var v = h.firms.get(k)
		l.firms.set(k, v.duplicate(true) if typeof(v) == TYPE_DICTIONARY else v)
	l.stats.force = h.stats.force.duplicate()
	l.from_dict(JSON.parse_string(JSON.stringify(h.to_dict())))
	print("  [mirror] companies: ran on %d, loaded %d" % [h.exchange.n_alive, l.exchange.n_alive])
	t.check(l.canonical() == h.canonical(), "equal right after the load")
	for d in range(28, 34):
		l5._days(h, d, d + 1)
		l5._days(l, d, d + 1)
		var a: Array = [Array(h.exchange.mac), h.exchange.index()]
		var b: Array = [Array(l.exchange.mac), l.exchange.index()]
		var same: bool = JSON.stringify(h.exchange.to_dict()) == JSON.stringify(l.exchange.to_dict())
		t.check(same, "MIRROR exchange company count: day %d, mood and index ran on %s, loaded %s" % [d, a, b])
		if not same:
			break

# --- 3: the Developed city's quick history keeps its people ---------------------------------------------------------

## An economy that only loses people, GONE a day, and whose exchange opens after `open_after` days. (The real city on the
## seed that never opened is test_dev_city's scene_test_dev_city_main_lands, seed 4243.)
class Shrinking:
	const GONE := 7
	var households = Households.new()
	var exchange := {"is_open": false}
	var hours := 0
	var open_after := 1 << 20

	func _init() -> void:
		households.reset()
		households.pop_c = PackedInt64Array([1800, 200, 60, 40])
		households.host_pop = 2000           # (not the economy's 2,100: the two drift apart in play)
		households.beds = 2200

	func hour(_sim) -> void:
		hours += 1
		if hours % DE.HOURS_PER_DAY == 0:
			households.pop_c[DE.Cls.LAB] -= GONE
			exchange["is_open"] = hours / DE.HOURS_PER_DAY >= open_after

func test_dev_city_history_keeps_its_people(t) -> void:
	var e = Shrinking.new()
	var low: Array = [2100]
	var watch := func(x, _d) -> void:
		low[0] = mini(low[0], x.households.pop_total())
	var r: Dictionary = DevCity.run_to_open({"colony": {"econ": e}}, watch, 24)
	t.check(int(r.open_day) == -1 and int(r.days) == 24, "24 days run, never open: %s" % r)
	t.check(int(low[0]) == 2100 - DE.QUARTER_DAYS * Shrinking.GONE, "never more than a quarter's leavers short (lowest %d)" % low[0])
	t.check(e.households.pop_total() == 2100, "full again at the quarter's end (%d)" % e.households.pop_total())
	t.check(e.households.host_pop == 2000, "the host's own count is not touched (%d)" % e.households.host_pop)
	var o = Shrinking.new()
	o.open_after = 6
	r = DevCity.run_to_open({"colony": {"econ": o}}, Callable(), 24)
	t.check(int(r.open_day) == 6 and int(r.days) == 6 + DevCity.AFTER_OPEN_DAYS, "opens on day 6: %s" % r)
	var left: int = 2100 - (int(r.days) - DE.QUARTER_DAYS) * Shrinking.GONE
	t.check(o.households.pop_total() == left, "once open nobody is added (%d of %d)" % [o.households.pop_total(), left])
