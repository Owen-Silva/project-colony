extends SceneTree
## SPACE screens in the running game (tools/qa/cloud_space_flight.sh, 1280x720 and 1920x1080): from a ready rocket to the
## other planet and back, every button pressed with the mouse, what the screens say checked against the sim.
## Until lane space-wire is in, tools/qa/space_double.gd stands in for main.uni.
## Prints "FLYQA PASS|FAIL ..", "FLYQA summary: N pass, M fail", "FLYQA GATE OK|BAD". Shots into --out=DIR.

const QA = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const ShipRig = preload("res://tests/test_space_ship.gd")
const Double = preload("res://tools/qa/space_double.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const Inventory = preload("res://ui/inventory.gd")

var main
var qa
var uni
var out := "shots"
var fails := 0
var passes := 0
var pad: Dictionary
var spot := Vector2i.ZERO          # the town's corner

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail := "") -> bool:
	passes += int(ok)
	fails += int(not ok)
	print("FLYQA %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func _end() -> void:
	print("FLYQA summary: %d pass, %d fail" % [passes, fails])
	print("FLYQA GATE OK" if fails == 0 and passes > 0 else "FLYQA GATE BAD")
	quit(0 if fails == 0 else 1)

# ---------------------------------------------------------------- small helpers

func _light(s, night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)

func _stand(s, x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_y = s.hero_y

func _words(name: String) -> String:
	var n = qa.node(name)
	return String(n.text) if n != null else "<%s is not there>" % name

func _press(name: String) -> bool:
	var b = qa.node(name)
	if not check("'%s' can be pressed" % name, b != null and not b.disabled, "" if b == null else "'%s' %s" % [b.text, b.tooltip_text]):
		return false
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(QA.rect_of(b)):
		await qa.scroll_into_view(b)
	await qa.click(b)
	await qa.wait(0.4)
	return true

## Every visible word and button of a screen lies on the screen and inside `panel`, and no words are cut off.
func _fits(what: String, scr: Node, panel: Control) -> void:
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	check(what + ": the panel is on the screen", win.encloses(QA.rect_of(panel)), str(QA.rect_of(panel)))
	for n in scr.find_children("*", "Control", true, false):
		var c := n as Control
		if not c.is_visible_in_tree() or not (c is Label or c is Button) or c.size.x < 1.0:
			continue
		var in_list := false
		var p := c.get_parent()
		while p != null and p != scr:
			in_list = in_list or p is ScrollContainer
			p = p.get_parent()
		if not in_list and not QA.rect_of(panel).grow(2).encloses(QA.rect_of(c)):
			check("%s: '%s' is inside the panel" % [what, c.name], false, "'%s' %s of %s" % [c.text, QA.rect_of(c), QA.rect_of(panel)])
		if c is Label and c.autowrap_mode == TextServer.AUTOWRAP_OFF and c.get_minimum_size().x > c.size.x + 1.0:
			check("%s: '%s' is not cut off" % [what, c.name], false, c.text)

func _panel_open() -> void:
	main.hud_colony.panel.visible = false
	main.select_building(int(pad.id))
	await qa.wait(0.6)
	if not main.hud_colony.panel.is_visible_in_tree():
		var sp = qa.world_point(Vector2i(int(pad.x) + 2, int(pad.y) + 2))
		if sp != null:
			await qa.click(sp, MOUSE_BUTTON_RIGHT)
			await qa.wait(0.6)

# ---------------------------------------------------------------- the way there

func _town(s) -> bool:
	s.paused = true
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.difficulty = Defs.Difficulty.PEACEFUL
	s.colony.tech.levels_switch_on()
	s.colony.tech.unlock_all(true)
	s.colony.tech.done["space_alloys"] = true
	spot = Rig._spot(s, 14, 12)
	if not check("room for a town", spot.x >= 0):
		return false
	pad = Rig._add(s, "launch_pad", spot.x + 4, spot.y + 3)
	Rig._add(s, "warehouse", spot.x + 10, spot.y + 3)
	for i in 3:
		Rig._add(s, "house", spot.x, spot.y + 3 + i * 3)
	ShipRig.new()._grow(s, 0, 12)
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 260
	pad["rk"] = {"s": 5, "n": 0}
	main.set_hand("")
	_stand(s, spot.x + 6, spot.y + 10)
	return true

func _load(s) -> void:
	await _panel_open()
	var row = main.hud_colony.pad_row
	check("the pad's three flight buttons show", row.flight.is_visible_in_tree())
	check("Launch waits, and says for what", row.launch_btn.disabled and row.flight_why.text == Manifest.E_EMPTY, "'%s'" % row.flight_why.text)
	await qa.shot("1-pad-empty")
	if not await _press("FlightLoad"):
		return
	var ls = main.space_ui.load_screen
	if not check("Load opens the loading screen", ls.is_open()):
		return
	_fits("loading", ls, ls.panel)
	await qa.shot("2-load-empty")
	await _press("CrewPlus")
	check("plus takes one settler", _words("CrewLine") == "Settlers: 1 of %d" % Manifest.MAX_PEOPLE, _words("CrewLine"))
	await _press("CrewMinus")
	check("minus lets him stay", _words("CrewLine") == "Settlers: 0 of %d" % Manifest.MAX_PEOPLE, _words("CrewLine"))
	await _press("PackBase")
	var plan: Dictionary = ls.plan.duplicate(true)
	check("the new base has settlers and goods", int(plan.people) > 0 and not (plan.goods as Dictionary).is_empty(), str(plan))
	_fits("packed", ls, ls.panel)
	await qa.shot("3-load-packed")
	var g: int = (plan.goods as Dictionary).keys()[0]
	var free: int = Manifest.free_goods(s.colony, g)
	check("the line says how much is in storage", _words("Have_%s" % Defs.RES_IDS[g]).contains(str(free)), "%s / %d" % [_words("Have_%s" % Defs.RES_IDS[g]), free])
	s.paused = false
	await _press("LoadShip")
	await qa.until(func(): return not uni.ships(main.me).is_empty(), 3.0)
	var ship: Dictionary = uni.ships(main.me)[0] if not uni.ships(main.me).is_empty() else {}
	if not check("the ship is on the pad", not ship.is_empty(), str(uni.calls)):
		return
	var n := 0
	for x in ship.goods:
		n += int(x[1])
	var want := 0
	for x in plan.goods.values():
		want += int(x)
	check("the ship holds the plan", int(ship.people) == int(plan.people) and n == want and ship.hero == plan.hero, "%s / %s" % [ship, plan])
	await qa.wait(0.6)
	await qa.shot("4-loaded")
	if ls.is_open():
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.3)
	check("the loading screen is closed", not ls.is_open())

func _choose(s) -> void:
	await _panel_open()
	var row = main.hud_colony.pad_row
	check("the panel says what is aboard", row.flight_info.text.contains("ettler"), "'%s'" % row.flight_info.text)
	check("Launch waits for a place", row.launch_btn.disabled and row.flight_why.text.contains("place to land"), "'%s'" % row.flight_why.text)
	await qa.shot("5-pad-loaded")
	if not await _press("FlightWhere"):
		return
	var sm = main.space_ui.space_map
	if not check("Where to opens the travel map", sm.is_open()):
		return
	_fits("travel map", sm, sm.panel)
	await qa.shot("6-map-target")
	var gal = uni.gal()
	for id in gal.body_ids(0):
		if id == uni.target() or id == 0:
			continue
		var at: Vector2 = sm.screen_pos(id)
		if at == Vector2.INF or not Rect2(Vector2.ZERO, Vector2(root.size)).has_point(at):
			continue
		await qa.click(at)
		await qa.wait(0.4)
		check("another planet can not be reached yet", _words("TravelGo") == SpaceMap.NO_WAY and qa.node("TravelGo").disabled, "%s '%s'" % [gal.body_name(id), _words("TravelGo")])
		await qa.shot("7-map-no-way")
		break
	await qa.click(sm.screen_pos(uni.target()))
	await qa.wait(0.4)
	check("the planet in reach can be chosen", _words("TravelGo") == "Choose a place to land", _words("TravelGo"))
	if not await _press("TravelGo"):
		return
	var pk = main.space_ui.picker
	if not check("the landing picker opens", await qa.until(func(): return pk.is_open(), 8.0)):
		return
	await qa.wait(2.0)
	_fits("landing", pk, pk.panel)
	await qa.shot("8-landing-open")
	var spots: Array = uni.good_spots(uni.target(), main.me)
	check("up to five places are offered", qa.node("Place1") != null and spots.size() <= 5, "%d" % spots.size())
	# the sea, or the edge of the seen ground, is refused with a reason
	var refused := false
	for d in [Vector2i(0, 0), Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 9), Vector2i(0, -9), Vector2i(18, 8), Vector2i(-18, -8), Vector2i(20, -8)]:
		var t: Vector2i = spots[0] + d
		var why: String = uni.landing(uni.target(), t.x, t.y)
		if why == "" or refused:
			continue
		await qa.click(pk.screen_pos(t))
		await qa.wait(0.4)
		refused = check("a bad place is refused with the sim's reason", _words("LandingLine").contains(why) and qa.node("LandHere").disabled, "'%s' / '%s'" % [_words("LandingLine"), why])
		await qa.shot("9-landing-refused")
	if qa.node("Place2") != null:
		await _press("Place2")
		await qa.wait(1.5)
		await qa.shot("10-landing-second")
	await _press("Place1")
	await qa.wait(1.5)
	check("the first place is the sim's", uni.landing(uni.target(), spots[0].x, spots[0].y) == "", str(spots[0]))
	await qa.shot("11-landing-chosen")
	await _press("LandHere")
	await qa.wait(0.5)
	check("all space screens are closed", not main.space_ui.is_open())
	var pick: Dictionary = main.space_ui.picks.values()[0] if not main.space_ui.picks.is_empty() else {}
	check("the place is kept", not pick.is_empty() and pick.spot == spots[0], str(pick))

