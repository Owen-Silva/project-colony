extends RefCounted
## Controls lane tests: Minecraft-like input mapping on main.gd (synthetic events), hold-to-break and
## hold-to-deconstruct timing, hand + recent strip, the guarded stage-2 contract, worlds/names/home (lane parts below).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Contract = preload("res://ui/contract.gd")
const TargetOverlay = preload("res://ui/target_overlay.gd")

const SAVES := "user://test_saves_controls/"
const WORLDS := "user://worlds_test_controls_main/"

# --- helpers ---------------------------------------------------------------------------

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

static func _mouse(button: MouseButton, pressed: bool, at := Vector2.ZERO, ctrl := false) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	e.ctrl_pressed = ctrl
	return e

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = SAVES
	m.worlds_dir = WORLDS
	t.root.add_child(m)
	m.quick_path = SAVES + "quick.json"
	return m

## Press (and optionally release) a key through the same path real input takes.
func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## A gatherable tile next to the hero (made into a bush if none is there).
func _gather_tile(s) -> Vector2i:
	var h: Vector2i = s.hero_tile()
	for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var p := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if s.can_hero_gather(p):
			return p
	var q := Vector2i(posmod(h.x + 1, Defs.WORLD_W), h.y)
	s.world.set_tile(q.x, q.y, Defs.Terrain.BUSH)
	return q

## A finished (or site) building within reach of the hero.
func _near_building(s, kind: String, finish: bool) -> int:
	var h: Vector2i = s.hero_tile()
	for r in range(2, 5):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var x := posmod(h.x + dx, Defs.WORLD_W)
				if s.placement_error(kind, x, h.y + dy) == "":
					var id: int = s.colony.place(kind, x, h.y + dy)
					if finish:
						s.colony.debug_complete(id)
					return id
	return 0

# --- Contract (guarded stage-2 APIs) -------------------------------------------------------

func test_contract_catalog_and_command_shapes(t) -> void:
	var cat: Array = Contract.catalog()
	t.check(cat.size() >= Defs.BUILD_ORDER.size(), "catalog has %d entries" % cat.size())
	for e in cat:
		for k in ["id", "name", "category", "cost", "size", "desc"]:
			t.check(e.has(k), "catalog entry %s lacks %s" % [e.get("id"), k])
	t.check(Contract.pack_deposit(7, 12, "", 40) == {"type": "pack_deposit", "tick": 7, "storage_id": 12, "res": "", "n": 40}, "pack_deposit shape")
	t.check(Contract.pack_withdraw(8, 3, "logs", 5) == {"type": "pack_withdraw", "tick": 8, "storage_id": 3, "res": "logs", "n": 5}, "pack_withdraw shape")
	t.check(Contract.deconstruct(9, 4) == {"type": "deconstruct", "tick": 9, "id": 4}, "deconstruct shape")
	t.check(Contract.cheat(1, "give", ["logs", 5]) == {"type": "cheat", "tick": 1, "name": "give", "args": ["logs", 5]}, "cheat shape")
	var s = Sim.new(); s.new_game(4242)
	# Both paths: before lane/stage2 the sim has no pack (0/0, has_pack false); after, the real numbers.
	if Contract.has_pack(s):
		t.check(Contract.pack_limit(s) > 0, "pack limit is 0 with the pack API present")
	else:
		t.check(Contract.pack_total(s) == 0 and Contract.pack_limit(s) == 0 and Contract.pack(s).is_empty(), "no-pack fallback not empty")

func test_crack_stages(t) -> void:
	t.check(TargetOverlay.stage_for(-1.0) == -1, "no progress = no cracks")
	t.check(TargetOverlay.stage_for(0.0) == 0 and TargetOverlay.stage_for(0.55) == 5 and TargetOverlay.stage_for(1.0) == TargetOverlay.STAGES, "crack stages wrong")
	t.check(TargetOverlay.crack_lines().size() == TargetOverlay.STAGES, "one crack pattern per stage")

