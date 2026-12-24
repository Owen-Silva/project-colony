extends RefCounted
## Lane nits-3: small faults of narrow windows (1024x768 is 512 art px across, 960x540 is 960). One test per fault; each is
## red when its own screen's file is put back (tools/qa/cloud_nits_3_red.sh). Uses no name that is new in the lane.

const Defs = preload("res://sim/defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const CD = preload("res://tests/test_civ_desk.gd")
const TC = preload("res://tests/test_civ_diplo.gd")

const WIDE := Vector2i(1280, 720)
const SMALL := Vector2i(1024, 768)

func _main_at(t, vp: Vector2i):
	var m = load("res://tests/test_toast_screens.gd").new()._main_at(t, vp)
	m.hud_survival.close_help()
	return m

func _scale(m) -> void:
	for sc in m.find_children("ThemeScaler", "", true, false):
		sc._check()

func _resize(m, vp: Vector2i) -> void:
	m.get_parent().size = vp
	_scale(m)

## One idle frame's layout. A scene test runs inside one frame, where the engine never gets to it: every least size is asked
## again (a wrapped label only learns its height from its new width), what hangs on anchors drops the size its old content
## forced on it, and the containers sort, parents first.
func _lay(n: Node) -> void:
	for c: Control in n.find_children("*", "Control", true, false):
		c.update_minimum_size()
	for c: Control in n.find_children("*", "Control", true, false):
		if c is ScrollContainer:
			c.get_minimum_size()
		if not c.get_parent() is Container:
			c.offset_right += 1.0
			c.offset_right -= 1.0
	Rig._sort(n)

## The chain of parts that makes `c` as wide (axis 0) or as tall (axis 1) as it is, for a failed check.
func _why(c: Control, axis: int) -> String:
	var out := PackedStringArray()
	while c != null and out.size() < 14:
		out.append("%s:%d" % [c.get_class() if String(c.name).begins_with("@") else String(c.name), c.get_combined_minimum_size()[axis]])
		var big: Control = null
		for ch in c.get_children():
			if ch is Control and ch.visible and (big == null or ch.get_combined_minimum_size()[axis] > big.get_combined_minimum_size()[axis]):
				big = ch
		if big == null and "text" in c:
			out.append("'%s'" % String(c.text).left(60))
		c = big
	return " > ".join(out)

## What a list lets through, one direction at a time: where it cannot scroll, only what stands in it and in the lists
## around it; where it can, everything.
func _inner(clip: Rect2, sc: ScrollContainer) -> Rect2:
	var r := clip.intersection(sc.get_global_rect())
	if sc.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		r.position.x = -1e6
		r.size.x = 2e6
	if sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		r.position.y = -1e6
		r.size.y = 2e6
	return r

## Every shown word, button and list under `n` that reaches past the window, or past a list that cannot scroll that way.
func _past(n: Node, clip: Rect2, out: Array) -> Array:
	for ch in n.get_children():
		if ch is CanvasItem and not (ch as CanvasItem).visible:
			continue
		var c2 := clip
		if ch is Control:
			var c := ch as Control
			var r := c.get_global_rect()
			var said: bool = (c is Label or c is Button) and c.text != ""
			if (said or c is BaseButton or c is ScrollContainer) and r.has_area():
				var side := r.position.x < clip.position.x - 1.0 or r.end.x > clip.end.x + 1.0
				var tall := r.position.y < clip.position.y - 1.0 or r.end.y > clip.end.y + 1.0
				if side or tall:
					out.append("%s '%s' %s" % [c.name, c.text if "text" in c else "", Rect2i(r)])
			if c is ScrollContainer:
				c2 = _inner(clip, c)
			elif c.clip_contents:
				continue
		_past(ch, c2, out)
	return out

## Open the page wide, make the window small and wide again with the page open. `turn` fills the page again; `views` are
## the tabs to walk (one callable each), `more` more small windows. Small: all of it stands in the window, clear of the menu
## bar. Wide again: the desktop page, as it was.
func _page(t, nm: String, screen: Callable, open: Callable, views: Array, turn: Callable, more: Array = []) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, WIDE)
	var scr = screen.call(m)
	open.call(m)
	t.check(scr.is_open(), nm + ": open")
	var lay := func() -> void:
		var last := Rect2()
		var same := 0
		for i in 40:                                 # until the page stands still
			turn.call(m)
			_lay(scr.root)
			var r: Rect2 = scr.panel.get_global_rect()
			same = same + 1 if r == last else 0
			last = r
			if same >= 4:
				break
		t.check(same >= 4, nm + ": the page never stands still")
	var was := []
	for v: Callable in views:
		v.call(m)
		lay.call()
		was.append(scr.panel.get_global_rect())
	for vp: Vector2i in [SMALL, Vector2i(960, 540), Vector2i(1024, 600)] + more:
		_resize(m, vp)
		var win := Rect2(Vector2.ZERO, Vector2(vp))
		for i in views.size():
			views[i].call(m)
			lay.call()
			var r: Rect2 = scr.panel.get_global_rect()
			t.check(win.grow(1.0).encloses(r), "%s %d at %s: the page %s is past the window: %s" % [nm, i, vp, Rect2i(r), _why(scr.panel, 0 if r.size.x > win.size.x else 1)])
			var room := vp.y - GameMenuBar.reserve_px(Vector2(vp))
			t.check(r.end.y <= room + 1.0, "%s %d at %s: the page %s lies over the menu bar (its room starts at %d)" % [nm, i, vp, Rect2i(r), room])
			var out := _past(scr.panel, win, [])
			t.check(out.is_empty(), "%s %d at %s: past the edge: %s" % [nm, i, vp, out.slice(0, 4)])
	_resize(m, WIDE)
	for i in views.size():
		views[i].call(m)
		lay.call()
		t.check(not EconPhone.touched(scr.panel), "%s %d: wide again, but not the desktop rows" % [nm, i])
		t.check(scr.panel.get_global_rect().is_equal_approx(was[i]), "%s %d: wide again %s, it was %s: %s" % [nm, i, scr.panel.get_global_rect(), was[i], _why(scr.panel, 1)])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_n3_trade_stands_in_a_small_window(t) -> void:
	_page(t, "Trade", func(m): return m.trade_screen, func(m): m.trade_screen.open(m.sim), [func(_m): pass],
		func(m): m.trade_screen.refresh(m.sim))

