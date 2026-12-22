extends RefCounted
## Gen 2 climate and biome generator (contract: sim/biomes/BIOMES_CONTRACT.md, sections 3-5). Integer only:
## 16.16 fixed point (ONE = 65536), WorldGen._mix / _ihash for every roll, no float anywhere (a source scan in
## tests/test_biomes_core.gd enforces it).
##   var c = Climate.new(seed)                      # home planet: rolls the 14-pool start set
##   var c = Climate.new(seed, PackedByteArray([...])) # any set of 1-14 biome ids (order = material slots;
##     the renderer draws slots 0-6, later slots draw slot 0's look)
##   c.biome_chunk(cx, cy, terrain)                 # PackedByteArray of 1024 biome ids (row-major, like terrain)
##   c.biome_chunk(cx, cy, terrain, elev)           # gen 2 with BIO-GEN's quantised elevation e_q per tile
##   c.biome_at(x, y, terrain)                      # one tile, identical to the chunk path
## Cost: the corner grid (5 x 5 per chunk) is evaluated separably per octave from a handful of lattice hashes;
## chunks and 8 x 8 blocks whose corners share one climate cell are filled from the LUTs without per-tile climate.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const T = Defs.Terrain
const B = Biomes.B

const ONE := 65536
const GRID := 8
const HIGH_E := 14418                # e > 0.22: high ground when BIO-GEN passes e_q (high ground = one band colder)
const HOT_P := 30                    # % of 512-tile cells with a hotspot disc (when the set has one)
const NO_E := -1099511627776         # biome_at: no elevation given
const SHIFTS := [10, 9, 8, 6]        # octave cells 1024 / 512 / 256 / 64
const WEIGHTS := [8, 4, 2, 1]
## Terrain class: 0 plain, 1 high ground (ROCK, MOUNTAIN), 2 shore (SAND).
const TCLS := [0, 0, 1, 2, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]

var planet_seed := 0
var biomes := PackedByteArray()      # the planet's set, slot order
var in_set := PackedByteArray()      # COUNT flags
var s_t := PackedInt32Array()
var s_m := PackedInt32Array()
var s_v := 0
## luts[cls * 24 + cell]: cls 0 plain, 1 high ground (cell from the lapsed temperature), 2 shore.
var luts := PackedByteArray()
var hot_v := false
var hot_g := false
## PlanetParams climate: added to every corner's temperature / moisture (16.16), then clamped to 0..ONE - 1. 0 = home.
var warm_add := 0
var moist_add := 0
const WARM_STEP := 10923             # one temperature band (ONE / 6) per warmth step
const MOIST_STEP := 16384            # one moisture band per moist step

func _init(world_seed: int, biome_set: PackedByteArray = PackedByteArray(), warmth: int = 0, moist: int = 0) -> void:
	warm_add = warmth * WARM_STEP
	moist_add = moist * MOIST_STEP
	planet_seed = world_seed
	biomes = biome_set if not biome_set.is_empty() else roll_start_set(world_seed)
	in_set.resize(Biomes.COUNT)
	for b in biomes:
		in_set[b] = 1
	for i in 4:
		s_t.append(WorldGen._mix(world_seed, 101 + i))
		s_m.append(WorldGen._mix(world_seed, 201 + i))
	s_v = WorldGen._mix(world_seed, 301)
	hot_v = in_set[B.VOLCANIC] == 1
	hot_g = in_set[B.GEYSER] == 1
	_build_luts()

## The home planet's start set: 4-6 of the locked 14-pool, TEMPERATE first (contract section 4). ROLL 1: FROZEN.
## Gen 2 worlds made before BIO-WIDE (saves with no "biomes" key) keep this roll for life; new worlds roll
## roll_start_set_wide and store their set in the save (Sim.to_dict "biomes").
static func roll_start_set(world_seed: int) -> PackedByteArray:
	var h := WorldGen._ihash(world_seed, 77, 991)
	var k := 4 + h % 3
	var out := PackedByteArray([B.TEMPERATE, Biomes.COLD_PICK[(h >> 4) % 3], Biomes.WARM_PICK[(h >> 6) % 5]])
	var i := 0
	while out.size() < k and i < 64:
		var b: int = Biomes.EARTH_POOL[WorldGen._ihash(world_seed, 78 + i, 991) % Biomes.EARTH_POOL.size()]
		if not out.has(b):
			out.append(b)
		i += 1
	var f := 0
	while out.size() < k:
		if not out.has(f):
			out.append(f)
		f += 1
	return out

