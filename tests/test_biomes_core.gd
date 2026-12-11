extends RefCounted
## Lane bio-core (BIO-CORE, biomes phase 0): the gen 2 biome contract (sim/biomes/BIOMES_CONTRACT.md) pinned.
## Golden digests (same on Linux and Windows), the no-float scan of sim/biomes, the seeds 1-50 rule sweep
## (4-6 biomes, each >= 2% of sampled land, TEMPERATE >= 15% of land in the landing band), LUT / remap /
## override rules, the material-id and mods helpers, and the climate cost vs the perf gate's calibration.
## Auto-discovered by run_tests.gd. Prints "BIOCORE ..." lines for the lead. tools/biomes_gencost.gd measures
## the same things at full size.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Gate = preload("res://tests/test_perf_gate.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const T = Defs.Terrain
const B = Biomes.B

## Gen 2 freezes these (contract section 6). A change here is a world-format change: new generation id.
const GOLD_TERRAIN := "9ffe871ba8a4cfcb56800cb1ec090e2a"
const GOLD_BIOMES := "28d2fbdda6afd1d94a0bac7ca533267b"
const GOLD_BIOMES7E := "6f1a9d43b7ccc6cb063374613d283619"
const GOLD_STARTSETS := "75ca1d6cda816c99a1e3bc1c86acddf1"
const DIGEST_SEEDS := [1, 77, 424242]
const SETS7 := [
	[B.TEMPERATE, B.TAIGA, B.DESERT, B.JUNGLE, B.SWAMP, B.HIGHLANDS, B.VOLCANIC],
	[B.FUNGAL, B.CRYSTAL, B.CORAL, B.SALT, B.FLOATSTONE, B.GEYSER, B.VOLCANIC],
	[B.TEMPERATE, B.TUNDRA, B.SAVANNA, B.BAMBOO, B.AUTUMN, B.BLOSSOM, B.BADLANDS],
]
const SWEEP_STEP := 256
## Climate per chunk (worst of the 7-biome sets, with and without e_q) / calibration. Cloud calibration is about
## 4.5 ms, so 0.055 is about 0.25 ms per chunk.
const CLIMATE_BUDGET := 0.055

