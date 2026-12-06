extends Node2D
## Streams chunk terrain sprites in/out around the camera. Visual only: reads the sim's World,
## never writes game state. Each chunk = one Sprite2D whose texture is a 34x34 R8 terrain-id map
## (the chunk's 32x32 tiles + a 1-tile apron copied from the 8 neighbour chunks, wrapping E-W), drawn
## by game/art/terrain.gdshader (autotiled transitions, water, cliffs). The sprite's region is the
## inner 32x32, so every pixel sees its real neighbours: borders are seamless across chunks and across
## the east-west wrap (the shader's noise period divides the world width in px).
## Each pooled sprite has its own ShaderMaterial (same shader + textures) only for `origin_tiles`,
## the world tile of the id map's top-left (noise/material continuity); one draw per chunk either way.
## The object layer (game/object_layer.gd: trees, bushes, rocks, crops...) is streamed with the same keys.
##
## Chunk keys are UNWRAPPED (ucx can be < 0 or >= WORLD_WIDTH_CHUNKS); the data comes from the
## wrapped chunk. Positions are relative to a floating origin (origin_x/origin_y, in px, float64)
## so float32 node positions stay precise however far the hero walks.

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const TM = preload("res://game/art/terrain_material.gd")
const IndustryDraw = preload("res://game/art/industry_draw.gd")
const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX
const MAP := Defs.CHUNK_SIZE + 2        # id map side incl. the apron

var world                      # sim World (read-only use)
var objects                    # game/object_layer.gd or null (streamed with the terrain)
var budget_usec := 2000        # per-frame build budget; at least one chunk per frame when needed
var origin_x := 0.0
var origin_y := 0.0
var zoom := 2.0

var _base: ShaderMaterial      # template material (shared textures/tables)
var _live := {}                # Vector2i(ucx, cy) -> Sprite2D
var _pool: Array = []
var worst_build_ms := 0.0      # gen + encode + upload (+ objects), main thread
var worst_gen_ms := 0.0        # terrain generation only
var built_total := 0
var build_ms_total := 0.0

# Art-resolution terrain (perf lane): at zoom >= OFFSCREEN_ZOOM the terrain shader quantises every screen
# pixel to its art pixel, so at 2x four screen pixels (nine at 3x) computed the same colour. Instead this
# node's canvas item is re-parented (RenderingServer) into _tvp, a SubViewport at 1 texel per art px
# covering the view, and _tview (a Sprite2D right above this node in the world) draws it back through the
# camera with nearest filtering: the same pixels for a quarter of the shader work. Below that zoom the
# chunks draw straight to the screen as before (mip-sampled, no quantising).
const OFFSCREEN_ZOOM := 1.5
var offscreen_on := true       # false: always draw direct (A/B, tests)
var offscreen := false         # currently drawing through _tvp
var _tvp: SubViewport
var _tview: Sprite2D

# Background terrain generation (perf lane): World.get_chunk generates on the main thread (2.5-6 ms on the
# laptop, the biggest single frame spike while walking). The renderer pre-generates the chunks it will need
# (the view + PREFETCH chunks around it) one at a time on a WorkerThreadPool task with its OWN WorldGen
# (same seed = same bytes; nothing shared with the sim), then hands the bytes to the World on the main
# thread exactly as World.get_chunk would cache them (diffs re-applied). A chunk the view needs right now
# that isn't ready yet is still generated synchronously, as before.
const PREFETCH := 2
var async_gen := true
var _agen                      # WorldGen owned by the worker task (one task at a time)
var _task := -1
var _task_key := Vector2i.ZERO
var _task_out := PackedByteArray()
var adopted_total := 0