# --- Input mapping (scene) -----------------------------------------------------------------

func scene_test_keys_do_their_jobs(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	# Hand + off-hand (lane qol 12-08, was the 9-building recent strip): a new game starts empty-handed; a pick
	# puts the building held before into the one off-hand slot; the wheel swaps hand and off-hand only while a
	# building is in hand; Ctrl+wheel zooms instead; Q empties the hand into the off-hand.
	t.check(m.build_kind == "", "a new game does not start with an empty hand (%s)" % m.build_kind)
	m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true))
	t.check(m.build_kind == "", "the wheel picked a building with an empty hand (%s)" % m.build_kind)
	m.set_hand("shelter")
	m.set_hand("storage")
	m.begin_build("campfire")
	t.check(m.build_kind == "campfire" and m.recent == ["storage"], "off-hand is not the building held before: %s" % [m.recent])
	m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true))
	t.check(m.build_kind == "storage" and m.recent == ["campfire"], "wheel down did not swap hands (%s / %s)" % [m.build_kind, m.recent])
	m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_UP, true))
	t.check(m.build_kind == "campfire" and m.recent == ["storage"], "wheel up did not swap back (%s / %s)" % [m.build_kind, m.recent])
	var held: String = m.build_kind
	var z: int = m.zoom
	m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN, true, Vector2.ZERO, true))
	t.check(m.zoom == z - 1 and m.build_kind == held, "Ctrl+wheel did not zoom (zoom %d hand %s)" % [m.zoom, m.build_kind])
	_tap(m, KEY_Q)
	t.check(m.build_kind == "" and m.recent == [held], "Q did not empty the hand into the off-hand: %s" % [m.recent])
	# Screens.
	_tap(m, KEY_E)
	t.check(m.inventory.is_open(), "E did not open the Build picker")
	_tap(m, KEY_E)
	t.check(not m.inventory.is_open(), "E did not close the Build picker")
	_tap(m, KEY_TAB)
	t.check(m.overview.is_open(), "Tab did not open the overview")
	_tap(m, KEY_TAB)
	t.check(not m.overview.is_open(), "Tab did not close the overview")
	_tap(m, KEY_T)
	t.check(m.console.is_open(), "T did not open the console")
	_tap(m, KEY_ESCAPE)
	t.check(not m.console.is_open() and not m.hud.menu_open(), "Esc did not close only the console")
	_tap(m, KEY_SLASH)
	t.check(m.console.is_open(), "/ did not open the console")
	m.console.close()
	_tap(m, KEY_M)
	t.check(m.map_view.visible, "M did not open the map")
	_tap(m, KEY_M)
	t.check(not m.map_view.visible, "M did not close the map")
	# Pause, speed.
	_tap(m, KEY_P)
	m._process(0.05)
	t.check(s.paused and not m.hud.menu_open(), "P did not pause without a menu")
	_tap(m, KEY_P)
	m._process(0.05)
	t.check(not s.paused, "P did not unpause")
	_tap(m, KEY_EQUAL)
	_tap(m, KEY_EQUAL)
	_tap(m, KEY_EQUAL)
	m._process(0.05)
	t.check(s.speed == 3, "= did not raise the speed to 3 (%d)" % s.speed)
	_tap(m, KEY_MINUS)
	m._process(0.05)
	t.check(s.speed == 2, "- did not lower the speed (%d)" % s.speed)
	# Esc = pause menu (pauses), Esc again = resume.
	_tap(m, KEY_ESCAPE)
	m._process(0.05)
	t.check(m.hud.menu_open() and s.paused, "Esc did not open the pause menu and pause")
	_tap(m, KEY_ESCAPE)
	m._process(0.05)
	t.check(not m.hud.menu_open() and not s.paused, "Esc did not resume")
	# Function keys.
	_tap(m, KEY_F1)
	m._process(0.016)
	t.check(m.hud_hidden and not m.hud_colony.visible, "F1 did not hide the HUD")
	_tap(m, KEY_F1)
	m._process(0.016)
	t.check(not m.hud_hidden and m.hud_colony.visible, "F1 did not bring the HUD back")
	_tap(m, KEY_F2)
	t.check(m.shots_requested == 1, "F2 did not take a screenshot")
	_tap(m, KEY_F3)
	t.check(m.hud.debug_label.visible, "F3 did not show debug")
	# Art phase 2 world scale: presets 0.25 / 0.5 / 1 / 2 / 3 (32 px tiles; was 1..6 at 16 px).
	m._set_zoom(2)
	_tap(m, KEY_F5)
	t.check(m.zoom == 3.0, "F5 did not go to the next zoom preset (%s)" % m.zoom)
	_tap(m, KEY_F5)
	t.check(m.zoom == 0.25, "F5 did not wrap to the first preset (%s)" % m.zoom)
	_tap(m, KEY_F5)
	t.check(m.zoom == 0.5, "F5 did not step up from the first preset (%s)" % m.zoom)
	m.queue_free()

