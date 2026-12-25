extends SceneTree
## Lane orbit-5: the screens for ships and fights in orbit, in the real game with real clicks: opened from the travel map,
## every order, grey buttons and their reasons, a warning, a fight, the rest after it, the ground to drop, fire and land
## on, the banner while I look at home, and a blockade. Ships and fights are put up by hand, time stands still.
##   Godot --path . --resolution 1280x720 -s tools/qa/orbit_view_qa.gd --no-title -- --out=shots
## Prints "ORBQA ..." lines and "ORBQA GATE OK|BAD". Runs in the cloud: tools/qa/cloud_orbit_view.sh.

const QA = preload("res://tools/qa/qa_lib.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const OrbitView = preload("res://ui/orbit_view.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const MeView = preload("res://game/me_view.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Defs = preload("res://sim/defs.gd")

const NO_FIGHTER := "You need at least one fighter for that. Other ships can only help."
const WRONG := "This ship can't do that."       # the stand-in's word for a ship of the wrong kind
const TOUCH := 28.0                             # a button on a phone is at least this high and wide, screen px
const POINT := "Point at a button to see what it does."
const TAP := "Tap a button to give an order."                              # on a phone: a finger does not point

var qa
var main
var uni
var ui
var o
var to := 0
var planet := ""
var out := "shots"
var passes := 0
var fails := 0
var sent: Array = []
var ids := {}                                   # name of a ship -> its id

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
	print("ORBQA %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func same(what: String, got: String, want: String) -> bool:
	return check(what, got == want, "'%s'" % got if got == want else "'%s', not '%s'" % [got, want])

func _end() -> void:
	print("ORBQA summary: %d pass, %d fail" % [passes, fails])
	print("ORBQA GATE OK" if fails == 0 and passes > 0 else "ORBQA GATE BAD")
	quit(0 if fails == 0 else 1)

# --- Helpers ---------------------------------------------------------------------------------------------------------

func _win() -> Rect2:
	return Rect2(Vector2.ZERO, Vector2(root.size))

func _phone() -> bool:
	return root.size.x < 480

func _words(name: String, from: Node = null) -> String:
	var n = qa.node(name, from)
	return String(n.text) if n != null else "<%s is not there>" % name

func _all(n: Node) -> String:
	var t := PackedStringArray()
	for c in n.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and c.is_visible_in_tree():
			t.append(String(c.text))
	return "|".join(t)

func _scroll_of(c: Node) -> ScrollContainer:
	var p := c.get_parent()
	while p != null and not p is ScrollContainer:
		p = p.get_parent()
	return p

## The part of `c` the player can see: what its lists do not cut away.
func _seen(c: Control) -> Rect2:
	var r: Rect2 = QA.rect_of(c).intersection(_win())
	var s := _scroll_of(c)
	while s != null:
		r = r.intersection(QA.rect_of(s))
		s = _scroll_of(s)
	return r

## Turns the wheel over the list `c` is in until all of it shows.
func _bring(c: Control) -> void:
	var s := _scroll_of(c)
	for i in 40:
		if s == null or _seen(c).size.y >= minf(QA.rect_of(c).size.y, QA.rect_of(s).size.y) - 1.0:
			return
		var was := s.scroll_vertical
		await qa.wheel(QA.center_of(s), QA.center_of(c).y < QA.center_of(s).y, 1)
		await qa.frames(3)
		if s.scroll_vertical == was:
			return

## The mouse on `c`: is `c` what a click there would hit?
func _over(c: Control) -> bool:
	await _bring(c)
	await qa.point(_seen(c).get_center())
	await qa.frames(2)
	var got := root.gui_get_hovered_control()
	return got != null and (got == c or c.is_ancestor_of(got))

func _press(name: String, from: Node = null) -> bool:
	var b = qa.node(name, from)
	if not check("'%s' can be pressed" % name, b != null and not b.disabled, "not there" if b == null else String(b.text)):
		return false
	if not check("'%s' is not covered" % name, await _over(b), str(root.gui_get_hovered_control())):
		return false
	await qa.click(_seen(b).get_center())
	await qa.wait(0.35)
	return true

## Everything on `scr` is on the screen, whole, on nothing else, and big enough for a finger on a phone.
func _fits(what: String, scr: Node, panel: Control = null) -> void:
	var win := _win()
	var bad := 0
	if panel != null:
		check(what + ": on the screen", win.encloses(QA.rect_of(panel)), str(QA.rect_of(panel)))
	var all: Array = []
	for c: Control in scr.find_children("*", "Control", true, false):
		if not c.is_visible_in_tree() or not (c is Label or c is Button) or c.size.x < 1.0 or String(c.text) == "":
			continue
		var r: Rect2 = QA.rect_of(c)
		var s := _scroll_of(c)
		if s != null and scr.is_ancestor_of(s):
			var l: Rect2 = QA.rect_of(s)
			if r.position.x < l.position.x - 1.0 or r.end.x > l.end.x + 1.0:
				bad += 1
				check("%s: '%s' is as wide as its list" % [what, c.name], false, "'%s' %s of %s" % [c.text, r, l])
		elif not (win if panel == null else QA.rect_of(panel).grow(2)).encloses(r):
			bad += 1
			check("%s: '%s' is on the screen" % [what, c.name], false, "'%s' %s" % [c.text, r])
		if c is Label and ((c.autowrap_mode == TextServer.AUTOWRAP_OFF and c.get_minimum_size().x > c.size.x + 1.0)
				or c.get_visible_line_count() < c.get_line_count()):
			bad += 1
			check("%s: '%s' is not cut off" % [what, c.name], false, "'%s' %s" % [c.text, r])
		if c is Button and _phone() and minf(r.size.x, r.size.y) < TOUCH:
			bad += 1
			check("%s: '%s' is big enough for a finger" % [what, c.name], false, "'%s' %s" % [c.text, r.size])
		var v := _seen(c)
		if v.size.x < 1.0 or v.size.y < 1.0:
			continue
		for e: Array in all:
			var both: Rect2 = v.intersection(e[1])
			if both.size.x > 2.0 and both.size.y > 2.0 and not e[0].is_ancestor_of(c):
				bad += 1
				check("%s: '%s' and '%s' are not on top of each other" % [what, c.name, e[0].name], false, "%s %s" % [v, e[1]])
		all.append([c, v])
	check("%s: %d words and buttons, all in place" % [what, all.size()], bad == 0 and all.size() > 0)

func _look(what: String, pic: String) -> void:
	await qa.point(Vector2(root.size.x * 0.5, 2))
	await qa.wait(0.5)
	_fits(what, o.root)
	await qa.shot(pic)

func _order(what: String, want: Dictionary) -> void:
	if not check("%s: one order" % what, sent.size() == 1, str(sent)):
		sent.clear()
		return
	for k in want:
		if k != "tick" and str(sent[0].get(k)) != str(want[k]):
			check("%s: its %s" % [what, k], false, "%s, not %s" % [sent[0].get(k), want[k]])
	check("%s: the right order" % what, want.keys().all(func(k): return k == "tick" or str(sent[0].get(k)) == str(want[k])), str(sent[0]))
	sent.clear()

func _add(pid: int, kind: int, name: String, hp: int, load_ := {}) -> Dictionary:
	var r: Dictionary = Frame._up(uni, pid, to, kind)
	r.merge({"name": name, "hp": hp, "load": load_}, true)
	ids[name] = int(r.id)
	return r

func _raw(name: String) -> Dictionary:
	return uni.fleet.ship(ids[name])

func _kind_of(id: int) -> int:
	return int(uni.fleet.ship(id).get("kind", -1))

## The sim's rules on who may do what, as far as the buttons need them (this branch's sim refuses every orbit order).
func _rules(cmd: Dictionary) -> String:
	match String(cmd.type):
		"orbit_task":
			if int(cmd.task) in [Orbit.Task.ATTACK, Orbit.Task.BLOCK] and not cmd.ships.any(func(id): return _kind_of(int(id)) == Ships.Kind.FIGHTER):
				return NO_FIGHTER
		"orbit_drop", "orbit_lift":
			return "" if _kind_of(int(cmd.ship)) == Ships.Kind.TRANSPORT else WRONG
		"orbit_fire":
			return "" if _kind_of(int(cmd.ship)) == Ships.Kind.FIGHTER else WRONG
	return ""

func _open() -> void:
	if not o.is_open():
		ui.open_orbit(to)
	await qa.wait(0.5)

# --- The scenes ------------------------------------------------------------------------------------------------------

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	ui = main.space_ui
	o = ui.orbit
	var s = main.sim
	s.paused = true
	if not check("a town with a pad", not Rig.town(s).is_empty()):
		_end()
		return
	main.set_hand("")
	Rig.light(s, false)
	main._set_zoom(1.0)
	s.add_player("Kai", "", 1)
	to = uni.target()
	var gal = uni.gal()
	gal.system_name(0)                      # the names are there now; the longest kind, so no size passes by luck
	gal._names[int(gal.body(to).system)] = "Brash Drikhor"
	planet = uni.body_name(to)
	check("a long planet name", planet.begins_with("Brash Drikhor "), planet)
	print("ORBQA note window %s, scale %d, planet %s" % [root.size, OrbitView.GT.ui_scale, planet])
	var there = uni.open_body(to)
	if check("the planet is awake", there != null):
		var ex = MeView.explore(there, 0)
		for x in range(20, 140, 12):
			for y in range(20, 60, 12):
				ex.reveal_disc(there.world, x, y, 12)
		for x in range(-36, 37, 12):            # where "Fire at ground" opens: the middle of the planet
			for y in range(-24, 25, 12):
				ex.reveal_disc(there.world, Defs.WORLD_W / 2 + x, Defs.WORLD_H / 2 + y, 12)
	_add(0, Ships.Kind.TRANSPORT, "Blue Whale", 5000, {"squads": [{"men": [1, 2, 3, 4, 5]}]})
	_add(0, Ships.Kind.FIGHTER, "Sparrow", 1800)
	_add(1, Ships.Kind.FIGHTER, "Night Owl", 1200, {"goods": [[0, 77]], "squads": [{"men": [1, 2, 3]}]})
	_add(1, Ships.Kind.TRANSPORT, "Moth", 5000)
	o.why_fn = _rules
	o.command.connect(func(cmd): sent.append(cmd))
	await _way_in()
	await _quiet()
	await _orders()
	await _grey()
	await _warning()
	await _fight()
	await _spots()
	await _home()
	await _banner()
	await _blockade()
	await _picker_as_before()
	_end()

## Travel map, the planet, "Show orbit"; Back and Esc the same way out.
func _way_in() -> void:
	ui.open_map()
	await qa.wait(0.6)
	var sm = ui.space_map
	sm.open_system(0)
	await qa.wait(0.6)
	await qa.click(sm.screen_pos(to))
	await qa.point(Vector2(root.size.x * 0.5, 2))
	await qa.wait(0.5)
	if _phone():
		_fits("the map", sm.root, sm.panel)
	else:
		check("the map: on the screen", _win().encloses(QA.rect_of(sm.panel)), str(QA.rect_of(sm.panel)))
	await qa.shot("a1_map")
	if await _press("TravelOrbit"):
		check("Show orbit opens the screen", o.is_open() and o.body == to)
		await _press("OrbitBack")
		check("Back: the map again", not o.is_open() and sm.is_open())
		await _press("TravelOrbit")
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.3)
		check("Esc closes the orbit first", not o.is_open())
	while ui.is_open() and ui.escape():
		await qa.wait(0.2)
	check("nothing of space is open", not ui.is_open())

func _quiet() -> void:
	await _open()
	same("title", _words("OrbitTitle"), "Over " + planet)
	same("status", _words("OrbitStatus"), "Quiet up here.")
	same("news", _words("OrbitNews"), "Nothing new.")
	same("the line below", _words("OrbitHint"), TAP if _phone() else POINT)
	same("my transport", _words("Line", qa.node("OrbitShip1")), "Transport, 5 soldiers, standing by")
	same("my fighter", _words("Line", qa.node("OrbitShip2")), "Fighter, 6 shots left, standing by")
	same("its name", _words("OrbitTick2"), "Sparrow")
	await _over(qa.node("OrbitTick2"))
	same("its health", _words("OrbitHint"), "Sparrow has 1,800 of 2,400 health. A ship with a tick does what you press below.")
	same("whose ships", _words("OrbitFoeHead"), "Kai's ships")
	_secrets("Fighter, 1,200 of 2,400, standing by")
	await _look("quiet", "a2_quiet")
	var under: Rect2 = QA.rect_of(qa.node("OrbitFoot"))
	var img := root.get_texture().get_image()
	var y := int((under.end.y + QA.rect_of(o.sky).end.y) * 0.5)
	var other := 0
	for x in range(int(under.position.x), int(under.end.x)):
		if not img.get_pixel(x, y).is_equal_approx(SpaceMap.SPACE):
			other += 1
	check("no planet under the lowest card", other == 0, "%d pixels at y %d" % [other, y])
	await _press("OrbitHelp")
	await _look("help", "a3_help")
	var help := _all(qa.node("OrbitHelpCard"))
	for w in ["%d-minute warning" % (Orbit.WARN / 1800), "for %d minutes at most" % (Orbit.ATTACK_MAX / 1800), NO_FIGHTER,
			"Nobody can attack a player who is not in the game.", "Your hero always comes home."]:
		check("help says it", help.contains(w), w)
	await _press("OrbitHelp")
	check("help is closed again", qa.node("OrbitHelpCard") == null)

## Of a foe's ship: name, kind, health, task. Nothing else.
func _secrets(line: String) -> void:
	var box = qa.node("FoeShip1")
	if check("his ship is there", box != null):
		same("his ship: only name, kind, health and task", _all(box), "Night Owl|" + line)

func _tip(name: String, want: String, grey := false) -> void:
	var b = qa.node(name)
	if not check("%s is there" % name, b != null):
		return
	check("%s is %s" % [name, "grey" if grey else "not grey"], b.disabled == grey)
	check("%s is not covered" % name, await _over(b), str(root.gui_get_hovered_control()))
	same("%s: its sentence" % name, _words("OrbitHint"), want)

func _orders() -> void:
	var a: int = ids["Blue Whale"]
	var f: int = ids["Sparrow"]
	var both := [a, f]
	var warn := "%d-minute warning" % (Orbit.WARN / 1800)
	var home: String = uni.body_name(uni.HOME)
	await _tip("OrbitStand", "Your ships wait here. They only shoot back at ships that attack you.")
	await _tip("OrbitAttack", "Fight Kai's ships here. The shooting starts after a %s." % warn)
	await _tip("OrbitBlock", "Stand in the way of Kai's ships, so that they can't land here.")
	await _tip("OrbitDrop", "The soldiers of Blue Whale go down to %s. You pick the place." % planet)
	await _tip("OrbitFire", "Sparrow shoots at one place near your soldiers. You pick the place.")
	await _tip("OrbitLift", "Your soldiers on the ground come back aboard Blue Whale.")
	await _tip("OrbitLand", Manifest.E_FOUND, true)          # only soldiers aboard, and I have no town there
	await _tip("OrbitSend", "Blue Whale flies to %s and stays in orbit there." % home)
	await qa.shot("b1_tip")
	sent.clear()
	await _press("OrbitStand")
	_order("Stand by", Commands.orbit_task(0, both, Orbit.Task.STAND))
	for w in [["OrbitAttack", "Attack", Orbit.Task.ATTACK], ["OrbitBlock", "Block", Orbit.Task.BLOCK]]:
		await _press(w[0])
		check("%s asks first" % w[1], main.mp_confirm.is_open() and sent.is_empty())
		same("the question", _words("MpConfirmTitle"), "%s Kai over %s?" % [w[1], planet])
		var body := _words("MpConfirmBody")
		check("it tells the warning and the loss", body.contains("Kai gets a %s." % warn) and body.contains(OrbitView.LOSS), body)
		_fits("the question", qa.node("MpConfirmPanel"), qa.node("MpConfirmPanel"))
		await qa.shot("b2_ask_%s" % w[1].to_lower())
		await _press("MpConfirmNo")
		check("Not now sends nothing", sent.is_empty() and not main.mp_confirm.is_open())
		await _press(w[0])
		await _press("MpConfirmYes")
		_order(w[1], Commands.orbit_task(0, both, w[2], 1, 0))
	await _press("AimTransports")
	await _press("OrbitAttack")
	await _press("MpConfirmYes")
	_order("Transports first", Commands.orbit_task(0, both, Orbit.Task.ATTACK, 1, 1))
	await _press("AimFighters")
	await _press("OrbitLift")
	_order("Pick up", Commands.orbit_lift(0, a, 0, 0))
	await _press("OrbitSend")
	_order("Send to another planet", Commands.orbit_go(0, a, uni.HOME))
	await _press("OrbitTick1")
	await _press("OrbitStand")
	_order("Only the ship with a tick", Commands.orbit_task(0, [f], Orbit.Task.STAND))
	await _press("OrbitTick1")

func _grey() -> void:
	await _press("OrbitTick2")                  # the transport alone
	await _tip("OrbitAttack", NO_FIGHTER, true)
	await qa.shot("c1_grey")
	await _tip("OrbitBlock", NO_FIGHTER, true)
	await _tip("OrbitFire", WRONG, true)
	sent.clear()
	await qa.click(_seen(qa.node("OrbitAttack")).get_center())
	await qa.wait(0.3)
	check("a grey button does nothing", sent.is_empty() and not main.mp_confirm.is_open())
	await _press("OrbitTick2")
	# without the stand-in: the sim's own word, button by button
	o.why_fn = Callable()
	await qa.wait(0.4)
	var a: int = ids["Blue Whale"]
	var own := {"OrbitStand": Commands.orbit_task(uni.tick, [a, ids["Sparrow"]], Orbit.Task.STAND),
		"OrbitAttack": Commands.orbit_task(uni.tick, [a, ids["Sparrow"]], Orbit.Task.ATTACK, 1, 0),
		"OrbitSend": Commands.orbit_go(uni.tick, a, uni.HOME)}
	for n: String in own:
		var why: String = uni.orbit_why(0, own[n])
		if n == "OrbitSend" and why != "":     # one ship goes: the first ticked one that may
			var second: String = uni.orbit_why(0, Commands.orbit_go(uni.tick, ids["Sparrow"], uni.HOME))
			if second == "":
				await _tip(n, "Sparrow flies to %s and stays in orbit there." % uni.body_name(uni.HOME))
				continue
		if why != "":
			await _tip(n, why, true)
		else:
			print("ORBQA note the sim allows %s" % n)
	o.why_fn = _rules
	await qa.wait(0.4)

func _state(what: String, row: Dictionary, status: String, sub: String, pic: String) -> void:
	uni.orbit.rows.clear()
	if not row.is_empty():
		uni.orbit.rows.append(row)
	await _open()
	same("%s: the state" % what, _words("OrbitStatus"), status)
	if qa.node("OrbitSub") != null:
		same("%s: under the title" % what, _words("OrbitSub"), sub)
	await _look(what, pic)

func _warning() -> void:
	var start: String = OrbitView.mmss(Orbit.WARN)
	_raw("Night Owl").merge({"task": Orbit.Task.ATTACK, "foe": 0}, true)
	await _state("he warns me", Frame._row(to, 1, 0, Orbit.WARN, Orbit.ATTACK_MAX), "Shooting starts in %s." % start, "Kai attacks you", "d1_warned")
	_secrets("Fighter, 1,200 of 2,400, attacking")
	_raw("Night Owl").merge({"task": Orbit.Task.STAND, "foe": -1}, true)
	_raw("Sparrow").merge({"task": Orbit.Task.ATTACK, "foe": 1}, true)
	await _state("I warn him", Frame._row(to, 0, 1, Orbit.WARN, Orbit.ATTACK_MAX), "Shooting starts in %s. Kai has been warned." % start, "Attack on Kai", "d2_warning")
	same("my fighter's task", _words("Line", qa.node("OrbitShip2")), "Fighter, 6 shots left, attacking")
	await _press("OrbitAttack")
	check("once more: they join", _words("MpConfirmBody").contains("Your ships do that already: these ships join them."), _words("MpConfirmBody"))
	await _press("MpConfirmNo")
	sent.clear()

func _fight() -> void:
	_add(1, Ships.Kind.FIGHTER, "Wasp", 700)
	await qa.wait(0.5)
	check("news: he has a new ship", _words("OrbitNews").contains("Kai's ship Wasp is here."), _words("OrbitNews"))
	_raw("Sparrow").hp = 640
	await _state("a fight", Frame._row(to, 0, 1, 0, uni.tick + 900), "Fighting. Ends in 0:30 at the latest.", "Attack on Kai", "e1_fight")
	check("news: it started", _words("OrbitNews").contains("The shooting has started."), _words("OrbitNews"))
	uni.fleet.rows.erase(_raw("Wasp"))
	await qa.wait(0.4)
	check("news: shot down", _words("OrbitNews").contains("Kai's ship Wasp was shot down."), _words("OrbitNews"))
	await qa.shot("e2_shot_down")
	var row: Dictionary = Frame._row(to, 0, 1)
	row.rest = uni.tick + 11100
	await _state("the rest after it", row, "You can attack again in 6:10.", "", "e3_rest")
	check("news: it is over", _words("OrbitNews").contains("The fight is over."), _words("OrbitNews"))
	row = Frame._row(to, 0, 1, 0, uni.tick + 900)
	row.off = 90
	await _state("he left the game", row, "Kai left the game. All shooting has stopped.", "Attack on Kai", "e4_left")
	uni.orbit.rows.clear()
	_raw("Sparrow").merge({"task": Orbit.Task.STAND, "foe": -1, "hp": 1800}, true)
	await qa.wait(0.4)

## The ground of the planet to pick a place on: what I press there goes into the order.
func _spots() -> void:
	var a: int = ids["Blue Whale"]
	for w in [["OrbitDrop", "Where shall the soldiers land?", "Drop soldiers", a, "drop"],
			["OrbitFire", "Where shall the shot hit?", "Fire", ids["Sparrow"], "fire"],
			["OrbitLand", "Pick a place to land on " + planet, "Land here", a, "land"]]:
		sent.clear()
		if w[4] == "land":
			_raw("Blue Whale").load = {"people": [{"a": {}}]}
			await qa.wait(0.5)
			await _tip("OrbitLand", "Blue Whale lands on %s. You pick the place." % planet)
		await _press(w[0])
		var pk = ui.picker
		if not check("%s opens the ground" % w[0], await qa.until(func(): return pk.is_open(), 8.0)):
			continue
		await qa.until(func(): return not pk.looking(), 12.0)
		await qa.wait(0.5)
		same("its title", pk.title.text, w[1])
		same("its button", pk.ok_btn.text, w[2])
		_fits("the ground to %s" % w[4], pk.panel, pk.panel)
		var ground = qa.node("Ground")
		check("the ground is all on the screen", ground != null and _win().encloses(QA.rect_of(ground)), "" if ground == null else str(QA.rect_of(ground)))
		var at := Vector2i(-1, -1)
		if ground != null:
			for d: Vector2 in [Vector2(0.5, 0.5), Vector2(0.4, 0.5), Vector2(0.6, 0.5), Vector2(0.5, 0.4), Vector2(0.5, 0.6), Vector2(0.3, 0.4), Vector2(0.7, 0.6),
					Vector2(0.2, 0.3), Vector2(0.8, 0.7), Vector2(0.3, 0.7), Vector2(0.7, 0.3)]:
				var r: Rect2 = QA.rect_of(ground)
				await qa.click(r.position + r.size * d)
				await qa.wait(0.4)
				if not pk.ok_btn.disabled:
					at = pk.spot
					break
				print("ORBQA note %s refused at %s: %s" % [w[4], pk.spot, pk.line_lbl.text])
		await qa.shot("f_%s" % w[4])
		if check("a place can be picked to %s" % w[4], at.x >= 0, "'%s' '%s'" % [pk.line_lbl.text, _all(pk.panel)]):
			await _press("LandHere")
			_order(w[2], {"ship": w[3], "x": at.x, "y": at.y, "type": "space_land" if w[4] == "land" else "orbit_" + w[4]})
			check("the ground is closed", not pk.is_open())
		else:
			await _press("LandingBack")
		if not o.is_open():
			await _open()
	await _press("OrbitClose")
	check("X closes everything", not ui.is_open())

## Over my own planet: a ship on the ground goes up from here.
func _home() -> void:
	var id: int = uni.fleet.add(0, Ships.Kind.PLATFORM, uni.HOME, uni.tick)
	uni.fleet.ship(id)["name"] = "Anvil"
	ui.open_orbit(uni.HOME)
	await qa.wait(0.6)
	same("nothing of mine is up", _words("OrbitHint"), "You have no ships over %s." % uni.body_name(uni.HOME))
	check("it stands on the ground", _all(o.root).contains("Anvil stands on the ground."), _all(o.root))
	check("no orders without a ship", qa.node("OrbitButtons") == null)
	await _tip("OrbitUp%d" % id, "Anvil goes up into orbit over %s. That takes 10 seconds." % uni.body_name(uni.HOME))
	sent.clear()
	await _press("OrbitUp%d" % id)
	_order("Send up", Commands.orbit_up(0, -id, uni.HOME))
	await _look("over home", "g1_home")
	uni.fleet.rows.erase(uni.fleet.ship(id))
	await _press("OrbitClose")

## Attacked over the other planet while I look at my town.
func _banner() -> void:
	uni.orbit.rows.clear()
	uni.orbit.rows.append(Frame._row(to, 1, 0, Orbit.WARN, Orbit.ATTACK_MAX))
	var b = ui.alarm
	if not check("the banner comes by itself", await qa.until(func(): return b.is_visible_in_tree(), 3.0)):
		return
	await qa.wait(0.6)
	same("its words", _words("Words", b), "Kai's ships attack over %s in %s." % [planet, OrbitView.mmss(Orbit.WARN)])
	_fits("the banner", b, b)
	_beside(b)
	await qa.shot("h1_banner")
	uni.orbit.rows[0].warn = 0
	uni.orbit.rows[0].end = uni.tick + 900
	await qa.wait(0.5)
	same("once it runs", _words("Words", b), "Kai's ships attack over %s now." % planet)
	await _press("ShowOrbit")
	check("Show orbit opens it, and I stay where I am", o.is_open() and o.body == to and uni.where(0) == uni.HOME)
	await qa.wait(0.3)
	check("no banner over the screen itself", not b.is_visible_in_tree())
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.5)
	check("Esc: my town and the banner", not o.is_open() and b.is_visible_in_tree())
	uni.orbit.rows.clear()
	check("over: it goes", await qa.until(func(): return not b.is_visible_in_tree(), 3.0))

