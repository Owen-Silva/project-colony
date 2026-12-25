extends RefCounted
## Lane own-levers: the study grant and the skilled post bonus on the Government screen's Laws page, by the real buttons.
## Each press is one econ_set_school with the number the row shows next; a minister in office can be overruled and gets
## the lever back from "Hand back"; a guest changes his own town only; the words show the numbers the sim pays with.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Econ = preload("res://sim/econ/econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Contract = preload("res://ui/contract.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Ed = preload("res://tests/test_edminister.gd")
const TownRig = preload("res://tests/test_gov_screen.gd")
const Wire = preload("res://tests/test_army_wire.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const EDU := 16

var h = TownRig.new()

## A main on the world s with the Laws page open.
func _open(t, s):
	var m = h._new_main(t, false)
	m._attach(s)
	m._push_me()
	return m

func _laws(m):
	m.cit_ui.sync()
	var g = m.cit_ui.gov
	if not g.is_open():
		h._tap(m, KEY_6)
	g.show_tab("laws")
	g.refresh()
	return g

func _btn(g, name: String) -> Button:
	return g.root.find_child(name, true, false) as Button

func _queue_of(m, type: String) -> Array:
	return m.sim._queue.filter(func(c): return String(c.get("type")) == type)

func _row(lever: String) -> Array:
	return GovScreen.SCHOOL_ROWS.filter(func(r): return String(r[0]) == lever)[0]

## A scholar and a crew member in a smithy, so both rows have someone to pay.
func _people(t, s) -> void:
	var c = s.colony
	var cit = c.cit
	c.tech.unlock("armoury")
	var at: Vector2i = Sandbox._spot(s, "smithy", c.home)
	var was: bool = c.instant_build
	c.instant_build = true
	var bid: int = c.place("smithy", at.x, at.y)
	c.instant_build = was
	if bid > 0:
		c.debug_complete(bid)
	t.check(bid > 0, "a smithy stands")
	var got := 0
	for a in c.agents:
		if cit.household_of(int(a.id)) <= 0 or int(a.get("ls", 0)) != 0 or got >= 3:
			continue
		if got < 2:
			cit.set_job(int(a.id), DC.Job.STUDY, 0)
		else:
			cit.set_job(int(a.id), DC.Job.CREW, 0)
			a.b = bid
		got += 1
	t.check(got == 3, "two scholars and a smith")

## The meals the sim itself pays out for the two levers now: on a copy without the charter, where the paid meals leave
## the public store and stay with the families.
func _paid(t, s, grant: int, bonus: int) -> int:
	var copy = Sim.new()
	copy.from_dict(s.to_dict())
	var cit = copy.colony.cit
	cit.chartered = false
	cit.gov.study_grant = grant
	cit.gov.post_bonus = bonus
	for r in Defs.FOOD_EAT_ORDER:
		cit.pub[r] = 100000
	var before := 0
	for r in Defs.FOOD_EAT_ORDER:
		before += int(cit.pub[r])
	t.check(int(cit.gov._pay_jobs_laws(cit)) == 0, "nobody goes short")
	var after := 0
	for r in Defs.FOOD_EAT_ORDER:
		after += int(cit.pub[r])
	return before - after

func test_school_words(t) -> void:
	var g := _row("study_grant")
	t.check(GovScreen.school_line(g, 2, 14) == "Meals a day for each student. Today: 14 students x 2 = 28 meals", "%s" % GovScreen.school_line(g, 2, 14))
	t.check(GovScreen.school_line(g, 1, 1) == "Meals a day for each student. Today: 1 student x 1 = 1 meal", "one of each: %s" % GovScreen.school_line(g, 1, 1))
	t.check(GovScreen.school_meals(0) == "0 meals" and GovScreen.school_meals(1) == "1 meal", "meal and meals")
	for row in GovScreen.SCHOOL_ROWS:
		t.check(String(row[0]) in ["study_grant", "post_bonus"], "a lever the sim takes: %s" % row[0])
		for part in [row[1], row[2], row[4]]:
			t.check(not String(part).contains(" - ") and not String(part).contains(";"), "plain words: %s" % part)

## A row's whole line can be read on the page, also in a big town at the most meals. The rows stand in a list that scrolls,
## so its scroll bar's width is not theirs.
func scene_test_school_line_fits_its_row(t) -> void:
	var m = _open(t, Ed._town(43))
	var g = _laws(m)
	for row in GovScreen.SCHOOL_ROWS:
		var note: Label = g.school_ctl[String(row[0])].note
		var list: ScrollContainer = g.pages.laws.find_child("LawRows", true, false).get_parent()
		var room: float = GovScreen.PAGE_ART.x * GameTheme.ui_scale - list.get_v_scroll_bar().get_combined_minimum_size().x
		for c in note.get_parent().get_children():
			if c != note:
				room -= (c as Control).get_combined_minimum_size().x + note.get_parent().get_theme_constant("separation")
		var line := GovScreen.school_line(row, CE.SCHOOL_LEVER_MAX, 999)
		var w: float = note.get_theme_font("font").get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, note.get_theme_font_size("font_size")).x
		t.check(w > 0 and w <= room, "'%s' is %.0f px wide, the row has %.0f" % [line, w, room])
	m.queue_free()

