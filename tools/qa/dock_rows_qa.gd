extends SceneTree
## Lane join4-fin: the Build list under a storm warning (at its top, middle and end) and the company list, in the running
## game (main.tscn), worked with real keys, clicks and the mouse wheel; pictures dockrows_<step>_<tag>.png.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/dock_rows_qa.gd -- --out=shots --size=1280x720
## Output: "DOCKROWS PASS|FAIL | step | got", "DOCKROWS SUMMARY size= pass= fail= errors=".

const Defs = preload("res://sim/defs.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const SEED := 4242

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("DOCKROWS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)
var errs := Errs.new()
var npass := 0
var nfail := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func ok(step: String, cond: bool, got) -> bool:
	npass += int(cond)
	nfail += int(not cond)
	print("DOCKROWS %s | %s | %s" % ["PASS" if cond else "FAIL", step, got])
	return cond

func shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("dockrows_%s_%dx%d.png" % [name, size.x, size.y]))

func storm(on: bool) -> void:
	main.sim.storm_t = 0
	main.sim.storm_next = main.sim.tick + (Defs.STORM_WARN / 2 if on else Defs.STORM_WARN * 4)
	await qa.wait(1.0)

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(1.0)
	main.prefs.citizens = false        # this town lands with its charter signed and its economy running
	var meta: Dictionary = main.world_store.create_world("Rows", SEED, Defs.Difficulty.CHILL, "")
	meta["world_type"] = "sandbox"
	meta["sandbox_start"] = "town"
	meta["instant_build"] = true
	main.world_store.save_meta(meta)
	print("DOCKROWS landed '%s'" % main._land_new_world(String(meta.id)))
	if main.title != null:
		main.title.visible = false
	await qa.wait(12.0)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.sim.paused = true
	await qa.wait(1.0)
	if main.hud_survival.help.visible:
		await qa.click(main.hud_survival.help_close)
	await _dock()
	await _companies()
	print("DOCKROWS SUMMARY size=%dx%d pass=%d fail=%d errors=%d" % [size.x, size.y, npass, nfail, errs.count])
	quit()

func _dock() -> void:
	await storm(false)
	await qa.tap(KEY_1)
	await qa.wait(1.0)
	if not ok("1 opens the Build list", main.build_mode.active, main.build_mode.active):
		return
	var dock = main.build_mode.dock
	var scroll: ScrollContainer = dock.scroll
	var bar := scroll.get_v_scroll_bar()
	for at in ["top", "middle", "end"]:
		var last := int(bar.max_value - bar.page)
		var over: Vector2 = scroll.get_global_rect().get_center()
		for i in 80:
			var v := scroll.scroll_vertical
			if at == "top" or (at == "middle" and v >= last / 2) or v >= last:
				break
			await qa.wheel(over, false)
		await qa.wait(0.5)
		var was := scroll.scroll_vertical
		ok("%s: the wheel took the list there" % at, (at == "top" and was == 0) or (at == "middle" and was > 0 and was < last) or (at == "end" and was == last), "%d of %d" % [was, last])
		var row: Control                # the row that shows most (one with a level strip can be taller than half the view)
		var most := 0.0
		for ch in dock.list.get_children():
			if ch is PanelContainer and ch.visible:
				var seen: float = scroll.get_global_rect().intersection(ch.get_global_rect()).size.y
				if seen > most:
					most = seen
					row = ch
		if not ok("%s: a row in view" % at, row != null, "%s, %s px of it" % [row, most]):
			await shot("%s_calm" % at)
			continue
		var y := row.global_position.y
		var top: float = dock.global_position.y
		await shot("%s_calm" % at)
		await storm(true)
		await qa.until(func() -> bool: return dock.global_position.y > top, 15.0)   # a slow machine draws it late
		await qa.wait(0.5)
		ok("%s: the warning moves the list's top down" % at, dock.global_position.y > top, "%s to %s" % [top, dock.global_position.y])
		ok("%s: warning opens, %s stays" % [at, row.name], row.global_position.y == y, "%s to %s" % [y, row.global_position.y])
		await shot("%s_storm" % at)
		await storm(false)
		await qa.until(func() -> bool: return dock.global_position.y == top, 15.0)
		await qa.wait(0.5)
		ok("%s: the list's top is back" % at, dock.global_position.y == top, "%s, was %s" % [dock.global_position.y, top])
		ok("%s: warning closes, %s stays" % [at, row.name], row.global_position.y == y and scroll.scroll_vertical == was,
			"%s to %s, list %d to %d" % [y, row.global_position.y, was, scroll.scroll_vertical])
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.5)

func _companies() -> void:
	await qa.tap(KEY_G)
	await qa.wait(1.0)
	var scr = main.econ_screen
	if not ok("G opens the Economy screen", scr.is_open(), scr.is_open()):
		return
	scr.use_fake(Fake.make("big"))         # many companies with debts and every kind of owner; a small town has no such tab
	scr.refresh_current()
	await qa.wait(0.5)
	var tab: Button = qa.button("Businesses", scr.tabs)
	if not ok("the Businesses tab is there", tab != null, tab):
		return
	await qa.click(tab)
	await qa.wait(0.5)
	ok("a click on it shows the company list", scr.pages.business.is_visible_in_tree() and scr.pages.business.row_btns.size() > 5,
		"%d rows" % scr.pages.business.row_btns.size())
	for st in [true, false]:
		await storm(st)
		await shot("companies_big%s" % ("_storm" if st else ""))
