extends RefCounted
## Lane cit-ui (plan phase 2 CIT-UI): the Government screen (slot 6 in a citizens world), the People screen (slot 4)
## and the bar staying exactly today's with citizens off. Commands go through main's queue; values shown are the sim's.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _new_main(t, citizens: bool):
	Sim.citizens_new_worlds = citizens
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "govscreen_saves/"
	m.worlds_dir = t.tmp_dir + "govscreen_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	Sim.citizens_new_worlds = false
	return m

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _steps(m, n: int) -> void:
	for i in n:
		m.sim.step()

func _press(root: Node, name: String) -> Button:
	var b: Button = root.find_child(name, true, false)
	if b != null and not b.disabled:
		b.pressed.emit()
	return b

## A public site next to the hero (placed straight on the colony: a player placement is public).
func _public_site(m) -> int:
	var s = m.sim
	var h: Vector2i = s.hero_tile()
	for dx in range(-8, 9):
		for dy in range(-8, 9):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.placement_error("storage", p.x, p.y) == "":
				return s.colony.place("storage", p.x, p.y)
	return 0

func test_crew_hint_text(t) -> void:
	t.check(GovScreen.crew_hint_text(0, 0, 0, 0, 0) == "", "no sites, no crew: no hint")
	var h := GovScreen.crew_hint_text(0, 0, 2, 0, 50)
	t.check(h.contains("2 public sites") and h.contains("Hire"), "sites waiting, no crew: %s" % h)
	t.check(GovScreen.crew_hint_text(3, 0, 2, 0, 50).contains("No volunteers"), "places open, none filled")
	t.check(GovScreen.crew_hint_text(3, 3, 0, 15, 10).contains("not enough"), "public food short of the crew's pay")
	t.check(GovScreen.crew_hint_text(3, 3, 1, 15, 40) == "", "crew hired and paid: no hint")

func test_kind_roles(t) -> void:
	t.check(UiApi.kind_role("storage") == "public" and UiApi.kind_role("town_hall") == "public", "depots and the hall are public")
	t.check(UiApi.kind_role("farm") == "private" and UiApi.kind_role("sawmill") == "private", "farms, workshops: families")
	t.check(UiApi.kind_role("house") == "dual" and UiApi.kind_role("mine") == "dual", "dual kinds")
	t.check(UiApi.kind_role("road") == "public", "a kind outside the citizens tables is a public work")
	t.check(not UiApi.on(null) and UiApi.crew(null).is_empty() and UiApi.family_ids(null).size() == 0, "null sim: empty reads")

func test_people_text(t) -> void:
	var c := {"home": 0, "plan": {"kind": "shelter", "state": "building", "site": 9, "reason": ""}, "job_counts": [1, 0, 0, 2, 1]}
	t.check(PeopleScreen.state_word(c) == "Building shelter", "state word: %s" % PeopleScreen.state_word(c))
	t.check(PeopleScreen.doing_text(c) == "1 in the works crew, 2 building, 1 idle", "doing: %s" % PeopleScreen.doing_text(c))
	t.check(PeopleScreen.home_text({"home_kind": ""}).begins_with("none yet"), "no home")
	t.check(PeopleScreen.home_text({"home_kind": "shelter", "home_dx": 5, "home_dy": -2}) ==
		"Shelter, 5 east and 2 north of the landing crate (tiles)", PeopleScreen.home_text({"home_kind": "shelter", "home_dx": 5, "home_dy": -2}))

## Citizens off: slots 4 and 6 are main's own entries (People = overview, Economy locked until the charter).
func scene_test_flag_off_bar_unchanged(t) -> void:
	var m = _new_main(t, false)
	t.check(m.cit_ui != null and not m.cit_ui.is_on(), "glue attached and off")
	var e6: Dictionary = m.menus.entry(5)
	t.check(e6.get("name") == "Economy" and e6.get("hint") == MenuRegistry.HINT_ECONOMY, "slot 6 is still Economy: %s" % e6.get("name"))
	t.check(m.menus.entry(3).get("name") == "People", "slot 4 name")
	_tap(m, KEY_4)
	t.check(m.overview.is_open() and not m.cit_ui.people.is_open(), "4 opens the old overview with citizens off")
	_tap(m, KEY_4)
	_tap(m, KEY_6)
	t.check(not m.cit_ui.gov.is_open() and not m.econ_screen.is_open(), "6 stays locked before the charter, no Government")
	t.check(not m.cit_ui.gov.is_processing() and not m.cit_ui.people.is_processing(), "closed screens do not process")
	m.queue_free()

