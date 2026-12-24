extends "res://tools/qa/space_flight_qa.gd"
## Six small faults of the space build, a picture of each place (tools/qa/cloud_space_left.sh, three sizes, once as the game
## is and once with the six repairs cut out): the ship whose pad is lost, the question before my last ship leaves me behind,
## what a base pack is short of, the pad panel and the pack bar, news and the loading screen, the hint and the pad panel.
## Flights are cut short (tests/test_space_flights.gd _arrive).

const Commands = preload("res://sim/commands.gd")
const Fly = preload("res://tests/test_space_flights.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")
const SpaceUi = preload("res://game/space_ui.gd")
const NEWS := "Population 50: the colony is growing"

## `a` is not up, or lies beside `b`.
func _apart(what: String, a: Control, b: Control) -> void:
	check(what, not a.is_visible_in_tree() or not QA.rect_of(a).intersects(QA.rect_of(b)), "%s %s" % [QA.rect_of(a), QA.rect_of(b)])

func _on_screen(what: String, c: Control) -> void:
	check(what + " is on the screen", Rect2(Vector2.ZERO, Vector2(root.size)).encloses(QA.rect_of(c)), "%s in %s" % [QA.rect_of(c), root.size])

func _pad_side(s) -> void:
	await _panel_open()
	var hc = main.hud_colony
	check("setup: the pad's panel and the pack bar show", hc.panel.is_visible_in_tree() and hc.pack_box.is_visible_in_tree())
	_on_screen("the pad's panel", hc.panel)
	_apart("the hint card is not over the pad's panel", main.hud.notice_box, hc.panel)
	_apart("the pad's panel is not over the pack bar", hc.panel, hc.pack_box)
	await qa.shot("4-6-pad-panel")
	if not await _press("FlightLoad"):
		return
	var ls = main.space_ui.load_screen
	main.hud.news(NEWS)
	await qa.wait(1.0)
	check("setup: the loading screen is open", ls.is_open())
	_apart("no news over the loading screen", main.hud.toast_box, ls.panel)
	await qa.shot("5-news-loading-screen")
	for r in LoadScreen.FOODS:
		s.colony.stock[r] = 0
	s.colony.stock[Defs.Res.BREAD] = 40
	s.colony.stock[Defs.Res.LOGS] = 10
	await _press("PackBase")
	check("it says what is short", ls.short_lbl.is_visible_in_tree() and ls.short_lbl.text.contains("Food: 40 of 100"), "'%s'" % ls.short_lbl.text)
	print("FLYQA note the loading screen: %s in %s" % [QA.rect_of(ls.panel), root.size])
	_on_screen("the loading screen", ls.panel)
	await qa.shot("3a-load-top")
	var page = ls.get("page")                # a phone's; the game before the repair has none
	if page != null and page.visible:
		page.ensure_control_visible(ls.short_lbl)
		await qa.wait(0.3)
	_fits("short", ls, ls.panel)
	await qa.shot("3-pack-short")
	if page != null and page.visible:
		page.scroll_vertical = 100000
		await qa.wait(0.3)
		await qa.shot("3b-load-end")
	await qa.esc_clear()
	# The panel at its tallest: a loaded ship with a place to land.
	var home := int(pad.id)
	var to: int = uni.target()
	Fly._do(uni, Commands.space_load(0, home, {"people": Fly._people(uni, 3), "goods": [[Defs.Res.STONE, 40]]}))
	main.space_ui.picks[main.space_ui._key(home)] = {"to": to, "spot": uni.good_spots(to, 0)[0], "line": "Open ground."}
	await _panel_open()
	await qa.wait(0.6)
	check("setup: the panel names the place", _words("FlightInfo").contains("Landing on"), _words("FlightInfo"))
	_apart("the pad's panel with a loaded ship is not over the pack bar", hc.panel, hc.pack_box)
	await qa.shot("4-pad-panel-loaded")
	main.deselect()

