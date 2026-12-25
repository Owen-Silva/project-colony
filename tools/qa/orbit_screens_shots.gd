extends SceneTree
## Lane orbit-join: the screens the merge touched, for the eye and with a ruler, in the real game. The pad panel (four flight
## buttons, Unload all, Cargo route), the travel map (a ship on a route, a ship with its route off in orbit over its planet, a
## blockaded planet, five ships at one planet), the landing window of a flight, Players (the desk and the list of the menu; war, and a shield at home with a fight on another planet)
## and every tab of the army screen. A screen that scrolls is pictured page by page.
## The ruler, on every picture: no words cut off, nothing outside its panel or the window, no button on another one, every
## button reachable by scrolling and, in a window held upright, no smaller than the phone pages' own floor
## (EconPhone.TAP_ART). A sideways phone gets the desktop pages, which have no written floor. Whatever is under 28 px in a
## phone's window is named in a note.
##   Godot --path . --resolution 393x852 -s tools/qa/orbit_screens_shots.gd --no-title -- --out=shots
## Prints "ORBSCR ..." lines and "ORBSCR GATE OK|BAD". Runs in the cloud: tools/qa/cloud_orbit_screens_shots.sh.

const QA = preload("res://tools/qa/qa_lib.gd")
const Rig = preload("res://tools/qa/space_rig.gd")
const F = preload("res://tests/test_space_flights.gd")
const Trips = preload("res://tests/test_space_routes.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const SS = preload("res://tests/test_space_ship.gd")
const MapTest = preload("res://tests/test_space_map.gd")
const TLU = preload("res://tests/test_letters_ui.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Relations = preload("res://sim/army/relations.gd")
const B = preload("res://sim/army/barracks.gd")
const Colony = preload("res://sim/colony.gd")
const SpaceView = preload("res://game/space_view.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const ArmyScreen = preload("res://ui/army_screen.gd")
const Defs = preload("res://sim/defs.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const THUMB := 28.0                  # px: what the travel map asks of a button for a finger

const LOGS := [[Defs.Res.LOGS, 40, 0]]
const FLIGHT := ["FlightLoad", "FlightWhere", "FlightLaunch", "FlightUp"]

class Lockstep extends RefCounted:
	var sim

## What the screens ask of a session (as tools/qa/letters_qa.gd). `ls` is only there for the list of the menu.
class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var my_pid := 0
	var code := "BAY-5150"
	var list: Array = []
	var sys_lines: Array = []
	func world_title() -> String:
		return "Letter Bay"
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return "BAY-5150"

class NetSession extends FakeSession:
	var ls

var qa
var main
var uni
var ui
var to := 0
var pad: Dictionary = {}
var out := "shots"
var passes := 0
var fails := 0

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
	print("ORBSCR %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func _end() -> void:
	print("ORBSCR summary: %d pass, %d fail" % [passes, fails])
	print("ORBSCR GATE OK" if fails == 0 and passes > 0 else "ORBSCR GATE BAD")
	quit(0 if fails == 0 else 1)

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	ui = main.space_ui
	main.sim.paused = true
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var town := Rig.town(main.sim)
	if not check("a town with a pad", not town.is_empty()):
		_end()
		return
	pad = town.pad
	main.set_hand("")
	main.sim.add_player("Kai", "", 1)
	to = uni.target()
	check("the pictures are ready", await qa.until(func(): return SpaceView.ready(), 30.0))
	await qa.wait(7.0)                                   # the first news is over
	await _pads()
	await _maps()
	await _landing()
	await _players()
	await _army()
	_end()

# --- The ruler -------------------------------------------------------------------------------------------------------

## The nearest box that cuts `c`: a scrolling part of the panel, or the panel itself.
func _box(c: Control, panel: Control) -> Control:
	var p: Node = c.get_parent()
	while p != null and p != panel:
		if p is ScrollContainer:
			return p as Control
		p = p.get_parent()
	return panel

func _cut(c: Control) -> bool:
	if c is Label:
		if c.autowrap_mode != TextServer.AUTOWRAP_OFF:
			return c.get_visible_line_count() < c.get_line_count()
		return c.get_theme_font(&"font").get_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size(&"font_size")).x > c.size.x + 1.0
	if c is Button and c.clip_text:                      # what it would need without cutting its words
		c.clip_text = false
		var need: float = c.get_combined_minimum_size().x
		c.clip_text = true
		return need > c.size.x + 1.0
	return false

func _rule(what: String, panel: Control) -> void:
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	var pr: Rect2 = QA.rect_of(panel)
	check("%s: the panel is on the screen" % what, win.grow(0.5).encloses(pr), "%s in %s" % [pr, win])
	var least := float(GameTheme.px(EconPhone.TAP_ART)) if root.size.x < 480 else 0.0
	var phone := mini(root.size.x, root.size.y) < 480
	var tiny := {}
	var bad: Array = []
	var small: Array = []
	var btns: Array = []
	var low := 999.0
	for c in panel.find_children("*", "Control", true, false):
		if not (c is Label or c is BaseButton) or not c.is_visible_in_tree() or not c.size.x > 0.0:
			continue
		var words: String = c.text if "text" in c else ""
		if c is Label and words == "":
			continue
		var box := _box(c, panel)
		var br: Rect2 = QA.rect_of(box)
		var r: Rect2 = QA.rect_of(c)
		var off := r.position.x < br.position.x - 0.5 or r.end.x > br.end.x + 0.5
		if box == panel:
			off = off or r.position.y < br.position.y - 0.5 or r.end.y > br.end.y + 0.5
		if off or _cut(c):
			bad.append("%s '%s' %s in %s%s" % [c.name, words, r, br, "" if off else " CUT"])
		if c is BaseButton:
			btns.append([c, r, box])
			low = minf(low, minf(r.size.x, r.size.y))
			if r.size.y < least or r.size.x < least:
				small.append("%s '%s' %s" % [c.name, words, r.size])
			if phone and minf(r.size.x, r.size.y) < THUMB:
				tiny["%s %dx%d" % [c.name, r.size.x, r.size.y]] = true
	check("%s: nothing is cut off" % what, bad.is_empty(), "\n   ".join(bad.slice(0, 10)))
	check("%s: every button is big enough for a finger" % what, small.is_empty(), "\n   ".join(small.slice(0, 10)))
	var over: Array = []
	for i in btns.size():
		for j in range(i + 1, btns.size()):
			var a: Control = btns[i][0]
			var b: Control = btns[j][0]
			if btns[i][2] == btns[j][2] and not a.is_ancestor_of(b) and not b.is_ancestor_of(a) and btns[i][1].grow(-1.0).intersects(btns[j][1].grow(-1.0)):
				over.append("%s on %s" % [a.name, b.name])
	check("%s: no button lies on another one" % what, over.is_empty(), ", ".join(over.slice(0, 10)))
	print("ORBSCR note %s: %d buttons, the smallest side is %.1f px" % [what, btns.size(), low])
	if not tiny.is_empty():
		print("ORBSCR note %s: under %d px: %s" % [what, THUMB, ", ".join(tiny.keys())])

## The picture, and one for every further page of what scrolls in it.
func _pic(what: String, panel: Control) -> void:
	await qa.wait(0.4)
	await _rule(what, panel)
	await qa.shot(what)
	var n := 1
	for sc in panel.find_children("*", "ScrollContainer", true, false):
		if not sc.is_visible_in_tree():
			continue
		var bar: VScrollBar = sc.get_v_scroll_bar()
		var was: int = sc.scroll_vertical
		sc.scroll_vertical = 0
		await qa.frames(2)
		while n < 7 and sc.scroll_vertical + bar.page < bar.max_value - 1.0:
			var at: int = sc.scroll_vertical
			sc.scroll_vertical = at + int(bar.page * 0.85)
			await qa.wait(0.2)
			if sc.scroll_vertical == at:
				break
			n += 1
			await qa.shot("%s_p%d" % [what, n])
		if is_instance_valid(sc):
			sc.scroll_vertical = was

# --- The pad panel ---------------------------------------------------------------------------------------------------

func _pad_open() -> bool:
	main.hud_colony.panel.visible = false
	main.select_building(int(pad.id))
	await qa.wait(1.0)
	return check("the panel of the pad is open", main.hud_colony.panel.visible)

func _pad_close() -> void:
	main.select_building(-1)
	main.hud_colony.panel.visible = false
	await qa.wait(0.3)

func _missing(names: Array) -> Array:
	return names.filter(func(n): return qa.node(n, main.hud_colony.panel) == null)

## Which of these buttons are not wholly in view while the panel stands at its top.
func _below(names: Array) -> Array:
	return names.filter(func(n):
		var b = qa.node(n, main.hud_colony.panel)
		return b == null or not QA.rect_of(_box(b, main.hud_colony.panel)).grow(0.5).encloses(QA.rect_of(b)))

func _full(kind: int) -> void:
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0, "k": kind}

func _pads() -> void:
	_full(Ships.Kind.FIGHTER)
	if await _pad_open():
		check("fighter: the four flight buttons", _missing(FLIGHT).is_empty(), str(_missing(FLIGHT)))
		check("fighter: all four in view without scrolling", _below(FLIGHT).is_empty(), str(_below(FLIGHT)))
		await _pic("pad_1_fighter", main.hud_colony.panel)
	await _pad_close()
	_full(Ships.Kind.TRANSPORT)
	F._do(uni, Commands.space_load(0, int(pad.id), {"people": F._people(uni, 2), "goods": [[Defs.Res.BREAD, 60]]}), main.me)
	if await _pad_open():
		var gone := _missing(FLIGHT + ["FlightUnload", "FlightRoute"])
		check("transport with people aboard: all six buttons", gone.is_empty(), str(gone))
		check("transport: the four flight buttons in view without scrolling", _below(FLIGHT).is_empty(), str(_below(FLIGHT)))
		await _pic("pad_2_loaded", main.hud_colony.panel)
	await _pad_close()

# --- The travel map --------------------------------------------------------------------------------------------------

func _map(what: String) -> void:
	ui.open_map()
	await qa.wait(0.6)
	ui.space_map.open_system(0)
	await qa.wait(1.2)
	ui.space_map.select(to)
	await qa.wait(0.6)
	var p = qa.node("SpaceMapPanel")
	if check("%s: the travel map is open" % what, p != null):
		for l in p.find_children("Ship?", "Label", true, false):
			print("ORBSCR note %s: '%s'" % [what, l.text])
		var m = ui.space_map
		var hit := []
		for s in m._ships():
			var way: Array = m._way(s)
			for box: Rect2 in m.label_boxes:
				if not way.is_empty() and box.intersects(m._ship_box(s, m._ship_at(s, way))):
					hit.append([s.name, box])
		check("%s: no name lies on a ship" % what, not m.label_boxes.is_empty() and hit.is_empty(), "%d names, %s" % [m.label_boxes.size(), hit])
		var over := []
		for n in m._system_names():
			for o in m._items:
				if int(n[0][1]) < 0 and n[1].intersects(Rect2(m._at(o.pos), Vector2.ZERO).grow(m._radius(o))):
					over.append([n[0][3], o.id])
		check("%s: no time lies on a world" % what, over.is_empty(), str(over))
		check("%s: no PAUSED line and no alarm card on it" % what, not main.hud.status_label.is_visible_in_tree() and not ui.alarm.visible)
		await _pic(what, p)
	ui.close()
	await qa.wait(0.4)

func _maps() -> void:
	var s = main.sim
	var spots: Array = uni.good_spots(to, main.me)
	if not check("a place for the second town", not spots.is_empty()):
		return
	F._do(uni, Commands.space_launch(0, int(pad.id), to, spots[0].x, spots[0].y), main.me)
	if not check("the first ship is off", not uni.fleet.rows.is_empty() and int(uni.fleet.rows[0].ph) == Ships.Ph.WAY, str(uni.fleet.rows)):
		return
	uni.fleet.rows[0].t1 = uni.tick + 30
	s.paused = false
	if not check("a town over there", await qa.until(func(): return uni.population(main.me, to) >= 0, 20.0), str(uni.fleet.rows)):
		return
	await qa.wait(4.0)
	await qa.esc_clear()
	# a ship on a route: told on the pad, it loads and goes by itself
	_full(Ships.Kind.TRANSPORT)
	F._do(uni, Commands.space_route(0, 0, int(pad.id), Trips._rt(int(pad.id), LOGS)), main.me)
	var on: Array = uni.fleet.rows.filter(func(r): return int(r.get("route", {}).get("on", 0)) == 1)
	if not check("a ship has a route", on.size() == 1, str(uni.fleet.rows)):
		return
	var r: Dictionary = on[0]
	if await _pad_open():
		await _pic("pad_3_ship_gone", main.hud_colony.panel)
	await _pad_close()
	check("the ship on the route flies", await qa.until(func(): return int(r.ph) == Ships.Ph.WAY, 60.0), str(r))
	s.paused = true
	await _map("map_1_route")
	# a ship with its route off, over its planet
	var off := Away._ship(uni, 0, to, Ships.Kind.TRANSPORT)
	off["name"] = "Blue Whale"
	off["route"] = Trips._rt(int(pad.id), LOGS, [], 0, 0)
	await _map("map_2_route_off")
	# the planet is blockaded, and the ship on the route comes to it
	var there = uni.open_body(to)
	for w in uni.bodies.values():                        # a world where players may fight
		w.difficulty = Defs.Difficulty.CHILL
		w._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(w)
	s.players[1].present = true
	if there.players.size() == 1:
		there.add_absent("Kai", "", 1)
	Away._ship(uni, 1, to, Ships.Kind.FIGHTER, Orbit.Task.BLOCK, 0)["name"] = "Night Owl"
	uni.orbit.rows.append(Frame._row(to, 1, 0))
	r["t1"] = uni.tick + 30
	s.paused = false
	check("the ship on the route waits", await qa.until(func(): return uni.fleet.phase(r, uni.tick) == Ships.Ph.WAITING, 20.0), str(r))
	await qa.wait(1.5)
	s.paused = true
	check("the blockade holds", not uni.orbit.rows.is_empty(), str(uni.orbit.rows))
	check("its line names the blockade", Trips._line(uni, int(r.id)).contains("blockade"), Trips._line(uni, int(r.id)))
	check("the alarm card is up over the town", ui.alarm.visible)
	await _map("map_3_blockade")
	await _crowd()

## The fullest map: every world of a system known and five ships at one planet, just after the start and on their way.
func _crowd() -> void:
	var from := MapTest.new()
	var g := MapTest.Galaxy.new(5, 100)
	var m := MapTest.SpaceMap.new()
	ui.space_map.get_parent().add_child(m)               # in the game's own layer: over the HUD, under its messages
	main.hud.status_off("crowd", true)                   # as the game's own map does (game/space_ui.gd): no PAUSED line, no alarm
	for at: Array in [[1, 100], [4, 900], [5, 100]]:
		var ships: Array = from._crowd(at[0])
		if at[0] == 1:
			ships[-1].merge({"phase": 2, "held": 250}, true)                      # told to land out of a fight: how the line reads
		m.open_travel(g, from._all(g), "Zen Orsak", {"target": at[0], "tick": at[1], "ships": ships})
		await qa.wait(0.6)
		var names: Array = m._system_names().map(func(n): return int(n[0][1]))
		check("five ships at planet %d: every name is there" % at[0], [-1001, -1002, at[0], 0].all(func(id): return id in names), str(names))
		var name_at: Rect2 = m.card_title.get_global_rect().merge(m.card_sub.get_global_rect())
		check("five ships at planet %d: the card shows the whole name and kind" % at[0], m.card_scroll.get_global_rect().grow(1.0).encloses(name_at), "%s in %s" % [name_at, m.card_scroll.get_global_rect()])
		await qa.shot("map_4_crowd_%d" % at[0])
	main.hud.status_off("crowd", false)
	m.queue_free()
	await qa.wait(0.2)

# --- The landing window ----------------------------------------------------------------------------------------------

func _landing() -> void:
	ui.pick_place(to, 0)
	var pk = ui.picker
	if not check("the landing window opens", await qa.until(func(): return pk.is_open(), 10.0)):
		return
	check("its places come in", await qa.until(func(): return not pk.looking(), 40.0))
	await qa.wait(2.0)
	await _pic("land_1_open", pk.panel)
	if qa.node("Place2") != null:
		await qa.scroll_into_view(qa.node("Place2"))
		await qa.click(qa.node("Place2"))
		await qa.wait(1.5)
		await _pic("land_2_second", pk.panel)
	pk.close()
	await qa.wait(0.4)

# --- Players ---------------------------------------------------------------------------------------------------------

func _players() -> void:
	var s = main.sim
	for i in 3:
		s.add_player(["Sam", "Marguerite", "Christopher W"][i], "Free Folk", i + 2)
	for w in uni.bodies.values():
		w._set_difficulty(Defs.Difficulty.CHILL)
		Away._open(w)
	var sess := FakeSession.new()
	var net := NetSession.new()
	net.ls = Lockstep.new()
	net.ls.sim = s
	for i in 5:
		for x in [sess, net]:
			x.list.append(TLU._p(i, ["Ned", "Kai", "Sam", "Marguerite", "Christopher W"][i], i != 3, i == 0))
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	main.letters_ui.attach(main, sess)
	await qa.wait(1.0)
	await _desk("players_1_war", net)
	# my town on the other planet and Kai's are at war, at home Kai has a shield
	var there = uni.open_body(to)
	if there.player(1).colony == null:
		for near: Vector2i in uni.good_spots(to, 1):
			Manifest._found(there, there.player(1), near)
			if there.player(1).colony != null:
				break
	check("Kai has a town over there", there.player(1).colony != null)
	Away._open(there)
	s.relations.cols[Relations.K_N + Relations.K_PROT_UNTIL] = s.tick + 30 * 60 * 20
	s.paused = false
	await qa.wait(1.5)
	s.paused = true
	await _desk("players_2_shield_and_war_away", net)
	check("peace is offered in it", _offered, "")

var _offered := false

func _desk(what: String, net) -> void:
	var desk = main.letters_ui.desk
	main.letters_ui.open_deals(1)
	await qa.wait(0.8)
	if check("%s: Players is open" % what, desk.is_open()):
		_offered = qa.button("Offer peace", desk.panel) != null
		print("ORBSCR note %s: '%s', Offer peace %s" % [what, desk.view.get("state_text") if "state_text" in desk.view else "", _offered])
		await _pic(what, desk.panel)
	desk.close()
	await qa.wait(0.4)
	var pp := PlayersPanel.new()
	main.add_child(pp)
	pp.open(net)
	await qa.wait(0.8)
	_offered = _offered and qa.button("Offer peace", pp.panel) != null
	await _pic(what + "_list", pp.panel)
	pp.close()
	pp.queue_free()
	await qa.wait(0.4)

# --- The army screen -------------------------------------------------------------------------------------------------

func _spot(c, kind: String) -> Vector2i:
	for off: Vector2i in Colony._rings(24):
		if c.placement_error(kind, c.home.x + off.x, c.home.y + off.y) == "":
			return Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
	return Vector2i(-1, -1)

func _army() -> void:
	var s = main.sim
	var c = s.players[0].colony
	SS._grow(s, 0, 30)
	check("a squad of eight", SS._squad(s, 0, 1, 8, -1, [0, 1]) >= 0)
	var was: int = s._acting
	s._enter_player(s.players[0])
	var at := _spot(c, B.KIND)
	var bid: int = c.place(B.KIND, at.x, at.y) if at.x >= 0 else 0
	if bid > 0:
		c.complete(c.building(bid))
	s._enter_player(s.players[was])
	check("a barracks stands", bid > 0, str(at))
	s.paused = false
	F._do(uni, Commands.recruit(s.tick, bid, "militia", 2), 0)
	await qa.wait(2.0)
	s.paused = true
	var scr = main.army_screen
	for i in ArmyScreen.TABS.size():
		scr.open(s)
		scr.show_tab(i)
		await qa.wait(0.5)
		if check("army: %s is open" % ArmyScreen.TABS[i], scr.is_open() and scr.panel.is_visible_in_tree()):
			await _pic("army_%d_%s" % [i + 1, String(ArmyScreen.TABS[i]).to_lower()], scr.panel)
	scr.close()