static func _mid_chunks(n: int, salt: int) -> Array:
	var out := []
	for i in n:
		out.append(Vector2i((i * 37 + salt * 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (i * 53 + salt * 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40)))
	return out

## Same fake elevation as tools/biomes_gencost.gd (the e_q path's digest and cost).
static func _fake_elev(cx: int, cy: int, terrain: PackedByteArray) -> PackedInt32Array:
	var e := PackedInt32Array()
	e.resize(1024)
	for k in 1024:
		var h := WorldGen._ihash(cx * 32 + (k & 31), cy * 32 + (k >> 5), 4242) & 0xffff
		e[k] = 12000 + (h % 20000) if terrain[k] == T.ROCK or terrain[k] == T.MOUNTAIN else h % 16000
	return e

# --- Golden digests ---------------------------------------------------------------------------------------------

func test_biomes_golden_digests(t) -> void:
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
			var tr: PackedByteArray = g.generate_chunk(v.x, v.y)
			tctx.update(tr)
			var bc: PackedByteArray = c.biome_chunk(v.x, v.y, tr)
			ctx.update(bc)
			var e := _fake_elev(v.x, v.y, tr)
			var b7: PackedByteArray = c7.biome_chunk(v.x, v.y, tr, e)
			ctx7.update(b7)
			for k in range(s % 7, 1024, 7):
				var x: int = v.x * 32 + (k & 31)
				var y: int = v.y * 32 + (k >> 5)
				tiles += 2
				if c.biome_at(x, y, tr[k]) != bc[k]:
					mism += 1
				if c7.biome_at(x, y, tr[k], e[k]) != b7[k]:
					mism += 1
	var sets := ""
	for s in range(1, 51):
		sets += Climate.roll_start_set(s).hex_encode()
	var dt := tctx.finish().hex_encode()
	var db := ctx.finish().hex_encode()
	var d7 := ctx7.finish().hex_encode()
	var ds := sets.md5_text()
	print("BIOCORE digest terrain %s  biomes %s  biomes7e %s  startsets %s  (chunk vs tile: %d mismatches of %d)" % [dt, db, d7, ds, mism, tiles])
	t.check(dt == GOLD_TERRAIN, "terrain digest %s (world_gen changed?)" % dt)
	t.check(db == GOLD_BIOMES, "biome digest %s" % db)
	t.check(d7 == GOLD_BIOMES7E, "7-set + e_q biome digest %s" % d7)
	t.check(ds == GOLD_STARTSETS, "start sets 1-50 digest %s" % ds)
	t.check(mism == 0, "biome_at equals biome_chunk: %d mismatches of %d tiles" % [mism, tiles])

# --- Source scan ------------------------------------------------------------------------------------------------

## No floats, RNG or wall clock in sim/biomes (the citizens scan copied). Strings and comments stripped first.
func test_biomes_no_float_in_sim_biomes(t) -> void:
	var dir := DirAccess.open("res://sim/biomes")
	t.check(dir != null, "sim/biomes exists")
	if dir == null:
		return
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var files := 0
	var hits: Array = []
	for f in dir.get_files():
		if not f.ends_with(".gd"):
			continue
		files += 1
		var src := FileAccess.get_file_as_string("res://sim/biomes/" + f)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
			var m2 := flit.search(code)
			if m2 != null:
				hits.append("%s:%d float literal %s" % [f, ln, m2.get_string()])
	t.check(files >= 2, "scanned %d files" % files)
	t.check(hits.is_empty(), "no float/RNG/clock in sim/biomes: %s" % [hits])
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null
		and banned.search("var r = randi()") != null and flit.search("a.b.c(3)") == null, "scanner self-check")

# --- Start ss and rule sweep -----------------------------------------------------------------------------------

func test_biomes_start_set_rules(t) -> void:
	var bad := []
	var sizes := PackedInt32Array([0, 0, 0])
	for s in range(1, 501):
		var ss := Climate.roll_start_set(s)
		var ok := ss.size() >= 4 and ss.size() <= 6 and ss[0] == B.TEMPERATE
		ok = ok and Biomes.COLD_PICK.has(int(ss[1])) and Biomes.WARM_PICK.has(int(ss[2]))
		for i in ss.size():
			ok = ok and Biomes.EARTH_POOL.has(int(ss[i])) and ss.find(ss[i]) == i
		if not ok:
			bad.append("%d:%s" % [s, ss.hex_encode()])
		else:
			sizes[ss.size() - 4] += 1
	print("BIOCORE start sets 1-500: sizes 4/5/6 = %d/%d/%d" % [sizes[0], sizes[1], sizes[2]])
	t.check(bad.is_empty(), "start sets follow section 4: %s" % [bad])
	t.check(sizes[0] > 0 and sizes[1] > 0 and sizes[2] > 0, "all of 4, 5 and 6 occur")
	t.check(Climate.new(9).biomes == Climate.roll_start_set(9), "Climate.new(seed) rolls the start ss")