# Ground overlay (lane s3b-chunks): ore deposits and roads, drawn in world px into two retained canvas
# items per chunk (Ground nodes, children of the chunk sprite at scale 1/TILE_PX, so they pool, move and
# hide with it and render through the TerrainBuffer like the terrain). Their draw lists are recorded only
# when a chunk (re)builds and its deposits/roads changed, a deposit is used up, a building footprint
# covers/uncovers deposit tiles, or the road LOD changes with the zoom; never per frame.
# Under a building footprint (a mine's own ore pile, a house) and under a road no deposit decal is drawn.
# A mountain's cliff face hangs ~17 px into the tile below it (terrain.gdshader: spread 4 + 12 + wobble):
# decals and road beds there start below it, so the cliff stays in front.
const SPENT_CHECK_FRAMES := 30          # used-up deposits are looked for every N update_view calls
const CLIFF_PX := 17
const ROAD_M := 3                       # road bed inset from a tile side with no road neighbour
const ROAD_ROW := 8                     # cobble rows: 4 per tile, aligned to the tile
const COBBLE_PX := 256                  # cobble pattern side (8x8 tiles; divides the world px width: seamless)
# Road neighbour mask bits (_road_items): 1 N, 2 E, 4 S, 8 W, 16 NE, 32 SE, 64 SW, 128 NW.
var colony                     # sim Colony (read-only: deposit_left, roads); main may set it, else found via an ancestor's `sim`
var ground_redraws := 0        # Ground _draw calls (tests, bench)
var _art
var _colony_world = null       # world the colony lookup ran for
var _road_idx := {}            # chunk key -> Array of road tile keys (from colony.roads)
var _road_idx_n := -1          # roads.size() when indexed; -1 = stale
var _road_u := 1               # road LOD: art px per detail px (1 at >= 1x, 2 at >= 0.5x, 4 below)
var _spent := {}               # deposit ids already seen used up
var _blocked_n := -1           # world.blocked.size() at the last look
var _spent_tick := 0
var _cobble: ImageTexture      # the road paving (_cobble_image), made at the first road draw
var _cobble_img: Image         # built on a worker thread from setup() (a few ms of Image calls)
var _cobble_task := -1
var _dep_tex := {}             # deposit sprite name -> [AtlasTexture, origin, size] (ArtSet lookups cost ~10 us)
var _dep_names: Array = []     # [kind][variant] -> sprite name (IndustryDraw.deposit_sprite's rule)
var ground_draw_usec := 0      # time spent in Ground _draw callbacks (bench)
var road_draw_usec := 0        # the road part of it

func setup(p_world) -> void:
	if world != p_world:
		drain_async()
		_agen = null                              # new world (new game / load): new seed
	world = p_world
	_find_colony()
	if _cobble == null and _cobble_img == null and _cobble_task < 0:
		_cobble_task = WorkerThreadPool.add_task(func(): _cobble_img = _cobble_image(), false, "cobble pattern")
	if _base == null:
		_base = TM.make(Art.get_set(), zoom)
	if objects != null:
		objects.setup(world)

func clear() -> void:
	for k in _live.keys():
		_release(k)

func loaded_count() -> int:
	return _live.size()

func set_origin(ox: float, oy: float) -> void:
	origin_x = ox
	origin_y = oy
	for k in _live:
		_live[k].position = _chunk_pos(k)
	if objects != null:
		objects.set_origin(ox, oy)

func set_zoom(z: float) -> void:
	zoom = z
	_set_offscreen(offscreen_on and z >= OFFSCREEN_ZOOM)
	_base.set_shader_parameter("zoom", z)
	for k in _live:
		(_live[k].material as ShaderMaterial).set_shader_parameter("zoom", z)
	for spr: Sprite2D in _pool:
		(spr.material as ShaderMaterial).set_shader_parameter("zoom", z)
	if objects != null:
		objects.set_zoom(z)
	var u := 1 if z >= 0.99 else (2 if z >= 0.49 else 4)
	if u != _road_u:                               # road detail is drawn in whole screen px: re-record roads only
		_road_u = u
		for k in _live:
			var g: Ground = _live[k].get_child(1)
			if not g.items.is_empty():
				g.queued += 1
				g.queue_redraw()

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX - origin_x, k.y * CHUNK_PX - origin_y)

## Rebuild live chunks whose tiles the sim changed (felled trees, farmland, footprints...).
## A changed edge tile also changes the neighbours' aprons, so the 8 neighbours are rebuilt too.
## Chunk k overlaps the visible rect (unwrapped world px).
func _on_screen(k: Vector2i, cx: float, cy: float, half: Vector2) -> bool:
	var x0 := k.x * CHUNK_PX
	var y0 := k.y * CHUNK_PX
	return x0 < cx + half.x and x0 + CHUNK_PX > cx - half.x and y0 < cy + half.y and y0 + CHUNK_PX > cy - half.y

