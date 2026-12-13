extends PanelContainer
## Multiplayer: hold Tab to show the players list, it hides on release (holding backtick / tilde works too). Tab
## leaves People alone there. Single player: no list, main.gd toggles People on the Tab press. Never show over a focused text field.
## Centred under the status line and resource bar. Header: world name, my ping (or host), "n/6 online".
## Rows: online players (host first, then me, then by name), colour swatch, name, civ, "waiting" for late players,
## signal bars + "123 ms" ("Host" for a playing host). Then offline colonies, dimmed, with no ping.
## Only rebuild on show, pings_changed and roster_changed. No per-frame work.

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const PingBars = preload("res://ui/ping_bars.gd")

const HOLD_KEY := KEY_QUOTELEFT       # backtick, the physical key above Tab: a second hold key (Tab is the main one)
const KEY_NAME := "`"
const TAB_KEY := KEY_TAB
const LIST_ART := Vector2(220, 0)
const NAME_ART := 84
const CIV_ART := 70
const TOP_PX := 30.0                  # screen px: under net/session.gd's status line (16 px font at y 6)
var hud = null                         # ui/hud.gd (set by it): the resource bar's bottom edge, for placement

var session = null                    # the followed (duck-typed) session, or null (single player)
var shown := false
var _held := {}                       # keep the list up until both keys are released
var builds := 0                       # tests: rebuilds (never per frame)
var title_label: Label
var ping_label: Label
var count_label: Label
var list_box: VBoxContainer
var rows := {}                        # pid -> the row's HBoxContainer (tests read these)

func _init() -> void:
	name = "TabList"
	theme_type_variation = &"GamePanel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	var col := EUI.vbox(self, 3)
	var top := EUI.hbox(col, 8)
	title_label = EUI.heading(top, "")
	title_label.name = "Title"
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ping_label = EUI.label(top, "")
	ping_label.name = "YourPing"
	count_label = EUI.label(top, "")
	count_label.name = "Count"
	list_box = EUI.vbox(col, 2)
	list_box.name = "Rows"

func _ready() -> void:
	set_process_input(false)                         # only while shown, to catch the release before the GUI
	set_process_unhandled_key_input(session != null)

## Follow this session (null = single player: hidden, key processing off). The HUD calls it from _follow().
func follow(s) -> void:
	if s == session and is_instance_valid(s):
		return
	hide_list()
	session = s
	if is_inside_tree():
		set_process_unhandled_key_input(s != null)

func _live() -> bool:
	return session != null and is_instance_valid(session)

func _unhandled_key_input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or k.physical_keycode != HOLD_KEY or not k.pressed or k.echo:
		return
	_press(HOLD_KEY)
	if shown:
		get_viewport().set_input_as_handled()

## Main's Tab press. Only single player passes it back to main for People.
func tab_down() -> bool:
	if not _live():
		return false
	_press(TAB_KEY)
	return true

func _press(key: Key) -> void:
	if is_inside_tree() and _typing(get_viewport().gui_get_focus_owner()):
		return
	show_list()
	if shown:
		_held[key] = true

## Catch the release before a GUI control can take it.
func _input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k != null and not k.pressed and _held.erase(k.physical_keycode) and _held.is_empty():
		hide_list()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		hide_list()

func _focus_changed(field: Control) -> void:
	if _typing(field):
		hide_list()

func _typing(field: Control) -> bool:
	return field is LineEdit or field is TextEdit

func show_list() -> void:
	if shown or not _live():
		return
	shown = true
	if session.has_signal("pings_changed") and not session.pings_changed.is_connected(rebuild):
		session.pings_changed.connect(rebuild)
	if session.has_signal("roster_changed") and not session.roster_changed.is_connected(rebuild):
		session.roster_changed.connect(rebuild)
	rebuild()
	visible = true
	if is_inside_tree():
		set_process_input(true)
		if not get_viewport().gui_focus_changed.is_connected(_focus_changed):   # v021-fixup: repeat opens never error
			get_viewport().gui_focus_changed.connect(_focus_changed)

func hide_list() -> void:
	if not shown:
		return
	shown = false
	visible = false
	if is_inside_tree():
		set_process_input(false)
		if get_viewport().gui_focus_changed.is_connected(_focus_changed):      # shown before it entered the tree
			get_viewport().gui_focus_changed.disconnect(_focus_changed)
	_held.clear()
	if _live():
		if session.has_signal("pings_changed") and session.pings_changed.is_connected(rebuild):
			session.pings_changed.disconnect(rebuild)
		if session.has_signal("roster_changed") and session.roster_changed.is_connected(rebuild):
			session.roster_changed.disconnect(rebuild)

