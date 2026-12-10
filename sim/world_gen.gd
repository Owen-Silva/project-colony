extends RefCounted
## Deterministic terrain generator. Pure function of (seed, tile x, tile y).
## Thread-safe for concurrent generate_chunk() calls (FastNoiseLite sampling is const).
##
## East-west wrap: noise is sampled in 3D on a cylinder whose circumference is
## WORLD_W tiles (angle = 2*pi*x/W, radius = W/(2*pi)). One tile = one noise unit
## everywhere, and x = W is literally the same point as x = 0, so the seam is invisible.

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain

var seed: int
var _elev := FastNoiseLite.new()
var _river := FastNoiseLite.new()
var _moist := FastNoiseLite.new()
var _polar := FastNoiseLite.new()
var _radius: float
var _salt_cell: int
var _salt_tile: int
var _salt_dep: int
var _salt_dep_modern: int
## v0.2.1: the SALTPETER / OIL post-pass in deposit_cell (tests switch it off to compare against the old layer).
var modern_deposits := true
## lane civs: settlement sites (chunk key -> [[cx, cy, r], ...]) clear trees/bushes/boulders; set once by
## sim/civs/civs.gd before any of those chunks is used, read-only after (thread-safe). Empty = no civs.
var civ_sites := {}
const CivClear = preload("res://sim/civs/civ_clear.gd")

func _init(world_seed: int) -> void:
	seed = world_seed
	_radius = float(Defs.WORLD_W) / TAU
	_salt_cell = _mix(seed, 5)
	_salt_tile = _mix(seed, 6)
	_setup(_elev, 1, 1.0 / 320.0, 5)
	_setup(_river, 2, 1.0 / 260.0, 2)
	_setup(_moist, 3, 1.0 / 70.0, 3)
	_setup(_polar, 4, 1.0 / 40.0, 2)
	_salt_dep = _mix(seed, 7)
	_salt_dep_modern = _mix(seed, 8)    # v0.2.1 deposit post-pass: its own stream, never touches salts 1-7

func _setup(n: FastNoiseLite, salt: int, freq: float, octaves: int) -> void:
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = _mix(seed, salt)
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves

## Derive a 31-bit noise seed from the world seed + a salt (FastNoiseLite seeds are int32).
## Hand-rolled integer hash (not Godot's hash()) so worlds never change with an engine upgrade.
static func _mix(s: int, salt: int) -> int:
	var h := (s ^ (salt * 0x9E3779B1)) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff
	h = h ^ (h >> 16)
	return h & 0x7fffffff

## Raw elevation noise at a tile (used by the seam test and the classifier).
func elevation_at(x: int, y: int) -> float:
	var a := TAU * float(posmod(x, Defs.WORLD_W)) / float(Defs.WORLD_W)
	return _elev.get_noise_3d(_radius * cos(a), _radius * sin(a), float(y))

## Same as elevation_at but with an UNwrapped x (the cylinder makes x and x+W identical).
func elevation_at_raw(x: float, y: float) -> float:
	var a := TAU * x / float(Defs.WORLD_W)
	return _elev.get_noise_3d(_radius * cos(a), _radius * sin(a), y)

func terrain_at(x: int, y: int) -> int:
	if y < 0 or y >= Defs.WORLD_H:
		return T.ICE
	var a := TAU * float(posmod(x, Defs.WORLD_W)) / float(Defs.WORLD_W)
	var px := _radius * cos(a)
	var pz := _radius * sin(a)
	var t := _feature(_classify(px, pz, y, _polar_depth(px, pz)), posmod(x, Defs.WORLD_W), y)
	if not civ_sites.is_empty():   # lane civs: settlement clearings
		var cs = civ_sites.get((y / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + posmod(x, Defs.WORLD_W) / Defs.CHUNK_SIZE)
		if cs != null:
			t = CivClear.clear_tile(t, x, y, cs, _salt_tile)
	return t

## Tiles of one chunk, row-major (index = ly * CHUNK_SIZE + lx). cx wraps; cy must be in range.
func generate_chunk(cx: int, cy: int) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var out := PackedByteArray()
	out.resize(n * n)
	var x0 := posmod(cx, Defs.WORLD_WIDTH_CHUNKS) * n
	var y0 := cy * n
	var pxs := PackedFloat32Array(); pxs.resize(n)
	var pzs := PackedFloat32Array(); pzs.resize(n)
	var polar := PackedInt32Array(); polar.resize(n)
	var near_pole := y0 < Defs.POLAR_BAND + 64 or y0 + n > Defs.WORLD_H - Defs.POLAR_BAND - 64
	for lx in n:
		var a := TAU * float(x0 + lx) / float(Defs.WORLD_W)
		pxs[lx] = _radius * cos(a)
		pzs[lx] = _radius * sin(a)
		polar[lx] = _polar_depth(pxs[lx], pzs[lx]) if near_pole else Defs.POLAR_BAND
	var i := 0
	for ly in n:
		var y := y0 + ly
		for lx in n:
			out[i] = _feature(_classify(pxs[lx], pzs[lx], y, polar[lx]), x0 + lx, y)
			i += 1
	var cs = civ_sites.get(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS))   # lane civs
	if cs != null:
		CivClear.clear_chunk(out, x0, y0, cs, _salt_tile)
	return out