## One background generation at a time: collect a finished one, then start the nearest chunk (view +
## PREFETCH ring, plus the 1-chunk apron the builds read) that the World doesn't have yet.
func _pump_async(cx: float, cy: float, half: Vector2) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_adopt(_task_key.x, _task_key.y, _task_out)
	if _agen == null:
		_agen = world.gen.get_script().new(world.gen.seed)
	var x0 := floori((cx - half.x) / CHUNK_PX) - PREFETCH
	var x1 := floori((cx + half.x) / CHUNK_PX) + PREFETCH
	var y0 := maxi(floori((cy - half.y) / CHUNK_PX) - PREFETCH, 0)
	var y1 := mini(floori((cy + half.y) / CHUNK_PX) + PREFETCH, Defs.WORLD_HEIGHT_CHUNKS - 1)
	var ccx := cx / CHUNK_PX - 0.5
	var ccy := cy / CHUNK_PX - 0.5
	var best := Vector2i(0, -999999)
	var best_d := INF
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			if world.has_chunk(x, y):
				continue
			var d := Vector2(x - ccx, y - ccy).length_squared()
			if d < best_d:
				best_d = d
				best = Vector2i(x, y)
	if best.y == -999999:
		return
	_task_key = best
	var g = _agen
	_task = WorkerThreadPool.add_task(func(): _task_out = g.generate_chunk(best.x, best.y), false, "chunk gen")

## Hand bytes generated off the main thread to the World: World.adopt_chunk is get_chunk's own caching
## step (diffs re-applied, cache cap), so the two can't diverge (tests/test_perf.gd: byte-identical).
func _adopt(cx: int, cy: int, c: PackedByteArray) -> void:
	if world.has_chunk(cx, cy) or c.is_empty():
		return                                     # the sim generated it meanwhile
	world.adopt_chunk(cx, cy, c)
	adopted_total += 1

## Finish a running background task (new world / tests): never leave a task writing into a stale buffer.
func drain_async() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_adopt(_task_key.x, _task_key.y, _task_out)

func _exit_tree() -> void:
	if _cobble_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_cobble_task)
		_cobble_task = -1
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1

func refresh_dirty() -> void:
	if world.dirty_chunks.is_empty():
		return
	var dirty: Dictionary = world.dirty_chunks.duplicate()
	world.dirty_chunks.clear()
	_road_idx_n = -1                               # roads change only through dirty chunks (sim/industry.gd _dirty)
	for k: Vector2i in _live.keys():
		var hit := false
		var own := false
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				if k.y + dy >= 0 and dirty.has(world.chunk_key(k.x + dx, k.y + dy)):
					hit = true
					own = own or (dx == 0 and dy == 0)
		if hit:
			_rebuild_terrain(k)
			if own and objects != null:
				objects.rebuild(k)
			# A road on a chunk edge changes the joins drawn by the neighbour chunk: every hit chunk
			# re-checks its roads (redrawn only if they changed); deposits change only with their own tiles.
			_ground_refresh(k, _live[k], own)

## center_*: camera centre in unwrapped world px. view: visible size in world px.
func update_view(center_x: float, center_y: float, view: Vector2) -> void:
	if _colony_world != world or (colony != null and colony.world != world):
		_find_colony()
	refresh_dirty()
	_check_ground()
	var half := view * 0.5
	if async_gen:
		_pump_async(center_x, center_y, half)
	var x0 := floori((center_x - half.x) / CHUNK_PX) - 1
	var x1 := floori((center_x + half.x) / CHUNK_PX) + 1
	var y0 := maxi(floori((center_y - half.y) / CHUNK_PX) - 1, 0)
	var y1 := mini(floori((center_y + half.y) / CHUNK_PX) + 1, Defs.WORLD_HEIGHT_CHUNKS - 1)
	# Unload anything outside the needed range + 1 chunk of hysteresis.
	for k in _live.keys():
		if k.x < x0 - 1 or k.x > x1 + 1 or k.y < y0 - 1 or k.y > y1 + 1:
			_release(k)
	# Collect missing chunks, nearest first.
	var missing: Array = []
	var ccx := center_x / CHUNK_PX
	var ccy := center_y / CHUNK_PX
	for cy in range(y0, y1 + 1):
		for cx in range(x0, x1 + 1):
			var k := Vector2i(cx, cy)
			if not _live.has(k):
				missing.append(k)
	if not missing.is_empty():
		missing.sort_custom(func(a, b):
			return Vector2(a.x + 0.5 - ccx, a.y + 0.5 - ccy).length_squared() < Vector2(b.x + 0.5 - ccx, b.y + 0.5 - ccy).length_squared())
		var start := Time.get_ticks_usec()
		for k in missing:
			# Generate the chunk and its 8 neighbours (its apron) one per step, so a new chunk never
			# pays for several generations in one frame; build it once they all exist.
			var gen := _next_ungenerated(k)
			if gen.y != -999999 and async_gen and not _on_screen(k, center_x, center_y, half):
				continue                           # off screen: the background task will generate it
			if gen.y != -999999:
				var t0 := Time.get_ticks_usec()
				world.get_chunk(gen.x, gen.y)
				worst_gen_ms = maxf(worst_gen_ms, (Time.get_ticks_usec() - t0) / 1000.0)
			else:
				_build(k)
			if Time.get_ticks_usec() - start >= budget_usec:
				break
	if objects != null:
		objects.update_view(Rect2(center_x - half.x - origin_x, center_y - half.y - origin_y, view.x, view.y))
	if offscreen:
		_place_offscreen(Vector2(center_x - origin_x, center_y - origin_y), view)

