extends RefCounted
## Lane s3b-chunks: World.adopt_chunk (the background generation's caching step) and the chunk renderer's
## ground overlay (ore deposits + roads in retained per-chunk canvas items). The runner can't step frames
## inside a test, so these check what each layer will draw (`items`, `drawn` = items once drawn) and how
## often it asked to re-record (`queued`); the real draws are covered by the lane's frame script + shots.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const PerfGate = preload("res://tests/test_perf_gate.gd")
const IndustryDraw = preload("res://game/art/industry_draw.gd")
const Px = preload("res://game/art/px.gd")

## Generate chunk k's 3x3 block and build it (as update_view would once its apron exists).
static func _live(r, k: Vector2i):
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			r.world.get_chunk(k.x + dx, k.y + dy)
	if not r._live.has(k):
		r._build(k)
	return r._live[k]

static func _chunk_of(x: int, y: int) -> Vector2i:
	return Vector2i(floori(float(x) / Defs.CHUNK_SIZE), floori(float(y) / Defs.CHUNK_SIZE))

## Deposit tiles inside chunk k according to the World.
static func _tiles_in(w, k: Vector2i) -> int:
	var n := Defs.CHUNK_SIZE
	var c := 0
	for d in w.deposits_in_rect(k.x * n, k.y * n, n, n):
		for p: Vector2i in d.tiles:
			if posmod(p.x - k.x * n, Defs.WORLD_W) < n and p.y >= k.y * n and p.y < k.y * n + n:
				c += 1
	return c

## The nearest deposit to `home` within reach (tiles), or {}.
static func _deposit_near(w, home: Vector2i, reach: int) -> Dictionary:
	var best := {}
	var bd := 1 << 30
	for d in w.deposits_in_rect(home.x - reach, home.y - reach, 2 * reach + 1, 2 * reach + 1):
		var dd := Defs.tile_dist(home, Vector2i(d.cx, d.cy))
		if dd < bd:
			bd = dd
			best = d
	return best

## Roadable now: ground a road accepts (Industry.road_ground) with no building footprint on it.
static func _roadable(w, x: int, y: int) -> bool:
	return Industry.road_ground(w, x, y) and not w.blocked.has(Defs.tkey(x, y))

## Roadable tiles within `reach` (tiles) of home, nearest first (ring by ring), stopping after the ring that
## brings the count to `want`.
static func _roadable_near(w, h: Vector2i, reach: int, want: int) -> Array:
	var out: Array = []
	for d in reach + 1:
		for y in range(h.y - d, h.y + d + 1):
			var step := 1 if absi(y - h.y) == d else maxi(2 * d, 1)   # full rows top/bottom, else the two sides
			for x in range(h.x - d, h.x + d + 1, step):
				if _roadable(w, x, y):
					out.append(Vector2i(x, y))
		if out.size() >= want:
			break
	return out

## Start of a free 6-tile run (x..x+5, y) whose 3rd/4th tiles straddle a vertical chunk edge (x % 32 == 31 -> 0),
## all roadable and inside the colony radius, nearest home first; (-1, -1) if none. The old window (two
## edges x 41 rows) found none on some landings (seeds 1822907911, 1507110001).
static func _edge_run(w, h: Vector2i) -> Vector2i:
	var reach := Defs.COLONY_RADIUS - 2
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for cx in range(floori(float(h.x - reach) / Defs.CHUNK_SIZE), floori(float(h.x + reach) / Defs.CHUNK_SIZE) + 2):
		var xe := cx * Defs.CHUNK_SIZE - 1
		for y in range(h.y - reach, h.y + reach + 1):
			var dd := Defs.tile_dist(Vector2i(xe, y), h)
			if dd >= bd:
				continue
			var ok := true
			for x in range(xe - 2, xe + 4):
				if not _roadable(w, x, y) or Defs.tile_dist(Vector2i(x, y), h) > reach:
					ok = false
					break
			if ok:
				best = Vector2i(xe - 2, y)
				bd = dd
	return best

static func _sum_queued(r) -> int:
	var s := 0
	for k in r._live:
		s += r._live[k].get_child(0).queued + r._live[k].get_child(1).queued
	return s

func _apply(m, cmd: Dictionary) -> void:
	cmd.tick = m.sim.tick
	m.sim.enqueue(cmd)
	m.sim.step()

# --- World.adopt_chunk ---------------------------------------------------------------------------

