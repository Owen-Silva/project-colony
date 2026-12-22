extends RefCounted
## Project Colony's HUD skin: one Theme built in code (no .tres), cached per ui_scale.
##   const GameTheme = preload("res://ui/theme/game_theme.gd")
##   root_control.theme = GameTheme.get_theme(GameTheme.scale_for(get_viewport_rect().size))
##   some_panel.theme_type_variation = &"Slot"
## Resource form: res://ui/theme/game_theme.tres is a Theme whose script
## (game_theme_resource.gd) calls populate(self, 2) on load, so it always matches this code.
##
## Every piece is pixel art drawn at 1x (ui/theme/ui_art.gd) and scaled by the integer ui_scale
## with nearest filtering. Fonts: ui/theme/pixel_font.gd (font sizes must be multiples of
## PixelFont.SIZE * ui_scale; use PixelFont.size_for(ui_scale, k)).
## ui_scale rule: scale_for(viewport) = floor(viewport height / 360), clamped 1..8, so the HUD is
## always laid out on a 640x360 art-pixel canvas: 1280x720 -> 2, 1920x1080 -> 3, 2560x1440 -> 4.
##
## Margins below are in ART px (multiply by ui_scale for screen px), order left/top/right/bottom.
## | Variation     | Base type      | For                                    | Content margins |
## |---------------|----------------|----------------------------------------|-----------------|
## | SlotBar       | PanelContainer | the hotbar tray (put an HBox of slots in it, separation 1 art px) | 5/5/5/5 |
## | Slot          | PanelContainer | one hotbar slot, 24x24 art with a 16x16 icon inside | 4/4/4/4 |
## | SlotSelected  | PanelContainer | the chosen slot: brass frame drawn 2 art px bigger on every side (expand margin), brighter well; same content size as Slot so swapping never shifts layout | 4/4/4/4 (+2 expand) |
## | HealthBar     | ProgressBar    | hero health: brass medallion + red gem on the left, carved capsule, 6 art px segments. Height 18 art. Set show_percentage = false. Below ~30% swap the fill: add_theme_stylebox_override(&"fill", GameTheme.health_fill_low(ui_scale)) | 19/9/5/9 (min height 18) |
## | ResourceBar   | PanelContainer | the top resource strip / small info chips (dark text) | 7/5/7/5 |
## | GamePanel     | PanelContainer | building / inventory / pause / world list panels (parchment, dark text) | 11/10/11/10 |
## | GameButton    | Button         | carved wood button, light outlined text; pressed sinks 1 art px; disabled greys; focus = brass ring | 8/3/8/4 (pressed 8/4/8/3) |
## | TitleLogo     | Label          | huge logo text: outlined font at 4x, gold, plum drop shadow. For the fancy version use UiArt.logo_texture(text, ui_scale) in a TextureRect | 0 |
## | WorldListItem | Button         | one row of the world list (toggle_mode = true, share a ButtonGroup); hover = light row, pressed = selected brass row with a red marker. Dark text; children Labels should be mouse_filter IGNORE | 9/4/7/4 |
## | GameTooltip   | PanelContainer | small parchment note (Godot's own TooltipPanel/TooltipLabel use the same look) | 5/4/5/4 |
## | ConsoleBox    | PanelContainer | translucent dark chat/command box; LineEdit (default style) is its input; use HudLabel or RichTextLabel (light by default) for lines | 6/5/6/5 |
## Extras (optional helpers, not part of the controls contract):
## | HudLabel      | Label          | light outlined text that reads over the world (key numbers, clock, splash) | 0 |
## | PanelTitle    | Label          | 2x dark title for GamePanel headers | 0 |
## Defaults so plain controls already look on-style: Label = dark UI_TEXT plain pixel font
## (labels mostly live on parchment); Button = GameButton; PanelContainer/Panel = GamePanel;
## ProgressBar = slim carved bar with a green fill; LineEdit = console input; RichTextLabel =
## light text; TooltipPanel/TooltipLabel = GameTooltip; H/VSeparator = 1 art px seam; VScrollBar.

