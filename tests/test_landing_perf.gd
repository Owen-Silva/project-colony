extends RefCounted
## v0.2.3 join perf: Player.pick_landing got fast with IDENTICAL picks. Its temperate-share count reads
## Player._mild_count (uniform chunks known from the climate cells alone, no generation) instead of a
## 210 x 210 Sim._temperate_sat per site test. These tests pin the count to the old table exactly and pin
## the picks of a few seeds to the values the pre-speed-up code chose (sweep on 7066659b).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

func _sim(gen: int, sd: int):
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = gen
	var s = Sim.new()
	s.new_game(sd)
	Sim.gen_new_worlds = was
	return s

## The fast count equals the old summed-area table's count at points all over the map: near both poles
## (rows clamped into the map), across the x seam (wrap), and round the start.
func test_landing_perf_mild_count_exact(t) -> void:
	var r := Defs.LANDING_TEMPERATE_RADIUS
	var bad := 0
	var n := 0
	for sd: int in [1, 2, 3]:
		var s = _sim(2, sd)
		var h: Vector2i = s.players[0].colony.home
		var pts: Array = [h, h + Vector2i(77, -41), Vector2i(3, 900), Vector2i(Defs.WORLD_W - 5, 1300),
				Vector2i(20, 10), Vector2i(9000, Defs.WORLD_H - 4), Vector2i(12000, -30), Vector2i(500, Defs.WORLD_H + 20),
				Vector2i(sd * 4111 % Defs.WORLD_W, 2000 + sd * 397), Vector2i(sd * 7919 % Defs.WORLD_W, 5000 + sd * 131)]
		for p: Vector2i in pts:
			var want: int = Sim._sat_count(s._temperate_sat(p.x, p.y, r), r, 0, 0, r)
			var got := Player._mild_count(s.world, p.x, p.y, r)
			if p == h or p.y < 0 or p.y > Defs.WORLD_H:   # the whole-table path too (rows off the map included)
				var tb := r + 40
				var ts: PackedInt32Array = Player._mild_sat(s.world, p.x - tb, p.y - tb, 2 * tb + 1, 2 * tb + 1)
				if ts != s._temperate_sat(p.x, p.y, tb):
					bad += 1
					print("  landing_perf: seed %d at %s: the fast table differs" % [sd, p])
			n += 1
			if got != want:
				bad += 1
				print("  landing_perf: seed %d at %s: fast %d, table %d" % [sd, p, got, want])
	t.check(bad == 0, "fast mild count == the old table at %d points (%d differ)" % [n, bad])

## A chunk the fast path calls uniform really is: every generated biome byte has that mildness.
func test_landing_perf_uniform_chunks_true(t) -> void:
	var mild := Biomes.land_mild_table()
	var uni := 0
	var bad := 0
	for sd: int in [1, 4]:
		var s = _sim(2, sd)
		Player._mild_count(s.world, 0, 0, 1)   # binds the cache to this world's WorldGen
		for i in 160:
			var cx: int = (i * 131 + sd * 17) % Defs.WORLD_WIDTH_CHUNKS
			var cy: int = (i * 37 + sd * 5) % Defs.WORLD_HEIGHT_CHUNKS
			var v = Player._mild_chunk(s.world, cx, cy)
			if not (v is int):
				continue
			uni += 1
			var b: PackedByteArray = s.world.biome_chunk(cx, cy)
			for k in b.size():
				if mild[b[k]] != int(v):
					bad += 1
					break
	print("  landing_perf: %d uniform chunks checked" % uni)
	t.check(uni > 0, "some sampled chunks are uniform")
	t.check(bad == 0, "every uniform chunk's generated biomes match (%d wrong)" % bad)

## The forest table _land_site now builds (Sim._rect_sat, a chunk row at a time) equals Sim._forest_sat.
func test_landing_perf_forest_table_same(t) -> void:
	var s = _sim(2, 2)
	var h: Vector2i = s.players[0].colony.home
	var bad := 0
	for p: Vector2i in [h, Vector2i(5, 30), Vector2i(Defs.WORLD_W - 9, Defs.WORLD_H - 20), h + Vector2i(-61, 44)]:
		var b := Player.LAND_RANDOM_R + Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
		if s._rect_sat(p.x - b, p.y - b, 2 * b + 1, 2 * b + 1, true) != s._forest_sat(p.x, p.y, b):
			bad += 1
	t.check(bad == 0, "the fast forest table == _forest_sat (%d differ)" % bad)