func _set_offscreen(on: bool) -> void:
	if on == offscreen or not is_inside_tree():
		return
	if on and _tvp == null:
		_tview = Sprite2D.new()
		_tview.name = "TerrainView"
		_tview.centered = false
		_tview.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_tvp = SubViewport.new()
		_tvp.name = "TerrainBuffer"
		_tvp.transparent_bg = true                 # outside the world rows: the window's clear colour, as before
		_tvp.disable_3d = true
		_tvp.gui_disable_input = true
		_tvp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
		_tvp.render_target_update_mode = SubViewport.UPDATE_WHEN_PARENT_VISIBLE   # not while the map / title hides the world
		_tview.add_child(_tvp)
		_tview.texture = _tvp.get_texture()
		get_parent().add_child(_tview)
		get_parent().move_child(_tview, get_index() + 1)
	offscreen = on
	_tview.visible = on
	var parent: RID = _tvp.find_world_2d().canvas if on else get_parent().get_canvas_item()
	RenderingServer.canvas_item_set_parent(get_canvas_item(), parent)

## Buffer = the view (world px, local to the floating origin) + 2 px each side, snapped to whole art px,
## so buffer texel (i, j) is art px tl + (i, j) and the sprite puts it back at exactly that spot.
func _place_offscreen(center: Vector2, view: Vector2) -> void:
	var tl := (center - view * 0.5).floor() - Vector2(2, 2)
	var sz := Vector2i(view.ceil()) + Vector2i(5, 5)
	if _tvp.size != sz:
		_tvp.size = sz
	_tvp.canvas_transform = Transform2D(0.0, -tl)
	_tview.position = tl

## First chunk of k's 3x3 block (inside the world rows) that isn't generated yet, else y = -999999.
func _next_ungenerated(k: Vector2i) -> Vector2i:
	for dy in [0, -1, 1]:
		var cy: int = k.y + dy
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			continue
		for dx in [0, -1, 1]:
			if not world.has_chunk(k.x + dx, cy):
				return Vector2i(k.x + dx, cy)
	return Vector2i(0, -999999)

## The 34x34 id map of chunk k: its tiles plus a 1-tile apron from the 8 neighbours (x wraps,
## rows above the top / below the bottom of the world are ice, as World.tile says).
func id_map(k: Vector2i) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var ice := PackedByteArray()
	ice.resize(MAP)
	ice.fill(Defs.Terrain.ICE)
	var ids := PackedByteArray()
	for dy in range(-1, 2):
		var cy := k.y + dy
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			ids.append_array(ice)                        # above the top / below the bottom: ice
			continue
		var w: PackedByteArray = world.get_chunk(k.x - 1, cy)
		var c: PackedByteArray = world.get_chunk(k.x, cy)
		var e: PackedByteArray = world.get_chunk(k.x + 1, cy)
		var sy0 := 0 if dy == 0 else (n - 1 if dy < 0 else 0)
		var sy1 := n - 1 if dy == 0 else sy0
		for sy in range(sy0, sy1 + 1):
			var row := sy * n
			ids.append(w[row + n - 1])
			ids.append_array(c.slice(row, row + n))
			ids.append(e[row])
	return ids

func _build(k: Vector2i) -> void:
	var t0 := Time.get_ticks_usec()
	var had: bool = world.has_chunk(k.x, k.y)
	world.get_chunk(k.x, k.y)
	if not had:
		worst_gen_ms = maxf(worst_gen_ms, world.last_gen_usec / 1000.0)
	var spr: Sprite2D
	if _pool.is_empty():
		spr = Sprite2D.new()
		spr.centered = false
		spr.region_enabled = true
		spr.region_rect = Rect2(1, 1, Defs.CHUNK_SIZE, Defs.CHUNK_SIZE)
		spr.scale = Vector2(Defs.TILE_PX, Defs.TILE_PX)
		spr.material = _base.duplicate()
		(spr.material as ShaderMaterial).set_shader_parameter("zoom", zoom)
		for road in [false, true]:                 # child 0 = deposits, child 1 = roads (drawn over them)
			var g := Ground.new()
			g.r = self
			g.road = road
			g.scale = Vector2.ONE / Defs.TILE_PX       # world px inside the chunk sprite (scale TILE_PX)
			g.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED if road else CanvasItem.TEXTURE_REPEAT_PARENT_NODE
			g.visible = false
			spr.add_child(g)
		add_child(spr)
	else:
		spr = _pool.pop_back()
		spr.visible = true
	_live[k] = spr
	_fill(k, spr)
	_ground_refresh(k, spr, true)
	spr.position = _chunk_pos(k)
	if objects != null:
		objects.build(k)
	built_total += 1
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	build_ms_total += ms
	worst_build_ms = maxf(worst_build_ms, ms)

