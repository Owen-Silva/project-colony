extends CanvasLayer
## Letters (lane letters-ui): the bottom-left system lines (multiplayer only). Replaces the free-text chat: the
## session keeps short plain lines (join, leave, letter sent / arrived / home, gift, lost, stopped, slow) in
## `sys_lines` (oldest first) and emits `sys_line(line)` for each new one; line = {kind, text, pid, color, ms}
## (net/session.gd _sys_add). Each line shows on a small parchment chip for SHOW_MS, fading over the last FADE_MS,
## with the player's name (looked up by pid in the roster) tinted in their colour. At most MAX_SHOWN at once,
## newest at the bottom. _process runs only while a line is on screen; nothing runs when there are none.

const GameTheme = preload("res://ui/game_theme.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")

const SHOW_MS := 10000
const FADE_MS := 1500
const MAX_SHOWN := 5
const WIDTH_ART := 230

var root: Control
var box: VBoxContainer
var session = null
var avoid: Control = null       # a bottom-left card to sit above while it shows (the selection panel's card)
var covered: Callable           # true while a full screen / modal is up: the lines hide (they share layer 8)
var keep_clear: Callable        # lane letters-int: -> Array of screen Rect2 the lines never cover (goal column, bottom
								#   cluster, menu bar, squad chips, clock card...); letters_ui.gd hud_rects()
var placed := Rect2()           # the box's screen rect after the last _place (tests, shots)
var shown: Array = []           # [{line, node, until}] oldest first (tests read it)
var builds := 0                 # tests: chips built (one per line, never per frame)
var _now_override := -1         # tests / shots: a fixed clock

