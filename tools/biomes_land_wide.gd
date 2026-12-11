extends SceneTree
## BIO-LAND-3 measuring tool (gen 2): find_landing's wide search (Defs.LANDING_WIDE_STAGES) on seeds 1-10.
## Per seed, each on a fresh World (cold caches): the landing (tile, temperate share, ring), find_landing ms and
## chunks generated with the wide search and without it (wide = false: stages to 400 + fallback), the pre-BIO-LAND-3
## ring walk (whole square filtered per ring, stages to 400 + fallback: must give the wide = false tile), and a
## brute-force reference (the plain stage loop run out to the last wide radius, its own full tables, no fallback;
## nothing found -> the wide = false tile): must give the find_landing tile. Extra rows at higher shares exercise
## the bands. headless: godot --headless --path . -s tools/biomes_land_wide.gd  (cloud: tools/cloud_biomes_land_wide.sh)
## Judge by "LANDW SUMMARY".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const TG = preload("res://tests/test_biomes_gen.gd")

const EXTRA := [[1, 70], [2, 70], [3, 75], [5, 80]]   # [seed, min %]: shares that push more seeds past radius 400

func _init() -> void:
	var t0 := Time.get_ticks_msec()
	var mism := []
	var rows := []
	for sd in range(1, 11):
		rows.append([sd, Defs.LANDING_TEMPERATE_PCT])
	rows.append_array(EXTRA)
	var worst_ms := 0.0
	var far := 0
	for row in rows:
		var sd: int = row[0]
		var pct: int = row[1]
		var st: Vector2i = TG.landing_start(sd)
		var w: Array = _run(sd, func(s): return s.find_landing(st.x, st.y, pct))
		var b: Array = _run(sd, func(s): return s.find_landing(st.x, st.y, pct, false))
		var full: bool = pct == Defs.LANDING_TEMPERATE_PCT
		var o: Array = _run(sd, func(s): return _old_find(s, st.x, st.y, pct)) if full else [b[0], 0.0, 0, 0]
		var r: Array = _run(sd, func(s): return _ref_find(s, st.x, st.y, pct))
		var want: Vector2i = r[0] if r[0].x >= 0 else b[0]
		var l: Vector2i = w[0]
		var ok: bool = l == want and o[0] == b[0]
		if not ok:
			mism.append("%d@%d" % [sd, pct])
		var ring: int = TG.landing_ring(st, l)
		if ring >= Defs.LANDING_SEARCH_STAGES[-1]:
			far += 1
		if full:
			worst_ms = maxf(worst_ms, w[1])
		print("LANDW seed %d pct %d start (%d, %d) | tile (%d, %d) %s share %s ring %d | wide %.0f ms %d chunks | stages-only %.0f ms %d chunks tile (%d, %d) %s | old walk %.0f ms %d chunks | ref %.0f ms tile (%d, %d) | %s" % [
			sd, pct, st.x, st.y, l.x, l.y, Biomes.NAMES[w[3]], TG.share_text(w[4]), ring, w[1], w[2],
			b[1], b[2], b[0].x, b[0].y, TG.share_text(b[4]), o[1], o[2], r[1], r[0].x, r[0].y, "match" if ok else "MISMATCH"])
	# chunk cost, to price the chunks the wide search generates
	var g := WorldGen.new(10, 2)
	var c0 := Time.get_ticks_usec()
	for k in 200:
		g.generate_chunk2(400 + k % 20, 150 + k / 20)
	var per := (Time.get_ticks_usec() - c0) / 1000.0 / 200
	print("LANDW chunk cost %.3f ms per gen 2 chunk (200 fresh chunks)" % per)
	print("LANDW SUMMARY %d rows, %d mismatches %s | %d landings past ring %d | worst find_landing at %d%% %.0f ms | %d ms" % [
		rows.size(), mism.size(), mism, far, Defs.LANDING_SEARCH_STAGES[-1], Defs.LANDING_TEMPERATE_PCT, worst_ms,
		Time.get_ticks_msec() - t0])
	quit()

