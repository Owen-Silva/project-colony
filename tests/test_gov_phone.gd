extends RefCounted
## Lane gov-phone: Government, Economy and the Players panel in a window as wide as a phone held upright (393 and 320 px),
## measured on the real built screens and pressed with real clicks; and the stone hover naming the sites that wait.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const EconPhone = preload("res://ui/econ/econ_phone.gd")
const WholeRows = preload("res://ui/whole_rows.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Ed = preload("res://tests/test_edminister.gd")
const TownRig = preload("res://tests/test_gov_screen.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const EU = preload("res://tests/test_econ_ui.gd")
const PE = preload("res://tests/test_polish_1210e.gd")
const PU = preload("res://tests/test_pacts_ui.gd")
const SP = preload("res://tests/test_server_panel.gd")
const WD = preload("res://tests/test_words_1222.gd")
const Look = preload("res://tests/phone_look.gd")
const EDU := 16
const PHONES := [Vector2i(393, 852), Vector2i(320, 568)]
const LONG_CIV := "Wolverhampton-on-Sea Settlement"

var h = TownRig.new()

## A chartered town with a long name; ministers = every post the town may fill gets its first candidate.
static func _world(ministers: bool):
	var s = Ed._town(43)
	s.players[0].civ = LONG_CIV
	if ministers:
		Ed._fund(s.colony.econ)
		var off = s.colony.econ.officials
		for r in DE.ROLE_IDS.size():
			var cands: Array = off.candidates(r)
			if not cands.is_empty():
				Ed._send(s, CE.hire_official(s.tick, String(DE.ROLE_IDS[r]), int(cands[0].cand)))
	return s

func _gov(m, tab := "laws"):
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	if not g.is_open():
		h._tap(m, KEY_6)
	if not g.is_open():
		g.open()
	g.show_tab(tab)
	g.refresh()
	Rig.settle(m)
	Look.lay(g.root)
	if g.phone:     # as the window does: in a wide one this opens the lists (EconPhone.fit), and an open list measures no row
		g.fit_phone()
		Look.lay(g.root)
	return g

func _size(m, vp: Vector2i) -> void:
	m.get_parent().size = vp
	Rig.settle(m)

## Turned to as a player does it, with real wheel events over the list, until all of `c` shows and its row is drawn (one the
## list's edge cuts is not and takes no click: ui/whole_rows.gd). The HUD puts news on the page four times a second, and the
## strip it opens there (ui/news_room.gd) makes the list shorter: so a HUD turn goes by first, and `c` must still show after
## the next one. After a layout the engine sends sort_children, which measures the rows anew; Rig.settle sorts by hand and
## does not, so it is sent here.
const HUD_TURN := 17          # frames of 0.016 s: a little more than the HUD's 0.25 s
func _reach(t, m, list: ScrollContainer, c: Control, what: String) -> void:
	Rig.frames(m, HUD_TURN)
	_laid(m, list)
	var notches := 0
	while notches < 60:
		var box := _shows(list)
		var r := c.get_global_rect()
		if box.grow(1.0).encloses(r) and _drawn(c):
			Rig.frames(m, HUD_TURN)
			_laid(m, list)
			if _shows(list).grow(1.0).encloses(c.get_global_rect()) and _drawn(c):
				break
			notches += 1
			continue
		_wheel(m, box.get_center(), r.position.y < box.position.y)
		_laid(m, list)
		notches += 1
	t.check(_shows(list).grow(1.0).encloses(c.get_global_rect()), "%s: %s shows whole in the list %s after %d turns of the wheel" % [what, c.get_global_rect(), _shows(list), notches])
	var p: Node = c
	while p is Control:
		t.check((p as Control).modulate.a > 0.0, "%s: drawn (%s is not: y %.0f h %.0f, hidden as cut %s; the list scrolls %s, at %d)" % [what, p.name, p.position.y, p.size.y,
			p.has_meta(WholeRows.META), list.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED, list.scroll_vertical])
		p = p.get_parent()

func _laid(m, list: ScrollContainer) -> void:
	Rig.settle(m)
	(list.get_child(0) as Container).sort_children.emit()
	WholeRows.flush()

## What shows of the list: cut by every box round it that clips (a page's part gives up its end while news stands there).
static func _shows(list: ScrollContainer) -> Rect2:
	var r := list.get_global_rect()
	var p := list.get_parent()
	while p is Control:
		if (p as Control).clip_contents:
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	return r

static func _drawn(c: Control) -> bool:
	var p: Node = c
	while p is Control:
		if (p as Control).modulate.a <= 0.0:
			return false
		p = p.get_parent()
	return true

static func _wheel(m, at: Vector2, up: bool) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = down
		e.position = at
		e.global_position = at
		m.get_viewport().push_input(e, true)

## What the last click fell on, for a failed check.
func _under(m) -> String:
	var c: Control = m.get_viewport().gui_get_hovered_control()
	return "nothing" if c == null else "%s %s" % [c.get_path(), c.get_global_rect()]

func _none(t, bad: Array, what: String) -> void:
	t.check(bad.is_empty(), "%s: %s" % [what, bad.slice(0, 5)])

func _looks_right(t, root: Control, vp: Vector2i, what: String) -> void:
	var r := root.get_global_rect()
	t.check(Rect2(Vector2.ZERO, Vector2(vp)).grow(0.5).encloses(r), "%s: the window's panel is inside the screen (%s)" % [what, r])
	_none(t, Look.past(root, vp.x), what + ": nothing past the sides")
	_none(t, Look.small(root, 24.0), what + ": every button 24 px or more each way")
	_none(t, Look.cut(root), what + ": no words cut short")
	_none(t, Look.broken(root), what + ": no word broken in two")
	_none(t, Look.over(root), what + ": nothing over anything else")

# --- Government ---------------------------------------------------------------------------------------------------

func scene_test_gp_every_government_tab_fits_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	for ministers: bool in [false, true]:
		var s = _world(ministers)
		var n := 0
		for r in DE.ROLE_IDS.size():
			n += 1 if s.colony.econ.officials.filled(r) else 0
		t.check((n >= 5) == ministers, "%d ministers in office" % n)
		var m = Rig.main_at(t, "gphone%d" % int(ministers), PHONES[0], s)
		for vp: Vector2i in PHONES:
			_size(m, vp)
			for row in GovScreen.TABS:
				var g = _gov(m, String(row[0]))
				var what := "%s %s %s" % [vp, row[0], "ministers" if ministers else "nobody"]
				t.check(g.phone and g.current == String(row[0]), what + ": the phone page")
				_looks_right(t, g.panel, vp, what)
		Rig.done(m)
	GameTheme.ui_scale = was

func scene_test_gp_school_buttons_are_square_and_their_notes_whole(t) -> void:
	var was := GameTheme.ui_scale
	var s = _world(false)
	var m = Rig.main_at(t, "gsquare", Vector2i(1280, 720), s)
	for vp: Vector2i in PHONES:
		_size(m, vp)
		var g = _gov(m)
		for lever in g.school_ctl:
			var ctl: Dictionary = g.school_ctl[lever]
			for b: Button in [ctl.down, ctl.up]:
				t.check(b.size.x >= 24.0 and b.size.y >= 24.0 and absf(b.size.x - b.size.y) <= 6.0, "%s: %s is square, 24 px or more: %s" % [vp, b.name, b.size])
			var note: Label = ctl.note
			t.check(note.text != "" and not Look.is_cut(note) and note.size.x >= g.phone_page_w() * 0.6, "%s: '%s' is whole on a line of its own: %s of %.0f" % [vp,
				note.text, note.size, g.phone_page_w()])
			var up: Button = ctl.up
			g.page_scroll.ensure_control_visible(up)
			var v := GovScreen.school_value(s, lever)
			if not up.disabled and Rig.press(t, m, up, "%s: + of %s" % [vp, lever]):
				Rig.steps(m, 2)
				g.refresh()
				t.check(GovScreen.school_value(s, lever) == v + 1 and (ctl.value as Label).text.contains(str(v + 1)), "%s: one click on +, one more: %d, '%s'" % [vp,
					GovScreen.school_value(s, lever), (ctl.value as Label).text])
	_size(m, Vector2i(1024, 768))
	var g2 = _gov(m)
	t.check(g2.phone and not g2._tight, "1024x768 has the folded page, not the thumb sizes")
	t.check((g2.school_ctl.study_grant.up as Button).custom_minimum_size.y < 24.0 * GameTheme.ui_scale, "1024x768: + keeps its size")
	_size(m, Vector2i(1280, 720))
	t.check(not g2.phone and not EconPhone.touched(g2.panel), "1280x720: nothing carries a phone change")
	Rig.done(m)
	GameTheme.ui_scale = was

func scene_test_gp_an_overruled_law_is_told_once(t) -> void:
	var was := GameTheme.ui_scale
	var s = _world(true)
	var off = s.colony.econ.officials
	t.check(off.filled(EDU), "an Education minister sits")
	var m = Rig.main_at(t, "gonce", Vector2i(320, 568), s)
	for vp: Vector2i in [Vector2i(320, 568), Vector2i(393, 852), Vector2i(1280, 720)]:
		_size(m, vp)
		var g = _gov(m)
		var up := GovScreen.school_value(s, "study_grant") < CE.SCHOOL_LEVER_MAX
		# a wide window has these rows in a list that scrolls too: rows past its edge take no click
		var list: ScrollContainer = g.page_scroll if g.phone else g.pages.laws.find_child("LawRows", true, false).get_parent()
		var b: Button = g.school_ctl.study_grant["up" if up else "down"]
		_reach(t, m, list, b, "%s: the grant's button" % vp)
		Rig.press(t, m, b, "%s: the grant's button" % vp)
		var under := _under(m)
		Rig.steps(m, 2)
		g.refresh()
		t.check(off.is_held(EDU, "school:study_grant"), "%s: overruled (%s at %s, off %s, the click fell on %s)" % [vp, b.name, b.get_global_rect(), b.disabled, under])
		var row: String = (g.school_lock.label as Label).text
		var line: String = g.status_label.text
		t.check(row.contains("Set by you: study grant") and row.contains(off.official_name(EDU)), "%s: the row says it: '%s'" % [vp, row])
		if vp.x < 480:
			t.check(line.begins_with("Study grant: ") and not line.to_lower().contains("overruled"), "%s: the line below says the new number only: '%s'" % [vp, line])
		else:
			t.check(line.begins_with("You overruled "), "%s: as it was: '%s'" % [vp, line])
		var back := g.root.find_child("HandBack_school", true, false) as Button
		Rig.settle(m)
		_reach(t, m, list, back, "%s: Hand back" % vp)
		Rig.press(t, m, back, "%s: Hand back" % vp)
		Rig.steps(m, 2)
		g.refresh()
		t.check(not off.is_held(EDU, "school:study_grant"), "%s: handed back" % vp)
	Rig.done(m)
	GameTheme.ui_scale = was

## The town's log at the foot of the People page: a line too long for a phone is not sliced. A tall upright phone shows all of
## it on more lines (lane phone-tables); where the page keeps one line it ends in "...", also after the tall phone.
func scene_test_gp_a_long_town_log_line_ends_in_dots(t) -> void:
	var was := GameTheme.ui_scale
	# phone-hud: whole at 320x568 too, a thin page has the height for it; a low one (568x320) and wide ones keep the dots
	var whole := {Vector2i(393, 852): true, Vector2i(320, 568): true, Vector2i(568, 320): false, Vector2i(1024, 768): false}
	var m = Rig.main_at(t, "glog", PHONES[0], _world(false))
	for vp: Vector2i in whole:
		_size(m, vp)
		m.cit_ui.sync()
		var ps = m.cit_ui.people
		if not ps.is_open():
			ps.open()
		ps.refresh()
		Rig.settle(m)
		var l: Label = ps.log_label
		l.text = "Day 100 14:20 Market: a line of the town's log with many more words than a phone is wide" + ", and then some more".repeat(6)
		Look.lay(ps.root)
		t.check(l.is_visible_in_tree() and l.size.x > 0.0 and l.size.x <= vp.x and Look.text_w(l, l.text) > l.size.x + 1.0,
			"%s: the line is longer than its place, %s (test setup)" % [vp, l.size])
		if whole[vp]:
			t.check(l.autowrap_mode != TextServer.AUTOWRAP_OFF and not l.clip_text and l.get_line_count() > 1 \
				and l.get_visible_line_count() == l.get_line_count(), "%s: all of it shows (%d of %d lines)" % [vp, l.get_visible_line_count(), l.get_line_count()])
		else:
			t.check(Look.is_cut(l) and l.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS, "%s: it ends in dots (%d)" % [vp, l.text_overrun_behavior])
	Rig.done(m)
	GameTheme.ui_scale = was

## The page starts right under the tabs the moment it opens: no empty strip until it is scrolled.
func scene_test_gp_the_page_starts_under_the_tabs(t) -> void:
	var was := GameTheme.ui_scale
	var s = _world(false)
	var m = Rig.main_at(t, "gstrip", Vector2i(1280, 720), s)
	for vp: Vector2i in PHONES:
		_size(m, vp)
		for row in GovScreen.TABS:
			var g = _gov(m, String(row[0]))
			WholeRows.flush()
			Rig.settle(m)
			var list: Rect2 = g.page_scroll.get_global_rect()
			var under: float = list.position.y - g.tabs.get_global_rect().end.y
			var top := INF
			for c: Control in Look.leaves(g.pages[g.current]):
				var on := true
				var p: Node = c
				while p is Control and p != g.page_scroll:
					on = on and (p as Control).modulate.a > 0.0
					p = p.get_parent()
				if on and c.size.y > 0.0:
					top = minf(top, c.get_global_rect().position.y)
			t.check(under <= 10.0 and top - list.position.y <= 12.0 and top >= list.position.y - 0.5, "%s %s: list %.0f px under the tabs, first words %.0f px into it" % [vp,
				row[0], under, top - list.position.y])
	Rig.done(m)
	GameTheme.ui_scale = was

## The Move picker of the crew list stands alone over the page.
func scene_test_gp_the_move_picker_fits_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	var m = Rig.main_at(t, "gmove", PHONES[1], _world(false))
	for vp: Vector2i in PHONES:
		_size(m, vp)
		var g = _gov(m, "crew")
		t.check(not g.roster_go.is_empty(), "%s: the crew is listed" % vp)
		if g.roster_go.is_empty():
			continue
		var aid := int(g.roster_go.keys()[0])
		g.open_picker(aid)
		Rig.settle(m)
		Look.lay(g.root)
		_looks_right(t, g.root.find_child("PickerPanel", true, false), vp, "%s Move picker" % vp)
		Rig.press(t, m, g.root.find_child("PickCancel", true, false), "%s: Cancel" % vp)
		t.check(not g.picker_open(), "%s: a click on Cancel closes the picker" % vp)
		g.open_picker(aid)
		Rig.settle(m)
		Look.lay(g.root)
		var n: int = g.sent.size()
		Rig.press(t, m, g.root.find_child("PickAuto", true, false), "%s: Back to auto" % vp)
		t.check(not g.picker_open() and g.sent.size() == n + 1 and int(g.sent[-1].aid) == aid and int(g.sent[-1].bid) == 0, "%s: Back to auto sends it: %s" % [vp,
			g.sent.slice(n)])
		Rig.steps(m, 2)
		t.check(m.sim.colony.cit_host.pin_of(aid) == 0, "%s: the sim keeps them nowhere" % vp)
	Rig.done(m)
	GameTheme.ui_scale = was

## - and + of a public building stand side by side, and a click on each moves the count the sim keeps.
func scene_test_gp_building_staff_buttons_stand_side_by_side(t) -> void:
	var was := GameTheme.ui_scale
	var m = Rig.main_at(t, "gstaff", PHONES[1], _world(false))
	for vp: Vector2i in PHONES:
		_size(m, vp)
		var g = _gov(m, "crew")
		t.check(not g.pub_rows.is_empty(), "%s: public buildings are listed" % vp)
		for bid in g.pub_rows:
			var a: Rect2 = (g.pub_rows[bid].down as Button).get_global_rect()
			var b: Rect2 = (g.pub_rows[bid].up as Button).get_global_rect()
			t.check(absf(a.position.y - b.position.y) < 1.0 and b.position.x >= a.end.x and b.position.x - a.end.x < 12.0, "%s: - and + of %d side by side: %s %s" % [vp, bid, a, b])
			t.check(not Look.is_cut(g.pub_rows[bid].staff), "%s: the count is whole: '%s'" % [vp, (g.pub_rows[bid].staff as Label).text])
		if g.pub_rows.is_empty():
			continue
		var id: int = int(g.pub_rows.keys()[0])
		for step: Array in [["down", -1], ["up", 1]]:
			var want := int(g._pub_row(id).want)
			var btn: Button = g.pub_rows[id][step[0]]
			g.page_scroll.ensure_control_visible(btn)
			Look.lay(g.root)
			Rig.press(t, m, btn, "%s: %s" % [vp, btn.name])
			Rig.steps(m, 2)
			_gov(m, "crew")
			var r: Dictionary = g._pub_row(id)
			t.check(int(r.want) == want + int(step[1]), "%s: %s: %d places kept, was %d" % [vp, btn.name, int(r.want), want])
			var words: String = (g.pub_rows[id].staff as Label).text
			t.check(words == GovScreen.pub_staff_text(int(r.staff), int(r.want), int(r.cap)), "%s: the row says it: '%s'" % [vp, words])
	Rig.done(m)
	GameTheme.ui_scale = was

# --- Economy ------------------------------------------------------------------------------------------------------

static func _lay_econ(e) -> void:
	Look.lay(e.root)
	e.fit_phone()
	Look.lay(e.root)

func scene_test_gp_every_economy_tab_fits_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	var eu = EU.new()
	for vp: Vector2i in PHONES:
		for sc in ["early", "big"]:
			var pair: Array = eu._phone_screen(t, Vector2(vp), sc)
			var e = pair[1]
			e.open(null)
			for id in e.pages:
				if not e.tab_shown(id):
					continue
				e.show_page(id)
				_lay_econ(e)
				_looks_right(t, e.panel, vp, "%s economy %s/%s" % [vp, sc, id])
			pair[0].free()
	var wide: Array = eu._phone_screen(t, Vector2(1024, 768), "big")
	wide[1].open(null)
	t.check(wide[1].phone and not wide[1]._tight, "1024x768: the folded page, not the thumb sizes")
	wide[0].free()
	GameTheme.ui_scale = was

## The low number of a chart stands at the chart's bottom, the high one at its top, each in a box as high as its text.
func scene_test_gp_chart_numbers_stand_in_their_corners(t) -> void:
	var was := GameTheme.ui_scale
	var eu = EU.new()
	for vp: Vector2i in PHONES:
		var pair: Array = eu._phone_screen(t, Vector2(vp), "big")
		var e = pair[1]
		e.open(null)
		var seen := 0
		for id in e.pages:
			if not e.tab_shown(id):
				continue
			e.show_page(id)
			_lay_econ(e)
			for l: Label in e.panel.find_children("Axis*", "Label", true, false):
				if not l.is_visible_in_tree() or l.text == "":
					continue
				seen += 1
				var r := l.get_global_rect()
				var ch: Rect2 = l.get_parent().get_global_rect()
				var gap := ch.end.y - r.end.y if l.name == "AxisLo" else r.position.y - ch.position.y
				t.check(absf(r.size.y - l.get_combined_minimum_size().y) < 0.5 and gap >= 0.0 and gap <= 2.5,
					"%s %s %s '%s': box %s in chart %s" % [vp, id, l.name, l.text, r, ch])
		t.check(seen >= 4, "%s: %d chart numbers looked at" % [vp, seen])
		pair[0].free()
	GameTheme.ui_scale = was

## The same in a real town, every post filled and none.
func scene_test_gp_economy_in_a_real_town_fits_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	for ministers: bool in [false, true]:
		var m = Rig.main_at(t, "gecon%d" % int(ministers), PHONES[1], _world(ministers))
		for vp: Vector2i in [PHONES[1], PHONES[0]]:
			_size(m, vp)
			var e = m.econ_screen
			if not e.is_open():
				m.open_econ()
			t.check(e.is_open(), "%s: Economy is open" % vp)
			for id in e.pages:
				if e.tab_shown(id):
					e.show_page(id)
					Rig.settle(m)
					_lay_econ(e)
					_looks_right(t, e.panel, vp, "%s town economy %s %s" % [vp, id, "ministers" if ministers else "nobody"])
		Rig.done(m)
	GameTheme.ui_scale = was

# --- Players panel ------------------------------------------------------------------------------------------------

static func crowd(admin: bool):
	var f = SP.AdminSession.new()
	f.role = "host"
	f.my_pid = 0
	f.admin = admin
	f.server = admin
	f.list = [PE._p(0, "Maximiliana Oak", 0, true, true), PE._p(1, "Bartholomew Finch", 123), PE._p(2, "Wilhelmina Stone", 999),
		PE._p(3, "Christopherson", 40, false, false, false), PE._p(4, "Banished Baldwin", 0, false, false, false, true), PE._p(5, "Al", 7)]
	if admin:
		f.list[1]["claim"] = "ABCD-1234"
		f.links[2] = {"code": "LINK-0002", "expires": int(Time.get_unix_time_from_system()) + 80000}
		f.pcs[2] = [{"id": "1a2b3c4d", "added": 0, "linked": 1765000000, "online": true}, {"id": "5e6f7a8b", "added": 0, "linked": 1765000000, "online": false}]
	return f

static func _lay(p) -> void:
	for i in 3:
		PE._scale(p)
		PE._layout(p.root)
	WholeRows.flush()

func scene_test_gp_players_panel_fits_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	var world: Array = PU._world(t)
	for vp: Vector2i in PHONES:
		for kind in ["host", "guest", "game", "one"]:
			var sv: SubViewport = PE._viewport(t, vp)
			var p = PlayersPanel.new()
			sv.add_child(p)
			PE._scale(p)
			var f = crowd(kind == "host") if kind != "game" else (PU._session(world[0], 1) if not world.is_empty() else crowd(false))
			if kind == "one":
				f.list = [f.list[0]]
			p.open(f)
			_lay(p)
			var what := "%s players %s" % [vp, kind]
			_looks_right(t, p.panel, vp, what)
			t.check(kind == "one" or p.list_box.get_child_count() >= f.list.size(), what + ": every player has a row")
			var bar: VScrollBar = p.page_scroll.get_v_scroll_bar()
			for part: float in [0.0, 0.33, 0.5, 0.77, 1.0]:
				p.page_scroll.scroll_vertical = int(maxf(0.0, bar.max_value - bar.page) * part)
				WholeRows.flush()
				t.check(WholeRows.ok_deep(p._page), "%s: no row cut in half at %d%% (scrolled %d of %d)" % [what, int(part * 100.0), p.page_scroll.scroll_vertical,
					int(bar.max_value - bar.page)])
			if kind == "host":
				t.check(bar.max_value - bar.page > 40.0, "%s: the list scrolls (%d)" % [what, int(bar.max_value - bar.page)])
			var x := p.root.find_child("Close", true, false) as Button
			t.check(Rect2(Vector2.ZERO, Vector2(vp)).encloses(x.get_global_rect()), "%s: Close is whole on the screen %s" % [what, x.get_global_rect()])
			Rig.click_at(sv, x.get_global_rect().get_center())
			t.check(not p.is_open(), what + ": a click on Close closes it")
			PE._done(sv, was)

func scene_test_gp_players_panel_buttons_work_on_a_phone(t) -> void:
	var was := GameTheme.ui_scale
	var vp := Vector2i(320, 568)
	var sv: SubViewport = PE._viewport(t, vp)
	var p = PlayersPanel.new()
	sv.add_child(p)
	PE._scale(p)
	var f = crowd(true)
	p.open(f)
	_lay(p)
	var press := func(key: String) -> void:
		var b: Button = p.buttons[key]
		p.page_scroll.ensure_control_visible(b)
		_lay(p)
		var r := b.get_global_rect()
		t.check(p.page_scroll.get_global_rect().grow(0.5).encloses(r), "%s is whole in the list: %s in %s" % [key, r, p.page_scroll.get_global_rect()])
		Rig.click_at(sv, r.get_center())
		_lay(p)
	press.call("ban_2")
	t.check((p.buttons["ban_2"] as Button).text == "Ban for good?" and f.calls.is_empty(), "Ban asks first: '%s' %s" % [(p.buttons["ban_2"] as Button).text, f.calls])
	_looks_right(t, p.panel, vp, "asking")
	press.call("ban_2")
	t.check(f.calls == [["ban", 2]], "the second click bans: %s" % [f.calls])
	_looks_right(t, p.panel, vp, "after a ban")
	press.call("kick_1")
	t.check(f.calls.back() == ["kick", 1], "Kick: %s" % [f.calls])
	press.call("stop")
	t.check(f.calls.back() == ["kick", 1], "Stop asks first")
	_looks_right(t, p.panel, vp, "asking to stop")
	PE._done(sv, was)

## A window made wide again shows what a fresh one shows.
func scene_test_gp_players_panel_wide_again_is_the_old_one(t) -> void:
	var was := GameTheme.ui_scale
	var got: Array = []
	for first: Vector2i in [Vector2i(1280, 720), Vector2i(320, 568)]:
		var sv: SubViewport = PE._viewport(t, first)
		var p = PlayersPanel.new()
		sv.add_child(p)
		PE._scale(p)
		p.open(crowd(true))
		_lay(p)
		t.check(p.phone == (first.x == 320), "%s: phone %s" % [first, p.phone])
		sv.size = Vector2i(1280, 720)
		_lay(p)
		p.rebuild()
		_lay(p)
		t.check(not p.phone and not EconPhone.touched(p.panel), "%s then 1280x720: no phone part is left" % first)
		# lane phone-tables: a scroll only when the panel is higher than the window without one
		var h: float = p.panel.get_combined_minimum_size().y
		if p.page_scroll != null:
			h += p._page.get_combined_minimum_size().y - p.page_scroll.get_combined_minimum_size().y
		t.check((p.page_scroll != null) == (h > 720.0 - 2.0 * GameTheme.px(1)), "%s then 1280x720: a scroll only when it is needed (%s high)" % [first, h])
		t.check(Rect2(0, 0, 1280, 720).encloses(p.panel.get_global_rect()), "%s then 1280x720: inside the window: %s" % [first, p.panel.get_global_rect()])
		var rects: Array = []
		for c: Control in Look.leaves(p.panel):
			rects.append([String(c.get("text")), c.get_global_rect()])
		got.append(rects)
		PE._done(sv, was)
	t.check(got[0] == got[1], "every word and button at the same place (%d and %d)" % [got[0].size(), got[1].size()])
	var mid: SubViewport = PE._viewport(t, Vector2i(1024, 768))
	var q = PlayersPanel.new()
	mid.add_child(q)
	PE._scale(q)
	q.open(crowd(true))
	t.check(not q.phone and not EconPhone.touched(q.panel), "1024x768 is not a phone")
	PE._done(mid, was)

# --- The stone hover ----------------------------------------------------------------------------------------------

func scene_test_gp_stone_hover_names_the_waiting_sites(t) -> void:
	var s = WD._town(false)
	var c = s.colony
	var stone: int = Defs.Res.STONE
	var kinds: Array = Defs.BUILDINGS.keys().filter(func(k): return Defs.cost_of({"kind": k})[stone] > 0).slice(0, 2)
	t.check(kinds.size() == 2, "two kinds take stone: %s" % [kinds])
	var hud = ColonyHud.new()
	t.root.add_child(hud)
	var tip := func() -> String:
		hud.poll_now()
		hud.refresh(s, 0)
		return (hud._res_chips[stone] as Control).tooltip_text
	WD._set_town(c, stone, 0)
	t.check(not String(tip.call()).contains("wait"), "no site, no line: '%s'" % tip.call())
	var a: Dictionary = WD._site(c, kinds[0], 6)
	var na := String(Defs.bdef(kinds[0]).name).to_lower()
	t.check(String(tip.call()).contains("1 site waits for it: %s." % na), "one site: '%s'" % tip.call())
	WD._site(c, kinds[1], 14)
	var both: String = tip.call()
	t.check(both.contains("2 sites wait for it: ") and both.contains(na) and both.contains(String(Defs.bdef(kinds[1]).name).to_lower()), "two sites: '%s'" % both)
	t.check(SurvivalHud.sites_waiting(c, stone) == 2, "as the sim counts them: %d" % SurvivalHud.sites_waiting(c, stone))
	a.delivered[stone] = Defs.cost_of(a)[stone]
	t.check(String(tip.call()).contains("1 site waits for it: ") and not String(tip.call()).contains(na + "."), "the first has its stone: '%s'" % tip.call())
	hud.free()
