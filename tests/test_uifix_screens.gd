extends RefCounted
## Lane uifix-screens (QA run 1: V-1, V-2, V-3, V-4, V-5, V-10). At 1280x720, 1366x768 and 1920x1080, with a
## sandbox-like stock (every good at 5 digits, storage 1,000,000): the Research, Overview, Storage and Trade panels
## stay on screen and above the menu bar (GameMenuBar.reserve_px); their long lists scroll and the last row can be
## reached; every Build picker group is visible without scrolling; the area right-click menu opens clear of the
## menu bar and the bottom HUD cluster (health + pack bar); the Trade table's numbers sit in aligned columns with
## a gap before the -/+ buttons.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const Overview = preload("res://ui/overview.gd")
const StorageScreen = preload("res://ui/storage_screen.gd")
const Inventory = preload("res://ui/inventory.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const AreaMenu = preload("res://ui/area_menu.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]

# --- helpers -------------------------------------------------------------------------------------------

static func _sort(n: Node) -> void:
	if n is Container and (n as Control).is_visible_in_tree():
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

## Lays a screen out the way frames would (several passes: a resize can change what a scroll or flow wants).
## Each pass also re-measures every Label (a word-wrapped label keeps the height it measured at its first, tiny,
## width until asked again) and re-sizes every anchored Control outside a container (a Control shrinks back to a
## smaller minimum size in a deferred call): frames do both, a synchronous test does not.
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

## The sandbox's stock: every good at 5 digits, capacity 1,000,000.
static func _rich_sim():
	var s = Sim.new()
	s.new_game(4242)
	s.colony.sandbox = true
	for r in Defs.RES_COUNT:
		s.colony.stock[r] = 10006 + r * 7
	return s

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

## Screen px from the top of the screen to the top of the menu bar's reserve.
static func _bar_top(vp: Vector2) -> float:
	return vp.y - GameMenuBar.reserve_px(vp)

static func _check_fits(t, what: String, vp: Vector2, c: Control) -> void:
	var r := c.get_global_rect()
	var top := _bar_top(vp)
	t.check(r.position.x >= -0.5 and r.position.y >= -0.5 and r.end.x <= vp.x + 0.5,
		"%s at %s: panel %s leaves the screen" % [what, vp, r])
	t.check(r.end.y <= top + 0.5, "%s at %s: panel %s runs into the menu bar (bar top %.0f)" % [what, vp, r, top])

## The nearest ScrollContainer above `c` (below `stop`), or null.
static func _scroll_of(c: Node, stop: Node) -> ScrollContainer:
	var p := c.get_parent()
	while p != null and p != stop:
		if p is ScrollContainer:
			return p
		p = p.get_parent()
	return null

## `c` (inside scroll `sc`) can be scrolled into view: its bottom (content coords) is within the scroll's range.
static func _check_reachable(t, what: String, sc: ScrollContainer, c: Control) -> void:
	var content := sc.get_child(0) as Control
	for ch in sc.get_children():
		if ch is Control and not (ch is ScrollBar):
			content = ch
			break
	var bottom := c.get_global_rect().end.y - content.get_global_rect().position.y
	var bar := sc.get_v_scroll_bar()
	var reach := maxf(sc.size.y, bar.max_value)
	t.check(bottom <= reach + 1.0, "%s: last row ends %.0f px down, the scroll reaches %.0f" % [what, bottom, reach])
	if bottom > sc.size.y + 1.0:
		t.check(sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED, "%s: rows hidden and no scrollbar" % what)

# --- V-1: Research panel --------------------------------------------------------------------------------

func scene_test_uifix_tech_panel_fits_above_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _rich_sim()
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ts = TechScreen.new()
		sv.add_child(ts)
		_scale(ts)
		ts.open(s)
		_layout(ts.root)
		_check_fits(t, "tech", Vector2(vp), ts.panel)
		var sc := _scroll_of(ts.tree, ts.panel)
		t.check(sc != null, "tech at %s: the card tree is not in a scroll" % vp)
		if sc != null:
			var last: Control = null
			for c in ts.cards.values():
				if last == null or (c as Control).get_global_rect().end.y > last.get_global_rect().end.y:
					last = c
			_check_reachable(t, "tech at %s" % vp, sc, last)
		_check_fits(t, "tech Stop button", Vector2(vp), ts.stop_btn)
		ts.close()
		_done(sv, keep)

# --- V-2: People overview --------------------------------------------------------------------------------

func scene_test_uifix_overview_fits_and_buildings_scroll(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _rich_sim()
	var c = s.colony
	var crate = c.buildings[0]
	for kind in ["house", "house", "storage", "woodcutter", "quarry", "forager", "farm", "farm", "sawmill", "mill",
			"bakery", "weaver", "mason", "research_hut", "well", "smelter", "mine", "power_pole", "machine_shop"]:
		var done := false
		for r in range(3, 30):
			for oy in range(-r, r + 1, 2):
				for ox in range(-r, r + 1, 2):
					if done or maxi(absi(ox), absi(oy)) != r:
						continue
					var id: int = c.place(kind, int(crate.x) + ox, int(crate.y) + oy)
					if id > 0:
						c.debug_complete(id)
						done = true
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ov = Overview.new()
		sv.add_child(ov)
		_scale(ov)
		ov.open(s)
		_layout(ov.root)
		_check_fits(t, "overview", Vector2(vp), ov.panel)
		var close: Label = null
		for l in ov.panel.find_children("*", "Label", true, false):
			if (l as Label).text == Overview.FOOTER_OFF:
				close = l
		t.check(close != null, "overview: no close hint")
		if close != null:
			_check_fits(t, "overview close hint", Vector2(vp), close)
		var sc := _scroll_of(ov._bld_grid, ov.panel)
		t.check(sc != null and sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED,
			"overview at %s: the Buildings card has no scroll" % vp)
		if sc != null:
			var cells: Array = ov._bld_grid.get_children()
			_check_reachable(t, "overview buildings at %s" % vp, sc, cells[cells.size() - 1])
		ov._cards.custom_minimum_size.x = vp.x + 100
		ov._fit()
		_layout(ov.root)
		_check_fits(t, "wide overview", Vector2(vp), ov.panel)
		t.check(ov.body.get_h_scroll_bar().visible, "wide cards can scroll at %s" % vp)
		ov.close()
		_done(sv, keep)

# --- V-3: Build picker ------------------------------------------------------------------------------------

## Lane nits-2: a group of tiles is as narrow as its rows allow, so two groups stand side by side where they can.
func test_picker_groups_are_as_narrow_as_their_rows_allow(t) -> void:
	for c: Array in [[[87, 71, 65], 162, 140], [[51, 48, 48, 48, 48], 155, 152], [[53, 70], 127, 127], [[60], 60, 60]]:
		var w: float = Inventory._tight_width(c[0], float(c[1]))
		t.check(w == float(c[2]), "tiles %s in %d: %.0f wide, want %d" % [c[0], c[1], w, c[2]])
		t.check(Inventory._flow_rows(c[0], w) == Inventory._flow_rows(c[0], float(c[1])), "tiles %s: as many rows as before" % [c[0]])

func scene_test_uifix_picker_every_group_visible_with_big_stock(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _rich_sim()
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var inv = Inventory.new()
		inv.reserve_art = GameMenuBar.RESERVE_ART
		sv.add_child(inv)
		_scale(inv)
		inv.open(s)
		inv.fit_to(Vector2(vp))
		var got: Vector2 = inv.panel.get_combined_minimum_size()
		t.check(got.y <= _bar_top(Vector2(vp)), "picker at %s: panel %s taller than the space above the bar" % [vp, got])
		inv.panel.size = got
		_layout(inv.panel)
		inv._on_scroll_resized()
		_layout(inv.panel)
		var sc: ScrollContainer = inv.scroll
		var cb: Control = inv.catalog_box
		var bottom := 0.0
		var names: Array = []
		for block: Control in cb.get_children():
			if block.find_child("Heading_Defence", false, false) == null:   # lane v021-simp-build: the Defence group
				bottom = maxf(bottom, block.position.y + block.get_combined_minimum_size().y)   # (last) may scroll
			names.append((block.get_child(0) as Label).text)
		t.check(names.has("Power"), "picker: no Power group (%s)" % [names])
		var row_w := ""                       # diagnostics: which stock row sets the side column's width
		for l: Label in inv._stock_labels:
			var row := l.get_parent() as Control
			if row.visible:
				row_w += "%s=%.0f " % [(row.get_child(1) as Label).text, row.get_combined_minimum_size().x]
		t.check(bottom <= sc.size.y + 1, "picker at %s with 5-digit stock: groups %.0f px tall, %.0f visible (Power below the fold; catalog w %.0f, side w %.0f, rows %s)" % [vp, bottom, sc.size.y, sc.size.x, inv._side.size.x, row_w])
		# Lane fs-int (f): the note pointing to Build mode for docks / outposts sits whole in the header, under the hint.
		var mn: Label = inv.more_note
		t.check(mn != null and mn.is_visible_in_tree() and mn.text.contains("docks") and mn.text.contains("outposts")
			and mn.text.contains("Build mode"), "picker at %s: no 'docks ... outposts: in Build mode' note" % vp)
		if mn != null:
			var pr: Rect2 = inv.panel.get_global_rect()
			t.check(pr.grow(0.5).encloses(mn.get_global_rect()) and mn.get_global_rect().end.y <= sc.get_global_rect().position.y + 0.5,
				"picker at %s: note %s not whole in the header of %s" % [vp, mn.get_global_rect(), pr])
		inv.close()
		_done(sv, keep)

# --- V-4: Storage screen -----------------------------------------------------------------------------------

func scene_test_uifix_storage_fits_and_both_lists_scroll(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _rich_sim()
	var crate = s.colony.buildings[0]
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var ss = StorageScreen.new()
		sv.add_child(ss)
		_scale(ss)
		ss.open(s, int(crate.id))
		_layout(ss.root)
		_check_fits(t, "storage", Vector2(vp), ss.panel)
		_check_fits(t, "storage Deposit all", Vector2(vp), ss.deposit_all_btn)
		var last := Defs.RES_COUNT - 1
		var pack_sc := _scroll_of(ss.pack_count[last], ss.panel)
		var store_sc := _scroll_of(ss.store_count[last], ss.panel)
		t.check(pack_sc != null and not pack_sc.is_ancestor_of(ss.store_count[0]),
			"storage at %s: the Pack list has no scroll of its own" % vp)
		t.check(store_sc != null and not store_sc.is_ancestor_of(ss.pack_count[0]),
			"storage at %s: the Storage list has no scroll of its own" % vp)
		if pack_sc != null:
			_check_reachable(t, "storage pack at %s" % vp, pack_sc, ss.dep_all[last])
			t.check(pack_sc.get_global_rect().end.y <= ss.deposit_all_btn.get_global_rect().position.y + 0.5,
				"storage at %s: the Pack list runs under Deposit all" % vp)
		if store_sc != null:
			_check_reachable(t, "storage stock at %s" % vp, store_sc, ss.take10[last])
		ss.close()
		_done(sv, keep)

# --- V-10 (+ the fit rule): Trade --------------------------------------------------------------------------

func scene_test_uifix_trade_fits_and_columns_align(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = _rich_sim()
	s.colony.stock[Defs.Res.LOGS] = 123456          # 6 digits: still in the column
	s.colony.stock[Defs.Res.STONE] = 7
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var tr = TradeScreen.new()
		sv.add_child(tr)
		_scale(tr)
		tr.open(s)
		_layout(tr.root)
		_check_fits(t, "trade", Vector2(vp), tr.panel)
		var k := float(GameTheme.scale_for(Vector2(vp)))
		for left in [true, false]:                # one lever table at a time (TradeScreen._left_col), shown rows only
			var xs := {}
			for r in Defs.RES_COUNT:
				if TradeScreen._left_col(r) != left:
					continue
				var lv: Dictionary = tr.levers[r]
				var have: Label = lv.have
				if not have.is_visible_in_tree():
					continue
				var minus: Button = lv.minus
				var plus: Button = lv.plus
				var hr := have.get_global_rect()
				var text_w := have.get_theme_font(&"font").get_string_size(have.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
					have.get_theme_font_size(&"font_size")).x
				t.check(text_w <= hr.size.x + 0.5, "trade at %s: '%s' wider than its column" % [vp, have.text])
				t.check(minus.get_global_rect().position.x - hr.end.x >= 3.0 * k - 0.5,
					"trade at %s: %s '%s' touches the - button (gap %.0f px)" % [vp, Defs.RES_NAMES[r], have.text,
					minus.get_global_rect().position.x - hr.end.x])
				for key in ["have", "minus", "plus", "sell"]:
					var x := (lv[key] as Control).get_global_rect().position.x
					if not xs.has(key):
						xs[key] = x
					t.check(absf(xs[key] - x) < 0.5, "trade at %s: %s column zig-zags at %s (%.0f vs %.0f)" % [vp, key,
						Defs.RES_NAMES[r], x, xs[key]])
		tr.close()
		_done(sv, keep)

# --- V-5: area right-click menu -----------------------------------------------------------------------------

func scene_test_uifix_area_menu_clear_of_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var v := Vector2(vp)
		var sv := _viewport(t, vp)
		var am = AreaMenu.new()
		sv.add_child(am)
		_scale(am)
		var k := float(GameTheme.scale_for(v))
		# the bottom HUD cluster: health bar (left of the centre) + pack bar (right of it), 77 art px up, over the bar
		var cluster := Rect2(v.x / 2 - 131 * k, v.y - 77 * k, 262 * k, 77 * k)
		for at: Vector2 in [Vector2(v.x / 2, v.y / 2 + 10 * k), Vector2(v.x / 2, v.y - 90 * k), Vector2(v.x / 2 - 60 * k, v.y - 40 * k),
				Vector2(v.x - 4, v.y - 4), Vector2(4, v.y - 4), Vector2(4, 4), Vector2(v.x / 2 + 100 * k, v.y * 0.6)]:
			am.open(at)
			am.set_state("chop", 128, 2, false, 1, true, 0)
			var r: Rect2 = am.card.get_global_rect()
			t.check(r.position.x >= -0.5 and r.position.y >= -0.5 and r.end.x <= v.x + 0.5,
				"area menu at %s, cursor %s: card %s off screen" % [vp, at, r])
			t.check(r.end.y <= _bar_top(v) + 0.5, "area menu at %s, cursor %s: card %s covers the menu bar" % [vp, at, r])
			t.check(not r.grow(-0.5).intersects(cluster), "area menu at %s, cursor %s: card %s covers the health / pack bar" % [vp, at, r])
			am.close()
		_done(sv, keep)