## Only the loading screen, with the same numbers every time: its panel is saved alone too (panel-*.png), so two builds can
## be compared byte for byte.
func _load_only(s) -> void:
	s.paused = true
	var under := CanvasLayer.new()           # one flat colour below the screen (layer 8): the world shows through the corners
	under.layer = 7                          # of the panel, and no two games draw the same moment of it
	var flat := ColorRect.new()
	flat.color = Color(0.2, 0.3, 0.2)
	flat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flat.set_anchors_preset(Control.PRESET_FULL_RECT)
	under.add_child(flat)
	main.add_child(under)
	ShipTest._grow(s, 0, 30)
	var four: int = ShipTest._squad(s, 0, 1, 4, 700, [0, 1])
	var nine: int = ShipTest._squad(s, 0, 1, 9, 700, [0, 1])
	check("setup: two squads", four >= 0 and nine >= 0)
	for r in s.colony.stock.size():
		s.colony.stock[r] = 0 if r in LoadScreen.FOODS else 1200 + 37 * r
	s.colony.stock[Defs.Res.BREAD] = 40
	var ls = main.space_ui.load_screen
	ls.open(uni, s, main.me, int(pad.id), uni.target())
	await qa.wait(1.5)
	await _alone(ls, "1-open")
	await _press("PackBase")
	for w in ls.men_rows:
		if int(w.id) == four:
			w.btn.pressed.emit()
	ls.pack_base()
	root.warp_mouse(Vector2(2, 2))
	await qa.wait(1.5)
	print("FLYQA note the loading screen: %s in %s" % [QA.rect_of(ls.panel), root.size])
	await _alone(ls, "2-packed")
	var page = ls.get("page")                # the game before the repair has none
	if page != null and page.visible:
		page.scroll_vertical = int(page.get_v_scroll_bar().max_value / 2.0 - page.size.y / 2.0)
		await qa.wait(0.5)
		await _alone(ls, "3-middle")
		page.scroll_vertical = 100000
		await qa.wait(0.5)
		await _alone(ls, "4-end")
		page.scroll_vertical = 0
	_fits("loading", ls, ls.panel)

func _alone(ls, name: String) -> void:
	await qa.shot("load-" + name)
	await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	var r := Rect2i(QA.rect_of(ls.panel)).intersection(Rect2i(Vector2i.ZERO, im.get_size()))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			im.get_region(r).save_png(a.substr(6) + "/panel-%s.png" % name)

func _away_side() -> void:
	var to: int = uni.target()
	var home := int(pad.id)
	Fly._do(uni, Commands.space_load(0, home, {"people": Fly._people(uni, 3)}))
	var at: Vector2i = uni.good_spots(to, 0)[0]
	Fly._do(uni, Commands.space_launch(0, home, to, at.x, at.y))
	var first: int = uni.fleet.next_id - 1
	Fly._arrive(uni, first)
	var s = uni.bodies[to]
	var c = s.player(0).colony
	var free := PadTest._spot(s, 9, 9)
	var there := int(PadTest._add(s, "launch_pad", free.x, free.y).id)
	Fly._do(uni, Commands.space_load(0, Fly._rocket(uni), {"hero": true}))
	Fly._do(uni, Commands.space_launch(0, home, to))
	var id: int = uni.fleet.next_id - 1
	Fly._arrive(uni, id)
	if not check("setup: he landed on the pad there", int(uni.fleet.ship(id).get("pad", 0)) == there and uni.where(0) == to, str(uni.fleet.ship(id))):
		return
	# The first ship goes home again, beside the pad there: his own is the only one left, and the pad at home is free for it.
	# At home a ship beside the pad has no fuel to fly on: once empty it is taken apart (flights.gd _used_up), so it is gone.
	Fly._do(uni, Commands.space_load(0, -first, {"people": [int(c.agents[0].id)]}), 0, to)
	var beside: Vector2i = uni.good_spots(0, 0)[-1]
	Fly._do(uni, Commands.space_launch(0, -first, 0, beside.x, beside.y), 0, to)
	Fly._arrive(uni, first)
	var free_pad := Manifest.pad_at(uni.home, 0)
	check("setup: the first ship came home and was taken apart, the pad there is free", free_pad.x >= 0 and free_pad != beside and uni.ship(first).is_empty(), "%s %s %s" % [free_pad, beside, uni.ship(first)])
	main.show_body(to)
	Rig.light(s, false)
	await qa.wait(3.0)
	await _question(id, to, there)
	Fly._do(uni, Commands.space_load(0, there, {"hero": true}), 0, to)
	c.deconstruct(there)
	await qa.wait(2.0)
	var r: Dictionary = uni.ship(id)
	if check("the pad is gone, the ship has its fuel and him", c.building(there) == null and not r.is_empty() and bool(r.fuel) and int(r.pad) < 0 and uni.where(0) == -id, str(r)):
		main.space_ui.open_ship(id)
		await qa.wait(0.6)
		var card = main.space_ui.card
		check("the ship can fly him home", card.is_open() and not card.row.launch_btn.disabled, "'%s'" % card.row.flight_why.text)
	await qa.shot("1-pad-lost")