func scene_test_gov_screen_citizens_on(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)                                   # the landing party arrives on the first step
	m.cit_ui.sync()
	t.check(m.cit_ui.is_on(), "glue on in a citizens world")
	t.check(m.menus.entry(5).get("name") == "Government", "slot 6 is Government: %s" % m.menus.entry(5).get("name"))
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	t.check(g.is_open() and m.menus.open_slot() == 5, "6 opens the Government screen")
	g.show_tab("crew")
	t.check(g.hire_button.visible and g.crew_slots_label.text == "0", "crew starts at 0 with the hire button shown")
	var site := _public_site(m)
	t.check(site > 0, "placed a public site")
	g.refresh()
	t.check(g.crew_hint.visible and g.crew_hint.text.contains("public site"), "hint when public sites wait with no crew: '%s'" % g.crew_hint.text)
	_press(g.root, "HireCrew")
	t.check(g.sent.size() > 0 and g.sent[-1].type == "cit_crew" and int(g.sent[-1].slots) == 3, "hire sends cit_crew 3")
	_steps(m, 2)
	g.refresh()
	t.check(int(UiApi.crew(m.sim).slots) == 3 and g.crew_slots_label.text == "3" and not g.hire_button.visible,
		"crew of 3 hired (sim %d, label %s)" % [int(UiApi.crew(m.sim).slots), g.crew_slots_label.text])
	_press(g.root, "CrewUp")
	_steps(m, 2)
	t.check(int(UiApi.crew(m.sim).slots) == 4, "+ adds a place")
	_press(g.root, "CrewFireAll")
	_steps(m, 2)
	t.check(int(UiApi.crew(m.sim).slots) == 0, "fire all")
	# Laws: a click sends cit_law; the lit button follows the sim.
	g.show_tab("laws")
	_press(g.root, "Law_rations_equal")
	_steps(m, 2)
	g.refresh()
	t.check(String(UiApi.laws(m.sim).rations) == "equal", "rations law applied")
	t.check((g.root.find_child("Law_rations_equal", true, false) as Button).button_pressed, "equal shares lit")
	var lv: int = int(UiApi.laws(m.sim).levy)
	_press(g.root, "LevyUp")
	_steps(m, 2)
	t.check(int(UiApi.laws(m.sim).levy) == lv + 500, "levy +5 %")
	var wd: Button = g.root.find_child("Law_work_day_long", true, false)
	t.check(wd != null and wd.disabled and g.root.find_child("Coming_work_day", true, false) != null, "work day shown as coming")
	t.check((g.root.find_child("Law_night_work_fires", true, false) as Button).disabled, "night work shown as coming")
	_press(g.root, "Preset_free")
	_steps(m, 2)
	g.refresh()
	var l2 := UiApi.laws(m.sim)
	t.check(String(l2.rations) == "off" and int(l2.levy) == 500 and int(l2.shelter_grant) == 0, "Free families preset: %s" % str(l2))
	t.check((g.preset_buttons["free"] as Button).button_pressed, "the matching preset is lit")
	# Other tabs fill from the live state.
	g.show_tab("stock")
	t.check(g.stock_box.get_child_count() > 0, "stockpile rows")
	g.show_tab("petitions")
	t.check(g.approval_label.text.ends_with("of 100"), "approval shown")
	g.show_tab("priorities")
	t.check(g.sites_box.get_child_count() > 0, "public sites listed")
	g.show_tab("economy")
	t.check(not g.econ_open_button.visible, "no Economy window before the charter")
	var p0: int = g.polls
	m.escape()
	t.check(not g.is_open() and not g.is_processing(), "Esc closes it")
	g._process(1.0)
	t.check(g.polls == p0, "no refresh while closed")
	m.queue_free()

func scene_test_people_screen_citizens_on(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	var p = m.cit_ui.people
	_tap(m, KEY_4)
	t.check(p.is_open() and not m.overview.is_open() and m.menus.open_slot() == 3, "4 opens the People screen")
	var ids := UiApi.family_ids(m.sim)
	t.check(ids.size() >= 2 and p.rows.size() == ids.size(), "one row per family (%d families, %d rows)" % [ids.size(), p.rows.size()])
	t.check(p.d_title.text.begins_with("Family ") and p.d["members"].text.contains("adult"), "first family shown: %s / %s" % [p.d_title.text, p.d["members"].text])
	var c := UiApi.family(m.sim, ids[1])
	p.select(ids[1])
	t.check(p.d_title.text == "Family %d" % int(c.crest), "picked family shown")
	t.check(p.d["home"].text != "" and p.d["doing"].text != "" and p.d["goods"].text != "", "home, doing and goods filled")
	t.check(not p.info.text.contains("name"), "no names")
	_press(p.root, "OpenOverview")
	t.check(m.overview.is_open() and not p.is_open() and m.menus.open_slot() == 3, "Colony overview opens from People, slot 4 stays lit")
	_tap(m, KEY_4)
	t.check(not m.overview.is_open() and m.menus.open_slot() == -1, "4 closes it")
	_tap(m, KEY_4)
	m.escape()
	t.check(not p.is_open(), "Esc closes People")
	# Back to a world with citizens off: the bar is today's again.
	m.start_new_game(77, 1)
	t.check(not m.cit_ui.is_on() and m.menus.entry(5).get("name") == "Economy" and m.menus.entry(3).get("name") == "People",
		"a citizens-off world gets the original slots back")
	_tap(m, KEY_4)
	t.check(m.overview.is_open() and not p.is_open(), "4 = overview again")
	_tap(m, KEY_4)                                 # scene tests share one frame: leave no screen open for later files
	t.check(m.menus.open_slot() == -1, "closed again")
	m.queue_free()