## Bytes from another WorldGen adopted into a World equal get_chunk's (player diff re-applied); a chunk
## already cached keeps its bytes; get_chunk itself goes through the same step.
func test_s3b_adopt_chunk_matches_get_chunk(t) -> void:
	var seed := 9182
	var a = World.new(seed)
	var b = World.new(seed)
	var cx := Defs.WORLD_WIDTH_CHUNKS - 1          # the seam column
	var cy := 7
	var x := cx * Defs.CHUNK_SIZE + 31
	var y := cy * Defs.CHUNK_SIZE + 2
	var edited := Defs.Terrain.DIRT if a.base_tile(x, y) != Defs.Terrain.DIRT else Defs.Terrain.SAND
	a.set_tile(x, y, edited)
	b.set_tile(x, y, edited)
	var g0: int = a.gen_count
	var got: PackedByteArray = a.adopt_chunk(cx, cy, WorldGen.new(seed).generate_chunk(cx, cy))
	t.check(a.has_chunk(cx, cy) and a.gen_count == g0 + 1, "adopted chunk not cached / not counted")
	t.check(got == b.get_chunk(cx, cy), "adopted bytes differ from get_chunk")
	t.check(a.get_chunk(cx, cy) == got and a.tile(x, y) == edited, "player edit lost in the adopted chunk")
	var junk := PackedByteArray()
	junk.resize(Defs.CHUNK_SIZE * Defs.CHUNK_SIZE)
	t.check(a.adopt_chunk(cx, cy, junk) == got and a.gen_count == g0 + 1, "a cached chunk was overwritten")
	t.check(a.adopt_chunk(cx, cy + 1, PackedByteArray()).is_empty() and not a.has_chunk(cx, cy + 1), "empty bytes cached")
	t.check(a.get_chunk(-1, cy) == got, "wrapped key: chunk -1 is the seam chunk")

## Background generation (renderer's own WorldGen on a worker) still lands byte-identical chunks,
## including a player edit made before the chunk was ever generated.
func scene_test_s3b_async_generation_identical(t) -> void:
	var w = World.new(4711)
	var ref = World.new(4711)
	var x := 12 * Defs.CHUNK_SIZE + 5
	var y := 9 * Defs.CHUNK_SIZE + 6
	var edited := Defs.Terrain.FARMLAND if w.base_tile(x, y) != Defs.Terrain.FARMLAND else Defs.Terrain.DIRT
	w.set_tile(x, y, edited)
	ref.set_tile(x, y, edited)
	var r = ChunkRenderer.new()
	t.root.add_child(r)
	r.world = w
	var c := Vector2(12.5, 9.5) * ChunkRenderer.CHUNK_PX
	var keys: Array = []
	for i in 6:
		r._pump_async(c.x, c.y, Vector2(300, 200))
		if r._task >= 0:
			keys.append(r._task_key)
		r.drain_async()
	t.check(keys.size() == 6 and keys[0] == Vector2i(12, 9), "background order %s" % [keys])
	var bad := 0
	for k: Vector2i in keys:
		if not w.has_chunk(k.x, k.y) or w.get_chunk(k.x, k.y) != ref.get_chunk(k.x, k.y):
			bad += 1
	t.check(bad == 0, "%d background chunks differ from World.get_chunk" % bad)
	t.check(w.tile(x, y) == edited and r.adopted_total == 6, "edit lost or chunks not adopted (%d)" % r.adopted_total)
	r.queue_free()

# --- Deposits ------------------------------------------------------------------------------------

## The renderer's cached deposit names follow IndustryDraw.deposit_sprite exactly (variant per tile).
func test_s3b_deposit_names_match_industry_draw(t) -> void:
	var r = ChunkRenderer.new()
	r._dep_cache_names()
	var bad := 0
	for kind in [Defs.Deposit.IRON, Defs.Deposit.COAL]:
		for i in 300:
			var x := (i * 7919) % Defs.WORLD_W
			var y := 100 + i * 13
			var mine: String = r._dep_names[kind][Px.hash3(x, y, 7717 + kind) % IndustryDraw.DEPOSIT_VARIANTS]
			if mine != IndustryDraw.deposit_sprite(kind, x, y) or not r._dep_tex.has(mine):
				bad += 1
	t.check(bad == 0, "%d deposit names differ from IndustryDraw.deposit_sprite / have no art" % bad)
	r.free()

