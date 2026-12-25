extends CanvasLayer
## v0.2.3 lane v023-j1: the Board window. Opened from a finished port's building panel ("Board" in the Port row).
## One button per open line from this port whose vessel carries people ("Board for Dock 2"); it sends
## Commands.board(tick, at, to) through `command` and the sim decides (transport._apply_board). A button that the
## sim would refuse is disabled and shows the sim's own reason ("Walk to the dock first.", "Already aboard.").
## hero_status() is the line the hero status shows: "Waiting at dock (River barge)" / "Aboard River barge".

signal command(cmd: Dictionary)
signal closed

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Contract = preload("res://ui/contract.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const LINES_PATH := "res://ui/transport/lines_panel.gd"
const WIDE := 200
const MARGIN := 10
const RED := Color(0.62, 0.12, 0.1)
const PENDING_TICKS := 60
## look-lk5b #1: art px kept between the box and the open panel it stands beside (and the window edge).
const AVOID_GAP := 6

var root: Control
var panel: PanelContainer
var title: Label
var close_btn: Button
var status: Label
var list_box: VBoxContainer
var note: Label

var sim = null
var pid := 0
var port_id := 0
var _key := ""
var _sent_until := -1
var _w := WIDE
## look-lk5b #1: the open panel the box must never cover (the Dock's building panel that opened it; set by
## lines_panel.gd PortRow.open_board through avoid()). The box is centred in the largest free side beside it.
var center: CenterContainer
var avoid_node: Control = null
var _avoid_key := ""

func _init() -> void:
	layer = 12
	root = Control.new()
	root.name = "BoardPanel"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.03, 0.06, 0.35)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)
	center = CenterContainer.new()
	center.name = "BoardCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	panel = PanelContainer.new()
	panel.name = "BoardBox"
	panel.theme_type_variation = &"GamePanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	panel.add_child(col)
	var top := HBoxContainer.new()
	GameTheme.set_sep(top, 3)
	col.add_child(top)
	title = Label.new()
	title.text = "Board a boat"
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The title never sets the window's width (393 px phone: "Board at Dock 1" + x made it 414 wide): it wraps onto
	# a second line instead, so the width is _w (from the screen) and the close button stays on screen.
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_min(title, Vector2(48, 0))
	top.add_child(title)
	close_btn = Button.new()
	close_btn.name = "CloseBoard"
	close_btn.text = "x"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.theme_type_variation = &"GameButton"
	close_btn.tooltip_text = "Close (Esc)"
	GameTheme.set_font(close_btn, 1)
	close_btn.pressed.connect(close)
	# Keep the x its own height beside a two-line title (393 px: it stretched into a tall pill).
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	top.add_child(close_btn)
	status = _label(col, "")
	status.name = "BoardStatus"
	list_box = VBoxContainer.new()
	list_box.name = "BoardList"
	GameTheme.set_sep(list_box, 2)
	col.add_child(list_box)
	note = _label(col, "")
	note.name = "BoardNote"
	note.modulate = Color(1, 1, 1, 0.8)
	root.resized.connect(_fit)
	visible = false

func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _fit() -> void:
	var k := maxf(1.0, GameTheme.ui_scale)
	_w = clampi(int(root.size.x / k) - 2 * MARGIN - 8, 120, WIDE)
	GameTheme.set_min(status, Vector2(_w, 0))
	GameTheme.set_min(note, Vector2(_w, 0))
	_key = ""
	_avoid_key = ""

func open(s, at: int) -> void:
	sim = s
	pid = Contract.me(s)
	port_id = at
	visible = true
	_fit()
	_key = ""
	refresh()

## look-lk5b #1: keep the box off panel `c` (null = centred on the whole window, as before).
func avoid(c: Control) -> void:
	avoid_node = c
	_avoid_key = ""
	_place()

## The avoided panel's rect in this layer's coordinates (empty when there is none or it is hidden).
func avoid_rect() -> Rect2:
	if avoid_node == null or not is_instance_valid(avoid_node) or not avoid_node.is_visible_in_tree():
		return Rect2()
	var xf: Transform2D = root.get_global_transform_with_canvas().affine_inverse() * avoid_node.get_global_transform_with_canvas()
	return xf * Rect2(Vector2.ZERO, avoid_node.size)

## Where the box goes: the free side of `screen` beside `avoid` (left, right, above or below it, less `gap`) that
## holds a `box`-sized box with the most room to spare; the whole screen when nothing is avoided or no side holds it
## (a window too small for both; the box then centres as it always did).
static func free_rect(screen: Rect2, avoid: Rect2, box: Vector2, gap: float) -> Rect2:
	var a := avoid.intersection(screen)
	if a.size.x <= 0.0 or a.size.y <= 0.0:
		return screen
	var sides := [
		Rect2(screen.position.x, screen.position.y, a.position.x - gap - screen.position.x, screen.size.y),
		Rect2(a.end.x + gap, screen.position.y, screen.end.x - a.end.x - gap, screen.size.y),
		Rect2(screen.position.x, screen.position.y, screen.size.x, a.position.y - gap - screen.position.y),
		Rect2(screen.position.x, a.end.y + gap, screen.size.x, screen.end.y - a.end.y - gap),
	]
	var best := screen
	var room := -1.0
	for r: Rect2 in sides:
		var spare := minf(r.size.x - box.x - 2.0 * gap, r.size.y - box.y - 2.0 * gap)
		if spare >= 0.0 and spare > room:
			room = spare
			best = r
	return best

