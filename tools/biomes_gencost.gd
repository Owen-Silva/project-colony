extends SceneTree
## BIO-CORE measuring tool (gen 2 biomes, sim/biomes/climate.gd; contract sim/biomes/BIOMES_CONTRACT.md).
## Moved from the biomes-plan probe and pointed at the real files. Headless, no game state:
##   godot --headless --path . -s tools/biomes_gencost.gd [-- --quick]
## Prints BIOGEN lines: costs (vs the perf gate's calibration), golden digests (compare Linux vs Windows),
## the seeds 1-50 coverage sweep and the chunk-vs-tile equality check. tests/test_biomes_core.gd pins them.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Gate = preload("res://tests/test_perf_gate.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const T = Defs.Terrain
const B = Biomes.B

## Seven-biome sets for the cost check: Earth-like with both high-ground overrides, all overrides
## (hotspots of both kinds, coral/salt shores, floatstone), and a mixed one.
const SETS7 := [
	[B.TEMPERATE, B.TAIGA, B.DESERT, B.JUNGLE, B.SWAMP, B.HIGHLANDS, B.VOLCANIC],
	[B.FUNGAL, B.CRYSTAL, B.CORAL, B.SALT, B.FLOATSTONE, B.GEYSER, B.VOLCANIC],
	[B.TEMPERATE, B.TUNDRA, B.SAVANNA, B.BAMBOO, B.AUTUMN, B.BLOSSOM, B.BADLANDS],
]
const DIGEST_SEEDS := [1, 77, 424242]

var quick := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--quick":
			quick = true
	print("BIOGEN godot %s, os %s, cores %d" % [Engine.get_version_info().string, OS.get_name(), OS.get_processor_count()])
	_costs()
	_digests()
	_sweep(256)
	if OS.get_environment("BIOGEN_HIST") == "1":
		_hist(256)
		_hist(128)
	quit()

