extends "res://tools/qa/space_flight_qa.gd"
## The seven repairs of the space screens in the running game, pressed with the mouse, a picture of each
## (tools/qa/cloud_space_repairs.sh, three sizes): hint cards, soldiers in the loading screen, Unload all, "Change place"
## for a ship on its way, a ship on a pad away that can fly home, the name window behind a ship's title.
## Flights are cut short (tests/test_space_flights.gd _arrive); space_flight_qa.gd shows them whole.

const Commands = preload("res://sim/commands.gd")
const Fly = preload("res://tests/test_space_flights.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const SpaceUi = preload("res://game/space_ui.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")

## A hint card with these words comes by itself.
func _hint(what: String, words: String) -> void:
	check("the hint: " + what, await qa.until(func(): return main.hud.notice_text.contains(words), 12.0), "'%s'" % main.hud.notice_text)
	await qa.wait(0.5)
	await qa.shot("hint-" + what)

## The sizes run one after another with the same user folder, and a hint is said once ever: each size starts as a new player.
func _forget_hints() -> void:
	var cf := ConfigFile.new()
	if cf.load(main.prefs.path) == OK and cf.has_section("hints"):
		cf.erase_section("hints")
		cf.save(main.prefs.path)
	main.space_ui._hinted.clear()

func _pad_shot(name: String) -> void:
	var row = main.hud_colony.pad_row
	print("FLYQA note %s: '%s' / '%s'" % [name, row.flight_info.text, row.flight_why.text])
	check(name + ": the panel is on the screen", Rect2(Vector2.ZERO, Vector2(root.size)).encloses(QA.rect_of(main.hud_colony.panel)), str(QA.rect_of(main.hud_colony.panel)))
	await qa.shot(name)

## The loading screen with the squads there are now.
func _squads_shot(name: String) -> void:
	await _panel_open()
	if not await _press("FlightLoad"):
		return
	var ls = main.space_ui.load_screen
	await qa.wait(0.4)
	_fits(name, ls, ls.panel)
	await qa.shot(name)
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)

## Turns the real wheel over a small list until this button is wholly inside the list (qa.scroll_into_view only asks the window).
func _wheel_to(list: ScrollContainer, btn: Control) -> bool:
	for i in 20:
		if QA.rect_of(list).grow(1.0).encloses(QA.rect_of(btn)):
			return true
		await qa.wheel(QA.center_of(list), false, 1)
		await qa.frames(3)
	return false

func _soldiers(s) -> void:
	await _squads_shot("load-0-no-squad")
	ShipTest._grow(s, 0, 40)
	var four: int = ShipTest._squad(s, 0, 1, 4, 9000, [0, 1])
	await _squads_shot("load-0-one-squad")
	var nine: int = ShipTest._squad(s, 0, 1, 9, 9000, [0, 1])
	check("setup: squads of 4 and 9", four >= 0 and nine >= 0)
	await _panel_open()
	await _press("FlightLoad")
	var ls = main.space_ui.load_screen
	if not check("Load opens the loading screen", ls.is_open()):
		return
	await qa.shot("load-1-open")
	await _press("CrewPlus")
	await _press("CrewPlus")
	for w in ls.men_rows:
		if int(w.id) == four:
			await qa.scroll_into_view(w.btn)
			await qa.click(w.btn)
			await qa.wait(0.4)
	check("four soldiers go", ls.men_lbl.text == "4 of 12", ls.men_lbl.text)
	_fits("soldiers", ls, ls.panel)
	await qa.shot("load-2-soldiers")
	for n in [9, 3, 9]:
		check("setup: one more squad of %d" % n, ShipTest._squad(s, 0, 1, n, 9000, [0, 1]) >= 0)
	await qa.wait(0.6)
	_fits("many squads", ls, ls.panel)
	await qa.shot("load-2-many-squads")
	check("the wheel over the squads reaches the last one", await _wheel_to(ls.men_scroll, ls.men_rows[4].btn), str(QA.rect_of(ls.men_rows[4].btn)))
	await qa.wait(0.4)
	await qa.shot("load-2-many-squads-end")
	await _press("LoadShip")
	await qa.until(func(): return not _ship().is_empty(), 3.0)
	check("they are aboard", int(_ship().get("soldiers", 0)) == 4 and int(_ship().get("people", 0)) == 2, str(_ship()))
	await qa.wait(0.5)
	if ls.is_open():
		await qa.tap(KEY_ESCAPE)
	await _panel_open()
	check("Unload all shows", qa.node("FlightUnload") != null)
	await _pad_shot("pad-1-loaded")

func _change(to: int) -> void:
	var spot: Vector2i = uni.good_spots(to, 0)[0]
	main.space_ui.send_home(Commands.space_launch(uni.tick, int(pad.id), to, spot.x, spot.y))
	if not check("setup: the ship is on its way", await qa.until(func(): return int(_ship().get("phase", 0)) == 1, 3.0), str(_ship())):
		return
	await qa.wait(4.0)
	main.space_ui.open_map()
	await qa.wait(1.0)
	var sm = main.space_ui.space_map
	check("the button says Change place", _words("ShipDo1") == "Change place", _words("ShipDo1"))
	_fits("space map", sm, sm.panel)
	await qa.shot("map-1-change-place")
	if not await _press("ShipDo1"):
		return
	var pk = main.space_ui.picker
	check("the places come in", await qa.until(func(): return pk.is_open() and not pk.looking(), 20.0))
	await qa.wait(1.0)
	check("the place it has now is picked", pk.spot == spot, "%s %s" % [pk.spot, spot])
	_fits("change place", pk, pk.panel)
	await qa.shot("map-2-places")
	for i in pk.spots.size():
		if pk.spots[i] != spot:
			await _press("Place%d" % (i + 1))
			break
	var want: Vector2i = pk.spot
	await _press("LandHere")
	check("the ship lands there now", want != spot and await qa.until(func(): return _ship().at == want, 3.0), "%s %s" % [want, _ship()])
	await qa.esc_clear()

