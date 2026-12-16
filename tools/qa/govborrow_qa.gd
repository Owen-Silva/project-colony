extends SceneTree
## Lane v021-govborrow: the Borrowing box on Taxes & levers driven through its REAL controls in the running game
## (main.tscn), the way a player does it: the Amount stepper's +/-, Borrow, Pay back, the Economy window's tabs, the
## Government window's tabs (G). Every press is the same `pressed` signal a click fires (a hidden / disabled button is
## reported, never pressed). After each press the sim is stepped (paused between steps) and BOTH are checked: the sim's
## numbers AND the text the pages then show (the budget strip, the Borrowing box, the Overview treasury / debt tiles,
## the runway and the Advisor, the News page, the toast).
##
## Harness seeds: after Borrow, lower GDP while paused to put the debt at the limit, then restore it. The forced
## deficit day drains the treasury to the outside world just before the day-end payroll (and the income tax is cut
## to 0 % with the real lever), so the state must borrow to pay its crew that day.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/govborrow_qa.gd -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_govborrow.sh (xvfb so the real UI draws).
## Output: GOVBQ ROW <PASS|FAIL|UNCLEAR|SKIP> | <step> | <control> | <should> | <got> | <shot>, GOVBQ SIM / Q1 lines,
## then "GOVBQ SUMMARY res=.. pass=.. fail=.. unclear=.. skip=.. errors=.. shots=..". Exit 0 when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8: Fire buttons ask once, fire on the 2nd press
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const News = preload("res://sim/econ/news.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const OP = preload("res://tests/test_oldsave_pubpay.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const CHUNK := 900
const SETTLE_S := 0.6                    # > the screens' POLL_S (0.25 s)

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("GOVBQ error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var tag := "x"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "UNCLEAR": 0, "SKIP": 0}
var nshot := 0
var last_shot := ""

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

# --- Plumbing (as tools/qa/govqa.gd) --------------------------------------------------------------------------------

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

## Steps tick by tick until cond() is true (or max_ticks); the screens poll after. Returns the ticks stepped.
func step_until(cond: Callable, max_ticks: int) -> int:
	var n := 0
	s.paused = false
	while n < max_ticks and not bool(cond.call()):
		s.step()
		n += 1
		if n % CHUNK == 0:
			s.paused = true
			await process_frame
			s.paused = false
	s.paused = true
	await settle()
	return n

func row(verdict: String, where: String, control: String, should: String, got: String, sh := "") -> void:
	counts[verdict] = int(counts.get(verdict, 0)) + 1
	print("GOVBQ ROW %s | %s | %s | %s | %s | %s" % [verdict, where, control, should, got.replace("\n", " / "),
		sh if sh != "" else last_shot])

func check(ok: bool, where: String, control: String, should: String, got: String, sh := "") -> bool:
	row("PASS" if ok else "FAIL", where, control, should, got, sh)
	return ok

func shot(name: String) -> String:
	await _frames(2)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("govborrow_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("GOVBQ SHOT %s %s" % [p, img.get_size()])
	return last_shot

func key(k: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		ev.keycode = k
		ev.pressed = down
		Input.parse_input_event(ev)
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
	if b is Button and FireConfirm.armed(b):   # a Fire button asked "Fire all N? Click again": click again
		b.pressed.emit()
	return ""

func srect(c: Control) -> Rect2:
	var xf: Transform2D = c.get_global_transform_with_canvas()
	return Rect2(xf.origin, c.size * xf.get_scale())

func _scrolled_out(c: Node) -> bool:
	var p = c.get_parent()
	while p != null:
		if p is ScrollContainer:
			return not srect(p).grow(2).intersects(srect(c))
		p = p.get_parent()
	return false

## The part of c a player can see: its rect cut to every ScrollContainer above it (a lever row scrolled half under
## the budget strip is clipped there, so it neither overlaps the strip nor sits outside the panel).
func _clipped(c: Node) -> Rect2:
	var r: Rect2 = srect(c)
	var p = c.get_parent()
	while p != null:
		if p is ScrollContainer:
			r = r.intersection(srect(p))
		p = p.get_parent()
	return r

## The Overview headline plaque (PanelContainer "Plaque_*") holding c, or null.
func _plaque_of(c: Node) -> Control:
	var p = c.get_parent()
	while p != null:
		if p is Control and String(p.name).begins_with("Plaque_"):
			return p
		p = p.get_parent()
	return null

## "" when control n shows its whole text, else why not. One line at a time against the label's own text box (its width
## less the stylebox's side margins; a Button also less its icon). Any clip_text / overrun trim / ellipsis that bites
## counts; a wrapping Label can only trim when it is out of lines (max_lines_visible) and is checked by its line count.
func _trimmed_by(n) -> String:
	var f: Font = n.get_theme_font(&"font")
	var fs: int = n.get_theme_font_size(&"font_size")
	if f == null:
		return ""
	if n is Label and (n as Label).autowrap_mode != TextServer.AUTOWRAP_OFF:
		var lb := n as Label
		if lb.max_lines_visible >= 0 and lb.get_line_count() > lb.max_lines_visible:
			return "trimmed %s '%s' %d lines, shows %d" % [n.name, _short(lb.text), lb.get_line_count(), lb.max_lines_visible]
		return ""
	var sb: StyleBox = n.get_theme_stylebox(&"normal")
	var room: float = n.size.x
	if sb != null:
		room -= sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	if n is Button and (n as Button).icon != null:
		room -= (n as Button).icon.get_width() + float(n.get_theme_constant(&"h_separation"))
	var w := 0.0
	for ln in String(n.text).split("\n"):
		w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var trims: bool = n.clip_text or n.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING
	if w > room + 0.05:
		return "%s %s '%s' needs %.1f px has %.1f" % ["trimmed" if trims else "spills", n.name, _short(n.text), w, room]
	return ""

func _short(t) -> String:
	var x := String(t).replace("\n", " ")
	return x if x.length() <= 60 else x.left(57) + "..."

## Visible texts under scope: inside the viewport and the panel, not trimmed without a hover, no overlaps.
## strict: every text under it (scrolled out or not) must show in full: no hover excuse for a trim or an ellipsis, and the
## room is the label's width less its stylebox margins (the engine's own text box) with no slack.
func layout(where: String, scope: Control, panel: Control, strict: Control = null) -> void:
	var vr: Rect2 = root.get_visible_rect()
	var pr: Rect2 = srect(panel).grow(2)
	var leaves: Array = []
	var bad: Array = []
	var n_strict := 0
	var stack: Array = [scope]
	while not stack.is_empty():
		var n = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if not (n is Control) or not n.is_visible_in_tree():
			continue
		if not ((n is Label) or (n is Button)) or String(n.text).strip_edges() == "":
			continue
		if strict != null and (n == strict or strict.is_ancestor_of(n)):
			n_strict += 1
			var tb := _trimmed_by(n)
			if tb != "":
				bad.append(tb)
		if _scrolled_out(n):
			continue
		var r := _clipped(n)
		leaves.append([n, r])
		if not vr.grow(1).encloses(r):
			bad.append("off-screen %s '%s' %s" % [n.name, _short(n.text), r])
		elif not pr.encloses(r):
			bad.append("outside panel %s '%s' %s" % [n.name, _short(n.text), r])
		else:
			var card := _plaque_of(n)
			if card != null and not srect(card).grow(1).encloses(r):
				bad.append("outside its plaque %s '%s' %s (plaque %s)" % [n.name, _short(n.text), r, srect(card)])
		var f: Font = n.get_theme_font(&"font")
		var fs: int = n.get_theme_font_size(&"font_size")
		var wrap: bool = (n is Label) and n.autowrap_mode != TextServer.AUTOWRAP_OFF
		var is_strict: bool = strict != null and (n == strict or strict.is_ancestor_of(n))
		if f != null and not wrap and not is_strict:
			var w := 0.0
			for ln in String(n.text).split("\n"):
				w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
			var room: float = n.size.x - (16.0 if n is Button else 0.0)
			if w > room + 2.0 and (n.clip_text or n.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
				var ell: bool = n.text_overrun_behavior in [TextServer.OVERRUN_TRIM_ELLIPSIS, TextServer.OVERRUN_TRIM_WORD_ELLIPSIS]
				var tip := String(n.tooltip_text)
				var up: Node = n.get_parent()
				for _k in 3:
					if tip != "" or not (up is Control):
						break
					tip = String(up.tooltip_text)
					up = up.get_parent()
				if not (ell and tip != ""):
					bad.append("trimmed %s '%s' needs %d px has %d" % [n.name, _short(n.text), int(w), int(room)])
	var ov := 0
	for i in leaves.size():
		for j in range(i + 1, leaves.size()):
			var a: Control = leaves[i][0]
			var b: Control = leaves[j][0]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var x: Rect2 = (leaves[i][1] as Rect2).intersection(leaves[j][1])
			if x.size.x > 3 and x.size.y > 3:
				ov += 1
				if ov <= 6:
					bad.append("overlap %s '%s' x %s '%s'" % [a.name, _short(a.text), b.name, _short(b.text)])
	if bad.is_empty():
		row("PASS", where, "layout", "texts inside screen + panel, none trimmed or overlapping", "%d texts ok%s" % [leaves.size(),
			(", %d in %s shown in full (no trim, no ellipsis)" % [n_strict, strict.name]) if strict != null else ""])
	else:
		row("FAIL", where, "layout", "texts inside screen + panel, none trimmed or overlapping", "%d issue(s): %s" % [
			bad.size(), "; ".join(bad.slice(0, 8))])

func toast_now() -> String:
	var h = main.hud
	if h == null or not ("_toast" in h):
		return ""
	return String(h._toast) if Time.get_ticks_msec() < int(h._toast_until) else ""

# --- Sim access ---------------------------------------------------------------------------------------------------

func econ():
	return s.colony.econ

func loan() -> int:
	return int(econ().ledger.loan(DE.ACC_GOV))

func cash() -> int:
	return int(econ().ledger.bal(DE.ACC_GOV))

func eh() -> int:
	return int(econ().h)

func eday() -> int:
	return eh() / DE.HOURS_PER_DAY

func bud() -> Dictionary:
	return econ().gov.budget()

func fmt(m: int) -> String:
	return String(econ().currency.format(m))

func gov():
	return main.cit_ui.gov if main.cit_ui != null else null

func es():
	return main.econ_screen

func lev():
	return es().pages.levers

func ovw():
	return es().pages.overview

func sim_line(where: String) -> void:
	var e = econ()
	var b := bud()
	print("GOVBQ SIM %s | econ h %d day %d | treasury %s | debt %s | keep %s | rate_days %d | bal_rate %s | interest %s | owed_w %s | arrears %s" % [
		where, eh(), eday(), fmt(cash()), fmt(loan()), fmt(int(e.gov.keep_cash)), int(b.get("rate_days", -1)),
		fmt(int(b.get("bal_rate", 0))), fmt(int(b.get("interest", 0))), str(e.gov.owed_w), str(e.gov.in_arrears())])

## Advances to the econ hour where (h % 24) == k (the next one), slot 0 due.
func to_hour_of_day(k: int, max_days := 2) -> void:
	await step_until(func(): return eh() % DE.HOURS_PER_DAY == k and int(econ().phase_next) == 0,
		max_days * Defs.DAY_TICKS + Defs.DAY_TICKS)

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	HostColony.jobs_new_worlds = true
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
	await ff(2 * Defs.DAY_TICKS)
	await hire_crew()
	row("SKIP", "pre-charter", "BorrowNote 'No money until the charter.'", "the box says so before the charter",
		"not reachable through the real controls: the Economy window opens only from the Government window's Open button, shown after the charter")
	await t_spend_precharter()
	await sign_charter()
	if c.econ == null or not c.econ.chartered():
		row("FAIL", "charter", "Sign + Confirm", "chartered", "not chartered: stop")
		_finish()
		return
	# A yearly rate needs one closed economy day; then go to hour 2 of a day (the day end is far off).
	await step_until(func(): return int(bud().get("rate_days", 0)) >= 1, 3 * Defs.DAY_TICKS)
	await to_hour_of_day(2)
	sim_line("start")
	q1_evidence("start")
	if not await open_econ():
		_finish()
		return
	await econ_page("levers")
	await borrow_into_view()
	check_box("levers start")
	check_strip("levers start")
	await shot("levers_start")
	layout("levers start", lev(), es().panel)
	await t_spendlist()
	await t_borrow()
	await t_borrow_limit()
	await t_next_morning()
	await t_pay_back()
	await t_deficit_day()
	q1_evidence("end")
	await t_old_save()
	await econ_page("levers")
	await check_spendlist("spend list end (old save, rates stepped)", "spendlist_end")
	_finish()

func _finish() -> void:
	print("GOVBQ SUMMARY res=%s pass=%d fail=%d unclear=%d skip=%d errors=%d shots=%d" % [tag, counts.PASS, counts.FAIL,
		counts.UNCLEAR, counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

# --- Government window: crew + charter ----------------------------------------------------------------------------

func open_gov() -> bool:
	var g = gov()
	if g == null:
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
	return g.is_open()

func gov_tab(id: String) -> void:
	var g = gov()
	var why := press(g.tab_buttons.get(id))
	await settle()
	if why != "" or g.current != id:
		row("FAIL", "gov", "Tab_" + id, "shows tab " + id, "%s current=%s" % [why, str(g.current)])

func hire_crew() -> void:
	if gov() == null or not await open_gov():
		row("FAIL", "crew", "key G", "opens the Government window", "not open")
		return
	await gov_tab("crew")
	var pg = gov().pages.crew
	var cr0: Dictionary = UiApi.crew(s)
	if int(cr0.get("slots", 0)) == 0:
		var why := press(fnd(pg, "HireCrew"))
		await ff(4)
		var cr: Dictionary = UiApi.crew(s)
		check(why == "" and int(cr.get("slots", 0)) > 0, "crew", "HireCrew", "a works crew is hired", "%s slots %d" % [why,
			int(cr.get("slots", 0))])
	else:
		row("SKIP", "crew", "HireCrew", "hire button (only at 0 places)", "crew already has %d places" % int(cr0.slots))
	await key(KEY_ESCAPE)
	await settle()

func sign_charter() -> void:
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	main.select_building(hid)
	await settle()
	var hc = main.hud_colony
	var why := press(fnd(hc, "SignCharter"))
	await settle()
	var why2 := press(fnd(hc, "ConfirmCharter"))
	await ff(Defs.DAY_TICKS)
	check(why == "" and why2 == "" and Charter.chartered(c), "charter", "Sign + Confirm", "the town is chartered",
		"%s/%s chartered=%s" % [why, why2, str(Charter.chartered(c))])
	main.deselect()
	await settle()

# --- Economy window -----------------------------------------------------------------------------------------------

func open_econ() -> bool:
	if not await open_gov():
		row("FAIL", "econ", "key G", "Government window", "not open")
		return false
	await gov_tab("economy")
	var why := press(gov().econ_open_button)
	await settle()
	return check(why == "" and es().is_open(), "econ", "Open the Economy window", "opens", "%s open=%s" % [why,
		str(es().is_open())])

func econ_page(id: String) -> void:
	if not es().is_open():
		await open_econ()
	var why := press(es().tab_buttons.get(id))
	await settle()
	if why != "" or es().current != id:
		row("FAIL", "econ", "Tab " + id, "page shows", "%s current=%s" % [why, str(es().current)])
	if id == "levers":
		await borrow_into_view()

func borrow_into_view() -> void:
	var bw: Dictionary = lev().bw
	var p = (bw.head as Node).get_parent()
	while p != null and not (p is ScrollContainer):
		p = p.get_parent()
	if p != null:
		(p as ScrollContainer).ensure_control_visible(bw.note)
		await _frames(3)
		(p as ScrollContainer).ensure_control_visible(bw.head)
		await _frames(3)

## The Borrowing box against gov.budget() (the page's own formatters on the sim's numbers).
func check_box(where: String) -> void:
	var pg = lev()
	var bw: Dictionary = pg.bw
	var b := bud()
	var debt := loan()
	var want_info: String = "Debt %s  Interest %s a year  Room %s" % [pg._bare(pg.money_short(debt)),
		pg._bare(pg.money_short(int(b.interest))), pg._bare(pg.money_short(int(b.room)))]
	check(String(bw.info.text) == want_info, where, "BorrowInfo", "'%s' (sim debt %s, interest %s, room %s)" % [want_info,
		fmt(debt), fmt(int(b.interest)), fmt(int(b.room))], "'%s'" % bw.info.text)
	var want_rate := "bank lends at %s" % EUI.pct(int(b.rate_bp))
	check(String(bw.rate.text) == want_rate, where, "rate label", "'%s'" % want_rate, "'%s'" % bw.rate.text)
	var keep: int = int(econ().gov.keep_cash)
	var tip := String(bw.info.tooltip_text)
	var want_keep := "Kept from your borrowing: %s" % pg.money(keep)
	check(tip.contains(want_keep) if keep > 0 else not tip.contains("Kept from"), where, "BorrowInfo tooltip (kept)",
		("'%s'" % want_keep) if keep > 0 else "no kept line (keep 0)", "'%s'" % _short(tip.get_slice("\n", 1)))

## The first sentence of the Borrowing note for stepper index i, rebuilt from gov.budget() (the page's rule).
func want_note_borrow(i: int) -> String:
	var pg = lev()
	var b := bud()
	var amt := int(CEsteps()[i]) * DE.MILLS
	var at: Array = b.borrow_at[i]
	var got := int(at[0])
	if got <= 0:
		return "Borrow: the bank will not lend the state more now."
	if got < amt:
		return "Borrow: the bank lends only %s; interest +%s a year." % [pg.money_short(got), pg.money_short(int(at[1]) - int(b.interest))]
	return "Borrow %s: interest +%s a year." % [pg.money_short(amt), pg.money_short(int(at[1]) - int(b.interest))]

func CEsteps() -> Array:
	return CE.BORROW_STEPS

## The Pay back half of the Borrowing note for stepper index i, rebuilt from gov.budget() (the page's rule).
func want_note_repay(i: int) -> String:
	var pg = lev()
	var b := bud()
	var amt := int(CEsteps()[i]) * DE.MILLS
	var debt := int(b.debt)
	var interest := int(b.interest)
	if debt <= 0:
		return "Pay back: no debt."
	if bool(b.in_arrears):
		return "Pay back: not while bills are unpaid."
	var at: Array = b.repay_at[i]
	var paid := int(at[0])
	var after := int(at[1])
	if paid <= 0:
		return "Pay back: nothing spare (keeps %s for a day of bills)." % pg.money_short(int(b.day_need))
	if paid < amt and paid >= debt:
		return "Pay back %s: the whole debt; saves %s a year." % [pg.money_short(paid), pg.money_short(interest - after)]
	if paid < amt:
		return "Pay back: only %s (keeps a day of bills); saves %s a year." % [pg.money_short(paid), pg.money_short(interest - after)]
	return "Pay back %s: saves %s a year." % [pg.money_short(amt), pg.money_short(interest - after)]

## Steps on to the next clean hour edge (the hour closed, slot 0 due): the Overview tiles read the hour-close stats.
func hour_edge() -> void:
	var h0 := eh()
	await step_until(func(): return eh() > h0 and int(econ().phase_next) == 0, Defs.DAY_TICKS / 12)

func set_step(i: int) -> String:
	var st = lev().bw.step
	var guard := 0
	while int(st.value) != i and guard < 12:
		var why := press(fnd(st, "Plus" if int(st.value) < i else "Minus"))
		if why != "":
			return why
		await _frames(2)
		guard += 1
	await settle()
	return "" if int(st.value) == i else "stuck at %d" % int(st.value)

## The budget strip against gov.budget()'s yearly rate.
func check_strip(where: String) -> void:
	var pg = lev()
	var bc: Dictionary = pg.budget_cells
	var b := bud()
	var rt := 0
	for k in b.rev_rate:
		rt += int(b.rev_rate[k])
	var st := 0
	for k in b.spend_rate:
		st += int(b.spend_rate[k])
	var pend := int(b.rate_days) == 0
	var bal := int(b.bal_rate)
	var want := ["Revenue " + ("-" if pend else pg.money_short(rt)), "Spending " + ("-" if pend else pg.money_short(st)),
		"Interest " + pg.money_short(int(b.interest)), "Balance " + ("-" if pend else ("+" if bal > 0 else "") + pg.money_short(bal)),
		"Debt " + pg.money_short(loan())]
	var got := [String(bc.rev.text), String(bc.spend.text), String(bc.interest.text), String(bc.balance.text), String(bc.debt.text)]
	check(got == want and rt - st - int(b.interest) == bal, where, "budget strip", "%s (sim rev %s spend %s interest %s bal %s, %d days)" % [
		" | ".join(want), fmt(rt), fmt(st), fmt(int(b.interest)), fmt(bal), int(b.rate_days)], " | ".join(got))
	var wp := int((b.spend_rate as Dictionary).get("wage_public", 0))
	var stip := String(bc.spend.tooltip_text)
	check(stip.begins_with("Spending a year:") and (wp == 0 or stip.contains(pg.money(wp))), where, "Spending tooltip (Public wages)",
		"a year; public wages %s (crew included)" % pg.money(wp), "'%s'" % _short(stip.replace("\n", " / ")))

## Overview tiles (treasury, Public debt), the runway on the treasury tooltip and the Advisor, against the sim.
func check_overview(where: String) -> void:
	await econ_page("overview")
	var ov = ovw()
	var debt := loan()
	var tre := cash()
	var b := bud()
	var bal := int(b.bal_rate)
	var pend := int(b.rate_days) == 0
	var dp: Dictionary = ov.plaques.debt
	var tp: Dictionary = ov.plaques.treasury
	check(String(dp.val.text) == ov.money_short(debt), where, "Public debt tile", "'%s' (sim %s)" % [ov.money_short(debt),
		fmt(debt)], "'%s' chg '%s'" % [dp.val.text, dp.chg.text])
	if debt <= 0:
		check(String(dp.chg.text).begins_with("No borrowing"), where, "Public debt tile (no debt)", "'No borrowing...'",
			"'%s'" % dp.chg.text)
	check(String(tp.val.text) == ov.money_short(tre), where, "Treasury tile", "'%s' (sim %s)" % [ov.money_short(tre), fmt(tre)],
		"'%s'" % tp.val.text)
	var tt := String(tp.pc.tooltip_text)
	var adv := ""
	for l in ov.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and String(l.text).contains("cash for about"):
			adv = String(l.text)
	# The Advisor's debt line uses the live debt (the daily DEBT_GDP_BP lagged a Pay back: "Debt is 127% of GDP" at 0.00).
	var dline := ""
	for l in ov.find_children("*", "Label", true, false):
		var lt := String(l.text)
		if l.is_visible_in_tree() and lt.contains("Debt is "):
			dline = lt.substr(lt.find("Debt is ")).get_slice("\n", 0)
	var gdp: int = int(econ().indicator(DE.Ind.GDP_Y))
	if debt <= 0:
		check(dline == "", where, "Advisor debt line", "no 'Debt is ... of GDP' line at debt 0", "'%s'" % dline)
	elif dline != "" and gdp > 0:
		var want_d := "Debt is %s of GDP" % EUI.pct(int(round(float(debt) * 10000.0 / float(gdp))))
		check(dline.begins_with(want_d), where, "Advisor debt line", "'%s' (sim debt %s / GDP %s)" % [want_d, fmt(debt), fmt(gdp)],
			"'%s'" % dline)
	if pend:
		row("SKIP", where, "runway", "runway from a year's rate", "no closed day yet")
	elif bal < 0:
		var n: int = maxi(0, tre) * DE.YEAR_DAYS / -bal
		var want_t := "lasts about %d days" % n
		check(tt.contains(want_t), where, "Treasury tooltip runway", "'%s' (sim cash %s / (bal %s / %d))" % [want_t, fmt(tre),
			fmt(bal), DE.YEAR_DAYS], "'%s'" % _short(tt.get_slice("\n", 0).substr(maxi(0, tt.find("deficit")))))
		var want_a := "Budget %s a year, cash for about %d days" % [ov.money_short(bal), n]
		if adv == "":
			row("UNCLEAR", where, "Advisor runway", "'%s'" % want_a, "no Advisor line with a runway shown (2 most urgent lines only)")
		else:
			check(adv.begins_with(want_a), where, "Advisor runway", "'%s'" % want_a, "'%s'" % _short(adv))
	else:
		check(not tt.contains("lasts about") and adv == "", where, "runway (surplus)", "no runway line (balance %s)" % fmt(bal),
			"tooltip '%s' advisor '%s'" % [_short(tt), _short(adv)])

## The newest POL_BORROW record since seq0 on the News page (row tooltip's first line = the sim's text).
func check_news(where: String, seq0: int, want_prefix: String, want_cause: int = DE.Cause.PLAYER) -> void:
	var recs: Array = econ().news.since(seq0)
	var rec := {}
	for r in recs:
		if int(r.kind) == DE.NewsKind.POLICY_CHANGE and int(r.subject) == News.POL_BORROW:
			rec = r
	if rec.is_empty():
		row("FAIL", where, "news", "a POL_BORROW story '%s...'" % want_prefix, "none since seq %d" % seq0)
		return
	var t := String(rec.text)
	check(int(rec.cause) == want_cause, where, "news cause", DE.CAUSE_IDS[want_cause], str(rec.cause))
	if want_cause == DE.Cause.DEFICIT:
		# More bills can fall due after the first loan. Use the debt at the time of the story.
		var want := "The state borrowed %s from the bank to cover a budget deficit (debt now %s)." % [
			fmt(int(rec.a)), fmt(int(rec.b))]
		check(t == want, where, "news text (sim)", "'%s'" % want, "'%s'" % t)
	else:
		check(t.begins_with(want_prefix), where, "news text (sim)", "'%s...'" % want_prefix, "'%s'" % t)
	await econ_page("news")
	var pg = es().pages.news
	var seen := false
	for n in pg.find_children("*", "Control", true, false):
		if n.is_visible_in_tree() and String(n.tooltip_text).get_slice("\n", 0) == t:
			seen = true
	var sh: String = await shot("news_" + where.replace(" ", "_"))
	check(seen, where, "News page row", "a row whose hover line is '%s'" % t, "seen=%s" % str(seen), sh)

func q1_evidence(where: String) -> void:
	var e = econ()
	var b := bud()
	var wd: Dictionary = e.gov.crew_wage_day()
	print("GOVBQ Q1 %s | YTD spend.wage_public %s | spend_rate.wage_public %s (%d days) | crew bill/day %s x %d = %s | flow WAGE_PUBLIC prev day %s x %d = %s | YTD spend total %s | spend_rate total %s" % [
		where, fmt(int((b.spend as Dictionary).get("wage_public", 0))), fmt(int((b.spend_rate as Dictionary).get("wage_public", 0))),
		int(b.rate_days), fmt(int(wd.bill)), DE.YEAR_DAYS, fmt(int(wd.bill) * DE.YEAR_DAYS),
		fmt(int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY))), DE.YEAR_DAYS,
		fmt(int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY)) * DE.YEAR_DAYS), fmt(_sum(b.spend)), fmt(_sum(b.spend_rate))])

func _sum(d: Dictionary) -> int:
	var t := 0
	for k in d:
		t += int(d[k])
	return t

# --- Steps --------------------------------------------------------------------------------------------------------

var borrowed := 0

func t_borrow() -> void:
	var where := "borrow"
	var pg = lev()
	var bw: Dictionary = pg.bw
	var why: String = await set_step(1)
	var amt := int(CEsteps()[1]) * DE.MILLS
	check(why == "", where, "Amount + (to 25k)", "stepper at %s" % pg.money_short(amt), "%s value %d plaque '%s'" % [why,
		int(bw.step.value), _short(String(fnd(bw.step, "Value").text) if fnd(bw.step, "Value") != null else "?")])
	var b0 := bud()
	var at: Array = b0.borrow_at[1]
	var want := want_note_borrow(1)
	check(String(bw.note.text).begins_with(want), where, "BorrowNote preview", "'%s' (sim borrow_at %s / %s)" % [want, fmt(int(at[0])),
		fmt(int(at[1]))], "'%s'" % bw.note.text)
	var d0 := loan()
	var c0 := cash()
	var day0 := eday()
	var seq0: int = econ().news.seq()
	check(int(b0.room) > 0 and not bw.borrow.disabled and bw.borrow.tooltip_text == "", where, "Borrow with room",
		"enabled, no refusal", "room %s disabled %s tooltip '%s'" % [fmt(int(b0.room)), str(bw.borrow.disabled),
		bw.borrow.tooltip_text])
	why = press(bw.borrow)
	var status := String(es().status_label.text) if "status_label" in es() and es().status_label != null else "?"
	check(why == "" and status.contains("borrow"), where, "Borrow", "pressed; status 'Sent: borrow ...'", "%s '%s'" % [why, status])
	var n: int = await step_until(func(): return loan() != d0, Defs.DAY_TICKS / 12)
	var got := loan() - d0
	borrowed = got
	var toast := toast_now()
	var note_after := String(econ().gov.last_note)
	await hour_edge()
	sim_line("after borrow")
	check(got == int(at[0]) and eday() == day0, where, "Borrow lands", "debt +%s (the preview) the same day, within the hour" % fmt(int(at[0])),
		"debt %s -> %s (+%s) in %d ticks, econ day %d -> %d, treasury %s -> %s" % [fmt(d0), fmt(loan()), fmt(got), n, day0, eday(),
		fmt(c0), fmt(cash())])
	check(int(econ().gov.keep_cash) == got and cash() >= got, where, "kept cash", "keep_cash = %s; the cash stays in the treasury" % fmt(got),
		"keep %s treasury %s" % [fmt(int(econ().gov.keep_cash)), fmt(cash())])
	check(int(bud().interest) == int(at[1]), where, "interest after", "the preview's %s" % fmt(int(at[1])), fmt(int(bud().interest)))
	check(toast != "" and toast == note_after, where, "toast", "'%s'" % note_after, "'%s'" % toast)
	check_box(where)
	check_strip(where)
	await shot("borrowed")
	layout("levers borrowed", lev(), es().panel)
	await check_overview(where)
	await shot("overview_borrowed")
	layout("overview borrowed", ovw(), es().panel)
	await check_news(where, seq0, "The state borrowed %s from the bank (debt now %s)" % [fmt(got), fmt(loan())])
	await econ_page("levers")

func t_borrow_limit() -> void:
	var e = econ()
	var bw: Dictionary = lev().bw
	var bb: Button = bw.borrow
	# Harness seed: put the debt just borrowed over the GDP limit. The page reads the cached economy snapshot.
	var gdp: int = e.stats.ind[DE.Ind.GDP_Y]
	e.stats.ind[DE.Ind.GDP_Y] = maxi(1, loan() / 2)
	e._snap_dirty = true
	await settle()
	var amt := int(CEsteps()[int(bw.step.value)]) * DE.MILLS
	var why: String = e.gov.borrow_why(amt)
	var room: int = e.gov.debt_room()
	var sh: String = await shot("borrow_limit")
	check(room == 0 and why != "" and bb.is_visible_in_tree() and bb.disabled and bb.tooltip_text == why,
		"borrow limit (lowered GDP)", "Borrow %s" % fmt(amt), "disabled, tooltip '%s'" % why,
		"room %s disabled %s tooltip '%s'" % [fmt(room), str(bb.disabled), bb.tooltip_text], sh)
	e.stats.ind[DE.Ind.GDP_Y] = gdp
	e._snap_dirty = true
	await settle()
	if e.gov.debt_room() > 0:
		check(not bb.disabled and bb.tooltip_text == "", "GDP restored", "Borrow", "enabled, refusal cleared",
			"disabled %s tooltip '%s'" % [str(bb.disabled), bb.tooltip_text])

func t_next_morning() -> void:
	var where := "next morning"
	var d0 := loan()
	var kept: int = int(econ().gov.keep_cash)
	var day0 := eday()
	await step_until(func(): return eday() > day0 and eh() % DE.HOURS_PER_DAY == 2 and int(econ().phase_next) == 0, 2 * Defs.DAY_TICKS)
	sim_line("next morning")
	var keep: int = int(econ().gov.keep_cash)
	check(keep > 0 and cash() >= keep and loan() >= keep, where, "kept cash after the day end",
		"keep > 0, treasury >= keep, debt >= keep (the day-end pass never pays the player's loan from idle cash)",
		"keep %s -> %s, treasury %s, debt %s -> %s" % [fmt(kept), fmt(keep), fmt(cash()), fmt(d0), fmt(loan())])
	await econ_page("levers")
	check_box(where)
	check_strip(where)
	await shot("next_morning")
	await check_overview(where)

func t_pay_back() -> void:
	var where := "pay back"
	await econ_page("levers")
	var pg = lev()
	var bw: Dictionary = pg.bw
	var debt := loan()
	var steps := CEsteps()
	var i := steps.size() - 1
	for k in steps.size():
		if int(steps[k]) * DE.MILLS >= debt:
			i = k
			break
	var why: String = await set_step(i)
	var b0 := bud()
	var at: Array = b0.repay_at[i]
	var paid_want := int(at[0])
	var wn := want_note_borrow(i) + " " + want_note_repay(i)
	check(why == "" and String(bw.note.text) == wn, where, "BorrowNote preview (Amount %s)" % pg.money_short(int(steps[i]) * DE.MILLS),
		"'%s' (sim debt %s, repay_at %s / interest after %s)" % [wn, fmt(debt), fmt(paid_want), fmt(int(at[1]))], "'%s'" % bw.note.text)
	check(not bw.repay.disabled, where, "Pay back button", "enabled (debt %s, repay_max %s)" % [fmt(debt), fmt(int(b0.repay_max))],
		"disabled=%s" % str(bw.repay.disabled))
	var seq0: int = econ().news.seq()
	var c0 := cash()
	why = press(bw.repay)
	var n: int = await step_until(func(): return loan() != debt, Defs.DAY_TICKS / 12)
	var toast := toast_now()
	var note_after := String(econ().gov.last_note)
	await hour_edge()
	sim_line("after pay back")
	check(debt - loan() == paid_want, where, "Pay back lands", "debt -%s (the preview)" % fmt(paid_want),
		"%s debt %s -> %s in %d ticks, treasury %s -> %s" % [why, fmt(debt), fmt(loan()), n, fmt(c0), fmt(cash())])
	check(toast != "" and toast == note_after, where, "toast", "'%s'" % note_after, "'%s'" % toast)
	check(loan() > 0 or int(econ().gov.keep_cash) == 0, where, "kept cash", "0 once the debt is paid off",
		"keep %s debt %s" % [fmt(int(econ().gov.keep_cash)), fmt(loan())])
	check_box(where)
	check_strip(where)
	await shot("paid_back")
	layout("levers paid back", lev(), es().panel)
	await check_overview(where)
	await shot("overview_paid_back")
	layout("overview paid back", ovw(), es().panel)
	await check_news(where, seq0, "The state paid off its debt." if loan() == 0 else "The state is repaying its debt: %s repaid" % fmt(paid_want))
	await econ_page("levers")

func t_deficit_day() -> void:
	var where := "deficit day"
	var e = econ()
	# The player cuts the income tax to 0 % with the real lever (the day's income tax would otherwise pay the crew).
	await econ_page("levers")
	var pg = lev()
	var st = fnd(pg, "Step_inc_all")
	var ap = fnd(pg, "TaxApply")   # simp-c item 3: the Tax rates card's one Apply
	var presses := 0
	if st != null:
		for k in 80:
			if press(fnd(st, "Minus")) != "":
				break
			presses += 1
		await _frames(2)
	var why := press(ap)
	await to_hour_of_day(20)
	var inc_now := int(e.gov.tax[0])
	for v in e.gov.tax_cls:
		inc_now += int(v)
	check(why == "" and inc_now == 0, where, "income tax lever to 0 %", "Minus x%d + Apply: tax 0" % presses,
		"%s income tax headline %s, classes %s" % [why, EUI.pct(int(e.gov.tax[0])), str(e.gov.tax_cls)])
	# Harness seed: just before the day-end payroll slot, the treasury goes to the outside world.
	var day0 := eday()
	await step_until(func(): return (eh() + 1) % DE.HOURS_PER_DAY == 0 and int(e.phase_next) == 5, Defs.DAY_TICKS)
	var d0 := loan()
	var drained := cash()
	if drained > 0:
		e.ledger.transfer(DE.ACC_GOV, DE.ACC_FOREIGN, drained, DE.Tag.MISC, DE.Cause.NONE)
	var wd: Dictionary = e.gov.crew_wage_day()
	var pay_due: int = int(e.gov.public_payroll_day())
	var seq0: int = e.news.seq()
	row("PASS", where, "seed (harness)", "treasury drained before the day-end payroll",
		"drained %s to the outside world at econ h %d slot 5; debt %s; crew heads %d bill %s/day; public payroll %s/day" % [
		fmt(drained), eh(), fmt(d0), int(wd.heads), fmt(int(wd.bill)), fmt(pay_due)])
	await step_until(func(): return eday() > day0 and int(e.phase_next) == 0 and eh() % DE.HOURS_PER_DAY == 1, Defs.DAY_TICKS)
	sim_line("after deficit day")
	var paid := int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY))
	var owed := 0
	for v in e.gov.owed_w:
		owed += int(v)
	check(loan() > d0, where, "auto-borrow", "the state borrowed to pay its bills (debt up)", "debt %s -> %s" % [fmt(d0), fmt(loan())])
	var got_pay := "paid %s (WAGE_PUBLIC yesterday), payroll due %s, owed %s, arrears %s" % [fmt(paid), fmt(pay_due), fmt(owed),
		str(e.gov.in_arrears())]
	# public_payroll_day() prices every posted public place (filled or not); the crew is paid for its filled heads, so
	# the bar is the crew bill (heads x class wage) at the seed, with nothing owed.
	var bill := int(wd.bill)
	got_pay += ", crew bill %s (%d heads)" % [fmt(bill), int(wd.heads)]
	if owed > 0 or paid <= 0 or bill <= 0:
		row("FAIL", where, "crew paid on a short day", "the crew bill paid in full, nothing owed", got_pay)
	elif paid < bill:
		row("FAIL", where, "crew paid on a short day", "paid >= the crew bill %s, nothing owed" % fmt(bill), got_pay)
	else:
		row("PASS", where, "crew paid on a short day", "paid >= the crew bill %s, nothing owed" % fmt(bill), got_pay)
	if d0 == 0:
		await check_news(where, seq0, "The state borrowed ", DE.Cause.DEFICIT)
	else:
		row("SKIP", where, "news", "a borrow story", "debt was already %s: the day's auto-borrow adds to it without its own story" % fmt(d0))
	await econ_page("levers")
	check_box(where)
	check_strip(where)
	await shot("deficit_levers")
	layout("levers deficit", lev(), es().panel)
	await check_overview(where)
	await shot("deficit_overview")
	layout("overview deficit", ovw(), es().panel)
	# The Works crew money line on the Government window's crew tab
	await open_gov()
	await gov_tab("crew")
	var g = gov()
	var cr: Dictionary = UiApi.crew(s)
	var wd2: Dictionary = e.gov.crew_wage_day()
	var want: String = GovScreen.crew_money_text(int(cr.hired), wd2.cls, Callable(e.currency, "format"))
	var sh: String = await shot("deficit_crew")
	check(String(g.crew_cost.text) == want, where, "CrewCost (Works crew)", "'%s' (sim crew_wage_day)" % want, "'%s'" % g.crew_cost.text, sh)
	await key(KEY_ESCAPE)
	await settle()

# --- Lane v021-oldpay: an old save's invisible public payroll -------------------------------------------------------
## Owen's world (dev build e75c1407, before the crew sync) keeps the camp's handover row (607 posts) and ~315 state
## workers nobody sees: the Spending tooltip said "Public wages 98,518 a year" with Places 0 / Hired 10. Here the
## running town is put into that state through the save path (tests/test_oldsave_pubpay._old_dict: the brief's numbers,
## never Owen's file), written as a save file and opened with the game's own Load (main.load_game). Then, with the real
## controls: Economy > Taxes & levers, the Spending cell's hover text against the sim's spend_rate wage_public, the
## Works crew tab, at the load, after the first sunrise (the crew's bill), and after the crew is fired (Fire all
## building staff + Fire all) down to 0.

func econ_pub(where: String) -> Dictionary:
	var e = econ()
	var wd: Dictionary = e.gov.crew_wage_day()
	var x := {"crew": s.colony.cit.crew_ids().size(), "posts": int(wd.posts), "heads": int(wd.heads), "bill": int(wd.bill),
		"paid": int(e.ledger.flow(DE.Tag.WAGE_PUBLIC, DE.PER_PREV_DAY)),
		"rate": int((bud().spend_rate as Dictionary).get("wage_public", 0)), "day": eday(), "ledger": e.ledger.check().size()}
	print("GOVBQ OLDPAY %s | %s" % [where, x])
	return x

## The Spending cell's hover text (the tooltip the cell shows): its "Public wages" line must be the sim's yearly rate.
func check_pubwage(where: String) -> void:
	var pg = lev()
	var cell: Control = pg.budget_cells.spend
	main.mouse_override = cell.get_global_rect().get_center()     # the pointer on the cell, as a hover
	await settle()
	var wp := int((bud().spend_rate as Dictionary).get("wage_public", 0))
	var tip := String(cell.tooltip_text)
	var line := ""
	for l in tip.split("\n"):
		if String(l).strip_edges().begins_with("Public wages:"):
			line = String(l).strip_edges()
	var want: String = "Public wages: " + String(pg.money(wp))
	check(line == want or (wp == 0 and line == ""), where, "hover Spending: Public wages a year", "'%s' (sim spend_rate wage_public)" %
		want, "'%s'" % line)
	main.mouse_override = Vector2(4, 4)

func check_crew_tab(where: String, nm: String) -> String:
	await open_gov()
	await gov_tab("crew")
	var g = gov()
	var e = econ()
	var cr: Dictionary = UiApi.crew(s)
	var wd: Dictionary = e.gov.crew_wage_day()
	var want: String = GovScreen.crew_money_text(int(cr.hired), wd.cls, Callable(e.currency, "format"))
	var sh: String = await shot(nm)
	check(String(g.crew_cost.text) == want, where, "CrewCost (Works crew)", "'%s' (sim crew_wage_day)" % want, "'%s'" % g.crew_cost.text, sh)
	var ws: String = GovScreen.crew_status_text(int(cr.slots), int(cr.places), int(cr.hired), bool(cr.get("money", false)))
	check(String(g.crew_status.text) == ws, where, "Works crew status", "'%s' (sim slots %d places %d hired %d)" % [ws,
		int(cr.slots), int(cr.places), int(cr.hired)], "'%s'" % g.crew_status.text, sh)
	await key(KEY_ESCAPE)
	await settle()
	return sh

func levers_pub(where: String, nm: String) -> void:
	await open_econ()
	await econ_page("levers")
	check_strip(where)
	await check_pubwage(where)
	await shot(nm)
	await key(KEY_ESCAPE)
	await settle()

## Steps to the next sunrise (the crew sync) and on to the start of the next economy day, so yesterday's WAGE_PUBLIC
## is a whole day after the sync.
func past_sunrise() -> void:
	var d0: int = int(s.colony.cit_host.cit_day())
	await step_until(func(): return int(s.colony.cit_host.cit_day()) > d0, 2 * Defs.DAY_TICKS)
	var e0 := eday()
	await step_until(func(): return eday() > e0 and int(econ().phase_next) == 0 and eh() % DE.HOURS_PER_DAY == 1,
		2 * Defs.DAY_TICKS)

func t_old_save() -> void:
	var where := "old save"
	# Places 0 first (Owen pressed Fire all): the crew keeps the building staff's places.
	await open_gov()
	await gov_tab("crew")
	var why := press(fnd(gov().pages.crew, "CrewFireAll"))
	await settle()
	row("PASS" if why == "" else "FAIL", where, "CrewFireAll", "places 0 set", "%s slots %d" % [why, int(UiApi.crew(s).get("slots", -1))])
	await key(KEY_ESCAPE)
	await settle()
	await past_sunrise()
	var o: Dictionary = OP._old_dict(s)
	var path := out.path_join("oldpay_%s.json" % tag)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": SaveSystem.SAVE_FORMAT, "version": SaveSystem.SAVE_VERSION,
		"settings_version": 0, "sim": o.d}))
	f.close()
	var ok: bool = main.load_game(path)
	s = main.sim
	s.paused = true
	await settle()
	var l := econ_pub("loaded")
	check(ok and int(l.heads) == 315 and int(l.ledger) == 0, where, "Load (main.load_game) of the old state",
		"315 public heads on %d+ posts, ledger sums" % 607, "loaded=%s heads %d posts %d crew %d ledger %d" % [str(ok), int(l.heads),
		int(l.posts), int(l.crew), int(l.ledger)])
	sim_line("old save loaded")
	await levers_pub(where + " loaded", "oldpay_loaded_levers")
	await check_crew_tab(where + " loaded", "oldpay_loaded_crew")
	# The first sunrise: the rows follow the crew; the state keeps (and staffs) only the crew's posts.
	await past_sunrise()
	var a := econ_pub("sunrise 1")
	var sc: int = int(s.colony.cit_host.pub_jobs_scale())
	check(int(a.posts) == int(a.crew) * sc and int(a.heads) == int(a.posts) and int(a.ledger) == 0, where + " sunrise 1",
		"the next sunrise", "posts = crew x %d, heads = posts (the crew's posts filled)" % sc, "crew %d posts %d heads %d ledger %d" % [
		int(a.crew), int(a.posts), int(a.heads), int(a.ledger)])
	check(int(a.bill) > 0 and absi(int(a.paid) - int(a.bill)) <= int(a.bill) / 10, where + " sunrise 1", "WAGE_PUBLIC yesterday",
		"~ the crew bill %s" % fmt(int(a.bill)), "paid %s, rate %s a year" % [fmt(int(a.paid)), fmt(int(a.rate))])
	await levers_pub(where + " sunrise 1", "oldpay_sunrise1_levers")
	await check_crew_tab(where + " sunrise 1", "oldpay_sunrise1_crew")
	# The crew goes: Fire all building staff, then the next sunrise.
	await open_gov()
	await gov_tab("crew")
	var why2 := press(gov().pub_fire_all)
	await settle()
	await key(KEY_ESCAPE)
	await settle()
	await past_sunrise()
	await past_sunrise()
	var z := econ_pub("crew gone")
	check(why2 == "" and int(z.crew) == 0 and int(z.posts) == 0 and int(z.heads) == 0 and int(z.paid) == 0 and int(z.ledger) == 0,
		where + " crew gone", "PubFireAll + 2 sunrises", "crew 0, posts 0, heads 0, WAGE_PUBLIC 0", "%s crew %d posts %d heads %d paid %s ledger %d" % [
		why2, int(z.crew), int(z.posts), int(z.heads), fmt(int(z.paid)), int(z.ledger)])
	await levers_pub(where + " crew gone", "oldpay_gone_levers")
	await check_crew_tab(where + " crew gone", "oldpay_gone_crew")
	# The yearly rate trails the closed days (budget: up to YEAR_DAYS x 2); step days until it is 0 (first size only).
	if tag != "1280x720":
		row("SKIP", where + " rate to 0", "days", "the yearly rate reaches 0", "stepped at 1280x720 only (time)")
		return
	var prev := int(z.rate)
	var mono := true
	var n := 0
	while n < 2 * DE.YEAR_DAYS + 2 and int(econ_pub("rate day %d" % n).rate) > 0:
		await past_sunrise()
		var r: int = int((bud().spend_rate as Dictionary).get("wage_public", 0))
		if r > prev:
			mono = false
		prev = r
		n += 1
	check(prev == 0 and mono, where + " rate to 0", "days stepped", "the yearly Public wages rate falls to 0, never rising",
		"rate %s after %d more day(s) (monotone %s)" % [fmt(prev), n, str(mono)])
	await levers_pub(where + " rate 0", "oldpay_rate0_levers")

