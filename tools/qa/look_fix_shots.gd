extends SceneTree
## Lane look-fix: the menus this lane changed, in the real game (main.tscn, a town with citizens and an economy), at one
## window size. Uses no name that is new in the lane, so the same file runs on the base commit: the "before" pictures.
## Prints "LF SHOT <name>" and ends with "LF DONE <WxH> shots=N". Run: tools/qa/cloud_look_fix_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const LONG := "The town has a charter: the economy feeds people now. Set the unemployment benefit in Economy, Taxes & levers, instead of rations."
const STORY := "Prices rose fast: food costs 12% more than a year ago and families have less left to spend on clothes and tools this season."

var main
var qa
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

func _shot(name: String) -> void:
	await qa.wait(0.5)
	await qa.shot("%s_%d" % [name, size.x])

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(4.0)
	for i in 6:
		for j in 1200:
			main.sim.step()
		await qa.frames(1)
	main.cit_ui.sync()
	main.sim.paused = true
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	await qa.wait(1.0)
	main.hud.toast(LONG)
	await _shot("message")
	await _gov()
	await _storage()
	await _econ()
	print("LF DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

func _gov() -> void:
	var g = main.cit_ui.gov
	g.open()
	main.hud.toast(LONG)
	await _shot("gov_message")
	for tab: String in ["crew", "priorities", "petitions", "bounties"]:
		g.show_tab(tab)
		await _shot("gov_" + tab)
	g.close()

func _storage() -> void:
	var c = main.sim.colony
	var keep: Array = c.stock.duplicate()
	c.stock[Defs.Res.LOGS] += 215000
	for b in c.buildings:
		main.select_building(int(b.id))
		break
	await qa.wait(1.0)
	await _shot("storage_full")
	main.deselect()
	main.overview.open(main.sim)
	await _shot("overview")
	main.overview.close()
	for i in keep.size():
		c.stock[i] = keep[i]

func _econ() -> void:
	var scr = main.econ_screen
	var snap: Dictionary = Fake.make("boom")
	snap.news.items[0]["text"] = STORY
	scr.use_fake(snap)
	scr.open(null)
	scr.show_page("overview")
	scr.refresh_current()
	await _shot("econ_overview")
	scr.show_page("news")
	scr.refresh_current()
	await _shot("econ_news")
	scr.show_page("levers")
	scr.refresh_current()
	var pg = scr.pages["levers"]
	await _shot("econ_levers")
	if pg.lv.has("rate"):
		pg.lv.rate.st.nudge(1)
	var sc: ScrollContainer = pg.find_child("Levers", true, false).get_parent()
	sc.scroll_vertical = 45
	await _shot("econ_levers_rate")
	scr.close()
