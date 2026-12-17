extends RefCounted
## Lane fs-tech (friends build): the Research screen fits the window however long the research queue is, and every
## card row can be reached. Play gate 49946897482 (fs-rc): with a long queue the status line ("Next: " + every queued
## name, no clip) widened the TechPanel past a 1280 window (TreeScroll 1886 -> 3024 px, Stop / Clear queue off-screen,
## 17 shift+click misses on off-window cards). HUD shots (fs-rc): the bottom card row (Boatbuilding, Seafaring) sat
## half under the sideways scrollbar at 1280x720 and 1920x1080.
## Each case: a fresh sim, 0 / 3 / 12 queued cards (12 also researching one), the screen laid out the way frames would.

const Sim = preload("res://sim/sim.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const TechScreen = preload("res://ui/tech_screen.gd")

## 1280x720 and 1920x1080 are the friends' sizes (the tree is taller than the room there: the side bar shows);
## 1366x768 / 1280x800 / 1600x900 give the tree more room (the side bar shows less, or not at all).
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1366, 768), Vector2i(1280, 800), Vector2i(1600, 900)]
const QUEUES := [0, 3, 12]

# --- helpers (as tests/test_uifix_screens.gd) -----------------------------------------------------------

static func _sort(n: Node) -> void:
	if n is Container and (n as Control).is_visible_in_tree():
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

static func _resize(n: Node) -> void:
	if n is Control and not (n.get_parent() is Container):
		var c := n as Control
		var b := c.offset_bottom
		c.offset_bottom = b + 1.0
		c.offset_bottom = b
	for ch in n.get_children():
		_resize(ch)

static func _layout(n: Node) -> void:
	for i in 4:
		_sort(n)
		for l: Label in n.find_children("*", "Label", true, false):
			l.get_minimum_size()
			l.update_minimum_size()
		_resize(n)
	_sort(n)

static func _scale(n: Node) -> void:
	for sc in n.find_children("ThemeScaler", "", true, false):
		sc._check()

## A sim with `n` cards queued (the first n not done, in tree order); with n > 3 one more card is being researched.
static func _sim(n: int):
	var s = Sim.new()
	s.new_game(4242)
	var tech = s.colony.tech
	var ids: Array = []
	for node in tech.nodes():
		var id := String(node.id)
		if not tech.unlocked(id):
			ids.append(id)
	if n > 3:
		for id in ids:
			if tech.available(id):
				tech.current = id
				ids.erase(id)
				break
	tech.queue = ids.slice(0, n)
	return s

static func _inside(t, what: String, r: Rect2, area: Rect2) -> void:
	t.check(r.position.x >= area.position.x - 0.5 and r.position.y >= area.position.y - 0.5
			and r.end.x <= area.end.x + 0.5 and r.end.y <= area.end.y + 0.5,
		"%s: %s is not inside %s" % [what, r, area])

## The scroll's visible area: its rect less the scrollbars that show.
static func _view(sc: ScrollContainer) -> Rect2:
	var view := sc.get_global_rect()
	var hb := sc.get_h_scroll_bar()
	var vb := sc.get_v_scroll_bar()
	if hb.visible:
		view.size.y -= maxf(hb.size.y, hb.get_combined_minimum_size().y)
	if vb.visible:
		view.size.x -= maxf(vb.size.x, vb.get_combined_minimum_size().x)
	return view

# --- tests ---------------------------------------------------------------------------------------------

## The queue part of the status line: at most 3 names, then "+N more"; the full queue goes in the tooltip.
func scene_test_tech_fit_status_names_at_most_three(t) -> void:
	for n in QUEUES + [1, 4]:
		var s = _sim(n)
		var tech = s.colony.tech
		var txt: String = TechScreen.next_text(tech)
		if n == 0:
			t.check(txt == "" and TechScreen.full_queue_text(tech) == "", "empty queue: '%s'" % txt)
			continue
		t.check(txt.begins_with("Next: "), "queue %d: '%s'" % [n, txt])
		var body := txt.trim_prefix("Next: ")
		if n > 3:
			var more := " +%d more" % (n - 3)
			t.check(body.ends_with(more), "queue %d: '%s' does not end with '%s'" % [n, txt, more])
			body = body.trim_suffix(more)
		var names := body.split(", ")
		t.check(names.size() == mini(n, 3), "queue %d: %d names in '%s'" % [n, names.size(), txt])
		for i in names.size():
			t.check(names[i] == tech.name_of(tech.queue[i]), "queue %d: name %d '%s'" % [n, i, names[i]])
		var tip: String = TechScreen.full_queue_text(tech)
		for q in tech.queue:
			t.check(tip.contains(tech.name_of(q)), "queue %d: tooltip lacks %s" % [n, q])

