extends RefCounted
## Menu bar lane tests (2026-12-05): the 1-9 bar opens menus (1 Build, 2 Command mode, 3 Map, 4 People, 5 Tech,
## 6 Economy, 7 Trade, 8 Army, 9 More), the Build picker puts a building in your hand, the recent strip + wheel,
## locked slots and their hints, the registry adapter for lanes not merged yet, old saves' hotbar -> recent.

const MenuRegistry = preload("res://ui/menu_registry.gd")
const Defs = preload("res://sim/defs.gd")
const Contract = preload("res://ui/contract.gd")
const MI = preload("res://game/art/menu_icons.gd")
const Px = preload("res://game/art/px.gd")

# --- helpers ---------------------------------------------------------------------------------------------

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
	m.save_dir = t.tmp_dir + "menubar_saves/"
	m.worlds_dir = t.tmp_dir + "menubar_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	return m

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _wheel(m, down: bool, ctrl := false) -> void:
	m._unhandled_input(_mouse(MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP, true, Vector2.ZERO, ctrl))

func _click() -> InputEventMouseButton:
	return _mouse(MOUSE_BUTTON_LEFT, true)

func _queued(m, type: String) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == type:
			out.append(c)
	return out

## Pick `kind` in the Build picker the way a player does: E opens it, a click on the tile holds it.
## (lane buildmode: 1 = Build mode with its docked picker; E keeps the full picker for the hand.)
func _pick(m, kind: String) -> void:
	if not m.inventory.is_open():
		_tap(m, KEY_E)
	m.inventory._on_tile_input(_click(), kind)

# --- registry (pure) ----------------------------------------------------------------------------------------

class FakeScreen extends RefCounted:
	var opened := false
	var arg = null
	var unlocked := true
	func open(a = null) -> void:
		opened = true
		arg = a
	func close() -> void:
		opened = false
	func is_open() -> bool:
		return opened
	func menu_unlocked() -> bool:
		return unlocked
	func menu_hint() -> String:
		return "Found a town first"

class Owner extends RefCounted:
	var econ_screen = null

func test_registry_fixed_order_and_locks(t) -> void:
	var r = MenuRegistry.new()
	t.check(r.entries.size() == 9, "9 slots")
	t.check(r.ORDER == ["build", "command", "map", "people", "tech", "economy", "trade", "army", "more"], "fixed order: %s" % [r.ORDER])
	for i in 9:
		t.check(not r.is_unlocked(i) and r.hint(i) != "", "an unwired slot %d is locked with a hint" % i)
		t.check(r.press(i) == "locked", "an unwired slot %d does not open" % i)
	var opened := [0]
	var state := [false]
	r.register("map", {"open": func(): state[0] = true; opened[0] += 1, "close": func(): state[0] = false,
		"is_open": func(): return state[0]})
	t.check(r.is_unlocked(2) and r.hint(2) == "", "registered map unlocked")
	t.check(r.press(2) == "opened" and state[0] and r.open_slot() == 2, "press opens")
	t.check(r.press(2) == "closed" and not state[0] and r.open_slot() == -1, "same slot again closes")
	var ran := [0]
	r.register("more", {"open": func(): ran[0] += 1})
	t.check(r.press(8) == "ran" and ran[0] == 1 and r.open_slot() == -1, "an action entry runs and stays closed")
	# Opening one closes the other.
	var state2 := [false]
	r.register("people", {"open": func(): state2[0] = true, "close": func(): state2[0] = false, "is_open": func(): return state2[0]})
	r.press(2)
	r.press(3)
	t.check(state2[0] and not state[0], "opening People closed Map")
	t.check(r.close_all() and not state2[0], "close_all closes")
	t.check(not r.close_all(), "close_all with nothing open = false")
	# Army / trade style lock: unlocked() false keeps the hint.
	r.register("army", {"open": func(): pass, "unlocked": func(): return false, "hint": MenuRegistry.HINT_ARMY})
	t.check(r.press(7) == "locked" and r.hint(7) == MenuRegistry.HINT_ARMY, "army locked: %s" % r.hint(7))

