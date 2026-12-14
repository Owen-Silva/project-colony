extends RefCounted
## TEST-ONLY REFERENCE (lane v022-tr-water, round 2): sim/transport/water_route.gd as of 823fcbf0, frozen. The parity
## test (tests/test_water_route.gd) and the bench (tools/water_route_bench.gd --impl=ref) compare the live module
## against it: every route, refusal and reason must match. Never used by the game; never edit (except plan()'s path).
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
## validate (the sim; pure, integers, terrain_peek only so no chunk is generated): R_TAMPERED (not 2..MAX_PTS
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
static var _sq_last := 0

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


func _init(world, from: Vector2i, to: Vector2i, deep_ok: bool, max_len: int) -> void:
	_w = world
	_from = Vector2i(Defs.wrap_x(from.x), from.y)
	_to = Vector2i(Defs.wrap_x(to.x), to.y)
	_deep_ok = deep_ok
	_max = max_len

## Plan to the end in one call (tests, tools).
static func plan(world, from: Vector2i, to: Vector2i, deep_ok: bool, max_len: int):
	var p = load("res://tests/ref/water_route_v1.gd").new(world, from, to, deep_ok, max_len)
	while not p.step(1 << 40):
		pass
	return p

## Runs work units until budget_usec has passed (at least one). True when finished.
func step(budget: int) -> bool:
	if done:
		return true
	var t0 := Time.get_ticks_usec()
	while not done:
		_unit()
		if Time.get_ticks_usec() - t0 >= budget:
			break
	return done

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
	_sq_last = 0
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
	# pass 1: every leg tile is water (blocked before any draught test)
	var all := PackedInt32Array()
	var seen := {}
	for i: int in range(1, n):
		var a: Vector2i = pts[i - 1]
		var b: Vector2i = pts[i]
		var ks := _raster(a.x, a.y, b.x, b.y)
		for j: int in range(0 if i == 1 else 1, ks.size()):
			var k := ks[j]
			if seen.has(k):
				continue
			seen[k] = true
			last_peeks += 1
			var x := k % Defs.WORLD_W
			var y := k / Defs.WORLD_W
			if world.terrain_peek(x, y) != WATER:
				last_bad = Vector2i(x, y)
				last_deck = is_deck(world, x, y)
				return R_BLOCKED
			all.append(k)
	# pass 2: draught
	if not deep_ok:
		if world.gen_ver >= 2:
			for k: int in all:
				var x := k % Defs.WORLD_W
				var y := k / Defs.WORLD_W
				if world.gen.cont_c(x, y) < WorldGen.OC_DEEP:
					last_bad = Vector2i(x, y)
					return R_NODRAFT
		return R_NONE
	for k: int in all:
		var x := k % Defs.WORLD_W
		var y := k / Defs.WORLD_W
		if not _clear_peek(world, x, y, seen):
			last_bad = Vector2i(x, y)
			return R_NODRAFT
	return R_NONE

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

## Bridge deck at a tile: world.decks (lane v022-bridges: tile key -> level), read guardedly; before that field
## exists a world meta "decks" stands in (tests).
static func is_deck(world, x: int, y: int) -> bool:
	var d := _decks(world)
	return not d.is_empty() and d.has(Defs.tkey(x, y))

static func _decks(world) -> Dictionary:
	var d = world.get("decks")
	if d is Dictionary:
		return d
	if world.has_meta("decks"):
		d = world.get_meta("decks")
		if d is Dictionary:
			return d
	return {}

static func is_deep(world, x: int, y: int) -> bool:
	return world.gen_ver >= 2 and world.gen.cont_c(Defs.wrap_x(x), y) < WorldGen.OC_DEEP

