extends "res://tools/qa/civdesk_qa.gd"
## Lane small-6: pictures of the running game (main.tscn) at one window size, one part per run (--part=):
##   desk  the Diplomacy desk with the card "Kaekhe's army has landed ..." up: desk shut, open, with news too, shut again
##   army  the army desk's Squads tab with the arrows that pick a class, before and after a press
##   news  Economy > Policy: Auto pressed with the mouse, then the News page
## Staged, said here: the words of the army's card. "S6 ..." lines tell the places; "LETTERSQA SUMMARY" ends a run.
## Cloud: tools/qa/cloud_small6_shots.sh (it also runs the same script on the tree of before the repairs).

const AScr = preload("res://tests/test_army_screen.gd")
const Town = preload("res://tests/test_crew_wage.gd")
const UL = preload("res://tests/test_ui_left.gd")
const Theme6 = preload("res://ui/game_theme.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")

func shot(name: String) -> String:
	await _frames(3)
	var p := out.path_join("small6_%s_%s.png" % [name, tag])
	root.get_texture().get_image().save_png(p)
	nshot += 1
	return p

func say(what: String) -> void:
	print("S6 %s %s" % [tag, what])

func _start(sim) -> void:
	s = sim
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	main.mouse_override = Vector2(4, 4)
	main.playing = true
	s.paused = true
	lui = NoHud.new()
	await settle()

func _run() -> void:
	await _frames(30)
	var part := "desk"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.substr(7)
	match part:
		"desk":
			await _desk()
		"army":
			await _army()
		"news":
			await _news()
	print("S6 DONE %s %s shots=%d" % [tag, part, nshot])
	_sum()

func _rect(c: Control) -> Rect2:
	return c.get_global_rect()

func _desk() -> void:
	build_world()
	TL._war(s, Defs.Difficulty.CHILL)
	await _start(s)
	for i in s.civs.civ_ids():
		s.players[0].trade.meet(s, i, "test")
	var box = main.hud.army_banner
	box.set_process(false)
	for x in box.col.get_children():
		box.col.remove_child(x)
		x.queue_free()
	box._row(s, 0, int(s.civs.civ_ids()[0]), "Kaekhe's army has landed 217 tiles away: 11 soldiers")
	process_frame.connect(func(): main.hud.place_banner(box))
	await settle()
	var b: Button = box.find_child("Show", true, false)
	var pressed := [0]
	b.pressed.connect(func(): pressed[0] += 1)
	var own := _rect(box)
	await shot("desk_0_shut")
	await key(KEY_L)
	await settle()
	desk = main.civ_desk
	if not ok("desk_open", desk != null and desk.is_open(), "L did not open the desk"):
		return
	for step: String in ["1_open", "2_news", "3_news_gone"]:
		if step == "2_news":
			main.hud.toast(UL.LONG, [], 600000)
		elif step == "3_news_gone":
			main.hud.drop_toast(UL.LONG)
		await create_timer(0.8).timeout
		await settle()
		var r := _rect(box)
		var pr := _rect(desk.panel)
		say("desk %s: card %s own place %s desk %s news %s" % [step, r, own, pr, _rect(main.hud.toast_box) if main.hud.toast_box.is_visible_in_tree() else "none"])
		ok("card_on_screen_%s" % step, box.visible and view().grow(0.5).encloses(r), "%s in %s" % [r, view()])
		ok("card_not_behind_%s" % step, not r.intersects(pr) or main.hud._layer_of(box) > main.hud._layer_of(desk.panel), "card %s, desk %s" % [r, pr])
		var under := []
		for w: Array in UL._words(desk.panel):
			if r.intersects(w[1]):
				under.append(w[0])
		ok("card_covers_no_words_%s" % step, under.is_empty(), str(under))
		await shot("desk_%s" % step)
		var was: int = pressed[0]
		await _press(b)
		ok("show_pressed_%s" % step, pressed[0] == was + 1, "a real click on Show did not arrive")
	if desk.is_open():
		await key(KEY_L)
	await settle()
	say("desk shut again: card %s, before %s" % [_rect(box), own])
	ok("card_back", _rect(box) == own, "%s, was %s" % [_rect(box), own])
	await shot("desk_4_shut_again")