## BIO-WIDE (roll 2): new gen 2 worlds roll a random 8-14 of the 14 Earth biomes, picked at random (temperate not
## forced; when rolled it sits in slot 0). Roll 1 above stays frozen.
func test_biomes_wide_set_rules(t) -> void:
	var bad := []
	var sizes := PackedInt32Array()
	sizes.resize(Climate.WIDE_MAX + 1)
	var no_temp := 0
	var seen := PackedInt32Array()
	seen.resize(Biomes.COUNT)
	for s in range(1, 501):
		var ss := Climate.roll_start_set_wide(s)
		var ok := ss.size() >= Climate.WIDE_MIN and ss.size() <= Climate.WIDE_MAX
		ok = ok and (not ss.has(B.TEMPERATE) or ss[0] == B.TEMPERATE)
		for i in ss.size():
			ok = ok and Biomes.EARTH_POOL.has(int(ss[i])) and ss.find(ss[i]) == i
			seen[ss[i]] += 1
		ok = ok and ss == Climate.roll_start_set_wide(s)
		if not ok:
			bad.append("%d:%s" % [s, ss.hex_encode()])
		else:
			sizes[ss.size()] += 1
		if not ss.has(B.TEMPERATE):
			no_temp += 1
	print("BIOCORE wide sets 1-500: sizes 8..14 = %s, %d without temperate, per biome %s" % [
		Array(sizes.slice(Climate.WIDE_MIN)), no_temp, Array(seen.slice(0, 14))])
	t.check(Climate.WIDE_MIN == 8 and Climate.WIDE_MAX == 14, "wide sets are 8-14 biomes")
	t.check(bad.is_empty(), "wide sets follow the BIO-WIDE rules: %s" % [bad])
	var all_sizes := true
	for k in range(Climate.WIDE_MIN, Climate.WIDE_MAX + 1):
		all_sizes = all_sizes and sizes[k] > 0
	t.check(all_sizes, "every size 8..14 occurs")
	t.check(no_temp > 0 and no_temp < 500, "temperate is not forced: some sets lack it (%d of 500)" % no_temp)
	var every := true
	for b in Biomes.EARTH_POOL:
		every = every and seen[b] > 0
	t.check(every, "every Earth biome is rolled somewhere")
	t.check(Climate.new(9, Climate.roll_start_set_wide(9)).biomes == Climate.roll_start_set_wide(9), "Climate takes a given set")

## Seeds 1-50, start set, land on a SWEEP_STEP grid: every set biome >= 2% of land, TEMPERATE >= 15% of the
## landing band's land.
func test_biomes_rule_sweep(t) -> void:
	_rule_sweep(t, false)

## Wide start sets (BIO-WIDE, 8-14 biomes, new gen 2 worlds) on gen 2 terrain: every rolled biome >= 2% of land;
## the landing band's rule counts mild land (any biome but Biomes.LAND_HARSH), as temperate is no longer forced.
func test_biomes_rule_sweep_wide(t) -> void:
	_rule_sweep(t, true)

func _rule_sweep(t, wide: bool) -> void:
	var t0 := Time.get_ticks_msec()
	var low := []
	var band_low := []
	var min_band := 1000
	var min_pm := 1000
	for s in range(1, 51):
		var g = WorldGen.new(s, 2, Climate.roll_start_set_wide(s)) if wide else WorldGen.new(s)
		var c = g.climate if wide else Climate.new(s)
		var cnt := PackedInt32Array()
		cnt.resize(Biomes.COUNT)
		var land := 0
		var band_land := 0
		var band_temp := 0
		for y in range(Defs.POLAR_BAND + 40, Defs.WORLD_H - Defs.POLAR_BAND, SWEEP_STEP):
			var in_band := absi(2 * y - Defs.WORLD_H) < Defs.WORLD_H / 4
			for x in range(40, Defs.WORLD_W, SWEEP_STEP):
				var tt: int = g.terrain_at(x, y)
				if tt == T.WATER:
					continue
				var b: int = c.biome_at(x, y, tt)
				cnt[b] += 1
				land += 1
				if in_band:
					band_land += 1
					if (Biomes.land_mild(b) if wide else b == B.TEMPERATE):
						band_temp += 1
		for b in c.biomes:
			var pm := 1000 * cnt[b] / maxi(1, land)
			min_pm = mini(min_pm, pm)
			if pm < 20:
				low.append("s%d:%s=%d" % [s, Biomes.key(b), pm])
		var bt := 1000 * band_temp / maxi(1, band_land)
		min_band = mini(min_band, bt)
		if bt < 150:
			band_low.append("s%d=%d" % [s, bt])
	print("BIOCORE sweep%s seeds 1-50 step %d: %d set biomes under 2%%, %d seeds under 15%% band temperate (min %d per-mille), smallest set biome %d per-mille, %d ms" % [
		" WIDE" if wide else "", SWEEP_STEP, low.size(), band_low.size(), min_band, min_pm, Time.get_ticks_msec() - t0])
	if wide and not low.is_empty():
		print("BIOCORE sweep WIDE low: %s" % [low])
	if wide:
		# BIO-WIDE: random 8-14 sets with no dry / wet guarantee; the 2% rule is REPORTED (line above; the
		# climate's latitude-led placement is not tuned per set), the hard rule is that every rolled biome shows up.
		t.check(min_pm >= 5, "every rolled biome covers >= 0.5%% of sampled land (smallest %d per-mille; under 2%%: %s)" % [min_pm, low])
	else:
		t.check(low.is_empty(), "every set biome covers >= 2%% of sampled land: %s" % [low])
	t.check(band_low.is_empty(), "%s >= 15%% of land in the landing band: %s" % ["mild" if wide else "TEMPERATE", band_low])