func test_registry_adapter_noop_when_lane_missing(t) -> void:
	var r = MenuRegistry.new()
	var o := Owner.new()
	var plain := RefCounted.new()          # no such member at all (lane not merged into main)
	r.register("command", MenuRegistry.member_entry(plain, "command_mode", MenuRegistry.HINT_COMING))
	r.register("economy", MenuRegistry.member_entry(o, "econ_screen", MenuRegistry.HINT_COMING, func(): return "SIM"))
	t.check(not r.is_unlocked(1) and r.hint(1) == "Coming soon", "missing member: locked, coming hint (%s)" % r.hint(1))
	t.check(r.press(1) == "locked" and not r.is_open(1), "missing member: press is a no-op")
	r.close(1)                              # no crash
	t.check(not r.is_unlocked(5) and r.press(5) == "locked", "null member: locked")
	# The lane lands: the member appears and the same entry starts working (merge order doesn't matter).
	var f := FakeScreen.new()
	o.econ_screen = f
	t.check(r.is_unlocked(5), "member present: unlocked")
	t.check(r.press(5) == "opened" and f.opened and f.arg == "SIM", "opens with the arg getter (%s)" % [f.arg])
	t.check(r.open_slot() == 5 and r.press(5) == "closed" and not f.opened, "closes")
	f.unlocked = false
	t.check(not r.is_unlocked(5) and r.hint(5) == "Found a town first", "menu_unlocked()/menu_hint() keep it locked")

# --- in the game ---------------------------------------------------------------------------------------------

## Which screen each unlocked slot opens (index -> is-open check).
func _screens(m) -> Dictionary:
	return {
		0: func(): return m.build_mode.is_active(),   # lane buildmode: 1 = Build mode
		2: func(): return m.map_view.visible,
		3: func(): return m.overview.is_open(),
		4: func(): return m.tech_screen.is_open(),
		7: func(): return m.army_screen.is_open(),   # army-ui (v0.2.0)
		8: func(): return m.menu_bar.more_open(),
	}

func scene_test_keys_open_and_close_each_menu(t) -> void:
	var m = _new_main(t)
	var keys := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]
	var sc := _screens(m)
	for i in sc:
		_tap(m, keys[i])
		t.check(bool(sc[i].call()) and m.menus.open_slot() == i, "key %d did not open its menu (open slot %d)" % [i + 1, m.menus.open_slot()])
		m.menu_bar.sync_open()
		t.check(m.menu_bar.slots[i].theme_type_variation == &"SlotSelected", "slot %d not drawn open" % (i + 1))
		_tap(m, keys[i])
		t.check(not bool(sc[i].call()) and m.menus.open_slot() == -1, "key %d again did not close it" % (i + 1))
	# Switching: Map open, 4 -> People open and Map closed.
	_tap(m, KEY_3)
	_tap(m, KEY_4)
	t.check(m.overview.is_open() and not m.map_view.visible, "4 with the map open did not switch to People")
	# Clicks do the same as keys.
	m.menu_bar.slot_pressed.emit(3)
	t.check(not m.overview.is_open(), "a click on the open slot did not close it")
	m.menu_bar.slot_pressed.emit(4)
	t.check(m.tech_screen.is_open(), "a click did not open Tech")
	_tap(m, KEY_5)
	# Digits while typing in the console stay in the console.
	_tap(m, KEY_T)
	_tap(m, KEY_3)
	t.check(m.console.is_open() and not m.map_view.visible, "3 in the console opened the map")
	_tap(m, KEY_ESCAPE)
	# 1-9 never select people or clear them: a menu key leaves the colonist selection alone (lane orders rule).
	t.check(not m.hud_colony.has_method("set_hotbar"), "the old hotbar API is still there")
	m.queue_free()

