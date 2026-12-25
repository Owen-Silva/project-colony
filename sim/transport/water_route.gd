extends RefCounted
## Water routes for boats (v0.2.2 transport, lane v022-tr-water): the client-side sliced planner, the sim's
## validator, the route length, water-body labels and the player-facing reasons.
## Used as `const WaterRoute = preload("res://sim/transport/water_route.gd")`.
##
## Route = Array of Vector2i waypoints, x wrapped into [0, WORLD_W), first = origin berth tile, last = destination
## berth tile. Each leg a -> b is the 4-connected supercover raster of the straight segment (x takes the shorter way
## round the world, Defs.wrap_dx): every tile the segment passes through, one x or y step at a time (an exact corner
## steps x first), so a leg never squeezes between two diagonal land tiles. Every leg tile must be WATER
## (terrain_peek; a bridge deck is GRAVEL, so decks block). Route length (length_of) = sum over legs of
## ceil(sqrt(dx^2 + dy^2)) in tiles (integers only).
##
## Draught (deep_ok = the vessel may use deep water: true for a ship, false for a barge):
##   barge (deep_ok false): any WATER tile that is not deep. Deep = generated ocean whose continent value is below
##     WorldGen.OC_DEEP (the renderer's deep-water rule; gen 2 worlds only, gen 1 has no deep water).
##   ship (deep_ok true): any WATER tile (deep included) that lies inside some all-water 2x2 square (a channel at
##     least 2 tiles wide, whichever side of the tile it opens to). A 1-wide river never takes a ship.
##
## validate (the sim; pure, integers, the loaded chunk bytes else terrain_peek, so no chunk is generated; each tile
## read once, the ship test from a small memo of the tiles round the leg): R_TAMPERED (not 2..MAX_PTS
## Vector2i, x or y off the map, two equal points in a row), then R_FAR (length_of > max_len, no peek spent), then
## R_BLOCKED (a leg tile is not water; every tile checked before any draught test), then R_NODRAFT. It does not
## know the docks: the caller checks pts[0] / pts[-1] against its berths.
##
## component_of: water bodies labelled in 8x8 blocks (node = block + one 4-way water component inside it), flooded
## across block edges. A body of at most COMP_CAP nodes gets a canonical id (its smallest node key: the same id from
## any tile of it, any cache state); a bigger body (sea, long river system) gets BIG_BODY, so two different big bodies
## compare equal and the planner decides. -1 = not water. Two ports can be joined only if their ids are equal.
##
## Cache (client and sim share it; it only speeds things up, results never depend on it): one per world (weak
## reference, keyed by instance id). Block entries carry the chunk's world.edit_ver (bumped by every world.set_tile in
## that chunk) and the cache resets when world.load_ver moves (a load), so no hook in world.gd is needed. A block whose
## stamp moved is re-read; when its water tiles really changed, water_ver += 1 and every component record is dropped.
## A component record stamps every chunk its flood examined and is re-checked against those stamps on each lookup.
##
## Planner (client side): WaterRoute.new(world, from, to, deep_ok, max_len); step(budget_usec) -> bool (true when
## finished; at least one work unit per call, like CourierRoute.Job.step), or step_units(n). Fields: result (Array of
## Vector2i, empty on failure), reason (R_*), deck (true when a bridge deck is why: R_BLOCKED). Integers only, fixed
## tie-breaks: the result is the same however it is sliced, cold or warm cache. Phases, one work unit each step:
##   INIT   endpoints water / draught, straight-line length (R_NO_WATER / R_NODRAFT / R_FAR)
##   COMP   flood both endpoints' water bodies (one node per unit); different ids -> R_NO_WATER, or R_BLOCKED + deck
##          when a bridge deck tile touches both bodies
##   COARSE weighted A* (f = g + 5/4 h) over vessel nodes (8x8 block + 4-way component of vessel-usable tiles),
##          4-way block steps, nodes pruned when the Chebyshev lower bound from->block->to exceeds max_len, MAX_COARSE
##   RELAX  only after COARSE failed: the same search over all water: found -> R_NODRAFT, pruned/capped -> R_FAR,
##          else R_NO_WATER
##   FINE   weighted tile A* (10 straight, 14 diagonal, no corner cutting) inside the corridor = the coarse route's
##          blocks plus their 8 neighbours (always holds a path: coarse edges are real tile adjacencies)
##   SMOOTH string-pull: from each waypoint the farthest path tile whose leg (same raster as validate) stays on
##          vessel-usable water, found by doubling then bisection, legs at most MAX_LEG tiles (Chebyshev)
##   then length_of > max_len -> R_FAR, else R_NONE.
## Under step() a heavy unit (cold block reads, a ship label window, a flood's records, building or dropping a search,
## a path walk) works in pieces and stops between them once the budget is spent; the pieces are kept, so the next
## call carries on and the result is the same. FINE keeps g / parent / closed in packed arrays over the corridor.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

# --- the seam (sim/transport/API.md) -----------------------------------------------------------------------
const R_NONE := 0
const R_NO_WATER := 1      # no water connection
const R_FAR := 2           # longer than max_len
const R_BLOCKED := 3       # a leg crosses land or a bridge deck
const R_NODRAFT := 4       # deep water needed but not allowed, or a leg too shallow / narrow for a ship
const R_TAMPERED := 5      # waypoints malformed

const BARGE_RANGE := 400   # plan 2.2 (the caller passes max_len; these are for texts and tests)
const SHIP_RANGE := 3000

const WATER := Defs.Terrain.WATER
const B := 8                         # block side (tiles)
const BW := Defs.WORLD_W / B         # 2560 blocks round the world
const BH := Defs.WORLD_H / B         # 1280 block rows
const CS := Defs.CHUNK_SIZE
const C_LAND := 0                    # block tile classes
const C_WATER := 1
const C_DEEP := 2
const MAX_PTS := 1024                # waypoints per route (validate refuses more)
const MAX_LEG := 256                 # planner legs at most this many tiles (Chebyshev); validate takes any leg
const COMP_CAP := 1024               # nodes flooded before a body counts as BIG_BODY
const BIG_BODY := 1 << 30
const MAX_COARSE := 16384            # coarse nodes popped per search (each of COARSE and RELAX)
const BLK_MAX := 65536               # cached blocks per world before the cache is cleared wholesale
const STEP_S := 10                   # fine A* step costs
const STEP_D := 14
const BSTEP := B * STEP_S            # coarse cost of one block step
const F_MAX := (1 << 18) - 1         # heap priority fields: f 18 bits, h 17 bits, key 28 bits
const H_MAX := (1 << 17) - 1

const SIDE_X := [1, -1, 0, 0]        # east, west, south, north
const SIDE_Y := [0, 0, 1, -1]
const EDGE_A := [[7, 15, 23, 31, 39, 47, 55, 63], [0, 8, 16, 24, 32, 40, 48, 56],
	[56, 57, 58, 59, 60, 61, 62, 63], [0, 1, 2, 3, 4, 5, 6, 7]]
const EDGE_B := [[0, 8, 16, 24, 32, 40, 48, 56], [7, 15, 23, 31, 39, 47, 55, 63],
	[0, 1, 2, 3, 4, 5, 6, 7], [56, 57, 58, 59, 60, 61, 62, 63]]
const DIR_X := [1, 0, -1, 0, 1, -1, -1, 1]     # 4 straight, then 4 diagonal
const DIR_Y := [0, 1, 0, -1, 1, 1, -1, -1]

const PH_INIT := 0
const PH_COMP := 1
const PH_COARSE := 2
const PH_RELAX := 3
const PH_FINE := 4
const PH_SMOOTH := 5

