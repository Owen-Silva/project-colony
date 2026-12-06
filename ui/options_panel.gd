extends PanelContainer
## Options panel (used by the title menu, and by the pause menu with show_design_picker = false).
## Rows: FPS cap, VSync, "Title screen" design picker, Done. Changes apply and save at once.
## The parent sets `settings` (ui/settings.gd) and `prefs` (ui/ui_prefs.gd) before add_child, handles Esc,
## and listens to `closed` / `design_changed`.

signal closed
signal design_changed(id: String)

const GameTheme = preload("res://ui/game_theme.gd")
const HomeLoader = preload("res://ui/home/home_loader.gd")

var settings                      # ui/settings.gd instance (may be null in tests)
var prefs                         # ui/ui_prefs.gd instance (may be null)
var show_design_picker := true:
	set(v):
		show_design_picker = v
		if _design_row:
			_design_row.visible = v

var fps_option: OptionButton
var vsync_check: CheckButton
var design_option: OptionButton
var done_button: Button
var _design_row: Control
var _design_ids: Array = []

func _ready() -> void:
	theme_type_variation = &"GamePanel"
	if theme == null:
		GameTheme.apply(self)
	custom_minimum_size = Vector2(500, 0)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 18)
	add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	m.add_child(v)
	var title := Label.new()
	title.text = "Options"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)

	fps_option = OptionButton.new()
	fps_option.name = "FpsCap"
	for c in _caps():
		fps_option.add_item("Uncapped" if int(c) == 0 else "%d FPS" % int(c))
	fps_option.item_selected.connect(_on_fps)
	v.add_child(_row("FPS cap", fps_option))

	vsync_check = CheckButton.new()
	vsync_check.name = "VSync"
	vsync_check.toggled.connect(_on_vsync)
	v.add_child(_row("VSync", vsync_check))

	design_option = OptionButton.new()
	design_option.name = "TitleScreen"
	design_option.item_selected.connect(_on_design)
	_design_row = _row("Title screen", design_option)
	_design_row.visible = show_design_picker
	v.add_child(_design_row)

	done_button = Button.new()
	done_button.name = "Done"
	done_button.text = "Done"
	done_button.theme_type_variation = &"GameButton"
	done_button.custom_minimum_size = Vector2(0, 46)
	done_button.pressed.connect(func(): closed.emit())
	v.add_child(done_button)
	_refresh()

func _row(label: String, ctl: Control) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 18)
	l.custom_minimum_size = Vector2(150, 0)
	h.add_child(l)
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctl.custom_minimum_size = Vector2(0, 40)
	ctl.add_theme_font_size_override("font_size", 17)
	h.add_child(ctl)
	return h

func _caps() -> Array:
	return settings.FPS_CAPS if settings != null else [0, 60, 120, 144]

## Refresh every row from settings/prefs and focus the first control.
func open() -> void:
	visible = true
	_refresh()
	if fps_option:
		fps_option.grab_focus()

func _refresh() -> void:
	if fps_option == null:
		return
	var caps := _caps()
	fps_option.select(maxi(0, caps.find(int(settings.fps_cap)) if settings != null else 0))
	vsync_check.set_pressed_no_signal(bool(settings.vsync) if settings != null else false)
	_vsync_text()
	fps_option.disabled = settings == null
	vsync_check.disabled = settings == null
	design_option.clear()
	_design_ids = HomeLoader.list_designs()
	var cur := _current_design()
	for i in _design_ids.size():
		design_option.add_item(HomeLoader.display_name(_design_ids[i]))
		if _design_ids[i] == cur:
			design_option.select(i)

func _current_design() -> String:
	var id := ""
	if prefs != null:
		id = String(prefs.home_design)
	if id == "" or not _design_ids.has(id):
		id = HomeLoader.default_design()
	return id

func _on_fps(i: int) -> void:
	if settings == null:
		return
	settings.fps_cap = int(_caps()[i])
	settings.apply()
	settings.save_cfg()

## The switch alone read as an empty row (QA run 1 V-16): it says On / Off beside the knob.
func _vsync_text() -> void:
	vsync_check.text = "On" if vsync_check.button_pressed else "Off"

func _on_vsync(on: bool) -> void:
	_vsync_text()
	if settings == null:
		return
	settings.vsync = on
	settings.apply()
	settings.save_cfg()

func _on_design(i: int) -> void:
	select_design(_design_ids[i])

## Picks a title-screen design (as if chosen in the list): saves prefs and emits design_changed.
func select_design(id: String) -> void:
	if prefs != null:
		prefs.home_design = id
		prefs.save_cfg()
	var idx := _design_ids.find(id)
	if idx >= 0 and design_option and design_option.selected != idx:
		design_option.select(idx)
	design_changed.emit(id)
