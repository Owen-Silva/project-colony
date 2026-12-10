extends RefCounted
## Lane landing-laws: the Landing laws card (ui/landing_laws.gd) at the start of a NEW citizens world. Opens once,
## holds the sim still, a pick sends the preset's cit_law commands, Esc = Balanced = nothing sent; loads, citizens-off
## and sandbox worlds never show it. The preset lines are built from the preset values (gov_screen PRESETS).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const LandingLaws = preload("res://ui/landing_laws.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")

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

func _new_main(t, tag: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "landing_%s_saves/" % tag
	m.worlds_dir = t.tmp_dir + "landing_%s_worlds/" % tag
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	return m

## Create New World through main's real path (_on_new_world), citizens on or off for that world only.
func _new_world(m, citizens: bool, sandbox := false) -> String:
	var meta: Dictionary = m.world_store.create_world("Landing", 4242, Defs.Difficulty.CHILL, "")
	if sandbox:
		meta["world_type"] = "sandbox"
		meta["sandbox_start"] = "empty"
		meta["instant_build"] = true
		m.world_store.save_meta(meta)
	Sim.citizens_new_worlds = citizens
	m.prefs.citizens = citizens   # lane cit-bal: main's Create New World reads the saved setting (/citizens on|off)
	m._on_new_world(String(meta.id))
	Sim.citizens_new_worlds = false
	return String(meta.id)

func _frames(m, n: int) -> void:
	for i in n:
		m._process(0.05)

func _queued_laws(m) -> Array:
	var out: Array = []
	for c in m.sim._queue:
		if c.get("type") == "cit_law":
			out.append(c)
	return out

func test_preset_lines_built_from_values(t) -> void:
	for p in GovScreen.PRESETS:
		var line := GovScreen.preset_line(p[2])
		t.check(line != "" and line.contains(EUI.pct(int(p[2]["levy"]))), "%s line names its levy: %s" % [p[0], line])
	t.check(GovScreen.preset_line({"rations": "equal", "levy": 4000, "shelter_grant": 1}).begins_with("Everyone eats"),
		"the line follows the values, not prose")
	t.check(GovScreen.preset_line({"rations": "off", "levy": 500, "shelter_grant": 0}).contains("no help with shelters"),
		"grant off said")
	var bal: Array = GovScreen.preset("balanced")
	var same := true
	for k in bal[2]:
		same = same and str(DC.LAW_DEFAULTS[k]) == str(bal[2][k])
	t.check(same, "Balanced = the sim's defaults (Esc sends nothing because of this)")
	t.check(GovScreen.preset_commands(bal[2], DC.LAW_DEFAULTS).is_empty(), "Balanced over the defaults: no command")
	var cc: Array = GovScreen.preset_commands(GovScreen.preset("common")[2], DC.LAW_DEFAULTS)
	t.check(cc.size() == 2 and cc[0]["type"] == "cit_law", "Common camp over the defaults: rations + levy (%d)" % cc.size())
	t.check(GovScreen.preset_commands(bal[2]).size() == 3, "no current laws given: every law (the Laws tab's Quick set)")

func scene_test_new_citizens_world_card_once_and_pick(t) -> void:
	var m = _new_main(t, "pick")
	var id := _new_world(m, true)
	var card = m.landing_laws
	t.check(m.sim.colony.cit != null and card.is_open(), "a new citizens world opens the Landing laws card")
	t.check(card.selected == "balanced" and (card.tiles["balanced"] as Button).button_pressed, "Balanced is pre-selected")
	t.check(not m.hud_survival.help.visible, "the controls card waits behind the laws")
	# Lane cit-crew2-land: the landing tick ran first, so the party and the crate are down behind the card.
	t.check(m.sim.tick == 1 and m.sim.colony.cit_host.landed, "the landing tick ran before the card (tick %d)" % m.sim.tick)
	t.check(m.sim.colony.agents.size() > 0 and m.sim.colony.cit_host.crate_store > 0,
		"the party (%d) and the crate are down behind the card" % m.sim.colony.agents.size())
	var t0: int = m.sim.tick
	_frames(m, 6)
	t.check(m.sim.tick == t0, "no tick runs while the card is open (tick %d -> %d)" % [t0, m.sim.tick])
	var rects: Array = m.hud.open_screen_rects()
	t.check(rects.has(card.panel.get_global_rect()), "the toast placer counts the card as a window")
	_tap(m, KEY_4)
	t.check(card.is_open() and m.menus.open_slot() == -1, "menu keys do nothing under the card")
	card.tiles["common"].pressed.emit()
	t.check(not card.is_open() and card.result == "common", "one click picks and closes")
	var q := _queued_laws(m)
	t.check(q.size() == 2 and card.sent.size() == 2, "Common camp sends its laws as commands (%d queued)" % q.size())
	t.check(int(q[0]["tick"]) == t0, "stamped with the current tick")
	t.check(m.hud_survival.help.visible, "the controls card shows once the laws are set")
	_frames(m, 4)
	t.check(m.sim.tick > t0, "the world runs after the pick")
	var laws := UiApi.laws(m.sim)
	t.check(str(laws["rations"]) == "equal" and int(laws["levy"]) == 4000, "the sim applied Common camp: %s" % laws)
	_frames(m, 4)
	t.check(not card.is_open(), "shown once")
	m.save_world()
	t.check(m.play_world(id) and not card.is_open(), "loading the world back shows no card")
	t.check(str(UiApi.laws(m.sim)["rations"]) == "equal", "the pick was saved like any law")
	m.queue_free()

func scene_test_landing_esc_is_balanced_and_keys(t) -> void:
	var m = _new_main(t, "esc")
	_new_world(m, true)
	var card = m.landing_laws
	t.check(card.is_open(), "open")
	_tap(m, KEY_ESCAPE)
	t.check(not card.is_open() and card.result == "balanced", "Esc = Balanced")
	t.check(card.sent.is_empty() and _queued_laws(m).is_empty(), "Esc sends nothing (Balanced = the defaults)")
	t.check(not m.hud.menu_open(), "that Esc did not also open the pause menu")
	_frames(m, 3)
	t.check(UiApi.laws(m.sim) == DC.LAW_DEFAULTS, "the sim keeps its default laws")
	# Keys: a second new world; Right moves the light, 3 picks Free families.
	_new_world(m, true)
	t.check(card.is_open(), "the next new world opens it again (once per world)")
	_tap(m, KEY_RIGHT)
	t.check(card.selected == "free", "Right lights the next card")
	_tap(m, KEY_ENTER)
	t.check(card.result == "free" and _queued_laws(m).size() == 3, "Enter picks the lit card: Free families, 3 laws")
	_new_world(m, true)
	_tap(m, KEY_1)
	t.check(card.result == "common", "1 picks the first card")
	m.queue_free()

func scene_test_landing_never_off_or_sandbox(t) -> void:
	var m = _new_main(t, "off")
	_new_world(m, false)
	t.check(m.sim.colony.cit == null and not m.landing_laws.is_open(), "citizens off: no card")
	_frames(m, 3)
	t.check(m.sim.tick > 0, "and the world runs")
	t.check(not m.landing_laws.open() and not m.landing_laws.is_open(), "open() refuses a world without citizens")
	_new_world(m, true, true)
	t.check(m.sim.colony.sandbox and not m.landing_laws.is_open(), "sandbox: no card")
	m.queue_free()