## Ship clearance with terrain_peek (validate): some all-water 2x2 square holds (x, y). `memo` tile key -> true
## (water) / false; every new peek counts in last_peeks.
static func _clear_peek(world, x: int, y: int, memo: Dictionary) -> bool:
	for q: int in 4:
		var sq := (q + _sq_last) & 3                # the square that held the last tile first: fewer new peeks
		var ox := -1 + (sq & 1)
		var oy := -1 + (sq >> 1)
		var ok := true
		for t: int in 4:
			var tx := x + ox + (t & 1)
			var ty := y + oy + (t >> 1)
			if ty < 0 or ty >= Defs.WORLD_H:
				ok = false
				break
			var k := Defs.tkey(tx, ty)
			var v = memo.get(k)
			if v == null:
				last_peeks += 1
				v = world.terrain_peek(posmod(tx, Defs.WORLD_W), ty) == WATER
				memo[k] = v
			if not v:
				ok = false
				break
		if ok:
			_sq_last = sq
			return true
	return false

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
	var blk := {}               # block key -> [classes, water labels, n, barge labels, n, chunk edit_ver]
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
		for i: int in 64:
			var x := x0 + (i & 7)
			var y := y0 + (i >> 3)
			var t: int
			if c != null:
				t = c[(y % CS) * CS + (x % CS)]
			else:
				t = world.terrain_peek(x, y)
			if t == WATER:
				if gen2 and WorldGen._oc(n00, n10, n01, n11, x & 63, y & 63) < WorldGen.OC_DEEP:
					out[i] = C_DEEP
				else:
					out[i] = C_WATER
		return out

	## 4-way labels (1..n, scan order) of the cells where ok[i] != 0. Returns [labels, n].
	static func _label(ok: PackedByteArray) -> Array:
		var lab := PackedByteArray()
		lab.resize(64)
		var n := 0
		var st := PackedInt32Array()
		for i: int in 64:
			if ok[i] == 0 or lab[i] != 0:
				continue
			n += 1
			lab[i] = n
			st.append(i)
			while not st.is_empty():
				var p: int = st[st.size() - 1]
				st.resize(st.size() - 1)
				var px := p & 7
				var py := p >> 3
				if px < 7 and ok[p + 1] != 0 and lab[p + 1] == 0:
					lab[p + 1] = n
					st.append(p + 1)
				if px > 0 and ok[p - 1] != 0 and lab[p - 1] == 0:
					lab[p - 1] = n
					st.append(p - 1)
				if py < 7 and ok[p + 8] != 0 and lab[p + 8] == 0:
					lab[p + 8] = n
					st.append(p + 8)
				if py > 0 and ok[p - 8] != 0 and lab[p - 8] == 0:
					lab[p - 8] = n
					st.append(p - 8)
		return [lab, n]


	static func _make(cls: PackedByteArray, v: int) -> Array:
		var lw: Array = _lab_of(cls, 0)
		var lb: Array = _lab_of(cls, 1)
		return [cls, lw[0], lw[1], lb[0], lb[1], v]

	## mode 0: all water; mode 1: barge water (not deep).
	static func _lab_of(cls: PackedByteArray, mode: int) -> Array:
		var ok := PackedByteArray()
		ok.resize(64)
		for i: int in 64:
			var c := cls[i]
			ok[i] = 1 if (c == C_WATER or (mode == 0 and c == C_DEEP)) else 0
		return _label(ok)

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
	var c
	var w
	var id := -1
	var fin := false
	var q := PackedInt32Array()
	var qi := 0
	var seen := {}
	var stamps := {}
	var wv := 0

	func _init(cache, world, nk: int) -> void:
		c = cache
		w = world
		q.append(nk)
		seen[nk] = true
		wv = cache.water_ver
		_stamp(nk / 64)

	func _stamp(bk: int) -> void:
		var ck: int = ((bk / BW) * B / CS) * Defs.WORLD_WIDTH_CHUNKS + (bk % BW) * B / CS
		if not stamps.has(ck):
			stamps[ck] = int(w.edit_ver.get(ck, 0))

	## One node. True when finished (id set, record stored).
	func unit() -> bool:
		if fin:
			return true
		if qi >= q.size() or seen.size() > COMP_CAP:
			_finish()
			return true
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
		return false

	static func _nb_key(bk: int, s: int) -> int:
		var by: int = bk / BW + SIDE_Y[s]
		if by < 0 or by >= BH:
			return -1
		return by * BW + posmod(bk % BW + SIDE_X[s], BW)

	func _finish() -> void:
		fin = true
		if seen.size() > COMP_CAP:
			id = BIG_BODY
		else:
			id = 1 << 62
			for k: int in seen:
				id = mini(id, k)
		if c.water_ver != wv:
			return              # the water changed under the flood: answer stands, nothing recorded
		var fid: int = c.next_flood
		c.next_flood += 1
		c.floods[fid] = [id, stamps]
		for k: int in seen:
			c.node_flood[k] = fid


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

