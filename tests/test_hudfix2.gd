extends RefCounted
## Lane hudfix2 (12-05): the HUD draw cache wires each node once, the recent strip sits on the bar's row (not
## over the tiles below the hero) and the map's colony outline is not a 1 px line across the map. The road tool
## test's fixed world: tests/test_hudfix2_road.gd.

const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const MapView = preload("res://game/map_view.gd")
const Contract = preload("res://ui/contract.gd")

static func _sort(n: Node) -> void:
	if n is Container:
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Connections of `sig` on `n` that call `target`.
static func _conns(n: Object, sig: StringName, target: Callable) -> int:
	var k := 0
	for c in n.get_signal_connection_list(sig):
		if c.callable == target:
			k += 1
	return k

# --- bug 1: "Signal 'draw' is already connected ... mark_dirty" ------------------------------------------

## Godot parents a tooltip popup (a Window holding a label) to the hovered control; any subtree added under a
## cached control, or a cached control re-entering the tree, used to be wired twice: 3 engine errors each (the
## runner counts them, so this test fails on the old _watch) and one more child_entered_tree hook each time.
func scene_test_hudfix2_cache_watch_wires_once(t) -> void:
	var m = t._new_main()
	var hc = m.hud_colony
	var dirty: Callable = hc.mark_dirty
	# a tooltip-like popup under a menu slot (what a hover does)
	var pop := PopupPanel.new()
	var tip := Label.new()
	pop.add_child(tip)
	hc.menu_bar.slots[0].add_child(pop)
	t.check(_conns(tip, &"draw", dirty) == 0, "a popup's label is wired into the HUD cache (it renders itself)")
	# a plain subtree (panel + label) under the pack box
	var p := PanelContainer.new()
	var l := Label.new()
	p.add_child(l)
	hc.pack_box.get_child(0).add_child(p)
	t.check(_conns(l, &"draw", dirty) == 1 and _conns(l, &"visibility_changed", dirty) == 1 \
		and _conns(l, &"item_rect_changed", dirty) == 1, "a new grandchild is not wired exactly once")
	t.check(p.child_entered_tree.get_connections().size() == 1 and l.child_entered_tree.get_connections().size() == 1,
		"child hooks stacked: %d, %d" % [p.child_entered_tree.get_connections().size(), l.child_entered_tree.get_connections().size()])
	# a cached control leaving and re-entering the tree
	var inner: Node = hc.pack_box.get_child(0)
	hc.root.remove_child(hc.pack_box)
	hc.root.add_child(hc.pack_box)
	t.check(inner.child_entered_tree.get_connections().size() == 1, "re-entering stacked a child hook: %d" % inner.child_entered_tree.get_connections().size())
	t.check(_conns(hc.pack_label, &"draw", dirty) == 1, "pack label wired %d times" % _conns(hc.pack_label, &"draw", dirty))
	# still watched: a change marks the cache dirty
	hc._dirty = 0
	l.visible = false
	t.check(hc._dirty > 0, "a change under the pack box no longer marks the cache dirty")
	p.queue_free()
	pop.queue_free()
	m.queue_free()

# --- bug 2: the recent strip over the tiles below the hero ---------------------------------------------

## With a full strip (9 buildings) the strip sits on the bar's row, left of the bar, clear of the bar and the
## health bar (survival_hud: 131..6 art px left of centre, 58..76 above the bottom), and nothing of the
## bottom cluster reaches above the side row (76 art px) any more. Art px from the screen bottom / centre.
func scene_test_hudfix2_recent_strip_on_bar_row(t) -> void:
	var m = t._new_main()
	var hc = m.hud_colony
	var ids: Array = []
	for e in Contract.catalog_all():
		var id := String(e.get("id", ""))
		if Contract.is_buildable(id) and ids.size() < 9:
			ids.append(id)
	for id in ids:
		m.set_hand(id)
	t.check(m.recent.size() == 1 and hc.menu_bar.recent_box.visible, "off-hand slot (lane qol: one) not shown: %s" % [m.recent])
	for i in 2:
		_sort(hc.root)
		hc._layout()
	var k := float(GameTheme.ui_scale)
	var vp: Vector2 = hc.root.get_viewport_rect().size
	var cx := vp.x * 0.5
	var sr: Rect2 = hc.menu_bar.recent_box.get_global_rect()
	var br: Rect2 = hc.menu_bar.bar.get_global_rect()
	var top := (vp.y - sr.position.y) / k               # art px above the bottom
	var right := (cx - sr.end.x) / k                    # art px left of the centre (its right edge)
	var left := (cx - sr.position.x) / k
	t.check(top <= 76.0, "recent strip top %.1f art px above the bottom: over the side row (old: ~111)" % top)
	t.check(sr.end.x <= br.position.x - 2.0 * k, "strip %s overlaps the bar %s" % [sr, br])
	var hp := Rect2(Vector2(cx - 131.0 * k, vp.y - 76.0 * k), Vector2(125.0 * k, 18.0 * k))
	t.check(not sr.intersects(hp), "strip %s overlaps the health bar %s" % [sr, hp])
	t.check(left <= 320.0 - 2.0, "strip left end %.1f art px left of the centre: off a 640-art-px screen" % left)
	t.check(right >= 117.0, "strip right edge %.1f" % right)
	# the column above the bar holds only the hand's name now: below the side row
	var col_top: float = (vp.y - hc._hotbar_col.get_global_rect().position.y) / k
	t.check(col_top <= 58.0, "bottom column reaches %.1f art px up (into / over the side row)" % col_top)
	# readable: the same 24-art-px wells as the bar
	var w0: Rect2 = hc.menu_bar._recent_slots[0].get_global_rect()
	t.check(is_equal_approx(w0.size.y, hc.menu_bar.slots[0].get_global_rect().size.y), "recent wells smaller than the bar's")
	# the tip / panel avoid it
	t.check(hc._hotbar_rect().encloses(sr), "the HUD's bottom-cluster rect leaves the strip out")
	m.set_hand("")
	m.recent = []
	m._sync_hand()
	t.check(not hc.menu_bar.recent_box.visible, "off-hand slot shown while empty")
	m.queue_free()

# --- bug 3: the map's 1 px vertical line ----------------------------------------------------------------

## The line was the colony's build-radius square (white 25 %, 1 px), drawn on every map frame: 2 x 64 tiles
## across, so at 3..8 px per tile only one or two of its sides were on screen (cloud shots: x = 960 +- 64 x ppt
## at 1080p). It now shows only while a building is being placed from the map, on whole pixels.
func scene_test_hudfix2_map_colony_outline_only_when_placing(t) -> void:
	var m = t._new_main()
	m.open_map()
	var v = m.map_view
	v.ghost = []
	t.check(not v.colony_outline_rect().has_area(), "colony outline drawn with nothing being placed")
	v.ghost = ["campfire", m.sim.colony.home, true]
	var r: Rect2 = v.colony_outline_rect()
	t.check(r.has_area(), "no colony outline while placing")
	t.check(is_equal_approx(r.size.x, roundf(2.0 * Defs.COLONY_RADIUS * v.ppt)) and is_equal_approx(fposmod(r.position.x, 1.0), 0.5),
		"outline %s not the radius square on whole px (ppt %s)" % [r, v.ppt])
	v.ghost = []
	m.close_map()
	m.queue_free()
