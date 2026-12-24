extends RefCounted
## Lane buildmode (2026-12-06): Build mode (game/build_mode.gd + ui/build_dock.gd; DESIGN "Build mode").
## Scene tests on a real main driven by synthetic input events the way the engine delivers them (keys through
## _input + _unhandled_input, mouse presses / releases, held WASD for the pan); main.mouse_override = the cursor.
## The headless viewport is 64 x 64: smaller than the docked picker, which would cover all of it. Tests that click
## the world hide the dock after checking it (on a real 1280x720+ screen the dock takes the left edge only; the
## cloud screenshots cover the real layout).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")

const SCENE_SEED := 4242
const DT := 1.0 / 60.0

func _new_main(t, sd := SCENE_SEED):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "buildmode_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()
	s.new_game(sd)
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

static func _mouse(button: MouseButton, pressed: bool, at: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	if k == KEY_ESCAPE and m.build_mode.is_processing_input():
		m.build_mode._input(_key(k))      # Esc reaches the mode's _input first (it runs main.escape, input handled)
	else:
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
	if m.build_mode.is_processing_input():
		m.build_mode._input(rel)
	m._input(rel)
	m._unhandled_input(rel)

func _click(m, button: MouseButton, at: Vector2) -> void:
	_press(m, button, at)
	_release(m, button, at)

func _wheel(m, up: bool, at: Vector2) -> void:
	var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	m.mouse_override = at
	m._unhandled_input(_mouse(b, true, at))
	m._unhandled_input(_mouse(b, false, at))

func _frames(m, n: int) -> void:
	for i in n:
		m._process(DT)
		m.selection._process(DT)

func _cam(m) -> Vector2:
	return m.camera.position + Vector2(m.chunks.origin_x, m.chunks.origin_y)

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## A dock row clicked the way the GUI delivers it (gui_input on the row).
func _pick_row(m, id: String) -> void:
	m.build_mode.dock._on_row_input(_mouse(MOUSE_BUTTON_LEFT, true, Vector2.ZERO), id)

## Key 1, the zoom-out tween done, the dock checked and then hidden (64 x 64 viewport: see the header).
func _enter(m, t) -> void:
	_tap(m, KEY_1)
	_frames(m, 30)
	t.check(m.build_mode.over_ui(m.build_mode.dock.get_global_rect().get_center()), "the dock is not under its own centre")
	m.build_mode.dock.visible = false

## Hold WASD until the camera centre is on tile `to` (+-1). True when it got there.
func _pan_to(m, to: Vector2i) -> bool:
	var keys := {}
	for i in 2400:
		var c: Vector2i = m.screen_to_tile(m.screen_center())
		var dx := Defs.wrap_dx(to.x, c.x)
		var dy := to.y - c.y
		var want := {KEY_D: dx > 1, KEY_A: dx < -1, KEY_S: dy > 1, KEY_W: dy < -1}
		if not want.values().has(true):
			break
		for k in want:
			if bool(want[k]) != bool(keys.get(k, false)):
				m._input(_key(k, bool(want[k])))
				keys[k] = want[k]
		_frames(m, 1)
	for k in keys:
		if keys[k]:
			m._input(_key(k, false))
	_frames(m, 20)                        # the eased pan stops
	var c2: Vector2i = m.screen_to_tile(m.screen_center())
	return absi(Defs.wrap_dx(to.x, c2.x)) <= 2 and absi(to.y - c2.y) <= 2

## An open tile `lo`..`hi` tiles (Chebyshev) from the hero where `kind` can go, inside the build zone.
func _spot(m, kind: String, lo: int, hi: int, skip := Vector2i(-99999, 0)) -> Vector2i:
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	for r in range(lo, hi + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if Defs.tile_dist(p, skip) < 4:
					continue
				if m.building_at(p) == 0 and s.placement_error(kind, p.x, p.y) == "":
					return p
	return Vector2i(-1, -1)

# --- Tests ------------------------------------------------------------------------------------------------

func scene_test_key1_enters_camera_detaches_pans_and_zooms(t) -> void:
	var m = _new_main(t)
	var hx0: int = m.sim.hero_x
	var hy0: int = m.sim.hero_y
	var z0: float = m.zoom
	_tap(m, KEY_1)
	t.check(m.build_mode.is_active() and m.build_mode.steering(), "1 did not enter Build mode")
	t.check(m.menus.open_slot() == m.menus.slot_of("build"), "menu slot 1 not shown open (open slot %d)" % m.menus.open_slot())
	t.check(not m.inventory.is_open(), "1 opened the old full picker instead of Build mode")
	t.check(not m.command.is_active(), "command mode came on with Build mode")
	_frames(m, 30)
	t.check(m.zoom < z0 and m.zoom <= 0.5 + 0.001, "entering did not zoom out (%.2f -> %.2f)" % [z0, m.zoom])
	t.check(m.build_mode.ui.visible and m.build_mode.dock.visible, "the docked picker is not shown")
	t.check(m.build_mode.dock.rows.has("campfire") and m.build_mode.dock.rows.has("mine"), "dock rows missing")
	# Pan: hold D, the camera moves east, the hero stays put (no move intent while the camera is free).
	var c0 := _cam(m)
	m._input(_key(KEY_D))
	_frames(m, 40)
	m._input(_key(KEY_D, false))
	_frames(m, 10)
	var c1 := _cam(m)
	t.check(c1.x - c0.x > 2.0 * Defs.TILE_PX, "holding D did not pan the camera (%.1f px)" % (c1.x - c0.x))
	t.check(m.sim.hero_x == hx0 and m.sim.hero_y == hy0, "the hero walked while the Build camera panned")
	t.check(m._sent_move == Vector2i.ZERO, "a move intent was sent in Build mode")
	# Drag pan with the left button (empty hand, open ground).
	var at := Vector2(32, 32)
	var cam_a := _cam(m)
	_press(m, MOUSE_BUTTON_LEFT, at)
	m.mouse_override = at + Vector2(20, 0)
	_frames(m, 2)
	_release(m, MOUSE_BUTTON_LEFT, at + Vector2(20, 0))
	t.check(_cam(m).x < cam_a.x - 5.0, "a left drag did not pan (%.1f -> %.1f)" % [cam_a.x, _cam(m).x])
	# Zoom: the wheel steps out to 0.25 and back in.
	_wheel(m, false, Vector2(32, 32))
	_frames(m, 20)
	t.check(absf(m.zoom - 0.25) < 0.001, "wheel down did not zoom out to 0.25 (%.2f)" % m.zoom)
	_wheel(m, true, Vector2(32, 32))
	_frames(m, 20)
	t.check(absf(m.zoom - 0.5) < 0.001, "wheel up did not zoom back in to 0.5 (%.2f)" % m.zoom)
	m.queue_free()

func scene_test_ghost_red_with_reason_and_green(t) -> void:
	var m = _new_main(t)
	_enter(m, t)
	_pick_row(m, "campfire")
	t.check(m.build_kind == "campfire", "a click on the Campfire row did not put it in hand (%s)" % m.build_kind)
	t.check(m.build_mode.dock.hand == "campfire", "the dock does not frame the building in hand")
	# Red: over the crate ("overlaps a building"), shown in Build mode (the hero's view hides the ghost there).
	var home: Vector2i = m.sim.colony.home
	t.check(_pan_to(m, home), "could not pan to the crate")
	m.mouse_override = m.tile_to_screen(home)
	_frames(m, 1)
	t.check(m.colony_view.ghost_kind == "campfire" and not m.ghost_ok, "no red ghost over the crate (kind '%s', ok %s)" % [m.colony_view.ghost_kind, m.ghost_ok])
	t.check(m.hud_colony.tip.text.replace("\n", " ").contains("overlaps a building"), "red ghost without its reason: '%s'" % m.hud_colony.tip.text)
	# Green: an open spot (the sim's own rule says yes).
	var p := _spot(m, "campfire", 2, 6)
	t.check(p.x >= 0 and _pan_to(m, p), "no open campfire spot to pan to")
	m.mouse_override = m.tile_to_screen(p)
	_frames(m, 1)
	t.check(m.ghost_ok and m.ghost_tile == p, "no green ghost on an open spot %s (tile %s ok %s: %s)" % [p, m.ghost_tile, m.ghost_ok, m.hud_colony.tip.text])
	# Over the dock the ghost hides (and a click there never places).
	m.build_mode.dock.visible = true
	var dc: Vector2 = m.build_mode.dock.get_global_rect().get_center()
	m.mouse_override = dc
	_frames(m, 1)
	t.check(m.colony_view.ghost_kind == "", "the ghost shows under the docked picker")
	m.queue_free()

func scene_test_click_far_places_site_builders_build(t) -> void:
	var m = _new_main(t)
	_enter(m, t)
	_pick_row(m, "campfire")
	var reach: int = m.PLACE_REACH
	var p := _spot(m, "campfire", reach + 3, reach + 14)
	t.check(p.x >= 0, "no open campfire spot %d..%d tiles from the hero" % [reach + 3, reach + 14])
	if p.x < 0:
		m.queue_free()
		return
	_wheel(m, false, Vector2(32, 32))     # 0.25x: more slack for the 64 px viewport
	_frames(m, 20)
	t.check(_pan_to(m, p), "could not pan to %s" % p)
	var sp: Vector2 = m.tile_to_screen(p)
	t.check(Rect2(Vector2.ZERO, m.get_viewport().get_visible_rect().size).has_point(sp), "spot off screen at %s" % sp)
	m.mouse_override = sp
	_frames(m, 1)
	t.check(m.ghost_ok, "ghost not green on the far spot: %s" % m.hud_colony.tip.text)
	var n0 := _queued(m, "place").size()
	_click(m, MOUSE_BUTTON_LEFT, sp)
	var q := _queued(m, "place")
	t.check(q.size() == n0 + 1, "a left click in Build mode did not send a place command")
	if q.size() == n0 + 1:
		var c: Dictionary = q[q.size() - 1]
		t.check(String(c.kind) == "campfire" and Vector2i(int(c.x), int(c.y)) == p, "placed %s at %s, want campfire at %s" % [c.kind, Vector2i(int(c.x), int(c.y)), p])
		var d := Defs.tile_dist(m.sim.hero_tile(), p)
		t.check(d > reach, "the far spot is only %d tiles from the hero (reach %d)" % [d, reach])
		t.check(c.keys().size() == 5 and c.has("tick"), "Build mode's place command is not the hero's shape: %s" % [c])
	t.check(m.build_kind == "campfire", "the hand emptied after placing (Build mode keeps it for the next one)")
	# The builders pick the site up on their own.
	var built := -1
	for i in 12000:
		m.sim.step()
		var bid: int = m.building_at(p)
		if bid != 0 and m.sim.colony.building(bid).done:
			built = i
			break
	t.check(built >= 0, "the colonists never finished the far campfire (12000 ticks)")
	if built >= 0:
		print("  buildmode: far campfire built %d ticks after the click" % built)
	m.queue_free()

func scene_test_cancel_refunds(t) -> void:
	var m = _new_main(t)
	_enter(m, t)
	_pick_row(m, "campfire")
	var p := _spot(m, "campfire", m.PLACE_REACH + 3, m.PLACE_REACH + 14)
	t.check(p.x >= 0 and _pan_to(m, p), "no far campfire spot to pan to")
	var sp: Vector2 = m.tile_to_screen(p)
	m.mouse_override = sp
	_frames(m, 1)
	_click(m, MOUSE_BUTTON_LEFT, sp)
	m.sim.step()
	var bid: int = m.building_at(p)
	t.check(bid != 0, "no site after the click")
	if bid == 0:
		m.queue_free()
		return
	var b: Dictionary = m.sim.colony.building(bid)
	for i in 6000:                        # some goods delivered (or on their way) first
		if int(b.delivered[0]) + int(b.delivered[1]) > 0 or b.done:
			break
		m.sim.step()
	t.check(not b.done, "the site finished before the cancel test could cancel it")
	# Empty hand: a left click on the site opens its panel (Cancel construction there).
	_click(m, MOUSE_BUTTON_RIGHT, sp)     # right-click drops the hand
	t.check(m.build_kind == "", "right-click did not drop the building in hand")
	_click(m, MOUSE_BUTTON_LEFT, sp)
	t.check(m.selected_id == bid, "a click on the site did not open its panel (selected %d)" % m.selected_id)
	# Del over the site cancels it; the delivered goods come back.
	var before: Array = m.sim.colony.stock.duplicate()
	var deliv: Array = b.delivered.duplicate()
	_tap(m, KEY_DELETE)
	var cq := _queued(m, "cancel")
	t.check(cq.size() == 1 and int(cq[0].id) == bid, "Del did not send cancel for the site: %s" % [cq])
	m.sim.step()
	t.check(m.building_at(p) == 0 and m.sim.colony.building(bid) == null, "the site is still there after the cancel")
	var cost: Array = Defs.bdef("campfire").cost
	for r in cost.size():
		if int(cost[r]) > 0:
			t.check(int(m.sim.colony.stock[r]) >= int(before[r]) + int(deliv[r]),
				"res %d not refunded: %d -> %d (delivered %d)" % [r, before[r], m.sim.colony.stock[r], deliv[r]])
	m.queue_free()

func scene_test_esc_drops_hand_then_leaves_to_hero(t) -> void:
	var m = _new_main(t)
	var z0: float = m.zoom
	_enter(m, t)
	_pick_row(m, "campfire")
	m._input(_key(KEY_D))
	_frames(m, 40)
	m._input(_key(KEY_D, false))
	_frames(m, 10)
	var hero_local: Vector2 = m.render_px - Vector2(m.chunks.origin_x, m.chunks.origin_y)
	t.check(m.camera.position.distance_to(hero_local) > 2.0 * Defs.TILE_PX, "the camera never left the hero")
	_tap(m, KEY_ESCAPE)
	t.check(m.build_kind == "" and m.build_mode.is_active(), "first Esc: hand '%s', active %s (want empty hand, still on)" % [m.build_kind, m.build_mode.is_active()])
	_tap(m, KEY_ESCAPE)
	t.check(not m.build_mode.is_active(), "second Esc did not leave Build mode")
	t.check(not m.hud.menu_open(), "second Esc opened the pause menu")
	_frames(m, 40)
	t.check(not m.build_mode.steering(), "the camera is still gliding after 0.66 s")
	hero_local = m.render_px - Vector2(m.chunks.origin_x, m.chunks.origin_y)
	t.check(m.camera.position.distance_to(hero_local) < 1.0, "the camera did not come back to the hero (%.1f px off)" % m.camera.position.distance_to(hero_local))
	t.check(absf(m.zoom - z0) < 0.001, "the zoom did not come back (%.2f, was %.2f)" % [m.zoom, z0])
	t.check(m.menus.open_slot() == -1, "menu slot still open after leaving")
	m.queue_free()

func scene_test_hero_hand_still_places_and_e_picker(t) -> void:
	var m = _new_main(t)
	_tap(m, KEY_E)
	t.check(m.inventory.is_open() and not m.build_mode.is_active(), "E did not open the full picker (or entered Build mode)")
	m.inventory._on_tile_input(_mouse(MOUSE_BUTTON_LEFT, true, Vector2.ZERO), "campfire")
	t.check(m.build_kind == "campfire" and not m.inventory.is_open(), "the E picker did not put a campfire in hand")
	var p := _spot(m, "campfire", 2, 4)
	t.check(p.x >= 0, "no campfire spot near the hero")
	m._process(0.0)
	m.mouse_override = m.tile_to_screen(p)
	m._process(0.0)
	t.check(m.ghost_ok, "no hero-hand ghost within reach")
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
	m._input(_mouse(MOUSE_BUTTON_LEFT, false, m.mouse_override))
	var q := _queued(m, "place")
	t.check(q.size() == 1 and Vector2i(int(q[0].x), int(q[0].y)) == p, "the hero's left-click did not place within reach: %s" % [q])
	# Out of the hero's reach nothing is placed by hand (Build mode is the way there).
	var far := _spot(m, "campfire", m.PLACE_REACH + 3, m.PLACE_REACH + 6)
	if far.x >= 0:
		var sp: Vector2 = m.tile_to_screen(far)
		m.mouse_override = sp
		m._process(0.0)
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
		m._input(_mouse(MOUSE_BUTTON_LEFT, false, sp))
		t.check(_queued(m, "place").size() == 1, "the hero placed beyond reach")
	# E over Build mode opens the full picker on top; a pick closes it and the mode stays.
	_tap(m, KEY_1)
	_tap(m, KEY_E)
	t.check(m.inventory.is_open() and m.build_mode.is_active(), "E in Build mode: picker %s, mode %s" % [m.inventory.is_open(), m.build_mode.is_active()])
	m.inventory._on_tile_input(_mouse(MOUSE_BUTTON_LEFT, true, Vector2.ZERO), "storage")
	t.check(m.build_kind == "storage" and m.build_mode.is_active() and m.build_mode.dock.hand == "storage", "a pick from E did not reach Build mode's hand")
	_tap(m, KEY_1)
	t.check(not m.build_mode.is_active() and m.menus.open_slot() == -1, "1 again did not close Build mode")
	m.queue_free()

func scene_test_mine_spots_light_up(t) -> void:
	# A seed with a deposit (ore left, mine placeable) inside the build zone.
	var m = null
	var spot := Vector2i(-1, -1)
	var at := Vector2i(-1, -1)
	for sd in [SCENE_SEED, 7, 11, 14, 21, 33, 42, 58, 77, 99]:
		m = _new_main(t, sd)
		m.sim.colony.tech.unlock_all()
		var c = m.sim.colony
		var R := Defs.COLONY_RADIUS
		var s: Vector2i = Defs.bdef("mine").size
		for d in m.sim.world.deposits_in_rect(c.home.x - R, c.home.y - R, 2 * R + 1, 2 * R + 1):
			if spot.x >= 0:
				break
			for p in d.tiles:
				var tl := Vector2i(posmod(floori(p.x + 0.5 - (s.x - 1) * 0.5), Defs.WORLD_W), floori(p.y + 0.5 - (s.y - 1) * 0.5))
				if m.sim.placement_error("mine", tl.x, tl.y) == "":
					spot = Vector2i(posmod(int(p.x), Defs.WORLD_W), int(p.y))
					at = tl
					break
		if spot.x >= 0:
			print("  buildmode: mine spot on seed %d at %s" % [sd, spot])
			break
		m.queue_free()
		m = null
	t.check(m != null, "no seed with a placeable mine in the build zone")
	if m == null:
		return
	_enter(m, t)
	_pick_row(m, "mine")
	t.check(m.build_kind == "mine", "the Mine row is locked after unlock_all")
	m.build_mode.dock.choose_level("mine", "mine", 1)   # v0.2.4 wire: the strip starts on the highest unlocked level; this test is the L1 mine's
	t.check(m.build_kind == "mine" and m.build_lv == -1, "the Mine's L1 chip holds the plain mine (lv %d)" % m.build_lv)
	m.sim.explore.reveal_disc(m.sim.world, spot.x, spot.y, 8)   # lane world-fog: the Build camera stays over explored land
	t.check(_pan_to(m, spot), "could not pan to the deposit")
	_frames(m, 2)
	t.check(m.build_mode.highlight_tiles > 0, "no deposit tiles lit for the mine in hand")
	m.mouse_override = m.tile_to_screen(spot)
	_frames(m, 1)
	t.check(m.ghost_ok and m.ghost_tile == at, "no green mine ghost on the deposit (tile %s want %s: %s)" % [m.ghost_tile, at, m.hud_colony.tip.text])
	# Red off the deposit, with the sim's reason.
	var s2: Vector2i = Defs.bdef("mine").size
	var red_done := false
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			if red_done:
				continue
			var q := Vector2i(posmod(spot.x + dx, Defs.WORLD_W), spot.y + dy)
			var tl := Vector2i(posmod(floori(q.x + 0.5 - (s2.x - 1) * 0.5), Defs.WORLD_W), floori(q.y + 0.5 - (s2.y - 1) * 0.5))
			if m.sim.placement_error("mine", tl.x, tl.y).contains("deposit"):
				m.mouse_override = m.tile_to_screen(q)
				_frames(m, 1)
				t.check(not m.ghost_ok and m.hud_colony.tip.text.replace("\n", " ").contains("ore or coal deposit"), "off the deposit: ok %s tip '%s'" % [m.ghost_ok, m.hud_colony.tip.text])
				red_done = true
	t.check(red_done, "no off-deposit tile near the deposit to test the red ghost")
	# Picking something without a placement rule clears the lit spots.
	_pick_row(m, "campfire")
	_frames(m, 1)
	t.check(m.build_mode.highlight_tiles == 0, "spots still lit for a campfire")
	m.queue_free()

func scene_test_road_row_drag(t) -> void:
	var m = _new_main(t)
	m.sim.colony.tech.unlock_all()
	m.sim.colony.stock[Defs.Res.STONE] = 200
	_enter(m, t)
	_pick_row(m, Contract.ROAD)
	t.check(m.build_kind == Contract.ROAD, "the Road row did not go in hand")
	# Find a horizontal run of 4 tiles the road rule accepts, pan there, drag along it.
	var h: Vector2i = m.sim.hero_tile()
	var a := Vector2i(-1, -1)
	for r in range(3, 30):
		for dy in [-r, r]:
			var p := Vector2i(posmod(h.x - 2, Defs.WORLD_W), h.y + dy)
			var ok := true
			for i in 4:
				ok = ok and m.road_error(Vector2i(posmod(p.x + i, Defs.WORLD_W), p.y)) == ""
			if ok and a.x < 0:
				a = p
	t.check(a.x >= 0, "no 4-tile road run near the hero")
	if a.x < 0:
		m.queue_free()
		return
	var b := Vector2i(posmod(a.x + 3, Defs.WORLD_W), a.y)
	t.check(_pan_to(m, Vector2i(posmod(a.x + 1, Defs.WORLD_W), a.y)), "could not pan to the road run")
	var pa: Vector2 = m.tile_to_screen(a)
	var pb: Vector2 = m.tile_to_screen(b) + Vector2(0, 3)   # a little off the tile centre, same tile
	_press(m, MOUSE_BUTTON_LEFT, pa)
	m.mouse_override = pb
	_frames(m, 2)
	_release(m, MOUSE_BUTTON_LEFT, pb)
	var roads := _queued(m, "road")
	t.check(roads.size() == 1, "a drag sent %d road commands (want one run)" % roads.size())
	if roads.size() == 1:
		var c: Dictionary = roads[0]
		t.check(Vector2i(int(c.x), int(c.y)) == a and Vector2i(int(c.x2), int(c.y2)) == b, "run %s..%s, want %s..%s" % [Vector2i(int(c.x), int(c.y)), Vector2i(int(c.x2), int(c.y2)), a, b])
		m.sim.step()
		var laid := 0
		for i in 4:
			if m.sim.colony.is_road(posmod(a.x + i, Defs.WORLD_W), a.y):
				laid += 1
		t.check(laid == 4, "the run laid %d of 4 road tiles" % laid)
	m.queue_free()

# --- v0.1.2 review fixes (lane v012) ---------------------------------------------------------------------

## Every dock row shows its whole name and cost: no label clips, each line fits the row's text column (art px, so
## the same at 1280x720 and 1920x1080: the HUD is laid out on a 640x360 art canvas), and the rendered label (the
## theme's pixel font in the tree) is no wider than that column, so the dock never grows past it either.
func scene_test_dock_rows_show_full_cost(t) -> void:
	var PixelFont = load("res://ui/theme/pixel_font.gd")
	var GameTheme = load("res://ui/game_theme.gd")
	var m = _new_main(t)
	_tap(m, KEY_1)
	_frames(m, 30)
	var dock = m.build_mode.dock
	var tw: int = int(dock._text_w)
	var k: float = float(GameTheme.ui_scale)
	var bad: Array = []
	for id in dock.rows:
		for l in (dock.rows[id] as Node).find_children("*", "Label", true, false):
			var lab := l as Label
			if lab.clip_text:
				bad.append("%s '%s' clips" % [id, lab.text])
				continue
			for line in lab.text.split("\n"):
				if PixelFont.text_width(line) > tw:
					bad.append("%s line '%s' is %d art px (column %d)" % [id, line, PixelFont.text_width(line), tw])
			if lab.get_minimum_size().x > tw * k + 0.5:
				bad.append("%s '%s' renders %.0f px wide (column %.0f)" % [id, lab.text.replace("\n", " / "), lab.get_minimum_size().x, tw * k])
	t.check(bad.is_empty(), "dock rows cut or overflow: %s" % [bad.slice(0, 6)])
	m.queue_free()

## Rows the colony can't pay for right now: cost in the missing colour (ColonyHud.WARN) and the row dimmed. They can
## still be picked and placed, like on E's picker (a site waits for its materials; placement never checks stock).
func scene_test_dock_unaffordable_rows_marked_and_still_place(t) -> void:
	var WARN: Color = load("res://ui/colony_hud.gd").WARN
	var m = _new_main(t)
	for r in Defs.RES_COUNT:
		m.sim.colony.stock[r] = 0
	_enter(m, t)
	var dock = m.build_mode.dock
	dock.refresh(m.sim)
	t.check(dock.has_method("is_short"), "the dock has no affordability state (is_short)")
	if not dock.has_method("is_short"):
		m.queue_free()
		return
	t.check(dock.is_short("campfire"), "campfire not marked unaffordable with an empty stock")
	var cl: Label = dock._costs["campfire"]
	t.check(cl.get_theme_color("font_color") == WARN, "unaffordable cost not in the missing colour: %s" % cl.get_theme_color("font_color"))
	t.check((dock._bodies["campfire"] as Control).modulate.a < 1.0, "unaffordable row not dimmed")
	_pick_row(m, "campfire")
	t.check(m.build_kind == "campfire", "an unaffordable row could not be picked (hand '%s')" % m.build_kind)
	var p := _spot(m, "campfire", 2, 10)
	t.check(p.x >= 0, "no open campfire spot near the hero")
	if p.x >= 0:
		m.ghost_tile = p
		var n0 := _queued(m, "place").size()
		t.check(m.try_place() and _queued(m, "place").size() == n0 + 1, "an unaffordable site was not placed")
	var cost: Array = Defs.BUILDINGS["campfire"].cost
	for r in cost.size():
		m.sim.colony.stock[r] = int(cost[r]) + 5
	dock.refresh(m.sim)
	t.check(not dock.is_short("campfire"), "campfire still marked unaffordable with the stock to pay")
	t.check(cl.get_theme_color("font_color") != WARN and (dock._bodies["campfire"] as Control).modulate.a >= 1.0, "affordable row still red / dimmed")
	m.queue_free()

## "Not as the person": the hero's Health and Pack bars hide while Build mode is open (through HUD refreshes) and come
## back on leaving; the rest of the HUD stays.
func scene_test_hero_bars_hidden_in_build_mode(t) -> void:
	var m = _new_main(t)
	_frames(m, 20)
	var hp: Control = m.hud_survival.hp_bar
	var pk: Control = m.hud_colony.pack_box
	t.check(hp.visible and pk.visible, "hero bars not shown before Build mode (health %s, pack %s)" % [hp.visible, pk.visible])
	_tap(m, KEY_1)
	_frames(m, 40)
	t.check(m.build_mode.is_active(), "1 did not enter Build mode")
	t.check(not hp.visible and not pk.visible, "hero bars shown in Build mode (health %s, pack %s)" % [hp.visible, pk.visible])
	t.check(m.hud_colony.visible and m.hud_survival.visible and m.hud_colony._res_bar.visible, "Build mode hid the rest of the HUD")
	_tap(m, KEY_ESCAPE)
	t.check(not m.build_mode.is_active(), "Esc with an empty hand did not leave Build mode")
	_frames(m, 20)
	t.check(hp.visible and pk.visible, "hero bars not back after leaving (health %s, pack %s)" % [hp.visible, pk.visible])
	m.queue_free()

## Lane fs-int (a) (qa-1216 Confusing 13): the dock's category chips jump the list to a group (its heading at the top,
## or the list at its end), one wheel notch moves about one row (not the engine's page / 8), and a chip shows only while
## a row of its group does. A standalone dock laid out at 1280x720's ~260 px list window (the scene viewport is 64 px).
func scene_test_dock_category_jump_and_wheel_row(t) -> void:
	var BuildDock = load("res://ui/build_dock.gd")
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	dock.size = Vector2(dock.get_combined_minimum_size().x, 420)
	for c in [dock, dock.get_child(0), dock.scroll, dock.pad, dock.list, dock.cat_strip]:
		(c as Node).notification(Container.NOTIFICATION_SORT_CHILDREN)
	dock.scroll.notification(Container.NOTIFICATION_SORT_CHILDREN)
	t.check(dock.cat_strip.get_node_or_null("Cat_Transport") != null, "no Transport chip in the category strip")
	t.check(dock.scroll.size.y > 0 and dock.list.size.y > dock.scroll.size.y, "list not taller than its window (%s / %s)" % [dock.list.size, dock.scroll.size])
	# a ports row hides before its stage: with every Transport row hidden the chip hides too
	var tr_rows: Array = []
	for id in dock.rows:
		if String(dock._cat_of.get(id, "")) == "Transport":
			tr_rows.append(id)
	t.check(not tr_rows.is_empty(), "no rows recorded under Transport")
	var vis0 := {}
	for id in tr_rows:
		vis0[id] = (dock.rows[id] as Control).visible
		(dock.rows[id] as Control).visible = false
	dock._sync_chips()
	t.check(not (dock._cat_chips["Transport"] as Control).visible, "Transport chip shown with no Transport row shown")
	for id in tr_rows:
		(dock.rows[id] as Control).visible = vis0[id]
	dock._sync_chips()
	t.check((dock._cat_chips["Transport"] as Control).visible, "Transport chip hidden with its bridge rows shown")
	for c in [dock.list, dock.scroll, dock.pad, dock.list]:
		(c as Node).notification(Container.NOTIFICATION_SORT_CHILDREN)
	# the jump: a real click on the chip's gui_input
	var ev := _mouse(MOUSE_BUTTON_LEFT, true, Vector2.ZERO)
	dock._on_chip_input(ev, "Transport")
	var h := dock.list.get_node("Heading_Transport") as Control
	var vb: ScrollBar = dock.scroll.get_v_scroll_bar()
	var end_v := int(vb.max_value - vb.page)
	t.check(dock.scroll.scroll_vertical > 0, "chip did not scroll the list (scroll %d)" % dock.scroll.scroll_vertical)
	t.check(absi(dock.scroll.scroll_vertical - int(h.position.y)) <= 1 or dock.scroll.scroll_vertical >= end_v - 1,
		"Transport heading not at the top (scroll %d, heading y %.0f, end %d)" % [dock.scroll.scroll_vertical, h.position.y, end_v])
	# the wheel: one notch = one plain row (the shortest shown row + the list's gap), both ways
	var step: int = dock.wheel_step()
	var row0: Control = null           # v024-carry: the shortest shown row (levelled rows run taller with their strip)
	for c in dock.list.get_children():
		if c is PanelContainer and (c as Control).visible and (c as Control).size.y > 0.0 \
				and (row0 == null or (c as Control).size.y < row0.size.y):
			row0 = c
	t.check(row0 != null and step == int(row0.size.y) + dock.list.get_theme_constant(&"separation"),
		"wheel step %d is not about one plain row (%s)" % [step, row0.size if row0 else "none"])
	dock.scroll.scroll_vertical = 0
	var wd := _mouse(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2.ZERO)
	dock._on_scroll_input(wd)
	t.check(dock.scroll.scroll_vertical == step, "one wheel notch down moved %d px, want %d (one row)" % [dock.scroll.scroll_vertical, step])
	dock._on_scroll_input(_mouse(MOUSE_BUTTON_WHEEL_UP, true, Vector2.ZERO))
	t.check(dock.scroll.scroll_vertical == 0, "a notch up did not come back (%d)" % dock.scroll.scroll_vertical)
	dock.queue_free()

func _sort_tree(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort_tree(c)

## Lane nits-1224 (look-1223 #14): the BUILD list cut a row in half at its top and bottom edge. Lane edge-032: the one at the
## bottom shows partly again, for a hidden one left a blank strip and a list that looked finished; at the top it still waits,
## and at the bottom too while less than 40 % of it would show (the tops of a few letters look like dirt).
func scene_test_dock_no_half_rows(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var WR = load("res://ui/whole_rows.gd").new()
	var keep: int = GameTheme.ui_scale
	# Two heights: a very short list, where most cards are taller than half of it and so left alone, and one sized from the
	# cards themselves (two and a half of the middle one), where most of them can show whole.
	for run: Array in [[2, false], [2, true], [3, false], [3, true]]:
		var k: int = run[0]
		var roomy: bool = run[1]
		GameTheme.ui_scale = k
		var s = Sim.new()
		s.new_game(SCENE_SEED)
		var dock = load("res://ui/build_dock.gd").new()
		t.root.add_child(dock)
		dock.refresh(s)
		dock.size = Vector2(dock.get_combined_minimum_size().x, 210 * k)
		for i in 3:
			_sort_tree(dock)
		var sc: ScrollContainer = dock.scroll
		var high: Array[float] = []
		for row: Control in dock.list.get_children():
			if row is PanelContainer and row.visible:
				high.append(row.size.y)
		high.sort()
		var mid := high[high.size() / 2]
		if roomy:
			dock.size.y += ceilf(mid * 2.5) - sc.size.y
			for i in 3:
				_sort_tree(dock)
			t.check(sc.size.y >= mid * 2.4, "scale %d: the list is %.0f high for cards of %.0f" % [k, sc.size.y, mid])
		t.check(sc.get_v_scroll_bar().max_value > sc.size.y, "scale %d: the list scrolls" % k)
		# Lane nits-2: the whole list is walked (the first cards are taller than half the short list, so near its top no
		# small row can show), and a framed row is whole while what its frame holds is: the frame alone may be cut.
		var bar := sc.get_v_scroll_bar()
		var end_v := int(bar.max_value - bar.page)
		var waits := 0
		var whole := 0
		var framed := 0
		var parts := 0
		var slivers := 0
		var places := 0
		var empty := 0
		var at := 0
		while at <= end_v:
			sc.scroll_vertical = at
			WR.flush()
			var drawn := 0
			for row: Control in dock.list.get_children():
				if not row.visible:
					continue
				var y: float = dock.list.position.y + row.position.y - sc.scroll_vertical
				var y1: float = y + row.size.y
				if y >= sc.size.y - 0.5 or y1 <= 0.5:                # out of sight
					continue
				if row.modulate.a == 1.0:
					drawn += 1
				if row.size.y > sc.size.y * 0.5:                    # taller than half the list: left alone
					t.check(row.modulate.a == 1.0, "scale %d, scrolled %d: the tall card %s stays" % [k, at, row.name])
					continue
				var top := y
				var end := y1
				if row is PanelContainer:
					var sb := row.get_theme_stylebox(&"panel")
					top += sb.get_margin(SIDE_TOP)
					end -= sb.get_margin(SIDE_BOTTOM)
				if top >= -0.5 and end <= sc.size.y + 0.5:
					whole += 1
					if y < -0.5 or y1 > sc.size.y + 0.5:
						framed += 1
					t.check(row.modulate.a == 1.0, "scale %d, scrolled %d: a whole row shows (%s, y %.0f h %.0f of %.0f)" % [k, at,
						row.name, y, row.size.y, sc.size.y])
				elif top >= -0.5 and sc.size.y - y < row.size.y * 0.4:
					slivers += 1
					t.check(row.modulate.a == 0.0, "scale %d, scrolled %d: too little of the row at the bottom, it waits (%s, y %.0f h %.0f of %.0f)" % [k, at,
						row.name, y, row.size.y, sc.size.y])
				elif top >= -0.5:
					parts += 1
					t.check(row.modulate.a == 1.0, "scale %d, scrolled %d: the row at the bottom shows partly (%s, y %.0f h %.0f of %.0f)" % [k, at,
						row.name, y, row.size.y, sc.size.y])
				else:
					waits += 1
					t.check(row.modulate.a == 0.0, "scale %d, scrolled %d: the cut row waits (%s, y %.0f h %.0f of %.0f)" % [k, at,
						row.name, y, row.size.y, sc.size.y])
			places += 1
			if drawn == 0:
				empty += 1
			at += 5 * k + 1
		print("SAY dock rows scale %d: list %.0f high, cards %.0f to %.0f, middle %.0f; %d places, %d whole, %d cut, %d frames, %d empty" % [k,
			sc.size.y, high[0], high[-1], mid, places, whole, waits, framed, empty])
		t.check(places > 20 and whole > 20 and (not roomy or whole * 2 > places), "scale %d: small rows show whole (%d in %d places)" % [k, whole, places])
		t.check(empty * 10 <= places, "scale %d: the list is empty at %d of %d places" % [k, empty, places])
		t.check(waits > 0 and framed > 0 and parts > 0 and slivers > 0, "scale %d: some place cut a row at the top (%d), some at the bottom (%d, too little of it %d), some only a frame (%d)" % [
			k, waits, parts, slivers, framed])
		dock.queue_free()
	GameTheme.ui_scale = keep

## Lane nits-2: a card with level buttons (taller than half the list, so never hidden) rested cut at the list's top: after
## a wheel notch, a drag of the bar, and when the picked card grew its level buttons after the list had scrolled to it.
func scene_test_nits2_tall_card_never_rests_cut(t) -> void:
	const GameTheme = preload("res://ui/game_theme.gd")
	var keep: int = GameTheme.ui_scale
	for k: int in [2, 3]:
		GameTheme.ui_scale = k
		var s = Sim.new()
		s.new_game(SCENE_SEED)
		var dock = load("res://ui/build_dock.gd").new()
		t.root.add_child(dock)
		dock.refresh(s)
		dock.size = Vector2(dock.get_combined_minimum_size().x, 210 * k)
		for i in 3:
			_sort_tree(dock)
		var sc: ScrollContainer = dock.scroll
		var tall := []
		for row: Control in dock.list.get_children():
			if row is PanelContainer and row.visible and row.size.y > sc.size.y * 0.5 and row.size.y <= sc.size.y:
				tall.append(row)
		t.check(not tall.is_empty(), "scale %d: the list has a tall card" % k)
		var end_v := int(sc.get_v_scroll_bar().max_value - sc.get_v_scroll_bar().page)
		var cut := func(tag: String) -> void:
			for row: Control in tall:
				var y: float = dock.list.position.y + row.position.y - sc.scroll_vertical
				t.check(sc.scroll_vertical >= end_v or y >= -1.0 or y + row.size.y <= 1.0,
					"scale %d, %s, scrolled %d: %s is cut at the top (y %.0f, %.0f high)" % [k, tag, sc.scroll_vertical, row.name, y, row.size.y])
		sc.scroll_vertical = 0
		var last := -1
		var n := 0
		while sc.scroll_vertical != last and n < 400:
			last = sc.scroll_vertical
			sc.gui_input.emit(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2.ZERO))
			cut.call("wheel down")
			n += 1
		t.check(sc.scroll_vertical >= end_v - 1, "scale %d: the wheel reaches the end (%d of %d)" % [k, sc.scroll_vertical, end_v])
		n = 0
		while sc.scroll_vertical > 0 and n < 400:
			last = sc.scroll_vertical
			sc.gui_input.emit(_mouse(MOUSE_BUTTON_WHEEL_UP, true, Vector2.ZERO))
			t.check(sc.scroll_vertical < last, "scale %d: a notch up moves up from %d" % [k, last])
			if sc.scroll_vertical >= last:
				break
			cut.call("wheel up")
			n += 1
		for row: Control in tall:
			for part: float in [0.2, 0.8]:
				sc.scroll_vertical = int(dock.list.position.y + row.position.y + row.size.y * part)
				sc.get_v_scroll_bar().gui_input.emit(_mouse(MOUSE_BUTTON_LEFT, false, Vector2.ZERO))
				cut.call("bar let go")
				sc.scroll_vertical = int(dock.list.position.y + row.position.y + row.size.y * part)
				sc.scroll_ended.emit()
				cut.call("finger let go")
		# the picked card grows after the list scrolled to it: the next frame shows it whole
		for id: String in dock.rows:
			var row: Control = dock.rows[id]
			if not tall.has(row):
				continue
			sc.scroll_vertical = 0
			dock.hand = id
			dock.show_row(id)
			sc.scroll_vertical = int(dock.list.position.y + row.position.y + row.size.y * 0.5)
			var frame: Signal = sc.get_tree().process_frame
			t.check(frame.is_connected(dock._show_again), "scale %d: picking %s asks for a second look on the next frame" % [k, id])
			dock._show_again()                    # that frame (no real one passes inside a test)
			if frame.is_connected(dock._show_again):
				frame.disconnect(dock._show_again)
			cut.call("picked " + id)
			var y: float = dock.list.position.y + row.position.y - sc.scroll_vertical
			t.check(y >= -1.0 and y + row.size.y <= sc.size.y + 1.0, "scale %d: the picked %s is whole (y %.0f, %.0f of %.0f)" % [k, id, y, row.size.y, sc.size.y])
		dock.queue_free()
	GameTheme.ui_scale = keep

## Lane fs-int (b): right after a good place the ghost does not turn red over the building just placed; the tip says
## "Placed" until the mouse reaches a new tile, and back over it the overlap error shows again (simp-a's place rule kept).
func scene_test_placed_note_not_red_until_new_tile(t) -> void:
	var m = _new_main(t)
	_enter(m, t)
	_pick_row(m, "campfire")
	var p := _spot(m, "campfire", 2, 6)
	t.check(p.x >= 0 and _pan_to(m, p), "no open campfire spot to pan to")
	if p.x < 0:
		m.queue_free()
		return
	var sp: Vector2 = m.tile_to_screen(p)
	m.mouse_override = sp
	_frames(m, 1)
	t.check(m.ghost_ok, "ghost not green before placing: %s" % m.hud_colony.tip.text)
	var n0 := _queued(m, "place").size()
	_click(m, MOUSE_BUTTON_LEFT, sp)
	t.check(_queued(m, "place").size() == n0 + 1, "a left click did not place")
	for i in 600:
		if m.building_at(p) != 0:
			break
		m.sim.step()
	t.check(m.building_at(p) != 0, "the placed campfire never reached the sim")
	_frames(m, 1)
	t.check(m.colony_view.ghost_kind == "" and m.hud_colony.tip.text.begins_with("Placed"), "red ghost over the thing just placed (kind '%s', tip '%s')" % [m.colony_view.ghost_kind, m.hud_colony.tip.text])
	t.check(not m.hud_colony.tip.text.contains("overlaps"), "the overlap error shows for the building just placed: '%s'" % m.hud_colony.tip.text)
	t.check(not m.ghost_ok, "the just-placed spot reads as placeable again")
	# A new tile: the ghost is back; and back over the campfire the overlap error is honest again.
	var q := _spot(m, "campfire", 2, 8, p)
	if q.x >= 0 and _pan_to(m, q):
		m.mouse_override = m.tile_to_screen(q)
		_frames(m, 1)
		t.check(m.colony_view.ghost_kind == "campfire", "no ghost on a new tile after placing")
		t.check(_pan_to(m, p), "could not pan back")
		m.mouse_override = m.tile_to_screen(p)
		_frames(m, 1)
		t.check(m.colony_view.ghost_kind == "campfire" and not m.ghost_ok and m.hud_colony.tip.text.contains("overlaps"), "back over the campfire: kind '%s' tip '%s'" % [m.colony_view.ghost_kind, m.hud_colony.tip.text])
	else:
		t.check(false, "no second campfire spot to move to")
	m.queue_free()

## Lane fs-int (e): Build mode's free camera pans off the hero; the waypoint pins (Home, Last knocked out) must
## follow the view, not stay hero-relative (play s23: the outpost spot 60 tiles south showed "Home" over empty land,
## so the town looked gone). The distance under a pin stays the hero's walk.
func scene_test_waypoint_pins_follow_the_build_camera(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	var ex = m.wp_markers._ex(s)
	t.check(ex != null and not ex.waypoints.is_empty(), "no waypoints (the Home marker) in a new game")
	if ex == null or ex.waypoints.is_empty():
		m.queue_free()
		return
	var wp: Dictionary = ex.waypoints[0]
	_enter(m, t)
	m._input(_key(KEY_S))
	_frames(m, 140)
	m._input(_key(KEY_S, false))
	_frames(m, 10)
	var hero_local: Vector2 = m.render_px - Vector2(m.chunks.origin_x, m.chunks.origin_y)
	var off: float = m.camera.position.distance_to(hero_local)
	t.check(off > 4.0 * Defs.TILE_PX, "the camera never left the hero (%.1f px)" % off)
	var mk = m.wp_markers
	var cam: Vector2 = mk.view_px(m)
	t.check(cam.distance_to(m.camera.position + Vector2(m.chunks.origin_x, m.chunks.origin_y)) < 0.01, "view_px is not the camera")
	mk._process(DT)
	var view: Vector2 = m.get_viewport().get_visible_rect().size
	var ppt: float = Defs.TILE_PX * float(m.zoom)
	var lay: Dictionary = mk.layout_in(view * 0.5, mk._k_cam / float(Defs.TILE_PX), wp, ppt, Rect2(Vector2(-1e6, -1e6), Vector2(2e6, 2e6)))
	var want: Vector2 = m.tile_to_screen(Vector2i(int(wp.x), int(wp.y)))
	t.check(lay.pos.distance_to(want) < 1.0, "pin at %s, its tile is drawn at %s (camera %.0f px off the hero)" % [lay.pos, want, off])
	var r0: int = mk.requests
	m._input(_key(KEY_W))
	_frames(m, 8)
	m._input(_key(KEY_W, false))
	mk._process(DT)
	t.check(mk.requests > r0, "panning the camera did not redraw the pins")
	t.check(h == s.hero_tile(), "the hero moved while the camera panned")
	m.queue_free()
