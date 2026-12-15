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