## The paving pattern tiles: its left column continues its right one (joints and stones line up), and
## it is deterministic; the edge atlas has a cell for every neighbour shape (the fully inside one none).
func test_s3b_cobble_pattern_tiles(t) -> void:
	var a: Image = ChunkRenderer._cobble_image()
	var b: Image = ChunkRenderer._cobble_image()
	t.check(a.get_size() == Vector2i(ChunkRenderer.COBBLE_PX, ChunkRenderer.COBBLE_PX) and a.has_mipmaps(), "pattern size / mipmaps")
	t.check(a.get_data() == b.get_data(), "pattern not deterministic")
	var joints := 0
	for y in a.get_height():
		if a.get_pixel(0, y).is_equal_approx(a.get_pixel(a.get_width() - 1, y)):
			joints += 1
	t.check(joints < a.get_height(), "pattern edge columns identical everywhere (no stones across the wrap?)")
	var es: Array = ChunkRenderer._edge_slots()    # every neighbour shape has a cell in the 8x6 edge atlas block
	t.check(es[1].size() <= 48 and es[0][255] == -1 and es[0][0] >= 0 and es[0][2] != es[0][8], "edge slots %d" % es[1].size())

## A chunk holding a deposit gets a visible deposit layer with one decal per deposit tile in the chunk
## (bare renderer: no colony, nothing used up); cliff clipping only below a mountain; a deposit-free chunk
## keeps both layers hidden with nothing queued.
func scene_test_s3b_deposit_layer_matches_world(t) -> void:
	var w = World.new(20261205)
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	r.setup(w)
	var d := _deposit_near(w, Vector2i(9000, 3000), 200)
	t.check(not d.is_empty(), "no deposit found to test with")
	if d.is_empty():
		r.queue_free()
		return
	var k := _chunk_of(d.cx, d.cy)
	var spr = _live(r, k)
	var g = spr.get_child(0)
	var want := _tiles_in(w, k)
	t.check(want >= d.tiles.size() and g.items.size() == want, "deposit decals %d, world says %d" % [g.items.size(), want])
	t.check(g.visible and g.queued == 1, "layer visible %s, queued %d" % [g.visible, g.queued])
	var bad := 0
	for it: Array in g.items:
		var under: bool = w.tile(it[1], it[2] - 1) == Defs.Terrain.MOUNTAIN
		if (it[6] > 0) != under or it[5]:
			bad += 1
	t.check(bad == 0, "%d decals with a wrong cliff clip / spent flag" % bad)
	t.check(not spr.get_child(1).visible and spr.get_child(1).items.is_empty(), "road layer without roads")
	# a chunk with no deposit (nor roads): both layers stay hidden, nothing recorded
	var empty := Vector2i(-1, -1)
	for i in 40:
		var e := k + Vector2i(i % 8 - 4, i / 8 - 2)
		if not r._live.has(e) and w.deposits_in_rect(e.x * 32, e.y * 32, 32, 32).is_empty():
			empty = e
			break
	if empty.y >= 0:
		var s2 = _live(r, empty)
		t.check(not s2.get_child(0).visible and s2.get_child(0).queued == 0, "deposit-free chunk records a layer")
	r.queue_free()

## Used-up deposit: its chunk re-records once with the spent look (found by the 30-update check), and
## never again while nothing changes; a building footprint over deposit tiles hides those decals.
func scene_test_s3b_spent_deposit_redraws_once(t) -> void:
	var m = t._new_main()
	spent_deposit_on(t, m)
	m.queue_free()

## The body, on any running main (a seed sweep can run it over many worlds).
func spent_deposit_on(t, m) -> void:
	var r = m.chunks
	r.async_gen = false
	var s = m.sim
	var d := _deposit_near(s.world, s.colony.home, 96)
	t.check(not d.is_empty() and r.colony == s.colony, "deposit near home / colony found by the renderer")
	if d.is_empty():
		return
	# Deposit tiles drawn at the start: a tile under a footprint or a road is hidden by design, and the
	# landing crate can sit on one (seed 511624598: the crate on 1 of 37 tiles -> "spent decals 36 of 37").
	var free: Array = []
	for p: Vector2i in d.tiles:
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)) and not s.colony.roads.has(Defs.tkey(p.x, p.y)):
			free.append(p)
	t.check(free.size() >= 2, "deposit near home has %d uncovered tiles (want >= 2)" % free.size())
	if free.size() < 2:
		return
	var k := _chunk_of(d.cx, d.cy)
	var g = _live(r, k).get_child(0)
	var q0: int = g.queued
	var n0: int = g.items.size()
	for i in ChunkRenderer.SPENT_CHECK_FRAMES * 2:
		r._check_ground()
	t.check(g.queued == q0, "redraw with nothing used up")
	s.colony.mined[int(d.id)] = int(d.amount)          # stage: used up
	for i in ChunkRenderer.SPENT_CHECK_FRAMES:
		r._check_ground()
	t.check(g.queued == q0 + 1, "used-up deposit queued %d redraws (want 1)" % (g.queued - q0))
	var spent := 0
	for it: Array in g.items:
		if it[5]:
			spent += 1
	t.check(spent == free.size() and g.items.size() == n0, "spent decals %d of %d" % [spent, free.size()])
	for i in ChunkRenderer.SPENT_CHECK_FRAMES * 3:
		r._check_ground()
	t.check(g.queued == q0 + 1, "spent deposit keeps redrawing")
	# a footprint over two deposit tiles (as a placed mine would block them): decals hidden, then back
	var a: Vector2i = free[0]
	var b: Vector2i = free[1]
	s.world.blocked[Defs.tkey(a.x, a.y)] = 999
	s.world.blocked[Defs.tkey(b.x, b.y)] = 999
	r._check_ground()
	t.check(g.items.size() == n0 - 2 and g.queued == q0 + 2, "footprint: %d decals (want %d)" % [g.items.size(), n0 - 2])
	s.world.blocked.erase(Defs.tkey(a.x, a.y))
	s.world.blocked.erase(Defs.tkey(b.x, b.y))
	r._check_ground()
	t.check(g.items.size() == n0 and g.queued == q0 + 3, "footprint removed: decals back")

