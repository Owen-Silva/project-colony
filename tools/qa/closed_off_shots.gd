extends SceneTree
## Lane closed-off: the cards of a storage, a woodcutter and an electronics plant (which has a reason of its own too) with buildings
## all round them, and the shortage line of the woodcutter, at one window size. "CO SEEN true|false", "CO DONE <WxH> shots=N". Run: cloud_closed_off.sh shots
const Defs = preload("res://sim/defs.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const TC = preload("res://tests/test_closed_off.gd")
const TW = preload("res://tests/test_words_1222.gd")
const R := Defs.Res

class Say:
	func check(ok: bool, what := "") -> void:
		if not ok:
			print("CO HELPER BAD " + what)

var out := "shots"
var size := Vector2i(1280, 720)
var qa
var main

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

## Real buildings round b: poles, one on each free tile.
func _fence(c, b: Dictionary) -> void:
	for g: Vector2i in TC._ring(b):
		if c.world.passable(g.x, g.y):
			c.debug_complete(c.place_checked("power_pole", g.x, g.y))

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var s = main.sim
	var c = s.colony
	c.tech.unlock_all()
	for r in [R.LOGS, R.STONE, R.PLANKS, R.IRON]:
		TW._set_town(c, r, 90)
	var q: Vector2i = TC._bed(s)
	var st: Dictionary = TC._put(Say.new(), c, "storage", q)
	var w: Dictionary = TC._put(Say.new(), c, "woodcutter", q + Vector2i(2, 5))
	var k: Dictionary = TC._put(Say.new(), c, "electronics_plant", q + Vector2i(-6, -7))
	_fence(c, st)
	_fence(c, w)
	_fence(c, k)
	for i in 300:
		s.step()
	s.paused = true
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	await qa.point(Vector2(4, size.y - 4))
	await qa.wait(8.0)
	main.hud.clear_news()
	for e in [[st, "1_storage"], [w, "2_woodcutter"], [k, "4_reason"]]:
		main.select_building(int(e[0].id))
		await qa.wait(0.6)
		var hc = main.hud_colony
		var l: Label = hc.panel.find_child("WhyLine", true, false)
		var box: Rect2 = l.get_global_rect()
		var whole: bool = l.is_visible_in_tree() and l.text.begins_with(TC.LINE) and (e[0] != k or l.text != TC.LINE) and l.get_visible_line_count() == l.get_line_count() \
				and hc.panel.get_global_rect().grow(1).encloses(box) and root.get_visible_rect().encloses(box)
		print("CO SEEN %s card rows=%d %s panel %s '%s'" % [whole, l.get_line_count(), box, hc.panel.get_global_rect(), l.text.replace("\n", " / ")])
		await qa.shot(e[1])
		main.deselect()
	w["dry"] = 2                                     # as the town marks it when its crew finds no tree (tests/test_closed_off.gd)
	w.workers = 0
	TW._set_town(c, R.LOGS, 0)
	TW._site(c, "mill", -8)
	var h = main.hud_survival
	h._short_good = R.LOGS
	h._short_from = s.tick - 1000
	await qa.wait(1.0)
	main.hud.clear_news()
	await qa.wait(0.5)
	var bl: Label = h.banner_label
	print("CO SEEN %s banner '%s'" % [h.banner.is_visible_in_tree() and bl.text.ends_with(TC.NEWS)
			and bl.get_visible_line_count() == bl.get_line_count() and root.get_visible_rect().encloses(h.banner.get_global_rect()), bl.text])
	await qa.shot("3_banner")
	print("CO DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()
