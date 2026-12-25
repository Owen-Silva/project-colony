extends SceneTree
## SPACE screens in the running game (tools/qa/cloud_space_flight.sh, 1280x720 and 1920x1080): from a ready rocket to the
## other planet and back, every button pressed with the mouse, what the screens say checked against the sim.
## All of it on the real Universe; only the clock of a flight is turned forward (_at).
## Prints "FLYQA PASS|FAIL ..", "FLYQA summary: N pass, M fail", "FLYQA GATE OK|BAD". Shots into --out=DIR.

const QA = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const Inventory = preload("res://ui/inventory.gd")
const SpaceArt = preload("res://game/art/space_art.gd")
const LoadScreen = preload("res://ui/load_screen.gd")
const Rest = preload("res://sim/space/rest.gd")
const FrameRec = preload("res://tools/qa/frame_rec.gd")
const DrawProbe = preload("res://tools/qa/draw_probe.gd")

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
	Rig.light(s, night)

func _words(name: String) -> String:
	var n = qa.node(name)
	return String(n.text) if n != null else "<%s is not there>" % name

func _press(name: String) -> bool:
	var b = qa.node(name)
	if not check("'%s' can be pressed" % name, b != null and not b.disabled, "" if b == null else "'%s' %s" % [b.text, b.tooltip_text]):
		return false
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(QA.rect_of(b)):
		await qa.scroll_into_view(b)
	if not await _in_list(b):
		return check("'%s' can be scrolled to" % name, false, str(QA.rect_of(b)))
	await qa.click(b)
	await qa.wait(0.4)
	return true

## A button in a list that scrolls: turn the wheel over the list, as a player does, until the whole button shows. What is
## cut off by the list can still be inside the window, and a click there lands on whatever is drawn below the list.
func _in_list(c: Control) -> bool:
	var sc: Node = c.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc == null:
		return true
	var view := Rect2()
	for i in 40:
		view = QA.rect_of(sc as Control).intersection(Rect2(Vector2.ZERO, Vector2(root.size)))
		var r: Rect2 = QA.rect_of(c)
		if r.position.y >= view.position.y - 1.0 and r.end.y <= view.end.y + 1.0:
			return true
		await qa.wheel(view.get_center(), r.position.y < view.position.y, 1)
		await qa.frames(2)
	return view.has_point(QA.center_of(c))

## Every visible word and button of a screen lies on the screen and inside `panel`, and no words are cut off.
func _fits(what: String, scr: Node, panel: Control) -> void:
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	check(what + ": the panel is on the screen", win.encloses(QA.rect_of(panel)), str(QA.rect_of(panel)))
	for n in scr.find_children("*", "Control", true, false):
		var c := n as Control
		if not c.is_visible_in_tree() or not (c is Label or c is Button) or c.size.x < 1.0:
			continue
		if c.get_window() != scr.get_window():     # the words of a tooltip: a window of its own, over the panel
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
	var t: Dictionary = Rig.town(s)
	if not check("room for a town", not t.is_empty()):
		return false
	pad = t.pad
	spot = t.spot
	main.set_hand("")
	return true

