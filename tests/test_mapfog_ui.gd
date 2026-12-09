extends RefCounted
## Lane mapfog UI tests: the waypoint dialog (ui/waypoint_dialog.gd), the in-world markers
## (game/waypoint_markers.gd) and main's hooks (B, modal typing, Esc order).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const WaypointDialog = preload("res://ui/waypoint_dialog.gd")
const WaypointMarkers = preload("res://game/waypoint_markers.gd")

# --- helpers ---------------------------------------------------------------------------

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

static func _wp_cmds(s, op: String) -> Array:
	var out: Array = []
	for c in s._queue:
		if c.get("type") == "waypoint" and c.get("op") == op:
			out.append(c)
	return out

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "mapfog_saves/"
	m.worlds_dir = t.tmp_dir + "mapfog_worlds/"
	t.root.add_child(m)
	m.quick_path = t.tmp_dir + "mapfog_saves/quick.json"
	return m

func _sim() -> Object:
	var s = Sim.new()
	s.new_game(424242)
	return s

## A waypoint straight into the explore state (as if the command ran); returns its id.
static func _add_wp(s, x: int, y: int, nm: String, color: int) -> int:
	var id: int = s.explore.wp_next
	s.explore.apply_cmd(s, Commands.waypoint_add(s.tick, x, y, nm, color))
	return id

# --- layout() (pure) -------------------------------------------------------------------

func test_layout_on_screen_and_pinned(t) -> void:
	var view := Vector2(1280, 720)
	var hs := view * 0.5
	var near := WaypointMarkers.layout(hs, Vector2(100.5, 100.5), {"x": 105, "y": 100}, 64.0, view, 20.0)
	t.check(not near.pinned, "a waypoint 5 tiles east was pinned: %s" % [near])
	t.check(near.pos.is_equal_approx(Vector2(960, 360)), "on-screen pos: %s" % [near.pos])
	t.check(is_equal_approx(near.dist, 5.0) and near.dir.is_equal_approx(Vector2.RIGHT), "dist/dir: %s" % [near])
	var far := WaypointMarkers.layout(hs, Vector2(100.5, 100.5), {"x": 200, "y": 100}, 64.0, view, 20.0)
	t.check(far.pinned, "a waypoint 100 tiles east was not pinned")
	t.check(far.pos.is_equal_approx(Vector2(1260, 360)), "pinned to the right edge: %s" % [far.pos])
	var up := WaypointMarkers.layout(hs, Vector2(100.5, 100.5), {"x": 130, "y": 40}, 64.0, view, 20.0)
	t.check(up.pinned and is_equal_approx(up.pos.y, 20.0) and up.pos.x > hs.x and up.pos.x < 1260.0,
		"north-east pin on the top edge: %s" % [up.pos])
	t.check(up.dir.x > 0.0 and up.dir.y < 0.0 and is_equal_approx(up.dir.length(), 1.0), "dir unit NE: %s" % [up.dir])

func test_layout_across_the_seam(t) -> void:
	var view := Vector2(1280, 720)
	var lay := WaypointMarkers.layout(view * 0.5, Vector2(10.0, 50.5), {"x": Defs.WORLD_W - 200, "y": 50}, 64.0, view, 20.0)
	t.check(lay.dir.x < 0.0, "seam: points east (the long way): %s" % [lay.dir])
	t.check(absf(lay.dist - 210.0) < 1.0, "seam: dist %.1f, want ~210 (not ~20,000)" % lay.dist)
	t.check(lay.pinned and is_equal_approx(lay.pos.x, 20.0), "seam: pinned to the left edge: %s" % [lay.pos])
	# And the other way: hero just west of the seam, waypoint just east of it.
	var back := WaypointMarkers.layout(view * 0.5, Vector2(Defs.WORLD_W - 3.0, 50.5), {"x": 2, "y": 50}, 64.0, view, 20.0)
	t.check(back.dir.x > 0.0 and absf(back.dist - 5.5) < 0.01 and not back.pinned, "seam east: %s" % [back])

# --- Dialog (no tree needed) -----------------------------------------------------------

