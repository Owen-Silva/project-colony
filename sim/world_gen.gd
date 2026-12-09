extends RefCounted
## Deterministic terrain generator. Pure function of (seed, tile x, tile y).
## Thread-safe for concurrent generate_chunk() / generate_chunk2() calls (FastNoiseLite sampling is const).
## BIO-GEN (BIOMES_CONTRACT.md section 12): gen_ver 1 = the frozen original worlds (bit-identical forever);
## gen_ver 2 = biome worlds: one pass per chunk decides terrain and the biome byte from the integer climate
## (sim/biomes/climate.gd). In gen 2, terrain_at / biome_at / deposit_cell keep a corner memo: main thread only.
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
## lane civs: settlement sites (chunk key -> [[cx, cy, r], ...]) clear trees/bushes/boulders; set once by
## sim/civs/civs.gd before any of those chunks is used, read-only after (thread-safe). Empty = no civs.
var civ_sites := {}
const CivClear = preload("res://sim/civs/civ_clear.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const HIGH_E := 14418                # = Climate.HIGH_E (e > 0.22 is high ground for the biome lookup)

## BIO-GEN: 1 = original worlds, 2 = biome worlds. Fixed for a world's life (saved as "gen").
var gen_ver := 1
## Gen 2: the home planet's Climate (null in gen 1). Loaded lazily: climate.gd preloads this script.
var climate = null
var _forest_thr := PackedFloat64Array()   # per biome id: moisture above this = FOREST (no row = 0.12)
var _river_w := PackedFloat64Array()      # per biome id: |river| below this = WATER (no row = 0.018)
var _river_s := PackedFloat64Array()      # per biome id: |river| below this = SAND (no row = 0.032)
var _cmemo := {}                          # gen 2 tile path: corner memo (main thread only), cleared at CMEMO_MAX
const CMEMO_MAX := 16384

func _init(world_seed: int, p_gen_ver: int = 1) -> void:
	seed = world_seed
	_radius = float(Defs.WORLD_W) / TAU
	_salt_cell = _mix(seed, 5)
	_salt_tile = _mix(seed, 6)
	_setup(_elev, 1, 1.0 / 320.0, 5)
	_setup(_river, 2, 1.0 / 260.0, 2)
	_setup(_moist, 3, 1.0 / 70.0, 3)
	_setup(_polar, 4, 1.0 / 40.0, 2)
	_salt_dep = _mix(seed, 7)
	gen_ver = p_gen_ver
	if gen_ver >= 2:
		climate = load("res://sim/biomes/climate.gd").new(seed)
		_forest_thr.resize(Biomes.COUNT)
		_river_w.resize(Biomes.COUNT)
		_river_s.resize(Biomes.COUNT)
		for b in Biomes.COUNT:
			var dt: int = Biomes.FOREST_DT.get(b, 0)
			var pm: int = Biomes.RIVER_PM.get(b, 1000)
			_forest_thr[b] = 0.12 if dt == 0 else 0.12 + dt / 1000.0
			_river_w[b] = 0.018 if pm == 1000 else 0.018 * pm / 1000.0
			_river_s[b] = 0.032 if pm == 1000 else 0.032 * pm / 1000.0

## A fresh generator for another thread: same seed, gen and settlement sites (the sites dict is shared, read-only).
func clone():
	var g = get_script().new(seed, gen_ver)
	g.civ_sites = civ_sites
	return g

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
	if gen_ver >= 2:
		var t2 := _tile2(posmod(x, Defs.WORLD_W), y) >> 8
		if not civ_sites.is_empty():   # lane civs: settlement clearings
			var cs2 = civ_sites.get((y / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + posmod(x, Defs.WORLD_W) / Defs.CHUNK_SIZE)
			if cs2 != null:
				t2 = CivClear.clear_tile(t2, x, y, cs2, _salt_tile)
		return t2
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
	if gen_ver >= 2:
		return generate_chunk2(cx, cy)[0]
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

## BIO-GEN gen 2: [terrain bytes, biome bytes] of one chunk in one pass (cx wraps; cy in range). Pure: thread-safe.
## Per tile: e_q = int(e * 65536) (0 on polar ice); the lookup biome lb (the hotspot's inside its disc, else the
## climate cell's plain or high-ground biome) sets the forest threshold and river widths; the biome byte equals
## Climate.biome_chunk(wrapped cx, cy, terrain, e_q) (taken before settlement clearing). Gen 1: [generate_chunk, zeros].
## eq_out (optional, size 1024): receives e_q per tile (tests).
func generate_chunk2(cx: int, cy: int, eq_out: PackedInt32Array = PackedInt32Array()) -> Array:
	var n := Defs.CHUNK_SIZE
	if gen_ver < 2:
		var z := PackedByteArray()
		z.resize(n * n)
		return [generate_chunk(cx, cy), z]
	var out := PackedByteArray()
	out.resize(n * n)
	var bio := PackedByteArray()
	bio.resize(n * n)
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
	var want_e := eq_out.size() == n * n
	var cells: PackedByteArray = climate.cell_chunk(x0, y0)
	var uni := cells.size() == 1
	var cell: int = cells[0]
	var luts: PackedByteArray = climate.luts
	var sp: Array = climate.hotspot(x0, y0)
	var spx := 0
	var spy := 0
	var spr2 := -1
	var spb := 0
	if not sp.is_empty():
		spx = sp[0]
		spy = sp[1]
		spr2 = int(sp[2]) * int(sp[2])
		spb = sp[3]
		var r: int = sp[2]
		if spx + r < x0 or spx - r > x0 + n - 1 or spy + r < y0 or spy - r > y0 + n - 1:
			spr2 = -1   # the disc misses this chunk
	var i := 0
	if uni and spr2 < 0:
		# Fast path (one climate cell, no hotspot disc): lookups hoisted per chunk, _classify2 inlined. Low ground
		# (e_q <= HIGH_E) means e < 0.2201, so the MOUNTAIN / ROCK tests can't fire; high ground means e >= 0.22, so
		# the WATER / SAND elevation tests can't. Bit-identical to the general loop below (pinned digests).
		var lp: int = luts[cell]
		var lh: int = luts[24 + cell]
		var ls: int = luts[48 + cell]
		var rw_p: float = _river_w[lp]
		var rs_p: float = _river_s[lp]
		var ft_p: float = _forest_thr[lp]
		var rw_h: float = _river_w[lh]
		var rs_h: float = _river_s[lh]
		var ft_h: float = _forest_thr[lh]
		var wh := Defs.WORLD_H
		for ly in n:
			var y := y0 + ly
			var fy := float(y)
			for lx in n:
				var pl: int = polar[lx]
				if y < pl or y >= wh - pl:
					out[i] = T.ICE
					bio[i] = lp
					if want_e:
						eq_out[i] = 0
					i += 1
					continue
				var px := pxs[lx]
				var pz := pzs[lx]
				var e := _elev.get_noise_3d(px, pz, fy)
				var e_q := int(e * 65536.0)
				var t: int
				if e_q > HIGH_E:
					bio[i] = lh
					if e > 0.40:
						t = T.MOUNTAIN
					else:
						t = -1
						if e < 0.30:
							var r := absf(_river.get_noise_3d(px, pz, fy))
							if r < rw_h:
								t = T.WATER
							elif r < rs_h:
								t = T.SAND
						if t < 0:
							if e > 0.29:
								t = T.ROCK
							elif _moist.get_noise_3d(px, pz, fy) > ft_h:
								t = T.FOREST
							else:
								t = T.GRASS
				else:
					if e < -0.36:
						t = T.WATER
					elif e < -0.31:
						t = T.SAND
					else:
						var r := absf(_river.get_noise_3d(px, pz, fy))
						if r < rw_p:
							t = T.WATER
						elif r < rs_p:
							t = T.SAND
						elif _moist.get_noise_3d(px, pz, fy) > ft_p:
							t = T.FOREST
						else:
							t = T.GRASS
					bio[i] = ls if t == T.SAND else lp
				out[i] = _feature(t, x0 + lx, y)
				if want_e:
					eq_out[i] = e_q
				i += 1
		var csu = civ_sites.get(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS))   # lane civs
		if csu != null:
			CivClear.clear_chunk(out, x0, y0, csu, _salt_tile)
		return [out, bio]
	for ly in n:
		var y := y0 + ly
		var fy := float(y)
		var dy2 := (y - spy) * (y - spy)
		for lx in n:
			if not uni:
				cell = cells[i]
			var disc := spr2 >= 0 and (x0 + lx - spx) * (x0 + lx - spx) + dy2 <= spr2
			var t: int
			var b: int
			if y < polar[lx] or y >= Defs.WORLD_H - polar[lx]:
				t = T.ICE
				b = spb if disc else luts[cell]
				if want_e:
					eq_out[i] = 0
			else:
				var px := pxs[lx]
				var pz := pzs[lx]
				var e := _elev.get_noise_3d(px, pz, fy)
				var e_q := int(e * 65536.0)
				var hi := e_q > HIGH_E
				var lb: int = spb if disc else luts[(24 if hi else 0) + cell]
				t = _classify2(px, pz, fy, e, lb)
				if disc and t != T.WATER:
					b = spb
				else:
					b = luts[(24 if hi else (48 if t == T.SAND else 0)) + cell]
				t = _feature(t, x0 + lx, y)
				if want_e:
					eq_out[i] = e_q
			out[i] = t
			bio[i] = b
			i += 1
	var cs = civ_sites.get(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS))   # lane civs
	if cs != null:
		CivClear.clear_chunk(out, x0, y0, cs, _salt_tile)
	return [out, bio]