## The hero and then nobody behind the rocket on the pad: it fades while he stands there.
func _fade(s) -> void:
	var back := Vector2i(int(pad.x) + 2, int(pad.y) - 1)
	Rig.stand(s, 0, back)
	await qa.wait(1.5)
	await qa.shot("0-behind-the-rocket")
	Rig.stand(s, 0, spot + Vector2i(6, 10))
	await qa.wait(1.5)
	await qa.shot("0-rocket-alone")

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
	check("what the game packs fits into a new base", LoadScreen.over_line(ls.plan) == "" and _words("LoadNote").begins_with("On the ship"), "%s '%s'" % [ls.plan, _words("LoadNote")])
	_fits("packed", ls, ls.panel)
	await qa.shot("3-load-packed")
	for i in 5:
		await _press("LoadMore10_stone")
	var over: int = LoadScreen._count(ls.plan) - LoadScreen.base_store()
	check("more than the new base can hold is said in red", over > 0 and _words("LoadNote").contains("%d will wait on the ship" % over), "%d '%s'" % [over, _words("LoadNote")])
	var plan: Dictionary = ls.plan.duplicate(true)
	check("the new base has settlers and goods", int(plan.people) > 0 and not (plan.goods as Dictionary).is_empty(), str(plan))
	_fits("too much", ls, ls.panel)
	await qa.shot("3-load-too-much")
	var g: int = (plan.goods as Dictionary).keys()[0]
	var stays: int = Manifest.free_goods(s.colony, g) - int(plan.goods[g])
	check("the line says how much stays in storage", _words("Have_%s" % Defs.RES_IDS[g]).contains(str(stays)), "%s / %d" % [_words("Have_%s" % Defs.RES_IDS[g]), stays])
	s.paused = false
	await _press("LoadShip")
	await qa.until(func(): return not uni.ships(main.me).is_empty(), 3.0)
	var ship: Dictionary = uni.ships(main.me)[0] if not uni.ships(main.me).is_empty() else {}
	if not check("the ship is on the pad", not ship.is_empty(), str(s.events)):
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
	var far := false
	for id in gal.body_ids(0):
		if id == uni.target() or id == 0:
			continue
		var at: Vector2 = sm.screen_pos(id)
		if at == Vector2.INF or not Rect2(Vector2.ZERO, Vector2(root.size)).has_point(at):
			continue
		far = true
		await qa.click(at)
		await qa.wait(0.4)
		check("another planet can not be reached yet", _words("TravelGo") == SpaceMap.NO_WAY and qa.node("TravelGo").disabled, "%s '%s'" % [gal.body_name(id), _words("TravelGo")])
		await qa.shot("7-map-no-way")
		break
	if not far:
		print("FLYQA SKIP another planet can not be reached yet: none on the map")
	await qa.click(sm.screen_pos(uni.target()))
	await qa.wait(0.4)
	check("the planet in reach can be chosen", _words("TravelGo") == "Choose a place to land", _words("TravelGo"))
	_rec_on()
	if not await _press("TravelGo"):
		return
	var pk = main.space_ui.picker
	if not check("the landing picker opens", await qa.until(func(): return pk.is_open(), 8.0)):
		return
	await _rec_shot("8-landing-looking")
	check("the places come in", await qa.until(func(): return not pk.looking(), 12.0))
	await qa.wait(2.0)
	_rec_off("landing picker opening", 250.0)
	_fits("landing", pk, pk.panel)
	await qa.shot("8-landing-open")
	var spots: Array = uni.good_spots(uni.target(), main.me)
	check("up to five places are offered", qa.node("Place1") != null and spots.size() <= 5, "%d" % spots.size())
	# the sea, or the edge of the seen ground, is refused with a reason
	var refused := false
	var tried := false
	for d in [Vector2i(0, 0), Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 9), Vector2i(0, -9), Vector2i(18, 8), Vector2i(-18, -8), Vector2i(20, -8)]:
		var t: Vector2i = spots[0] + d
		var why: String = uni.landing(uni.target(), t.x, t.y)
		if why == "" or refused:
			continue
		await qa.click(pk.screen_pos(t))
		await qa.wait(0.4)
		refused = check("a bad place is refused with the sim's reason", _words("LandingLine").contains(why) and qa.node("LandHere").disabled, "'%s' / '%s'" % [_words("LandingLine"), why])
		await qa.shot("9-landing-refused")
		tried = true
	if not tried:                      # every world is another one: here all eight are good land
		print("FLYQA SKIP a bad place is refused: no bad place near %s" % spots[0])
	if qa.node("Place2") == null:
		print("FLYQA SKIP the second place: only one is offered")
	else:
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
	var why: String = uni.why_launch(main.me, int(pad.id), uni.target())
	check("the button and the sim agree", row.launch_btn.disabled == (why != "") and row.flight_why.text == why, "'%s' / '%s'" % [row.flight_why.text, why])
	check("nothing stops the launch", not row.launch_btn.disabled and row.flight_why.text == "", "'%s'" % row.flight_why.text)
	await qa.shot("12-pad-ready")
	if not await _press("FlightLaunch"):
		return
	await qa.until(func(): return int(_ship().get("phase", 0)) == 1, 3.0)
	var ship := _ship()
	if not check("the ship is on its way", int(ship.get("phase", 0)) == 1, "%s %s" % [ship, s.events]):
		return
	check("the pad is empty", not pad.has("rk"))
	await _launch_shots("day")

