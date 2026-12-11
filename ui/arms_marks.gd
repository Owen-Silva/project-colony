extends Control
## v0.2.1 L16: the small code-drawn marks beside an arms workshop row (army screen, Arms tab).
## PUBLIC  = brass standard: a dark pole topped by a brass disc on a crossbar, a short brass plaque under it
##           (the colony's own workshops, which fill the public order queue).
## FAMILY  = swallow-tail banner: a pole with a forked pennant in the family colour (a family-owned shop).
## Art px on a WxH grid, drawn at the screen's integer UI scale (GameTheme.set_min keeps the size in step).

const GameTheme = preload("res://ui/game_theme.gd")

enum { PUBLIC, FAMILY }
const W := 10
const H := 12
const INK := Color("#3b2418")          # the panels' dark outline ink
const POLE := Color("#5a3a26")
const BRASS := Color("#c9a24a")
const BRASS_HI := Color("#ecd07a")
const BRASS_LO := Color("#8a6a2c")

var kind := PUBLIC
var tint := Color("#b5452f")           # family banner cloth

func _init(p_kind: int = PUBLIC, p_tint: Color = Color("#b5452f")) -> void:
	kind = p_kind
	tint = p_tint
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	GameTheme.set_min(self, Vector2(W, H))
	tooltip_text = "Public workshop (fills the public order queue)" if kind == PUBLIC else "Family shop (sells to the market)"

func _px(x: int, y: int, w: int, h: int, c: Color) -> void:
	var k := maxf(1.0, floorf(minf(size.x / W, size.y / H)))
	var ox := floorf((size.x - W * k) * 0.5)
	var oy := floorf((size.y - H * k) * 0.5)
	draw_rect(Rect2(ox + x * k, oy + y * k, w * k, h * k), c)

func _draw() -> void:
	if kind == PUBLIC:
		_px(4, 3, 2, 9, INK)              # pole (outlined)
		_px(4, 3, 1, 9, POLE)
		_px(1, 3, 8, 1, INK)              # crossbar
		_px(2, 3, 6, 1, BRASS_LO)
		_px(3, 0, 4, 3, INK)              # brass disc on top
		_px(4, 0, 2, 1, BRASS_HI)
		_px(3, 1, 4, 1, BRASS)
		_px(4, 2, 2, 1, BRASS_LO)
		_px(2, 4, 6, 4, INK)              # brass plaque under the bar
		_px(3, 4, 4, 3, BRASS)
		_px(3, 4, 4, 1, BRASS_HI)
		_px(4, 6, 2, 1, BRASS_LO)
	else:
		_px(1, 0, 2, 12, INK)             # pole
		_px(1, 0, 1, 12, POLE)
		_px(1, 0, 2, 1, BRASS)            # finial
		_px(3, 1, 7, 2, INK)              # swallow-tail pennant outline: upper tail, lower tail, the body
		_px(3, 5, 7, 2, INK)              # (x 7-9 of rows 3-4 stay clear: the fork)
		_px(3, 3, 4, 2, INK)
		_px(3, 2, 6, 1, tint.lightened(0.25))
		_px(3, 5, 6, 1, tint)
		_px(3, 3, 3, 2, tint)
