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
## then control.theme_type_variation = &"GamePanel" etc. The theme follows the window: scale_for(viewport)
## (720p -> 2, 1080p -> 3) and a resize re-themes + re-applies set_font / set_min / set_sep tags.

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
## look-lk5 #13 ("clean and bright"): the one named colour for secondary text on parchment panels (hints, counts,
## "Workers 18 -> 17"). Same value as palette.gd UI_TEXT_MUTED. The old per-screen DIM #7d5c47 read ~4.3:1 on the
## cream and washed out on the thin pixel font; this reads ~6.8:1 and still sits clearly under the main text.
const TEXT_MUTED := Color("#5b4034")
## look-lk5b #4: the title ink on parchment cards (the COMMAND card's "COMMAND"): the art theme's dark text / PanelTitle
## ink (palette.gd UI_TEXT), set by name so a title never falls back to a grey default. ~11.6:1 on PARCHMENT[2].
const TITLE_INK := Color("#2b1d24")

## WCAG contrast ratio of two opaque colours (1..21). Used by the look tests to hold text contrast.
static func contrast(a: Color, b: Color) -> float:
	var la := 0.2126 * _lin(a.r) + 0.7152 * _lin(a.g) + 0.0722 * _lin(a.b)
	var lb := 0.2126 * _lin(b.r) + 0.7152 * _lin(b.g) + 0.0722 * _lin(b.b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)

static func _lin(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

const ART_THEME_SCRIPT := "res://ui/theme/game_theme.gd"   # builds the art theme at any integer ui_scale
const PixelFont = preload("res://ui/theme/pixel_font.gd")

static var _themes := {}          # ui_scale -> Theme
static var _fallback := false
## The HUD's current integer scale (art px -> screen px). Set by every Scaler on resize, so code
## that lays out in art px can multiply by it. 720p -> 2, 1080p -> 3 (see scale_for).
static var ui_scale := 2

## floor(viewport height / 360), clamped 1..8: the HUD is laid out on a 640x360 art-px canvas.
## v0.2.3 polish: and at most floor(width / 320), so a narrow window (393x852, a phone-shaped one) keeps at least the
## 320 art px the HUD is laid out for at 320x568 instead of a desktop-sized HUD clipped at both sides. Every window
## at least 320 * the height scale wide (1280x720, 1366x768, 1920x1080, 2560x1440 ...) keeps its scale.
static func scale_for(viewport_size: Vector2) -> int:
	return clampi(mini(int(viewport_size.y / 360.0), int(viewport_size.x / 320.0)), 1, 8)

## The UI theme for `scale` (art theme built in code when present, else the fallback; cached).
static func get_theme(scale: int = -1) -> Theme:
	if scale < 1:
		scale = ui_scale
	if _themes.has(scale):
		return _themes[scale]
	var t: Theme = null
	if ResourceLoader.exists(ART_THEME_SCRIPT):
		var sc = load(ART_THEME_SCRIPT)
		if sc is Script and sc.has_method("get_theme"):   # static methods show up on the Script
			t = sc.get_theme(scale)
	if t == null:
		t = _load_art()
	_fallback = t == null
	if _fallback:
		t = build_fallback()
	_themes[scale] = t
	return t

static func is_fallback() -> bool:
	get_theme()
	return _fallback

## Give `c` the theme for its viewport's scale, and keep it right on window resize: adds a Scaler
## child that re-themes `c` and re-applies every scale-tagged font size / min size / separation
## under it (set_font / set_min / set_sep). Returns the Scaler (signal `rescaled(scale)` for
## code-placed offsets). Safe to call before `c` is in the tree.
static func apply(c: Control) -> Node:
	c.theme = get_theme(_guess_scale())
	for ch in c.get_children():
		if ch is Scaler:
			return ch
	var s := Scaler.new()
	s.name = "ThemeScaler"
	c.add_child(s)
	return s

## Font size = k x the pixel font's base size at the current scale (always a PixelFont multiple).
static func set_font(c: Control, k: int = 1) -> void:
	c.set_meta(&"gt_fs", k)
	c.add_theme_font_size_override(&"font_size", PixelFont.size_for(ui_scale, k))

## Minimum size in ART px (x ui_scale on screen).
static func set_min(c: Control, art: Vector2) -> void:
	c.set_meta(&"gt_min", art)
	c.custom_minimum_size = art * ui_scale

## Box separation in ART px (GridContainer: both h_ and v_separation).
static func set_sep(c: Control, art: int) -> void:
	c.set_meta(&"gt_sep", art)
	_sep(c, art * ui_scale)

static func _sep(c: Control, v: int) -> void:
	if c is GridContainer or c is FlowContainer:   # look-lk5: flows have no "separation" (it did nothing there)
		c.add_theme_constant_override(&"h_separation", v)
		c.add_theme_constant_override(&"v_separation", v)
	else:
		c.add_theme_constant_override(&"separation", v)

## Art px -> screen px at the current scale.
static func px(art: float) -> float:
	return art * ui_scale

static func _guess_scale() -> int:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		ui_scale = scale_for(tree.root.get_visible_rect().size)
	return ui_scale

## Re-apply every scale tag under `n` (fonts, min sizes, separations).
static func rescale_tree(n: Node) -> void:
	if n is Control:
		var c := n as Control
		if c.has_meta(&"gt_fs"):
			c.add_theme_font_size_override(&"font_size", PixelFont.size_for(ui_scale, int(c.get_meta(&"gt_fs"))))
		if c.has_meta(&"gt_min"):
			c.custom_minimum_size = Vector2(c.get_meta(&"gt_min")) * ui_scale
		if c.has_meta(&"gt_sep"):
			_sep(c, int(c.get_meta(&"gt_sep")) * ui_scale)
	for ch in n.get_children():
		rescale_tree(ch)

const _GT = preload("res://ui/game_theme.gd")   # self, for the inner class

## Lives under a themed root Control; follows the viewport size.
class Scaler extends Node:
	signal rescaled(scale: int)
	var scale := 0

	func _ready() -> void:
		get_viewport().size_changed.connect(_check)
		_check.call_deferred()      # after the owner built its children

	func _check() -> void:
		var vp := get_viewport()
		if vp == null:
			return
		var s := _GT.scale_for(vp.get_visible_rect().size)
		_GT.ui_scale = s
		if s == scale:
			return
		scale = s
		var c := get_parent() as Control
		if c != null:
			c.theme = _GT.get_theme(s)
			_GT.rescale_tree(c)
		rescaled.emit(s)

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
	t.set_color("font_disabled_color", "GameButton", Color(0.84, 0.8, 0.75))   # muted parchment, ~3.8:1 on the grey box (dark ink was ~2.2:1)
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