func _ship() -> Dictionary:
	var l: Array = uni.ships(main.me)
	return l[0] if not l.is_empty() else {}

func _secs(since: int) -> float:
	return (uni.tick - since) / 30.0

func _launch_shots(when: String) -> void:
	var id := int(_ship().id)
	var t0 := int(_ship().start)
	_rec_on()
	for at in [0.9, 2.2, 3.4, 4.8]:
		await qa.until(func(): return _secs(t0) >= at, 8.0)
		_in_view("%s launch at %.1f s" % [when, at], id)
		if at < 1.0:
			check("the panels about the ship are gone", main.selected_id == 0 and not main.space_ui.card.is_open() \
				and not main.hud_colony.pad_row.is_visible_in_tree())
		await _rec_shot("13-launch-%s-%d" % [when, int(at * 10)])
	_rec_off("%s launch" % when, 100.0)

# ---------------------------------------------------------------- the time of a frame

var _rec                              # tools/qa/frame_rec.gd
var _idle_ms := 0.0                   # the longest frame while nothing happens on this machine

func _rec_on() -> void:
	if _rec == null:
		_rec = FrameRec.new(self, main)
	_rec.start()

## Writing the picture takes longer than any frame of the game: this frame and the few after it (the clock catches up)
## don't count.
func _rec_shot(name: String) -> void:
	_rec.pause()
	await qa.shot(name)
	_rec.pause(5)

func _rec_off(what: String, most := 0.0) -> float:
	var r: Dictionary = _rec.stop(what)
	print("FLYQA note " + r.line)
	if r.has("count"):
		print("FLYCOUNT " + JSON.stringify({"what": what, "n": r.n, "mid": r.mid, "count": r.count}))
	if most > 0.0:
		var top := maxf(most, _idle_ms * 1.5)
		check("no frame of the %s takes over %d ms" % [what, int(top)], r.top <= top, "%.1f, idle %.1f" % [r.top, _idle_ms])
	if what == OS.get_environment("FLY_STOP"):    # cloud_space_frames_count.sh: nothing after this part is needed
		_end()
	return r.top

## The whole ship stands between the top bar and the bottom bar.
func _in_view(what: String, id: int) -> void:
	var s: Dictionary = main.space_ui.ships.ride_spot(id)
	if not check(what + ": I see the ship", not s.is_empty() and not main.space_ui.flight.is_open() and main.space_ui.view.riding(), "%s %s" % [s, main.space_ui.view.riding()]):
		return
	var vs: Vector2 = main.get_viewport().get_visible_rect().size
	var z := float(main.zoom)
	var d: Vector2 = s.at - Vector2(0, s.rise) - main.camera.position - Vector2(main.chunks.origin_x, main.chunks.origin_y)
	d.x = wrapf(d.x, -Defs.WORLD_W * 8.0, Defs.WORLD_W * 8.0)
	var h := SpaceArt.ROCKET_H * z
	var box := Rect2(vs * 0.5 + d * z - Vector2(20 * z, h * 0.5), Vector2(40 * z, h))
	var top: float = main.hud_colony.top_rect().end.y
	var low: float = main.hud_colony.bottom_rect().position.y
	check(what + ": the ship is under the top bar", box.position.y >= top - 2.0 and box.position.x >= 0.0 and box.end.x <= vs.x, "%s, bar to %.0f, zoom %s" % [box, top, z])
	check(what + ": and over the bottom bar", box.end.y <= low + 2.0 or h > low - top - 8.0 * z, "%s, bar from %.0f" % [box, low])
	check(what + ": no pin and no red box on it", not main.wp_markers.canvas.visible and not main.hud_survival.banner.is_visible_in_tree())

## Turn the clock of my ship: `p` of a trip of 3 minutes is behind it.
func _at(p: float) -> void:
	var r: Dictionary = uni.fleet.ship(int(_ship().id))
	r.t0 = uni.tick - int(5400 * p)
	r.t1 = r.t0 + 5400