func scene_test_old_keys_are_gone(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	_tap(m, KEY_SPACE)
	m._process(0.05)
	t.check(not s.paused, "Space still pauses")
	_tap(m, KEY_3)                    # 3 = the Map menu now, never the speed
	m._process(0.05)
	t.check(s.speed == 1 and m.menus.is_open(2), "3 still sets the speed (speed %d) / did not open the map" % s.speed)
	_tap(m, KEY_3)
	t.check(not m.menus.is_open(2), "3 again did not close the map")
	_tap(m, KEY_B)
	t.check(not ("build_bar" in m.hud_colony), "the B build bar still exists")
	var before := FileAccess.file_exists(m.quick_path)
	_tap(m, KEY_F5)
	t.check(FileAccess.file_exists(m.quick_path) == before, "F5 still quick-saves")
	_tap(m, KEY_F9)
	# E no longer gathers: holding it next to a bush sends no gather.
	var p := _gather_tile(s)
	m._process(0.016)
	m.mouse_override = m.tile_to_screen(p)
	m._input(_key(KEY_E))
	for i in 10:
		m._process(1.0 / 30.0)
	t.check(s.hero_gather < 0 and s.hero_work == 0, "E still gathers")
	m._input(_key(KEY_E, false))
	m.inventory.close()
	# F no longer attacks.
	m._input(_key(KEY_F))
	m._process(0.05)
	t.check(not s.attack_on, "F still attacks")
	m.queue_free()

func scene_test_move_sprint_sneak(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._input(_key(KEY_W))
	m._process(0.016)
	var mv: Array = _queued(m, "move")
	t.check(not mv.is_empty() and mv[-1].dy == -1 and mv[-1].gait == "walk", "W did not walk north: %s" % [mv])
	m._input(_key(KEY_CTRL))
	m._process(0.016)
	t.check(m.gait == "sprint" and _queued(m, "move")[-1].gait == "sprint", "Ctrl did not sprint")
	m._input(_key(KEY_CTRL, false))
	m._input(_key(KEY_W, false))
	m._process(0.016)
	# Double-tap W within 0.3 s sprints until W is let go.
	m._input(_key(KEY_W))
	m._process(0.1)
	m._input(_key(KEY_W, false))
	m._process(0.1)
	m._input(_key(KEY_W))
	m._process(0.016)
	t.check(m.gait == "sprint", "double-tap W did not sprint")
	m._input(_key(KEY_W, false))
	m._process(0.5)
	m._input(_key(KEY_W))
	m._process(0.016)
	t.check(m.gait == "walk", "a slow second W press sprinted")
	m._input(_key(KEY_SHIFT))
	m._process(0.016)
	t.check(m.gait == "sneak", "Shift did not sneak")
	m._input(_key(KEY_SHIFT, false))
	m._input(_key(KEY_W, false))
	m._process(0.05)
	t.check(s.move_dx == 0 and s.move_dy == 0, "hero still moving after release")
	m.queue_free()

# --- Hands: hold-to-break, deconstruct, place, use ------------------------------------------

func scene_test_hold_to_break_timing(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var p := _gather_tile(s)
	var before: int = s.world.tile(p.x, p.y)
	var want: int = s.hero_work_need("cut", p)   # lane hauling: a tree falls / a rock breaks at its fell step (then buck, pick up)
	m._process(0.016)                 # camera on the hero before mapping tiles to the screen
	var sp: Vector2 = m.tile_to_screen(p)
	m.mouse_override = sp
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
	t.check(m._left_mode == "gather", "left on a bush is not a gather (%s)" % m._left_mode)
	var t0: int = s.tick
	var stages := {}
	var done_tick := -1
	for i in 120:
		m._process(1.0 / 30.0)
		stages[TargetOverlay.stage_for(m.target.crack)] = true
		if s.world.tile(p.x, p.y) != before:
			done_tick = s.tick
			break
	t.check(done_tick >= 0, "holding left never broke the tile")
	var took: int = done_tick - t0
	t.check(took >= want and took <= want + 4, "break took %d ticks, want ~%d" % [took, want])
	t.check(stages.size() >= 5, "crack stages shown: %s" % [stages.keys()])
	# Letting go early stops it.
	var q := _gather_tile(s)
	m.mouse_override = m.tile_to_screen(q)
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
	for i in 10:
		m._process(1.0 / 30.0)
	m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	for i in 5:
		m._process(1.0 / 30.0)
	t.check(s.hero_gather < 0, "releasing left did not stop gathering")
	m.queue_free()

## v023-rclick: holding left on a creature chases it. A grazer 5 tiles off on open ground: the press on its body
## makes it the attack target, the hero walks to it by himself (the cursor stays where it was pressed) and hits
## it; letting go stops the chase. r(polish2 49494338300) 1920: the hero stood still swinging at air while the
## grazer fled out of his 1.5-tile reach (hp 20 -> 20 in 8 s).
func scene_test_hold_attack_chases_the_creature(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._process(0.016)
	var h: Vector2i = s.hero_tile()
	for dy in range(-12, 13):                       # open ground round the hero (building tiles left alone)
		for dx in range(-12, 13):
			var q := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if not s.world.blocked.has(Defs.tkey(q.x, q.y)):
				s.world.set_tile(q.x, q.y, Defs.Terrain.GRASS)
	var cr = null
	for off in [Vector2i(5, 0), Vector2i(-5, 0), Vector2i(0, 5), Vector2i(0, -5)]:
		var q := Vector2i(posmod(h.x + off.x, Defs.WORLD_W), h.y + off.y)
		if not s.world.blocked.has(Defs.tkey(q.x, q.y)):
			cr = s.creatures.spawn(Defs.Creature.GRAZER, q)
			break
	t.check(cr != null, "no free tile for the grazer (test setup)")
	if cr == null:
		m.queue_free()
		return
	m._process(0.016)
	var cid: int = int(cr.id)
	var hp0: int = int(cr.hp)
	var sp: Vector2 = m.sub_to_screen(int(cr.x), int(cr.y)) + Vector2(0, -10) * m.zoom
	t.check(m.creature_at(sp) == cid, "the grazer is not under the press point (test setup)")
	var hx0: int = s.hero_x
	var hy0: int = s.hero_y
	m.mouse_override = sp
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
	t.check(m._left_mode == "attack" and m._attack_click_id == cid, "left on the grazer: mode '%s' target %d" % [m._left_mode, m._attack_click_id])
	m._process(1.0 / 30.0)
	t.check(m._sent_move != Vector2i.ZERO, "holding attack on a grazer 5 tiles off sent no move (no chase)")
	var hit := false
	for i in 240:                                   # 8 s
		m._process(1.0 / 30.0)
		var c = s.creatures.by_id(cid)
		if c == null or int(c.hp) < hp0:
			hit = true
			break
	var moved: int = maxi(absi(Defs.wrap_delta_sub(s.hero_x, hx0)), absi(s.hero_y - hy0))
	t.check(hit, "the held attack never hit the grazer in 8 s (hero moved %d SUB)" % moved)
	t.check(moved >= 2 * Defs.SUB, "the hero did not chase (moved %d SUB)" % moved)
	m._input(_mouse(MOUSE_BUTTON_LEFT, false, sp))
	m._process(1.0 / 30.0)
	t.check(m._sent_move == Vector2i.ZERO and m._attack_click_id == 0, "letting go kept chasing (move %s, target %d)" % [m._sent_move, m._attack_click_id])
	m.queue_free()

func scene_test_hold_to_deconstruct(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var id := _near_building(s, "storage", true)
	t.check(id != 0, "no spot for a storage near the hero")
	if id == 0:
		m.queue_free()
		return
	var b = s.colony.building(id)
	m._process(0.016)
	var sp: Vector2 = m.tile_to_screen(Vector2i(b.x, b.y))
	m.mouse_override = sp
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
	t.check(m._left_mode == "decon", "left on own building is not a deconstruct (%s)" % m._left_mode)
	for i in 15:                      # 1.5 s: not yet
		m._update_left(0.1)
	t.check(_queued(m, "deconstruct").is_empty() and m.decon_t > 1.4, "deconstruct fired before the hold time")
	m._update_target()
	t.check(m.target.kind == "decon" and TargetOverlay.stage_for(m.target.crack) >= 9, "no deconstruct cracks (%s %.2f)" % [m.target.kind, m.target.crack])
	m._update_left(0.1)
	m._update_left(0.1)
	var dq := _queued(m, "deconstruct")
	t.check(dq.size() == 1 and dq[0] == {"type": "deconstruct", "tick": s.tick, "id": id}, "deconstruct command: %s" % [dq])
	m._update_left(0.1)
	t.check(_queued(m, "deconstruct").size() == 1, "deconstruct repeated without a new press")
	m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	# A construction site: holding left cancels it (refund) instead.
	var site := _near_building(s, "campfire", false)
	if site != 0:
		var sb = s.colony.building(site)
		m.mouse_override = m.tile_to_screen(Vector2i(sb.x, sb.y))
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
		for i in 20:
			m._update_left(0.1)
		var cq := _queued(m, "cancel")
		t.check(cq.size() == 1 and int(cq[0].id) == site, "holding left on a site did not cancel it: %s" % [cq])
		m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	# The supply crate can't be taken down.
	var h: Vector2i = s.colony.home
	m.mouse_override = m.tile_to_screen(h)
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
	t.check(m._left_mode != "decon", "the crate can be deconstructed")
	m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	m.queue_free()

## Two free campfire tiles in one row near the hero, >= 2 tiles apart, all within place reach. Rows 3
## below, 3 above, 4 below, ... are tried in turn (the random world sometimes has water, trees or the
## colony across one row: scanning only row +3 failed ~7% of seeds, e.g. 1322009206). [] = none at all.
func _campfire_spots(m, h: Vector2i) -> Array:
	for dy in [3, -3, 4, -4, 2, -2, 5, -5]:
		var spots: Array = []
		for dx in range(-4, 5):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if m.sim.placement_error("campfire", p.x, p.y) == "" and m.building_at(p) == 0:   # <= 5 tiles: in reach
				spots.append(p)
		if spots.size() >= 2 and Defs.tile_dist(spots[0], spots[-1]) >= 2:
			return [spots[0], spots[-1]]
	return []

func scene_test_right_click_place_and_use(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	var store := _near_building(s, "storage", true)
	var shelter := _near_building(s, "shelter", true)
	m._process(0.016)
	if store != 0:
		var b = s.colony.building(store)
		m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.tile_to_screen(Vector2i(b.x, b.y))))
		t.check(m.storage_screen.is_open() and m.storage_screen.storage_id == store, "right-click on a storage did not open it")
		_tap(m, KEY_ESCAPE)
		t.check(not m.storage_screen.is_open(), "Esc did not close the storage screen")
	if shelter != 0:
		var b = s.colony.building(shelter)
		m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.tile_to_screen(Vector2i(b.x, b.y))))
		m._input(_mouse(MOUSE_BUTTON_RIGHT, false))
		t.check(m.selected_id == shelter and m.hud_colony.panel.visible, "right-click on a shelter did not open its panel")
		_tap(m, KEY_ESCAPE)
	# simp-a one place rule: left click with a building in hand places it (within reach); holding keeps placing on
	# fresh ground and never gathers; right click drops it to the off-hand.
	m.set_hand("campfire")            # campfire (1x1)
	t.check(m.build_kind == "campfire", "hand is %s" % m.build_kind)
	var h: Vector2i = s.hero_tile()
	var spots := _campfire_spots(m, h)
	if spots.size() >= 2:
		m.mouse_override = m.tile_to_screen(spots[0])
		m._process(0.0)
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))
		t.check(_queued(m, "place").size() == 1, "left-click did not place")
		t.check(m._left_mode != "gather" and m._left_mode != "decon", "left with a building in hand started '%s'" % m._left_mode)
		m.mouse_override = m.tile_to_screen(spots[-1])
		m._process(0.0)
		t.check(_queued(m, "place").size() + int(s.colony.buildings.size() > 3) >= 2, "holding left did not keep placing")
		m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	else:
		t.check(false, "no campfire spots near the hero for the place test")
	# Too far: no placement.
	var far := Vector2i(posmod(h.x + 12, Defs.WORLD_W), h.y)
	var n: int = _queued(m, "place").size()
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.tile_to_screen(far)))
	m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	t.check(_queued(m, "place").size() == n, "placed beyond reach")
	# Right click drops the building in hand (to the off-hand) and places nothing.
	m._unhandled_input(_mouse(MOUSE_BUTTON_RIGHT, true, m.tile_to_screen(h)))
	m._input(_mouse(MOUSE_BUTTON_RIGHT, false))
	t.check(m.build_kind == "" and m.recent == ["campfire"], "right-click did not drop the hand: '%s' %s" % [m.build_kind, m.recent])
	t.check(_queued(m, "place").size() == n, "right-click placed")
	m.queue_free()

