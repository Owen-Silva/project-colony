extends SceneTree
## Headless test runner. Usage: godot --headless --path . -s tests/run_tests.gd
## Prints one summary line "N passed, M failed" and exits 1 on any failure.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const SimClock = preload("res://sim/sim_clock.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const SEED := 424242

var passed := 0
var failed := 0
var _cur := ""
var _test_failed := false

func _init() -> void:
	for t in [
		"test_determinism_same_seed", "test_different_seeds_differ",
		"test_seam_noise_continuous", "test_seam_tiles_continuous",
		"test_poles_are_ice", "test_framerate_independence",
		"test_save_load_roundtrip", "test_save_rejects_future_version",
		"test_collision_directed", "test_collision_random_walk",
		"test_hero_crosses_seam",
	]:
		_cur = t
		_test_failed = false
		call(t)
		if _test_failed:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _test_failed else "PASS ") + t)
	# Scene-level tests need the tree running; they run on the first frame (_process below).

var _scene_done := false

func _process(_delta: float) -> bool:
	if _scene_done:
		return false
	_scene_done = true
	for t in ["test_main_input_wiring", "test_render_crosses_seam_smoothly"]:
		_cur = t
		_test_failed = false
		call(t)
		if _test_failed:
			failed += 1
		else:
			passed += 1
		print(("FAIL " if _test_failed else "PASS ") + t)
	print("%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 else 0)
	return false

## Each test counts once; any failed check inside marks it failed (and logs why).
func check(cond: bool, msg: String) -> void:
	if not cond:
		printerr("  [%s] %s" % [_cur, msg])
		_test_failed = true

# --- World generation ---------------------------------------------------------

const SAMPLE_CHUNKS := [[0, 160], [639, 160], [1, 100], [320, 200], [77, 5], [500, 314]]

func test_determinism_same_seed() -> void:
	var a = WorldGen.new(SEED)
	var b = WorldGen.new(SEED)
	for c in SAMPLE_CHUNKS:
		check(a.generate_chunk(c[0], c[1]) == b.generate_chunk(c[0], c[1]), "chunk %s differs for same seed" % [c])
	# Wrapped chunk index means the same chunk.
	check(a.generate_chunk(-1, 160) == a.generate_chunk(Defs.WORLD_WIDTH_CHUNKS - 1, 160), "cx=-1 != cx=W-1")
	# Single-tile path agrees with the chunk path.
	var ch: PackedByteArray = a.generate_chunk(320, 200)
	for i in [0, 31, 500, 1023]:
		var x: int = 320 * 32 + i % 32
		var y: int = 200 * 32 + i / 32
		check(a.terrain_at(x, y) == ch[i], "terrain_at disagrees with chunk at %d" % i)

func test_different_seeds_differ() -> void:
	var a = WorldGen.new(SEED)
	var b = WorldGen.new(SEED + 1)
	var diff := 0
	for c in SAMPLE_CHUNKS:
		if a.generate_chunk(c[0], c[1]) != b.generate_chunk(c[0], c[1]):
			diff += 1
	check(diff >= SAMPLE_CHUNKS.size() - 1, "only %d/%d chunks differ between seeds" % [diff, SAMPLE_CHUNKS.size()])

func test_seam_noise_continuous() -> void:
	var g = WorldGen.new(SEED)
	var worst_seam := 0.0
	var worst_inner := 0.0
	for y in range(3000, 7000, 37):
		# x = W is the same point as x = 0 (cylinder), so x = -1 is x = W-1.
		check(absf(g.elevation_at_raw(-1.0, y) - g.elevation_at(Defs.WORLD_W - 1, y)) < 1e-4, "x=-1 != x=W-1 at y=%d" % y)
		worst_seam = maxf(worst_seam, absf(g.elevation_at(Defs.WORLD_W - 1, y) - g.elevation_at(0, y)))
		worst_inner = maxf(worst_inner, absf(g.elevation_at(5000, y) - g.elevation_at(5001, y)))
	check(worst_seam <= worst_inner * 1.5 + 0.005, "seam step %.4f vs interior step %.4f" % [worst_seam, worst_inner])

func test_seam_tiles_continuous() -> void:
	var w = World.new(SEED)
	var seam_mismatch := 0
	var inner_mismatch := 0
	var rows := 0
	for y in range(Defs.POLAR_BAND + 60, Defs.WORLD_H - Defs.POLAR_BAND - 60, 7):
		rows += 1
		if w.tile(Defs.WORLD_W - 1, y) != w.tile(0, y): seam_mismatch += 1
		if w.tile(9000, y) != w.tile(9001, y): inner_mismatch += 1
		check(w.tile(-1, y) == w.tile(Defs.WORLD_W - 1, y), "tile(-1) wrap broken at y=%d" % y)
	# Neighbouring columns differ at roughly the same rate across the seam as anywhere else.
	var limit := int(inner_mismatch * 2.0) + rows / 50 + 5
	check(seam_mismatch <= limit, "seam mismatches %d > %d (interior %d of %d rows)" % [seam_mismatch, limit, inner_mismatch, rows])

func test_poles_are_ice() -> void:
	var w = World.new(SEED)
	for x in range(0, Defs.WORLD_W, 997):
		check(w.tile(x, 0) == Defs.Terrain.ICE and w.tile(x, Defs.POLAR_BAND - 50) == Defs.Terrain.ICE, "north not ice at x=%d" % x)
		check(w.tile(x, Defs.WORLD_H - 1) == Defs.Terrain.ICE, "south not ice at x=%d" % x)

# --- Sim / clock ----------------------------------------------------------------

## A fixed command script keyed by tick (like recorded input).
func _script() -> Array:
	return [
		Commands.move(0, 1, 0), Commands.move(40, 1, 1), Commands.set_speed(60, 3),
		Commands.move(90, 0, -1), Commands.set_paused(120, true),
		Commands.move(150, -1, 0), Commands.set_speed(200, 2), Commands.move(260, -1, 1),
		Commands.move(330, 0, 0),
	]

func _run_with_deltas(deltas_fn: Callable, end_tick: int) -> int:
	var s = Sim.new()
	s.new_game(SEED)
	for c in _script():
		s.enqueue(c.duplicate())
	var clock = SimClock.new(s)
	var frame := 0
	var paused_frames := 0
	while s.tick < end_tick and frame < 200000:
		if s.paused:
			paused_frames += 1
			if paused_frames == 7:   # "player" unpauses after a few frames, whatever their length
				s.enqueue(Commands.set_paused(s.tick, false))
		clock.advance(deltas_fn.call(frame), end_tick)
		frame += 1
	return s.state_hash() if s.tick == end_tick else -1

func test_framerate_independence() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 99
	var jitter := []
	for i in 200000:
		jitter.append(r.randf_range(0.001, 0.09))
	var h240 := _run_with_deltas(func(_f): return 1.0 / 240.0, 400)
	var h40 := _run_with_deltas(func(_f): return 1.0 / 40.0, 400)
	var hj := _run_with_deltas(func(f): return jitter[f], 400)
	check(h240 != -1, "240 fps run did not reach tick 400")
	check(h240 == h40, "240 fps and 40 fps runs differ")
	check(h240 == hj, "240 fps and jittery-frame runs differ")
	# Sanity: the script actually moved the hero.
	var s = Sim.new(); s.new_game(SEED)
	var start := Vector2i(s.hero_x, s.hero_y)
	for c in _script(): s.enqueue(c.duplicate())
	for i in 100: s.step()
	check(Vector2i(s.hero_x, s.hero_y) != start, "hero never moved")

func test_save_load_roundtrip() -> void:
	var a = Sim.new()
	a.new_game(SEED)
	a.rng.randi()   # advance the RNG so its state matters
	for c in _script(): a.enqueue(c.duplicate())
	for i in 100: a.step()
	var path := "user://test_save.json"
	check(SaveSystem.save_file(path, a, 1) == "", "save failed")
	var b = Sim.new()
	var err := SaveSystem.load_file(path, b)
	check(err == "", "load failed: " + err)
	check(a.state_array() == b.state_array(), "state differs after load: %s vs %s" % [a.state_array(), b.state_array()])
	for i in 100:
		a.step(); b.step()
	check(a.state_hash() == b.state_hash(), "states diverge after continuing")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_save_rejects_future_version() -> void:
	var s = Sim.new(); s.new_game(SEED)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	d["version"] = SaveSystem.SAVE_VERSION + 1
	check(SaveSystem.from_json(JSON.stringify(d), Sim.new()) != "", "future version accepted")
	check(SaveSystem.from_json("{}", Sim.new()) != "", "empty object accepted")

# --- Collision ------------------------------------------------------------------

## Find a passable tile whose east neighbour is the given terrain.
func _find_east_of(s, terrain: int) -> Vector2i:
	var t0: Vector2i = s.hero_tile()
	for r in range(0, 600):
		for y in [t0.y - r, t0.y + r]:
			for x in range(t0.x - 600, t0.x + 600):
				if s.world.tile(x + 1, y) == terrain and s._clear3(x - 1, y):
					return Vector2i(x, y)
	return Vector2i(-1, -1)

func test_collision_directed() -> void:
	for terrain in [Defs.Terrain.WATER, Defs.Terrain.MOUNTAIN]:
		var s = Sim.new(); s.new_game(SEED)
		var p := _find_east_of(s, terrain)
		check(p.x != -1, "no %s found near spawn" % Defs.TERRAIN_NAMES[terrain])
		if p.x == -1: continue
		s.hero_x = posmod(p.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		s.hero_y = p.y * Defs.SUB + Defs.SUB / 2
		s.enqueue(Commands.move(s.tick, 1, 0))
		for i in 60:
			s.step()
		var wall := posmod(p.x + 1, Defs.WORLD_W) * Defs.SUB
		var right_edge: int = s.hero_x + Defs.HERO_HALF
		check(right_edge <= wall, "hero entered %s: right edge %d > wall %d" % [Defs.TERRAIN_NAMES[terrain], right_edge, wall])
		check(right_edge >= wall - 2, "hero stopped short of %s: %d vs %d" % [Defs.TERRAIN_NAMES[terrain], right_edge, wall])

func test_collision_random_walk() -> void:
	var s = Sim.new(); s.new_game(SEED + 7)
	var r := RandomNumberGenerator.new(); r.seed = 5
	var bad := 0
	for i in 4000:
		if i % 25 == 0:
			s.enqueue(Commands.move(s.tick, r.randi_range(-1, 1), r.randi_range(-1, 1)))
		s.step()
		if not s.hero_free(s.hero_x, s.hero_y):
			bad += 1
	check(bad == 0, "hero overlapped impassable tiles on %d ticks" % bad)

func test_hero_crosses_seam() -> void:
	var s = Sim.new(); s.new_game(SEED, Defs.WORLD_W - 3)
	# Place the hero just west of the seam on a clear row, then walk east across it.
	var spot: Vector2i = s.find_landing(Defs.WORLD_W - 2, s.hero_tile().y)
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	var start_x: int = s.hero_x
	s.enqueue(Commands.move(s.tick, 1, 0))
	var travelled := 0
	for i in 20:
		var before: int = s.hero_x
		s.step()
		travelled += Defs.wrap_delta_sub(s.hero_x, before)
	check(travelled > 0 and s.hero_x >= 0 and s.hero_x < Defs.WORLD_W_SUB, "bad x after walking: %d" % s.hero_x)
	if spot.x >= Defs.WORLD_W - 3 and travelled >= 20 * Defs.HERO_SPEED:
		check(s.hero_x < start_x, "hero did not wrap past x=0 (x=%d)" % s.hero_x)

# --- Scene-level (main.gd wiring) --------------------------------------------------

func _key_event(k: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = true
	return e

func _new_main():
	var m = load("res://game/main.gd").new()
	root.add_child(m)
	m.quick_path = "user://test_quick.json"
	return m

func test_main_input_wiring() -> void:
	var m = _new_main()
	m._unhandled_input(_key_event(KEY_SPACE))
	m._process(0.05)   # commands land at the next tick boundary (one tick = 33 ms)
	check(m.sim.paused, "Space did not pause")
	m._unhandled_input(_key_event(KEY_3))
	m._process(0.016)
	check(m.sim.speed == 3, "3 did not set speed 3 (got %d)" % m.sim.speed)
	m._unhandled_input(_key_event(KEY_SPACE))
	m._process(0.016)
	check(not m.sim.paused, "Space did not unpause")
	m._unhandled_input(_key_event(KEY_1))
	# F5 save, walk away, F9 load -> back where we saved.
	m._unhandled_input(_key_event(KEY_F5))
	var saved := Vector2i(m.sim.hero_x, m.sim.hero_y)
	var saved_tick: int = m.sim.tick
	m.move_override = Vector2i(1, 1)
	for i in 60:
		m._process(1.0 / 60.0)
	m.move_override = Vector2i.ZERO
	m._process(1.0 / 60.0)
	check(Vector2i(m.sim.hero_x, m.sim.hero_y) != saved or m.sim.tick != saved_tick, "nothing changed after walking")
	m._unhandled_input(_key_event(KEY_F9))
	check(Vector2i(m.sim.hero_x, m.sim.hero_y) == saved and m.sim.tick == saved_tick, "F9 did not restore the F5 state")
	# Zoom, settings panel, debug overlay.
	var z: int = m.zoom
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	m._unhandled_input(wheel)
	check(m.zoom == z - 1, "wheel down did not zoom out")
	for i in 10:
		m._unhandled_input(wheel)
	check(m.zoom == m.ZOOM_MIN, "zoom-out cap not enforced")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(m.hud.panel.visible, "Esc did not open settings")
	m._unhandled_input(_key_event(KEY_ESCAPE))
	check(not m.hud.panel.visible, "Esc did not close settings")
	m._unhandled_input(_key_event(KEY_F3))
	check(m.hud.debug_label.visible, "F3 did not show the overlay")
	m.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_quick.json"))

func test_render_crosses_seam_smoothly() -> void:
	var m = _new_main()
	var s = Sim.new()
	s.new_game(SEED, Defs.WORLD_W - 3)
	# A row with a clear 3-tile-high corridor from x = W-4 to x = 4, so the walk really crosses.
	var spot := Vector2i(-1, -1)
	for y in range(Defs.WORLD_H / 2, Defs.WORLD_H / 2 + 3000):
		var clear := true
		for x in range(Defs.WORLD_W - 4, Defs.WORLD_W + 5):
			if not s._clear3(x, y):
				clear = false
				break
		if clear:
			spot = Vector2i(Defs.WORLD_W - 3, y)
			break
	check(spot.x != -1, "no clear corridor across the seam found")
	if spot.x == -1:
		return
	s.hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	m.sim = s
	m.clock.sim = s
	m.chunks.setup(s.world)
	m._reset_view()
	m.move_override = Vector2i(1, 0)
	var last_x: float = INF
	var worst_jump := 0.0
	var start_tile := spot.x
	for i in 240:
		m._process(1.0 / 120.0)
		var x: float = m.render_px.x
		if last_x != INF:
			worst_jump = maxf(worst_jump, absf(x - last_x))
		last_x = x
	# 7.5 tiles/s * 16 px at 120 fps = 1 px per frame; anything near a world width = a teleport.
	check(worst_jump < 8.0, "render x jumped %.1f px in one frame" % worst_jump)
	check(s.hero_tile().x < start_tile, "hero did not wrap to the east side (tile x %d)" % s.hero_tile().x)
	check(m.laps == 1 and m.render_px.x > Defs.WORLD_W * Defs.TILE_PX, "render x did not continue past W (laps %d, x %.1f)" % [m.laps, m.render_px.x])
	# Chunks on both sides of the seam are drawn (unwrapped keys W-1 and W).
	var keys: Array = m.chunks._live.keys()
	var cy: int = spot.y / Defs.CHUNK_SIZE
	check(keys.has(Vector2i(Defs.WORLD_WIDTH_CHUNKS - 1, cy)) and keys.has(Vector2i(Defs.WORLD_WIDTH_CHUNKS, cy)), "chunks either side of the seam not loaded")
	m.queue_free()
