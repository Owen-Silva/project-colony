extends CanvasLayer
## Screen-space UI: F3 debug overlay, status line (speed/pause/toasts), Esc settings panel.

const SettingsRes = preload("res://ui/settings.gd")

signal quit_to_title

var settings
var debug_label: Label
var status_label: Label
var panel: PanelContainer
var _fps_opt: OptionButton
var _vsync_box: CheckBox
var _toast := ""
var _toast_until := 0

func _ready() -> void:
	layer = 10
	debug_label = _label(Vector2(8, 150))      # below the clock and help box
	debug_label.visible = false
	status_label = _label(Vector2(8, 6))
	status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status_label.position = Vector2(-8, 6)
	status_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_build_panel()

func _label(pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 4)
	l.add_theme_font_size_override("font_size", 14)
	add_child(l)
	return l

func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.visible = false
	add_child(panel)
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	m.add_child(v)
	var title := Label.new()
	title.text = "Settings"
	v.add_child(title)
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = "FPS cap  "
	row.add_child(l)
	_fps_opt = OptionButton.new()
	for cap in SettingsRes.FPS_CAPS:
		_fps_opt.add_item("Off" if cap == 0 else str(cap))
	_fps_opt.item_selected.connect(_on_fps)
	row.add_child(_fps_opt)
	v.add_child(row)
	_vsync_box = CheckBox.new()
	_vsync_box.text = "VSync"
	_vsync_box.toggled.connect(_on_vsync)
	v.add_child(_vsync_box)
	var close := Button.new()
	close.text = "Close (Esc)"
	close.pressed.connect(toggle_panel)
	v.add_child(close)
	var quit := Button.new()
	quit.text = "Save and quit to title"
	quit.pressed.connect(func():
		panel.visible = false
		quit_to_title.emit())
	v.add_child(quit)

func toggle_panel() -> void:
	panel.visible = not panel.visible
	if panel.visible:
		_fps_opt.select(SettingsRes.FPS_CAPS.find(settings.fps_cap))
		_vsync_box.set_pressed_no_signal(settings.vsync)
		_fps_opt.grab_focus()

func _on_fps(idx: int) -> void:
	settings.fps_cap = SettingsRes.FPS_CAPS[idx]
	settings.apply()
	settings.save_cfg()

func _on_vsync(on: bool) -> void:
	settings.vsync = on
	settings.apply()
	settings.save_cfg()

func toast(msg: String) -> void:
	_toast = msg
	_toast_until = Time.get_ticks_msec() + 2500

func set_status(speed_text: String) -> void:
	var t := speed_text
	if Time.get_ticks_msec() < _toast_until:
		t = _toast + "\n" + t
	status_label.text = t
