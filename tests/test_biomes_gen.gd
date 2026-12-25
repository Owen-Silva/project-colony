extends RefCounted
## Lane bio-gen (BIO-GEN, biomes phase 1; sim/biomes/BIOMES_CONTRACT.md section 12): biome worlds (gen 2) behind
## the dev/test switch, and gen 1 frozen. Gen 1: generate_chunk2 / biome layer / clone are no-ops on the original
## worlds (their terrain digest is pinned in test_biomes_core.gd; tools/cloud_biomes_gen1_main.sh compares gen 1
## with main). Gen 2: golden digests (terrain + biome, home sets and the 7-biome sets with real e_q; Linux ==
## Windows via tools/cloud_biomes_gen2.sh), the biome byte == Climate.biome_chunk(terrain, e_q), tile path ==
## chunk path (seam, poles, hotspot discs), World.biome / biome_chunk / biome_set, clone, the temperate landing,
## the save "gen" field (v6; v5 saves load as gen 1), the deposit split, no /worldgen switch, and the gen 2 cost.
## Lane bio-int: the game's Create New World lands gen 2 (Sim.GEN_GAME, tests/test_bioint_gen.gd); the sim's own
## default (tools, tests, bench) stays gen 1.
## Prints "BIOGEN ..." lines for the lead. tools/biomes_gen2.gd prints the same digests and costs at full size.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Gate = preload("res://tests/test_perf_gate.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const Player = preload("res://sim/player.gd")
const T = Defs.Terrain
const B = Biomes.B

## Gen 2 golden digests (tools/biomes_gen2.gd prints the same on Linux and Windows). A change here = gen 3 (re-pinned
## once for OCEANS before v0.2.0 shipped: no gen 2 world was ever saved or sent).
const GOLD_GEN2_TERRAIN := "3d62b4cda9162f6aeee3c36a2abfd8c8"
const GOLD_GEN2_BIOMES := "16a7081df8d7cd96fece77de94e9550f"
const DIGEST_SEEDS := [1, 77, 424242]
## Seven-biome sets (test_biomes_core.gd's): set 1 has both hotspot kinds and every shore / high override.
const SETS7 := [
	[B.TEMPERATE, B.TAIGA, B.DESERT, B.JUNGLE, B.SWAMP, B.HIGHLANDS, B.VOLCANIC],
	[B.FUNGAL, B.CRYSTAL, B.CORAL, B.SALT, B.FLOATSTONE, B.GEYSER, B.VOLCANIC],
	[B.TEMPERATE, B.TUNDRA, B.SAVANNA, B.BAMBOO, B.AUTUMN, B.BLOSSOM, B.BADLANDS],
]
## Gen 2 extra cost per chunk (generate_chunk2 gen 2 minus generate_chunk gen 1) / calibration: cloud calibration
## is about 4.5 ms, so 0.055 is about 0.25 ms per chunk (the bio-core climate budget).
const GEN2_EXTRA_BUDGET := 0.055
const LANDING_SEEDS := 10

static func _mid_chunks(n: int, salt: int) -> Array:
	var out := []
	for i in n:
		out.append(Vector2i((i * 37 + salt * 101) % Defs.WORLD_WIDTH_CHUNKS, 20 + (i * 53 + salt * 7) % (Defs.WORLD_HEIGHT_CHUNKS - 40)))
	return out

## Chunks on hotspot discs (centre, east rim, north rim) of the first cells that have one (none if the set has
## no VOLCANIC / GEYSER).
static func hot_chunks(c, most: int) -> Array:
	var out := []
	for hy in Defs.WORLD_H / 512:
		for hx in Defs.WORLD_W / 512:
			var sp: Array = c.hotspot(hx * 512, hy * 512)
			if sp.is_empty():
				continue
			var x: int = sp[0]
			var y: int = sp[1]
			var r: int = sp[2]
			out.append(Vector2i(x / 32, y / 32))
			out.append(Vector2i((x + r) / 32, y / 32))
			out.append(Vector2i(x / 32, (y - r) / 32))
			if out.size() >= most:
				return out
	return out

## The digest chunks of one generator: mid-latitude, both sides of the seam, both poles, hotspot discs.
static func digest_chunks(g, salt: int) -> Array:
	return _mid_chunks(12, salt) + [Vector2i(0, 160), Vector2i(639, 160), Vector2i(320, 2), Vector2i(17, 3),
		Vector2i(500, 316), Vector2i(77, 319), Vector2i(5, 0)] + hot_chunks(g.climate, 6)