func test_dialog_new_save_sends_add(t) -> void:
	var s = _sim()
	var d = WaypointDialog.new()
	d.open_new(s, 123, 45)
	t.check(d.is_open() and d.title.text == "New waypoint", "dialog did not open as New waypoint")
	t.check(d.edit.text == "Waypoint 1", "prefill (lane qol-wp: numbered by the player's own, Home left out): %s" % d.edit.text)
	t.check(d.info.text.begins_with("Tile 123, 45") and d.info.text.ends_with("t away"), "info: %s" % d.info.text)
	t.check(not d.hide_btn.visible and not d.delete_btn.visible, "new mode shows Hide/Delete")
	d.edit.text = "Camp by the lake"
	d.pick_color(3)
	d.save()
	var add := _wp_cmds(s, "add")
	t.check(add.size() == 1, "Save sent %d add commands" % add.size())
	if add.size() == 1:
		t.check(add[0].name == "Camp by the lake" and add[0].color == 3 and add[0].x == 123 and add[0].y == 45,
			"add command: %s" % [add[0]])
	t.check(not d.is_open(), "Save did not close the dialog")
	d.open_new(s, 1, 1)
	d.edit.text = "Nope"
	d.close()
	t.check(_wp_cmds(s, "add").size() == 1, "Cancel sent a command")
	d.free()

func test_dialog_edit_hide_delete(t) -> void:
	var s = _sim()
	var id := _add_wp(s, 500, 600, "Home", 0)
	var d = WaypointDialog.new()
	d.open_edit(s, id)
	t.check(d.is_open() and d.title.text == "Edit waypoint" and d.edit.text == "Home", "edit prefill: %s" % d.edit.text)
	t.check(d.hide_btn.visible and d.delete_btn.visible and d.hide_btn.text == "Hide", "edit buttons")
	d.edit.text = "Old home"
	d.pick_color(5)
	d.save()
	var ed := _wp_cmds(s, "edit")
	t.check(ed.size() == 1 and ed[0].id == id and ed[0].name == "Old home" and ed[0].color == 5, "edit command: %s" % [ed])
	d.open_edit(s, id)
	d.toggle_hidden()
	var hid := _wp_cmds(s, "hide")
	t.check(hid.size() == 1 and hid[0].id == id and hid[0].on == true, "hide command: %s" % [hid])
	t.check(not d.is_open(), "Hide did not close")
	s.explore.waypoint(id).hidden = true
	d.open_edit(s, id)
	t.check(d.hide_btn.text == "Show", "hidden waypoint shows Hide, not Show")
	d.close()
	d.open_edit(s, id)
	d.press_delete()
	t.check(d.is_open() and _wp_cmds(s, "delete").is_empty(), "first Delete deleted (should ask)")
	t.check(d.confirm_label.visible and d.delete_btn.text == "Yes", "Delete did not ask: %s" % d.delete_btn.text)
	d.press_delete()
	var del := _wp_cmds(s, "delete")
	t.check(del.size() == 1 and del[0].id == id and not d.is_open(), "delete command: %s" % [del])
	d.free()

# --- Main hooks (scene) ----------------------------------------------------------------

