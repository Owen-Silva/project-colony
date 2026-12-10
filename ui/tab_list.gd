extends PanelContainer
## Multiplayer: the hold-to-show players list with ping (lane ping-list), Minecraft Tab-list style. It shows while
## Tab is held (lane mp-ux, below; a tap still opens People) or while the key right above it is held: backtick /
## tilde (physical KEY_QUOTELEFT). Centred at the top of the screen, under the session's status line. Built by ui/hud.gd on its root.
## Header: the world's name and "n/6 online". Rows: everyone online (host first, then me, then by name): colour swatch,
## name, civ, a "waiting" mark on the player(s) lockstep is waiting for, signal bars + "123 ms" ("Host" on the host's
## row). Then offline colonies, dimmed, with no ping.
## Cost: single player = no session, key processing off, nothing at all. Multiplayer + hidden = one key handler, no
## signals connected. Shown = rows rebuilt only on pings_changed (~2 s) and roster_changed. Never per frame.
## Never shown while a text field (console, chat, a dialog) has focus: the field eats the key and the guard below
## checks the focus owner too.
## Lane mp-ux: Tab too, Minecraft style. In multiplayer main.gd hands its Tab press to tab_down(): holding Tab for
## TAB_HOLD_S shows the list until the release; a release before that is a tap (the list never appeared), which
## emits people_tapped and main opens People exactly as before. Single player never calls tab_down (Tab = People on
## the press, unchanged). Cost: _process runs only between a Tab press and the threshold (or the release).

signal people_tapped                  # a Tab tap in multiplayer: main.gd toggles People

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const PingBars = preload("res://ui/ping_bars.gd")

const HOLD_KEY := KEY_QUOTELEFT       # physical key; Tab is People (game/main.gd)
const KEY_NAME := "`"
const TAB_KEY := KEY_TAB
const TAB_HOLD_S := 0.2               # Tab held this long = the list; released sooner = a tap (People)
const LIST_ART := Vector2(220, 0)
const NAME_ART := 84
const CIV_ART := 70
const TOP_PX := 30.0                  # screen px: under net/session.gd's status line (16 px font at y 6)
var hud = null                         # ui/hud.gd (set by it): the resource bar's bottom edge, for placement

var session = null                    # the followed (duck-typed) session, or null (single player)
var shown := false
var tab_held := -1.0                  # seconds Tab has been down (lane mp-ux); -1 = Tab not held
var builds := 0                       # tests: rebuilds (never per frame)
var title_label: Label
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
	count_label = EUI.label(top, "")
	count_label.name = "Count"
	list_box = EUI.vbox(col, 2)
	list_box.name = "Rows"

func _ready() -> void:
	set_process(false)                               # on only while Tab is down and the list has not shown yet
	set_process_input(false)                         # on only while shown or Tab is down (catches the release first)
	set_process_unhandled_key_input(session != null)

## Follow this session (null = single player: hidden, key processing off). The HUD calls it from _follow().
func follow(s) -> void:
	if s == session and is_instance_valid(s):
		return
	hide_list()
	_tab_reset()
	session = s
	if is_inside_tree():
		set_process_unhandled_key_input(s != null)

func _live() -> bool:
	return session != null and is_instance_valid(session)

func _unhandled_key_input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or k.physical_keycode != HOLD_KEY or k.echo:
		return
	if k.pressed:
		if _typing():
			return
		show_list()
		if shown:
			get_viewport().set_input_as_handled()
	else:
		hide_list()

## The release, seen before any GUI control can eat it (only while shown or Tab is down).
func _input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or k.pressed:
		return
	if k.physical_keycode == HOLD_KEY:
		hide_list()
	elif k.physical_keycode == TAB_KEY:
		tab_up()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_tab_reset()
		hide_list()

## Main's Tab press (pressed, not echo). True = taken (multiplayer: the hold has started, or a text field has the
## keyboard and neither key fires); false = single player, main opens People itself as always.
func tab_down() -> bool:
	if not _live():
		return false
	if _typing():
		return true
	if tab_held >= 0.0 or shown:
		return true
	tab_held = 0.0
	if is_inside_tree():
		set_process(true)
		set_process_input(true)
	return true

## Tab released: the list showed = hide it; it never showed = a tap (People). tab_held stops counting at the
## threshold, so below it = released in time.
func tab_up() -> void:
	if tab_held < 0.0:
		return
	var tap := tab_held < TAB_HOLD_S and not shown
	_tab_reset()
	if tap:
		people_tapped.emit()
	else:
		hide_list()

func _process(delta: float) -> void:
	if tab_held < 0.0:
		set_process(false)
		return
	tab_held += delta
	if tab_held >= TAB_HOLD_S and not shown:
		set_process(false)                           # the release now only hides (no per-frame work while shown)
		if _typing():
			_tab_reset()
			return
		show_list()

func _tab_reset() -> void:
	tab_held = -1.0
	if is_inside_tree():
		set_process(false)
		if not shown:
			set_process_input(false)

## A text field has the keyboard: never show the list over typing.
func _typing() -> bool:
	var f: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return f is LineEdit or f is TextEdit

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

func hide_list() -> void:
	if not shown:
		return
	shown = false
	visible = false
	if is_inside_tree() and tab_held < 0.0:
		set_process_input(false)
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
	for p in list:
		if bool(p.get("late", false)) and bool(p.get("online", false)):
			any_late = true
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
		PingBars.cell(h, p, true)
	else:
		h.modulate.a = 0.5