## The gen 2 generators of a seed: the home planet (its start set) and the three 7-biome sets (the climate swapped
## in: same terrain noise, other biomes, hotspots and shore / high overrides).
static func gen2_worlds(s: int) -> Array:
	var out := [WorldGen.new(s, 2)]
	for bs in SETS7:
		var g = WorldGen.new(s, 2)
		g.climate = Climate.new(s, PackedByteArray(bs))
		out.append(g)
	return out

## Gen 2 digests over DIGEST_SEEDS x gen2_worlds x digest_chunks, plus the checks that need the same chunks:
## eq_mism = biome bytes != Climate.biome_chunk(wrapped cx, cy, terrain, e_q); tile_mism = terrain_at / biome_at
## (a fresh generator, x shifted by a world width on odd chunks) != the chunk (every `stride`-th tile, every tile
## on pole / seam / hotspot chunks); hist = biome tile counts.
static func gen2_digest(stride: int) -> Dictionary:
	var tctx := HashingContext.new()
	tctx.start(HashingContext.HASH_MD5)
	var bctx := HashingContext.new()
	bctx.start(HashingContext.HASH_MD5)
	var eq_mism := 0
	var tile_mism := 0
	var tiles := 0
	var chunks := 0
	var hot := 0
	var hist := PackedInt32Array()
	hist.resize(Biomes.COUNT)
	var eq := PackedInt32Array()
	eq.resize(1024)
	for s in DIGEST_SEEDS:
		var worlds := gen2_worlds(s)
		for wi in worlds.size():
			var g = worlds[wi]
			var tg = WorldGen.new(s, 2)      # tile path: its own corner memo
			tg.climate = g.climate
			var cl: Array = digest_chunks(g, s % 13 + wi)
			hot += cl.size() - 19
			for ci in cl.size():
				var v: Vector2i = cl[ci]
				var tb: Array = g.generate_chunk2(v.x, v.y, eq)
				var tr: PackedByteArray = tb[0]
				var bi: PackedByteArray = tb[1]
				tctx.update(tr)
				bctx.update(bi)
				chunks += 1
				var ref: PackedByteArray = g.climate.biome_chunk(posmod(v.x, Defs.WORLD_WIDTH_CHUNKS), v.y, tr, eq)
				for k in 1024:
					hist[bi[k]] += 1
					if ref[k] != bi[k]:
						eq_mism += 1
				var step := 1 if ci >= 12 else stride
				var shift := Defs.WORLD_W if ci % 2 == 1 else 0
				for k in range(ci % step, 1024, step):
					var x: int = posmod(v.x, Defs.WORLD_WIDTH_CHUNKS) * 32 + (k & 31) + shift
					var y: int = v.y * 32 + (k >> 5)
					tiles += 1
					if tg.terrain_at(x, y) != tr[k] or tg.biome_at(x, y) != bi[k]:
						tile_mism += 1
	return {"terrain": tctx.finish().hex_encode(), "biomes": bctx.finish().hex_encode(), "eq_mism": eq_mism,
		"tile_mism": tile_mism, "tiles": tiles, "chunks": chunks, "hot_chunks": hot, "hist": hist}

static func hist_text(hist: PackedInt32Array) -> String:
	var tot := 0
	for v in hist:
		tot += v
	var parts := []
	for b in hist.size():
		if hist[b] > 0:
			parts.append("%s %.1f%%" % [Biomes.NAMES[b], 100.0 * hist[b] / maxi(1, tot)])
	return ", ".join(parts)

## Gen 2 landings of seeds 1..n through Sim.new_game: [seed, x, y, landing biome, set, area hist (129 x 129)].
static func gen2_landings(n: int, old_on: bool = false) -> Array:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var out := []
	for sd in range(1, n + 1):
		var s = Sim.new()
		s.new_game(sd)
		var x: int = s.hero_x / Defs.SUB
		var y: int = s.hero_y / Defs.SUB
		var area := PackedInt32Array()
		area.resize(Biomes.COUNT)
		for oy in range(-64, 65, 2):
			for ox in range(-64, 65, 2):
				area[s.world.biome(x + ox, y + oy)] += 1
		# BIO-LAND: [7] temperate tiles in the landing box, [8] the landing under the old rule (no share) and
		# [9] its count; BIO-LAND-3: [10] the search ring the landing is on (Chebyshev distance from the start)
		var st := landing_start(sd)
		var old_l: Vector2i = s.find_landing(st.x, st.y, 0) if old_on else Vector2i(x, y)
		out.append([sd, x, y, s.world.biome(x, y), s.world.biome_set(), area, s.world.gen_ver,
			s.landing_temperate(x, y), old_l, s.landing_temperate(old_l.x, old_l.y), landing_ring(st, Vector2i(x, y))])
	Sim.gen_new_worlds = was
	return out

