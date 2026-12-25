extends SceneTree
## Probe: a page with its news strip open, in the real game, played with real wheel and mouse events.
const Ed = preload("res://tests/test_edminister.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const UL = preload("res://tests/test_ui_left.gd")
const NV = preload("res://tests/test_news_view.gd")
var main
var qa
var s
var g
var out := "strip_out"
var news := ""

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func say(x: String) -> void:
	print("SP " + x.replace("\n", " / "))

func strip_of(scr) -> Control:
	return scr.panel.find_child("NewsRoom", true, false) as Control

func up_news(on: bool, scr) -> void:
	var st := strip_of(scr)
	if on:
		if (st != null and not st.visible) or (st == null and not main.hud.toast_box.visible):
			quiet()
			main.hud.toast(news, [], 600000)
			await qa.wait(0.35)
	else:
		quiet()
	await qa.frames(3)

func quiet() -> void:
	if main.hud.has_method("clear_news"):
		main.hud.clear_news()
	main.hud._toast_until = 0

## Under the news box (v0.3.1 has no strip: the news stands on the page).
func under_news(c: Control) -> bool:
	return main.hud.toast_box.is_visible_in_tree() and main.hud.toast_box.get_global_rect().has_point(c.get_global_rect().get_center())

## What of `c` the mouse and the eye can get at: cut by every box round it that clips; empty when a box round it is not drawn.
func seen(c: Control) -> Rect2:
	var r := c.get_global_rect()
	var p: Node = c
	while p is Control:
		if (p as Control).modulate.a <= 0.0:
			return Rect2()
		if p != c and ((p as Control).clip_contents or p is ScrollContainer):
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return r.intersection(root.get_visible_rect())

func things(n: Node, path: String, into: Dictionary) -> void:
	for i in n.get_child_count():
		var c := n.get_child(i)
		var at := "%s/%d" % [path, i]
		if c is ScrollBar:
			continue
		if c is Control and (c as Control).is_visible_in_tree():
			if c is BaseButton or (c is Label and String(c.text).strip_edges() != ""):
				into[at] = c
		things(c, at, into)

func sig(scr) -> int:
	var d := {}
	things(scr.panel, "", d)
	var a := []
	for k in d:
		a.append([k, (d[k] as Control).get_global_rect().position])
	return hash(a)

func name_of(c: Control) -> String:
	return "%s'%s'" % [c.name if not String(c.name).begins_with("@") else c.get_class(), str(c.get("text")).left(24)]

func hits(c: Control) -> bool:
	await qa.point(c.get_global_rect().get_center())
	var h: Control = root.gui_get_hovered_control()
	return h != null and (h == c or c.is_ancestor_of(h))


func lists(n: Node, into: Array) -> void:
	for c in n.get_children():
		if c is ScrollContainer and c.is_visible_in_tree() and seen(c).has_area():
			into.append(c)
		lists(c, into)

func note(scr, got: Dictionary) -> void:
	var d := {}
	things(scr.panel, "", d)
	for k in d:
		var c: Control = d[k]
		if not is_instance_valid(c):
			continue
		got.all[k] = name_of(c)
		if c is BaseButton:
			got.but[k] = true
		var v := seen(c)
		if under_news(c):
			got.under[k] = true
			continue
		if v.size.y >= c.size.y - 1.0 and v.size.x >= c.size.x - 1.0:
			got.whole[k] = true
		if c is BaseButton and not got.hit.has(k) and int(got.tries.get(k, 0)) < 4 and v.has_point(c.get_global_rect().get_center()):
			got.tries[k] = int(got.tries.get(k, 0)) + 1
			if await hits(c):
				got.hit[k] = true

## The wheel over the middle of every list, down to its end and back up; a list that only comes into view inside another
## one is wheeled there too, where it stands. Everything is looked at after each notch.
func turn(scr, on: bool, l: Control, up: bool, got: Dictionary) -> void:
	var still := 0
	for i in 250:
		if not is_instance_valid(l) or not seen(l).has_area():
			return
		await up_news(on, scr)
		await note(scr, got)
		var was := sig(scr)
		await qa.wheel(seen(l).get_center(), up)
		await qa.frames(2)
		got.notches += 1
		still = still + 1 if sig(scr) == was else 0
		if still >= 3:
			return

func sweep(scr, on: bool) -> Dictionary:
	var got := {all = {}, but = {}, hit = {}, whole = {}, under = {}, tries = {}, down_only = 0, notches = 0, lists = 0}
	await up_news(on, scr)
	await note(scr, got)
	var ls := []
	lists(scr.panel, ls)
	var done := ls.duplicate()
	for l in ls:
		await turn(scr, on, l, true, got)
		await turn(scr, on, l, false, got)
		got.down_only = got.hit.size()
		var more := []
		lists(scr.panel, more)
		for m in more:
			if m in done:
				continue
			done.append(m)
			say("  a list came into view inside another one: %s seen %s of %s" % [m.name, seen(m).size, m.size])
			await turn(scr, on, m, false, got)
			await turn(scr, on, m, true, got)
		await turn(scr, on, l, true, got)
	got.lists = done.size()
	if scr == main.tech_screen:
		await sideways(scr, on, got)
	return got

## The tree's own bar, dragged with the mouse. If the bar is not in view the wheel is turned down until it is.
func sideways(scr, on: bool, got: Dictionary) -> void:
	var ts: ScrollContainer = scr.tree_scroll
	var bar := ts.get_h_scroll_bar()
	await up_news(on, scr)
	say("  sideways bar as the page stands: seen %s of %s, at %d" % [seen(bar), bar.get_global_rect(), bar.value])
	if bar.value > 0.0 and seen(bar).size.y >= bar.size.y - 1.0:      # the sweep before left it at the right end: back by finger
		var q := bar.get_global_rect()
		var from := bar.value
		await finger(Vector2(q.position.x + q.size.x * (bar.value + bar.page * 0.5) / bar.max_value, q.get_center().y), Vector2(q.position.x + 1.0, q.get_center().y))
		say("  sideways bar: finger drags %d -> %d" % [from, bar.value])
		await turn(scr, on, ts, true, got)
		await turn(scr, on, ts, false, got)
	for step in 9:
		await up_news(on, scr)
		var n := 0
		while bar.is_visible_in_tree() and seen(bar).size.y < bar.size.y - 1.0 and n < 40:
			await up_news(on, scr)
			await qa.wheel(seen(ts).get_center(), false)
			await qa.frames(2)
			n += 1
		if not bar.is_visible_in_tree() or not seen(bar).has_area():
			say("  sideways bar: drawn %s, seen %s after %d notches: NOT TO BE HAD" % [bar.is_visible_in_tree(), seen(bar), n])
			return
		var r := bar.get_global_rect()
		var was := bar.value
		var x := r.position.x + r.size.x * (bar.value + bar.page * 0.5) / bar.max_value
		await qa.drag(Vector2(x, r.get_center().y), Vector2(minf(x + r.size.x * 0.12, r.end.x - 2.0), r.get_center().y))
		await qa.frames(3)
		say("  sideways bar: whole after %d notches down, dragged %d -> %d of %d" % [n, was, bar.value, bar.max_value - bar.page])
		await turn(scr, on, ts, true, got)
		await turn(scr, on, ts, false, got)
		if bar.value == was:
			return

## A finger: the system makes mouse events of it, as on a touch screen.
func finger(a: Vector2, b: Vector2) -> void:
	var e := InputEventScreenTouch.new()
	e.position = a
	e.pressed = true
	Input.parse_input_event(e)
	await qa.frames(2)
	for i in range(1, 9):
		var d := InputEventScreenDrag.new()
		d.position = a.lerp(b, i / 8.0)
		d.relative = (b - a) / 8.0
		Input.parse_input_event(d)
		await qa.frames(1)
	var u := InputEventScreenTouch.new()
	u.position = b
	Input.parse_input_event(u)
	await qa.frames(2)

func how(c: Control) -> String:
	if not is_instance_valid(c) or not c.is_visible_in_tree():
		return "GONE"
	if under_news(c):
		return "UNDER THE NEWS"
	var v := seen(c)
	return "whole" if v.size.y >= c.size.y - 1.0 else ("HIDDEN" if not v.has_area() else "CUT %d of %d" % [v.size.y, c.size.y])

## The lowest button of the page's lists is held (or pressed and let go) when short news comes, which then turns long.
func held(sz: Vector2i, title: String, scr, open: Callable) -> void:
	for let_go: bool in [false, true]:
		open.call()
		quiet()
		await qa.wait(0.6)
		var b: BaseButton = NV._lowest(scr) if scr.is_open() else null
		if b == null:
			say("HELD %dx%d %s: no button there (open %s)" % [sz.x, sz.y, title, scr.is_open()])
			if scr.is_open():
				scr.close()
			continue
		var hits := [0]
		if let_go:
			for c in b.pressed.get_connections():
				b.pressed.disconnect(c.callable)
		b.pressed.connect(func(): hits[0] += 1)
		var n := name_of(b)
		await qa.press(b.get_global_rect().get_center())
		if let_go:
			await qa.release()
		var res := []
		for msg: String in [UL.SHORT, UL.LONG]:
			main.hud.toast(msg, [], 600000)
			await process_frame
			await process_frame
			var first := how(b)
			await qa.wait(0.3)
			res.append("%s (2nd frame %s)" % [how(b), first])
		await qa.shot("%s_%d_%s_%s" % [tag, sz.x, title, "pressed" if let_go else "held"])
		if not let_go:
			await qa.release()
		say("HELD %dx%d %s %s %s: short %s, long %s, clicks %d" % [sz.x, sz.y, title, "pressed" if let_go else "held", n, res[0], res[1], hits[0]])
		quiet()
		if scr.is_open():
			scr.close()
		await qa.frames(4)

func names(got: Dictionary, k: String) -> Array:
	var out := []
	for id in got.all:
		if got.but.has(id) == (k == "hit") and not got[k].has(id):
			out.append(got.all[id])
	return out

func page(sz: Vector2i, title: String, scr, open: Callable) -> void:
	open.call()
	await qa.wait(0.6)
	if not scr.is_open():
		say("PAGE %s %s: NOT OPEN" % [sz, title])
		return
	for on: bool in [false, true]:
		var got: Dictionary = await sweep(scr, on)
		var st := strip_of(scr)
		say("PAGE %dx%d %s news=%s strip=%s: lists %d notches %d, buttons %d met %d (after the way down %d), lines %d whole %d; NOT met %s; NOT whole %s" % [sz.x, sz.y, title, on,
			"none" if st == null else str(st.visible), got.lists, got.notches, got.but.size(), got.hit.size(), got.down_only, got.all.size() - got.but.size(),
			got.whole.keys().filter(func(k): return not got.but.has(k)).size(), names(got, "hit").slice(0, 14), names(got, "whole").slice(0, 6)])
		await qa.shot("%s_%d_%s_%s" % [tag, sz.x, title, "news" if on else "quiet"])
	await up_news(false, scr)
	if scr.is_open():
		scr.close()
	await qa.frames(4)

var tag := "new"
func _run() -> void:
	tag = OS.get_environment("SP_TAG")
	news = UL.LONG
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(Vector2i(320, 568))
	await qa.wait(3.0)
	s = Ed._town(43)
	Ed._fund(s.colony.econ)
	main._attach(s)
	s.paused = true
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	main.cit_ui.sync()
	await qa.wait(1.0)
	for sz: Vector2i in [Vector2i(568, 320), Vector2i(393, 852), Vector2i(1280, 720)]:
		await qa.set_window(sz)
		await qa.wait(1.0)
		await page(sz, "research", main.tech_screen, func(): main.tech_screen.open(s))
		if sz.x == 1280:
			break
		for p: Array in [["overview", main.overview, func(): main.overview.open(s)], ["people", main.cit_ui.people, func(): main.cit_ui.people.open()],
				["research", main.tech_screen, func(): main.tech_screen.open(s)], ["government", main.cit_ui.gov, func(): main.cit_ui.gov.open()],
				["economy", main.econ_screen, func(): main.econ_screen.open(s)], ["trade", main.trade_screen, func(): main.trade_screen.open(s)],
				["army", main.army_screen, func(): main.army_screen.open(s)]]:
			await held(sz, p[0], p[1], p[2])
	say("PLAY ENDED")
	quit()