func scene_test_school_steppers(t) -> void:
	var s = Ed._town(43)
	var m = _open(t, s)
	var g = _laws(m)
	t.check(g.is_open(), "Government is open")
	for row in GovScreen.SCHOOL_ROWS:
		var lever := String(row[0])
		var up := _btn(g, "SchoolUp_" + lever)
		var dn := _btn(g, "SchoolDown_" + lever)
		t.check(up != null and dn != null, lever + ": both buttons are there")
		if up == null or dn == null:
			continue
		t.check(GovScreen.school_value(s, lever) == 0 and dn.disabled and not up.disabled, lever + ": at 0 only + works")
		for v in range(1, CE.SCHOOL_LEVER_MAX + 1):
			var n0: int = _queue_of(m, "econ_set_school").size()
			up.pressed.emit()
			var q := _queue_of(m, "econ_set_school")
			t.check(q.size() == n0 + 1 and String(q[-1].name) == lever and int(q[-1].n) == v, "%s: + sends one command for %d" % [lever, v])
			h._steps(m, 2)
			g.refresh()
			t.check(GovScreen.school_value(s, lever) == v, "%s: the sim has %d" % [lever, v])
			t.check((g.school_ctl[lever].value as Label).text == GovScreen.school_meals(v), "%s: the row shows %d" % [lever, v])
		t.check(up.disabled and not dn.disabled, lever + ": at 10 only - works")
		g._step_school(lever, 1)
		t.check(_queue_of(m, "econ_set_school").is_empty(), lever + ": nothing is sent past 10")
		dn.pressed.emit()
		var qd := _queue_of(m, "econ_set_school")
		t.check(qd.size() == 1 and int(qd[-1].n) == CE.SCHOOL_LEVER_MAX - 1, lever + ": - sends one command for 9")
		h._steps(m, 2)
	# save and load keeps both
	var copy = Sim.new()
	copy.from_dict(s.to_dict())
	t.check(copy.state_hash() == s.state_hash(), "the loaded world is the same world")
	m._attach(copy)
	g = _laws(m)
	for row in GovScreen.SCHOOL_ROWS:
		t.check((g.school_ctl[String(row[0])].value as Label).text == "9 meals", "%s after a load: %s" % [row[0], (g.school_ctl[String(row[0])].value as Label).text])
	m.queue_free()

func scene_test_school_steppers_say_why_not(t) -> void:
	var m = h._new_main(t, true)
	h._steps(m, 3)
	var g = _laws(m)
	var why: String = g.school_why(m.sim)
	t.check(why in [GovScreen.SCHOOL_NO_JOBS, GovScreen.SCHOOL_NO_CHARTER], "a new town has a reason: '%s'" % why)
	for row in GovScreen.SCHOOL_ROWS:
		var lever := String(row[0])
		for name in ["SchoolUp_", "SchoolDown_"]:
			var b := _btn(g, name + lever)
			t.check(b.disabled and b.tooltip_text == why, "%s%s is off and says why" % [name, lever])
		t.check((g.school_ctl[lever].note as Label).text == why, "the row says why too")
		g._step_school(lever, 1)
	t.check(_queue_of(m, "econ_set_school").is_empty(), "nothing is sent")
	m.queue_free()

