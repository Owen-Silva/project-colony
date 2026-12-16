extends RefCounted
## Lane v023-j2: the write dialog's "Send by" picker (on foot / barge / ship / plane). A mode is greyed until I own its
## port (tooltip: the sim's no-port text); a barge / ship letter plans its berth-to-berth water route first (stepped, Send
## off, dropped on close); a plane shows its fuel; a recipient with no port of the kind gets the sim's "goes on foot"
## line and the letter walks; the gift is capped by the mode it really goes by. Every refusal shown before Send is
## compared with the very event the real sim posts for the same command (no retyped strings), and every sent command is
## applied to the real sim. World + ports: tests/test_letters_transport.gd (_duo, _ports with OpenWater, _wire).

const Letters = preload("res://sim/letters.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Transport = preload("res://sim/transport/transport.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const WriteDialog = preload("res://ui/letters/write_dialog.gd")
const LT = preload("res://tests/test_letters_transport.gd")

## A water planner stand-in (WaterRoute's surface: step(), done, reason, result).
class StubPlan extends RefCounted:
	var done := false
	var reason := 0
	var result: Array = []
	var finish_after := 1
	var steps := 0
	func step(_budget_usec: int) -> bool:
		steps += 1
		if steps >= finish_after:
			done = true
		return done

## A road search stand-in (CourierRoute.Job's surface).
class StubJob extends RefCounted:
	var done := false
	var keys := PackedInt32Array()
	var result := PackedInt32Array()
	var reason := 0
	func step(_budget_usec: int) -> bool:
		done = true
		keys = result
		return true

# ---------------------------------------------------------------------------------------------------- helpers

## What the real sim says to Owen for this letter command (its first event; "" = none). For refusals only (a refused
## letter changes nothing).
static func _sim_says(s, c: Dictionary) -> String:
	var cc := c.duplicate(true)
	cc["by"] = 0
	cc["tick"] = int(s.tick)
	s.events.clear()
	s.event_to.clear()
	s.enqueue_net(cc)
	s.apply_due()
	var ev := LT._events_for(s, 0)
	return String(ev[0]) if not ev.is_empty() else ""

static func _cmd(s, mode: int, text: String, res := "", n := 0, pts: Array = []) -> Dictionary:
	return Commands.letter(int(s.tick), 1, text, res, n, "", mode, pts)

static func _berths(s) -> Array:
	return [LT._berth(s, 0), LT._berth(s, 1)]

## The dialog on Owen's side, writing to Sam; sent commands land in `sent`.
static func _dialog(t, s, sent: Array):
	var wd = WriteDialog.new()
	t.root.add_child(wd)
	wd.open(s, 0, 1, {}, func(c): sent.append(c))
	return wd

static func _write(wd, text: String) -> void:
	wd.body.text = text
	wd._on_text()

static func _plan_fn(args: Array, plans: Array, reason := 0, result: Array = [], after := 3) -> Callable:
	return func(_w, a: Vector2i, b: Vector2i, deep: bool, rng: int):
		args.append([a, b, deep, rng])
		var p := StubPlan.new()
		p.finish_after = after
		p.reason = reason
		p.result = result.duplicate()
		plans.append(p)
		return p

static func _step(wd, n: int) -> void:
	for i in n:
		wd._process(0.0)

# ---------------------------------------------------------------------------------------------------- pure

func test_letters_fuel_for(t) -> void:
	var pts := AirRoute.route(Vector2i(10, 10), Vector2i(130, 10))
	t.check(Letters.fuel_for(DT.M_PLANE, pts) == Letters.plane_fuel(pts) and Letters.plane_fuel(pts) > 0,
		"plane: plane_fuel (%d)" % Letters.plane_fuel(pts))
	t.check(Letters.fuel_for(DT.M_SHIP, pts) == 0 and Letters.fuel_for(DT.M_BARGE, pts) == 0
		and Letters.fuel_for(DT.M_FOOT, []) == 0, "foot / barge / ship burn none")
	t.check(Letters.no_port_text(DT.M_SHIP) == "You have no harbour to send a ship from."
		and Letters.their_port_text("Sam", DT.M_PLANE) == "Sam has no airport, so the letter goes on foot."
		and Letters.cap_text(DT.M_BARGE) == "A barge carries at most 40 of a gift."
		and Letters.cap_text(DT.M_FOOT) == "A courier carries at most 20 of a gift.", "text helpers keep the sim's words")
	t.check(WriteDialog.water_finding_text("Sam") == "Finding a water route to Sam...", "finding text")

# ---------------------------------------------------------------------------------------------------- scene

func scene_test_send_by_picker_ports(t) -> void:
	var s = LT._duo(t, 7101)
	if s == null:
		return
	var sent: Array = []
	var wd = _dialog(t, s, sent)
	t.check(wd.mode == DT.M_FOOT and wd.mode_pick.selected == 0, "opens on foot")
	t.check(wd.mode_pick.item_count == 4, "four ways: %d" % wd.mode_pick.item_count)
	for i in [1, 2, 3]:
		var m: int = WriteDialog.MODES[i]
		t.check(wd.mode_pick.is_item_disabled(i) and wd.mode_pick.get_item_tooltip(i) == Letters.no_port_text(m),
			"no ports: %s greyed, why = %s" % [WriteDialog.MODE_NAMES[i], wd.mode_pick.get_item_tooltip(i)])
	t.check(not wd.mode_pick.is_item_disabled(0), "on foot always open")
	_write(wd, "Hello there.")
	wd.pick_mode(DT.M_SHIP)
	var want := _sim_says(s, _cmd(s, DT.M_SHIP, "Hello there."))
	t.check(want != "" and wd.reason_label.text == want and wd.send_btn.disabled,
		"no harbour: the sim's words before Send (%s | %s)" % [wd.reason_label.text, want])
	wd.send()
	t.check(sent.is_empty(), "nothing sent")
	# only a dock: barge opens, ship + plane stay greyed
	LT._ports(s, [DT.P_DOCK], LT.ALL)
	wd.pick_mode(DT.M_FOOT)
	t.check(not wd.mode_pick.is_item_disabled(1) and wd.mode_pick.get_item_tooltip(1) == "", "dock: barge open")
	t.check(wd.mode_pick.is_item_disabled(2) and wd.mode_pick.is_item_disabled(3), "dock only: ship + plane greyed")
	wd.close()
	wd.queue_free()

func scene_test_send_by_water_plan(t) -> void:
	var s = LT._duo(t, 7102)
	if s == null:
		return
	LT._ports(s, LT.ALL, LT.ALL)
	LT._give(s, 0, Defs.Res.LOGS, 300)
	var bb := _berths(s)
	var args: Array = []
	var plans: Array = []
	var sent: Array = []
	var wd = _dialog(t, s, sent)
	wd.plan_fn = _plan_fn(args, plans, 0, [bb[0], bb[1]])
	_write(wd, "Fish are in.")
	t.check(wd.plans == 0 and not wd.is_planning(), "on foot: no water plan")
	wd.pick_mode(DT.M_BARGE)
	t.check(wd.plans == 1 and wd.is_planning() and wd.is_processing(), "barge: a plan starts, processing on")
	var vd := DT.vdef(DT.V_BARGE)
	t.check(args.size() == 1 and args[0] == [bb[0], bb[1], bool(vd.get("deep", false)), int(vd.get("range", 0))],
		"berth to berth with the barge's draft + range: %s" % [args])
	t.check(wd.reason_label.text == WriteDialog.water_finding_text("Sam") and wd.send_btn.disabled,
		"status while planned: %s" % wd.reason_label.text)
	t.check(not wd.travel_label.visible, "no arrival time promised yet")
	wd.send()
	t.check(sent.is_empty(), "Send while planning sends nothing")
	_step(wd, 2)
	t.check(wd.is_planning(), "two steps: still planning")
	_step(wd, 1)
	t.check(not wd.is_planning() and not wd.is_processing(), "found: processing off")
	t.check(wd.reason_label.text == "" and not wd.send_btn.disabled, "found: Send on (%s)" % wd.reason_label.text)
	var want_t := LettersView.vessel_travel_text(DT.M_BARGE, "Sam", Transport.letter_ticks(DT.M_BARGE, bb))
	t.check(wd.travel_label.visible and wd.travel_label.text == want_t, "travel: %s" % wd.travel_label.text)
	t.check(wd.how_label.text == "Plain text. A courier takes it by barge.", "how: %s" % wd.how_label.text)
	# the gift cap follows the mode
	wd.pick_gift("logs")
	wd.set_amount(100)
	t.check(wd.amount == 40 and wd.amount_max_label.text == "of 40", "barge cap 40: %d %s" % [wd.amount, wd.amount_max_label.text])
	wd.pick_mode(DT.M_SHIP)
	t.check(wd.plans == 2 and wd.is_planning(), "ship: a new plan (deep water)")
	_step(wd, 3)
	wd.set_amount(100)
	t.check(wd.amount == 80, "ship cap 80: %d" % wd.amount)
	wd.pick_mode(DT.M_BARGE)
	var want := _sim_says(s, _cmd(s, DT.M_BARGE, "Fish are in.", "logs", 80, bb))
	t.check(want != "" and wd.reason_label.text == want and wd.send_btn.disabled,
		"80 by barge: the sim's cap text (%s | %s)" % [wd.reason_label.text, want])
	_step(wd, 3)
	t.check(wd.reason_label.text == want, "still the cap text once the route is found")
	wd.set_amount(40)
	t.check(wd.reason_label.text == "", "40 by barge: ok (%s)" % wd.reason_label.text)
	wd.send()
	t.check(sent.size() == 1 and not wd.is_open(), "sent, dialog closed")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
		t.check(int(c.get("mode", -1)) == DT.M_BARGE and c.get("pts", []) == LT._wire(s, 0, 1)
			and String(c.res) == "logs" and int(c.n) == 40 and String(c.route) == "", "barge cmd: %s" % [c])
		var cc := c.duplicate(true)
		cc["by"] = 0
		s.enqueue_net(cc)
		s.apply_due()
		t.check(s.letters.couriers.size() == 1 and int(s.letters.couriers[0].get("mode", 0)) == DT.M_BARGE
			and int(s.letters.couriers[0].n) == 40, "the sim took it by barge with 40 logs")
	# close drops a running plan
	wd.open(s, 0, 1, {}, func(c): sent.append(c))
	wd.pick_mode(DT.M_SHIP)
	t.check(wd.is_planning(), "planning again")
	wd.close()
	t.check(not wd.is_planning() and not wd.is_processing(), "close drops the plan")
	var n0: int = plans.size()
	var p_last = plans[n0 - 1]
	_step(wd, 4)
	t.check(sent.size() == 1 and p_last.steps == 0, "a dropped plan is never stepped")
	# no water route: the sim's route words, Send stays off
	wd.plan_fn = _plan_fn(args, plans, Lines.R_NO_WATER, [])
	wd.open(s, 0, 1, {}, func(c): sent.append(c))
	_write(wd, "By sea?")
	wd.pick_mode(DT.M_SHIP)
	_step(wd, 3)
	t.check(wd.reason_label.text == Letters.route_text(Lines.R_NO_WATER, DT.M_SHIP) and wd.send_btn.disabled,
		"no water route: %s" % wd.reason_label.text)
	t.check(not wd.travel_label.visible, "no arrival time")
	wd.close()
	wd.queue_free()

func scene_test_send_by_plane_fuel(t) -> void:
	var s = LT._duo(t, 7103)
	if s == null:
		return
	LT._ports(s, LT.ALL, LT.ALL)
	LT._give(s, 0, Defs.Res.LOGS, 50)
	LT._give(s, 0, Defs.Res.WOOL, 50)
	var bb := _berths(s)
	var need := Letters.plane_fuel(AirRoute.route(bb[0], bb[1]))
	var col = s.players[0].colony
	col.stock[Defs.Res.FUEL] = need + 5
	var sent: Array = []
	var wd = _dialog(t, s, sent)
	_write(wd, "Up and away.")
	wd.pick_mode(DT.M_PLANE)
	t.check(wd.plans == 0 and not wd.is_planning(), "planes fly berth to berth: no water plan")
	var have := Letters.fuel_have(col)
	t.check(wd.fuel_label.visible and wd.fuel_label.text == "Fuel: %d (you have %d)" % [need, have],
		"fuel: %s" % wd.fuel_label.text)
	t.check(wd.reason_label.text == "" and not wd.send_btn.disabled, "enough fuel: Send on (%s)" % wd.reason_label.text)
	var want_t := LettersView.vessel_travel_text(DT.M_PLANE, "Sam", Transport.letter_ticks(DT.M_PLANE, AirRoute.route(bb[0], bb[1])))
	t.check(wd.travel_label.visible and wd.travel_label.text == want_t, "travel: %s" % wd.travel_label.text)
	# heavy goods
	wd.pick_gift("logs")
	wd.set_amount(5)
	var want := _sim_says(s, _cmd(s, DT.M_PLANE, "Up and away.", "logs", 5))
	t.check(want != "" and wd.reason_label.text == want and wd.send_btn.disabled,
		"logs by plane: the sim's light text (%s | %s)" % [wd.reason_label.text, want])
	# over the cap
	wd.pick_gift("wool")
	wd.set_amount(45)
	t.check(wd.amount == 40, "plane cap 40: %d" % wd.amount)
	# short of fuel
	col.stock[Defs.Res.FUEL] = need - 1
	wd.set_amount(5)
	want = _sim_says(s, _cmd(s, DT.M_PLANE, "Up and away.", "wool", 5))
	t.check(want != "" and wd.reason_label.text == want and wd.send_btn.disabled,
		"short of fuel: the sim's words (%s | %s)" % [wd.reason_label.text, want])
	t.check(wd.fuel_label.text == "Fuel: %d (you have %d)" % [need, Letters.fuel_have(col)], "fuel: %s" % wd.fuel_label.text)
	col.stock[Defs.Res.FUEL] = need + 5
	wd._refresh()
	t.check(wd.reason_label.text == "", "fuel back: ok (%s)" % wd.reason_label.text)
	wd.send()
	t.check(sent.size() == 1, "sent")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
		t.check(int(c.get("mode", -1)) == DT.M_PLANE and not c.has("pts") and String(c.res) == "wool" and int(c.n) == 5,
			"plane cmd (no pts): %s" % [c])
		var cc := c.duplicate(true)
		cc["by"] = 0
		s.enqueue_net(cc)
		s.apply_due()
		t.check(s.letters.couriers.size() == 1 and int(s.letters.couriers[0].get("mode", 0)) == DT.M_PLANE,
			"the sim flew it (%s)" % [LT._events_for(s, 0)])
	wd.queue_free()

func scene_test_send_by_their_port_fallback(t) -> void:
	var s = LT._duo(t, 7104)
	if s == null:
		return
	LT._ports(s, LT.ALL, [])
	LT._give(s, 0, Defs.Res.LOGS, 100)
	var args: Array = []
	var plans: Array = []
	var sent: Array = []
	var wd = _dialog(t, s, sent)
	wd.plan_fn = _plan_fn(args, plans)
	var walk: PackedInt32Array = LT._walk(s.players[0].colony.home, s.players[1].colony.home)
	wd.job_fn = func(_w, _a, _b):
		var j := StubJob.new()
		j.result = walk
		return j
	_write(wd, "Overland it is.")
	wd.pick_mode(DT.M_SHIP)
	var says := Letters.their_port_text(Letters.who(s.players[1]), DT.M_SHIP)
	t.check(says == "Sam has no harbour, so the letter goes on foot.", "the line: %s" % says)
	t.check(wd.plans == 0 and wd.reason_label.text == "" and not wd.send_btn.disabled, "no plan, Send on (%s)" % wd.reason_label.text)
	t.check(wd.travel_label.visible and wd.travel_label.text.begins_with(says + " A colonist carries it to Sam: "),
		"travel says it walks: %s" % wd.travel_label.text)
	t.check(wd.how_label.text == "Plain text. A courier walks it over.", "how: %s" % wd.how_label.text)
	t.check(not wd.fuel_label.visible, "no fuel line")
	wd.pick_gift("logs")
	wd.set_amount(30)
	t.check(wd.amount == Letters.GIFT_CAP, "it walks: the courier's cap (%d)" % wd.amount)
	wd.set_amount(10)
	wd.send()
	t.check(wd.is_routing() and sent.is_empty(), "their side has no harbour: the road is found first")
	_step(wd, 2)
	t.check(sent.size() == 1, "sent after the road was found")
	if sent.size() == 1:
		var c: Dictionary = sent[0]
		t.check(int(c.get("mode", -1)) == DT.M_SHIP and not c.has("pts") and String(c.route) != "", "cmd: %s" % [c])
		s.events.clear()
		s.event_to.clear()
		var cc := c.duplicate(true)
		cc["by"] = 0
		s.enqueue_net(cc)
		s.apply_due()
		var ev := LT._events_for(s, 0)
		var told := false
		for e in ev:
			told = told or String(e).begins_with(says)
		t.check(told and s.letters.couriers.size() == 1 and int(s.letters.couriers[0].get("mode", 0)) == DT.M_FOOT,
			"the sim walks it and says why: %s" % [ev])
	wd.queue_free()
