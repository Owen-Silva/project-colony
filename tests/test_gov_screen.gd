extends RefCounted
## Lane cit-ui (plan phase 2 CIT-UI): the Government screen (slot 6 in a citizens world), the People screen (slot 4)
## and the bar staying exactly today's with citizens off. Commands go through main's queue; values shown are the sim's.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const MenuRegistry = preload("res://ui/menu_registry.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const HUD = preload("res://ui/hud.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8
const EUI = preload("res://ui/econ/econ_ui.gd")   # simp-b 5a: people_count, the top bar's number
const HostColony = preload("res://sim/citizens/host_colony.gd")   # lane cit-progress: START_CREW

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

## The same world every time: a world drawn by lot turns a test red by luck (seed 1729904829: no room for a third farm).
## A test that needs other land passes its own seed. COLONY_GOVSCREEN_SEED=<n> replaces the default for a seed sweep.
const SCENE_SEED := 4242

static func _seed() -> int:
	var e := OS.get_environment("COLONY_GOVSCREEN_SEED")
	return e.to_int() if e.is_valid_int() else SCENE_SEED

func _new_main(t, citizens: bool, sd := -1):
	Sim.citizens_new_worlds = citizens
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "govscreen_saves/"
	m.worlds_dir = t.tmp_dir + "govscreen_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var s = Sim.new()                  # the boot world exactly (Sim.new + new_game, citizens as asked), with a fixed seed
	s.new_game(sd if sd >= 0 else _seed())
	Sim.citizens_new_worlds = false
	m._attach(s)
	return m

func scene_test_the_same_world_every_time(t) -> void:
	for sd in [-1, 77]:
		var m = _new_main(t, false, sd)
		t.check(m.sim.seed == (_seed() if sd < 0 else sd), "the shared world has the seed asked for (%d: %d)" % [sd, m.sim.seed])
		m.free()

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

## simp-b item 8: a Fire button asks first ("Fire all 12? Click again"); press it, and again when it shows its ask.
func _fire(root: Node, name: String) -> Button:
	var b := _press(root, name)
	if b != null and FireConfirm.armed(b):
		b.pressed.emit()
	return b

## A public site next to the hero (placed straight on the colony: a player placement is public).
## Lane ui-follow: tiles 3..R from the hero, nearest first (ties in a fixed order). The world seed is random per run
## and a 12-tile square sometimes held no farm spot (flake "a public farm 0 and a public site 23"), so search wide.
const SEARCH_R := 40

func _spots_near(m) -> Array:
	var h: Vector2i = m.sim.hero_tile()
	var out: Array = []
	for dy in range(-SEARCH_R, SEARCH_R + 1):
		if h.y + dy < 0 or h.y + dy >= Defs.WORLD_H:
			continue
		for dx in range(-SEARCH_R, SEARCH_R + 1):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			var d: int = Defs.tile_dist(p, h)
			if d >= 3:
				out.append([d, dy, dx, p])
	out.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]))))
	return out.map(func(e): return e[3])

func _public_site(m) -> int:
	var s = m.sim
	for p in _spots_near(m):
		if s.placement_error("storage", p.x, p.y) == "":
			return s.colony.place("storage", p.x, p.y)
	return 0

## simp-b item 8: a Fire button asks once ("Fire all 12? Click again"), fires on the 2nd press; mouse-out or the
## CONFIRM_S timeout puts its words back.
func test_fire_confirm_two_steps(t) -> void:
	var b := Button.new()
	b.text = "Fire all"
	t.check(not FireConfirm.press(b, FireConfirm.ask(12, true)) and b.text == "Fire all 12? Click again", "first press asks '%s'" % b.text)
	t.check(FireConfirm.armed(b), "armed after the first press")
	t.check(FireConfirm.press(b, "x") and b.text == "Fire all" and not FireConfirm.armed(b), "second press fires, words back '%s'" % b.text)
	FireConfirm.press(b, FireConfirm.ask(3, false))
	t.check(b.text == "Fire 3? Click again", "one building's ask '%s'" % b.text)
	b.mouse_exited.emit()
	t.check(b.text == "Fire all" and not FireConfirm.armed(b), "mouse-out disarms '%s'" % b.text)
	t.check(not FireConfirm.press(b, FireConfirm.ask(3, false)), "after a mouse-out the next press asks again")
	b.set_meta(&"confirm_ms", Time.get_ticks_msec() - int(FireConfirm.CONFIRM_S * 1000.0) - 100)
	t.check(not FireConfirm.armed(b) and b.text == "Fire all", "the ask runs out after %.0f s '%s'" % [FireConfirm.CONFIRM_S, b.text])
	b.mouse_exited.emit()                      # a stale mouse-out from an old ask does nothing
	FireConfirm.press(b, FireConfirm.ask(5, true))
	t.check(FireConfirm.armed(b), "a fresh ask survives")
	b.free()

func test_crew_hint_text(t) -> void:
	t.check(GovScreen.crew_hint_text(0, 0, 0, 0, 0) == "", "no sites, no crew: no hint")
	var h := GovScreen.crew_hint_text(0, 0, 2, 0, 50)
	t.check(h.contains("2 public sites") and h.contains("Hire"), "sites waiting, no crew: %s" % h)
	t.check(GovScreen.crew_hint_text(3, 0, 2, 0, 50).contains("No volunteers"), "places open, none filled")
	t.check(GovScreen.crew_hint_text(3, 3, 0, 15, 10).contains("not enough"), "public food short of the crew's pay")
	t.check(GovScreen.crew_hint_text(3, 3, 1, 15, 40) == "", "crew hired and paid: no hint")
	# lane v021-govfix F1/C4: the real cause, never "raise the pay", when nobody can be paid
	var e0 := GovScreen.crew_hint_text(3, 0, 0, 0, 0, 3)
	t.check(e0.contains("Public food is empty") and not e0.contains("raise the pay"), "no public food: %s" % e0)
	var e1 := GovScreen.crew_hint_text(3, 0, 0, 0, 2, 3)
	t.check(e1.contains("less than one day's pay of 3") and not e1.contains("raise the pay"), "food under one day's pay: %s" % e1)
	t.check(GovScreen.crew_hint_text(3, 0, 0, 0, 9, 3).contains("raise the pay"), "food enough: the pay is the cause")
	t.check(GovScreen.crew_hint_text(3, 3, 0, 9, 0, 3).contains("Public food is empty"), "hired, no food: says so")
	var ce := GovScreen.crew_empty_text(10, 4, 0)
	t.check(ce.begins_with("6 places empty") and ce.contains("only at sunrise") and ce.contains("companies hire") and ce.contains("(0 idle now)"), ce)
	t.check(GovScreen.crew_empty_text(4, 4, 7) == "" and GovScreen.crew_empty_text(4, 6, 7) == "", "full or over: nothing to say")
	t.check(GovScreen.crew_empty_text(2, 1, 3).begins_with("1 place empty"), GovScreen.crew_empty_text(2, 1, 3))