func _rebuild_terrain(k: Vector2i) -> void:
	_fill(k, _live[k])

func _fill(k: Vector2i, spr: Sprite2D) -> void:
	var img := Image.create_from_data(MAP, MAP, false, Image.FORMAT_R8, id_map(k))
	if spr.texture == null:
		spr.texture = ImageTexture.create_from_image(img)
	else:
		(spr.texture as ImageTexture).update(img)
	var wx := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE - 1
	(spr.material as ShaderMaterial).set_shader_parameter("origin_tiles", Vector2(wx, k.y * Defs.CHUNK_SIZE - 1))

func _release(k: Vector2i) -> void:
	var spr: Sprite2D = _live[k]
	_live.erase(k)
	spr.visible = false
	_pool.append(spr)
	if objects != null:
		objects.release(k)

# --- Ground overlay: ore deposits + roads ---------------------------------------------------------

## The colony whose deposits/roads to draw: `colony` if main set it for this world, else the `sim` of the
## nearest ancestor that has one (main). Without one (bare renderer in tests) deposits draw fresh, no roads.
func _find_colony() -> void:
	_colony_world = world
	if colony == null or colony.world != world:
		colony = null
		var n := get_parent()
		while n != null:
			if "sim" in n:
				var s = n.get("sim")
				if s != null and "colony" in s and s.colony != null and s.colony.world == world:
					colony = s.colony
					break
			n = n.get_parent()
	_road_idx_n = -1
	_spent.clear()
	_blocked_n = -1

## Cheap per-update look for deposit changes that mark no chunk dirty: a building footprint placed or
## removed (world.blocked size, every call) and deposits used up (colony.mined, every SPENT_CHECK_FRAMES).
## Only chunks whose deposit state really changed re-record their deposit layer.
func _check_ground() -> void:
	var bn: int = world.blocked.size()
	var blocked_changed := bn != _blocked_n
	_blocked_n = bn
	var fresh := {}
	_spent_tick += 1
	if _spent_tick >= SPENT_CHECK_FRAMES and colony != null:
		_spent_tick = 0
		for id in colony.mined:
			if not _spent.has(id) and colony.deposit_left(int(id)) == 0:
				_spent[id] = true
				fresh[int(id)] = true
	if not blocked_changed and fresh.is_empty():
		return
	for k: Vector2i in _live:
		var g: Ground = _live[k].get_child(0)
		if g.dep_ids.is_empty():
			continue
		var redo := false
		for id in g.dep_ids:
			if fresh.has(id):
				redo = true
				break
		if not redo and blocked_changed:
			var hits := 0
			for tk in g.dep_keys:
				if world.blocked.has(tk):
					hits += 1
			redo = hits != g.blocked_hits
		if redo:
			_ground_set(g, _deposit_items(k, g))

## Recompute chunk k's ground items (deposits too when `deps`); a layer re-records only if they changed.
func _ground_refresh(k: Vector2i, spr: Sprite2D, deps: bool) -> void:
	if spr.get_child_count() < 2:
		return
	if deps:
		var gd: Ground = spr.get_child(0)
		_ground_set(gd, _deposit_items(k, gd))
	_ground_set(spr.get_child(1), _road_items(k))

func _ground_set(g: Ground, items: Array) -> void:
	if items == g.items:
		return
	g.items = items
	g.visible = not items.is_empty()
	if items.is_empty():
		g.drawn = 0
	else:
		g.queued += 1
		g.queue_redraw()

