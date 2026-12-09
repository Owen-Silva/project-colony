extends SceneTree
## Lane biomes-plan (research, 2026-12-08): measures TODAY's terrain chunk generation and a PROTOTYPE integer
## biome layer on top of it. No game file changes; this tool is the reference for the biomes phase-1 lane.
##   godot --headless --path . -s tools/biomes_gencost.gd [-- --quick]
## Prints BIOGEN lines; the last one is "BIOGEN SUMMARY ...".
##
## Prototype (see ~/.claude/engineering/project-colony/research/biomes-planets.md):
## - climate = integer value noise (16.16 fixed point, smoothstep in ints, lattice wraps E-W by period) on a
##   corner grid every GRID tiles, integer bilinear per tile; temperature from latitude + noise - lapse,
##   moisture from noise. No floats, no sin/cos: identical on every OS by construction.
## - biome = WHITTAKER[temp band][moist band], then highlands (rock/mountain tiles) and volcanic hotspots,
##   then the planet's biome set remaps biomes it did not roll to the nearest rolled one (climate distance).

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Gate = preload("res://tests/test_perf_gate.gd")
const T = Defs.Terrain
const ONE := 65536
const GRID := 8                  # climate corner spacing in tiles (chunk 32 -> 5x5 corners)

enum B { TEMPERATE, SAVANNA, DESERT, JUNGLE, SWAMP, TAIGA, TUNDRA, HIGHLANDS, VOLCANIC }
const B_COUNT := 9
const B_NAMES := ["temperate", "savanna", "desert", "jungle", "swamp", "taiga", "tundra", "highlands", "volcanic"]
## Climate centre of each biome [temp, moist] in 0..ONE (used by the remap; highlands/volcanic are not climate).
const B_CLIMATE := [[38000, 34000], [52000, 20000], [52000, 6000], [58000, 50000], [44000, 58000],
	[22000, 38000], [9000, 24000], [-1, -1], [-1, -1]]
## temp band 0..5 (cold -> hot) x moist band 0..3 (dry -> wet).
const WHITTAKER := [
	[B.TUNDRA, B.TUNDRA, B.TUNDRA, B.TUNDRA],
	[B.TUNDRA, B.TAIGA, B.TAIGA, B.TAIGA],
	[B.TAIGA, B.TEMPERATE, B.TEMPERATE, B.SWAMP],
	[B.SAVANNA, B.TEMPERATE, B.TEMPERATE, B.SWAMP],
	[B.DESERT, B.SAVANNA, B.TEMPERATE, B.JUNGLE],
	[B.DESERT, B.SAVANNA, B.JUNGLE, B.JUNGLE],
]

var quick := false

# --- integer climate ---------------------------------------------------------------------------------