## BIO-WIDE (Owen 2026-12-10: an Earth-like home planet has more than 4 biomes; "random temperature isn't always
## in"): new gen 2 home planets roll a random count WIDE_MIN..WIDE_MAX (8-14) of the 14-pool, picked at random from
## the seed (a hash-driven Fisher-Yates over EARTH_POOL). No biome is forced in (TEMPERATE included) and there is no
## cold / warm guarantee. Slot order = the shuffle, except that TEMPERATE, when rolled, moves to slot 0: slot 0 draws
## with the shared base (temperate) art, so that keeps temperate's look on temperate. Placement stays the climate's
## (latitude-led): a missing biome's climate cells go to the nearest rolled one.
const WIDE_MIN := 8
const WIDE_MAX := 14

static func roll_start_set_wide(world_seed: int) -> PackedByteArray:
	var pool := PackedByteArray(Biomes.EARTH_POOL)
	for i in range(pool.size() - 1, 0, -1):
		var j := WorldGen._ihash(world_seed, 180 + i, 991) % (i + 1)
		var tmp := pool[i]
		pool[i] = pool[j]
		pool[j] = tmp
	var k := WIDE_MIN + WorldGen._ihash(world_seed, 177, 991) % (WIDE_MAX - WIDE_MIN + 1)
	var out := pool.slice(0, k)
	var ti := out.find(B.TEMPERATE)
	if ti > 0:
		out.remove_at(ti)
		out.insert(0, B.TEMPERATE)
	return out

func _nearest(tb: int, mb: int) -> int:
	var ct := (2 * tb + 1) * ONE / 12
	var cm := (2 * mb + 1) * ONE / 8
	var best := -1
	var best_d := 0
	for b in Biomes.COUNT:
		if in_set[b] == 0 or Biomes.CENTRE[b][0] < 0:
			continue
		var dt: int = Biomes.CENTRE[b][0] - ct
		var dm: int = Biomes.CENTRE[b][1] - cm
		var d := dt * dt + dm * dm
		if best < 0 or d < best_d:
			best = b
			best_d = d
	return best if best >= 0 else biomes[0]

## luts[cell] = plain biome, luts[24 + cell] = high ground, luts[48 + cell] = shore; cell = tb * 4 + mb of the
## tile's own climate. High ground reads the band one colder (the lapse is folded into the table).
func _build_luts() -> void:
	luts.resize(72)
	for c in 24:
		var nat: int = Biomes.WHITTAKER[c]
		luts[c] = nat if in_set[nat] == 1 else _nearest(c >> 2, c & 3)
	for c in 24:
		var tb := c >> 2
		var mb := c & 3
		var lt := maxi(tb - 1, 0)
		var hi: int = Biomes.HIGH_BY_TB[lt]
		if in_set[B.FLOATSTONE] == 1 and lt >= 1:
			hi = B.FLOATSTONE
		luts[24 + c] = hi if hi >= 0 and in_set[hi] == 1 else luts[lt * 4 + mb]
		var sh: int = luts[c]
		if in_set[B.CORAL] == 1 and tb >= 3 and mb >= 1:
			sh = B.CORAL
		elif in_set[B.SALT] == 1 and mb <= 1:
			sh = B.SALT
		luts[48 + c] = sh

static func _stretch(v: int, k: int) -> int:
	return clampi(ONE / 2 + (v - ONE / 2) * k / 4, 0, ONE - 1)

static func _smooth(f: int) -> int:
	return (((f * f) >> 16) * (3 * ONE - 2 * f)) >> 16

## One octave of value noise at one point (x may be W: it wraps through the lattice period).
static func _vn(x: int, y: int, sh: int, salt: int) -> int:
	var per := Defs.WORLD_W >> sh
	var msk := (1 << sh) - 1
	var ix := x >> sh
	var iy := y >> sh
	var sx := _smooth((x & msk) << (16 - sh))
	var sy := _smooth((y & msk) << (16 - sh))
	var l00 := WorldGen._ihash(posmod(ix, per), iy, salt) & 0xffff
	var l10 := WorldGen._ihash(posmod(ix + 1, per), iy, salt) & 0xffff
	var l01 := WorldGen._ihash(posmod(ix, per), iy + 1, salt) & 0xffff
	var l11 := WorldGen._ihash(posmod(ix + 1, per), iy + 1, salt) & 0xffff
	var a := l00 + (((l10 - l00) * sx) >> 16)
	var b := l01 + (((l11 - l01) * sx) >> 16)
	return a + (((b - a) * sy) >> 16)

