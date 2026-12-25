extends "res://tools/qa/space_small2_shots.gd"
## Lane space-small-3: pictures of four small repairs. The hint card beside PAUSED, the flat Close and tabs of Diplomacy, a
## ship's card and a building's panel under Letters and the players badge, and a question without the tooltip of its button.
##   Godot --path . --resolution 393x852 -s tools/qa/space_small3_shots.gd --no-title -- --out=shots
## Prints "ORBSCR ..." lines as the scripts it stands on. Runs in the cloud: tools/qa/cloud_space_small3_shots.sh.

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
	await _hint_card("hint_1_alone")
	if await _first_town():
		await _players()                                 # from here on the world is shared
		await _head()
		await _hint_card("hint_2_shared")
		main.select_building(int(pad.id))
		await qa.wait(1.0)
		check("the pad's panel is open", main.hud_colony.panel.is_visible_in_tree())
		_corner("the pad", main.hud_colony.panel)
		await qa.shot("corner_1_pad")
		main.deselect()
		await qa.wait(0.6)
		_corner("shut", null)
		await qa.shot("corner_0_shut")
		if await _there():
			await _ship()
	_end()

## The badges that are up; none of them lies on `card` (null = none is open), and Letters and the players badge lie on nothing else.
func _corner(what: String, card: Control) -> void:
	var r: Rect2 = QA.rect_of(card) if card != null else Rect2()
	var others: Array = [main.hud_colony.top_rect(), main.hud_survival.card_rect(), main.hud_colony.menu_bar_rect(), main.hud._goal_cards_rect(),
		QA.rect_of(main.hud.status_label)] + main.hud_colony.bottom_rects() + ([QA.rect_of(main.minimap)] if main.minimap.is_visible_in_tree() else [])
	for b: Control in [main.hud.letters_button, main.hud.players_chip, main.hud.status_label]:
		var up: bool = b != null and b.is_visible_in_tree()
		if check("%s: a badge is up" % what, up, "" if b == null else b.name):
			var br: Rect2 = QA.rect_of(b)
			check("%s: %s is off the card" % [what, b.name], not br.intersects(r), "%s %s" % [br, r])
			if b != main.hud.status_label:
				var on: Array = others.filter(func(o): return o.has_area() and o.intersects(br))
				check("%s: %s is off all other cards" % [what, b.name], on.is_empty(), "%s on %s" % [br, on])
			check("%s: %s is on the screen" % [what, b.name], Rect2(Vector2.ZERO, Vector2(root.size)).encloses(br), str(br))

func _hint_card(name: String) -> void:
	main.sim.paused = true
	main.hud.notice(SpaceUi.HINTS["space_load"][0], SpaceUi.HINTS["space_load"][1], Color(0, 0, 0, 0), 60000)
	var box: Control = main.hud.notice_box       # (the first notice makes it)
	await qa.wait(0.8)
	var line: Label = main.hud.status_label
	check("%s: the card is up" % name, box.is_visible_in_tree())
	check("%s: it says PAUSED" % name, line.is_visible_in_tree() and line.text.begins_with("PAUSED"), line.text)
	check("%s: the card is off it" % name, not QA.rect_of(box).intersects(QA.rect_of(line)), "%s %s" % [QA.rect_of(box), QA.rect_of(line)])
	await qa.shot(name)
	main.hud.notice("", "", Color(0, 0, 0, 0), 1)
	await qa.wait(0.4)

func _head() -> void:
	var desk = main.letters_ui.desk
	main.letters_ui.open_deals(1)
	await qa.wait(0.8)
	if check("Diplomacy is open", desk.is_open()):
		for b: Button in [desk.tab_players, desk.tab_letters, desk.tab_civs]:
			if b.is_visible_in_tree():
				check("tab '%s' is flat" % b.text, b.size.y <= b.get_combined_minimum_size().y + 1.0 and b.size.y < b.size.x, str(b.size))
		var sb: StyleBox = desk.close_btn.get_theme_stylebox(&"normal")
		var high: float = desk.close_btn.size.y + sb.expand_margin_top + sb.expand_margin_bottom
		check("Close is drawn flat", high < desk.close_btn.size.x, "%s high, its place %s" % [high, desk.close_btn.size])
		await qa.shot("diplomacy")
	desk.close()
	await qa.wait(0.4)

func _tips() -> Array:
	return root.find_children("*", "PopupPanel", true, false).filter(func(p): return p.visible and p.theme_type_variation == &"TooltipPanel")

func _ship() -> void:
	for r: Dictionary in uni.fleet.rows:                 # only the ship I came with can fly
		if int(r.id) != _id:
			r.erase("fuel")
	uni.fleet.ship(_id)["fuel"] = 1
	var ask = main.mp_confirm
	for fast in [false, true]:
		ui.open_ship(_id)
		await qa.wait(1.0)
		var way := "fast" if fast else "slow"
		check("the ship's card is up", ui.card.is_visible_in_tree())
		_corner("the ship", ui.card)
		if not fast:
			await qa.shot("corner_2_ship")
		var b = qa.node("FlightUp")
		if not check("Go up is there", b != null and not b.disabled, "" if b == null else b.tooltip_text):
			return
		await qa.scroll_into_view(b)
		if not fast:                                     # the tip is up before the press
			await qa.point(QA.rect_of(b).get_center() - Vector2(3, 0))
			await qa.point(QA.rect_of(b).get_center())
			await qa.wait(1.5)
			check("the button's tooltip is up first", not _tips().is_empty())
			await qa.shot("tip_0_before")
		await qa.click(b)
		await qa.wait(1.8)
		check("%s: it asks" % way, ask.is_open() and ask.title_label.text == SpaceUi.STAY % uni.body_name(to), ask.title_label.text)
		check("%s: no tooltip while it asks" % way, _tips().is_empty(), str(_tips().map(func(p): return Rect2(p.position, p.size))))
		await qa.shot("tip_1_" + way)
		await qa.click(ask.no_btn)
		await qa.wait(0.6)
	ui.open_ship(_id)
	await qa.wait(0.6)
	await qa.click(ui.card.close_btn)
	await qa.wait(0.4)
	check("the X closes the card", not ui.card.is_visible_in_tree())
