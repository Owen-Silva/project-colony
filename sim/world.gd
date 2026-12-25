extends RefCounted
## The sim's view of the planet: generated chunks, cached on demand, plus the world-change
## layer: player/colony edits (felled trees, mined rock, farmland, cleared footprints) are diffs
## over the generated terrain. A save stores seed + diffs; cached chunks have diffs applied.
## Building footprints also block movement through `blocked` (rebuilt from the colonies on load).
## MP-CORE: every colony of the world shares `blocked`, the id counter `next_id` and the building change log.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

const CACHE_MAX := 4096   # chunks (~4 MB); cleared wholesale when exceeded

var gen
var _cache := {}          # key (int) -> PackedByteArray of terrain ids
var chunk_holders: Array = []   # WeakRefs of the armies' Los caches (Army.attach_world): see drop_chunks
var gen_count := 0        # chunks generated (debug)
var bio_count := 0        # v0.2.3 JOINBIOME: biome-only chunks generated (debug)
var last_gen_usec := 0    # time of the most recent generation (debug/bench)
var _diff := {}           # tile key -> terrain id (only where it differs from generation)
var _diff_by_chunk := {}  # chunk key -> {tile key: true}, to re-apply after a chunk regenerates
var blocked := {}         # tile key -> building id of any colony (footprints are impassable)
var decks := {}           # v0.2.2 (derived, never saved: the GRAVEL terrain diff is): bridge deck tile key -> level 1-3
var fell: Array = []      # v0.2.2 (derived): decks that fell this step, [{tile key: true}, bank, bank] (Bridges.rescue)
var next_id := 1          # MP-CORE: building and colonist ids, one counter for every colony (Colony.next_id is it)
## MP-CORE (perf5's change log, moved here from Colony so each colony's `_reach_memo` sees every colony's buildings
## come and go; derived, never saved): the building changes, oldest first, each [x, y, w, h, added, local, crate,
## logger pid] (`Colony._note_change`; `crate` is relative to the logging colony); `chg_base` = the change number of
## chg[0]. A colony's memo entries are stamped with `chg_base + chg.size()`.
var chg: Array = []      # never reassigned: every colony's `_chg` is this object (Colony._note_change trims in place)
var chg_base := 0         # written only by Colony._set_chg_base (it sets every colony's `_chg_base` mirror too)
var edit_ver := {}        # perf5 (derived, never saved): chunk key -> set_tile calls in that chunk (Colony._gather_cands)
var load_ver := 0         # perf5 (derived): bumped when diffs_from_array replaces every edit (a load)
var pass_ver := 0         # simfix4 (derived): bumped by every edit that changes a tile's passability (none in play today)
var path_cache = null     # space-w0 (derived, never saved, never hashed): this world's Pathfind.Cache, made on first use
var way_ahead = null      # way-cheap (derived, never saved, never hashed): ways worked out ahead (sim/way_ahead.gd), made on first use
var water_ver := 0        # navy-slow (derived): bumped by every edit that turns a tile to or from water (bridge decks)
var dirty_chunks := {}    # chunk key -> true when its tiles changed; the renderer drains it (view only)
var map_dirty := {}       # same, drained by the map view (view only)
var _dep_cache := {}      # deposit cell key -> [deposit dict or {}, {tile key: true}]
## BIO-GEN (BIOMES_CONTRACT.md section 12): 1 = original worlds (no biomes: every tile TEMPERATE), 2 = biome worlds.
var gen_ver := 1
var _bcache := {}         # gen 2: chunk key -> PackedByteArray of biome ids (generated layer; edits never change it)
var _b0 := PackedByteArray()   # gen 1: the one shared all-TEMPERATE chunk (read-only)

## biome_set (gen 2, BIO-WIDE): the planet's start set; empty = the pre-BIO-WIDE roll (see WorldGen._init).
## p_params (gen 2): the planet's settings (sim/space/planet_params.gd); empty = the home planet. Ask WorldGen.refusal
## first: a planet without a surface is refused with an error (gen.refused says why).
func _init(world_seed: int, p_gen_ver: int = 1, biome_set: PackedByteArray = PackedByteArray(), p_params: Dictionary = {}) -> void:
	gen_ver = p_gen_ver
	gen = WorldGen.new(world_seed, gen_ver, biome_set, p_params)
	_b0.resize(Defs.CHUNK_SIZE * Defs.CHUNK_SIZE)

static func chunk_key(cx: int, cy: int) -> int:
	return cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)

func has_chunk(cx: int, cy: int) -> bool:
	return _cache.has(chunk_key(cx, cy))