## The goods list keeps the room of its whole bar at any height. The engine counts only the theme's thin bar, and only while
## it shows: the bar lay on the Buy column.
func scene_test_n3_trade_bar_covers_no_button(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, WIDE)
	var s = m.trade_screen
	s.open(m.sim)
	for vp: Vector2i in [SMALL, Vector2i(393, 852)]:
		_resize(m, vp)
		for i in 6:
			s.refresh(m.sim)
			_lay(s.root)
		var list: ScrollContainer = s.lever_scroll
		var rows: float = s._lever_cols.get_combined_minimum_size().x
		var bar: float = list.get_v_scroll_bar().get_combined_minimum_size().x
		t.check(bar >= 8.0 * GameTheme.ui_scale, "%s: the bar is %d wide" % [vp, bar])
		list.size.y = 4000.0
		var need := list.get_minimum_size().x
		t.check(need >= rows + bar, "%s: the goods list asks for %d, its rows need %d and the bar %d" % [vp, need, rows, bar])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_n3_army_stands_in_a_small_window(t) -> void:
	var views := []
	for i in load("res://ui/army_screen.gd").TABS.size():
		views.append(func(m): m.army_screen.show_tab(i))
	_page(t, "Army", func(m): return m.army_screen, func(m): m.army_screen.open(m.sim), views, func(m): m.army_screen._refresh(true))

## A row too long for the list wraps, and its own room for the bar went on to the next line: the bar lay on the Watchtower's
## Place button.
func scene_test_n3_army_bar_covers_no_button(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, WIDE)
	var s = m.army_screen
	s.open(m.sim)
	for vp: Vector2i in [SMALL, Vector2i(393, 852), Vector2i(960, 1080)]:
		_resize(m, vp)
		var seen := 0
		for i in s.TABS.size():
			s.show_tab(i)
			for j in 6:
				s._refresh(true)
				_lay(s.root)
			var edge: float = s.scroll.get_global_rect().end.x - 8.0 * GameTheme.ui_scale
			for b: Button in s.body.find_children("*", "Button", true, false):
				if b.is_visible_in_tree():
					seen += 1
					var end := b.get_global_rect().end.x
					t.check(end <= edge + 0.5, "%s, %s: %s ends at %d, the bar starts at %d" % [vp, s.TABS[i], b.name, end, edge])
		t.check(seen > 5, "%s: %d buttons seen" % [vp, seen])
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_n3_research_stands_in_a_small_window(t) -> void:
	var views := []
	for st in [1, 3, 5]:
		views.append(func(m): m.tech_screen.show_stage(st))
	_page(t, "Research", func(m): return m.tech_screen, func(m): m.tech_screen.open(m.sim), views, func(m): m.tech_screen._fit())