# --- v021-spendlist: "Where the money goes" (Taxes & levers, left column) -------------------------------------------

## Row key -> the gov.budget() spending keys the row sums (sale_gov + state_buy = the state's reserve buying).
const SPEND_ROWS := {"wage_public": ["wage_public"], "benefit": ["benefit"], "contract_pay": ["contract_pay"],
	"subsidy": ["subsidy"], "reserve": ["sale_gov", "state_buy"], "official_salary": ["official_salary"]}

## Before the charter: the Government window's Economy tab says the state spends nothing yet (the crew eats).
func t_spend_precharter() -> void:
	var where := "spend list pre-charter"
	if not await open_gov():
		row("FAIL", where, "key G", "Government window", "not open")
		return
	await gov_tab("economy")
	var n = fnd(gov().pages.economy, "EconNote")
	var t := String(n.text) if n != null else "missing"
	var sh: String = await shot("spend_precharter")
	check(t.contains(GovScreen.NO_STATE_SPEND) and not gov().econ_open_button.visible, where, "EconNote (Economy tab)",
		"'%s' with no Open button (econ chartered=%s)" % [GovScreen.NO_STATE_SPEND, str(econ() != null and econ().chartered())],
		"'%s'" % _short(t.replace(GovScreen.NO_STATE_SPEND, "<line> ")), sh)
	await key(KEY_ESCAPE)
	await settle()