## f(sim) on a fresh gen 2 world of seed `sd`: [tile, ms, chunks generated, biome, temperate count].
func _run(sd: int, f: Callable) -> Array:
	var s = Sim.new()
	s.world = World.new(sd, 2)
	var t := Time.get_ticks_usec()
	var l: Vector2i = f.call(s)
	var ms := (Time.get_ticks_usec() - t) / 1000.0
	var n: int = s.world.gen_count
	return [l, ms, n, s.world.biome(l.x, l.y), s.landing_temperate(l.x, l.y)]

## find_landing before BIO-LAND-3 (stages to 400, whole square filtered per ring, fallback): the "before" time.
func _old_find(s, sx: int, sy: int, min_pct: int) -> Vector2i:
	var bad := {}
	var r0 := 0
	var fb := Vector2i(-1, -1)
	var fb_n := -1
	for r_end: int in Defs.LANDING_SEARCH_STAGES:
		var box: int = r_end + Defs.LANDING_FOREST_RADIUS
		var sat: PackedInt32Array = s._forest_sat(sx, sy, box)
		var tbox: int = r_end + Defs.LANDING_TEMPERATE_RADIUS
		var tsat: PackedInt32Array = s._temperate_sat(sx, sy, tbox)
		for r in range(r0, r_end):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(sx + ox, Defs.WORLD_W)
					var y := sy + oy
					if bad.has(Defs.tkey(x, y)):
						continue
					if s.world.biome(x, y) != Biomes.B.TEMPERATE or not s._clear3(x, y):
						continue
					if Sim._sat_count(sat, box, ox, oy, Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK) < Defs.LANDING_FOREST_MIN:
						continue
					var n: int = Sim._sat_count(tsat, tbox, ox, oy, Defs.LANDING_TEMPERATE_RADIUS)
					if not Sim.land_share_ok(n, min_pct):
						if n > fb_n and s._open_land(x, y, bad):
							fb_n = n
							fb = Vector2i(x, y)
						continue
					if s._open_land(x, y, bad):
						return Vector2i(x, y)
		r0 = r_end
	if fb.x >= 0:
		return fb
	return Vector2i(posmod(sx, Defs.WORLD_W), sy)

## Reference: the plain stage loop over LANDING_SEARCH_STAGES + LANDING_WIDE_STAGES (full square tables per stage,
## every ring tile in order), no fallback: the first tile that passes, else (-1, -1).
func _ref_find(s, sx: int, sy: int, min_pct: int) -> Vector2i:
	var bad := {}
	var r0 := 0
	var stages: Array = Defs.LANDING_SEARCH_STAGES + Defs.LANDING_WIDE_STAGES
	for r_end: int in stages:
		var box: int = r_end + Defs.LANDING_FOREST_RADIUS
		var sat: PackedInt32Array = s._forest_sat(sx, sy, box)
		var tbox: int = r_end + Defs.LANDING_TEMPERATE_RADIUS
		var tsat: PackedInt32Array = s._temperate_sat(sx, sy, tbox)
		for r in range(r0, r_end):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1, 1 if r == 0 or absi(oy) == r else 2 * r):
					var x := posmod(sx + ox, Defs.WORLD_W)
					var y := sy + oy
					if bad.has(Defs.tkey(x, y)):
						continue
					if s.world.biome(x, y) != Biomes.B.TEMPERATE or not s._clear3(x, y):
						continue
					if Sim._sat_count(sat, box, ox, oy, Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK) < Defs.LANDING_FOREST_MIN:
						continue
					if not Sim.land_share_ok(Sim._sat_count(tsat, tbox, ox, oy, Defs.LANDING_TEMPERATE_RADIUS), min_pct):
						continue
					if s._open_land(x, y, bad):
						return Vector2i(x, y)
		r0 = r_end
	return Vector2i(-1, -1)
