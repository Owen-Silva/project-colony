extends RefCounted
## Navy N2: warships as army rows, the sim side that is not in army.gd (plan row N2; army_defs rows patrol_boat,
## destroyer, landing_craft: Cls.SHIP, Mover.SHIP, F_NAVAL; landing_craft F_LANDING with "carry" soldiers).
##
## What lives here:
##   - the channel rule (sail_ok): a ship sails a WATER tile that lies in some all-water 2x2 square. It is the ship
##     rule WaterRoute.validate applies to every route tile (R_NODRAFT), so a validated route is sailable tile by tile;
##     a bridge deck is GRAVEL, so it blocks a ship (validate: R_BLOCKED; movement and the A* search: not water).
##     vehicles.gd's A* uses sail_ok_memo (each tile worked out once per search).
##   - the sailing state army.gd keeps per row: `route` (a ship following a planned polyline; army.vwp[u] is the
##     1-based index of the waypoint it steers to, as on an A* path), `cargo` (a landing craft's rider rows, ascending)
##     and `riding` (rider -> craft, derived from cargo, never saved).
##
## Route record (PackedInt32Array): [beach tile key or -1, waypoint count n, key_0 .. key_(n-1)] (tile keys y * W + x).
## vwp 1..n steers to waypoint vwp - 1; vwp n + 1 steers onto the beach (a landing craft's beach only); past the end
## the route is done and the ship holds there. navy-n5b: a route ends the moment its ship arrives (army._sfollow ->
## end_route), so a finished route is never kept; the squad's next order still drops one under way. An old save that
## holds a finished route loads as it is; the route goes the first time its ship steers on it (it arrives at once).
##
## Save / hash: to_dict() is {} and canonical() empty with no routes and no cargo, so army.to_dict writes no "ships"
## key and army.canonical no -8000 section: an army with no sailing ship saves and hashes exactly as before.
## Lockstep: integers only; every walk over the dictionaries goes in ascending row order.

