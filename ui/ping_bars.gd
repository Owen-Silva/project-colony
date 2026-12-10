extends Control
## Multiplayer: code-drawn signal bars for one player's ping (lane ping-list), Minecraft Tab-list style. Three bars
## rising left to right; net/ping.gd's bars(ms) of them are lit in the tier colour (green under 100 ms, yellow under
## 250 ms, red at 250 ms or more, on the game theme's parchment palette), the rest are faint. No ping = all faint.
## Drawn only when set_ping() changes the value (queue_redraw), never per frame.
## cell() builds the bars plus the "123 ms" / "Host" text used by the Tab list and the Players panel rows.

const EUI = preload("res://ui/econ/econ_ui.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Ping = preload("res://net/ping.gd")

const ART := Vector2(9, 7)            # art px: 3 bars 2 px wide, 1 px gaps (+1 px outline)
const SELF_PATH := "res://ui/ping_bars.gd"
const MS_ART := 34                    # the ms label's min width in art px ("999 ms")
const GREEN := EUI.GOOD
const YELLOW := Color("#a8761a")      # GameTheme.AMBER, darkened to read on parchment like GOOD / BAD
const RED := EUI.BAD
const OFF := Color(0.43, 0.35, 0.29, 0.35)   # EUI.MUTED, faint

var ms := -1
var draws := 0                        # tests: redraws (only on a changed ping)

func _init() -> void:
	name = "PingBars"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(self, ART)

func set_ping(p_ms: int) -> void:
	if p_ms == ms:
		return
	ms = p_ms
	queue_redraw()

## The tier colour for a ping (bars > 0), or the faint colour.
static func color_for(p_ms: int) -> Color:
	match Ping.bars(p_ms):
		3: return GREEN
		2: return YELLOW
		1: return RED
	return OFF

func _draw() -> void:
	draws += 1
	var k := size.x / ART.x if size.x > 0.0 else float(GameTheme.ui_scale)
	var lit := Ping.bars(ms)
	var c := color_for(ms)
	for i in 3:
		var h := (i + 1) * 2 + 1                       # 3, 5, 7 art px
		var r := Rect2(Vector2(i * 3, ART.y - h) * k, Vector2(2, h) * k)
		draw_rect(r, c if i < lit else OFF)

## Bars + "123 ms" for an online player; "Host" (no bars) for the host's row when show_host; nothing shown else.
## Returns the HBox (name "Ping"); its children are named "Bars" and "Ms" so callers and tests can update or read them.
static func cell(parent: Control, info: Dictionary, show_host := true) -> HBoxContainer:
	var h := EUI.hbox(parent, 2)
	h.name = "Ping"
	var b = load(SELF_PATH).new()
	b.name = "Bars"
	h.add_child(b)
	var l := EUI.label(h, "")
	l.name = "Ms"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	GameTheme.set_min(l, Vector2(MS_ART, 0))
	update_cell(h, info, show_host)
	return h

## Refresh a cell() from a newer players_info() row (no rebuild).
static func update_cell(h: HBoxContainer, info: Dictionary, show_host := true) -> void:
	var b = h.get_node("Bars")
	var l: Label = h.get_node("Ms")
	var on := bool(info.get("online", false))
	var p := int(info.get("ping", -1)) if on else -1
	if bool(info.get("host", false)):   # the host has no ping to itself: "Host" (or nothing where a Host mark exists)
		b.visible = false
		l.text = "Host" if show_host and on else ""
		l.add_theme_color_override(&"font_color", EUI.MUTED)
		return
	b.visible = on
	b.set_ping(p)
	l.text = Ping.text(p) if on else ""
	if on and p < 0:
		l.text = "..."
	l.add_theme_color_override(&"font_color", color_for(p) if p >= 0 else EUI.MUTED)
