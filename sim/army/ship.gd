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
