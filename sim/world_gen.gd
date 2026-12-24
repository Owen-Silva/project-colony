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
var _salt_dep_modern: int
## v0.2.1: the SALTPETER / OIL post-pass in deposit_cell (tests switch it off to compare against the old layer).
var modern_deposits := true
## lane civs: settlement sites (chunk key -> [[cx, cy, r], ...]) clear trees/bushes/boulders; set once by
## sim/civs/civs.gd before any of those chunks is used, read-only after (thread-safe). Empty = no civs.
var civ_sites := {}
const CivClear = preload("res://sim/civs/civ_clear.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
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

## OCEANS (gen 2 only): a low-frequency continent mask on a 64-tile node grid (node (i, j) = tile (64 i, 64 j),
## i wraps at OC_NX, j = 0..OC_NY - 1). Per tile c = integer bilinear of the 4 node values (q16); the tile's
## effective value ce = c + clamp(e_q, +-OC_EB) / 4 (the elevation roughens the coast). ce < OC_SEA: ocean WATER
## (biome = the cell's plain biome, e_q reported 0); ce < OC_SEA + OC_BEACH: beach (GRASS / FOREST -> SAND, before
## features); else the normal gen 2 classification. Polar ice wins over all of it. Gen 1 never reads any of this.
## Chunk precheck from the 4 nodes of its 64-cell: all land (fast path unchanged), all deep (no noise sampled) or
## coast (per tile). Landmass labels (land_label) flood the core nodes (c >= OC_CORE: never ocean, whatever e is).
var _cont := FastNoiseLite.new()
var _omemo := {}                          # gen 2 tile path: node memo (main thread only)
var _lm_lab := PackedInt32Array()         # landmass label per node (-1 = not core); built lazily, main thread
var _lm_size := PackedInt32Array()        # nodes per label
var _lm_node := PackedInt32Array()        # node values (the labels' copy)
## Label of the landmass every player, AI colony and bandit camp must share (set by the sim from the pid-0 home;
## -1 = no rule). Not saved: derived from the seed and the home on every new game / load.
var home_land := -1
const OC_SALT := 8
const OC_FREQ := 1.0 / 2600.0
const OC_OCT := 3
const OC_G := 64
const OC_NX := 320                        # Defs.WORLD_W / OC_G
const OC_NY := 161                        # Defs.WORLD_H / OC_G + 1
const OC_SEA := 3277                      # 0.05: ce below = ocean
const OC_BEACH := 393                     # 0.006: the beach band above the sea line
const OC_EB := 32768                      # elevation clamp (0.5) before the /4
const OC_EK := 8192                       # OC_EB / 4: the most e can move ce
const OC_CORE := OC_SEA + OC_BEACH + OC_EK   # node / tile c at or above: land (or lake / river / hill), never ocean
const OC_DEEP := OC_SEA - 6000            # c below (on ocean water): drawn as deep water
const OC_LAT := 8                         # landmass nodes stay this many rows (512 tiles) from the poles

## SPACE (gen 2 only): the planet's settings (sim/space/planet_params.gd), read-only. Empty = the home planet or neutral
## settings: every number below keeps its default, so the world is byte for byte the one without settings.
var params := {}
var water := 0                            # params.water: -1 little, 0 home, 1 a lot (part of every node cache key)
var refused := ""                         # why the settings cannot make a surface ("" = fine); nothing is generated then
var _oc_add := 0                          # added to every continent node (q16): + = more land
var _bush := PackedInt32Array([110, 8])          # bushes per mille of open tiles: [in a patch, elsewhere]
var _dep_p := PackedInt32Array([DEP_P_ROCK, DEP_P_EDGE, DEP_P_PLAIN, DEP_P_SALTPETER, DEP_P_OIL])
const OC_WATER_STEP := 8000               # node shift per water step (0.12)
const WATER_RIVER_PM := [450, 1000, 1700]        # river width per mille by water + 1
const MOIST_RIVER_PM := [800, 1000, 1200]        # ... and by moist + 1
const RIVER_PM_MAX := 2800
const MOIST_FOREST_DT := 50               # forest threshold (x 1/1000) per dry step
const DENSITY_FOREST_DT := [0, 110, -110]        # ... by flora density (normal, sparse, dense)
const FOREST_DT_MIN := -200
const FOREST_DT_MAX := 200                # never fewer trees than the home desert: a landing needs wood
const MIX_BUSH := [[110, 8], [70, 20], [170, 3]] # by flora mix: usual patches, spread out, a few thick patches
const DENSITY_BUSH_PM := [1000, 600, 1500]
const DEPOSITS_PM := [1000, 500, 1600]    # deposit chances by Mod.DEPOSITS (normal, poor, rich)

## "" when p_params can make a world of generator p_gen_ver, else why not. Ask before building a planet from settings:
## a gas giant (no biomes) has no surface.
static func refusal(p_gen_ver: int, p_params: Dictionary) -> String:
	if p_params.is_empty():
		return ""
	if p_gen_ver < 2:
		return "planet settings need generator 2, not %d" % p_gen_ver
	var why := Params.problem(p_params)
	if why != "":
		return "bad planet settings: " + why
	if p_params.biomes.is_empty():
		return "this planet has no surface (a gas giant): nothing to generate"
	return ""

## The save's "params" (all but the biomes, which every gen 2 save already has): plain JSON values. Written only for
## planets with settings; {} = the home planet, so its saves keep their exact bytes.
func params_to_save() -> Dictionary:
	if params.is_empty():
		return {}
	var d := {"pal": params.pal.hex_encode()}
	for k in PARAMS_INTS:
		d[k] = params[k]
	return d

## Back to a PlanetParams dictionary ({} from {}: a save without the field is a home planet).
static func params_from_save(biome_set: PackedByteArray, d: Dictionary) -> Dictionary:
	if d.is_empty():
		return {}
	var p := {"biomes": biome_set, "pal": String(d.get("pal", "")).hex_decode()}
	for k in PARAMS_INTS:
		p[k] = int(d.get(k, 0))
	return p

const PARAMS_INTS := ["sky", "flora", "warmth", "moist", "water", "mods"]

## Looks and modifiers for the view and the rules that will read them; the generator uses none of pal / sky, and only
## Mod.DEPOSITS of the modifiers. pal: one byte per biome slot (planet_params.gd's layout).
func planet_pal() -> PackedByteArray:
	if not params.is_empty():
		return params.pal
	var z := PackedByteArray()
	z.resize(climate.biomes.size() if climate != null else 1)
	return z

func planet_sky() -> int:
	return params.get("sky", 0)

func planet_mods() -> int:
	return params.get("mods", 0)

## biome_set (gen 2): the planet's start set; empty = Climate's default roll (roll_start_set: the pre-BIO-WIDE
## worlds). Sim.new_game passes the wide roll for new worlds; Sim.from_dict passes the saved "biomes".
## p_params (gen 2): a whole PlanetParams dictionary; its biomes replace biome_set. Settings that cannot make a surface
## (refusal) are refused: an error, `refused` set, and every chunk comes back empty.
func _init(world_seed: int, p_gen_ver: int = 1, biome_set: PackedByteArray = PackedByteArray(), p_params: Dictionary = {}) -> void:
	seed = world_seed
	refused = refusal(p_gen_ver, p_params)
	if refused != "":
		gen_ver = p_gen_ver
		params = p_params
		push_error("WorldGen: " + refused)
		return
	if not p_params.is_empty():
		biome_set = p_params.biomes
		if not Params.is_neutral(p_params):
			params = p_params.duplicate(true)
			params.make_read_only()
	_radius = float(Defs.WORLD_W) / TAU
	_salt_cell = _mix(seed, 5)
	_salt_tile = _mix(seed, 6)
	_setup(_elev, 1, 1.0 / 320.0, 5)
	_setup(_river, 2, 1.0 / 260.0, 2)
	_setup(_moist, 3, 1.0 / 70.0, 3)
	_setup(_polar, 4, 1.0 / 40.0, 2)
	_salt_dep = _mix(seed, 7)
	_salt_dep_modern = _mix(seed, 9)    # v0.2.1 deposit post-pass: its own stream (salts 1-8 taken; 8 = gen-2 oceans OC_SALT)
	gen_ver = p_gen_ver
	if gen_ver >= 2:
		_setup(_cont, OC_SALT, OC_FREQ, OC_OCT)
		climate = load("res://sim/biomes/climate.gd").new(seed, biome_set, int(params.get("warmth", 0)), int(params.get("moist", 0)))
		_forest_thr.resize(Biomes.COUNT)
		_river_w.resize(Biomes.COUNT)
		_river_s.resize(Biomes.COUNT)
		var dt_add := 0
		var river_pm := 1000
		if not params.is_empty():
			var density := Params.flora_density(params.flora)
			water = params.water
			_oc_add = -water * OC_WATER_STEP
			river_pm = WATER_RIVER_PM[water + 1] * MOIST_RIVER_PM[params.moist + 1] / 1000
			dt_add = DENSITY_FOREST_DT[density] - params.moist * MOIST_FOREST_DT
			for k in 2:
				_bush[k] = MIX_BUSH[Params.flora_mix(params.flora)][k] * DENSITY_BUSH_PM[density] / 1000
			for k in _dep_p.size():
				_dep_p[k] = _dep_p[k] * DEPOSITS_PM[Biomes.mod_get(params.mods, Biomes.Mod.DEPOSITS)] / 1000
		for b in Biomes.COUNT:
			var dt: int = Biomes.FOREST_DT.get(b, 0)
			var pm: int = Biomes.RIVER_PM.get(b, 1000)
			if dt_add != 0:
				dt = clampi(dt + dt_add, FOREST_DT_MIN, FOREST_DT_MAX)
			if river_pm != 1000:
				pm = mini(pm * river_pm / 1000, RIVER_PM_MAX)
			_forest_thr[b] = 0.12 if dt == 0 else 0.12 + dt / 1000.0
			_river_w[b] = 0.018 if pm == 1000 else 0.018 * pm / 1000.0
			_river_s[b] = 0.032 if pm == 1000 else 0.032 * pm / 1000.0

## A fresh generator for another thread: same seed, gen, planet settings and settlement sites (the sites dict is shared, read-only).
func clone():
	var g = get_script().new(seed, gen_ver, climate.biomes if climate != null else PackedByteArray(), params)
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
		if climate == null:
			return T.ICE   # refused settings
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
	if gen_ver >= 2 or refused != "":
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
	if refused != "":
		return [PackedByteArray(), PackedByteArray()]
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
	# OCEANS: the 4 nodes of the chunk's 64-cell (a chunk lies inside one cell) bound c over the chunk
	var oi := x0 >> 6
	var oj := y0 >> 6
	var n00 := _onode(oi, oj)
	var n10 := _onode(oi + 1, oj)
	var n01 := _onode(oi, oj + 1)
	var n11 := _onode(oi + 1, oj + 1)
	var om := 0                               # 0 = all land, 1 = coast (per tile), 2 = all ocean
	if maxi(maxi(n00, n10), maxi(n01, n11)) + OC_EK < OC_SEA:
		om = 2
	elif mini(mini(n00, n10), mini(n01, n11)) - OC_EK < OC_SEA + OC_BEACH:
		om = 1
	var ofx := x0 & 63
	var ofy := y0 & 63
	var i := 0
	if om == 2:
		# Deep chunk: no noise sampled. Ocean WATER (plain biome, e_q 0); polar ice as everywhere.
		for ly in n:
			var y := y0 + ly
			var dy2 := (y - spy) * (y - spy)
			for lx in n:
				if not uni:
					cell = cells[i]
				if y < polar[lx] or y >= Defs.WORLD_H - polar[lx]:
					out[i] = T.ICE
					var dsc := spr2 >= 0 and (x0 + lx - spx) * (x0 + lx - spx) + dy2 <= spr2
					bio[i] = spb if dsc else luts[cell]
				else:
					out[i] = T.WATER
					bio[i] = luts[cell]
				if want_e:
					eq_out[i] = 0
				i += 1
		var csd = civ_sites.get(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS))   # lane civs
		if csd != null:
			CivClear.clear_chunk(out, x0, y0, csd, _salt_tile)
		return [out, bio]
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
			var oyc := ofy + ly
			var ocl := n00 * (64 - oyc) + n01 * oyc      # OCEANS: the row's left / right edge values (x 4096)
			var ocr := n10 * (64 - oyc) + n11 * oyc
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
				var beach := false
				if om == 1:
					var ce := ((ocl * (64 - ofx - lx) + ocr * (ofx + lx)) >> 12) + (clampi(e_q, -OC_EB, OC_EB) >> 2)
					if ce < OC_SEA:
						out[i] = T.WATER
						bio[i] = lp
						if want_e:
							eq_out[i] = 0
						i += 1
						continue
					beach = ce < OC_SEA + OC_BEACH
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
					if beach and (t == T.GRASS or t == T.FOREST):
						t = T.SAND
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
					if beach and (t == T.GRASS or t == T.FOREST):
						t = T.SAND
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
				var ce := OC_CORE
				if om == 1:
					ce = _oc(n00, n10, n01, n11, ofx + lx, ofy + ly) + (clampi(e_q, -OC_EB, OC_EB) >> 2)
				if ce < OC_SEA:   # OCEANS: ocean water (plain biome, e_q 0)
					t = T.WATER
					b = luts[cell]
					if want_e:
						eq_out[i] = 0
				else:
					var hi := e_q > HIGH_E
					var lb: int = spb if disc else luts[(24 if hi else 0) + cell]
					t = _classify2(px, pz, fy, e, lb)
					if ce < OC_SEA + OC_BEACH and (t == T.GRASS or t == T.FOREST):
						t = T.SAND   # OCEANS: beach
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