## Generated features on grass/forest: berry bushes and boulders, mostly in patches.
## Patches live on an 8x8-tile cell grid (WORLD_W is a multiple of 8, so cells wrap cleanly).
## Pure integer hashing of the wrapped tile, so it is deterministic and seam-safe.
func _feature(t: int, x: int, y: int) -> int:
	if t != T.GRASS and t != T.FOREST:
		return t
	var cell := _ihash(x >> 3, y >> 3, _salt_cell)
	var h := _ihash(x, y, _salt_tile) % 1000
	var bush_p := 110 if cell % 5 == 0 else 8
	if h < bush_p:
		return T.BUSH
	var boulder_p := 160 if (cell / 5) % 6 == 0 else 6
	if h >= 1000 - boulder_p:
		return T.BOULDER
	return t

static func _ihash(a: int, b: int, salt: int) -> int:
	var h := (a * 374761393 + b * 668265263 + salt) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

func _polar_depth(px: float, pz: float) -> int:
	return Defs.POLAR_BAND + int(_polar.get_noise_3d(px, pz, 0.0) * 48.0)

func _classify(px: float, pz: float, y: int, polar_depth: int) -> int:
	if y < polar_depth or y >= Defs.WORLD_H - polar_depth:
		return T.ICE
	var fy := float(y)
	var e := _elev.get_noise_3d(px, pz, fy)
	if e > 0.40:
		return T.MOUNTAIN
	if e < -0.36:
		return T.WATER
	if e < -0.31:
		return T.SAND
	if e < 0.30:
		var r := absf(_river.get_noise_3d(px, pz, fy))
		if r < 0.018:
			return T.WATER
		if r < 0.032:
			return T.SAND
	if e > 0.29:
		return T.ROCK
	if _moist.get_noise_3d(px, pz, fy) > 0.12:
		return T.FOREST
	return T.GRASS

# --- Ore deposits (a separate layer; terrain output above is untouched) -----------------------
## Chance (per 100) that a deposit cell holds a deposit, by the terrain at its centre.
const DEP_P_ROCK := 45        # centre on generated ROCK (hill tops)
const DEP_P_EDGE := 30        # centre on grass/forest/bush/boulder with ROCK or MOUNTAIN 6 tiles away
const DEP_P_PLAIN := 15       # centre on grass/forest/bush/boulder elsewhere
const DEP_MIN_TILES := 8

## The deposit of one DEPOSIT_CELL x DEPOSIT_CELL cell, or {} if none. Pure function of
## (seed, cell). ccx wraps modulo WORLD_W / DEPOSIT_CELL; ccy outside the world gives {}.
## Uses generated terrain only (player edits never move or remove a deposit).
## {id, kind (Defs.Deposit), cx, cy (centre tile, wrapped), tiles: Array[Vector2i] (row-major), amount}
func deposit_cell(ccx: int, ccy: int) -> Dictionary:
	var base := _deposit_cell_base(ccx, ccy)
	if not base.is_empty() or not modern_deposits:
		return base
	return _deposit_cell_modern(ccx, ccy)

## v0.2.1 post-pass (army-modern 3.3): a cell the iron/coal pass left EMPTY may hold a SALTPETER or OIL deposit.
## Own hash stream (_salt_dep_modern), so every iron/coal deposit (id, kind, centre, tiles, amount) is
## bit-identical to v0.2.0. Same shape and tile filter as the base pass. Saltpeter sits on dry ground (grass, bush,
## boulder, rock centre); oil on grass, forest or bush centres. Integer math only.
const DEP_P_SALTPETER := 9    # chance (per 100) an empty cell with a dry centre holds saltpeter
const DEP_P_OIL := 8          # ... and, on the next 100-roll band, oil