static func _lat(y: int) -> int:
	return ONE - absi(2 * y - Defs.WORLD_H) * ONE / Defs.WORLD_H

## Climate at one corner-grid point (x, y multiples of GRID): t * 65536 + m, before lapse.
func corner(x: int, y: int) -> int:
	var at := 0
	var am := 0
	for o in 4:
		at += WEIGHTS[o] * _vn(x, y, SHIFTS[o], s_t[o])
		am += WEIGHTS[o] * _vn(x, y, SHIFTS[o], s_m[o])
	var t := (_lat(y) * 6 + _stretch(at / 15, 9) * 4) / 10
	var m := _stretch(am / 15, 10)
	if warm_add != 0:
		t = clampi(t + warm_add, 0, ONE - 1)
	if moist_add != 0:
		m = clampi(m + moist_add, 0, ONE - 1)
	return (t << 16) | m

## One octave over a chunk's 5 x 5 corners, separably, from at most 3 x 3 lattice hashes. Adds w * value.
static func _oct_chunk(x0: int, y0: int, sh: int, salt: int, w: int, acc: PackedInt32Array) -> void:
	var per := Defs.WORLD_W >> sh
	var up := 16 - sh
	var msk := (1 << sh) - 1
	var qx0 := x0 >> sh
	var qy0 := y0 >> sh
	var nq := ((x0 + 32) >> sh) - qx0 + 2
	var nr := ((y0 + 32) >> sh) - qy0 + 2
	var lat := PackedInt32Array()
	lat.resize(nq * nr)
	for r in nr:
		for q in nq:
			lat[r * nq + q] = WorldGen._ihash(posmod(qx0 + q, per), qy0 + r, salt) & 0xffff
	var rowv := PackedInt32Array()
	rowv.resize(nr * 5)
	for j in 5:
		var x := x0 + j * GRID
		var q := (x >> sh) - qx0
		var sx := _smooth((x & msk) << up)
		for r in nr:
			var l0 := lat[r * nq + q]
			rowv[r * 5 + j] = l0 + (((lat[r * nq + q + 1] - l0) * sx) >> 16)
	for i in 5:
		var y := y0 + i * GRID
		var r := (y >> sh) - qy0
		var sy := _smooth((y & msk) << up)
		for j in 5:
			var a := rowv[r * 5 + j]
			acc[i * 5 + j] += w * (a + (((rowv[(r + 1) * 5 + j] - a) * sy) >> 16))

## The chunk's 5 x 5 corner climates (row-major, i = y): ct, cm resized to 25.
func _corners(x0: int, y0: int, ct: PackedInt32Array, cm: PackedInt32Array) -> void:
	ct.resize(25)
	cm.resize(25)
	ct.fill(0)
	cm.fill(0)
	for o in 4:
		_oct_chunk(x0, y0, SHIFTS[o], s_t[o], WEIGHTS[o], ct)
		_oct_chunk(x0, y0, SHIFTS[o], s_m[o], WEIGHTS[o], cm)
	for i in 5:
		var l6 := _lat(y0 + i * GRID) * 6
		for j in 5:
			var k := i * 5 + j
			ct[k] = (l6 + _stretch(ct[k] / 15, 9) * 4) / 10
			cm[k] = _stretch(cm[k] / 15, 10)
	if warm_add != 0:
		for k in 25:
			ct[k] = clampi(ct[k] + warm_add, 0, ONE - 1)
	if moist_add != 0:
		for k in 25:
			cm[k] = clampi(cm[k] + moist_add, 0, ONE - 1)

static func _tb(t: int) -> int:
	return clampi((t * 6) >> 16, 0, 5)

static func _mb(m: int) -> int:
	return clampi(m >> 14, 0, 3)

## The one climate cell every tile of a region (corner range) falls in, or -1 (needs per-tile climate).
static func _uniform(tmin: int, tmax: int, mmin: int, mmax: int) -> int:
	var tb := _tb(tmin)
	var mb := _mb(mmin)
	if tb != _tb(tmax) or mb != _mb(mmax):
		return -1
	return tb * 4 + mb

