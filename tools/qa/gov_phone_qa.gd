extends SceneTree
## Lane gov-phone: every Government tab, every Economy tab and the Players panel in the running game (main.tscn) at one
## window size, with nobody in office and with every post filled, at the start, middle and end of the scroll. Pictures,
## and what tests/phone_look.gd finds on each ("GPHONE SAY ..."). At 1024 px and wider the world stands still and each
## panel's pixels are hashed ("GPHONE PIX ..."), so a run on the old ui folder can be compared line by line.
##   godot --path . --resolution 320x568 --rendering-driver opengl3 -s tools/qa/gov_phone_qa.gd --no-title -- --out=shots --tag=320x568 --pre=new
## Cloud: tools/qa/cloud_gov_phone_qa.sh. Ends with "GPHONE SUMMARY res=.. pages=.. said=.. errors=.. shots=..".

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("GPHONE error: %s:%d: %s" % [file, line, why if why != "" else code])

const PlayersPanel = preload("res://ui/players_panel.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Look = preload("res://tests/phone_look.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const GP = preload("res://tests/test_gov_phone.gd")
const PT = preload("res://tests/test_phone_tables.gd")

var main
var s
var qa
var out := "shots"
var tag := "x"
var pre := "new"
var small := false                   # a phone window: scrolled, measured, the world runs
var errs := Errs.new()
var pages := 0
var said := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--pre="):
			pre = a.substr(6)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func vp() -> Vector2:
	return root.get_visible_rect().size

func say(what: String, bad: Array) -> void:
	for x in bad:
		said += 1
		print("GPHONE SAY %s | %s | %s" % [tag, what, x])

func shot(name: String, panel: Control) -> void:
	await qa.wait(0.25)
	nshot += 1
	await qa.shot("%s_%s_%s" % [tag, name, pre])
	if not small and not name.begins_with("many"):
		var img: Image = root.get_texture().get_image()
		var r := Rect2i(panel.get_global_rect().grow(-10.0)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		if repaired(name, panel):
			print("GPHONE PIX %s %s too big for the window before lane phone-tables" % [tag, name])
			return
		print("GPHONE PIX %s %s %s %s" % [tag, name, r.size, img.get_region(r).get_data().hex_encode().md5_text()])

## Lane phone-tables, the one desktop change: a Players panel that ran off the window (old) now fits, with a scroll or the
## buttons under the rows (new). Only then both say the same; a panel that fitted before must keep its pixels.
func repaired(name: String, panel: Control) -> bool:
	if not name.begins_with("players_"):
		return false
	var fits := Rect2(Vector2.ZERO, vp()).encloses(panel.get_global_rect())
	var new_way := panel.find_child("PageScroll", true, false) != null or panel.find_child("Buttons_*", true, false) != null
	return fits == new_way

## Where the first drawn words of the page stand below the top of the list.
func first_gap(list: Control, page: Control) -> float:
	var top := INF
	for c: Control in Look.leaves(page):
		var a := 1.0
		var p: Node = c
		while p is Control and p != list:
			a = minf(a, (p as Control).modulate.a)
			p = p.get_parent()
		if a > 0.0 and c.size.y > 0.0:
			top = minf(top, c.get_global_rect().position.y)
	return top - list.get_global_rect().position.y

func one(name: String, panel: Control, list: ScrollContainer) -> void:
	pages += 1
	if small:
		if not Rect2(Vector2.ZERO, vp()).grow(0.5).encloses(panel.get_global_rect()):
			say(name + " panel off the screen", [panel.get_global_rect()])
		say(name + " past the side", Look.past(panel, vp().x))
		say(name + " button under 24", Look.small(panel, 24.0))
		say(name + " cut", Look.cut(panel))
		say(name + " broken word", Look.broken(panel))
		say(name + " told twice", Look.twice(panel))
	if not small or list == null:
		say(name + " over", Look.over(panel) if small else [])
		await shot(name, panel)
		return
	var bar := list.get_v_scroll_bar()
	var far := maxf(0.0, bar.max_value - bar.page)
	var at := [0.0] if far < 1.0 else ([0.0, 1.0] if far < list.size.y * 0.7 else [0.0, 0.5, 1.0])
	for f: float in at:
		list.scroll_vertical = int(far * f)
		await qa.frames(4)
		say("%s at %d%% over" % [name, int(f * 100.0)], Look.over(panel))
		if pre == "new" and not WholeRows.ok_deep(list.get_child(0)):
			say("%s at %d%% half a row" % [name, int(f * 100.0)], [list.scroll_vertical])
		await shot("%s_%d" % [name, int(f * 100.0)], panel)
	list.scroll_vertical = 0

func attach(w) -> void:
	s = w
	main.prefs.path = "user://gov_phone_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()
	if not small:
		s.paused = true

func gov(who: String) -> void:
	var g = main.cit_ui.gov
	await qa.tap(KEY_6)
	if not g.is_open():
		print("GPHONE note: %s 6 did not open Government" % tag)
		g.open()
	if small:
		var gaps: Array = []
		var n := 0
		for f in [1, 2, 5, 30]:
			while n < f:
				await process_frame
				n += 1
			gaps.append("frame %d: list %.0f under the tabs, words %.0f into it" % [f, g.page_scroll.get_global_rect().position.y - g.tabs.get_global_rect().end.y,
				first_gap(g.page_scroll, g.pages[g.current])])
		await shot("gov_%s_opened" % who, g.panel)
		await qa.wheel(g.page_scroll.get_global_rect().get_center(), false, 1)
		await qa.frames(4)
		gaps.append("one wheel step: scroll %d, words %.0f" % [g.page_scroll.scroll_vertical, first_gap(g.page_scroll, g.pages[g.current])])
		print("GPHONE STRIP %s %s %s %s" % [tag, pre, who, gaps])
		await shot("gov_%s_wheeled" % who, g.panel)
	for row in GovScreen.TABS:
		var id := String(row[0])
		if not (g.tab_buttons[id] as Control).is_visible_in_tree():
			print("GPHONE note: %s no %s tab (%s)" % [tag, id, who])
			continue
		var b: Control = g.tab_buttons[id]
		if Rect2(Vector2.ZERO, vp()).encloses(b.get_global_rect()):
			await qa.click(b)
		if g.current != id:
			g.show_tab(id)
		await qa.wait(0.4)
		await one("gov_%s_%s" % [who, id], g.panel, g.page_scroll if g.phone else null)
	if not g.roster_go.is_empty():
		g.show_tab("crew")
		g.open_picker(int(g.roster_go.keys()[0]))
		await qa.wait(0.4)
		await one("gov_%s_picker" % who, g.root.find_child("PickerPanel", true, false), null)
		g.close_picker()
	g.close()

func econ(who: String) -> void:
	main.open_econ()
	await qa.wait(0.6)
	var e = main.econ_screen
	for id in e.pages:
		if e.tab_shown(id):
			e.show_page(id)
			await qa.wait(0.4)
			await one("econ_%s_%s" % [who, id], e.panel, e.page_scroll if e.phone else null)
	e.close()

## The Exchange tab opens only in a town with traded companies: the page on a made-up big economy. Its ticker moves all
## the time, so no pixels are compared; the corner figures of its charts are measured on real frames.
func exchange() -> void:
	main.open_econ()
	var e = main.econ_screen
	e.use_fake(Fake.make("big"))
	e.show_page("exchange")
	await qa.wait(0.8)
	if not e.tab_shown("exchange") or e.current != "exchange":
		say("exchange", ["the tab did not open"])
	elif small:
		await one("econ_fake_exchange", e.panel, e.page_scroll)
	else:
		await qa.shot("%s_econ_fake_exchange_%s" % [tag, pre])
	for l in e.panel.find_children("Axis*", "Label", true, false):
		if l.is_visible_in_tree():
			print("GPHONE note: %s %s axis %s in chart %s" % [tag, pre, Look.say(l), l.get_parent().get_global_rect()])
	e.close()

func players() -> void:
	for kind in ["host", "guest", "many"]:
		var p = PlayersPanel.new()
		root.add_child(p)
		p.open(PT.hosts(6) if kind == "many" else GP.crowd(kind == "host"))
		await qa.wait(0.5)
		await one("many_players" if kind == "many" else "players_" + kind, p.panel, p.get("page_scroll"))
		var x := p.root.find_child("Close", true, false) as Button
		if Rect2(Vector2.ZERO, vp()).encloses(x.get_global_rect()):
			await qa.click(x)
			await qa.wait(0.3)
			print("GPHONE CLOSE %s %s %s %s" % [tag, pre, kind, "closes" if not p.is_open() else "STAYS OPEN"])
		else:
			print("GPHONE CLOSE %s %s %s off the screen %s" % [tag, pre, kind, x.get_global_rect()])
		p.queue_free()
		await qa.frames(2)

## The People page with two long lines of the family market at its foot.
func people() -> void:
	var p = main.cit_ui.people
	p.open()
	await qa.wait(0.6)
	p.log_label.text = "%s\n%s" % [PT.MARKET, PT.MARKET]
	p._fit()
	await qa.frames(6)
	if small:
		say("people foot cut", Look.cut(p.log_label.get_parent()).filter(func(x): return String(x).contains("market")))
	await one("people", p.panel, null)
	var side: ScrollContainer = p.panel.find_child("SideScroll", true, false)   # lane edge-032: the family's part, at its end
	if side != null and side.get_v_scroll_bar().visible:
		side.scroll_vertical = 100000
		await qa.frames(4)
		await one("people_end", p.panel, null)
	p.close()

## The Diplomacy desk, for its Close button (lane edge-032).
func desk() -> void:
	main.open_diplomacy()
	await qa.wait(0.6)
	if main.civ_desk == null or not main.civ_desk.is_open():
		print("GPHONE note: %s the Diplomacy desk did not open" % tag)
		return
	await one("diplomacy", main.civ_desk.panel, null)
	main.civ_desk.close()

## The map with a building's panel open and places right at its edge.
func map_names() -> void:
	var id: int = PT.shelter(main)
	main.select_building(id)
	await qa.wait(0.8)
	PT.names_at_the_edge(main)
	await qa.wait(0.4)
	await qa.shot("%s_map_names_%s" % [tag, pre])
	for r: Rect2 in main.wp_markers.mark_rects():
		for side: Rect2 in main.hud_colony.side_rects():
			if small and r.intersects(side):
				print("GPHONE note: %s %s map words %s under a panel %s" % [tag, pre, Rect2i(r), Rect2i(side)])

func _run() -> void:
	await qa.frames(30)
	small = vp().x < 480.0 or vp().y < 480.0
	for who in ["nobody", "ministers"]:
		attach(GP._world(who == "ministers"))
		await qa.wait(1.5)
		await gov(who)
		await econ(who)
	await exchange()
	await players()
	await people()
	await desk()
	await map_names()
	print("GPHONE SUMMARY res=%s pre=%s vp=%s pages=%d said=%d errors=%d shots=%d" % [tag, pre, vp(), pages, said, errs.count, nshot])
	quit(0)
