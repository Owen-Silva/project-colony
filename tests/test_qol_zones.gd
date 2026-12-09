extends RefCounted
## Lane qol-zones (2026-12-08; DESIGN "Work zones": "remove zoned areas where you wanted people to work"): command
## mode's erase tool (C: drag = every area the box touches, click = the area under the cursor) and Delete /
## Backspace on the area whose right-click menu is open. Every removal is one Orders.cmd_edit "area_remove".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Orders = preload("res://sim/orders.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const AreaStyle = preload("res://game/area_style.gd")
const T = Defs.Terrain

const SEED := 4242
const DT := 1.0 / 60.0

# --- helpers ---------------------------------------------------------------------------------------------

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

static func _mouse(button: MouseButton, pressed: bool, at: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _press(m, button: MouseButton, at: Vector2) -> void:
	m.mouse_override = at
	m._input(_mouse(button, true, at))
	m._unhandled_input(_mouse(button, true, at))

func _release(m, button: MouseButton, at: Vector2) -> void:
	m.mouse_override = at
	var rel := _mouse(button, false, at)
	m.selection._input(rel)
	if m.command.is_processing_input():
		m.command._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

func _frames(m, n: int) -> void:
	for i in n:
		m._process(DT)
		m.selection._process(DT)

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "qol_zones_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SEED)
	m._attach(s)
	_frames(m, 1)
	return m

## Queued area_remove ids (in queue order).
static func _removes(s) -> Array:
	var out: Array = []
	for c in s._queue:
		if c.get("type") == "order" and String(c.get("op", "")) == "area_remove":
			out.append(int(c.area))
	return out

## Forest (or rock) in a w x h block at `at` (building tiles kept), then an open area of `kind` over it, made by the
## sim; returns its id (0 = refused).
static func _make_area(s, kind: String, at: Vector2i, w: int, h: int, tile: int) -> int:
	for dy in h:
		for dx in w:
			var x := posmod(at.x + dx, Defs.WORLD_W)
			if not s.world.blocked.has(Defs.tkey(x, at.y + dy)):
				s.world.set_tile(x, at.y + dy, tile)
	var before: Dictionary = s.orders.areas.duplicate()
	s.enqueue(Orders.cmd_area(s.tick, kind, at.x, at.y, posmod(at.x + w - 1, Defs.WORLD_W), at.y + h - 1))
	for i in 3:
		s.step()
	var id := 0
	for a in s.orders.areas:
		if not before.has(a):
			id = maxi(id, int(a))
	return id

## Lists exactly these areas (and no others) by id, sorted.
static func _ids(s) -> Array:
	var out: Array = []
	for id in s.orders.areas:
		out.append(int(id))
	out.sort()
	return out

# --- 1. the rect query (pure) ---------------------------------------------------------------------------------

func test_qol_zones_areas_touching(t) -> void:
	var o = Orders.new()
	var W := Defs.WORLD_W
	o.areas[1] = {"id": 1, "x": 100, "y": 50, "w": 4, "h": 3}
	o.areas[2] = {"id": 2, "x": 110, "y": 50, "w": 2, "h": 2}
	o.areas[3] = {"id": 3, "x": W - 2, "y": 60, "w": 5, "h": 2}    # over the seam: W-2 .. 2
	o.areas[4] = {"id": 4, "x": 100, "y": 70, "w": 3, "h": 3}
	t.check(o.areas_touching(100, 50, 1, 1) == [1], "a 1x1 on the corner tile: %s" % [o.areas_touching(100, 50, 1, 1)])
	t.check(o.areas_touching(103, 52, 1, 1) == [1], "the far corner tile counts: %s" % [o.areas_touching(103, 52, 1, 1)])
	t.check(o.areas_touching(104, 50, 6, 10).is_empty(), "the gap between 1 and 2 touches nothing: %s" % [o.areas_touching(104, 50, 6, 10)])
	t.check(o.areas_touching(102, 49, 9, 2) == [1, 2], "a strip over both: %s" % [o.areas_touching(102, 49, 9, 2)])
	t.check(o.areas_touching(100, 53, 20, 17).is_empty(), "rows between 1 and 4 touch nothing: %s" % [o.areas_touching(100, 53, 20, 17)])
	t.check(o.areas_touching(1, 61, 3, 1) == [3], "the seam area from its east end: %s" % [o.areas_touching(1, 61, 3, 1)])
	t.check(o.areas_touching(W - 5, 60, 4, 1) == [3], "the seam area from its west end: %s" % [o.areas_touching(W - 5, 60, 4, 1)])
	t.check(o.areas_touching(-3, 60, 2, 1) == [3], "a negative x0 (a drag west over the seam): %s" % [o.areas_touching(-3, 60, 2, 1)])
	t.check(o.areas_touching(3, 60, 4, 2).is_empty(), "just east of the seam area: %s" % [o.areas_touching(3, 60, 4, 2)])
	t.check(o.areas_touching(90, 40, 64, 64) == [1, 2, 4], "a big box: %s" % [o.areas_touching(90, 40, 64, 64)])

# --- 2. erase in the sim: exact areas, save / load, replay (pure) ----------------------------------------------

## One scripted game: three areas, then the erase tool's commands for a box over the first two (ticks fixed), then
## `extra` more ticks. Returns [sim, removed ids, save json taken right after the removal].
func _erase_game(extra: int) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var h: Vector2i = s.hero_tile()
	var a := _make_area(s, "chop", Vector2i(h.x + 3, h.y - 6), 3, 3, T.FOREST)
	var b := _make_area(s, "chop", Vector2i(h.x + 7, h.y - 6), 2, 2, T.FOREST)
	var c := _make_area(s, "chop", Vector2i(h.x + 3, h.y + 4), 3, 2, T.FOREST)
	for i in 30:
		s.step()
	# The erase box: from a's middle to b's top-left tile (never c's rows).
	var ids: Array = s.orders.areas_touching(h.x + 4, h.y - 5, 4, 1)
	for id in ids:
		s.enqueue(Orders.cmd_edit(s.tick, "area_remove", id))
	s.step()
	var json := SaveSystem.to_json(s, 1)
	for i in extra:
		s.step()
	return [s, ids, json, [a, b, c]]

func test_qol_zones_erase_sim_save_replay(t) -> void:
	var g := _erase_game(0)
	var s = g[0]
	var ids: Array = g[1]
	var abc: Array = g[3]
	t.check(int(abc[0]) != 0 and int(abc[1]) != 0 and int(abc[2]) != 0, "setup: three areas made %s" % [abc])
	t.check(ids == [int(abc[0]), int(abc[1])], "the box touches a and b only: %s (areas %s)" % [ids, abc])
	t.check(_ids(s) == [int(abc[2])], "only c is left: %s" % [_ids(s)])
	var busy := 0
	for a in s.colony.agents:
		var ar := int(a.task.get("ar", 0))
		if ar == int(abc[0]) or ar == int(abc[1]):
			busy += 1
	t.check(busy == 0, "%d colonists still on an erased area" % busy)
	# Save / load: the erased areas stay gone, the hash matches, and the two copies stay equal.
	var l = Sim.new()
	var err := SaveSystem.from_json(String(g[2]), l)
	t.check(err == "", "load error: %s" % err)
	t.check(_ids(l) == [int(abc[2])], "loaded game lists %s" % [_ids(l)])
	t.check(l.state_hash() == s.state_hash(), "hash after load differs")
	for i in 200:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "loaded copy diverged after 200 ticks")
	t.check(not l.orders.areas.has(int(abc[0])) and not l.orders.areas.has(int(abc[1])), "an erased area came back after load")
	# Replay: the same script from the seed lands on the same state.
	var r := _erase_game(200)
	t.check(r[0].tick == s.tick, "replay tick %d vs %d" % [r[0].tick, s.tick])
	t.check(r[0].state_hash() == s.state_hash(), "replay hash differs")

