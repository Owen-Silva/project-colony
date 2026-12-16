extends SceneTree
## Lane v021-simp-econ: the Economy window clean-up checked in the running game (main.tscn) through its REAL
## controls, the way a player gets there: G opens Government, its Economy tab, then the Open button. Buttons are
## fired with the `pressed` signal a click fires (hidden or disabled buttons are never pressed: reported), keys go
## through Input.parse_input_event. Never sends a sim command for the checks themselves.
##
## Case a: a fresh chartered citizens town (tests/test_citizens_charter.gd _town, charter signed with the Town Hall's
##   Sign / Confirm), before any listing: the Exchange tab is hidden, Businesses shows because the charter founds
##   companies from the family workplaces (hidden only with none), Officials shows only
##   because a candidate is shortlisted (its Hire button is the only way to a first official), the header has one day
##   counter ("Charter year 1, day N"), the window opens on Overview with the Advisor line on top.
## Case b: days later (the sim founds companies itself at the end of charter quarter 1), a stock listed (harness hook:
##   the govqa hook 5 IPO) and an official hired with the Officials page's real Hire button: all three tabs show and
##   each opens on content; closing and reopening lands on Overview again.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/simp_econ_qa.gd -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_simp_econ.sh. Output: "SIMPECON ROW PASS|FAIL|SKIP | case | what | should | got | shot",
## then "SIMPECON SUMMARY res=.. pass=.. fail=.. skip=.. errors=.. shots=..". Exit 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const T = preload("res://tests/test_citizens_charter.gd")

const CHUNK := 900
const SETTLE_S := 0.6                    # > the Economy window's POLL_S (0.25 s)
const MAX_FIRM_DAYS := 12                # one charter year: entry runs at each quarter end (3 days)

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SIMPECON error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var case_id := "a"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "SKIP": 0}
var nshot := 0
var last_shot := ""
var jobs := true                         # --jobs=0: a wage-jobs-off town (case a only; the charter still founds companies)

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--jobs=0":
			jobs = false
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

func ff(n: int) -> void:
	var until: int = int(s.tick) + n
	while int(s.tick) < until:
		s.paused = false
		var k := 0
		while k < CHUNK and int(s.tick) < until:
			s.step()
			k += 1
		s.paused = true
		await process_frame
	await settle()

func row(verdict: String, what: String, should: String, got: String, sh := "") -> void:
	counts[verdict] = int(counts.get(verdict, 0)) + 1
	print("SIMPECON ROW %s | %s | %s | %s | %s | %s" % [verdict, case_id, what, should, got.replace("\n", " / "),
		sh if sh != "" else last_shot])

func check(ok: bool, what: String, should: String, got: String, sh := "") -> bool:
	row("PASS" if ok else "FAIL", what, should, got, sh)
	return ok

