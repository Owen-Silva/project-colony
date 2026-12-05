extends Node2D
## World objects drawn from the art atlas: trees, bushes, boulders, stumps, crops (y-sorted with the
## colony's buildings and characters), plus their shadows and the flat grass decor (tufts, flowers).
## Visual only: reads the sim's World, never writes game state. Streamed by game/chunk_renderer.gd with
## the same unwrapped chunk keys and floating origin.
##
## Per chunk:
##  - one "decor" CanvasItem in THIS node (drawn under everything y-sorted): shadows, tufts, flowers;
##  - one y-sorted Node2D in `ysort` (the world's shared y-sort parent) holding one CanvasItem per tile
##    row that has objects, positioned at the row's foot line. Rows sort against characters and buildings
##    (nested y-sort flattens), so a colonist walks behind a tree's canopy and in front of its trunk.
## Each CanvasItem records its draw commands once (`_draw`), so a forest chunk of 1000 trees costs ~33
## canvas items, not 2000 nodes, and the whole layer is one atlas texture + one material (batched).
## Everything is placed by wrapped world tile hashes, so both sides of the E-W seam look the same.
## Wind sway: game/art/objects.gdshader reads per-object data from the draw colour (phase, amp, height,
## speed); it is turned off below 1x (whole-art-pixel shifts would shimmer in the strategy view).

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const T = Defs.Terrain
const TPX := Defs.TILE_PX
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX
const VIEW_MARGIN := 112.0      # px: tallest sprite above its foot / widest shadow beside it
const TUFT_CHANCE := 0.22
const FLOWER_CHANCE := 0.05

class Items extends Node2D:
	## One recorded batch of atlas draws: [src Rect2, dst Rect2, data Color] triples.
	var tex: Texture2D
	var items: Array = []
	func _draw() -> void:
		for it in items:
			draw_texture_rect_region(tex, it[1], it[0], it[2])

var world
var ysort: Node2D               # shared y-sort parent (main's world)
var origin := Vector2.ZERO
var zoom := 2.0
var art
var atlas: Texture2D
var mat: ShaderMaterial
var lod_decor := true           # tufts + flowers (off at the far strategy zoom)

var _live := {}                 # Vector2i key -> {"decor": Items, "rows": Node2D}
var _pool_decor: Array = []
var _pool_rows: Array = []      # Node2D row holders (each with Items children)
var _pool_items: Array = []
var _names := {}                # prefix -> sorted sprite names
var objects_drawn := 0          # objects + decor recorded in live chunks (bench)
var worst_build_ms := 0.0

func setup(p_world) -> void:
	world = p_world
	if art != null:
		return
	art = Art.get_set()
	atlas = art.atlas
	mat = ShaderMaterial.new()
	mat.shader = load("res://game/art/objects.gdshader")
	material = mat
	for p in ["tree/", "boulder/", "stump/", "tuft/", "flower/"]:
		var out: Array = []
		for n: String in art.images:
			if n.begins_with(p) and not n.contains(".") and not n.contains("#"):
				out.append(n)
		out.sort()
		_names[p] = out

func set_origin(ox: float, oy: float) -> void:
	origin = Vector2(ox, oy)
	for k in _live:
		var e: Dictionary = _live[k]
		e.decor.position = _chunk_pos(k)
		e.rows.position = _chunk_pos(k)

func set_zoom(z: float) -> void:
	zoom = z
	mat.set_shader_parameter("sway_on", 1.0 if z >= 1.0 else 0.0)
	var want := z >= 0.5
	if want != lod_decor:
		lod_decor = want
		for k in _live.keys():
			rebuild(k)

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX, k.y * CHUNK_PX) - origin

## Hide chunks outside the view (local px rect) so the y-sort and culling only see what's on screen.
func update_view(view: Rect2) -> void:
	var r := view.grow(VIEW_MARGIN)
	for k in _live:
		var e: Dictionary = _live[k]
		var on := r.intersects(Rect2(_chunk_pos(k), Vector2(CHUNK_PX, CHUNK_PX)))
		e.decor.visible = on
		e.rows.visible = on