## Deposit tiles of chunk k to draw: [kind, wx, y, lx, ly, spent, clip]. Deposit cells (16x16) sit inside
## one chunk, but tiles are filtered to the chunk anyway. Skips tiles under a building footprint or a road.
## Also records on `g` the deposit ids, tile keys and covered-tile count _check_ground compares.
func _deposit_items(k: Vector2i, g: Ground) -> Array:
	var n := Defs.CHUNK_SIZE
	var x0 := k.x * n
	var y0 := k.y * n
	var out: Array = []
	var ids: Array = []
	var keys: Array = []
	var hits := 0
	var roads: Dictionary = colony.roads if colony != null else {}
	var deps: Array = world.deposits_in_rect(x0, y0, n, n)
	if deps.is_empty():
		g.dep_ids = ids
		g.dep_keys = keys
		g.blocked_hits = 0
		return out
	var above := _rows_above(k)
	var row0 := y0 * Defs.WORLD_W
	for d: Dictionary in deps:
		var id := int(d.id)
		var kind := int(d.kind)
		var spent: bool = colony != null and colony.deposit_left(id) == 0
		var any := false
		for t: Vector2i in d.tiles:
			var lx := posmod(t.x - x0, Defs.WORLD_W)
			var ly := t.y - y0
			if lx >= n or ly < 0 or ly >= n:
				continue
			any = true
			var tk: int = row0 + ly * Defs.WORLD_W + t.x       # Defs.tkey (t.x is wrapped)
			keys.append(tk)
			if world.blocked.has(tk):
				hits += 1
				continue
			if roads.has(tk):
				continue
			out.append([kind, t.x, t.y, lx, ly, spent, CLIFF_PX if above[ly * n + lx] == Defs.Terrain.MOUNTAIN else 0])
		if any:
			ids.append(id)
	g.dep_ids = ids
	g.dep_keys = keys
	g.blocked_hits = hits
	return out

## Road tiles of chunk k: [lx, ly, wx, y, neighbour mask (NB_* bits, across chunk edges), clip].
func _road_items(k: Vector2i) -> Array:
	if colony == null or colony.roads.is_empty():
		return []
	var roads: Dictionary = colony.roads
	if _road_idx_n != roads.size():
		_road_idx.clear()
		for tk: int in roads:
			var ck: int = world.chunk_key((tk % Defs.WORLD_W) / Defs.CHUNK_SIZE, (tk / Defs.WORLD_W) / Defs.CHUNK_SIZE)
			if not _road_idx.has(ck):
				_road_idx[ck] = []
			_road_idx[ck].append(tk)
		_road_idx_n = roads.size()
	var lst = _road_idx.get(world.chunk_key(k.x, k.y))
	if lst == null:
		return []
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var x0 := posmod(k.x * n, ww)
	var y0 := k.y * n
	var above := _rows_above(k)
	var out: Array = []
	for tk: int in lst:
		var x := tk % ww
		var y := tk / ww
		var lx := x - x0
		var ly := y - y0
		var row := tk - x                          # neighbour keys inline (Defs.tkey; x wraps)
		var xw := posmod(x - 1, ww)
		var xe := posmod(x + 1, ww)
		var mask := 0
		if roads.has(row - ww + x): mask |= 1
		if roads.has(row + xe): mask |= 2
		if roads.has(row + ww + x): mask |= 4
		if roads.has(row + xw): mask |= 8
		if roads.has(row - ww + xe): mask |= 16
		if roads.has(row + ww + xe): mask |= 32
		if roads.has(row + ww + xw): mask |= 64
		if roads.has(row - ww + xw): mask |= 128
		out.append([lx, ly, x, y, mask, CLIFF_PX if above[ly * n + lx] == Defs.Terrain.MOUNTAIN else 0])
	return out

## Terrain of the tile above each tile of chunk k (row-major 32x32: the chunk's rows shifted down one,
## the first row from the chunk above; ice above the world). For the cliff check, no per-tile lookups.
func _rows_above(k: Vector2i) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var c: PackedByteArray = world.get_chunk(k.x, k.y)
	var top := PackedByteArray()
	if k.y > 0:
		var cn: PackedByteArray = world.get_chunk(k.x, k.y - 1)
		top = cn.slice((n - 1) * n, n * n)
	else:
		top.resize(n)
		top.fill(Defs.Terrain.ICE)
	top.append_array(c.slice(0, (n - 1) * n))
	return top