## v0.2.3 JOINBIOME: generate_chunk2(cx, cy)[1] (the biome bytes) without the terrain: bit-identical, cheaper. The
## biome byte needs only the elevation (ocean line, high ground) and, where the tile's candidate biomes differ, whether
## the classifier would say WATER or SAND (the river noise); never the moisture, the features or settlement clearing
## (biomes are taken before both). A tile whose candidates (luts[c], luts[24 + c], luts[48 + c], the disc's biome) are
## all one biome samples no noise. Gen 1: zeros. Pure: thread-safe. Pinned by tests/test_landing_perf.gd.
func biome_chunk2(cx: int, cy: int) -> PackedByteArray:
	return _bio2(cx, cy, same_ids())

## JOINBIOME: km[generate_chunk2(cx, cy)[1][i]] per tile (km: 256 bytes, e.g. Biomes.land_mild_table()), exact, and
## cheaper than mapping biome_chunk2: a tile whose candidate biomes all map to one value samples no noise.
func mapped_chunk2(cx: int, cy: int, km: PackedByteArray) -> PackedByteArray:
	return _bio2(cx, cy, km)

static var _id256 := PackedByteArray()

static func same_ids() -> PackedByteArray:
	if _id256.is_empty():
		_id256 = PackedByteArray(range(256))
	return _id256

