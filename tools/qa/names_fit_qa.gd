extends SceneTree
## Lane v023-smallfix: the title's names page (ui/title_menu.gd _page_names / _fit_names) while a mid-game join waits
## to land ("Finding a place to land...", net/session.gd T_ARRIVING) at 1280x720, 393x852 and 320x568: every visible
## control of the page lies inside the window (nothing clipped on the right), and the 1280 panel keeps its 640 px.
## Shots: names_fit_<w>.png. Prints NAMESFIT PASS / FAIL lines, "NAMESFIT summary: N pass, M fail", "NAMESFIT GATE OK".
##   xvfb-run ... godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/names_fit_qa.gd -- --out=shots

const QA = preload("res://tools/qa/qa_lib.gd")
const ARRIVING := "Finding a place to land..."

var main
var qa
var out := "shots"
var fails := 0
var passes := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
	else:
		fails += 1
	print("NAMESFIT %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

## Visible controls of `n` whose rect leaves the window (1 px slack).
func _outside(n: Node, view: Rect2, acc: Array) -> Array:
	for c in n.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			var r: Rect2 = (c as Control).get_global_rect()
			if r.size.x > 0 and not view.grow(1).encloses(r):
				acc.append("%s %s" % [c.name, r])
			_outside(c, view, acc)
	return acc

func _at(size: Vector2i) -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = size
	DisplayServer.window_set_size(size)
	await qa.frames(10)
	var t = main.title
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var p: Control = (t._pages["names"] as Control).get_child(0)   # the page root (CenterContainer) > its GamePanel
	var tag := "%dx%d" % [size.x, size.y]
	check(tag + ": names page open, note says it is landing", t._page == "names" and t._names_note.text == ARRIVING,
		"page '%s' note '%s' view %s" % [t._page, t._names_note.text, view.size])
	var bad := _outside(p, view, [])
	check(tag + ": the panel and every control inside the window", view.grow(1).encloses(p.get_global_rect()) and bad.is_empty(),
		"panel %s; outside: %s" % [p.get_global_rect(), str(bad.slice(0, 6))])
	if size.x >= 1280:
		check(tag + ": wide layout unchanged (640 px panel)", is_equal_approx(p.custom_minimum_size.x, 640.0) and p.size.x >= 640.0,
			"min %s size %s" % [p.custom_minimum_size, p.size])
	await qa.shot("names_fit_%d" % size.x)

func _run() -> void:
	await qa.frames(10)
	var t_ok: bool = await qa.until(func(): return main.title != null and main.title.visible, 20.0)
	check("title shows", t_ok)
	if not t_ok or not main.title._pages.has("names"):
		check("names page exists (multiplayer on)", false)
		_end()
		return
	var t = main.title
	t.show_page("names")
	await qa.frames(3)
	t._join_name.text = "Alice"
	t.names_check()
	t.join_status(ARRIVING)     # what main passes on while a mid-game join's colony is still on its way in
	await qa.frames(3)
	var was: Vector2i = root.size
	for sz in [Vector2i(1280, 720), Vector2i(393, 852), Vector2i(320, 568), Vector2i(1920, 1080)]:
		await _at(sz)
	root.size = was
	DisplayServer.window_set_size(was)
	await qa.frames(3)
	_end()

func _end() -> void:
	print("NAMESFIT summary: %d pass, %d fail" % [passes, fails])
	print("NAMESFIT GATE OK" if fails == 0 else "NAMESFIT GATE BAD")
	quit(0 if fails == 0 else 1)