## Draw callback of a deposit layer: the IndustryDraw decal of each tile (IndustryDraw.draw_deposit's
## variant rule, size, origin and SPENT modulate, with the name and ArtSet lookups cached: they cost
## ~15 us a decal); under a cliff only the part below the cliff face. Returns the tiles drawn.
func _draw_deposits(g: Ground) -> int:
	var t0 := Time.get_ticks_usec()
	if _dep_names.is_empty():
		_dep_cache_names()
	var tp := Defs.TILE_PX
	var n := 0
	for it: Array in g.items:
		var kind: int = it[0]
		if kind <= 0 or kind >= _dep_names.size():
			continue
		var e = _dep_tex.get(_dep_names[kind][Px.hash3(it[1], it[2], 7717 + kind) % IndustryDraw.DEPOSIT_VARIANTS])
		if e == null:
			continue
		var tl: Vector2 = Vector2(it[3] * tp + tp / 2, it[4] * tp + tp / 2) - e[1]
		var sz: Vector2 = e[2]
		var mod := IndustryDraw.SPENT if it[5] else Color.WHITE
		var cut := 0.0
		if it[6] > 0:
			cut = clampf(float(it[4] * tp + it[6]) - tl.y, 0.0, sz.y)
		if cut <= 0.0:
			g.draw_texture_rect(e[0], Rect2(tl, sz), false, mod)
		elif cut < sz.y:
			g.draw_texture_rect_region(e[0], Rect2(tl.x, tl.y + cut, sz.x, sz.y - cut), Rect2(0.0, cut, sz.x, sz.y - cut), mod)
		else:
			continue
		n += 1
	ground_draw_usec += Time.get_ticks_usec() - t0
	return n

## Sprite names by [kind][variant] exactly as IndustryDraw.deposit_sprite builds them, plus their ArtSet
## texture/origin/size (tests/test_s3b_chunks.gd checks the names against deposit_sprite).
func _dep_cache_names() -> void:
	if _art == null:
		_art = Art.get_set()
	_dep_names = []
	for kind in IndustryDraw.DEPOSIT_PREFIX.size():
		var names: Array = []
		for v in IndustryDraw.DEPOSIT_VARIANTS:
			var nm: String = IndustryDraw.DEPOSIT_PREFIX[kind] + str(v)
			names.append(nm)
			if kind > 0 and _art.has(nm):
				_dep_tex[nm] = [_art.tex(nm), Vector2(_art.origin(nm)), Vector2(_art.size(nm))]
		_dep_names.append(names)

## Draw callback of a road layer. Each tile: an INK-outlined bed inset ROAD_M px from sides with no road
## neighbour (out to the edge where one joins; a corner filled only when the diagonal is road too, so a
## 2x2 block is one paved square), paved with the cobble pattern at the tile's world position (mod
## COBBLE_PX), so stones run on across tiles, chunks and the E-W seam. The bed is 3 horizontal strips (top
## band, middle, bottom band), each one x interval: <= 4 shadow + 3 ink rects + <= 3 texture rects a tile
## (SHADOW right of / below the bed: it sits a touch above the ground, lit from the top-left). The ink is
## drawn in whole screen px below 1x (u = 2 or 4 art px); the pattern is mipmapped. Returns the tiles drawn.
func _draw_roads(g: Ground) -> int:
	var t0 := Time.get_ticks_usec()
	if _cobble == null:
		if _cobble_task >= 0:
			WorkerThreadPool.wait_for_task_completion(_cobble_task)
			_cobble_task = -1
		_cobble = ImageTexture.create_from_image(_cobble_img if _cobble_img != null else _cobble_image())
		_cobble_img = null
	var tp := Defs.TILE_PX
	var m := ROAD_M
	var u := _road_u
	for it: Array in g.items:
		var ox: int = it[0] * tp
		var oy: int = it[1] * tp
		var cx := posmod(int(it[2]) * tp, COBBLE_PX)
		var cy := posmod(int(it[3]) * tp, COBBLE_PX)
		var mask: int = it[4]
		var clip: int = it[5]
		var e := mask & 2 != 0
		var w := mask & 8 != 0
		# strips [x0, x1, y0, y1] (tile-local; x1/y1 exclusive)
		var strips: Array = [[0 if w else m, tp if e else tp - m, maxi(m, clip + u) if clip > 0 else m, tp - m]]
		if mask & 1:
			strips.append([0 if (w and mask & 128) else m, tp if (e and mask & 16) else tp - m, 0, m])
		if mask & 4:
			strips.append([0 if (w and mask & 64) else m, tp if (e and mask & 32) else tp - m, tp - m, tp])
		for st: Array in strips:                     # ground shadow right of / below the bed (light from the top-left)
			if st[1] + u < tp:
				g.draw_rect(Rect2(ox + st[1] + u, oy + st[2], u, mini(st[3] + 2 * u, tp) - st[2]), P.SHADOW)
		if mask & 4 == 0:
			var sx0: int = strips[0][0]
			g.draw_rect(Rect2(ox + sx0, oy + tp - m + u, mini(strips[0][1] + 2 * u, tp) - sx0, u), P.SHADOW)
		for st: Array in strips:                     # ink: each strip grown by u, clipped to the tile
			var x0 := maxi(st[0] - u, 0)
			var y0 := maxi(st[2] - u, clip)
			g.draw_rect(Rect2(ox + x0, oy + y0, mini(st[1] + u, tp) - x0, mini(st[3] + u, tp) - y0), P.INK)
		for st: Array in strips:                     # the paving
			var sw: int = st[1] - st[0]
			var sh: int = st[3] - st[2]
			g.draw_texture_rect_region(_cobble, Rect2(ox + st[0], oy + st[2], sw, sh), Rect2(cx + st[0], cy + st[2], sw, sh))
	ground_draw_usec += Time.get_ticks_usec() - t0
	road_draw_usec += Time.get_ticks_usec() - t0
	return g.items.size()