## A click as the mouse makes it, at the middle of `c`.
func _press(c: Control) -> void:
	var at: Vector2 = c.get_global_transform_with_canvas() * (c.size * 0.5)
	preload("res://tests/clicks_rig.gd").click_at(root, at)
	await _frames(3)

func _army() -> void:
	await _start(AScr._with_squad(6161)[0])
	var scr = main.army_screen
	scr.open(s)
	scr.show_tab(1)
	await create_timer(0.8).timeout
	await settle()
	for step in 2:
		var row: Control = AScr._find(scr, "PickPrev").get_parent()
		if row.name != "PickRow":
			row = AScr._find(scr, "PickRow")
		var parts := []
		for c in row.find_children("*", "Control", true, false):
			if (c is Label or c is BaseButton) and c.is_visible_in_tree():
				parts.append("%s %s" % [c.name if not String(c.name).begins_with("@") else c.text, _rect(c)])
				ok("in_list_%d_%s" % [step, c.name], _rect(c).position.x >= _rect(scr.scroll).position.x and _rect(c).end.x <= _rect(scr.scroll).end.x + 0.5, "%s in %s" % [_rect(c), _rect(scr.scroll)])
		say("army row %d: %s" % [step, "; ".join(parts)])
		var prev := _rect(AScr._find(scr, "PickPrev"))
		var next := _rect(AScr._find(scr, "PickNext"))
		if view().size.y < 720.0 or narrow6():
			var tap := float(Theme6.px(20))
			ok("arrows_a_finger_wide_%d" % step, minf(prev.size.x, next.size.x) >= tap and minf(prev.size.y, next.size.y) >= tap, "%s %s, a finger is %d" % [prev.size, next.size, tap])
		scr.scroll.ensure_control_visible(AScr._find(scr, "PickPrev"))
		await _frames(3)
		await shot("army_%d" % step)
		var was: String = AScr._find(scr, "PickName").text
		await _press(AScr._find(scr, "PickNext"))
		await settle()
		ok("next_class_%d" % step, AScr._find(scr, "PickName").text != was, "still %s" % was)

func narrow6() -> bool:
	return view().size.x < 480.0

func _news() -> void:
	await _start(Town._town(43, true))
	var gov = s.colony.econ.gov
	s.enqueue(CE.set_reserve(s.tick, "planks", 333))
	s.step()
	s.colony.econ._snap_dirty = true
	main.open_econ()
	var scr = main.econ_screen
	scr.show_page("levers")
	await create_timer(0.6).timeout
	var pg = scr.pages.levers
	(pg.pick_buttons[DE.good("planks")] as Button).pressed.emit()
	await create_timer(0.6).timeout
	await reveal(pg.auto_res)
	ok("auto_shows", pg.auto_res.is_visible_in_tree(), "no Auto button")
	await _press(pg.auto_res)
	s.step()
	s.step()
	s.colony.econ._snap_dirty = true
	scr.show_page("news")
	await create_timer(1.2).timeout
	await settle()
	var told := []
	for row in scr.pages.news.list.get_children():
		if not String(row.tooltip_text).begins_with("The state "):
			continue
		var said := []                       # a table row on a desktop, a small card on a phone: its words in order
		for l: Label in row.find_children("*", "Label", true, false):
			if l.is_visible_in_tree() and l.text != "":
				said.append(l.text)
		told.append(said)
	say("news: %s" % str(told.slice(0, 2)))
	ok("news_true", not told.is_empty() and told[0].has("The state is back to keeping what its rules ask for: %d planks." % gov.reserve[Defs.Res.PLANKS]) and not str(told[0]).contains("your decision"), str(told.slice(0, 1)))
	await shot("news")