## Lane v021-govfix C1/C2: the building list caps at 3 rows; the money note is red only when the treasury can't pay.
func test_crew_layout_and_warn(t) -> void:
	t.check(GovScreen.pub_scroll_h(1) == 15 and GovScreen.pub_scroll_h(3) == 47 and GovScreen.pub_scroll_h(9) == 47,
		"rows 1/3/9 -> %d/%d/%d" % [GovScreen.pub_scroll_h(1), GovScreen.pub_scroll_h(3), GovScreen.pub_scroll_h(9)])
	# lane v021-govfix2: sized from the drawn row (a themed 30 px row + 1 px gap), never shorter than the 16 px floor
	t.check(GovScreen.pub_scroll_h(1, 31) == 30 and GovScreen.pub_scroll_h(3, 31) == 92 and GovScreen.pub_scroll_h(2, 9) == 31,
		"drawn rows 1/3 -> %d/%d, floor -> %d" % [GovScreen.pub_scroll_h(1, 31), GovScreen.pub_scroll_h(3, 31), GovScreen.pub_scroll_h(2, 9)])
	t.check(not GovScreen.crew_money_short(500, 400) and not GovScreen.crew_money_short(400, 400), "treasury covers the bill")
	t.check(GovScreen.crew_money_short(399, 400), "treasury short of the bill")
	t.check(not GovScreen.crew_money_short(0, 0), "no bill: never red")

## Lane v021-govfix G1/G2/F2: what the charter locks, why Post bounty is greyed, the food warning.
func test_charter_locks_and_bounty_block(t) -> void:
	for law in ["rations", "levy", "shelter_grant"]:
		t.check(GovScreen.law_locked(law, true) and not GovScreen.law_locked(law, false), "%s locked only after the charter" % law)
	t.check(not GovScreen.law_locked("immigration", true), "laws outside the charter list stay open")
	t.check(GovScreen.bounty_block(false, false, 0, 3, 50) != "", "not in the build")
	t.check(GovScreen.bounty_block(true, true, 0, 3, 50) == GovScreen.BOUNTY_CHARTER_SHORT, "chartered: says why")
	t.check(GovScreen.bounty_block(true, false, 3, 3, 50).contains("3 bounties open"), "max open")
	t.check(GovScreen.bounty_block(true, false, 0, 3, 0).contains("Public food is empty"), "no food")
	t.check(GovScreen.bounty_block(true, false, 1, 3, 50) == "", "may post")
	var w: Array = GovScreen.bounty_cost_line(15, 10)
	t.check(bool(w[1]) and String(w[0]).contains("less than the 15 meals"), "food under the cost warns: %s" % [w])
	var ok: Array = GovScreen.bounty_cost_line(15, 40)
	t.check(not bool(ok[1]) and String(ok[0]).contains("now 40"), "food covers it: %s" % [ok])

## Lane v021-govfix F3: a tab switch clears the footer's last message but keeps the live crew line.
func test_footer_clears_on_tab_switch(t) -> void:
	var g = GovScreen.new()
	if g.status_label == null:
		g.status_label = Label.new()
		g.root.add_child(g.status_label)
	g._set_status("Bounty cancelled.")
	g.bounty_wait = {"tick": 1}
	g.clear_stale_status()
	t.check(g.status_label.text == "" and g.bounty_wait.is_empty(), "stale message cleared: '%s'" % g.status_label.text)
	var crew: String = GovScreen.CREW_LINE_HEAD + "3 of 4 at work"
	g._set_status(crew)
	g.clear_stale_status()
	t.check(g.status_label.text == crew, "crew line kept: '%s'" % g.status_label.text)
	g.free()

## Lane v021-govfix G11: with no free spot round the windows the toast sits centred just inside the highest top edge.
func test_toast_over_screens(t) -> void:
	var view := Vector2(1280, 720)
	var sz := Vector2(400, 30)
	var p: Vector2 = HUD.toast_over_screens([Rect2(100, 120, 1000, 500), Rect2(0, 90, 300, 300)], sz, view, 2.0)
	t.check(p == Vector2(440, 98), "centred on the highest top edge + 4k: %s" % p)
	var q: Vector2 = HUD.toast_over_screens([Rect2(0, 710, 100, 10)], sz, view, 2.0)
	t.check(q.y + sz.y <= view.y, "kept on screen: %s" % q)
	# v024-simp (item 14): with a title row the toast stacks under it (never on the Economy date / currency name)
	var h: Vector2 = HUD.toast_over_screens([Rect2(100, 120, 1000, 500)], sz, view, 2.0, [Rect2(110, 126, 980, 24)])
	t.check(h == Vector2(440, 154), "under the title row + 2k: %s" % h)
	t.check(not Rect2(h, sz).intersects(Rect2(110, 126, 980, 24)), "off the title row: %s" % h)
	# lane v021-govfix2: a toast wider than the view wraps to fit (the charter refusal was 1372 px on 1280)
	t.check(HUD.toast_wrap_w(600.0, 20.0, 1280.0, 2.0) == 0.0, "fits: one line")
	var w: float = HUD.toast_wrap_w(1350.0, 20.0, 1280.0, 2.0)
	t.check(w > 0.0 and w + 20.0 + 16.0 <= 1280.0, "too wide: wraps inside the view (%s)" % w)

func test_law_effect_text(t) -> void:
	t.check(GovScreen.law_effect("work_day", "short") == "Short: 85% work output, families like it more (approval +5)", GovScreen.law_effect("work_day", "short"))
	t.check(GovScreen.law_effect("work_day", "normal") == "Normal: 100% work output", GovScreen.law_effect("work_day", "normal"))
	t.check(GovScreen.law_effect("work_day", "long") == "Long: 115% work output, families like it less (approval -10)", GovScreen.law_effect("work_day", "long"))
	t.check(GovScreen.law_effect("night_work", "home").begins_with("Home at dusk"), "home at dusk line")
	t.check(GovScreen.law_effect("night_work", "fires").contains("campfire") and GovScreen.law_effect_tip("night_work", "fires").contains("Hard"), "by the fires line + tip")
	t.check(GovScreen.law_effect("shelter_grant", "0") == "Off: no help with shelters", GovScreen.law_effect("shelter_grant", "0"))
	t.check(GovScreen.law_effect("work_day", "bogus") == "", "unknown value: no line")
	for law in ["rations", "shelter_grant", "work_day", "night_work"]:
		t.check(bool(UiApi.LAW_APPLIED[law]), "%s applied" % law)
	t.check(GovScreen.granted_text(5, 5, 2) == "Granted: build it within 2 days" and GovScreen.granted_text(5, 6, 2) ==
		"Granted: build it within 1 day" and GovScreen.granted_text(5, 7, 2) == "Granted: build it today", "granted days left")
	t.check(GovScreen.pay_text(Defs.Res.LOGS, 3) == "3 meals per 10 logs" and GovScreen.pay_text(Defs.Res.FOOD, 1) == "1 meal per 10 food",
		GovScreen.pay_text(Defs.Res.LOGS, 3))
	t.check(GovScreen.takers_text(0) == "nobody on it yet" and GovScreen.takers_text([4]) == "1 person on it" and GovScreen.takers_text(2) == "2 people on it",
		"takers text")