func scene_test_n3_people_stand_in_a_small_window(t) -> void:
	_page(t, "People", func(m): return m.cit_ui.people, func(m): m.cit_ui.people.open(),
		[func(m): m.cit_ui.people.show_side("families"), func(m): m.cit_ui.people.show_side("notables")], func(m): m.cit_ui.people.refresh(),
		[Vector2i(393, 852)])

## An upright phone has the height for every line of a family's Work and Doing next (the wide page stops at 5 and 2).
func scene_test_n3_people_show_every_line_on_a_phone(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = _main_at(t, WIDE)
	var p = m.cit_ui.people
	p.open()
	var caps := [p.d.work.max_lines_visible, p.d.plan.max_lines_visible]
	t.check(caps[0] > 0 and caps[1] > 0, "the wide page keeps its caps: %s" % [caps])
	_resize(m, Vector2i(393, 852))
	for k: String in ["work", "plan"]:
		var l: Label = p.d[k]
		for i in 6:
			p.refresh()
			l.get_parent().visible = true
			l.text = "Adult: looking for work, Crafting 20 Novice, School\n".repeat(4).strip_edges()    # 4 people, 2 lines each
			if p.has_method("_fit"):                      # the page before the lane has none
				p.call("_fit")
			_lay(p.root)
		t.check(l.get_line_count() > 5, "%s: long enough to be cut: %d lines" % [k, l.get_line_count()])
		t.check(l.get_visible_line_count() == l.get_line_count(), "%s shows %d of its %d lines" % [k, l.get_visible_line_count(), l.get_line_count()])
		var r: Rect2 = p.panel.get_global_rect()
		t.check(r.end.y <= 852 - GameMenuBar.reserve_px(Vector2(393, 852)) + 1.0, "%s: the page %s lies over the menu bar" % [k, Rect2i(r)])
	_resize(m, WIDE)
	p.refresh()
	t.check([p.d.work.max_lines_visible, p.d.plan.max_lines_visible] == caps, "wide again: the caps are back")
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_n3_picker_stands_in_a_small_window(t) -> void:
	_page(t, "Build", func(m): return m.inventory, func(m): m.inventory.open(m.sim), [func(_m): pass], func(m): m.inventory.refresh(m.sim))

func scene_test_n3_storage_stands_in_a_small_window(t) -> void:
	var open := func(m) -> void:
		var c = m.my_colony()
		for r in Defs.RES_COUNT:
			c.stock[r] = 40                          # every row shows
		m.open_storage(int(c.buildings[0].id))
	_page(t, "Storage", func(m): return m.storage_screen, open, [func(_m): pass], func(m): m.storage_screen.refresh(m.sim), [Vector2i(393, 852)])

## Fault 2: every tab of Government.
func scene_test_n3_government_stands_in_a_small_window(t) -> void:
	var views := []
	for tab: Array in load("res://ui/gov_screen.gd").TABS:
		views.append(func(m): m.cit_ui.gov.show_tab(String(tab[0])))
	_page(t, "Government", func(m): return m.cit_ui.gov, func(m): m.cit_ui.gov.open(), views, func(m): m.cit_ui.gov.refresh())

## Fault 3: the map key's card stands clear of the bar and of the pack, whatever the window; a wide one keeps its corner.
func scene_test_n3_map_key_stands_clear_of_the_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [SMALL, Vector2i(960, 540), Vector2i(960, 1080), WIDE, Vector2i(1920, 1080)]:
		var m = _main_at(t, vp)
		_scale(m)
		m.toggle_map()
		for i in 4:
			Rig.settle(m)
			m.map_view.update_frame(0.016)
			_lay(m.map_view)
		var keys: Control = m.find_child("MapKeys", true, false)
		if keys == null:
			keys = m.map_view._keys_panel
		var r := keys.get_global_rect()
		var bar: Rect2 = m.menu_bar.bar_rect()
		t.check(keys.is_visible_in_tree() and r.has_area() and bar.has_area(), "%s: the key and the bar are up (%s, %s)" % [vp, r, bar])
		t.check(not r.intersects(bar), "%s: the key %s lies under the bar %s" % [vp, Rect2i(r), Rect2i(bar)])
		t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(r), "%s: the key %s is in the window" % [vp, Rect2i(r)])
		if vp in [WIDE, Vector2i(1920, 1080)]:
			t.check(is_equal_approx(r.end.y, vp.y - 4.0 * GameTheme.ui_scale), "%s: the key keeps its corner (%s)" % [vp, Rect2i(r)])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Fault 4: no name of a building on its card breaks inside a word, building or done.