## Debug / UI only (never read by the sim): terrain_peek calls of the last validate(), its first bad tile, and
## whether that tile is a bridge deck (R_BLOCKED from a bridge: pass it to reason_text).
static var last_peeks := 0
static var last_bad := Vector2i(-1, -1)
static var last_deck := false

static var _caches := {}             # world instance id -> [WeakRef, Cache]

# --- planner state ------------------------------------------------------------------------------------------
var result: Array = []
var reason := R_NONE
var deck := false
var done := false
var units := 0                       # work units run (debug)
var cpops := 0                       # coarse nodes popped, both searches (debug)
var fpops := 0                       # fine tiles expanded (debug)

var _w
var _c                               # Cache
var _from := Vector2i.ZERO
var _to := Vector2i.ZERO
var _deep_ok := false
var _max := 0
var _phase := PH_INIT
var _E := {}                         # block key -> cache entry (snapshot for this plan)
var _sl := {}                        # block key -> [ship labels, n] (ship vessels)
var _fl = null                       # running Flood
var _ida := -1
var _idb := -1
var _h := PackedInt64Array()         # binary heap (coarse, then fine)
var _g := {}
var _par := {}
var _closed := {}
var _goal := 0
var _start := 0
var _pruned := false
var _cpath := PackedInt32Array()     # coarse route nodes
var _path := PackedInt32Array()      # fine route tiles (keys), from -> to
var _sa := 0                         # smoothing: anchor index, known good, known bad (-1), stride
var _slo := 0
var _shi := -1
var _sst := 2
var _dl := 0                         # step()'s deadline (usec), 0 = none


func _init(world, from: Vector2i, to: Vector2i, deep_ok: bool, max_len: int) -> void:
	_w = world
	_from = Vector2i(Defs.wrap_x(from.x), from.y)
	_to = Vector2i(Defs.wrap_x(to.x), to.y)
	_deep_ok = deep_ok
	_max = max_len

## Plan to the end in one call (tests, tools).
static func plan(world, from: Vector2i, to: Vector2i, deep_ok: bool, max_len: int):
	var p = load("res://sim/transport/water_route.gd").new(world, from, to, deep_ok, max_len)
	while not p.step(1 << 40):
		pass
	return p

## Runs work units until budget_usec has passed (at least one). True when finished. Heavy units (a cold block read,
## a ship label window, a path walk, a corridor build, dropping a big search) stop between their pieces once the
## budget is spent and carry on next call: every piece is cached or kept, so the result never depends on where a
## slice ends; a slice overruns the budget by at most one piece.
func step(budget: int) -> bool:
	if done:
		return true
	var t0 := Time.get_ticks_usec()
	_dl = t0 + budget
	while not done:
		_unit()
		if Time.get_ticks_usec() - t0 >= budget:
			break
	_dl = 0
	return done

## The running step()'s budget is spent (never inside step_units / plan: no deadline there).
func _over() -> bool:
	return _dl != 0 and Time.get_ticks_usec() >= _dl

## Runs at most n work units (at least one). True when finished.
func step_units(n: int) -> bool:
	var k := 0
	while not done:
		_unit()
		k += 1
		if k >= n:
			break
	return done

# --- the seam: static functions ------------------------------------------------------------------------------

static func validate(world, pts: Array, deep_ok: bool, max_len: int) -> int:
	last_peeks = 0
	last_bad = Vector2i(-1, -1)
	last_deck = false
	var n := pts.size()
	if n < 2 or n > MAX_PTS:
		return R_TAMPERED
	for i: int in n:
		var p = pts[i]
		if typeof(p) != TYPE_VECTOR2I:
			return R_TAMPERED
		if p.x < 0 or p.x >= Defs.WORLD_W or p.y < 0 or p.y >= Defs.WORLD_H:
			return R_TAMPERED
		if i > 0 and p == pts[i - 1]:
			return R_TAMPERED
	if length_of(world, pts) > max_len:
		return R_FAR
	# Terrain reads are terrain_peek's own: the loaded chunk's bytes when world._cache holds the chunk (the last
	# chunk is kept, legs walk through one chunk for many tiles), else world.terrain_peek (edits, then generation).
	var cc = world.get("_cache")
	if not (cc is Dictionary):
		cc = {}
	var W := Defs.WORLD_W
	var ck := -1
	var cb = null
	# pass 1: every leg tile is water, in route order (blocked before any draught test). The leg raster is walked in
	# place (the same steps as _raster). A tile met twice reads the same, so the first bad tile is the same.
	var total := 1
	for i: int in range(1, n):
		var a: Vector2i = pts[i - 1]
		var b: Vector2i = pts[i]
		total += absi(Defs.wrap_dx(b.x, a.x)) + absi(b.y - a.y)
	var all := PackedInt32Array()
	all.resize(total)
	var m := 0
	for i: int in range(1, n):
		var a: Vector2i = pts[i - 1]
		var b: Vector2i = pts[i]
		var dx := Defs.wrap_dx(b.x, a.x)
		var dy := b.y - a.y
		var sx := 1 if dx >= 0 else -1
		var sy := 1 if dy >= 0 else -1
		var nx := absi(dx)
		var ny := absi(dy)
		var x := a.x
		var y := a.y
		var ix := 0
		var iy := 0
		var emit := i == 1
		while true:
			if emit:
				var wx := posmod(x, W)
				var k2 := (y / CS) * Defs.WORLD_WIDTH_CHUNKS + wx / CS
				if k2 != ck:
					ck = k2
					cb = cc.get(k2)
				var t: int
				if cb != null:
					t = cb[(y % CS) * CS + (wx % CS)]
				else:
					t = world.terrain_peek(wx, y)
				last_peeks += 1
				if t != WATER:
					last_bad = Vector2i(wx, y)
					last_deck = is_deck(world, wx, y)
					return R_BLOCKED
				all[m] = y * W + wx
				m += 1
			emit = true
			if ix >= nx and iy >= ny:
				break
			if ix < nx and (iy >= ny or (2 * ix + 1) * ny <= (2 * iy + 1) * nx):
				ix += 1
				x += sx
			else:
				iy += 1
				y += sy
	# pass 2: draught
	if not deep_ok:
		if world.gen_ver >= 2:
			for k: int in all:
				var x := k % W
				var y := k / W
				if world.gen.cont_c(x, y) < WorldGen.OC_DEEP:
					last_bad = Vector2i(x, y)
					return R_NODRAFT
		return R_NONE
	# ship: some all-water 2x2 square holds each tile. A 32x32 direct-mapped memo (slot = low 5 bits of y and x, the
	# full tile key kept to check) remembers the window round the walk; the route's own tiles (water, pass 1) go in
	# as they come; the square that held the last tile is tried first. A memo miss only costs a peek: same answers.
	var mk := PackedInt32Array()
	mk.resize(1024)
	mk.fill(-1)
	var mv := PackedByteArray()
	mv.resize(1024)
	var sql := 0
	for idx: int in m:
		var k: int = all[idx]
		for j: int in range(maxi(idx - 1, 0), mini(idx + 2, m)):
			var kj: int = all[j]
			var sj := (((kj / W) & 31) << 5) | ((kj % W) & 31)
			mk[sj] = kj
			mv[sj] = 1
		var x := k % W
		var y := k / W
		var clear := false
		for q: int in 4:
			var sq := (q + sql) & 3
			var ox := x - 1 + (sq & 1)
			var oy := y - 1 + (sq >> 1)
			var ok := true
			for t4: int in 4:
				var ty := oy + (t4 >> 1)
				if ty < 0 or ty >= Defs.WORLD_H:
					ok = false
					break
				var wx := posmod(ox + (t4 & 1), W)
				var tk := ty * W + wx
				var sl := ((ty & 31) << 5) | (wx & 31)
				var v: int
				if mk[sl] == tk:
					v = mv[sl]
				else:
					var k2 := (ty / CS) * Defs.WORLD_WIDTH_CHUNKS + wx / CS
					if k2 != ck:
						ck = k2
						cb = cc.get(k2)
					var t: int
					if cb != null:
						t = cb[(ty % CS) * CS + (wx % CS)]
					else:
						t = world.terrain_peek(wx, ty)
					last_peeks += 1
					v = 1 if t == WATER else 0
					mk[sl] = tk
					mv[sl] = v
				if v == 0:
					ok = false
					break
			if ok:
				sql = sq
				clear = true
				break
		if not clear:
			last_bad = Vector2i(x, y)
			return R_NODRAFT
	return R_NONE

