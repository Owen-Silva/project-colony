extends Node2D
## Streams chunk sprites in/out around the camera. Visual only: reads the sim's World,
## never writes game state. Each chunk = one Sprite2D whose texture is a 32x32 R8 id map,
## drawn by chunk.gdshader with the shared atlas.
##
## Chunk keys are UNWRAPPED (ucx can be < 0 or >= WORLD_WIDTH_CHUNKS); the data comes from the
## wrapped chunk. Positions are relative to a floating origin (origin_x/origin_y, in px, float64)
## so float32 node positions stay precise however far the hero walks.

const Defs = preload("res://sim/defs.gd")
const TileArt = preload("res://game/tile_art.gd")
const CHUNK_PX := Defs.CHUNK_SIZE * Defs.TILE_PX

var world                      # sim World (read-only use)
var budget_usec := 2000        # per-frame build budget; at least one chunk per frame when needed
var origin_x := 0.0
var origin_y := 0.0

var _material: ShaderMaterial
var _live := {}                # Vector2i(ucx, cy) -> Sprite2D
var _pool: Array = []
var worst_build_ms := 0.0      # gen + encode + upload, main thread
var worst_gen_ms := 0.0        # terrain generation only
var built_total := 0

func setup(p_world) -> void:
	world = p_world
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = load("res://game/chunk.gdshader")
		_material.set_shader_parameter("atlas", TileArt.build_atlas())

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

func _chunk_pos(k: Vector2i) -> Vector2:
	return Vector2(k.x * CHUNK_PX - origin_x, k.y * CHUNK_PX - origin_y)

## Rebuild live chunks whose tiles the sim changed (felled trees, farmland, footprints...).
func refresh_dirty() -> void:
	if world.dirty_chunks.is_empty():
		return
	var dirty: Dictionary = world.dirty_chunks.duplicate()
	world.dirty_chunks.clear()
	for k in _live.keys():
		if dirty.has(world.chunk_key(k.x, k.y)):
			_release(k)
			_build(k)

## center_*: camera centre in unwrapped world px. view: visible size in world px.
func update_view(center_x: float, center_y: float, view: Vector2) -> void:
	refresh_dirty()
	var half := view * 0.5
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
	if missing.is_empty():
		return
	missing.sort_custom(func(a, b):
		return Vector2(a.x + 0.5 - ccx, a.y + 0.5 - ccy).length_squared() < Vector2(b.x + 0.5 - ccx, b.y + 0.5 - ccy).length_squared())
	var start := Time.get_ticks_usec()
	for k in missing:
		_build(k)
		if Time.get_ticks_usec() - start >= budget_usec:
			break

func _build(k: Vector2i) -> void:
	var t0 := Time.get_ticks_usec()
	var had: bool = world.has_chunk(k.x, k.y)
	var data: PackedByteArray = world.get_chunk(k.x, k.y)
	if not had:
		worst_gen_ms = maxf(worst_gen_ms, world.last_gen_usec / 1000.0)
	var n := Defs.CHUNK_SIZE
	var ids := PackedByteArray()
	ids.resize(n * n)
	var wx0 := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS) * n
	var y0 := k.y * n
	var i := 0
	for ly in n:
		var hy := (y0 + ly) * 19349663
		for lx in n:
			var hv := (((wx0 + lx) * 73856093) ^ hy) & 0xffffffff
			ids[i] = data[i] * TileArt.VARIANTS + ((hv >> 9) & 3)
			i += 1
	var img := Image.create_from_data(n, n, false, Image.FORMAT_R8, ids)
	var spr: Sprite2D
	if _pool.is_empty():
		spr = Sprite2D.new()
		spr.centered = false
		spr.scale = Vector2(Defs.TILE_PX, Defs.TILE_PX)
		spr.material = _material
		spr.texture = ImageTexture.create_from_image(img)
		add_child(spr)
	else:
		spr = _pool.pop_back()
		(spr.texture as ImageTexture).update(img)
		spr.visible = true
	spr.position = _chunk_pos(k)
	_live[k] = spr
	built_total += 1
	worst_build_ms = maxf(worst_build_ms, (Time.get_ticks_usec() - t0) / 1000.0)

func _release(k: Vector2i) -> void:
	var spr: Sprite2D = _live[k]
	_live.erase(k)
	spr.visible = false
	_pool.append(spr)