## Terrain bytes for a chunk; generates and caches if needed. cx wraps.
func get_chunk(cx: int, cy: int) -> PackedByteArray:
	var c = _cache.get(chunk_key(cx, cy))
	if c != null:
		return c
	var t0 := Time.get_ticks_usec()
	if gen_ver >= 2:
		var tb: Array = gen.generate_chunk2(cx, cy)
		last_gen_usec = Time.get_ticks_usec() - t0
		return adopt_chunk(cx, cy, tb[0], tb[1])
	c = gen.generate_chunk(cx, cy)
	last_gen_usec = Time.get_ticks_usec() - t0
	return adopt_chunk(cx, cy, c)

## Forget every loaded chunk. The cache fills as the player looks around, so this happens on another tick on every
## computer: whoever holds on to a chunk's array across calls (sim/army/los.gd) lets go too, or its copy would miss the
## tiles changed from here on, on this computer alone (lane look-pure).
func drop_chunks() -> void:
	_cache.clear()
	for w in chunk_holders:
		var l = w.get_ref()
		if l != null:
			l.begin_tick()

## Cache freshly generated bytes for a chunk (get_chunk's own step, also used for bytes generated off
## the main thread by a WorldGen with the same seed, e.g. game/chunk_renderer.gd's background task):
## player diffs re-applied, cache cleared wholesale at CACHE_MAX. A chunk already cached keeps its bytes
## (returned as they are); empty bytes are ignored. cx wraps. Returns the cached bytes.
## BIO-GEN: `b` = the chunk's biome bytes from the same WorldGen.generate_chunk2 call (gen 2; kept when 1024 long).
func adopt_chunk(cx: int, cy: int, c: PackedByteArray, b: PackedByteArray = PackedByteArray()) -> PackedByteArray:
	var k := chunk_key(cx, cy)
	if gen_ver >= 2 and b.size() == Defs.CHUNK_SIZE * Defs.CHUNK_SIZE and not _bcache.has(k):
		if _bcache.size() >= CACHE_MAX:
			_bcache.clear()
		_bcache[k] = b
	var have = _cache.get(k)
	if have != null or c.is_empty():
		return have if have != null else c
	if _cache.size() >= CACHE_MAX:
		drop_chunks()
	var dk = _diff_by_chunk.get(k)
	if dk != null:
		for tk in dk:
			c[_local_index(tk)] = _diff[tk]
	gen_count += 1
	_cache[k] = c
	return c

func cached_count() -> int:
	return _cache.size()

# --- BIO-GEN: the biome layer (generated only; read-only) ------------------------------------------------
## Biome ids of a chunk (1024 bytes, row-major; Biomes.B). cx wraps; cy must be in range. Gen 1: the shared
## all-zero (TEMPERATE) array: never write into it. Gen 2: generated with the terrain (one pass) and cached.
func biome_chunk(cx: int, cy: int) -> PackedByteArray:
	if gen_ver < 2:
		return _b0
	var b = _bcache.get(chunk_key(cx, cy))
	if b != null:
		return b
	var t0 := Time.get_ticks_usec()
	var tb: Array = gen.generate_chunk2(cx, cy)
	last_gen_usec = Time.get_ticks_usec() - t0
	adopt_chunk(cx, cy, tb[0], tb[1])
	return tb[1]

## v0.2.3 JOINBIOME: biome_chunk's bytes without generating the terrain when neither cache has them
## (WorldGen.biome_chunk2: bit-identical, cheaper). For readers that need only the biome layer (the landing pick's
## mild counts); the terrain cache is left as it was. cx wraps; cy must be in range.
func biome_chunk_only(cx: int, cy: int) -> PackedByteArray:
	if gen_ver < 2:
		return _b0
	var k := chunk_key(cx, cy)
	var b = _bcache.get(k)
	if b != null:
		return b
	var nb: PackedByteArray = gen.biome_chunk2(cx, cy)
	bio_count += 1
	if _bcache.size() >= CACHE_MAX:
		_bcache.clear()
	_bcache[k] = nb
	return nb

## JOINBIOME: km[biome] per tile of chunk (cx, cy) (km: 256 bytes, e.g. the landing pick's mild table): from the biome
## cache when it has the chunk, else WorldGen.mapped_chunk2 (exact; a tile whose candidate biomes map alike samples no
## noise). Neither cache changes. Gen 1: km[0] everywhere. cx wraps; cy must be in range.
func mapped_chunk_only(cx: int, cy: int, km: PackedByteArray) -> PackedByteArray:
	var b = _bcache.get(chunk_key(cx, cy)) if gen_ver >= 2 else _b0
	if b != null:
		var out := PackedByteArray()
		out.resize(b.size())
		for i in b.size():
			out[i] = km[b[i]]
		return out
	bio_count += 1
	return gen.mapped_chunk2(cx, cy, km)