## Per-terrain biome for one cell: tm[terrain] (without e_q ROCK/MOUNTAIN are high ground; with e_q only SAND
## is special here and high ground is elev > HIGH_E).
func _terrain_map(cell: int, has_e: bool) -> PackedByteArray:
	var tm := PackedByteArray()
	tm.resize(16)
	for tt in 16:
		var cls: int = TCLS[tt]
		if has_e and cls == 1:
			cls = 0
		tm[tt] = luts[cls * 24 + cell]
	return tm

## Fill a size x size region at local (lx0, ly0) whose tiles all share climate cell `cell`.
func _fill_region(out: PackedByteArray, terrain: PackedByteArray, elev: PackedInt32Array, has_e: bool,
		lx0: int, ly0: int, size: int, cell: int) -> void:
	var bp: int = luts[cell]
	var bh: int = luts[24 + cell]
	var bs: int = luts[48 + cell]
	if bp == bh and bp == bs:
		for ly in size:
			var k := (ly0 + ly) * 32 + lx0
			for lx in size:
				out[k + lx] = bp
		return
	var tm := _terrain_map(cell, has_e)
	for ly in size:
		var k := (ly0 + ly) * 32 + lx0
		if has_e:
			for lx in size:
				out[k] = bh if elev[k] > HIGH_E else tm[terrain[k]]
				k += 1
		else:
			for lx in size:
				out[k] = tm[terrain[k]]
				k += 1

## Per-tile integer bilinear inside one 8 x 8 block (bx, by = block index 0-3).
func _block_tiles(out: PackedByteArray, terrain: PackedByteArray, elev: PackedInt32Array, has_e: bool,
		bx: int, by: int, ct: PackedInt32Array, cm: PackedInt32Array) -> void:
	var c0 := by * 5 + bx
	var t00 := ct[c0]
	var t10 := ct[c0 + 1]
	var t01 := ct[c0 + 5]
	var t11 := ct[c0 + 6]
	var m00 := cm[c0]
	var m10 := cm[c0 + 1]
	var m01 := cm[c0 + 5]
	var m11 := cm[c0 + 6]
	for fy in GRID:
		var tl := t00 * (GRID - fy) + t01 * fy
		var tr := t10 * (GRID - fy) + t11 * fy
		var ml := m00 * (GRID - fy) + m01 * fy
		var mr := m10 * (GRID - fy) + m11 * fy
		var ts := tl * GRID
		var ms := ml * GRID
		var k := (by * GRID + fy) * 32 + bx * GRID
		for fx in GRID:
			var cell := (((ts >> 6) * 6) >> 16) * 4 + (ms >> 20)
			var cls: int = TCLS[terrain[k]]
			if has_e:
				cls = 1 if elev[k] > HIGH_E else (2 if cls == 2 else 0)
			out[k] = luts[cls * 24 + cell]
			ts += tr - tl
			ms += mr - ml
			k += 1

## Hotspot disc of the 512-tile cell holding (x, y): [x, y, r, biome] or [] (discs never leave their cell).
func hotspot(x: int, y: int) -> Array:
	if not hot_v and not hot_g:
		return []
	var cx := posmod(x, Defs.WORLD_W) >> 9
	var cy := y >> 9
	var h := WorldGen._ihash(cx, cy, s_v)
	if h % 100 >= HOT_P:
		return []
	var hb: int = B.VOLCANIC if hot_v and (not hot_g or ((h >> 24) & 1) == 0) else B.GEYSER
	return [cx * 512 + 192 + (h >> 8) % 128, cy * 512 + 192 + (h >> 17) % 128, 64 + (h >> 3) % 128, hb]

