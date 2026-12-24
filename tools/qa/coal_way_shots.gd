extends SceneTree
## Lanes coal-way and ore-way: the warnings, the generator without coal, the smelter without iron ore and the used-up mines in the real game (main.tscn, a town with
## citizens), at one window size. Ends with "CW DONE <WxH> shots=N". Run: tools/qa/cloud_coal_way_shots.sh
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const T = preload("res://tests/test_coal_way.gd")
const TW = preload("res://tests/test_words_1222.gd")

var out := "shots"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	_run.call_deferred()

func _run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	var qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	for i in 1500:
		main.sim.step()
	main.sim.paused = true
	main.cit_ui.sync()
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	var s = main.sim
	var c = s.colony
	c.tech.done["mining"] = true
	var rows: Array = T._coal(c, Defs.COLONY_RADIUS).filter(func(d): return T._spot(c, d) != T.NONE)
	var p := T._spot(c, rows[0])
	var mine: int = c.place("mine", p.x, p.y)
	c.debug_complete(mine)
	for d in rows:
		T._leave(c, d, 0)
	T._leave(c, rows[0], 520)
	T._show(s, c.OUT_R)
	var gen: int = TW._site(c, "coal_generator", 6).id
	c.debug_complete(gen)
	await qa.point(Vector2(4, size.y - 4))              # no citizen's card under the cursor
	await qa.wait(8.0)                               # the notes of the first day are gone
	main.hud.clear_news()
	c._way_start(Defs.Res.COAL, {})
	var n := 0
	while n < 9000 and T._count(s, T.LOW) == 0 and T._note(c).has("look"):
		s.step()
		n += 1
	print("CW WARN ticks=%d %s | %s" % [n, T._said(s), T._note(c)])
	var told: bool = await qa.until(func(): return main.hud.toast_text().contains("running low"), 20.0)
	print("CW TOLD %s '%s'" % [told, main.hud.toast_text()])
	await qa.wait(0.4)
	await qa.shot("1_warning")
	await qa.wait(6.0)
	TW._set_town(c, Defs.Res.COAL, 0)
	main.select_building(gen)
	print("CW CARD %s" % [T.CH.s3_lines(s, c.building(gen), Defs.bdef("coal_generator"))])
	await qa.wait(0.6)
	_first(main, "No coal in the store.")
	await qa.shot("2_generator")
	T._leave(c, rows[0], 0)
	await _mine_card(main, qa, mine, "3_mine")
	main.deselect()
	# iron ore: the same warning, the smelter that stands still, the empty mine
	rows = T._coal(c, Defs.COLONY_RADIUS, Defs.Deposit.IRON).filter(func(d): return T._spot(c, d) != T.NONE)
	p = T._spot(c, rows[0])
	mine = c.place("mine", p.x, p.y)
	c.debug_complete(mine)
	for d in rows:
		T._leave(c, d, 0)
	T._leave(c, rows[0], 150)
	var smelter: int = TW._site(c, "smelter", 10).id
	c.debug_complete(smelter)
	await qa.wait(8.0)
	main.hud.clear_news()
	c._way_start(Defs.Res.IRON_ORE, {})
	n = 0
	while n < 9000 and T._count(s, "Iron ore near home is running low") == 0 and c.ways["iron ore"].has("look"):
		s.step()
		n += 1
	told = await qa.until(func(): return main.hud.toast_text().contains("Iron ore near home"), 20.0)
	print("CW TOLD %s '%s'" % [told, main.hud.toast_text()])
	await qa.wait(0.4)
	await qa.shot("4_iron_warning")
	await qa.wait(6.0)
	TW._set_town(c, Defs.Res.IRON_ORE, 0)
	TW._set_town(c, Defs.Res.COAL, 9)
	main.select_building(smelter)
	print("CW CARD %s" % [T.CH.s3_lines(s, c.building(smelter), Defs.bdef("smelter"))])
	await qa.wait(0.6)
	_first(main, "No iron ore in the store.")
	await qa.shot("5_smelter")
	T._leave(c, rows[0], 0)
	await _mine_card(main, qa, mine, "6_iron_mine")
	print("CW DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

func _mine_card(main, qa, mine: int, shot: String) -> void:
	main.select_building(mine)
	print("CW MINE %s" % [T.CH.s3_lines(main.sim, main.sim.colony.building(mine), Defs.bdef("mine"))])
	await qa.wait(0.6)
	_first(main, "Status: deposit used up")
	await qa.shot(shot)

## The card's first line, read without scrolling.
func _first(main, want: String) -> void:
	var info: Label = main.hud_colony._info
	var first := info.text.get_slice("\n", 0)
	var end := info.get_character_bounds(first.length() - 1)
	end.position += info.global_position
	var whole: bool = info.is_visible_in_tree() and first.begins_with(want) and end.has_area() \
			and [main.hud_colony._info_box, main.hud_colony._mid_box, main.hud_colony.panel].all(func(b): return b.get_global_rect().grow(1).encloses(end)) \
			and root.get_visible_rect().encloses(end)
	print("CW FIRST %s rows=%d '%s'" % [whole, roundi((end.end.y - info.global_position.y) / info.get_line_height()), first])
