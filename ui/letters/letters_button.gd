extends PanelContainer
## Letters (lane letters-ui): the HUD's Letters button (multiplayer only), next to the players chip and in its
## look (GameTooltip parchment). A code-drawn envelope, "Letters", and a red count badge while letters are unread.
## A click opens the mailbox (the same as L). Redrawn only by set_unread(), never per frame.

signal pressed

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const ICON_ART := Vector2(11, 8)

var icon: Control
var label: Label
var badge: PanelContainer
var badge_label: Label
var unread := 0

func _init() -> void:
	name = "LettersButton"
	theme_type_variation = &"GameTooltip"
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tooltip_text = "Letters (L)"
	var h := EUI.hbox(self, 3)
	icon = Control.new()
	icon.name = "Envelope"
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(icon, ICON_ART)
	icon.draw.connect(_draw_envelope)
	h.add_child(icon)
	label = EUI.label(h, "Letters")
	label.name = "Text"
	badge = PanelContainer.new()
	badge.name = "Badge"
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = EUI.BAD
	sb.border_color = GameTheme.INK
	sb.set_border_width_all(maxi(1, int(GameTheme.px(1))))
	sb.set_corner_radius_all(int(GameTheme.px(3)))
	sb.content_margin_left = GameTheme.px(3)
	sb.content_margin_right = GameTheme.px(3)
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	badge.add_theme_stylebox_override(&"panel", sb)
	h.add_child(badge)
	badge_label = EUI.label(badge, "0")
	badge_label.add_theme_color_override(&"font_color", GameTheme.PAPER)
	badge.visible = false
	visible = false

## Show the unread count (0 hides the badge; 99+ past 99).
func set_unread(n: int) -> void:
	unread = maxi(0, n)
	badge.visible = unread > 0
	badge_label.text = str(unread) if unread <= 99 else "99+"
	tooltip_text = "Letters (L): %d unread" % unread if unread > 0 else "Letters (L)"

func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		pressed.emit()
		accept_event()

## A sealed envelope: paper body, ink outline, the flap's V, and a red wax seal at the point. Whole art px only.
func _draw_envelope() -> void:
	var s := float(GameTheme.ui_scale)
	var w := ICON_ART.x * s
	var hh := ICON_ART.y * s
	icon.draw_rect(Rect2(0, 0, w, hh), GameTheme.INK)
	icon.draw_rect(Rect2(s, s, w - 2 * s, hh - 2 * s), Color(0.96, 0.9, 0.76))
	var cx := floorf(ICON_ART.x * 0.5)
	for i in int(cx):                             # the flap: a stepped V from the top corners to the middle
		var y := s + floorf(float(i) * (ICON_ART.y - 4) / cx) * s
		icon.draw_rect(Rect2(s + i * s, y, s, s), GameTheme.INK)
		icon.draw_rect(Rect2(w - 2 * s - i * s, y, s, s), GameTheme.INK)
	icon.draw_rect(Rect2((cx - 1) * s, (ICON_ART.y - 4) * s, 2 * s, 2 * s), EUI.BAD)
