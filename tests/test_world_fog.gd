extends RefCounted
## Lane world-fog (2026-12-10): the map's fog over the main world view (game/world_fog.gd), what it hides from hover
## and pick, my army units as vision sources (sim/explore.gd) and the free camera's clamp to my explored land
## (Build mode and command mode). Scene tests on a real main (headless viewport 64 x 64).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Explore = preload("res://sim/explore.gd")
const WorldFog = preload("res://game/world_fog.gd")

const SEED := 4242
const DT := 1.0 / 60.0

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "world_fog_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SEED)
	m._attach(s)
	m._process(0.016)
	if m.selection != null:
		m.selection._process(0.016)
	return m

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _frames(m, n: int) -> void:
	for i in n:
		m._process(DT)
		m.selection._process(DT)

func _cam(m) -> Vector2:
	return m.camera.position + Vector2(m.chunks.origin_x, m.chunks.origin_y)

## A tile `dx` tiles east of the hero, same row (wrapped).
static func _east(sim, dx: int) -> Vector2i:
	var h: Vector2i = sim.hero_tile()          # hero_x / hero_y are sub-tile units
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y)

## Hold `k` for n frames.
func _hold(m, k: Key, n: int) -> void:
	m._input(_key(k))
	_frames(m, n)
	m._input(_key(k, false))
	_frames(m, 10)

## The clamp's bound on the camera centre right now: explored box + half the view (+1 px of float slack).
static func _bound(m) -> Array:
	var b: PackedFloat64Array = m.world_fog.explored_box_px()
	var vs: Vector2 = m.get_viewport().get_visible_rect().size
	var z: float = m.zoom
	return [b[0] - vs.x * 0.5 / z - 1.0, b[1] + vs.x * 0.5 / z + 1.0, b[2] - vs.y * 0.5 / z - 1.0, b[3] + vs.y * 0.5 / z + 1.0]

## The x of p unwrapped into the box's copy (the box can straddle x = 0).
static func _in_x(p: float, b: Array) -> bool:
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var mid: float = (b[0] + b[1]) * 0.5
	var x: float = mid + (fposmod(p - mid + wpx * 0.5, wpx) - wpx * 0.5)
	return x >= b[0] and x <= b[1]

# --- Pure: army vision --------------------------------------------------------------------------------------------