## The two rows with nothing to show: both buttons grey, the reason on the row and on the buttons, a press sends nothing.
func _grey(t, m, g, why: String, who: String) -> void:
	t.check(g.school_why(m.sim) == why, "%s: the reason is '%s', got '%s'" % [who, why, g.school_why(m.sim)])
	for row in GovScreen.SCHOOL_ROWS:
		var lever := String(row[0])
		for name in ["SchoolUp_", "SchoolDown_"]:
			var b := _btn(g, name + lever)
			t.check(b.disabled and b.tooltip_text == why, "%s: %s%s is grey and says why ('%s')" % [who, name, lever, b.tooltip_text])
		t.check((g.school_ctl[lever].note as Label).text == why, "%s: the row says '%s'" % [who, (g.school_ctl[lever].note as Label).text])
		t.check((g.school_ctl[lever].value as Label).text == "0 meals", "%s: no meals (%s)" % [who, (g.school_ctl[lever].value as Label).text])
		g._step_school(lever, 1)
	t.check(not (g.school_lock.row as Control).visible, who + ": no minister's row")
	t.check(_queue_of(m, "econ_set_school").is_empty(), who + ": nothing is sent")

## The page of a player whose part of the world is missing (the full test found 7 script errors here): a world without
## citizens, a guest in it, a player with no town, wage jobs off. The runner counts every script error.
func scene_test_school_page_without_numbers(t) -> void:
	var m = h._new_main(t, false)
	h._steps(m, 3)
	var g = m.cit_ui.gov
	t.check(m.sim.colony.cit == null, "a world without citizens")
	g.open()
	g.show_tab("laws")
	t.check(g.is_open() and g.info.text == GovScreen.NO_CITIZENS, "no citizens: the page opens and the head line says so ('%s')" % g.info.text)
	_grey(t, m, g, GovScreen.NO_CITIZENS, "no citizens")
	g._refresh_laws(m.sim)
	_grey(t, m, g, GovScreen.NO_CITIZENS, "no citizens, the laws page alone")
	var duo: Array = Wire._duo(t, 4242)
	if not duo.is_empty():
		var s = duo[0]
		m._attach(s)
		g = m.cit_ui.gov
		Contract.me_override = 1
		g.open()
		g.show_tab("laws")
		_grey(t, m, g, GovScreen.NO_CITIZENS, "a guest")
		var town = s.players[1].colony
		s.players[1].colony = null
		if Contract.colony(s) == null:
			g.refresh()
			# space: the whole page gives way to one line (ui/no_colony.gd), so no row can be seen or pressed
			var line = g.panel.get_child(0).get_node_or_null("NoColonyLine")
			t.check(line != null and line.is_visible_in_tree() and line.text == Contract.NO_COLONY, "no town: one line says so")
			t.check(g.school_why(s) == GovScreen.NO_TOWN, "no town: the reason is '%s'" % g.school_why(s))
			for row in GovScreen.SCHOOL_ROWS:
				for name in ["SchoolUp_", "SchoolDown_"]:
					t.check(not _btn(g, name + String(row[0])).is_visible_in_tree(), "no town: %s%s is not on the screen" % [name, row[0]])
				g._step_school(String(row[0]), 1)
			t.check(_queue_of(m, "econ_set_school").is_empty(), "no town: nothing is sent")
			g._refresh_school(s)
		else:
			t.check(false, "test setup: the guest still has a town")
		s.players[1].colony = town
		Contract.me_override = -1
	g.close()
	m.queue_free()

func scene_test_school_page_wage_jobs_off(t) -> void:
	var s = Ed._town(43)
	var m = _open(t, s)
	var g = _laws(m)
	t.check(g.school_why(s) == "", "with wage jobs on both rows work")
	s.colony.cit.jobs_on = false
	g.refresh()
	_grey(t, m, g, GovScreen.SCHOOL_NO_JOBS, "wage jobs off")
	m.queue_free()