func test_crew_line(t) -> void:
	t.check(GovScreen.crew_line(6, 6, 5) == "Works crew: 6 places, 6 hired, 5 meals a day each", GovScreen.crew_line(6, 6, 5))
	t.check(GovScreen.crew_line(1, 0, 1) == "Works crew: 1 place, 0 hired, 1 meal a day each", GovScreen.crew_line(1, 0, 1))
	t.check(GovScreen.crew_line(6, 6, 5, 6) == GovScreen.crew_line(6, 6, 5), "places == slots: the old footer")
	t.check(GovScreen.crew_line(50, 144, 5, 144) ==
		"Works crew: 144 places (50 set + 94 in public buildings), 144 hired, 5 meals a day each", GovScreen.crew_line(50, 144, 5, 144))
	# lane v021-crewwage: after the charter the footer never says meals (they pay nothing then)
	t.check(GovScreen.crew_line(0, 0, 5, 0, true) == "Works crew: 0 places, 0 hired, paid the public wage", GovScreen.crew_line(0, 0, 5, 0, true))
	t.check(GovScreen.crew_line(2, 6, 5, 6, true) == "Works crew: 6 places (2 set + 4 in public buildings), 6 hired, paid the public wage",
		GovScreen.crew_line(2, 6, 5, 6, true))
	t.check(GovScreen.pub_staff_line("Farm", 9, 0, 2) == "Farm #9: staff fired, it stops until you restart it" and
		GovScreen.pub_staff_line("Farm", 9, 1, 2) == "Farm #9: staff set to 1 of 2", GovScreen.pub_staff_line("Farm", 9, 1, 2))
	t.check(GovScreen.pub_fire_all_line(1).begins_with("Fired the staff of 1 public building;") and
		GovScreen.pub_fire_all_line(3).begins_with("Fired the staff of 3 public buildings;"), GovScreen.pub_fire_all_line(3))
	# v0.2.1 lane ownerflags: "Hired: 144 of 50" read as a bug; the total is citizens.crew_places(), said in words
	t.check(GovScreen.crew_status_text(50, 144, 144) ==
		"Hired: 144 of 144 places: the 50 you set, plus 94 jobs in public buildings.", GovScreen.crew_status_text(50, 144, 144))
	t.check(GovScreen.crew_status_text(5, 6, 6).ends_with("plus 1 job in public buildings."), GovScreen.crew_status_text(5, 6, 6))
	t.check(GovScreen.crew_status_text(3, 3, 2) == "Hired: 2 of 3 places filled" and
		GovScreen.crew_status_text(1, 0, 0) == "Hired: 0 of 1 place filled", GovScreen.crew_status_text(3, 3, 2))
	# more hired than places (places lowered, or the public food stopped paying): say what happens, not "222 of 16"
	t.check(GovScreen.crew_status_text(16, 16, 222) ==
		"Hired: 222, more than the 16 places. The extra 206 leave at their family's next review.", GovScreen.crew_status_text(16, 16, 222))
	t.check(GovScreen.crew_status_text(1, 1, 3, false, true) == "Hired: 3, more than the 1 place. The extra 2 stay: " +
		"this town has its charter but no wage jobs, so nobody leaves the crew.", GovScreen.crew_status_text(1, 1, 3, false, true))
	t.check(GovScreen.crew_status_text(50, 144, 150) ==
		"Hired: 150, more than the 144 places (50 you set, plus 94 in public buildings). The extra 6 leave at their family's next review.",
		GovScreen.crew_status_text(50, 144, 150))
	t.check(GovScreen.crew_status_text(1, 1, 2).begins_with("Hired: 2, more than the 1 place. "), GovScreen.crew_status_text(1, 1, 2))
	# lane v021-crewwage: after the charter (money) the extra leave at sunrise, paid one last day; the rest reads the same
	t.check(GovScreen.crew_status_text(0, 4, 6, true) ==
		"Hired: 6, more than the 4 places (0 you set, plus 4 in public buildings). The extra 2 leave at sunrise, paid one last day.",
		GovScreen.crew_status_text(0, 4, 6, true))
	t.check(GovScreen.crew_status_text(3, 3, 2, true) == GovScreen.crew_status_text(3, 3, 2), "money, under the places: same words")
	var fmt := func(v: int) -> String: return "$%d" % v
	t.check(GovScreen.crew_money_text(2, [[7, 100], [3, 200], [0, 500]], fmt) ==
		"2 people fill 10 public jobs. Pay: 7 labour jobs at $100 + 3 skilled jobs at $200 = $1300 a day.",
		GovScreen.crew_money_text(2, [[7, 100], [3, 200], [0, 500]], fmt))
	t.check(GovScreen.crew_money_text(0, [[0, 100]], fmt) == "0 people on the crew, no public jobs filled. Pay = $0 a day.",
		GovScreen.crew_money_text(0, [[0, 100]], fmt))
	t.check(GovScreen.crew_money_text(1, [[4, 100], [1, 200]], fmt) ==
		"1 person fills 5 public jobs. Pay: 4 labour jobs at $100 + 1 skilled job at $200 = $600 a day.",
		GovScreen.crew_money_text(1, [[4, 100], [1, 200]], fmt))
	t.check(GovScreen.crew_money_note(10, 9, "$5", 0, 5) ==
		"One person does the work of 5 public jobs. The town has 10 public jobs and 9 are filled. The treasury holds $5.", GovScreen.crew_money_note(10, 9, "$5", 0, 5))
	t.check(GovScreen.crew_money_note(10, 9, "$5", 3, 5).ends_with(" 3 leaving at sunrise, paid one last day."), GovScreen.crew_money_note(10, 9, "$5", 3, 5))
	t.check(GovScreen.pub_staff_text(3, 4, 4) == "3 of 4" and GovScreen.pub_staff_text(0, 0, 4) == "Stopped: no staff" and
		GovScreen.pub_staff_text(2, 0, 4) == "Stopped: no staff (2 still there)", GovScreen.pub_staff_text(2, 0, 4))

func test_kind_roles(t) -> void:
	t.check(UiApi.kind_role("storage") == "public" and UiApi.kind_role("town_hall") == "public", "depots and the hall are public")
	t.check(UiApi.kind_role("farm") == "private" and UiApi.kind_role("sawmill") == "private", "farms, workshops: families")
	t.check(UiApi.kind_role("house") == "dual" and UiApi.kind_role("mine") == "dual", "dual kinds")
	t.check(UiApi.kind_role("road") == "public", "a kind outside the citizens tables is a public work")
	t.check(not UiApi.on(null) and UiApi.crew(null).is_empty() and UiApi.family_ids(null).size() == 0, "null sim: empty reads")

func test_people_text(t) -> void:
	var c := {"home": 0, "plan": {"kind": "shelter", "state": "building", "site": 9, "reason": ""}, "job_counts": [1, 0, 0, 2, 1]}
	t.check(PeopleScreen.state_word(c) == "Building shelter", "state word: %s" % PeopleScreen.state_word(c))
	t.check(PeopleScreen.doing_text(c) == "1 in the works crew, 2 building, 1 resting", "doing: %s" % PeopleScreen.doing_text(c))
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
	m.free()