## A ship's validate, leg by leg, with the answers kept: a leg's answer hangs on the tiles on it and right beside it, so
## it holds until a tile of the map chunks there is edited (World.edit_ver). One tile turned to land or back makes only
## the legs near it be read again, not every route of the fleet. The code is always validate's own; last_* are not set.
class LegMemo:
	extends RefCounted
	const KEEP := 16384                  # legs kept, then it starts afresh
	const NEAR := 3                      # tiles round a leg that count as beside it (the raster strays 1, the 2x2 square 1)
	var wid := 0                         # the world the legs are in, and its load_ver
	var lv := -1
	var legs := {}                       # Vector4i leg -> [code, chunk keys, their edit_ver sum, water_ver it was last found good at]

	func ask(world, pts: Array, max_len: int) -> int:
		var n := pts.size()
		if n < 2 or n > MAX_PTS:
			return R_TAMPERED
		for i: int in n:
			var p = pts[i]
			if typeof(p) != TYPE_VECTOR2I or p.x < 0 or p.x >= Defs.WORLD_W or p.y < 0 or p.y >= Defs.WORLD_H \
					or (i > 0 and p == pts[i - 1]):
				return R_TAMPERED
		if length_of(world, pts) > max_len:
			return R_FAR
		if wid != world.get_instance_id() or lv != int(world.load_ver) or legs.size() >= KEEP:
			wid = world.get_instance_id()
			lv = int(world.load_ver)
			legs.clear()
		var out := R_NONE
		for i: int in range(1, n):
			var c := _leg(world, pts[i - 1], pts[i])
			if c == R_BLOCKED:           # validate looks for land on the whole route before any draught
				return c
			if c != R_NONE:
				out = c
		return out

	func _leg(world, a: Vector2i, b: Vector2i) -> int:
		var key := Vector4i(a.x, a.y, b.x, b.y)
		var wv := int(world.water_ver)
		var e = legs.get(key)
		if e == null:
			e = [R_NONE, _chunks(a, b), -1, -1]
			legs[key] = e
		elif e[3] == wv:
			return e[0]
		var sum := 0
		for ck: int in e[1]:
			sum += int(world.edit_ver.get(ck, 0))
		if e[2] != sum:                      # each count only grows: the same sum = no edit there
			e[0] = validate(world, [a, b], true, 1 << 30)
			e[2] = sum
		e[3] = wv
		return e[0]

	## Every chunk with a tile on the leg or NEAR it, the leg taken in pieces of one chunk's length.
	static func _chunks(a: Vector2i, b: Vector2i) -> PackedInt32Array:
		var dx := Defs.wrap_dx(b.x, a.x)
		var dy := b.y - a.y
		var n := maxi(maxi(absi(dx), absi(dy)), 1)
		var got := {}
		var t := 0
		while t < n:
			var u := mini(t + CS, n)
			var x0 := a.x + Defs.WORLD_W + dx * t / n   # never below 0: a leg over the seam goes left of tile 0
			var x1 := a.x + Defs.WORLD_W + dx * u / n
			var y0 := a.y + dy * t / n
			var y1 := a.y + dy * u / n
			for cy: int in range(maxi(mini(y0, y1) - NEAR, 0) / CS, mini(maxi(y0, y1) + NEAR, Defs.WORLD_H - 1) / CS + 1):
				for cx: int in range((mini(x0, x1) - NEAR) / CS, (maxi(x0, x1) + NEAR) / CS + 1):
					got[cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)] = true
			t = u
		return PackedInt32Array(got.keys())

## Route length in tiles: sum over legs of ceil(sqrt(dx^2 + dy^2)), dx the wrapped (shorter) way. -1 when malformed.
static func length_of(_world, pts: Array) -> int:
	var s := 0
	for i: int in range(1, pts.size()):
		var a = pts[i - 1]
		var b = pts[i]
		if typeof(a) != TYPE_VECTOR2I or typeof(b) != TYPE_VECTOR2I:
			return -1
		var dx := Defs.wrap_dx(b.x, a.x)
		var dy: int = b.y - a.y
		s += isqrt_ceil(dx * dx + dy * dy)
	return s

## Water body id of a tile (see the header): -1 = not water, BIG_BODY = a body bigger than COMP_CAP nodes.
static func component_of(world, tile: Vector2i) -> int:
	if tile.y < 0 or tile.y >= Defs.WORLD_H:
		return -1
	var c = _cache_of(world)
	var x := Defs.wrap_x(tile.x)
	var bk := (tile.y >> 3) * BW + (x >> 3)
	var e: Array = c.block(world, bk)
	var l: int = e[1][(tile.y & 7) * B + (x & 7)]
	if l == 0:
		return -1
	var nk := bk * 64 + l
	var r: int = c.lookup(world, nk)
	if r != -1:
		return r
	var f := Flood.new(c, world, nk)
	while not f.unit():
		pass
	return f.id

static func reason_text(code: int, deep_ok: bool, max_len: int, on_deck: bool = false) -> String:
	var kind := "ship" if deep_ok else "barge"
	match code:
		R_NONE:
			return ""
		R_NO_WATER:
			return "No water between these docks"
		R_FAR:
			if deep_ok:
				return "Water route too long for a ship (limit %d): try a land route" % max_len
			return "Water route too long for a barge (limit %d): try a harbour or a land route" % max_len
		R_BLOCKED:
			if on_deck:
				return "Route blocked (a bridge crosses the river here)"
			return "Route blocked (land in the way): plan the route again"
		R_NODRAFT:
			if deep_ok:
				return "Too narrow for a ship (it needs water 2 tiles wide): try a barge"
			return "Deep water on the way: barges keep to rivers, lakes and shallows; try a harbour"
		R_TAMPERED:
			return "Route not valid: plan the %s route again" % kind
	return "Route not valid"

# --- helpers (also used by tests and tools) ------------------------------------------------------------------

## ceil(sqrt(v)) exactly, integers only (the float root is only a first guess).
static func isqrt_ceil(v: int) -> int:
	if v <= 0:
		return 0
	var r := int(sqrt(float(v)))
	while r * r > v:
		r -= 1
	while (r + 1) * (r + 1) <= v:
		r += 1
	if r * r < v:
		r += 1
	return r

## Tile keys of a leg (see the header): 4-connected supercover from a to b, x wrapped, exact corners step x first.
static func _raster(ax: int, ay: int, bx: int, by: int) -> PackedInt32Array:
	var dx := Defs.wrap_dx(bx, ax)
	var dy := by - ay
	var sx := 1 if dx >= 0 else -1
	var sy := 1 if dy >= 0 else -1
	var nx := absi(dx)
	var ny := absi(dy)
	var out := PackedInt32Array()
	out.resize(nx + ny + 1)
	var x := ax
	var y := ay
	var ix := 0
	var iy := 0
	out[0] = y * Defs.WORLD_W + posmod(x, Defs.WORLD_W)
	var k := 1
	while ix < nx or iy < ny:
		if ix < nx and (iy >= ny or (2 * ix + 1) * ny <= (2 * iy + 1) * nx):
			ix += 1
			x += sx
		else:
			iy += 1
			y += sy
		out[k] = y * Defs.WORLD_W + posmod(x, Defs.WORLD_W)
		k += 1
	return out

