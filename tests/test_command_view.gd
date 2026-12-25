extends RefCounted
## Command mode, the view side (lane command-areas, 2026-12-05): the work-area overlay (one canvas item per area,
## redrawn only when its own look changes; the sliced recount; the remaining-tile mask), the right-click area menu
## (ui/area_menu.gd) and the selection layer's input in and out of command mode (game/selection_layer.gd).
## Scene tests: a real main (as tests/test_orders.gd builds it) with synthetic events; main.mouse_override = cursor.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Orders = preload("res://sim/orders.gd")
const SelectionPanel = preload("res://ui/selection_panel.gd")
const SelectionLayer = preload("res://game/selection_layer.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const T = Defs.Terrain
const SCENE_SEED := 4242

# --- helpers (as tests/test_orders.gd) -------------------------------------------------------------------

static func _mouse(button: MouseButton, pressed: bool, at: Vector2, shift := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	e.shift_pressed = shift
	return e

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

func _click(m, button: MouseButton, at: Vector2, shift := false, release_at = null) -> void:
	m._unhandled_input(_mouse(button, true, at, shift))
	var rel := _mouse(button, false, at if release_at == null else release_at, shift)
	m.selection._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "command_view_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	m._attach(s)
	m._process(0.016)
	m.selection._process(0.016)
	return m

## Queued order commands with this op.
func _ops(m, op: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == "order" and String(c.get("op", "")) == op:
			out.append(c)
	return out

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## Fills a w x h block (top-left `at`) with `tile` (no building tiles) and marks it as an open area of `kind`.
## `paused`: paused in the same tick it is made (no free worker ever takes a tile: its look stays still).
## Returns the new area id (0 = none).
func _make_area(m, kind: String, at: Vector2i, w: int, h: int, tile: int, paused := false) -> int:
	var s = m.sim
	for dy in h:
		for dx in w:
			var x := posmod(at.x + dx, Defs.WORLD_W)
			if not s.world.blocked.has(Defs.tkey(x, at.y + dy)):
				s.world.set_tile(x, at.y + dy, tile)
	var before: Dictionary = s.orders.areas.duplicate()
	s.enqueue(Orders.cmd_area(s.tick, kind, at.x, at.y, at.x + w - 1, at.y + h - 1))
	if paused:
		s.enqueue(Orders.cmd_edit(s.tick, "area_pause", s.orders.next_area, 1))
	for i in 3:
		s.step()
	var id := 0
	for a in s.orders.areas:
		if not before.has(a):
			id = maxi(id, int(a))
	m.selection._process(0.016)
	m.selection._process(0.016)                  # (a new view is placed on screen, then counted)
	return id

## Screen point on an area's label (its icon end, just above the area's top-left tile at any zoom).
func _label_point(m, id: int) -> Vector2:
	var v = m.selection._views.get(id)
	if v == null:
		return Vector2.INF
	return m.selection._to_screen(v.position + Vector2(v.tag_rect.position.x + 6.0, v.tag_rect.end.y - 1.0 + v.t_dy))

## The first spot no area body or label covers.
func _clear_spot(m, spots: Array):
	for q in spots:
		if m.selection.area_hit(m.tile_to_screen(q), true) == 0 and m.sim.orders.area_at(q.x, q.y) == 0 \
				and not Defs.GATHER.has(m.sim.world.tile(q.x, q.y)):
			return q
	return null

## Free campfire spots near the hero (open ground, no building, nothing gatherable), nearest rings first.
func _fire_spots(m) -> Array:
	var out: Array = []
	var h: Vector2i = m.sim.hero_tile()
	for r in range(2, 7):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if m.sim.placement_error("campfire", p.x, p.y) == "" and m.building_at(p) == 0 \
						and not Defs.GATHER.has(m.sim.world.tile(p.x, p.y)):
					out.append(p)
	return out

## What the area really has left: listed tiles that still fit its kind (each tile once).
static func _truth(s, id: int) -> int:
	var ar: Dictionary = s.orders.areas[id]
	var seen := {}
	for tk in ar.left:
		if Orders.fits(s.colony, tk, String(ar.kind)):
			seen[tk] = true
	return seen.size()

## Runs the layer until area `id` has published a count (frames of dt), at most n frames.
func _settle(sel, dt: float, n := 60) -> void:
	for i in n:
		sel._process(dt)

# --- 1. menu from the label (outside command mode) + every menu command --------------------------------------

func scene_test_command_view_label_menu_and_commands(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	m.set_hand("campfire")   # integ4: menu bar (3 = Map; the old hotbar slot 3 held the campfire)
	t.check(m.build_kind == "campfire", "slot 3 is %s (test setup)" % m.build_kind)
	var spots := _fire_spots(m)
	t.check(not spots.is_empty(), "no campfire spot near the hero (test setup)")
	if spots.is_empty():
		m.queue_free()
		return
	var p: Vector2i = spots[0]
	m._set_zoom(0.25)                         # the 64 x 64 headless viewport sees 8 x 8 tiles: the area is on screen
	# The area starts one row under p: its label sits over p, a spot where a right-click would place a campfire.
	var id := _make_area(m, "chop", Vector2i(p.x, p.y + 1), 4, 3, T.FOREST)
	t.check(id != 0 and s.orders.areas.has(id), "the chop area was not made (test setup)")
	if id == 0:
		m.queue_free()
		return
	t.check(sel._views[id].shown and sel._views[id].count >= 0, "the area is not on screen / not counted (test setup)")
	var lp := _label_point(m, id)
	t.check(lp != Vector2.INF and m.screen_to_tile(lp) == p, "label point %s is on tile %s, want %s (test setup)" % [lp, m.screen_to_tile(lp) if lp != Vector2.INF else null, p])
	t.check(sel.area_hit(lp, false) == id, "area_hit(label) = %d, want %d" % [sel.area_hit(lp, false), id])
	m.mouse_override = lp
	m._process(0.0)
	t.check(sel.selected.is_empty(), "somebody is selected (test setup)")
	_click(m, MOUSE_BUTTON_RIGHT, lp)
	t.check(sel.menu_open() and sel._menu_area == id, "right-click on the label (nobody selected) did not open the menu")
	# Above every HUD layer (survival / colony HUD, selection panel), under the pause menu, and on screen.
	var hud_top := -1000
	var pause_layer := 1000
	for n in m.find_children("*", "CanvasLayer", true, false):
		var sp: String = n.get_script().resource_path if n.get_script() != null else ""
		if sp.ends_with("survival_hud.gd") or sp.ends_with("colony_hud.gd") or sp.ends_with("selection_panel.gd"):
			hud_top = maxi(hud_top, n.layer)
		elif sp.ends_with("ui/hud.gd"):
			pause_layer = n.layer
	t.check(hud_top >= 5 and pause_layer < 1000, "HUD layers not found: %d, pause %d (test setup)" % [hud_top, pause_layer])
	t.check(sel.menu.layer > hud_top and sel.menu.layer < pause_layer, "menu layer %d: want above the HUDs (%d) and under the pause menu (%d)" % [sel.menu.layer, hud_top, pause_layer])
	var vr: Rect2 = sel.menu.root.get_viewport_rect()
	t.check(vr.encloses(sel.menu.card.get_global_rect()) or sel.menu.card.size.x > vr.size.x or sel.menu.card.size.y > vr.size.y, "menu card %s is off screen %s" % [sel.menu.card.get_global_rect(), vr])
	t.check(_queued(m, "place").is_empty(), "right-click on the label also placed a building")
	t.check(_queued(m, "order").is_empty(), "right-click on the label sent an order")
	t.check(sel.hides_ghost(), "the placement ghost shows while the menu is open")
	var menu = sel.menu
	sel._process(0.2)
	t.check(menu.title.text == "Chop area" and menu.info.text.begins_with("%d left" % _truth(s, id)), "menu header '%s' / '%s', want Chop area / %d left" % [menu.title.text, menu.info.text, _truth(s, id)])
	t.check(not menu.note.visible, "an open area says 'selected people only'")
	t.check(menu.prio_box.visible, "no Priority row on an open area")
	t.check(menu.kind_buttons["chop"].button_pressed and not menu.kind_buttons["mine"].button_pressed, "the current kind is not the marked one")
	# Assign selected: off with nobody selected.
	t.check(menu.assign_button.disabled, "Assign selected is on with nobody selected")
	# Pause -> area_pause 1, the menu shuts; after a step the area is paused and the menu offers Resume.
	menu.pause_button.pressed.emit()
	var ops := _ops(m, "area_pause")
	t.check(ops.size() == 1 and int(ops[0].area) == id and int(ops[0].v) == 1, "Pause sent %s" % [ops])
	t.check(not sel.menu_open(), "Pause did not shut the menu")
	s.step()
	t.check(int(s.orders.areas[id].paused) == 1, "the area is not paused after the step")
	_click(m, MOUSE_BUTTON_RIGHT, lp)
	sel._process(0.2)
	t.check(sel.menu_open() and menu.pause_button.text == "Resume", "paused area: menu %s, button '%s'" % [sel.menu_open(), menu.pause_button.text])
	t.check(menu.info.text.find("paused") >= 0, "the header does not say paused: '%s'" % menu.info.text)
	menu.pause_button.pressed.emit()
	ops = _ops(m, "area_pause")
	t.check(ops.size() == 1 and int(ops[0].area) == id and int(ops[0].v) == 0, "Resume sent %s" % [ops])
	s.step()
	t.check(int(s.orders.areas[id].paused) == 0, "the area did not resume")
	# Change type: area_kind "mine", the menu stays open and marks Mine once applied (the rect holds rock too).
	var a0: Dictionary = s.orders.areas[id]
	for dx in 4:
		var x := posmod(int(a0.x) + dx, Defs.WORLD_W)
		if not s.world.blocked.has(Defs.tkey(x, int(a0.y) + 2)):
			s.world.set_tile(x, int(a0.y) + 2, T.ROCK)
	_click(m, MOUSE_BUTTON_RIGHT, lp)
	t.check(sel.menu_open(), "the menu did not reopen")
	menu.kind_buttons["mine"].pressed.emit()
	ops = _ops(m, "area_kind")
	t.check(ops.size() == 1 and int(ops[0].area) == id and String(ops[0].v) == "mine", "Change type sent %s" % [ops])
	t.check(sel.menu_open(), "Change type shut the menu")
	s.step()
	sel._process(0.2)
	t.check(String(s.orders.areas[id].kind) == "mine", "the area is %s after Change type" % s.orders.areas[id].kind)
	t.check(menu.kind_buttons["mine"].button_pressed and not menu.kind_buttons["chop"].button_pressed and menu.title.text == "Mine area", "the menu does not show the new kind")
	# Priority High: area_prio 2, stays open.
	menu.prio_buttons[2].pressed.emit()
	ops = _ops(m, "area_prio")
	t.check(ops.size() == 1 and int(ops[0].area) == id and int(ops[0].v) == 2, "Priority High sent %s" % [ops])
	t.check(sel.menu_open(), "Priority shut the menu")
	s.step()
	sel._process(0.2)
	t.check(int(s.orders.areas[id].prio) == 2 and menu.prio_buttons[2].button_pressed, "priority not 2 / not marked")
	# Assign selected: with two people selected it is on, says 2 and sends their ids.
	var picked: Array = []
	for a in s.colony.agents:
		if picked.size() < 2 and not a.inside:
			picked.append(int(a.id))
			sel.selected[int(a.id)] = true
	sel._process(0.2)
	t.check(not menu.assign_button.disabled and menu.assign_button.text == "Assign selected (2)", "Assign: disabled %s, '%s'" % [menu.assign_button.disabled, menu.assign_button.text])
	var want: Array = sel.ids()
	menu.assign_button.pressed.emit()
	ops = _ops(m, "area_assign")
	t.check(ops.size() == 1 and int(ops[0].area) == id and ops[0].ids == want and want.size() == 2, "Assign sent %s, want ids %s" % [ops, want])
	t.check(not sel.menu_open(), "Assign did not shut the menu")
	sel.clear()
	# Remove: area_remove; after a step the area is gone, its view too, and the menu is shut.
	_click(m, MOUSE_BUTTON_RIGHT, lp)
	t.check(sel.menu_open(), "the menu did not reopen for Remove")
	menu.remove_button.pressed.emit()
	ops = _ops(m, "area_remove")
	t.check(ops.size() == 1 and int(ops[0].area) == id, "Remove sent %s" % [ops])
	s.step()
	sel._process(0.016)
	t.check(not s.orders.areas.has(id), "the area is still there after Remove + a step")
	t.check(not sel.menu_open() and sel._menu_area == 0, "the menu is still open after the area went")
	t.check(not sel._views.has(id), "the area's view outlived it")
	# Esc shuts an open menu before anything else (no pause menu, selection untouched).
	var id2 := _make_area(m, "chop", Vector2i(p.x, p.y + 1), 4, 3, T.FOREST)
	var lp2 := _label_point(m, id2)
	_click(m, MOUSE_BUTTON_RIGHT, lp2)
	t.check(sel.menu_open(), "no menu on the second area")
	_tap(m, KEY_ESCAPE)
	t.check(not sel.menu_open() and not m.hud.menu_open(), "Esc: area menu %s, pause menu %s" % [sel.menu_open(), m.hud.menu_open()])
	# The area vanishing shuts the menu by itself.
	_click(m, MOUSE_BUTTON_RIGHT, lp2)
	s.enqueue(Orders.cmd_edit(s.tick, "area_remove", id2))
	s.step()
	sel._process(0.016)
	t.check(not sel.menu_open(), "the menu stayed open after its area was removed elsewhere")
	m.queue_free()

# --- 2. right-click with a selection is unchanged (outside command mode) ---------------------------------------

func scene_test_command_view_selection_orders_unchanged(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	var spots := _fire_spots(m)
	t.check(spots.size() >= 2, "fewer than 2 open spots (test setup)")
	if spots.size() < 2:
		m.queue_free()
		return
	var p: Vector2i = spots[0]
	var id := _make_area(m, "chop", Vector2i(p.x, p.y + 1), 3, 3, T.FOREST)
	var a: Dictionary = s.colony.agents[0]
	sel.selected[int(a.id)] = true
	var ids: Array = sel.ids()
	# On the area's BODY (not its label): an order, as before (only command mode opens the menu from the body).
	var body: Vector2 = m.tile_to_screen(Vector2i(posmod(p.x + 1, Defs.WORLD_W), p.y + 2))
	t.check(sel.area_hit(body, true) == id and sel.area_hit(body, false) == 0, "body hit test (test setup)")
	m.mouse_override = body
	_click(m, MOUSE_BUTTON_RIGHT, body)
	var orders := _queued(m, "order")
	t.check(orders.size() == 1 and orders[0].op == "target" and orders[0].ids == ids, "right-click on an area body with a selection: %s" % [orders])
	t.check(not sel.menu_open(), "right-click on an area body outside command mode opened the menu")
	# Right drag on open ground: the selection's own area (Commands.order "area"), as before.
	var qq = _clear_spot(m, spots)
	t.check(qq != null, "no open spot clear of the area (test setup)")
	if qq == null:
		m.queue_free()
		return
	var q: Vector2i = qq
	var q2 := Vector2i(posmod(q.x + 2, Defs.WORLD_W), q.y + 1)
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.tile_to_screen(q)))
	m.mouse_override = m.tile_to_screen(q2)
	sel._process(0.0)
	var rel := _mouse(MOUSE_BUTTON_RIGHT, false, m.mouse_override)
	sel._input(rel)
	m._input(rel)
	m._unhandled_input(rel)
	orders = _queued(m, "order")
	t.check(orders.size() == 2 and orders[1].op == "area" and int(orders[1].x) == q.x and int(orders[1].y) == q.y \
			and int(orders[1].x2) == q2.x and int(orders[1].y2) == q2.y, "right drag with a selection: %s" % [orders.back() if not orders.is_empty() else null])
	# The panel's hints: normal outside command mode.
	sel._process(0.3)
	t.check(sel.panel.hint.text == SelectionPanel.HINT, "panel hint outside command mode: '%s'" % sel.panel.hint.text)
	m.queue_free()

# --- 3. command mode input ---------------------------------------------------------------------------------------

func scene_test_command_view_command_mode_input(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	var cm = m.get("command")
	t.check(cm != null, "main.command missing (lane command-cam not merged?)")
	if cm == null:
		m.queue_free()
		return
	cm.active = true
	t.check(sel.in_command() and sel.hides_ghost(), "in_command / hides_ghost with command mode on")
	var spots := _fire_spots(m)
	var p: Vector2i = spots[0]
	var id := _make_area(m, "mine", Vector2i(p.x, p.y + 1), 3, 3, T.ROCK)
	# Right press on the area's body, nobody selected: the menu.
	var body: Vector2 = m.tile_to_screen(Vector2i(posmod(p.x + 1, Defs.WORLD_W), p.y + 2))
	t.check(sel.handle_input(_mouse(MOUSE_BUTTON_RIGHT, true, body)), "right press on an area body not taken in command mode")
	t.check(sel.menu_open() and sel._menu_area == id, "command mode: right press on an area body did not open its menu")
	t.check(sel.close_menu() and not sel.close_menu(), "close_menu: true once, then false")
	# Right press on open ground with nobody selected: swallowed, nothing sent.
	var gq = _clear_spot(m, spots)
	t.check(gq != null, "no open spot clear of the area (test setup)")
	if gq == null:
		cm.active = false
		m.queue_free()
		return
	var ground: Vector2 = m.tile_to_screen(gq)
	t.check(sel.handle_input(_mouse(MOUSE_BUTTON_RIGHT, true, ground)), "command mode: right press on ground (nobody selected) not swallowed")
	sel.handle_input(_mouse(MOUSE_BUTTON_RIGHT, false, ground))
	t.check(_queued(m, "order").is_empty() and _queued(m, "place").is_empty() and not sel.menu_open(), "command mode: a bare right-click did something")
	# A plain left press on ground is command mode's (pan): false.
	t.check(not sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, true, ground)), "command mode: left press on ground was taken (no pan)")
	sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, false, ground))
	# Left on a colonist selects it whatever the hero's reach.
	var who := 0
	var at := Vector2.INF
	for a in s.colony.agents:
		if a.inside:
			continue
		var bp: Vector2 = sel._to_screen(m.colony_view._lerp_pos(a)) + Vector2(0, -8.0 * m.zoom)
		if sel.colonist_at(bp) == int(a.id):
			who = int(a.id)
			at = bp
			break
	t.check(who != 0, "no clickable colonist (test setup)")
	if who != 0:
		t.check(sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, true, at)) and sel.selected.has(who), "command mode: left on a colonist did not select")
		sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, false, at))
		sel._process(0.3)
		t.check(sel.panel.hint.text == SelectionPanel.HINT_COMMAND, "panel hint in command mode: '%s'" % sel.panel.hint.text)
		# With a selection, right on open ground = an order as outside.
		sel.handle_input(_mouse(MOUSE_BUTTON_RIGHT, true, ground))
		sel.handle_input(_mouse(MOUSE_BUTTON_RIGHT, false, ground))
		var o := _queued(m, "order")
		t.check(o.size() == 1 and o[0].op == "target", "command mode: right-click with a selection sent %s" % [o])
		sel.clear()
	# Shift+left elsewhere: a box (always allowed), release = select everyone inside.
	var r0 := Vector2(-4000, -4000)
	var r1 := Vector2(4000, 4000)
	t.check(sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, true, r0, true)), "command mode: Shift+left press was not taken")
	sel.handle_input(_mouse(MOUSE_BUTTON_LEFT, false, r1, true))
	var outside := 0
	for a in s.colony.agents:
		if not a.inside:
			outside += 1
	t.check(sel.selected.size() == outside and outside > 0, "command mode box selected %d of %d" % [sel.selected.size(), outside])
	cm.active = false
	m.queue_free()