func scene_test_gov_screen_citizens_on(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)                                   # the landing party arrives on the first step
	m.cit_ui.sync()
	t.check(m.cit_ui.is_on(), "glue on in a citizens world")
	t.check(m.menus.entry(5).get("name") == "Government", "slot 6 is Government: %s" % m.menus.entry(5).get("name"))
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	t.check(g.is_open() and m.menus.open_slot() == 5, "6 opens the Government screen")
	t.check(int(UiApi.crew(m.sim).slots) == HostColony.START_CREW, "a new citizens world opens with %d crew places: %d" % [
		HostColony.START_CREW, int(UiApi.crew(m.sim).slots)])
	m.sim.colony.cit.gov.crew_slots = 0        # lane cit-progress: the hire flow below starts from a crew of 0 (an old save's)
	g.show_tab("crew")
	t.check(g.hire_button.visible and g.crew_slots_label.text == "0", "crew at 0 shows the hire button")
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
	var cr3 := UiApi.crew(m.sim)
	t.check(g.status_label.text == GovScreen.crew_line(3, int(cr3.hired), int(cr3.pay), int(cr3.places)), "status line reads the live crew: '%s'" % g.status_label.text)
	t.check(g.crew_status.text == GovScreen.crew_status_text(3, int(cr3.places), int(cr3.hired)), "crew status: '%s'" % g.crew_status.text)
	var row: Control = g.crew_rows
	t.check(row.get_child(row.get_child_count() - 1).name == "CrewFireAll", "Fire all ends the Places row")
	var ph: Control = row.find_child("CrewPlacesHead", false, false)
	t.check(ph != null and ph.tooltip_text.contains("Public buildings add their own places"), "Places tooltip")
	_press(g.root, "CrewUp")
	_steps(m, 2)
	t.check(int(UiApi.crew(m.sim).slots) == 4, "+ adds a place")
	g.refresh()
	var cr4 := UiApi.crew(m.sim)
	t.check(g.status_label.text == GovScreen.crew_line(4, int(cr4.hired), int(cr4.pay), int(cr4.places)) and
		(g.status_label.text.contains("4 places") or g.status_label.text.contains("4 set")),
		"status line follows cit_crew: '%s'" % g.status_label.text)
	g.show_tab("laws")                         # the crew line follows the sim on every tab, never a stale order
	m.sim.colony.cit.gov.crew_slots = 5
	g.refresh()
	t.check(g.status_label.text.contains("5 places") or g.status_label.text.contains("(5 set"), "crew status line live on the Laws tab: '%s'" % g.status_label.text)
	g.refresh()                                # simp-b 5a: the info line says the top bar's People number
	t.check(g.info.text == GovScreen.info_text(m.sim) and g.info.text.contains("People %d (" % EUI.people_count(m.sim)),
		"gov info '%s' = People %d" % [g.info.text, EUI.people_count(m.sim)])
	g.show_tab("crew")
	_fire(g.root, "CrewFireAll")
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
	# Lane gov-laws-ui: work day and night work are live laws with an effect line for the current value.
	var wd: Button = g.root.find_child("Law_work_day_long", true, false)
	t.check(wd != null and not wd.disabled and g.root.find_child("Coming_work_day", true, false) == null, "work day enabled, no Coming tag")
	var nw: Button = g.root.find_child("Law_night_work_fires", true, false)
	t.check(nw != null and not nw.disabled and g.root.find_child("Coming_night_work", true, false) == null, "night work enabled")
	_press(g.root, "Law_work_day_long")
	_press(g.root, "Law_night_work_fires")
	t.check(g.sent[-2] == {"type": "cit_law", "tick": int(m.sim.tick), "name": "work_day", "value": "long"}, "long sends cit_law: %s" % str(g.sent[-2]))
	_steps(m, 2)
	g.refresh()
	var l1 := UiApi.laws(m.sim)
	t.check(String(l1.work_day) == "long" and String(l1.night_work) == "fires", "work day long, night work fires applied: %s" % str(l1))
	t.check(wd.button_pressed and nw.button_pressed, "Long and By the fires lit")
	var ewd: Label = g.root.find_child("LawEffect_work_day", true, false)
	var enw: Label = g.root.find_child("LawEffect_night_work", true, false)
	t.check(ewd != null and ewd.text.contains("115%") and ewd.text.contains("approval -10"), "work day effect: '%s'" % (ewd.text if ewd else "none"))
	t.check(enw != null and enw.text.begins_with("By the fires") and enw.text.contains("campfire"), "night work effect: '%s'" % (enw.text if enw else "none"))
	var er: Label = g.root.find_child("LawEffect_rations", true, false)
	t.check(er != null and er.text == "Equal shares: everyone eats public food first", "rations effect: '%s'" % (er.text if er else "none"))
	t.check(not (g.root.find_child("Page_laws", true, false) as Control).find_children("*", "Label", true, false).any(
		func(x): return (x as Label).text.contains("bounties") or (x as Label).text.contains("declining")), "Coming line drops bounties and declining")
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
	m.free()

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
	m.free()

## A finished public building of `kind` near the hero (test setup straight on the colony).
func _public_building(m, kind: String) -> int:
	var s = m.sim
	for p in _spots_near(m):
		if s.colony.placement_error(kind, p.x, p.y) == "":
			var id: int = s.colony.place(kind, p.x, p.y)
			if id > 0:
				s.colony.debug_complete(id)
				return id
	return 0