func _aboard(first: bool) -> void:
	var fl = main.space_ui.flight
	check("my hero is aboard", uni.where(main.me) < 0, str(uni.where(main.me)))
	_rec_on()
	await qa.until(func(): return fl.is_open(), 14.0)
	check("the flight opens by itself after the launch", fl.is_open())
	await qa.wait(0.3)
	check("only the sky shows: no bars, no pins, no red box", not main.hud_colony.visible and not main.hud_survival.visible and not main.wp_markers.canvas.visible,
		"%s %s %s" % [main.hud_colony.visible, main.hud_survival.visible, main.wp_markers.canvas.visible])
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	var fp = qa.node("FlightPanel")
	check("its panel is on the screen", fp != null and win.encloses(QA.rect_of(fp)), "not there" if fp == null else str(QA.rect_of(fp)))
	for p in [0.05, 0.5, 0.93]:
		_at(p)
		await qa.wait(0.7)
		await _rec_shot("16-flight-%s-%d" % ["there" if first else "back", int(p * 100)])
	_rec_off("flight %s" % ("there" if first else "home"))
	var left := int(_ship().end) - int(uni.tick)
	var ok := false
	for d in range(-30, 31):
		ok = ok or _words("FlightTime").begins_with(SpaceMap.time_text(left + d))
	check("the time left is the sim's", ok, "'%s' / %s" % [_words("FlightTime"), SpaceMap.time_text(left)])
	check("the line names the planet", _words("FlightLine").contains(uni.body_name(int(_ship().to))), _words("FlightLine"))
	_at(0.4)
	await _press("FlightTowns")
	check("I can go back to my town", not fl.is_open() and fl.card.visible)
	check("the small card is on the screen", win.encloses(QA.rect_of(fl.card)), str(QA.rect_of(fl.card)))
	for k in main.hud_colony.bottom_rects():
		check("the small card keeps off the bar", not (k as Rect2).intersects(QA.rect_of(fl.card)), "%s %s" % [k, QA.rect_of(fl.card)])
	await qa.shot("17-flight-card")
	var eye: Vector2 = Vector2(main.space_ui.view.eye_x, main.space_ui.view.eye_y)
	await qa.hold_key(KEY_D, 0.8)
	check("the keys move my eye", main.space_ui.view.eye_x != eye.x, "%s" % eye)
	await _press("FlightSee")
	check("See the flight opens it again", fl.is_open())
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	check("Esc closes the flight", not fl.is_open())

func _land(when: String, first: bool) -> void:
	var to := int(_ship().to)
	if first:
		await _press("FlightSee")
	var r: Dictionary = uni.fleet.ship(int(_ship().id))
	r.t1 = uni.tick + 9 * 30
	var t1 := int(r.t1)
	var id := int(r.id)
	var waits := maxi(0, LoadScreen._count(main.space_ui._cargo(_ship())) - LoadScreen.base_takes(main.space_ui._cargo(_ship())))
	_rec_on()
	if first and OS.get_environment("FLY_PROBE") == "1":
		var probe := DrawProbe.new()
		probe.main = main
		probe.to = to
		root.add_child(probe)
		check("every group of the new picture was drawn on its own", await qa.until(func(): return probe.done, 240.0))
		_end()
		await qa.wait(1e6)
	if first:
		await qa.until(func(): return uni.where(main.me) == to and main.space_ui.here() == to, 14.0)
		await qa.frames(4)               # the turn to the new planet is behind us, so the picture hides no long frame
		await _rec_shot("18-land-%s-veil" % when)
	else:
		for at in [-3.4, -2.2, -1.1, -0.3]:
			await qa.until(func(): return _secs(t1) >= at, 12.0)
			if at == -0.3:
				_in_view("%s landing" % when, id)
			await _rec_shot("18-land-%s-%d" % [when, int(-at * 10)])
		check("my eyes went to where it lands", main.space_ui.here() == to, str(main.space_ui.here()))
	await qa.until(func(): return _secs(t1) >= 0.7, 12.0)
	if first:                            # the ship that came home is empty and gone at once
		_in_view("%s landing" % when, id)
	await _rec_shot("18-land-%s-smoke" % when)
	if first and waits > 0:
		check("the loading screen's number was right", LoadScreen._count(main.space_ui._cargo(_ship())) == waits, "%d / %s" % [waits, _ship()])
		check("one friendly line about what waits on the ship", await qa.until(func(): return main.hud.toast_text().contains("%d goods wait on the ship" % waits), 5.0),
			"%d '%s', to say '%s', watched %d, turning %s, riding %s, quiet %s" % [waits, main.hud.toast_text(), main.space_ui._say, main.space_ui._watched, main.space_ui.view.turning(), main.space_ui.view.riding(), main.space_ui._quiet])
		await _rec_shot("18-land-%s-full" % when)
		check("and no red box", not main.hud_survival.banner.visible)
	check("my hero is down", uni.where(main.me) == to, "%d %s" % [uni.where(main.me), _ship()])
	check("I see the planet he is on", main.space_ui.here() == to and main.sim == uni.bodies.get(to), str(main.space_ui.here()))
	await qa.until(func(): return _secs(t1) >= 3.5, 12.0)
	_rec_off("%s landing" % when, 100.0)
	await qa.until(func(): return not main.space_ui.view.riding(), 5.0)
	await qa.wait(0.6)
	check("the landing is over for the screens too", main.space_ui._watched == 0 and (first or not main.hud_survival.box_waits), "watched %d, box waits %s" % [main.space_ui._watched, main.hud_survival.box_waits])
	check("the name top left is this planet's", main.hud_survival.planet_label.text == (main.planet_name if to == 0 else uni.body_name(to)), main.hud_survival.planet_label.text)
	_bars_here("%s landing" % when)
	await qa.shot("19-landed-%s" % when)