func scene_test_esc_closes_open_menu_first(t) -> void:
	var m = _new_main(t)
	for k in [KEY_1, KEY_3, KEY_4, KEY_5, KEY_9]:
		_tap(m, k)
		t.check(m.menus.open_slot() >= 0, "key %d opened nothing" % (k - KEY_0))
		_tap(m, KEY_ESCAPE)
		t.check(m.menus.open_slot() == -1 and not m.hud.menu_open(), "Esc did not close menu %d first (pause menu %s)" % [k - KEY_0, m.hud.menu_open()])
	_tap(m, KEY_ESCAPE)
	t.check(m.hud.menu_open(), "Esc with nothing open no longer opens the pause menu")
	_tap(m, KEY_ESCAPE)
	m.queue_free()

func scene_test_build_pick_hand_place_and_q(t) -> void:
	var m = _new_main(t)
	var s = m.sim
	t.check(m.build_kind == "" and m.recent.is_empty(), "a new game starts with an empty hand (%s)" % m.build_kind)
	_tap(m, KEY_E)   # lane buildmode: E = the full picker (1 = Build mode, tests/test_build_mode.gd)
	t.check(m.inventory.is_open(), "E did not open the Build picker")
	m.inventory._on_tile_input(_click(), "campfire")
	t.check(m.build_kind == "campfire" and not m.inventory.is_open(), "a click on Campfire did not put it in hand and close the picker")
	t.check(m.recent.is_empty(), "a pick from an empty hand filled the off-hand: %s" % [m.recent])
	t.check(not m.menu_bar.recent_box.visible, "empty off-hand slot shown")
	# Locked buildings can't be picked.
	if not Contract.is_unlocked(s, "smelter"):
		_pick(m, "smelter")
		t.check(m.build_kind == "campfire" and m.inventory.is_open(), "a locked smelter was picked")
		_tap(m, KEY_E)
	# Left-click places it (within reach): simp-a one place rule.
	m._process(0.0)                           # camera on the hero first (tile_to_screen reads it)
	var h: Vector2i = s.hero_tile()
	var spot := Vector2i(-1, -1)
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if spot.x < 0 and Defs.tile_dist(p, h) >= 2 and s.placement_error("campfire", p.x, p.y) == "" and m.building_at(p) == 0:
				spot = p
	if spot.x >= 0:
		m.mouse_override = m.tile_to_screen(spot)
		m._process(0.0)
		m._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true, m.mouse_override))   # simp-a: left places
		m._input(_mouse(MOUSE_BUTTON_LEFT, false))
		t.check(_queued(m, "place").size() == 1, "left-click with a campfire in hand did not place")
	else:
		t.check(false, "no campfire spot near the hero")
	_tap(m, KEY_Q)
	t.check(m.build_kind == "" and m.recent == ["campfire"], "Q did not empty the hand into the off-hand: %s" % [m.recent])
	t.check(m.menu_bar.recent_box.visible, "off-hand slot hidden while it holds a building")
	# E opens the same Build picker (decision: E = Build).
	_tap(m, KEY_E)
	t.check(m.inventory.is_open() and m.menus.open_slot() == 0, "E did not open Build")
	_tap(m, KEY_E)
	t.check(not m.inventory.is_open(), "E did not close Build")
	m.queue_free()

