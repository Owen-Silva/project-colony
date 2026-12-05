extends RefCounted
## The game's UI theme. Uses the art lane's Theme from res://ui/theme/ when it exists, else a minimal
## fallback built here with the SAME type-variation names, so swapping to the real theme is just a path.
##
## Type variations and the control class each is applied to (the art theme should base them the same way):
##   SlotBar, Slot, SlotSelected, ResourceBar, GamePanel, GameTooltip, ConsoleBox -> PanelContainer ("panel")
##   GameButton, WorldListItem -> Button ("normal" / "hover" / "pressed" / "focus" / "disabled")
##   HealthBar -> ProgressBar ("background" / "fill")
##   TitleLogo -> Label
## Usage: GameTheme.apply(control) on every top-level Control (CanvasLayers break theme inheritance),
## then control.theme_type_variation = &"GamePanel" etc.

const ART_THEME_PATH := "res://ui/theme/game_theme.tres"   # first choice; any Theme .tres/.res in ui/theme/ also works
const THEME_DIR := "res://ui/theme/"
const BUILDER_FUNCS := ["get_theme", "build_theme", "make_theme", "build"]   # a ui/theme/*.gd may build it in code

const VARIATIONS := {
	"SlotBar": "PanelContainer", "Slot": "PanelContainer", "SlotSelected": "PanelContainer",
	"ResourceBar": "PanelContainer", "GamePanel": "PanelContainer", "GameTooltip": "PanelContainer",
	"ConsoleBox": "PanelContainer", "GameButton": "Button", "WorldListItem": "Button",
	"HealthBar": "ProgressBar", "TitleLogo": "Label",
}

# Fallback palette: warm, chunky, bold dark outlines (not Minecraft grey).
const INK := Color(0.07, 0.05, 0.07)
const PAPER := Color(1.0, 0.96, 0.88)
const AMBER := Color(0.93, 0.66, 0.29)
const PLUM := Color(0.18, 0.14, 0.2)

static var _theme: Theme
static var _fallback := false

static func get_theme() -> Theme:
	if _theme == null:
		_theme = _load_art()
		_fallback = _theme == null
		if _fallback:
			_theme = build_fallback()
	return _theme

static func is_fallback() -> bool:
	get_theme()
	return _fallback

static func apply(c: Control) -> void:
	c.theme = get_theme()

static func _load_art() -> Theme:
	if ResourceLoader.exists(ART_THEME_PATH):
		var t = load(ART_THEME_PATH)
		if t is Theme:
			return t
	var d := DirAccess.open(THEME_DIR)
	if d == null:
		return null
	var files := Array(d.get_files())
	files.sort()
	for f: String in files:
		var path := THEME_DIR + f.trim_suffix(".remap")
		if path.ends_with(".tres") or path.ends_with(".res"):
			var t = load(path)
			if t is Theme:
				return t
	for f: String in files:
		if f.ends_with(".gd"):
			var s = load(THEME_DIR + f)
			if s is Script:
				for m in s.get_script_method_list():
					if BUILDER_FUNCS.has(m.name):
						var t = s.call(m.name)
						if t is Theme:
							return t
	return null

static func _box(bg: Color, border := INK, width := 3, radius := 6, margin := 10.0) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = border
	b.set_border_width_all(width)
	b.set_corner_radius_all(radius)
	b.content_margin_left = margin
	b.content_margin_right = margin
	b.content_margin_top = margin * 0.6
	b.content_margin_bottom = margin * 0.6
	b.anti_aliasing = false
	return b

static func build_fallback() -> Theme:
	var t := Theme.new()
	for v in VARIATIONS:
		t.set_type_variation(v, VARIATIONS[v])
	t.set_color("font_color", "Label", PAPER)
	t.set_color("font_outline_color", "Label", INK)
	t.set_constant("outline_size", "Label", 4)
	t.set_font_size("font_size", "Label", 15)

	var panel := _box(Color(PLUM, 0.96), INK, 3, 8, 14.0)
	panel.shadow_color = Color(0, 0, 0, 0.35)
	panel.shadow_size = 4
	panel.shadow_offset = Vector2(0, 3)
	t.set_stylebox("panel", "GamePanel", panel)
	t.set_stylebox("panel", "SlotBar", _box(Color(0.12, 0.1, 0.14, 0.88), INK, 3, 10, 6.0))
	t.set_stylebox("panel", "ResourceBar", _box(Color(0.12, 0.1, 0.14, 0.82), INK, 3, 8, 8.0))
	t.set_stylebox("panel", "Slot", _box(Color(0.3, 0.24, 0.29), INK, 3, 6, 4.0))
	t.set_stylebox("panel", "SlotSelected", _box(AMBER, PAPER, 3, 6, 4.0))
	t.set_stylebox("panel", "GameTooltip", _box(Color(0.1, 0.08, 0.11, 0.96), AMBER, 2, 5, 8.0))
	t.set_stylebox("panel", "ConsoleBox", _box(Color(0.04, 0.03, 0.05, 0.82), INK, 2, 5, 8.0))

	# Buttons: amber with ink text, a white focus ring (keyboard navigation stays visible).
	var normal := _box(AMBER)
	var hover := _box(AMBER.lightened(0.18))
	var pressed := _box(AMBER.darkened(0.18))
	var disabled := _box(Color(0.42, 0.38, 0.4))
	var focus := _box(Color(0, 0, 0, 0), PAPER, 2, 7)
	focus.draw_center = false
	for k in [["normal", normal], ["hover", hover], ["pressed", pressed], ["disabled", disabled], ["focus", focus], ["hover_pressed", pressed]]:
		t.set_stylebox(k[0], "GameButton", k[1])
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "GameButton", INK)
	t.set_color("font_disabled_color", "GameButton", Color(0.2, 0.18, 0.2))
	t.set_font_size("font_size", "GameButton", 18)

	# World list rows: plum cards, amber edge when selected (toggle_mode buttons).
	var item := _box(Color(0.24, 0.19, 0.26), INK, 3, 6, 12.0)
	var item_hover := _box(Color(0.31, 0.25, 0.33), INK, 3, 6, 12.0)
	var item_sel := _box(Color(0.34, 0.27, 0.3), AMBER, 3, 6, 12.0)
	for k in [["normal", item], ["hover", item_hover], ["pressed", item_sel], ["hover_pressed", item_sel], ["focus", focus]]:
		t.set_stylebox(k[0], "WorldListItem", k[1])
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "WorldListItem", PAPER)
	t.set_font_size("font_size", "WorldListItem", 15)

	t.set_stylebox("background", "HealthBar", _box(Color(0.12, 0.08, 0.1), INK, 3, 6, 0.0))
	t.set_stylebox("fill", "HealthBar", _box(Color(0.9, 0.3, 0.3), INK, 3, 6, 0.0))
	t.set_color("font_color", "HealthBar", PAPER)
	t.set_color("font_outline_color", "HealthBar", INK)
	t.set_constant("outline_size", "HealthBar", 4)
	t.set_font_size("font_size", "HealthBar", 13)

	t.set_color("font_color", "TitleLogo", Color(1.0, 0.82, 0.45))
	t.set_color("font_outline_color", "TitleLogo", INK)
	t.set_constant("outline_size", "TitleLogo", 14)
	t.set_font_size("font_size", "TitleLogo", 64)
	return t