func build(k: Vector2i) -> void:
	if _live.has(k):
		release(k)
	var t0 := Time.get_ticks_usec()
	var decor: Items = _pool_decor.pop_back() if not _pool_decor.is_empty() else null
	if decor == null:
		decor = Items.new()
		decor.tex = atlas
		decor.use_parent_material = true
		add_child(decor)
	var rows: Node2D = _pool_rows.pop_back() if not _pool_rows.is_empty() else null
	if rows == null:
		rows = Node2D.new()
		rows.y_sort_enabled = true
		ysort.add_child(rows)
	decor.position = _chunk_pos(k)
	rows.position = _chunk_pos(k)
	decor.visible = true
	rows.visible = true
	_live[k] = {"decor": decor, "rows": rows}
	_fill(k, decor, rows)
	worst_build_ms = maxf(worst_build_ms, (Time.get_ticks_usec() - t0) / 1000.0)

func rebuild(k: Vector2i) -> void:
	if _live.has(k):
		build(k)

func release(k: Vector2i) -> void:
	if not _live.has(k):
		return
	var e: Dictionary = _live[k]
	_live.erase(k)
	var decor: Items = e.decor
	objects_drawn -= decor.items.size()
	decor.items = []
	decor.visible = false
	decor.queue_redraw()
	_pool_decor.append(decor)
	var rows: Node2D = e.rows
	for c in rows.get_children():
		objects_drawn -= (c as Items).items.size()
		(c as Items).items = []
		rows.remove_child(c)
		_pool_items.append(c)
	rows.visible = false
	_pool_rows.append(rows)

## Pooled row items are out of the tree: free them with the layer.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for it in _pool_items:
			if is_instance_valid(it):
				it.free()
		_pool_items.clear()

func clear() -> void:
	for k in _live.keys():
		release(k)

## Sprite draw: [src, dst, data] with dst relative to `base` (the row's foot line or the chunk origin).
func _item(name: String, foot: Vector2, flip: bool, data: Color) -> Array:
	var src: Rect2 = art.regions[name]
	var o: Vector2 = art.origins[name]
	var dst := Rect2(foot - o, src.size)
	if flip:
		dst = Rect2(Vector2(foot.x + o.x, foot.y - o.y), Vector2(-src.size.x, src.size.y))
	return [Rect2(src), dst, data]

## Per-object shader data in the draw colour (see objects.gdshader): r = phase / TAU, g = amp / 4 (art px
## of sway at `height` px above the foot), b = height / 128, a = (foot y - row y + 32) / 64.
static func _sway(wx: float, wy: float, amp: float, height: float, foot_dy: float) -> Color:
	var ph := fposmod(wx * 0.021 + wy * 0.013, TAU) / TAU
	return Color(ph, amp / 4.0, height / 128.0, clampf((foot_dy + 32.0) / 64.0, 0.0, 1.0))

const STILL := Color(0, 0, 0, 0.5)