## Tiles of a whole route (each tile once per leg join), for tests and the vessel lane's drawing.
static func tiles_of(pts: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i: int in range(1, pts.size()):
		var a: Vector2i = pts[i - 1]
		var b: Vector2i = pts[i]
		var ks := _raster(a.x, a.y, b.x, b.y)
		if i > 1:
			ks = ks.slice(1)
		out.append_array(ks)
	return out

## Bridge deck at a tile: World.is_deck (v0.2.2 bridges: the one deck predicate; world.decks = tile key -> level).
static func is_deck(world, x: int, y: int) -> bool:
	return world.is_deck(x, y)

static func is_deep(world, x: int, y: int) -> bool:
	return world.gen_ver >= 2 and world.gen.cont_c(Defs.wrap_x(x), y) < WorldGen.OC_DEEP

## Drop a world's water cache (tests: cold runs).
static func clear_cache(world) -> void:
	_caches.erase(world.get_instance_id())

## The world's cache (created on first use; reset when the world was loaded since).
static func _cache_of(world) -> Cache:
	var id: int = world.get_instance_id()
	var a = _caches.get(id)
	var c: Cache = null
	if a != null and a[0].get_ref() == world:
		c = a[1]
	else:
		for k in _caches.keys():
			if _caches[k][0].get_ref() == null:
				_caches.erase(k)
		c = Cache.new()
		_caches[id] = [weakref(world), c]
	if c.load_ver != int(world.load_ver):
		c.reset(int(world.load_ver))
	return c

## Neighbour block key on side s (SIDE_X/Y), -1 off the map (y). x wraps.
static func _nb(bk: int, s: int) -> int:
	var by: int = bk / BW + SIDE_Y[s]
	if by < 0 or by >= BH:
		return -1
	return by * BW + posmod(bk % BW + SIDE_X[s], BW)

## Chebyshev distance from a tile to the nearest tile of a block (x wrapped).
static func _cheb_blk(t: Vector2i, bk: int) -> int:
	var x0 := (bk % BW) * B
	var y0 := (bk / BW) * B
	var dx := Defs.wrap_dx(t.x, x0 + 4)      # from the block's column x0 + 4: it spans 4 columns left, 3 right
	var ax := maxi(0, absi(dx) - (4 if dx < 0 else 3))
	var ay := 0
	if t.y < y0:
		ay = y0 - t.y
	elif t.y > y0 + B - 1:
		ay = t.y - (y0 + B - 1)
	return maxi(ax, ay)


# --- the per-world cache ---------------------------------------------------------------------------------------
class Cache:
	extends RefCounted
	var load_ver := -1
	var water_ver := 0          # += 1 whenever a re-read block's water tiles really changed
	var blk := {}               # block key -> [classes, water labels, n, barge labels, n, chunk edit_ver, water tiles]
	var node_flood := {}        # water node key (block * 64 + label) -> flood id
	var floods := {}            # flood id -> [component id, {chunk key: edit_ver}]
	var next_flood := 1

	func reset(lv: int) -> void:
		load_ver = lv
		blk = {}
		node_flood = {}
		floods = {}
		water_ver += 1

	func _drop_comps() -> void:
		node_flood = {}
		floods = {}
		water_ver += 1

	## The block's entry, re-read when its chunk was edited since (stamp = world.edit_ver of the chunk).
	func block(world, bk: int) -> Array:
		var ck := _ck(bk)
		var v: int = int(world.edit_ver.get(ck, 0))
		var e = blk.get(bk)
		if e != null:
			if e[5] == v:
				return e
			var cls2: PackedByteArray = _classify(world, bk)
			if cls2 == e[0]:
				e[5] = v
				return e
			_drop_comps()
			e = _make(cls2, v)
			blk[bk] = e
			return e
		if blk.size() >= BLK_MAX:
			blk = {}
			_drop_comps()
		e = _make(_classify(world, bk), v)
		blk[bk] = e
		return e

	## The block is cached and its chunk not edited since (block() would not re-read it).
	func fresh(world, bk: int) -> bool:
		var e = blk.get(bk)
		return e != null and e[5] == int(world.edit_ver.get(_ck(bk), 0))

	static func _ck(bk: int) -> int:
		var x0 := (bk % BW) * B
		var y0 := (bk / BW) * B
		return (y0 / CS) * Defs.WORLD_WIDTH_CHUNKS + x0 / CS

	## Classes of an 8x8 block (C_LAND / C_WATER / C_DEEP), from the cached chunk bytes when loaded, else terrain_peek
	## (the same values; never generates a chunk).
	static func _classify(world, bk: int) -> PackedByteArray:
		var out := PackedByteArray()
		out.resize(64)
		var x0 := (bk % BW) * B
		var y0 := (bk / BW) * B
		var ck: int = (y0 / CS) * Defs.WORLD_WIDTH_CHUNKS + x0 / CS
		var c = world._cache.get(ck)
		var gen2: bool = world.gen_ver >= 2
		var n00 := 0
		var n10 := 0
		var n01 := 0
		var n11 := 0
		if gen2:
			var i := x0 >> 6
			var j := y0 >> 6
			n00 = world.gen._onode_m(i, j)
			n10 = world.gen._onode_m(i + 1, j)
			n01 = world.gen._onode_m(i, j + 1)
			n11 = world.gen._onode_m(i + 1, j + 1)
			gen2 = mini(mini(n00, n10), mini(n01, n11)) < WorldGen.OC_DEEP
		var cb := (y0 % CS) * CS + x0 % CS      # a block never straddles a chunk (B divides CS)
		for i: int in 64:
			var t: int
			if c != null:
				t = c[cb + (i >> 3) * CS + (i & 7)]
			else:
				t = world.terrain_peek(x0 + (i & 7), y0 + (i >> 3))
			if t == WATER:
				if gen2 and WorldGen._oc(n00, n10, n01, n11, (x0 + (i & 7)) & 63, (y0 + (i >> 3)) & 63) \
						< WorldGen.OC_DEEP:
					out[i] = C_DEEP
				else:
					out[i] = C_WATER
		return out

	## Entry = [classes, water labels, n, barge labels, n, chunk edit_ver, water tiles]. All-land / all-water blocks
	## (most of them) skip the labelling: one label everywhere or none, the same as _label_rows would give.
	static func _make(cls: PackedByteArray, v: int) -> Array:
		var nl := cls.count(C_LAND)
		var nd := cls.count(C_DEEP)
		var lw: Array
		var lb: Array
		if nl == 64:
			lw = _flat(0)
			lb = lw
		else:
			lw = _flat(1) if nl == 0 else _lab_of(cls, 0)
			if nl + nd == 64:
				lb = _flat(0)
			elif nl == 0 and nd == 0:
				lb = lw
			else:
				lb = _lab_of(cls, 1)
		return [cls, lw[0], lw[1], lb[0], lb[1], v, 64 - nl]

	## [labels, n] of a block with no usable tile (v 0) or every tile usable (v 1: one component, label 1).
	static func _flat(v: int) -> Array:
		var lab := PackedByteArray()
		lab.resize(64)
		if v != 0:
			lab.fill(1)
		return [lab, v]

	## mode 0: all water; mode 1: barge water (not deep).
	static func _lab_of(cls: PackedByteArray, mode: int) -> Array:
		var okr := PackedInt32Array()
		okr.resize(8)
		for y: int in 8:
			var m := 0
			var i := y * 8
			for x: int in 8:
				var c := cls[i + x]
				if c == C_WATER or (mode == 0 and c == C_DEEP):
					m |= 1 << x
			okr[y] = m
		return _label_rows(okr)

	## 4-way labels [labels, n] of the usable cells (okr[y] bit x = cell (x, y) usable), numbered 1..n in scan order
	## of each component's first cell (as round 1's cell-by-cell flood). A component is filled a whole row at a time:
	## down and up sweeps until nothing grows.
	static func _label_rows(okr: PackedInt32Array) -> Array:
		var any := 0
		var all := 255
		for y: int in 8:
			any |= okr[y]
			all &= okr[y]
		if any == 0:
			return _flat(0)
		if all == 255:
			return _flat(1)
		var lab := PackedByteArray()
		lab.resize(64)
		var rem := okr.duplicate()      # usable cells not labelled yet
		var c := PackedInt32Array()
		c.resize(8)
		var n := 0
		for y0: int in 8:
			while rem[y0] != 0:
				n += 1
				c.fill(0)
				var s := rem[y0]
				c[y0] = s & -s              # the first unlabelled cell in scan order (no rem cell above row y0)
				var grow := true
				while grow:
					grow = false
					for y: int in range(y0, 8):
						var v := c[y]
						var m := rem[y]
						var g := v
						if y > y0:
							g |= c[y - 1]
						if y < 7:
							g |= c[y + 1]
						g &= m
						while true:
							var g2 := (g | (g << 1) | (g >> 1)) & m
							if g2 == g:
								break
							g = g2
						if g != v:
							c[y] = g
							grow = true
					for y: int in range(6, y0 - 1, -1):
						var v := c[y]
						var m := rem[y]
						var g := v | c[y + 1]
						if y > y0:
							g |= c[y - 1]
						g &= m
						while true:
							var g2 := (g | (g << 1) | (g >> 1)) & m
							if g2 == g:
								break
							g = g2
						if g != v:
							c[y] = g
							grow = true
				for y: int in range(y0, 8):
					var m := c[y]
					if m == 0:
						continue
					rem[y] &= ~m
					var i := y * 8
					for x: int in 8:
						if (m >> x) & 1:
							lab[i + x] = n
		return [lab, n]

	## The component id recorded for a water node, -1 when none or stale. Re-reads every block of a chunk whose
	## stamp moved; a real water change drops all records.
	func lookup(world, nk: int) -> int:
		var fid = node_flood.get(nk)
		if fid == null:
			return -1
		var rec = floods.get(fid)
		if rec == null:
			return -1
		var st: Dictionary = rec[1]
		var wv := water_ver
		for ck: int in st.keys():
			var v: int = int(world.edit_ver.get(ck, 0))
			if v == st[ck]:
				continue
			var cx: int = ck % Defs.WORLD_WIDTH_CHUNKS
			var cy: int = ck / Defs.WORLD_WIDTH_CHUNKS
			for by: int in range(cy * (CS / B), (cy + 1) * (CS / B)):
				for bx: int in range(cx * (CS / B), (cx + 1) * (CS / B)):
					var bk := by * BW + bx
					if blk.has(bk):
						block(world, bk)
			if water_ver != wv:
				return -1
			st[ck] = v
		return int(rec[0])


# --- a resumable component flood -------------------------------------------------------------------------------
class Flood:
	extends RefCounted
	const REC := 256            # node records written per unit once the flood is done
	var c
	var w
	var id := -1
	var fin := false
	var q := PackedInt32Array()  # every node seen, in the order seen
	var qi := 0
	var seen := {}
	var stamps := {}
	var wv := 0
	var mn := 0                 # smallest node key seen
	var ri := -1                # recording: next q index to record (-1 = still flooding)
	var fid := 0
	var dl := 0                 # the planner's step() deadline (0 = none): recording stops early once passed

	func _init(cache, world, nk: int) -> void:
		c = cache
		w = world
		q.append(nk)
		seen[nk] = true
		mn = nk
		wv = cache.water_ver
		_stamp(nk / 64)

	func _stamp(bk: int) -> void:
		var ck: int = ((bk / BW) * B / CS) * Defs.WORLD_WIDTH_CHUNKS + (bk % BW) * B / CS
		if not stamps.has(ck):
			stamps[ck] = int(w.edit_ver.get(ck, 0))

	## One node (or one batch of records once done). True when finished (id set, record stored).
	func unit() -> bool:
		if fin:
			return true
		if ri >= 0:
			_record()
			return fin
		if qi >= q.size() or seen.size() > COMP_CAP:
			_finish()
			return fin
		var nk: int = q[qi]
		qi += 1
		var bk := nk / 64
		var l := nk % 64
		var e: Array = c.block(w, bk)
		var la: PackedByteArray = e[1]
		for s: int in 4:
			var nb := _nb_key(bk, s)
			if nb < 0:
				continue
			var ea: Array = c.block(w, nb)
			_stamp(nb)
			var lb: PackedByteArray = ea[1]
			var ea_s: Array = EDGE_A[s]
			var eb_s: Array = EDGE_B[s]
			for r: int in 8:
				if la[ea_s[r]] != l:
					continue
				var m: int = lb[eb_s[r]]
				if m == 0:
					continue
				var k2 := nb * 64 + m
				if not seen.has(k2):
					seen[k2] = true
					q.append(k2)
					if k2 < mn:
						mn = k2
		return false

	## Blocks the next unit reads (empty when it reads none): a caller may read them first, one at a time.
	func next_blocks() -> PackedInt32Array:
		var out := PackedInt32Array()
		if fin or ri >= 0 or qi >= q.size() or seen.size() > COMP_CAP:
			return out
		var bk: int = q[qi] / 64
		out.append(bk)
		for s: int in 4:
			var nb := _nb_key(bk, s)
			if nb >= 0:
				out.append(nb)
		return out

	static func _nb_key(bk: int, s: int) -> int:
		var by: int = bk / BW + SIDE_Y[s]
		if by < 0 or by >= BH:
			return -1
		return by * BW + posmod(bk % BW + SIDE_X[s], BW)

	func _finish() -> void:
		id = BIG_BODY if seen.size() > COMP_CAP else mn
		if c.water_ver != wv:
			fin = true
			return              # the water changed under the flood: answer stands, nothing recorded
		fid = c.next_flood
		c.next_flood += 1
		c.floods[fid] = [id, stamps]
		ri = 0
		_record()

	## Records the next REC nodes (q holds exactly the nodes seen). When the water changes part way, the change
	## dropped every record (node_flood and floods are new), so the rest is not written.
	func _record() -> void:
		if c.water_ver != wv:
			fin = true
			return
		var e := mini(ri + REC, q.size())
		var nf: Dictionary = c.node_flood
		var i := ri
		while i < e:
			var e2 := mini(i + 32, e)
			for j: int in range(i, e2):
				nf[q[j]] = fid
			i = e2
			if dl != 0 and i < e and Time.get_ticks_usec() >= dl:
				break                   # step()'s budget is spent: the rest of this batch next unit
		ri = i
		if ri >= q.size():
			fin = true


# --- planner work units ------------------------------------------------------------------------------------------

func _unit() -> void:
	units += 1
	match _phase:
		PH_INIT:
			_init_unit()
		PH_COMP:
			_comp_unit()
		PH_COARSE, PH_RELAX:
			_coarse_unit()
		PH_FINE:
			_fine_unit()
		PH_SMOOTH:
			_smooth_unit()

func _fail(r: int) -> void:
	reason = r
	result = []
	done = true

func _ent(bk: int) -> Array:
	var e = _E.get(bk)
	if e == null:
		e = _c.block(_w, bk)
		_E[bk] = e
	return e

## Class of a tile (C_*); off the map = land.
func _cls(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return C_LAND
	var wx := posmod(x, Defs.WORLD_W)
	var e := _ent((y >> 3) * BW + (wx >> 3))
	return e[0][(y & 7) * B + (wx & 7)]

## Labels of the tiles a vessel may use in a block. mode 0 = the vessel (barge / ship), 1 = any water (RELAX).
func _vlab(bk: int, mode: int) -> PackedByteArray:
	if mode == 1:
		return _ent(bk)[1]
	if not _deep_ok:
		return _ent(bk)[3]
	var s = _sl.get(bk)
	if s == null:
		s = _ship_lab(bk)
		_sl[bk] = s
	return s[0]

## One piece of the work _vlab(bk, mode) needs (a block read, or the ship label window once its blocks are read).
## False when nothing is left (the labels are ready).
func _need_vlab(bk: int, mode: int) -> bool:
	if mode == 1 or not _deep_ok:
		if _E.has(bk):
			return false
		_ent(bk)
		return true
	if _sl.has(bk):
		return false
	if not _E.has(bk):
		_ent(bk)
		return true
	if _E[bk][6] != 0:                     # an all-land block needs no window (_ship_lab)
		var bx := bk % BW
		var by := bk / BW
		for oy: int in range(-1, 2):
			var y := by + oy
			if y < 0 or y >= BH:
				continue
			for ox: int in range(-1, 2):
				var nb := y * BW + posmod(bx + ox, BW)
				if not _E.has(nb):
					_ent(nb)
					return true
	_sl[bk] = _ship_lab(bk)
	return true

## Under step(): makes _vlab(bk, mode) ready piece by piece. True when the budget ran out first (the caller returns
## and its unit runs again next call; the pieces done are kept).
func _warm(bk: int, mode: int) -> bool:
	if _dl == 0:
		return false
	while _need_vlab(bk, mode):
		if _over():
			return true
	return false

## Ship labels of a block: water tiles inside an all-water 2x2 square (a 10x10 window with a 1-tile apron, read from
## the 3x3 blocks round it; off the map = land).
func _ship_lab(bk: int) -> Array:
	if _ent(bk)[6] == 0:
		return Cache._flat(0)
	var bx := bk % BW
	var by := bk / BW
	var cl := []
	var cw := PackedInt32Array([0, 0, 0])      # water tiles of the middle column's blocks
	var full := true
	for oy: int in range(-1, 2):
		var y := by + oy
		for ox: int in range(-1, 2):
			if y < 0 or y >= BH:
				cl.append(null)
				full = false
				continue
			var e := _ent(y * BW + posmod(bx + ox, BW))
			if e[6] != 64:
				full = false
			if ox == 0:
				cw[oy + 1] = e[6]
			cl.append(e[0])
	if full:
		return Cache._flat(1)
	# window rows as 10-bit masks (bit xx = window column xx is water), then sq[oy] bit ox = the 2x2 square with its
	# top-left at (ox, oy) is all water, and a cell is usable when one of the four squares holding it is
	var sq := PackedInt32Array()
	sq.resize(9)
	var prev := 0
	for yy: int in 10:
		var r := 0 if yy == 0 else (2 if yy == 9 else 1)
		var ly := ((yy + 7) & 7) * B
		var m := 0
		var a = cl[r * 3]
		if a != null and a[ly + 7] != C_LAND:
			m = 1
		a = cl[r * 3 + 1]
		if a != null:
			var wn: int = cw[r]
			if wn == 64:
				m |= 0x1FE
			elif wn != 0:
				for x: int in 8:
					if a[ly + x] != C_LAND:
						m |= 2 << x
		a = cl[r * 3 + 2]
		if a != null and a[ly] != C_LAND:
			m |= 512
		var hp := m & (m >> 1)
		if yy > 0:
			sq[yy - 1] = prev & hp
		prev = hp
	var okr := PackedInt32Array()
	okr.resize(8)
	for y: int in 8:
		var tt := sq[y] | sq[y + 1]
		okr[y] = ((tt | (tt << 1)) >> 1) & 255
	return Cache._label_rows(okr)

## The vessel may use this tile (no corridor test).
func _vok(x: int, y: int) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	var wx := posmod(x, Defs.WORLD_W)
	return _vlab((y >> 3) * BW + (wx >> 3), 0)[(y & 7) * B + (wx & 7)] != 0

static func _bk_of(t: Vector2i) -> int:
	return (t.y >> 3) * BW + (t.x >> 3)

func _node(t: Vector2i, mode: int) -> int:
	var bk := _bk_of(t)
	var l: int = _vlab(bk, mode)[(t.y & 7) * B + (t.x & 7)]
	return bk * 64 + l if l != 0 else -1

func _init_unit() -> void:
	if _c == null:
		_c = _cache_of(_w)
	if _from.y < 0 or _from.y >= Defs.WORLD_H or _to.y < 0 or _to.y >= Defs.WORLD_H or _from == _to:
		_fail(R_TAMPERED)
		return
	if _warm(_bk_of(_from), 1) or _warm(_bk_of(_to), 1):
		return
	if _cls(_from.x, _from.y) == C_LAND or _cls(_to.x, _to.y) == C_LAND:
		_fail(R_NO_WATER)
		return
	var dx := Defs.wrap_dx(_to.x, _from.x)
	var dy := _to.y - _from.y
	if isqrt_ceil(dx * dx + dy * dy) > _max:
		_fail(R_FAR)
		return
	_ida = component_of_cached(_from)
	_idb = component_of_cached(_to)
	_phase = PH_COMP

## A recorded id or -1 (no flood run here: COMP floods one node per unit).
func component_of_cached(t: Vector2i) -> int:
	var nk := _node(t, 1)
	return _c.lookup(_w, nk) if nk >= 0 else -1

func _comp_unit() -> void:
	if _ida == -1 or _idb == -1:
		if _fl == null:
			_fl = Flood.new(_c, _w, _node(_from if _ida == -1 else _to, 1))
		if _dl != 0:
			for nb: int in _fl.next_blocks():
				if not _c.fresh(_w, nb):
					_c.block(_w, nb)
					if _over():
						return
		_fl.dl = _dl
		var fd: bool = _fl.unit()
		_fl.dl = 0
		if fd:
			if _ida == -1:
				_ida = _fl.id
			else:
				_idb = _fl.id
			_fl = null
			if _idb == -1:
				_idb = component_of_cached(_to)     # the first flood may have recorded the other end too
		return
	if _ida != _idb:
		if _deck_between():
			deck = true
			_fail(R_BLOCKED)
		else:
			_fail(R_NO_WATER)
		return
	# endpoint draught (after the body test: other water first)
	if _warm(_bk_of(_from), 0) or _warm(_bk_of(_to), 0):
		return
	if not _vok(_from.x, _from.y) or not _vok(_to.x, _to.y):
		_fail(R_NODRAFT)
		return
	_coarse_start(0)

## A bridge deck tile with water of both endpoint bodies on its sides.
func _deck_between() -> bool:
	var d: Dictionary = _w.decks
	for k: int in d:
		var t := Defs.key_tile(k)
		var a := false
		var b := false
		for s: int in 4:
			var u := Vector2i(Defs.wrap_x(t.x + SIDE_X[s]), t.y + SIDE_Y[s])
			if u.y < 0 or u.y >= Defs.WORLD_H or _cls(u.x, u.y) == C_LAND:
				continue
			var id := component_of(_w, u)        # rare (a failed plan, few decks): an unsliced flood is fine
			a = a or id == _ida
			b = b or id == _idb
		if a and b:
			return true
	return false

## Drops the search containers one per piece (a big dictionary is slow to free). True when the budget ran out first.
func _drop_search() -> bool:
	if not _g.is_empty():
		_g = {}
		if _over():
			return true
	if not _par.is_empty():
		_par = {}
		if _over():
			return true
	if not _closed.is_empty():
		_closed = {}
		if _over():
			return true
	_h = PackedInt64Array()
	return false

## For a finished plan nobody needs any more: throws its working sets away within `budget` microseconds (a long search
## leaves tens of thousands of blocks, and freeing them in one go takes over 10 ms). True when nothing is left.
func scrap(budget: int) -> bool:
	_dl = Time.get_ticks_usec() + budget
	var fin := not _drop_search()
	for d: Dictionary in [_sl, _E]:
		while fin and not d.is_empty():
			var ks := []
			for k in d:
				ks.append(k)
				if ks.size() >= 256:
					break
			for k in ks:
				d.erase(k)
			fin = not _over() or (_sl.is_empty() and _E.is_empty())
	_dl = 0
	return fin

# coarse A* (mode 0 vessel, 1 any water) ------------------------------------------------------------------------

const KEY_MASK := (1 << 28) - 1
var _mode := 0
var _cfail := false                  # the coarse search has failed (its containers are being dropped)

func _coarse_start(mode: int) -> void:
	_mode = mode
	_phase = PH_COARSE if mode == 0 else PH_RELAX
	_cfail = false
	_h = PackedInt64Array()
	_g = {}
	_par = {}
	_closed = {}
	_pruned = false
	_start = _node(_from, mode)
	_goal = _node(_to, mode)
	_g[_start] = 0
	_hpush(_cf(0, _start), _ch(_start), _start)

func _ch(nk: int) -> int:
	var bk := nk / 64
	var gb := _goal / 64
	var hb := absi(Defs.wrap_dx(bk % BW, gb % BW)) + absi(bk / BW - gb / BW)
	return mini(hb * BSTEP, H_MAX)

func _cf(g: int, nk: int) -> int:
	return mini(g + _ch(nk) * 5 / 4, F_MAX)

## Under step(): reads the labels the next pop will read (its block and the unpruned blocks beside it) first.
func _coarse_warm() -> bool:
	var pk: int = _h[0] & KEY_MASK
	if pk == _goal or _closed.has(pk):
		return false
	var pb := pk / 64
	if _warm(pb, _mode):
		return true
	for s: int in 4:
		var nb := _nb(pb, s)
		if nb < 0 or _cheb_blk(_from, nb) + _cheb_blk(_to, nb) > _max:
			continue
		if _warm(nb, _mode):
			return true
	return false

func _coarse_unit() -> void:
	if _cfail:
		_coarse_fail()
		return
	if _h.is_empty() or _closed.size() >= MAX_COARSE:
		if not _h.is_empty():
			_pruned = true
		_cfail = true
		_coarse_fail()
		return
	if _dl != 0 and _coarse_warm():
		return
	var nk := _hpop()
	if _closed.has(nk):
		return
	_closed[nk] = true
	cpops += 1
	if nk == _goal:
		if _mode == 1:
			_fail(R_NODRAFT)
			return
		_phase = PH_FINE
		_fs = 0
		_pk = nk
		_cpath = PackedInt32Array()
		_fine_setup()
		return
	var bk := nk / 64
	var l := nk % 64
	var la := _vlab(bk, _mode)
	var g: int = _g[nk]
	for s: int in 4:
		var nb := _nb(bk, s)
		if nb < 0:
			continue
		if _cheb_blk(_from, nb) + _cheb_blk(_to, nb) > _max:
			_pruned = true
			continue
		var lb := _vlab(nb, _mode)
		var ea: Array = EDGE_A[s]
		var eb: Array = EDGE_B[s]
		for r: int in 8:
			if la[ea[r]] != l:
				continue
			var m: int = lb[eb[r]]
			if m == 0:
				continue
			var k2 := nb * 64 + m
			if _closed.has(k2):
				continue
			var g2 := g + BSTEP
			if g2 < int(_g.get(k2, 1 << 40)):
				_g[k2] = g2
				_par[k2] = nk
				_hpush(_cf(g2, k2), _ch(k2), k2)

func _coarse_fail() -> void:
	if _mode == 0:
		if _drop_search():
			return
		_coarse_start(1)
		return
	_fail(R_FAR if _pruned else R_NO_WATER)

# fine A* ------------------------------------------------------------------------------------------------------------
# Over the corridor (the coarse path's blocks and their 8 neighbours), indexed by local index li = corridor block
# index * 64 + tile in block: g + 1 (0 = none), parent li, closed flag. The heap keeps world tile keys (the tie-break).

var _cor := {}                       # corridor block key -> corridor index
var _cbk := PackedInt32Array()       # corridor index -> block key
var _fg := PackedInt32Array()
var _fpar := PackedInt32Array()
var _fcl := PackedByteArray()
var _fs := -1                        # fine stage: 0..5 setting up, -1 searching, 10 path walk, 11 freeing
var _pk := 0                         # stage cursor (coarse node / tile li / cpath index)

const PK_BATCH := 128                # path nodes walked per piece
const COR_BATCH := 24                # coarse path nodes put in the corridor per piece

## Builds the fine search in pieces (one run when unsliced): coarse path, drop the coarse search, corridor, arrays.
func _fine_setup() -> void:
	while _fs >= 0 and _fs < 10:
		match _fs:
			0:
				var n := 0
				var fin := false
				while n < PK_BATCH:
					_cpath.append(_pk)
					n += 1
					if _pk == _start:
						fin = true
						break
					_pk = _par[_pk]
				if fin:
					_cpath.reverse()
					_fs = 1
			1:
				if _drop_search():
					return
				_cor = {}
				_cbk = PackedInt32Array()
				_pk = 0
				_fs = 2
			2:
				var e := mini(_pk + COR_BATCH, _cpath.size())
				for i: int in range(_pk, e):
					var bk := _cpath[i] / 64
					var bx := bk % BW
					var by := bk / BW
					for oy: int in range(-1, 2):
						var y := by + oy
						if y < 0 or y >= BH:
							continue
						for ox: int in range(-1, 2):
							var cb := y * BW + posmod(bx + ox, BW)
							if not _cor.has(cb):
								_cor[cb] = _cbk.size()
								_cbk.append(cb)
				_pk = e
				if _pk >= _cpath.size():
					_fs = 3
			3:
				_fg = PackedInt32Array()
				_fg.resize(_cbk.size() * 64)
				_fs = 4
			4:
				_fpar = PackedInt32Array()
				_fpar.resize(_cbk.size() * 64)
				_fs = 5
			5:
				_fcl = PackedByteArray()
				_fcl.resize(_cbk.size() * 64)
				_start = _to_key(_from)
				_goal = _to_key(_to)
				_fg[_fli(_from.x, _from.y)] = 1
				var h0 := _fh(_start)
				_hpush(mini(h0 * 5 / 4, F_MAX), h0, _start)
				_fs = -1
				return
		if _over():
			return

static func _to_key(t: Vector2i) -> int:
	return t.y * Defs.WORLD_W + t.x

func _fh(k: int) -> int:
	var dx := absi(Defs.wrap_dx(k % Defs.WORLD_W, _to.x))
	var dy := absi(k / Defs.WORLD_W - _to.y)
	return mini(STEP_D * mini(dx, dy) + STEP_S * absi(dx - dy), H_MAX)

## Local index of a corridor tile (x wrapped, y on the map), -1 outside the corridor.
func _fli(x: int, y: int) -> int:
	var ci = _cor.get((y >> 3) * BW + (x >> 3))
	if ci == null:
		return -1
	return int(ci) * 64 + (y & 7) * B + (x & 7)

## World tile key of a local index.
func _fkey(li: int) -> int:
	var bk := _cbk[li >> 6]
	return ((bk / BW) * B + ((li >> 3) & 7)) * Defs.WORLD_W + (bk % BW) * B + (li & 7)

## Local index when usable by the vessel and inside the corridor, else -1.
func _fok(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return -1
	var wx := posmod(x, Defs.WORLD_W)
	var li := _fli(wx, y)
	if li < 0:
		return -1
	if _vlab(_cbk[li >> 6], 0)[li & 63] == 0:
		return -1
	return li

## Under step(): reads the labels of the corridor blocks beside the next tile to pop (edge tiles only) first.
func _fine_warm() -> bool:
	var k: int = _h[0] & KEY_MASK
	if k == _goal:
		return false
	var x := k % Defs.WORLD_W
	var y := k / Defs.WORLD_W
	var tx := x & 7
	var ty := y & 7
	if tx != 0 and tx != 7 and ty != 0 and ty != 7:
		return false
	var bk := (y >> 3) * BW + (x >> 3)
	for d: int in 8:
		var ny: int = y + DIR_Y[d]
		if ny < 0 or ny >= Defs.WORLD_H:
			continue
		var nx: int = posmod(x + DIR_X[d], Defs.WORLD_W)
		var nb := (ny >> 3) * BW + (nx >> 3)
		if nb != bk and _cor.has(nb) and _warm(nb, 0):
			return true
	return false

func _fine_unit() -> void:
	if _fs >= 10:
		_fine_goal()
		return
	if _fs >= 0:
		_fine_setup()
		return
	if _h.is_empty():
		_fail(R_NO_WATER)       # not expected: the corridor always holds a path
		return
	if _dl != 0 and _fine_warm():
		return
	var k := _hpop()
	var x := k % Defs.WORLD_W
	var y := k / Defs.WORLD_W
	var li := _fli(x, y)
	if _fcl[li] != 0:
		return
	_fcl[li] = 1
	fpops += 1
	if k == _goal:
		_fs = 10
		_pk = li
		_path = PackedInt32Array()
		_fine_goal()
		return
	var g: int = _fg[li] - 1
	var ok4 := [false, false, false, false]
	for d: int in 8:
		var nx: int = x + DIR_X[d]
		var ny: int = y + DIR_Y[d]
		var l2 := -1
		if d < 4:
			l2 = _fok(nx, ny)
			ok4[d] = l2 >= 0
		else:
			# no corner cutting: both orthogonal neighbours usable (dir d = E/S/W/N combos)
			var ax := 0 if DIR_X[d] == 1 else 2
			var ay := 1 if DIR_Y[d] == 1 else 3
			if ok4[ax] and ok4[ay]:
				l2 = _fok(nx, ny)
		if l2 < 0:
			continue
		if _fcl[l2] != 0:
			continue
		var g2 := g + (STEP_S if d < 4 else STEP_D)
		var gv: int = _fg[l2]
		if gv == 0 or g2 < gv - 1:
			_fg[l2] = g2 + 1
			_fpar[l2] = li
			var k2 := ny * Defs.WORLD_W + posmod(nx, Defs.WORLD_W)
			var h := _fh(k2)
			_hpush(mini(g2 + h * 5 / 4, F_MAX), h, k2)

## The goal was reached: walks the tile path back in pieces, frees the search, then smooths.
func _fine_goal() -> void:
	if _fs == 10:
		while true:
			var n := 0
			var t := 0
			while n < PK_BATCH:
				t = _fkey(_pk)
				_path.append(t)
				n += 1
				if t == _start:
					break
				_pk = _fpar[_pk]
			if t == _start:
				_path.reverse()
				_fs = 11
				break
			if _over():
				return
		if _over():
			return
	_fg = PackedInt32Array()
	_fpar = PackedInt32Array()
	_fcl = PackedByteArray()
	_h = PackedInt64Array()
	_cbk = PackedInt32Array()
	_cpath = PackedInt32Array()
	if _over():
		return
	_cor = {}
	_fs = -1
	_smooth_start()

# smoothing ----------------------------------------------------------------------------------------------------------

func _smooth_start() -> void:
	_phase = PH_SMOOTH
	_h = PackedInt64Array()
	_g = {}
	_par = {}
	_closed = {}
	result = [Defs.key_tile(_path[0])]
	_sa = 0
	_s_reset()
	if _path.size() == 1:
		_finish()

func _s_reset() -> void:
	_slo = _sa + 1
	_shi = -1
	_sst = 2

## 1 when the leg from path tile ia to ib is short enough and every tile of its raster (see _raster) is usable by the
## vessel, 0 when not, -1 when step()'s budget ran out reading labels (ask again next call).
func _leg_ok(ia: int, ib: int) -> int:
	var a := Defs.key_tile(_path[ia])
	var b := Defs.key_tile(_path[ib])
	var dx := Defs.wrap_dx(b.x, a.x)
	var dy := b.y - a.y
	if maxi(absi(dx), absi(dy)) > MAX_LEG:
		return 0
	var sx := 1 if dx >= 0 else -1
	var sy := 1 if dy >= 0 else -1
	var nx := absi(dx)
	var ny := absi(dy)
	var x := a.x
	var y := a.y
	var ix := 0
	var iy := 0
	var cb := -1
	var la := PackedByteArray()
	while true:
		if y < 0 or y >= Defs.WORLD_H:
			return 0
		var wx := posmod(x, Defs.WORLD_W)
		var bk := (y >> 3) * BW + (wx >> 3)
		if bk != cb:
			if _dl != 0 and _warm(bk, 0):
				return -1
			la = _vlab(bk, 0)
			cb = bk
		if la[(y & 7) * B + (wx & 7)] == 0:
			return 0
		if ix >= nx and iy >= ny:
			break
		if ix < nx and (iy >= ny or (2 * ix + 1) * ny <= (2 * iy + 1) * nx):
			ix += 1
			x += sx
		else:
			iy += 1
			y += sy
	return 1

func _smooth_unit() -> void:
	var n := _path.size()
	var settle := false
	if _shi == -1:
		var cand := mini(_sa + _sst, n - 1)
		if cand <= _slo:
			settle = true
		else:
			var r := _leg_ok(_sa, cand)
			if r < 0:
				return
			if r == 1:
				_slo = cand
				_sst *= 2
				settle = cand == n - 1
			else:
				_shi = cand
	else:
		if _shi - _slo <= 1:
			settle = true
		else:
			var mid := (_slo + _shi) / 2
			var r := _leg_ok(_sa, mid)
			if r < 0:
				return
			if r == 1:
				_slo = mid
			else:
				_shi = mid
	if not settle:
		return
	result.append(Defs.key_tile(_path[_slo]))
	_sa = _slo
	if _sa >= n - 1:
		_finish()
		return
	_s_reset()

func _finish() -> void:
	_path = PackedInt32Array()
	if result.size() < 2 or result.size() > MAX_PTS:
		_fail(R_FAR)
		return
	if length_of(_w, result) > _max:
		_fail(R_FAR)
		return
	reason = R_NONE
	done = true

# heap: priority = f << 45 | h << 28 | key (fixed tie-break: smaller f, then smaller h, then smaller key) -------------

func _hpush(f: int, h: int, key: int) -> void:
	var v := (f << 45) | (h << 28) | key
	_h.append(v)
	var i := _h.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if _h[p] <= v:
			break
		_h[i] = _h[p]
		i = p
	_h[i] = v

func _hpop() -> int:
	var top := _h[0]
	var last := _h[_h.size() - 1]
	_h.resize(_h.size() - 1)
	var n := _h.size()
	if n > 0:
		var i := 0
		while true:
			var c := 2 * i + 1
			if c >= n:
				break
			if c + 1 < n and _h[c + 1] < _h[c]:
				c += 1
			if _h[c] >= last:
				break
			_h[i] = _h[c]
			i = c
		_h[i] = last
	return top & ((1 << 28) - 1)
