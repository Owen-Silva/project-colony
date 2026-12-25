extends SceneTree
## Lane small-5: pictures of the running game (main.tscn) at one window size. 1: a reserve the player set himself, with
## Auto beside Apply, then Auto pressed with the mouse. 2: each phone page with long news up, before and after its scroll
## bar is dragged to the end. 3: the electronics plant's cards in Research and in the Build panel.
## Prints "S5 ..." lines, ends with "S5 DONE <tag> shots=N". Run: tools/qa/cloud_small5_shots.sh

const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Town = preload("res://tests/test_crew_wage.gd")
const UL = preload("res://tests/test_ui_left.gd")
const First = preload("res://tests/test_brick_first.gd")
const Kept = preload("res://tests/test_kept_input.gd")

var main
var s
var qa
var out := "shots"
var tag := "x"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func say(what: String) -> void:
	print("S5 %s %s" % [tag, what])

func _run() -> void:
	await qa.frames(30)
	s = Town._town(43, true)
	main.prefs.path = "user://small5_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	s.paused = true
	await qa.wait(2.0)
	await _reserve()
	await _news()
	await _cards()
	await _kept()
	print("S5 DONE %s shots=%d" % [tag, qa.shots.size()])
	quit(0)

func _in_window(c: Control) -> bool:
	return Rect2(Vector2.ZERO, root.get_visible_rect().size).encloses(c.get_global_rect())

func _reserve() -> void:
	var gov = s.colony.econ.gov
	s.enqueue(CE.set_reserve(s.tick, "planks", 333))
	s.step()
	s.colony.econ._snap_dirty = true
	main.open_econ()
	await qa.wait(0.4)
	var scr = main.econ_screen
	scr.show_page("levers")
	await qa.wait(0.6)
	var pg = scr.pages.levers
	(pg.pick_buttons[DE.good("planks")] as Button).pressed.emit()
	await qa.wait(0.6)
	var row: Control = pg.find_child("Row_reserve", true, false)
	var up_n: Node = row.get_parent()
	while up_n != null:
		if up_n is ScrollContainer:
			up_n.ensure_control_visible(row)
			await qa.wait(0.1)
		up_n = up_n.get_parent()
	await qa.wait(0.4)
	var b: Button = pg.auto_res
	say("reserve own %s auto shown %s in the window %s at %s, row %s" % [gov._own_list(), b.is_visible_in_tree(), _in_window(b), b.get_global_rect(), row.get_global_rect()])
	await qa.shot("%s_1_reserve_own" % tag)
	await qa.click(b)
	await qa.wait(0.3)
	s.step()
	s.step()
	s.colony.econ._snap_dirty = true
	await qa.wait(1.0)
	say("after Auto: own %s auto shown %s" % [gov._own_list(), b.is_visible_in_tree()])
	await qa.shot("%s_1_reserve_auto" % tag)
	scr.close()
	await qa.wait(0.3)

func _news() -> void:
	var pages := [["people", main.cit_ui.people, main.cit_ui.people.open], ["government", main.cit_ui.gov, main.cit_ui.gov.open],
		["economy", main.econ_screen, main.open_econ], ["trade", main.trade_screen, main.trade_screen.open.bind(s)],
		["army", main.army_screen, main.army_screen.open.bind(s)]]
	for pg: Array in pages:
		var scr = pg[1]
		(pg[2] as Callable).call()
		if pg[0] == "economy":
			scr.show_page("overview")
		main.hud.toast(UL.LONG, [], 600000)
		await qa.wait(1.0)
		await qa.shot("%s_2_%s_a" % [tag, pg[0]])
		var strip: Node = scr.panel.find_child("NewsRoom", true, false)
		var bars: Array = strip.find_children("*", "VScrollBar", true, false).filter(func(b): return b.is_visible_in_tree()) if strip != null else []
		if bars.is_empty():
			say("news %s: nothing gave way, no bar" % pg[0])
		else:
			var bar: VScrollBar = bars[0]
			var r := bar.get_global_rect()
			var x := r.get_center().x
			await qa.drag(Vector2(x, r.position.y + r.size.y * (bar.value + bar.page * 0.5) / bar.max_value), Vector2(x, r.end.y - 2.0))
			await qa.wait(0.4)
			say("news %s: bar %s dragged to %d of %d" % [pg[0], r, bar.value + bar.page, bar.max_value])
			await qa.shot("%s_2_%s_b" % [tag, pg[0]])
		main.hud.clear_news()
		main.hud.drop_toast(UL.LONG)
		scr.close()
		await qa.wait(0.3)

## A glassworks that stands still because the town keeps its stone: its card, scrolled to the sentence.
func _kept() -> void:
	main.close_build()
	await qa.wait(0.4)
	var c = s.colony
	var b: Dictionary = First._shop(s, "glassworks")
	Kept._empty(c, b)
	Kept._plenty(c, First.R.GLASS)
	c.econ.gov.set_reserve(First.R.STONE, 200)
	First._hold(c, First.R.STONE, 150)
	main.select_building(int(b.id))
	await qa.wait(1.0)
	var why: Label = main.hud_colony.crew.add_why
	main.hud_colony._mid_box.ensure_control_visible(why)
	await qa.wait(0.5)
	say("kept: shown %s in the window %s, lines %d of %d: '%s'" % [why.is_visible_in_tree(), _in_window(why), why.get_visible_line_count(), why.get_line_count(), why.text])
	await qa.shot("%s_5_kept" % tag)

func _cards() -> void:
	main.tech_screen.open(s)
	await qa.wait(0.5)
	main.tech_screen.show_stage(6)
	await qa.wait(0.5)
	var card: Control = main.tech_screen.cards.get("electronics")
	if card == null:
		for id: String in main.tech_screen.cards:
			if String(main.tech_screen._node(id).desc).begins_with("Electronics plants"):
				card = main.tech_screen.cards[id]
	if card == null:
		say("cards: no electronics card in Research")
	else:
		main.tech_screen.tree_scroll.ensure_control_visible(card)
		await qa.wait(0.3)
		await qa.point(card.get_global_rect().get_center() + Vector2(3, 0))
		await qa.point(card.get_global_rect().get_center())
		await qa.wait(1.5)
		var d: Label = main.tech_screen.detail
		say("research says '%s', in the window %s, lines %d of %d" % [d.text, _in_window(d), d.get_visible_line_count(), d.get_line_count()])
		await qa.shot("%s_3_research" % tag)
	main.tech_screen.close()
	await qa.wait(0.3)
	await qa.tap(KEY_1)
	await qa.wait(0.6)
	var dock = main.build_mode.dock
	if not dock.rows.has("electronics_plant"):
		say("cards: no electronics row in Build")
		return
	dock.show_row("electronics_plant")
	await qa.wait(0.6)
	var row: Control = dock.rows["electronics_plant"]
	var at := row.get_global_rect().get_center()
	await qa.point(at + Vector2(3, 0))
	await qa.point(at)
	await qa.wait(2.0)
	say("build row %s says '%s'" % [row.get_global_rect(), row.tooltip_text])
	await qa.shot("%s_3_build" % tag)
