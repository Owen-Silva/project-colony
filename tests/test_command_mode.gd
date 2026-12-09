extends RefCounted
## Lane command (2026-12-05): command mode's camera, input routing and area tool (game/command_mode.gd).
## Scene tests on a real main (headless viewport 64 x 64: screen points stay inside it); synthetic events
## the way the engine delivers them, main.mouse_override stands in for the cursor.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")

const SCENE_SEED := 4242
const DT := 1.0 / 60.0

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "command_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SCENE_SEED)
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

static func _mouse(button: MouseButton, pressed: bool, at: Vector2, shift := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	e.shift_pressed = shift
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _press(m, button: MouseButton, at: Vector2) -> void:
	m.mouse_override = at
	m._input(_mouse(button, true, at))
	m._unhandled_input(_mouse(button, true, at))

## A release reaches every _input (selection layer, command mode, main) and then _unhandled_input.
func _release(m, button: MouseButton, at: Vector2) -> void:
	m.mouse_override = at
	var rel := _mouse(button, false, at)
	m.selection._input(rel)
	if m.command.is_processing_input():
		m.command._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

func _wheel(m, up: bool, at: Vector2) -> void:
	var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	m.mouse_override = at
	m._unhandled_input(_mouse(b, true, at))
	m._unhandled_input(_mouse(b, false, at))

func _frames(m, n: int) -> void:
	for i in n:
		m._process(DT)
		m.selection._process(DT)

## The camera centre in unwrapped world px.
func _cam(m) -> Vector2:
	return m.camera.position + Vector2(m.chunks.origin_x, m.chunks.origin_y)

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## A screen point with no colonist or creature under it (a press there is "open ground" for the layer).
func _open_point(m) -> Vector2:
	for y in [32, 20, 44, 12, 52]:
		for x in [32, 20, 44, 12, 52]:
			var p := Vector2(x, y)
			if m.selection.colonist_at(p) == 0 and m.creature_at(p) == 0:
				return p
	return Vector2(32, 32)

func _enter(m) -> void:
	_tap(m, KEY_V)
	_frames(m, 30)                        # the 0.3 s zoom-out is over

# --- Tests ------------------------------------------------------------------------------------------------

func scene_test_command_v_enters_pans_hero_stays(t) -> void:
	var m = _new_main(t)
	var hx0: int = m.sim.hero_x
	var hy0: int = m.sim.hero_y
	t.check(absf(m.zoom - 2.0) < 0.001, "starts at the default 2x (%.2f)" % m.zoom)
	_tap(m, KEY_V)
	t.check(m.command.active and m.command.steering(), "V enters command mode")
	_frames(m, 30)
	t.check(absf(m.zoom - 0.5) < 0.001, "entering zooms out to 0.5x (%.3f)" % m.zoom)
	var cam0 := _cam(m)
	t.check(cam0.distance_to(m.render_px) < 1.0, "it starts on the hero (%s vs %s)" % [cam0, m.render_px])
	m._input(_key(KEY_D))
	_frames(m, 40)
	var cam1 := _cam(m)
	t.check(cam1.x - cam0.x > 40.0, "D held pans the camera east (moved %.1f px)" % (cam1.x - cam0.x))
	t.check(absf(cam1.y - cam0.y) < 0.5, "and not north/south (%.2f)" % (cam1.y - cam0.y))
	t.check(m.sim.hero_x == hx0 and m.sim.hero_y == hy0, "the hero stands still (%d,%d -> %d,%d)" % [hx0, hy0, m.sim.hero_x, m.sim.hero_y])
	t.check(m._sent_move == Vector2i.ZERO, "no move intent while the camera is free (%s)" % m._sent_move)
	var drawn: Vector2 = m.colony_view.hero_pos + m.colony_view.origin
	t.check(drawn.distance_to(m.render_px) < 1.0, "the hero is drawn where it stands (%s vs %s)" % [drawn, m.render_px])
	t.check(m.command.ui.visible, "the COMMAND card + frame show")
	t.check(m.command.crew_chip != null and not m.command.crew_chip.visible, "citizens off: no CREW chip on the card (lane cit-view)")
	m._input(_key(KEY_D, false))
	_frames(m, 20)
	var cam2 := _cam(m)
	_frames(m, 5)
	t.check(_cam(m).distance_to(cam2) < 0.01, "letting go stops the pan")
	m.queue_free()

func scene_test_command_leave_glides_back_restores_zoom(t) -> void:
	var m = _new_main(t)
	var z0: float = m.zoom
	for how in ["V", "Esc"]:
		_enter(m)
		m._input(_key(KEY_D))
		_frames(m, 30)
		m._input(_key(KEY_D, false))
		_frames(m, 10)
		var away := _cam(m).distance_to(m.render_px)
		t.check(away > 30.0, "%s: the camera was away from the hero (%.1f px)" % [how, away])
		_tap(m, KEY_V if how == "V" else KEY_ESCAPE)
		t.check(not m.command.active, "%s leaves command mode" % how)
		t.check(m.command.steering(), "%s: it glides back (still steering)" % how)
		_frames(m, 6)
		var mid := _cam(m).distance_to(m.render_px)
		t.check(mid < away and mid > 0.5, "%s: half-way back (%.1f of %.1f px)" % [how, mid, away])
		_frames(m, 24)                    # 0.5 s > the 0.4 s glide
		t.check(not m.command.steering(), "%s: the glide is over" % how)
		t.check(_cam(m).distance_to(m.render_px) < 0.5, "%s: the camera is on the hero" % how)
		t.check(absf(m.zoom - z0) < 0.001, "%s: the zoom is back to %.2f (%.3f)" % [how, z0, m.zoom])
		t.check(not m.hud.menu_open(), "%s: no pause menu" % how)
		t.check(not m.command.ui.visible, "%s: the card is gone" % how)
	m.queue_free()

func scene_test_command_wheel_zoom_stays_in_range(t) -> void:
	var m = _new_main(t)
	_enter(m)
	var p := Vector2(44, 20)
	var lo := 9.0
	var hi := 0.0
	for i in 4:
		_wheel(m, false, p)
		for f in 15:
			_frames(m, 1)
			lo = minf(lo, m.zoom)
			hi = maxf(hi, m.zoom)
	t.check(absf(m.zoom - 0.25) < 0.001, "wheel down stops at 0.25x (%.3f)" % m.zoom)
	var w0: Array = m.screen_to_world(p)
	_wheel(m, true, p)
	_frames(m, 15)
	t.check(absf(m.zoom - 0.5) < 0.001, "one wheel step up = the next preset, 0.5x (%.3f)" % m.zoom)
	var w1: Array = m.screen_to_world(p)
	t.check(absf(w1[0] - w0[0]) < 1.5 and absf(w1[1] - w0[1]) < 1.5, "the zoom is anchored at the cursor (%.1f, %.1f px)" % [w1[0] - w0[0], w1[1] - w0[1]])
	for i in 6:
		_wheel(m, true, p)
		for f in 15:
			_frames(m, 1)
			lo = minf(lo, m.zoom)
			hi = maxf(hi, m.zoom)
	t.check(absf(m.zoom - 2.0) < 0.001, "wheel up stops at 2x (%.3f)" % m.zoom)
	t.check(lo >= 0.2499 and hi <= 2.0001, "never outside 0.25..2 in command mode (%.3f..%.3f)" % [lo, hi])
	t.check(m.build_kind == "", "the wheel never picks a building in command mode (hand %s)" % m.build_kind)   # integ4: menu bar (no hotbar)
	m.queue_free()

func scene_test_command_area_tool_marks_open_area(t) -> void:
	var m = _new_main(t)
	_enter(m)
	_tap(m, KEY_Z)
	t.check(m.command.tool == "chop", "Z arms Chop (%s)" % m.command.tool)
	var a_sp := Vector2(8, 10)
	var b_sp := Vector2(56, 50)
	var ta: Vector2i = m.screen_to_tile(a_sp)
	var tb: Vector2i = m.screen_to_tile(b_sp)
	var before: int = _queued(m, "order").size()
	_press(m, MOUSE_BUTTON_LEFT, a_sp)
	m.mouse_override = b_sp
	_frames(m, 1)
	t.check(m.command._area_on, "the drag is open (preview drawn)")
	t.check(not m._left_held, "the press never reaches the hero's hands")
	_release(m, MOUSE_BUTTON_LEFT, b_sp)
	var q := _queued(m, "order")
	t.check(q.size() == before + 1, "one order queued (%d)" % (q.size() - before))
	if q.size() == before + 1:
		var c: Dictionary = q[q.size() - 1]
		t.check(String(c.get("op")) == "area" and String(c.get("kind")) == "chop" and int(c.get("open", 0)) == 1,
			"an open chop area (%s)" % c)
		t.check(int(c.x) == ta.x and int(c.y) == ta.y and int(c.x2) == tb.x and int(c.y2) == tb.y,
			"from the press corner %s to the release corner %s (%s)" % [ta, tb, c])
		t.check((c.ids as Array).is_empty(), "nobody needs to be selected")
	t.check(m.command.tool == "chop", "the tool stays armed for the next area")
	for i in 3:
		m.sim.step()
	var id: int = m.sim.orders.area_at(ta.x, ta.y)
	t.check(id != 0, "the sim made the area")
	if id != 0:
		var ar: Dictionary = m.sim.orders.areas[id]
		t.check(String(ar.kind) == "chop" and int(ar.open) == 1, "kind chop, open (%s %s)" % [ar.kind, ar.open])
		t.check(int(ar.x) == ta.x and int(ar.y) == ta.y and int(ar.w) == tb.x - ta.x + 1 and int(ar.h) == tb.y - ta.y + 1,
			"the dragged rectangle (%d,%d %dx%d)" % [ar.x, ar.y, ar.w, ar.h])
	# Z X F K swap tools, the same key again puts it away; right-click puts it away too.
	_tap(m, KEY_K)
	t.check(m.command.tool == "clear", "K arms Clear all")
	_tap(m, KEY_K)
	t.check(m.command.tool == "", "K again puts it away")
	_tap(m, KEY_F)
	t.check(m.command.tool == "gather", "F arms Gather (%s)" % m.command.tool)
	_tap(m, KEY_X)
	t.check(m.command.tool == "mine", "X swaps to Mine (%s)" % m.command.tool)
	_press(m, MOUSE_BUTTON_RIGHT, Vector2(30, 30))
	t.check(m.command.tool == "", "right-click puts the tool away")
	t.check(not m._right_held, "the right press never reaches the hero's hands")
	_release(m, MOUSE_BUTTON_RIGHT, Vector2(30, 30))
	m.queue_free()

func scene_test_command_mouse_never_reaches_hero(t) -> void:
	var m = _new_main(t)
	_enter(m)
	var hand0: String = m.build_kind   # integ4: menu bar (no hotbar)
	var p := _open_point(m)
	_press(m, MOUSE_BUTTON_LEFT, p)
	t.check(not m._left_held and m._left_mode == "", "a left press on the ground never swings / breaks (%s)" % m._left_mode)
	var c0 := _cam(m)
	m.mouse_override = p + Vector2(-20, 0)
	_frames(m, 1)
	var moved: float = _cam(m).x - c0.x
	t.check(absf(moved - 20.0 / m.zoom) < 1.0, "left drag on open ground pans with the cursor (%.1f px, want %.1f)" % [moved, 20.0 / m.zoom])
	_release(m, MOUSE_BUTTON_LEFT, p + Vector2(-20, 0))
	t.check(m.command._drag == 0, "the release ends the pan")
	var c1 := _cam(m)
	_press(m, MOUSE_BUTTON_MIDDLE, Vector2(30, 30))
	m.mouse_override = Vector2(30, 40)
	_frames(m, 1)
	t.check(absf((c1.y - _cam(m).y) - 10.0 / m.zoom) < 1.0, "middle drag pans too (%.1f px)" % (c1.y - _cam(m).y))
	_release(m, MOUSE_BUTTON_MIDDLE, Vector2(30, 40))
	t.check(m.build_kind == hand0, "no click / wheel / drag picked a building")
	# The map open over command mode: no tool keys there, and C still centres the map.
	m.open_map()
	m.map_view.center_on(10.0, 10.0)
	_tap(m, KEY_Z)
	_tap(m, KEY_C)
	t.check(m.command.tool == "", "no tool key acts on the map (%s)" % m.command.tool)
	var home: Vector2 = Vector2(m.sim.colony.home.x + 0.5, m.sim.colony.home.y + 0.5)
	var mc := Vector2(m.map_view.mcx, m.map_view.mcy)
	t.check(mc.distance_to(home) < 2.0, "C centres the map on home (%s vs %s)" % [mc, home])
	m.close_map()
	_tap(m, KEY_V)
	_frames(m, 30)
	_tap(m, KEY_X)
	t.check(not m.command.active and m.command.tool == "", "after leaving, X is no tool key")
	m.queue_free()

func scene_test_command_esc_order(t) -> void:
	var m = _new_main(t)
	_enter(m)
	_tap(m, KEY_X)
	_press(m, MOUSE_BUTTON_LEFT, Vector2(10, 10))
	m.mouse_override = Vector2(40, 40)
	_frames(m, 1)
	var before: int = _queued(m, "order").size()
	_tap(m, KEY_ESCAPE)
	t.check(m.command.active and m.command.tool == "mine" and not m.command._area_on, "first Esc drops the drag, keeps the tool and the mode")
	_release(m, MOUSE_BUTTON_LEFT, Vector2(40, 40))
	t.check(_queued(m, "order").size() == before, "a dropped drag marks nothing")
	_tap(m, KEY_ESCAPE)
	t.check(m.command.active and m.command.tool == "", "second Esc puts the tool away, still in command mode")
	_tap(m, KEY_ESCAPE)
	t.check(not m.command.active, "third Esc leaves")
	t.check(not m.hud.menu_open(), "leaving is not the pause menu")
	_frames(m, 30)
	_tap(m, KEY_ESCAPE)
	t.check(m.hud.menu_open(), "out of command mode Esc is the pause menu again")
	m.close_menu()
	m.queue_free()

func scene_test_command_new_game_drops_mode(t) -> void:
	var m = _new_main(t)
	var z0: float = m.zoom
	_enter(m)
	m._input(_key(KEY_D))
	_frames(m, 20)
	m._input(_key(KEY_D, false))
	_tap(m, KEY_F)
	var s2 = Sim.new()
	s2.new_game(SCENE_SEED + 1)
	m._attach(s2)
	_frames(m, 1)
	t.check(not m.command.active and not m.command.steering(), "a new game drops command mode at once")
	t.check(m.command.tool == "", "and the tool")
	t.check(absf(m.zoom - z0) < 0.001, "the player's zoom is back (%.3f)" % m.zoom)
	t.check(_cam(m).distance_to(m.render_px) < 0.5, "the camera is on the new hero")
	t.check(not m.command.ui.visible, "the card is gone")
	_enter(m)
	m.title.visible = true                # quit to title
	_frames(m, 1)
	t.check(not m.command.active and not m.command.steering(), "the title screen drops it too")
	m.title.visible = false
	m.queue_free()