# --- 3. command mode: erase drag, erase click, Delete / Backspace on the menu's area (scene) ---------------------

func scene_test_qol_zones_erase_tool_and_delete(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	var cm = m.command
	_tap(m, KEY_V)
	_frames(m, 30)
	t.check(cm.active, "V entered command mode")
	# Zoom out to 0.25 (8 screen px a tile: the 64 px headless view shows 8 tiles).
	for i in 3:
		m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2(32, 32)))
	_frames(m, 30)
	t.check(absf(m.zoom - 0.25) < 0.001, "zoomed out to 0.25 (%s)" % m.zoom)
	# C arms / disarms the erase tool; Esc puts it away.
	_tap(m, KEY_C)
	t.check(cm.tool == AreaStyle.ERASE, "C arms Erase (%s)" % cm.tool)
	t.check(cm.buttons.has(AreaStyle.ERASE) and cm.buttons[AreaStyle.ERASE].button_pressed, "the Erase button is held down")
	_tap(m, KEY_C)
	t.check(cm.tool == "", "C again puts it away (%s)" % cm.tool)
	_tap(m, KEY_C)
	_tap(m, KEY_ESCAPE)
	t.check(cm.tool == "" and cm.active, "Esc puts the erase tool away, mode stays (%s)" % cm.tool)
	# Areas: a (top-left of the view), b (bottom-right of it), c (off screen), d (bottom-left of it).
	var t0: Vector2i = m.screen_to_tile(Vector2(4, 4))
	var a := _make_area(s, "chop", t0, 2, 2, T.FOREST)
	var b := _make_area(s, "chop", Vector2i(t0.x + 5, t0.y + 5), 2, 2, T.FOREST)
	var c := _make_area(s, "chop", Vector2i(t0.x + 20, t0.y), 2, 2, T.FOREST)
	var d := _make_area(s, "mine", Vector2i(t0.x, t0.y + 5), 2, 2, T.ROCK)
	_frames(m, 2)
	t.check(a != 0 and b != 0 and c != 0 and d != 0, "setup: four areas %s" % [[a, b, c, d]])
	if a == 0 or b == 0 or c == 0 or d == 0:
		cm.leave(true)
		m.queue_free()
		return
	# 1. Erase drag over a only (tiles t0 .. t0+2): exactly a goes.
	_tap(m, KEY_C)
	var p0 := Vector2(4, 4)
	var p1 := Vector2(20, 20)
	t.check(m.screen_to_tile(p1) == Vector2i(t0.x + 2, t0.y + 2), "setup: the drag ends 2 tiles in (%s vs %s)" % [m.screen_to_tile(p1), t0])
	_press(m, MOUSE_BUTTON_LEFT, p0)
	m.mouse_override = p1
	_frames(m, 1)
	t.check(cm._area_on, "the erase drag is open")
	t.check(cm._erase_targets(cm._area_from, cm._area_to, cm._area_sp) == [a], "the preview marks a only: %s" % [cm._erase_targets(cm._area_from, cm._area_to, cm._area_sp)])
	_release(m, MOUSE_BUTTON_LEFT, p1)
	t.check(_removes(s) == [a], "the drag queued area_remove for a only: %s" % [_removes(s)])
	var made := 0
	for q in s._queue:
		if q.get("type") == "order" and String(q.get("op", "")) == "area":
			made += 1
	t.check(made == 0, "the erase drag queued %d new areas" % made)
	t.check(cm.tool == AreaStyle.ERASE, "the erase tool stays armed")
	for i in 2:
		s.step()
	t.check(_ids(s) == [b, c, d], "after the drag: %s (want %s)" % [_ids(s), [b, c, d]])
	# 2. Erase click on b's body: b only (the area under the cursor, as the right-click menu picks it).
	var bp: Vector2 = m.tile_to_screen(Vector2i(t0.x + 6, t0.y + 6))
	var under: int = sel.area_hit(bp, true)
	t.check(under == b, "setup: b is under %s (%d)" % [bp, under])
	_press(m, MOUSE_BUTTON_LEFT, bp)
	_frames(m, 1)
	_release(m, MOUSE_BUTTON_LEFT, bp)
	t.check(_removes(s) == [under], "the click queued area_remove for the area under it only: %s" % [_removes(s)])
	for i in 2:
		s.step()
	t.check(_ids(s) == [c, d], "after the click: %s (want %s)" % [_ids(s), [c, d]])
	# A click with nothing under it removes nothing.
	var empty := Vector2(m.tile_to_screen(Vector2i(t0.x + 3, t0.y + 1)))
	if sel.area_hit(empty, true) == 0:
		_press(m, MOUSE_BUTTON_LEFT, empty)
		_release(m, MOUSE_BUTTON_LEFT, empty)
		t.check(_removes(s).is_empty(), "a click on bare ground queued %s" % [_removes(s)])
	# 3. Delete with no menu open: nothing. Right-click d (tool away first) = its menu = selected; Delete removes it.
	_tap(m, KEY_C)
	t.check(cm.tool == "", "tool away for the menu")
	_tap(m, KEY_DELETE)
	t.check(_removes(s).is_empty(), "Delete with no area selected queued %s" % [_removes(s)])
	var dp: Vector2 = m.tile_to_screen(Vector2i(t0.x + 1, t0.y + 6))
	_press(m, MOUSE_BUTTON_RIGHT, dp)
	_release(m, MOUSE_BUTTON_RIGHT, dp)
	_frames(m, 1)
	var picked: int = sel._menu_area
	t.check(sel.menu_open() and picked == d, "right-click opened d's menu (open %s, area %d, d %d)" % [sel.menu_open(), picked, d])
	sel.menu._input(_key(KEY_DELETE))
	t.check(_removes(s) == [picked], "Delete queued area_remove for the selected area: %s" % [_removes(s)])
	t.check(not sel.menu_open(), "the menu shut after Delete")
	for i in 2:
		s.step()
	t.check(_ids(s) == [c], "after Delete: %s (want %s)" % [_ids(s), [c]])
	# 4. Backspace does the same (menu opened from code: c is off screen); leaving the mode keeps it working.
	cm.leave(true)
	sel._open_menu(c, Vector2(32, 32))
	t.check(sel.menu_open() and sel._menu_area == c, "c's menu open")
	sel.menu._input(_key(KEY_BACKSPACE))
	t.check(_removes(s) == [c], "Backspace queued area_remove for c: %s" % [_removes(s)])
	for i in 2:
		s.step()
	t.check(s.orders.areas.is_empty(), "every area gone: %s" % [_ids(s)])
	m.queue_free()