func _fill(k: Vector2i, decor: Items, rows: Node2D) -> void:
	var n := Defs.CHUNK_SIZE
	var data: PackedByteArray = world.get_chunk(k.x, k.y)
	var wx0 := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * n
	var wy0 := k.y * n
	var shadows: Array = []
	var flat: Array = []
	var trees: Array = _names["tree/"]
	var boulders: Array = _names["boulder/"]
	var stumps: Array = _names["stump/"]
	var tufts: Array = _names["tuft/"]
	var flowers: Array = _names["flower/"]
	for ly in n:
		var row: Array = []
		var row_y := float(ly * TPX + 26)          # the row's foot line (chunk-local px)
		for lx in n:
			var t: int = data[ly * n + lx]
			var wx := wx0 + lx
			var wy := wy0 + ly
			var h := Px.hash3(wx, wy, 99)
			var foot := Vector2(lx * TPX + 16, ly * TPX + 26)
			var name := ""
			var flip := false
			var dat := STILL
			var sh := ""
			match t:
				T.FOREST:
					if trees.is_empty(): continue
					name = trees[h % trees.size()]
					foot += Vector2((h % 7) - 3, ((h >> 4) % 5) - 2)
					flip = (h >> 8) % 2 == 0
					dat = _sway(wx * TPX, wy * TPX, 1.6, 80.0, foot.y - row_y)
					sh = "shadow/xl"
				T.BUSH, T.BUSH_PICKED:
					name = Art.terrain_sprite(t)
					foot += Vector2(0, 2)
					flip = h % 2 == 0
					dat = _sway(wx * TPX, wy * TPX, 1.0, 24.0, foot.y - row_y)
					sh = "shadow/l"
				T.BOULDER:
					if boulders.is_empty(): continue
					name = boulders[h % boulders.size()]
					foot += Vector2(0, 2)
					flip = h % 2 == 0
					sh = "shadow/l"
				T.STUMP:
					if stumps.is_empty(): continue
					name = stumps[h % stumps.size()]
					sh = "shadow/m"
				T.CROP, T.RIPE:
					name = Art.terrain_sprite(t)
					foot = Vector2(lx * TPX + 16, ly * TPX + 31)
					dat = _sway(wx * TPX, wy * TPX, 1.0, 30.0, foot.y - row_y)
				T.GRASS:
					if not lod_decor:
						continue
					var r := Px.rand01(wx, wy, 7)
					if r < TUFT_CHANCE and not tufts.is_empty():
						# tufts sort with the row (grass in front of feet) and sway; flowers lie flat
						var tf := Vector2(lx * TPX + 4 + h % 24, ly * TPX + 8 + (h >> 5) % 22)
						row.append(_item(tufts[h % tufts.size()], tf - Vector2(0, row_y), false,
							_sway(wx * TPX, wy * TPX, 1.0, 10.0, tf.y - row_y)))
					elif r < TUFT_CHANCE + FLOWER_CHANCE and not flowers.is_empty():
						flat.append(_item(flowers[h % flowers.size()], Vector2(lx * TPX + 6 + h % 20, ly * TPX + 10 + (h >> 5) % 18), false, STILL))
					continue
				_:
					continue
			if not art.regions.has(name):
				continue
			if art.regions.has(name + ".shadow"):
				shadows.append(_item(name + ".shadow", foot, false, STILL))   # light is top-left: never mirrored
			elif sh != "":
				shadows.append(_item(sh, foot, false, STILL))
			var it := _item(name, foot - Vector2(0, row_y), flip, dat)
			row.append(it)
		if not row.is_empty():
			var items: Items = _pool_items.pop_back() if not _pool_items.is_empty() else null
			if items == null:
				items = Items.new()
				items.tex = atlas
				items.material = mat
			items.position = Vector2(0, row_y)
			items.items = row
			rows.add_child(items)
			items.queue_redraw()
			objects_drawn += row.size()
	shadows.append_array(flat)
	decor.items = shadows
	objects_drawn += shadows.size()
	decor.queue_redraw()

## A few tree canopies inside a local-px rect (falling-leaf sources for the ambient layer).
func canopies_in(view: Rect2, max_n: int) -> Array:
	var out: Array = []
	for k in _live:
		var e: Dictionary = _live[k]
		if not e.rows.visible:
			continue
		for c in e.rows.get_children():
			var it: Items = c
			for d in it.items:
				var dst: Rect2 = d[1]
				if dst.size.y < 60.0:
					continue
				var p: Vector2 = e.rows.position + it.position + Vector2(dst.position.x + dst.size.x * 0.5, dst.position.y + 18.0)
				if view.has_point(p):
					out.append(p)
					if out.size() >= max_n:
						return out
	return out