## The list's rows against gov.budget() (the page's own formatters on the sim's numbers): every row's amount, the
## biggest-first order, the change against last year, rows adding up to the strip's Spending, Interest apart.
func check_spendlist(where: String, nm := "") -> Dictionary:
	var pg = lev()
	var sl = pg.spend_list
	if sl == null:
		row("FAIL", where, "SpendList", "the list on Taxes & levers", "missing")
		return {}
	pg.show_spend_list()
	await _frames(4)
	var b := bud()
	var sr: Dictionary = b.spend_rate
	var sp: Dictionary = b.get("spend_prev", {})
	var pend := int(b.rate_days) == 0
	var any_prev := false
	for k in sp:
		if int(sp[k]) != 0:
			any_prev = true
	var covered := {}
	var vals := {}
	var bad: Array = []
	var st := 0
	for k in sr:
		st += int(sr[k])
	for key in SPEND_ROWS:
		var v := 0
		var pv := 0
		for t in SPEND_ROWS[key]:
			v += int(sr.get(t, 0))
			pv += int(sp.get(t, 0))
			covered[t] = true
		vals[key] = v
		var rt: Array = sl.row_text(key)
		var want_amt: String = "-" if pend else String(pg.money_short(v))
		var want_chg := ""
		if any_prev and not pend:
			want_chg = EUI.pct_signed(int((v - pv) * DE.BP / pv)) if pv > 0 else ("new" if v > 0 else "")
		if rt.is_empty() or String(rt[1]) != want_amt or String(rt[2]) != want_chg or int(rt[4]) != v \
				or not String(rt[3]).contains("Change it:") or (not pend and not String(rt[3]).contains(String(pg.money(v)))):
			bad.append("%s got %s want '%s' '%s' (sim %s, last yr %s)" % [key, str(rt.slice(0, 3)) if not rt.is_empty() else "[]",
				want_amt, want_chg, fmt(v), fmt(pv)])
	var uncovered: Array = []
	for k in sr:
		if not covered.has(String(k)) and int(sr[k]) != 0:
			uncovered.append(String(k))
	var parts: Array = []
	for key in sl.order:
		parts.append("%s %s" % [String(sl.row_text(String(key))[0]), String(sl.row_text(String(key))[1])])
	check(bad.is_empty() and uncovered.is_empty(), where, "Where the money goes: rows", "each row = gov.budget() spend_rate (%d days)%s" % [
		int(b.rate_days), ", change vs spend_prev" if any_prev else ", no change column (charter year)"],
		("; ".join(bad) + (" uncovered %s" % str(uncovered) if not uncovered.is_empty() else "")) if not (bad.is_empty() and uncovered.is_empty())
		else " | ".join(parts))
	var sorted_ok := true
	var on_screen: Array = []
	for i in sl.order.size():
		var key := String(sl.order[i])
		on_screen.append(key)
		if i > 0 and int(vals[key]) > int(vals[String(sl.order[i - 1])]):
			sorted_ok = false
		if (sl.rows[key].row as Node).get_index() != i:
			sorted_ok = false
	check(sorted_ok and sl.order.size() == SPEND_ROWS.size(), where, "Where the money goes: order", "biggest first (screen order = order by sim value)",
		str(on_screen))
	var tot: Array = sl.row_text("total")
	var strip := String(pg.budget_cells.spend.text)
	check(int(sl.sum_rows) == st and int(tot[4]) == st and strip == "Spending " + String(tot[1]), where, "rows add up to the strip's Spending",
		"sum of rows = %s = strip '%s'" % [fmt(st), strip], "rows %s, total row '%s' (%s)" % [fmt(int(sl.sum_rows)), String(tot[1]), fmt(int(tot[4]))])
	var it: Array = sl.row_text("interest")
	check(String(it[1]) == String(pg.money_short(int(b.interest))) and String(pg.budget_cells.interest.text) == "Interest " + String(it[1]),
		where, "Debt interest row", "'%s' (sim interest a year; strip Interest, not in Spending)" % pg.money_short(int(b.interest)),
		"'%s' strip '%s'" % [String(it[1]), String(pg.budget_cells.interest.text)])
	var outs: Array = []
	for c in [sl.head, sl.total.row, sl.interest_row.row]:
		if _scrolled_out(c) or not (c as Control).is_visible_in_tree():
			outs.append(String(c.name))
	check(outs.is_empty(), where, "list in view (after Spending click/scroll)", "heading, total and interest rows in the scroll view",
		"out: %s" % str(outs) if not outs.is_empty() else "all in view")
	if nm != "":
		await shot(nm)
		layout(where, pg, es().panel, pg.spend_list)
	return vals

