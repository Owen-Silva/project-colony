extends RefCounted
## The sim's view of the planet: generated chunks, cached on demand.
## Later, player changes (built/mined tiles) layer on top of this; a save stores seed + changes.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

const CACHE_MAX := 4096   # chunks (~4 MB); cleared wholesale when exceeded

var gen
var _cache := {}          # key (int) -> PackedByteArray of terrain ids
var gen_count := 0        # chunks generated (debug)
var last_gen_usec := 0    # time of the most recent generation (debug/bench)

func _init(world_seed: int) -> void:
	gen = WorldGen.new(world_seed)

static func chunk_key(cx: int, cy: int) -> int:
	return cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)

func has_chunk(cx: int, cy: int) -> bool:
	return _cache.has(chunk_key(cx, cy))

## Terrain bytes for a chunk; generates and caches if needed. cx wraps.
func get_chunk(cx: int, cy: int) -> PackedByteArray:
	var k := chunk_key(cx, cy)
	var c = _cache.get(k)
	if c == null:
		if _cache.size() >= CACHE_MAX:
			_cache.clear()
		var t0 := Time.get_ticks_usec()
		c = gen.generate_chunk(cx, cy)
		last_gen_usec = Time.get_ticks_usec() - t0
		gen_count += 1
		_cache[k] = c
	return c

func cached_count() -> int:
	return _cache.size()

## Terrain at a tile. x wraps east-west; y outside the map is ice (impassable).
func tile(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return Defs.Terrain.ICE
	var wx := posmod(x, Defs.WORLD_W)
	var n := Defs.CHUNK_SIZE
	var c := get_chunk(wx / n, y / n)
	return c[(y % n) * n + (wx % n)]

func passable(x: int, y: int) -> bool:
	return Defs.is_passable(tile(x, y))