# --- Roads ---------------------------------------------------------------------------------------

## A road laid with Commands.road across a chunk edge re-records both chunks' road layers once, with
## joins across the edge; removing it empties them again; refreshing again changes nothing.
func scene_test_s3b_road_layer_follows_commands(t) -> void:
	var m = t._new_main()
	road_layer_on(t, m)
	m.queue_free()

## The body, on any running main (a seed sweep can run it over many worlds).
func road_layer_on(t, m) -> void:
	var r = m.chunks
	r.async_gen = false
	var s = m.sim
	var h: Vector2i = s.colony.home
	_apply(m, Commands.cheat(0, "unlock_tech", ["roads"]))
	_apply(m, Commands.cheat(0, "give", ["stone", 200]))
	var run := _edge_run(s.world, h)
	t.check(run.y >= 0, "no free run across a chunk edge in the colony radius")
	if run.y < 0:
		return
	var ka := _chunk_of(run.x, run.y)
	var kb := ka + Vector2i(1, 0)
	var ga = _live(r, ka).get_child(1)
	var gb = _live(r, kb).get_child(1)
	r.refresh_dirty()
	var qa: int = ga.queued
	var qb: int = gb.queued
	_apply(m, Commands.road(0, run.x, run.y, run.x + 5, run.y))
	t.check(s.colony.roads.size() == 6, "road not laid: %d tiles (%s)" % [s.colony.roads.size(), s.events.back() if not s.events.is_empty() else ""])
	r.refresh_dirty()
	t.check(ga.items.size() == 3 and gb.items.size() == 3, "road tiles per chunk %d + %d (want 3 + 3)" % [ga.items.size(), gb.items.size()])
	t.check(ga.queued == qa + 1 and gb.queued == qb + 1 and ga.visible and gb.visible, "road layers queued %d / %d" % [ga.queued - qa, gb.queued - qb])
	var edge_a := -1
	var edge_b := -1
	for it: Array in ga.items:
		if it[0] == 31:
			edge_a = it[4]
	for it: Array in gb.items:
		if it[0] == 0:
			edge_b = it[4]
	t.check(edge_a >= 0 and edge_a & 2 != 0 and edge_a & 8 != 0, "edge tile must join east + west across the chunk edge (mask %d)" % edge_a)
	t.check(edge_b >= 0 and edge_b & 8 != 0 and edge_b & 2 != 0, "first tile of the next chunk must join west (mask %d)" % edge_b)
	r.refresh_dirty()
	for i in 60:
		r._check_ground()
	t.check(ga.queued == qa + 1 and gb.queued == qb + 1, "road layers re-record with nothing changed")
	# a 1-tile spur north of the run's second tile: the other chunk's joins don't change, it doesn't re-record
	if _roadable(s.world, run.x + 1, run.y - 1):
		_apply(m, Commands.road(0, run.x + 1, run.y - 1))
		r.refresh_dirty()
		t.check(ga.queued == qa + 2 and gb.queued == qb + 1, "spur: queued %d / %d (want 2 / 1)" % [ga.queued - qa, gb.queued - qb])
	_apply(m, Commands.road_remove(0, run.x, run.y, run.x + 5, run.y))
	_apply(m, Commands.road_remove(0, run.x + 1, run.y - 1))
	r.refresh_dirty()
	t.check(ga.items.is_empty() and gb.items.is_empty() and not ga.visible and not gb.visible, "removed road still drawn")