func _launch(s) -> void:
	await _panel_open()
	var row = main.hud_colony.pad_row
	check("the panel says where it lands", row.flight_info.text.contains(uni.body_name(uni.target())), "'%s'" % row.flight_info.text)
	uni.refuse["launch"] = "The storm is too strong to launch."
	await qa.wait(0.6)
	check("the sim's reason stops the launch", row.launch_btn.disabled and row.flight_why.text == uni.refuse.launch, "'%s'" % row.flight_why.text)
	uni.refuse.clear()
	await qa.wait(0.6)
	check("nothing stops the launch", not row.launch_btn.disabled and row.flight_why.text == "", "'%s'" % row.flight_why.text)
	await qa.shot("12-pad-ready")
	if not await _press("FlightLaunch"):
		return
	await qa.until(func(): return not uni.ships(main.me).is_empty() and int(uni.ships(main.me)[0].phase) == 1, 3.0)
	var ship: Dictionary = uni.ships(main.me)[0]
	check("the ship is on its way", int(ship.phase) == 1, str(ship))
	check("the pad is empty", not pad.has("rk"))
	await qa.wait(1.0)
	await qa.shot("13-launched")

func _big_map(s) -> void:
	await qa.tap(KEY_M)
	await qa.wait(0.8)
	if not check("M opens the big map", main.map_view.visible):
		return
	await qa.shot("14-big-map")
	if not await _press("SpaceMapButton"):
		return
	var sm = main.space_ui.space_map
	if not check("the big map's button opens the space map", sm.is_open()):
		return
	var ship: Dictionary = uni.ships(main.me)[0]
	s.paused = true
	await qa.wait(0.6)
	check("the ship's line says the time left", _words("Ship1").contains(SpaceMap.time_text(int(ship.end) - uni.tick)), "'%s' / %s" % [_words("Ship1"), SpaceMap.time_text(int(ship.end) - uni.tick)])
	_fits("map with a ship", sm, sm.panel)
	await qa.shot("15-map-ship")
	s.paused = false
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	if sm.is_open():
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.3)
	check("Esc closes the space map", not sm.is_open())
	await qa.esc_clear()

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = Double.install(main)
	var s = main.sim
	check("the double holds the world on the screen", uni.home == s)
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(1.5)
	await _load(s)
	await _choose(s)
	await _launch(s)
	await _big_map(s)
	_end()