func scene_test_mapfog_b_opens_dialog_and_typing_never_moves(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._process(0.016)
	t.check(m.wp_dialog != null and m.wp_markers != null, "main did not create the dialog/markers")
	_tap(m, KEY_B)
	t.check(m.wp_dialog.is_open() and m.wp_dialog.wp_id == 0, "B did not open a new waypoint")
	t.check(m.wp_dialog.tile == s.hero_tile(), "B tile %s, hero %s" % [m.wp_dialog.tile, s.hero_tile()])
	t.check(m._modal(), "the open dialog is not modal")
	# Typing W (and D) into the name box: the keys still reach _input, the hero must not move.
	m._input(_key(KEY_W))
	m._unhandled_input(_key(KEY_W))
	m._input(_key(KEY_D))
	m._process(0.016)
	m._process(0.016)
	t.check(m._sent_move == Vector2i.ZERO and s.move_dx == 0 and s.move_dy == 0, "typing W/D moved the hero: %s" % [m._sent_move])
	m._input(_key(KEY_W, false))
	m._input(_key(KEY_D, false))
	# Enter through main saves (the name box not focused headless).
	_tap(m, KEY_ENTER)
	t.check(not m.wp_dialog.is_open() and _wp_cmds(s, "add").size() == 1, "Enter did not save")
	m.queue_free()

func scene_test_mapfog_esc_closes_dialog_first(t) -> void:
	var m = _new_main(t)
	m._process(0.016)
	m.open_map()
	_tap(m, KEY_B)
	t.check(m.wp_dialog.is_open() and m.map_view.visible, "B on the map did not open the dialog")
	_tap(m, KEY_ESCAPE)
	t.check(not m.wp_dialog.is_open(), "Esc did not close the dialog")
	t.check(m.map_view.visible and not m.hud.menu_open(), "Esc closed something else too")
	_tap(m, KEY_ESCAPE)
	t.check(not m.map_view.visible, "second Esc did not close the map")
	# In the world: Esc closes the dialog, not opening the pause menu.
	_tap(m, KEY_B)
	_tap(m, KEY_ESCAPE)
	t.check(not m.wp_dialog.is_open() and not m.hud.menu_open(), "Esc in the world: menu %s" % m.hud.menu_open())
	m.queue_free()

func scene_test_mapfog_markers_redraw_only_on_change(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	_add_wp(s, h.x + 3, h.y, "Near", 2)
	m._process(0.016)
	var mk = m.wp_markers
	mk._process(0.016)
	t.check(mk.canvas.visible, "markers hidden in a running game")
	var r0: int = mk.requests
	mk._process(0.016)
	mk._process(0.016)
	t.check(mk.requests == r0, "redraw requested with nothing changed (%d -> %d)" % [r0, mk.requests])
	_add_wp(s, h.x - 40, h.y, "Far", 4)
	mk._process(0.016)
	t.check(mk.requests == r0 + 1, "a new waypoint did not redraw")
	_tap(m, KEY_F1)
	mk._process(0.016)
	t.check(not mk.canvas.visible, "F1 did not hide the markers")
	_tap(m, KEY_F1)
	m.open_map()
	mk._process(0.016)
	t.check(not mk.canvas.visible, "markers shown over the map view")
	m.close_map()
	mk._process(0.016)
	t.check(mk.canvas.visible, "markers did not come back after the map")
	m.queue_free()

static func _rclick(m, sp: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_RIGHT
		e.pressed = down
		e.position = sp
		m._unhandled_input(e)

static func _cmds(s, typ: String) -> Array:
	var out: Array = []
	for c in s._queue:
		if c.get("type") == typ:
			out.append(c)
	return out

## Merge check (lane orders): with colonists selected, a right click on the map still edits the waypoint
## under it, else places the hotbar building, else starts a new waypoint; never an order, selection kept.
func scene_test_mapfog_map_right_click_with_selection(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._process(0.016)
	var h: Vector2i = s.hero_tile()
	var id := _add_wp(s, h.x + 6, h.y, "Pin", 1)
	t.check(m.selection != null and not s.colony.agents.is_empty(), "no selection layer or no colonists")
	var cid: int = int(s.colony.agents[0].id)
	m.selection.selected[cid] = true
	m.build_kind = ""          # the hotbar may hold a building: the place branch is checked last
	m.open_map()
	m.map_view.update_frame(0.016)
	var mv = m.map_view
	var w: Dictionary = s.explore.waypoint(id)
	var pin: Vector2 = mv.pin_rect(mv.tile_pos_to_screen(float(w.x) + 0.5, float(w.y) + 0.5), float(mv._wp_px())).get_center()
	_rclick(m, pin)
	t.check(m.wp_dialog.is_open() and m.wp_dialog.wp_id == id, "right click on the pin did not edit it (open %s, id %d)" % [m.wp_dialog.is_open(), m.wp_dialog.wp_id])
	m.wp_dialog.close()
	var empty: Vector2 = mv.tile_pos_to_screen(float(h.x) - 30.5, float(h.y) + 20.5)
	_rclick(m, empty)
	t.check(m.wp_dialog.is_open() and m.wp_dialog.wp_id == 0, "right click on empty land did not start a new waypoint")
	t.check(m.wp_dialog.tile == mv.screen_to_tile(empty), "new waypoint tile %s, clicked %s" % [m.wp_dialog.tile, mv.screen_to_tile(empty)])
	m.wp_dialog.close()
	m.build_kind = "campfire"
	_rclick(m, empty)
	t.check(not m.wp_dialog.is_open(), "with a building picked the right click opened the waypoint dialog")
	m.build_kind = ""
	t.check(_cmds(s, "order").is_empty(), "a map right click sent a colonist order: %s" % [_cmds(s, "order")])
	t.check(m.selection.selected.has(cid), "a map right click cleared the colonist selection")
	m.close_map()
	m.queue_free()
