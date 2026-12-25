extends SceneTree
## Lane v033-join: two of the small faults in the running game (main.tscn) at one window size. 1: a building's hover box
## is up, then key 1 opens the Build panel under the still mouse. 2: the Economy Overview's Advisor on a mill that its
## crew does not work yet. 3: the help box of the Reserve lever (lane reserve-cap's words). Names nothing new, so the base commit runs the same file: those are the "before" pictures.
## Prints "V33 ..." lines; ends with "V33 DONE <tag> <pre> shots=N". Run: tools/qa/cloud_v033_shots.sh

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const Town = preload("res://tests/test_crew_wage.gd")

var main
var s
var qa
var out := "shots"
var tag := "x"
var pre := "new"

func _initialize() -> void:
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

func say(what: String) -> void:
	print("V33 %s %s %s" % [tag, pre, what])

func _run() -> void:
	await qa.frames(30)
	s = Town._town(43, true)
	main.prefs.path = "user://v033_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	s.paused = true
	await qa.wait(2.0)
	await _tip()
	await _advisor()
	await _reserve()
	print("V33 DONE %s %s shots=%d" % [tag, pre, qa.shots.size()])
	quit(0)

func _tip() -> void:
	var cv = main.selection.cit_view
	await qa.tap(KEY_1)
	await qa.wait(0.5)
	var dock: Rect2 = main.build_mode.dock.get_global_rect()
	say("dock %s shown %s" % [dock, main.build_mode.dock.is_visible_in_tree()])
	main.build_mode.leave(true)
	await qa.wait(0.5)
	# the point in the panel's place, nearest its middle, that a hover box answers for
	var best := Vector2.INF
	var mid := dock.get_center()
	var y := dock.position.y + 6.0
	while y < dock.end.y - 6.0:
		var x := dock.position.x + 6.0
		while x < dock.end.x - 6.0:
			var p := Vector2(x, y)
			if p.distance_to(mid) < best.distance_to(mid) and qa.ui_at(p) == null and String(cv.hover_at(p).get("what", "")).begins_with("bld"):
				best = p
			x += 8.0
		y += 8.0
	if best == Vector2.INF:
		say("tip: no building stands where the panel opens")
		return
	await qa.point(best + Vector2(3, 0))
	await qa.point(best)
	var up: bool = await qa.until(func(): return cv.tip_layer.visible, 4.0)
	say("tip: up %s at %s, mouse %s" % [up, cv.tip.get_global_rect(), best])
	await qa.shot("%s_tip_1_%s" % [tag, pre])
	await qa.tap(KEY_1)
	await qa.wait(1.5)                 # long enough for the box to come back, if it does
	say("tip after key 1: panel shown %s, box up %s, over the panel %s" % [main.build_mode.dock.is_visible_in_tree(), cv.tip_layer.visible,
		cv.tip_layer.visible and main.build_mode.dock.get_global_rect().intersects(cv.tip.get_global_rect())])
	await qa.shot("%s_tip_2_%s" % [tag, pre])
	main.build_mode.leave(true)
	await qa.wait(0.3)

func _advisor() -> void:
	var c = s.colony
	var e = c.econ
	for g in ["wheat", "flour"]:
		c.stock[Defs.RES_IDS.find(g)] = 0
		c.cit.pub[Defs.RES_IDS.find(g)] = 0
	var p: Vector2i = Sandbox._spot(s, "mill", c.home)
	var id: int = c.place_checked("mill", p.x, p.y)
	c.debug_complete(id)
	c.set_workers(id, 0)
	var ids: Array = Array(c.cit.crew_ids())
	for i in ids.size():
		c.agent(int(ids[i])).b = int(c.buildings[0].id)
	say("mill %d, crew %d, its row says '%s'" % [id, ids.size(), c.cit_host.pub_staff_why(id)])
	e.market.sup_tot[DE.GOOD_IDS.find("wheat")] = 2505
	e.market.sup_tot[DE.GOOD_IDS.find("flour")] = 0
	e.market.short_bp[DE.GOOD_IDS.find("bread")] = 4000
	e._snap_dirty = true
	main.open_econ()
	await qa.wait(0.6)
	var scr = main.econ_screen
	scr.show_page("overview")
	await qa.wait(0.6)
	var row: Label = null
	for l in scr.pages.overview.advice:
		if l.visible and String(l.text).begins_with("Bread is short"):
			row = l
	say("advisor '%s'" % (row.text if row != null else "no line on bread"))
	if row != null:
		scr.page_scroll.ensure_control_visible(row)
		await qa.wait(0.4)
	await qa.shot("%s_advisor_%s" % [tag, pre])
	scr.close()

func _reserve() -> void:
	main.open_econ()
	await qa.wait(0.4)
	var scr = main.econ_screen
	scr.show_page("levers")
	await qa.wait(0.6)
	var pg = scr.pages.levers
	(pg.pick_buttons[DE.good("planks")] as Button).pressed.emit()
	await qa.wait(0.3)
	var row: Control = pg.find_child("Row_reserve", true, false)
	if row == null:
		say("reserve: no lever row")
		return
	var name_l: Label = row.get_child(0)
	var up_n: Node = name_l.get_parent()   # on a wide screen the levers scroll in a column of their own
	while up_n != null:
		if up_n is ScrollContainer:
			up_n.ensure_control_visible(name_l)
			await qa.wait(0.1)
		up_n = up_n.get_parent()
	await qa.wait(0.4)
	var at: Vector2 = name_l.get_global_rect().get_center()
	await qa.point(at + Vector2(3, 0))
	await qa.point(at)
	var up: bool = await qa.until(func(): return not _boxes().is_empty(), 4.0)
	await qa.wait(0.4)
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	say("reserve help up %s boxes %s in the window %s, says '%s'" % [up, _boxes(), _boxes().all(func(b): return view.encloses(b)), name_l.tooltip_text])
	await qa.shot("%s_reserve_%s" % [tag, pre])
	scr.close()

## The rectangles of the popups on the screen (a help box is one).
func _boxes() -> Array:
	var got := []
	for w in root.get_embedded_subwindows():
		if w.visible:
			got.append(Rect2(w.position, w.size))
	return got
