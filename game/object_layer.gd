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
## Biomes: on a gen 2 planet each tile's biome slot picks its species (biome_bake.gd Planet.species: the
## recipe's bio/<biome>/... sprites, today's sprites where a biome has none); gen 1 draws exactly as before.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const Px = preload("res://game/art/px.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const T = Defs.Terrain
const TPX := Defs.TILE_PX
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX
const VIEW_MARGIN := 112.0      # px: tallest sprite above its foot / widest shadow beside it
const TUFT_CHANCE := 0.22
const FLOWER_CHANCE := 0.05
const ROW_FOOT := 26            # px below a tile row's top where its objects stand (y-sort line)

class Items extends Node2D:
	## One recorded batch of atlas draws: [src Rect2, dst Rect2, data Color] triples.
	## fs-draw: the list draws through child pieces, each a consecutive run of it that stays inside one span px
	## strip (rows: across, by the draw's centre x; decor: down, by its centre y), so the renderer culls the
	## pieces off screen instead of walking a whole chunk's draws. Pieces sit at this node's origin, use its
	## material and draw the runs in list order, one after another: the same draws in the same order.
	var span := 256.0             # px per piece (INF = one piece: the old single-item draw, for same-frame shots)
	var tex: Texture2D
	var axis := 0                   # 0 = split across (a y-sorted row), 1 = split down (a chunk's flat decor)
	var _pieces: Array = []
	var items: Array = []:
		set(v):
			items = v
			_split()
	func _split() -> void:
		var used := 0
		var run: Array = []
		var key := 0
		for it in items:
			var d: Rect2 = it[1]
			var c: float = d.position.y + d.size.y * 0.5 if axis == 1 else d.position.x + d.size.x * 0.5
			var k := floori(c / span)
			if not run.is_empty() and k != key:
				_piece(used, run)
				used += 1
				run = []
			key = k
			run.append(it)
		if not run.is_empty():
			_piece(used, run)
			used += 1
		for i in range(used, _pieces.size()):
			var p: Piece = _pieces[i]
			if not p.items.is_empty():
				p.items = []
				p.queue_redraw()
	func _piece(i: int, run: Array) -> void:
		if i == _pieces.size():
			var p := Piece.new()
			p.tex = tex
			p.use_parent_material = true
			add_child(p)
			_pieces.append(p)
		var q: Piece = _pieces[i]
		q.tex = tex
		q.items = run
		q.queue_redraw()

class Piece extends Node2D:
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
var roads = null                # colony.roads (tile key -> 1; chunk_renderer sets it): no tufts/flowers on a road
var fog = null                  # MP fog (chunk_renderer sets it to itself): terrain via fog.view_chunk; null = the world's bytes

var _live := {}                 # Vector2i key -> {"decor": Items, "rows": Node2D, "ready", "count"}
var _jobs := {}                 # Vector2i key -> pending build {ly, rows, decor, count} (insertion order = nearest first)
var budget_usec := 1500         # per-frame object build budget (rows are ~0.1-0.4 ms each)
var _spr := {}                  # sprite name -> [src Rect2, origin Vector2]
var _shadow_of := {}            # sprite name -> its ".shadow" sprite name (if drawn)
var _trees: Array = []
var _boulders: Array = []
var _stumps: Array = []
var _tufts: Array = []
var _flowers: Array = []
var _pool_decor: Array = []
var _pool_rows: Array = []      # Node2D row holders (each with Items children)
var _pool_items: Array = []
var _names := {}                # prefix -> sorted sprite names
var objects_drawn := 0          # objects + decor recorded in live chunks (bench)
var _hidden := {}               # wrapped tile key -> true: lifted out by game/break_fx.gd (drawn there while worked)
var _hide_n := 0
var worst_build_ms := 0.0
var _planet = null              # the biome_bake Planet the species were taken from
var _sp: Array = []             # gen 2: slot -> species {"tree", "boulder", "stump", "tuft", "flower", "bush"}; gen 1 empty

func setup(p_world) -> void:
	world = p_world
	if art == null:
		_setup_art()
	_sync_planet()

## A new planet (chunk_renderer.setup baked it first): take its per-slot species and the sprites its bake
## added to the shared set, then redraw every live chunk.
func _sync_planet() -> void:
	var p = Bake.current()
	if p == _planet:
		return
	var had: bool = _planet != null or not _sp.is_empty()
	_planet = p
	_sp = []
	if p != null and not p.gen1:
		_sp = p.species
		_index_sprites()
	elif had:
		_index_sprites()
	if had or not _sp.is_empty():
		for k in _live.keys():
			rebuild(k)

