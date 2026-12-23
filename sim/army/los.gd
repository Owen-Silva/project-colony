extends RefCounted
## Terrain reads for the army (model 5.4): line of sight, cover, elevation (high ground), concealment and
## passability. Integer Bresenham over tiles, no floats. A small direct-mapped cache of world chunk arrays
## is valid for ONE tick (cleared by begin_tick), because the army runs before colony.step and nothing
## changes terrain inside Army.tick; after a load it is simply empty. Never saved.
## Walls (lane A3) plug in through `walls` (duck-typed; methods listed in ARMY_CONTRACT "Walls hook").

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain

const SLOTS := 64
var world = null
var walls = null:                   # A3 walls layer or null
	set(w):
		walls = w
		walls_free = w
## The same for tiles that are not in world.blocked. Everything of a civ's town in a fight is in there (war-l4), so
## town_fight.gd leaves only the colonies' own walls here: every step and sight line asks once instead of three times.
var walls_free = null
var _ck := PackedInt32Array()       # cached chunk key per slot (-1 empty)
var _cg := PackedInt32Array()       # generation the slot was filled in
var _ca: Array = []                 # PackedByteArray refs
var _gen := 1

func _init() -> void:
	_ck.resize(SLOTS); _ck.fill(-1)
	_cg.resize(SLOTS); _cg.fill(0)
	_ca.resize(SLOTS)

func begin_tick() -> void:
	_gen += 1

## Terrain id at tile (tx, ty); x wraps, out-of-world rows are ice.
func tile(tx: int, ty: int) -> int:
	if ty < 0 or ty >= Defs.WORLD_H:
		return T.ICE
	var wx := posmod(tx, Defs.WORLD_W)
	var cx := wx >> 5
	var cy := ty >> 5
	var key := cy * Defs.WORLD_WIDTH_CHUNKS + cx
	var s := (cx * 7 + cy * 13) & (SLOTS - 1)
	if _ck[s] != key or _cg[s] != _gen:
		_ca[s] = world.get_chunk(cx, cy)
		_ck[s] = key
		_cg[s] = _gen
	var c: PackedByteArray = _ca[s]
	return c[((ty & 31) << 5) | (wx & 31)]

## Can a unit of `fac` enter tile (tx, ty)? Terrain, building footprints and walls (gates pass owners).
func walkable(tx: int, ty: int, fac: int, swim: bool = false) -> bool:
	var wx := posmod(tx, Defs.WORLD_W)
	var t := T.ICE
	if ty >= 0 and ty < Defs.WORLD_H:
		# tile(tx, ty), inline (this runs for every tile a unit steps into and every melee slot it weighs)
		var cx := wx >> 5
		var cy := ty >> 5
		var s := (cx * 7 + cy * 13) & (SLOTS - 1)
		if _ck[s] != cy * Defs.WORLD_WIDTH_CHUNKS + cx or _cg[s] != _gen:
			_ca[s] = world.get_chunk(cx, cy)
			_ck[s] = cy * Defs.WORLD_WIDTH_CHUNKS + cx
			_cg[s] = _gen
		var c: PackedByteArray = _ca[s]
		t = c[((ty & 31) << 5) | (wx & 31)]
	if not Defs.PASSABLE[t] and not (swim and t == T.WATER):
		return false
	if world.blocked.has(ty * Defs.WORLD_W + wx):     # Defs.tkey(tx, ty)
		return false
	if walls_free != null and walls_free.blocks_move(tx, ty, fac):
		return false
	return true

## Elevation level of a tile: hills (rock) and tiles next to a mountain are high ground (1); towers and
## other raised structures from the walls layer can be higher.
func elev(tx: int, ty: int) -> int:
	var e := 0
	var wx := posmod(tx, Defs.WORLD_W)
	var lx := wx & 31
	var ly := ty & 31
	if ty >= 0 and ty < Defs.WORLD_H and lx > 0 and lx < 31 and ly > 0 and ly < 31:
		# the tile and its 4 neighbours lie in one chunk: read them from it at once (same answer as below)
		var cx := wx >> 5
		var cy := ty >> 5
		var s := (cx * 7 + cy * 13) & (SLOTS - 1)
		if _ck[s] != cy * Defs.WORLD_WIDTH_CHUNKS + cx or _cg[s] != _gen:
			_ca[s] = world.get_chunk(cx, cy)
			_ck[s] = cy * Defs.WORLD_WIDTH_CHUNKS + cx
			_cg[s] = _gen
		var c: PackedByteArray = _ca[s]
		var i := (ly << 5) | lx
		if c[i] == T.ROCK or c[i + 1] == T.MOUNTAIN or c[i - 1] == T.MOUNTAIN or c[i + 32] == T.MOUNTAIN or c[i - 32] == T.MOUNTAIN:
			e = 1
	else:
		var t := tile(tx, ty)
		if t == T.ROCK:
			e = 1
		elif tile(tx + 1, ty) == T.MOUNTAIN or tile(tx - 1, ty) == T.MOUNTAIN or tile(tx, ty + 1) == T.MOUNTAIN or tile(tx, ty - 1) == T.MOUNTAIN:
			e = 1
	if walls != null:
		e = maxi(e, walls.elev_at(tx, ty))
	return e

