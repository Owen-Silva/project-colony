extends RefCounted
## The sim's view of the planet: generated chunks, cached on demand, plus the world-change
## layer: player/colony edits (felled trees, mined rock, farmland, cleared footprints) are diffs
## over the generated terrain. A save stores seed + diffs; cached chunks have diffs applied.
## Building footprints also block movement through `blocked` (rebuilt from the colony on load).

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

const CACHE_MAX := 4096   # chunks (~4 MB); cleared wholesale when exceeded

var gen
var _cache := {}          # key (int) -> PackedByteArray of terrain ids
var gen_count := 0        # chunks generated (debug)
var last_gen_usec := 0    # time of the most recent generation (debug/bench)
var _diff := {}           # tile key -> terrain id (only where it differs from generation)
var _diff_by_chunk := {}  # chunk key -> {tile key: true}, to re-apply after a chunk regenerates
var blocked := {}         # tile key -> building id (footprints are impassable)
var pass_ver := 0         # simfix4 (derived): bumped by every edit that changes a tile's passability (none in play today)
var dirty_chunks := {}    # chunk key -> true when its tiles changed; the renderer drains it (view only)
var map_dirty := {}       # same, drained by the map view (view only)
var _dep_cache := {}      # deposit cell key -> [deposit dict or {}, {tile key: true}]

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
		var dk = _diff_by_chunk.get(k)
		if dk != null:
			for tk in dk:
				c[_local_index(tk)] = _diff[tk]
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
	return Defs.is_passable(tile(x, y)) and not blocked.has(Defs.tkey(x, y))

## Generated terrain ignoring diffs (cost: one noise sample; for rare edits only).
func base_tile(x: int, y: int) -> int:
	return gen.terrain_at(x, y)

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
	if Defs.PASSABLE[was] != Defs.PASSABLE[t]:
		pass_ver += 1             # simfix4: Colony._gather_reach keys on it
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
	_diff.clear()
	_diff_by_chunk.clear()
	_cache.clear()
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