func _init() -> void:
	layer = 8                     # over the goal cards (7) that fill the bottom-left early on; under the goal panel (9), toasts (10) and modals (12); hidden while a full screen (also 8) is open
	root = Control.new()
	root.name = "SysLines"
	GameTheme.apply(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	box = VBoxContainer.new()
	box.name = "Lines"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	GameTheme.set_sep(box, 2)
	root.add_child(box)
	set_process(false)

func _now() -> int:
	return _now_override if _now_override >= 0 else Time.get_ticks_msec()

## Follow a session (null = stop): show the lines still young enough, then each new one as it comes.
func bind(s) -> void:
	if session != null and is_instance_valid(session) and session.has_signal(&"sys_line") \
			and session.is_connected(&"sys_line", add_line):
		session.disconnect(&"sys_line", add_line)
	session = s
	clear()
	if s == null:
		return
	if s.has_signal(&"sys_line"):
		s.connect(&"sys_line", add_line)
	var lines = s.get(&"sys_lines")
	if lines is Array:
		var now := _now()
		for ln in lines:
			if ln is Dictionary and now - int(ln.get("ms", 0)) < SHOW_MS:
				_add(ln, int(ln.get("ms", now)) + SHOW_MS)

## Godot turns processing on at READY for any script with _process; only fade while a line is shown.
func _ready() -> void:
	set_process(not shown.is_empty())

func clear() -> void:
	for e in shown:
		(e.node as Node).queue_free()
	shown = []
	set_process(false)

## A new line from the session.
func add_line(ln: Dictionary) -> void:
	_add(ln, _now() + SHOW_MS)

func _add(ln: Dictionary, until: int) -> void:
	if String(ln.get("text", "")).strip_edges() == "":
		return
	builds += 1
	var chip := _chip(ln)
	box.add_child(chip)
	shown.append({"line": ln, "node": chip, "until": until})
	while shown.size() > MAX_SHOWN:
		(shown.pop_front().node as Node).queue_free()
	_place()
	_cover()
	set_process(true)

func _process(_dt: float) -> void:
	var now := _now()
	var gone := false
	for i in range(shown.size() - 1, -1, -1):
		var e: Dictionary = shown[i]
		var left := int(e.until) - now
		if left <= 0:
			(e.node as Node).queue_free()
			shown.remove_at(i)
			gone = true
		else:
			(e.node as CanvasItem).modulate.a = clampf(float(left) / FADE_MS, 0.0, 1.0)
	if gone or avoid != null or keep_clear.is_valid():
		_place()
	_cover()
	if shown.is_empty():
		set_process(false)

## Hide the lines while a full screen (also layer 8, drawn over or under depending on tree order) or a modal is
## open; they keep ageing and come back when it closes. Runs only while a line is shown.
func _cover() -> void:
	var hide_now: bool = covered.is_valid() and bool(covered.call())
	if root.visible == hide_now:
		root.visible = not hide_now

func _place() -> void:
	if not root.is_inside_tree():
		return
	var k := GameTheme.ui_scale
	var vp := root.get_viewport_rect().size
	box.reset_size()
	var sz := box.get_combined_minimum_size()
	var rects: Array = []
	if avoid != null and is_instance_valid(avoid) and avoid.is_visible_in_tree():
		rects.append(avoid.get_global_rect())
	if keep_clear.is_valid():
		rects.append_array(keep_clear.call())
	box.position = spot(vp, sz, k, rects)
	box.size = sz
	placed = Rect2(box.position, sz)

## lane letters-int: where the lines' box (size `sz`) goes so it covers none of `rects` (HUD panels, screen rects).
## Bottom-left first; when something sits there (the goal cards fill the left column early on) the next spot is just
## right of each left-half panel in turn, left to right. At each x the box starts at the bottom edge and climbs above
## every rect it meets; a spot counts only if the box stays in the lower part of the screen (top >= 40% of the height)
## and on screen. None fits (a tiny window): bottom-left above the first rect it meets, as before.
static func spot(vp: Vector2, sz: Vector2, k: float, rects: Array) -> Vector2:
	var m := 6.0 * k
	var xs: Array = [m]
	for r: Rect2 in rects:
		if r.has_area() and r.get_center().x < vp.x * 0.5:
			xs.append(r.end.x + 4.0 * k)
	xs.sort()
	var fallback := Vector2.INF
	for x: float in xs:
		if x + sz.x > vp.x - m:
			continue
		var bottom := vp.y - m
		for _pass in rects.size() + 1:
			var hit := false
			var b := Rect2(x, bottom - sz.y, sz.x, sz.y)
			for r: Rect2 in rects:
				if r.has_area() and b.intersects(r):
					bottom = minf(bottom, r.position.y - 4.0 * k)
					hit = true
			if not hit:
				break
		var at := Vector2(x, bottom - sz.y)
		if fallback == Vector2.INF:
			fallback = at
		if at.y >= vp.y * 0.4 and not _meets(Rect2(at, sz), rects):
			return at
	return fallback if fallback != Vector2.INF else Vector2(m, vp.y - m - sz.y)

static func _meets(b: Rect2, rects: Array) -> bool:
	for r: Rect2 in rects:
		if r.has_area() and b.intersects(r):
			return true
	return false

## One chip: "[before][Name][after]" with the name in the player's colour (darkened for the parchment).
func _chip(ln: Dictionary) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = &"GameTooltip"
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.name = "Line"
	var h := EUI.hbox(pc, 0)
	var text := String(ln.get("text", ""))
	var pid := int(ln.get("pid", -1))
	var nm := _name(pid)
	var at := text.find(nm) if nm != "" else -1
	var col := _color(ln)
	if col.a > 0.0:
		var sw := PlayersPanel.swatch(col)
		h.add_child(sw)
		var gap := Control.new()
		GameTheme.set_min(gap, Vector2(3, 0))
		h.add_child(gap)
	if at < 0:
		var l := EUI.label(h, text)
		l.name = "Text"
		return pc
	if at > 0:
		EUI.label(h, text.substr(0, at)).name = "Before"
	var n := EUI.label(h, nm)
	n.name = "Name"
	n.add_theme_color_override(&"font_color", col.darkened(0.35) if col.a > 0.0 else GameTheme.INK)
	if at + nm.length() < text.length():
		EUI.label(h, text.substr(at + nm.length())).name = "After"
	return pc

func _name(pid: int) -> String:
	if pid < 0 or session == null or not session.has_method(&"players_info"):
		return ""
	for p in session.players_info():
		if int(p.get("pid", -1)) == pid:
			return PlayersPanel.name_of(p)
	return ""

## The line's colour (a Player.COLORS index; -1 or missing = none: no swatch, plain ink).
func _color(ln: Dictionary) -> Color:
	var v = ln.get("color", -1)
	if (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT) and int(v) < 0:
		return Color(0, 0, 0, 0)
	return LettersView.line_color(v, Color(0, 0, 0, 0))
