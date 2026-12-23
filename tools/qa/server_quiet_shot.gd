extends SceneTree
## Lane srv-fin (2026-12-22): what a friend SEES when the server goes quiet, through the real title and game UI. Run by
## tools/cloud_server_quiet_shot.sh: join with the code, write bus/ingame (the script then freezes the server), shoot the
## "Waiting for the server..." line and the page after the end, write bus/ended (the server wakes), Join again.
##   -- --mp-url=ws://127.0.0.1:P --profile=2 --bus=<dir> --out=<res folder>   (the invite code is in bus/code)

const Qa = preload("res://tools/qa/qa_lib.gd")
const LINE := "Waiting for the server..."

var qa
var main
var bus := ""
var fails := 0

func _initialize() -> void:
	var out := "quiet_out"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bus="):
			bus = a.substr(6)
		elif a.begins_with("--out="):
			out = a.substr(6)
	qa = Qa.new(self, ProjectSettings.globalize_path("res://").path_join(out))
	load("res://sim/sim.gd").citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa.main = main
	Engine.max_fps = 20
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	print("QUIET %s %s" % ["PASS" if ok else "FAIL", what])
	fails += 0 if ok else 1

func flag(tag: String) -> void:
	var f := FileAccess.open(bus.path_join(tag), FileAccess.WRITE)
	f.store_string("1")
	f.close()

func done() -> void:
	flag("done")
	print("QUIET DONE fails=%d" % fails)
	quit(1 if fails > 0 else 0)

func press(nm: String) -> bool:
	var b = qa.node(nm)
	if b == null:
		return false
	await qa.click(b)
	return true

func inside() -> bool:
	return main.playing and main.net != null and main.net.ls.sim != null

func join() -> bool:
	if not await press("JoinaFriend"):
		return false
	if not await qa.until(func(): return main.title.current_page() == "names" or main.playing, 60.0):
		return false
	if not main.playing:
		await qa.frames(2)
		await qa.fill(qa.node("Username") as LineEdit, "Eve")
		var go: Button = qa.button("Continue")
		if go == null:
			return false
		await qa.click(go)
	return await qa.until(inside, 90.0)

func _run() -> void:
	await qa.wait(1.0)
	var mp: Button = qa.button("Multiplayer")
	if mp != null:
		await qa.click(mp)
	await qa.wait(0.5)
	var field := qa.node("InviteCode") as LineEdit
	if field != null:
		await qa.fill(field, FileAccess.get_file_as_string(bus.path_join("code")).strip_edges())
	var ok := field != null and await join()
	check(ok, "Eve joins the server through the Multiplayer page")
	if not ok:
		await qa.shot("no_join")
		done()
		return
	await qa.until(func(): return not main.has_node("Prewarm"), 90.0)
	await qa.wait(6.0)
	if main.hud_survival.help.is_visible_in_tree():
		await qa.tap(KEY_ESCAPE)
	await qa.wait(1.0)
	check(main.net.line_now == "", "no line while the server talks (it says '%s')" % main.net.line_now)
	flag("ingame")
	var t0 := Time.get_ticks_msec()
	var seen := -1.0
	var gone := -1.0
	var shot := false
	while Time.get_ticks_msec() - t0 < 45000:
		await qa.frames(1)
		var el := (Time.get_ticks_msec() - t0) / 1000.0
		if not main.playing or main.net == null:
			gone = el
			break
		if seen < 0.0 and main.net.line_now == LINE:
			seen = el
		if seen >= 0.0 and not shot and el > seen + 4.0:
			shot = true
			var lab = main.net._label
			check(lab != null and lab.is_visible_in_tree() and lab.text == LINE, "the line is on the screen")
			await qa.shot("quiet_line")
	check(seen >= 0.0 and seen <= 6.0, "'%s' after %.1f s" % [LINE, seen])
	check(gone >= 18.0 and gone <= 24.0, "the end after %.1f s" % gone)
	await qa.wait(1.0)
	var why: String = main.title._banner.text if main.title != null and main.title._banner != null and main.title._banner.is_visible_in_tree() else ""
	check(why.begins_with("Lost connection to the server"), "the join page says '%s'" % why)
	await qa.shot("quiet_end")
	flag("ended")
	await qa.wait(6.0)
	ok = await join()
	check(ok, "Join again puts Eve back in the world")
	await qa.wait(5.0)
	await qa.shot("quiet_back")
	done()