## Player._forest_count (per-chunk tables, only the chunks round the tile) == _land_site's old _forest_sat count.
func test_landing_perf_forest_count_exact(t) -> void:
	var s = _sim(2, 2)
	var h: Vector2i = s.players[0].colony.home
	var rad: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var bad := 0
	var fch := {}
	var pts: Array = [h, h + Vector2i(13, -7), h + Vector2i(-40, 31), Vector2i(3, 30), Vector2i(Defs.WORLD_W - 4, 600),
			Vector2i(777, 2), Vector2i(778, Defs.WORLD_H - 3), Vector2i(31, Defs.WORLD_H + 4), Vector2i(64, -5)]
	for p: Vector2i in pts:
		var want: int = Sim._sat_count(s._forest_sat(p.x, p.y, rad), rad, 0, 0, rad)
		if Player._forest_count(s.world, fch, p.x, p.y, rad) != want:
			bad += 1
		if Player._forest_count(s.world, {}, p.x, p.y, rad) != want:
			bad += 1
	t.check(bad == 0, "_forest_count == _forest_sat's count (%d differ)" % bad)

## Player._mild_at (uniform chunks answered without generating) == the old mild[world.biome(x, y)] test.
func test_landing_perf_mild_at_same(t) -> void:
	var bad := 0
	var mild := Biomes.land_mild_table()
	for sd: int in [1, 4]:
		var s = _sim(2, sd)
		Player._mild_bind(s.world)
		var h: Vector2i = s.players[0].colony.home
		for i in 400:
			var x: int = h.x + (i * 7919) % 6000 - 3000
			var y: int = (h.y + (i * 104729) % 4000 - 2000) if i % 10 else (-3 if i % 20 else Defs.WORLD_H + 2)
			if Player._mild_at(s.world, x, y, mild) != (mild[s.world.biome(x, y)] == 1):
				bad += 1
	t.check(bad == 0, "_mild_at == mild[world.biome] (%d differ)" % bad)

## Player._mild_bounds brackets the exact count before any mixed chunk is tabled, and equals it once they are.
func test_landing_perf_mild_bounds(t) -> void:
	var bad := 0
	var loose := 0
	var r: int = Defs.LANDING_TEMPERATE_RADIUS
	for sd: int in [1, 3]:
		var s = _sim(2, sd)
		var h: Vector2i = s.players[0].colony.home
		var pts: Array = [h, h + Vector2i(900, -700), h + Vector2i(-2500, 1800), Vector2i(10, 20), Vector2i(Defs.WORLD_W - 30, Defs.WORLD_H - 10)]
		for p: Vector2i in pts:
			Player._mild_chunks.clear()
			Player._mild_bind(s.world)
			var b: Vector2i = Player._mild_bounds(s.world, p.x, p.y, r)
			var n: int = Player._mild_count(s.world, p.x, p.y, r)
			if b.x > n or b.y < n:
				bad += 1
			if b.x != b.y:
				loose += 1
			var b2: Vector2i = Player._mild_bounds(s.world, p.x, p.y, r)
			if b2.x != n or b2.y != n:
				bad += 1
	t.check(bad == 0, "_mild_bounds brackets the exact count, then meets it (%d wrong; %d loose before tabling)" % [bad, loose])

## Picks pinned to the pre-speed-up code (tools/landing_sweep.gd on 7066659b, water pass on): joiners land through
## pick_landing + add_player exactly as the sweep and the server do. Same seed, same sites, same mode.
const PINNED := [[1, 1, Vector2i(18814, 7197), "random"], [1, 2, Vector2i(507, 8411), "random"],
		[2, 1, Vector2i(8433, 624), "random"], [3, 1, Vector2i(429, 3477), "water"], [3, 2, Vector2i(672, 2005), "water"]]