## Biome id at a tile (Biomes.B). x wraps east-west; y is clamped into the map. Gen 1: always 0 (TEMPERATE).
func biome(x: int, y: int) -> int:
	if gen_ver < 2:
		return 0
	var n := Defs.CHUNK_SIZE
	var wx := posmod(x, Defs.WORLD_W)
	var cy := clampi(y, 0, Defs.WORLD_H - 1)
	return biome_chunk(wx / n, cy / n)[(cy % n) * n + wx % n]

## The planet's settings (read-only; {} = the home planet or neutral), its palette byte per biome slot, sky preset and
## modifier bits (Biomes.mod_get). The view draws pal and sky; nothing in the rules reads them.
func planet_params() -> Dictionary:
	return gen.params

## The planet the game began on. Its settings come from the world's own save, so every machine answers the same.
func is_home() -> bool:
	return gen.params.is_empty()

func planet_pal() -> PackedByteArray:
	return gen.planet_pal()

func planet_sky() -> int:
	return gen.planet_sky()

func planet_mods() -> int:
	return gen.planet_mods()

## The planet's biome set in slot order (Biomes.B ids; slot = art material slot). Gen 1: [TEMPERATE].
func biome_set() -> PackedByteArray:
	if gen_ver < 2 or gen.climate == null:
		return PackedByteArray([0])
	return gen.climate.biomes

## v0.2.2 public API (stable for the transport lanes): true if tile (x, y) is a finished bridge deck (GRAVEL terrain
## + world.decks); false otherwise. A destroyed deck goes back to WATER and leaves decks.
func is_deck(x: int, y: int) -> bool:
	return not decks.is_empty() and decks.has(Defs.tkey(posmod(x, Defs.WORLD_W), y))

