extends RefCounted
## Lane v031-join: a page opened from the menu bar never lies over the bar. The Government page had grown past it: at
## 1280x720 and 1920x1080 a click on any button of the bar landed on the page, so no other menu could be opened by mouse.
## Every page of the bar, in the common window sizes and three small ones, opened by a real click on its button, and then a
## real click on another menu's button while it is open.
## Lane edge-032: the Economy window too, opened from inside Government. In a phone window it keeps the whole height and its
## own Close button is the way back.

const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Ed = preload("res://tests/test_edminister.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const N3 = preload("res://tests/test_nits_3.gd")
const WholeRows = preload("res://ui/whole_rows.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440),
	Vector2i(1024, 768), Vector2i(393, 852), Vector2i(568, 320)]

var n3 = N3.new()

func _still(m, scr) -> void:
	for i in 6:
		if scr.has_method("refresh"):
			if scr.get_method_argument_count("refresh") > 0:
				scr.refresh(m.sim)
			else:
				scr.refresh()
		n3._lay(scr.root)
	Rig.settle(m)

## A town with a charter, an Education minister (the Laws page has every row it can have) and a neighbour (Trade is open).
func _full_town(t):
	var s = Ed._town(43)
	var off = s.colony.econ.officials
	Ed._fund(s.colony.econ)
	Ed._send(s, CE.hire_official(s.tick, "education", int(off.candidates(16)[0].cand)))
	t.check(off.filled(16), "an Education minister sits")
	t.check(not s.civs.civs.is_empty(), "the world has a neighbour")
	s.trade.met[s.civs.civs.keys()[0]] = [int(s.tick), "explored"]
	return s

## A real click on the bar's button of `id`: that menu is open now.
func _open(t, m, id: String, what: String) -> void:
	Rig.press(t, m, m.menu_bar.slots[m.menus.slot_of(id)], "%s: the %s button" % [what, id])
	t.check(m.menus.is_open(m.menus.slot_of(id)), "%s: a click on the %s button opens it (open now: %d)" % [what, id, m.menus.open_slot()])

## With `scr` open as it is now: it ends above the bar, and a click on `other`'s button opens that menu.
func _clear(t, m, scr, what: String, other: String) -> void:
	_still(m, scr)
	var vp: Vector2 = m.get_viewport().get_visible_rect().size
	var r: Rect2 = scr.panel.get_global_rect()
	var room := vp.y - GameMenuBar.reserve_px(vp)
	t.check(scr.is_open() and r.has_area(), what + ": the page is open")
	t.check(r.position.y >= -1.0 and r.end.y <= room + 1.0, "%s: the page %s lies over the menu bar (its room ends at %d)" % [what, Rect2i(r), room])
	var i: int = m.menus.slot_of(other)
	Rig.press(t, m, m.menu_bar.slots[i], "%s: the %s button" % [what, other])
	t.check(m.menus.is_open(i) and not scr.is_open(), "%s: a click on the %s button opens it (open now: %d)" % [what, other, m.menus.open_slot()])
	m.menus.close_all()

func scene_test_bar_is_clear_of_government(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_gov", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		for id: String in g.pages:
			if not g.is_open():
				_open(t, m, "economy", str(vp))
			g.show_tab(id)
			_clear(t, m, g, "%s Government %s" % [vp, id], "army")
	# every other button of the bar, over the fullest page
	for id: String in ["people", "tech", "trade", "more"]:
		_open(t, m, "economy", "the bar is free")
		g.show_tab("laws")
		_still(m, g)
		_open(t, m, id, "over Government")
		m.menus.close_all()
	Rig.done(m)
	GameTheme.ui_scale = was

## The Laws page with every row it can have: each one can be scrolled to and stands whole in the list, both school levers show
## their whole line, and the levers and the last row's button take a click.
func scene_test_bar_clear_laws_can_all_be_reached(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_laws", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		m.menus.close_all()
		_open(t, m, "economy", str(vp))
		g.show_tab("laws")
		_still(m, g)
		t.check((g.school_lock.row as Control).visible, "%s: the minister's row shows" % vp)
		var last: Button = g.law_buttons["immigration"].values()[-1]
		var rows: Control = g.pages.laws.find_child("LawRows", true, false)
		t.check(rows != null, "%s: the rows stand in a list" % vp)
		if rows == null:
			continue
		var list: ScrollContainer = g.page_scroll if g.phone else rows.get_parent()
		print("  laws %s: rows %.0f art px tall, the list has %.0f" % [vp, rows.size.y / GameTheme.ui_scale, list.size.y / GameTheme.ui_scale])
		var n := 0
		for row: Control in rows.get_children():
			if row.visible:
				n += 1
				_reach(t, m, list, row, "%s: Laws row %d" % [vp, n])
		t.check(n == 14, "%s: %d rows" % [vp, n])
		for lever: String in g.school_ctl:
			var ctl: Dictionary = g.school_ctl[lever]
			var note: Label = ctl.note
			_reach(t, m, list, note, "%s: the line of %s" % [vp, lever])
			t.check(note.text.contains("Today: "), "%s: %s says what it costs: '%s'" % [vp, lever, note.text])
			if note.autowrap_mode == TextServer.AUTOWRAP_OFF:
				var w: float = note.get_theme_font("font").get_string_size(note.text, HORIZONTAL_ALIGNMENT_LEFT, -1, note.get_theme_font_size("font_size")).x
				t.check(w <= note.size.x + 1.0, "%s: '%s' is %.0f px wide, it has %.0f" % [vp, note.text, w, note.size.x])
			_one_click(t, m, list, ctl.down if (ctl.up as Button).disabled else ctl.up, "econ_set_school", "%s: %s" % [vp, lever])
		_one_click(t, m, list, last, "set_immigration_policy", "%s: the last Immigration button" % vp)
	Rig.done(m)
	GameTheme.ui_scale = was

## Lane edge-032: the list as it opens says that it goes on. At 1280x720 the row that did not fit was hidden: a blank strip
## under Study grant's place, and only a thin scroll bar told of three more laws. The row the bottom edge cuts shows now,
## unless less than 40 % of it would (the tops of a few letters look like dirt): then it waits and leaves that strip blank.
func scene_test_bar_clear_laws_show_that_there_is_more(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_more", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	var cut := 0
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		m.menus.close_all()
		_open(t, m, "economy", str(vp))
		g.show_tab("laws")
		_still(m, g)
		var rows: Control = g.pages.laws.find_child("LawRows", true, false)
		var list: ScrollContainer = g.page_scroll if g.phone else rows.get_parent()
		list.scroll_vertical = 0
		Rig.settle(m)
		WholeRows.flush()
		var foot := list.get_global_rect().end.y
		var end := 0.0
		var waits := 0.0
		var after := 0
		for row: Control in rows.get_children():
			var r := row.get_global_rect()
			if not row.visible:
				continue
			if r.position.y >= foot - 0.5:
				after += 1
				continue
			# on a phone a law is a box of lines, and each line waits or shows by itself
			if not (g.phone and WholeRows._is_box(row)) and r.size.y <= list.size.y * 0.5 \
					and r.end.y > foot + 0.5 and foot - r.position.y < r.size.y * 0.4:
				t.check(row.modulate.a == 0.0, "%s: %s waits, too little of it would show above %.0f" % [vp, r, foot])
				waits = foot - r.position.y
				continue
			t.check(row.modulate.a > 0.0, "%s: %s at the foot of the list is drawn" % [vp, r])
			if row.modulate.a > 0.0:
				end = maxf(end, r.end.y)
			cut += int(r.end.y > foot + 0.5)
		if after > 0:
			t.check(foot - end <= GameTheme.px(4) + waits, "%s: %d rows are below, and the list ends in a blank strip of %.0f px (%.0f of a row that waits)" % [
				vp, after, foot - end, waits])
	t.check(cut > 0, "some window cuts a row at the foot (%d)" % cut)
	Rig.done(m)
	GameTheme.ui_scale = was

## Scrolled to, `c` stands whole in the list and is drawn (a row the list's edge cuts may wait: ui/whole_rows.gd).
func _reach(t, m, list: ScrollContainer, c: Control, what: String) -> void:
	list.ensure_control_visible(c)
	Rig.settle(m)
	WholeRows.flush()
	var box := list.get_global_rect()
	t.check(box.grow(1.0).encloses(c.get_global_rect()), "%s: %s stands in the list %s" % [what, c.get_global_rect(), box])
	var p: Node = c
	while p is Control:
		t.check((p as Control).modulate.a > 0.0, "%s: drawn (%s is not)" % [what, p.name])
		p = p.get_parent()

func _one_click(t, m, list: ScrollContainer, b: Button, type: String, what: String) -> void:
	_reach(t, m, list, b, what)
	var n: int = Rig.queued(m, type).size()
	Rig.press(t, m, b, what)
	t.check(Rig.queued(m, type).size() == n + 1, "%s: one click, one command" % what)

func _open_economy(t, m, what: String) -> void:
	if not m.cit_ui.gov.is_open():
		_open(t, m, "economy", what)
	_still(m, m.cit_ui.gov)
	Rig.press(t, m, m.cit_ui.gov.econ_header_button, what + ": Government's Economy button")
	t.check(m.econ_screen.is_open(), what + ": the Economy window opens")

func scene_test_bar_is_clear_of_the_economy_window(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_econ", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var e = m.econ_screen
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		m.menus.close_all()
		_open_economy(t, m, str(vp))
		var ids: Array = e.pages.keys().filter(func(id): return e.tab_shown(id))
		t.check(ids.size() >= 5, "%s: tabs %s" % [vp, ids])
		for id: String in ids:
			var what := "%s Economy %s" % [vp, id]
			if not e.is_open():
				_open_economy(t, m, what)
			Rig.press(t, m, e.tab_buttons[id], what + ": its tab")
			t.check(e.current == id, what + ": the tab opens")
			_still(m, e)
			_all_in_reach(t, m, e, what)
			if vp.x >= 1024:
				_clear(t, m, e, what, "army")
		if vp.x < 1024:
			Rig.press(t, m, e.close_btn, "%s: the Close button" % vp)
			t.check(not e.is_open(), "%s: Close closes the Economy window" % vp)
	m.menus.close_all()
	Rig.done(m)
	GameTheme.ui_scale = was

## Every button and chart of the open Economy page stands whole in the window, or in a list that scrolls to it (the last one
## of each list is scrolled to).
func _all_in_reach(t, m, e, what: String) -> void:
	var last := {}
	for c: Control in e.pages[e.current].find_children("*", "Control", true, false):
		if not c.is_visible_in_tree() or not (c is Button or c.name.contains("Chart")) or c.size.y < 1.0:
			continue
		var p: Node = c.get_parent()
		# in the phone layout (1024x768 has it too) the lists in a page stand still and the whole page scrolls
		while p != e.panel and not (p is ScrollContainer and p.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED):
			p = p.get_parent()
		if p is ScrollContainer:
			last[p] = c
		else:
			t.check(e.panel.get_global_rect().encloses(c.get_global_rect()), "%s: %s %s leaves the window %s" % [what, c.name, c.get_global_rect(), e.panel.get_global_rect()])
	for list: ScrollContainer in last:
		t.check(e.panel.get_global_rect().grow(1.0).encloses(list.get_global_rect()) or e.phone, "%s: the list %s leaves the window" % [what, list.get_global_rect()])
		_reach(t, m, list, last[list], "%s: %s" % [what, last[list].name])

## Lane edge-032: People on a phone on its side is as tall as the room above the bar; all it says of a family scrolls.
func scene_test_bar_clear_people_in_a_low_window(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_people", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var p = m.cit_ui.people
	for vp: Vector2i in [Vector2i(568, 320), Vector2i(1280, 720), Vector2i(568, 320)]:
		var low := vp.y == 320
		m.get_parent().size = vp
		Rig.settle(m)
		m.menus.close_all()
		_open(t, m, "people", str(vp))
		_still(m, p)
		print("  people %s: page %s, the family's part %s holds %s" % [vp, p.panel.get_global_rect(), p._side.size, p._side.get_child(0).size])
		t.check(p.detail.visible and (p._side.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED) == low, "%s: a family shows, and it scrolls only in the low window" % vp)
		if not low:
			continue
		t.check(p._side.size.y >= 120.0 and p.list_box.get_parent().size.y >= 100.0, "%s: room to read: %s, the list %s" % [vp, p._side.size, p.list_box.get_parent().size])
		for c: Control in p.detail.get_children():
			if c.visible and c.size.y > 0.0:
				_reach(t, m, p._side, c, "%s: %s" % [vp, c.name])
		for id: String in ["notables", "families"]:
			Rig.press(t, m, p.side_btns[id], "%s: the %s button" % [vp, id])
			t.check(p.side == id, "%s: %s shows" % [vp, id])
			_still(m, p)
			t.check(p.panel.get_global_rect().end.y <= vp.y - GameMenuBar.reserve_px(Vector2(vp)) + 1.0, "%s: %s stays above the bar" % [vp, id])
	Rig.done(m)
	GameTheme.ui_scale = was

func scene_test_bar_is_clear_of_the_other_pages(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_all", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		for row in [["people", m.cit_ui.people], ["tech", m.tech_screen], ["trade", m.trade_screen], ["army", m.army_screen]]:
			_open(t, m, row[0], str(vp))
			_clear(t, m, row[1], "%s %s" % [vp, row[0]], "economy" if row[0] == "army" else "army")
		m.overview.open(m.sim)
		_clear(t, m, m.overview, "%s Overview" % vp, "army")
	Rig.done(m)
	GameTheme.ui_scale = was

## All nine menus: open one by its button, then another by its button, the next one and one across the bar.
func scene_test_bar_every_menu_opens_from_every_other(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_walk", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var ids: Array = m.menus.ORDER
	# the pages with words get the frames in which their lines wrap, as in the game
	var pages := {"people": m.cit_ui.people, "tech": m.tech_screen, "economy": m.cit_ui.gov, "trade": m.trade_screen, "army": m.army_screen}
	m.cit_ui.gov.show_tab("laws")
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		for i in ids.size():
			for step: int in [1, 4]:
				m.menus.close_all()
				_open(t, m, ids[i], str(vp))
				if pages.has(ids[i]):
					_still(m, pages[ids[i]])
				_open(t, m, ids[(i + step) % ids.size()], "%s over %s" % [vp, ids[i]])
				t.check(not m.menus.is_open(i), "%s: %s closed for it" % [vp, ids[i]])
	m.menus.close_all()
	Rig.done(m)
	GameTheme.ui_scale = was