func _index_sprites() -> void:
	_spr.clear()
	_shadow_of.clear()
	for n: String in art.regions:
		_spr[n] = [Rect2(art.regions[n]), Vector2(art.origins[n])]
		if n.ends_with(".shadow"):
			_shadow_of[n.trim_suffix(".shadow")] = n

func _setup_art() -> void:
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
	_trees = _names["tree/"]; _boulders = _names["boulder/"]; _stumps = _names["stump/"]
	_tufts = _names["tuft/"]; _flowers = _names["flower/"]
	_index_sprites()

func set_origin(ox: float, oy: float) -> void:
	origin = Vector2(ox, oy)
	for k in _live:
		var e: Dictionary = _live[k]
		e.decor.position = _chunk_pos(k)
		e.rows.position = _chunk_pos(k)

## Canopy fade (objects.gdshader): character foot points in canvas px, the hero first. Trees in front of
## any of them go see-through around the body. Up to FADE_MAX; extra points are ignored.
const FADE_MAX := 6
var canopy_fade := true        # false = trees never fade (before/after shots)
var _fade_last := PackedVector4Array()
var _fade_n := -1
func set_fade_points(pts: Array) -> void:
	var a := PackedVector4Array()
	a.resize(FADE_MAX)
	var n := mini(pts.size(), FADE_MAX) if canopy_fade else 0
	for i in n:
		var p: Vector2 = pts[i]
		a[i] = Vector4(roundf(p.x), roundf(p.y), 1.0, 0.0)
	if a == _fade_last and n == _fade_n:
		return
	_fade_last = a
	_fade_n = n
	if mat != null:
		var b := Vector4(INF, INF, -INF, -INF)
		for i in n:
			b = Vector4(minf(b.x, a[i].x - 20.0), minf(b.y, a[i].y - 36.0), maxf(b.z, a[i].x + 20.0), maxf(b.w, a[i].y + 10.0))
		mat.set_shader_parameter("fade_pts", a)
		mat.set_shader_parameter("fade_n", n)
		mat.set_shader_parameter("fade_bounds", b if n > 0 else Vector4.ZERO)

func set_zoom(z: float) -> void:
	zoom = z
	mat.set_shader_parameter("sway_on", 1.0 if z >= 1.0 else 0.0)
	var want := z >= 1.0           # tufts + flowers only where they read (>= 1x); strategy zoom draws ~40% fewer sprites
	if want != lod_decor:
		lod_decor = want
		for k in _live.keys():
			rebuild(k)

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX, k.y * CHUNK_PX) - origin

## Hide chunks outside the view (local px rect) so the y-sort and culling only see what's on screen,
## then spend up to `budget_usec` on pending chunk builds (nearest first).
func update_view(view: Rect2) -> void:
	var r := view.grow(VIEW_MARGIN)
	for k in _live:
		var e: Dictionary = _live[k]
		var on := r.intersects(Rect2(_chunk_pos(k), Vector2(CHUNK_PX, CHUNK_PX)))
		e.decor.visible = on
		e.rows.visible = on
	work(budget_usec)

## Queue chunk k for a (re)build. Its current objects (if any) stay up until the new set is ready.
func build(k: Vector2i) -> void:
	_jobs.erase(k)
	_jobs[k] = {"ly": 0, "rows": {}, "decor": [], "count": 0}
	if not _live.has(k):
		_live[k] = {"decor": _take_decor(), "rows": _take_rows(), "ready": false}
		_place(k)

func rebuild(k: Vector2i) -> void:
	if _live.has(k):
		build(k)

## Fill pending chunk jobs, one tile row at a time, until the budget is spent (at least one row).
func work(budget: int) -> void:
	if _jobs.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	while not _jobs.is_empty():
		var k: Vector2i = _jobs.keys()[0]
		var job: Dictionary = _jobs[k]
		var t1 := Time.get_ticks_usec()
		_fill_row(k, job)
		job.ly += 1
		job.usec = int(job.get("usec", 0)) + Time.get_ticks_usec() - t1
		if job.ly >= Defs.CHUNK_SIZE:
			_jobs.erase(k)
			_install(k, job)
			worst_build_ms = maxf(worst_build_ms, job.usec / 1000.0)
		if Time.get_ticks_usec() - t0 >= budget:
			break

## Build every pending job now (tests, screenshots).
func flush() -> void:
	while not _jobs.is_empty():
		work(1 << 30)

func pending() -> int:
	return _jobs.size()

