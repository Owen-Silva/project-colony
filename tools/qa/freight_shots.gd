extends SceneTree
## Lane v023-freightui: the Freight page and the Prices page (freight's row) in the running game (main.tscn) at any
## resolution, from a real chartered sandbox town (the same start tools/econ_tabs_shot.gd uses). Two states:
##   empty   = the real game today (no carriers, no lines: round 3 wires the routes)
##   carrier = hook: one family carrier with a barge line + one town barge line (econ.freight.found / add_line)
##   godot --path . --resolution 393x852 --rendering-driver opengl3 -s tools/qa/freight_shots.gd -- --out=shots --tag=393x852
## Output: FREIGHTSHOT <path> <size>, FREIGHTQA PASS|FAIL <what> | <got>, then
## "FREIGHTQA SUMMARY pass=.. fail=.. shots=.. errors=.. res=..".

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")     # a phone-wrapped row keeps its cells in its PhoneWrap

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("FREIGHTQA error %s:%d %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var days := 3
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--days="):
			days = int(a.substr(7))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(0.6).timeout
	await _frames(2)

func check(ok: bool, what: String, got: String) -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("FREIGHTQA %s %s | %s" % ["PASS" if ok else "FAIL", what, got])

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("freight_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("FREIGHTSHOT %s %s" % [p, img.get_size()])

func fnd(scope: Node, nm: String) -> Node:
	return scope.find_child(nm, true, false) if scope != null else null

## Every visible text of the page inside the viewport (a phone must not push the page off the screen).
func on_screen(where: String, scope: Control) -> void:
	var vr: Rect2 = root.get_visible_rect().grow(1)
	# v023-econphone: the economy panel fits every window now (a phone gets the phone layout: panel inside the margin,
	# the page in one vertical scroll), so the panel inside the view is a check (it was KNOWN before).
	var pr: Rect2 = scope.get_global_rect()
	check(vr.encloses(pr), where + " econ panel inside the view", "panel %s view %s" % [pr, root.get_visible_rect().size])
	if not vr.encloses(pr):
		vr = pr.grow(1)
	var bad: Array = []
	var n := 0
	for c in scope.find_children("*", "Control", true, false):
		if not ((c is Label) or (c is Button)) or not c.is_visible_in_tree() or String(c.text).strip_edges() == "":
			continue
		var sc = c.get_parent()
		var clipped := false
		while sc != null and sc != scope:
			if sc is ScrollContainer:
				clipped = true
				break
			sc = sc.get_parent()
		if clipped:
			continue                     # the list scrolls: its rows may sit below the fold
		n += 1
		var xf: Transform2D = c.get_global_transform_with_canvas()
		var r := Rect2(xf.origin, c.size * xf.get_scale())
		if not vr.encloses(r):
			bad.append("%s '%s' %s" % [c.name, String(c.text).left(30), r])
	check(bad.is_empty(), where + " texts on screen", "%d texts, %d off: %s" % [n, bad.size(), "; ".join(bad.slice(0, 5))])

func _run() -> void:
	await _frames(20)
	s = Sim.new()
	s.new_game(7)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var e = s.colony.econ
	if e == null or not e.chartered():
		check(false, "chartered town", "no charter")
		_finish()
		return
	for d in days:
		for i in Defs.DAY_TICKS:
			s.step()
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	await settle()
	main.open_econ()
	await settle()
	var es = main.econ_screen
	# lane simp-a: the tab shows once there is a carrier, a line or a booking (EUI.tab_has_content), hidden before
	check(es.tab_shown("freight") == EUI.tab_has_content(es._snap, "freight"), "Freight tab follows its content after the charter",
		"tab_shown=%s content=%s" % [str(es.tab_shown("freight")), str(EUI.tab_has_content(es._snap, "freight"))])
	# Prices: freight's row (bottom of the list)
	es.show_page("prices")
	await settle()
	var pr = es.pages.prices
	var frow = fnd(pr, "Price_freight")
	check(frow != null and frow.is_visible_in_tree(), "Prices lists freight", "row %s" % ("visible" if frow != null and
		frow.is_visible_in_tree() else "hidden/missing"))
	var sc: Array = pr.find_children("*", "ScrollContainer", true, false)
	if not sc.is_empty():
		(sc[0] as ScrollContainer).scroll_vertical = 100000
	await settle()
	await shot("prices")
	# Freight, empty (the real game today)
	es.show_page("freight")
	await settle()
	var pg = es.pages.freight
	check(fnd(pg, "NoCarriers").is_visible_in_tree() and fnd(pg, "NoLines").is_visible_in_tree(), "empty notes",
		"carriers %d lines %d" % [e.freight.co_st.size(), e.freight.ln_co.size()])
	on_screen("empty", es.panel)
	await shot("empty")
	# Freight with a carrier (hook)
	var co: int = e.freight.found(0)
	var l1: int = e.freight.add_line(co, 0, 2, 12, true) if co >= 0 else -1
	var l2: int = e.freight.add_line(-1, 1, 1, 30, true)
	e._snap_dirty = true
	print("FREIGHTQA hook company %d line %d town line %d" % [co, l1, l2])
	for i in Defs.DAY_TICKS / 24:
		s.step()
	await settle()
	var crow = fnd(pg, "Carrier_%d" % co)
	check(co >= 0 and crow != null and crow.is_visible_in_tree() and String(EconPhone.parts(crow).get_child(0).text) == e.freight.company_name(co),
		"carrier row", "co %d row '%s'" % [co, String(EconPhone.parts(crow).get_child(0).text) if crow != null else "missing"])
	check(fnd(pg, "Line_%d" % l2) != null and String(EconPhone.parts(fnd(pg, "Line_%d" % l2)).get_child(1).text) == "The town", "town line row",
		"line %d" % l2)
	on_screen("carrier", es.panel)
	await shot("carrier")
	_finish()

func _finish() -> void:
	if errs.count > 0:
		check(false, "script errors", "%d logged" % errs.count)
	print("FREIGHTQA SUMMARY pass=%d fail=%d shots=%d errors=%d res=%s" % [npass, nfail, nshot, errs.count, tag])
	quit(0 if nfail == 0 and errs.count == 0 else 1)