## My hero stands where I look: his Health and Pack bars are on the screen.
func _bars_here(what: String) -> void:
	var hp = main.hud_survival.hp_bar
	var pack = main.hud_colony.pack_box
	check("%s: the Health and Pack bars are there" % what, not main.hero_away() and hp.is_visible_in_tree() and pack.is_visible_in_tree(), "away %s, health %s, pack %s" % [main.hero_away(), hp.is_visible_in_tree(), pack.is_visible_in_tree()])

func _back() -> void:
	var to: int = uni.target()
	var s = main.sim
	var ship := _ship()
	if not check("the ship stands in the open with fuel", not ship.is_empty() and int(ship.pad) < 0 and ship.fuel, str(ship)):
		return
	print("FLYQA note town there: people %d, buildings %d, events %s" % [uni.population(main.me, to), main.my_colony().buildings.size(), s.events])
	_light(s, true)
	await qa.wait(2.5)
	await qa.shot("20-stand-night")
	var sp = qa.world_point(ship.at + Vector2i(0, -2))
	if check("the ship is on the screen", sp != null):
		await qa.click(sp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.6)
	var card = main.space_ui.card
	if not check("a right click opens the ship's panel", card.is_open()):
		return
	check("the ship's panel says where it stands", _words("ShipPlace").contains(uni.body_name(to)), _words("ShipPlace"))
	await qa.shot("21-ship-card")
	if not await _press("FlightLoad"):
		return
	var ls = main.space_ui.load_screen
	await qa.shot("22-load-back")
	if not ls.plan.hero:
		await _press("HeroGoes")
	await _press("LoadShip")
	await qa.until(func(): return uni.where(main.me) < 0, 3.0)
	check("he is aboard", uni.where(main.me) < 0)
	if ls.is_open():
		await qa.tap(KEY_ESCAPE)
	await qa.wait(0.6)
	if not card.is_open():
		await _press_ship()
	var row = card.row
	check("the way home needs no search for a place", not row.launch_btn.disabled and row.flight_info.text.contains("launch pad"), "'%s' / '%s'" % [row.flight_info.text, row.flight_why.text])
	await qa.shot("23-ready-back")
	if not await _press("FlightLaunch"):
		return
	await qa.until(func(): return int(_ship().get("phase", 0)) == 1, 3.0)
	if check("the ship flies home", int(_ship().get("phase", 0)) == 1, str(_ship())):
		await _launch_shots("night")
		await _aboard(false)
		_light(uni.home, true)
		await _land("night", false)
		check("the rocket is on my pad again", Pad.state(uni.home.colony.building(int(pad.id))) == Pad.FILLING, str(uni.home.colony.building(int(pad.id)).get("rk")))
		check("no ship is left", uni.ships(main.me).is_empty(), str(uni.ships(main.me)))

