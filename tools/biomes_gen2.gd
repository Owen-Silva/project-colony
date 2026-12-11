extends SceneTree
## BIO-GEN measuring tool (gen 2 = biome worlds; sim/biomes/BIOMES_CONTRACT.md section 12). Headless, no game state:
##   godot --headless --path . -s tools/biomes_gen2.gd
## Prints "GEN2 ..." lines: the gen 2 golden digests at full size (every tile of every digest chunk checked on the
## tile path; compare Linux vs Windows; tests/test_biomes_gen.gd pins the same digests), the gen 2 chunk cost vs
## gen 1 (best of 3, vs the perf gate's calibration), and the temperate landings of seeds 1-10 with the biome mix
## round them. Shares its helpers with tests/test_biomes_gen.gd.

const TG = preload("res://tests/test_biomes_gen.gd")
const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")

func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var r: Dictionary = TG.gen2_digest(1)
	print("GEN2 digest terrain %s biomes %s" % [r.terrain, r.biomes])
	print("GEN2 checks chunks %d hotspot_chunks %d eq_mism %d tile_mism %d of %d tiles (%d ms)" % [r.chunks, r.hot_chunks,
		r.eq_mism, r.tile_mism, r.tiles, Time.get_ticks_msec() - t0])
	print("GEN2 mix %s" % TG.hist_text(r.hist))
	var worst_x := 0.0
	var worst_ms := 0.0
	var worst_ratio := 0.0
	var chunks: Array = TG._mid_chunks(160, 1)
	for s in TG.DIGEST_SEEDS:
		var worlds: Array = TG.gen2_worlds(s)
		for wi in worlds.size():
			var c: Array = TG.gen2_cost(WorldGen.new(s), worlds[wi], chunks, 3)
			var label: String = "home" if wi == 0 else "set%d" % wi
			print("GEN2 cost seed %d %s: gen1 %.3f ms gen2 %.3f ms extra %.3f ms = %.4f x cal (cal %.2f ms) gen2/cal %.4f" % [
				s, label, c[0], c[1], c[2], c[3], c[4], c[1] / c[4]])
			worst_x = maxf(worst_x, c[3])
			worst_ms = maxf(worst_ms, c[2])
			worst_ratio = maxf(worst_ratio, c[1] / c[4])
		# BIO-WIDE: the same seed's new-world planet (10-12 biomes, Climate.roll_start_set_wide)
		var gw = WorldGen.new(s, 2, Climate.roll_start_set_wide(s))
		var cw: Array = TG.gen2_cost(WorldGen.new(s), gw, chunks, 3)
		print("GEN2 cost seed %d wide(%d): gen1 %.3f ms gen2 %.3f ms extra %.3f ms = %.4f x cal (cal %.2f ms) gen2/cal %.4f" % [
			s, gw.climate.biomes.size(), cw[0], cw[1], cw[2], cw[3], cw[4], cw[1] / cw[4]])
	var bad := []
	for row in TG.gen2_landings(10, true):
		print("GEN2 landing seed %d (%d, %d) %s gen %d | set %s | round it: %s" % [row[0], row[1], row[2],
			Biomes.NAMES[row[3]], row[6], Array(row[4]).map(func(b): return Biomes.NAMES[b]), TG.hist_text(row[5])])
		print("GEN2 landbox seed %d share %s (rule >= %d%% of %dx%d) ring %d (stages to %d, wide to %d) | no share rule (%d, %d) %s" % [
			row[0], TG.share_text(row[7]), Defs.LANDING_TEMPERATE_PCT, 2 * Defs.LANDING_TEMPERATE_RADIUS + 1,
			2 * Defs.LANDING_TEMPERATE_RADIUS + 1, row[10], Defs.LANDING_SEARCH_STAGES[-1], Defs.LANDING_WIDE_STAGES[-1],
			row[8].x, row[8].y, TG.share_text(row[9])])
		if row[3] != Biomes.B.TEMPERATE:
			bad.append(row[0])
	print("GEN2 SUMMARY digest %s/%s eq_mism %d tile_mism %d | worst extra %.3f ms/chunk = %.4f x cal (budget %.3f) | worst gen2/cal %.4f | non-temperate landings %s | %d ms" % [
		r.terrain.substr(0, 8), r.biomes.substr(0, 8), r.eq_mism, r.tile_mism, worst_ms, worst_x, TG.GEN2_EXTRA_BUDGET,
		worst_ratio, bad, Time.get_ticks_msec() - t0])
	quit()