func scene_test_school_overrule_and_hand_back(t) -> void:
	var s = Ed._town(43)
	var off = s.colony.econ.officials
	Ed._fund(s.colony.econ)
	Ed._send(s, CE.hire_official(s.tick, "education", int(off.candidates(EDU)[0].cand)))
	t.check(off.filled(EDU), "an Education minister sits")
	var m = _open(t, s)
	var g = _laws(m)
	var lock: Control = g.school_lock.row
	var back := _btn(g, "HandBack_school")
	t.check(lock.visible and (g.school_lock.label as Label).text.contains(off.official_name(EDU)), "the row names the minister: %s" % (g.school_lock.label as Label).text)
	t.check(not back.visible, "nothing to hand back yet")
	var tall: float = (g.pages.laws as Control).get_combined_minimum_size().y / GameTheme.ui_scale
	t.check(tall <= GovScreen.PAGE_ART.y, "with the minister's row the page still ends above the footer line: %.0f of %.0f" % [tall, GovScreen.PAGE_ART.y])
	t.check(g.pages.laws.find_child("LawRows", true, false).is_ancestor_of(back), "its rows scroll (each one is reached in tests/test_bar_clear.gd)")
	var v := GovScreen.school_value(s, "study_grant")
	var name := "SchoolUp_study_grant" if v < CE.SCHOOL_LEVER_MAX else "SchoolDown_study_grant"
	var want := v + (1 if v < CE.SCHOOL_LEVER_MAX else -1)
	h._press(g.root, name)
	t.check(_queue_of(m, "econ_set_school").size() == 1, "one press, one command")
	h._steps(m, 2)
	g.refresh()
	t.check(GovScreen.school_value(s, "study_grant") == want and off.is_held(EDU, "school:study_grant"), "overruled: %d, held" % want)
	t.check(off.filled(EDU), "the minister stays on")
	t.check(back.visible and (g.school_lock.label as Label).text.contains("Set by you: study grant"), "the row says what I set: %s" % (g.school_lock.label as Label).text)
	h._press(g.root, "HandBack_school")
	var q := _queue_of(m, "econ_hand_back")
	t.check(q.size() == 1 and String(q[0].key) == "school:study_grant", "Hand back sends one command for the one lever")
	h._steps(m, 2)
	g.refresh()
	t.check(not off.is_held(EDU, "school:study_grant") and not back.visible, "handed back")
	m.queue_free()

## The panel is 600 art px wide and runs off the right side of a small window: there "Hand back" stands first in its row,
## whole on the screen, with what it hands back next to it. In a window with room it stays last.
## The rows stand in a list (on a phone the whole page is one, nits-2): the row can lie further down, so the test scrolls to
## it as a player does. A click where the row would be without scrolling lands under the list, on nothing.
func scene_test_school_hand_back_on_small_windows(t) -> void:
	var was := GameTheme.ui_scale
	var s = Ed._town(43)
	var off = s.colony.econ.officials
	Ed._fund(s.colony.econ)
	Ed._send(s, CE.hire_official(s.tick, "education", int(off.candidates(EDU)[0].cand)))
	var m = Rig.main_at(t, "handback", Vector2i(1280, 720), s)
	var g = _laws(m)
	if not g.is_open():
		g.open()
		g.show_tab("laws")
	for vp: Vector2i in [Vector2i(1024, 768), Vector2i(393, 852), Vector2i(320, 568), Vector2i(1280, 720)]:
		m.get_parent().size = vp
		Rig.settle(m)
		h._press(g.root, "SchoolUp_study_grant" if GovScreen.school_value(s, "study_grant") < CE.SCHOOL_LEVER_MAX else "SchoolDown_study_grant")
		h._steps(m, 2)
		g.refresh()
		Rig._sort(g.root)
		var back := _btn(g, "HandBack_school")
		var list: ScrollContainer = g.page_scroll if g.phone else g.pages.laws.find_child("LawRows", true, false).get_parent()
		list.ensure_control_visible(back)
		Rig.settle(m)
		t.check(list.get_global_rect().encloses(back.get_global_rect()), "%s: Hand back is whole inside the list (%s in %s)" % [vp,
			back.get_global_rect(), list.get_global_rect()])
		var r := back.get_global_rect()
		t.check(back.is_visible_in_tree() and r.has_area() and Rect2(Vector2.ZERO, Vector2(vp)).encloses(r), "%s: Hand back is whole on the screen (%s)" % [vp, r])
		var txt: String = (g.school_lock.label as Label).text
		var wide := vp.x == 1280
		t.check(txt.begins_with("Run by") == wide and txt.contains("Set by you: study grant"), "%s: the words nearest the button say what it hands back (%s)" % [vp, txt])
		t.check(back.get_index() == (1 if wide else 0), "%s: the button's place in the row is %d" % [vp, back.get_index()])
		Rig.press(t, m, back, "%s: Hand back" % vp)
		t.check(_queue_of(m, "econ_hand_back").size() == 1, "%s: one click, one command" % vp)
		h._steps(m, 2)
		g.refresh()
		t.check(not off.is_held(EDU, "school:study_grant") and not back.visible, "%s: handed back" % vp)
	Rig.done(m)
	GameTheme.ui_scale = was