func _pad_away(to: int, first: int) -> void:
	var s = uni.bodies[to]
	var at := PadTest._spot(s, 9, 9)
	var there := int(PadTest._add(s, "launch_pad", at.x, at.y).id)
	Fly._do(uni, Commands.space_load(0, Fly._rocket(uni), {"hero": true, "people": Fly._people(uni, 1)}))
	Fly._do(uni, Commands.space_launch(0, int(pad.id), to))
	var id: int = uni.fleet.next_id - 1
	Fly._arrive(uni, id)
	if not check("setup: he landed on the pad there", int(uni.fleet.ship(id).get("pad", 0)) == there and uni.where(0) == to, str(uni.fleet.ship(id))):
		return
	main.show_body(to)
	Rig.light(s, false)
	Rig.stand(s, 0, uni.ship(first).at + Vector2i(0, 3))
	await qa.wait(3.0)
	await _hint("ship", SpaceUi.HINTS["space_load"][1])
	Rig.stand(s, 0, at + Vector2i(2, 7))
	await qa.wait(2.0)
	main.select_building(there)
	await qa.wait(0.6)
	check("Load can be pressed on the pad away", qa.node("FlightLoad") != null and not qa.node("FlightLoad").disabled)
	await _pad_shot("pad-2-away")
	Fly._do(uni, Commands.space_load(0, there, {"hero": true}), 0, to)
	await qa.wait(0.6)
	main.select_building(there)
	await qa.wait(0.6)
	check("Launch can be pressed on the pad away", qa.node("FlightLaunch") != null and not qa.node("FlightLaunch").disabled, _words("FlightWhy"))
	await _pad_shot("pad-3-away-ready")
	await _press("FlightUnload")
	check("Unload all lets him off", await qa.until(func(): return uni.where(0) == to, 3.0), str(uni.ship(id)))

func _card(to: int, first: int) -> void:
	main.deselect()
	Rig.stand(uni.bodies[to], 0, uni.ship(first).at + Vector2i(0, 3))
	await qa.wait(2.0)
	main.space_ui.open_ship(first)
	await qa.wait(0.6)
	var card = main.space_ui.card
	if not check("the ship's card is open", card.is_open()):
		return
	await qa.shot("card-1")
	await qa.click(card.title)
	await qa.wait(0.5)
	var w = main.wp_dialog
	if not check("a click on its title opens the name window", w.is_open() and w.edit.text == String(uni.ship(first).name), w.edit.text):
		return
	await qa.wait(1.0)                    # longer than the mouse has to rest before a tip comes up
	var tip := StorageScreen.tooltip_in(root)
	check("no tip lies over the name window", tip == null, "" if tip == null else str(Rect2(tip.position, tip.size)))
	await qa.shot("card-2-name-window")
	await qa.fill(w.edit, "")
	await qa.click(w.save_btn)
	await qa.wait(0.8)
	print("FLYQA note no name typed: '%s'" % main.hud.toast_text())
	await qa.shot("card-3-no-name")
	await qa.click(card.title)
	await qa.wait(0.5)
	await qa.fill(w.edit, "Star Hopper")
	await qa.click(w.save_btn)
	check("the ship has its new name", await qa.until(func(): return uni.ship(first).name == "Star Hopper" and card.title.text == "Star Hopper", 3.0), str(uni.ship(first).name))
	await qa.wait(0.5)
	await qa.shot("card-4-named")

## My hero is away and another rocket is ready at home: the loading screen says why he can't go and what to do.
func _refusal() -> void:
	main.show_body(0)
	await qa.wait(2.0)
	Fly._rocket(uni)
	await _panel_open()
	await _pad_shot("pad-4-hero-away")
	await _press("FlightLoad")
	var ls = main.space_ui.load_screen
	_fits("hero away", ls, ls.panel)
	await qa.shot("load-3-hero-away")
	await qa.esc_clear()

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	uni = main.uni
	_forget_hints()
	var s = main.sim
	if s.colony != null:
		s.colony.tech.done["rocketry"] = true
		await _hint("pad", SpaceUi.HINTS["space_pad"][1])
	if not _town(s):
		_end()
		return
	_light(s, false)
	main._set_zoom(1.0)
	s.paused = false
	await qa.wait(1.5)
	var to: int = uni.target()
	await _soldiers(s)
	if not _ship().is_empty():
		var id := int(_ship().id)
		await _change(to)
		if int(_ship().phase) == 1:
			Fly._arrive(uni, id)
			await qa.wait(1.0)
			if check("setup: the first ship landed", uni.bodies.has(to) and not uni.ship(id).is_empty() and int(uni.ship(id).phase) == 0, str(uni.ship(id))):
				await _pad_away(to, id)
				await _card(to, id)
				await _refusal()
	_end()