func test_landing_perf_picks_pinned(t) -> void:
	var was: bool = Player.land_water_on
	Player.land_water_on = true
	var bad := 0
	for sd: int in [1, 2, 3]:
		var s = Sim.new()
		s.new_game(sd, -1, -1, 2)
		for pin: Array in PINNED:
			if int(pin[0]) != sd:
				continue
			var spot := Player.pick_landing(s, int(pin[1]))
			if spot != pin[2] or Player.last_land_mode != pin[3]:
				bad += 1
				print("  landing_perf: seed %d p%d at %s (%s), pinned %s (%s)" % [sd, pin[1], spot, Player.last_land_mode,
						pin[2], pin[3]])
			s.add_player("P%d" % int(pin[1]), "Free Folk", int(pin[1]) % 8, spot)
	Player.land_water_on = was
	t.check(bad == 0, "pinned picks unchanged (%d of %d differ)" % [bad, PINNED.size()])

## v0.2.3 JOINBIOME: WorldGen.biome_chunk2 (biome bytes only, no terrain / features) == generate_chunk2's biome
## bytes, byte for byte: 3 seeds x (home planet + the three 7-biome sets + a wide new-world set) x (mid-latitude,
## seam, poles, hotspot discs, coast chunks where the land / ocean line crosses the chunk). Gen 1: all zero.
func test_landing_perf_biome_only_exact(t) -> void:
	var BG = load("res://tests/test_biomes_gen.gd")
	var WorldGen = load("res://sim/world_gen.gd")
	var Climate = load("res://sim/biomes/climate.gd")
	var n_ch := 0
	var bad := 0
	var cov := {"coast": 0, "mixed": 0, "disc": 0, "polar": 0, "shore": 0}
	var mild := Biomes.land_mild_table()
	var mbad := 0
	for sd: int in [1, 77, 424242]:
		var gens: Array = BG.gen2_worlds(sd)
		gens.append(WorldGen.new(sd, 2, Climate.roll_start_set_wide(sd)))
		for gi in gens.size():
			var g = gens[gi]
			var hot: Array = BG.hot_chunks(g.climate, 6)
			var chs: Array = BG.digest_chunks(g, sd + gi)
			var coast := 0
			for cx in range((sd * 3 + gi * 5) % 23, Defs.WORLD_WIDTH_CHUNKS, 23):
				if coast >= 10:
					break
				for cy in range(20, Defs.WORLD_HEIGHT_CHUNKS - 20, 13):
					var lo := 0
					for c: Vector2i in [Vector2i(0, 0), Vector2i(31, 0), Vector2i(0, 31), Vector2i(31, 31)]:
						if g.cont_c(cx * 32 + c.x, cy * 32 + c.y) < WorldGen.OC_SEA:
							lo += 1
					if lo > 0 and lo < 4:
						chs.append(Vector2i(cx, cy))
						coast += 1
						if coast >= 10:
							break
			cov["coast"] += coast
			var luts: PackedByteArray = g.climate.luts
			for ch: Vector2i in chs:
				var want: PackedByteArray = g.generate_chunk2(ch.x, ch.y)[1]
				var got: PackedByteArray = g.biome_chunk2(ch.x, ch.y)
				n_ch += 1
				var cells: PackedByteArray = g.climate.cell_chunk(posmod(ch.x, Defs.WORLD_WIDTH_CHUNKS) * 32, ch.y * 32)
				if cells.size() > 1:
					cov["mixed"] += 1
				for c in cells:
					if luts[48 + c] != luts[c]:
						cov["shore"] += 1
						break
				if ch in hot:
					cov["disc"] += 1
				if ch.y < 4 or ch.y >= Defs.WORLD_HEIGHT_CHUNKS - 4:
					cov["polar"] += 1
				var mw := PackedByteArray(); mw.resize(want.size())
				for j in want.size():
					mw[j] = mild[want[j]]
				if g.mapped_chunk2(ch.x, ch.y, mild) != mw:
					mbad += 1
					print("  landing_perf: seed %d world %d chunk %s: mapped (mild) bytes differ" % [sd, gi, ch])
				if got != want:
					bad += 1
					var k := 0
					for i in want.size():
						if got[i] != want[i]:
							k += 1
					print("  landing_perf: seed %d world %d chunk %s: %d biome bytes differ" % [sd, gi, ch, k])
	print("  landing_perf: biome-only %d chunks, coverage %s" % [n_ch, cov])
	t.check(bad == 0, "biome_chunk2 == generate_chunk2 biome bytes on %d chunks (%d differ)" % [n_ch, bad])
	t.check(mbad == 0, "mapped_chunk2(mild) == mild[generate_chunk2 biome bytes] on %d chunks (%d differ)" % [n_ch, mbad])
	t.check(cov["coast"] >= 30 and cov["mixed"] >= 30 and cov["disc"] >= 6 and cov["polar"] >= 10 and cov["shore"] >= 10,
			"the exactness chunks cover coast / mixed / hotspot / polar / shore-override chunks %s" % [cov])
	var g1 = WorldGen.new(1, 1)
	var z := PackedByteArray(); z.resize(32 * 32)
	t.check(g1.biome_chunk2(5, 100) == z, "gen 1: biome_chunk2 is all zero")