## Lane crew-work: the Works crew roster (who works where, Go, Move) and the Move picker.
func scene_test_crew_roster_and_move(t) -> void:
	var DC = load("res://sim/citizens/defs_cit.gd")
	var m = _new_main(t, true)
	# Lane cit-progress-2: written for a world that opens with no crew places. With START_CREW the families fill 3
	# places in the first steps and their queued reviews later pull a hand-made crew member off the crew (run
	# 48506116721: crew[1] gone from roster_go, SCRIPT ERROR at the Go check). Close the places before the first tick.
	m.sim.colony.cit.gov.crew_slots = 0
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var cit = s.colony.cit
	# Lane cit-progress: new worlds open with START_CREW places and families may have joined. Close the places first
	# (a leaver's place is otherwise offered round at once, citizens.gd set_job _crew_call), clear, then open 3.
	cit.gov.crew_slots = 0
	for aid in Array(cit.crew_ids()):
		cit.set_job(int(aid), DC.Job.NONE, 0)
	cit.gov.crew_slots = 3
	var crew: Array = []
	for a in s.colony.agents:
		if crew.size() < 3 and int(a.get("hh", 0)) != 0 and int(a.get("ls", 0)) == 0 and int(a.b) == 0:
			cit.set_job(int(a.id), DC.Job.CREW, 0)
			crew.append(int(a.id))
	t.check(crew.size() == 3, "3 crew (%d)" % crew.size())
	var farm := _public_building(m, "farm")
	var site := _public_site(m)
	t.check(farm > 0 and site > 0, "a public farm %d and a public site %d" % [farm, site])
	if crew.size() < 3 or farm == 0:
		m.free()
		return
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	t.check(g.roster_rows.size() == 3, "one roster row per crew member (%d)" % g.roster_rows.size())
	for aid in crew:
		t.check(g.root.find_child("CrewRow_%d" % aid, true, false) != null and g.root.find_child("CrewGo_%d" % aid, true, false) != null
			and g.root.find_child("CrewMove_%d" % aid, true, false) != null, "row %d has Go and Move" % aid)
		var txt: String = (g.roster_rows[aid] as Label).text
		t.check(txt != "" and txt == UiApi.where_text(UiApi.where(s, s.colony.agent(aid))), "row %d text: '%s'" % [aid, txt])
	# Move -> a public job
	_press(g.root, "CrewMove_%d" % crew[0])
	t.check(g.picker_open() and g.picker_aid == crew[0], "Move opens the picker for that person")
	var pb: Button = g.root.find_child("PickB_%d" % farm, true, false)
	t.check(pb != null and not pb.disabled and pb.text.contains("0/2"), "the farm offered with room: '%s'" % (pb.text if pb else "none"))
	t.check(g.root.find_child("PickS_%d" % site, true, false) != null, "the public site offered")
	t.check(g.root.find_child("PickAuto", true, false) != null, "Back to auto offered")
	_press(g.root, "PickB_%d" % farm)
	t.check(not g.picker_open(), "a pick closes the picker")
	t.check(g.sent[-1].type == "cit_post" and int(g.sent[-1].aid) == crew[0] and int(g.sent[-1].bid) == farm, "sends cit_post: %s" % str(g.sent[-1]))
	_steps(m, 2)
	g.refresh()
	t.check(int(s.colony.agent(crew[0]).b) == farm and s.colony.cit_host.pin_of(crew[0]) == farm, "the sim put them at the farm, kept")
	t.check((g.roster_rows[crew[0]] as Label).text.begins_with("Farm (1/2 working), kept here"), "row: '%s'" % (g.roster_rows[crew[0]] as Label).text)
	# fill the farm: a third person sees it full
	_press(g.root, "CrewMove_%d" % crew[1])
	_press(g.root, "PickB_%d" % farm)
	_steps(m, 2)
	g.refresh()
	_press(g.root, "CrewMove_%d" % crew[2])
	pb = g.root.find_child("PickB_%d" % farm, true, false)
	t.check(pb != null and pb.disabled and pb.text.contains("full"), "a full building is shown, disabled")
	t.check(g.picker_now.text.begins_with("Now: "), "the picker says where they are now: '%s'" % g.picker_now.text)
	# Esc closes the picker first, the screen stays
	m.escape()
	t.check(not g.picker_open() and g.is_open(), "Esc closes the picker, not the screen")
	# Move -> a site: off any post, then a build order
	_press(g.root, "CrewMove_%d" % crew[0])
	_press(g.root, "PickS_%d" % site)
	var n: int = g.sent.size()
	t.check(n >= 2 and g.sent[n - 2].type == "cit_post" and int(g.sent[n - 2].bid) == 0 and String(g.sent[n - 1].type) != "cit_post",
		"site pick: cit_post 0 then an order (%s)" % str(g.sent.slice(n - 2)))
	_steps(m, 2)
	g.refresh()
	t.check(s.colony.cit_host.pin_of(crew[0]) == 0 and not s.orders.get_order(crew[0]).is_empty(),
		"they left the post for the site (order %s)" % str(s.orders.get_order(crew[0])))
	# Back to auto
	_press(g.root, "CrewMove_%d" % crew[1])
	_press(g.root, "PickAuto")
	_steps(m, 2)
	t.check(s.colony.cit_host.pin_of(crew[1]) == 0 and int(s.colony.agent(crew[1]).b) == farm, "back to auto: unpinned, job kept")
	# Go: the screen closes, Command mode centres on the farm and selects them
	g.refresh()
	var want: Vector2 = g.roster_go[crew[1]]
	_press(g.root, "CrewGo_%d" % crew[1])
	t.check(not g.is_open(), "Go closes the Government screen")
	t.check(m.command != null and m.command.is_active(), "Go enters Command mode")
	if m.command != null and m.command.is_active():
		t.check(absf(m.command._cy - want.y) < 0.5, "camera centred on the workplace (cy %.1f vs %.1f)" % [m.command._cy, want.y])
	t.check(m.selection != null and m.selection.selected.has(crew[1]), "Go selects them")
	m.free()