## The tileable cobble pattern (COBBLE_PX square, mipmapped), built once: dark joints (INK_SOFT), rows of
## ROAD_ROW px in a running bond, stones 6..14 px wide (the last of a row closes the ring, so it tiles),
## each with a 1 px top-left light, bottom-right shadow and its corners left as joint (rounded); ramps
## grey (60 %) / blue-grey / mauve, the odd chip. Deterministic (fixed hashes). ~1 k stones, a few ms.
static func _cobble_image() -> Image:
	var n := COBBLE_PX
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(P.INK_SOFT)
	var ramps := [[P.GRAVEL[1], P.GRAVEL[2], P.GRAVEL[3]], [P.STONE[1], P.STONE[2], P.STONE[3]],
		[P.MOUNTAIN[1], P.MOUNTAIN[2], P.MOUNTAIN[3]]]
	var h := ROAD_ROW - 1
	for r in n / ROAD_ROW:
		var y := r * ROAD_ROW
		var start := Px.hash3(r, 0, 4401) % 12
		var x := start
		var i := 0
		while x < start + n:
			var w := 6 + Px.hash3(r, i, 4402) % 9
			if start + n - (x + w) < 6:
				w = start + n - x                        # the last stone closes the row
			var hv := Px.hash3(r, i, 4403) % 100
			var ramp: Array = ramps[0 if hv < 60 else (1 if hv < 85 else 2)]
			var sw := w - 1                              # 1 px joint on the right, 1 px below (h)
			_fill_wrap(img, x + 1, y, sw - 2, h, ramp[1])
			_fill_wrap(img, x + 1, y, sw - 2, 1, ramp[2])
			_fill_wrap(img, x, y + 1, 1, h - 2, ramp[2])
			_fill_wrap(img, x + 1, y + h - 1, sw - 2, 1, ramp[0])
			_fill_wrap(img, x + sw - 1, y + 1, 1, h - 2, ramp[0])
			if hv % 7 == 3:                              # a chip
				_fill_wrap(img, x + 2 + Px.hash3(r, i, 4404) % maxi(sw - 4, 1), y + 3, 2, 1, ramp[0])
			x += w
			i += 1
	img.generate_mipmaps()
	return img

static func _fill_wrap(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	if w <= 0 or h <= 0:
		return
	var n := img.get_width()
	var x0 := posmod(x, n)
	if x0 + w <= n:
		img.fill_rect(Rect2i(x0, y, w, h), col)
	else:
		img.fill_rect(Rect2i(x0, y, n - x0, h), col)
		img.fill_rect(Rect2i(0, y, w - (n - x0), h), col)

## One retained ground canvas item of a chunk (deposits or roads). Its draw list is recorded only on
## queue_redraw: items changed, road LOD changed, or Godot re-showing it (pooled sprite back in view).
class Ground extends Node2D:
	var r                        # the ChunkRenderer
	var road := false
	var items: Array = []        # what is drawn now (compared to skip redraws)
	var drawn := 0               # tiles drawn by the last _draw (tests)
	var draws := 0               # _draw calls (tests)
	var queued := 0              # re-records requested by the renderer (tests: a frame loop can't run inside one)
	var dep_ids: Array = []      # deposits with tiles in this chunk
	var dep_keys: Array = []     # their tile keys in this chunk
	var blocked_hits := 0        # how many of those were under a footprint at the last look

	func _draw() -> void:
		draws += 1
		r.ground_redraws += 1
		drawn = r._draw_roads(self) if road else r._draw_deposits(self)
