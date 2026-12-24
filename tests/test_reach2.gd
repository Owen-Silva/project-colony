extends RefCounted
## Lane reach-2: "Add boat" / "Add plane" on a line in the lines window (ui/transport/lines_panel.gd). The row's own
## button is pressed in a real Sim and what the row says is compared with what the sim holds: the price, the count, and
## for each grey state the sim's own refusal event for the same command.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")

const SEED := 6330
const A := Vector2i(1000, 500)
const B := Vector2i(1400, 500)

## The water route is not under test here: every leg is open.
class OpenWater:
	extends RefCounted
	func validate(_world, _pts: Array, _deep_ok: bool, _max_len: int) -> int:
		return Lines.R_OK
	func length_of(_world, pts: Array) -> int:
		return pts.size()

static func _stock(s, vk: int, times: int) -> void:
	for e in DT.vdef(vk).cost:
		s.colony.stock[int(e[0])] = int(e[1]) * times + int(s.colony.stock_reserved[int(e[0])])

## [sim, line id]: two of my ports and one line of `vk` between them, one vessel on it.
static func _with_line(t, port_kind: int, vk: int) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	s.transport = Transport.new()
	s.transport.water = OpenWater.new()
	var a: int = s.transport.add_port(s, 0, port_kind, 0, A, A + Vector2i(0, 1), 0, false)
	var b: int = s.transport.add_port(s, 0, port_kind, 0, B, B + Vector2i(0, 1), 0, false)
	_stock(s, vk, 1)
	var rc: int = s.transport.apply_line(s, 0, {"a": a, "b": b, "v": vk, "res": [], "dir": 0, "n": 1,
		"pts": [[A.x, A.y], [B.x, B.y]]})
	t.check(rc == Lines.R_OK, "the first line opens (%s)" % Lines.reason_text(rc, vk))
	var ls: Array = s.transport.lines_of(0)
	return [s, int(ls[0].id) if ls.size() > 0 else 0]

static func _redraw(p) -> void:
	p._list_key = ""
	p._refresh_list()

static func _on_line(s, lid: int) -> int:
	var n := 0
	for v in s.transport.vessels_of(0):
		n += 1 if int(v.line) == lid else 0
	return n

## What the sim posts when the same command reaches it now.
static func _sim_says(s, lid: int, want: String) -> bool:
	s.events.clear()
	s.colony.events.clear()
	s.enqueue(Commands.vessel(int(s.tick), lid))
	s.step()
	return want in (s.events + s.colony.events).map(func(e): return String(e))

func _add_on(t, port_kind: int, vk: int, word: String) -> void:
	var w := _with_line(t, port_kind, vk)
	var s = w[0]
	var lid: int = w[1]
	if lid == 0:
		return
	var p = LinesPanel.new()
	t.root.add_child(p)
	var sent: Array = []
	p.command.connect(func(c): sent.append(c); s.enqueue(c))
	p.open(s)
	var row = p.list_box.get_node_or_null("Line_%d" % lid)
	t.check(row != null, "%s: the line has a row" % word)
	if row == null:
		p.free()
		return
	var add: Button = row.get_node("Buttons/Add")
	var note: Label = row.get_node("AddNote")
	t.check(add.is_visible_in_tree() and row.get_node("Buttons/Delete").is_visible_in_tree(), "%s: Add stands beside Delete line" % word)

	# nothing in store: grey, with the sim's own words
	for e in DT.vdef(vk).cost:
		s.colony.stock[int(e[0])] = 0
	_redraw(p)
	var why := "%s." % Lines.reason_text(Lines.R_COST, vk)
	t.check(add.disabled and note.text.ends_with(why), "%s: no materials: grey, '%s'" % [word, note.text])
	t.check(_sim_says(s, lid, why) and _on_line(s, lid) == 1, "%s: the sim refuses with the same words" % word)

	# fill the berths of the home port one press at a time
	var berths := int(s.transport.port(int(s.transport.line(lid).a)).berths)
	t.check(berths >= 2, "%s: the port has room for a second (%d)" % [word, berths])
	for n in range(2, berths + 1):
		_stock(s, vk, 2)
		_redraw(p)
		t.check(not add.disabled and add.text == "Add %s" % word, "%s: the button is lit ('%s')" % [word, add.text])
		var before: Array = s.colony.stock.duplicate()
		for e in DT.vdef(vk).cost:
			t.check(note.text.contains("%d %s" % [int(e[1]), String(Defs.RES_NAMES[int(e[0])])]), "%s: the row names the price %d %s ('%s')" % [
				word, int(e[1]), Defs.RES_NAMES[int(e[0])], note.text])
		sent.clear()
		add.pressed.emit()
		t.check(sent.size() == 1 and String(sent[0].type) == "vessel" and int(sent[0].line) == lid, "%s: one press sends one command (%s)" % [word, sent])
		_redraw(p)
		t.check(add.disabled and add.text == "Adding...", "%s: it waits for the sim ('%s')" % [word, add.text])
		add.pressed.emit()
		t.check(sent.size() == 1, "%s: a second press while it waits sends nothing" % word)
		s.step()
		t.check(_on_line(s, lid) == n, "%s: the sim holds %d on the line (%d)" % [word, n, _on_line(s, lid)])
		for e in DT.vdef(vk).cost:
			t.check(int(before[int(e[0])]) - int(s.colony.stock[int(e[0])]) == int(e[1]), "%s: paid %d %s" % [word, int(e[1]), Defs.RES_NAMES[int(e[0])]])
		_redraw(p)
		t.check(row.get_node("Text").text.contains("%d %ss (" % [n, p.vessel_name(vk).to_lower()]), "%s: the row counts %d ('%s')" % [
			word, n, row.get_node("Text").text])

	# every berth taken: grey, with the sim's own words
	_stock(s, vk, 2)
	_redraw(p)
	why = "%s." % Lines.reason_text(Lines.R_BERTHS, vk)
	t.check(add.disabled and add.text == "Add %s" % word and note.text.ends_with(why), "%s: port full: grey, '%s'" % [word, note.text])
	t.check(_sim_says(s, lid, why) and _on_line(s, lid) == berths, "%s: the sim refuses with the same words" % word)
	p.free()

func scene_test_reach2_add_boat(t) -> void:
	_add_on(t, DT.P_DOCK, DT.V_BARGE, "boat")

func scene_test_reach2_add_plane(t) -> void:
	_add_on(t, DT.P_AIRPORT, DT.V_CARGO_PLANE, "plane")

## A press the sim never answers (the other machine refused it) does not leave the button waiting for ever.
func scene_test_reach2_add_wait_ends(t) -> void:
	var w := _with_line(t, DT.P_DOCK, DT.V_BARGE)
	var s = w[0]
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.open(s)
	_stock(s, DT.V_BARGE, 2)
	_redraw(p)
	var add: Button = p.list_box.get_node("Line_%d/Buttons/Add" % int(w[1]))
	add.pressed.emit()
	t.check(add.disabled or p._add_sent.size() == 1, "waiting after the press")
	s.tick += LinesPanel.PENDING_TICKS
	_redraw(p)
	t.check(not add.disabled and add.text == "Add boat", "lit again after the wait ('%s')" % add.text)
	p.free()
