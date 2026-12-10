extends CanvasLayer
## Lane dev-channel: the small "DEV <sha> <date>" line a dev build shows (game/dev_build.gd). Its own CanvasLayer
## (above the title and the HUD, under the updater's button), added by main._ready only when wanted(): a dev build,
## or a source run with the test-only --dev-badge. Quiet on purpose: the title screen's version-line look (HudLabel,
## light text at 72%), top-right on the title, bottom-right in a world (just above the menu bar), never takes input.
## Test-only: --dev-badge-shot=<png> saves the frame 3 s after start (--dev-badge-shot-after=<s> to change), then quits
## (tools/cloud_dev_shots.sh).

const DevBuild = preload("res://game/dev_build.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const MENU_BAR_PATH = "res://ui/menu_bar.gd"     # read-only: reserve_px() = the bottom bar's height (if it has one)

var label: Label
var _scale := 0
var _title_mode := -1                # -1 = not laid out yet
var _menu_bar = null
var _shot_path := ""
var _shot_t := 3.0

static func wanted() -> bool:
	return DevBuild.is_dev() or _arg("dev-badge") != ""

static func _arg(name: String) -> String:
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a == "--" + name:
			return "1"
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return ""

func _ready() -> void:
	layer = 99
	name = "DevBadge"
	label = Label.new()
	label.name = "DevBadgeLabel"
	label.text = DevBuild.current_badge_text()
	label.theme_type_variation = &"HudLabel"
	label.add_theme_color_override(&"font_color", P.UI_TEXT_LIGHT)
	label.modulate = Color(1, 1, 1, 0.72)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.tooltip_text = ""
	add_child(label)
	if ResourceLoader.exists(MENU_BAR_PATH):
		var mb = load(MENU_BAR_PATH)
		if mb is Script:
			for m in mb.get_script_method_list():
				if m.name == "reserve_px":
					_menu_bar = mb
	_shot_path = _arg("dev-badge-shot")
	if _arg("dev-badge-shot-after") != "":
		_shot_t = maxf(0.5, _arg("dev-badge-shot-after").to_float())
	get_viewport().size_changed.connect(_layout)
	_layout()

func _on_title() -> bool:
	var main := get_parent()
	var tm = main.get("title") if main != null else null    # main.title = the TitleMenu (a Window's own title is a String)
	if not (tm is Node) or not ("visible" in tm):
		return true
	return tm.visible

func _process(delta: float) -> void:
	if int(_on_title()) != _title_mode:
		_layout()
	if _shot_path != "":
		_shot_t -= delta
		if _shot_t <= 0.0:
			var p := _shot_path
			_shot_path = ""
			var img := get_viewport().get_texture().get_image()
			var err := img.save_png(p)
			print("DEVBADGE: shot %s %s (%s)" % [p, error_string(err), label.text])
			get_tree().quit()

func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := GameTheme.scale_for(vp)
	if k != _scale:
		_scale = k
		label.theme = GameTheme.get_theme(k)
	var t := _on_title()
	_title_mode = int(t)
	var m := 6.0 * k
	label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	if t:
		label.set_anchors_preset(Control.PRESET_TOP_RIGHT)    # title: top-right (the updater card is bottom-right)
		label.grow_vertical = Control.GROW_DIRECTION_END
		label.offset_top = m
		label.offset_bottom = m
	else:
		var lift := m
		if _menu_bar != null:
			lift += float(_menu_bar.reserve_px(vp))   # in a world: bottom-right, just above the menu bar
		label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		label.grow_vertical = Control.GROW_DIRECTION_BEGIN
		label.offset_top = -lift
		label.offset_bottom = -lift
	label.offset_left = -m
	label.offset_right = -m