func _take_decor() -> Items:
	var decor: Items = _pool_decor.pop_back() if not _pool_decor.is_empty() else null
	if decor == null:
		decor = Items.new()
		decor.axis = 1
		decor.tex = atlas
		decor.use_parent_material = true
		add_child(decor)
	decor.visible = true
	return decor

func _take_rows() -> Node2D:
	var rows: Node2D = _pool_rows.pop_back() if not _pool_rows.is_empty() else null
	if rows == null:
		rows = Node2D.new()
		rows.y_sort_enabled = true
		ysort.add_child(rows)
	rows.visible = true
	return rows

func _place(k: Vector2i) -> void:
	var e: Dictionary = _live[k]
	e.decor.position = _chunk_pos(k)
	e.rows.position = _chunk_pos(k)

## Swap a finished job's draws into the chunk's nodes.
func _install(k: Vector2i, job: Dictionary) -> void:
	var e: Dictionary = _live[k]
	_clear_nodes(e)
	var decor: Items = e.decor
	decor.items = job.decor
	decor.queue_redraw()
	var rows: Node2D = e.rows
	for ly: int in job.rows:
		var items: Items = _pool_items.pop_back() if not _pool_items.is_empty() else null
		if items == null:
			items = Items.new()
			items.tex = atlas
			items.material = mat
		items.position = Vector2(0, ly * TPX + ROW_FOOT)
		items.items = job.rows[ly]
		rows.add_child(items)
		items.queue_redraw()
	objects_drawn += job.count
	e.count = job.count
	e.ready = true

func _clear_nodes(e: Dictionary) -> void:
	objects_drawn -= int(e.get("count", 0))
	e.count = 0
	var decor: Items = e.decor
	decor.items = []
	decor.queue_redraw()
	var rows: Node2D = e.rows
	for c in rows.get_children():
		(c as Items).items = []
		rows.remove_child(c)
		_pool_items.append(c)

func release(k: Vector2i) -> void:
	_jobs.erase(k)
	if not _live.has(k):
		return
	var e: Dictionary = _live[k]
	_live.erase(k)
	_clear_nodes(e)
	e.decor.visible = false
	_pool_decor.append(e.decor)
	e.rows.visible = false
	_pool_rows.append(e.rows)

## Pooled row items are out of the tree: free them with the layer.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for it in _pool_items:
			if is_instance_valid(it):
				it.free()
		_pool_items.clear()

func clear() -> void:
	_hidden.clear()
	_hide_n = 0
	for k in _live.keys():
		release(k)

## Per-object shader data in the draw colour (see objects.gdshader): r = phase / TAU, g = amp / 4 (art px
## of sway at `height` px above the foot), b = height / 128, a = (foot y - row y + 32) / 64.
static func _sway(wx: int, wy: int, amp: float, height: float, foot_dy: float) -> Color:
	var ph := fposmod(wx * TPX * 0.021 + wy * TPX * 0.013, TAU) / TAU
	return Color(ph, amp / 4.0, height / 128.0, clampf((foot_dy + 32.0) / 64.0, 0.0, 1.0))

const STILL := Color(0, 0, 0, 0.5)

## One draw: [src Rect2, dst Rect2 (relative to the row's foot line, or the chunk for decor), data].
func _put(out: Array, name: String, foot: Vector2, flip: bool, data: Color) -> void:
	var sp: Array = _spr.get(name, [])
	if sp.is_empty():
		return
	var src: Rect2 = sp[0]
	out.append([src, dst_rect(foot, sp[1], src.size, flip), data])

## Where a sprite with origin `o` (pixels from its top-left to its foot) and `size` draws for a foot at `foot`;
## flip mirrors it about the foot. Godot draws a negative-width rect over [x, x + |w|] mirrored (it does not
## normalize it to [x - |w|, x]), so the mirrored rect starts at foot.x + o.x - w. Shared with game/break_fx.gd
## so a lifted object draws exactly where the static layer drew it.
static func dst_rect(foot: Vector2, o: Vector2, size: Vector2, flip: bool) -> Rect2:
	if flip:
		return Rect2(foot.x + o.x - size.x, foot.y - o.y, -size.x, size.y)
	return Rect2(foot - o, size)