class Climate:
	var s_t: Array = []
	var s_m: Array = []
	var s_v: int
	var remap := PackedInt32Array()     # natural biome -> rolled biome
	var rolled: Array = []
	var lut := PackedByteArray()        # temp band * 4 + moist band -> final biome (plain tiles)
	var lut_hi := PackedByteArray()     # same for rock/mountain tiles (highlands; temp already lapsed)
	var vol_p := 30                     # % of 512-tile cells with a volcanic hotspot (0 = biome not rolled)
	func _init(seed: int, apply_rule: bool) -> void:
		for i in 4:
			s_t.append(WorldGen._mix(seed, 101 + i))
			s_m.append(WorldGen._mix(seed, 201 + i))
		s_v = WorldGen._mix(seed, 301)
		remap.resize(B_COUNT)
		for b in B_COUNT:
			remap[b] = b
		rolled = range(B_COUNT)
		if apply_rule:
			rolled = roll_start_set(seed)
			for b in B_COUNT:
				if rolled.has(b):
					continue
				var c: Array = B_CLIMATE[b]
				if c[0] < 0:
					remap[b] = -1              # highlands / volcanic not rolled: fall back to the climate biome
					continue
				var best := -1
				var bd := 0
				for r in rolled:
					var rc: Array = B_CLIMATE[r]
					if rc[0] < 0:
						continue
					var d: int = (c[0] - rc[0]) * (c[0] - rc[0]) / 4 + (c[1] - rc[1]) * (c[1] - rc[1]) / 4
					if best < 0 or d < bd:
						best = r
						bd = d
				remap[b] = best
		if not rolled.has(B.VOLCANIC):
			vol_p = 0
		for tb in 6:
			for mb in 4:
				var nb: int = WHITTAKER[tb][mb]
				lut.append(remap[nb])
				var hb: int = nb if nb == B.DESERT or nb == B.TUNDRA else B.HIGHLANDS
				lut_hi.append(remap[hb] if remap[hb] >= 0 else remap[nb])

	## Starting planet: 4-6 biomes; always temperate (the landing), one cold, one warm, the rest drawn.
	static func roll_start_set(seed: int) -> Array:
		var h := WorldGen._ihash(seed, 77, 991)
		var k := 4 + h % 3
		var out := [B.TEMPERATE, [B.TAIGA, B.TUNDRA][(h >> 4) % 2], [B.SAVANNA, B.DESERT, B.JUNGLE][(h >> 6) % 3]]
		var pool := []
		for b in [B.SAVANNA, B.DESERT, B.JUNGLE, B.SWAMP, B.TAIGA, B.TUNDRA, B.HIGHLANDS, B.VOLCANIC]:
			if not out.has(b):
				pool.append(b)
		var i := 0
		while out.size() < k:
			var j := WorldGen._ihash(seed, 78 + i, 991) % pool.size()
			out.append(pool[j])
			pool.remove_at(j)
			i += 1
		return out

	static func vn(x: int, y: int, cell: int, salt: int) -> int:
		var period := Defs.WORLD_W / cell
		var ix := x / cell
		var iy := y / cell
		var fx := ((x - ix * cell) << 16) / cell
		var fy := ((y - iy * cell) << 16) / cell
		fx = (fx * fx >> 16) * (3 * ONE - 2 * fx) >> 16
		fy = (fy * fy >> 16) * (3 * ONE - 2 * fy) >> 16
		var x0 := ix % period
		var x1 := (ix + 1) % period
		var v00 := WorldGen._ihash(x0, iy, salt) & 0xffff
		var v10 := WorldGen._ihash(x1, iy, salt) & 0xffff
		var v01 := WorldGen._ihash(x0, iy + 1, salt) & 0xffff
		var v11 := WorldGen._ihash(x1, iy + 1, salt) & 0xffff
		var a := v00 + ((v10 - v00) * fx >> 16)
		var b := v01 + ((v11 - v01) * fx >> 16)
		return a + ((b - a) * fy >> 16)

	static func stretch(v: int, k: int) -> int:     # contrast round the middle (sums of noise bunch up)
		return clampi(ONE / 2 + (v - ONE / 2) * k / 4, 0, ONE - 1)

	func fbm(x: int, y: int, s: Array) -> int:
		return (vn(x, y, 1024, s[0]) * 8 + vn(x, y, 512, s[1]) * 4 + vn(x, y, 256, s[2]) * 2 + vn(x, y, 64, s[3])) / 15

	## [temp, moist] at a wrapped tile, before elevation lapse.
	func climate(x: int, y: int) -> Vector2i:
		var lat := ONE - absi(2 * y - Defs.WORLD_H) * ONE / Defs.WORLD_H      # ONE at the equator, 0 at the poles
		var tn := stretch(fbm(x, y, s_t), 9)
		var t := (lat * 6 + tn * 4) / 10
		var m := stretch(fbm(x, y, s_m), 10)
		return Vector2i(t, m)

	func biome(t: int, m: int, terrain: int, x: int, y: int, spots: Array) -> int:
		if terrain == T.ROCK or terrain == T.MOUNTAIN:
			t -= 9000
		var b: int = WHITTAKER[clampi(t * 6 / ONE, 0, 5)][clampi(m * 4 / ONE, 0, 3)]
		if (terrain == T.ROCK or terrain == T.MOUNTAIN) and b != B.DESERT and b != B.TUNDRA:
			b = B.HIGHLANDS
		for sp in spots:
			var dx: int = posmod(x - sp[0] + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
			var dy: int = y - sp[1]
			if dx * dx + dy * dy <= sp[2] * sp[2]:
				b = B.VOLCANIC
				break
		var r := remap[b]
		if r < 0:
			r = WHITTAKER[clampi(t * 6 / ONE, 0, 5)][clampi(m * 4 / ONE, 0, 3)]
			r = remap[r]
		return r

	## Volcanic hotspots near a tile: vol_p % of 512x512 cells, radius 64..191 tiles; [[vx, vy, r]]
	## from the 3x3 cells round the tile's cell (a chunk asks once, so the per-tile check is usually empty).
	func hotspots(x: int, y: int) -> Array:
		var out := []
		if vol_p == 0:
			return out
		var cw := Defs.WORLD_W / 512
		var ccx := x >> 9
		var ccy := y >> 9
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var cx := posmod(ccx + ox, cw)
				var h := WorldGen._ihash(cx, ccy + oy, s_v)
				if h % 100 >= vol_p:
					continue
				out.append([cx * 512 + 192 + (h >> 8) % 128, (ccy + oy) * 512 + 192 + (h >> 17) % 128, 64 + (h >> 3) % 128])
		return out

	## Biome byte per tile of a chunk: climate on a corner grid every `grid` tiles, integer bilinear per tile,
	## band LUTs inlined. Fast path: bilinear values stay inside the corners' min..max, so when every corner
	## falls in one temp band and one moist band (and no hotspot is near) the chunk is one biome; only
	## rock/mountain tiles (highlands) are looked at one by one.
	var uniform_hits := 0
	var chunks_done := 0
	func biome_chunk(cx: int, cy: int, terrain: PackedByteArray, grid: int = GRID) -> PackedByteArray:
		var n := Defs.CHUNK_SIZE
		var g := n / grid + 1
		var x0 := posmod(cx, Defs.WORLD_WIDTH_CHUNKS) * n
		var y0 := cy * n
		var ct := PackedInt32Array(); ct.resize(g * g)
		var cm := PackedInt32Array(); cm.resize(g * g)
		var tmin := ONE; var tmax := -ONE; var mmin := ONE; var mmax := -ONE
		for j in g:
			for i in g:
				var c := climate(posmod(x0 + i * grid, Defs.WORLD_W), mini(y0 + j * grid, Defs.WORLD_H - 1))
				ct[j * g + i] = c.x
				cm[j * g + i] = c.y
				tmin = mini(tmin, c.x); tmax = maxi(tmax, c.x); mmin = mini(mmin, c.y); mmax = maxi(mmax, c.y)
		var spots := hotspots(x0 + n / 2, y0 + n / 2)
		var out := PackedByteArray(); out.resize(n * n)
		chunks_done += 1
		var lapse := 9000
		if spots.is_empty() and _tb(tmin) == _tb(tmax) and _mb(mmin) == _mb(mmax) and _tb(tmin - lapse) == _tb(tmax - lapse):
			uniform_hits += 1
			out.fill(lut[_tb(tmin) * 4 + _mb(mmin)])
			var bh := lut_hi[_tb(tmin - lapse) * 4 + _mb(mmin)]
			for k in n * n:
				var tt := terrain[k]
				if tt == T.ROCK or tt == T.MOUNTAIN:
					out[k] = bh
			return out
		var sh := 16 if grid == 1 else (3 if grid == 8 else 4)
		var k := 0
		for ly in n:
			var j := ly >> sh
			var fy := ((ly - (j << sh)) << 16) >> sh
			for lx in n:
				var i := lx >> sh
				var fx := ((lx - (i << sh)) << 16) >> sh
				var a := j * g + i
				var t0 := ct[a] + ((ct[a + 1] - ct[a]) * fx >> 16)
				var t1 := ct[a + g] + ((ct[a + g + 1] - ct[a + g]) * fx >> 16)
				var m0 := cm[a] + ((cm[a + 1] - cm[a]) * fx >> 16)
				var m1 := cm[a + g] + ((cm[a + g + 1] - cm[a + g]) * fx >> 16)
				var t := t0 + ((t1 - t0) * fy >> 16)
				var m := m0 + ((m1 - m0) * fy >> 16)
				var tt := terrain[k]
				var b: int
				if tt == T.ROCK or tt == T.MOUNTAIN:
					b = lut_hi[clampi((t - lapse) * 6 >> 16, 0, 5) * 4 + clampi(m >> 14, 0, 3)]
				else:
					b = lut[clampi(t * 6 >> 16, 0, 5) * 4 + clampi(m >> 14, 0, 3)]
				for sp in spots:
					var dx: int = posmod(x0 + lx - sp[0] + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
					var dy: int = y0 + ly - sp[1]
					if dx * dx + dy * dy <= sp[2] * sp[2]:
						b = B.VOLCANIC
						break
				out[k] = b
				k += 1
		return out

	static func _tb(t: int) -> int:
		return clampi(t * 6 >> 16, 0, 5)
	static func _mb(m: int) -> int:
		return clampi(m >> 14, 0, 3)

	## Same result shape, but the full climate noise per tile (the slow way; for the cost comparison).
	func biome_chunk_per_tile(cx: int, cy: int, terrain: PackedByteArray) -> PackedByteArray:
		var n := Defs.CHUNK_SIZE
		var x0 := posmod(cx, Defs.WORLD_WIDTH_CHUNKS) * n
		var y0 := cy * n
		var spots := hotspots(x0 + n / 2, y0 + n / 2)
		var out := PackedByteArray(); out.resize(n * n)
		var k := 0
		for ly in n:
			for lx in n:
				var c := climate(x0 + lx, y0 + ly)
				out[k] = biome(c.x, c.y, terrain[k], x0 + lx, y0 + ly, spots)
				k += 1
		return out

# --- measurement -----------------------------------------------------------------------------------

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--quick":
			quick = true
	print("BIOGEN godot %s, os %s, cores %d" % [Engine.get_version_info().string, OS.get_name(), OS.get_processor_count()])
	_costs()
	_digests()
	_distribution()
	quit()

func _mid_chunks(n: int, salt: int) -> Array:
	var out := []
	for i in n:
		out.append(Vector2i((i * 37 + salt * 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (i * 53 + salt * 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40)))
	return out

func _pole_chunks(n: int) -> Array:
	var out := []
	for i in n:
		out.append(Vector2i((i * 41) % Defs.WORLD_WIDTH_CHUNKS, i % 5 if i % 2 == 0 else Defs.WORLD_HEIGHT_CHUNKS - 1 - i % 5))
	return out

## Best-of-3 ms per chunk for work(cx, cy) over the given chunks, with the perf gate's calibration ratio.
func _time(label: String, chunks: Array, work: Callable) -> Array:
	var best := INF
	var best_c := 0.0
	var worst := 0.0
	for r in 3:
		var c: float = Gate.calibrate()
		var t0 := Time.get_ticks_usec()
		for v in chunks:
			var s := Time.get_ticks_usec()
			work.call(v.x, v.y)
			worst = maxf(worst, (Time.get_ticks_usec() - s) / 1000.0)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0 / chunks.size()
		if ms < best:
			best = ms
			best_c = c
	print("BIOGEN cost %-26s %.3f ms/chunk  worst %.3f ms  ratio %.4f (calibration %.1f ms, n=%d)" % [label, best, worst, best / best_c, best_c, chunks.size()])
	return [best, best / best_c]

func _costs() -> void:
	var g = WorldGen.new(77)
	var cl := Climate.new(77, true)
	var n := 40 if quick else 160
	var mid := _mid_chunks(n, 1)
	var pole := _pole_chunks(n / 4)
	for v in _mid_chunks(8, 9):                     # warm-up (first calls compile/cache)
		cl.biome_chunk(v.x, v.y, g.generate_chunk(v.x, v.y))
	var today: Array = _time("today generate_chunk mid", mid, func(cx, cy): g.generate_chunk(cx, cy))
	_time("today generate_chunk pole", pole, func(cx, cy): g.generate_chunk(cx, cy))
	_time("today deposits (4 cells)", mid, func(cx, cy):
		for d in 4:
			g.deposit_cell(cx * 2 + d % 2 + 1000, cy * 2 + d / 2))
	var cache := {}
	for v in mid:
		cache[v] = g.generate_chunk(v.x, v.y)
	var grid: Array = _time("proto biome grid8 (extra)", mid, func(cx, cy): cl.biome_chunk(cx, cy, cache[Vector2i(cx, cy)]))
	cl.uniform_hits = 0; cl.chunks_done = 0
	var g16: Array = _time("proto biome grid16 (extra)", mid, func(cx, cy): cl.biome_chunk(cx, cy, cache[Vector2i(cx, cy)], 16))
	print("BIOGEN fast path (one-biome chunks): %d of %d chunk builds" % [cl.uniform_hits, cl.chunks_done])
	var tile: Array = _time("proto biome per-tile (extra)", mid.slice(0, maxi(8, n / 8)), func(cx, cy): cl.biome_chunk_per_tile(cx, cy, cache[Vector2i(cx, cy)]))
	var both: Array = _time("today + proto grid8", mid, func(cx, cy): cl.biome_chunk(cx, cy, g.generate_chunk(cx, cy)))
	print("BIOGEN SUMMARY today %.3f ms/chunk (ratio %.4f, gate budget %.2f) | +biomes grid8 %.3f ms (+%d%%), grid16 %.3f ms (+%d%%) -> today+grid8 %.3f ms (ratio %.4f) | per-tile climate would add %.3f ms (+%d%%)" % [
		today[0], today[1], Gate.GEN_BUDGET, grid[0], int(100.0 * grid[0] / today[0]), g16[0], int(100.0 * g16[0] / today[0]), both[0], both[1], tile[0], int(100.0 * tile[0] / today[0])])

func _digests() -> void:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	var tctx := HashingContext.new()
	tctx.start(HashingContext.HASH_MD5)
	for s in [1, 77, 424242]:
		var g = WorldGen.new(s)
		var cl := Climate.new(s, true)
		for v in _mid_chunks(12, s % 13) + [Vector2i(0, 160), Vector2i(639, 160), Vector2i(320, 2)]:
			var t: PackedByteArray = g.generate_chunk(v.x, v.y)
			tctx.update(t)
			ctx.update(cl.biome_chunk(v.x, v.y, t))
	print("BIOGEN digest terrain %s  biomes %s" % [tctx.finish().hex_encode(), ctx.finish().hex_encode()])

## Land share per biome over the whole planet (a sample every STEP tiles), natural table vs the start rule.
func _distribution() -> void:
	var step := 128 if quick else 64
	var seeds := [1, 2, 3] if quick else [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
	for s in seeds:
		var g = WorldGen.new(s)
		var nat := Climate.new(s, false)
		var rule := Climate.new(s, true)
		var cn := PackedInt32Array(); cn.resize(B_COUNT)
		var cr := PackedInt32Array(); cr.resize(B_COUNT)
		var band := PackedInt32Array(); band.resize(B_COUNT)    # the landing band |y - H/2| < H/8, rule applied
		var lat6 := []                                           # temperate share per latitude sixth (rule)
		for i in 6:
			lat6.append([0, 0])
		var land := 0
		var water := 0
		var band_land := 0
		for y in range(Defs.POLAR_BAND + 64, Defs.WORLD_H - Defs.POLAR_BAND - 64, step):
			for x in range(0, Defs.WORLD_W, step):
				var t: int = g.terrain_at(x, y)
				if t == T.WATER or t == T.ICE:
					water += 1
					continue
				land += 1
				var c: Vector2i = nat.climate(x, y)
				var sp: Array = rule.hotspots(x, y)
				var bn: int = nat.biome(c.x, c.y, t, x, y, sp)
				var br: int = rule.biome(c.x, c.y, t, x, y, sp)
				cn[bn] += 1
				cr[br] += 1
				var l6: int = clampi(y * 6 / Defs.WORLD_H, 0, 5)
				lat6[l6][1] += 1
				if br == B.TEMPERATE:
					lat6[l6][0] += 1
				if absi(y - Defs.WORLD_H / 2) < Defs.WORLD_H / 8:
					band[br] += 1
					band_land += 1
		var names := []
		for b in rule.rolled:
			names.append(B_NAMES[b])
		print("BIOGEN dist seed %d land %d%%  rolled %d: %s" % [s, 100 * land / maxi(1, land + water), rule.rolled.size(), ",".join(names)])
		print("BIOGEN dist seed %d natural  %s" % [s, _shares(cn, land)])
		print("BIOGEN dist seed %d rule     %s  (biomes >=2%% of land: %d)" % [s, _shares(cr, land), _count(cr, land, 2)])
		print("BIOGEN dist seed %d band     %s" % [s, _shares(band, band_land)])
		var l := []
		for i in 6:
			l.append("%d%%" % (100 * lat6[i][0] / maxi(1, lat6[i][1])))
		print("BIOGEN dist seed %d temperate by latitude sixth (N->S): %s" % [s, " ".join(l)])

func _shares(c: PackedInt32Array, total: int) -> String:
	var parts := []
	for b in B_COUNT:
		if c[b] > 0:
			parts.append("%s %d%%" % [B_NAMES[b], int(round(100.0 * c[b] / maxi(1, total)))])
	return ", ".join(parts)

func _count(c: PackedInt32Array, total: int, min_pct: int) -> int:
	var k := 0
	for b in B_COUNT:
		if c[b] * 100 >= min_pct * total:
			k += 1
	return k
