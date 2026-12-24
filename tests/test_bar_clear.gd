extends RefCounted
## Lane v031-join: a page opened from the menu bar never lies over the bar. The Government page had grown past it: at
## 1280x720 and 1920x1080 a click on any button of the bar landed on the page, so no other menu could be opened by mouse.
## Every page, in the common window sizes, with a real click on another menu's button while the page is open.

const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const GameMenuBar = preload("res://ui/menu_bar.gd")
const Ed = preload("res://tests/test_edminister.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const N3 = preload("res://tests/test_nits_3.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]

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

## A town with a charter and an Education minister: the Laws page has every row it can have.
func _full_town(t):
	var s = Ed._town(43)
	var off = s.colony.econ.officials
	Ed._fund(s.colony.econ)
	Ed._send(s, CE.hire_official(s.tick, "education", int(off.candidates(16)[0].cand)))
	t.check(off.filled(16), "an Education minister sits")
	return s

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
				m.press_menu(m.menus.slot_of("economy"))
			g.show_tab(id)
			_clear(t, m, g, "%s Government %s" % [vp, id], "army")
	# every other button of the bar, over the fullest page
	for id: String in ["people", "tech", "trade", "more"]:
		m.press_menu(m.menus.slot_of("economy"))
		g.show_tab("laws")
		_still(m, g)
		Rig.press(t, m, m.menu_bar.slots[m.menus.slot_of(id)], "Government, the %s button" % id)
		t.check(m.menus.is_open(m.menus.slot_of(id)), "Government: a click on the %s button opens it" % id)
		m.menus.close_all()
	Rig.done(m)
	GameTheme.ui_scale = was

## The Laws page with every row: nothing in it lies on the line at the foot of the page or past it, and its last row can be
## reached and clicked.
func scene_test_bar_clear_laws_can_all_be_reached(t) -> void:
	var was: int = GameTheme.ui_scale
	var m = Rig.main_at(t, "barclear_laws", SIZES[0], _full_town(t))
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	for vp: Vector2i in SIZES:
		m.get_parent().size = vp
		Rig.settle(m)
		m.menus.close_all()
		m.press_menu(m.menus.slot_of("economy"))
		g.show_tab("laws")
		_still(m, g)
		t.check((g.school_lock.row as Control).visible, "%s: the minister's row shows" % vp)
		var last: Button = g.law_buttons["immigration"].values()[-1]
		var rows: Control = last.get_parent().get_parent()
		print("  laws %s: rows %.0f art px tall, the page has %.0f" % [vp, rows.get_combined_minimum_size().y / GameTheme.ui_scale, g._stack.size.y / GameTheme.ui_scale])
		var list := rows.get_parent() as ScrollContainer
		if list != null:
			list.ensure_control_visible(last)
			_still(m, g)
		var box: Rect2 = g._stack.get_global_rect()
		t.check(box.grow(1.0).encloses(last.get_global_rect()), "%s: Immigration %s stands in the page %s" % [vp, last.get_global_rect(), box])
		var n: int = Rig.queued(m, "set_immigration_policy").size()
		Rig.press(t, m, last, "%s: the last Immigration button" % vp)
		t.check(Rig.queued(m, "set_immigration_policy").size() == n + 1, "%s: one click, one command" % vp)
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
			m.press_menu(m.menus.slot_of(row[0]))
			_clear(t, m, row[1], "%s %s" % [vp, row[0]], "economy" if row[0] == "army" else "army")
		m.overview.open(m.sim)
		_clear(t, m, m.overview, "%s Overview" % vp, "army")
	Rig.done(m)
	GameTheme.ui_scale = was