func scene_test_recent_strip_and_wheel(t) -> void:
	# Lane qol (12-08): the recent strip is ONE off-hand slot (Minecraft): a pick puts the building held before
	# there; F, the wheel (with a building in hand) and a click on the slot swap hand and off-hand.
	var m = _new_main(t)
	for k in ["storage", "campfire", "shelter"]:
		_pick(m, k)
	t.check(m.recent == ["campfire"] and m.build_kind == "shelter", "off-hand = the one held before: %s" % [m.recent])
	t.check(m.menu_bar.recent_box.visible and m.menu_bar._recent_slots.size() == 1, "one off-hand slot shown")
	_wheel(m, true)
	t.check(m.build_kind == "campfire" and m.recent == ["shelter"], "wheel down swaps (%s / %s)" % [m.build_kind, m.recent])
	_wheel(m, false)
	t.check(m.build_kind == "shelter" and m.recent == ["campfire"], "wheel up swaps back (%s / %s)" % [m.build_kind, m.recent])
	_tap(m, KEY_F)
	t.check(m.build_kind == "campfire" and m.recent == ["shelter"], "F swaps (%s / %s)" % [m.build_kind, m.recent])
	var z = m.zoom
	_wheel(m, true, true)
	t.check(m.zoom != z and m.build_kind == "campfire", "Ctrl+wheel did not zoom (or changed the hand)")
	# A click on the off-hand slot swaps.
	m.menu_bar.recent_pressed.emit("shelter")
	t.check(m.build_kind == "shelter" and m.recent == ["campfire"], "click on the off-hand did not swap: %s" % [m.recent])
	# Re-picking the held building changes nothing; the slot never holds more than one.
	_pick(m, "shelter")
	t.check(m.recent == ["campfire"], "re-pick of the held building: %s" % [m.recent])
	for e in Contract.catalog():
		m.set_hand(String(e.id))
	t.check(m.recent.size() == 1, "off-hand holds more than one: %s" % [m.recent])
	# Empty hand: the wheel does nothing; F takes the off-hand into the hand.
	_tap(m, KEY_Q)
	var off: String = String(m.recent[0])
	_wheel(m, true)
	t.check(m.build_kind == "", "the wheel with an empty hand picked something up (%s)" % m.build_kind)
	_tap(m, KEY_F)
	t.check(m.build_kind == off and m.recent.is_empty(), "F with an empty hand did not take the off-hand (%s / %s)" % [m.build_kind, m.recent])
	m.queue_free()

func scene_test_locked_menus_show_hint(t) -> void:
	var m = _new_main(t)
	m.hud_colony.refresh(m.sim, 0)
	for pair in [[6, KEY_7, "Meet another civilization to trade"]]:
		var i: int = pair[0]
		_tap(m, pair[1])
		t.check(m.menus.open_slot() == -1, "locked slot %d opened something" % (i + 1))
		t.check(m.menu_bar.hint_box.visible and String(pair[2]) in m.menu_bar.hint_label.text.replace("\n", " "),
			"slot %d hint not shown: '%s'" % [i + 1, m.menu_bar.hint_label.text])
		t.check(m.menu_bar._locks[i].visible and String(pair[2]) in m.menu_bar.slots[i].tooltip_text,
			"slot %d lock mark / tooltip hint missing ('%s')" % [i + 1, m.menu_bar.slots[i].tooltip_text])
	# A click on a locked slot: the same hint, nothing opens.
	m.menu_bar.hint_box.visible = false
	m.menu_bar.slot_pressed.emit(6)
	t.check(m.menu_bar.hint_box.visible and m.menus.open_slot() == -1, "click on locked Trade")
	# army-ui (v0.2.0): the Army slot (8) is open from the start: 8 opens the Army screen, 8 again closes it.
	t.check(m.menus.is_unlocked(7) and not m.menu_bar._locks[7].visible, "Army slot still locked")
	_tap(m, KEY_8)
	t.check(m.menus.open_slot() == 7 and m.army_screen.is_open(), "8 did not open the Army screen (slot %d)" % m.menus.open_slot())
	_tap(m, KEY_8)
	t.check(m.menus.open_slot() == -1 and not m.army_screen.is_open(), "8 again did not close the Army screen")
	# Command mode / Economy: lanes not on this branch = "Coming soon"; once merged (main has the member) they open.
	for pair in [[1, "command"], [5, "econ_screen"]]:
		var i: int = pair[0]
		var there: bool = String(pair[1]) in m and m.get(String(pair[1])) != null
		if there and i == 5:   # lane econui: the economy window locks until the colony is chartered (stage 4)
			t.check(m.menus.is_unlocked(i) == m.econ_chartered() and (m.econ_chartered() or m.menus.hint(i) == MenuRegistry.HINT_ECONOMY),
				"slot 6: economy lock follows the charter (hint '%s')" % m.menus.hint(i))
		elif there:
			t.check(m.menus.is_unlocked(i), "slot %d: %s is merged but locked" % [i + 1, pair[1]])
		else:
			t.check(not m.menus.is_unlocked(i) and m.menus.hint(i) == "Coming soon" and m.menus.press(i) == "locked",
				"slot %d without %s is not a clean 'Coming soon' no-op" % [i + 1, pair[1]])
	m.queue_free()