func _mid_chunks(n: int, salt: int) -> Array:
	var out := []
	for i in n:
		out.append(Vector2i((i * 37 + salt * 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (i * 53 + salt * 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40)))
	return out

## Fake BIO-GEN elevation for the e_q path (cost and digest only): high on ROCK/MOUNTAIN, low elsewhere.
static func fake_elev(cx: int, cy: int, terrain: PackedByteArray) -> PackedInt32Array:
	var e := PackedInt32Array()
	e.resize(1024)
	for k in 1024:
		var h := WorldGen._ihash(cx * 32 + (k & 31), cy * 32 + (k >> 5), 4242) & 0xffff
		e[k] = 12000 + (h % 20000) if terrain[k] == T.ROCK or terrain[k] == T.MOUNTAIN else h % 16000
	return e

## Best-of-3 ms per chunk for work(cx, cy) over the chunks, with the perf gate's calibration ratio.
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
	print("BIOGEN cost %-28s %.3f ms/chunk  worst %.3f ms  ratio %.4f (calibration %.2f ms, n=%d)" % [label, best, worst, best / best_c, best_c, chunks.size()])
	return [best, best / best_c, best_c]

func _costs() -> void:
	var g = WorldGen.new(77)
	var n := 40 if quick else 160
	var mid := _mid_chunks(n, 1)
	var cache := {}
	var elev := {}
	for v in mid:
		cache[v] = g.generate_chunk(v.x, v.y)
		elev[v] = fake_elev(v.x, v.y, cache[v])
	var home := Climate.new(77)
	for v in _mid_chunks(8, 9):
		home.biome_chunk(v.x, v.y, g.generate_chunk(v.x, v.y))
	var today: Array = _time("today generate_chunk", mid, func(cx, cy): g.generate_chunk(cx, cy))
	var start: Array = _time("climate start set (%d)" % home.biomes.size(), mid, func(cx, cy): home.biome_chunk(cx, cy, cache[Vector2i(cx, cy)]))
	var worst_ms: float = start[0]
	var worst_ratio: float = start[1]
	for i in SETS7.size():
		var c := Climate.new(77, PackedByteArray(SETS7[i]))
		var r: Array = _time("climate 7-set %d" % i, mid, func(cx, cy): c.biome_chunk(cx, cy, cache[Vector2i(cx, cy)]))
		var re: Array = _time("climate 7-set %d + e_q" % i, mid, func(cx, cy): c.biome_chunk(cx, cy, cache[Vector2i(cx, cy)], elev[Vector2i(cx, cy)]))
		for x in [r, re]:
			if x[0] > worst_ms:
				worst_ms = x[0]
				worst_ratio = x[1]
	# BIO-WIDE: the 8-14 biome start sets new gen 2 worlds roll (more borders, fewer one-cell chunks / blocks),
	# plus the full 14-biome Earth set (ws -1) as the worst case
	var wide_ms := 0.0
	var wide_ratio := 0.0
	for ws in [1, 77, 424242, -1]:
		var cw := Climate.new(77, PackedByteArray(Biomes.EARTH_POOL) if ws < 0 else Climate.roll_start_set_wide(ws))
		var rw: Array = _time("climate wide set %d (%d)" % [ws, cw.biomes.size()], mid, func(cx, cy): cw.biome_chunk(cx, cy, cache[Vector2i(cx, cy)]))
		var rwe: Array = _time("climate wide set %d + e_q" % ws, mid, func(cx, cy): cw.biome_chunk(cx, cy, cache[Vector2i(cx, cy)], elev[Vector2i(cx, cy)]))
		for x in [rw, rwe]:
			if x[0] > wide_ms:
				wide_ms = x[0]
				wide_ratio = x[1]
	print("BIOGEN WIDE worst wide-set climate %.3f ms/chunk (ratio %.4f) vs 4-6 start set %.3f ms | target 0.25 ms" % [wide_ms, wide_ratio, start[0]])
	print("BIOGEN SUMMARY today %.3f ms/chunk (ratio %.4f) | climate start %.3f ms (ratio %.4f) | worst incl 7-sets and e_q %.3f ms (ratio %.4f) | target 0.25 ms" % [
		today[0], today[1], start[0], start[1], worst_ms, worst_ratio])

func _digests() -> void:
	var tctx := HashingContext.new()
	tctx.start(HashingContext.HASH_MD5)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	var ctx7 := HashingContext.new()
	ctx7.start(HashingContext.HASH_MD5)
	var mism := 0
	var tiles := 0
	for s in DIGEST_SEEDS:
		var g = WorldGen.new(s)
		var c := Climate.new(s)
		var c7 := Climate.new(s, PackedByteArray(SETS7[s % 3]))
		for v in _mid_chunks(12, s % 13) + [Vector2i(0, 160), Vector2i(639, 160), Vector2i(320, 2)]:
			var t: PackedByteArray = g.generate_chunk(v.x, v.y)
			tctx.update(t)
			var bc: PackedByteArray = c.biome_chunk(v.x, v.y, t)
			ctx.update(bc)
			var e := fake_elev(v.x, v.y, t)
			var b7: PackedByteArray = c7.biome_chunk(v.x, v.y, t, e)
			ctx7.update(b7)
			for k in range(0, 1024, 3 if quick else 1):
				var x: int = v.x * 32 + (k & 31)
				var y: int = v.y * 32 + (k >> 5)
				tiles += 2
				if c.biome_at(x, y, t[k]) != bc[k]:
					mism += 1
				if c7.biome_at(x, y, t[k], e[k]) != b7[k]:
					mism += 1
	var sets := ""
	for s in range(1, 51):
		sets += Climate.roll_start_set(s).hex_encode()
	print("BIOGEN digest terrain %s  biomes %s  biomes7e %s  startsets %s" % [tctx.finish().hex_encode(), ctx.finish().hex_encode(),
		ctx7.finish().hex_encode(), sets.md5_text()])
	print("BIOGEN equal chunk vs tile: %d mismatches of %d tiles" % [mism, tiles])

## Coverage sweep: seeds 1-50, start set, land tiles on a step-tile grid (corner points, so biome_at is cheap).
func _sweep(step: int) -> void:
	var t0 := Time.get_ticks_msec()
	var fail_cover := 0
	var fail_band := 0
	var min_band := 1000
	var pool_min := PackedInt32Array()
	var pool_n := PackedInt32Array()
	pool_min.resize(Biomes.COUNT)
	pool_min.fill(1000)
	pool_n.resize(Biomes.COUNT)
	var bad := []
	for s in range(1, 51):
		var g = WorldGen.new(s)
		var c := Climate.new(s)
		var cnt := PackedInt32Array()
		cnt.resize(Biomes.COUNT)
		var land := 0
		var band_land := 0
		var band_temp := 0
		for y in range(Defs.POLAR_BAND + 40, Defs.WORLD_H - Defs.POLAR_BAND, step):
			var in_band := absi(2 * y - Defs.WORLD_H) < Defs.WORLD_H / 4
			for x in range(40, Defs.WORLD_W, step):
				var tt: int = g.terrain_at(x, y)
				if tt == T.WATER:
					continue
				var b := c.biome_at(x, y, tt)
				cnt[b] += 1
				land += 1
				if in_band:
					band_land += 1
					if b == B.TEMPERATE:
						band_temp += 1
		var parts := []
		var low := false
		for b in c.biomes:
			var pm := 1000 * cnt[b] / maxi(1, land)
			parts.append("%s %d" % [Biomes.key(b), pm])
			pool_min[b] = mini(pool_min[b], pm)
			pool_n[b] += 1
			if pm < 20:
				low = true
				bad.append("s%d:%s=%d" % [s, Biomes.key(b), pm])
		var bt := 1000 * band_temp / maxi(1, band_land)
		min_band = mini(min_band, bt)
		if low:
			fail_cover += 1
		if bt < 150:
			fail_band += 1
		print("BIOGEN sweep seed %d land %d  per-mille: %s | temperate in landing band %d" % [s, land, ", ".join(parts), bt])
	var pool := []
	for b in Biomes.EARTH_POOL:
		pool.append("%s n%d min%d" % [Biomes.key(b), pool_n[b], pool_min[b] if pool_n[b] > 0 else -1])
	print("BIOGEN pool %s" % ", ".join(pool))
	print("BIOGEN SWEEP step %d: seeds failing 2%% cover %d, failing 15%% band %d, min band temperate %d per-mille, %d ms | low: %s" % [
		step, fail_cover, fail_band, min_band, Time.get_ticks_msec() - t0, " ".join(bad)])

## Tuning data (BIOGEN_HIST=1): per seed, sparse counts of the sweep's land samples by
## bin = ((disc * 2 + band) * 3 + cls) * 96 + tq * 8 + mq, where tq = t * 12 >> 16, mq = m >> 13 (the tile's own
## climate), cls = 0 plain / 1 ROCK-MOUNTAIN / 2 SAND, band = landing band, disc = inside a hotspot disc.
func _hist(step: int) -> void:
	for s in range(1, 51):
		var g = WorldGen.new(s)
		var c := Climate.new(s, PackedByteArray([B.TEMPERATE, B.VOLCANIC]))
		var cnt := PackedInt32Array()
		cnt.resize(1152)
		for y in range(Defs.POLAR_BAND + 40, Defs.WORLD_H - Defs.POLAR_BAND, step):
			var band := 1 if absi(2 * y - Defs.WORLD_H) < Defs.WORLD_H / 4 else 0
			for x in range(40, Defs.WORLD_W, step):
				var tt: int = g.terrain_at(x, y)
				if tt == T.WATER:
					continue
				var cl := c.climate_at(x, y)
				var disc := 1 if c.biome_at(x, y, T.GRASS) == B.VOLCANIC else 0
				var cls: int = Climate.TCLS[tt]
				cnt[((disc * 2 + band) * 3 + cls) * 96 + ((cl >> 16) * 12 >> 16) * 8 + ((cl & 0xffff) >> 13)] += 1
		var parts := []
		for i in 1152:
			if cnt[i] > 0:
				parts.append("%d:%d" % [i, cnt[i]])
		var ids := []
		for b in Climate.roll_start_set(s):
			ids.append(str(b))
		print("BIOGEN hist step %d seed %d set %s | %s" % [step, s, ",".join(ids), " ".join(parts)])