## Ship labels of a block: water tiles inside an all-water 2x2 square (a 10x10 window with a 1-tile apron).
func _ship_lab(bk: int) -> Array:
	var x0 := (bk % BW) * B
	var y0 := (bk / BW) * B
	var wv := PackedByteArray()
	wv.resize(100)
	for yy: int in range(-1, 9):
		for xx: int in range(-1, 9):
			wv[(yy + 1) * 10 + xx + 1] = 1 if _cls(x0 + xx, y0 + yy) != C_LAND else 0
	var ok := PackedByteArray()
	ok.resize(64)
	for i: int in 64:
		var cx := (i & 7) + 1
		var cy := (i >> 3) + 1
		if wv[cy * 10 + cx] == 0:
			continue
		for sq: int in 4:
			var ox := cx - 1 + (sq & 1)
			var oy := cy - 1 + (sq >> 1)
			if wv[oy * 10 + ox] != 0 and wv[oy * 10 + ox + 1] != 0 and wv[(oy + 1) * 10 + ox] != 0 \
					and wv[(oy + 1) * 10 + ox + 1] != 0:
				ok[i] = 1
				break
	return Cache._label(ok)

## The vessel may use this tile (no corridor test).
func _vok(x: int, y: int) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	var wx := posmod(x, Defs.WORLD_W)
	return _vlab((y >> 3) * BW + (wx >> 3), 0)[(y & 7) * B + (wx & 7)] != 0

func _node(t: Vector2i, mode: int) -> int:
	var bk := (t.y >> 3) * BW + (t.x >> 3)
	var l: int = _vlab(bk, mode)[(t.y & 7) * B + (t.x & 7)]
	return bk * 64 + l if l != 0 else -1

func _init_unit() -> void:
	_c = _cache_of(_w)
	if _from.y < 0 or _from.y >= Defs.WORLD_H or _to.y < 0 or _to.y >= Defs.WORLD_H or _from == _to:
		_fail(R_TAMPERED)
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
		if _fl.unit():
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
	if not _vok(_from.x, _from.y) or not _vok(_to.x, _to.y):
		_fail(R_NODRAFT)
		return
	_coarse_start(0)

## A bridge deck tile with water of both endpoint bodies on its sides.
func _deck_between() -> bool:
	var d := _decks(_w)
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

# coarse A* (mode 0 vessel, 1 any water) ------------------------------------------------------------------------

var _mode := 0

func _coarse_start(mode: int) -> void:
	_mode = mode
	_phase = PH_COARSE if mode == 0 else PH_RELAX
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

func _coarse_unit() -> void:
	if _h.is_empty() or _closed.size() >= MAX_COARSE:
		if not _h.is_empty():
			_pruned = true
		_coarse_fail()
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
		_cpath = PackedInt32Array()
		var k := nk
		while true:
			_cpath.append(k)
			if k == _start:
				break
			k = _par[k]
		_cpath.reverse()
		_fine_start()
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
		_coarse_start(1)
		return
	_fail(R_FAR if _pruned else R_NO_WATER)

