extends RefCounted
## Lane polish-1210b (QA 12-10 leftovers): the Overview footer says what the keys do with citizens on and off; the
## Research screen hides Stop / Clear queue once every card is done; an office that is not in the game yet is refused
## in the Officials page's words (never "stage N"); the People screen's Plan row wraps instead of "ro...".

const Sim = preload("res://sim/sim.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Overview = preload("res://ui/overview.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const Tech = preload("res://sim/tech.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const Officials = preload("res://sim/econ/officials.gd")
const PageOfficials = preload("res://ui/econ/page_officials.gd")
const DE = preload("res://sim/econ/defs_econ.gd")

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

func _new_main(t, citizens: bool):
	Sim.citizens_new_worlds = citizens
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "polish1210b_saves/"
	m.worlds_dir = t.tmp_dir + "polish1210b_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	Sim.citizens_new_worlds = false
	return m

# --- 3: officials wording (pure) ----------------------------------------------------------------------------

func test_polish_1210b_officials_later_words(t) -> void:
	var o = Officials.new()
	var closed := []
	for r in DE.ROLE_COUNT:
		var st := int(DE.ROLES[r].get("stage", 4))
		var why: String = o._hire_block(r)
		t.check(not why.to_lower().contains("stage"), "role %d: no stage talk in the hire refusal: %s" % [r, why])
		t.check(PageOfficials.later_words(r) == Officials.later_words(r), "role %d: page and sim say the same" % r)
		if st > 4:
			closed.append("%s %d" % [String(DE.ROLES[r].id), st])
			t.check(DE.ROLES[r].cmds.is_empty(), "%s: blocked, and it has no commands to run" % closed[-1])
			t.check(why == "The %s arrives in a later update." % String(DE.ROLES[r].name).to_lower(), "stage %d: %s" % [st, why])
		if why != "":
			t.check(o.candidates(r).is_empty(), "role %d: blocked role has no shortlist" % r)   # open roles need a live sim; not this test
	# The offices closed on purpose, with their stages. Opening one means giving it commands and changing this list.
	t.check(closed == ["trade 6", "defence 5", "foreign 6"], "the offices of a later update: %s" % [closed])

# --- 2: Research, every card done ---------------------------------------------------------------------------

func scene_test_polish_1210b_research_all_done_hides_stop_clear(t) -> void:
	var keep: int = GameTheme.ui_scale
	var s = Sim.new()
	s.new_game(4242)
	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	t.root.add_child(sv)
	var ts = TechScreen.new()
	sv.add_child(ts)
	ts.open(s)
	t.check(ts.stop_btn.visible and ts.clear_btn.visible, "fresh tree: Stop and Clear queue shown")
	s.colony.tech.unlock_all(true)   # v0.2.1: every card, modern ones too
	for n in Tech.TRANSPORT_NODES:   # v0.2.4 LV-D: the screen now shows the transport cards; unlock_all skips them
		s.colony.tech.unlock(String(n.id))
	s.colony.tech.queue_clear()
	ts.refresh(s)
	t.check(ts.status.text.begins_with("Research complete"), "all done: %s" % ts.status.text)
	t.check(not ts.stop_btn.visible and not ts.clear_btn.visible, "all done: no Stop / Clear queue")
	ts.close()
	sv.get_parent().remove_child(sv)
	sv.free()
	GameTheme.ui_scale = keep

# --- 1: Overview footer, citizens on and off ----------------------------------------------------------------

func scene_test_polish_1210b_overview_footer_keys(t) -> void:
	var m = _new_main(t, true)
	for i in 3:
		m.sim.step()
	m.cit_ui.sync()
	var p = m.cit_ui.people
	m.overview.close()
	_tap(m, KEY_TAB)
	t.check(p.is_open() and not m.overview.is_open(), "citizens on: Tab opens People")
	p.open_overview.emit()
	t.check(m.overview.is_open() and not p.is_open(), "Colony overview opens from People")
	t.check(m.overview.footer.text == Overview.FOOTER_CIT, "citizens on footer: %s" % m.overview.footer.text)
	_tap(m, KEY_TAB)
	t.check(not m.overview.is_open() and not p.is_open(), "citizens on: Tab closes the overview (as the footer says)")
	_tap(m, KEY_TAB)
	t.check(p.is_open() and not m.overview.is_open(), "citizens on: Tab again opens People (as the footer says)")
	p.open_overview.emit()
	m.escape()
	t.check(not m.overview.is_open() and not p.is_open(), "citizens on: Esc closes the overview")
	m.start_new_game(77, 1)
	_tap(m, KEY_TAB)
	t.check(m.overview.is_open() and not p.is_open(), "citizens off: Tab opens the overview")
	t.check(m.overview.footer.text == Overview.FOOTER_OFF, "citizens off footer: %s" % m.overview.footer.text)
	_tap(m, KEY_TAB)
	t.check(not m.overview.is_open(), "citizens off: Tab closes it")
	_tap(m, KEY_TAB)
	m.escape()
	t.check(not m.overview.is_open(), "citizens off: Esc closes it")
	t.check(m.menus.open_slot() == -1, "nothing left open")
	m.free()

# --- 4: People Plan row wraps -------------------------------------------------------------------------------

func scene_test_polish_1210b_people_plan_row_wraps(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(2560, 1440)]:
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var ps = PeopleScreen.new()
		sv.add_child(ps)
		for sc in ps.find_children("ThemeScaler", "", true, false):
			sc._check()
		ps.root.visible = true
		var v: Label = ps.d["plan"]
		var long := "Supplying house: not enough beds (4 for 4 people); in the ring round the landing crate, 7 tiles out"
		PeopleScreen._put(v, long)
		for i in 3:
			for l: Label in ps.root.find_children("*", "Label", true, false):
				l.update_minimum_size()
			for c: Container in ps.root.find_children("*", "Container", true, false):
				c.notification(Container.NOTIFICATION_SORT_CHILDREN)
		t.check(v.autowrap_mode != TextServer.AUTOWRAP_OFF and not v.clip_text, "%s: Plan wraps" % vp)
		t.check(v.get_line_count() <= PeopleScreen.PLAN_LINES or v.get_visible_line_count() <= PeopleScreen.PLAN_LINES,
			"%s: Plan stays within %d lines" % [vp, PeopleScreen.PLAN_LINES])
		t.check(v.get_visible_line_count() >= v.get_line_count(), "%s: the whole plan shows (%d of %d lines)" % [vp, v.get_visible_line_count(), v.get_line_count()])
		var pr: Rect2 = ps.panel.get_global_rect()
		t.check(pr.end.y <= vp.y + 0.5 and pr.position.y >= -0.5, "%s: People panel %s on screen" % [vp, pr])
		t.check(v.tooltip_text == long, "%s: full plan on hover" % vp)
		sv.get_parent().remove_child(sv)
		sv.free()
	GameTheme.ui_scale = keep