## World.biome_chunk_only == World.biome_chunk and leaves the terrain cache / gen_count alone.
func test_landing_perf_biome_only_world(t) -> void:
	var s = _sim(2, 3)
	var w = s.world
	var h: Vector2i = s.players[0].colony.home
	var bad := 0
	var g0: int = w.gen_count
	var pts: Array = []
	for i in 12:
		pts.append(Vector2i((h.x / 32 + 9 + i * 37) % Defs.WORLD_WIDTH_CHUNKS, 30 + i * 21))
	var only: Array = []
	for p: Vector2i in pts:
		only.append(w.biome_chunk_only(p.x, p.y))
	var g1: int = w.gen_count
	for i in pts.size():
		if only[i] != w.gen.generate_chunk2(pts[i].x, pts[i].y)[1] or only[i] != w.biome_chunk(pts[i].x, pts[i].y):
			bad += 1
	var mild := Biomes.land_mild_table()
	var mbad := 0
	for i in 6:   # mapped_chunk_only: fresh chunks (generated mapped) and cached ones (mapped from the biome cache)
		var p := Vector2i((pts[i].x + 5) % Defs.WORLD_WIDTH_CHUNKS, pts[i].y + 3)
		for q: Vector2i in [p, pts[i]]:
			var want: PackedByteArray = w.gen.generate_chunk2(q.x, q.y)[1]
			var got: PackedByteArray = w.mapped_chunk_only(q.x, q.y, mild)
			for j in want.size():
				if got[j] != mild[want[j]]:
					mbad += 1
					break
	t.check(mbad == 0, "mapped_chunk_only == mild[biome] on 12 chunks (%d differ)" % mbad)
	t.check(w.gen_count == g0, "mapped_chunk_only generates no terrain either")
	t.check(g1 == g0, "biome_chunk_only generates no terrain (gen_count %d -> %d)" % [g0, g1])
	t.check(bad == 0, "biome_chunk_only == biome_chunk on %d chunks (%d differ)" % [pts.size(), bad])

