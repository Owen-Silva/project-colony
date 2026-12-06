extends CanvasLayer
## Screen-space UI: F3 debug overlay, status line (speed/pause/toasts) and the Esc pause menu
## (Resume / Options / Save & Quit to Title) with the planet's name and a controls reference.
## Pausing the sim while the menu is open is main.gd's job (it owns the commands).

signal quit_to_title
signal resume_pressed

const SettingsRes = preload("res://ui/settings.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const OPTIONS_PATH := "res://ui/options_panel.gd"

var settings
var prefs                        # ui/ui_prefs.gd (title-screen pick), set by main
var root: Control
var debug_label: Label
var status_label: Label
var panel: PanelContainer        # the pause menu
var options: Control             # ui/options_panel.gd (null if missing)
var planet_label: Label
var _resume: Button
var _toast := ""
var _toast_until := 0

func _ready() -> void:
	layer = 10
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var scaler := GameTheme.apply(root)
	scaler.rescaled.connect(func(_s): _layout())
	add_child(root)
	debug_label = _label(Vector2.ZERO)
	debug_label.visible = false
	status_label = _label(Vector2.ZERO)
	status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_build_menu()
	_layout()
	if ResourceLoader.exists(OPTIONS_PATH):
		options = load(OPTIONS_PATH).new()
		options.visible = false
		root.add_child(options)
		options.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
		options.grow_horizontal = Control.GROW_DIRECTION_BOTH
		options.grow_vertical = Control.GROW_DIRECTION_BOTH
		if options.has_signal("closed"):
			options.closed.connect(close_options)

## Code-placed labels, in art px (re-run when the window's ui scale changes).
func _layout() -> void:
	var k := GameTheme.ui_scale
	debug_label.position = Vector2(4, 85) * k      # below the clock card
	var right := -4.0 * k if _status_right < 0.0 else _status_right - root.size.x
	status_label.offset_left = right                # anchored top-right, grows left from here
	status_label.offset_right = right
	var top := 3.0 * k if _status_below < 0.0 else _status_below + 2.0 * k
	status_label.offset_top = top
	status_label.offset_bottom = top

## The badge sits under a top-right box (main's minimap: its bottom edge in px), or at the top when y < 0.
## At 1080p the minimap is 36 px from the top and the 3x badge text is taller than that: they overlapped.
var _status_below := -1.0
func set_status_below(y: float) -> void:
	if y == _status_below:
		return
	_status_below = y
	_layout()

## While the building panel is open the badge right-aligns to x (the panel's left edge minus a gap, so it never
## draws inside the panel; toasts keep showing there); x < 0 = back at the right edge. Acts on change only.
var _status_right := -1.0
func set_status_right(x: float) -> void:
	if x == _status_right:
		return
	_status_right = x
	_layout()

## The badge is on layer 10, above the full screens (layer 8: inventory, storage, overview, tech), so it hides while a
## reason is on: "f1" (main), one per open screen (main hooks each screen root's visibility_changed). Acts on change only.
var _status_off := {}
func status_off(reason: String, off: bool) -> void:
	if off == _status_off.has(reason):
		return
	if off:
		_status_off[reason] = true
	else:
		_status_off.erase(reason)
	status_label.visible = _status_off.is_empty()

func _label(pos: Vector2) -> Label:
	var l := Label.new()
	l.theme_type_variation = &"HudLabel"        # reads over the world
	l.position = pos
	GameTheme.set_font(l, 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	GameTheme.set_min(b, (Vector2(260, 40)) / 2.0)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _build_menu() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	root.add_child(panel)
	var h := HBoxContainer.new()
	GameTheme.set_sep(h, 11)
	panel.add_child(h)
	var v := VBoxContainer.new()
	GameTheme.set_sep(v, 5)
	h.add_child(v)
	var title := Label.new()
	title.text = "Paused"
	title.theme_type_variation = &"PanelTitle"
	GameTheme.set_font(title, 2)
	v.add_child(title)
	planet_label = Label.new()
	GameTheme.set_font(planet_label, 1)
	v.add_child(planet_label)
	_resume = _button(v, "Resume", func(): resume_pressed.emit())
	_button(v, "Options", open_options)
	_button(v, "Save & Quit to Title", func():
		panel.visible = false
		quit_to_title.emit())
	var keys := Label.new()
	keys.text = "Controls\n" + SurvivalHud.HELP_TEXT.replace("   ", "\n")
	GameTheme.set_font(keys, 1)
	keys.modulate = Color(1, 1, 1, 0.8)
	h.add_child(keys)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH

func menu_open() -> bool:
	return panel.visible or (options != null and options.visible)

func open_menu(planet: String = "") -> void:
	planet_label.text = ("Planet " + planet) if planet != "" else ""
	planet_label.visible = planet != ""
	panel.visible = true
	_resume.grab_focus()

func close_menu() -> void:
	panel.visible = false
	if options != null:
		options.visible = false

## Esc inside the menu: options -> the menu, the menu -> closed. Returns true if it closed the menu.
func back() -> bool:
	if options != null and options.visible:
		close_options()
		return false
	close_menu()
	return true

## Old name kept for scripts/tests: Esc opens, Esc again closes.
func toggle_panel() -> void:
	if menu_open():
		close_menu()
	else:
		open_menu()

func open_options() -> void:
	if options == null:
		toast("Options are not available")
		return
	options.settings = settings
	if "prefs" in options:
		options.prefs = prefs
	panel.visible = false
	options.visible = true
	if options.has_method("open"):
		options.open()

func close_options() -> void:
	if options != null:
		options.visible = false
	panel.visible = true
	_resume.grab_focus()

func toast(msg: String) -> void:
	_toast = msg
	_toast_until = Time.get_ticks_msec() + 2500

func set_status(speed_text: String) -> void:
	var t := speed_text
	if Time.get_ticks_msec() < _toast_until:
		t = _toast + "\n" + t
	status_label.text = t
