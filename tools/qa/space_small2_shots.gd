extends "res://tools/qa/orbit_screens_shots.gd"
## Lane space-small-2: pictures of four small repairs. The hint card beside "No food left", the badge of speed and zoom and
## the dark after a flight, at war on one planet and protected on the other (Players, seen from both), and the question
## before a ship goes up without its player.
##   Godot --path . --resolution 393x852 -s tools/qa/space_small2_shots.gd --no-title -- --out=shots
## Prints "ORBSCR ..." lines as the script it stands on. Runs in the cloud: tools/qa/cloud_space_small2_shots.sh.

const SpaceUi = preload("res://game/space_ui.gd")

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	ui = main.space_ui
	var s = main.sim
	s.paused = true
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var town := Rig.town(s)
	if not check("a town with a pad", not town.is_empty()):
		_end()
		return
	pad = town.pad
	main.set_hand("")
	Rig.light(s, false)
	s.add_player("Kai", "", 1)
	to = uni.target()
	check("the pictures are ready", await qa.until(func(): return SpaceView.ready(), 30.0))
	await qa.wait(7.0)                                   # the first news is over
	await _food()
	await _dark()
	if await _first_town():
		await _players()
		if await _there():
			await _up()
			await _desk_there()
	_end()

# --- The red line and the card -----------------------------------------------------------------------------------------

func _food() -> void:
	var c = main.sim.player(0).colony
	var had: Array = Array(c.stock)
	var box: Control = main.hud.notice_box
	main.hud.notice(SpaceUi.HINTS["space_load"][0], SpaceUi.HINTS["space_load"][1], Color(0, 0, 0, 0), 60000)
	await qa.wait(0.8)
	check("the hint card is up", box.is_visible_in_tree())
	await qa.shot("food_1_card")
	c.sandbox = false
	main.sim.paused = false                              # the line comes after 5 seconds of play without food
	await qa.until(func():
		for r in Defs.FOOD_EAT_ORDER:
			c.stock[r] = 0
		return main.hud_survival.banner_rect().has_area(), 60.0)
	main.sim.paused = true
	await qa.wait(0.8)
	var line: Rect2 = main.hud_survival.banner_rect()
	var card: Rect2 = box.get_global_rect()
	check("the red line is up", line.has_area() and main.hud_survival.banner_label.text.begins_with("No food left"), main.hud_survival.banner_label.text)
	print("ORBSCR note red line %s, card %s %s" % [line, box.is_visible_in_tree(), card])
	check("the card is off the red line", not box.is_visible_in_tree() or not card.intersects(line), "%s %s" % [card, line])
	await qa.shot("food_2_card_and_line")
	for r in had.size():
		c.stock[r] = had[r]
	c.sandbox = true
	await qa.wait(0.5)

# --- The dark after a flight -------------------------------------------------------------------------------------------

func _dark() -> void:
	var fl = ui.flight
	var badge: Label = main.hud.status_label
	check("the badge is there", badge.is_visible_in_tree(), badge.text)
	fl.hold()
	await qa.frames(2)
	check("dark, and no badge on it", fl.veil.visible and not badge.is_visible_in_tree(), "%s %s" % [fl.veil.visible, badge.is_visible_in_tree()])
	await qa.shot("dark_1")
	fl.arrive()
	fl.veil.modulate.a = 0.6
	await qa.frames(1)
	check("half dark, and no badge yet", not fl.veil.visible or not badge.is_visible_in_tree())
	await qa.shot("dark_2_half")
	check("the dark goes", await qa.until(func(): return not fl.veil.visible, 30.0))
	await qa.wait(0.3)
	check("the badge is back", badge.is_visible_in_tree())
	await qa.shot("dark_3_over")

# --- The other planet --------------------------------------------------------------------------------------------------

## Loads the ship on the pad and brings it down on the planet; its id (0 = it did not come).
func _send(what: Dictionary, spot: Vector2i) -> int:
	pad["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	F._do(uni, Commands.space_load(0, int(pad.id), what), main.me)
	var id: int = uni.fleet.next_id - 1
	F._do(uni, Commands.space_launch(0, int(pad.id), to, spot.x, spot.y), main.me)
	if not check("the ship is off", int(uni.ship(id).get("phase", 0)) == Ships.Ph.WAY, str(uni.fleet.rows)):
		return 0
	uni.fleet.ship(id).t1 = uni.tick + 30
	main.sim.paused = false
	var down: bool = await qa.until(func(): return int(uni.ship(id).get("phase", 0)) == Ships.Ph.LANDED or uni.ship(id).get("from", 0) == to, 20.0)
	await qa.wait(3.0)
	main.sim.paused = true
	return id if check("the ship is down", down, str(uni.fleet.rows)) else 0

func _first_town() -> bool:
	var spots: Array = uni.good_spots(to, main.me)
	if not check("a place for the second town", not spots.is_empty()):
		return false
	await _send({"people": F._people(uni, 4)}, spots[0])
	var there = uni.open_body(to)
	if there.players.size() == 1:
		there.add_absent("Kai", "", 1)
	await qa.esc_clear()
	return check("a town over there", uni.population(main.me, to) >= 0)

func _there() -> bool:
	var spots: Array = uni.good_spots(to, main.me)
	_id = await _send({"hero": true}, spots[0])
	var ok: bool = check("my eyes are there", await qa.until(func(): return ui.here() == to and not ui.view.turning(), 40.0), str(ui.here()))
	await qa.until(func(): return not ui.flight.veil.visible, 30.0)
	main.sim.paused = true
	Rig.light(main.sim, false)
	await qa.wait(1.5)
	await qa.esc_clear()
	return ok and _id > 0

var _id := 0

func _up() -> void:
	for r: Dictionary in uni.fleet.rows:                 # only the ship I came with can fly
		if int(r.id) != _id:
			r.erase("fuel")
	uni.fleet.ship(_id)["fuel"] = 1
	ui.open_ship(_id)
	await qa.wait(1.0)
	var b = qa.node("FlightUp")
	if not check("Go up is there", b != null and not b.disabled, "" if b == null else b.tooltip_text):
		await qa.shot("up_0_no_button")
		return
	await qa.scroll_into_view(b)
	await qa.shot("up_1_card")
	await qa.click(b)
	await qa.wait(0.6)
	var ask = main.mp_confirm
	check("it asks", ask.is_open() and ask.title_label.text == SpaceUi.STAY % uni.body_name(to), ask.title_label.text)
	for x: Button in [ask.yes_btn, ask.no_btn]:
		check("'%s' is wholly there" % x.text, Rect2(Vector2.ZERO, Vector2(root.size)).encloses(QA.rect_of(x)) and not _cut(x), str(QA.rect_of(x)))
	await qa.shot("up_2_question")
	await qa.click(ask.no_btn)
	await qa.wait(0.6)
	check("Not now: it stays", not ask.is_open() and int(uni.ship(_id).phase) == 0, str(uni.ship(_id)))
	await qa.esc_clear()

## The other way round: Kai has a shield here, and at home we are at war.
func _desk_there() -> void:
	var there = uni.open_body(to)
	Away._open(uni.home)
	there.relations.cols[Relations.K_N + Relations.K_PROT_UNTIL] = there.tick + 30 * 60 * 20
	uni.home.paused = false
	there.paused = false
	await qa.wait(1.5)
	main.sim.paused = true
	var net := NetSession.new()
	net.ls = Lockstep.new()
	net.ls.sim = there
	net.list = main.hud._sess.list
	await _desk("players_3_shield_here_war_at_home", net)
	check("peace is offered in it too", _offered, "")