## At every size and queue length: the panel, Stop and Clear queue stay inside the window above the menu bar; the
## status label never sets the panel's width; scrolled to the bottom (and to the right) the last row / column is
## fully inside the scroll's visible area, clear of both scrollbars.
func scene_test_tech_fit_panel_and_last_row(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		for n: int in QUEUES:
			var what := "tech %s q%d" % [vp, n]
			var s = _sim(n)
			var sv := SubViewport.new()
			sv.size = vp
			t.root.add_child(sv)
			var ts = TechScreen.new()
			sv.add_child(ts)
			_scale(ts)
			ts.open(s)
			ts.refresh(s)
			_layout(ts.root)
			var win := Rect2(Vector2.ZERO, Vector2(vp.x, float(vp.y) - GameMenuBar.reserve_px(Vector2(vp))))
			_inside(t, what + " panel", ts.panel.get_global_rect(), win)
			for b: Button in [ts.stop_btn, ts.clear_btn]:
				if b.visible:
					_inside(t, what + " " + b.name, b.get_global_rect(), win)
			t.check(ts.status.get_combined_minimum_size().x <= ts.tree_scroll.size.x + 0.5,
				"%s: status min width %.0f > tree view %.0f" % [what, ts.status.get_combined_minimum_size().x, ts.tree_scroll.size.x])
			if n > 0:
				t.check(ts.status.text.contains(TechScreen.next_text(s.colony.tech)), "%s: status '%s'" % [what, ts.status.text])
			var sc: ScrollContainer = ts.tree_scroll
			var hb := sc.get_h_scroll_bar()
			var vb := sc.get_v_scroll_bar()
			# Opened (scrolled to the top): the view ends under a whole row, so no card straddles the sideways bar
			var top_view := _view(sc)
			for c: Control in ts.cards.values():
				var r := c.get_global_rect()
				t.check(r.end.y <= top_view.end.y + 0.5 or r.position.y >= top_view.end.y - 0.5,
					"%s: at the top, %s %s straddles the view's bottom %.0f (half under the sideways bar)" % [
						what, c.name, r, top_view.end.y])
			# the panel keeps its height when the view is trimmed to whole rows (the pad takes the rest)
			if vb.visible:
				t.check(ts.panel.get_global_rect().end.y >= win.end.y - 2.0 * GameTheme.ui_scale - 2.5,
					"%s: panel %s shrank above the bar top %.0f" % [what, ts.panel.get_global_rect(), win.end.y])
			sc.scroll_vertical = int(vb.max_value)
			sc.scroll_horizontal = int(hb.max_value)
			_layout(ts.root)
			var view := _view(sc)
			var low: Control = null
			var right: Control = null
			for c: Control in ts.cards.values():
				if low == null or c.get_global_rect().end.y > low.get_global_rect().end.y:
					low = c
				if right == null or c.get_global_rect().end.x > right.get_global_rect().end.x:
					right = c
			var diag := "view %s scroll %s (h %s %d/%d page %d, v %s %d/%d page %d) tree min %s" % [
				view, sc.get_global_rect(), hb.visible, sc.scroll_horizontal, int(hb.max_value), int(hb.page),
				vb.visible, sc.scroll_vertical, int(vb.max_value), int(vb.page), ts.tree.get_combined_minimum_size()]
			t.check(low.get_global_rect().end.y <= view.end.y + 0.5 and low.get_global_rect().position.y >= view.position.y - 0.5,
				"%s: last row %s (%s) not clear of the scrollbar: %s" % [what, low.name, low.get_global_rect(), diag])
			t.check(right.get_global_rect().end.x <= view.end.x + 0.5,
				"%s: last column %s (%s) not clear of the side bar: %s" % [what, right.name, right.get_global_rect(), diag])
			if n == 12:
				print("TECHFIT %s %s" % [what, diag])
			ts.close()
			sv.get_parent().remove_child(sv)
			sv.free()
			GameTheme.ui_scale = keep