## Continuous water a swimmer would cross going in a straight line from tile (ax, ay) toward tile (bx, by): the
## water tiles counted from (ax, ay) on, stopping at the first dry tile, at (bx, by), or once past `cap`.
func water_run(ax: int, ay: int, bx: int, by: int, cap: int) -> int:
	var dx := Defs.wrap_dx(bx, ax)
	var dy := by - ay
	var steps := maxi(absi(dx), absi(dy))
	var nrun := 0
	for i in steps + 1:
		var tx := ax + (dx * i / steps if steps > 0 else 0)
		var ty := ay + (dy * i / steps if steps > 0 else 0)
		if tile(tx, ty) != T.WATER:
			break
		nrun += 1
		if nrun > cap:
			break
	return nrun

## The longest stretch of continuous water on the straight line from tile (ax, ay) to (bx, by) (both ends
## counted); stops counting once past `cap`.
func max_water_run(ax: int, ay: int, bx: int, by: int, cap: int) -> int:
	var dx := Defs.wrap_dx(bx, ax)
	var dy := by - ay
	var steps := maxi(absi(dx), absi(dy))
	var best := 0
	var cur := 0
	for i in steps + 1:
		var tx := ax + (dx * i / steps if steps > 0 else 0)
		var ty := ay + (dy * i / steps if steps > 0 else 0)
		if tile(tx, ty) == T.WATER:
			cur += 1
			if cur > best:
				best = cur
				if best > cap:
					break
		else:
			cur = 0
	return best

func conceal(tx: int, ty: int) -> int:
	return 1 if AD.CONCEAL_TERRAIN[tile(tx, ty)] else 0

## Army._enter's terrain checks for a step from tile (otx, oty) into (ntx, nty) in ONE call (pure perf: the same
## answers as walkable(ntx, nty, fac), then for a diagonal step walkable(ntx, oty, fac) and walkable(otx, nty, fac),
## then elev(ntx, nty) and conceal(ntx, nty)): -1 = it may not step there, else elev * 2 + conceal.
## The target tile is read once: its terrain id serves the passable check, the concealment and (inside a chunk)
## the high-ground check.
## A swimmer (`swim`, Units.swm) may also enter WATER: then the answer is WET (elevation 0, no concealment).
const WET := 0x10000
func enter_info(ntx: int, nty: int, otx: int, oty: int, fac: int, swim: bool = false) -> int:
	var wx := posmod(ntx, Defs.WORLD_W)
	var t := T.ICE
	var c := PackedByteArray()
	var lx := wx & 31
	var ly := nty & 31
	if nty >= 0 and nty < Defs.WORLD_H:
		var cx := wx >> 5
		var cy := nty >> 5
		var s := (cx * 7 + cy * 13) & (SLOTS - 1)
		if _ck[s] != cy * Defs.WORLD_WIDTH_CHUNKS + cx or _cg[s] != _gen:
			_ca[s] = world.get_chunk(cx, cy)
			_ck[s] = cy * Defs.WORLD_WIDTH_CHUNKS + cx
			_cg[s] = _gen
		c = _ca[s]
		t = c[(ly << 5) | lx]
	if not Defs.PASSABLE[t]:
		if not swim or t != T.WATER:
			return -1
		if walls != null and walls.blocks_move(ntx, nty, fac):
			return -1
		if ntx != otx and nty != oty and (not walkable(ntx, oty, fac, true) or not walkable(otx, nty, fac, true)):
			return -1
		return WET
	if world.blocked.has(nty * Defs.WORLD_W + wx):     # Defs.tkey(ntx, nty)
		return -1
	if walls_free != null and walls_free.blocks_move(ntx, nty, fac):
		return -1
	if ntx != otx and nty != oty and (not walkable(ntx, oty, fac, swim) or not walkable(otx, nty, fac, swim)):
		return -1     # no squeezing diagonally between two blocked tiles
	var e := 0
	if nty >= 0 and nty < Defs.WORLD_H and lx > 0 and lx < 31 and ly > 0 and ly < 31:
		var i := (ly << 5) | lx      # elev's one-chunk case on the bytes read above (c[i] == t)
		if t == T.ROCK or c[i + 1] == T.MOUNTAIN or c[i - 1] == T.MOUNTAIN or c[i + 32] == T.MOUNTAIN or c[i - 32] == T.MOUNTAIN:
			e = 1
		if walls_free != null:
			e = maxi(e, walls_free.elev_at(ntx, nty))
	else:
		e = elev(ntx, nty)
	return e * 2 + (1 if AD.CONCEAL_TERRAIN[t] else 0)