## Terrain at a tile. x wraps east-west; y outside the map is ice (impassable).
func tile(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return Defs.Terrain.ICE
	var wx := posmod(x, Defs.WORLD_W)
	var n := Defs.CHUNK_SIZE
	var c := get_chunk(wx / n, y / n)
	return c[(y % n) * n + (wx % n)]

func passable(x: int, y: int) -> bool:
	return Defs.is_passable(tile(x, y)) and not blocked.has(Defs.tkey(x, y))

## Generated terrain ignoring diffs (cost: one noise sample; for rare edits only).
func base_tile(x: int, y: int) -> int:
	return gen.terrain_at(x, y)

## Terrain at a tile WITHOUT generating a chunk: the cached byte when the chunk is loaded, else the diff or the
## generated terrain (one noise sample). Same value as tile() on every peer whatever its cache holds, so the sim
## may read it (courier swim flags) without making chunk generation part of the lockstep tick.
func terrain_peek(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return Defs.Terrain.ICE
	var wx := posmod(x, Defs.WORLD_W)
	var n := Defs.CHUNK_SIZE
	var c = _cache.get(chunk_key(wx / n, y / n))
	if c != null:
		return c[(y % n) * n + (wx % n)]
	var tk := y * Defs.WORLD_W + wx
	var d = _diff.get(tk)
	if d != null:
		return int(d)
	return gen.terrain_at(wx, y)

static func _local_index(tk: int) -> int:
	var n := Defs.CHUNK_SIZE
	return ((tk / Defs.WORLD_W) % n) * n + (tk % Defs.WORLD_W) % n

static func _chunk_of(tk: int) -> int:
	var n := Defs.CHUNK_SIZE
	return chunk_key((tk % Defs.WORLD_W) / n, (tk / Defs.WORLD_W) / n)

## Change a tile (the world-change layer). Setting it back to the generated terrain drops the diff.
func set_tile(x: int, y: int, t: int) -> void:
	if y < 0 or y >= Defs.WORLD_H:
		return
	var tk := Defs.tkey(x, y)
	var ck := _chunk_of(tk)
	var base := base_tile(x, y)
	var was: int = _cache[ck][_local_index(tk)] if _cache.has(ck) else int(_diff.get(tk, base))
	edit_ver[ck] = int(edit_ver.get(ck, 0)) + 1
	if Defs.PASSABLE[was] != Defs.PASSABLE[t]:
		pass_ver += 1             # simfix4: Colony._gather_reach keys on it
	if (was == Defs.Terrain.WATER) != (t == Defs.Terrain.WATER):
		water_ver += 1            # navy-slow: Vehicles' ship path memo keys on it
	if t == base:
		_diff.erase(tk)
		if _diff_by_chunk.has(ck):
			_diff_by_chunk[ck].erase(tk)
	else:
		_diff[tk] = t
		if not _diff_by_chunk.has(ck):
			_diff_by_chunk[ck] = {}
		_diff_by_chunk[ck][tk] = true
	if _cache.has(ck):
		var c: PackedByteArray = _cache[ck]
		c[_local_index(tk)] = t
		_cache[ck] = c
	dirty_chunks[ck] = true
	map_dirty[ck] = true

func diff_count() -> int:
	return _diff.size()

## Diffs as [[tile key, terrain], ...] in a stable order (saves, state hash).
func diffs_to_array() -> Array:
	var out: Array = []
	for tk in _diff:
		out.append([tk, _diff[tk]])
	return out

func diffs_from_array(a: Array) -> void:
	load_ver += 1
	_diff.clear()
	_diff_by_chunk.clear()
	drop_chunks()
	for e in a:
		var tk := int(e[0])
		var ck := _chunk_of(tk)
		_diff[tk] = int(e[1])
		if not _diff_by_chunk.has(ck):
			_diff_by_chunk[ck] = {}
		_diff_by_chunk[ck][tk] = true

# --- Ore deposits (generated layer, read-only; see WorldGen.deposit_cell) ---------------------
const DEP_CACHE_MAX := 8192   # deposit cells; cleared wholesale when exceeded
const _DEP_NONE := [{}, {}]

## [deposit dict or {}, tile-key set] for a deposit cell; cached. ccx wraps.
func _dep_entry(ccx: int, ccy: int) -> Array:
	var c := Defs.DEPOSIT_CELL
	var cw := Defs.WORLD_W / c
	if ccy < 0 or ccy >= Defs.WORLD_H / c:
		return _DEP_NONE
	var k := ccy * cw + posmod(ccx, cw)
	var e = _dep_cache.get(k)
	if e == null:
		if _dep_cache.size() >= DEP_CACHE_MAX:
			_dep_cache.clear()
		var d: Dictionary = gen.deposit_cell(ccx, ccy)
		var keys := {}
		if not d.is_empty():
			for p in d.tiles:
				keys[Defs.tkey(p.x, p.y)] = true
		e = [d, keys]
		_dep_cache[k] = e
	return e

## Deposit kind on a tile (Defs.Deposit; NONE = 0). x wraps.
func deposit_at(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return Defs.Deposit.NONE
	var wx := posmod(x, Defs.WORLD_W)
	var e := _dep_entry(wx / Defs.DEPOSIT_CELL, y / Defs.DEPOSIT_CELL)
	if e[1].has(Defs.tkey(wx, y)):
		return int(e[0].kind)
	return Defs.Deposit.NONE

## Id of the deposit on a tile, or -1. x wraps.
func deposit_id_at(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return -1
	var wx := posmod(x, Defs.WORLD_W)
	var e := _dep_entry(wx / Defs.DEPOSIT_CELL, y / Defs.DEPOSIT_CELL)
	if e[1].has(Defs.tkey(wx, y)):
		return int(e[0].id)
	return -1

## The deposit with this id ({} if none). The dict is the cached one: read it, don't mutate it.
func deposit(id: int) -> Dictionary:
	var cw := Defs.WORLD_W / Defs.DEPOSIT_CELL
	if id < 0 or id >= cw * (Defs.WORLD_H / Defs.DEPOSIT_CELL):
		return {}
	return _dep_entry(id % cw, id / cw)[0]

## Deposits whose cell overlaps the tile rect (x may be negative or past WORLD_W; wraps).
## Each deposit once; order: cell rows top to bottom, cells west to east from the rect's x.
func deposits_in_rect(x: int, y: int, w: int, h: int) -> Array:
	var out: Array = []
	if w <= 0 or h <= 0:
		return out
	var c := Defs.DEPOSIT_CELL
	var cw := Defs.WORLD_W / c
	var cx0 := (x - posmod(x, c)) / c
	var cx1 := (x + w - 1 - posmod(x + w - 1, c)) / c
	if cx1 - cx0 >= cw:
		cx1 = cx0 + cw - 1
	var cy0 := maxi(0, (y - posmod(y, c)) / c)
	var cy1 := mini(Defs.WORLD_H / c - 1, (y + h - 1 - posmod(y + h - 1, c)) / c)
	for ccy in range(cy0, cy1 + 1):
		for ccx in range(cx0, cx1 + 1):
			var d: Dictionary = _dep_entry(ccx, ccy)[0]
			if not d.is_empty():
				out.append(d)
	return out