func test_world_fog_army_unit_reveals(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var ex = s.explore
	var far := _east(s, 600)
	var far2 := _east(s, 900)
	t.check(not ex.is_explored(far.x, far.y), "600 tiles east starts unexplored")
	t.check(not ex.is_explored(far2.x, far2.y), "900 tiles east starts unexplored")
	t.check(ex.src_c.is_empty() and str(ex.canonical()).find("army") < 0, "no army: no army sources, the hash shape is as before")
	var mine: int = s.army.alloc(0, AD.player_faction(0), far.x * Defs.SUB + Defs.SUB / 2, far.y * Defs.SUB + Defs.SUB / 2)
	var rival: int = s.army.alloc(0, AD.player_faction(1), far2.x * Defs.SUB + Defs.SUB / 2, far2.y * Defs.SUB + Defs.SUB / 2)
	ex.reveal_now(s)
	t.check(ex.is_explored(far.x, far.y) and ex.is_live(far.x, far.y), "my army unit reveals its tile (live)")
	var edge := Vector2i(posmod(far.x + Explore.ARMY_VISION - 4, Defs.WORLD_W), far.y)
	t.check(ex.is_explored(edge.x, edge.y), "and land %d tiles from it" % (Explore.ARMY_VISION - 4))
	var out := Vector2i(posmod(far.x + Explore.ARMY_VISION + 12, Defs.WORLD_W), far.y)
	t.check(not ex.is_explored(out.x, out.y), "but not past its vision radius")
	t.check(not ex.is_explored(far2.x, far2.y), "another player's unit reveals nothing for me")
	t.check(ex.src_c.size() == 1 and ex.src_c.has(mine), "one army source: mine (%s)" % [ex.src_c.keys()])
	# Save round trip keeps the source (a loaded game's live cells match).
	var d: Dictionary = ex.to_dict()
	var ex2 = Explore.new()
	ex2.load_dict(s, {"explore": d})          # the sim save wraps it (a bare dict = the older-save path)
	t.check(ex2.src_c.size() == 1 and ex2.src_c.get(mine) == ex.src_c[mine], "a save keeps my army source")
	t.check(str(ex2.canonical()) == str(ex.canonical()), "and the hash part is the same after load")
	# Gone from the field: the source drops, the land stays explored (remembered, not live).
	s.army.free_row(mine)
	for i in Explore.AGENT_STRIDE:
		s.tick += 1
		ex.step(s)
	t.check(ex.src_c.is_empty(), "a freed unit drops its source")
	t.check(ex.is_explored(far.x, far.y) and not ex.is_live(far.x, far.y), "its land stays explored, no longer live")
	t.check(rival >= 0, "rival row allocated")

# --- Scene: the fog layer, hover and pick ------------------------------------------------------------------------

func scene_test_world_fog_covers_unexplored_only(t) -> void:
	var m = _new_main(t)
	_frames(m, 5)
	var wf = m.world_fog
	t.check(wf != null and wf.get_parent() == m.world_root, "the fog is a world layer")
	t.check(wf.z_index >= 1 and m.selection.z_index > wf.z_index, "above the world, under the selection UI (z %d < %d)" % [wf.z_index, m.selection.z_index])
	t.check(m.world_root.get_child(m.world_root.get_child_count() - 1) == wf or _after_all_z1(m, wf), "drawn after every other z-1 world layer")
	var home: Vector2i = m.sim.hero_tile()
	var far := _east(m.sim, 2000)
	t.check(not wf.hides_tile(home) and not wf.covers_tile(home), "the hero's tile is clear")
	t.check(wf.hides_tile(far) and wf.covers_tile(far), "2000 tiles east is fogged")
	m.sim.explore.reveal_disc(m.sim.world, far.x, far.y, 12)
	_frames(m, 3)
	t.check(not wf.hides_tile(far), "revealed land is no longer hidden")
	t.check(wf.last_usec >= 0, "update timed (%d us)" % wf.last_usec)
	m.queue_free()

static func _after_all_z1(m, wf) -> bool:
	var seen := false
	for c in m.world_root.get_children():
		if c == wf:
			seen = true
		elif seen and c is CanvasItem and c.visible and c.z_index >= wf.z_index:
			return false
	return seen

func scene_test_world_fog_hover_and_pick_hide(t) -> void:
	var m = _new_main(t)
	_frames(m, 3)
	var far := _east(m.sim, 2000)
	var sp: Vector2 = m.tile_to_screen(far)
	t.check(m.fog_hides_at(sp), "a fogged tile's screen point is hidden")
	var cv = m.selection.get("cit_view")
	t.check(cv == null or cv.hover_at(sp).is_empty(), "no citizen hover under the fog")
	var list: Array = m.sim.creatures.list
	if list.is_empty():                      # this seed may start with none nearby: add one (moved below anyway)
		m.sim.creatures.spawn(Defs.Creature.GRAZER, m.sim.hero_tile())
	t.check(not list.is_empty(), "the test world has creatures")
	if list.is_empty():
		m.queue_free()
		return
	var c: Dictionary = list[0]
	var ox: int = c.x
	var oy: int = c.y
	c.x = far.x * Defs.SUB + Defs.SUB / 2
	c.y = far.y * Defs.SUB + Defs.SUB / 2
	var at: Vector2 = m.sub_to_screen(c.x, c.y) + Vector2(0, -10) * m.zoom
	t.check(m.creature_at(at) == 0, "a creature under the fog can't be picked")
	m.sim.explore.reveal_disc(m.sim.world, far.x, far.y, 12)
	t.check(m.creature_at(at) == int(c.id), "once that land is explored it can")
	c.x = ox
	c.y = oy
	m.queue_free()

# --- Scene: the free camera stays over explored land --------------------------------------------------------------

func _check_clamped(t, m, what: String) -> void:
	var b := _bound(m)
	var p := _cam(m)
	t.check(_in_x(p.x, b), "%s: camera x %.0f within the explored box + half a screen [%.0f, %.0f]" % [what, p.x, b[0], b[1]])
	t.check(p.y >= b[2] and p.y <= b[3], "%s: camera y %.0f within [%.0f, %.0f]" % [what, p.y, b[2], b[3]])

func _pan_far(t, m, mode) -> void:
	var b0: PackedFloat64Array = m.world_fog.explored_box_px()
	t.check(b0.size() == 4 and b0[1] > b0[0] and b0[3] > b0[2], "an explored box (%s)" % b0)
	var start := _cam(m)
	m._input(_key(KEY_SHIFT))
	_hold(m, KEY_D, 900)                       # 15 s of fast pan east: far more than the explored land
	_check_clamped(t, m, "WASD east")
	t.check(_cam(m).x > start.x + 10.0, "it did pan east first (%.0f -> %.0f)" % [start.x, _cam(m).x])
	_hold(m, KEY_W, 900)
	_check_clamped(t, m, "WASD north")
	_hold(m, KEY_A, 1800)
	_check_clamped(t, m, "WASD west")
	_hold(m, KEY_S, 1800)
	_check_clamped(t, m, "WASD south")
	m._input(_key(KEY_SHIFT, false))
	# Drag: grab the middle and throw the cursor a million px away.
	var c: Vector2 = m.screen_center()
	mode._start_pan(MOUSE_BUTTON_MIDDLE, c)
	m.mouse_override = c + Vector2(-1.0e6, -1.0e6)
	_frames(m, 5)
	_check_clamped(t, m, "drag far")
	m.mouse_override = c + Vector2(1.0e6, 1.0e6)
	_frames(m, 5)
	_check_clamped(t, m, "drag far back")
	mode._release(MOUSE_BUTTON_MIDDLE, m.mouse_override)
	# Soft: from the edge, panning back in moves at once (no snap, no stored velocity).
	var e0 := _cam(m)
	_hold(m, KEY_D, 30)
	t.check(_cam(m).x > e0.x + 1.0, "panning back in from the edge moves at once (%.1f -> %.1f)" % [e0.x, _cam(m).x])

func scene_test_world_fog_command_camera_clamped(t) -> void:
	var m = _new_main(t)
	_tap(m, KEY_V)
	_frames(m, 30)
	t.check(m.command.active and m.command.steering(), "V enters command mode")
	_pan_far(t, m, m.command)
	m.queue_free()

func scene_test_world_fog_build_camera_clamped(t) -> void:
	var m = _new_main(t)
	_tap(m, KEY_1)
	_frames(m, 30)
	t.check(m.build_mode.active, "1 enters Build mode")
	m.build_mode.dock.visible = false
	_pan_far(t, m, m.build_mode)
	m.queue_free()

func scene_test_world_fog_box_grows_with_exploring(t) -> void:
	var m = _new_main(t)
	var b0: PackedFloat64Array = m.world_fog.explored_box_px()
	var far := _east(m.sim, 300)
	m.sim.explore.reveal_disc(m.sim.world, far.x, far.y, 12)
	var b1: PackedFloat64Array = m.world_fog.explored_box_px()
	t.check(b1[1] - b1[0] > b0[1] - b0[0] + 200.0 * Defs.TILE_PX, "the box grows east as land is explored (%.0f -> %.0f px wide)" % [b0[1] - b0[0], b1[1] - b1[0]])
	m.queue_free()

# --- Pure: the explored box across the date line ------------------------------------------------------------------

func test_world_fog_box_wraps(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var e = Explore.new()
	e.reveal_disc(s.world, 2, 100, 8)
	e.reveal_disc(s.world, Defs.WORLD_W - 3, 100, 8)
	var b: PackedFloat64Array = WorldFog.explored_box(e)
	var w := float(Defs.WORLD_W * Defs.TILE_PX)
	t.check(b.size() == 4, "a box")
	t.check(b[1] - b[0] < 64.0 * Defs.TILE_PX, "two spots either side of x = 0 make one narrow box, not the whole world (%.0f px)" % (b[1] - b[0]))
	t.check(b[0] < w and b[1] > w, "the box straddles the wrap (%.0f .. %.0f, world %.0f)" % [b[0], b[1], w])
	var e2 = Explore.new()
	t.check(WorldFog.explored_box(e2).is_empty(), "nothing explored: no box (no clamp but the world's rows)")
