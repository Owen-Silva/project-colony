extends "res://tools/qa/civdesk_qa.gd"
## Lane qa-rows: pictures of the screens it changed, in the running game, at a computer's size and at a phone's (393x852,
## 320x568), driven with real clicks. World, clicks and checks are civdesk_qa.gd's; "LETTERSQA ..." lines and summary.
## Staged, said here: the count of cut stone, the soldiers, the house's level and the words of the army card.
## Cloud: tools/qa/cloud_qarows_shots.sh.

const LV = preload("res://tests/test_levels_sim.gd")
const Hooks = preload("res://tests/test_army_colony_hooks.gd")
const GameThemeQ = preload("res://ui/game_theme.gd")
const PAPERS := 5

func shot(name: String) -> String:
	await _frames(3)
	var p := out.path_join("qarows_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	nshot += 1
	return p

func narrow() -> bool:
	return view().size.x < 500.0

func page(name: String) -> void:
	await create_timer(0.7).timeout
	await _frames(4)
	await desk_fits(name, not narrow())
	await shot(name)

func hover(c: Control) -> void:
	var at: Vector2 = c.get_global_transform_with_canvas() * (c.size * 0.5)
	main.mouse_override = at
	for d in [Vector2(2, 0), Vector2.ZERO]:
		var mv := InputEventMouseMotion.new()
		mv.position = at + d
		mv.global_position = at + d
		root.push_input(mv, true)
		await process_frame
	await create_timer(1.2).timeout

## Take the mouse off again: its note would stand in every later picture.
func unhover() -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = Vector2(4, 4)
	mv.global_position = Vector2(4, 4)
	root.push_input(mv, true)
	main.mouse_override = Vector2(4, 4)
	await create_timer(0.5).timeout

func _hud() -> void:
	var c = s.players[0].colony
	c.produced[R.CUT_STONE] = 70
	c.mil = Hooks._mil(5)
	await settle()
	var hc = main.hud_colony
	var chip: Control = hc._res_chips[R.STONE]
	info("stone tip '%s' chip shown %s" % [chip.tooltip_text, chip.is_visible_in_tree()])
	ok("stone_tip", chip.tooltip_text.contains("The mason has turned 140 stone into 70 cut stone."), chip.tooltip_text)
	if hc._tick_row.is_visible_in_tree():       # a click on the bar opens the list of every good: the stone count is in it
		hc.toggle_grid(true)
		await settle()
	if ok("stone_count_shown", chip.is_visible_in_tree(), "hidden"):
		await hover(chip)
		await shot("stone_hover")
		await unhover()
	hc.toggle_grid(false)
	if hc._tick_row.is_visible_in_tree():       # out of stone: the red 0 on the bar says it too
		var had := int(c.stock[R.STONE])
		c.stock[R.STONE] = 0
		await create_timer(hc.TICK_POLL_MS / 1000.0).timeout     # the bar re-reads the stock only this often, settle() alone is shorter
		await settle()
		ok("red_zero_tip", String(hc._tick_row.tooltip_text).contains("The mason has turned 140 stone"), hc._tick_row.tooltip_text)
		await hover(hc._tick_row)
		await shot("stone_out")
		await unhover()
		c.stock[R.STONE] = had
	s.day_time = Defs.NIGHT_START + 10
	c.night_call = true
	for a in c.agents:
		a.inside = true
	await settle()
	info("sheltered '%s'" % main.hud_survival._shelter_raw)
	ok("sheltered", String(main.hud_survival._shelter_raw).begins_with("Sheltered %d/%d" % [c.agents.size(), c.agents.size()]), main.hud_survival._shelter_raw)
	await shot("sheltered")
	var box = main.hud.army_banner
	if ok("army_box", box != null, "missing"):
		box.set_process(false)
		for w in [["landed", "has landed 217 tiles away"], ["here", "is here"]]:
			for x in box.col.get_children():
				box.col.remove_child(x)
				x.queue_free()
			box._row(s, 0, int(s.civs.civ_ids()[0]), "Kaekhe's army %s: 11 soldiers" % w[1])
			main.hud.place_banner(box)
			await _frames(3)
			main.hud.place_banner(box)
			var r: Rect2 = box.get_global_rect()
			ok("army_%s_on_screen" % w[0], view().grow(0.5).encloses(r), "%s in %s" % [r, view()])
			var goals: Rect2 = main.hud._goal_cards_rect()
			ok("army_%s_off_goals" % w[0], view().size.x < 1280 or not r.intersects(goals), "%s over the goal cards %s" % [r, goals])
			await shot("army_%s" % w[0])
		box.visible = false
	c.mil = null
	s.day_time = Defs.NIGHT_START / 2

func _house() -> void:
	var c = s.players[0].colony
	var b = null
	for ox in range(8, 40, 4):
		b = LV._built(c, h0, "house", ox, 0)
		if b != null:
			break
	if not ok("house", b != null, "no room for a house"):
		return
	b.lv = 5
	main.select_building(int(b.id))
	await settle()
	var lp = main.hud_colony.levels
	info("levels '%s'" % [String(lp.info.text).replace("\n", " / ")])
	await shot("level_top")
	main.deselect()

func _run() -> void:
	await _frames(30)
	build_world()
	TL._war(s, Defs.Difficulty.CHILL)
	give(0, R.LOGS, 60)
	give(1, R.STONE, 60)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	main.playing = true
	s.paused = true
	lui = NoHud.new()
	await settle()
	run_ticks(30)
	await settle()
	info("window %s scale %d" % [view().size, GameThemeQ.ui_scale])
	await _hud()
	await _house()
	# the civilizations' page
	await key(KEY_L)
	if not ok("l_opens", main.civ_desk != null and main.civ_desk.is_open(), "L did not open the desk"):
		_sum()
		return
	desk = main.civ_desk
	await page("nobody")
	await key(KEY_L)
	var ids: Array = s.civs.civ_ids()
	for i in ids:
		s.players[0].trade.meet(s, i, "test")
		stand(i, 20)
	var a: int = ids[0]
	var hour := DAY / 24
	for i in PAPERS:                    # earlier offers, some answered, all of them on the game's clock
		var ts: Array = [Diplo._read_term({"k": "trade", "s": i % 2, "n": 10}), Diplo._read_term({"k": "map", "s": 1 - i % 2, "n": 1})]
		s.diplo._write(a, 0, 1, "declined" if i < PAPERS - 1 else "offered", s.tick - (PAPERS - i) * 5 * hour, s.tick + 3 * DAY, ts, 15, 0, "", {})
	s.diplo._after(s, s.tick)
	await key(KEY_L)
	await hit("row_a", desk.civs.rows.get(a))
	await page("civ_list")
	var sc: ScrollContainer = desk.civs.list.get_parent()
	if narrow():
		sc = desk.phone.scroll
	for at in [40, 90]:
		sc.scroll_vertical = at * int(GameThemeQ.ui_scale)
		await page("civ_list_%d" % at)
	await reveal(desk.civs.rows.get(ids[1]))
	await hit("row_b", desk.civs.rows.get(ids[1]))      # `a` has an offer open: no second one goes to it
	await create_timer(0.7).timeout
	await reveal(n("OfferAgreement"))
	await hit("offer", n("OfferAgreement"))
	ok("form_open", n("SendAgreement") != null and n("SendAgreement").is_visible_in_tree(), "the agreement form is not open")
	await hit("add", n("AddTerm"))
	await pick(n("Kind", _row_i(1)), Diplo.MAP)
	await page("civ_form")
	await reveal(n("SendAgreement"))
	await page("civ_form_end")
	await hit("form_back", n("CivFormBack"))
	await key(KEY_L)
	# with other players: their page, the deal form, the letters
	var sess := FakeSession.new()
	for i in 3:
		sess.list.append(_p(i, NAMES[i], true, i == 0))
	main.hud.bind_session(sess)
	if main.letters_ui == null:
		main.letters_ui = LettersUI.new()
		main.add_child(main.letters_ui)
	lui = main.letters_ui
	lui.attach(main, sess)
	desk = lui.desk
	await settle()
	lui.open_deals(1)
	await wait_way()
	ok("desk_opens", desk.is_open(), "the players' desk did not open")
	await page("players")
	await hit("offer_deal", n("OfferDeal"))
	await pick(n("GivePick"), Commands.GIFTABLE.find("logs") + 1)
	await pick(n("WantPick"), Commands.GIFTABLE.find("stone") + 1)
	await wait_way()
	await page("deal_form")
	await reveal(n("SendOffer"))
	await page("deal_form_end")
	await hit("send", n("SendOffer"))
	run_ticks(2)
	await wait_way()
	await page("deal_sent")
	desk.show_tab("letters")
	await page("letters")
	desk.show_tab("civs")
	await page("mp_civs")
	_sum()
