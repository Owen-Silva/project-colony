extends SceneTree
## Lane way-words: the changed sentences where the player reads them (main.tscn, a town with citizens), at one window size:
## the red banner, the news line and a card. The notes are set by hand (tests/test_way_words.gd proves when the town writes
## them); the sentences and the screen are the game's own. Ends with "WW DONE <WxH> shots=N". Run: cloud_way_words_shots.sh
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const T = preload("res://tests/test_coal_way.gd")
const CP = preload("res://tests/test_crew_post.gd")
const TW = preload("res://tests/test_words_1222.gd")
const R := Defs.Res

class Say:                               # what the tests' helpers call
	func check(ok: bool, what := "") -> void:
		if not ok:
			print("WW HELPER BAD " + what)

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
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	_run.call_deferred()

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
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
	await qa.point(Vector2(4, size.y - 4))
	await qa.wait(8.0)                               # the notes of the first day are gone
	main.hud.clear_news()
	var s = main.sim
	var c = s.colony
	var cp = CP.new()
	# 1: the news line of the early warning, with the direction
	var edge := {"out": 0, "ex": posmod(c.home.x - 40, Defs.WORLD_W), "ey": c.home.y - 40}
	c.rock = edge.duplicate()
	c.rock["left"] = 145
	c._look_answer(0, true)
	var told: bool = await qa.until(func(): return main.hud.toast_text().contains("explore north-west to find rock for it"), 20.0)
	print("WW SEEN %s news '%s'" % [told, main.hud.toast_text()])
	await qa.wait(0.4)
	await qa.shot("1_news")
	await qa.wait(8.0)
	main.hud.clear_news()
	# 2: the banner, no rock near home, with the direction (the longest of all)
	c.tech.unlock_all()
	for r in [R.LOGS, R.PLANKS, R.FOOD]:
		TW._set_town(c, r, 90)                       # the store is not full: its banner goes first
	TW._set_town(c, R.STONE, 0)
	print("WW SITE %s" % (cp._build(s, "mason", true) > 0))
	c.rock = edge.duplicate()
	c.rock["none"] = 1
	await _banner("explore north-west to find rock, then build an outpost and a quarry there.", "2_banner_far")
	# 3: the banner, a quarry with room
	c.rock = {}
	var q = c.building(cp._build(s, "quarry"))
	q.workers = 1
	print("WW ROOM %d of %d" % [int(q.workers), Levels.crew_max(q)])
	await _banner("Put more workers in the quarry.", "3_banner_room")
	q.workers = 0
	# 4: a generator without coal, some near home on land nobody has seen
	TW._set_town(c, R.STONE, 100)
	var gen: int = TW._site(c, "coal_generator", 6).id
	c.debug_complete(gen)
	TW._set_town(c, R.COAL, 0)
	c.ways["coal"] = {"dark": 1}
	await _card(gen, "No coal in the store. Explore to find coal near home.", "4_card_dark")
	# 5: the same with an outpost's mine that stands empty, its longest reason
	T._show(s, c.OUT_R)
	var far: Array = T._coal(c, c.OUT_R).filter(func(d): return Defs.tile_dist(Vector2i(int(d.cx), int(d.cy)), c.home) > Defs.COLONY_RADIUS + 14)
	print("WW FAR %d" % far.size())
	var mine := {}
	for d in far:
		if T._outpost(Say.new(), s, d).is_empty() or T._spot(c, d) == T.NONE:
			continue
		mine = T._mine(Say.new(), c, d)
		break
	c.ways["coal"] = {"out": 1, "ox": c.home.x, "oy": c.home.y}
	c.cit.gov.crew_set = true
	cp._crew(s, 2)
	var mill: int = cp._build(s, "woodcutter")
	for i in 9:                                    # one of the crew stays free: he is kept for the open site
		if Array(c.cit.crew_ids()).filter(func(a): return c.cit_host._free_crew(c.agent(int(a)))).size() <= 1:
			break
		c.set_workers(mill, i + 1)
	c.set_workers(int(mine.id), 0)
	c.cit_host.held.erase(int(mine.id))
	print("WW PANEL with jobs '%s' card '%s'" % [c.cit_host.pub_staff_why(int(mine.id)), c.way_card(R.COAL)])
	c.cit_jobs = false                             # a mine asks for a qualification with jobs on: a longer reason, left out
	print("WW PANEL without '%s'" % c.cit_host.pub_staff_why(int(mine.id)))
	await _card(gen, "No coal in the store. Your outpost's mine has no workers: free crew are kept for building.", "5_card_empty")
	print("WW DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

func _banner(want: String, shot: String) -> void:
	var h = main.hud_survival
	h._short_good = R.STONE
	h._short_from = main.sim.tick - 1000
	await qa.wait(1.0)
	main.hud.clear_news()
	await qa.wait(0.5)
	var l: Label = h.banner_label
	var whole: bool = h.banner.is_visible_in_tree() and l.text.ends_with(want) and l.get_visible_line_count() == l.get_line_count() \
			and root.get_visible_rect().encloses(h.banner.get_global_rect()) and h.banner.get_global_rect().grow(1).encloses(l.get_global_rect())
	print("WW SEEN %s banner rows=%d %s '%s'" % [whole, l.get_line_count(), h.banner.get_global_rect(), l.text])
	await qa.shot(shot)

## The card's first line, read without scrolling.
func _card(id: int, want: String, shot: String) -> void:
	main.hud.clear_news()
	main.select_building(id)
	await qa.wait(0.6)
	var hc = main.hud_colony
	var info: Label = hc._info
	var first := info.text.get_slice("\n", 0)
	var end := info.get_character_bounds(first.length() - 1)
	end.position += info.global_position
	var whole: bool = info.is_visible_in_tree() and first == want and end.has_area() \
			and [hc._info_box, hc._mid_box, hc.panel].all(func(b): return b.get_global_rect().grow(1).encloses(end)) \
			and root.get_visible_rect().encloses(end)
	print("WW SEEN %s card rows=%d '%s'" % [whole, roundi((end.end.y - info.global_position.y) / info.get_line_height()), first])
	await qa.shot(shot)
	main.deselect()