const P = preload("res://game/art/palette.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const UiArt = preload("res://ui/theme/ui_art.gd")

const VARIATIONS := {
	"SlotBar": "PanelContainer", "Slot": "PanelContainer", "SlotSelected": "PanelContainer",
	"HealthBar": "ProgressBar", "ResourceBar": "PanelContainer", "GamePanel": "PanelContainer",
	"GameButton": "Button", "TitleLogo": "Label", "WorldListItem": "Button",
	"GameTooltip": "PanelContainer", "ConsoleBox": "PanelContainer",
}

static var _cache := {}
static var last_build_ms := 0.0

## The integer UI scale for a viewport size (see header).
static func scale_for(viewport_size: Vector2) -> int:
	return clampi(int(viewport_size.y / 360.0), 1, 8)

static func get_theme(ui_scale: int = 2) -> Theme:
	ui_scale = clampi(ui_scale, 1, 8)
	if _cache.has(ui_scale):
		return _cache[ui_scale]
	var t0 := Time.get_ticks_usec()
	var t := _build(ui_scale)
	last_build_ms = (Time.get_ticks_usec() - t0) / 1000.0
	_cache[ui_scale] = t
	return t

## Low-health fill for HealthBar (see table).
static func health_fill_low(ui_scale: int = 2) -> StyleBox:
	return UiArt.box(UiArt.health_fill_low(), ui_scale)

static func _build(k: int) -> Theme:
	var t := Theme.new()
	populate(t, k)
	return t

## Fill `t` (any Theme, e.g. the game_theme.tres resource) with the whole skin at scale `k`.
static func populate(t: Theme, k: int = 2) -> void:
	k = clampi(k, 1, 8)
	var font := PixelFont.get_font()
	var bold := PixelFont.get_font_outlined()
	var fs := PixelFont.size_for(k)
	t.default_font = font
	t.default_font_size = fs
	t.default_base_scale = 1.0

	var light := P.UI_TEXT_LIGHT
	var dark := P.UI_TEXT
	var shadow := Color(P.INK, 0.6)

	# --- Plain defaults -----------------------------------------------------------------------
	t.set_color(&"font_color", &"Label", dark)
	t.set_color(&"font_shadow_color", &"Label", Color(0, 0, 0, 0))
	t.set_constant(&"line_spacing", &"Label", k)
	t.set_constant(&"shadow_offset_x", &"Label", 0)
	t.set_constant(&"shadow_offset_y", &"Label", k)

	var btn := {
		"normal": UiArt.box(UiArt.button("normal"), k),
		"hover": UiArt.box(UiArt.button("hover"), k),
		"pressed": UiArt.box(UiArt.button("pressed"), k),
		"disabled": UiArt.box(UiArt.button("disabled"), k),
		"focus": UiArt.box(UiArt.focus_ring(), k),
	}
	for type in [&"Button", &"GameButton"]:
		_button_styles(t, type, btn)
		t.set_font(&"font", type, bold)
		t.set_font_size(&"font_size", type, fs)
		t.set_color(&"font_color", type, light)
		t.set_color(&"font_hover_color", type, P.BRASS[4])
		t.set_color(&"font_focus_color", type, light)
		t.set_color(&"font_pressed_color", type, P.BRASS[3])
		t.set_color(&"font_hover_pressed_color", type, P.BRASS[4])
		# polish-b: an opaque muted stone grey (MOUNTAIN[4], ~3.6:1 on the greyed disabled face) instead of the cream
		# at half alpha, which blended into the grey wood (~3.1:1, washed out on the pixel font). Still reads as
		# disabled: grey, not cream, and dimmer than the enabled text.
		t.set_color(&"font_disabled_color", type, P.MOUNTAIN[4])
		t.set_color(&"icon_normal_color", type, Color.WHITE)
		t.set_constant(&"h_separation", type, 3 * k)
	t.set_type_variation(&"GameButton", &"Button")

	var panel := UiArt.box(UiArt.game_panel(), k)
	t.set_stylebox(&"panel", &"PanelContainer", panel)
	t.set_stylebox(&"panel", &"Panel", panel)

	t.set_stylebox(&"background", &"ProgressBar", UiArt.box(UiArt.bar_bg(), k))
	t.set_stylebox(&"fill", &"ProgressBar", UiArt.box(UiArt.bar_fill(), k))
	t.set_color(&"font_color", &"ProgressBar", light)
	t.set_color(&"font_outline_color", &"ProgressBar", P.INK)
	t.set_font(&"font", &"ProgressBar", bold)
	t.set_font_size(&"font_size", &"ProgressBar", fs)

	var le := UiArt.box(UiArt.line_edit(), k)
	t.set_stylebox(&"normal", &"LineEdit", le)
	t.set_stylebox(&"read_only", &"LineEdit", le)
	t.set_stylebox(&"focus", &"LineEdit", UiArt.box(UiArt.focus_ring(16, 14), k))
	t.set_color(&"font_color", &"LineEdit", light)
	t.set_color(&"font_placeholder_color", &"LineEdit", Color(light, 0.45))
	t.set_color(&"font_selected_color", &"LineEdit", P.INK)
	t.set_color(&"selection_color", &"LineEdit", Color(P.BRASS[3], 0.8))
	t.set_color(&"caret_color", &"LineEdit", P.BRASS[3])
	t.set_color(&"font_uneditable_color", &"LineEdit", Color(light, 0.6))
	t.set_constant(&"caret_width", &"LineEdit", k)
	t.set_constant(&"minimum_character_width", &"LineEdit", 8)

	t.set_color(&"default_color", &"RichTextLabel", light)
	t.set_color(&"font_shadow_color", &"RichTextLabel", Color(P.INK, 0.8))
	t.set_constant(&"shadow_offset_x", &"RichTextLabel", 0)
	t.set_constant(&"shadow_offset_y", &"RichTextLabel", k)
	t.set_constant(&"line_separation", &"RichTextLabel", k)
	for f in [&"normal_font", &"bold_font", &"italics_font", &"bold_italics_font", &"mono_font"]:
		t.set_font(f, &"RichTextLabel", font)
	for f in [&"normal_font_size", &"bold_font_size", &"italics_font_size", &"bold_italics_font_size", &"mono_font_size"]:
		t.set_font_size(f, &"RichTextLabel", fs)

	var sep := StyleBoxLine.new()
	sep.color = P.PARCHMENT[0]
	sep.thickness = k
	t.set_stylebox(&"separator", &"HSeparator", sep)
	t.set_constant(&"separation", &"HSeparator", 6 * k)
	var vsep := StyleBoxLine.new()
	vsep.color = P.PARCHMENT[0]
	vsep.thickness = k
	vsep.vertical = true
	t.set_stylebox(&"separator", &"VSeparator", vsep)
	t.set_constant(&"separation", &"VSeparator", 6 * k)

	for sb in [&"VScrollBar", &"HScrollBar"]:
		t.set_stylebox(&"scroll", sb, UiArt.box(UiArt.scroll_track(), k))
		t.set_stylebox(&"scroll_focus", sb, UiArt.box(UiArt.scroll_track(), k))
		t.set_stylebox(&"grabber", sb, UiArt.box(UiArt.scroll_grabber(), k))
		t.set_stylebox(&"grabber_highlight", sb, UiArt.box(UiArt.scroll_grabber("hover"), k))
		t.set_stylebox(&"grabber_pressed", sb, UiArt.box(UiArt.scroll_grabber("hover"), k))

	for c in [&"HBoxContainer", &"VBoxContainer"]:
		t.set_constant(&"separation", c, 2 * k)

	# --- Contract variations ------------------------------------------------------------------
	_panel_var(t, &"SlotBar", UiArt.box(UiArt.slot_bar(), k))
	_panel_var(t, &"Slot", UiArt.box(UiArt.slot(), k))
	_panel_var(t, &"SlotSelected", UiArt.box(UiArt.slot_selected(), k))
	_panel_var(t, &"ResourceBar", UiArt.box(UiArt.resource_bar(), k))
	_panel_var(t, &"GamePanel", panel)

	var tip := UiArt.box(UiArt.tooltip(), k)
	_panel_var(t, &"GameTooltip", tip)
	t.set_stylebox(&"panel", &"TooltipPanel", tip)
	t.set_color(&"font_color", &"TooltipLabel", dark)
	t.set_font(&"font", &"TooltipLabel", font)
	t.set_font_size(&"font_size", &"TooltipLabel", fs)
	t.set_color(&"font_shadow_color", &"TooltipLabel", Color(0, 0, 0, 0))

	# Lane play-fix: an OptionButton's open list (letters' To / By / Gift, Options, trade lines) was the engine's grey box.
	t.set_stylebox(&"panel", &"PopupMenu", tip)
	t.set_stylebox(&"hover", &"PopupMenu", UiArt.box(UiArt.list_hover(), k))
	t.set_stylebox(&"separator", &"PopupMenu", sep)
	t.set_font(&"font", &"PopupMenu", font)
	t.set_font_size(&"font_size", &"PopupMenu", fs)
	t.set_color(&"font_color", &"PopupMenu", dark)
	t.set_color(&"font_hover_color", &"PopupMenu", dark)
	t.set_color(&"font_disabled_color", &"PopupMenu", Color(dark, 0.5))
	t.set_constant(&"v_separation", &"PopupMenu", 4 * k)
	t.set_constant(&"h_separation", &"PopupMenu", 3 * k)
	t.set_constant(&"item_start_padding", &"PopupMenu", 3 * k)
	t.set_constant(&"item_end_padding", &"PopupMenu", 3 * k)
	for on in [true, false]:
		var mark := UiArt.list_mark(on, k)
		for nm in ["radio_%s", "%s"]:
			t.set_icon(nm % ("checked" if on else "unchecked"), &"PopupMenu", mark)

	_panel_var(t, &"ConsoleBox", UiArt.box(UiArt.console_box(), k))

	t.set_type_variation(&"HealthBar", &"ProgressBar")
	t.set_stylebox(&"background", &"HealthBar", UiArt.box(UiArt.health_bg(), k))
	t.set_stylebox(&"fill", &"HealthBar", UiArt.box(UiArt.health_fill(), k))

	t.set_type_variation(&"TitleLogo", &"Label")
	t.set_font(&"font", &"TitleLogo", bold)
	t.set_font_size(&"font_size", &"TitleLogo", PixelFont.size_for(k, 4))
	t.set_color(&"font_color", &"TitleLogo", P.BRASS[3])
	t.set_color(&"font_shadow_color", &"TitleLogo", Color(P.INK, 0.55))
	t.set_constant(&"shadow_offset_x", &"TitleLogo", 0)
	t.set_constant(&"shadow_offset_y", &"TitleLogo", 2 * k)

	t.set_type_variation(&"WorldListItem", &"Button")
	t.set_stylebox(&"normal", &"WorldListItem", UiArt.box(UiArt.world_row("normal"), k))
	t.set_stylebox(&"hover", &"WorldListItem", UiArt.box(UiArt.world_row("hover"), k))
	var sel := UiArt.box(UiArt.world_row("pressed"), k)
	t.set_stylebox(&"pressed", &"WorldListItem", sel)
	t.set_stylebox(&"hover_pressed", &"WorldListItem", sel)
	t.set_stylebox(&"disabled", &"WorldListItem", UiArt.box(UiArt.world_row("normal"), k))
	t.set_stylebox(&"focus", &"WorldListItem", UiArt.box(UiArt.focus_ring(), k))
	t.set_font(&"font", &"WorldListItem", font)
	for c in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]:
		t.set_color(c, &"WorldListItem", dark)
	t.set_color(&"font_disabled_color", &"WorldListItem", Color(dark, 0.5))

	# --- Extras -------------------------------------------------------------------------------
	t.set_type_variation(&"HudLabel", &"Label")
	t.set_font(&"font", &"HudLabel", bold)
	t.set_color(&"font_color", &"HudLabel", light)
	t.set_color(&"font_shadow_color", &"HudLabel", Color(0, 0, 0, 0))
	t.set_type_variation(&"PanelTitle", &"Label")
	t.set_font_size(&"font_size", &"PanelTitle", PixelFont.size_for(k, 2))
	t.set_color(&"font_color", &"PanelTitle", dark)
	t.set_color(&"font_shadow_color", &"PanelTitle", Color(P.PARCHMENT[0], 0.9))
	t.set_constant(&"shadow_offset_x", &"PanelTitle", 0)
	t.set_constant(&"shadow_offset_y", &"PanelTitle", k)

static func _panel_var(t: Theme, name: StringName, sb: StyleBox) -> void:
	t.set_type_variation(name, &"PanelContainer")
	t.set_stylebox(&"panel", name, sb)

static func _button_styles(t: Theme, type: StringName, s: Dictionary) -> void:
	t.set_stylebox(&"normal", type, s["normal"])
	t.set_stylebox(&"hover", type, s["hover"])
	t.set_stylebox(&"pressed", type, s["pressed"])
	t.set_stylebox(&"hover_pressed", type, s["pressed"])
	t.set_stylebox(&"disabled", type, s["disabled"])
	t.set_stylebox(&"focus", type, s["focus"])