## Lane gov-laws-ui: Petitions tab Grant / Decline (cit_petition) and the granted state line.
func scene_test_gov_petition_answers(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var hh = s.colony.cit.hh
	var ids := UiApi.family_ids(s)
	t.check(ids.size() >= 2 and UiApi.petitions_answerable(s), "two families, the sim answers petitions")
	if ids.size() < 2 or not UiApi.petitions_answerable(s):
		m.free()
		return
	var a: int = ids[0]
	var b: int = ids[1]
	hh.petition[a] = "a depot for their goods"      # test setup: two open petitions
	hh.petition[b] = "a depot for their goods"
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.show_tab("petitions")
	var gb: Button = g.root.find_child("PetGrant_%d" % a, true, false)
	t.check(gb != null and g.root.find_child("PetDecline_%d" % a, true, false) != null and g.root.find_child("PetGrant_%d" % b, true, false) != null,
		"each open petition has Grant and Decline")
	t.check(gb != null and gb.tooltip_text.contains("+5") and gb.tooltip_text.contains("-15"), "grant tooltip says the consequence")
	var db: Button = g.root.find_child("PetDecline_%d" % b, true, false)
	t.check(db != null and db.tooltip_text.contains("-10"), "decline tooltip says the consequence")
	_press(g.root, "PetGrant_%d" % a)
	t.check(g.sent[-1] == {"type": "cit_petition", "tick": int(s.tick), "hid": a, "answer": "grant"}, "grant sends: %s" % str(g.sent[-1]))
	_press(g.root, "PetDecline_%d" % b)
	t.check(g.sent[-1] == {"type": "cit_petition", "tick": int(s.tick), "hid": b, "answer": "decline"}, "decline sends: %s" % str(g.sent[-1]))
	# A granted petition: no buttons, the days left to build it.
	hh.petition[a] = "a depot for their goods"
	hh.pet_granted[a] = int(s.day)
	g.refresh()
	var st: Label = g.root.find_child("PetState_%d" % a, true, false)
	t.check(st != null and st.text == "Granted: build it within %d days" % int(UiApi.dc("PROMISE_DAYS", 2)), "granted line: '%s'" % (st.text if st else "none"))
	t.check(g.root.find_child("PetGrant_%d" % a, true, false) == null, "a granted petition has no buttons")
	g.close()
	m.free()

## Lane gov-laws-ui: the Bounties tab posts and cancels `cit_bounty`, and the form disables at BOUNTY_MAX open.
func scene_test_gov_bounties(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.show_tab("bounties")
	t.check(g.tab_buttons.has("bounties") and g.root.find_child("BountyPost", true, false) != null, "Bounties tab with a post form")
	t.check(UiApi.bounties_on(s), "the sim runs bounties")
	if not UiApi.bounties_on(s):
		g.close()
		m.free()
		return
	_press(g.root, "BountyRes_%d" % Defs.Res.LOGS)
	_press(g.root, "BountyUnitsUp")                    # 50 -> 60
	_press(g.root, "BountyRewardUp")                   # 3 -> 4
	t.check(g.bounty_units_label.text == "60 logs" and g.bounty_reward_label.text == "4 meals per 10 logs",
		"form: '%s' / '%s'" % [g.bounty_units_label.text, g.bounty_reward_label.text])
	_press(g.root, "BountyPost")
	t.check(g.sent[-1] == {"type": "cit_bounty", "tick": int(s.tick), "op": "post", "res": Defs.Res.LOGS, "units": 60, "reward": 4},
		"post sends: %s" % str(g.sent[-1]))
	_steps(m, 2)
	g.refresh()
	var rows: Array = UiApi.bounty_rows(s)
	t.check(rows.size() == 1 and int(rows[0].units) == 60 and int(rows[0].reward) == 4, "one bounty open: %s" % str(rows))
	if rows.is_empty():
		g.close()
		m.free()
		return
	var id: int = int(rows[0].id)
	t.check(g.root.find_child("BountyCancel_%d" % id, true, false) != null and g.bounty_head.text.begins_with("Open bounties: 1"),
		"listed with Cancel: '%s'" % g.bounty_head.text)
	_press(g.root, "BountyCancel_%d" % id)
	t.check(g.sent[-1] == {"type": "cit_bounty", "tick": int(s.tick), "op": "cancel", "id": id}, "cancel sends: %s" % str(g.sent[-1]))
	_steps(m, 2)
	g.refresh()
	t.check(UiApi.bounty_rows(s).is_empty(), "cancelled")
	var most: int = int(UiApi.dc("BOUNTY_MAX", 3))
	for r in [Defs.Res.FOOD, Defs.Res.LOGS, Defs.Res.STONE].slice(0, most):
		_press(g.root, "BountyRes_%d" % r)
		_press(g.root, "BountyPost")
	_steps(m, 2)
	g.refresh()
	t.check(UiApi.bounty_rows(s).size() == most, "%d open (%d)" % [most, UiApi.bounty_rows(s).size()])
	var pb: Button = g.root.find_child("BountyPost", true, false)
	t.check(pb.disabled and g.bounty_why.text.contains("cancel one"), "post disabled at %d open: '%s'" % [most, g.bounty_why.text])
	g.close()
	m.free()

## Lane econ-tab-fix (Owen 12-10): a citizens town signs the charter at its Town Hall (the panel's Sign + Confirm, as
## the player does); the econ core is then chartered (slot 6's Economy window unlocks) and the Government screen's
## Economy tab says so and shows "Open the Economy window", which opens the Economy window. cit_ui never wired
## gov.chartered before, so the tab said "No economy yet" for ever.
func scene_test_gov_economy_tab_after_citizens_charter(t) -> void:
	const Charter = preload("res://sim/charter.gd")
	const Sandbox = preload("res://sim/sandbox.gd")
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	t.check(m.cit_ui.is_on(), "citizens world")
	var g = m.cit_ui.gov
	t.check(g.chartered.is_valid(), "cit_ui wires gov.chartered")
	var s = m.sim
	var c = s.colony
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, s.hero_tile() + Vector2i(2, -4))
	if p.x < 0:
		p = Sandbox._spot(s, Charter.KIND, c.home)
	var hid: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
	t.check(hid != 0, "placed a Town Hall at %s" % p)
	if hid == 0:
		m.free()
		return
	c.debug_complete(hid)
	_tap(m, KEY_6)
	g.show_tab("economy")
	t.check(not g.econ_open_button.visible and g.econ_note.text.begins_with("No economy yet"),
		"before the charter: '%s'" % g.econ_note.text)
	g.close()
	m.select_building(hid)
	m.hud_colony.charter.press_sign()
	m.hud_colony.charter.press_confirm()
	_steps(m, 3)
	t.check(c.econ != null and c.econ.chartered(), "a citizens charter charters the econ core")
	t.check(m.econ_chartered(), "main.econ_chartered (slot 6's lock) is true")
	m.deselect()
	_tap(m, KEY_6)
	t.check(g.is_open() and g.current == "economy", "6 opens Government on its Economy tab (current '%s')" % g.current)
	t.check(g.econ_note.text == "Money, taxes, wages and businesses run in the Economy window.",
		"Economy tab after the charter: '%s'" % g.econ_note.text)
	t.check(g.econ_open_button.visible and g.econ_open_button.is_visible_in_tree(), "Open the Economy window is visible")
	_press(g.root, "OpenEcon")
	t.check(m.econ_screen.is_open() and not g.is_open(), "the button opens the Economy window")
	m.econ_screen.close()
	m.free()

## Lane v021-crewwage: a chartered town's Works crew tab, pressed for real. Before the charter the meal Pay row shows;
## after it the money line is the economy's public wage (the line's total = the WAGE_PUBLIC the treasury pays), the
## Running public buildings list fires and restarts a building (also the panel's Fire staff), and Fire all + the
## next sunrise leaves nobody on the crew.
const CREW_WAGE_SEED := 77   # a world where the farm and the Town Hall both find a spot near the hero

func scene_test_crew_wage_money_tab_fire_staff(t) -> void:
	const Charter = preload("res://sim/charter.gd")
	const Sandbox = preload("res://sim/sandbox.gd")
	const DE = preload("res://sim/econ/defs_econ.gd")
	const CW = preload("res://tests/test_crew_wage.gd")
	var was_j: bool = HostColony.jobs_new_worlds
	HostColony.jobs_new_worlds = true
	var m = _new_main(t, true)
	# v0.2.3 int: a fixed world. main boots on a random seed (no --seed in tests), and on some worlds no Town Hall
	# spot was found near the hero ("placed a Town Hall at (-1, -1)"). Same flags as the boot world: gen 1,
	# citizens on, wage jobs on.
	m.start_new_game(CREW_WAGE_SEED, m.sim.difficulty, 1, 1, 1)
	HostColony.jobs_new_worlds = was_j
	_steps(m, 3)
	var s = m.sim
	var c = s.colony
	t.check(int(s.seed) == CREW_WAGE_SEED, "the fixed world (seed %d)" % int(s.seed))
	if not c.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	m.cit_ui.sync()
	t.check(m.cit_ui.is_on() and c.cit.jobs_on, "citizens world with jobs")
	var fid := _public_building(m, "farm")
	t.check(fid != 0, "a public farm")
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	t.check(g.crew_pay_ctl.size() > 0 and g.crew_pay_ctl[0].is_visible_in_tree(), "before the charter: the meal Pay row shows")
	t.check(g.crew_cost.text.begins_with("Paid at sunrise from public food"), "before the charter: '%s'" % g.crew_cost.text)
	g.close()
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, s.hero_tile() + Vector2i(2, -4))
	if p.x < 0:
		p = Sandbox._spot(s, Charter.KIND, c.home)
	var hid: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
	t.check(hid != 0 and fid != 0, "placed a Town Hall at %s" % p)
	if hid == 0 or fid == 0:
		m.free()
		return
	c.debug_complete(hid)
	m.select_building(hid)
	m.hud_colony.charter.press_sign()
	m.hud_colony.charter.press_confirm()
	_steps(m, 3)
	t.check(c.econ != null and c.econ.chartered() and c.cit.crew_money(), "chartered with jobs: the crew is paid in money")
	m.deselect()
	CW._sunrise(s)
	CW._sunrise(s)
	var e = c.econ
	var fmt := Callable(e.currency, "format")
	_tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	var cr := UiApi.crew(s)
	var wd: Dictionary = e.gov.crew_wage_day()
	print("CW SCENE crew %s wage %s" % [str(cr), str(wd)])
	t.check(bool(cr.money) and cr.has("fmt"), "UiApi.crew says money")
	t.check(not g.crew_pay_ctl[0].is_visible_in_tree(), "after the charter: the meal Pay row is hidden")
	t.check(g.crew_cost.text == GovScreen.crew_money_text(int(cr.hired), wd.cls, fmt) and
		g.crew_cost.text.ends_with("= %s a day." % fmt.call(int(wd.bill))), "money line: '%s' (bill %d)" % [g.crew_cost.text, int(wd.bill)])
	t.check(int(wd.posts) == c.cit.crew_ids().size() * HostColony.ECON_SCALE, "posts %d = crew %d x %d" % [int(wd.posts),
		c.cit.crew_ids().size(), HostColony.ECON_SCALE])
	t.check(int(wd.heads) > 0, "the state has public staff to pay (%d)" % int(wd.heads))
	# the line's total is what the treasury pays as WAGE_PUBLIC (a full treasury, nothing owed: no arrears share)
	var led = e.ledger
	led.charter_grant(DE.ACC_GOV, int(wd.bill) * 4 + 1000000, DE.Cause.PLAYER)
	var owed0 := 0
	for k in e.gov.owed_w:
		owed0 += int(k)
	var j0: int = int(led._jhead)
	e.gov.day_payroll_tax(0)
	var newn: int = (int(led._jhead) - j0 + DE.JOURNAL_CAP) % DE.JOURNAL_CAP
	var spent := 0
	for en in led.journal_tail(newn):
		if String(en.tag) == "wage_public" and int(en.from) == DE.ACC_GOV:
			spent += int(en.amt)
	t.check(owed0 == 0 and spent == int(wd.bill), "WAGE_PUBLIC paid %d = the line's %d (owed before %d)" % [spent, int(wd.bill), owed0])
	# Running public buildings: the farm's row
	var fr := {}
	for r in UiApi.pub_staff(s):
		if int(r.id) == fid:
			fr = r
	t.check(not fr.is_empty() and int(fr.cap) == 2 and g.pub_head.is_visible_in_tree(), "the farm is in Running public buildings")
	var sl: Label = g.root.find_child("PubStaff_%d" % fid, true, false)
	t.check(sl != null and sl.text == GovScreen.pub_staff_text(int(fr.get("staff", -1)), int(fr.get("want", -1)), 2),
		"farm row '%s'" % (sl.text if sl != null else "?"))
	_press(g.root, "PubDown_%d" % fid)
	_steps(m, 1)
	t.check(int(c.cit_host.held.get(fid, -1)) == 1, "[-]: the farm keeps 1 (held %s)" % str(c.cit_host.held.get(fid, -1)))
	g.refresh()
	var pu: Button = g.root.find_child("PubUp_%d" % fid, true, false)
	t.check(pu != null and not pu.disabled and sl.text.ends_with("(keep 1)") and pu.tooltip_text == GovScreen.pub_up_tip(1, 2),
		"fs-fix-ui 11: after [-] the row says 'keep 1' and + is on ('%s', + disabled %s)" % [sl.text, str(pu.disabled if pu != null else null)])
	t.check(g.root.find_child("PubWhy_%d" % fid, true, false) is Label, "fs-fix-ui 11: the row has its why note")
	var pf: Button = g.root.find_child("PubFire_%d" % fid, true, false)
	var pf_n := 0                              # the staff there now (the ask's count), from the same rows the page reads
	for r in UiApi.pub_staff(s):
		if int(r.id) == fid:
			pf_n = int(r.staff)
	_press(g.root, "PubFire_%d" % fid)
	if pf_n > 0:                               # simp-b item 8: the first press asks and sends nothing
		_steps(m, 1)
		t.check(pf.text == FireConfirm.ask(pf_n, false) and int(c.cit_host.held.get(fid, -1)) == 1,
			"PubFire first press asks '%s' (held %s)" % [pf.text, str(c.cit_host.held.get(fid, -1))])
		g.refresh()
		t.check(pf.text == FireConfirm.ask(pf_n, false), "the poll keeps the ask '%s'" % pf.text)
		_press(g.root, "PubFire_%d" % fid)
	t.check(g.status_label.text == GovScreen.pub_staff_line(String(fr.name), fid, 0, 2), "PubFire footer '%s'" % g.status_label.text)
	_steps(m, 1)
	g.refresh()
	var fb: Button = g.root.find_child("PubFire_%d" % fid, true, false)
	var fb_ = c.building(fid)
	t.check(int(c.cit_host.held.get(fid, -1)) == 0 and int(fb_.workers) == 0 and sl.text == GovScreen.PUB_STOPPED and fb.text == "Restart",
		"Fire staff: the farm stops ('%s', workers %d, '%s')" % [sl.text, int(fb_.workers), fb.text])
	# the building panel's Fire staff / Restart sends the same command
	g.close()
	m.select_building(fid)
	var h = m.hud_colony
	t.check(h.crew != null and h.crew.fire_button.is_visible_in_tree() and h.crew.fire_button.text == "Restart",
		"panel: Restart on a stopped farm")
	_press(h.panel, "CrewFireStaff")
	_steps(m, 1)
	t.check(not c.cit_host.held.has(fid), "panel Restart: back to the cap (auto)")
	m.select_building(fid)
	_fire(h.panel, "CrewFireStaff")
	_steps(m, 1)
	t.check(int(c.cit_host.held.get(fid, -1)) == 0, "panel Fire staff: count 0")
	m.select_building(fid)
	t.check(h.crew.fire_button.text == "Restart", "panel reads Restart after the fire")
	_press(h.panel, "CrewFireStaff")
	_steps(m, 1)
	m.deselect()
	# Fire all (the places Owen set) and the next sunrise: the crew is what the running buildings hold
	_tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	var fa: Button = g.root.find_child("CrewFireAll", true, false)
	var fa_n := GovScreen.crew_fire_all_n(UiApi.crew(s))
	var slots0 := int(UiApi.crew(s).slots)
	_press(g.root, "CrewFireAll")
	if fa_n > 0:                               # simp-b item 8: once = the ask, nothing sent; twice = fired
		_steps(m, 1)
		t.check(fa.text == FireConfirm.ask(fa_n, true) and int(UiApi.crew(s).slots) == slots0,
			"Fire all first press asks '%s', slots still %d" % [fa.text, int(UiApi.crew(s).slots)])
		_press(g.root, "CrewFireAll")
		t.check(fa.text == "Fire all", "the confirming press puts 'Fire all' back ('%s')" % fa.text)
	_steps(m, 1)
	g.refresh()
	cr = UiApi.crew(s)
	t.check(int(cr.slots) == 0 and int(cr.places) == int(c.cit_host.pub_staff_jobs()), "Fire all: places = the buildings' jobs (%s)" % str(cr))
	t.check(g.crew_status.text == GovScreen.crew_status_text(0, int(cr.places), int(cr.hired), true), "status '%s'" % g.crew_status.text)
	t.check(g.status_label.text == GovScreen.crew_line(0, int(cr.hired), int(cr.pay), int(cr.places), true) and
		not g.status_label.text.contains("meal"), "Fire all footer: no meals after the charter '%s'" % g.status_label.text)
	if int(cr.leaving) > 0:
		t.check(g.crew_hint.text.contains("%d leaving at sunrise, paid one last day" % int(cr.leaving)), "hint '%s'" % g.crew_hint.text)
	CW._sunrise(s)
	t.check(c.cit.crew_ids().size() <= int(UiApi.crew(s).places), "after the sunrise: crew %d within places %d" % [
		c.cit.crew_ids().size(), int(UiApi.crew(s).places)])
	# Fire all building staff and the next sunrise: nobody on the crew, nobody stuck, Hire shows again
	g.refresh()
	var was: PackedInt32Array = c.cit.crew_ids().duplicate()
	var on_n := 0
	for r in UiApi.pub_staff(s):
		on_n += 1 if int(r.want) > 0 else 0
	_fire(g.root, "PubFireAll")
	t.check(on_n == 0 or g.status_label.text == GovScreen.pub_fire_all_line(on_n), "PubFireAll footer '%s'" % g.status_label.text)
	_steps(m, 1)
	t.check(int(c.cit_host.pub_staff_jobs()) == 0, "Fire all building staff: no jobs kept")
	CW._sunrise(s)
	g.refresh()
	t.check(c.cit.crew_ids().size() == 0 and int(e.gov.crew_wage_day().posts) == 0, "0 on the crew, 0 public posts")
	var stuck := 0
	for aid in was:
		if int(c.cit_host.cit_agent(int(aid)).get("gov", 0)) != 0:
			stuck += 1
	t.check(stuck == 0, "nobody stuck on the crew (%d)" % stuck)
	t.check(g.hire_button.is_visible_in_tree(), "Hire a works crew shows again")
	g.close()
	m.free()