## Clicking the strip's Spending cell scrolls the list into view (the lever area starts scrolled to the top).
func t_spend_click(where: String) -> void:
	var pg = lev()
	var sc: ScrollContainer = pg.lever_scroll
	sc.scroll_vertical = 0
	await _frames(4)
	var out0 := _scrolled_out(pg.spend_list.total.row)
	var cell: Control = pg.budget_cells.spend
	var at: Vector2 = srect(cell).get_center()
	main.mouse_override = at
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = at
		ev.global_position = at
		Input.parse_input_event(ev)
		await process_frame
	await _frames(4)
	var y1: int = sc.scroll_vertical
	var in1 := not _scrolled_out(pg.spend_list.total.row) and not _scrolled_out(pg.spend_list.head)
	if in1:
		check(true, where, "click Spending (budget strip)", "scrolls the list into view", "scroll 0 -> %d, total row was out=%s, now in view" % [
			y1, str(out0)])
	else:
		# The routed click missed (pointer routing in this window manager): press the cell's own input instead.
		var ev2 := InputEventMouseButton.new()
		ev2.button_index = MOUSE_BUTTON_LEFT
		ev2.pressed = true
		cell.gui_input.emit(ev2)
		await _frames(4)
		var in2 := not _scrolled_out(pg.spend_list.total.row)
		row("UNCLEAR" if in2 else "FAIL", where, "click Spending (budget strip)", "scrolls the list into view",
			"routed click left scroll at %d; the cell's gui_input %s (scroll %d)" % [y1, "did" if in2 else "did not", sc.scroll_vertical])
	main.mouse_override = Vector2(4, 4)
	await settle()