## Gen 2 classifier below the polar test: gen 1's thresholds, shifted by the lookup biome's FOREST_DT / RIVER_PM.
func _classify2(px: float, pz: float, fy: float, e: float, lb: int) -> int:
	if e > 0.40:
		return T.MOUNTAIN
	if e < -0.36:
		return T.WATER
	if e < -0.31:
		return T.SAND
	if e < 0.30:
		var r := absf(_river.get_noise_3d(px, pz, fy))
		if r < _river_w[lb]:
			return T.WATER
		if r < _river_s[lb]:
			return T.SAND
	if e > 0.29:
		return T.ROCK
	if _moist.get_noise_3d(px, pz, fy) > _forest_thr[lb]:
		return T.FOREST
	return T.GRASS

## Gen 2 single tile (x wrapped, 0 <= y < WORLD_H): (terrain << 8) | biome, before settlement clearing; equal to
## generate_chunk2 there. Main thread only (corner memo).
func _tile2(x: int, y: int) -> int:
	if _cmemo.size() >= CMEMO_MAX:
		_cmemo.clear()
	var a := TAU * float(x) / float(Defs.WORLD_W)
	var px := _radius * cos(a)
	var pz := _radius * sin(a)
	var cell: int = climate.cell_at(x, y, _cmemo)
	var luts: PackedByteArray = climate.luts
	var disc := false
	var spb := 0
	var sp: Array = climate.hotspot(x, y)
	if not sp.is_empty():
		var dx: int = x - int(sp[0])
		var dy: int = y - int(sp[1])
		disc = dx * dx + dy * dy <= int(sp[2]) * int(sp[2])
		spb = sp[3]
	var near_pole := y < Defs.POLAR_BAND + 64 or y >= Defs.WORLD_H - Defs.POLAR_BAND - 64
	var pd := _polar_depth(px, pz) if near_pole else Defs.POLAR_BAND
	if y < pd or y >= Defs.WORLD_H - pd:
		return (T.ICE << 8) | (spb if disc else luts[cell])
	var fy := float(y)
	var e := _elev.get_noise_3d(px, pz, fy)
	var hi := int(e * 65536.0) > HIGH_E
	var lb: int = spb if disc else luts[(24 if hi else 0) + cell]
	var t := _classify2(px, pz, fy, e, lb)
	var b: int = spb if disc and t != T.WATER else luts[(24 if hi else (48 if t == T.SAND else 0)) + cell]
	return (_feature(t, x, y) << 8) | b

## Biome id at a tile (x wraps; y clamped into the map). Gen 1: 0 (TEMPERATE). Gen 2: main thread only.
func biome_at(x: int, y: int) -> int:
	if gen_ver < 2:
		return 0
	return _tile2(posmod(x, Defs.WORLD_W), clampi(y, 0, Defs.WORLD_H - 1)) & 255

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
	if gen_ver >= 2:   # BIO-GEN: the centre tile's biome splits iron / coal (Biomes.DEPOSIT; copper waits for BIO-VOLC)
		var bd: int = biome_at(cx, cy)
		if bd < Biomes.DEPOSIT.size():
			var row: Array = Biomes.DEPOSIT[bd]
			var w: int = int(row[0]) + int(row[1])
			kind = Defs.Deposit.COAL if ((h / 10000) % 100) * w < int(row[1]) * 100 else Defs.Deposit.IRON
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