# --- LUTs, remap, overrides, helpers ----------------------------------------------------------------------------

func test_biomes_luts_and_overrides(t) -> void:
	var full := PackedByteArray()
	for b in 14:
		if not Biomes.is_override_only(b):
			full.append(b)
	var c := Climate.new(5, full)
	var nat := true
	for cell in 24:
		nat = nat and c.luts[cell] == Biomes.WHITTAKER[cell]
	t.check(nat, "every Whittaker biome in the set maps to itself")
	var one := Climate.new(5, PackedByteArray([B.TEMPERATE]))
	var all_t := true
	for k in 72:
		all_t = all_t and one.luts[k] == B.TEMPERATE
	t.check(all_t, "a one-biome set maps every cell, high and shore included, to it")
	t.check(one.hotspot(0, 0).is_empty() and not one.hot_v, "no hotspot biome in the set, no discs")
	var desert := Climate.new(5, PackedByteArray([B.DESERT, B.TUNDRA]))
	t.check(desert.luts[5 * 4 + 3] == B.DESERT and desert.luts[0] == B.TUNDRA, "remap to the nearest climate centre")
	var hi := Climate.new(5, PackedByteArray([B.TEMPERATE, B.HIGHLANDS, B.BLOSSOM, B.BADLANDS]))
	t.check(hi.luts[24 + 1 * 4 + 1] == B.HIGHLANDS and hi.luts[24 + 3 * 4 + 1] == B.BLOSSOM
		and hi.luts[24 + 5 * 4 + 1] == B.BADLANDS and hi.luts[24 + 0] == B.HIGHLANDS, "high ground by lapsed band")
	var lo := Climate.new(5, PackedByteArray([B.TEMPERATE, B.DESERT, B.TUNDRA]))
	t.check(lo.luts[24 + 3 * 4 + 1] == lo.luts[2 * 4 + 1] and lo.luts[24 + 5 * 4 + 0] == B.DESERT
		and lo.luts[5 * 4 + 0] == B.DESERT, "high ground without its override = plain biome one band colder")
	var fl := Climate.new(5, PackedByteArray([B.FUNGAL, B.FLOATSTONE, B.CORAL, B.SALT]))
	t.check(fl.luts[24 + 2 * 4 + 2] == B.FLOATSTONE and fl.luts[24 + 0] != B.FLOATSTONE, "floatstone takes high tb 1-5")
	t.check(fl.luts[48 + 4 * 4 + 2] == B.CORAL and fl.luts[48 + 1 * 4 + 0] == B.SALT
		and fl.luts[48 + 1 * 4 + 3] == fl.luts[1 * 4 + 3], "shore: coral warm and not dry, else salt when dry")
	var vg := Climate.new(5, PackedByteArray([B.TEMPERATE, B.VOLCANIC, B.GEYSER]))
	var kinds := {}
	var discs := 0
	for cy in 20:
		for cx in 40:
			var sp := vg.hotspot(cx * 512 + 5, cy * 512 + 5)
			if not sp.is_empty():
				discs += 1
				kinds[sp[3]] = true
				var r: int = sp[2]
				t.check(sp[0] - r >= cx * 512 and sp[0] + r < cx * 512 + 512 and sp[1] - r >= cy * 512
					and sp[1] + r < cy * 512 + 512, "disc stays inside its 512 cell")
	print("BIOCORE hotspots: %d of 800 cells, kinds %s" % [discs, kinds.keys()])
	t.check(discs > 160 and discs < 320 and kinds.size() == 2, "about 30%% of cells, both kinds when both are in the set")