## biome_chunk2's body: every output is one of the tile's candidate biomes (lp / lh / ls / the disc's), written mapped
## through km and compared mapped (so a tile settles as soon as its candidates' km values agree); the river widths
## still use the real lookup biome.
func _bio2(cx: int, cy: int, km: PackedByteArray) -> PackedByteArray:
	var n := Defs.CHUNK_SIZE
	var bio := PackedByteArray()
	if refused != "":
		return bio
	bio.resize(n * n)
	if gen_ver < 2:
		return bio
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
	var lp: int = luts[cell]
	var lh: int = luts[24 + cell]
	var kp: int = km[lp]
	var kh: int = km[lh]
	var ks: int = km[luts[48 + cell]]
	var kb: int = km[spb]
	if uni and spr2 < 0 and kh == kp and ks == kp:
		bio.fill(kp)   # every tile reads lp (mapped) whatever its terrain (ice, ocean, land)
		return bio
	var oi := x0 >> 6
	var oj := y0 >> 6
	var n00 := _onode(oi, oj)
	var n10 := _onode(oi + 1, oj)
	var n01 := _onode(oi, oj + 1)
	var n11 := _onode(oi + 1, oj + 1)
	var om := 0                               # as generate_chunk2: 0 = all land, 1 = coast (per tile), 2 = all ocean
	if maxi(maxi(n00, n10), maxi(n01, n11)) + OC_EK < OC_SEA:
		om = 2
	elif mini(mini(n00, n10), mini(n01, n11)) - OC_EK < OC_SEA + OC_BEACH:
		om = 1
	var ofx := x0 & 63
	var ofy := y0 & 63
	var wh := Defs.WORLD_H
	var i := 0
	for ly in n:
		var y := y0 + ly
		var fy := float(y)
		var dy2 := (y - spy) * (y - spy)
		var oyc := ofy + ly
		var ocl := n00 * (64 - oyc) + n01 * oyc      # the row's left / right edge values (x 4096), as _oc
		var ocr := n10 * (64 - oyc) + n11 * oyc
		for lx in n:
			if not uni:
				cell = cells[i]
				lp = luts[cell]
				lh = luts[24 + cell]
				kp = km[lp]
				kh = km[lh]
				ks = km[luts[48 + cell]]
			var disc := spr2 >= 0 and (x0 + lx - spx) * (x0 + lx - spx) + dy2 <= spr2
			var pl: int = polar[lx]
			if y < pl or y >= wh - pl:
				bio[i] = kb if disc else kp       # polar ice
				i += 1
				continue
			if om == 2 or (kh == kp and (ks == kp if not disc else kb == kp)):
				bio[i] = kp                       # deep ocean, or every candidate is lp
				i += 1
				continue
			var px := pxs[lx]
			var pz := pzs[lx]
			var e := _elev.get_noise_3d(px, pz, fy)
			var e_q := int(e * 65536.0)
			var beach := false
			if om == 1:
				var ce := ((ocl * (64 - ofx - lx) + ocr * (ofx + lx)) >> 12) + (clampi(e_q, -OC_EB, OC_EB) >> 2)
				if ce < OC_SEA:
					bio[i] = kp                   # ocean water: the plain biome
					i += 1
					continue
				beach = ce < OC_SEA + OC_BEACH
			var hi := e_q > HIGH_E
			var bg: int = kh if hi else kp              # WATER's biome (and every terrain's off the disc but SAND)
			var bo: int = kb if disc else bg            # any terrain but WATER / SAND
			var bs: int = kb if disc else (kh if hi else ks)   # SAND
			if bg == bo and bs == bo:
				bio[i] = bo
				i += 1
				continue
			# _classify2 (lookup biome = the disc's or bg) cut to WATER / SAND / other, then the beach (GRASS / FOREST -> SAND)
			var b := bo
			if e < -0.36:
				b = bg
			elif e < -0.31:
				b = bs
			elif e < 0.30:
				var lb: int = spb if disc else (lh if hi else lp)
				var r := absf(_river.get_noise_3d(px, pz, fy))
				if r < _river_w[lb]:
					b = bg
				elif r < _river_s[lb]:
					b = bs
				elif beach and e <= 0.29:   # e > 0.29 is ROCK, else GRASS / FOREST: the beach makes it SAND
					b = bs
			bio[i] = b
			i += 1
	return bio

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
	var e_q := int(e * 65536.0)
	var ce := cont_c(x, y) + (clampi(e_q, -OC_EB, OC_EB) >> 2)   # OCEANS (same values as generate_chunk2)
	if ce < OC_SEA:
		return (T.WATER << 8) | luts[cell]
	var hi := e_q > HIGH_E
	var lb: int = spb if disc else luts[(24 if hi else 0) + cell]
	var t := _classify2(px, pz, fy, e, lb)
	if ce < OC_SEA + OC_BEACH and (t == T.GRASS or t == T.FOREST):
		t = T.SAND
	var b: int = spb if disc and t != T.WATER else luts[(24 if hi else (48 if t == T.SAND else 0)) + cell]
	return (_feature(t, x, y) << 8) | b

