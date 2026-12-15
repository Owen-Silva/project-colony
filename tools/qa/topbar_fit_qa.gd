extends SceneTree
## Lane v023-topbar: the top resource bar (ui/colony_hud.gd _res_bar, _fit_bar, top_rect) and the speed/zoom badge
## (badge_rect, ui/hud.gd status_label) in a running colony (citizens + wage jobs on), game paused, at 1280x720,
## 393x852, 320x568 and 1920x1080, then with every good at 10,000+ at 1280x720 and 1920x1080 (the ticker scrolls):
##   - the bar lies inside the window;
##   - every visible label in the bar shows its whole text (each line's width fits its rect, no ellipsis, inside the
##     bar and the window);
##   - badge_rect() and the real badge label never meet the bar; neither meets the minimap or the clock card;
##   - the ticker (when it scrolls, at rest) never shows a good cut at its left or right edge.
## Prints the bar and badge rects at each size ("TOPBAR RECT"), PASS / FAIL lines, "TOPBAR summary: N pass, M fail"
## and "TOPBAR GATE OK" (0 fails). Shots: topbar-<w>.png, topbar-<w>-bigstock.png.
##   xvfb-run ... godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/topbar_fit_qa.gd --no-title -- --out=shots

const QA = preload("res://tools/qa/qa_lib.gd")
const Sim = preload("res://sim/sim.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const GameTheme = preload("res://ui/game_theme.gd")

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
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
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
	print("TOPBAR %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

## "" when `l` shows its whole text inside `bar` and `view`, else why not.
func _cut(l: Label, bar: Rect2, view: Rect2) -> String:
	var r := l.get_global_rect()
	if l.text.contains("…") or l.text.contains("..."):
		return "ellipsis '%s'" % l.text
	var f: Font = l.get_theme_font("font")
	var fs := l.get_theme_font_size("font_size")
	for line in l.text.split("\n"):
		var w := f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if w > r.size.x + 1.0:
			return "'%s' needs %.0f px, has %.0f" % [line, w, r.size.x]
	if not view.grow(0.5).encloses(r):
		return "'%s' %s leaves the window %s" % [l.text.replace("\n", " / "), r, view]
	if not bar.grow(0.5).encloses(r):
		return "'%s' %s leaves the bar %s" % [l.text.replace("\n", " / "), r, bar]
	return ""

func _labels(n: Node, acc: Array) -> Array:
	for c in n.get_children():
		if c is Label and (c as Label).is_visible_in_tree() and (c as Label).text != "":
			acc.append(c)
		if c is Control:
			_labels(c, acc)
	return acc

## The ticker's goods shown cut at either end of its window (at rest): [] = none. Mirrors TickerView._draw: item x in
## the strip minus the scroll offset (and once more a loop on for the wrapped copy); `shown_w` (when the view has
## it) = how much of the window it draws at rest.
func _ticker_cut(h) -> Array:
	var tv = h._tick_view
	var bad: Array = []
	if tv == null or not tv.is_visible_in_tree() or not tv.scrolls():
		return bad
	var o := floorf(float(tv.off))
	var w: float = tv.size.x
	var sw = tv.get("shown_w")
	if sw != null and float(sw) > 0.0:
		w = minf(w, float(sw))
	var loop: float = tv.loop_w
	for c in h._tick_strip.get_children():
		if not (c is Control) or not (c as Control).visible:
			continue
		var x0: float = (c as Control).position.x
		var x1: float = x0 + (c as Control).size.x
		for sh in [-loop, 0.0, loop]:
			var s0: float = x0 - o + sh
			var s1: float = x1 - o + sh
			var seen := minf(s1, w) - maxf(s0, 0.0)
			if seen > 0.5 and (s0 < -0.5 or s1 > w + 0.5):
				bad.append("item %.0f..%.0f shows %.0f of %.0f" % [s0, s1, seen, s1 - s0])
	return bad

func _at(sz: Vector2i, tag: String) -> void:
	await qa.set_window(sz)
	await qa.frames(20)
	await qa.wait(1.2)                   # the people / storage poll (CIT_POLL_MS) and the ticker's (TICK_POLL_MS)
	await qa.frames(10)
	var h = main.hud_colony
	var tv = h._tick_view
	if tv != null and tv.scrolls() and tv.has_method("at_rest"):
		await qa.until(func(): return tv.at_rest(), 8.0)
	var view := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var t := "%dx%d%s" % [sz.x, sz.y, "" if tag == "" else " " + tag]
	var bar: Rect2 = h.top_rect()
	var badge: Rect2 = h.badge_rect()
	var sl: Label = main.hud.status_label
	var slr: Rect2 = sl.get_global_rect() if sl != null and sl.is_visible_in_tree() and sl.text != "" else Rect2()
	var mm: Rect2 = main.minimap.get_global_rect() if main.minimap is Control and main.minimap.is_visible_in_tree() else Rect2()
	var card: Rect2 = main.hud_survival.card_rect() if main.hud_survival != null else Rect2()
	print("TOPBAR RECT %s view %s bar %s badge_rect %s badge_label %s '%s' minimap %s card %s ui_scale %d" % [t, view.size,
		bar, badge, slr, sl.text if sl != null else "", mm, card, GameTheme.ui_scale])
	check(t + ": bar shows", bar.has_area(), str(bar))
	check(t + ": bar inside the window", view.grow(0.5).encloses(bar), "bar %s view %s" % [bar, view.size])
	var cuts: Array = []
	var n := 0
	for l: Label in _labels(h._res_bar, []):
		n += 1
		var why := _cut(l, bar, view)
		if why != "":
			cuts.append("%s: %s" % [l.name, why])
	check(t + ": every bar label shows its whole text", cuts.is_empty() and n > 0, "%d labels; %s" % [n, str(cuts)])
	var texts: Array = []
	for l: Label in _labels(h._res_bar, []):
		texts.append(l.text.replace("\n", " / "))
	print("TOPBAR TEXT %s %s" % [t, str(texts)])
	check(t + ": badge_rect clear of the bar", not badge.intersects(bar), "badge %s bar %s" % [badge, bar])
	check(t + ": badge label clear of the bar", not slr.intersects(bar), "label %s bar %s" % [slr, bar])
	check(t + ": bar clear of the minimap and the clock card", not bar.intersects(mm) and not bar.intersects(card),
		"bar %s minimap %s card %s" % [bar, mm, card])
	check(t + ": badge clear of the minimap and the clock card", not badge.intersects(mm) and not badge.intersects(card)
		and not slr.intersects(mm) and not slr.intersects(card), "badge %s label %s minimap %s card %s" % [badge, slr, mm, card])
	var tc := _ticker_cut(h)
	check(t + ": no ticker good cut at the window's ends", tc.is_empty(), "scrolls %s off %.1f w %.0f: %s" % [
		str(tv.scrolls()) if tv != null else "-", float(tv.off) if tv != null else -1.0,
		tv.size.x if tv != null else -1.0, str(tc.slice(0, 4))])
	await qa.shot("topbar-%d%s" % [sz.x, "" if tag == "" else "-" + tag])

func _run() -> void:
	await qa.frames(10)
	var ok: bool = await qa.until(func(): return main.sim != null and main.hud_colony != null and main.hud != null, 30.0)
	check("game running", ok)
	if not ok:
		_end()
		return
	await qa.wait(3.0)
	var s = main.sim
	check("citizens and wage jobs on", UiApi.on(s) and UiApi.jobs_on(s), "citizens %s jobs %s" % [UiApi.on(s), UiApi.jobs_on(s)])
	for i in 6:                          # ~4 game minutes: families form, people take jobs
		for j in 1200:
			s.step()
		await qa.frames(1)
	s.paused = true
	await qa.frames(10)
	var was: Vector2i = root.size
	for sz in [Vector2i(1280, 720), Vector2i(393, 852), Vector2i(320, 568), Vector2i(1920, 1080)]:
		if sz.x == 393:
			# Reach the phone sizes through 1024x600 (ui scale 1, like 393 and 320), so the phone sizes are a resize
			# with no scale change: the path that left the bar beside the clock card, running off the right edge.
			await qa.set_window(Vector2i(1024, 600))
			await qa.wait(0.5)
		await _at(sz, "")
	# The lead's case (smallfix-lines-after.png): every good at 10,000+ at desktop sizes, so the ticker scrolls.
	var c = s.colony
	var st0: Array = c.stock.duplicate()
	var cit = UiApi.cit(s)               # citizens on: the bar shows the public share (cit.pub), so raise that too
	var pub0: Array = [] if cit == null else Array(cit.pub).duplicate()
	for r in c.stock.size():
		c.stock[r] = 10000 + 7 * r
		if cit != null and r < cit.pub.size():
			cit.pub[r] = 10000 + 7 * r
	main.hud_colony.poll_now()
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		await _at(sz, "bigstock")
	for r in st0.size():
		c.stock[r] = st0[r]
	for r in pub0.size():
		cit.pub[r] = pub0[r]
	await qa.set_window(was)
	_end()

func _end() -> void:
	print("TOPBAR summary: %d pass, %d fail" % [passes, fails])
	print("TOPBAR GATE OK" if fails == 0 else "TOPBAR GATE BAD")
	quit(0 if fails == 0 else 1)