## click-1222: an animal at the pointer must not swallow the place click of a building in hand (green ghost = it places).
## With an empty hand the same press still attacks the animal.
func scene_test_place_click_with_an_animal_there(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._process(0.016)
	m.set_hand("campfire")
	var spots := _campfire_spots(m, s.hero_tile())
	t.check(spots.size() >= 2, "no campfire spots near the hero (test setup)")
	if spots.size() >= 2:
		var at: Vector2i = spots[0]
		var sp: Vector2 = m.tile_to_screen(at)
		var cr = s.creatures.spawn(Defs.Creature.GRAZER, at)
		m.mouse_override = sp
		m._process(0.0)
		t.check(m.creature_at(sp) == int(cr.id), "the grazer is not at the pointer (test setup)")
		t.check(m.ghost_ok and m.ghost_tile == at, "the ghost is not green on %s (test setup)" % at)
		var n: int = _queued(m, "place").size()
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
		t.check(_queued(m, "place").size() == n + 1, "the click placed nothing (mode '%s')" % m._left_mode)
		t.check(m._left_mode != "attack", "the place click attacked the animal")
		m._input(_mouse(MOUSE_BUTTON_LEFT, false, sp))
		m.set_hand("")
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, sp))
		t.check(m._left_mode == "attack" and m._attack_click_id == int(cr.id), "empty hand: the press did not attack (mode '%s')" % m._left_mode)
		m._input(_mouse(MOUSE_BUTTON_LEFT, false, sp))
	m.queue_free()