# --- OCEANS (gen 2): continent mask, landmass labels, coast helpers --------------------------------------------

## Continent value of node (i, j) (i wraps; 0 <= j < OC_NY), q16. Pure: thread-safe. The planet's water setting shifts
## it here, the one source of every node value, so all readers of the OC_* limits agree.
func _onode(i: int, j: int) -> int:
	var a := TAU * float(posmod(i, OC_NX) * OC_G) / float(Defs.WORLD_W)
	return int(_cont.get_noise_3d(_radius * cos(a), _radius * sin(a), float(j * OC_G)) * 65536.0) + _oc_add

## Integer bilinear of a cell's 4 node values at (fx, fy) in 0..63. Every path uses this exact expression.
static func _oc(n00: int, n10: int, n01: int, n11: int, fx: int, fy: int) -> int:
	return ((n00 * (64 - fy) + n01 * fy) * (64 - fx) + (n10 * (64 - fy) + n11 * fy) * fx) >> 12

## Node value via the label grid when built, else the node memo. Main thread only.
func _onode_m(i: int, j: int) -> int:
	var k := j * OC_NX + posmod(i, OC_NX)
	if not _lm_node.is_empty():
		return _lm_node[k]
	var v = _omemo.get(k)
	if v == null:
		if _omemo.size() >= CMEMO_MAX:
			_omemo.clear()
		v = _onode(i, j)
		_omemo[k] = v
	return v