## Hover the Public wages row: what it is and which controls change it.
func t_spend_hover(where: String) -> void:
	var pg = lev()
	var r: Control = pg.spend_list.rows.wage_public.row
	main.mouse_override = srect(r).get_center()
	await settle()
	var tip := String(r.tooltip_text)
	var sh: String = await shot("spendlist_hover")
	check(tip.contains("Works crew") and tip.contains("Public Labour") and tip.contains("Government window") and tip.contains("Change it:"),
		where, "hover Public wages row", "what it is + the controls (Public Labour lever, Works crew on the Government window)",
		"'%s'" % _short(tip.replace("\n", " / ")), sh)
	main.mouse_override = Vector2(4, 4)
	await settle()

## Raise Public Labour (+ x RAISE_CLICKS, Apply), step past a day end: the Public wages row moves the way the sim's rate does.
const RAISE_CLICKS := 10
func t_spend_raise(where: String) -> void:
	var pg = lev()
	var st = fnd(pg, "Step_pub0")
	var w0 := int(econ().gov.pub_wage[0])
	var before: Dictionary = await check_spendlist(where + " before")
	var r0 := int(pg.spend_list.row_text("wage_public")[4])
	var s0 := int(before.get("wage_public", -1))
	# The public payroll (day end, government.day_payroll_tax) first lets up to max(1, 10 %) of each class's public
	# headcount go to private vacancies (_pub_posts / _cit_yield), then pays heads x the public wage. Run 1 raised by
	# 1.00 (12.00 -> 13.00) on 13 Labour heads and one was yielded that day: 12 x 13.00 = 13 x 12.00, so the bill
	# stayed 285.60 to the mill. +5.00 (10 clicks, ~42 %) outweighs any one day's yield in every class.
	var heads0: Array = econ().gov.crew_wage_day().cls
	var why := ""
	for _k in RAISE_CLICKS:
		why += press(fnd(st, "Plus") if st != null else null)
	await settle()
	var why3 := press(fnd(pg, "Apply_pub0"))
	await ff(4)
	await settle()
	var w1 := int(econ().gov.pub_wage[0])
	check(why + why3 == "" and w1 == w0 + RAISE_CLICKS * 500, where, "Public Labour + x%d + Apply" % RAISE_CLICKS,
		"the sim's Labour public wage rises by %d x 0.50" % RAISE_CLICKS, "%s/%s wage %s -> %s a day" % [why, why3, fmt(w0), fmt(w1)])
	await key(KEY_ESCAPE)
	await settle()
	# The payroll runs at the econ day end (slot 5 of hour 23) and is booked to the day it closes; the rate counts closed
	# days, so one day end after the raise is enough (econ.gd _run_slot; government.budget rate_days).
	await ff(Defs.DAY_TICKS / 4)
	await to_hour_of_day(2)
	sim_line(where + " a day later")
	var heads1: Array = econ().gov.crew_wage_day().cls
	await econ_page("levers")
	var after: Dictionary = await check_spendlist(where + " a day later", "spendlist_raised")
	var r1 := int(pg.spend_list.row_text("wage_public")[4])
	var s1 := int(after.get("wage_public", -1))
	check(r0 == s0 and r1 == s1 and s1 > s0 and signi(r1 - r0) == signi(s1 - s0), where, "Public wages row after a day",
		"moves with the sim's rate (up: the wage rose)", "row %s -> %s, sim %s -> %s; [heads, wage] by class %s -> %s" % [
			fmt(r0), fmt(r1), fmt(s0), fmt(s1), str(heads0), str(heads1)])
	# Put the lever back so the borrowing cases after this run on the usual wages.
	for _k in RAISE_CLICKS:
		press(fnd(st, "Minus"))
	await settle()
	var why4 := press(fnd(pg, "Apply_pub0"))
	await ff(4)
	await settle()
	check(why4 == "" and int(econ().gov.pub_wage[0]) == w0, where, "Public Labour - x%d - Apply" % RAISE_CLICKS, "the wage is back to %s" % fmt(w0),
		"%s wage %s" % [why4, fmt(int(econ().gov.pub_wage[0]))])

func t_spendlist() -> void:
	var where := "spend list"
	await econ_page("levers")
	await t_spend_click(where)
	await check_spendlist(where + " start", "spendlist_start")
	await t_spend_hover(where)
	await t_spend_raise(where)
	await econ_page("levers")