func scene_test_hand_recent_and_world_save(t) -> void:
	var m = _new_main(t)
	m.set_hand("sawmill")
	t.check(m.build_kind == "sawmill" and m.recent.is_empty(), "set_hand did not hold sawmill (off-hand stays empty from an empty hand): %s" % [m.recent])
	m.set_hand("not_a_building")
	t.check(m.build_kind == "" and not m.recent.has("not_a_building"), "an unknown id went into the hand/recent: %s" % [m.recent])
	# Save into a test world; the off-hand (lane qol) and the hand come back with it.
	var meta: Dictionary = m.world_store.create_world("Hand Test", m.sim.seed, 1, "Tessan")
	m._enter_world(meta.id, meta)
	m.set_hand("storage")
	m.set_hand("sawmill")
	var want: Array = m.recent.duplicate()
	t.check(m.save_world() == "", "save_world failed")
	var back: Dictionary = m.world_store.world_meta(meta.id)
	t.check(back.get("recent", []) == want and String(back.get("hand", "")) == "sawmill", "recent/hand not saved: %s %s" % [back.get("recent"), back.get("hand")])
	m.set_hand("")
	m.recent = []
	t.check(m.play_world(meta.id), "play_world failed")
	t.check(m.recent == want and m.build_kind == "sawmill" and m.planet_name == "Tessan", "world reload lost recent/hand/planet: %s %s" % [m.recent, m.build_kind])
	m.world_store.delete_world(meta.id)
	m.queue_free()