func shot(name: String) -> String:
	await _frames(2)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("simpecon_%s_%02d_%s_%s.png" % [case_id, nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("SIMPECON SHOT %s %s" % [p, img.get_size()])
	return last_shot

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame

func fnd(scope: Node, nm: String) -> Node:
	return scope.find_child(nm, true, false) if scope != null else null

func press(b) -> String:
	if b == null:
		return "missing"
	if not (b is BaseButton):
		return "not a button"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	if b.toggle_mode:
		b.set_pressed_no_signal(not b.button_pressed)
		b.toggled.emit(b.button_pressed)
	b.pressed.emit()
	return ""

func es():
	return main.econ_screen

func gov():
	return main.cit_ui.gov if main.cit_ui != null else null

func _snap() -> Dictionary:
	return es().source.snapshot() if es() != null and es().source != null else {}

func srect(c: Control) -> Rect2:
	var xf: Transform2D = c.get_global_transform_with_canvas()
	return Rect2(xf.origin, c.size * xf.get_scale())

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	HostColony.jobs_new_worlds = jobs
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main._set_zoom(0.75)
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	print("SIMPECON world tick=%d jobs_on=%s cit_on=%s chartered=%s" % [s.tick, str(UiApi.jobs_on(s)), str(UiApi.on(s)),
		str(Charter.chartered(c))])
	await ff(Defs.DAY_TICKS / 4)
	await sign_charter()
	case_id = "a" if jobs else "a-nojobs"
	await case_a()
	if jobs:
		case_id = "b"
		await case_b()
	print("SIMPECON SUMMARY res=%s pass=%d fail=%d skip=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL,
		counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

## The charter through the Town Hall panel's real Sign / Confirm buttons (as govqa does), then one day.
func sign_charter() -> void:
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	case_id = "setup"
	if hid == 0:
		row("FAIL", "Town Hall", "a finished Town Hall", "none")
		return
	main.select_building(hid)
	await settle()
	var why := press(fnd(main.hud_colony, "SignCharter"))
	await settle()
	var why2 := press(fnd(main.hud_colony, "ConfirmCharter"))
	await ff(Defs.DAY_TICKS / 2)
	check(why == "" and why2 == "" and Charter.chartered(c), "Sign + Confirm charter", "the town is chartered",
		"%s/%s chartered=%s" % [why, why2, str(Charter.chartered(c))])
	main.deselect()
	await settle()

## G -> Government's Economy tab -> Open: the player's way in. Closes the Economy window first if it is open.
func open_econ() -> bool:
	var g = gov()
	if g == null:
		row("FAIL", "Government window", "exists", "no cit_ui.gov")
		return false
	if main.hud.menu_open():
		press(main.hud._resume)
		await settle()
	if es().is_open():
		await key(KEY_ESCAPE)
		await settle()
	if not g.is_open():
		await key(KEY_G)
		await settle()
	if not g.is_open():
		row("FAIL", "G key", "opens Government", "not open")
		return false
	var why := press(g.tab_buttons.get("economy"))
	await settle()
	var why2 := press(g.econ_open_button)
	await settle()
	return check(why == "" and why2 == "" and es().is_open(), "G, Economy tab, Open", "the Economy window opens",
		"%s/%s open=%s" % [why, why2, str(es().is_open())])

func close_econ() -> void:
	if es().is_open():
		await key(KEY_ESCAPE)
		await settle()
	if gov() != null and gov().is_open():
		await key(KEY_ESCAPE)
		await settle()
	if main.hud.menu_open():
		press(main.hud._resume)
		await settle()

## Visible labels in the window that are not inside a page and read like a day counter ("Day 3", "day 5").
func header_day_labels() -> Array:
	var re := RegEx.new()
	re.compile("(?i)\\bday \\d+")
	var page_nodes: Array = es().pages.values()
	var hits: Array = []
	for l in es().find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or re.search(String(l.text)) == null:
			continue
		var in_page := false
		for p in page_nodes:
			if p == l or (p as Node).is_ancestor_of(l):
				in_page = true
				break
		if not in_page:
			hits.append(l)
	return hits

func overview_checks() -> void:
	var e = es()
	check(e.current == "overview" and e.pages.overview.is_visible_in_tree(), "landing page", "opens on Overview",
		"current=%s overview visible=%s" % [e.current, str(e.pages.overview.is_visible_in_tree())])
	var pg: Control = e.pages.overview
	var first = pg.get_child(0) if pg.get_child_count() > 0 else null
	var adv_txt := ""
	if first != null:
		for l in first.find_children("*", "Label", true, false):
			if String(l.text) != "Advisor" and String(l.text) != "":
				adv_txt = String(l.text)
				break
	var top_ok := true
	if first != null and first is Control:
		for ch in pg.get_children():
			if ch is Control and ch != first and (ch as Control).visible and srect(ch).position.y < srect(first).position.y:
				top_ok = false
	check(first != null and String(first.name) == "Advisor" and (first as Control).is_visible_in_tree() and top_ok,
		"Overview order", "the Advisor line is the first thing on Overview", "first=%s on top=%s text '%s'" % [
		first.name if first != null else "none", str(top_ok), adv_txt.left(90)])

func header_checks() -> void:
	var hits := header_day_labels()
	var t := ""
	for l in hits:
		t += "[" + String(l.text).left(60) + "] "
	var one: bool = hits.size() == 1 and hits[0] == es().date_label
	# lane simp-a (review item 6): the world's "Day N" like the top bar; the charter year moved to its tooltip
	var dl: Label = es().date_label
	check(one and String(dl.text).begins_with("Day %d" % int(s.day)) and String(dl.tooltip_text).begins_with("Charter year "),
		"header day counter", "one counter, the top bar's Day N (charter year in the hover)",
		"%d day labels: %s tip '%s'" % [hits.size(), t, String(dl.tooltip_text).left(40)])
	# lane simp-a: one people number: the Overview's People plaque = the top bar's count
	var ov = es().pages.get("overview")
	if ov != null and ov.plaques.has("pop"):
		var pv := String((ov.plaques.pop.val as Label).text)
		check(pv == EUI.num(EUI.people_count(s)), "People plaque", "the top bar's people count",
			"plaque '%s' vs top bar %d" % [pv, EUI.people_count(s)])

## Tab bar fits: visible tab buttons inside the window and not overlapping each other.
func tab_bar_checks() -> void:
	var e = es()
	var vis: Array = []
	for id in e.tab_buttons:
		if (e.tab_buttons[id] as Button).is_visible_in_tree():
			vis.append(id)
	var bad := ""
	var view := Rect2(Vector2.ZERO, Vector2(root.get_texture().get_size()))
	var pr: Rect2 = srect(e.panel)
	if not view.encloses(pr):
		bad += "window %s outside view %s; " % [str(pr), str(view.size)]
	for i in vis.size():
		var ri: Rect2 = srect(e.tab_buttons[vis[i]])
		if not pr.grow(1).encloses(ri):
			bad += "%s outside window; " % vis[i]
		for j in range(i + 1, vis.size()):
			if ri.grow(-1).intersects(srect(e.tab_buttons[vis[j]]).grow(-1)):
				bad += "%s overlaps %s; " % [vis[i], vis[j]]
	check(bad == "", "tab bar layout", "visible tabs inside the window, no overlap", "tabs %s %s" % [str(vis), bad])

# --- Case a -------------------------------------------------------------------------------------------------------

func case_a() -> void:
	if not await open_econ():
		return
	var snap := _snap()
	var e = es()
	var sh := await shot("fresh_overview")
	print("SIMPECON a content: firms=%s exch_open=%s listed=%s candidates=%d filled=%s" % [
		str(EUI.tab_has_content(snap, "business")), str((snap.get("exch", {}) as Dictionary).get("open", false)),
		str((snap.get("exch", {}) as Dictionary).get("listed", 0)),
		((snap.get("officials", {}) as Dictionary).get("candidates", []) as Array).size(), str(_any_filled(snap))])
	check(not e.tab_shown("exchange"), "Exchange tab", "hidden before any listing",
		"shown=%s content=%s" % [str(e.tab_shown("exchange")), str(EUI.tab_has_content(snap, "exchange"))], sh)
	var nf := _companies(snap)
	# The charter itself turns the town's family workplaces into companies (sim/econ/econ.gd charter step 2), so a
	# chartered town has businesses from day 1 and the tab must show; it is hidden only while there are none (that
	# state is covered on a fake snapshot by tests/test_econ_ui.gd test_econ_ui_tabs_only_with_content).
	check(e.tab_shown("business") == (nf > 0), "Businesses tab", "shown exactly when a company exists",
		"companies=%d shown=%s" % [nf, str(e.tab_shown("business"))], sh)
	var cands := ((snap.get("officials", {}) as Dictionary).get("candidates", []) as Array).size()
	if _any_filled(snap):
		row("FAIL", "Officials tab", "a fresh town has no official", "an office is already filled", sh)
	elif cands > 0:
		check(e.tab_shown("officials"), "Officials tab", "no official yet: shown only to reach the Hire shortlist (%d candidates)" % cands,
			"shown=%s (lead: strict 'hidden until an official' would remove the only Hire door)" % str(e.tab_shown("officials")), sh)
	else:
		check(not e.tab_shown("officials"), "Officials tab", "hidden: no official, no candidate", "shown=%s" % str(e.tab_shown("officials")), sh)
	overview_checks()
	header_checks()
	tab_bar_checks()
	# A hidden tab never leaves a blank page: every page a visible tab leads to shows itself.
	for p in e.PAGES:
		var id := String(p[0])
		if not e.tab_shown(id):
			continue
		var why := press(e.tab_buttons[id])
		await settle()
		var shown: bool = (e.pages[id] as Control).is_visible_in_tree() or e.idle_box.visible
		check(why == "" and e.current == id and shown, "tab " + id, "opens its page", "%s current=%s shown=%s" % [why,
			e.current, str(shown)])
	await close_econ()
	await open_econ()
	check(es().current == "overview", "reopen", "every open lands on Overview (was on the last tab)", "current=%s" % es().current,
		await shot("reopen_overview"))
	await close_econ()

func _companies(snap: Dictionary) -> int:
	var n := 0
	for v in (snap.get("firms", {}) as Dictionary).get("status", []):
		if int(v) != DE.FS_FREE:
			n += 1
	return n

func _any_filled(snap: Dictionary) -> bool:
	for r in (snap.get("officials", {}) as Dictionary).get("roles", []):
		if bool((r as Dictionary).get("filled", false)):
			return true
	return false

# --- Case b -------------------------------------------------------------------------------------------------------

func case_b() -> void:
	# 1. Companies: the sim founds them itself at a quarter end (sim/econ/entry.gd). Step a day at a time.
	var days := 0
	while days < MAX_FIRM_DAYS and not EUI.tab_has_content(_snap(), "business"):
		await ff(Defs.DAY_TICKS)
		days += 1
	var has_firm: bool = EUI.tab_has_content(_snap(), "business")
	check(has_firm, "setup: a company", "the sim founds one within a charter year", "after %d days: %s" % [days, str(has_firm)])
	# 2. A listing (harness hook, the same as govqa hook 5: open the exchange, IPO the biggest active company).
	print("SIMPECON exchange seed: %s" % _seed_listing())
	await ff(4)
	# 3. An official, hired through the Officials page's real Hire button.
	if not await open_econ():
		return
	var e = es()
	var hired := ""
	if e.tab_shown("officials"):
		press(e.tab_buttons["officials"])
		await settle()
		var pg = e.pages.officials
		for rb in pg.find_children("Role_*", "Button", true, false):
			press(rb)
			await settle()
			var hb = fnd(pg, "Hire_0")
			if hb != null and hb.is_visible_in_tree() and not hb.disabled:
				var why := press(hb)
				await ff(4)
				hired = "%s %s" % [String(rb.name), why]
				break
	check(_any_filled(_snap()), "setup: an official", "hired with the Officials page's Hire button", "hired '%s' filled=%s" % [
		hired, str(_any_filled(_snap()))], await shot("official_hired"))
	# 4. Reopen the player's way: lands on Overview, and the three tabs show, each opening on content.
	await close_econ()
	if not await open_econ():
		return
	e = es()
	var sh := await shot("all_tabs")
	overview_checks()
	header_checks()
	tab_bar_checks()
	for id in ["business", "exchange", "officials"]:
		var shown: bool = e.tab_shown(id)
		check(shown, "%s tab" % id, "shown once it holds something", "shown=%s content=%s" % [str(shown),
			str(EUI.tab_has_content(_snap(), id))], sh)
		if not shown:
			continue
		var why := press(e.tab_buttons[id])
		await settle()
		var pg = e.pages[id]
		var n := 0
		var what := ""
		match id:
			"business":
				n = pg.find_children("Firm_*", "Button", true, false).filter(func(b): return b.is_visible_in_tree()).size()
				what = "company rows"
			"exchange":
				n = pg.find_children("Stock_*", "Button", true, false).filter(func(b): return b.is_visible_in_tree()).size()
				what = "listed stocks"
			"officials":
				var hold = fnd(pg, "Holder")
				n = 1 if hold != null and hold.is_visible_in_tree() else 0
				n += pg.find_children("Role_*", "Button", true, false).size()
				what = "office rows + holder"
		check(why == "" and e.current == id and pg.is_visible_in_tree() and n > 0 and not e.idle_box.visible,
			"%s page" % id, "opens on content (%s)" % what, "%s current=%s %s=%d idle=%s" % [why, e.current, what, n,
			str(e.idle_box.visible)], await shot("page_" + id))
	await close_econ()
	if await open_econ():
		check(es().current == "overview", "reopen", "lands on Overview again (was on Officials)", "current=%s" % es().current,
			await shot("reopen_overview"))
	await close_econ()

## Harness hook (govqa hook 5): open the exchange if shut and IPO the active company with the largest book equity.
func _seed_listing() -> String:
	var e = es().source.econ()
	if e == null:
		return "no economy"
	var x = e.exchange
	var d := int(e.h) / DE.HOURS_PER_DAY
	if not x.is_open:
		x._open(e, d)
	if x.listed_ids().size() > 0:
		x._snap_ok = false
		e._snap_dirty = true
		return "opened day %d, %d listed" % [d, x.listed_ids().size()]
	var fi = e.firms
	var best := -1
	var best_eq := 0
	for fid in int(fi.n):
		if int(fi.status_of(fid)) == DE.FS_ACTIVE and int(fi.equity(fid)) > best_eq:
			best = fid
			best_eq = int(fi.equity(fid))
	if best < 0:
		x._snap_ok = false
		e._snap_dirty = true
		return "opened day %d, no active company with equity" % d
	var ok: bool = x._ipo(e, best, d)
	x._snap_ok = false
	e._snap_dirty = true
	return "opened day %d, IPO #%d (equity %d) %s" % [d, best, best_eq, "ok" if ok else "refused"]