## With deposits and roads on screen and the sim running, the ground layers record nothing new.
func scene_test_s3b_no_redraws_while_idle(t) -> void:
	var m = t._new_main()
	idle_on(t, m)
	m.queue_free()

## The body, on any running main (a seed sweep can run it over many worlds).
func idle_on(t, m) -> void:
	var r = m.chunks
	r.async_gen = false
	var s = m.sim
	var h: Vector2i = s.colony.home
	_apply(m, Commands.cheat(0, "unlock_tech", ["roads"]))
	_apply(m, Commands.cheat(0, "give", ["stone", 200]))
	# integ4: 12 tiles on roadable ground nearest home (roads refuse bushes, trees, rocks). Some landings have
	# none within 10 tiles (seeds 1117860461, 1431382115, 1507110001, 450620775: "roads on screen 0 of 0"), so
	# take the nearest within 40: every loaded chunk spans the view + 1 chunk (>= 49 tiles from home).
	var spots := _roadable_near(s.world, h, 40, 12)
	t.check(spots.size() >= 12, "%d roadable tiles within 40 of home (want 12)" % spots.size())
	for p: Vector2i in spots.slice(0, 12):
		_apply(m, Commands.road(0, p.x, p.y))
	t.check(s.colony.roads.size() == mini(12, spots.size()), "roads laid %d of %d" % [s.colony.roads.size(), mini(12, spots.size())])
	var c := Vector2((h.x + 0.5) * Defs.TILE_PX, (h.y + 0.5) * Defs.TILE_PX)
	var view := Vector2(1920, 1080) / 1.0
	for i in 400:
		r.update_view(c.x, c.y, view)
	var live: int = r.loaded_count()
	var q0 := _sum_queued(r)
	var roads := 0
	var deps := 0
	for k in r._live:
		roads += r._live[k].get_child(1).items.size()
		deps += r._live[k].get_child(0).items.size()
	t.check(roads == s.colony.roads.size() and roads > 0, "roads on screen %d of %d" % [roads, s.colony.roads.size()])
	for i in 240:
		s.step()
		r.update_view(c.x, c.y, view)
	t.check(r.loaded_count() == live and _sum_queued(r) == q0, "ground layers queued %d re-records over 240 idle updates" % (_sum_queued(r) - q0))
	print("  s3b idle: %d chunks, %d deposit decals, %d road tiles" % [live, deps, roads])

## Cost of the ground work a chunk build adds (deposit + road items, not the GPU draw), as a ratio of
## test_perf_gate's calibration, for a chunk holding a deposit and 60 road tiles.
func scene_test_s3b_ground_items_cost(t) -> void:
	var m = t._new_main()
	var r = m.chunks
	r.async_gen = false
	var s = m.sim
	var d := _deposit_near(s.world, s.colony.home, 96)
	if d.is_empty():
		t.check(false, "no deposit near home")
		m.queue_free()
		return
	var k := _chunk_of(d.cx, d.cy)
	var spr = _live(r, k)
	for i in 60:                                      # roads straight into the colony dict (cost only)
		s.colony.roads[Defs.tkey(k.x * 32 + i % 30 + 1, k.y * 32 + i / 30 * 7 + 2)] = 1
	r._road_idx_n = -1
	var cal := PerfGate.calibrate()
	var best := INF
	for rep in 5:                                     # best of 5 x 20 (was 3 x 10: ~3 ms of work, too noisy)
		var t0 := Time.get_ticks_usec()
		for i in 20:                                  # the road index is rebuilt once per dirty frame, not per chunk
			r._deposit_items(k, spr.get_child(0))
			r._road_items(k)
		best = minf(best, (Time.get_ticks_usec() - t0) / 20000.0)
	var ratio := best / cal
	print("PERF ratio ground items: %.4f (%.3f ms per chunk, %d decals + %d road tiles)" % [ratio, best, spr.get_child(0).items.size(), 60])
	# Budget 0.04 (lane s3b-proof, 12-06): with the code unchanged the ratio measured 0.0088..0.0200 over 6 runs
	# (random seed: 37..42 decals; laptop + cloud), and 0.0200 failed the old 0.02 on cloud. ~2x the worst seen.
	t.check(ratio <= 0.04, "ground items %.3f ms = %.4f x calibration > 0.04" % [best, ratio])
	m.queue_free()