# fine A* ------------------------------------------------------------------------------------------------------------

var _cor := {}

func _fine_start() -> void:
	_phase = PH_FINE
	_cor = {}
	for nk: int in _cpath:
		var bk := nk / 64
		var bx := bk % BW
		var by := bk / BW
		for oy: int in range(-1, 2):
			var y := by + oy
			if y < 0 or y >= BH:
				continue
			for ox: int in range(-1, 2):
				_cor[y * BW + posmod(bx + ox, BW)] = true
	_h = PackedInt64Array()
	_g = {}
	_par = {}
	_closed = {}
	_start = _to_key(_from)
	_goal = _to_key(_to)
	_g[_start] = 0
	var h0 := _fh(_start)
	_hpush(mini(h0 * 5 / 4, F_MAX), h0, _start)

static func _to_key(t: Vector2i) -> int:
	return t.y * Defs.WORLD_W + t.x

func _fh(k: int) -> int:
	var dx := absi(Defs.wrap_dx(k % Defs.WORLD_W, _to.x))
	var dy := absi(k / Defs.WORLD_W - _to.y)
	return mini(STEP_D * mini(dx, dy) + STEP_S * absi(dx - dy), H_MAX)

## Usable by the vessel and inside the corridor.
func _fok(x: int, y: int) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	var wx := posmod(x, Defs.WORLD_W)
	if not _cor.has((y >> 3) * BW + (wx >> 3)):
		return false
	return _vok(wx, y)

func _fine_unit() -> void:
	if _h.is_empty():
		_fail(R_NO_WATER)       # not expected: the corridor always holds a path
		return
	var k := _hpop()
	if _closed.has(k):
		return
	_closed[k] = true
	fpops += 1
	if k == _goal:
		_path = PackedInt32Array()
		var t := k
		while true:
			_path.append(t)
			if t == _start:
				break
			t = _par[t]
		_path.reverse()
		_smooth_start()
		return
	var x := k % Defs.WORLD_W
	var y := k / Defs.WORLD_W
	var g: int = _g[k]
	var ok4 := [false, false, false, false]
	for d: int in 8:
		var nx: int = x + DIR_X[d]
		var ny: int = y + DIR_Y[d]
		var good: bool
		if d < 4:
			good = _fok(nx, ny)
			ok4[d] = good
		else:
			# no corner cutting: both orthogonal neighbours usable (dir d = E/S/W/N combos)
			var ax := 0 if DIR_X[d] == 1 else 2
			var ay := 1 if DIR_Y[d] == 1 else 3
			good = ok4[ax] and ok4[ay] and _fok(nx, ny)
		if not good:
			continue
		var k2 := ny * Defs.WORLD_W + posmod(nx, Defs.WORLD_W)
		if _closed.has(k2):
			continue
		var g2 := g + (STEP_S if d < 4 else STEP_D)
		if g2 < int(_g.get(k2, 1 << 40)):
			_g[k2] = g2
			_par[k2] = k
			var h := _fh(k2)
			_hpush(mini(g2 + h * 5 / 4, F_MAX), h, k2)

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

func _leg_ok(ia: int, ib: int) -> bool:
	var a := Defs.key_tile(_path[ia])
	var b := Defs.key_tile(_path[ib])
	if maxi(absi(Defs.wrap_dx(b.x, a.x)), absi(b.y - a.y)) > MAX_LEG:
		return false
	var ks := _raster(a.x, a.y, b.x, b.y)
	for k: int in ks:
		if not _vok(k % Defs.WORLD_W, k / Defs.WORLD_W):
			return false
	return true

func _smooth_unit() -> void:
	var n := _path.size()
	var settle := false
	if _shi == -1:
		var cand := mini(_sa + _sst, n - 1)
		if cand <= _slo:
			settle = true
		elif _leg_ok(_sa, cand):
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
			if _leg_ok(_sa, mid):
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