## One tile row of chunk k into the job: y-sorted objects (row-relative) + shadows/flowers (chunk-relative).
func _fill_row(k: Vector2i, job: Dictionary) -> void:
	var n := Defs.CHUNK_SIZE
	var ly: int = job.ly
	var data: PackedByteArray = world.get_chunk(k.x, k.y) if fog == null else fog.view_chunk(k.x, k.y)
	var wx0 := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * n
	var wy := k.y * n + ly
	var row_y := float(ly * TPX + ROW_FOOT)
	var row: Array = []
	var decor: Array = job.decor
	var base := ly * n
	var g2 := not _sp.is_empty()
	var bio := PackedByteArray()
	var so := PackedByteArray()
	if g2:
		bio = world.biome_chunk(k.x, k.y)
		so = _planet.row_of
	var sp: Dictionary = {}
	for lx in n:
		var t: int = data[base + lx]
		if t == T.WATER or t == T.SAND or t == T.ROCK or t == T.MOUNTAIN or t == T.ICE or t == T.DIRT \
				or t == T.GRAVEL or t == T.FARMLAND:
			continue
		if t == T.GRASS and not lod_decor:
			continue
		var wx := wx0 + lx
		# lifted out (game/break_fx.gd draws it while it is worked): its ground shadow stays here, the sprite goes
		var hid := _hide_n > 0 and _hidden.has(Defs.tkey(wx, wy))
		if hid and t != T.FOREST and t != T.BUSH and t != T.BUSH_PICKED and t != T.BOULDER and t != T.STUMP:
			continue
		var h := Px.hash3(wx, wy, 99)
		var fx := float(lx * TPX + 16)
		var fy := row_y
		if g2:
			sp = _sp[so[bio[base + lx]]]
		match t:
			T.FOREST:
				var trees: Array = sp.tree if g2 else _trees
				var name: String = trees[h % trees.size()]
				var foot := Vector2(fx + (h % 7) - 3, fy + ((h >> 4) % 5) - 2)
				_put(decor, _shadow_of.get(name, "shadow/xl"), foot, false, STILL)
				if not hid:
					_put(row, name, foot - Vector2(0, row_y), (h >> 8) % 2 == 0, _sway(wx, wy, 1.6, 80.0, foot.y - row_y))
			T.BUSH, T.BUSH_PICKED:
				var name2: String = ("bush/berries" if t == T.BUSH else "bush/picked") if not g2 \
						else sp.bush[0 if t == T.BUSH else 1]
				var foot2 := Vector2(fx, fy + 2)
				_put(decor, _shadow_of.get(name2, "shadow/l"), foot2, false, STILL)
				if not hid:
					_put(row, name2, Vector2(fx, 2), h % 2 == 0, _sway(wx, wy, 1.0, 24.0, 2.0))
			T.BOULDER:
				var boulders: Array = sp.boulder if g2 else _boulders
				var name3: String = boulders[h % boulders.size()]
				var foot3 := Vector2(fx, fy + 2)
				_put(decor, _shadow_of.get(name3, "shadow/l"), foot3, false, STILL)
				if not hid:
					_put(row, name3, Vector2(fx, 2), h % 2 == 0, STILL)
			T.STUMP:
				var stumps: Array = sp.stump if g2 else _stumps
				var name4: String = stumps[h % stumps.size()]
				_put(decor, _shadow_of.get(name4, "shadow/m"), Vector2(fx, fy), false, STILL)
				if not hid:
					_put(row, name4, Vector2(fx, 0), false, STILL)
			T.CROP, T.RIPE:
				_put(row, "crop/young" if t == T.CROP else "crop/ripe", Vector2(fx, 5), false, _sway(wx, wy, 1.0, 30.0, 5.0))
			T.GRASS:
				if roads != null and roads.has(Defs.tkey(wx, wy)):
					continue                     # roads are paved: no grass decor on them
				var r := Px.rand01(wx, wy, 7)
				if r < TUFT_CHANCE:
					# tufts sort with the row (grass in front of feet) and sway; flowers lie flat
					var tf := Vector2(lx * TPX + 4 + h % 24, ly * TPX + 8 + (h >> 5) % 22)
					var tufts: Array = sp.tuft if g2 else _tufts
					_put(row, tufts[h % tufts.size()], tf - Vector2(0, row_y), false, _sway(wx, wy, 1.0, 10.0, tf.y - row_y))
				elif r < TUFT_CHANCE + FLOWER_CHANCE:
					var flowers: Array = sp.flower if g2 else _flowers
					_put(decor, flowers[h % flowers.size()], Vector2(lx * TPX + 6 + h % 20, ly * TPX + 10 + (h >> 5) % 18), false, STILL)
	if not row.is_empty():
		job.rows[ly] = row
		job.count += row.size()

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
				var p: Vector2 = e.rows.position + it.position + Vector2(dst.position.x + absf(dst.size.x) * 0.5, dst.position.y + 18.0)
				if view.has_point(p):
					out.append(p)
					if out.size() >= max_n:
						return out
	return out