func _question(id: int, to: int, there: int) -> void:
	var c = uni.bodies[to].player(0).colony
	Fly._do(uni, Commands.space_load(0, there, {"people": [int(c.agents[0].id)]}), 0, to)
	await qa.wait(0.5)
	check("setup: he stands there, a settler is aboard", uni.where(0) == to and int(uni.ship(id).people) == 1, str(uni.ship(id)))
	main.select_building(there)
	await qa.wait(0.6)
	var ship: Dictionary = uni.fleet.ship(id).duplicate(true)
	var rocket: Dictionary = c.building(there).rk.duplicate(true)
	if not await _press("FlightLaunch"):
		return
	await qa.wait(0.8)
	var ask = main.mp_confirm
	check("it asks before it leaves him there", ask.is_open() and ask.title_label.text == SpaceUi.STAY % uni.body_name(to) and int(uni.ship(id).phase) == 0, "'%s' %s" % [ask.title_label.text, uni.ship(id)])
	await qa.shot("2-question")
	if ask.is_open():
		for x: Control in [ask.title_label, ask.body_label, ask.yes_btn, ask.no_btn]:
			_on_screen("'%s'" % x.text, x)
		await qa.click(ask.no_btn)
		await qa.wait(0.5)
		check("Not now keeps it here", not ask.is_open() and int(uni.ship(id).phase) == 0, str(uni.ship(id)))
	else:                                    # the game without the question: it left. Back to the moment before, for the next picture
		var row: Dictionary = uni.fleet.ship(id)     # once: an emptied row has no id to be found by
		row.clear()
		row.merge(ship)
		c.building(there)["rk"] = rocket
	main.deselect()

func _run() -> void:
	await qa.frames(10)
	if not check("game running", await qa.until(func(): return main.sim != null and main.hud_colony != null and main.space_ui != null, 30.0)):
		_end()
		return
	await qa.wait(2.0)
	print("FLYQA note window %s" % root.size)
	uni = main.uni
	var cf := ConfigFile.new()               # the sizes share a user folder, and a hint is said once ever
	if cf.load(main.prefs.path) == OK and cf.has_section("hints"):
		cf.erase_section("hints")
		cf.save(main.prefs.path)
	main.space_ui._hinted.clear()
	var s = main.sim
	s.colony.tech.done["rocketry"] = true
	check("setup: the hint about Rocketry comes", await qa.until(func(): return main.hud.notice_text.contains(SpaceUi.HINTS["space_pad"][1]), 12.0), "'%s'" % main.hud.notice_text)
	if _town(s):
		_light(s, false)
		main._set_zoom(1.0)
		s.paused = false
		if OS.get_cmdline_user_args().has("--load-only"):
			await _load_only(s)
		else:
			await _pad_side(s)
			await _away_side()
	_end()