func scene_test_school_text_equals_the_sim_after_a_day(t) -> void:
	var s = Ed._town(43)
	var m = _open(t, s)
	var g = _laws(m)
	h._press(g.root, "SchoolUp_study_grant")
	h._steps(m, 2)
	g.refresh()
	h._press(g.root, "SchoolUp_study_grant")
	h._press(g.root, "SchoolUp_post_bonus")
	var day: int = s.tick / Defs.DAY_TICKS
	while s.tick / Defs.DAY_TICKS == day:
		s.step()
	h._steps(m, 5)
	_people(t, s)
	var n := GovScreen.school_people(s.colony.cit)
	t.check(n.x >= 2 and n.y >= 1, "someone to pay in both rows: %s" % n)
	g._school_ms = -GovScreen.SCHOOL_COUNT_MS
	g.refresh()
	var a := GovScreen.school_value(s, "study_grant")
	var b := GovScreen.school_value(s, "post_bonus")
	t.check(a == 2 and b == 1, "still what I set a day ago: %d and %d" % [a, b])
	var paid_a := _paid(t, s, a, 0)
	var paid_b := _paid(t, s, 0, b)
	t.check(paid_a == n.x * a and paid_b == n.y * b, "the sim pays %d and %d meals, the screen counts %s" % [paid_a, paid_b, n])
	t.check((g.school_ctl.study_grant.note as Label).text.ends_with("= %d meals" % paid_a), (g.school_ctl.study_grant.note as Label).text)
	t.check((g.school_ctl.post_bonus.note as Label).text.ends_with("= %d %s" % [paid_b, "meal" if paid_b == 1 else "meals"]), (g.school_ctl.post_bonus.note as Label).text)
	m.queue_free()

func scene_test_school_guest_changes_his_own_town(t) -> void:
	var was_c: bool = Sim.citizens_new_worlds
	var was_j: bool = HostColony.jobs_new_worlds
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	var duo: Array = Wire._duo(t, 4242)
	Sim.citizens_new_worlds = was_c
	HostColony.jobs_new_worlds = was_j
	if duo.is_empty():
		return
	var s = duo[0]
	for i in 3:
		s.step()
	for p in s.players:
		var c = p.colony
		var e = Econ.new()
		var why: String = e.charter(c.econ_charter_input(), int(s.tick))
		t.check(why == "", "player %d has a charter %s" % [p.pid, why])
		c.econ = e
		c.cit_host.cit.handover()
	var m = _open(t, s)
	Contract.me_override = 1
	m.me = 1
	m._push_me()
	var g = _laws(m)
	t.check(not _btn(g, "SchoolUp_study_grant").disabled, "the guest's + works: '%s'" % g.school_why(s))
	h._press(g.root, "SchoolUp_study_grant")
	h._steps(m, 2)
	g.refresh()
	t.check(int(s.players[1].colony.cit.gov.study_grant) == 1, "the guest's own town has 1 meal")
	t.check(int(s.players[0].colony.cit.gov.study_grant) == 0, "the host's town is untouched")
	t.check((g.school_ctl.study_grant.value as Label).text == "1 meal", "and the guest reads his own")
	Contract.me_override = -1
	m.queue_free()

## The count runs once a second while the page is open: what it costs in a town of 200 (the number is printed).
func test_school_count_is_cheap(t) -> void:
	var s = Ed._town(43)
	var c = s.colony
	while c.agents.size() < 200:
		var a: Dictionary = c._new_agent(c.home)
		c.agents.append(a)
		c.cit_host.added(a, 0, true)
	GovScreen.school_people(c.cit)
	var t0 := Time.get_ticks_usec()
	for i in 20:
		GovScreen.school_people(c.cit)
	var us := (Time.get_ticks_usec() - t0) / 20
	print("own-levers: school_people with %d people takes %d us" % [c.agents.size(), us])
	t.check(us < 100000, "counting %d people took %d us" % [c.agents.size(), us])