# --- 4. overlay: per-area redraws, sliced recount, mask ------------------------------------------------------------

func scene_test_command_view_overlay_redraws_and_recount(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	m._set_zoom(0.25)                         # the 64 x 64 headless viewport sees 8 x 8 tiles round the hero
	var h: Vector2i = s.hero_tile()
	# Both paused from the start: no free worker takes a tile, so only what the test changes changes.
	var ia := _make_area(m, "chop", Vector2i(posmod(h.x - 22, Defs.WORLD_W), h.y - 22), 20, 20, T.FOREST, true)
	var ib := _make_area(m, "chop", Vector2i(posmod(h.x + 2, Defs.WORLD_W), h.y + 2), 3, 3, T.FOREST, true)
	t.check(ia != 0 and ib != 0, "areas not made (test setup)")
	if ia == 0 or ib == 0:
		m.queue_free()
		return
	var va = sel._views[ia]
	var vb = sel._views[ib]
	sel._process(0.016)
	t.check(va.shown and vb.shown, "areas not on screen (test setup): %s %s" % [va.shown, vb.shown])
	# Sliced: a fresh recount of A (400 listed tiles) at 240 FPS checks ~69 a frame and publishes only at its end.
	t.check(int(s.orders.areas[ia].paused) == 1 and int(s.orders.areas[ib].paused) == 1, "areas not paused (test setup)")
	t.check(va.modulate.a < 1.0 and va.t_text.begins_with("Paused"), "paused A is not dimmed / tagged: %s '%s'" % [va.modulate, va.t_text])
	sel._seen_ver = -1                        # as after a new order: every area re-counts from scratch
	va.count = -1
	va.scan_i = -1
	sel._process(1.0 / 240.0)
	t.check(sel.scan_spent > 0 and sel.scan_spent <= SelectionLayer.SCAN_BUDGET and sel.scan_spent < 400, "first sliced frame checked %d tiles" % sel.scan_spent)
	var frames := 1
	while (va.count < 0 or vb.count < 0) and frames < 40:
		sel._process(1.0 / 240.0)
		t.check(sel.scan_spent <= SelectionLayer.SCAN_BUDGET, "a frame checked %d > %d tiles" % [sel.scan_spent, SelectionLayer.SCAN_BUDGET])
		frames += 1
	t.check(frames > 3, "the recount was not sliced: %d frames" % frames)
	t.check(va.count == _truth(s, ia) and va.marked() == va.count, "A: count %d, mask %d, truth %d" % [va.count, va.marked(), _truth(s, ia)])
	t.check(vb.count == _truth(s, ib) and vb.marked() == vb.count, "B: count %d, mask %d, truth %d" % [vb.count, vb.marked(), _truth(s, ib)])
	# Idle: nothing redraws, nothing is re-counted inside AREA_QUIET_S.
	var ra: int = va.redraws
	var rb: int = vb.redraws
	var spent := 0
	for i in 5:
		sel._process(0.3)
		spent += sel.scan_spent
	t.check(va.redraws == ra and vb.redraws == rb, "idle frames redrew: A %d->%d, B %d->%d" % [ra, va.redraws, rb, vb.redraws])
	t.check(spent == 0, "idle frames re-counted %d tiles" % spent)
	# High priority on B redraws B only (its tag gets the "!"), though the order makes both re-count.
	s.enqueue(Orders.cmd_edit(s.tick, "area_prio", ib, 2))
	s.step()
	_settle(sel, 0.3, 4)
	t.check(vb.redraws > rb and va.redraws == ra, "B's priority: A %d->%d (want same), B %d->%d (want more)" % [ra, va.redraws, rb, vb.redraws])
	t.check(vb.t_prio_x >= 0.0 and va.t_prio_x < 0.0, "B's tag has no priority mark (or A has one)")
	# Chopping 7 of A's trees: A's count converges to the truth again (and the mask with it); B does not redraw.
	ra = va.redraws
	rb = vb.redraws
	var a0: Dictionary = s.orders.areas[ia]
	for i in 7:
		s.world.set_tile(posmod(int(a0.x) + i, Defs.WORLD_W), int(a0.y), T.GRASS)
	var want := _truth(s, ia)
	_settle(sel, 1.0 / 60.0, 30)
	t.check(va.count == want and va.marked() == want, "after chopping: A count %d, mask %d, truth %d" % [va.count, va.marked(), want])
	t.check(va.redraws > ra and vb.redraws == rb, "chopping in A: A %d->%d (want more), B %d->%d (want same)" % [ra, va.redraws, rb, vb.redraws])
	# Off screen: hidden, no recount.
	m._set_zoom(2.0)
	s.world.set_tile(posmod(int(a0.x) + 10, Defs.WORLD_W), int(a0.y) + 1, T.GRASS)
	_settle(sel, 0.3, 3)
	t.check(not va.visible and not va.shown, "A (off screen at 2x) is still visible")
	t.check(va.count == want, "A was re-counted while off screen: %d" % va.count)
	m.queue_free()

# --- 5. the area tag is a constant screen size at every zoom (HUD pixel text size) ----------------------------

func scene_test_command_view_tag_screen_size(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var sel = m.selection
	var ui: int = GameTheme.ui_scale
	m._set_zoom(0.25)
	var h: Vector2i = s.hero_tile()
	var id := _make_area(m, "chop", h, 3, 3, T.FOREST, true)
	t.check(id != 0 and sel._views.has(id), "the area was not made (test setup)")
	if id == 0 or not sel._views.has(id):
		m.queue_free()
		return
	var v = sel._views[id]
	var heights := {}
	for z in [0.25, 0.5, 1.0, 2.0, 3.0]:
		m._set_zoom(z)
		_settle(sel, 0.016, 2)
		var sh: float = v.tag_rect.size.y * m.zoom
		heights[z] = sh
		t.check(is_equal_approx(sh, 17.0 * ui), "tag at %sx is %s screen px tall, want %s (17 art px x ui_scale %d)" % [z, sh, 17.0 * ui, ui])
		var lp := _label_point(m, id)
		t.check(sel.area_hit(lp, false) == id, "at %sx area_hit(label point %s) = %d, want %d" % [z, lp, sel.area_hit(lp, false), id])
	t.check(is_equal_approx(heights[0.25], heights[2.0]), "tag screen height differs: %s at 0.25x, %s at 2x" % [heights[0.25], heights[2.0]])
	m.queue_free()

# --- lane integ3: labels never tuck under command mode's bar -------------------------------------------------

func scene_test_command_view_label_clears_bar(t) -> void:
	var m = _new_main(t)
	var sel = m.selection
	m.command.enter()
	for i in 90:                                 # the enter zoom glide (ENTER_ZOOM_S) ends
		m._process(0.016)
		sel._process(0.016)
	var bar: Rect2 = sel._bar_rect()
	t.check(bar.has_area(), "command mode's bar has no screen rect (test setup)")
	if not bar.has_area():
		m.queue_free()
		return
	# An area whose top edge is just under the bar: its label (drawn above the top edge) would sit on the bar.
	var top: Vector2i = m.screen_to_tile(Vector2(bar.get_center().x, bar.end.y + 1.0))
	var id := _make_area(m, "chop", top, 3, 12, T.FOREST, true)
	_settle(sel, 0.016, 3)
	var v = sel._views.get(id)
	t.check(v != null, "the area was not made (test setup)")
	if v == null:
		m.queue_free()
		return
	var lab_top: Vector2 = sel._to_screen(v.position + v.tag_rect.position + Vector2(0, v.t_dy))
	t.check(v.t_dy > 0.0, "the label was not pushed down (t_dy %s; bar %s, label top %s)" % [v.t_dy, bar, lab_top])
	t.check(lab_top.y >= bar.end.y - 0.5, "the label top %s is under the bar (bar bottom %s)" % [lab_top.y, bar.end.y])
	t.check(sel.area_hit(_label_point(m, id), false) == id, "the pushed label is not clickable where it is drawn")
	m.command.leave(true)
	_settle(sel, 0.016, 2)
	t.check(v.t_dy == 0.0, "the label stays pushed after leaving command mode (t_dy %s)" % v.t_dy)
	m.queue_free()

# --- lane cit-view: citizens on = command mode selects the works crew only ------------------------------------------

## Command mode on a citizens world: a click on a private citizen shows their tooltip and selects nobody; a click on a
## crew member selects them; Shift+box picks the crew only. Citizens off (every test above) = unchanged.
func scene_test_command_view_crew_only_in_command_mode(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	Sim.citizens_new_worlds = false
	for i in 3:
		s.step()
	var c = s.colony
	t.check(c.get("cit") != null, "citizens world (test setup)")
	if c.get("cit") == null:
		return
	var crew_id := 0
	var priv_id := 0
	for a in c.agents:
		if int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0:
			if crew_id == 0:
				crew_id = int(a.id)
			elif priv_id == 0 and int(a.get("gov", 0)) == 0:
				priv_id = int(a.id)
	c.cit.set_job(crew_id, 4, 0)          # DefsCit.Job.CREW
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "command_view_cit/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m._attach(s)
	m._process(0.016)
	m.selection._process(0.016)
	var sel = m.selection
	m.command.active = true
	var cv = sel.cit_view
	cv._process(0.3)
	t.check(crew_id != 0 and priv_id != 0 and sel.in_command(), "crew + private adult, command mode on (test setup)")
	sel._toggle(priv_id, false)           # what _cmd_left does with the colonist under the cursor
	t.check(not sel.selected.has(priv_id) and cv.tip_what == "agent:%d" % priv_id,
		"command mode: a private citizen shows their tooltip, no selection")
	sel._toggle(crew_id, false)
	t.check(sel.selected.has(crew_id) and sel.ids() == [crew_id], "command mode: a crew member is selected and orderable")
	sel.selected.clear()
	sel._select_box(Vector2(-5000, -5000), Vector2(5000, 5000), false)
	var bad := 0
	for id in sel.selected:
		if int(c.agent(id).get("gov", 0)) != 1:
			bad += 1
	t.check(sel.selected.has(crew_id) and bad == 0, "Shift+box in command mode: crew only (%d picked, %d not crew)" % [sel.selected.size(), bad])
	m.command.active = false
	m.queue_free()

## Lane build-smooth: Build's camera glide tells the renderer where it ends, both ways and with the wheel, so the far
## tiles are not thrown away at its steps.
func scene_test_opening_tells_the_glides_end(t) -> void:
	var m = _new_main(t)
	m._set_zoom(2.0)
	m._process(0.016)
	var r = m.chunks
	var steps := {}
	for what: String in ["opening", "wheel", "closing"]:
		match what:
			"opening": m.command.enter()
			"wheel": m.command._wheel(false, Vector2(32, 32))
			"closing": m.command.leave()
		var d0: int = r.far_drops
		var n := 0
		for i in 60:
			var z0: float = m.zoom
			m._process(0.016)
			if r.far and m.zoom != z0:
				n += 1
		steps[what] = n
		var ends := int(what == "closing")         # past 1x the far tiles are put away: once
		t.check(r.far_drops == d0 + ends, "%s: the tiles were dropped %d times" % [what, r.far_drops - d0])
		t.check(n >= 2, "%s: %d steps below 1x (test setup)" % [what, n])
		t.check(is_equal_approx(m.zoom, r._tz) or not r.far, "%s: at %s with tiles for %s" % [what, m.zoom, r._tz])
	print("  glide steps below 1x: %s" % steps)
	t.check(m.zoom == 2.0 and not r.far, "closed: at %s" % m.zoom)
	m.queue_free()