## Cover in bp for a target at SUB (vx, vy) shot from SUB (sx, sy): the best of its own tile (standing among
## trees) and the tile adjacent to it on the line toward the shooter (terrain, building footprint, wall).
## No cover when the shooter is within COVER_MIN_DIST (point blank). A `raised` shooter (higher than the target)
## sees over low cover (model 5.4: palisade, building, boulder, tree, bush; anything <= AD.RAISED_SEES_OVER).
func cover(sx: int, sy: int, vx: int, vy: int, raised: bool = false) -> int:
	var dx := Defs.wrap_delta_sub(sx, vx)
	var dy := sy - vy
	if absi(dx) <= AD.COVER_MIN_DIST and absi(dy) <= AD.COVER_MIN_DIST:
		return 0
	var tx := vx >> 8
	var ty := vy >> 8
	var d := dir8(dx, dy)
	var ax: int = tx + DX8[d]
	var ay: int = ty + DY8[d]
	var c: int = AD.TERRAIN_COVER[tile(tx, ty)]
	var c2: int = AD.TERRAIN_COVER[tile(ax, ay)]
	if c2 > c:
		c = c2
	if world.blocked.has(Defs.tkey(ax, ay)) and AD.BUILDING_COVER > c:
		c = AD.BUILDING_COVER
	if walls != null:
		c = maxi(c, walls.cover_at(ax, ay))
	if raised and c <= AD.RAISED_SEES_OVER:
		return 0
	return c

## Line of sight between tiles a and b (x wraps the short way). Blockers: mountains and ice, building
## footprints, wall pieces that block sight (except right next to either end: shooting over a parapet),
## and dense forest (3 forest tiles in a row). A raised end (elevation >= 1) sees over forest.
func line(ax: int, ay: int, bx: int, by: int, raised: bool) -> bool:
	var dx := Defs.wrap_dx(bx, ax)
	var dy := by - ay
	var sx := 1 if dx > 0 else -1
	var sy := 1 if dy > 0 else -1
	var adx := absi(dx)
	var ady := absi(dy)
	var err := adx - ady
	var cx := ax
	var cy := ay
	var steps := maxi(adx, ady)
	var forest := 0
	var blocked: Dictionary = world.blocked
	for i in range(1, steps):
		var e2 := 2 * err
		if e2 > -ady:
			err -= ady
			cx += sx
		if e2 < adx:
			err += adx
			cy += sy
		# tile(cx, cy) and Defs.tkey(cx, cy), inline (a row off the world is ice: blocked before the key is needed)
		if cy < 0 or cy >= Defs.WORLD_H:
			return false
		var wx := posmod(cx, Defs.WORLD_W)
		var kx := wx >> 5
		var ky := cy >> 5
		var sl := (kx * 7 + ky * 13) & (SLOTS - 1)
		if _ck[sl] != ky * Defs.WORLD_WIDTH_CHUNKS + kx or _cg[sl] != _gen:
			_ca[sl] = world.get_chunk(kx, ky)
			_ck[sl] = ky * Defs.WORLD_WIDTH_CHUNKS + kx
			_cg[sl] = _gen
		var ch: PackedByteArray = _ca[sl]
		var t: int = ch[((cy & 31) << 5) | (wx & 31)]
		if t == T.MOUNTAIN or t == T.ICE:
			return false
		if blocked.has(cy * Defs.WORLD_W + wx):
			return false
		if t == T.FOREST and not raised:
			forest += 1
			if forest >= 3:
				return false
		else:
			forest = 0
		if walls_free != null and i > 1 and i < steps - 1 and walls_free.blocks_los(cx, cy):
			return false
	return true

## First tile on the straight line from a to b (excluding a, including b) that a unit of `fac` cannot
## enter, as a tile key; -1 if the whole line is walkable. A diagonal step also needs both side tiles open (as in
## Army._enter). Used for melee slot reachability and breaching.
func first_block(ax: int, ay: int, bx: int, by: int, fac: int) -> int:
	var dx := Defs.wrap_dx(bx, ax)
	var dy := by - ay
	var sx := 1 if dx > 0 else -1
	var sy := 1 if dy > 0 else -1
	var adx := absi(dx)
	var ady := absi(dy)
	var err := adx - ady
	var cx := ax
	var cy := ay
	for i in maxi(adx, ady):
		var e2 := 2 * err
		var px := cx
		var py := cy
		if e2 > -ady:
			err -= ady
			cx += sx
		if e2 < adx:
			err += adx
			cy += sy
		if not walkable(cx, cy, fac):
			return Defs.tkey(cx, cy)
		if cx != px and cy != py:
			# a diagonal step needs both side tiles open (no squeezing between two blocked corners)
			if not walkable(cx, py, fac):
				return Defs.tkey(cx, py)
			if not walkable(px, cy, fac):
				return Defs.tkey(px, cy)
	return -1

# Octant 0 = east (+x), then clockwise on screen (y down): 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE.
const DX8 := [1, 1, 0, -1, -1, -1, 0, 1]
const DY8 := [0, 1, 1, 1, 0, -1, -1, -1]

static func dir8(dx: int, dy: int) -> int:
	var ax := absi(dx)
	var ay := absi(dy)
	if ax * 5 > ay * 12:
		return 0 if dx >= 0 else 4
	if ay * 5 > ax * 12:
		return 2 if dy >= 0 else 6
	if dx >= 0:
		return 1 if dy >= 0 else 7
	return 3 if dy >= 0 else 5
