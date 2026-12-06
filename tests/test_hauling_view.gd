extends RefCounted
## Lane hauling-view: game/ground_items_layer.gd (piles on the ground + carried loads / carts).
## Scene tests on the real main scene: the layer draws chunks that hold piles (sprites from game/art/haul_art.gd),
## rebuilds only chunks the sim marked dirty (and only when they look different), does nothing at all while the
## ground is empty and nobody carries, draws the x = 0 seam on the camera's side, and follows carriers.
## Prints `HAULVIEW perf:` (chunk build ms with 20 piles, per-frame us empty / with carriers).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Hauling = preload("res://sim/hauling.gd")
const R = Defs.Res
const SEED := 4242

func _new_main(t, s):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir: String = t.tmp_dir + "haulview_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._attach(s)
	s.paused = true                              # nothing moves on its own: every change below is the test's
	_frames(m, 1)
	return m

## n frames of main + the layer (the layer's own _process runs after main's in the tree).
static func _frames(m, n: int) -> void:
	for i in n:
		m._process(0.016)
		m.ground_items._process(0.016)

static func _hero_tile(s) -> Vector2i:
	return Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)

static func _ck(tile: Vector2i) -> int:
	return Hauling.ckey(Defs.tkey(tile.x, tile.y))

func scene_test_haulview_piles_dirty_and_idle(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var m = _new_main(t, s)
	var L = m.ground_items
	t.check(L != null and L.get_parent() == m.world_root, "layer not created by main / not in world_root")
	t.check(L.get_index() < m.ysort.get_index(), "pile shadows must draw under the y-sorted world")
	L.view_px = Vector2(4096, 2048)              # headless viewport is 64x64: look 2 chunks each way
	var g = s.colony.ground
	# 1. empty ground, nobody carrying: no work at all
	var scans0: int = L.scans
	_frames(m, 30)
	t.check(L.syncs == 0 and L.builds == 0 and L.live_count() == 0, "empty ground did work: syncs %d builds %d" % [L.syncs, L.builds])
	t.check(L.scans == scans0, "carriers rescanned without a sim tick")
	# 2. piles in two chunks near the hero
	var h := _hero_tile(s)
	var a: int = g.drop(s.colony, R.LOGS, 6, h + Vector2i(2, 1))
	var tr: int = g.drop(s.colony, Hauling.TRUNK, 3, h + Vector2i(-3, 2), 0, 2)
	var st: int = g.drop(s.colony, R.STONE, 4, h + Vector2i(1, -3))
	var b: int = g.drop(s.colony, R.COAL, 9, h + Vector2i(48, 0))   # 48 tiles east: never a chunk of the others
	t.check(a >= 0 and b >= 0 and tr >= 0 and st >= 0, "test setup: drops failed")
	var chunks := {}
	for k in [a, tr, st, b]:
		chunks[Hauling.ckey(k)] = true
	_frames(m, 1)
	t.check(not [Hauling.ckey(a), Hauling.ckey(tr), Hauling.ckey(st)].has(Hauling.ckey(b)), "test setup: the far pile shares a chunk")
	t.check(L.live_count() == chunks.size(), "expected %d live pile chunks, got %d" % [chunks.size(), L.live_count()])
	t.check(L.builds == chunks.size(), "expected %d chunk builds, got %d" % [chunks.size(), L.builds])
	t.check(L.draw_count() >= 8, "too few draws for 4 piles + shadows (art missing?): %d" % L.draw_count())
	for k: Vector2i in L.live_keys():
		var node: Node2D = L.chunk_node(k)
		t.check(node.get_parent() == m.ysort and node.get_child_count() > 0, "pile rows not in the shared y-sort")
	# 3. no change: no sync, no rebuild
	var syncs1: int = L.syncs
	var builds1: int = L.builds
	_frames(m, 20)
	t.check(L.syncs == syncs1 and L.builds == builds1, "idle frames re-synced (%d -> %d) or rebuilt (%d -> %d)" % [syncs1, L.syncs, builds1, L.builds])
	# 4. a change in one chunk rebuilds that chunk only
	g.drop(s.colony, R.IRON_ORE, 12, Defs.key_tile(a) + Vector2i(0, 1))   # next to the logs: their chunk (or a new one)
	_frames(m, 1)
	t.check(L.builds == builds1 + 1, "one dirty chunk should rebuild exactly once: %d -> %d" % [builds1, L.builds])
	# 5. a reservation bumps the version but looks the same: no rebuild
	var builds2: int = L.builds
	g.reserve(b, 2)
	_frames(m, 1)
	t.check(L.builds == builds2, "a reservation (no visual change) rebuilt a chunk")
	# 6. emptying a chunk releases it
	var live6: int = L.live_count()
	g.take(b, 9)
	_frames(m, 1)
	t.check(L.live_count() == live6 - 1, "emptied chunk still live (%d -> %d live)" % [live6, L.live_count()])
	# perf: one chunk with 20 piles, rebuilt from scratch
	var c0 := h + Vector2i(0, 6)
	var kinds := [R.LOGS, R.STONE, R.COAL, R.IRON_ORE, Hauling.TRUNK]
	for i in 20:
		g.drop(s.colony, kinds[i % 5], 1 + (i * 7) % 15, c0 + Vector2i((i % 5) * 3 - 6, (i / 5) * 2), 0, i % 8)
	_frames(m, 1)
	var key := Vector2i.ZERO
	for k: Vector2i in L.live_keys():
		if L._live[k].wk == _ck(c0):
			key = k
	var piles: int = g.piles_in_chunk(_ck(c0)).size()
	var t0 := Time.get_ticks_usec()
	for i in 20:
		L._live[key].sig = -1
		L._build(key, _ck(c0), g)
	var build_ms := (Time.get_ticks_usec() - t0) / 20000.0
	t.check(build_ms < 25.0, "chunk build too slow: %.2f ms for %d piles" % [build_ms, piles])
	print("HAULVIEW perf: chunk build %.3f ms (%d piles in it, %d draws live)" % [build_ms, piles, L.draw_count()])
	m.queue_free()

func scene_test_haulview_seam_and_carriers(t) -> void:
	var s = Sim.new()
	s.new_game(SEED, Defs.WORLD_W - 3, Sim.seam_row(World.new(SEED), 12, 16))
	var m = _new_main(t, s)
	var L = m.ground_items
	L.view_px = Vector2(4096, 2048)
	var g = s.colony.ground
	var h := _hero_tile(s)
	# perf: frames with nothing on the ground and nobody carrying (the early return)
	var t0 := Time.get_ticks_usec()
	for i in 2000:
		L._process(0.016)
	var empty_us := (Time.get_ticks_usec() - t0) / 2000.0
	# a pile just east of the seam (wrapped x 1) draws east of the hero, one just west draws west
	var east: int = g.drop(s.colony, R.LOGS, 3, Vector2i(1, h.y + 1))
	var west: int = g.drop(s.colony, R.STONE, 3, Vector2i(Defs.WORLD_W - 8, h.y + 1))
	_frames(m, 1)
	var cam: Vector2 = m.camera.position
	var sides := 0
	for k: Vector2i in L.live_keys():
		var x: float = L.chunk_node(k).position.x
		var wcx := posmod(k.x, Defs.WORLD_WIDTH_CHUNKS)
		if wcx == 0:                             # wrapped chunk 0 = just east of the seam: the copy after the hero's
			t.check(k.x == Defs.WORLD_WIDTH_CHUNKS and x > cam.x - 64.0, "seam: chunk 0 drawn at ucx %d (x %.0f, cam %.0f)" % [k.x, x, cam.x])
			sides |= 1
		elif wcx == Defs.WORLD_WIDTH_CHUNKS - 1:
			t.check(k.x == wcx and x < cam.x, "seam: last chunk drawn at ucx %d" % k.x)
			sides |= 2
	t.check(east >= 0 and west >= 0 and sides != 0, "seam piles not drawn (east %d west %d)" % [east, west])
	t.check(Defs.key_tile(east).x > Defs.WORLD_W / 2 or sides & 1 != 0, "pile east of the seam not drawn on the east side")
	# carriers: a log bundle (4 logs), a cart haul; gone when they put it down
	t.check(s.colony.agents.size() >= 2, "test setup: need 2 colonists")
	var c1: Dictionary = s.colony.agents[0]
	var c2: Dictionary = s.colony.agents[1]
	c1.carry = R.LOGS
	c1.amt = 4
	c2.carry = R.STONE
	c2.amt = 11
	c2.task = {"k": "haul", "cart": true}
	L._tick = -1                                 # paused sim: force the once-per-tick scan
	_frames(m, 2)
	t.check(L.carrier_count() == 2, "expected 2 carriers, got %d" % L.carrier_count())
	var cart: Dictionary = L._car.get(c2.id, {})
	t.check(not cart.is_empty() and cart.item.visible and cart.inner.items.size() == 3, "cart carrier: cart shadow + cart + cargo expected")
	var ags = m.colony_view.get("_ags")
	if not cart.is_empty() and ags is Dictionary and ags.has(c2.id):
		var foot: Vector2 = ags[c2.id].n.position
		var at: Vector2 = cart.item.get_global_transform().origin - m.ysort.get_global_transform().origin
		print("HAULVIEW cart item at %s inner %s colonist foot %s" % [at, cart.inner.position, foot])
		t.check(at.distance_to(foot + Vector2(0, L.CART_SORT)) < 0.01, "cart not on its pusher: %s vs %s" % [at, foot])
	# a walking log carrier (carry pose): the bundle sits on its colonist
	for i in 8:
		c1.px = c1.x
		c1.x += 40
		_frames(m, 1)
	var e1: Dictionary = L._car.get(c1.id, {})
	if not e1.is_empty() and ags is Dictionary and ags.has(c1.id):
		var n1: AnimatedSprite2D = ags[c1.id].n
		var at1: Vector2 = e1.item.position
		print("HAULVIEW walker anim %s item %s vis %s foot %s draws %s" % [n1.animation, at1, e1.item.visible, n1.position, e1.inner.items])
		t.check(n1.animation != &"carry" or (e1.item.visible and at1.distance_to(n1.position + Vector2(0, L.CART_SORT)) < 0.01), "log bundle not on its walking carrier")
	var t1 := Time.get_ticks_usec()
	for i in 2000:
		L._process(0.016)
	var car_us := (Time.get_ticks_usec() - t1) / 2000.0
	c1.carry = -1
	c1.amt = 0
	c2.carry = -1
	c2.amt = 0
	c2.task = {}
	L._tick = -1
	_frames(m, 1)
	t.check(L.carrier_count() == 0, "carriers kept after unloading: %d" % L.carrier_count())
	print("HAULVIEW perf: frame empty %.2f us, frame with 2 piles + 2 carriers %.2f us" % [empty_us, car_us])
	m.queue_free()