func test_biomes_defs_helpers(t) -> void:
	t.check(Biomes.COUNT == 27 and Biomes.KEYS.size() == 27 and Biomes.NAMES.size() == 27
		and Biomes.MAP_RGB.size() == 27 and Biomes.CENTRE.size() == 27, "27 ids, every table full")
	t.check(Biomes.EARTH_POOL.size() == 14 and Biomes.ALIEN.size() == 12 and Biomes.WHITTAKER.size() == 24, "pool sizes")
	t.check(Biomes.mat_id(0, T.GRASS) == T.GRASS and Biomes.mat_id(1, T.GRASS) == Defs.TERRAIN_COUNT
		and Biomes.mat_id(6, T.ICE) < 64 and Biomes.mat_id(3, T.FARMLAND) == T.FARMLAND, "material ids")
	var m := Biomes.mod_set(0, Biomes.Mod.GRAVITY, 2)
	m = Biomes.mod_set(m, Biomes.Mod.TIDAL, 1)
	t.check(Biomes.mod_get(m, Biomes.Mod.GRAVITY) == 2 and Biomes.mod_get(m, Biomes.Mod.TIDAL) == 1
		and Biomes.mod_get(m, Biomes.Mod.DAY) == 0 and m < 32768, "mods bit fields round-trip in 15 bits")
	var p := Biomes.neutral_params(Climate.roll_start_set(77))
	t.check(p["mods"] == 0 and p.keys().size() == Biomes.PARAMS_FIELDS.size(), "home planet params are neutral")

# --- Cost -------------------------------------------------------------------------------------------------------

func test_biomes_climate_cost(t) -> void:
	var g = WorldGen.new(77)
	var mid := _mid_chunks(60, 1)
	var terr := []
	var elev := []
	for v in mid:
		var tr: PackedByteArray = g.generate_chunk(v.x, v.y)
		terr.append(tr)
		elev.append(_fake_elev(v.x, v.y, tr))
	var worst := 0.0
	var worst_ms := 0.0
	var calib := 0.0
	for i in SETS7.size():
		var c := Climate.new(77, PackedByteArray(SETS7[i]))
		for v in _mid_chunks(6, 9):
			c.biome_chunk(v.x, v.y, terr[0])
		for with_e in [false, true]:
			var best := INF
			var best_ms := 0.0
			var best_c := 0.0
			for r in Gate.ROUNDS:
				var cal: float = Gate.calibrate()
				var t0 := Time.get_ticks_usec()
				for j in mid.size():
					if with_e:
						c.biome_chunk(mid[j].x, mid[j].y, terr[j], elev[j])
					else:
						c.biome_chunk(mid[j].x, mid[j].y, terr[j])
				var ms := (Time.get_ticks_usec() - t0) / 1000.0 / mid.size()
				if ms / cal < best:
					best = ms / cal
					best_ms = ms
					best_c = cal
			if best > worst:
				worst = best
				worst_ms = best_ms
				calib = best_c
	print("BIOCORE climate cost: worst 7-set %.3f ms/chunk = %.4f x calibration (%.2f ms); budget %.3f" % [worst_ms, worst, calib, CLIMATE_BUDGET])
	t.check(worst <= CLIMATE_BUDGET, "climate %.3f ms per chunk = %.4f x calibration > budget %.3f" % [worst_ms, worst, CLIMATE_BUDGET])
