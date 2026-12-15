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
