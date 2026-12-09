extends RefCounted
## Lane qol (2026-12-08): Owen's small requests of 12-06 evening, the parts built in main / menu bar / sleep / map:
## speed keys (already there: P, - / =, 1x..3x), the one off-hand slot, sleep through the night, zoom out past the
## farthest world zoom into the map (and back). Sub-lanes have their own files (test_qol_alerts / _zones / _wp).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SleepNode = preload("res://game/sleep.gd")
const MapView = preload("res://game/map_view.gd")

func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _wheel(m, down: bool, ctrl := false) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP
	e.pressed = true
	e.ctrl_pressed = ctrl
	m._unhandled_input(e)

## A finished shelter right next to the hero (so hero_near_shelter() holds). True if one was placed.
func _shelter_by_hero(s) -> bool:
	var h: Vector2i = s.hero_tile()
	for r in range(2, 9):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				var id: int = s.colony.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					s.colony.debug_complete(id)
					if s.hero_near_shelter():
						return true
	return s.hero_near_shelter()

# --- 1. speed (existing: verify it) -------------------------------------------------------------------------

func scene_test_qol_speed_keys(t) -> void:
	var m = t._new_main()
	var s = m.sim
	for i in 4:
		_tap(m, KEY_EQUAL)
	s.apply_due()
	t.check(s.speed == 3, "= x4 should cap at 3x (got %d)" % s.speed)
	for i in 4:
		_tap(m, KEY_MINUS)
	s.apply_due()
	t.check(s.speed == 1, "- x4 should floor at 1x (got %d)" % s.speed)
	_tap(m, KEY_P)
	s.apply_due()
	t.check(s.paused, "P did not pause")
	_tap(m, KEY_P)
	s.apply_due()
	t.check(not s.paused, "P again did not unpause")
	m.queue_free()

# --- 2. off-hand --------------------------------------------------------------------------------------------

func scene_test_qol_off_hand(t) -> void:
	var m = t._new_main()
	t.check(m.RECENT_MAX == 1 and m.menu_bar.RECENT_MAX == 1, "off-hand is one slot")
	m.set_hand("storage")
	m.set_hand("shelter")
	t.check(m.build_kind == "shelter" and m.recent == ["storage"], "pick: hand shelter, off-hand storage (%s %s)" % [m.build_kind, m.recent])
	_tap(m, KEY_F)
	t.check(m.build_kind == "storage" and m.recent == ["shelter"], "F swaps (%s %s)" % [m.build_kind, m.recent])
	_wheel(m, true)
	t.check(m.build_kind == "shelter" and m.recent == ["storage"], "wheel swaps (%s %s)" % [m.build_kind, m.recent])
	t.check(m.menu_bar.recent_box.visible and m.menu_bar._recent_icons[0].texture != null, "off-hand slot not drawn")
	t.check("Off-hand" in String(m.menu_bar._recent_slots[0].tooltip_text), "off-hand tooltip: '%s'" % m.menu_bar._recent_slots[0].tooltip_text)
	_tap(m, KEY_Q)
	t.check(m.build_kind == "" and m.recent == ["shelter"], "Q stows the hand in the off-hand (%s %s)" % [m.build_kind, m.recent])
	t.check(m.menu_bar.recent_box.visible, "off-hand hidden with an empty hand")
	_tap(m, KEY_F)
	t.check(m.build_kind == "shelter" and m.recent.is_empty(), "F from an empty hand takes the off-hand (%s %s)" % [m.build_kind, m.recent])
	# Old meta (9 recent, hand at the front): the off-hand is the next one, the hand stays.
	t.check(m.recent_from_meta({"recent": ["sawmill", "storage", "farm"], "hand": "sawmill"}, "sawmill") == ["storage"], "old 9-strip -> off-hand")
	m.queue_free()

# --- 3. sleep -----------------------------------------------------------------------------------------------

func test_qol_sleep_query(t) -> void:
	var s = Sim.new(); s.new_game(5150)
	s.day_time = Defs.NIGHT_START / 2
	t.check(not SleepNode.can_sleep(s), "can sleep in the day")
	s.day_time = Defs.NIGHT_START + 30
	t.check(_shelter_by_hero(s), "test setup: no shelter spot by the hero")
	for a in s.colony.agents:
		a.inside = false
	t.check(not SleepNode.can_sleep(s), "can sleep with colonists outside")
	t.check(SleepNode.wake_reason(s, s.hero_hp).begins_with("Woke up: someone"), "wake reason (outside): %s" % SleepNode.wake_reason(s, s.hero_hp))
	for a in s.colony.agents:
		a.inside = true
	t.check(SleepNode.can_sleep(s), "can't sleep: night, all inside, hero by a shelter")
	t.check(SleepNode.wake_reason(s, s.hero_hp) == "", "wake reason while sleep is fine: %s" % SleepNode.wake_reason(s, s.hero_hp))
	t.check(SleepNode.wake_reason(s, s.hero_hp + 1).contains("hurt"), "hurt does not wake")
	s.hero_down = 10
	t.check(not SleepNode.can_sleep(s), "can sleep while knocked out")
	s.hero_down = 0
	s.day_time = 5
	t.check(SleepNode.wake_reason(s, s.hero_hp) == "Good morning.", "dawn does not wake")