# --- Lifting one object out (game/break_fx.gd draws it while it is being worked / breaks) ----------

## The sprite the static layer draws for terrain t at wrapped tile (wx, wy): [name, foot offset from the tile's
## top-left (art px), flip], or [] for none. Same hashes and offsets as _fill_row (tests keep them in sync).
func object_sprite(wx: int, wy: int, t: int) -> Array:
	var h := Px.hash3(posmod(wx, Defs.WORLD_W), wy, 99)
	var trees := _trees
	var boulders := _boulders
	var stumps := _stumps
	var bush := ["bush/berries", "bush/picked"]
	if not _sp.is_empty():
		var sp: Dictionary = _sp[_planet.row_of[world.biome(posmod(wx, Defs.WORLD_W), wy)]]
		trees = sp.tree
		boulders = sp.boulder
		stumps = sp.stump
		bush = sp.bush
	match t:
		T.FOREST:
			if trees.is_empty():
				return []
			return [trees[h % trees.size()], Vector2(16 + (h % 7) - 3, ROW_FOOT + ((h >> 4) % 5) - 2), (h >> 8) % 2 == 0]
		T.BUSH, T.BUSH_PICKED:
			return [bush[0] if t == T.BUSH else bush[1], Vector2(16, ROW_FOOT + 2), h % 2 == 0]
		T.BOULDER:
			if boulders.is_empty():
				return []
			return [boulders[h % boulders.size()], Vector2(16, ROW_FOOT + 2), h % 2 == 0]
		T.STUMP:
			if stumps.is_empty():
				return []
			return [stumps[h % stumps.size()], Vector2(16, ROW_FOOT), false]
		T.CROP, T.RIPE:
			return ["crop/young" if t == T.CROP else "crop/ripe", Vector2(16, ROW_FOOT + 5), false]
	return []

## Stop (on = true) or resume drawing the object on wrapped tile (wx, wy). Re-records just that tile row in
## every live copy of its chunk now (~0.1-0.4 ms), and patches a pending rebuild that already passed the row.
func set_hidden(wx: int, wy: int, on: bool) -> void:
	wx = posmod(wx, Defs.WORLD_W)
	var key := Defs.tkey(wx, wy)
	if on == _hidden.has(key):
		return
	if on:
		_hidden[key] = true
	else:
		_hidden.erase(key)
	_hide_n = _hidden.size()
	var cx := wx / Defs.CHUNK_SIZE
	var cy := floori(float(wy) / Defs.CHUNK_SIZE)
	var ly := wy - cy * Defs.CHUNK_SIZE
	for k: Vector2i in _live:
		if k.y == cy and posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) == cx:
			_refill_row(k, ly)

func is_hidden(wx: int, wy: int) -> bool:
	return _hidden.has(Defs.tkey(posmod(wx, Defs.WORLD_W), wy))

func hidden_count() -> int:
	return _hide_n

func _refill_row(k: Vector2i, ly: int) -> void:
	var job := {"ly": ly, "rows": {}, "decor": [], "count": 0}
	_fill_row(k, job)
	var row: Array = job.rows.get(ly, [])
	if _jobs.has(k):
		var pj: Dictionary = _jobs[k]
		if int(pj.ly) > ly:
			pj.count = int(pj.count) - (pj.rows[ly] as Array).size() if pj.rows.has(ly) else int(pj.count)
			if row.is_empty():
				pj.rows.erase(ly)
			else:
				pj.rows[ly] = row
				pj.count = int(pj.count) + row.size()
	var e: Dictionary = _live[k]
	if not e.get("ready", false):
		return
	var rows: Node2D = e.rows
	var y := float(ly * TPX + ROW_FOOT)
	for c in rows.get_children():
		var it: Items = c
		if it.position.y == y:
			var diff := row.size() - it.items.size()
			it.items = row
			it.queue_redraw()
			objects_drawn += diff
			e.count = int(e.get("count", 0)) + diff
			return
	if row.is_empty():
		return
	var items: Items = _pool_items.pop_back() if not _pool_items.is_empty() else null
	if items == null:
		items = Items.new()
		items.tex = atlas
		items.material = mat
	items.position = Vector2(0, y)
	items.items = row
	rows.add_child(items)
	items.queue_redraw()
	objects_drawn += row.size()
	e.count = int(e.get("count", 0)) + row.size()
