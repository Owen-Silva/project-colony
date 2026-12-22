extends RefCounted
## Lane simp-c (simplicity round 3): the leftover confusing screens made plain, no feature removed.
##   item 3: Economy Taxes & levers: the eight taxes sit in one "Tax rates" card with ONE Apply that sends the same
##           econ_set_tax commands a per-row Apply sent; the Overview advisor lines are short (<= 2 sentences, fit).

const EconScreen = preload("res://ui/econ/econ_screen.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const Fake = preload("res://tools/econ_ui_fake.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const GameTheme = preload("res://ui/game_theme.gd")

func _free(s) -> void:
	if s.get_parent() != null:
		s.get_parent().remove_child(s)
	s.free()

# --- item 3: one Tax rates card, one Apply ----------------------------------------------------------------------

func scene_test_simp_c_tax_card_one_apply(t) -> void:
	var s = EconScreen.new()
	t.root.add_child(s)
	s.use_fake(Fake.make("early"))
	s.open(null)
	s.show_page("levers")
	var pg = s.pages.levers
	t.check(pg.find_child("TaxCard", true, false) != null, "levers: a Tax rates card")
	for k in ["inc_all", "inc0", "inc1", "inc2", "inc3", "profit", "sales", "land"]:
		t.check(pg.find_child("Apply_" + k, true, false) == null, "levers: no Apply of its own on tax %s" % k)
		t.check(pg.find_child("Step_" + k, true, false) != null, "levers: tax %s keeps its stepper" % k)
	for k in ["rate", "min_wage", "benefit", "pub0"]:
		t.check(pg.find_child("Apply_" + k, true, false) != null, "levers: %s keeps its own Apply" % k)
	var ap: Button = pg.find_child("TaxApply", true, false)
	var note: Label = pg.find_child("TaxPending", true, false)
	t.check(ap != null and note != null, "levers: TaxApply + TaxPending")
	if ap == null or note == null:
		_free(s)
		return
	t.check(ap.disabled and note.text == "", "nothing pending: Apply grey, no note ('%s')" % note.text)
	# all classes first in the sent order even when changed after a class rate
	var v1 := int(pg.lv.inc1.cur)
	var vs := int(pg.lv.sales.cur)
	var va := int(pg.lv.inc_all.cur)
	pg.lv.inc1.st.nudge(1)
	pg.lv.sales.st.nudge(2)
	pg.lv.inc_all.st.nudge(1)
	t.check(not ap.disabled and note.text == "3 rates not sent yet", "three pending: Apply lit ('%s')" % note.text)
	s.sent.clear()
	ap.pressed.emit()
	t.check(s.sent.size() == 3, "one Apply sends 3 commands (%s)" % [s.sent])
	if s.sent.size() == 3:
		var want := [{"which": "income", "cls": -1, "bp": va + pg.TAX_STEP[0]}, {"which": "income", "cls": 1,
			"bp": v1 + pg.TAX_STEP[0]}, {"which": "sales", "bp": vs + 2 * pg.TAX_STEP[2]}]
		for i in 3:
			var got: Dictionary = s.sent[i]
			t.check(String(got.type) == "econ_set_tax" and CE.validate(got) == "", "cmd %d is a valid econ_set_tax (%s)" % [i, got])
			for f in want[i]:
				t.check(str(got.get(f)) == str(want[i][f]), "cmd %d: %s = %s, want %s" % [i, f, got.get(f), want[i][f]])
	t.check(ap.disabled and note.text == "", "after Apply: grey again, no note ('%s')" % note.text)
	# a lever moved back to its value is not pending
	pg.lv.land.st.nudge(1)
	pg.lv.land.st.nudge(-1)
	t.check(ap.disabled, "a rate moved back is not pending")
	_free(s)

func scene_test_simp_c_tax_card_fits_720_and_1080(t) -> void:
	var s = EconScreen.new()
	t.root.add_child(s)
	s.use_fake(Fake.make("crash"))
	s.open(null)
	var pg = s.pages.levers
	for vp: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		var k := GameTheme.scale_for(vp)
		GameTheme.ui_scale = k
		s.root.theme = GameTheme.get_theme(k)
		GameTheme.rescale_tree(s.root)
		s.show_page("levers")
		(pg.locks.tax.btn as Control).visible = true   # widest title row: Tax rates, Apply, caps, Hand back
		P1210C._layout(s)
		var card: Control = pg.find_child("TaxCard", true, false)
		var col: Control = card.get_parent()
		var right := 0.0
		for c in card.find_children("*", "Control", true, false):
			if (c as Control).is_visible_in_tree():
				right = maxf(right, (c as Control).get_global_rect().end.x)
		t.check(right <= col.get_global_rect().end.x + 0.5, "%s: Tax rates card fits its column (%.0f > %.0f)" % [vp, right,
			col.get_global_rect().end.x])
		# a too-wide row would grow the column itself, so also hold the column to its set width
		t.check(col.size.x <= pg.COL_W * GameTheme.ui_scale + 0.5, "%s: lever column keeps its width (%.0f > %.0f)" % [vp,
			col.size.x, pg.COL_W * GameTheme.ui_scale])
		# the one Apply and its note show without scrolling (they sat under Land tax, cut in half by the lever area)
		P1210C._layout(s)
		var view: Rect2 = pg.lever_scroll.get_global_rect()
		for nm in ["TaxApply", "TaxPending"]:
			var r: Rect2 = (pg.find_child(nm, true, false) as Control).get_global_rect()
			t.check(view.size.y > 0 and r.position.y >= view.position.y - 0.5 and r.end.y <= view.end.y + 0.5,
				"%s: %s inside the lever area without scrolling (%s in %s)" % [vp, nm, r, view])
	_free(s)

# --- item 3: advisor lines short --------------------------------------------------------------------------------

func test_simp_c_advisor_lines_short(t) -> void:
	var Over = load("res://ui/econ/page_overview.gd")
	var page = Over.new()
	var gov_role := -1
	for r in DE.ROLE_COUNT:
		if "econ_set_rate" in DE.ROLES[r].cmds:
			gov_role = r
	var snaps: Array = []
	for sc in Fake.SCENARIOS:
		snaps.append(Fake.make(sc))
	# one warning per snapshot (only the two most urgent show), big numbers, each holder of the lever
	var hist_up := {"infl_bp": [180, 400, 900, 1690], "treasury": [190000000000, 180000000000, 170000000000, 166000000000]}
	var calm := {"infl_bp": 300, "rate_bp": 500, "treasury": 166000000000, "u_bp": 300, "gdp_growth_bp": 100}
	var variants: Array = [{"budget": {"in_arrears": true}}, {"budget": {"bal_rate": -4093000000000}},
		{"budget": {"in_arrears": true}, "tax": 6000}, {"budget": {"bal_rate": -4093000000000}, "tax": 6000},
		{"hist": hist_up, "tax": 4550},
		{"budget": {"bal_rate": -409300000}}, {"hist": hist_up}, {"hist": hist_up, "auto": true},
		{"hist": hist_up, "roles": [{"role": gov_role, "filled": true, "name": "Ada"}]},
		{"ind": {"infl_bp": 1690}}, {"ind": {"infl_bp": 1690}, "auto": true}, {"ind": {"infl_bp": -1250}},
		{"ind": {"u_bp": 3920}}, {"ind": {"u_bp": 850}}, {"ind": {"gdp_growth_bp": -1250}, "days": 12},
		{"ind": {"gov_debt": 900000000000, "gdp_y": 12200000000}}, {"days": 0}]
	for v: Dictionary in variants:
		var ind := calm.duplicate()
		ind.merge(v.get("ind", {}), true)
		snaps.append({"ind": ind, "bank": {"rate_bp": int(ind.rate_bp), "auto": bool(v.get("auto", false))},
			"gov": {"budget": v.get("budget", {}), "tax": {"income": int(v.get("tax", 1500))}, "payroll_day": 1000000}, "officials": {"roles": v.get("roles", [])},
			"stats": {"days": int(v.get("days", 10)), "hist": v.get("hist", {})}})
	var n := 0
	for sn in snaps:
		page.snap = sn
		for h in page.advisor_hints(sn):
			var line := String(h)
			n += 1
			if line == EUI.FREIGHT_LATER:
				continue
			t.check(line.length() <= page.ADVICE_MAX and not line.ends_with("..."), "advisor line fits uncut (%d): '%s'" % [
				line.length(), line])
			t.check(line.split(". ", false).size() <= 2, "advisor line is at most two sentences: '%s'" % line)
	t.check(n >= 12, "advisor lines checked (%d)" % n)
	var long := "One. Two. Three is a sentence too many and this line keeps going on well past what fits in the row."
	var c: String = page.cap_line(long)
	t.check(c.length() <= page.ADVICE_MAX and c.split(". ", false).size() <= 2, "cap_line cuts to two sentences and the cap: '%s'" % c)
	page.free()

# --- item 4: boat times in the HUD clock's hours and days, never ticks or seconds ------------------------------

func test_simp_c_boat_eta_in_game_hours(t) -> void:
	var LP = load("res://ui/transport/lines_panel.gd")
	var D = load("res://sim/defs.gd")
	var hr := float(D.DAY_TICKS) / 24.0
	var want := {0: "under half an hour", int(hr * 0.2): "under half an hour", 420: "about half an hour",
		int(hr): "about an hour", int(hr * 3): "about 3 hours", int(hr * 23): "about 23 hours",
		int(hr * 24): "about 1 day", int(hr * 28): "about 1 day 4 hours", int(hr * 50): "about 2 days 2 hours",
		int(hr * 24 * 5): "about 5 days", -30: "under half an hour"}
	for k in want:
		var got: String = LP.eta_text(int(k))
		t.check(got == want[k], "eta_text(%d) = '%s', want '%s'" % [k, got, want[k]])
	for k in [1, 200, 420, 5000, 90000, 400000]:
		var s: String = LP.eta_text(k)
		t.check(not ("tick" in s) and not (" s" in s) and not ("min" in s), "no ticks/seconds/minutes: '%s'" % s)

# --- item 5: a dock's Lines / Board say what they do, and wait for a second dock --------------------------------

class FakeTransport extends RefCounted:
	var ports := {}
	func port(id: int) -> Dictionary:
		return ports.get(id, {})
	func port_of_building(bid: int) -> int:
		for id in ports:
			if int(ports[id].bid) == bid:
				return int(id)
		return 0
	func ports_of(pid: int) -> Array:
		var out: Array = []
		for id in ports:
			if int(ports[id].pid) == pid:
				out.append(ports[id])
		return out
	func lines_of(_pid: int) -> Array:
		return []
	func port_name(id: int) -> String:
		return "Dock %d" % id if ports.has(id) else ""

class FakeSim extends RefCounted:
	var transport = FakeTransport.new()

func scene_test_simp_c_port_row_waits_for_two_docks(t) -> void:
	var LP = load("res://ui/transport/lines_panel.gd")
	var DT = load("res://sim/transport/defs_transport.gd")
	var s := FakeSim.new()
	s.transport.ports[1] = {"id": 1, "pid": 0, "kind": DT.P_DOCK, "bid": 11}
	s.transport.ports[2] = {"id": 2, "pid": 0, "kind": DT.P_AIRPORT, "bid": 12}
	s.transport.ports[3] = {"id": 3, "pid": 1, "kind": DT.P_DOCK, "bid": 13}     # someone else's dock: no pair
	var row = LP.Row.new()
	t.root.add_child(row)
	row.show_building(s, 11)
	t.check(row.visible and row.info.text == "Dock 1: 0 lines", "one dock: the row shows its line count ('%s')" % row.info.text)
	t.check(not row.btn_row.visible and row.hint.visible and row.hint.text == LP.Row.ONE_DOCK_HINT,
		"one dock (an airport and a rival's dock don't pair): Lines/Board hidden, hint '%s'" % row.hint.text)
	row.show_building(s, 12)
	t.check(not row.btn_row.visible and row.hint.text == LP.Row.ONE_DOCK_HINT_AIR, "one airport: '%s'" % row.hint.text)
	t.check(row.lines_btn.tooltip_text == LP.Row.LINES_TIP_AIR and row.board_btn.tooltip_text == LP.Row.BOARD_TIP_AIR,
		"airport tooltips say plane")
	s.transport.ports[4] = {"id": 4, "pid": 0, "kind": DT.P_HARBOUR, "bid": 14}
	row.show_building(s, 11)
	t.check(row.btn_row.visible and not row.hint.visible, "dock + harbour: Lines and Board show, hint hides")
	t.check(row.lines_btn.tooltip_text == LP.Row.LINES_TIP and row.board_btn.tooltip_text == LP.Row.BOARD_TIP
		and "docks" in row.lines_btn.tooltip_text and "\n" not in row.lines_btn.tooltip_text, "one-line dock tooltips")
	row.show_building(s, 12)
	t.check(not row.btn_row.visible, "the airport still has no partner")
	row.show_building(s, 13)
	t.check(not row.visible, "a rival's dock: no row")
	_free(row)

# --- item 7: the Players panel's PC buttons say what they do -----------------------------------------------------

const P1210C = preload("res://tests/test_polish_1210c.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Contract = preload("res://ui/contract.gd")

## The host's guest row: "Move to a new PC" (the joiner's "Moving to a new PC, or adding one?" words; the old PC stops) and
## "Add another PC" (was "Link another PC"; both PCs keep playing). Nothing is pressed for real.
func scene_test_simp_c_players_pc_names(t) -> void:
	var keep: int = GameTheme.ui_scale
	var sv := P1210C._viewport(t, Vector2i(1280, 720))
	var s = P1210C.FakeHost.new()
	s.list = [P1210C._p(0, "Hosty", -1, true, true), P1210C._p(1, "Alice", 52)]
	var p = PlayersPanel.new()
	sv.add_child(p)
	P1210C._scale(p)
	p.open(s)
	P1210C._layout(p.root)
	var mv: Button = p.buttons.get("move_1")
	var ln: Button = p.buttons.get("link_1")
	t.check(mv != null and mv.text == "Move to a new PC", "move button says Move to a new PC: %s" % (mv.text if mv else "none"))
	t.check(ln != null and ln.text == "Add another PC", "link button says Add another PC: %s" % (ln.text if ln else "none"))
	if mv != null:
		t.check("can't play it after" in mv.tooltip_text, "move tip says the old PC stops: %s" % mv.tooltip_text)
	if ln != null:
		t.check("Both PCs keep playing it" in ln.tooltip_text, "add tip says both PCs keep playing: %s" % ln.tooltip_text)
	for b: Button in p.root.find_children("*", "Button", true, false):
		t.check(not ("Link another PC" in b.text) and not ("Move to new PC" in b.text), "old wording gone: %s" % b.text)
	t.check(s.calls.is_empty(), "nothing pressed: %s" % [s.calls])
	p.close()
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()
	P1210C._done(sv, keep)