## v0.2.3 JOINSITE: _land_site's fast forms equal Sim's tests: _clear3t == sim._clear3 (seam, poles, buildings),
## _open_ctx == sim._open_land (answer and the closed pocket's tiles in `bad`), also when its pick cache answers.
func test_landing_perf_joinsite_fast_tests_exact(t) -> void:
	var bad := 0
	var bad_c := 0
	var n_open := 0
	var n_closed := 0
	for sd: int in [1, 2, 5]:
		var s = _sim(2, sd)
		var h: Vector2i = s.players[0].colony.home
		var ctx := Player._land_ctx_new()
		var tch: Dictionary = ctx["t"]
		for i in 1500:
			var x: int = posmod(h.x + (i * 7919) % 5000 - 2500, Defs.WORLD_W)
			var y: int = h.y + (i * 104729) % 3000 - 1500
			if i % 50 == 0:
				y = [0, 1, Defs.WORLD_H - 2, Defs.WORLD_H - 1, -1][(i / 50) % 5]
			if i % 37 == 0:
				x = [0, Defs.WORLD_W - 1, 31, 32][(i / 37) % 4]
			if i >= 900:   # anywhere on the map: islands and valleys (closed pockets)
				x = (i * 104723) % Defs.WORLD_W
				y = 400 + (i * 7907) % (Defs.WORLD_H - 800)
			if i < 40:   # round the home: building footprints (World.blocked)
				x = posmod(h.x + i % 7 - 3, Defs.WORLD_W)
				y = h.y + i / 7 - 3
			var want: bool = s._clear3(x, y)
			if Player._clear3t(s.world, tch, x, y) != want:
				bad_c += 1
			if want and (i % 5 == 0 or i >= 900):
				var b1 := {}
				var b2 := {}
				var b3 := {}
				var o1: bool = s._open_land(x, y, b1)
				var o2: bool = Player._open_ctx(s.world, ctx, x, y, b2)
				var o3: bool = Player._open_ctx(s.world, ctx, x, y, b3)   # the second answer comes from the cache
				if o1 != o2 or o1 != o3 or b1.size() != b2.size() or b1.size() != b3.size():
					bad += 1
				else:
					for k in b1:
						if not b2.has(k) or not b3.has(k):
							bad += 1
							break
				if o1:
					n_open += 1
				else:
					n_closed += 1
				if o1 and i % 100 == 0:   # the same spot walled in (World.blocked ring): a closed pocket
					var ring: Array = []
					for d in range(-6, 7):
						for e: Vector2i in [Vector2i(d, -6), Vector2i(d, 6), Vector2i(-6, d), Vector2i(6, d)]:
							var rk := Defs.tkey(x + e.x, y + e.y)
							if not s.world.blocked.has(rk):
								s.world.blocked[rk] = 1
								ring.append(rk)
					var c2 := Player._land_ctx_new()
					var w1 := {}
					var w2 := {}
					var w3 := {}
					var p1: bool = s._open_land(x, y, w1)
					var p2: bool = Player._open_ctx(s.world, c2, x, y, w2)
					var p3: bool = Player._open_ctx(s.world, c2, x, y, w3)
					if p1 != p2 or p1 != p3 or w1.size() != w2.size() or w1.size() != w3.size():
						bad += 1
					else:
						for k in w1:
							if not w2.has(k) or not w3.has(k):
								bad += 1
								break
					if not p1:
						n_closed += 1
					for rk in ring:
						s.world.blocked.erase(rk)
	t.check(bad_c == 0, "_clear3t == sim._clear3 (%d differ)" % bad_c)
	t.check(n_closed > 0, "closed pockets sampled (%d)" % n_closed)
	t.check(bad == 0 and n_open > 0, "_open_ctx == sim._open_land (%d differ; %d open, %d closed)" % [bad, n_open, n_closed])

## JOINSITE: _mild_settle's bounds give _land_site the exact count's decision (pass / skip / flood) for every fb_n,
## from an empty mild cache, and always bracket the exact count.
func test_landing_perf_joinsite_settle_exact(t) -> void:
	var r: int = Defs.LANDING_TEMPERATE_RADIUS
	var bad := 0
	var loose := 0
	for sd: int in [1, 3, 6]:
		var s = _sim(2, sd)
		var h: Vector2i = s.players[0].colony.home
		for i in 24:
			var x: int = h.x + (i * 7919) % 9000 - 4500
			var y: int = clampi(h.y + (i * 104729) % 5000 - 2500, -20, Defs.WORLD_H + 20)
			var n: int = Player._mild_count(s.world, x, y, r)
			for fb_n: int in [-1, n - 1, n, n + 1, 9000]:
				Player._mild_chunks.clear()
				Player._mild_bind(s.world)
				var b: Vector2i = Player._mild_settle(s, s.world, x, y, fb_n)
				if b.x > n or b.y < n:
					bad += 1
					continue
				if b.x != b.y:
					loose += 1
				var want := 0 if Sim.land_share_ok(n) else (1 if n <= fb_n else 2)
				var got := 0 if Sim.land_share_ok(b.x) else (1 if b.y <= fb_n else 2)
				if got != want or (got == 2 and b.x <= fb_n):
					bad += 1
	t.check(bad == 0, "_mild_settle decides as the exact count (%d wrong; %d settled loose)" % [bad, loose])