func scene_test_old_shortcuts_still_work(t) -> void:
	var m = _new_main(t)
	for pair in [[KEY_M, 2], [KEY_TAB, 3], [KEY_R, 4], [KEY_E, 0]]:
		_tap(m, pair[0])
		t.check(m.menus.open_slot() == pair[1], "key %s opened slot %d, want %d" % [OS.get_keycode_string(pair[0]), m.menus.open_slot(), pair[1]])
		_tap(m, pair[0])
		t.check(m.menus.open_slot() == -1, "key %s did not close" % OS.get_keycode_string(pair[0]))
	_tap(m, KEY_SLASH)
	t.check(m.console.is_open(), "/ no longer opens the console")
	_tap(m, KEY_ESCAPE)
	m.queue_free()

func scene_test_more_popup_actions(t) -> void:
	var m = _new_main(t)
	_tap(m, KEY_9)
	t.check(m.menu_bar.more_open() and m.menu_bar.more_buttons.size() == 6, "More popup with 6 rows")
	m.menu_bar.more_buttons["console"].pressed.emit()
	t.check(m.console.is_open() and not m.menu_bar.more_open(), "More > Console")
	_tap(m, KEY_ESCAPE)
	_tap(m, KEY_9)
	m.menu_bar.more_buttons["overview"].pressed.emit()
	t.check(m.overview.is_open() and not m.menu_bar.more_open(), "More > Overview")
	_tap(m, KEY_ESCAPE)
	_tap(m, KEY_9)
	m.menu_bar.more_buttons["help"].pressed.emit()
	t.check(m.hud_survival.help.visible, "More > Controls did not show the controls card")
	_tap(m, KEY_9)
	m.menu_bar.more_buttons["save"].pressed.emit()
	t.check(DirAccess.dir_exists_absolute(m.save_dir) and DirAccess.get_files_at(m.save_dir).size() > 0, "More > Save wrote nothing")
	_tap(m, KEY_9)
	m.menu_bar.more_buttons["options"].pressed.emit()
	t.check(m.hud.menu_open(), "More > Options did not open the options")
	_tap(m, KEY_ESCAPE)
	_tap(m, KEY_ESCAPE)
	t.check(not m.hud.menu_open(), "options still open after Esc Esc")
	m.queue_free()

func scene_test_old_save_hotbar_into_recent(t) -> void:
	var m = _new_main(t)
	var meta: Dictionary = m.world_store.create_world("Old Hotbar", m.sim.seed, 1, "Tessan")
	m._enter_world(meta.id, meta)
	t.check(m.save_world() == "", "save_world failed")
	# An old world: the 9-slot hotbar + selected slot in meta.json.
	var old: Dictionary = m.world_store.world_meta(meta.id)
	old.erase("recent")
	old.erase("hand")
	old["hotbar"] = ["sawmill", "", "storage", "nope", "", "", "", "", "campfire"]
	old["slot"] = 8
	m.world_store.save_meta(old)
	t.check(m.play_world(meta.id), "play_world failed")
	t.check(m.recent == ["campfire"], "old hotbar -> off-hand (selected first): %s" % [m.recent])
	t.check(m.build_kind == "", "an old save loads with an empty hand (%s)" % m.build_kind)
	# Saving writes the new keys and drops the old ones; a reload keeps hand + strip.
	m.set_hand("storage", false)
	t.check(m.save_world() == "", "save_world failed (2)")
	var back: Dictionary = m.world_store.world_meta(meta.id)
	t.check(back.get("recent", []) == ["campfire"] and String(back.get("hand", "")) == "storage"
		and not back.has("hotbar") and not back.has("slot"), "new meta keys: %s" % [back])
	m.set_hand("")
	m.recent = []
	t.check(m.play_world(meta.id), "play_world failed (2)")
	t.check(m.recent == ["campfire"] and m.build_kind == "storage", "reload lost hand/recent: %s %s" % [m.recent, m.build_kind])
	t.check(m.recent_from_meta({"recent": ["shelter", "bogus", "shelter", 5]}) == ["shelter"], "recent validated + deduped")
	t.check(m.recent_from_meta({"recent": ["storage", "shelter", "farm"]}, "storage") == ["shelter"], "menu-bar-era recent: the hand is skipped, the next one kept")
	m.world_store.delete_world(meta.id)
	m.queue_free()

