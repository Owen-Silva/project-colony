extends RefCounted
## BIO-VIEW's one adapter over the BIO-GEN world API (BIOMES_CONTRACT.md section 12). Every view reads biomes
## through here so the renderer works before and after BIO-GEN lands: with the API it simply forwards; without it a
## world is gen 1 (all TEMPERATE, one shared zero chunk). `preview_gen2` (tools/biomes_shots.gd only, never in
## play) fakes a gen 2 planet over gen 1 terrain with sim/biomes/climate.gd, the same Climate BIO-GEN calls.
## Once BIO-GEN is merged, the views can call `world.biome_chunk` / `world.biome_set` directly and this file goes.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")

const N := Defs.CHUNK_SIZE * Defs.CHUNK_SIZE

static var preview_gen2 := false
static var _zero := PackedByteArray()
static var _pv_world: WeakRef = null
static var _pv_climate = null
static var _pv_cache := {}

## True when the world has BIO-GEN's biome API.
static func has_api(world) -> bool:
	return world != null and world.has_method("biome_chunk")

## The planet's biomes in slot order (gen 1: [TEMPERATE]).
static func biome_set(world) -> PackedByteArray:
	if world == null:
		return PackedByteArray([Biomes.B.TEMPERATE])
	if world.has_method("biome_set"):
		return world.biome_set()
	if preview_gen2:
		return _climate(world).biomes
	return PackedByteArray([Biomes.B.TEMPERATE])

## Per-slot 6-bit palette values (PlanetParams v2 `pal`); the home planet is neutral (all 0).
static func pal(world) -> PackedByteArray:
	var out := PackedByteArray()
	var params = world.get("params") if world != null else null
	if params is Dictionary and params.has("pal"):
		out = PackedByteArray(params["pal"])
	var n := biome_set(world).size()
	if out.size() < n:
		out.resize(n)
	return out

## Biome bytes of chunk (cx, cy): 1024, row-major like terrain, read-only (gen 1: one shared zero array).
static func biome_chunk(world, cx: int, cy: int) -> PackedByteArray:
	if has_api(world):
		return world.biome_chunk(cx, cy)
	if preview_gen2 and world != null:
		var k: int = world.chunk_key(cx, cy)
		var c = _pv_cache.get(k)
		if c == null:
			if _pv_cache.size() >= 4096:
				_pv_cache.clear()
			c = _climate(world).biome_chunk(posmod(cx, Defs.WORLD_WIDTH_CHUNKS), cy, world.get_chunk(cx, cy))
			_pv_cache[k] = c
		return c
	if _zero.size() != N:
		_zero.resize(N)
	return _zero

## Biome id of tile (x, y) (x wraps).
static func biome_at(world, x: int, y: int) -> int:
	if world != null and world.has_method("biome"):
		return world.biome(x, y)
	if not preview_gen2 or world == null:
		return Biomes.B.TEMPERATE
	var cx := floori(float(posmod(x, Defs.WORLD_W)) / Defs.CHUNK_SIZE)
	var cy := floori(float(y) / Defs.CHUNK_SIZE)
	var c := biome_chunk(world, cx, cy)
	return c[(y - cy * Defs.CHUNK_SIZE) * Defs.CHUNK_SIZE + posmod(x, Defs.WORLD_W) - cx * Defs.CHUNK_SIZE]

## A background generator for the world's chunks: `world.gen.clone()` (contract section 12: never
## get_script().new(seed), which makes gen 1 bytes on a gen 2 world); the old way only before BIO-GEN.
static func gen_clone(world):
	if world.gen.has_method("clone"):
		return world.gen.clone()
	var g = world.gen.get_script().new(world.gen.seed)
	g.civ_sites = world.gen.civ_sites
	return g

## [terrain, biome] for a chunk from a (cloned) generator; biome is empty before BIO-GEN (adopt ignores it).
static func generate2(g, cx: int, cy: int) -> Array:
	if g.has_method("generate_chunk2"):
		return g.generate_chunk2(cx, cy)
	return [g.generate_chunk(cx, cy), PackedByteArray()]

## world.adopt_chunk with the biome bytes when the world takes them.
static func adopt(world, cx: int, cy: int, terrain: PackedByteArray, biome: PackedByteArray) -> PackedByteArray:
	if has_api(world) and not biome.is_empty():
		return world.adopt_chunk(cx, cy, terrain, biome)
	return world.adopt_chunk(cx, cy, terrain)

static func _climate(world):
	if _pv_world == null or _pv_world.get_ref() != world or _pv_climate == null:
		_pv_world = weakref(world)
		_pv_climate = Climate.new(world.gen.seed)
		_pv_cache.clear()
	return _pv_climate