## Continent value c at a tile (x wraps; y clamped), q16. Main thread only.
func cont_c(x: int, y: int) -> int:
	x = posmod(x, Defs.WORLD_W)
	y = clampi(y, 0, Defs.WORLD_H - 1)
	var i := x >> 6
	var j := y >> 6
	return _oc(_onode_m(i, j), _onode_m(i + 1, j), _onode_m(i, j + 1), _onode_m(i + 1, j + 1), x & 63, y & 63)

## True on an ocean tile (gen 2: generated ocean WATER; lakes and rivers are not ocean). Main thread only.
func is_ocean(x: int, y: int) -> bool:
	if gen_ver < 2 or y < 0 or y >= Defs.WORLD_H:
		return false
	if (_tile2(posmod(x, Defs.WORLD_W), y) >> 8) != T.WATER:
		return false
	var e_q := int(elevation_at(x, y) * 65536.0)
	return cont_c(x, y) + (clampi(e_q, -OC_EB, OC_EB) >> 2) < OC_SEA

## Renderer: 1 per tile of the w x h rect at (x0, y0) (x wraps; rows off the map = 0) whose c is below OC_DEEP
## (drawn as deep water where the tile is water), else 0. Gen 1: all 0. Pure (own node cache): thread-safe.
func ocean_deep_rect(x0: int, y0: int, w: int, h: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h)
	if gen_ver < 2:
		return out
	var nc := {}
	# c is a bilinear blend of its cell's nodes: when every node the rect touches is on one side, so is every tile
	var lo := 1 << 30
	var hi := -(1 << 30)
	for j in range(clampi(y0, 0, Defs.WORLD_H - 1) >> 6, (clampi(y0 + h - 1, 0, Defs.WORLD_H - 1) >> 6) + 2):
		for i in range(x0 >> 6, ((x0 + w - 1) >> 6) + 2):
			var v := _onode(i, j)
			lo = mini(lo, v)
			hi = maxi(hi, v)
	if lo >= OC_DEEP:
		return out
	var k := 0
	for ry in h:
		var y := y0 + ry
		if y < 0 or y >= Defs.WORLD_H:
			k += w
			continue
		var j := y >> 6
		var fy := y & 63
		for rx in w:
			var x := posmod(x0 + rx, Defs.WORLD_W)
			var i := x >> 6
			var ck := j * OC_NX + i
			var nd = nc.get(ck)
			if nd == null:
				nd = PackedInt32Array([_onode(i, j), _onode(i + 1, j), _onode(i, j + 1), _onode(i + 1, j + 1)])
				nc[ck] = nd
			if _oc(nd[0], nd[1], nd[2], nd[3], x & 63, fy) < OC_DEEP:
				out[k] = 1
			k += 1
	return out