## No words or button of the game around it lie under the banner.
func _beside(b: Control) -> void:
	var r: Rect2 = QA.rect_of(b)
	if main.minimap != null and main.minimap.is_visible_in_tree():
		check("the banner is off the minimap", not r.intersects(QA.rect_of(main.minimap)), "%s %s" % [r, QA.rect_of(main.minimap)])
	for c: Control in root.find_children("*", "Control", true, false):
		if not (c is Label or c is Button) or not c.is_visible_in_tree() or b.is_ancestor_of(c) or c.size.x < 1.0 or String(c.text) == "":
			continue
		var both := r.intersection(_seen(c))
		if both.size.x > 2.0 and both.size.y > 2.0:
			check("the banner covers nothing", false, "%s '%s' %s, banner %s" % [c.name, c.text, QA.rect_of(c), r])

## My hero's ship arrives and Kai's fighter stands in the way.
func _blockade() -> void:
	var id: int = ids["Blue Whale"]
	var mine := _raw("Blue Whale")
	_raw("Night Owl").merge({"task": Orbit.Task.BLOCK, "foe": 0}, true)
	mine.merge({"ph": Ships.Ph.WAY, "from": uni.HOME, "t0": uni.tick - 900, "t1": uni.tick}, true)
	mine.load = {"hero": {}}
	uni.set_where(0, -id)
	o.block_fn = func(_r): return true
	var fl = ui.flight
	if not check("the flight screen is there", await qa.until(func(): return qa.node("FlightPanel") != null, 4.0)):
		return
	await qa.wait(0.5)
	same("where I am", _words("FlightLine"), "Blue Whale is above %s" % planet)
	same("who is in the way", _words("FlightTime"), "Kai's ships block the way.")
	var cost := "1 fighter will shoot at you for 20 seconds. That is about 840 of your 5,000 health."
	check("what it costs", _words("FlightBlocked").contains(cost), _words("FlightBlocked"))
	check("no landing while they block", qa.node("FlightPick") == null)
	_fits("the blockade", fl.root, qa.node("FlightPanel"))
	await qa.until(func(): return not fl.veil.visible, 20.0)          # the dark at the start is gone
	await qa.shot("i1_blockade")
	await _press("FlightWait")
	check("Wait: back to my towns", qa.node("FlightPanel") == null)
	await qa.wait(0.4)
	var small: Rect2 = QA.rect_of(fl.card)
	var goals: Rect2 = main.hud._goal_cards_rect()
	check("the small flight card is there, inside the window", fl.card.is_visible_in_tree() and _win().encloses(small), str(small))
	check("the goal cards don't hide it", not goals.has_area() or not goals.intersects(small), "%s, goals %s" % [small, goals])
	await qa.shot("i2_waiting")
	fl.open()
	await qa.wait(0.5)
	sent.clear()
	await _press("FlightRun")
	_order("Run through", Commands.orbit_task(0, [id], Orbit.Task.RUN))
	fl.open()
	await qa.wait(0.4)
	o.why_fn = func(_cmd): return NO_FIGHTER
	await qa.wait(0.6)
	var run = qa.node("FlightRun")
	check("when I can't run: grey, and it says why", run != null and run.disabled and _words("FlightBlocked").contains(NO_FIGHTER), _words("FlightBlocked"))
	_fits("the blockade, grey", fl.root, qa.node("FlightPanel"))
	await qa.shot("i3_grey")
	o.why_fn = _rules
	o.block_fn = Callable()
	uni.set_where(0, uni.HOME)
	mine.merge({"ph": Ships.Ph.ORBIT, "load": {"people": [{"a": {}}]}}, true)
	await qa.wait(0.6)
	check("the flight screen goes with him", qa.node("FlightPanel") == null)