func scene_test_bar_redraws_only_on_change(t) -> void:
	var m = _new_main(t)
	var hc = m.hud_colony
	for i in 12:                              # settle (containers sort a frame late; the name fade ends)
		m.menu_bar._process(0.5)
		hc._process(0.5)
	var before: int = hc.cache_renders
	for i in 30:
		m.menu_bar._process(0.016)
		hc._process(0.016)
	t.check(hc.cache_renders == before, "the cached bar re-rendered %d times with nothing changing" % (hc.cache_renders - before))
	t.check(m.menu_bar.get_parent() == hc._hotbar_col.get_parent() and hc._hotbar_col == m.menu_bar, "the menu bar is not the cached bottom column")
	_tap(m, KEY_3)
	for i in 3:
		m.menu_bar._process(0.016)
		hc._process(0.016)
	t.check(hc.cache_renders > before, "opening a menu did not re-render the cached bar")
	_tap(m, KEY_3)
	m.queue_free()

## Lane cit-ui: in a citizens world slot 4 = People (families) and slot 6 = Government; every other slot and key is
## unchanged, and the names stay the fixed bar's (a citizens-off world keeps exactly today's entries: test_gov_screen).
func scene_test_citizens_on_bar_keys(t) -> void:
	var SimS = load("res://sim/sim.gd")
	SimS.citizens_new_worlds = true
	var m = _new_main(t)
	SimS.citizens_new_worlds = false
	m.sim.step()
	m.cit_ui.sync()
	var names: Array = []
	for i in MenuRegistry.SLOTS:
		names.append(String(m.menus.entry(i).get("name", "")))
	t.check(names == ["Build", "Command mode", "Map", "People", "Tech", "Government", "Trade", "Army", "More"], "bar names %s" % str(names))
	# lane cit-ui2: slot 6 draws its own hall icon; the coin stack stays Economy's
	t.check(String(m.menus.entry(5).get("icon", "")) == "government", "slot 6 icon id %s" % m.menus.entry(5).get("icon", ""))
	var gi: Texture2D = MI.texture("government")
	t.check(gi != null and gi.get_width() == 16 and gi.get_height() == 16, "government icon 16x16")
	if gi != null:
		var a: Image = MI.image("government")
		t.check(a.get_used_rect().size.x >= 12 and Px.digest(a) != Px.digest(MI.image("economy")), "government icon drawn and not the coin")
	var keys := [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]
	var sc := _screens(m)
	sc[3] = func(): return m.cit_ui.people.is_open()
	sc[5] = func(): return m.cit_ui.gov.is_open()
	for i in sc:
		_tap(m, keys[i])
		t.check(bool(sc[i].call()) and m.menus.open_slot() == i, "citizens on: key %d did not open its menu (open %d)" % [i + 1, m.menus.open_slot()])
		_tap(m, keys[i])
		t.check(not bool(sc[i].call()) and m.menus.open_slot() == -1, "citizens on: key %d again did not close it" % (i + 1))
	_tap(m, KEY_G)
	t.check(m.cit_ui.gov.is_open(), "G opens the Government screen")
	_tap(m, KEY_TAB)
	t.check(m.cit_ui.people.is_open() and not m.cit_ui.gov.is_open(), "Tab switches to People")
	_tap(m, KEY_ESCAPE)
	t.check(m.menus.open_slot() == -1 and not m.hud.menu_open(), "Esc closes People before the pause menu")
	m.queue_free()