func scene_test_n3_site_title_breaks_between_words(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [WIDE, SMALL, Vector2i(960, 540), Vector2i(393, 852)]:
		var m = _main_at(t, vp)
		var col = m.my_colony()
		col.stock[0] = maxi(int(col.stock[0]), 5000)
		var h: Vector2i = m.my_hero_tile()
		var id := 0
		for i in 1600:                               # any free ground near the hero: the card needs no view of it
			var at := Vector2i(posmod(h.x - 20 + i % 40, Defs.WORLD_W), h.y - 20 + i / 40)
			if col.placement_error("shelter", at.x, at.y) == "":
				id = col.place("shelter", at.x, at.y)
				break
		t.check(id > 0, "%s: a shelter near the hero" % vp)
		if id <= 0:
			m.get_parent().queue_free()
			continue
		var b: Dictionary = col.building(id)
		m.select_building(id)
		# A company's site has no Cancel button, which is the widest part of the card elsewhere: there the title is cut.
		for own: String in ["site", "company site", "company site, narrowest", "done"]:
			b.done = own == "done"
			if own.begins_with("company"):
				b["eo"] = 7
			else:
				b.erase("eo")
			for i in 4:
				m.hud_colony.refresh(m.sim, id)
				Rig.settle(m)
				_lay(m.hud_colony.root)
			var l: Label = m.hud_colony._title
			if own.ends_with("narrowest"):                 # _place_panel goes down to this width beside the bottom bar
				var pan: Control = m.hud_colony.panel
				pan.size = Vector2(pan.get_combined_minimum_size().x, pan.size.y)
				Rig._sort(pan)
			t.check(m.hud_colony._cancel.visible == (own == "site"), "%s, %s: Cancel shows %s" % [vp, own, m.hud_colony._cancel.visible])
			t.check(l.is_visible_in_tree() and l.text != "" and l.text.contains("construction site") != b.done, "%s, %s: the title '%s'" % [vp, own, l.text])
			var f: Font = l.get_theme_font(&"font")
			for word in l.text.split(" ", false):
				var need := f.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
				t.check(need <= l.size.x + 0.5, "%s, %s: '%s' needs %d px, the title has %d" % [vp, own, word, need, l.size.x])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## Fault 5: a pin and its name stand clear of the crew bar.
func scene_test_n3_pins_stand_clear_of_the_crew_bar(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [SMALL, Vector2i(960, 540), Vector2i(960, 1080), Vector2i(393, 852)]:
		var m = _main_at(t, vp)
		m.open_command()
		for i in 4:
			Rig.settle(m)
			_lay(m.command)
		var card: Control = m.command.card
		var bar := card.get_global_rect()
		t.check(card.is_visible_in_tree() and bar.has_area(), "%s: the crew bar is up" % vp)
		var mk = m.wp_markers
		var ex = mk._ex(m.sim)
		var h: Vector2i = m.sim.hero_tile()
		var ppt: float = Defs.TILE_PX * m.zoom
		var up0 := int((vp.y * 0.5 - bar.get_center().y) / ppt)
		var seen := 0
		for up in range(up0 - 4, up0 + 5):
			for dx in [-3, 0, 3]:
				ex.waypoints.clear()
				ex.waypoints.append({"id": 900 + seen, "x": posmod(h.x + dx, Defs.WORLD_W), "y": h.y - up, "name": "Capital", "color": 2, "hidden": false, "auto": ""})
				ex.version += 1
				mk._process(0.016)
				mk.dry = true
				mk._draw_markers()
				for r: Rect2 in mk.mark_rects():
					seen += 1
					t.check(not r.intersects(bar), "%s, %d tiles up: %s lies under the crew bar %s" % [vp, up, Rect2i(r), Rect2i(bar)])
		t.check(seen >= 8, "%s: pins and names were drawn (%d)" % [vp, seen])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## A window of its own for the desk (CD._solo adds it to `t.root`).
class View extends RefCounted:
	var root: SubViewport

## Fault 6: "You share" and "They share" whole at every scale, and the row of the term still fits its form.
func scene_test_n3_who_shares_is_not_cut(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(960, 540), SMALL, WIDE, Vector2i(1920, 1080)]:
		var s = TC._world()
		var v := View.new()
		v.root = SubViewport.new()
		v.root.size = vp
		t.root.add_child(v.root)
		var c := CD._solo(v, s)
		_scale(c.host)
		var k: int = GameTheme.ui_scale
		CD._meet(s, 0)
		var cid: int = s.civs.civ_ids()[0]
		c.tick()
		CD._show(t, c, cid)
		CD._calm(s, c, cid)
		CD._press(t, c, "OfferAgreement")
		CD._pick(t, c, "Kind", Diplo.MAP, c.find("Row_0"))
		for i in 2:
			CD._pick(t, c, "Side", i, c.find("Row_0"))
			for j in 4:
				Rig._sort(c.desk.root)
			var row := c.find("Row_0") as Control
			var o: OptionButton = c.find("Side", row)
			var room := o.size.x - o.get_theme_stylebox(&"normal").get_minimum_size().x - o.get_theme_icon(&"arrow").get_width() - o.get_theme_constant(&"h_separation")
			var need := o.get_theme_font(&"font").get_string_size(o.text, HORIZONTAL_ALIGNMENT_LEFT, -1, o.get_theme_font_size(&"font_size")).x
			t.check(o.text == ["You share", "They share"][i], "%s, scale %d: '%s'" % [vp, k, o.text])
			t.check(need <= room + 0.5, "%s, scale %d: '%s' needs %d px, has %d" % [vp, k, o.text, need, room])
			var form := row.get_parent() as Control
			t.check(row.get_combined_minimum_size().x <= form.size.x + 0.5, "%s, scale %d: the row needs %d, its form has %d" % [vp, k, row.get_combined_minimum_size().x, form.size.x])
		v.root.queue_free()
	GameTheme.ui_scale = keep

## Fault 7: the Speed and Zoom badge hides while "While you were away" stands on its corner, and comes back after.
func scene_test_n3_badge_never_over_the_away_card(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hid := 0
	for vp: Vector2i in [Vector2i(960, 1080), Vector2i(960, 540), WIDE]:
		load("res://ui/away_card.gd")._closed.clear()
		var m = _main_at(t, vp)
		var badge: Control = m.hud.status_label
		Rig.frames(m, 3)
		t.check(badge.is_visible_in_tree(), "%s: the badge shows without the card" % vp)
		m.sim.players[0].away = {"born": 12, "came": 14, "built": 23, "tech": 5,
			"died": {"battle": 4, "cold": 2, "hunger": 31, "night stalker": 3, "old age": 11, "storm": 1},
			"t1": m.sim.tick, "t0": m.sim.tick - 283 * Defs.DAY_TICKS}
		for i in 4:
			m.hud_survival.refresh(m.sim)
			Rig.settle(m)
		var card: Control = m.hud_survival.away_card
		t.check(card.is_visible_in_tree(), "%s: the card is up" % vp)
		var meet := card.get_global_rect().intersects(badge.get_global_rect())
		t.check(badge.is_visible_in_tree() != meet, "%s: the badge %s shows %s, the card is %s" % [vp, Rect2i(badge.get_global_rect()), badge.is_visible_in_tree(), Rect2i(card.get_global_rect())])
		hid += 1 if meet else 0
		Rig.press(t, m, m.hud_survival.away_card.close_btn, "Close")
		Rig.frames(m, 3)
		t.check(not card.visible and badge.is_visible_in_tree(), "%s: closed, the badge is back" % vp)
		m.get_parent().queue_free()
	t.check(hid > 0, "in one of these windows they do meet")
	GameTheme.ui_scale = keep