## Lane simp-a (review item 5): Priorities / Bounties / Stockpile show only once they have something (the sim says),
## and the shown tab before a hidden one says when it opens.
func test_later_lines_grouping(t) -> void:
	t.check(GovScreen.LATER_TABS.size() == 3 and not GovScreen.LATER_TABS.has("laws") and not GovScreen.LATER_TABS.has("economy"),
		"only Priorities / Bounties / Stockpile can hide")

func scene_test_gov_tabs_hide_until_content(t) -> void:
	var m = _new_main(t, true)
	_steps(m, 3)
	m.cit_ui.sync()
	var s = m.sim
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.refresh()
	for tt in GovScreen.TABS:
		var id := String(tt[0])
		var b: Button = g.tab_buttons[id]
		t.check(b.visible == GovScreen.tab_has_content(s, id), "%s tab shown=%s matches the sim (content=%s)" % [
			id, str(b.visible), str(GovScreen.tab_has_content(s, id))])
	var lines: Dictionary = GovScreen.later_lines(s)
	for pid in lines:
		t.check((g.tab_buttons[pid] as Button).visible, "a later line sits on a shown tab: %s" % pid)
		var n: Label = g.later_notes.get(pid)
		t.check(n != null and n.visible and n.text == String(lines[pid]), "%s ends with '%s'" % [pid, lines[pid]])
	if UiApi.family_ids(s).size() > 0:
		t.check((g.tab_buttons.stock as Button).visible, "families live here: Stockpile shows")
	if UiApi.public_sites(s).is_empty() and UiApi.public_buildings(s).is_empty():
		t.check(not (g.tab_buttons.priorities as Button).visible and String(lines.get("crew", "")).contains("Priorities opens"),
			"no public building yet: Priorities hidden, Works crew says when it opens: %s" % [lines])
	g.close()
	m.free()