func _lm_core(k: int) -> bool:
	var j := k / OC_NX
	return j >= OC_LAT and j < OC_NY - OC_LAT and _lm_node[k] >= OC_CORE

## Landmass labels: every node value, then 4-neighbour floods (x wraps) over the core nodes. ~51.5k noise samples,
## once per world. Main thread only.
func _lm_build() -> void:
	var nn := OC_NX * OC_NY
	_lm_node.resize(nn)
	for j in OC_NY:
		for i in OC_NX:
			_lm_node[j * OC_NX + i] = _onode(i, j)
	_omemo.clear()
	_lm_lab.resize(nn)
	_lm_lab.fill(-1)
	_lm_size = PackedInt32Array()
	var stack := PackedInt32Array()
	for k in nn:
		if _lm_lab[k] >= 0 or not _lm_core(k):
			continue
		var lab := _lm_size.size()
		var cnt := 0
		_lm_lab[k] = lab
		stack.append(k)
		while not stack.is_empty():
			var q: int = stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			cnt += 1
			var qi := q % OC_NX
			var qj := q / OC_NX
			for d in 4:
				var ni := qi + (1 if d == 0 else (-1 if d == 1 else 0))
				var nj := qj + (1 if d == 2 else (-1 if d == 3 else 0))
				if nj < 0 or nj >= OC_NY:
					continue
				var nk := nj * OC_NX + posmod(ni, OC_NX)
				if _lm_lab[nk] < 0 and _lm_core(nk):
					_lm_lab[nk] = lab
					stack.append(nk)
		_lm_size.append(cnt)