func scene_test_qol_sleep_runs_fast_and_exact(t) -> void:
	var m = t._new_main()
	var s = m.sim
	s.day_time = Defs.NIGHT_START + 30
	t.check(_shelter_by_hero(s), "test setup: no shelter spot by the hero")
	for a in s.colony.agents:
		a.inside = true
	# A twin sim from the same save state steps the same ticks the plain way: the hashes must match.
	var twin = Sim.new()
	twin.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(twin.state_hash() == s.state_hash(), "test setup: the twin does not start equal")
	m.sleep._check_t = 0.0
	m.sleep._process(0.0)
	t.check(m.sleep.offer_visible and m.sleep._offer.visible, "Sleep card not offered")
	_tap(m, KEY_Z)
	t.check(m.sleep.sleeping, "Z did not start sleep")
	var t0: int = s.tick
	m._process(1.0 / 60.0)
	var stepped: int = s.tick - t0
	t.check(stepped > 3, "asleep: only %d ticks in a 1/60 s frame (1x = 0.5)" % stepped)
	t.check(stepped <= SleepNode.SLEEP_MAX_STEPS, "asleep: %d ticks in a frame > cap" % stepped)
	if twin != null:
		while twin.tick < s.tick:
			twin.step()
		t.check(twin.state_hash() == s.state_hash(), "sleeping changed the simulation (hash differs from plain stepping)")
	# Any key wakes (and does nothing else).
	if m.sleep.sleeping:
		m.sleep._input(_key(KEY_W))
		t.check(not m.sleep.sleeping and m.sleep.woke_reason == "You got up.", "a key did not wake: %s" % m.sleep.woke_reason)
	else:
		t.check(m.sleep.woke_reason != "", "woke without a reason")
	# Daytime: forced asleep, the first chunk wakes with "Good morning." and stops the fast steps.
	s.day_time = 10
	m.sleep.sleeping = true
	m.sleep._hp0 = s.hero_hp
	t0 = s.tick
	m._process(1.0 / 60.0)
	t.check(not m.sleep.sleeping and m.sleep.woke_reason == "Good morning.", "dawn did not wake: %s" % m.sleep.woke_reason)
	t.check(s.tick - t0 <= 12, "kept stepping fast after waking: %d" % (s.tick - t0))
	m.queue_free()

# --- 8. zoom out past the farthest zoom slides into the map -------------------------------------------------

func scene_test_qol_zoom_into_map(t) -> void:
	var m = t._new_main()
	m._process(0.0)
	m._set_zoom(m.ZOOM_MIN)
	var c: Array = m.screen_to_world(m.screen_center())
	_wheel(m, true, true)                   # a fast scroll: the notch right after reaching the floor stops there
	t.check(not m.map_view.visible, "a fast scroll overshot into the map (no beat at the farthest zoom)")
	m._now += 0.3                           # a beat later, Ctrl+wheel down at the farthest zoom
	_wheel(m, true, true)
	t.check(m.map_view.visible, "Ctrl+wheel past the farthest zoom did not open the map")
	t.check(m.menus.open_slot() == m.menus.slot_of("map"), "the map opened outside the menu bar's state")
	var w := float(Defs.WORLD_W)
	var dx := fposmod(m.map_view.mcx - float(c[0]) / Defs.TILE_PX + w * 0.5, w) - w * 0.5
	t.check(absf(dx) < 1.0 and absf(m.map_view.mcy - float(c[1]) / Defs.TILE_PX) < 1.0, "map not centred where the world was (%.1f, %.1f)" % [dx, m.map_view.mcy])
	t.check(is_equal_approx(m.map_view.ppt, float(MapView.ZOOMS[-1])) and is_equal_approx(m.map_view.ppt, Defs.TILE_PX * m.ZOOM_MIN), "map does not open at the world's scale (ppt %.2f)" % m.map_view.ppt)
	t.check(m.world_root.visible and m.map_view.modulate.a < 0.5, "the map should fade in over the world")
	m._process(0.016)
	t.check(m.world_root.visible, "a frame mid-slide hid the world under the fading map")
	m._map_slide.custom_step(1.0)           # finish the slide
	m._process(0.016)
	t.check(not m.world_root.visible and m.map_view.modulate.a > 0.99, "after the slide the world should hide under the map")
	t.check(is_equal_approx(m.map_view.ppt, float(MapView.ZOOMS[-2])) and not m.map_view.at_closest_zoom(), "the slide should ease one map step out (ppt %.2f)" % m.map_view.ppt)
	# Wheel in on the map: one step back to its closest zoom, one more = back to the world.
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_WHEEL_UP
	e.pressed = true
	e.position = m.map_view.size * 0.5
	m._map_input(e)
	t.check(m.map_view.visible and m.map_view.at_closest_zoom(), "wheel up on the map did not zoom in")
	m._map_input(e)
	m._map_slide.custom_step(1.0)
	t.check(not m.map_view.visible and m.world_root.visible and is_equal_approx(m.zoom, m.ZOOM_MIN), "wheel up at the map's closest zoom did not return to the world")
	t.check(m.menus.open_slot() == -1, "menu bar still thinks the map is open")
	m.queue_free()

# --- 4. death waypoint: the real Options setting (lane qol-alerts) reaches the sim (lane qol-wp) --------------

func scene_test_qol_death_waypoint_setting_end_to_end(t) -> void:
	var m = t._new_main()
	var s = m.sim
	t.check(m.settings.death_waypoint == true and s.explore.ko_auto, "defaults: setting on, sim flag on")
	m.settings.death_waypoint = false
	m._process(0.0)
	s.apply_due()
	if s.explore.ko_auto:
		s.step()
	t.check(not s.explore.ko_auto, "Options 'Death waypoint' off did not reach the sim")
	s.explore.knocked_out(10, 10)
	var ko := 0
	for w in s.explore.waypoints:
		if w.auto == "ko":
			ko += 1
	t.check(ko == 0, "a knockout still made a death waypoint with the setting off")
	m.settings.death_waypoint = true
	m._process(0.0)
	s.step()
	t.check(s.explore.ko_auto, "setting back on did not reach the sim")
	m.queue_free()