func _deposit_cell_modern(ccx: int, ccy: int) -> Dictionary:
	var c := Defs.DEPOSIT_CELL
	var cw := Defs.WORLD_W / c
	if ccy < 0 or ccy >= Defs.WORLD_H / c:
		return {}
	var wcx := posmod(ccx, cw)
	var h := _ihash(wcx, ccy, _salt_dep_modern)
	var cx := wcx * c + 3 + h % 10
	var cy := ccy * c + 3 + (h / 10) % 10
	var roll := (h / 100) % 100
	var kind := Defs.Deposit.NONE
	if roll < DEP_P_SALTPETER:
		kind = Defs.Deposit.SALTPETER
	elif roll < DEP_P_SALTPETER + DEP_P_OIL:
		kind = Defs.Deposit.OIL
	else:
		return {}
	var ct := terrain_at(cx, cy)
	if kind == Defs.Deposit.SALTPETER:
		if not (ct == T.GRASS or ct == T.BUSH or ct == T.BOULDER or ct == T.ROCK):
			return {}
	elif not (ct == T.GRASS or ct == T.FOREST or ct == T.BUSH):
		return {}
	var r := 2 + (h / 1000000) % 2
	var tiles: Array[Vector2i] = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if dx * dx + dy * dy > r * r + 1:
				continue
			var t := terrain_at(cx + dx, cy + dy)
			if t == T.GRASS or t == T.FOREST or t == T.ROCK or t == T.BUSH or t == T.BOULDER:
				tiles.append(Vector2i(posmod(cx + dx, Defs.WORLD_W), cy + dy))
	if tiles.size() < DEP_MIN_TILES:
		return {}
	var h2 := _ihash(h & 0xffff, h >> 16, _salt_dep_modern)
	var amount: int = int(Defs.DEPOSIT_AMOUNT[kind]) + h2 % (int(Defs.DEPOSIT_AMOUNT_VAR[kind]) + 1)
	return {"id": ccy * cw + wcx, "kind": kind, "cx": posmod(cx, Defs.WORLD_W), "cy": cy,
		"tiles": tiles, "amount": amount}

## The v0.2.0 iron/coal pass, unchanged.
func _deposit_cell_base(ccx: int, ccy: int) -> Dictionary:
	var c := Defs.DEPOSIT_CELL
	var cw := Defs.WORLD_W / c
	if ccy < 0 or ccy >= Defs.WORLD_H / c:
		return {}
	var wcx := posmod(ccx, cw)
	var h := _ihash(wcx, ccy, _salt_dep)
	var cx := wcx * c + 3 + h % 10
	var cy := ccy * c + 3 + (h / 10) % 10
	var roll := (h / 100) % 100
	var ct := terrain_at(cx, cy)
	if ct == T.ROCK:
		if roll >= DEP_P_ROCK:
			return {}
	elif ct == T.GRASS or ct == T.FOREST or ct == T.BUSH or ct == T.BOULDER:
		if roll >= maxi(DEP_P_EDGE, DEP_P_PLAIN):
			return {}
		if roll >= mini(DEP_P_EDGE, DEP_P_PLAIN):
			var hilly := false
			for o in [Vector2i(-6, 0), Vector2i(6, 0), Vector2i(0, -6), Vector2i(0, 6)]:
				var pt := terrain_at(cx + o.x, cy + o.y)
				if pt == T.ROCK or pt == T.MOUNTAIN:
					hilly = true
					break
			var p := DEP_P_EDGE if hilly else DEP_P_PLAIN
			if roll >= p:
				return {}
	else:
		return {}
	var kind: int = Defs.Deposit.COAL if (h / 10000) % 100 < 55 else Defs.Deposit.IRON
	var r := 2 + (h / 1000000) % 2
	var tiles: Array[Vector2i] = []
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if dx * dx + dy * dy > r * r + 1:
				continue
			var t := terrain_at(cx + dx, cy + dy)
			if t == T.GRASS or t == T.FOREST or t == T.ROCK or t == T.BUSH or t == T.BOULDER:
				tiles.append(Vector2i(posmod(cx + dx, Defs.WORLD_W), cy + dy))
	if tiles.size() < DEP_MIN_TILES:
		return {}
	var h2 := _ihash(h & 0xffff, h >> 16, _salt_dep)
	var amount: int = int(Defs.DEPOSIT_AMOUNT[kind]) + h2 % (int(Defs.DEPOSIT_AMOUNT_VAR[kind]) + 1)
	return {"id": ccy * cw + wcx, "kind": kind, "cx": posmod(cx, Defs.WORLD_W), "cy": cy,
		"tiles": tiles, "amount": amount}