## Landmass of a tile: a label >= 0 when the tile is joined to a core node by a tile path whose c never drops
## below OC_CORE (so no ocean tile on it, whatever the elevation); two tiles with the same label are joined by
## such a path (core nodes link along cell edges, where c is linear). -1: none proven (ocean, coast, poles).
## Gen 1: 0 everywhere (no oceans, no rule). Main thread only.
func land_label(x: int, y: int) -> int:
	if gen_ver < 2:
		return 0
	if y < 0 or y >= Defs.WORLD_H:
		return -1
	if _lm_lab.is_empty():
		_lm_build()
	x = posmod(x, Defs.WORLD_W)
	var i := x >> 6
	var j := y >> 6
	var fx := x & 63
	var fy := y & 63
	var c := _oc(_lm_node[j * OC_NX + i], _lm_node[j * OC_NX + (i + 1) % OC_NX],
			_lm_node[(j + 1) * OC_NX + i], _lm_node[(j + 1) * OC_NX + (i + 1) % OC_NX], fx, fy)
	if c < OC_CORE:
		return -1
	var near_i := 1 if fx >= 32 else 0
	var near_j := 1 if fy >= 32 else 0
	for q in 4:   # nearest corner first
		var ci := i + (near_i ^ (q & 1))
		var cj := j + (near_j ^ (q >> 1))
		var lab: int = _lm_lab[cj * OC_NX + ci % OC_NX]
		if lab < 0:
			continue
		# P = (column ci, row y): the path runs T -> P along the row, then P -> the corner along the column
		var cp := (_lm_node[j * OC_NX + ci % OC_NX] * (64 - fy) + _lm_node[(j + 1) * OC_NX + ci % OC_NX] * fy) >> 6
		if cp >= OC_CORE:
			return lab
	return -1

## Nodes in landmass `lab` (64 x 64 tiles each); 0 for -1. Gen 1: 0.
func land_size(lab: int) -> int:
	if gen_ver < 2 or lab < 0:
		return 0
	if _lm_lab.is_empty():
		_lm_build()
	return _lm_size[lab] if lab < _lm_size.size() else 0

