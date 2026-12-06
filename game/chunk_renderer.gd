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

func setup(p_world) -> void:
	if world != p_world:
		drain_async()
		_agen = null                              # new world (new game / load): new seed
	world = p_world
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
		if is_same(_agen.civ_sites, world.gen.civ_sites):   # lane civs: bytes cut with stale settlement sites are dropped
			_adopt(_task_key.x, _task_key.y, _task_out)
	if _agen == null:
		_agen = world.gen.get_script().new(world.gen.seed)
	_agen.civ_sites = world.gen.civ_sites   # lane civs: clear settlement land like the sim's WorldGen (same read-only dict, no task running)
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

## World.get_chunk's caching step for bytes generated off the main thread (diffs re-applied, cache cap).
## Kept in step with sim/world.gd get_chunk (tests/test_perf.gd checks the result is byte-identical).
func _adopt(cx: int, cy: int, c: PackedByteArray) -> void:
	if world.has_chunk(cx, cy) or c.is_empty():
		return                                     # the sim generated it meanwhile
	var k: int = world.chunk_key(cx, cy)
	if world._cache.size() >= world.CACHE_MAX:
		world._cache.clear()
	var dk = world._diff_by_chunk.get(k)
	if dk != null:
		for tk in dk:
			c[world._local_index(tk)] = world._diff[tk]
	world.gen_count += 1
	world._cache[k] = c
	adopted_total += 1

## Finish a running background task (new world / tests): never leave a task writing into a stale buffer.
func drain_async() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if is_same(_agen.civ_sites, world.gen.civ_sites):   # lane civs (see _pump_async)
			_adopt(_task_key.x, _task_key.y, _task_out)

func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1

func refresh_dirty() -> void:
	if world.dirty_chunks.is_empty():
		return
	var dirty: Dictionary = world.dirty_chunks.duplicate()
	world.dirty_chunks.clear()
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

## center_*: camera centre in unwrapped world px. view: visible size in world px.
func update_view(center_x: float, center_y: float, view: Vector2) -> void:
	refresh_dirty()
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
		add_child(spr)
	else:
		spr = _pool.pop_back()
		spr.visible = true
	_live[k] = spr
	_fill(k, spr)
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