## An army stands at my town while I look at the other planet: the card names the planet and Show brings me to the army.
## The army is a row put in by hand (the clock stands still meanwhile); the text and the button are the game's.
func _army_elsewhere(to: int) -> void:
	var s = main.uni.home
	var cids: Array = s.civs.civ_ids() if s.civs != null else []
	var c = s.colony
	if cids.is_empty() or c == null or s.civ_war == null:
		print("FLYQA SKIP the army card: no civilization in this world")
		return
	var cid := int(cids[0])
	s.players[0].trade.meet(s, cid, "test")
	await _press("PlanetButton")
	await qa.until(func(): return main.space_ui.here() == to, 6.0)
	await qa.until(func(): return not main.chunks.bake_pending(), 20.0)
	print("FLYQA note the ground of the other planet was painted %.0f ms after the press" % main.chunks.landing_wait_ms)
	await qa.wait(1.0)
	s.paused = true
	var r := {"cid": cid, "pid": 0, "state": 3, "kinds": [], "loot": [], "squads": []}
	for k in s.civ_war.K_INT:
		if not r.has(k):
			r[k] = 0
	r.state = int(s.civ_war.St.HERE)
	r.since = s.tick
	r.soldiers = 14
	r.tx = c.home.x
	r.ty = c.home.y
	r.ex = posmod(c.home.x + 18, s.Defs.WORLD_W)
	r.ey = c.home.y
	var had = s.civ_war.rows.get(cid)
	s.civ_war.rows[cid] = r
	await qa.wait(1.5)
	var box = main.hud.army_banner
	check("the army card is up on the other planet", box.visible and box.col.get_child_count() == 1)
	if box.col.get_child_count() == 1:
		var text: String = box.col.get_child(0).get_node("Words").text
		check("it names the planet and the soldiers", text.contains("your town on %s: 14 soldiers" % main.uni.body_name(0)), text)
		check("it fits the window", Rect2(Vector2.ZERO, box.get_viewport_rect().size).encloses(box.get_global_rect()), str(box.get_global_rect()))
		check("it keeps off the goal cards", not main.hud._goal_cards_rect().intersects(box.get_global_rect()), "%s %s" % [main.hud._goal_cards_rect(), box.get_global_rect()])
		await qa.shot("35-army-elsewhere")
		await qa.click(box.col.get_child(0).get_node("Show").get_global_rect().get_center())
		await qa.wait(1.2)
		check("Show brings me home, to the army", main.sim == s and main.command.active and main.space_ui.here() == 0)
		check("and there it says is here", box.col.get_child_count() == 1 and box.col.get_child(0).get_node("Words").text.contains("is here: 14"))
		await qa.shot("36-army-shown")
	s.civ_war.rows.erase(cid)
	if had != null:
		s.civ_war.rows[cid] = had
	s.paused = false
	await qa.wait(0.5)
	await qa.esc_clear()
	if main.command.active:
		await qa.tap(KEY_ESCAPE)
	if main.sim != s:
		await _press("PlanetButton")
	await qa.wait(1.0)
	check("the hero has the camera again", main.sim == s and not main.command.active)

func _press_ship() -> void:
	var sp = qa.world_point(_ship().at + Vector2i(0, -2))
	if sp != null:
		await qa.click(sp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.6)

## The same moment for every count: day, the ground painted, the trees and rocks in, and a second of rest.
func _still() -> void:
	_light(main.sim, false)
	var ok: bool = await qa.until(func(): return not main.chunks.bake_pending() and main.chunks.objects.pending() == 0, 20.0)
	if not ok:
		print("FLYQA note not at rest after 20 s: bake %s, squares %d" % [main.chunks.bake_pending(), main.chunks.objects.pending()])
	await qa.wait(1.5)

## How many nodes of each kind there are now.
func _kinds(n: Node, d := {}) -> Dictionary:
	var scr = n.get_script()
	var k: String = n.get_class() + (" " + String(scr.resource_path).get_file() if scr != null else "")
	d[k] = int(d.get(k, 0)) + 1
	for c in n.get_children(true):
		_kinds(c, d)
	return d