## Lane ui-left 15: a chartered town without wage jobs. Pressing - on Places sends nobody home (the sim has no step for
## it), and the page says so in the status line and on the word Places.
func scene_test_gov_crew_fewer_places_after_charter_no_jobs(t) -> void:
	const CW = preload("res://tests/test_crew_wage.gd")
	const Charter = preload("res://sim/charter.gd")
	const Sandbox = preload("res://sim/sandbox.gd")
	var was_j: bool = HostColony.jobs_new_worlds
	HostColony.jobs_new_worlds = false
	var m = _new_main(t, true)
	m.start_new_game(CREW_WAGE_SEED, m.sim.difficulty, 1, 1, 0)
	HostColony.jobs_new_worlds = was_j
	_steps(m, 3)
	var s = m.sim
	var c = s.colony
	m.cit_ui.sync()
	c.tech.unlock("civics")
	var p: Vector2i = Sandbox._spot(s, Charter.KIND, s.hero_tile() + Vector2i(2, -4))
	if p.x < 0:
		p = Sandbox._spot(s, Charter.KIND, c.home)
	var hid: int = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
	t.check(hid != 0 and not c.cit.jobs_on, "a Town Hall, no wage jobs")
	if hid == 0:
		m.free()
		return
	c.debug_complete(hid)
	m.select_building(hid)
	m.hud_colony.charter.press_sign()
	m.hud_colony.charter.press_confirm()
	_steps(m, 3)
	t.check(c.cit.chartered and not c.cit.crew_money() and GovScreen.crew_stays(s), "chartered, still no wage jobs")
	m.deselect()
	c.stock[Defs.Res.FOOD] = maxi(int(c.stock[Defs.Res.FOOD]), 400)
	var g = m.cit_ui.gov
	_tap(m, KEY_6)
	g.show_tab("crew")
	g.refresh()
	for i in 4:
		_press(g.root, "HireCrew" if g.hire_button.is_visible_in_tree() else "CrewUp")
		_steps(m, 2)
		g.refresh()
	var cr0: Dictionary = UiApi.crew(s)
	t.check(int(cr0.hired) >= 2, "a crew of 2 or more is hired (%s)" % str(cr0))
	for i in int(cr0.slots) - 1:
		_press(g.root, "CrewDown")
		_steps(m, 1)
		g.refresh()
	var hired0 := int(UiApi.crew(s).hired)
	CW._sunrise(s)
	CW._sunrise(s)
	g.refresh()
	var cr: Dictionary = UiApi.crew(s)
	t.check(int(cr.slots) == 1 and int(cr.hired) == hired0, "two sunrises later the crew is the same (%d places, %d hired, was %d)" % [int(cr.slots), int(cr.hired), hired0])
	if int(cr.hired) > int(cr.places):
		t.check(g.crew_status.text.ends_with("stay: " + GovScreen.CREW_STAYS), "the page says they stay ('%s')" % g.crew_status.text)
	else:
		t.check(false, "fixture: more hired than places (%s)" % str(cr))
	var ph: Control = g.crew_rows.find_child("CrewPlacesHead", false, false)
	t.check(ph != null and ph.tooltip_text == GovScreen.PLACES_TIP_STAYS, "the word Places says it too")
	m.free()