## The landing screen the way it always opened.
func _picker_as_before() -> void:
	var pk = ui.picker
	ui.pick_place(to, ids["Blue Whale"])
	await qa.until(func(): return pk.is_open() and not pk.looking(), 12.0)
	await qa.wait(0.6)
	same("title as before", pk.title.text, "Pick a place to land on " + planet)
	same("button as before", pk.ok_btn.text, "Land here")
	_fits("landing", pk.panel, pk.panel)
	var ground = qa.node("Ground")
	var list = qa.node("PlaceList")
	if root.size.x / OrbitView.GT.ui_scale >= 500 and check("list and ground", ground != null and list != null):
		check("the list is left of the ground", QA.rect_of(list).end.x <= QA.rect_of(ground).position.x + 1.0, "%s %s" % [QA.rect_of(list), QA.rect_of(ground)])
		# the old one ran off the screen in windows under 536 art px (1024x768 is 512): there the ground gives way
		if root.size.x / OrbitView.GT.ui_scale >= 536:
			check("the ground is as big as before", (ground.size / OrbitView.GT.ui_scale).round() == Vector2(330, 214), str(ground.size / OrbitView.GT.ui_scale))
	await qa.shot("j1_landing")
	await _press("LandingBack")
	check("Back closes it", not pk.is_open())