## Centre the box in free_rect() (the CenterContainer's offsets); only when the panel, the window or the box moved.
func _place() -> void:
	if center == null:
		return
	var scr := Rect2(Vector2.ZERO, root.size)
	var a := avoid_rect()
	var box := panel.get_combined_minimum_size()
	var key := "%s|%s|%s" % [scr, a, box]
	if key == _avoid_key:
		return
	_avoid_key = key
	var k := maxf(1.0, GameTheme.ui_scale)
	var r := free_rect(scr, a, box, AVOID_GAP * k)
	center.offset_left = r.position.x
	center.offset_top = r.position.y
	center.offset_right = r.end.x - scr.size.x
	center.offset_bottom = r.end.y - scr.size.y

func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()

func _input(ev: InputEvent) -> void:
	if visible and ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()

func _process(_dt: float) -> void:
	if visible:
		refresh()
		_place()

## The hero status line: "" when not on a boat.
static func hero_status(s, p: int = -1) -> String:
	if s == null or s.transport == null:
		return ""
	if p < 0:
		p = Contract.me(s)
	var vid := int(s.transport.hero_aboard(p))
	if vid == 0:
		return ""
	var v: Dictionary = s.transport.vessel(vid)
	if v.is_empty():
		return ""
	var nm := String(DT.vdef(int(v.kind)).get("name", "boat"))
	if int(v.st) == Vessel.ST_SAILING:
		return "Aboard %s" % nm
	var pk := int(s.transport.port(int(v.at)).get("kind", DT.P_DOCK))
	return "Waiting at %s (%s)" % [String(DT.PORT_NAMES.get(pk, "dock")).to_lower(), nm]

## Why the sim would refuse Commands.board(at, to) now (Lines.R_OK when it would board), in _apply_board's order.
func board_code(to: int) -> int:
	var t = sim.transport
	var pp: Dictionary = t.port(port_id)
	if pp.is_empty() or t.port(to).is_empty():
		return Lines.R_NO_PORT
	if int(pp.pid) != pid:
		return Lines.R_NOT_YOURS
	if int(t.hero_aboard(pid)) != 0:
		return Lines.R_ABOARD
	if Contract.hero_down(sim) != 0:
		return Lines.R_HERO_FAR
	var ht := Contract.hero_tile(sim)
	if Vessel.leg_len(ht, pp.land) > DT.BOARD_R and Vessel.leg_len(ht, pp.berth) > DT.BOARD_R:
		return Lines.R_HERO_FAR
	for v in t.vessels_of(pid):
		if int(v.at) != port_id or int(v.get("hero", 0)) != 0 or int(v.st) == Vessel.ST_SAILING:
			continue
		var l: Dictionary = t.lines.get(int(v.line), {})
		if l.is_empty() or int(l.state) != Lines.ST_OK:
			continue
		var other := int(l.b) if int(l.a) == port_id else (int(l.a) if int(l.b) == port_id else 0)
		if other == to and int(DT.vdef(int(v.kind)).get("people", 0)) > 0:
			return Lines.R_OK
	return Lines.R_NO_VESSEL

## The destinations offered: the other end of every open people-carrying line of mine at this port.
func destinations() -> Array:
	var out: Array = []
	for l in sim.transport.lines_of(pid):
		if int(DT.vdef(int(l.v)).get("people", 0)) <= 0:
			continue
		var other := int(l.b) if int(l.a) == port_id else (int(l.a) if int(l.b) == port_id else 0)
		if other > 0 and not out.has(other):
			out.append(other)
	return out

func refresh() -> void:
	if sim == null or sim.transport == null:
		return
	var dests := destinations()
	var codes: Array = []
	for d in dests:
		codes.append(board_code(int(d)))
	var st := hero_status(sim, pid)
	var pending: bool = _sent_until >= 0 and int(sim.tick) < _sent_until and st == ""
	var key := "%s|%s|%s|%s|%d" % [str(dests), str(codes), st, pending, _w]
	if key == _key or (_key != "" and EconUi.held(list_box)):      # a held button keeps the port it was pressed for
		return
	_key = key
	var L = load(LINES_PATH)
	title.text = "Board at %s" % L.port_label(sim, port_id)
	status.text = st if st != "" else "Your hero is on foot."
	while list_box.get_child_count() > dests.size():
		var ch := list_box.get_child(list_box.get_child_count() - 1)
		list_box.remove_child(ch)
		ch.queue_free()
	while list_box.get_child_count() < dests.size():
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.theme_type_variation = &"GameButton"
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		GameTheme.set_font(b, 1)
		b.pressed.connect(func(): board(int(b.get_meta(&"to", 0))))
		list_box.add_child(b)
	var why := ""
	for i in dests.size():
		var b: Button = list_box.get_child(i)
		var d := int(dests[i])
		b.name = "Board_%d" % d
		b.set_meta(&"to", d)
		b.text = "Board for %s" % L.port_label(sim, d)
		b.disabled = int(codes[i]) != Lines.R_OK or pending
		if int(codes[i]) != Lines.R_OK and why == "":
			why = "%s." % Lines.reason_text(int(codes[i]), 0)   # sim._transport_cmd uses vk 0 for board
		GameTheme.set_min(b, Vector2(_w, 0))
	if dests.is_empty():
		note.text = "No line from here carries people. Open one in Lines first."
	elif pending:
		note.text = "Boarding..."
	else:
		note.text = why
	if why != "" and not pending and not dests.is_empty():
		note.add_theme_color_override("font_color", RED)
	else:
		note.remove_theme_color_override("font_color")

func board(to: int) -> void:
	if sim == null or board_code(to) != Lines.R_OK:
		return
	_sent_until = int(sim.tick) + PENDING_TICKS
	command.emit(Commands.board(int(sim.tick), port_id, to))
	_key = ""
	refresh()