## Online players first (host, then me, then by name), then offline colonies by name. Pure: tests call it.
static func order(list: Array) -> Array:
	var out := list.duplicate()
	out.sort_custom(func(a, b): return _key(a) < _key(b))
	return out

static func _key(p: Dictionary) -> String:
	var rank := 0 if bool(p.get("host", false)) else (1 if bool(p.get("me", false)) else 2)
	if not bool(p.get("online", false)):
		rank = 3
	return "%d|%s|%03d" % [rank, PlayersPanel.name_of(p).to_lower(), int(p.get("pid", 0))]

func rebuild() -> void:
	if not shown or not _live():
		return
	builds += 1
	var list := order(session.players_info())
	EUI.clear(list_box)
	rows.clear()
	var world := String(session.world_title()) if session.has_method("world_title") else ""
	title_label.text = world if world != "" else "Players"
	count_label.text = "%d/%d online" % [PlayersPanel.online_count(list), PlayersPanel.MAX_PLAYERS]
	var any_late := false
	var ms := -1
	for p in list:
		if bool(p.get("me", false)):
			ms = int(p.get("ping", -1))
		if bool(p.get("late", false)) and bool(p.get("online", false)):
			any_late = true
	if session.role == "host":
		ping_label.text = "you are the host"
	else:
		ping_label.text = "your ping %d ms" % ms if ms >= 0 else "your ping ..."
	ping_label.add_theme_color_override(&"font_color", PingBars.color_for(ms) if ms >= 0 else EUI.MUTED)
	for p in list:
		_row(p, any_late)
	GameTheme.set_min(self, LIST_ART)
	# qa-1210: under the resource bar too (the 6-player list covered it while the key was held). On rebuild only.
	var top := TOP_PX
	if hud != null and is_instance_valid(hud) and hud.has_method("_bars"):
		top = maxf(top, float(hud._bars().x))
	offset_top = top + 2.0 * GameTheme.ui_scale
	offset_left = 0.0
	offset_right = 0.0
	reset_size()

func _row(p: Dictionary, late_col: bool) -> void:
	var pid := int(p.get("pid", 0))
	var on := bool(p.get("online", false))
	var h := EUI.hbox(list_box, 4)
	h.name = "Row_%d" % pid
	rows[pid] = h
	h.add_child(PlayersPanel.swatch(PlayersPanel.color_of(p), on))
	var nm := EUI.label(h, PlayersPanel.name_of(p) + (" (you)" if bool(p.get("me", false)) else ""))
	nm.name = "Name"
	nm.clip_text = true
	GameTheme.set_min(nm, Vector2(NAME_ART, 0))
	if _ready_to_sleep(pid):
		var moon := Moon.new()       # lane v021-sleepvote: pressed Sleep (the night-skip vote)
		moon.name = "Moon"
		moon.tooltip_text = "Ready to sleep"
		GameTheme.set_min(moon, Vector2(8, 8))
		h.add_child(moon)
	var civ := EUI.note(h, String(p.get("civ", "")))
	civ.name = "Civ"
	civ.clip_text = true
	civ.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	GameTheme.set_min(civ, Vector2(CIV_ART, 0))
	if late_col:
		var w := EUI.label(h, "waiting" if on and bool(p.get("late", false)) else "")
		w.name = "Late"
		w.add_theme_color_override(&"font_color", EUI.BAD)
		w.tooltip_text = "The world is waiting for this player"
	if on:
		# A server's colony 0 is an admin playing over a client connection, with its own round trip.
		if bool(p.get("host", false)) and session.has_method("server_mode") and session.server_mode():
			p = p.duplicate()
			p.host = false
		PingBars.cell(h, p, true)
	else:
		h.modulate.a = 0.5

## lane v021-sleepvote: this player pressed Sleep (sim.sleep_ready; game/sleep.gd rebuilds the list when it changes).
func _ready_to_sleep(pid: int) -> bool:
	var ls = session.get("ls") if session != null else null
	var s = ls.sim if ls != null else null
	return s != null and s.get("sleep_ready") != null and s.sleep_ready.has(pid)

## A small drawn crescent (no font glyph needed).
class Moon extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS
	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		var c := size * 0.5
		# disc A minus disc B (B shifted right by d): A's left arc out, B's left arc back
		var d := r * 0.9
		var ta := atan2(sqrt(r * r - d * d * 0.25), d * 0.5)
		var pts := PackedVector2Array()
		for i in 13:
			var t := lerpf(ta, TAU - ta, i / 12.0)
			pts.append(c + Vector2(cos(t), sin(t)) * r)
		for i in 13:
			var t := lerpf(PI + ta, PI - ta, i / 12.0)
			pts.append(c + Vector2(d, 0) + Vector2(cos(t), sin(t)) * r)
		draw_colored_polygon(pts, Color(0.98, 0.86, 0.42))
