extends SceneTree
## Lane fs-tech: the Research screen (ui/tech_screen.gd) with a long queue (12 queued + one being researched) in a
## running game, opened with R, at the window size it is started at (cloud_techfit.sh runs 1280x720 and 1920x1080):
##   - the panel lies inside the window, above the menu bar; Stop and Clear queue show, inside the panel;
##   - the status line names at most 3 queued cards ("+N more"), fits the tree's width; the tooltip lists them all;
##   - at scroll 0 no card row is cut by the bottom of the tree's view (the horizontal scrollbar);
##   - the same with the mouse on a card in the last whole row (its description shows below the tree).
## Prints TECHQA PASS / FAIL lines, "TECHQA summary: N pass, M fail" and "TECHQA GATE OK|BAD".
## Shots: techfit-<w>.png (mouse off the tree), techfit-<w>-hover.png.
##   godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/techfit_qa.gd --no-title -- --out=shots

const QA = preload("res://tools/qa/qa_lib.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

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
	print("TECHQA %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func _inside(r: Rect2, area: Rect2) -> bool:
	return area.grow(0.5).encloses(r)

## The scroll's visible area: its rect less the scrollbars that show.
func _view(sc: ScrollContainer) -> Rect2:
	var view := sc.get_global_rect()
	if sc.get_h_scroll_bar().visible:
		view.size.y -= maxf(sc.get_h_scroll_bar().size.y, sc.get_h_scroll_bar().get_combined_minimum_size().y)
	if sc.get_v_scroll_bar().visible:
		view.size.x -= maxf(sc.get_v_scroll_bar().size.x, sc.get_v_scroll_bar().get_combined_minimum_size().x)
	return view

## Cards cut by the view's bottom edge, and the lowest card wholly inside it (null when none).
func _cut_cards(ts) -> Array:
	var view := _view(ts.tree_scroll)
	var cut: Array = []
	var low: Control = null
	for id in ts.cards:
		var c: Control = ts.cards[id]
		if not c.is_visible_in_tree():
			continue
		var r := c.get_global_rect()
		if r.position.y < view.end.y - 0.5 and r.end.y > view.end.y + 0.5:
			cut.append("%s %s" % [id, r])
		elif r.end.y <= view.end.y + 0.5 and r.position.x >= view.position.x and r.end.x <= view.end.x:
			if low == null or r.end.y > low.get_global_rect().end.y:
				low = c
	return [cut, low]

func _checks(ts, t: String) -> void:
	var win := Rect2(Vector2.ZERO, Vector2(root.size))
	var pr: Rect2 = ts.panel.get_global_rect()
	check(t + ": panel inside the window", _inside(pr, win), "panel %s win %s" % [pr, win])
	for b: Button in [ts.stop_btn, ts.clear_btn]:
		var br := b.get_global_rect()
		check(t + ": %s shows inside the panel" % b.text, b.is_visible_in_tree() and _inside(br, pr) and _inside(br, win),
			"visible %s rect %s panel %s" % [b.is_visible_in_tree(), br, pr])
	var st: Label = ts.status
	var tech = main.sim.colony.tech
	var names := 0
	for q in tech.queue:
		if st.text.contains(tech.name_of(q)):
			names += 1
	check(t + ": status names at most 3 queued, '+N more'", names <= TechScreen.NEXT_SHOWN
		and st.text.contains("+%d more" % (tech.queue.size() - TechScreen.NEXT_SHOWN)), "'%s'" % st.text)
	check(t + ": status fits the tree's width", st.get_global_rect().end.x <= pr.end.x + 0.5
		and st.get_combined_minimum_size().x <= ts.tree_scroll.size.x + 0.5,
		"status %s min %.0f tree w %.0f" % [st.get_global_rect(), st.get_combined_minimum_size().x, ts.tree_scroll.size.x])
	var all_in := true
	for q in tech.queue:
		all_in = all_in and st.tooltip_text.contains(tech.name_of(q))
	check(t + ": the tooltip lists the whole queue", all_in, "%d queued" % tech.queue.size())
	var cc := _cut_cards(ts)
	var sc: ScrollContainer = ts.tree_scroll
	check(t + ": no card row cut by the view's bottom (scrollbar)", (cc[0] as Array).is_empty(),
		"view %s scroll %s v %d/%d h-bar %s: %s" % [_view(sc), sc.get_global_rect(), sc.scroll_vertical,
		int(sc.get_v_scroll_bar().max_value), sc.get_h_scroll_bar().visible, str(cc[0])])
	print("TECHQA RECT %s win %s panel %s scroll %s view %s status '%s'" % [t, win.size, pr, sc.get_global_rect(),
		_view(sc), st.text])

func _run() -> void:
	await qa.frames(10)
	var ok: bool = await qa.until(func(): return main.sim != null and main.hud != null and main.tech_screen != null, 30.0)
	check("game running", ok)
	if not ok:
		_end()
		return
	await qa.wait(2.0)
	var s = main.sim
	s.paused = true
	var tech = s.colony.tech
	var ids: Array = []
	for node in tech.nodes():
		var id := String(node.id)
		if not tech.unlocked(id):
			ids.append(id)
	for id in ids:
		if tech.available(id):
			tech.current = id
			ids.erase(id)
			break
	tech.queue = ids.slice(0, 12)
	check("12 queued + one researching", tech.queue.size() == 12 and tech.current != "", "queue %d current '%s'" % [
		tech.queue.size(), tech.current])
	var w := root.size.x
	await qa.point(Vector2(root.size) - Vector2(4, 4))
	await qa.tap(KEY_R)
	var ts = main.tech_screen
	ok = await qa.until(func(): return ts.is_open(), 2.0)
	check("R opens the tech screen", ok)
	if not ok:
		_end()
		return
	ts.refresh(s)
	await qa.frames(6)
	_checks(ts, "%d" % w)
	await qa.shot("techfit-%d" % w)
	var low = _cut_cards(ts)[1]
	if check("%d: a whole card in the view" % w, low != null):
		await qa.point((low as Control).get_global_rect().get_center())
		await qa.frames(6)
		_checks(ts, "%d hover %s" % [w, ts.hovered])
		await qa.shot("techfit-%d-hover" % w)
	await qa.tap(KEY_R)
	check("%d: R closes the tech screen" % w, await qa.until(func(): return not ts.is_open(), 1.0))
	_end()

func _end() -> void:
	print("TECHQA summary: %d pass, %d fail" % [passes, fails])
	print("TECHQA GATE OK" if fails == 0 else "TECHQA GATE BAD")
	quit(0 if fails == 0 else 1)
