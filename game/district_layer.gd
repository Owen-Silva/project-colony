extends Node2D
## Lane tower2 (2026-12-22): my colony's painted tower district as a flat tint with a clear edge line. View only: it
## reads the painted tiles (sim/econ/zoning.gd) and never writes them. Two users, one shape:
##   - the world, while Command mode holds the Tower district tool or the eraser (game/command_mode.gd), over the night
##     grade so it reads after dark;
##   - the big map, whenever something is painted (ui/map_overlays.gd).
## Performance: the shape is built once in TILE units round one anchor tile, so a camera move, a chunk load or a map
## pan only moves this node (position / scale, set on change). It is rebuilt only when the painted tiles change, looked
## at every CHECK_S while the layer shows. Hidden = no _process at all, and a town that never paints has no shape.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Charter = preload("res://sim/charter.gd")
const AreaStyle = preload("res://game/area_style.gd")
const P = preload("res://game/art/palette.gd")

const CHECK_S := 0.1             # how often the painted tiles are compared while the layer shows
const FILL_A := 0.3
const INK_A := 0.7

var colony_of := Callable()      # -> my colony (or null)
var place_of := Callable()       # anchor tile -> [node position, local px per tile, screen px per local px]
var line_px := 3.0               # the edge line's width on screen, whatever the zoom
var tiles := Callable()          # lane own-levers: colony -> {tile key: 1}; not set = the tower district
var tint: Color = AreaStyle.DISTRICT_COLOR
var edge: Color = AreaStyle.DISTRICT_EDGE
var rebuilds := 0                # tests / bench: how many times the shape was built

var _shape := {}
var _sig := 0                    # hash of the painted tiles the shape was built from
var _wait := 0.0
var _on := false                 # shown now
var _line := 0.0                 # the line width in tiles _draw last used

## The tool exists for this colony: the town has its charter and level 6 is researched (the sim's own rule for painting).
static func open_for(c) -> bool:
	return Charter.chartered(c) and Levels.level_unlocked(c, "mill", 6) == ""

## The colony's painted tiles, tile key -> 1 (empty = none). Read only.
static func tiles_of(c) -> Dictionary:
	var econ = c.get("econ") if c != null else null
	var z = econ.get("zoning") if econ != null else null
	return z._district if z != null else {}

## How many tiles of a w x h box (x0 may run past the seam) are painted.
static func count_in(d: Dictionary, x0: int, y0: int, w: int, h: int) -> int:
	var n := 0
	if not d.is_empty():
		for y in range(y0, y0 + h):
			for x in range(x0, x0 + w):
				if d.has(Defs.tkey(x, y)):
					n += 1
	return n

## The painted tiles as {at: anchor tile, rects: whole-tile boxes that never overlap, edges: line point pairs}, in
## tiles from the anchor, x the short way round the seam.
static func shape(d: Dictionary) -> Dictionary:
	if d.is_empty():
		return {}
	var keys: Array = d.keys()
	keys.sort()
	var at := Defs.key_tile(int(keys[0]))
	var cells := {}
	for k in keys:
		var t := Defs.key_tile(int(k))
		cells[Vector2i(Defs.wrap_dx(t.x, at.x), t.y - at.y)] = true
	var order: Array = cells.keys()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	var rects: Array = []
	var open := {}                        # (first x, width) of a run in the row above -> its index in rects
	var row_open := {}
	var row := 0
	var i := 0
	while i < order.size():
		var c: Vector2i = order[i]
		var w := 1
		while i + w < order.size() and order[i + w] == c + Vector2i(w, 0):
			w += 1
		i += w
		if c.y != row:
			open = row_open if c.y == row + 1 else {}
			row_open = {}
			row = c.y
		var run := Vector2i(c.x, w)
		if open.has(run):                 # the same run as the row above: that box grows down
			rects[open[run]].size.y += 1
			row_open[run] = open[run]
		else:
			row_open[run] = rects.size()
			rects.append(Rect2(c.x, c.y, w, 1))
	var edges := PackedVector2Array()
	for side: Vector2i in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
		var along := Vector2i(absi(side.y), absi(side.x))
		var off := Vector2(maxi(side.x, 0), maxi(side.y, 0))
		for c: Vector2i in order:
			if cells.has(c + side) or (cells.has(c - along) and not cells.has(c - along + side)):
				continue                  # not an edge, or the line that started further back covers it
			var n := 1
			while cells.has(c + along * n) and not cells.has(c + along * n + side):
				n += 1
			edges.append(Vector2(c) + off)
			edges.append(Vector2(c + along * n) + off)
	return {"at": at, "rects": rects, "edges": edges}

func _init() -> void:
	name = "DistrictLayer"
	visible = false

## Godot switches _process on by itself when a node with one becomes ready: a layer that is not shown stays off.
func _ready() -> void:
	set_process(_on)

## On: look at the painted tiles now and follow the view. Off: nothing runs.
func show_layer(on: bool) -> void:
	if on == _on:
		return
	_on = on
	set_process(on)
	visible = on
	if on:
		_wait = 0.0
		_process(0.0)

func _process(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		_wait = CHECK_S
		var d: Dictionary = tiles.call(colony_of.call()) if tiles.is_valid() else tiles_of(colony_of.call())
		var sig := 0 if d.is_empty() else d.hash()
		if sig != _sig:
			_sig = sig
			_shape = shape(d)
			rebuilds += 1
			queue_redraw()
	if _shape.is_empty():
		return
	var at: Array = place_of.call(_shape.at)
	var k: float = at[1]
	if position != at[0]:
		position = at[0]
	if scale.x != k:
		scale = Vector2(k, k)
	var line := line_px / maxf(k * float(at[2]), 0.0001)
	if line != _line:                     # the zoom moved: the same shape with a line of the same screen width
		_line = line
		queue_redraw()

func _draw() -> void:
	if _shape.is_empty():
		return
	var fill := Color(tint, FILL_A)
	for r: Rect2 in _shape.rects:
		draw_rect(r, fill)
	draw_multiline(_shape.edges, Color(P.INK, INK_A), _line * 2.0)
	draw_multiline(_shape.edges, edge, _line)