## Biome id per tile of chunk (cx, cy), given its terrain bytes (and optionally BIO-GEN's e_q per tile).
func biome_chunk(cx: int, cy: int, terrain: PackedByteArray, elev: PackedInt32Array = PackedInt32Array()) -> PackedByteArray:
	var x0 := cx * 32
	var y0 := cy * 32
	var has_e := elev.size() == 1024
	var ct := PackedInt32Array()
	var cm := PackedInt32Array()
	_corners(x0, y0, ct, cm)
	var out := PackedByteArray()
	out.resize(1024)
	var tmin := ct[0]
	var tmax := tmin
	var mmin := cm[0]
	var mmax := mmin
	for k in range(1, 25):
		tmin = mini(tmin, ct[k])
		tmax = maxi(tmax, ct[k])
		mmin = mini(mmin, cm[k])
		mmax = maxi(mmax, cm[k])
	var cell := _uniform(tmin, tmax, mmin, mmax)
	if cell >= 0:
		var bp: int = luts[cell]
		var bh: int = luts[24 + cell]
		var bs: int = luts[48 + cell]
		var flat := bp == bh and bp == bs
		if not flat and not has_e:
			var no_hi := bh == bp or (not terrain.has(T.ROCK) and not terrain.has(T.MOUNTAIN))
			flat = no_hi and (bs == bp or not terrain.has(T.SAND))
		if flat:
			out.fill(bp)
		else:
			_fill_region(out, terrain, elev, has_e, 0, 0, 32, cell)
	else:
		for by in 4:
			for bx in 4:
				var c0 := by * 5 + bx
				var bcell := _uniform(mini(mini(ct[c0], ct[c0 + 1]), mini(ct[c0 + 5], ct[c0 + 6])),
						maxi(maxi(ct[c0], ct[c0 + 1]), maxi(ct[c0 + 5], ct[c0 + 6])),
						mini(mini(cm[c0], cm[c0 + 1]), mini(cm[c0 + 5], cm[c0 + 6])),
						maxi(maxi(cm[c0], cm[c0 + 1]), maxi(cm[c0 + 5], cm[c0 + 6])))
				if bcell < 0:
					_block_tiles(out, terrain, elev, has_e, bx, by, ct, cm)
				else:
					_fill_region(out, terrain, elev, has_e, bx * GRID, by * GRID, GRID, bcell)
	var sp := hotspot(x0, y0)
	if not sp.is_empty():
		var r: int = sp[2]
		var xa := maxi(x0, sp[0] - r)
		var xb := mini(x0 + 31, sp[0] + r)
		var ya := maxi(y0, sp[1] - r)
		var yb := mini(y0 + 31, sp[1] + r)
		for y in range(ya, yb + 1):
			var dy: int = y - sp[1]
			for x in range(xa, xb + 1):
				var dx: int = x - sp[0]
				var k := (y - y0) * 32 + x - x0
				if dx * dx + dy * dy <= r * r and terrain[k] != T.WATER:
					out[k] = sp[3]
	return out

## Climate at one tile (bilinear on the corner grid, before lapse): t * 65536 + m.
func climate_at(x: int, y: int) -> int:
	x = posmod(x, Defs.WORLD_W)
	var fx := x & 7
	var fy := y & 7
	var xb := x - fx
	var yb := y - fy
	var c00 := corner(xb, yb)
	if fx == 0 and fy == 0:
		return c00
	var c10 := corner(xb + GRID, yb)
	var c01 := corner(xb, yb + GRID)
	var c11 := corner(xb + GRID, yb + GRID)
	var t := ((c00 >> 16) * (8 - fx) * (8 - fy) + (c10 >> 16) * fx * (8 - fy) + (c01 >> 16) * (8 - fx) * fy + (c11 >> 16) * fx * fy) >> 6
	var m := ((c00 & 0xffff) * (8 - fx) * (8 - fy) + (c10 & 0xffff) * fx * (8 - fy) + (c01 & 0xffff) * (8 - fx) * fy + (c11 & 0xffff) * fx * fy) >> 6
	return (t << 16) | m

## Biome at one tile; identical to biome_chunk's value there (e_q = NO_E: terrain decides high ground).
func biome_at(x: int, y: int, terrain: int, e_q: int = NO_E) -> int:
	x = posmod(x, Defs.WORLD_W)
	var c := climate_at(x, y)
	var cls: int = TCLS[terrain]
	if e_q != NO_E:
		cls = 1 if e_q > HIGH_E else (2 if cls == 2 else 0)
	var b: int = luts[cls * 24 + _tb(c >> 16) * 4 + _mb(c & 0xffff)]
	if terrain != T.WATER:
		var sp := hotspot(x, y)
		if not sp.is_empty():
			var dx: int = x - sp[0]
			var dy: int = y - sp[1]
			if dx * dx + dy * dy <= sp[2] * sp[2]:
				b = sp[3]
	return b

