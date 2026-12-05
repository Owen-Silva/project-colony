extends CanvasLayer
## The target outline (the tile or building under the cursor, within reach) and the crack stages of
## a hold-to-break / hold-to-deconstruct. Drawn in screen space from main.tile_to_screen, so it follows
## the floating origin and the E-W wrap like everything else. View-only.

const Defs = preload("res://sim/defs.gd")

const STAGES := 10                   # crack stages, like Minecraft's (our look: ink cracks + a warm rim)
const INK := Color(0.07, 0.05, 0.07, 0.95)
const COLORS := {
	"break": Color(1.0, 0.96, 0.88),     # gatherable tile
	"use": Color(0.55, 0.85, 1.0),       # a building you can open
	"decon": Color(1.0, 0.62, 0.3),      # holding left on your own building
	"place": Color(0.7, 1.0, 0.65),      # a valid place spot (the ghost draws the building itself)
	"blocked": Color(1.0, 0.45, 0.4),
}

var main                             # game/main.gd (tile_to_screen, zoom)
var on := false
var tile := Vector2i.ZERO            # top-left tile of the target
var size := Vector2i.ONE             # footprint in tiles
var kind := "break"
var crack := -1.0                    # 0..1 progress, < 0 = none

var _canvas: Control
var _lines: Array = []               # per stage: Array of [from, to] in unit-tile coords

func _ready() -> void:
	layer = 4
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_target)
	add_child(_canvas)
	_lines = crack_lines()

func set_target(p_on: bool, p_tile: Vector2i = Vector2i.ZERO, p_size: Vector2i = Vector2i.ONE, p_kind: String = "break", p_crack: float = -1.0) -> void:
	if p_on == on and p_tile == tile and p_size == size and p_kind == kind and is_equal_approx(p_crack, crack):
		return
	on = p_on
	tile = p_tile
	size = p_size
	kind = p_kind
	crack = p_crack
	_canvas.queue_redraw()

## Which crack stage (0..STAGES) a progress value shows; -1 = no cracks.
static func stage_for(progress: float) -> int:
	if progress < 0.0:
		return -1
	return clampi(int(progress * STAGES), 0, STAGES)

## Fixed crack pattern: each stage adds a few segments radiating from the centre (deterministic).
static func crack_lines() -> Array:
	var out: Array = []
	var arms := [Vector2(0.9, 0.15), Vector2(0.1, 0.85), Vector2(0.95, 0.9), Vector2(0.05, 0.1), Vector2(0.55, 0.98),
		Vector2(0.5, 0.02), Vector2(0.98, 0.5), Vector2(0.02, 0.55), Vector2(0.75, 0.6), Vector2(0.3, 0.35)]
	var c := Vector2(0.5, 0.5)
	for s in STAGES:
		var a: Vector2 = arms[s]
		var mid := c.lerp(a, 0.5) + Vector2(0.07, -0.06).rotated(s * 1.7)
		out.append([[c, mid], [mid, a]])
	return out

func _process(_delta: float) -> void:
	if on:
		_canvas.queue_redraw()      # the camera moves every frame

func _draw_target() -> void:
	if not on or main == null or not main.chunks:
		return
	var z := float(main.zoom)
	var px := Defs.TILE_PX * z
	var tl: Vector2 = main.tile_to_screen(tile) - Vector2(px, px) * 0.5
	var r := Rect2(tl, Vector2(size) * px)
	var col: Color = COLORS.get(kind, COLORS["break"])
	# Bold ink outline with a coloured inner line (our look, not a thin black box).
	_canvas.draw_rect(r.grow(1.0), INK, false, 3.0)
	_canvas.draw_rect(r.grow(-1.5), col, false, 2.0)
	var st := stage_for(crack)
	if st <= 0:
		return
	var w := maxf(1.5, z * 0.75)
	for i in st:
		for seg in _lines[i]:
			_canvas.draw_line(r.position + seg[0] * r.size, r.position + seg[1] * r.size, INK, w + 1.0)
		for seg in _lines[i]:
			_canvas.draw_line(r.position + seg[0] * r.size, r.position + seg[1] * r.size, col.darkened(0.25), maxf(1.0, w - 1.0))
	# A thin progress rim along the bottom edge (readable at any zoom).
	_canvas.draw_rect(Rect2(r.position + Vector2(0, r.size.y + 3), Vector2(r.size.x * clampf(crack, 0, 1), 3)), col)