## BIO-LAND: new_game's gen 2 landing search start for seed `sd` (BIO-WIDE: player 0's random point,
## Player.land_point; the coast search of OCEANS starts there).
static func landing_start(sd: int) -> Vector2i:
	return Player.land_point(sd, 0)

## BIO-LAND-3: the find_landing ring of tile `l` searched from `st` (x wraps): max(|dx|, |dy|).
static func landing_ring(st: Vector2i, l: Vector2i) -> int:
	var dx := posmod(l.x - st.x + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	return maxi(absi(dx), absi(l.y - st.y))

## BIO-LAND: "n/16641 = p%" for a landing box temperate count.
static func share_text(n: int) -> String:
	return "%d/%d = %d%%" % [n, Sim.LAND_BOX_AREA, n * 100 / Sim.LAND_BOX_AREA]

## Best-of-ROUNDS ms per chunk and calibration ratio: [gen 1 generate_chunk, gen 2 generate_chunk2, extra = gen 2
## minus gen 1 (ms), extra / calibration, calibration ms].
static func gen2_cost(g1, g2, chunks: Array, rounds: int) -> Array:
	for v in _mid_chunks(6, 9):     # warm both (corner memo none in the chunk path; noise objects, caches)
		g1.generate_chunk(v.x, v.y)
		g2.generate_chunk2(v.x, v.y)
	var b1 := INF
	var b2 := INF
	var best_x := INF
	var best_cal := 0.0
	for r in rounds:
		var cal: float = Gate.calibrate()
		var t0 := Time.get_ticks_usec()
		for v in chunks:
			g1.generate_chunk(v.x, v.y)
		var m1 := (Time.get_ticks_usec() - t0) / 1000.0 / chunks.size()
		t0 = Time.get_ticks_usec()
		for v in chunks:
			g2.generate_chunk2(v.x, v.y)
		var m2 := (Time.get_ticks_usec() - t0) / 1000.0 / chunks.size()
		b1 = minf(b1, m1)
		b2 = minf(b2, m2)
		if (m2 - m1) / cal < best_x:
			best_x = (m2 - m1) / cal
			best_cal = cal
	return [b1, b2, b2 - b1, best_x, best_cal]

# --- Gen 1: frozen ----------------------------------------------------------------------------------------------

func test_biomes_gen1_untouched(t) -> void:
	t.check(Sim.gen_new_worlds == 1, "Sim.new_game's default stays gen 1 (gen_new_worlds %d)" % Sim.gen_new_worlds)
	var bad := 0
	for s in [1, 77]:
		var g = WorldGen.new(s)
		t.check(g.gen_ver == 1 and g.climate == null, "WorldGen.new(seed) is gen 1 with no climate")
		var cg = g.clone()
		for v in _mid_chunks(6, s) + [Vector2i(0, 160), Vector2i(639, 160), Vector2i(320, 2)]:
			var a: PackedByteArray = g.generate_chunk(v.x, v.y)
			var tb: Array = g.generate_chunk2(v.x, v.y)
			var z: PackedByteArray = tb[1]
			if tb[0] != a or z.size() != 1024 or z.count(0) != 1024 or cg.generate_chunk(v.x, v.y) != a:
				bad += 1
		var w := World.new(s)
		t.check(w.gen_ver == 1 and w.biome(123, 5000) == 0 and w.biome_set() == PackedByteArray([0]), "gen 1 world: biome 0, set [TEMPERATE]")
		var bc: PackedByteArray = w.biome_chunk(3, 160)
		t.check(bc.size() == 1024 and bc.count(0) == 1024 and w._bcache.is_empty(), "gen 1 biome_chunk = shared zeros, nothing cached")
		t.check(g.biome_at(50, 5000) == 0, "gen 1 biome_at = 0")
	t.check(bad == 0, "gen 1: generate_chunk2 = [generate_chunk, zeros], clone equal (%d bad chunks)" % bad)

# --- Gen 2: digests and equalities -----------------------------------------------------------------------------

func test_biomes_gen2_digests(t) -> void:
	var r := gen2_digest(5)
	print("BIOGEN gen2 digest terrain %s  biomes %s  (chunks %d, hotspot chunks %d; e_q mismatches %d; tile vs chunk %d of %d)" % [
		r.terrain, r.biomes, r.chunks, r.hot_chunks, r.eq_mism, r.tile_mism, r.tiles])
	print("BIOGEN gen2 biome mix (digest chunks): %s" % hist_text(r.hist))
	t.check(r.terrain == GOLD_GEN2_TERRAIN, "gen 2 terrain digest %s (pinned %s)" % [r.terrain, GOLD_GEN2_TERRAIN])
	t.check(r.biomes == GOLD_GEN2_BIOMES, "gen 2 biome digest %s (pinned %s)" % [r.biomes, GOLD_GEN2_BIOMES])
	t.check(r.eq_mism == 0, "biome byte == Climate.biome_chunk(terrain, e_q): %d mismatches" % r.eq_mism)
	t.check(r.tile_mism == 0, "terrain_at / biome_at == chunk path: %d mismatches of %d tiles" % [r.tile_mism, r.tiles])
	t.check(r.hot_chunks >= 6, "hotspot discs covered (%d chunks)" % r.hot_chunks)

func test_biomes_gen2_world_layer(t) -> void:
	var w := World.new(77, 2)
	var g = WorldGen.new(77, 2)
	var cg = g.clone()
	t.check(w.gen_ver == 2 and w.gen.gen_ver == 2 and cg.gen_ver == 2 and cg.seed == 77, "gen 2 world, generator and clone")
	t.check(w.biome_set() == w.gen.climate.biomes and w.biome_set().has(B.TEMPERATE), "biome_set = the start set (has TEMPERATE)")
	var bad := 0
	for v in _mid_chunks(5, 3) + [Vector2i(639, 100), Vector2i(0, 100), Vector2i(9, 1)]:
		var tb: Array = g.generate_chunk2(v.x, v.y)
		var bc: PackedByteArray = w.biome_chunk(v.x, v.y)
		if w.get_chunk(v.x, v.y) != tb[0] or bc != tb[1] or g.generate_chunk(v.x, v.y) != tb[0]:
			bad += 1
		var cb: Array = cg.generate_chunk2(v.x, v.y)
		if cb[0] != tb[0] or cb[1] != tb[1]:
			bad += 1
		for k in range(v.x % 11, 1024, 11):
			var x: int = v.x * 32 + (k & 31)
			var y: int = v.y * 32 + (k >> 5)
			if w.biome(x, y) != bc[k] or w.biome(x - Defs.WORLD_W, y) != bc[k] or w.biome(x + 2 * Defs.WORLD_W, y) != bc[k]:
				bad += 1
	t.check(bad == 0, "World.get_chunk / biome_chunk / biome == generate_chunk2, clone equal, x wraps (%d bad)" % bad)
	t.check(w.biome_chunk(-1, 100) == w.biome_chunk(639, 100), "biome_chunk cx wraps")
	t.check(w.biome(400, -7) == w.biome(400, 0) and w.biome(400, Defs.WORLD_H + 9) == w.biome(400, Defs.WORLD_H - 1), "biome y clamps")
	# A chunk adopted from another thread's generator with its biome bytes is not regenerated.
	var w2 := World.new(77, 2)
	var tb2: Array = cg.generate_chunk2(44, 150)
	w2.adopt_chunk(44, 150, tb2[0], tb2[1])
	var gc: int = w2.gen_count
	t.check(w2.biome_chunk(44, 150) == tb2[1] and w2.get_chunk(44, 150) == tb2[0] and w2.gen_count == gc, "adopt_chunk keeps the biome bytes (no regeneration)")
	# Player edits never change the biome layer.
	var x0 := 44 * 32 + 5
	var y0 := 150 * 32 + 7
	var b0: int = w2.biome(x0, y0)
	w2.set_tile(x0, y0, T.WATER if w2.tile(x0, y0) != T.WATER else T.GRASS)
	t.check(w2.biome(x0, y0) == b0, "a tile edit leaves the biome")

func test_biomes_gen2_landing(t) -> void:
	var rows := gen2_landings(LANDING_SEEDS)
	var not_temp := []
	for row in rows:
		var area: PackedInt32Array = row[5]
		print("BIOGEN landing seed %d at (%d, %d) biome %s | set %s | 129x129 round it: %s" % [row[0], row[1], row[2],
			Biomes.NAMES[row[3]], Array(row[4]).map(func(b): return Biomes.NAMES[b]), hist_text(area)])
		if not Biomes.land_mild(row[3]) or row[6] != 2 or not row[4].has(row[3]):
			not_temp.append(row[0])
	t.check(not_temp.is_empty(), "gen 2 landings on a mild rolled biome, never harsh (seeds 1-%d; not: %s)" % [LANDING_SEEDS, not_temp])
	t.check(Sim.gen_new_worlds == 1, "switch restored")

func test_biomes_gen2_save(t) -> void:
	Skies.both(func(live): _biomes_gen2_save(t, live))

func _biomes_gen2_save(t, live: bool) -> void:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var s = Sim.new()
	s.new_game(5)
	Sim.gen_new_worlds = was
	var hx: int = s.hero_x / Defs.SUB
	var hy: int = s.hero_y / Defs.SUB
	var txt := SaveSystem.to_json(s, 1)
	var d: Dictionary = JSON.parse_string(txt)
	t.check(int(d["version"]) == Skies.save_version(live) and SaveSystem.SAVE_VERSION == 7, "save version %d" % int(d["version"]))
	t.check(int(d["sim"].get("gen", 0)) == 2, "a gen 2 save carries gen 2")
	var s2 = Sim.new()
	var err := SaveSystem.from_json(txt, s2)
	t.check(err == "" and s2.world.gen_ver == 2 and s2.world.biome_set() == s.world.biome_set(), "gen 2 save loads as gen 2 (%s)" % err)
	var same := true
	for o in range(-40, 41, 8):
		if s2.world.biome(hx + o, hy - o) != s.world.biome(hx + o, hy - o) or s2.world.tile(hx + o, hy + o) != s.world.tile(hx + o, hy + o):
			same = false
	t.check(same, "loaded gen 2 world has the same biomes and tiles")
	# BIO-WIDE: a new gen 2 save stores its wide set; a pre-BIO-WIDE gen 2 save (v6, no "biomes") loads with the
	# frozen 4-6 roll and the very same generated world as before (digest of the generator's terrain and biome on a
	# grid round home vs WorldGen.new(seed, 2); the loaded world's tiles also carry the save's own edits).
	var wide := Climate.roll_start_set_wide(s.seed)
	t.check(s.world.biome_set() == wide and String(d["sim"].get("biomes", "")) == wide.hex_encode(),
		"new gen 2 world rolls and saves the wide set (%d biomes)" % wide.size())
	var dold: Dictionary = d.duplicate(true)
	dold["version"] = 6
	dold["sim"].erase("biomes")
	var s5 = Sim.new()
	err = SaveSystem.from_json(JSON.stringify(dold, "", true, true), s5)
	var ref = WorldGen.new(s.seed, 2)
	ref.civ_sites = s5.world.gen.civ_sites   # the save's AI settlement clearings: compare the generator, not the civs
	var old_set := Climate.roll_start_set(s.seed)
	t.check(err == "" and s5.world.gen_ver == 2 and s5.world.biome_set() == old_set and ref.climate.biomes == old_set,
		"v6 gen 2 save without biomes loads the frozen 4-6 roll (%s, %s)" % [err, s5.world.biome_set().hex_encode() if s5.world else "-"])
	var ha := HashingContext.new()
	var hb := HashingContext.new()
	ha.start(HashingContext.HASH_MD5)
	hb.start(HashingContext.HASH_MD5)
	for y in range(hy - 600, hy + 601, 12):
		var ra := PackedByteArray()
		var rb := PackedByteArray()
		for x in range(hx - 600, hx + 601, 12):
			ra.append(s5.world.gen.terrain_at(x, y))
			ra.append(s5.world.gen.biome_at(x, y))
			rb.append(ref.terrain_at(x, y))
			rb.append(ref.biome_at(x, y))
		ha.update(ra)
		hb.update(rb)
	var da := ha.finish().hex_encode()
	var db := hb.finish().hex_encode()
	print("BIOGEN old gen 2 save load digest %s vs old-roll world %s" % [da, db])
	t.check(da == db, "old gen 2 save loads the same world (digest %s == %s)" % [da, db])
	# A v5 save (no "gen") loads as gen 1; a gen 1 save writes gen 1.
	d["version"] = 5
	d["sim"].erase("gen")
	var s3 = Sim.new()
	err = SaveSystem.from_json(JSON.stringify(d, "", true, true), s3)
	t.check(err == "" and s3.world.gen_ver == 1, "v5 save without gen loads as gen 1 (%s, gen %d)" % [err, s3.world.gen_ver if s3.world else -1])
	var s4 = Sim.new()
	s4.new_game(5)
	var d4: Dictionary = JSON.parse_string(SaveSystem.to_json(s4, 1))
	t.check(s4.world.gen_ver == Sim.gen_new_worlds and int(d4["sim"].get("gen", 0)) == s4.world.gen_ver, "default new game saves its gen")

func test_biomes_gen2_deposits(t) -> void:
	var g1 = WorldGen.new(77)
	var g2 = WorldGen.new(77, 2)
	var tally := {}
	var same_pos := 0
	var mism := 0
	var deps := 0
	for ccy in range(20, Defs.WORLD_H / Defs.DEPOSIT_CELL - 20, 6):     # pole to pole: every climate band
		for ccx in range(0, Defs.WORLD_W / Defs.DEPOSIT_CELL, 16):
			var d2: Dictionary = g2.deposit_cell(ccx, ccy)
			if d2.is_empty():
				continue
			deps += 1
			var b: int = g2.biome_at(d2.cx, d2.cy)
			var row: PackedInt32Array = tally.get(b, PackedInt32Array([0, 0]))
			row[0 if d2.kind == Defs.Deposit.COAL else 1] += 1
			tally[b] = row
			var d1: Dictionary = g1.deposit_cell(ccx, ccy)
			if b == B.TEMPERATE and not d1.is_empty() and d1.cx == d2.cx and d1.cy == d2.cy:
				same_pos += 1
				if d1.kind != d2.kind:
					mism += 1
	var parts := []
	for b in tally:
		parts.append("%s coal %d iron %d" % [Biomes.NAMES[b], tally[b][0], tally[b][1]])
	print("BIOGEN deposits seed 77 gen 2: %d | %s | temperate same-cell as gen 1: %d, kind differs %d" % [deps, ", ".join(parts), same_pos, mism])
	t.check(deps > 50 and same_pos > 10, "deposits found (%d) and temperate cells shared with gen 1 (%d)" % [deps, same_pos])
	t.check(mism == 0, "temperate keeps gen 1's coal / iron split (%d differ)" % mism)

## Lane bio-int: the dev switch is gone (no /worldgen cheat, no COLONY_WORLDGEN env); an old /worldgen command in a
## replay is a no-op.
func test_biomes_gen2_cheat(t) -> void:
	var s = Sim.new()
	s.new_game(3)
	s._cheat("worldgen", [2])
	t.check(Sim.gen_new_worlds == 1 and s.world.gen_ver == 1, "/worldgen is gone: no-op (default %d, world %d)" % [
		Sim.gen_new_worlds, s.world.gen_ver])

func test_biomes_gen2_cost(t) -> void:
	var r := gen2_cost(WorldGen.new(77), WorldGen.new(77, 2), _mid_chunks(40, 1), Gate.ROUNDS)
	print("BIOGEN gen2 cost: gen 1 %.3f ms/chunk, gen 2 %.3f ms/chunk, extra %.3f ms = %.4f x calibration (%.2f ms); budget %.3f" % [
		r[0], r[1], r[2], r[3], r[4], GEN2_EXTRA_BUDGET])
	t.check(r[3] <= GEN2_EXTRA_BUDGET, "gen 2 extra %.3f ms per chunk = %.4f x calibration > budget %.3f" % [r[2], r[3], GEN2_EXTRA_BUDGET])
	t.check(r[1] / r[4] <= Gate.GEN_BUDGET, "gen 2 chunk %.3f ms = %.4f x calibration > the perf gate's %.2f" % [r[1], r[1] / r[4], Gate.GEN_BUDGET])
