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
	GameTheme.apply(root)
	add_child(root)
	debug_label = _label(Vector2(8, 170))      # below the clock card
	debug_label.visible = false
	status_label = _label(Vector2(8, 6))
	status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.position = Vector2(-8, 6)
	status_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_build_menu()
	if ResourceLoader.exists(OPTIONS_PATH):
		options = load(OPTIONS_PATH).new()
		options.visible = false
		root.add_child(options)
		options.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
		options.grow_horizontal = Control.GROW_DIRECTION_BOTH
		options.grow_vertical = Control.GROW_DIRECTION_BOTH
		if options.has_signal("closed"):
			options.closed.connect(close_options)

func _label(pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", 14)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)
	return l

func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = &"GameButton"
	b.custom_minimum_size = Vector2(260, 40)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func _build_menu() -> void:
	panel = PanelContainer.new()
	panel.theme_type_variation = &"GamePanel"
	panel.visible = false
	root.add_child(panel)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 22)
	panel.add_child(h)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	h.add_child(v)
	var title := Label.new()
	title.text = "Paused"
	title.add_theme_font_size_override("font_size", 28)
	v.add_child(title)
	planet_label = Label.new()
	planet_label.add_theme_font_size_override("font_size", 15)
	planet_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.45))
	v.add_child(planet_label)
	_resume = _button(v, "Resume", func(): resume_pressed.emit())
	_button(v, "Options", open_options)
	_button(v, "Save & Quit to Title", func():
		panel.visible = false
		quit_to_title.emit())
	var keys := Label.new()
	keys.text = "Controls\n" + SurvivalHud.HELP_TEXT.replace("   ", "\n")
	keys.add_theme_font_size_override("font_size", 12)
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