# --- BIO-GEN helpers (contract section 12): the climate cell before the terrain exists ------------------------
## Climate cell (tb * 4 + mb, 0-23) per tile of the chunk whose top-left tile is (x0, y0) (x0 = wrapped cx * 32):
## ONE byte when every tile shares a cell, else 1024 bytes row-major. The same cells biome_chunk reads (it fills a
## uniform chunk or block from the corner range and bilinears the rest exactly like this). Pure: thread-safe.
func cell_chunk(x0: int, y0: int) -> PackedByteArray:
	var ct := PackedInt32Array()
	var cm := PackedInt32Array()
	_corners(x0, y0, ct, cm)
	var tmin := ct[0]
	var tmax := tmin
	var mmin := cm[0]
	var mmax := mmin
	for k in range(1, 25):
		tmin = mini(tmin, ct[k])
		tmax = maxi(tmax, ct[k])
		mmin = mini(mmin, cm[k])
		mmax = maxi(mmax, cm[k])
	var cell := _uniform(tmin, tmax, mmin, mmax)
	if cell >= 0:
		return PackedByteArray([cell])
	var out := PackedByteArray()
	out.resize(1024)
	for by in 4:
		for bx in 4:
			var c0 := by * 5 + bx
			var bcell := _uniform(mini(mini(ct[c0], ct[c0 + 1]), mini(ct[c0 + 5], ct[c0 + 6])),
					maxi(maxi(ct[c0], ct[c0 + 1]), maxi(ct[c0 + 5], ct[c0 + 6])),
					mini(mini(cm[c0], cm[c0 + 1]), mini(cm[c0 + 5], cm[c0 + 6])),
					maxi(maxi(cm[c0], cm[c0 + 1]), maxi(cm[c0 + 5], cm[c0 + 6])))
			if bcell >= 0:
				for fy in GRID:
					var k := (by * GRID + fy) * 32 + bx * GRID
					for fx in GRID:
						out[k + fx] = bcell
				continue
			var t00 := ct[c0]
			var t10 := ct[c0 + 1]
			var t01 := ct[c0 + 5]
			var t11 := ct[c0 + 6]
			var m00 := cm[c0]
			var m10 := cm[c0 + 1]
			var m01 := cm[c0 + 5]
			var m11 := cm[c0 + 6]
			for fy in GRID:
				var tl := t00 * (GRID - fy) + t01 * fy
				var tr := t10 * (GRID - fy) + t11 * fy
				var ml := m00 * (GRID - fy) + m01 * fy
				var mr := m10 * (GRID - fy) + m11 * fy
				var ts := tl * GRID
				var ms := ml * GRID
				var k := (by * GRID + fy) * 32 + bx * GRID
				for fx in GRID:
					out[k] = (((ts >> 6) * 6) >> 16) * 4 + (ms >> 20)
					ts += tr - tl
					ms += mr - ml
					k += 1
	return out

## Climate cell of one tile (x wrapped, 0 <= y < H), equal to cell_chunk's value there. `memo` keeps corner()
## results (key = corner row * 8192 + corner column); the caller owns and bounds it (not thread-safe with a shared memo).
func cell_at(x: int, y: int, memo: Dictionary) -> int:
	var fx := x & 7
	var fy := y & 7
	var xb := x - fx
	var yb := y - fy
	var c00 := _corner_m(xb, yb, memo)
	var c10 := c00
	var c01 := c00
	var c11 := c00
	if fx != 0:
		c10 = _corner_m(xb + GRID, yb, memo)
	if fy != 0:
		c01 = _corner_m(xb, yb + GRID, memo)
		if fx != 0:
			c11 = _corner_m(xb + GRID, yb + GRID, memo)
	var t := ((c00 >> 16) * (8 - fx) * (8 - fy) + (c10 >> 16) * fx * (8 - fy) + (c01 >> 16) * (8 - fx) * fy + (c11 >> 16) * fx * fy) >> 6
	var m := ((c00 & 0xffff) * (8 - fx) * (8 - fy) + (c10 & 0xffff) * fx * (8 - fy) + (c01 & 0xffff) * (8 - fx) * fy + (c11 & 0xffff) * fx * fy) >> 6
	return _tb(t) * 4 + _mb(m)

func _corner_m(x: int, y: int, memo: Dictionary) -> int:
	var k := (y >> 3) * 8192 + (x >> 3)
	var v = memo.get(k)
	if v == null:
		v = corner(x, y)
		memo[k] = v
	return v