const Defs = preload("res://sim/defs.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const T = Defs.Terrain

const STUCK_DROP := 32     # ticks a sailing ship may stay blocked (another ship, an enemy, a new deck) before it drops
                           # its route and takes the A* way to the route's end
const SHIP_K := 3          # a hot sailing ship moves every SHIP_K-th tick by id phase, SHIP_K ticks' worth (as army.gd
                           # CLOSE_K; army_view draws a step over the ticks since the row's last one, STEP_MAX 3)
const RB := 0              # record: beach key
const RN := 1              # record: waypoint count
const RH := 2              # record: first waypoint key
const BOARD_R := 2         # soldiers board a landing craft from at most this many tiles (Chebyshev)
const SINK_WADE_R := 2     # navy-n5b: crew and troops of a ship sunk this close (Chebyshev) to dry land wade ashore;
                           # farther out they are lost (army.gd _ssink_crew / _ssink_riders)
const REMOVE_ASHORE_R := 8 # navy-n6: a loaded craft removed outright (kill(): hand-offs, a player leaving) puts its riders
                           # on the nearest dry tile this close (Chebyshev); none = they are lost (_ssink_riders)
# navy-n6: the water way planner (plan) for an order with no clicked waypoints whose straight leg land blocks.
const PLAN_SPAN := 256     # the two ends at most this far apart (wrapped dx, dy, each) for a planned way
const PLAN_MARGIN := 24    # the search box = the ends' bounding box grown by this many tiles each side (rows clamped)
const PLAN_NODES := 16384  # tiles taken off the open list at most, then "too far"
const PLAN_WP := 48        # waypoints at most in the simplified route, else "too winding"
const P_OK := 0
const P_NONE := 1          # no ship water joins them inside the box
const P_FAR := 2           # ends too far apart, or the node cap ran out
const P_WINDING := 3       # the way needs more than PLAN_WP waypoints

var route := {}            # row -> PackedInt32Array record
var cargo := {}            # landing craft row -> PackedInt32Array rider rows, ascending
var riding := {}           # rider row -> craft row (derived)

func is_empty() -> bool:
	return route.is_empty() and cargo.is_empty()

## The record for waypoints `pts` (Array of Vector2i, already validated) and beach tile key (-1 = none).
static func make(pts: Array, beach: int) -> PackedInt32Array:
	var r := PackedInt32Array()
	r.resize(RH + pts.size())
	r[RB] = beach
	r[RN] = pts.size()
	for i in pts.size():
		var p: Vector2i = pts[i]
		r[RH + i] = p.y * Defs.WORLD_W + p.x
	return r

## Waypoint (1-based) a ship at tile (tx, ty) starts on: the nearest waypoint (Chebyshev, x-wrap aware), ties to the
## earlier one, so a route that passes the same water twice starts on its first pass.
static func nearest(r: PackedInt32Array, tx: int, ty: int) -> int:
	var best := 0
	var bd := 1 << 30
	var n := r[RN]
	for i in n:
		var k := r[RH + i]
		var dx := absi(Defs.wrap_dx(k % Defs.WORLD_W, tx))
		var dy := absi(k / Defs.WORLD_W - ty)
		var d := dx if dx > dy else dy
		if d < bd:
			bd = d
			best = i
	return best + 1

## A WATER tile inside some all-water 2x2 square (one of the four squares that hold it). `los` = Army.los (tile()
## wraps x; rows off the map are ice). Squares are tried NW, NE, SW, SE, a corner read only once its two sides are
## water: open water costs four reads (the tile, west, north, north-west). It reads no tile the old order (all four
## sides first) skipped, so it pulls in no chunk that order would not have.
static func sail_ok(los, tx: int, ty: int) -> bool:
	if los.tile(tx, ty) != T.WATER:
		return false
	var w: bool = los.tile(tx - 1, ty) == T.WATER
	var n := false
	if w:
		n = los.tile(tx, ty - 1) == T.WATER
		if n and los.tile(tx - 1, ty - 1) == T.WATER:
			return true
	var e: bool = los.tile(tx + 1, ty) == T.WATER
	if not w:
		if not e:
			return false
		n = los.tile(tx, ty - 1) == T.WATER
	if e and n and los.tile(tx + 1, ty - 1) == T.WATER:
		return true
	if los.tile(tx, ty + 1) != T.WATER:
		return false
	if w and los.tile(tx - 1, ty + 1) == T.WATER:
		return true
	return e and los.tile(tx + 1, ty + 1) == T.WATER

## The A* search's memo (vehicles.gd _solve): one search at a time, cleared at its start; key = wrapped tile key.
static var _memo := {}

static func sail_clear() -> void:
	_memo.clear()

static func sail_ok_memo(los, tx: int, ty: int) -> bool:
	if ty < 0 or ty >= Defs.WORLD_H:
		return false
	var k := ty * Defs.WORLD_W + posmod(tx, Defs.WORLD_W)
	var v = _memo.get(k)
	if v == null:
		v = sail_ok(los, tx, ty)
		_memo[k] = v
	return v

## The nearest tile a ship may sail within `r` tiles of (tx, ty) (rings out, row by row in each ring), or
## Vector2i(-1, -1). For the spawn helper, tests and QA.
static func find_water(los, tx: int, ty: int, r: int) -> Vector2i:
	if sail_ok(los, tx, ty):
		return Vector2i(posmod(tx, Defs.WORLD_W), ty)
	for d in range(1, r + 1):
		for yy in range(ty - d, ty + d + 1):
			for xx in range(tx - d, tx + d + 1):
				if absi(xx - tx) != d and absi(yy - ty) != d:
					continue
				if sail_ok(los, xx, yy):
					return Vector2i(posmod(xx, Defs.WORLD_W), yy)
	return Vector2i(-1, -1)

## navy-n5b: the tile key of the dry tile nearest (tx, ty) within Chebyshev `r` that a soldier of faction `fac` may
## stand on (not WATER, los.walkable), or -1. Ring by ring from (tx, ty) itself; in a ring the smallest squared
## distance wins, ties in row order (dy, then dx ascending). x wraps; rows off the map never.
static func dry_near(los, tx: int, ty: int, r: int, fac: int) -> int:
	for d in r + 1:
		var best := -1
		var bd := 1 << 30
		for dy in range(-d, d + 1):
			var yy := ty + dy
			if yy < 0 or yy >= Defs.WORLD_H:
				continue
			for dx in range(-d, d + 1):
				if absi(dx) != d and absi(dy) != d:
					continue
				var xx := posmod(tx + dx, Defs.WORLD_W)
				if los.tile(xx, yy) == T.WATER or not los.walkable(xx, yy, fac):
					continue
				var e := dx * dx + dy * dy
				if e < bd:
					bd = e
					best = yy * Defs.WORLD_W + xx
		if best >= 0:
			return best
	return -1

# --- navy-n6: water way planner ------------------------------------------------------------------------------

## A ship's way from tile `from` to the nearest of `goals` (Vector2i tiles a ship may sail), for an order with no
## clicked waypoints whose straight leg is blocked. Run once when the command applies (and by the UI preview, cached),
## never per tick. {"code": P_*, "pts": Array of Vector2i [from, .., goal]} (pts only with P_OK).
## A* over the tiles a ship may sail (the WaterRoute ship rule: WATER inside some all-water 2x2 square, read with
## world.terrain_peek, so no chunk is generated and every peer reads the same), 4-way unit steps, h = Manhattan to the
## nearest goal (x wraps), heap order (f, h, box index): lower index wins ties. Bounded: ends at most PLAN_SPAN apart,
## a box of the ends +- PLAN_MARGIN, at most PLAN_NODES tiles expanded. The tile path is then pulled tight: from each
## waypoint the farthest path tile whose leg passes WaterRoute.validate (ship rule; doubling, then bisection; legs at
## most WaterRoute.MAX_LEG Chebyshev), at most PLAN_WP waypoints. Integers only.
static func plan(world, from: Vector2i, goals: Array) -> Dictionary:
	var W := Defs.WORLD_W
	var fx := posmod(from.x, W)
	var fy := from.y
	if goals.is_empty() or fy < 0 or fy >= Defs.WORLD_H:
		return {"code": P_NONE}
	var gdx: Array = []
	var gy: Array = []
	var lo_x := 0
	var hi_x := 0
	var lo_y := fy
	var hi_y := fy
	for g in goals:
		var gp: Vector2i = g
		var dx := Defs.wrap_dx(posmod(gp.x, W), fx)
		if absi(dx) > PLAN_SPAN or absi(gp.y - fy) > PLAN_SPAN:
			return {"code": P_FAR}
		gdx.append(dx)
		gy.append(gp.y)
		lo_x = mini(lo_x, dx)
		hi_x = maxi(hi_x, dx)
		lo_y = mini(lo_y, gp.y)
		hi_y = maxi(hi_y, gp.y)
	lo_x -= PLAN_MARGIN
	hi_x += PLAN_MARGIN
	lo_y = maxi(lo_y - PLAN_MARGIN, 0)
	hi_y = mini(hi_y + PLAN_MARGIN, Defs.WORLD_H - 1)
	var bw := hi_x - lo_x + 1
	var bh := hi_y - lo_y + 1
	var n := bw * bh
	var wat := PackedByteArray()           # 0 unread, 1 water, 2 not (box tiles)
	wat.resize(n)
	var okc := PackedByteArray()           # 0 unknown, 1 a ship may sail it, 2 not
	okc.resize(n)
	var gc := PackedInt32Array()           # best g, -1 = unseen
	gc.resize(n)
	gc.fill(-1)
	var par := PackedInt32Array()
	par.resize(n)
	var isgoal := PackedByteArray()
	isgoal.resize(n)
	for i in gdx.size():
		isgoal[(int(gy[i]) - lo_y) * bw + (int(gdx[i]) - lo_x)] = 1
	var s := (fy - lo_y) * bw + (0 - lo_x)
	if not _p_ok(world, okc, wat, s, bw, bh, lo_x, lo_y, fx):
		return {"code": P_NONE}
	var heap := PackedInt64Array()
	gc[s] = 0
	var h0 := _p_h(0, fy, gdx, gy)
	_hpush(heap, (h0 << 40) | (h0 << 20) | s)
	var pops := 0
	var found := -1
	while not heap.is_empty():
		var top := _hpop(heap)
		var li := top & 0xFFFFF
		var f := top >> 40
		var lx := li % bw
		var ly := li / bw
		var rx := lx + lo_x
		var ay := ly + lo_y
		var g := gc[li]
		if g + _p_h(rx, ay, gdx, gy) != f:
			continue                       # a stale entry (the tile was reached cheaper since)
		if isgoal[li] == 1:
			found = li
			break
		pops += 1
		if pops > PLAN_NODES:
			return {"code": P_FAR}
		for d in 4:                        # east, west, south, north
			var nx: int = lx + (1 if d == 0 else (-1 if d == 1 else 0))
			var ny: int = ly + (1 if d == 2 else (-1 if d == 3 else 0))
			if nx < 0 or nx >= bw or ny < 0 or ny >= bh:
				continue
			var ni := ny * bw + nx
			var ng := g + 1
			if gc[ni] >= 0 and gc[ni] <= ng:
				continue
			if not _p_ok(world, okc, wat, ni, bw, bh, lo_x, lo_y, fx):
				continue
			gc[ni] = ng
			par[ni] = li
			var nh := _p_h(nx + lo_x, ny + lo_y, gdx, gy)
			_hpush(heap, ((ng + nh) << 40) | (nh << 20) | ni)
	if found < 0:
		return {"code": P_NONE}
	var path: Array = []
	var c := found
	while true:
		path.append(Vector2i(posmod(fx + c % bw + lo_x, W), c / bw + lo_y))
		if c == s:
			break
		c = par[c]
	path.reverse()
	var out: Array = [path[0]]
	var i := 0
	var last := path.size() - 1
	while i < last:
		var good := i + 1
		var step := 2
		var bad := -1
		while i + step <= last:
			if _p_leg(world, path[i], path[i + step]):
				good = i + step
				step *= 2
			else:
				bad = i + step
				break
		if bad < 0 and good < last:
			if _p_leg(world, path[i], path[last]):
				good = last
			else:
				bad = last
		while bad >= 0 and bad - good > 1:
			var mid := (good + bad) / 2
			if _p_leg(world, path[i], path[mid]):
				good = mid
			else:
				bad = mid
		out.append(path[good])
		i = good
		if out.size() > PLAN_WP:
			return {"code": P_WINDING}
	return {"code": P_OK, "pts": out}

static func _p_leg(world, a: Vector2i, b: Vector2i) -> bool:
	if maxi(absi(Defs.wrap_dx(b.x, a.x)), absi(b.y - a.y)) > WaterRoute.MAX_LEG:
		return false
	return WaterRoute.validate(world, [a, b], true, WaterRoute.SHIP_RANGE) == WaterRoute.R_NONE

static func _p_h(rx: int, ay: int, gdx: Array, gy: Array) -> int:
	var best := 1 << 19
	for i in gdx.size():
		var d: int = absi(int(gdx[i]) - rx) + absi(int(gy[i]) - ay)
		if d < best:
			best = d
	return best

## WATER at relative tile (rx, ay) of the box (rx = wrapped dx from fx), read once per box tile.
static func _p_w(world, wat: PackedByteArray, rx: int, ay: int, bw: int, bh: int, lo_x: int, lo_y: int, fx: int) -> bool:
	if ay < 0 or ay >= Defs.WORLD_H:
		return false
	var lx := rx - lo_x
	var ly := ay - lo_y
	if lx < 0 or lx >= bw or ly < 0 or ly >= bh:
		return world.terrain_peek(posmod(fx + rx, Defs.WORLD_W), ay) == T.WATER
	var li := ly * bw + lx
	var v := wat[li]
	if v == 0:
		v = 1 if world.terrain_peek(posmod(fx + rx, Defs.WORLD_W), ay) == T.WATER else 2
		wat[li] = v
	return v == 1

## The ship rule (sail_ok, WaterRoute's R_NODRAFT test) for box tile `li`, memoised.
static func _p_ok(world, okc: PackedByteArray, wat: PackedByteArray, li: int, bw: int, bh: int, lo_x: int, lo_y: int,
		fx: int) -> bool:
	var v := okc[li]
	if v != 0:
		return v == 1
	var rx := li % bw + lo_x
	var ay := li / bw + lo_y
	var ok := false
	if _p_w(world, wat, rx, ay, bw, bh, lo_x, lo_y, fx):
		for q in 4:                        # the 2x2 squares NW, NE, SW, SE of the tile
			var ox := rx - 1 + (q & 1)
			var oy := ay - 1 + (q >> 1)
			if _p_w(world, wat, ox, oy, bw, bh, lo_x, lo_y, fx) and _p_w(world, wat, ox + 1, oy, bw, bh, lo_x, lo_y, fx) \
					and _p_w(world, wat, ox, oy + 1, bw, bh, lo_x, lo_y, fx) \
					and _p_w(world, wat, ox + 1, oy + 1, bw, bh, lo_x, lo_y, fx):
				ok = true
				break
	okc[li] = 1 if ok else 2
	return ok

static func _hpush(h: PackedInt64Array, v: int) -> void:
	h.append(v)
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if h[p] <= v:
			break
		h[i] = h[p]
		i = p
	h[i] = v

static func _hpop(h: PackedInt64Array) -> int:
	var top := h[0]
	var v := h[h.size() - 1]
	h.resize(h.size() - 1)
	var n := h.size()
	if n == 0:
		return top
	var i := 0
	while true:
		var c := 2 * i + 1
		if c >= n:
			break
		if c + 1 < n and h[c + 1] < h[c]:
			c += 1
		if h[c] >= v:
			break
		h[i] = h[c]
		i = c
	h[i] = v
	return top

# --- Cargo ----------------------------------------------------------------------------------------------------

func add_rider(craft: int, u: int) -> void:
	var c: PackedInt32Array = cargo.get(craft, PackedInt32Array())
	var i := c.bsearch(u)
	c.insert(i, u)
	cargo[craft] = c
	riding[u] = craft

func drop_rider(u: int) -> void:
	var craft: int = riding.get(u, -1)
	if craft < 0:
		return
	riding.erase(u)
	var c: PackedInt32Array = cargo.get(craft, PackedInt32Array())
	var i := c.find(u)
	if i >= 0:
		c.remove_at(i)
	if c.is_empty():
		cargo.erase(craft)
	else:
		cargo[craft] = c

## Every craft's riders (the craft's cargo list is dropped; the caller puts each rider back on the map).
## navy-n5b: ship u's route is done (it arrived). Returns whether any route is left (army._sroute).
func end_route(u: int) -> bool:
	route.erase(u)
	return not route.is_empty()

func take_cargo(craft: int) -> PackedInt32Array:
	var c: PackedInt32Array = cargo.get(craft, PackedInt32Array())
	cargo.erase(craft)
	for u in c:
		riding.erase(u)
	return c

# --- Save / hash ----------------------------------------------------------------------------------------------

static func _sorted(d: Dictionary) -> Array:
	var ks := d.keys()
	ks.sort()
	return ks

func to_dict() -> Dictionary:
	var out := {}
	if not route.is_empty():
		var rd := {}
		for u in _sorted(route):
			rd[str(u)] = Array(route[u])
		out["r"] = rd
	if not cargo.is_empty():
		var cd := {}
		for u in _sorted(cargo):
			cd[str(u)] = Array(cargo[u])
		out["c"] = cd
	return out

func from_dict(d: Dictionary) -> void:
	route = {}
	cargo = {}
	riding = {}
	var rd: Dictionary = d.get("r", {})
	for k in rd:
		route[int(k)] = PackedInt32Array(rd[k])
	var cd: Dictionary = d.get("c", {})
	for k in cd:
		var c := PackedInt32Array(cd[k])
		c.sort()
		cargo[int(k)] = c
		for u in c:
			riding[u] = int(k)

## [route count, (row, record size, record...)..., cargo count, (craft, rider count, riders...)...], rows ascending.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if is_empty():
		return out
	out.append(route.size())
	for u in _sorted(route):
		var r: PackedInt32Array = route[u]
		out.append(u)
		out.append(r.size())
		out.append_array(r)
	out.append(cargo.size())
	for u in _sorted(cargo):
		var c: PackedInt32Array = cargo[u]
		out.append(u)
		out.append(c.size())
		out.append_array(c)
	return out
