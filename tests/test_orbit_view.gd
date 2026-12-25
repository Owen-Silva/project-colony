extends RefCounted
## Lane orbit-5: the screen for ships in orbit (ui/orbit_view.gd) in the real main. Ships are put up by hand; what the sim
## would refuse is a stand-in (orbit.why_fn), so these tests hold whatever the sim's own rules are.

const DropSearch = preload("res://game/drop_search.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const OrbitView = preload("res://ui/orbit_view.gd")
const LandingPicker = preload("res://ui/landing_picker.gd")
const SpaceMap = preload("res://ui/space_map.gd")
const Town = preload("res://tests/test_space_orders_ui.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Fly = preload("res://tests/test_space_flights.gd")
const Away = preload("res://tests/test_orbit_away.gd")
const MeView = preload("res://game/me_view.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Flights = preload("res://sim/space/flights.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const MpConfirm = preload("res://ui/mp_confirm.gd")
const SpaceMapArt = preload("res://ui/space_map_art.gd")
const Px = preload("res://game/art/px.gd")
const Bake = preload("res://game/art/biome_bake.gd")

const NO := "The stand-in says no."

# --- Helpers ---------------------------------------------------------------------------------------------------------

## The real main, a second player "Kai", two ships of mine and one of his over the next planet, the screen open there.
## The painters of the ground are there first, as the title screen has them in the game: Drop would load them on other threads,
## and Godot can hang when it quits a few seconds after that (one test run alone).
func _with(t, dir: String, run: Callable) -> void:
	Bake.recipes()
	Town.new()._with_town(t, dir, func(t_, m, s, pad):
		s.add_player("Kai", "", 1)
		var u = m.uni
		var to: int = u.target()
		var a := Frame._up(u, 0, to)
		var b := Frame._up(u, 0, to, Ships.Kind.FIGHTER)
		var c := Frame._up(u, 1, to, Ships.Kind.FIGHTER)
		var sent: Array = []
		var o = m.space_ui.orbit
		o.why_fn = func(_cmd): return ""
		o.command.connect(func(cmd): sent.append(cmd))
		m.space_ui.open_orbit(to)
		run.call(t_, {"m": m, "u": u, "o": o, "to": to, "ship": int(a.id), "fighter": int(b.id), "foe": int(c.id), "sent": sent, "pad": pad}))

func _btn(t, o, name: String) -> Button:
	var b := o.root.find_child(name, true, false) as Button
	t.check(b != null and b.is_visible_in_tree(), "there is a button %s" % name)
	return b

func _press(t, o, name: String) -> void:
	var b := _btn(t, o, name)
	if b != null:
		t.check(not b.disabled, "%s can be pressed" % name)
		b.pressed.emit()

func _same(t, sent: Array, want: Dictionary, what: String) -> void:
	t.check(sent.size() == 1, "%s: one order, not %d" % [what, sent.size()])
	if sent.size() == 1:
		for k in want:
			t.check(k == "tick" or str(sent[0].get(k)) == str(want[k]), "%s: %s is %s, not %s" % [what, k, want[k], sent[0].get(k)])
	sent.clear()

func _all_text(n: Node) -> String:
	var out := ""
	for c in n.find_children("*", "Control", true, false):
		if (c is Label or c is Button) and c.is_visible_in_tree():
			out += "|" + String(c.text)
	return out

## Stands where ui/orbit_art.gd stands and writes down what it is told to draw.
class Pencil:
	static var shots: Array = []
	static func shot(_ci, _from, _to, kind: int, _p: float) -> void:
		shots.append(kind)
	static func hit(_ci, _at, _p) -> void:
		pass

# --- The tests -------------------------------------------------------------------------------------------------------

func test_orbit_view_words(t) -> void:
	t.check(OrbitView.mmss(5400) == "3:00" and OrbitView.mmss(4830) == "2:41" and OrbitView.mmss(1) == "0:01", "the clock: %s" % OrbitView.mmss(4830))
	var r := Frame._row(3, 0, 1, 4830)
	t.check(OrbitView.status_text({}, 0, "Kai", 100) == "Quiet up here.", "quiet")
	t.check(OrbitView.status_text(r, 0, "Kai", 100) == "Shooting starts in 2:41. Kai has been warned.", "warned: %s" % OrbitView.status_text(r, 0, "Kai", 100))
	t.check(OrbitView.status_text(r, 1, "Mara", 100) == "Shooting starts in 2:41.", "the one it is aimed at")
	r = Frame._row(3, 0, 1, 0, 13600)
	t.check(OrbitView.status_text(r, 0, "Kai", 100) == "Fighting. Ends in 7:30 at the latest.", "fighting")
	r.off = 90
	t.check(OrbitView.status_text(r, 0, "Kai", 100) == "Kai left the game. All shooting has stopped.", "he left")
	r = Frame._row(3, 0, 1)
	r.rest = 11200
	t.check(OrbitView.status_text(r, 0, "Kai", 100) == "You can attack again in 6:10.", "rest")
	t.check(OrbitView.status_text(r, 1, "Mara", 100) == "Quiet up here.", "his rest is not my business")
	t.check(OrbitView.num(2520) == "2,520" and OrbitView.num(500) == "500", "numbers a child can read")

func test_orbit_view_alarm_words(t) -> void:
	var r := Frame._row(3, 1, 0, 5400, 18000)
	t.check(OrbitView.alarm_text(r, "Mara", "Verdane", 0) == "Mara's ships attack over Verdane in 3:00.", OrbitView.alarm_text(r, "Mara", "Verdane", 0))
	r.warn = 0
	t.check(OrbitView.alarm_text(r, "Mara", "Verdane", 0) == "Mara's ships attack over Verdane now.", "while it runs")
	r.rest = 900
	t.check(OrbitView.alarm_text(r, "Mara", "Verdane", 0) == "", "over: no alarm")

## The rules on the screen are the sim's: its own numbers, what a lost ship takes with it, and when nobody can fight.
func scene_test_orbit_view_rules(t) -> void:
	_with(t, "orbit_rules/", func(t_, g):
		var o = g.o
		var warn := "%d-minute warning" % (Orbit.WARN / 1800)
		_press(t_, o, "OrbitHelp")
		var words := _all_text(o.root)
		t_.check(words.contains("gets a " + warn) and words.contains("for %d minutes at most" % (Orbit.ATTACK_MAX / 1800)), "the times: %s" % words)
		t_.check(words.contains("It has %d shots." % Ships.SHOTS[Ships.Kind.FIGHTER]), "the shots")
		t_.check(words.contains("You need at least one fighter for that. Other ships can only help."), "no fight without a fighter")
		t_.check(words.contains("Nobody can attack a player who is not in the game."), "nobody is attacked while he is away")
		t_.check(words.contains("Your hero always comes home.") and not words.contains("everybody"), "the hero is never lost")
		o.close()
		g.m.space_ui.open_orbit(g.to)
		_btn(t_, o, "OrbitAttack").mouse_entered.emit()
		t_.check(o.hint.text.contains(warn), "the line below: %s" % o.hint.text)
		_press(t_, o, "OrbitAttack")
		var body: String = g.m.mp_confirm.body_label.text
		t_.check(body.contains(warn) and body.contains("its soldiers and goods are gone") and body.contains("Your hero always comes home."), "the question: %s" % body))

func scene_test_orbit_view_opens_everywhere(t) -> void:
	_with(t, "orbit_open/", func(t_, g):
		var ui = g.m.space_ui
		t_.check(ui.is_open() and g.o.is_open(), "open")
		t_.check(ui.escape() and not g.o.is_open(), "Esc closes it")
		ui.open_map()
		ui.space_map.open_system(0)
		ui.space_map.orbit_pressed.emit(g.to)
		t_.check(g.o.is_open() and g.o.body == g.to, "from the planet on the space map")
		_press(t_, g.o, "OrbitBack")
		t_.check(not g.o.is_open() and ui.space_map.is_open(), "Back: the map is there again")
		var row: Dictionary = g.u.ship(g.ship)
		t_.check(SpaceMap.ship_do(row) == "Show orbit" and SpaceMap.ship_body(row) == g.to, "a ship in orbit has the button on the map")
		t_.check(SpaceMap.ship_line(row, "Verdane", 0) == "%s is in orbit over Verdane." % row.name, "and a line")
		ui.space_map.ship_pressed.emit(g.ship)
		t_.check(g.o.is_open(), "from the ship")
		_press(t_, g.o, "OrbitClose")
		t_.check(not ui.is_open(), "X closes the map too"))

## The orbit lies over the space map: Esc and right-click are not the map's then.
func scene_test_orbit_view_esc_leaves_the_map(t) -> void:
	_with(t, "orbit_esc/", func(t_, g):
		var ui = g.m.space_ui
		ui.escape()
		ui.open_map()
		ui.open_orbit(g.to)
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		ui.space_map._input(esc)
		ui.space_map._input(esc)
		t_.check(ui.space_map.is_open() and g.o.is_open(), "the map under the orbit stays")
		t_.check(ui.escape() and not g.o.is_open() and ui.space_map.is_open(), "Esc closes the orbit first")
		ui.space_map._input(esc)
		ui.space_map._input(esc)
		t_.check(not ui.space_map.is_open(), "then the map"))

func scene_test_orbit_view_orders(t) -> void:
	_with(t, "orbit_orders/", func(t_, g):
		var o = g.o
		var both := [g.ship, g.fighter]
		_press(t_, o, "OrbitStand")
		_same(t_, g.sent, Commands.orbit_task(0, both, Orbit.Task.STAND), "Stand by")
		for w in [["OrbitAttack", Orbit.Task.ATTACK], ["OrbitBlock", Orbit.Task.BLOCK]]:
			_press(t_, o, w[0])
			var ask = g.m.mp_confirm
			t_.check(g.sent.is_empty() and ask.is_open(), "%s asks first" % w[0])
			t_.check(String(ask.title_label.text).contains("Kai") and String(ask.body_label.text).contains("%d-minute warning" % (Orbit.WARN / 1800)), "with his name and the warning: %s" % ask.body_label.text)
			ask.yes_btn.pressed.emit()
			_same(t_, g.sent, Commands.orbit_task(0, both, w[1], 1, 0), w[0])
		_press(t_, o, "AimTransports")
		_press(t_, o, "OrbitAttack")
		g.m.mp_confirm.yes_btn.pressed.emit()
		_same(t_, g.sent, Commands.orbit_task(0, both, Orbit.Task.ATTACK, 1, 1), "Transports first")
		_press(t_, o, "OrbitLift")
		_same(t_, g.sent, Commands.orbit_lift(0, g.ship, 0, 0), "Pick up")
		_press(t_, o, "OrbitSend")
		_same(t_, g.sent, Commands.orbit_go(0, g.ship, 0), "Send to another planet")
		_press(t_, o, "OrbitTick1")
		_press(t_, o, "OrbitStand")
		_same(t_, g.sent, Commands.orbit_task(0, [g.fighter], Orbit.Task.STAND), "only the ticked ships"))

## Drop, fire and land open the planet's ground; the tile picked there goes into the order.
func scene_test_orbit_view_spots(t) -> void:
	_with(t, "orbit_spots/", func(t_, g):
		var p = g.m.space_ui.picker
		g.u.fleet.ship(g.ship)["load"] = {"people": [{"a": {}}]}      # who may start a town there
		for w in [["OrbitDrop", "orbit_drop", g.ship], ["OrbitFire", "orbit_fire", g.fighter], ["OrbitLand", "space_land", g.ship]]:
			if w[0] == "OrbitFire":
				_press(t_, g.o, "OrbitTick1")
			_press(t_, g.o, w[0])
			t_.check(p.is_open(), "%s opens the ground" % w[0])
			if p.is_open():
				t_.check(p._side.visible or p.ground.size_flags_horizontal & Control.SIZE_SHRINK_CENTER != 0, "%s: with no list the ground is in the middle" % w[0])
				p.done.call(Vector2i(41, 22))
				p.close()
			_same(t_, g.sent, {"type": w[1], "ship": w[2], "x": 41, "y": 22}, w[0])
			if w[0] == "OrbitFire":
				_press(t_, g.o, "OrbitTick1"))

## Trees within 3 tiles of a place, and whether anything there is water or rock.
func _round_it(w, at: Vector2i) -> Array:
	var trees := 0
	var shut := false
	for oy in range(-3, 4):
		for ox in range(-3, 4):
			trees += int(int(w.tile(posmod(at.x + ox, Defs.WORLD_W), at.y + oy)) == Defs.Terrain.FOREST)
			shut = shut or not w.passable(posmod(at.x + ox, Defs.WORLD_W), at.y + oy)
	return [trees, shut]

## The window for soldiers offers open ground, near the town of the one I attack once I have seen it, and its words say that:
## water and wood are for founders. A town I have not seen is not told.
func scene_test_orbit_view_drop_places(t) -> void:
	_with(t, "orbit_places/", func(t_, g):
		var pk = g.m.space_ui.picker
		var s = g.u.open_body(g.to)
		for pid in 2:
			if s.player(pid) == null:
				s.add_absent(["Me", "Kai"][pid], "", pid)
		Manifest._found(s, s.player(1), g.u.good_spots(g.to, 1)[0])
		var c = s.player(1).colony
		t_.check(c != null and not c.buildings.is_empty(), "setup: Kai has a town there")
		var town: Vector2i = c.center(c.buildings[0])
		t_.check(not s.player(0).explore.is_explored(town.x, town.y), "setup: I have not seen it")
		g.u.orbit.rows.append(Frame._row(g.to, 0, 1, 0, int(g.u.tick) + Orbit.ATTACK_MAX))
		g.u.fleet.ship(g.ship)["load"] = {"squads": [{"men": [1, 2]}]}
		for seen in [false, true]:
			if seen:
				s.player(0).explore.reveal_disc(s.world, town.x, town.y, 12)
				for far in range(30, 40):                          # one tree each way where he would look first
					for e: Vector2i in [Vector2i(far, 0), Vector2i(-far, 0), Vector2i(0, far), Vector2i(0, -far)]:
						if s.world.passable(town.x + e.x, town.y + e.y):
							s.world.set_tile(posmod(town.x + e.x, Defs.WORLD_W), town.y + e.y, Defs.Terrain.FOREST)
			g.o.refresh()
			_press(t_, g.o, "OrbitDrop")
			t_.check(pk.is_open(), "Drop opens the ground")
			var tries := 0
			while pk.is_open() and (pk.looking() or pk.lines.has("")) and tries < 1500:
				pk._process(0.016)
				tries += 1
				OS.delay_msec(5)
			t_.check(not pk.looking() and not pk.spots.is_empty() and pk.spots.size() <= 5, "seen %s: places %s" % [seen, pk.spots])
			for i in pk.spots.size():
				var at: Vector2i = pk.spots[i]
				t_.check(_round_it(s.world, at) == [0, false], "place %d %s: no tree, water or rock round it, %s" % [i + 1, at, _round_it(s.world, at)])
				t_.check(Orbit.Drops.error(s, 0, at.x, at.y) == "", "place %d: '%s'" % [i + 1, Orbit.Drops.error(s, 0, at.x, at.y)])
				t_.check(String(pk.lines[i]).begins_with("Open ground"), "place %d says '%s'" % [i + 1, pk.lines[i]])
				t_.check(seen or not String(pk.lines[i]).contains("Kai"), "a town I have not seen: '%s'" % pk.lines[i])
			print("SPACETIDY drop places, his town seen %s: %s %s" % [seen, pk.spots, pk.lines])
			for i in pk.lines.size():
				t_.check(pk.lines.count(pk.lines[i]) == 1, "seen %s: two places read '%s'" % [seen, pk.lines[i]])
			if not seen and not pk.spots.is_empty():
				_far_places(t_, g, s, pk.spots[0])
			if seen and not pk.spots.is_empty():
				var far: int = LandingPicker.tile_dist(pk.spots[0], town)
				t_.check(far <= 90 and pk.lines[0].begins_with("Open ground, %d steps " % far) and pk.lines[0].ends_with(" of Kai's town."), "the first place, %d from his town: '%s'" % [far, pk.lines[0]])
				t_.check(pk.spot == pk.spots[0] and pk.line_lbl.text == "Your soldiers can land here. " + pk.lines[0], "it is picked: '%s'" % pk.line_lbl.text)
				_in_the_woods(t_, s, pk)
			pk.close())

## Places with no town near, as on a planet with much open ground: each says where it lies from place 1, so no two read the same.
## Red without "place 1" in DropSearch.line(): all say "Open ground.".
func _far_places(t, g, s, one: Vector2i) -> void:
	var look = DropSearch.new(g.u, g.to, 0, null)
	look.world = s.world
	look.spots = [one]
	t.check(look.line(one) == "Open ground.", "place 1 says '%s'" % look.line(one))
	for q in [[Vector2i(0, -40), "40 steps north"], [Vector2i(700, 0), "700 steps east"], [Vector2i(-30, 30), "30 steps south-west"], [Vector2i(-Defs.WORLD_W + 50, 50), "50 steps south-east"]]:
		var says: String = look.line(Vector2i(posmod(one.x + q[0].x, Defs.WORLD_W), one.y + q[0].y))
		t.check(says.ends_with(", %s of place 1." % q[1]), "a place %s from place 1 says '%s'" % [q[0], says])

## A tile I pick myself under trees is allowed, and the window says what it is: a wood of 25 trees beside the first place.
func _in_the_woods(t, s, pk) -> void:
	for d: Vector2i in [Vector2i(0, 2), Vector2i(0, -2), Vector2i(2, 0), Vector2i(-2, 0)]:
		var at := Vector2i(posmod(pk.spots[0].x + d.x, Defs.WORLD_W), pk.spots[0].y + d.y)
		if Orbit.Drops.error(s, 0, at.x, at.y) != "":
			continue
		for oy in range(-2, 3):
			for ox in range(-2, 3):
				s.world.set_tile(posmod(at.x + ox, Defs.WORLD_W), at.y + oy, Defs.Terrain.FOREST)
		pk.pick(at)
		t.check(pk.why == "" and pk.line_lbl.text.begins_with("Your soldiers can land here. In the woods, "), "in the woods: '%s'" % pk.line_lbl.text)
		return
	t.check(false, "no tile beside the first place will do")

## Two soldiers of mine drop at `at`, by the real button and the picker's answer, and are on their way down.
func _drop_to(t, g, at: Vector2i) -> void:
	var ui = g.m.space_ui
	g.u.fleet.ship(g.ship)["load"] = {"squads": [{"men": [1, 2]}]}
	g.o.refresh()
	_press(t, g.o, "OrbitDrop")
	t.check(ui.picker.is_open(), "Drop opens the ground")
	ui.picker.done.call(at)
	ui.picker.close()
	ui.refresh()
	t.check(g.o.is_open() and not ui.view.turning(), "the order is on its way: my eyes stay")
	g.u.orbit.falls = [{"ship": g.ship, "body": g.to, "x": at.x, "y": at.y, "t": int(g.u.tick) + Orbit.FALL}]
	ui.refresh()
	t.check(g.o.is_open() and not ui.view.turning(), "they fall: my eyes stay")

## The fall is over; `left` is what the ship has aboard now.
func _down(g, left: Dictionary) -> void:
	g.u.orbit.falls = []
	g.u.fleet.ship(g.ship)["load"] = left
	g.m.space_ui.refresh()

## After Drop my eyes go to that place once my soldiers stand there, from another planet and on the same one.
func scene_test_orbit_view_drop_takes_my_eyes(t) -> void:
	_with(t, "orbit_eyes/", func(t_, g):
		var ui = g.m.space_ui
		var at := Vector2i(41, 22)
		t_.check(g.u.open_body(g.to) != null and ui.here() == 0, "setup: the planet is awake, and I look at home")
		_drop_to(t_, g, at)
		_down(g, {})
		t_.check(ui.view.turning() and ui.view._turn == g.to and ui.view._turn_at == at, "they stand: my eyes turn to %s on %d" % [ui.view._turn_at, ui.view._turn])
		for i in 1000:                                 # its ground is painted on other threads: 8 seconds at the most
			if not ui.view.turning():
				break
			OS.delay_msec(10)
			ui.view.step(0.016)
		t_.check(ui.here() == g.to and ui.view.tile() == at and not ui.is_open(), "I see %d at %s, a screen open: %s" % [ui.here(), ui.view.tile(), ui.is_open()])
		var next := Vector2i(90, 30)
		ui.open_orbit(g.to)
		_drop_to(t_, g, next)
		_press(t_, g.o, "OrbitDrop")
		_down(g, {})
		t_.check(ui.picker.is_open() and ui.view.tile() == at, "I pick a place for others: nothing is taken from my hand")
		ui.picker.close()
		ui.refresh()
		t_.check(not ui.is_open() and not ui.view.turning() and ui.view.tile() == next, "then I see them, at %s" % ui.view.tile()))

## My eyes stay: no place for the soldiers, I look elsewhere, my hero flies or is there himself, the order was refused, the
## ship is lost with them, and for the landing of a ship.
func scene_test_orbit_view_drop_leaves_my_eyes(t) -> void:
	_with(t, "orbit_eyes_stay/", func(t_, g):
		var ui = g.m.space_ui
		var at := Vector2i(41, 22)
		t_.check(g.u.open_body(g.to) != null, "setup: the planet is awake")
		_drop_to(t_, g, at)
		_down(g, {"squads": [{"men": [1, 2]}]})
		t_.check(g.o.is_open() and not ui.view.turning(), "no place for them, they are aboard again")
		_drop_to(t_, g, at)
		g.o.close()
		_down(g, {})
		ui.open_orbit(g.to)
		ui.refresh()
		t_.check(not ui.view.turning(), "I had gone back to my town")
		for w in [[-g.fighter, "my hero flies"], [g.to, "my hero is there himself"]]:
			_drop_to(t_, g, at)
			g.u.set_where(0, w[0])
			_down(g, {})
			g.u.set_where(0, 0)
			ui.refresh()
			t_.check(g.o.is_open() and not ui.view.turning(), w[1])
		_press(t_, g.o, "OrbitDrop")
		ui.picker.done.call(at)
		ui.picker.close()
		ui._drop.till = int(g.u.tick) - 1
		ui.refresh()
		t_.check(ui._drop.is_empty(), "the order was refused: it is forgotten")
		g.u.fleet.ship(g.ship)["load"] = {"people": [{"a": {}}]}
		g.o.refresh()
		_press(t_, g.o, "OrbitLand")
		ui.picker.done.call(at)
		ui.picker.close()
		t_.check(ui._drop.is_empty(), "a ship that lands is no drop")
		_drop_to(t_, g, at)
		g.u.fleet.rows.erase(g.u.fleet.ship(g.ship))
		g.u.orbit.falls = []
		ui.refresh()
		t_.check(g.o.is_open() and not ui.view.turning(), "the ship is lost, and they with it"))

## The tick box of a ship grows with the window's scale: at 1920x1080 the engine's own was a dot.
func scene_test_orbit_view_tick_box(t) -> void:
	_with(t, "orbit_tick/", func(t_, g):
		var c := g.o.find_child("OrbitTick1", true, false) as CheckBox
		var was: int = OrbitView.GT.ui_scale
		for k in [1, 2, 3]:
			OrbitView.GT.ui_scale = k
			g.o._size(c)
			for n in [&"checked", &"unchecked"]:
				t_.check(c.get_theme_icon(n).get_height() == 11 * maxi(k, 2), "%s at scale %d: %d px" % [n, k, c.get_theme_icon(n).get_height()])
		OrbitView.GT.ui_scale = was
		g.o._size(c))

## A ship that shoots at a ship fires shot 0, whatever ship it is (1 = at the ground, 2 = the launcher's rocket).
func scene_test_orbit_view_shots(t) -> void:
	_with(t, "orbit_shots/", func(t_, g):
		var was := [OrbitView._looked, OrbitView._made, OrbitView._has]
		Pencil.shots.clear()
		OrbitView._looked = true
		OrbitView._made = Pencil
		OrbitView._has = {"shot": true, "hit": true}
		g.o._v = {"rows": [{"body": g.to, "by": 0, "foe": 1, "warn": 0, "end": g.u.tick + 900, "off": 0, "rest": 0}]}
		g.o._at = {1: Vector2(10, 10), 2: Vector2(90, 10)}
		for i in 40:
			g.o._t = i * 0.1
			g.o._draw_fire([[{"id": 1, "kind": Ships.Kind.FIGHTER}], [{"id": 2, "kind": Ships.Kind.PLATFORM}]])
		OrbitView._looked = was[0]
		OrbitView._made = was[1]
		OrbitView._has = was[2]
		t_.check(Pencil.shots.size() > 20 and Pencil.shots.all(func(k): return k == 0), "all are 0: %s" % str(Pencil.shots)))

## Land is grey, with the reason, when no tile there would take the ship.
func scene_test_orbit_view_land_why(t) -> void:
	_with(t, "orbit_land/", func(t_, g):
		t_.check(g.u.open_body(g.to) != null, "setup: the planet is awake")
		_press(t_, g.o, "OrbitTick2")
		for w in [[{}, Manifest.E_FOUND], [{"squads": [{"men": [1, 2]}]}, Manifest.E_FOUND], [{"people": [{"a": {}}]}, ""]]:
			g.u.fleet.ship(g.ship)["load"] = w[0]
			g.o.refresh()
			var b := _btn(t_, g.o, "OrbitLand")
			b.mouse_entered.emit()
			t_.check(b.disabled == (w[1] != ""), "with %s aboard Land is %s" % [w[0], "grey" if b.disabled else "not grey"])
			t_.check(w[1] == "" or g.o.hint.text == w[1], "it says '%s'" % g.o.hint.text)
			b.mouse_exited.emit())

## Land is grey exactly when the order would be refused, and says the same: an empty ship may come down where its owner
## has a town, and nowhere else.
func scene_test_orbit_view_land_empty(t) -> void:
	_with(t, "orbit_bare/", func(t_, g):
		var s = g.u.open_body(g.to)
		_press(t_, g.o, "OrbitTick2")                  # the fighter waits: only the transport is asked
		for town in [false, true]:
			if town:
				if s.player(0) == null:
					s.add_absent("Me", "", 0)
				Manifest._found(s, s.player(0), g.u.good_spots(g.to, 0)[0])
			t_.check((g.u.population(0, g.to) >= 0) == town, "setup: a town of mine there: %s" % town)
			for w in [[g.ship, Manifest.E_FOUND], [g.fighter, Flights.E_FIGHTER_TOWN]]:
				g.u.fleet.ship(w[0])["load"] = {}
				g.o.refresh()
				var at: Vector2i = g.u.good_spots(g.to, 0)[0]
				var order: String = g.u.landing(g.to, at.x, at.y, w[0])
				t_.check(order == ("" if town else w[1]), "the order at a good place, ship %d: '%s'" % [w[0], order])
				var b := _btn(t_, g.o, "OrbitLand")
				b.mouse_entered.emit()
				t_.check(b.disabled == (order != ""), "Land is %s" % ("grey" if b.disabled else "not grey"))
				t_.check(order == "" or g.o.hint.text == order, "it says '%s'" % g.o.hint.text)
				b.mouse_exited.emit()
				for n in ["OrbitTick2", "OrbitTick1"] if w[0] == g.ship else ["OrbitTick1", "OrbitTick2"]:
					_press(t_, g.o, n))               # the other one of the two; one always keeps its tick

## Pick up says what the ship has no room for before he presses.
func scene_test_orbit_view_lift_says_what_stays(t) -> void:
	_with(t, "orbit_lift/", func(t_, g):
		var s = g.u.open_body(g.to)
		for who in ["Me", "Kai"]:
			if s.players.size() < 2:
				s.add_absent(who, "", s.players.size())
		var no: String = OrbitView.Drops.land(s, 0, 1, [Away._squad(2)], g.u.good_spots(g.to, 0)[0])
		t_.check(no == "" and s.drops.rows.size() == 1, "setup: two of mine are down: '%s'" % no)
		if s.drops.rows.is_empty():
			return
		s.drops.rows[0]["goods"] = [[0, 50]]
		for w in [[{}, ""], [{"goods": [[0, 390]]}, OrbitView.Drops.LEAVES % 40]]:
			g.u.fleet.ship(g.ship)["load"] = w[0]
			g.o.refresh()
			var b := _btn(t_, g.o, "OrbitLift")
			b.mouse_entered.emit()
			var says: String = g.o.hint.text
			t_.check(not b.disabled and says.begins_with("Your soldiers on the ground come back aboard"), "Pick up: '%s'" % says)
			t_.check(says.ends_with(w[1]) and says.contains("stay behind") == (w[1] != ""), "with %s aboard: '%s'" % [w[0], says])
			b.mouse_exited.emit())

func scene_test_orbit_view_says_why(t) -> void:
	_with(t, "orbit_why/", func(t_, g):
		g.o.why_fn = func(_cmd): return NO
		g.o.refresh()
		for n in ["OrbitStand", "OrbitAttack", "OrbitBlock", "OrbitDrop", "OrbitFire", "OrbitLift", "OrbitLand", "OrbitSend"]:
			var b := _btn(t_, g.o, n)
			t_.check(b != null and b.disabled, "%s is grey" % n)
			b.mouse_entered.emit()
			t_.check(g.o.hint.text == NO, "%s says why, and nothing else: '%s'" % [n, g.o.hint.text])
			b.mouse_exited.emit()
		# with nothing in between, the sentence is the sim's own
		g.o.why_fn = Callable()
		g.o.refresh()
		var b := _btn(t_, g.o, "OrbitStand")
		var own: String = g.u.orbit_why(0, Commands.orbit_task(g.u.tick, [g.ship, g.fighter], Orbit.Task.STAND))
		b.mouse_entered.emit()
		t_.check(b.disabled == (own != "") and (own == "" or g.o.hint.text == own), "the sim's word: '%s'" % g.o.hint.text))

## A foe's ship: what it is, its name, its health and what it does. Never who or what is aboard.
func scene_test_orbit_view_keeps_secrets(t) -> void:
	_with(t, "orbit_secret/", func(t_, g):
		var r: Dictionary = g.u.fleet.ship(g.foe)
		r["name"] = "Night Owl"
		r["hp"] = 1200
		r["load"] = {"goods": [[0, 77]]}
		g.o.refresh()
		var words := _all_text(g.o.foe_box)
		t_.check(words.contains("Night Owl") and words.contains("Fighter") and words.contains("1,200 of 2,400"), "he is there: %s" % words)
		for bad in ["77", "goods", "soldier", "people", "hero"]:
			t_.check(not words.contains(bad), "nothing about '%s': %s" % [bad, words]))

## His guns against ships: only the ones on ground I have seen.
func scene_test_orbit_view_guns(t) -> void:
	_with(t, "orbit_guns/", func(t_, g):
		var s = g.m.sim
		var c = s.player(1).colony
		var ex = MeView.explore(s, 0)
		var at := Vector2i(-1, -1)
		for x in range(0, Defs.WORLD_W, 40):
			if at.x < 0 and not ex.is_explored(x, c.home.y):
				at = Vector2i(x, c.home.y)
		t_.check(at.x >= 0, "setup: ground I have not seen")
		t_.check(c.walls.place(at.x, at.y, "aa_gun", AD.player_faction(1), 1) == "", "setup: a gun of his")
		g.o.body = g.u.HOME
		t_.check(g.o._guns_of(1, false) == "", "not seen: '%s'" % g.o._guns_of(1, false))
		g.o._guns.clear()                       # it looks once a second
		t_.check(g.o._guns_of(1, true) == "1 AA gun", "his own list: '%s'" % g.o._guns_of(1, true))
		ex.reveal_disc(s.world, at.x, at.y, 3)
		g.o._guns.clear()
		t_.check(g.o._guns_of(1, false) == "1 AA gun", "seen: '%s'" % g.o._guns_of(1, false))
		t_.check(g.o._guns_of(0, true) == "", "it is not mine"))

func scene_test_orbit_view_only_looks(t) -> void:
	_with(t, "orbit_looks/", func(t_, g):
		g.u.orbit.rows.append(Frame._row(g.to, 0, 1, 0, g.u.tick + 900))
		var before := Fly._hash(g.u)
		for i in 5:
			g.o.refresh()
			g.o._process(0.3)
			g.m.space_ui.refresh()
		t_.check(Fly._hash(g.u) == before, "looking changes nothing")
		t_.check(g.o.status.text == "Fighting. Ends in 0:30 at the latest.", g.o.status.text))

## Attacked while my screen shows another planet.
func scene_test_orbit_view_banner(t) -> void:
	_with(t, "orbit_banner/", func(t_, g):
		var ui = g.m.space_ui
		g.o.close()
		g.u.orbit.rows.append(Frame._row(g.to, 1, 0, 5400, 18000))
		t_.check(ui.here() != g.to, "setup: I look at home")
		ui.refresh()
		var b = ui.alarm
		var words := _all_text(b)
		t_.check(b.visible and words.contains("Kai's ships attack over %s in 3:00." % g.u.body_name(g.to)), "the banner: %s" % words)
		var show := b.find_child("ShowOrbit", true, false) as Button
		t_.check(show != null, "with its button")
		if show != null:
			show.pressed.emit()
			t_.check(g.o.is_open() and g.o.body == g.to and ui.here() != g.to, "it opens the orbit, not the planet")
		g.o.close()
		g.u.orbit.rows.clear()
		ui.refresh()
		t_.check(not b.visible, "and it goes"))

## My hero's ship meets a blockade.
func scene_test_orbit_view_blocked(t) -> void:
	_with(t, "orbit_blocked/", func(t_, g):
		var ui = g.m.space_ui
		g.o.close()
		var f: Dictionary = g.u.fleet.ship(g.foe)
		f.merge({"task": Orbit.Task.BLOCK, "foe": 0}, true)
		var mine: Dictionary = g.u.fleet.ship(g.ship)
		mine.ph = Ships.Ph.WAY
		mine.t1 = g.u.tick
		t_.check(g.o.blockade(g.ship).is_empty(), "no blockade yet")
		Away._open(g.u.home)                                      # the real rules: Kai may shoot at me, and his blockade stands
		g.u.home.relations.pvp_setting = true
		g.u.home.relations.difficulty = Defs.Difficulty.CHILL
		g.u.orbit.rows.append(Frame._row(g.to, 1, 0))
		t_.check(not g.o.blockade(g.ship).is_empty(), "his blockade, by the real rules: %s" % [g.u.orbit.rows])
		ui.flight.show_flight(g.u, g.u.ship(g.ship), true, 0.0)
		ui.flight.open()
		var words := _all_text(ui.flight.root)
		t_.check(words.contains("Kai's ships block the way."), words)
		t_.check(words.contains("1 fighter will shoot at you for 20 seconds. That is about 840 of your 5,000 health."), words)
		_press(t_, ui.flight, "FlightRun")
		_same(t_, g.sent, Commands.orbit_task(0, [g.ship], Orbit.Task.RUN), "Run through")
		_press(t_, ui.flight, "FlightWait")
		t_.check(not ui.flight.root.visible, "Wait: back to my towns")
		ui.flight.open()
		var got: Array = []
		ui.flight.back_pressed.connect(func(id): got.append(id))
		_press(t_, ui.flight, "FlightTurn")
		t_.check(got == [g.ship], "Turn back"))

## A window of 512 art px (1024x768) is wide enough for list and ground side by side: the ground gives way, not the edge.
## (Without a screen a window can't be resized: the sum is held against the real panel; the real windows are in
## tools/qa/orbit_view_qa.gd.)
func scene_test_orbit_view_picker_fits(t) -> void:
	_with(t, "orbit_fits/", func(t_, g):
		var p = g.m.space_ui.picker
		g.m.space_ui.pick_place(g.to, g.ship)
		t_.check(p.view == LandingPicker.VIEW, "in a wide window the ground is as it was: %s" % p.view)
		var k := float(OrbitView.GT.ui_scale)
		var edge: float = p.panel.get_theme_stylebox(&"panel").get_minimum_size().x / k
		var rest: float = p.panel.get_combined_minimum_size().x / k - p.view.x          # all that is not ground
		var v: Vector2i = LandingPicker.view_in(floori(512.0 - edge - 4.0), false)
		t_.check(rest + v.x <= 512.0, "%s px wide in a window of 512" % (rest + v.x))
		t_.check(v.x >= 280, "and there is still ground to see: %s" % v)
		t_.check(LandingPicker.view_in(floori(640.0 - edge - 4.0), false) == LandingPicker.VIEW, "640: as it was")
		p.close())

## On a phone the travel map was wider than the window: Close and half of "Show orbit" were off the screen.
func scene_test_orbit_view_map_on_a_phone(t) -> void:
	_with(t, "orbit_phone/", func(t_, g):
		var sm = g.m.space_ui.space_map
		g.m.space_ui.open_map()
		sm.select(g.to)
		var k := float(OrbitView.GT.ui_scale)
		sm._shape(320.0)
		sm.panel.custom_minimum_size = Vector2.ZERO
		var w: float = sm.panel.get_combined_minimum_size().x / k
		t_.check(w <= 312.0, "%s px wide in a window of 320" % w)
		t_.check(sm.back_btn.get_combined_minimum_size().y >= 28.0 * k and sm.orbit_btn.get_combined_minimum_size().y >= 28.0 * k, "a finger can press Back and Show orbit")
		sm._shape(640.0)
		t_.check(not sm.halves.vertical and sm.ship_list.get_parent() == sm.side_col and sm.back_btn.custom_minimum_size.y == 17.0 * k, "a wide window: as it was")
		sm.ship_list.visible = true
		for have in [60.0, 60.0, 2000.0, 2000.0]:    # many ships must not squeeze the planet's name out of the card
			sm._fit_ships(have * k)
			var into: Node = sm.card if have < 100.0 else sm.side_col
			t_.check(sm.ship_list.get_parent() == into, "%d px high: the ships are in %s" % [have, sm.ship_list.get_parent().name])
			t_.check(have > 100.0 or sm.ship_list.get_index() == sm.card_sub.get_index() + 1, "under the planet's name")
		sm.close())

## On a phone of 320 the flight's card was 322 wide: its large line did not wrap.
func scene_test_orbit_view_flight_on_a_phone(t) -> void:
	_with(t, "orbit_flight/", func(t_, g):
		var f = g.m.space_ui.flight
		g.o.close()
		var k := float(OrbitView.GT.ui_scale)
		var mine: Dictionary = g.u.fleet.ship(g.ship)
		mine.ph = Ships.Ph.WAY
		mine.t1 = g.u.tick
		for blocked: bool in [true, false]:              # as the game shows it: each state has its own buttons
			g.u.fleet.ship(g.foe).merge({"task": Orbit.Task.BLOCK if blocked else Orbit.Task.STAND, "foe": 0}, true)
			g.o.block_fn = func(_r): return blocked
			f.show_flight(g.u, g.u.ship(g.ship), true, 0.0)
			t_.check(f.run_btn.visible == blocked and f.pick_btn.visible != blocked, "setup: blocked %s" % blocked)
			f.line.text = "The Blue Whale is above Brash Drikhor III"
			f._shape(false)
			var wide: float = f._panel.get_combined_minimum_size().x / k
			t_.check(wide > 320.0, "setup: a long line, %s" % wide)
			f._shape(true)
			var slim: float = f._panel.get_combined_minimum_size().x / k
			t_.check(slim <= 320.0, "blocked %s: %s px wide in a window of 320" % [blocked, slim])
			f._shape(false)
			t_.check(f._panel.get_combined_minimum_size().x / k == wide and f._panel.size_flags_horizontal == Control.SIZE_SHRINK_CENTER, "a wide window: as it was"))

## The goal cards hid the left end of the small flight card at 1024x768: it stands beside them, else in the middle.
func scene_test_orbit_view_flight_card_beside_the_goals(t) -> void:
	_with(t, "orbit_card/", func(t_, g):
		var f = g.m.space_ui.flight
		var cards = g.m.get_node_or_null(^"GoalCards")
		if cards == null:                                 # game/alerts.gd attaches them on its first poll, not yet here
			cards = load("res://ui/goal_cards.gd").attach(g.m)
		cards.auto_refresh = false
		t_.check(g.m.hud.get_parent().get_node_or_null(^"GoalCards") == cards, "setup: the hud finds the goal cards")
		var k := float(OrbitView.GT.ui_scale)
		var win := Vector2(1024, 768)
		f._hud.root.set_anchors_preset(Control.PRESET_TOP_LEFT)        # free size: the headless window is 64x64
		f._hud.root.size = win
		f.card_line.text = "The Blue Whale is above Brash Drikhor III."
		cards.placed = Rect2()
		f._place()
		var mid: Rect2 = Rect2(f.card.position, f.card.size)
		t_.check(absf(mid.get_center().x - win.x * 0.5) <= 1.0, "no goal cards: in the middle, %s of %s" % [mid, win])
		cards.placed = Rect2(0, mid.position.y, mid.position.x + 12.0 * k, mid.size.y)
		t_.check(cards.placed.end.x + mid.size.x + 8.0 * k <= win.x, "setup: room beside them, %s of %s" % [mid, win])
		f._place()
		var now := Rect2(f.card.position, f.card.size)
		t_.check(not now.intersects(cards.placed) and now.end.x <= win.x, "beside the goal cards: %s, they are %s" % [now, cards.placed])
		t_.check(now.position.y == mid.position.y, "as high as before")
		cards.placed = Rect2(0, mid.position.y, mid.position.x - 2.0 * k, mid.size.y)
		f._place()
		t_.check(f.card.position == mid.position, "goal cards that don't touch it: in the middle"))

## A long planet name pushed the X out of a window of 320: there the name is written in small letters.
func scene_test_orbit_view_head_on_a_phone(t) -> void:
	_with(t, "orbit_head/", func(t_, g):
		var o = g.o
		var k := float(OrbitView.GT.ui_scale)
		o.sub.visible = false                             # as in a narrow window
		for b in o._top.find_children("*", "BaseButton", true, false):
			OrbitView.GT.set_min(b, Vector2(28, 28))
		for name: String in ["Over Rugi I", "Over Sosh Krismem I", "Over Brash Drikhor VIII b"]:
			o.title.text = name
			o._head(320.0 * k)
			var w: float = o._top.get_combined_minimum_size().x / k
			t_.check(w <= 312.0, "%s: %s px wide in a window of 320" % [name, w])
			t_.check(int(o.title.get_meta(&"gt_fs")) == (2 if name == "Over Rugi I" else 1), "%s: large letters only where they fit" % name)
		o._head(640.0 * k)
		t_.check(int(o.title.get_meta(&"gt_fs")) == 2, "a wide window: large letters"))

## Short news ("Saved") stands where the banner stands: the banner lay on it.
func scene_test_orbit_view_banner_and_news(t) -> void:
	_with(t, "orbit_news/", func(t_, g):
		var ui = g.m.space_ui
		g.o.close()
		g.u.orbit.rows.append(Frame._row(g.to, 1, 0, 5400, 18000))
		ui.refresh()
		var b = ui.alarm
		var hud = g.m.hud
		b._place()
		var before: Vector2 = b.position
		hud.toast("That ship is not in orbit.")
		hud._place_toast()
		hud.toast_box.size = hud.toast_box.get_combined_minimum_size()
		var news: Rect2 = hud.toast_box.get_global_rect()
		t_.check(b.visible and news.has_area() and news.intersects(Rect2(before, b.size)), "setup: both in one place, %s %s" % [news, Rect2(before, b.size)])
		b._place()
		t_.check(not b.get_global_rect().intersects(news), "the banner is off the news: %s %s" % [b.get_global_rect(), news])
		hud.toast_box.visible = false
		b._place()
		t_.check(b.position == before, "the news is gone: back in its place"))

## The town's news ("Population 25: the colony is growing") lay in the middle of the orbit screen, over the ships, and over a
## button of the landing window. It waits until both are shut. An answer to a press is read at once, there too.
func scene_test_orbit_view_news_waits(t) -> void:
	_with(t, "orbit_news_waits/", func(t_, g):
		var hud = g.m.hud
		hud.clear_news()
		hud._toast_until = 0
		var tick := func(): hud.set_status("")
		hud.news("Population 25: the colony is growing")
		tick.call()
		t_.check(g.o.is_open() and not hud.toast_box.visible and hud.news_waiting().size() == 1, "over the ships: the news waits, %s" % [hud.news_waiting()])
		hud.toast("That ship is not in orbit.")
		tick.call()
		t_.check(hud.toast_box.visible and hud.toast_text() == "That ship is not in orbit.", "an answer does not wait: '%s'" % hud.toast_text())
		hud._toast_until = 0
		tick.call()
		t_.check(not hud.toast_box.visible, "still over the ships: '%s'" % hud.toast_text())
		g.o.close()
		g.m.space_ui.picker.root.visible = true
		tick.call()
		t_.check(not hud.toast_box.visible, "over the landing window: '%s'" % hud.toast_text())
		g.m.space_ui.picker.root.visible = false
		g.m.space_ui.space_map.close()
		tick.call()
		t_.check(hud.toast_box.visible and hud.toast_text().begins_with("Population 25"), "both shut: now it is said, '%s'" % hud.toast_text())
		g.o.root.visible = true
		tick.call()
		t_.check(not hud.toast_box.visible and hud.news_waiting().size() == 1, "the screen opens over it: it goes back and waits, %s" % [hud.news_waiting()])
		g.o.root.visible = false
		tick.call()
		t_.check(hud.toast_box.visible and hud.toast_text().begins_with("Population 25"), "and it is said after: '%s'" % hud.toast_text()))

## A finger does not point: on a phone the lowest line said "Point at a button to see what it does."
func scene_test_orbit_view_no_pointing_on_a_phone(t) -> void:
	var before: int = OrbitView.GT.ui_scale
	for w in [[1280, true], [393, false], [320, false]]:
		var v := SubViewport.new()
		v.size = Vector2i(w[0], 720)
		t.root.add_child(v)
		var o := OrbitView.new()
		v.add_child(o)
		o._hint()
		t.check(o.hint.text != "" and o.hint.text.contains("Point") == w[1], "a window of %d says '%s'" % [w[0], o.hint.text])
		v.free()
	OrbitView.GT.ui_scale = before

## It does not click either, and a phone has no wheel and no Esc: the lowest line of the travel map and of the landing window.
func scene_test_orbit_view_tap_on_a_phone(t) -> void:
	var before: int = OrbitView.GT.ui_scale
	for w in [[1280, "Click: "], [393, "Tap: "], [320, "Tap: "]]:
		var v := SubViewport.new()
		v.size = Vector2i(w[0], 720)
		t.root.add_child(v)
		var p := LandingPicker.new()
		var m := SpaceMap.new()
		v.add_child(p)
		v.add_child(m)
		m.open(preload("res://sim/space/galaxy.gd").new(777, 100), {"systems": {}, "bodies": {}}, "Tessa")
		for said: String in [p._tip.text, m.hint.text]:
			t.check(said.begins_with(w[1]) and (w[1] != "Tap: " or not (said.contains("Wheel") or said.contains("Esc") or said.contains("lick"))),
				"a window of %d says '%s'" % [w[0], said])
		v.free()
	OrbitView.GT.ui_scale = before

## Two ships over one planet had a "Show orbit" each, and the picked planet one more: there is one for each planet.
func scene_test_orbit_view_map_one_button_a_planet(t) -> void:
	_with(t, "orbit_map_one/", func(t_, g):
		var sm = g.m.space_ui.space_map
		g.m.space_ui.open_map()
		var some: Array = []
		for at: int in [g.to, -1]:
			sm.select(at)
			some = sm.panel.find_children("*", "Button", true, false).filter(func(b): return b.text == "Show orbit" and b.is_visible_in_tree())
			t_.check(some.size() == 1 and (some[0] == sm.orbit_btn) == (at == g.to), "%d buttons with planet %d picked" % [some.size(), at])
		var went: Array = []
		sm.ship_pressed.connect(func(id): went.append(id))
		some[0].pressed.emit()
		t_.check(went.size() == 1 and went[0] in [g.ship, g.fighter] and g.o.root.visible, "with none picked it is a ship's, and opens the orbit: %s" % [went])
		sm.close())

## A card like "Stage 3 reached" comes while the alarm is up: it lay on it and on its button.
func scene_test_orbit_view_banner_and_card(t) -> void:
	_with(t, "orbit_card/", func(t_, g):
		var ui = g.m.space_ui
		g.o.close()
		g.u.orbit.rows.append(Frame._row(g.to, 1, 0, 5400, 18000))
		ui.refresh()
		var b = ui.alarm
		var hud = g.m.hud
		b._place()
		var before: Rect2 = b.get_global_rect()
		hud.notice("Stage 3 reached", "New: the launch pad and the radar.")
		hud._tick_notice()
		var card: Rect2 = hud.notice_box.get_global_rect()
		t_.check(b.visible and hud.notice_box.visible and card.has_area(), "setup: both are up, %s %s" % [before, card])
		t_.check(not card.intersects(before), "the card is off the alarm: %s %s" % [card, before])
		b._place()
		t_.check(b.get_global_rect() == before, "and the alarm stays where it was"))

## The PAUSED line and the alarm card are for the town: the travel map takes both away, and shut it gives both back.
func scene_test_orbit_view_map_clears_the_hud(t) -> void:
	_with(t, "orbit_map_clear/", func(t_, g):
		var ui = g.m.space_ui
		var badge: Label = g.m.hud.status_label
		g.o.close()
		ui.space_map.close()
		g.u.orbit.rows.append(Frame._row(g.to, 1, 0, 5400, 18000))
		ui.refresh()
		ui.alarm._place()
		t_.check(ui.alarm.visible and badge.visible, "setup: both are up, the alarm %s, the PAUSED line %s" % [ui.alarm.visible, badge.visible])
		ui.open_map()
		ui.refresh()
		ui.alarm._place()
		t_.check(ui.space_map.is_open(), "setup: the map is open")
		t_.check(not badge.visible, "the PAUSED line lies on the map")
		t_.check(not ui.alarm.visible, "the alarm card lies on the map")
		ui.space_map.close()
		ui.alarm._place()
		t_.check(ui.alarm.visible and badge.visible, "shut: both are back, the alarm %s, the PAUSED line %s" % [ui.alarm.visible, badge.visible]))

## With no new keys the landing picker is the one it was.
func scene_test_orbit_view_picker_as_before(t) -> void:
	_with(t, "orbit_picker/", func(t_, g):
		var ui = g.m.space_ui
		ui.pick_place(g.to, g.ship)
		t_.check(ui.picker.title.text == "Pick a place to land on %s" % g.u.body_name(g.to) and ui.picker.ok_btn.text == "Land here", "its words")
		t_.check(not ui.picker.done.is_valid(), "it sends through chosen")
		t_.check(ui.picker.ground.size_flags_horizontal == Control.SIZE_FILL, "the ground beside its list")
		ui.picker.close())

## Every question of the game, not only the orbit's: 22 px were too low for a finger, and on a phone all of them were.
## (On the screen: at the desktop's scale 22 art px are enough, test_mp_quit.gd.)
func scene_test_orbit_view_question_buttons(t) -> void:
	var before: int = OrbitView.GT.ui_scale
	for w in [[1280, 24.0], [393, 28.0]]:
		var v := SubViewport.new()
		v.size = Vector2i(w[0], 720)
		t.root.add_child(v)
		var ask := MpConfirm.new()
		v.add_child(ask)
		for sc in ask.find_children("ThemeScaler", "", true, false):
			sc._check()
		ask.ask("Stop the server?", "", "Stop it", "Keep it running", Callable(), Callable())
		for b: Button in [ask.yes_btn, ask.no_btn]:
			var px: float = b.custom_minimum_size.y
			t.check(px >= w[1], "%s in a window of %d: %s px on the screen at scale %d" % [b.name, w[0], px, OrbitView.GT.ui_scale])
		v.free()
	OrbitView.GT.ui_scale = before

## The map and the flight's strip drew the little rocket for a fighter and a platform too.
func test_orbit_view_each_kind_its_icon(t) -> void:
	var seen := {}
	for kind in Ships.Kind.size():
		var tex: Texture2D = SpaceMapArt.craft(kind)
		var im: Image = tex.get_image()
		seen[Px.digest(im)] = true
		t.check(tex == SpaceMapArt.craft(kind), "kept, not painted again")
		t.check(im.get_width() <= 11 and im.get_height() <= 13 and im.get_width() % 2 == 1, "kind %d: small, with a middle: %s" % [kind, im.get_size()])
	t.check(seen.size() == Ships.Kind.size() and seen.size() == 3, "three kinds, three pictures")
	for f in [["res://ui/space_map.gd", "Art.craft(int(s.get(\"kind\", 0)))"], ["res://ui/flight_screen.gd", "Art.craft(kind)"]]:
		t.check(FileAccess.get_file_as_string(f[0]).contains(f[1]), "%s draws the ship's own kind" % f[0])