func _switch() -> void:
	var to: int = uni.target()
	var b = main.space_ui.view.button
	_light(uni.home, false)
	await qa.wait(1.0)
	if not check("the planet button shows and says where I am", b.is_visible_in_tree() and b.text == uni.body_name(0), b.text):
		return
	await qa.shot("30-switch-home")
	await qa.until(func(): return uni.asleep(to), 1.0)
	print("FLYQA note asleep before the press: %s" % uni.asleep(to))
	main.select_building(int(pad.id))
	await qa.wait(0.5)
	main.space_ui.view.press_next()      # with a panel of home open (small windows hide the button behind it)
	await qa.wait(1.0)
	check("no panel of the old planet is left", not main.hud_colony.panel.visible and main.selected_id == 0)
	main.space_ui.view.press_next()
	await qa.wait(1.0)
	check("back home for the real press", main.space_ui.here() == 0, str(main.space_ui.here()))
	await _press("PlanetButton")
	check("the button brings me there, also when it slept", await qa.until(func(): return main.space_ui.here() == to and main.sim == uni.bodies.get(to), 6.0), str(main.space_ui.here()))
	_light(main.sim, false)
	await qa.wait(1.5)
	check("its name is on the button", b.text == uni.body_name(to), b.text)
	check("the name top left changed too", main.hud_survival.planet_label.text == uni.body_name(to), main.hud_survival.planet_label.text)
	check("my hero is not here", main.hero_away())
	await qa.shot("31-switch-there")
	await qa.tap(KEY_M)
	await qa.wait(0.8)
	await qa.shot("32-switch-bigmap")
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.4)
	await qa.click_menu_slot(0)
	await qa.wait(0.8)
	await qa.shot("33-switch-menu")
	await qa.esc_clear()
	await _press("PlanetButton")
	await qa.wait(1.0)
	check("and home again", main.space_ui.here() == 0 and main.sim == uni.home and not main.hero_away())
	_bars_here("back home")
	await qa.shot("34-switch-back")
	await _army_elsewhere(to)
	var ms: Array = []
	var slow: Array = []
	var n0 := 0
	var m0 := 0
	var o0 := 0
	var k0 := {}
	var worst := ""
	var there: Array = []
	var back: Array = []
	for i in 105:
		if i > 5 and (i - 5) % 20 == 0:
			await _still()
			print("FLYQA note after %d switches: planet %d, %d nodes" % [i - 5, main.space_ui.here(), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
		if i == 5:
			await _still()
			k0 = _kinds(root)
			n0 = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			o0 = int(Performance.get_monitor(Performance.OBJECT_COUNT))
			m0 = OS.get_static_memory_usage()
		var want: int = to if main.space_ui.here() == 0 else 0
		if want == to and not uni.bodies.has(to):
			await qa.until(func(): return uni.bodies.has(to), 5.0)
		_rec_on()
		await qa.frames(1)
		var t := Time.get_ticks_usec()
		b.pressed.emit()
		var a := (Time.get_ticks_usec() - t) / 1000.0
		await qa.frames(1)
		var c := (Time.get_ticks_usec() - t) / 1000.0
		var one: Dictionary = _rec.stop("switch")
		await qa.frames(3)
		if i >= 5 and (slow.is_empty() or c > slow.max()):
			worst = "switch %d to planet %d: call %.0f ms, %s" % [i - 5, want, a, one.line]
		if i >= 5:
			(there if want == to else back).append(c)
		if i >= 5:
			ms.append(a)
			slow.append(c)
		if main.space_ui.here() != want:
			check("switch %d arrives" % i, false, "%d want %d" % [main.space_ui.here(), want])
			break
	await _still()
	ms.sort()
	slow.sort()
	if ms.size() == 100:
		print("FLYQA note 100 switches: call ms median %.1f max %.1f; with the next frame median %.1f max %.1f" % [ms[50], ms[99], slow[50], slow[99]])
		print("FLYQA note the longest " + worst)
		for w in [["there", there], ["back", back]]:
			w[1].sort()
			print("FLYQA note the frame after the press, %s: median %.0f, the five longest %s" % [w[0], w[1][w[1].size() / 2], w[1].slice(-5).map(func(v): return int(v))])
		# The frame after the press is drawn by the processor on the cloud machine: at 1920 x 1080 the quiet town alone
		# takes 251 ms there, so the limit follows it like the other frames' (_rec_off). Our own work is held apart from it.
		check("a switch takes under 100 ms", ms[99] < 100.0, "%.1f" % ms[99])
		var top := maxf(250.0, _idle_ms * 1.5)
		check("with the next frame under %d ms" % int(top), slow[99] < top, "%.1f, idle %.1f" % [slow[99], _idle_ms])
		var n1 := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		var m1 := OS.get_static_memory_usage()
		var k1 := _kinds(root)
		for k in k1.merged(k0):
			if absi(int(k1.get(k, 0)) - int(k0.get(k, 0))) >= 5:
				print("FLYQA note nodes of kind %s: %d to %d" % [k, int(k0.get(k, 0)), int(k1.get(k, 0))])
		print("FLYQA note nodes %d to %d, objects %d to %d, memory %.1f to %.1f MB" % [n0, n1, o0, int(Performance.get_monitor(Performance.OBJECT_COUNT)), m0 / 1e6, m1 / 1e6])
		check("the nodes stay as many (2%)", absi(n1 - n0) * 50 <= n0, "%d to %d" % [n0, n1])
		check("the memory stays flat (2%)", absi(m1 - m0) * 50 <= m0, "%d of %d" % [m1 - m0, m0])

## My town over there sleeps for three days, then wakes while I am at home: the card, its words against the sim's news.
func _away() -> void:
	var to: int = uni.target()
	var card = main.space_ui.away
	if main.space_ui.here() != 0:
		await _press("PlanetButton")
		await qa.until(func(): return main.space_ui.here() == 0, 6.0)
	check("no card for short sleeps", not card.is_open())
	if uni.awake_rows.has(to):
		uni.awake_rows[to].stay = 0
	if not check("the town over there goes to sleep", await qa.until(func(): return uni.asleep(to), 8.0), "awake for: '%s'" % (Rest.why_awake(uni, to) if uni.bodies.has(to) else "")):
		return
	var n: Dictionary = uni.naps[to]
	n.since = int(n.since) - 3 * Defs.DAY_TICKS - 100
	n.wake = uni.tick + 60
	if not check("the card comes when it wakes", await qa.until(func(): return card.is_open(), 12.0), "%s" % [uni.news(main.me)]):
		return
	await qa.wait(0.4)
	var row := {}
	for r in uni.news(main.me):
		if int(r.body) == to:
			row = r
	check("it names the planet and the days", int(row.days) >= 3 and _words("AwayLine").contains(uni.body_name(to)) and _words("AwayLine").contains("%d days" % int(row.days)), "'%s' / %s" % [_words("AwayLine"), row])
	var bad := []
	var shown := 0
	for g in row.goods:
		var l = qa.node("Away_" + String(Defs.RES_IDS[int(g[0])]))
		if l == null:
			continue
		shown += 1
		if l.text != "%+d %s" % [int(g[1]), Defs.RES_NAMES[int(g[0])]]:
			bad.append([l.text, g])
	check("its goods are the sim's", bad.is_empty() and shown == mini(6, (row.goods as Array).size()), "%d of %d %s" % [shown, (row.goods as Array).size(), bad])
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	check("the card is on the screen", win.encloses(QA.rect_of(card)), str(QA.rect_of(card)))
	for k in main.hud_colony.bottom_rects():
		check("the card keeps off the bar", not (k as Rect2).intersects(QA.rect_of(card)), "%s %s" % [k, QA.rect_of(card)])
	await qa.shot("40-while-away")
	await _press("AwayShow")
	check("Show the town brings me there", await qa.until(func(): return main.space_ui.here() == to, 6.0) and not card.is_open(), str(main.space_ui.here()))
	await qa.wait(1.0)
	check("it does not come twice", not card.is_open())
	await qa.shot("41-the-town")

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
	var ship := _ship()
	s.paused = true
	await qa.wait(0.6)
	check("the ship's line says the time left", _words("Ship1").contains(SpaceMap.time_text(int(ship.end) - uni.tick)), "'%s' / %s" % [_words("Ship1"), SpaceMap.time_text(int(ship.end) - uni.tick)])
	_fits("map with a ship", sm, sm.panel)
	await qa.shot("15-map-ship")
	s.paused = false
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	check("one Esc closes the space map", not sm.is_open())
	if main.map_view.visible:            # and no Esc more: the next one belongs to the flight that has just opened
		await qa.tap(KEY_ESCAPE)

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	var s = main.sim
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(1.5)
	await _fade(s)
	_rec_on()
	await qa.wait(6.0)
	_idle_ms = _rec_off("quiet town")
	await _load(s)
	await _choose(s)
	await _launch(s)
	if int(_ship().get("phase", 0)) == 1:
		await _big_map(s)
		await _aboard(true)
		await _land("day", true)
		await _back()
		await _switch()
		await _away()
	_end()