## QA-2 HIGH: Esc -> Save & Quit -> Play again must not load the world frozen (the menu's pause was saved).
func scene_test_menu_pause_not_saved(t) -> void:
	var m = _new_main(t)
	var meta: Dictionary = m.world_store.create_world("Pause Test", m.sim.seed, 1, "Tessan")
	m._enter_world(meta.id, meta)
	m.playing = true
	m.open_menu()
	m.sim.step()
	t.check(m.sim.paused, "the Esc menu did not pause the sim")
	m.quit_to_title()
	var s2 = Sim.new()
	t.check(m.world_store.load_sim(meta.id, s2) == "", "load_sim failed")
	t.check(not s2.paused, "Save & Quit from the Esc menu saved the world paused")
	m.sim.paused = true                   # an older save that stored the pause still loads running
	t.check(m.save_world() == "", "save_world failed")
	t.check(m.play_world(meta.id) and not m.sim.paused, "play_world loaded the world frozen")
	m.world_store.delete_world(meta.id)
	m.queue_free()

## QA-1 HIGH: a save written while walking/attacking must not replay that held input after loading.
func scene_test_load_drops_held_input(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	m._process(0.016)
	var key := KEY_W
	var at0 := Vector2i(s.hero_x, s.hero_y)
	for k in [KEY_W, KEY_S, KEY_A, KEY_D]:          # a direction the hero can actually walk
		key = k
		m._input(_key(k))
		for i in 6:
			m._process(1.0 / 30.0)
		if Vector2i(s.hero_x, s.hero_y) != at0:
			break
		m._input(_key(k, false))
	m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, Vector2(5, 5)))    # swing at nothing
	for i in 3:
		m._process(1.0 / 30.0)
	s.move_dy = -1                    # the save is written mid-walk and mid-swing, whatever the terrain allowed
	s.attack_on = true
	m.quick_save()
	m._input(_key(key, false))
	m._input(_mouse(MOUSE_BUTTON_LEFT, false))
	m.quick_load()                    # the loaded sim still carries the move / attack intents from the save
	var at := Vector2i(m.sim.hero_x, m.sim.hero_y)
	for i in 30:
		m._process(1.0 / 30.0)
	t.check(m.sim.move_dx == 0 and m.sim.move_dy == 0, "loaded move intent kept (%d, %d)" % [m.sim.move_dx, m.sim.move_dy])
	t.check(Vector2i(m.sim.hero_x, m.sim.hero_y) == at, "hero walked on after load with no key held")
	t.check(not m.sim.attack_on and m.sim.hero_gather < 0, "hero kept attacking/gathering after load")
	m.queue_free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(m.quick_path))
