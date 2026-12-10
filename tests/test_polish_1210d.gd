extends RefCounted
## Lane polish-1210d (QA 12-10, rc2): the Colony overview's Buildings list scrolls inside its card at 1280x720,
## 1366x768 and 2560x1440, and its scrollbar must not cover the last column: the "Workers" header and every "n / m"
## value (two-digit m too, "12 / 12") end left of the bar, unsqueezed. The polish-1210c win holds: the card row still
## fits with no body scroll, and the Families card's Immigration buttons + pull line show.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Overview = preload("res://ui/overview.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(2560, 1440)]

static func _sort(n: Node) -> void:
	if n is Container and (n as Control).is_visible_in_tree():
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

static func _layout(n: Node) -> void:
	for i in 3:
		_sort(n)
		for l: Label in n.find_children("*", "Label", true, false):
			l.get_minimum_size()
			l.update_minimum_size()
		_resize(n)
	_sort(n)

static func _resize(n: Node) -> void:
	if n is Control and not (n.get_parent() is Container):
		var c := n as Control
		var b := c.offset_bottom
		c.offset_bottom = b + 1.0
		c.offset_bottom = b
	for ch in n.get_children():
		_resize(ch)

static func _viewport(t, vp: Vector2i) -> SubViewport:
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	return sv

static func _scale(n: Node) -> void:
	for sc in n.find_children("ThemeScaler", "", true, false):
		sc._check()

static func _done(sv: SubViewport, keep: int) -> void:
	sv.get_parent().remove_child(sv)
	sv.free()
	GameTheme.ui_scale = keep

## Citizens on and every good in stock: the tallest middle column (as polish-1210c and the s3 shots).
static func _s3_like_sim():
	var keep: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = keep
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 300 + r * 7
	return s

## What the Buildings list reads (building_counts: kind / done / workers): the crate, one of every kind with a worker,
## and six staffed farms ("12 / 12"). Long enough to scroll at every size; placing real ones near home runs out of
## reachable ground and the stage-3 kinds are locked in a fresh world.
class FakeColony extends RefCounted:
	var buildings: Array = []
	func _init() -> void:
		buildings.append({"kind": "crate", "done": true})
		for kind in Defs.BUILD_ORDER + Defs.BUILD_ORDER_S3:
			if kind != "farm":
				buildings.append({"kind": kind, "done": true, "workers": 1})
		for i in 6:
			buildings.append({"kind": "farm", "done": true, "workers": 2})
		buildings.append({"kind": "house", "done": false})

func scene_test_polish_1210d_buildings_scrollbar_clears_last_column(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _s3_like_sim()
	var fake := FakeColony.new()
	var counts := Overview.building_counts(fake)
	t.check(counts.has("farm") and int(counts["farm"][3]) == 12 and int(counts["farm"][2]) == 12,
		"the test list has a staffed farm row with a two-digit cap (%s)" % [counts.get("farm", [])])
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ov = Overview.new()
		sv.add_child(ov)
		_scale(ov)
		ov.open(s)
		var fam = ov.panel.find_child("FamiliesPanel", true, false)
		if fam != null:
			fam.refresh(s)
		ov._fill_buildings(fake)
		_layout(ov.root)
		ov._fit()
		_layout(ov.root)
		var sc: ScrollContainer = ov.bld_scroll
		var bar: VScrollBar = sc.get_v_scroll_bar()
		var grid: GridContainer = ov._bld_grid
		t.check(bar.visible and grid.get_combined_minimum_size().y > sc.size.y + 0.5,
			"%s: the Buildings list scrolls (list %.0f px, shown %.0f, bar %s)"
				% [vp, grid.get_combined_minimum_size().y, sc.size.y, bar.visible])
		# where ScrollContainer puts its bar: flush right, its combined min width (the bar's own rect is stale in this
		# headless harness: run 3 read it anchored to a zero-width scroll, at the scroll's left edge minus its width)
		var bar_x := sc.get_global_rect().end.x - bar.get_combined_minimum_size().x
		var gr := grid.get_global_rect()
		t.check(gr.end.x <= bar_x - 0.5, "%s: the grid ends at %.1f, the scrollbar starts at %.1f" % [vp, gr.end.x, bar_x])
		t.check(gr.size.x >= grid.get_combined_minimum_size().x - 0.5,
			"%s: the grid is squeezed (%.1f < %.1f)" % [vp, gr.size.x, grid.get_combined_minimum_size().x])
		var cells: Array = grid.get_children()
		var head: Label = null
		var twelve := false
		for i in range(3, cells.size(), 4):   # the last column: "Workers" + every "n / m"
			var l := cells[i] as Label
			if l == null:
				continue
			if i == 3:
				head = l
			twelve = twelve or l.text.ends_with(" / 12")
			var r := l.get_global_rect()
			t.check(r.end.x <= bar_x - 0.5 and r.size.x >= l.get_minimum_size().x - 0.5,
				"%s: last column '%s' at %s (min width %.1f) runs under the scrollbar at %.1f"
					% [vp, l.text, r, l.get_minimum_size().x, bar_x])
		t.check(head != null and head.text == "Workers", "%s: the last column's header is Workers" % vp)
		t.check(twelve, "%s: a Workers value with a two-digit cap ('n / 12') is in the list" % vp)
		# polish-1210c holds: the card row fits with no body scroll and the Immigration row + pull line show
		var want: float = ov._cards.get_combined_minimum_size().y
		t.check(want <= ov.body.size.y + 0.5, "%s: the cards need %.0f px, the body shows %.0f (it scrolls)" % [vp, want, ov.body.size.y])
		var pr: Rect2 = ov.panel.get_global_rect()
		t.check(pr.position.x >= -0.5 and pr.end.x <= vp.x + 0.5, "%s: overview panel %s on screen" % [vp, pr])
		if fam != null:
			var bottom: float = ov.body.get_global_rect().end.y
			for nm in ["Policy_open", "Policy_limited", "Policy_closed", "Pull"]:
				var c: Control = fam.find_child(nm, true, false)
				t.check(c != null and c.is_visible_in_tree() and c.get_global_rect().end.y <= bottom + 0.5,
					"%s: Families %s shown above %.0f" % [vp, nm, bottom])
		else:
			t.check(false, "%s: the Families card is in the overview" % vp)
		ov.close()
		_done(sv, keep)