## Tile (x, y) pairs of every node of landmass `lab` (node order: rows, then columns). Empty for gen 1 or lab < 0.
## Main thread only.
func land_nodes(lab: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if gen_ver < 2 or lab < 0:
		return out
	if _lm_lab.is_empty():
		_lm_build()
	for k in _lm_lab.size():
		if _lm_lab[k] == lab:
			out.append((k % OC_NX) * OC_G)
			out.append((k / OC_NX) * OC_G)
	return out

## The largest landmass label (-1 if none). Gen 2, main thread only.
func land_biggest() -> int:
	if gen_ver < 2:
		return 0
	if _lm_lab.is_empty():
		_lm_build()
	var best := -1
	for l in _lm_size.size():
		if best < 0 or _lm_size[l] > _lm_size[best]:
			best = l
	return best

## Tiles (rounded Euclidean, x wraps) from (x, y) to the nearest sure-ocean node (node value + OC_EK < OC_SEA, so
## the node's own tile is ocean water) within `rmax` node rings; -1 when none. Gen 2, main thread only.
func coast_dist(x: int, y: int, rmax: int) -> int:
	if gen_ver < 2:
		return -1
	if _lm_lab.is_empty():
		_lm_build()
	x = posmod(x, Defs.WORLD_W)
	var ci := (x + 32) >> 6
	var cj := (y + 32) >> 6
	var best := -1
	for nj in range(maxi(cj - rmax, OC_LAT), mini(cj + rmax, OC_NY - 1 - OC_LAT) + 1):
		for di in range(-rmax, rmax + 1):
			var k := nj * OC_NX + posmod(ci + di, OC_NX)
			if _lm_node[k] + OC_EK >= OC_SEA:
				continue
			var dx := absi(posmod((ci + di) * OC_G - x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)
			var dy := nj * OC_G - y
			var d := dx * dx + dy * dy
			if best < 0 or d < best:
				best = d
	return -1 if best < 0 else int(round(sqrt(float(best))))

## Gen 2 landing starts: node tiles in square node rings round (sx, sy) that are core, on a big landmass (at least
## `big` nodes, or the largest one when none is), within `lat` tiles of neither pole, with a sure-ocean node within
## `coast` rings; at least 5 nodes apart; TEMPERATE ones first (each group in ring order). At most `want`.
func coast_starts(sx: int, sy: int, want: int, big: int, lat: int, coast: int) -> Array:
	var out: Array = []
	if gen_ver < 2:
		return out
	if _lm_lab.is_empty():
		_lm_build()
	var top := land_biggest()
	var si := (posmod(sx, Defs.WORLD_W) + 32) >> 6
	var sj := clampi((sy + 32) >> 6, 0, OC_NY - 1)
	var found: Array = []
	var jlo := (lat + 63) / 64
	var jhi := (Defs.WORLD_H - lat) / 64
	for r in OC_NX / 2 + 1:
		for dj in range(-r, r + 1):
			var nj := sj + dj
			if nj < jlo or nj > jhi:
				continue
			var step := 1 if r == 0 or absi(dj) == r else 2 * r
			for di in range(-r, r + 1, step):
				var k := nj * OC_NX + posmod(si + di, OC_NX)
				var lab: int = _lm_lab[k]
				if lab < 0 or (_lm_size[lab] < big and lab != top):
					continue
				var tx := posmod(si + di, OC_NX) * OC_G
				var ty := nj * OC_G
				var far := true
				for f: Vector2i in found:
					var ddx := absi(posmod(f.x - tx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)
					if maxi(ddx, absi(f.y - ty)) < 5 * OC_G:
						far = false
						break
				if not far or coast_dist(tx, ty, coast) < 0:
					continue
				found.append(Vector2i(tx, ty))
				if found.size() >= want * 3:
					break
			if found.size() >= want * 3:
				break
		if found.size() >= want * 3:
			break
	for pass_i in 2:
		for f: Vector2i in found:
			if out.size() >= want:
				break
			var tmp := Biomes.land_mild(biome_at(f.x, f.y))   # BIO-WIDE: mild (not harsh) coasts first
			if tmp == (pass_i == 0):
				out.append(f)
	return out

## Biome id at a tile (x wraps; y clamped into the map). Gen 1: 0 (TEMPERATE). Gen 2: main thread only.
func biome_at(x: int, y: int) -> int:
	if climate == null:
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
	var bush_p := _bush[0] if cell % 5 == 0 else _bush[1]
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
	if roll < _dep_p[3]:
		kind = Defs.Deposit.SALTPETER
	elif roll < _dep_p[3] + _dep_p[4]:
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
		if roll >= _dep_p[0]:
			return {}
	elif ct == T.GRASS or ct == T.FOREST or ct == T.BUSH or ct == T.BOULDER:
		if roll >= maxi(_dep_p[1], _dep_p[2]):
			return {}
		if roll >= mini(_dep_p[1], _dep_p[2]):
			var hilly := false
			for o in [Vector2i(-6, 0), Vector2i(6, 0), Vector2i(0, -6), Vector2i(0, 6)]:
				var pt := terrain_at(cx + o.x, cy + o.y)
				if pt == T.ROCK or pt == T.MOUNTAIN:
					hilly = true
					break
			var p := _dep_p[1] if hilly else _dep_p[2]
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
