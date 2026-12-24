extends SceneTree
## Lane v021-govqa: the Government and Economy windows driven through their REAL controls in the running game
## (main.tscn), the way a player does it: G opens Government, the tab buttons switch tabs, every +/-, Apply, toggle
## and row action is fired with the same `pressed` signal a mouse click fires (a disabled or hidden button is never
## pressed: it is reported). Never sends a sim command itself. After each press the sim is stepped the right amount
## (a few ticks, an hour, a sunrise) and both are checked: the sim's numbers AND the text the page then shows.
##
## Two worlds, one seeded deterministic run: A = the pre-charter citizens town with wage jobs on (the charter test's
## town, tests/test_citizens_charter.gd _town, HostColony.jobs_new_worlds), B = the same town after the charter is
## signed through the Town Hall panel's real Sign / Confirm buttons. The sim is held paused between steps (the clock
## only applies due commands), so wall-clock frame timing never moves the world.
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/govqa.gd -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_govqa.sh (xvfb so the real UI draws).
## Output: one line per control
##   GOVQA ROW <verdict> | <world/tab> | <control> | <should> | <got> | <shot>
## verdict = PASS / FAIL / KNOWN (a FAIL already owned by a lane; stop file) / NOEFFECT / UNCLEAR / SKIP,
## then "GOVQA SUMMARY res=.. pass=.. fail=.. known=.. noeffect=.. unclear=.. skip=.. errors=..".
## Exit code 0 when fail == 0 and errors == 0 (KNOWN rows never fail the gate; they are listed, never hidden).

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Contract = preload("res://ui/contract.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const FireConfirm = preload("res://ui/fire_confirm.gd")   # simp-b item 8: Fire buttons ask once, fire on the 2nd press
const WorldSnap = preload("res://ui/helper/world_snapshot.gd")   # simp-c item 1: the helper's People
const OwnMarksQA = preload("res://game/art/own_marks.gd")
const OwnViewQA = preload("res://game/ownership_view.gd")         # simp-c item 6: the store's public line
const BldgCrew = preload("res://ui/bldg_crew.gd")     # simp-b item 3: Add crew greyed with the sim's reason
const GoalCards = preload("res://ui/goal_cards.gd")   # simp-b item 4: the "Your first steps" card
const EUI = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Ov = preload("res://ui/econ/page_overview.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const Gov = preload("res://sim/citizens/gov.gd")

const CHUNK := 900                       # ticks stepped per frame while fast-forwarding
const HOUR := Defs.DAY_TICKS / 24
const SEED_FOOD := 400                   # hook 1: public meals of each food added before world A
const SETTLE_S := 0.6                    # > the screens' POLL_S (0.25 s): the page has rewritten its labels

## Known FAILs, owned by a lane (lead note 12-11). Key = row id; value = owning lane + what.
const KNOWN := {
	"budget_ytd_label": "bankprobe/govborrow: gov.budget() is year-to-date but labelled 'a year' (government.gd:924)",
	"runway_days": "bankprobe/govborrow: 'Cash for about N days' overstated (YTD budget; page_overview.gd:385/417)",
}

class Errs extends Logger:
	var count := 0
	var lines: Array = []
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			var t := "%s:%d: %s" % [file, line, why if why != "" else code]
			if lines.size() < 40:
				lines.append(t)
			print("GOVQA error: " + t)

var main
var s
var out := "shots"
var tag := "x"
var push := false                  # --push: see _push_two
var push_n := Vector2i.ZERO         # texts pushed, texts layout() caught
var world := "A"
var errs := Errs.new()
var counts := {"PASS": 0, "FAIL": 0, "KNOWN": 0, "NOEFFECT": 0, "UNCLEAR": 0, "SKIP": 0}
var nshot := 0
var last_shot := ""

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--push":
			push = true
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

## Steps the sim n ticks (held paused between frames), then lets the screens poll.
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

func row(verdict: String, where: String, control: String, should: String, got: String, shot := "") -> void:
	var v := verdict
	counts[v] = int(counts.get(v, 0)) + 1
	print("GOVQA ROW %s | %s/%s | %s | %s | %s | %s" % [v, world, where, control, should, got.replace("\n", " / "),
		shot if shot != "" else last_shot])

func check(ok: bool, where: String, control: String, should: String, got: String, shot := "") -> bool:
	row("PASS" if ok else "FAIL", where, control, should, got, shot)
	return ok

func known(id: String, bad: bool, where: String, control: String, should: String, got: String) -> void:
	if bad:
		row("KNOWN", where, control, should, got + "  [" + String(KNOWN[id]) + "]")
	else:
		row("PASS", where, control, should, got + "  (known bug " + id + " not seen: tell the lead)")

func shot(name: String) -> String:
	await _frames(2)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("govqa_%s_%02d_%s_%s.png" % [world, nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("GOVQA SHOT %s %s" % [p, img.get_size()])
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

## Fires a button the way a click does ("" = pressed) or says why it could not be clicked.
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

## simp-b item 8: the confirming press of a Fire button. A slow shot can outlast the ask (FireConfirm.CONFIRM_S); then the
## ask is shown again first, as Owen would click it twice again.
func press_again(b) -> String:
	if b is Button and not FireConfirm.armed(b):
		print("GOVQA note: the Fire ask ran out during the shot; pressing twice")
		press(b)
	return press(b)

func txt(scope: Node, nm: String) -> String:
	var n = fnd(scope, nm)
	if n == null:
		return "<missing %s>" % nm
	return String(n.text) if "text" in n else "<no text>"

## Screen rect of a control (canvas-layer transform included).
func srect(c: Control) -> Rect2:
	var xf: Transform2D = c.get_global_transform_with_canvas()
	return Rect2(xf.origin, c.size * xf.get_scale())

## Every visible Label / Button with text under scope: inside the viewport, inside the panel, not trimmed, no overlaps.
func layout(where: String, scope: Control, panel: Control) -> void:
	var vr: Rect2 = root.get_visible_rect()
	var pr: Rect2 = srect(panel).grow(2)
	var leaves: Array = []
	var bad: Array = []
	var hover := 0
	var stack: Array = [scope]
	while not stack.is_empty():
		var n = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if not (n is Control) or not n.is_visible_in_tree():
			continue
		if not ((n is Label) or (n is Button)) or String(n.text).strip_edges() == "":
			continue
		if _scrolled_out(n) or _undrawn(n):
			continue
		var r := srect(n)
		leaves.append([n, r])
		if not vr.grow(1).encloses(r):
			bad.append("off-screen %s '%s' %s" % [n.name, _short(n.text), r])
		elif not pr.encloses(r):
			bad.append("outside panel %s '%s' %s" % [n.name, _short(n.text), r])
		var f: Font = n.get_theme_font(&"font")
		var fs: int = n.get_theme_font_size(&"font_size")
		var wrap: bool = (n is Label) and n.autowrap_mode != TextServer.AUTOWRAP_OFF
		if f != null and not wrap:
			var w := 0.0
			for ln in String(n.text).split("\n"):
				w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
			var room: float = n.size.x - ((16.0 if n is Button else 0.0))
			if w > room + 2.0 and (n.clip_text or n.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
				# An ellipsis ("...") whose full line is one hover away (the label's or its row's tooltip) is the page's
				# design (News: "Hover a story for the full line"); a hard clip, or an ellipsis with no hover, is a FAIL.
				var ell: bool = n.text_overrun_behavior in [TextServer.OVERRUN_TRIM_ELLIPSIS, TextServer.OVERRUN_TRIM_WORD_ELLIPSIS]
				var tip := String(n.tooltip_text)
				var up: Node = n.get_parent()
				for _k in 3:                     # News puts the full line on the row container (page_news.gd:129)
					if tip != "" or not (up is Control):
						break
					tip = String(up.tooltip_text)
					up = up.get_parent()
				# EUI.cell sets clip_text AND the ellipsis; Godot still draws the "..." (B_43), so clip_text alone is no FAIL.
				if ell and tip != "":
					hover += 1
				else:
					bad.append("trimmed %s '%s' needs %d px has %d%s" % [n.name, _short(n.text), int(w), int(room),
						"" if ell else " (hard clip, no ...)"])
	var ov := 0
	var pushed: Array = _push_two(leaves) if push else []
	for i in leaves.size():
		for j in range(i + 1, leaves.size()):
			var a: Control = leaves[i][0]
			var b: Control = leaves[j][0]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var x: Rect2 = _drawn(a).intersection(_drawn(b))
			if x.size.x > 3 and x.size.y > 3:
				ov += 1
				for pu: Array in pushed:
					pu[3] = pu[3] or (pu[0] in [a, b] and pu[1] in [a, b])
				if ov <= 6:
					bad.append("overlap %s '%s' x %s '%s'" % [a.name, _short(a.text), b.name, _short(b.text)])
	for pu: Array in pushed:
		(pu[1] as Control).position = pu[2]
		push_n.x += 1
		push_n.y += 1 if pu[3] else 0
		print("GOVQA PUSH %s %s '%s' onto '%s': %s" % [where, "in a list" if _list_of(pu[0]) != null else "on the page",
			_short(pu[1].text), _short(pu[0].text), "caught" if pu[3] else "MISSED"])
	if bad.is_empty():
		row("PASS", where, "layout", "all %d texts inside screen + panel, none trimmed or overlapping" % leaves.size(),
			"%d texts ok%s" % [leaves.size(), "" if hover == 0 else " (%d ended '...' with the full line on hover)" % hover])
	else:
		row("FAIL", where, "layout", "texts inside screen + panel, none trimmed or overlapping",
			"%d issue(s): %s%s" % [bad.size(), "; ".join(bad.slice(0, 8)), "" if hover == 0 else " (+%d '...' with hover, ok)" % hover])

func _scrolled_out(c: Node) -> bool:
	var p = c.get_parent()
	while p != null:
		if p is ScrollContainer:
			return not srect(p).grow(2).intersects(srect(c))
		p = p.get_parent()
	return false

## The part of c that is drawn: a list cuts the row at its foot, so the rest of that row covers nothing below the list.
func _drawn(c: Control) -> Rect2:
	var r := srect(c)
	var p = c.get_parent()
	while p != null:
		if p is ScrollContainer and p.clip_contents:
			r = r.intersection(srect(p))
		p = p.get_parent()
	return r

func _list_of(c: Node) -> ScrollContainer:
	var p := c.get_parent()
	while p != null and not (p is ScrollContainer):
		p = p.get_parent()
	return p

## Run with --push (GOVQA_PUSH=1 cloud_govqa.sh): proof that layout() sees an overlap. Before it compares the texts of a
## page, one text is pushed onto another, once outside every list and once in a list: [below, pushed, its place, seen].
func _push_two(leaves: Array) -> Array:
	var out: Array = []
	for in_list: bool in [false, true]:
		var a: Control = null
		for l: Array in leaves:
			var c: Control = l[0]
			var d := _drawn(c)
			if (_list_of(c) != null) != in_list or d.size.x < 8.0 or d.size.y < 8.0 or not d.is_equal_approx(srect(c)):
				continue
			if a == null:
				a = c
			elif _list_of(a) == _list_of(c) and not a.is_ancestor_of(c) and not c.is_ancestor_of(a) \
					and not d.intersects(_drawn(a)):
				out.append([a, c, c.position, false])
				c.global_position = a.global_position
				break
	return out

## A row its list's edge would cut is not drawn: WholeRows sets its alpha to 0 and leaves it visible.
func _undrawn(c: Node) -> bool:
	while c is CanvasItem:
		if c.modulate.a <= 0.0:
			return true
		c = c.get_parent()
	return false

func _short(t) -> String:
	var x := String(t).replace("\n", " ")
	return x if x.length() <= 40 else x.left(37) + "..."

## Whole-currency value of a money_short / money text ("-111k", "20.2k", "1,234", "3.50 cr"); NAN when none.
func money_val(t: String) -> float:
	var re := RegEx.new()
	re.compile("(-?)([0-9][0-9,]*(?:\\.[0-9]+)?)\\s*([kKmMbB]?)")
	var m := re.search(t)
	if m == null:
		return NAN
	var v := float(m.get_string(2).replace(",", ""))
	match m.get_string(3).to_lower():
		"k": v *= 1000.0
		"m": v *= 1000000.0
		"b": v *= 1000000000.0
	return -v if m.get_string(1) == "-" else v

func near(a: float, b: float) -> bool:
	return not is_nan(a) and not is_nan(b) and absf(a - b) <= maxf(1.0, absf(b) * 0.06)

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
	print("GOVQA world A tick=%d jobs_on=%s cit_on=%s families=%d chartered=%s" % [s.tick, str(UiApi.jobs_on(s)),
		str(UiApi.on(s)), UiApi.family_ids(s).size(), str(Charter.chartered(c))])
	# Hook 1 (lane v021-govfix): public food, so crew volunteers come in world A and the roster Go / Move rows run.
	# The ledger: c.stock must equal the public share + the families' claims, so both rise together.
	for r in Defs.FOOD_EAT_ORDER:
		c.cit.pub[r] += SEED_FOOD
		c.stock[r] += SEED_FOOD
	print("GOVQA seed public food +%d of each food" % SEED_FOOD)
	await ff(2 * Defs.DAY_TICKS)
	world = "A"
	await gov_pass(false)
	await sign_charter()
	world = "B"
	await first_card("charter signed")
	await gov_pass(true)
	await first_card("after the Government pass (crew hired)")
	await econ_pass()
	await first_card("after the Economy pass (tax levers pressed)")
	await simp_c_rows()
	_finish()

## Lane simp-c (Owen 12-11 "press the REAL controls"; items 1 + 6): one People number. The top bar, the Government
## info line (key G), the Overview's People row (a click on the menu bar's People slot) and the "?" helper's snapshot
## all say EUI.people_count; a finished Storage / Warehouse / crate, clicked, says "Public - the government's." with no
## "Your works crew work here" (it has no crew places) and shows no crew page.
func simp_c_rows() -> void:
	var where := "one people"
	var want: int = EUI.people_count(s)
	var bar := String(main.hud_colony.res_label.text)
	var re := RegEx.create_from_string("^(?:People ([0-9,]+) |([0-9,]+) people )")
	var m := re.search(bar)
	var bar_n := -1 if m == null else int((m.get_string(1) if m.get_string(1) != "" else m.get_string(2)).replace(",", ""))
	check(bar_n == want, where, "top bar", "people = %d (EUI.people_count)" % want, "'%s'" % _short(bar))
	var opened: bool = await open_gov()
	var info := String(gov().info.text) if opened else ""
	check(opened and info.contains("People %d (" % want) and not info.contains(" people in "), where,
		"Government info line (key G)", "'People %d (N families)'" % want, "'%s'" % _short(info), await shot("people_gov_info"))
	if opened:
		await key(KEY_ESCAPE)
	var slot: int = main.menus.slot_of("people")
	main.menu_bar.slot_pressed.emit(slot)           # what a click on the People slot sends
	await settle()
	# citizens on: slot 4 is the families list; its header carries the same number and its "Colony overview" button
	# opens the Overview (ui/cit_ui.gd)
	var ps = main.cit_ui.people if main.cit_ui != null else null
	if ps != null and ps.is_open():
		var hdr := String(ps.info.text)
		check(hdr.begins_with("%d people in " % want), where, "People screen header (menu People)",
			"'%d people in N families'" % want, "'%s'" % _short(hdr))
		var why := press(ps.find_child("OpenOverview", true, false))
		await settle()
		if why != "":
			row("FAIL", where, "Colony overview button", "clickable", why)
	var ov = main.overview
	var v = ov.values.get("People")
	var vt := String(v.text) if v != null else "(no People row)"
	check(ov.is_open() and vt == str(want) and not ov.values.has("Colonists"), where, "Overview People row (menu People)",
		"'%d', no Colonists row" % want, "open=%s People '%s' Colonists row %s" % [str(ov.is_open()), vt,
		str(ov.values.has("Colonists"))], await shot("people_overview"))
	if ov.is_open() or (ps != null and ps.is_open()):
		main.menu_bar.slot_pressed.emit(slot)       # the same click again closes it
		await settle()
	var snap: String = WorldSnap.new().build(main)
	var sl := ""
	for ln in snap.split("\n"):
		if ln.contains("(working "):
			sl = ln.strip_edges()
			break
	check(sl.contains("People %d (working " % want), where, "helper snapshot",
		"'People %d (working ...'" % want, "'%s'" % _short(sl))
	# item 6: a finished store with no crew places
	var sb: Dictionary = {}
	for b in s.colony.buildings:
		if b is Dictionary and String(b.get("kind", "")) in ["storage", "warehouse", "crate"] and bool(b.get("done", true)):
			if sb.is_empty() or String(sb.kind) == "crate":
				sb = b                                  # a real Storage / Warehouse beats the landing crate
	if sb.is_empty():
		row("SKIP", "storage", "click a Storage", "a finished store / crate", "none in world B")
		return
	main.select_building(int(sb.id))                 # what a left-click on it does
	await settle()
	var hud = main.hud_colony
	var it := String(hud._info.text)
	var crew_shown: bool = hud.crew != null and (hud.crew as Control).is_visible_in_tree()
	# jobs on: the panel carries jobs_lines, not the own line; the hover tooltip still leads with own_line
	var jobs: bool = UiApi.jobs_on(s)
	var ol: String = OwnViewQA.own_line(s, sb)
	var lead_ok := true if jobs else it.begins_with(OwnMarksQA.PUBLIC_LINE_NO_JOBS)
	check(lead_ok and ol == OwnMarksQA.PUBLIC_LINE_NO_JOBS and not it.contains("works crew work here") and not crew_shown,
		"storage", "click a %s" % String(sb.kind), "own line '%s', no crew line, no crew page" % OwnMarksQA.PUBLIC_LINE_NO_JOBS,
		"jobs=%s own '%s' panel '%s' crew page %s" % [str(jobs), ol, _short(it.get_slice("\n", 0)), str(crew_shown)],
		await shot("storage_public_line"))
	main.select_building(-1)
	await settle()

func _finish() -> void:
	if push:
		print("GOVQA PUSHED %d texts, caught %d" % [push_n.x, push_n.y])
	print("GOVQA SUMMARY res=%s pass=%d fail=%d known=%d noeffect=%d unclear=%d skip=%d errors=%d shots=%d" % [tag,
		counts.PASS, counts.FAIL, counts.KNOWN, counts.NOEFFECT, counts.UNCLEAR, counts.SKIP, errs.count, nshot])
	quit(0 if counts.FAIL == 0 and errs.count == 0 else 1)

# --- Government window (G) ----------------------------------------------------------------------------------------

func gov():
	return main.cit_ui.gov if main.cit_ui != null else null

func open_gov() -> bool:
	var g = gov()
	if g == null:
		return false
	if main.hud.menu_open():                      # the pause menu swallows G: leave it with its own Resume button
		press(main.hud._resume)
		await settle()
	if main.econ_screen.is_open():
		await key(KEY_ESCAPE)
	if not g.is_open():
		await key(KEY_G)
		await settle()
	return g.is_open()

func tab(id: String) -> void:
	var g = gov()
	var why := press(g.tab_buttons.get(id))
	await settle()
	if why != "":
		row("FAIL", id, "Tab_" + id, "tab button clickable", why)
	elif g.current != id:
		row("FAIL", id, "Tab_" + id, "shows tab " + id, "current=" + String(g.current))

func gov_pass(chartered: bool) -> void:
	var g = gov()
	if g == null:
		row("SKIP", "gov", "G", "Government window", "no citizens UI on this build")
		return
	var opened: bool = await open_gov()
	check(opened, "gov", "key G", "opens the Government window", "open=%s" % str(opened), await shot("gov_open"))
	if not opened:
		return
	for t in GovScreen.TABS:
		var id := String(t[0])
		var before := txt(g.panel, "Status")
		var hidden_tab := false
		if GovScreen.LATER_TABS.has(id) and not (g.tab_buttons[id] as Button).visible:
			# lane simp-a: Priorities / Bounties / Stockpile hide until they have something; hidden only while the sim
			# says so, and a shown tab before it says when it opens. The page's own checks still run, opened by code.
			var has: bool = GovScreen.tab_has_content(s, id)
			var said := false
			for pid in g.later_notes:
				var n: Label = g.later_notes[pid]
				for ln in n.text.split("\n"):
					said = said or (n.visible and ln.contains(String(t[1])) and ln.contains(" open"))
			check(not has and (said or (id == "bounties" and not UiApi.bounties_on(s))), id, "Tab_" + id,
				"hidden only while it has nothing, and the tab before it says when it opens",
				"content=%s note=%s" % [str(has), str(said)], await shot("gov_hidden_" + id))
			g.show_tab(id)
			await settle()
			hidden_tab = true
		else:
			await tab(id)
		# F3: a tab switch clears the last tab's message (the live "Works crew: " line follows the sim on every tab)
		if before != "" and not before.begins_with(GovScreen.CREW_LINE_HEAD) and not before.begins_with("<"):
			var aft := txt(g.panel, "Status")
			check(aft == "" or aft.begins_with(GovScreen.CREW_LINE_HEAD), id, "Status (F3)",
				"the last tab's message is cleared on the switch", "'%s' -> '%s'" % [_short(before), _short(aft)])
		var sh: String = await shot("tab_" + id)
		layout(id, g.panel, g.panel)
		match id:
			"laws":
				await t_laws()
				levy_lock(chartered)
			"crew": await t_crew(chartered)
			"priorities": await t_priorities()
			"petitions": await t_petitions()
			"bounties": await t_bounties()
			"stock": await t_stock()
			"economy": await t_economy(chartered)
		if not g.is_open():
			await open_gov()
		if g.current != id:
			if hidden_tab:
				g.show_tab(id)
				await settle()
			else:
				await tab(id)
	if chartered and g.is_open():
		await toast_over_window(g)
	await key(KEY_ESCAPE)
	await settle()
	check(not g.is_open(), "gov", "Esc", "closes the Government window", "open=%s" % str(g.is_open()))

## G1: the levy's - / + are greyed out after the charter (the economy sets tax rates), live before it.
func levy_lock(chartered: bool) -> void:
	var pg = gov().pages.laws
	var bad: Array = []
	for nm in ["LevyDown", "LevyUp"]:
		var b = fnd(pg, nm)
		if b == null:
			bad.append(nm + " missing")
		elif chartered and (not b.disabled or String(b.tooltip_text) != GovScreen.CHARTER_LAW_TIP):
			bad.append("%s disabled=%s tip '%s'" % [nm, str(b.disabled), _short(b.tooltip_text)])
		elif not chartered and (b.disabled or String(b.tooltip_text) != ""):
			bad.append("%s disabled=%s tip '%s'" % [nm, str(b.disabled), _short(b.tooltip_text)])
	check(bad.is_empty(), "laws", "LevyDown/LevyUp (G1)", "post-charter: disabled with the charter tip" if chartered else
		"pre-charter: live, no charter tip", "ok, levy '%s'" % txt(pg, "LevyValue") if bad.is_empty() else "; ".join(bad))

## G11: a refused command's toast shows while the Government window is open (at 1280x720 it draws over the window's
## top edge). The levers that would send a refused law are disabled now, so the command goes through the window's own
## command signal (main's real path into the sim); the sim refuses it and toasts why.
func toast_over_window(g) -> void:
	var lr = null
	for x in GovScreen.LAW_ROWS:
		if String(x[0]) == "rations":
			lr = x
	if lr == null:
		row("SKIP", "gov", "toast (G11)", "a refused law", "no rations row on this build")
		return
	var cur := str(UiApi.laws(s).get("rations"))
	var other = null
	for ch in lr[2]:
		if str(ch[0]) != cur:
			other = ch[0]
			break
	toast_clear()
	g.command.emit({"type": "cit_law", "name": "rations", "value": other, "tick": int(s.tick)})
	await ff(4)
	await _frames(3)
	var h = main.hud
	var t := toast_now()
	var vis: bool = h.toast_box.is_visible_in_tree()
	var r: Rect2 = srect(h.toast_box)
	var on_screen: bool = root.get_visible_rect().grow(1).encloses(r)
	var sh: String = await shot("toast_over_window")
	check(t != "" and vis and on_screen and str(UiApi.laws(s).get("rations")) == cur, "gov", "toast (G11)",
		"a refused rations law toasts on screen while the window is open; rations unchanged",
		"toast '%s' visible=%s on_screen=%s over_window=%s rect %s rations %s" % [_short(t), str(vis), str(on_screen),
		str(h.toast_over), r, str(UiApi.laws(s).get("rations"))], sh)

## The sim's last toast while it is still on screen (a refused command toasts why), else "".
func toast_now() -> String:
	var h = main.hud
	if h == null or not ("_toast" in h):
		return ""
	return String(h._toast) if Time.get_ticks_msec() < int(h._toast_until) else ""

func toast_clear() -> void:
	if main.hud != null and ("_toast" in main.hud):
		main.hud.clear_news()             # nor may an older message that waits come up in its place
		main.hud._toast = ""
		main.hud._toast_until = 0

## Post-charter the sim refuses rations / levy / shelter grant / bounties / petitions by design (citizens.gd
## _charter_refusal). The sim half: unchanged + a toast that says why. The page half: the lever is locked or the page
## says the economy took over. Both are checked; the page half is a real FAIL when the lever looks live.
func charter_locked(law: String) -> bool:
	return Charter.chartered(s.colony) and law in ["rations", "levy", "shelter_grant", "bounty", "petition"]

func page_lock_note(pg, b) -> String:
	if b != null and b is BaseButton and b.disabled:
		return "lever disabled"
	for l in pg.find_children("*", "Label", true, false):
		var t := String(l.text).to_lower()
		if l.is_visible_in_tree() and (t.contains("charter") or t.contains("the economy")):
			return "note '%s'" % _short(String(l.text))
	return ""

func refused_rows(where: String, control: String, what: String, same: bool, toast: String, pg, b, sh := "") -> void:
	# lane v021-govfix G1/G2: the lever is now disabled after the charter, so a click sends nothing (no toast) and the
	# sim stays put; that is the sim half. A live lever must still be refused by the sim with a toast that says why.
	var off: bool = b != null and b is BaseButton and b.disabled
	check(same and (off or toast.contains("charter")), where, control,
		"post-charter: sim unchanged (%s lever disabled, or refused with a toast that says why)" % what,
		"sim unchanged=%s, %s" % [str(same), "lever disabled, nothing sent" if off else "toast '%s'" % _short(toast)], sh)
	var note := page_lock_note(pg, b)
	check(note != "", where, control + " (page)", "post-charter: the %s lever is locked or the page says the economy took over" % what,
		note if note != "" else "lever looks live, no lock or note (press = silent no-op on the page)", sh)

func t_laws() -> void:
	var g = gov()
	var pg = g.pages.laws
	for lr in GovScreen.LAW_ROWS:
		var law := String(lr[0])
		var applied: bool = UiApi.LAW_APPLIED.get(law, false)
		if not applied:
			row("SKIP", "laws", law, "a law button row", "shows Coming (LAW_APPLIED false)")
			continue
		if charter_locked(law):
			var cur := str(UiApi.laws(s).get(law))
			var other = null
			for ch in lr[2]:
				if str(ch[0]) != cur:
					other = ch
					break
			var bn := "Law_%s_%s" % [law, str(other[0])]
			var b = fnd(pg, bn)
			toast_clear()
			var why := press(b)
			await ff(4)
			var tst := toast_now()
			await settle()
			refused_rows("laws", bn if why == "" else bn + " (" + why + ")", law, str(UiApi.laws(s).get(law)) == cur, tst, pg, b)
			# G1: every choice of a law the economy runs is greyed out, and its hover says where it went
			var live: Array = []
			for ch in lr[2]:
				var lb = fnd(pg, "Law_%s_%s" % [law, str(ch[0])])
				if lb == null or not lb.disabled or String(lb.tooltip_text) != GovScreen.CHARTER_LAW_TIP:
					live.append(str(ch[0]))
			check(live.is_empty(), "laws", "Law_%s_*" % law, "G1: all choices disabled, hover = '%s'" % _short(GovScreen.CHARTER_LAW_TIP),
				"all %d locked with the tip" % lr[2].size() if live.is_empty() else "live or no tip: " + ", ".join(live))
			continue
		elif Charter.chartered(s.colony) == false and law in GovScreen.CHARTER_LAWS:
			var lb0 = fnd(pg, "Law_%s_%s" % [law, str(lr[2][0][0])])
			check(lb0 != null and not lb0.disabled and String(lb0.tooltip_text) == "", "laws", "Law_%s_*" % law,
				"G1 pre-charter: the law's choices are live (no charter tip)",
				"missing" if lb0 == null else "disabled=%s tip='%s'" % [str(lb0.disabled), _short(lb0.tooltip_text)])
		var choices: Array = lr[2]
		var order: Array = choices.duplicate()
		order.append(choices[0])
		var cur0 = UiApi.laws(s).get(law)
		order.erase(_choice_of(choices, cur0))
		order.append(_choice_of(choices, cur0))
		for ch in order:
			if ch == null:
				continue
			var v = ch[0]
			var bn := "Law_%s_%s" % [law, str(v)]
			var b = fnd(pg, bn)
			var why := press(b)
			if why != "":
				row("FAIL", "laws", bn, "set %s = %s" % [law, str(v)], why)
				continue
			await ff(4)
			var now = UiApi.laws(s).get(law)
			var eff := txt(pg, "LawEffect_" + law)
			var want := GovScreen.law_effect(law, str(now))
			check(str(now) == str(v) and b.button_pressed and eff == want, "laws", bn,
				"sim %s = %s, button lit, effect line = sim" % [law, str(v)],
				"sim %s = %s, lit=%s, effect '%s'%s" % [law, str(now), str(b.button_pressed), _short(eff),
					"" if eff == want else " want '%s'" % _short(want)])
	# Levy -5% / +5%
	for d in [1, -1]:
		var bn := "LevyUp" if d > 0 else "LevyDown"
		var l0 := int(UiApi.laws(s).get("levy", 0))
		if charter_locked("levy"):
			toast_clear()
			var whyl := press(fnd(pg, bn))
			await ff(4)
			var tst := toast_now()
			await settle()
			refused_rows("laws", bn if whyl == "" else bn + " (" + whyl + ")", "levy",
				int(UiApi.laws(s).get("levy", 0)) == l0, tst, pg, fnd(pg, bn))
			continue
		var why := press(fnd(pg, bn))
		await ff(4)
		var l1 := int(UiApi.laws(s).get("levy", 0))
		var lt := txt(pg, "LevyValue")
		var want := clampi(l0 + d * GovScreen.LEVY_STEP, 0, DC.LEVY_MAX)
		check(why == "" and l1 == want and lt.contains(EUI.pct(l1)), "laws", bn, "levy %d -> %d, label shows %s" % [l0,
			want, EUI.pct(want)], "%s levy %d, label '%s'" % [why, l1, lt])
	# lane own-levers: study grant and skilled post bonus, one step up and back down
	for sr in GovScreen.SCHOOL_ROWS:
		var lever := String(sr[0])
		var no: String = main.cit_ui.gov.school_why(s)
		for d in [1, -1]:
			var bn := ("SchoolUp_" if d > 0 else "SchoolDown_") + lever
			var b = fnd(pg, bn)
			if no != "":
				check(b != null and b.disabled and String(b.tooltip_text) == no and txt(pg, "SchoolNote_" + lever) == no, "laws", bn,
					"off, hover and row say '%s'" % no, "missing" if b == null else "off=%s hover '%s'" % [str(b.disabled), _short(b.tooltip_text)])
				continue
			var v0: int = GovScreen.school_value(s, lever)
			var want := clampi(v0 + d, 0, CE.SCHOOL_LEVER_MAX)
			if want == v0:            # at the end of the range (a minister may have set it there): the button is off
				check(b != null and b.disabled, "laws", bn, "off at %d" % v0, "still on" if b != null else "missing")
				continue
			var why := press(b)
			await ff(4)
			var v1: int = GovScreen.school_value(s, lever)
			var vt := txt(pg, "SchoolValue_" + lever)
			check(why == "" and v1 == want and vt == GovScreen.school_meals(want), "laws", bn, "%s %d -> %d, row shows it" % [lever, v0, want],
				"%s %s %d, row '%s'" % [why, lever, v1, vt])
	# Immigration
	for p in GovScreen.IMMIGRATION:
		var v := String(p[0])
		var why := press(fnd(pg, "Imm_" + v))
		await ff(4)
		var fam = Contract.families(s) if "families" in s else null
		var now := String(fam.policy) if fam != null else "<no families>"
		check(why == "" and now == v, "laws", "Imm_" + v, "immigration policy = " + v, "%s policy=%s" % [why, now])
	await shot("laws_after")
	# Quick set presets (last: leaves Balanced, the usual start)
	for pi in [0, 2, 1]:
		var p: Array = GovScreen.PRESETS[pi]
		var bn := "Preset_" + String(p[0])
		var why := press(fnd(pg, bn))
		await ff(4)
		var laws := UiApi.laws(s)
		var miss: Array = []
		var held: Array = []
		for k in p[2]:
			if charter_locked(String(k)):       # refused post-charter by design (checked above); held, not a miss
				held.append(String(k))
				continue
			if str(laws.get(k, "")) != str(p[2][k]):
				miss.append("%s=%s want %s" % [k, str(laws.get(k, "")), str(p[2][k])])
		var lit: bool = fnd(pg, bn) != null and fnd(pg, bn).button_pressed
		if not held.is_empty():
			check(why == "" and miss.is_empty(), "laws", bn, "post-charter: every law the charter leaves open set (%s held by the economy)" % ",".join(held),
				"%s %s" % [why, ", ".join(miss) if not miss.is_empty() else "open laws match; lit=%s" % str(lit)])
			continue
		check(why == "" and miss.is_empty() and lit, "laws", bn, "every law of the preset in the sim, button lit",
			"%s lit=%s %s" % [why, str(lit), ", ".join(miss) if not miss.is_empty() else "laws match"])

func _choice_of(choices: Array, v):
	for ch in choices:
		if str(ch[0]) == str(v):
			return ch
	return null

func crew_text_check(where: String, control: String) -> Dictionary:
	var pg = gov().pages.crew
	var cr := UiApi.crew(s)
	var slots := int(cr.get("slots", 0))
	var hired := int(cr.get("hired", 0))
	var pay := int(cr.get("pay", 0))
	var st := txt(pg, "CrewStatus")
	# govfix2: the page's own words from the sim (they count public building jobs and say why when over)
	var places := int(cr.get("places", slots))
	var money := bool(cr.get("money", false))
	var want_st := GovScreen.crew_status_text(slots, places, hired, money)
	var ok := txt(pg, "CrewSlots") == str(slots) and txt(pg, "CrewPay") == "%d meal%s a day" % [pay, "" if pay == 1 else "s"] \
		and st == want_st
	check(ok, where, control + " (text)", "CrewSlots/CrewPay/CrewStatus = sim (%d places, pay %d, %d hired)" % [slots,
		pay, hired], "'%s' '%s' '%s'" % [txt(pg, "CrewSlots"), txt(pg, "CrewPay"), st])
	if hired > maxi(places, slots):
		# over the places (they leave at sunrise / the family's next review): PASS only when the page says why
		row("PASS" if st == want_st and st.contains("more than") else "FAIL", where, control + " (N of M)",
			"hired <= places, or the page says why", "'%s' (sim hired %d, places %d)" % [st, hired, maxi(places, slots)])
	return cr

func t_crew(chartered: bool) -> void:
	var g = gov()
	var pg = g.pages.crew
	var cr0 := UiApi.crew(s)
	crew_text_check("crew", "open")
	if int(cr0.get("slots", 0)) == 0:
		var why := press(fnd(pg, "HireCrew"))
		await ff(4)
		var cr := UiApi.crew(s)
		check(why == "" and int(cr.slots) == GovScreen.HIRE_FIRST, "crew", "Hire a works crew of %d" % GovScreen.HIRE_FIRST,
			"places = %d" % GovScreen.HIRE_FIRST, "%s places=%d" % [why, int(cr.get("slots", 0))])
		await shot("crew_hired")
	else:
		print("GOVQA crew already has %d places: HireCrew is checked after Fire all" % int(cr0.slots))
	for st in [["CrewUp", 1, 0], ["CrewUp5", 5, 0], ["CrewDown", -1, 0], ["PayUp", 0, 1], ["PayDown", 0, -1]]:
		var a := UiApi.crew(s)
		var why := press(fnd(pg, String(st[0])))
		if bool(a.get("money", false)) and String(st[0]).begins_with("Pay"):
			# govfix2: after the charter the economy sets the wage; gov_screen hides the meal-pay controls (ctl.visible)
			row("PASS" if why == "hidden" else "FAIL", "crew", String(st[0]), "hidden after the charter: the economy sets the wage",
				"press -> '%s'" % why)
			continue
		await ff(4)
		var b := UiApi.crew(s)
		var ok := why == "" and int(b.slots) == int(a.slots) + int(st[1]) and int(b.pay) == maxi(0, int(a.pay) + int(st[2]))
		check(ok, "crew", String(st[0]), "places %d->%d, pay %d->%d" % [int(a.slots), int(a.slots) + int(st[1]), int(a.pay),
			int(a.pay) + int(st[2])], "%s places=%d pay=%d" % [why, int(b.slots), int(b.pay)])
		crew_text_check("crew", String(st[0]))
	# volunteers come in over a few game minutes
	await ff(6 * HOUR)
	var cr1 := crew_text_check("crew", "after 6 h")
	await shot("crew_staffed")
	var cost := txt(pg, "CrewCost")
	if chartered:
		var pj: Array = _snap().get("gov", {}).get("pub_jobs", [])
		var crate := false
		for r in pj:
			if main.econ_screen.source.building_kind(int(r[0])) == "crate":
				crate = true
		# crewwage + v021-govfix C2: the money line is the economy's public wage bill, word for word (was a KNOWN row)
		var cm := UiApi.crew(s)
		var want := GovScreen.crew_money_text(int(cm.hired), cm.get("cls", []), cm.fmt) if cm.has("fmt") else "<no fmt>"
		check(cost == want and not cost.contains("public food"), "crew", "CrewCost",
			"after the charter = crew_money_text from the sim, no 'public food' (was KNOWN crew_cost_after_charter)",
			"'%s' want '%s' camp-crew row on payroll=%s" % [_short(cost), _short(want), str(crate)])
	else:
		var food := 0
		for r in Defs.FOOD_EAT_ORDER:
			food += Contract.colony(s).cit.public_stock(r)
		check(cost.contains("%d x %d" % [int(cr1.hired), int(cr1.pay)]), "crew", "CrewCost",
			"cost line = hired x pay from the sim", "'%s' (sim %d x %d, food %d)" % [cost, int(cr1.hired), int(cr1.pay), food])
		# the meals really move at sunrise
		var f0 := food
		await ff(Defs.DAY_TICKS)
		var f1 := 0
		for r in Defs.FOOD_EAT_ORDER:
			f1 += Contract.colony(s).cit.public_stock(r)
		row("PASS" if int(cr1.hired) == 0 or f1 != f0 else "UNCLEAR", "crew", "pay at sunrise",
			"public food changes when %d crew are paid %d meals" % [int(cr1.hired), int(cr1.pay)], "food %d -> %d" % [f0, f1])
	crew_hint_check("crew", "after 6 h")
	await t_roster()
	await t_pub_staff()
	# Fire all (C3): places 0 now, the footer says so, and the crew at 0 by the next sunrise
	var a0 := UiApi.crew(s)
	var fa_n := GovScreen.crew_fire_all_n(a0)
	var why := press(fnd(pg, "CrewFireAll"))
	await ff(4)
	if fa_n > 0:
		var a1 := UiApi.crew(s)
		var ft := txt(pg, "CrewFireAll")
		check(why == "" and int(a1.slots) == int(a0.slots) and ft == FireConfirm.ask(fa_n, true), "crew",
			"Fire all (once)", "nothing sent (places %d), button '%s' (hired %d in the sim)" % [int(a0.slots),
			FireConfirm.ask(fa_n, true), fa_n], "%s places=%d button '%s'" % [why, int(a1.slots), ft], await shot("crew_fire_all_ask"))
		why = press_again(fnd(pg, "CrewFireAll"))
		await ff(4)
		check(txt(pg, "CrewFireAll") == "Fire all", "crew", "Fire all (again)", "button back to 'Fire all'",
			"'%s'" % txt(pg, "CrewFireAll"))
	var a := UiApi.crew(s)
	var foot := txt(g.panel, "Status")
	# govfix2: the footer follows the sim on every refresh (gov_screen.gd:279), so read it from the sim after the press
	var wantf := GovScreen.crew_line(int(a.slots), int(a.hired), int(a.pay), int(a.get("places", -1)), bool(a.get("money", false)))
	check(why == "" and int(a.slots) == 0, "crew", "Fire all", "places = 0", "%s places=%d hired=%d" % [why, int(a.slots),
		int(a.hired)])
	check(foot == wantf, "crew", "Fire all (footer)", "Status = '%s'" % _short(wantf), "'%s'" % _short(foot),
		await shot("crew_fire_all"))
	await ff(Defs.DAY_TICKS)
	var b := crew_text_check("crew", "Fire all")
	# govfix2: after Fire all the crew's own places are 0, but public building jobs still count as places, so the
	# crew is trimmed to those (not to 0) by the next sunrise (was KNOWN fire_all_trim)
	var bplaces := maxi(int(b.get("places", 0)), int(b.slots))
	var bad := int(b.hired) > bplaces
	check(not bad, "crew", "Fire all + 1 day", "hired <= places (incl. public building jobs) by the next sunrise",
		"hired=%d places=%d (crew slots %d)" % [int(b.hired), bplaces, int(b.slots)])
	await shot("crew_fired")
	if not chartered:
		await crew_add_refused(pg)
	# leave a crew for the other tabs and world B; govfix2: Fire all set places to 0, so the Hire button shows now and
	# is proven here when the world started with a crew (it skipped above)
	var hc0 := UiApi.crew(s)
	var whire := press(fnd(pg, "HireCrew"))
	await ff(4)
	var hc := UiApi.crew(s)
	if int(cr0.get("slots", 0)) != 0 and int(hc0.hired) > 0:
		# crewwage item 9: Hire stays hidden while anyone is still on the crew (here: public building staff, who
		# keep their posts after Fire all); the crew comes back through Places + instead
		check(whire == "hidden", "crew", "Hire a works crew (after Fire all, %d still on the crew)" % int(hc0.hired),
			"hidden while anyone is on the crew; Places + adds places", "%s hired=%d" % [whire, int(hc0.hired)])
		var s0 := int(hc.slots)
		var wup := press(fnd(pg, "CrewUp5"))
		await ff(4)
		hc = UiApi.crew(s)
		check(wup == "" and int(hc.slots) == s0 + 5, "crew", "Places +5 (after Fire all)", "places %d -> %d" % [s0, s0 + 5],
			"%s places=%d" % [wup, int(hc.slots)], await shot("crew_rehired"))
	elif int(cr0.get("slots", 0)) != 0:
		check(whire == "" and int(hc.slots) == GovScreen.HIRE_FIRST, "crew", "Hire a works crew of %d (after Fire all)" %
			GovScreen.HIRE_FIRST, "places = %d" % GovScreen.HIRE_FIRST, "%s places=%d" % [whire, int(hc.get("slots", 0))],
			await shot("crew_rehired"))

## F1 / C2: the hint under the crew = the sim's numbers through the page's own wording, in red only when it warns.
func crew_hint_check(where: String, control: String) -> void:
	var pg = gov().pages.crew
	var cr := UiApi.crew(s)
	var hl = fnd(pg, "CrewHint")
	if hl == null:
		row("FAIL", where, "CrewHint", "the crew hint label", "missing")
		return
	var col: Color = hl.get_theme_color(&"font_color")
	var red: bool = col == GovScreen.WARN
	var got := String(hl.text)
	if bool(cr.get("money", false)):
		if not cr.has("fmt"):
			row("SKIP", where, "CrewHint (C2)", "money note", "the economy is not running yet")
			return
		var short := GovScreen.crew_money_short(int(cr.treasury), int(cr.get("bill", 0)))
		var head := GovScreen.crew_money_note(int(cr.posts), int(cr.heads), cr.fmt.call(int(cr.treasury)), int(cr.leaving),
			HostColony.ECON_SCALE)
		check(got.begins_with(head) and red == short, where, "CrewHint (C2) " + control,
			"money note = sim (treasury, posts); red only when short (short=%s)" % str(short),
			"'%s' red=%s want head '%s'" % [_short(got), str(red), _short(head)])
		return
	var food: int = GovScreen._public_food(s)
	var want := GovScreen.crew_hint_text(int(cr.slots), int(cr.hired), UiApi.public_sites(s).size(),
		int(cr.hired) * int(cr.pay), food, int(cr.pay))
	check(got == want and (want == "" or red) and hl.visible == (want != ""), where, "CrewHint (F1) " + control,
		"= crew_hint_text from the sim ('%s'), red when shown" % _short(want),
		"'%s' red=%s visible=%s (food %d)" % [_short(got), str(red), str(hl.visible), food])

## C3: the public buildings' staff rows: - / + / Fire staff -> Restart, and Fire all buildings, against the sim.
func t_pub_staff() -> void:
	var g = gov()
	var pg = g.pages.crew
	var rows := UiApi.pub_staff(s)
	if rows.is_empty():
		row("SKIP", "crew", "Pub staff rows", "a running public building", "no running public building in this world (PubHead %s)" %
			("shown" if fnd(pg, "PubHead") != null and fnd(pg, "PubHead").is_visible_in_tree() else "hidden"))
		return
	# simp-b item 8: the Fire asks only show when someone works there; give the crew up to half a day to walk in
	# (staff 0 in both worlds at this point otherwise, and the ask rows never ran). Pick a staffed building if any.
	# the crew leaves a research hut empty until a project is chosen (pub_staff_why); setup picks one, like civics above
	var c = s.colony
	# (any tree: the test town has the base NODES researched, so look in the jobs and transport trees too)
	var open_ids := 0
	if GovScreen.pub_fire_all_n(rows) == 0 and c.tech.current == "":
		for n in c.tech.NODES + c.tech.JOBS_NODES + c.tech.TRANSPORT_NODES:
			if c.tech.available(String(n.id)):
				open_ids += 1
				if c.tech.current == "":
					c.tech.set_current(String(n.id))
	var waited := 0
	while GovScreen.pub_fire_all_n(rows) == 0 and waited < Defs.DAY_TICKS / 2:
		await ff(Defs.DAY_TICKS / 40)
		waited += Defs.DAY_TICKS / 40
		rows = UiApi.pub_staff(s)
	var r0: Dictionary = rows[0]
	for r in rows:
		if int(r.staff) > 0 and int(r.want) > 0:
			r0 = r
			break
	if GovScreen.pub_fire_all_n(rows) == 0:
		row("UNCLEAR", "crew", "PubFire asks", "a staffed public building (the two-step Fire ask)",
			"nobody arrived in %d ticks (research '%s', %d open, %d done, why '%s'): the (once) rows are skipped" % [
			waited, c.tech.current, open_ids, c.tech.done.size(), _short(String(r0.get("why", "")))])
	var bid := int(r0.id)
	var cap := int(r0.cap)
	var nm := String(r0.name)
	var shown: Array = []
	for r in rows:
		var t := txt(pg, "PubStaff_%d" % int(r.id))
		if t != GovScreen.pub_staff_text(int(r.staff), int(r.want), int(r.cap)):
			shown.append("#%d '%s'" % [int(r.id), _short(t)])
	check(shown.is_empty(), "crew", "PubStaff_*", "each row's staff text = the sim (%d rows)" % rows.size(),
		"all match" if shown.is_empty() else ", ".join(shown))
	# Fire staff -> want 0, button says Restart, footer = pub_staff_line
	for stp in [["PubFire_%d" % bid, 0, "Restart"], ["PubFire_%d" % bid, cap, "Fire staff"]]:
		var n0 := _pub_staff_n(bid)
		var why := press(fnd(pg, String(stp[0])))
		await ff(4)
		if int(stp[1]) == 0 and n0 > 0:          # simp-b item 8: firing asks first; nothing sent until the 2nd press
			var bt0 := txt(pg, String(stp[0]))
			check(why == "" and _pub_want(bid) > 0 and bt0 == FireConfirm.ask(n0, false), "crew", "%s (once)" % stp[0],
				"nothing sent, button '%s' (staff %d in the sim)" % [FireConfirm.ask(n0, false), n0],
				"%s want=%d button '%s'" % [why, _pub_want(bid), bt0], await shot("pub_fire_ask"))
			why = press_again(fnd(pg, String(stp[0])))
			await ff(4)
		var w := _pub_want(bid)
		var bt := txt(pg, String(stp[0]))
		var foot := txt(g.panel, "Status")
		var wf := GovScreen.pub_staff_line(nm, bid, int(stp[1]), cap)
		check(why == "" and w == int(stp[1]) and bt == String(stp[2]) and foot == wf, "crew", "%s (%s)" % [stp[0],
			"fire" if int(stp[1]) == 0 else "restart"], "sim want %d, button '%s', Status '%s'" % [int(stp[1]), stp[2],
			_short(wf)], "%s want=%d button '%s' Status '%s'" % [why, w, bt, _short(foot)],
			await shot("pub_fire" if int(stp[1]) == 0 else "pub_restart"))
	# - then + (back to the cap)
	for stp in [["PubDown_%d" % bid, cap - 1], ["PubUp_%d" % bid, cap]]:
		if cap <= 0:
			break
		var why := press(fnd(pg, String(stp[0])))
		await ff(4)
		var w := _pub_want(bid)
		var foot := txt(g.panel, "Status")
		var wf := GovScreen.pub_staff_line(nm, bid, int(stp[1]), cap)
		check(why == "" and w == int(stp[1]) and foot == wf, "crew", String(stp[0]), "sim want %d, Status '%s'" % [
			int(stp[1]), _short(wf)], "%s want=%d Status '%s'" % [why, w, _short(foot)])
	# Fire all buildings: every want 0, footer = pub_fire_all_line; then restart them for the other rows
	var live := 0
	for r in UiApi.pub_staff(s):
		if int(r.want) > 0:
			live += 1
	var pa_n := GovScreen.pub_fire_all_n(UiApi.pub_staff(s))
	var why := press(fnd(pg, "PubFireAll"))
	await ff(4)
	if pa_n > 0:                                 # simp-b item 8: once = the ask (staff of every running building)
		var on1 := 0
		for r in UiApi.pub_staff(s):
			on1 += 1 if int(r.want) > 0 else 0
		var pt := txt(pg, "PubFireAll")
		check(why == "" and on1 == live and pt == FireConfirm.ask(pa_n, true), "crew", "PubFireAll (once)",
			"nothing sent (%d running), button '%s'" % [live, FireConfirm.ask(pa_n, true)],
			"%s running=%d button '%s'" % [why, on1, pt], await shot("pub_fire_all_ask"))
		why = press_again(fnd(pg, "PubFireAll"))
		await ff(4)
	var left: Array = []
	for r in UiApi.pub_staff(s):
		if int(r.want) > 0:
			left.append(int(r.id))
	var foot := txt(g.panel, "Status")
	var wf := GovScreen.pub_fire_all_line(live)
	var fa = fnd(pg, "PubFireAll")
	check(why == "" and left.is_empty() and foot == wf and fa != null and fa.disabled, "crew", "PubFireAll",
		"every building's want 0, Status '%s', button greys out" % _short(wf),
		"%s still staffed %s, Status '%s', disabled=%s" % [why, str(left), _short(foot), str(fa.disabled if fa != null else "?")],
		await shot("pub_fire_all"))
	for r in UiApi.pub_staff(s):
		press(fnd(pg, "PubFire_%d" % int(r.id)))
	await ff(4)

## The staff at public building bid now (the Fire staff ask's count), from the rows the page reads.
func _pub_staff_n(bid: int) -> int:
	for r in UiApi.pub_staff(s):
		if int(r.id) == bid:
			return int(r.staff)
	return 0

func _pub_want(bid: int) -> int:
	for r in UiApi.pub_staff(s):
		if int(r.id) == bid:
			return int(r.want)
	return -1

## simp-b item 3 (govqa row, Owen 12-11 "press the REAL controls"): Add crew on a building's works crew page at pay 0
## (the real Pay -), then back up with Pay +. World A only (after the charter the economy sets the wage and Pay is
## hidden). Lane owen-recs (Owen 12-16 "Add crew always takes any idle adult"): with someone idle it is no longer
## refused: the press toasts JOINS + JOINS_NO_PAY and the sim posts that one grown-up there (on the crew, kept). With
## nobody idle it is greyed and says the sim's own reason (CrewAddWhy == BldgCrew.add_refusal).
func crew_add_refused(pg) -> void:
	var bid := 0
	for r in UiApi.pub_staff(s):
		if int(r.want) > 0:
			bid = int(r.id)
			break
	if bid == 0:
		row("SKIP", "crew add", "CrewAdd", "a public building with jobs", "none")
		return
	var pay0 := int(UiApi.crew(s).pay)
	var n := 0
	while int(UiApi.crew(s).pay) > 0 and n < 20:
		var w := press(fnd(pg, "PayDown"))
		await ff(4)
		n += 1
		if w != "":
			break
	await key(KEY_ESCAPE)                        # the Government window shuts; the building panel opens next
	main.select_building(bid)
	await settle()
	var cp = main.hud_colony.crew
	var ab = fnd(main.hud_colony, "CrewAdd") if cp != null else null
	var why: String = BldgCrew.add_refusal(s, bid)
	if ab == null or not ab.is_visible_in_tree():
		row("FAIL", "crew add", "CrewAdd", "the works crew page of public building %d shows Add crew" % bid, "missing / hidden")
	else:
		var got := txt(main.hud_colony, "CrewAddWhy")
		var pick: Dictionary = BldgCrew.add_pick(s, bid)
		if bool(pick.get("join", false)):
			var col = s.colony
			var aid := int(pick.aid)
			var w0 := int(col.building(bid).workers)
			var n0: int = col.cit.crew_ids().size()
			var pay := int(UiApi.crew(s).pay)
			var want: String = BldgCrew.JOINS + (BldgCrew.JOINS_NO_PAY if pay <= 0 else "")
			check(not ab.disabled and why == "", "crew add", "CrewAdd (idle grown-up)", "enabled at pay %d, no reason" % pay,
				"disabled %s, CrewAddWhy '%s'" % [ab.disabled, _short(got)], await shot("crew_add_idle"))
			toast_clear()
			var pw := press(ab)
			await settle()
			var tt := toast_now()
			var sh: String = await shot("crew_add_joins")
			check(pw == "" and tt == want, "crew add", "CrewAdd (joins, pressed)", "toast '%s'" % _short(want),
				"press -> '%s', toast '%s'" % [pw, _short(tt)], sh)
			await ff(4)
			var ag = col.agent(aid)
			var ok_post: bool = ag != null and int(ag.b) == bid and int(col.building(bid).workers) == w0 + 1 \
				and col.cit.crew_ids().size() == n0 + 1 and col.cit.crew_ids().has(aid) and col.cit_host.pin_of(aid) == bid
			check(ok_post, "crew add", "CrewAdd (joins, sim)", "grown-up %d on the crew, at building %d, kept; workers +1" % [aid, bid],
				"at %d, workers %d -> %d, crew %d -> %d, pinned %d" % [int(ag.b) if ag != null else -1, w0,
				int(col.building(bid).workers), n0, col.cit.crew_ids().size(), col.cit_host.pin_of(aid)], await shot("crew_add_joined"))
		elif int(pick.aid) != 0:
			row("UNCLEAR", "crew add", "CrewAdd", "at pay 0: an idle grown-up joins, or refused with nobody idle",
				"the sim would send free crew member %d (pay %d): enabled %s, reason '%s'" % [int(pick.aid),
				int(UiApi.crew(s).pay), not ab.disabled, _short(got)], await shot("crew_add_free"))
		else:
			var sh: String = await shot("crew_add_refused")
			check(ab.disabled and got == why and ab.tooltip_text == why, "crew add", "CrewAdd (refused, nobody idle)",
				"greyed, CrewAddWhy = the sim's reason '%s'" % _short(why), "disabled %s, CrewAddWhy '%s', tip '%s'" % [
				ab.disabled, _short(got), _short(ab.tooltip_text)], sh)
			var h0: int = UiApi.crew(s).hired
			var pw := press(ab)
			await ff(4)
			check(pw == "disabled" and int(UiApi.crew(s).hired) == h0, "crew add", "CrewAdd (refused, pressed)",
				"nothing happens", "press -> '%s', hired %d -> %d" % [pw, h0, int(UiApi.crew(s).hired)])
		layout("crew add", main.hud_colony.panel, main.hud_colony.panel)
	main.deselect()
	await settle()
	await open_gov()
	await tab("crew")
	pg = gov().pages.crew
	n = 0
	while int(UiApi.crew(s).pay) < pay0 and n < 20:
		press(fnd(pg, "PayUp"))
		await ff(4)
		n += 1
	check(int(UiApi.crew(s).pay) == pay0, "crew add", "PayUp (back)", "pay back to %d" % pay0, "%d" % int(UiApi.crew(s).pay))

## simp-b item 4 (govqa row): the "Your first steps" card after the charter, ticked from the colony's own state as you
## play (GoalCards.first_steps; a ticked step stays ticked). Each row line = [x] when the sim (or the card's memo) says
## done, "> " / [ ] when not, and the text is the step's own.
func first_card(stage: String) -> void:
	if main.econ_screen.is_open():
		await key(KEY_ESCAPE)                    # (open_gov's way out of the Economy window)
		await settle()
	var g = gov()
	if g != null and g.is_open():
		await key(KEY_ESCAPE)
	await settle()
	var gu = main.find_child("GoalCards", false, false)
	if gu == null:
		row("FAIL", "first steps", stage, "the goal cards layer (game/alerts.gd attaches it)", "missing")
		return
	gu.refresh()
	await settle()
	var rows: Array = GoalCards.first_steps(s.colony)
	var pan = gu.find_child("FirstSteps", true, false)
	if rows.is_empty():
		row("UNCLEAR", "first steps", stage, "the card (up to %d economy days after the charter)" % GoalCards.FIRST_DAYS,
			"no steps: day %d" % (int(s.colony.econ.h) / DE.HOURS_PER_DAY), await shot("first_steps_none"))
		return
	if pan == null or not pan.is_visible_in_tree():
		var done_all := true
		for i in rows.size():
			done_all = done_all and gu._first_done.has(i)
		row("PASS" if done_all else "FAIL", "first steps", stage, "the card is up while a step is open",
			"card %s, steps %s" % ["hidden" if pan != null else "missing", str(rows)], await shot("first_steps_gone"))
		return
	var bad: Array = []
	var marks := ""
	# words-1222: one step left (or none) = one small line: only the open step's own text, or "... done"
	var open := range(rows.size()).filter(func(i): return not (bool(rows[i][1]) or gu._first_done.has(i)))
	var line: bool = pan.name == "FirstSteps" and open.size() <= 1
	if line and open.is_empty():
		var ft = pan.find_child("FirstTitle", true, false)
		if ft == null or not String(ft.text).ends_with("done"):
			bad.append("no 'done' line")
	for i in rows.size():
		if line:
			var ol = pan.find_child("First%d" % i, true, false)
			if (ol != null) != open.has(i) or ol != null and not String(ol.text).replace("\n", " ").contains(String(rows[i][0]).get_slice(", ", 0)):
				bad.append("%d one line '%s'" % [i, _short(String(ol.text)) if ol != null else "none"])
			continue
		var l = pan.find_child("First%d" % i, true, false)
		var t: String = String(l.text).replace("\n", " ") if l != null else ""
		var ticked: bool = bool(rows[i][1]) or gu._first_done.has(i)
		var lead := t.begins_with("[x] ")
		marks += "x" if lead else "-"
		if lead != ticked or not t.contains(String(rows[i][0]).substr(0, 18)):
			bad.append("%d '%s' (sim %s)" % [i, _short(t), str(rows[i][1])])
	check(bad.is_empty(), "first steps", stage, "each step ticked as the sim says, its own text", "ticks %s %s" % [marks,
		"; ".join(PackedStringArray(bad))], await shot("first_steps"))
	# All ticked: the card shows first_done_s, then frees itself (goal_cards._first_rows); the shot can outlast it.
	if is_instance_valid(pan) and pan.is_inside_tree():
		layout("first steps " + stage, pan, pan)

func t_roster() -> void:
	var g = gov()
	var pg = g.pages.crew
	var rows := UiApi.crew_rows(s)
	if rows.is_empty():
		row("SKIP", "crew", "Who works where", "Go / Move rows", "no crew member hired yet")
		return
	var aid := int(rows[0].aid)
	var where := txt(pg, "CrewWhere_%d" % aid)
	var want := String(rows[0].text)
	check(where == want, "crew", "CrewWhere_%d" % aid, "the row says where they work (= sim where_text)",
		"'%s' want '%s' (rows %d, roster head '%s')" % [where, want, rows.size(), txt(pg, "RosterHead")])
	# Move -> picker -> Back to auto
	var why := press(fnd(pg, "CrewMove_%d" % aid))
	await settle()
	var po: bool = g.picker_open()
	var sh: String = await shot("crew_move_picker")
	check(why == "" and po, "crew", "Move", "opens the picker", "%s picker_open=%s now='%s'" % [why, str(po),
		txt(g.picker, "PickerNow")], sh)
	if po:
		layout("crew picker", g.picker, fnd(g.picker, "PickerPanel"))
		var pick = null
		# govfix2: a post the sim would refuse (v0.2.1 jobs: not qualified) is greyed out with the sim's own reason
		var po_rows: Dictionary = {}
		for ob in UiApi.post_options(s, aid).buildings:
			po_rows[int(ob.id)] = ob
		for ch in g.picker_box.get_children():
			if not (ch is Button and String(ch.name).begins_with("PickB_")):
				continue
			var ob = po_rows.get(int(String(ch.name).substr(6)), null)
			if ob != null and not bool(ob.get("ok", true)):
				check(ch.disabled and ch.tooltip_text == String(ob.why) and ch.tooltip_text != "", "crew picker",
					String(ch.name) + " (not qualified)", "greyed out, the tooltip = the sim's refusal",
					"disabled=%s tip '%s' sim '%s'" % [str(ch.disabled), _short(ch.tooltip_text), _short(String(ob.why))])
			if pick == null and not ch.disabled:
				pick = ch
		if pick == null:
			row("SKIP", "crew", "PickB_<bldg>", "sends them to a public building",
				"every public post is full or needs a qualification this person lacks")
		if pick != null:
			var bid := int(String(pick.name).substr(6))
			var ev0: int = s.events.size()
			press(pick)
			await ff(8)
			var said := ""
			for i in range(ev0, s.events.size()):
				said = String(s.events[i])
			var toast_now := String(main.hud._toast) if main.hud.toast_box.visible else ""
			var now := txt(pg, "CrewWhere_%d" % aid)
			var got := -1
			var gt := ""
			for r in UiApi.crew_rows(s):
				if int(r.aid) == aid:
					got = int(r.b)
					gt = String(r.text)
			# govfix2: a refused post (e.g. v0.2.1 jobs: not qualified, host_colony.cit_set_post) passes only when the
			# refusal is on screen in the toast; the posted path is proven where the person qualifies
			# main._update_hud moves sim.events into the toast and clears them, so `said` is often '' by now: the
			# toast itself is the sim's refusal (the only thing that toasts during a crew pick)
			var refused_shown := got != bid and toast_now != "" and (said == "" or toast_now == said) and now == gt
			row("PASS" if (got == bid and now == gt) or refused_shown else "FAIL", "crew", String(pick.name),
				"sends them to building #%d (row text = sim), or the toast says why not" % bid,
				"sim b=%d '%s', row '%s', sim said '%s', toast '%s'" % [got, gt, now, _short(said), _short(toast_now)],
				await shot("crew_post_pick"))
			press(fnd(pg, "CrewMove_%d" % aid))
			await settle()
		var why2 := press(fnd(g.picker, "PickAuto"))
		await ff(8)
		check(why2 == "" and not g.picker_open(), "crew", "Back to auto", "closes the picker, back to own choice",
			"%s picker_open=%s where '%s'" % [why2, str(g.picker_open()), txt(pg, "CrewWhere_%d" % aid)])
	# Go: closes Government, enters Command mode on their workplace
	var why3 := press(fnd(pg, "CrewGo_%d" % aid))
	await settle()
	var cmd_on: bool = main.command != null and main.command.is_active()
	var sh2: String = await shot("crew_go")
	check(why3 == "" and not g.is_open(), "crew", "Go", "closes Government, centres Command mode on them",
		"%s gov_open=%s command=%s" % [why3, str(g.is_open()), str(cmd_on)], sh2)
	# back to where we were
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await open_gov()
	await tab("crew")

func t_priorities() -> void:
	var g = gov()
	var bl := UiApi.public_buildings(s)
	var btns: Array = []
	for ch in g.prio_box.find_children("*", "Button", true, false):
		btns.append(ch)
	if bl.is_empty() or btns.is_empty():
		row("SKIP", "priorities", "Low/Normal/High", "a priority row", "%d public buildings, %d buttons, note '%s'" % [bl.size(),
			btns.size(), _note_text(g.prio_box)])
		return
	var d: Dictionary = bl[0]
	var id := int(d.id)
	for v in [2, 0, 1]:
		var b = btns[v]
		var why := press(b)
		await ff(4)
		var now := -1
		for e in UiApi.public_buildings(s):
			if int(e.id) == id:
				now = int(e.prio)
		await settle()                            # the row is rebuilt on the next poll; read the lit state from the new buttons
		btns.clear()
		for ch in g.prio_box.find_children("*", "Button", true, false):
			btns.append(ch)
		var lit: bool = btns.size() > v and is_instance_valid(btns[v]) and btns[v].button_pressed
		check(why == "" and now == v and lit, "priorities", ["Low", "Normal", "High"][v], "building #%d priority = %d, button lit" % [id,
			v], "%s prio=%d lit=%s" % [why, now, str(lit)])
		btns.clear()
		for ch in g.prio_box.find_children("*", "Button", true, false):
			btns.append(ch)
	await shot("prio_after")

func _note_text(box: Node) -> String:
	var t: Array = []
	for l in box.find_children("*", "Label", true, false):
		t.append(_short(l.text))
	return " / ".join(t.slice(0, 3))

func t_petitions() -> void:
	var g = gov()
	var pg = g.pages.petitions
	var chartered: bool = Charter.chartered(s.colony)
	if chartered:
		# lane v021-govfix: the sim refuses petitions after the charter; the page says so and offers no Grant / Decline
		var gn: int = pg.find_children("PetGrant_*", "Button", true, false).size() + \
			pg.find_children("PetDecline_*", "Button", true, false).size()
		var nt := txt(pg, "PetitionsNote")
		check(nt == GovScreen.PET_CHARTER and gn == 0, "petitions", "PetitionsNote",
			"post-charter: note = '%s', no Grant / Decline buttons" % _short(GovScreen.PET_CHARTER),
			"'%s', %d answer buttons" % [_short(nt), gn], await shot("petitions_charter"))
		return
	# Hook 3 (lane v021-govfix): two families ask for a depot (as tests/test_citizens_laws.gd does), so Grant and
	# Decline have a real petition to answer. Seeded only when the town has none open.
	var hh = s.colony.cit.hh
	if pg.find_children("PetGrant_*", "Button", true, false).is_empty():
		var n := 0
		for hid in hh.ids():
			if n >= 2:
				break
			if String(hh.petition[hid]) == "":
				hh.petition[hid] = Gov.PET_DEPOT
				hh.pet_granted[hid] = 0
				hh.approval[hid] = 50
				n += 1
		print("GOVQA seed %d depot petitions" % n)
		await settle()
	var ps := UiApi.petitions(s)
	check(txt(pg, "Approval").contains(str(UiApi.approval(s))), "petitions", "Approval", "label = sim approval %d" %
		UiApi.approval(s), "'%s'" % txt(pg, "Approval"))
	var grants: Array = pg.find_children("PetGrant_*", "Button", true, false)
	var declines: Array = pg.find_children("PetDecline_*", "Button", true, false)
	if grants.is_empty() and declines.is_empty():
		row("SKIP", "petitions", "Grant/Decline", "an open petition", "%d petitions in the sim, none answerable: '%s'" % [
			ps.size(), _short(txt(pg, "PetitionsNote"))])
		return
	# govfix2: keep button NAMES, not nodes: the first answer rebuilds the rows and frees the old buttons
	var acts: Array = []
	if not grants.is_empty():
		acts.append(["grant", String(grants[0].name)])
	if not declines.is_empty() and (grants.is_empty() or String(declines.back().name).get_slice("_", 1) !=
			String(grants[0].name).get_slice("_", 1)):
		acts.append(["decline", String(declines.back().name)])
	for a in acts:
		var bn := String(a[1])
		var hid := int(bn.get_slice("_", 1))
		var btn = fnd(pg, bn)
		if btn == null:
			row("SKIP", "petitions", bn, "family %d's petition answerable" % hid, "the row went after the first answer")
			continue
		var before := _pet(hid)
		var why := press(btn)
		await ff(4)
		var after := _pet(hid)
		var st := txt(pg, "PetState_%d" % hid)
		row("PASS" if why == "" and str(before) != str(after) else ("NOEFFECT" if why == "" else "FAIL"), "petitions",
			bn, "family %d's petition answered %s in the sim; row shows it" % [hid, a[0]],
			"%s sim %s -> %s, row '%s'" % [why, _short(str(before)), _short(str(after)), st])
	await shot("petitions_after")

## UiApi.petitions rows are [crest, text, hid, granted] arrays (lane v021-govfix: was read as a dict, so never found).
func _pet(hid: int) -> Array:
	for p in UiApi.petitions(s):
		if int(p[2]) == hid:
			return p
	return []

func t_bounties() -> void:
	var g = gov()
	var pg = g.pages.bounties
	if not UiApi.bounties_on(s):
		row("SKIP", "bounties", "Post bounty", "bounties", "bounties off in this world: '%s'" % _short(txt(pg, "BountyWhy")))
		return
	if charter_locked("bounty"):
		# G2: after the charter the whole form is greyed out and the page says where buying went
		var live: Array = []
		for b in g.bounty_form:
			if not b.disabled or String(b.tooltip_text) != GovScreen.BOUNTY_CHARTER:
				live.append(String(b.name))
		var pb = g.bounty_post
		var how := txt(pg, "BountyHow")
		check(live.is_empty() and pb.disabled and String(pb.tooltip_text) == GovScreen.BOUNTY_CHARTER and
				how == GovScreen.BOUNTY_CHARTER and txt(pg, "BountyWhy") == GovScreen.BOUNTY_CHARTER_SHORT,
			"bounties", "Bounty form (G2)", "post-charter: form + Post disabled, hover and note = '%s'" % _short(GovScreen.BOUNTY_CHARTER),
			"live %s, post disabled=%s, how '%s', why '%s'" % [str(live), str(pb.disabled), _short(how), _short(txt(pg, "BountyWhy"))])
	else:
		press(fnd(pg, "BountyRes_%d" % Defs.Res.LOGS))
		await settle()
		await _bounty_steps(g, pg)
		# F2: the line under the form = the sim's public food against this bounty's cost; red only when food < cost
		var food: int = GovScreen._public_food(s)
		var most: int = int(UiApi.dc("BOUNTY_MAX", 3))
		var want := GovScreen.bounty_block(true, false, UiApi.bounty_rows(s).size(), most, food)
		var red := want != ""
		if want == "":
			var cl := GovScreen.bounty_cost_line(int(g.bounty_units) / GovScreen.BOUNTY_UNITS_STEP * int(g.bounty_reward), food)
			want = String(cl[0])
			red = bool(cl[1])
		var bw = fnd(pg, "BountyWhy")
		var col: Color = bw.get_theme_color(&"font_color") if bw != null else Color.BLACK
		check(txt(pg, "BountyWhy") == want and (col == GovScreen.WARN) == red, "bounties", "BountyWhy (F2)",
			"= sim: '%s' (%s)" % [_short(want), "red" if red else "muted"],
			"'%s' colour %s, public food %d" % [_short(txt(pg, "BountyWhy")), col.to_html(false), food])
	var n0 := UiApi.bounty_rows(s).size()
	if charter_locked("bounty"):
		toast_clear()
		var whyp := press(g.bounty_post)
		await ff(4)
		var tst := toast_now()
		await settle()
		refused_rows("bounties", "Post bounty" if whyp == "" else "Post bounty (" + whyp + ")", "bounty",
			UiApi.bounty_rows(s).size() == n0, tst, pg, g.bounty_post, await shot("bounty_refused"))
		return
	await _bounty_post_cancel(g, pg, n0)

func _bounty_steps(_g, pg) -> void:
	for st in [["BountyUnitsUp", "BountyUnits", GovScreen.BOUNTY_UNITS_STEP], ["BountyUnitsDown", "BountyUnits",
			-GovScreen.BOUNTY_UNITS_STEP], ["BountyRewardUp", "BountyReward", 1], ["BountyRewardDown", "BountyReward", -1]]:
		var before := txt(pg, String(st[1]))
		var why := press(fnd(pg, String(st[0])))
		await settle()
		var after := txt(pg, String(st[1]))
		check(why == "" and before != after, "bounties", String(st[0]), "%s changes by %d" % [st[1], st[2]],
			"%s '%s' -> '%s'" % [why, before, after])

func _bounty_post_cancel(g, pg, n0: int) -> void:
	var why := press(g.bounty_post)
	await ff(4)
	var rows := UiApi.bounty_rows(s)
	var head := txt(pg, "BountyHead")
	check(why == "" and rows.size() == n0 + 1 and fnd(pg, "BountyCancel_%d" % int(rows.back().get("id", -1))) != null,
		"bounties", "Post bounty", "one more bounty in the sim (%d -> %d) and its row with Cancel" % [n0, n0 + 1],
		"%s sim %d, head '%s', why '%s'" % [why, rows.size(), head, _short(txt(pg, "BountyWhy"))])
	await shot("bounty_posted")
	if rows.size() > n0:
		var id := int(rows.back().get("id", -1))
		var why2 := press(fnd(pg, "BountyCancel_%d" % id))
		await ff(4)
		check(why2 == "" and UiApi.bounty_rows(s).size() == n0 and fnd(pg, "Bounty_%d" % id) == null, "bounties",
			"Cancel", "bounty #%d gone from the sim and the list" % id, "%s sim %d rows" % [why2, UiApi.bounty_rows(s).size()])

func t_stock() -> void:
	var g = gov()
	var rows := UiApi.stock_rows(s)
	var labels: Array = []
	for l in g.stock_box.find_children("*", "Label", true, false):
		labels.append(String(l.text))
	var all := " ".join(labels)
	var miss: Array = []
	for r in rows:
		for col in [1, 2, 3]:                     # public, families, total: as the page formats them (EUI.num, "9,100")
			var n: String = EUI.num(int(r[col]))
			if not all.contains(n):
				miss.append("res%d col%d=%s" % [int(r[0]), col, n])
	check(miss.is_empty(), "stock", "rows", "every public stock number shown (%d rows)" % rows.size(),
		"missing: %s; shortage '%s'" % [", ".join(miss), _short(txt(g.pages.stock, "Shortage"))] if not miss.is_empty() else
		"%d rows shown" % rows.size())

func t_economy(chartered: bool) -> void:
	var g = gov()
	var pg = g.pages.economy
	var vis: bool = g.econ_open_button.is_visible_in_tree() and not g.econ_open_button.disabled
	if not chartered:
		check(not vis and txt(pg, "EconNote") != "", "economy", "OpenEcon", "no Economy window before the charter; the note says why",
			"button usable=%s note '%s'" % [str(vis), _short(txt(pg, "EconNote"))])
		return
	var why := press(g.econ_open_button)
	await settle()
	var open: bool = main.econ_screen.is_open()
	check(why == "" and open, "economy", "Open the Economy window", "opens the Economy window", "%s econ open=%s" % [why,
		str(open)], await shot("econ_from_gov"))

# --- Charter (Town Hall panel) ------------------------------------------------------------------------------------

func sign_charter() -> void:
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	if hid == 0:
		row("FAIL", "charter", "Town Hall", "a finished Town Hall", "none")
		return
	main.select_building(hid)
	await settle()
	var hc = main.hud_colony
	var why := press(fnd(hc, "SignCharter"))
	await settle()
	var sh: String = await shot("charter_confirm")
	var why2 := press(fnd(hc, "ConfirmCharter"))
	await ff(Defs.DAY_TICKS)
	var ok: bool = Charter.chartered(c)
	check(why == "" and why2 == "" and ok, "charter", "Sign + Confirm", "the town is chartered", "%s/%s chartered=%s" % [why,
		why2, str(ok)], sh)
	main.deselect()                               # no Esc here: with nothing open, Esc opens the pause menu (run 2)
	await settle()
	var snap := _snap()
	var gv: Dictionary = snap.get("gov", {})
	var pw: Array = gv.get("pub_wage", [])
	check(not snap.is_empty() and pw.size() > 0, "charter", "money economy", "public wages in money after the charter",
		"pub_wage=%s pub_jobs rows=%d treasury=%s" % [str(pw), (gv.get("pub_jobs", []) as Array).size(),
		str((snap.get("ind", {}) as Dictionary).get("treasury", "?"))], await shot("chartered"))

# --- Economy window -----------------------------------------------------------------------------------------------

func _snap() -> Dictionary:
	return main.econ_screen.source.snapshot() if main.econ_screen != null and main.econ_screen.source != null else {}

func econ_page(id: String) -> void:
	var es = main.econ_screen
	var why := press(es.tab_buttons.get(id))
	await settle()
	if why != "" or es.current != id:
		row("FAIL", id, "Tab " + id, "page shows", "%s current=%s" % [why, str(es.current)])

func econ_pass() -> void:
	var es = main.econ_screen
	var g = gov()
	if not es.is_open():
		await open_gov()
		await tab("economy")
		press(g.econ_open_button)
		await settle()
	if not es.is_open():
		row("FAIL", "econ", "open", "Economy window open", "not open")
		return
	for p in es.PAGES:
		var id := String(p[0])
		var before := String(es._status_text)
		# v021-simp-econ: Exchange / Businesses / Officials tabs show only once they hold something. Setup, not a
		# bypass: list a stock first (hook 5, the same seed e_exchange used), then a tab still hidden must be empty.
		if id == "exchange" and not es.tab_shown(id):
			print("GOVQA exchange %s" % _seed_listing())
			await ff(4)
		if not es.tab_shown(id):
			var has: bool = EUI.tab_has_content(_snap(), id) and es.source.layer_running(id)
			check(not has, "econ " + id, "Tab " + id, "hidden only while the page has nothing in it",
				"hidden, content=%s" % str(has), await shot("econ_hidden_" + id))
			if id == "freight" and es.source.layer_running(id) and bool(_snap().get("chartered", false)):
				# lane simp-a: an empty Freight market hides its tab; the Overview advisor says when it opens. Its
				# controls (cap, cover) are still checked on the page itself, opened by code, so no check is lost.
				var ov = es.pages.overview
				var adv := "\n".join(ov.advisor_hints(ov.snap)) if ov.has_method("advisor_hints") else ""
				check(adv.contains(EUI.FREIGHT_LATER), "econ freight", "Advisor", "says when the hidden Freight tab opens",
					"advisor '%s'" % _short(adv))
				es.show_page(id)
				await settle()
				await e_freight()
			continue
		await econ_page(id)
		# G9: a page's message never stays on the next page
		if before != "" and id != String(es.PAGES[0][0]):
			check(String(es._status_text) == "", "econ " + id, "Status (G9)", "the last page's message is cleared on the switch",
				"'%s' -> '%s' (label '%s')" % [_short(before), _short(es._status_text), _short(txt(es.panel, "Status"))])
		await shot("econ_" + id)
		layout("econ " + id, es.pages[id], es.panel)
		if not es.source.layer_running(id):
			row("SKIP", "econ " + id, "page", "data", "layer not running on this build (idle text shown)")
			continue
		match id:
			"overview": await e_overview()
			"levers": await e_levers()
			"contracts": await e_contracts()
			"business": await e_business()
			"exchange": await e_exchange()
			"officials": await e_officials()
			"news": await e_news()
			"freight": await e_freight()
	# extra pages any other lane added
	var known_ids := ["overview", "levers", "contracts", "business", "exchange", "officials", "news", "freight"]
	for p in es.PAGES:
		if not known_ids.has(String(p[0])):
			row("UNCLEAR", "econ " + String(p[0]), "page", "covered", "new page not in this harness: shot + layout only")
	await e_state_firm()                 # lane v021-statefirm (before borrowing drains the treasury Nationalise pays from)
	await e_cross_budget()
	await e_borrowing()

func e_overview() -> void:
	var pgo = main.econ_screen.pages.overview
	var snap := _snap()
	var ind: Dictionary = snap.get("ind", {})
	for pl in pgo.PLAQUES:
		var k := String(pl[0])
		var p: Dictionary = pgo.plaques.get(k, {})
		if p.is_empty():
			row("FAIL", "econ overview", k, "a tile", "missing")
			continue
		var shown := String(p.val.text)
		var raw := int(ind.get(String(pl[2]), 0))
		var want := ""
		match k:
			"treasury", "debt": want = EUI.money_short(snap, raw)
			"gdp":   # lane fs-econ-4: the sim's gdp_y once a whole economy year closed, else "Not yet" (no 4-day x 3)
				var gdays := int((snap.get("stats", {}) as Dictionary).get("days", 0))
				want = EUI.money_short(snap, raw) if gdays >= DE.YEAR_DAYS else pgo.GDP_WAIT_SHORT
				var gtip := String((p.pc as Control).tooltip_text)
				check(gtip.contains(pgo.GDP_WAIT) == (gdays < DE.YEAR_DAYS) and (gdays < DE.YEAR_DAYS or gtip.contains(EUI.money(snap, raw))),
					"econ overview", "GDP hover", "day %d: %s" % [gdays, "says not enough data" if gdays < DE.YEAR_DAYS else "names the sim's GDP"],
					"'%s'" % _short(gtip))
			"unemp", "infl", "rate": want = EUI.pct(raw if k != "rate" else int((snap.get("bank", {}) as Dictionary).get("rate_bp", raw)))
			"pop": want = EUI.num(EUI.people_count(main.econ_screen.source.sim))   # simp-a 6: the top bar's count
			"wage": want = EUI.money(snap, pgo.avg_wage(snap))
		check(shown == want, "econ overview", String(pl[1]), "tile = %s (%s)" % ["the top bar's people" if k == "pop" else
			"sim " + String(pl[2]), want], "'%s' sub '%s' chg '%s'" % [shown, String(p.sub.text), String(p.chg.text)])
		if k == "pop":
			# simp-a 6: the top bar's line shows the same number; the economy's citizens (sim pop) are in the hover
			var bar := String(main.hud_colony.res_label.text)
			var tip := String((p.pc as Control).tooltip_text)
			# the bar reads "People 20 (...)" before wage jobs and "408 people · ..." after: either way the same count
			var re := RegEx.create_from_string("^(?:People ([0-9,]+) |([0-9,]+) people )")
			var m := re.search(bar)
			var bar_n := "" if m == null else (m.get_string(1) if m.get_string(1) != "" else m.get_string(2))
			check(bar_n != "" and (bar_n == want or bar_n == want.replace(",", "")), "econ overview",
				"People = top bar", "top bar's people count = %s" % want, "'%s'" % _short(bar))
			check(tip.contains("%s citizens" % EUI.num(raw)), "econ overview", "People hover", "names the sim's %s citizens" %
				EUI.num(raw), "'%s'" % _short(tip))
	# Public debt 0.00 with cash in the treasury must say why
	var dp: Dictionary = pgo.plaques.get("debt", {})
	if not dp.is_empty():
		var tip := String(dp.pc.tooltip_text)
		var debt := int(ind.get("gov_debt", 0))
		row("PASS" if debt != 0 or tip.to_lower().contains("treasury") or tip.to_lower().contains("no debt") or
			tip.to_lower().contains("cash") else "FAIL", "econ overview", "Public debt tile",
			"debt 0 with cash in the treasury: the tile says why (no borrowing needed)", "debt=%d tip '%s' sub '%s'" % [debt,
			_short(tip), String(dp.sub.text)])
	# AllNews button
	var why := press(fnd(pgo, "AllNews"))
	await settle()
	check(why == "" and main.econ_screen.current == "news", "econ overview", "All news", "goes to the News page",
		"%s current=%s" % [why, str(main.econ_screen.current)])
	await econ_page("overview")

func lever_row(pg, key: String) -> Dictionary:
	var st = fnd(pg, "Step_" + key)
	return {"step": st, "plus": fnd(st, "Plus") if st != null else null, "minus": fnd(st, "Minus") if st != null else null,
		"apply": fnd(pg, "Apply_" + key) if fnd(pg, "Apply_" + key) != null else fnd(pg, "TaxApply")}   # simp-c: taxes share one Apply

func _lever_sim(key: String) -> int:
	var snap := _snap()
	var gv: Dictionary = snap.get("gov", {})
	var tax: Dictionary = gv.get("tax", {})
	match key:
		"inc_all": return int(tax.get("income", 0))
		"profit", "sales", "land": return int(tax.get(key, 0))
		"rate": return int((snap.get("bank", {}) as Dictionary).get("rate_bp", 0))
		"min_wage": return int(gv.get("min_wage", 0))
		"benefit": return int(gv.get("benefit", 0))
	if key.begins_with("pub"):
		var pw: Array = gv.get("pub_wage", [])
		var c := int(key.substr(3))
		return int(pw[c]) if c < pw.size() else -1
	if key.begins_with("inc"):
		var cls: Array = tax.get("income_cls", tax.get("cls", []))
		var c := int(key.substr(3))
		return int(cls[c]) if c < cls.size() else -1
	return -1

## simp-c item 3: the eight taxes sit in one "Tax rates" card with ONE Apply. Press + on two taxes (profit, land),
## read the card's note, press the one Apply: both reach the sim at the shown values; the Apply greys again.
func _tax_card(pg) -> void:
	var where := "econ tax card"
	var card = fnd(pg, "TaxCard")
	var ap = fnd(pg, "TaxApply")
	var own: Array = []
	for k in ["inc_all", "inc0", "profit", "sales", "land"]:
		if fnd(pg, "Apply_" + k) != null:
			own.append(k)
	check(card != null and ap != null and own.is_empty(), where, "one Apply", "TaxCard + TaxApply, no per-tax Apply",
		"card %s apply %s own %s" % [card != null, ap != null, str(own)])
	if ap == null:
		return
	var a := lever_row(pg, "profit")
	var b := lever_row(pg, "land")
	if a.step == null or b.step == null:
		row("UNCLEAR", where, "two taxes", "profit + land rows", "a row is missing")
		return
	var p0 := _lever_sim("profit")
	var l0 := _lever_sim("land")
	var w1 := press(a.plus)
	var w2 := press(b.plus)
	await _frames(2)
	var want_p := int(a.step.value)
	var want_l := int(b.step.value)
	var note := txt(pg, "TaxPending")
	check(w1 == "" and w2 == "" and not ap.disabled and note == "2 rates not sent yet", where, "two pending",
		"+ on profit and land: Apply lit, note '2 rates not sent yet'", "%s%s disabled %s note '%s'" % [w1, w2,
		str(ap.disabled), note], await shot("tax_card_pending"))
	var w3 := press(ap)
	await ff(4)
	var p1 := _lever_sim("profit")
	var l1 := _lever_sim("land")
	if w3 == "disabled":
		row("UNCLEAR", where, "one Apply sends both", "both taxes move", "Apply disabled (an official holds the taxes? lock '%s')" %
			txt(pg, "Lock_tax"))
		return
	check(w3 == "" and p1 == want_p and l1 == want_l and p1 != p0 and l1 != l0, where, "one Apply sends both",
		"sim profit %d -> %d, land %d -> %d (the steppers)" % [p0, want_p, l0, want_l], "%s sim profit %d land %d" % [w3, p1, l1])
	check(ap.disabled and txt(pg, "TaxPending") == "", where, "after Apply", "Apply grey, no note",
		"disabled %s note '%s'" % [str(ap.disabled), txt(pg, "TaxPending")], await shot("tax_card_applied"))

func e_levers() -> void:
	var pg = main.econ_screen.pages.levers
	print("GOVQA snap gov keys: %s tax=%s" % [str((_snap().get("gov", {}) as Dictionary).keys()),
		str((_snap().get("gov", {}) as Dictionary).get("tax", {}))])
	var keys: Array = ["inc_all", "profit", "sales", "land", "min_wage", "benefit"]
	for c in DE.WORK_CLS:
		keys.append("pub%d" % c)
	for c in DE.CLS_COUNT:
		keys.append("inc%d" % c)
	keys.append("rate")
	for k in keys:
		var r := lever_row(pg, k)
		if r.step == null:
			row("FAIL", "econ levers", k, "a lever row", "Step_%s missing" % k)
			continue
		var v0 := _lever_sim(k)
		var why := press(r.plus)
		if why == "hidden":
			row("SKIP", "econ levers", k, "a visible lever row", "row hidden on this page state")
			continue
		await _frames(2)
		var shown_v := int(r.step.value)
		var why2 := press(r.apply)
		await ff(4)
		var v1 := _lever_sim(k)
		var plaque := txt(r.step, "Value") if fnd(r.step, "Value") != null else str(r.step.value)
		if why == "disabled" or why2 == "disabled":
			row("UNCLEAR", "econ levers", k + " + / Apply", "raises the lever", "button %s/%s (an official holds it? lock '%s')" % [
				why, why2, txt(pg, "Lock_" + _group(k))])
			continue
		row("PASS" if why == "" and why2 == "" and v1 == shown_v and v1 != v0 else ("NOEFFECT" if v1 == v0 else "FAIL"),
			"econ levers", k + " + / Apply", "sim %d -> stepper %d, stepper keeps the sim value" % [v0, shown_v],
			"%s%s sim %d, stepper %d" % [why, why2, v1, int(r.step.value)])
	await shot("levers_applied")
	# minus + Apply on income tax: back down
	var r2 := lever_row(pg, "inc_all")
	if r2.step != null:
		var v0 := _lever_sim("inc_all")
		press(r2.minus)
		await _frames(2)
		press(r2.apply)
		await ff(4)
		var v1 := _lever_sim("inc_all")
		check(v1 < v0, "econ levers", "inc_all - / Apply", "income tax goes down", "%d -> %d" % [v0, v1])
	await _tax_card(pg)
	# Auto rate toggle
	var ab = fnd(pg, "AutoRate")
	var a0 := bool((_snap().get("bank", {}) as Dictionary).get("auto", false))
	var why := press(ab)
	await ff(4)
	var a1 := bool((_snap().get("bank", {}) as Dictionary).get("auto", false))
	check(why == "" and a1 != a0 and String(ab.text) == ("Auto: on" if a1 else "Auto: off"), "econ levers", "Auto rate",
		"bank auto %s -> %s, button text follows" % [str(a0), str(not a0)], "%s auto=%s text '%s'" % [why, str(a1), ab.text])
	# revenue moves with tax over a day (record, never fail)
	var f0: Dictionary = (_snap().get("ledger", {}) as Dictionary).get("flows_prev_day", {}).duplicate()
	var rp := lever_row(pg, "sales")
	if rp.step != null:
		for i in 3:
			press(rp.plus)
		await _frames(2)
		press(rp.apply)
	await ff(Defs.DAY_TICKS)
	var f1: Dictionary = (_snap().get("ledger", {}) as Dictionary).get("flows_prev_day", {})
	row("PASS" if int(f1.get("tax_sales", 0)) != int(f0.get("tax_sales", 0)) else "NOEFFECT", "econ levers",
		"sales tax up 3 steps + Apply, 1 day", "sales tax revenue a day moves", "tax_sales %d -> %d, tax_income %d -> %d" % [
		int(f0.get("tax_sales", 0)), int(f1.get("tax_sales", 0)), int(f0.get("tax_income", 0)), int(f1.get("tax_income", 0))])
	row("PASS" if int(f1.get("wage_public", 0)) != int(f0.get("wage_public", 0)) else "NOEFFECT", "econ levers",
		"public wages + Apply, 1 day", "public wage bill a day moves", "wage_public %d -> %d" % [int(f0.get("wage_public", 0)),
		int(f1.get("wage_public", 0))])
	# subsidies / reserves: pick goods
	var picks: Array = pg.find_children("Pick_*", "Button", true, false)
	if not picks.is_empty():
		var why2 := press(picks[min(1, picks.size() - 1)])
		await settle()
		check(why2 == "" and picks[min(1, picks.size() - 1)].button_pressed, "econ levers", String(picks[min(1, picks.size() - 1)].name),
			"picks the good (button lit)", why2)
		for k in ["subsidy", "reserve"]:
			var r := lever_row(pg, k)
			if r.step == null:
				row("UNCLEAR", "econ levers", k, "a lever row", "Step_%s not found" % k)
				continue
			press(r.plus)
			await _frames(2)
			var w2 := press(r.apply)
			await ff(4)
			var gv: Dictionary = _snap().get("gov", {})
			row("PASS" if w2 == "" else "UNCLEAR", "econ levers", k + " + / Apply", "sets it for the picked good",
				"%s gov.%s=%s" % [w2, k, _short(str(gv.get(k, "?")))])
	await shot("levers_after_day")
	await e_tax_gap()

## Lane fs-econ-4 (Owen 12-16, "Balanced start + warning"): the Tax rates card's deficit warning. With nothing
## pending it shows exactly when the sim's yearly balance (gov.budget.bal_rate, the Overview's too) is negative and
## names that gap; then the real Minus / Plus of the headline income tax: lower it until the warning shows, raise it
## until it goes. Each time the words name the card's own sum (sim balance + the pending rows' estimates a year).
## Nothing is applied: the edit is put back with the same buttons.
func e_tax_gap() -> void:
	var where := "econ tax gap"
	var pg = main.econ_screen.pages.levers
	await econ_page("levers")
	await _frames(2)
	var gap = fnd(pg, "TaxGap")
	var r := lever_row(pg, "inc_all")
	if gap == null or r.step == null:
		row("FAIL", where, "TaxGap", "a warning line on the Tax rates card", "missing")
		return
	# Lane fs-fix-econ #7: levers Applied above that the sim's yearly rate (closed days) does not hold yet count in
	# (pg.sent_y, shown in the row), so the warning does not fall back to the old balance after an Apply.
	var bal: int = Ov.budget_balance_y(pg.snap) + pg.sent_y()
	var days := int(((pg.snap.get("gov", {}) as Dictionary).get("budget", {}) as Dictionary).get("rate_days", 0))
	var cash: int = pg.cash_of(pg.snap)      # the treasury (the warning says how long it covers the gap)
	var want: String = pg.gap_text(EUI.money(pg.snap, -bal), bal, false, cash) if days > 0 else ""
	check(String(gap.text) == want and gap.visible == (want != ""), where, "at rest", "sim balance %s + sent %s a year -> '%s'" % [
		EUI.money(pg.snap, Ov.budget_balance_y(pg.snap)), EUI.money(pg.snap, pg.sent_y()), want],
		"'%s' visible=%s" % [gap.text, str(gap.visible)])
	if days <= 0:
		row("UNCLEAR", where, "lower / raise", "a closed day", "no yearly rate yet")
		return
	var start := int(r.step.value)
	var steps := 0
	# lower until it shows
	while not gap.visible and int(r.step.value) > 0 and steps < 80:
		press(r.minus)
		steps += 1
		await _frames(1)
	var g: int = pg.tax_gap_y()
	check(gap.visible and String(gap.text) == pg.gap_text(EUI.money(pg.snap, -g), g, true, pg.cash_of(pg.snap)) and g < 0, where,
		"Minus x%d (income %s -> %s)" % [steps, EUI.pct(start), EUI.pct(int(r.step.value))],
		"warning shows the card's gap a year (sim %s + estimate)" % EUI.money(pg.snap, bal), "'%s' g=%d" % [gap.text, g])
	await shot("levers_tax_gap")
	# raise until it goes
	steps = 0
	var cap := int(DE.TAX_CAP_BP[0])
	while gap.visible and int(r.step.value) < cap and steps < 120:
		press(r.plus)
		steps += 1
		await _frames(1)
	g = pg.tax_gap_y()
	if gap.visible:
		row("UNCLEAR", where, "Plus to the cap", "warning goes", "still short at %s: '%s' (the cap cannot cover it)" % [
			EUI.pct(int(r.step.value)), gap.text])
	else:
		check(g >= 0 and String(gap.text) == "", where, "Plus x%d (income -> %s)" % [steps, EUI.pct(int(r.step.value))],
			"warning goes once the card's balance >= 0", "g=%d text='%s'" % [g, gap.text])
	await shot("levers_tax_gap_gone")
	# put it back (no Apply): the card returns to the sim's own words
	while int(r.step.value) > start:
		press(r.minus)
		await _frames(1)
	while int(r.step.value) < start:
		press(r.plus)
		await _frames(1)
	await _frames(2)
	bal = Ov.budget_balance_y(pg.snap) + pg.sent_y()
	want = pg.gap_text(EUI.money(pg.snap, -bal), bal, false, pg.cash_of(pg.snap))
	check(String(gap.text) == want and pg.pending_taxes().is_empty(), where, "back to %s" % EUI.pct(start),
		"nothing pending, the sim's words again", "'%s' pending=%s" % [gap.text, str(pg.pending_taxes())])
	await e_tax_gap_live(pg, gap, r)

## Lane fs-fix-econ #7: the warning is live. (1) A spending lever (the benefit's Plus, not sent) moves it at once with
## its cost a year; Minus puts it back. (2) Apply: the income tax lowered by Minus, then the real TaxApply: the warning
## keeps the lowered rate's gap (before: it fell back to the old yearly balance until days closed) and still does once
## the sim has the new rate; then Plus back and Apply again.
func e_tax_gap_live(pg, gap, r: Dictionary) -> void:
	var where := "econ tax gap live"
	var b := lever_row(pg, "benefit")
	var u: int = pg._unemployed()
	if b.step != null and b.plus != null and u > 0:
		var g0: int = pg.tax_gap_y()
		var b0 := int(b.step.value)
		for i in 5:
			press(b.plus)
			await _frames(1)
		var g1: int = pg.tax_gap_y()
		var cost_y: int = u * (int(b.step.value) - b0) * DE.YEAR_DAYS
		var want1: String = pg.gap_text(EUI.money(pg.snap, -g1), g1, true, pg.cash_of(pg.snap))
		check(g1 == g0 - cost_y and String(gap.text) == want1, where, "Benefit Plus x5 (%s -> %s, not sent)" % [
			EUI.money(pg.snap, b0), EUI.money(pg.snap, int(b.step.value))],
			"warning moves by %d out of work x the rise x %d days = %s a year" % [u, DE.YEAR_DAYS, EUI.money(pg.snap, cost_y)],
			"gap %s -> %s, text '%s'" % [EUI.money(pg.snap, g0), EUI.money(pg.snap, g1), gap.text])
		await shot("levers_tax_gap_benefit")
		while int(b.step.value) > b0:
			press(b.minus)
			await _frames(1)
		await _frames(1)
		check(pg.tax_gap_y() == g0 and not pg.pending_gap(), where, "Benefit Minus back", "the warning's gap is back",
			"gap %s (was %s)" % [EUI.money(pg.snap, pg.tax_gap_y()), EUI.money(pg.snap, g0)])
	else:
		row("UNCLEAR", where, "Benefit Plus", "someone out of work and the benefit row", "unemployed %d row %s" % [u, str(b.step != null)])
	var start := int(r.step.value)
	var gs: int = pg.tax_gap_y()
	for i in 4:
		if int(r.step.value) <= 0:
			break
		press(r.minus)
		await _frames(1)
	var low := int(r.step.value)
	var gp: int = pg.tax_gap_y()
	if low == start or gp == gs:
		row("UNCLEAR", where, "Minus x4 / TaxApply", "a lower income rate with a different gap", "rate %s -> %s gap %d -> %d" % [
			EUI.pct(start), EUI.pct(low), gs, gp])
		return
	var d0 := int(pg.snap.get("day", 0))
	var w := press(r.apply)
	await _frames(2)
	var ga: int = pg.tax_gap_y()
	check(w == "" and ga == gp and not pg.pending_gap(), where, "Minus x4 then TaxApply (income %s -> %s)" % [EUI.pct(start), EUI.pct(low)],
		"after Apply the warning keeps the sent rate's gap a year (%s), not the old balance (%s)" % [
		EUI.money(pg.snap, gp), EUI.money(pg.snap, gs)], "'%s' gap %s pending=%s" % [gap.text, EUI.money(pg.snap, ga), str(pg.pending_gap())])
	await shot("levers_tax_gap_applied")
	await ff(4)
	await _frames(3)
	var gl: int = pg.tax_gap_y()
	var sim_rate := _lever_sim("inc_all")
	if int(pg.snap.get("day", 0)) == d0:
		check(sim_rate == low and gl == gp and String(gap.text) == pg.gap_text(EUI.money(pg.snap, -gl), gl, false, pg.cash_of(pg.snap)),
			where, "a few hours later (same day)", "the sim has %s; the warning still says the sent rate's gap" % EUI.pct(low),
			"sim income %s gap %s text '%s'" % [EUI.pct(sim_rate), EUI.money(pg.snap, gl), gap.text])
	else:
		row("UNCLEAR", where, "a few hours later", "the same econ day", "a day closed (%d -> %d): the yearly rate moved" % [
			d0, int(pg.snap.get("day", 0))])
	while int(r.step.value) < start:
		press(r.plus)
		await _frames(1)
	await _frames(1)
	press(r.apply)
	await ff(4)
	await _frames(3)
	check(_lever_sim("inc_all") == start and not pg.pending_gap(), where, "Plus back + TaxApply", "income back to %s" % EUI.pct(start),
		"sim %s; gap %s" % [EUI.pct(_lever_sim("inc_all")), EUI.money(pg.snap, pg.tax_gap_y())])

func _group(k: String) -> String:
	if k == "rate":
		return "rate"
	if k in ["min_wage", "benefit"] or k.begins_with("pub"):
		return "wages"
	return "tax"

## Strip: Revenue - Spending - Interest = Balance; the Spending tooltip lines add up; strip = Advisor = Treasury tile.
func e_cross_budget() -> void:
	var es = main.econ_screen
	await econ_page("levers")
	var pg = es.pages.levers
	var snap := _snap()
	var bc: Dictionary = pg.budget_cells
	var rv := money_val(String(bc.rev.text))
	var sp := money_val(String(bc.spend.text))
	var it := money_val(String(bc.interest.text))
	var bl := money_val(String(bc.balance.text))
	check(near(rv - sp - it, bl), "econ levers", "Budget strip", "Revenue - Spending - Interest = Balance",
		"'%s' '%s' '%s' '%s'" % [bc.rev.text, bc.spend.text, bc.interest.text, bc.balance.text])
	var sum := 0.0
	var n := 0
	for ln in String(bc.spend.tooltip_text).split("\n").slice(1):
		var v := money_val(ln.get_slice(":", 1) if ln.contains(":") else ln)
		if not is_nan(v):
			sum += absf(v)
			n += 1
	check(n > 0 and near(sum, absf(sp)), "econ levers", "Spending tooltip", "its lines add up to Spending",
		"%d lines sum %.0f vs %s ('%s')" % [n, sum, bc.spend.text, _short(String(bc.spend.tooltip_text))])
	var bal_y: int = es.pages.overview.budget_balance_y(snap)
	check(near(bl, float(bal_y) / DE.MILLS), "econ levers", "Balance vs sim", "strip balance = sim budget balance",
		"strip %s, sim %s" % [bc.balance.text, EUI.money(snap, bal_y)])
	var head := String(pg.budget_head.tooltip_text)
	known("budget_ytd_label", head.contains("so far") or not head.contains("Estimated"), "econ levers", "Budget a year",
		"a year's budget (not year-to-date labelled 'a year')", "tooltip '%s' day %d" % [_short(head), int(snap.get("day", 0))])
	# Advisor on the Overview, same day
	await econ_page("overview")
	var adv: Array = []
	var ov = es.pages.overview
	for l in ov.find_children("*", "Label", true, false):
		var t := String(l.text)
		if l.is_visible_in_tree() and (t.contains("deficit") or t.contains("surplus") or t.contains("a year")) and \
				not t.begins_with("GDP"):
			adv.append(t)
	var nums: Array = []
	for t in adv:
		var v := money_val(t.substr(t.find("deficit")) if t.contains("deficit") else (t.substr(t.find("surplus")) if
			t.contains("surplus") else t))
		if not is_nan(v):
			nums.append(v)
	var agree := false
	for v in nums:
		agree = agree or near(absf(v), absf(bl))
	row("PASS" if agree else ("UNCLEAR" if nums.is_empty() else "FAIL"), "econ overview", "Advisor budget vs strip",
		"the Advisor's budget number = the strip's Balance %s (same day)" % bc.balance.text, "advisor: %s" % [" | ".join(
		adv.map(func(x): return _short(x)))])
	var tre := String(ov.plaques.treasury.pc.tooltip_text)
	known("runway_days", tre.contains("lasts about") or tre.contains("Cash for about"), "econ overview", "treasury runway",
		"runway from a year's deficit", "'%s'" % _short(tre))
	await shot("overview_budget")

## A deficit is borrowed from the bank and interest is charged. Pushes spending up with the real levers if needed.
func e_borrowing() -> void:
	var es = main.econ_screen
	var pg = es.pages.levers
	var gv: Dictionary = _snap().get("gov", {})
	var cash := int((_snap().get("ind", {}) as Dictionary).get("treasury", 0))
	if cash > 0:
		await econ_page("levers")
		for k in ["benefit", "pub0", "pub1", "pub2"]:
			var r := lever_row(pg, k)
			if r.step == null:
				continue
			for i in 12:
				press(r.plus)
			await _frames(1)
			press(r.apply)
		for k in ["inc_all", "profit", "sales", "land"]:
			var r := lever_row(pg, k)
			if r.step == null:
				continue
			for i in 60:
				if press(r.minus) != "":
					break
			await _frames(1)
			press(r.apply)
		await ff(4)
	var days := 0
	while days < 12 and int((_snap().get("ind", {}) as Dictionary).get("treasury", 0)) > 0:
		await ff(Defs.DAY_TICKS)
		days += 1
	await ff(2 * Defs.DAY_TICKS)
	var snap := _snap()
	gv = snap.get("gov", {})
	var ind: Dictionary = snap.get("ind", {})
	var debt := int(gv.get("debt", ind.get("gov_debt", 0)))
	var tre := int(ind.get("treasury", 0))
	var interest := int((gv.get("budget", {}) as Dictionary).get("interest", 0))
	var fl: Dictionary = (snap.get("ledger", {}) as Dictionary).get("flows_prev_day", {})
	var il := int(fl.get("interest_loan", 0))
	await econ_page("levers")
	var it_txt := String(es.pages.levers.budget_cells.interest.text)
	var sh: String = await shot("borrowing")
	if tre > 0 and debt == 0:
		row("UNCLEAR", "econ levers", "Borrowing", "a deficit is borrowed and charged interest",
			"no deficit reached in %d days (treasury %s)" % [days, EUI.money(snap, tre)], sh)
	else:
		check(debt > 0 and (interest > 0 or il > 0) and money_val(it_txt) != 0.0, "econ levers", "Borrowing",
			"deficit borrowed (debt > 0) and interest charged + shown", "after %d days: treasury %s debt %s budget.interest %d flow %d strip '%s' (bankprobe owns the 0.00 cause)" % [
			days + 2, EUI.money(snap, tre), EUI.money(snap, debt), interest, il, it_txt], sh)

func e_business() -> void:
	var pg = main.econ_screen.pages.business
	# view toggles + sort
	for v in ["sectors", "public"]:
		var why := press(fnd(pg, "View_" + v))
		await settle()
		check(why == "", "econ business", "View_" + v, "switches the right card", why)
	var sorts: Array = pg.find_children("Sort_*", "Button", true, false)
	if not sorts.is_empty():
		var why := press(sorts[sorts.size() - 1])
		await settle()
		check(why == "", "econ business", String(sorts[sorts.size() - 1].name), "sorts the list", why)
	# Public jobs total vs rows
	var head := ""
	for l in pg.find_children("*", "Label", true, false):
		if String(l.text).begins_with("Public jobs "):
			head = String(l.text)
	var sum := 0
	var crew := ""
	var re := RegEx.new()
	re.compile("^([0-9,]+) jobs, ")
	for l in pg.side_list.find_children("*", "Label", true, false):
		var m := re.search(String(l.text))
		if m != null:
			sum += int(m.get_string(1).replace(",", ""))
	for l in pg.side_list.find_children("*", "Label", true, false):
		if String(l.text) == pg.CREW_NAME:
			crew = "camp crew row present"
	# G5: "Public jobs X of Y": X = filled (labor.public), Y = posts (gov.pub_jobs) = the rows' sum
	var hx := -1
	var hy := -1
	var rh := RegEx.new()
	rh.compile("^Public jobs ([0-9,]+) of ([0-9,]+)")
	var mh := rh.search(head)
	if mh != null:
		hx = int(mh.get_string(1).replace(",", ""))
		hy = int(mh.get_string(2).replace(",", ""))
	var sn0 := _snap()
	var filled := 0
	for v in ((sn0.get("labor", {}) as Dictionary).get("public", []) as Array):
		filled += int(v)
	var posts := 0
	for r in ((sn0.get("gov", {}) as Dictionary).get("pub_jobs", []) as Array):
		for k in [2, 3, 4]:
			posts += int(r[k]) if r.size() > k else 0
	check(hx == filled and hy == posts and hy == sum, "econ business", "Public jobs X of Y (G5)",
		"X = filled (labor.public), Y = posts (gov.pub_jobs) = sum of the public rows",
		"'%s' vs rows %d (%s); sim filled %d, posts %d" % [head, sum, crew, filled, posts], await shot("business_public"))
	# select a firm, Nationalise, then Privatise it back
	var firms: Array = pg.find_children("Firm_*", "Button", true, false)
	if firms.is_empty():
		row("SKIP", "econ business", "Nationalise", "a firm to select", "no firm rows")
		return
	# Nationalise = the state buys the firm out (government.gd nationalize: gov stake -> 100 %, treasury pays fair value
	# + 15 %); the firm keeps its status and is not a pub_jobs row. Pick a private, running firm.
	var snap := _snap()
	var fb = null
	for f in firms:
		var id := int(String(f.name).substr(5))
		if EUI.firm_col(snap, id, "state") == 0 and EUI.firm_col(snap, id, "status") == DE.FS_ACTIVE:
			fb = f
			break
	if fb == null:
		row("SKIP", "econ business", "Nationalise", "a private running firm", "none of %d rows" % firms.size())
		return
	var fid := int(String(fb.name).substr(5))
	press(fb)
	await settle()
	snap = _snap()
	# G12: Nationalise's hover says only what nationalize does (the stake), not that the jobs become public
	var nt := String(fnd(pg, "Nationalise").tooltip_text) if fnd(pg, "Nationalise") != null else "<missing>"
	var dn := txt(pg, "DName") if fnd(pg, "DName") != null else ""
	check(nt.begins_with("The state buys out ") and nt.contains("keeps running as a company with its own jobs and wages") and
			not nt.to_lower().contains("public job"), "econ business", "Nationalise hover (G12)",
		"'The state buys out <firm>'s private owners ... keeps running as a company with its own jobs and wages.'",
		"'%s'%s" % [_short(nt), "" if dn == "" else " (firm '%s')" % dn])
	var t0 := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
	var why := press(fnd(pg, "Nationalise"))
	await ff(2 * HOUR)
	await settle()
	snap = _snap()
	var state1 := EUI.firm_col(snap, fid, "state")
	var stake1 := EUI.firm_col(snap, fid, "gov_stake")
	var t1 := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
	var nb = fnd(pg, "Nationalise")
	var sh: String = await shot("business_nationalised")
	check(why == "" and state1 == 1 and t1 < t0 and (nb == null or not nb.is_visible_in_tree()), "econ business", "Nationalise",
		"firm #%d state-owned (stake 100%%), treasury pays, Nationalise no longer offered" % fid,
		"%s state=%d stake=%d bp, treasury %s->%s, Nationalise visible=%s, status line '%s'" % [why, state1, stake1,
		EUI.money(snap, t0), EUI.money(snap, t1), str(nb != null and nb.is_visible_in_tree()),
		_short(String(main.econ_screen.status_label.text))], sh)
	# Privatise the state company back (PrivatiseFirm shows when the firm is state-owned AND the snapshot has its bldg)
	var pf = fnd(pg, "PrivatiseFirm")
	var pfv: bool = pf != null and pf.is_visible_in_tree()
	if state1 == 1:
		check(pfv and not pf.disabled, "econ business", "PrivatiseFirm (G4)", "a state-owned company offers Privatise",
			"shown, tip '%s'" % _short(pf.tooltip_text) if pfv else "hidden", sh)
	if pfv:
		var t1b := int((_snap().get("ind", {}) as Dictionary).get("treasury", 0))
		var whyf := press(pf)
		await ff(2 * HOUR)
		snap = _snap()
		var t2f := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
		check(whyf == "" and EUI.firm_col(snap, fid, "state") == 0 and t2f > t1b, "econ business", "PrivatiseFirm (sold)",
			"firm #%d private again, treasury gets the price" % fid, "%s state=%d treasury %s->%s, status '%s'" % [whyf,
			EUI.firm_col(snap, fid, "state"), EUI.money(snap, t1b), EUI.money(snap, t2f),
			_short(String(main.econ_screen.status_label.text))], await shot("business_privatised"))
	# Privatise a public building (Public view, Privatise_<bldg>): it leaves pub_jobs, the owners pay the treasury
	press(fnd(pg, "View_public"))
	await settle()
	var pbs: Array = pg.find_children("Privatise_*", "Button", true, false)
	var pb = null
	for x in pbs:
		if x.is_visible_in_tree() and not x.disabled:
			pb = x
			break
	if pb == null:
		# govfix2: the only public workplace in these worlds is the camp crew (no trade), which can't be sold as a
		# company; a disabled button must say why on hover (PASS for that part), the sale itself stays SKIP.
		var why_off := ""
		for x in pbs:
			if x.disabled:
				why_off = String(x.tooltip_text)
		row("PASS" if pbs.is_empty() or why_off != "" else "FAIL", "econ business", "Privatise (disabled)",
			"a public workplace that can't be sold says why on hover", "%d buttons, tip '%s'" % [pbs.size(), _short(why_off)])
		row("SKIP", "econ business", "Privatise_<bldg>", "a public building to sell",
			"no public workplace with a trade in these worlds (only the camp crew); can't be seeded without building one")
		return
	var bl := int(String(pb.name).substr(10))
	snap = _snap()
	var tp0 := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
	var pj0 := _pub_has(snap, bl)
	var why2 := press(pb)
	await ff(2 * HOUR)
	await settle()
	snap = _snap()
	var pj2 := _pub_has(snap, bl)
	var tp2 := int((snap.get("ind", {}) as Dictionary).get("treasury", 0))
	var stl := String(main.econ_screen.status_label.text)
	var sh2: String = await shot("business_privatised_public")
	if why2 == "" and pj2 and (stl.to_lower().contains("cannot") or stl.to_lower().contains("nobody")):
		row("UNCLEAR", "econ business", "Privatise_%d" % bl, "building leaves pub_jobs, treasury gets the price",
			"sim refused with a reason: '%s' (pub_jobs %s->%s)" % [_short(stl), str(pj0), str(pj2)], sh2)
	else:
		check(why2 == "" and pj0 and not pj2 and tp2 > tp0 and fnd(pg, "Privatise_%d" % bl) == null, "econ business",
			"Privatise_%d" % bl, "building leaves pub_jobs and the list, treasury gets the price",
			"%s pub_jobs %s->%s, treasury %s->%s, status '%s'" % [why2, str(pj0), str(pj2), EUI.money(snap, tp0),
			EUI.money(snap, tp2), _short(stl)], sh2)

func _pub_has(snap: Dictionary, bldg: int) -> bool:
	for r in (snap.get("gov", {}) as Dictionary).get("pub_jobs", []):
		if int(r[0]) == bldg:
			return true
	return false

func e_officials() -> void:
	var pg = main.econ_screen.pages.officials
	var roles: Array = pg.find_children("Role_*", "Button", true, false)
	if roles.is_empty():
		row("SKIP", "econ officials", "Role", "office rows", "none")
		return
	var rb = roles[0]
	var rid := String(rb.name).substr(5)
	press(rb)
	await settle()
	var filled0 := _office(rid)
	if filled0.is_empty():                        # never let Hire/Fire pass on an office the snapshot does not list
		row("FAIL", "econ officials", String(rb.name), "office %s in the snapshot" % rid, "not found")
		return
	var hire = fnd(pg, "Hire_0")
	if not bool(filled0.get("filled", false)):
		var why := press(hire)
		await ff(4)
		var f1 := _office(rid)
		check(why == "" and bool(f1.get("filled", false)), "econ officials", "Hire (first candidate)", "office %s filled" % rid,
			"%s filled=%s name=%s" % [why, str(f1.get("filled")), str((f1.get("official", {}) as Dictionary).get("name", ""))],
			await shot("official_hired"))
	var why2 := press(fnd(pg, "Investigate"))
	await ff(4)
	row("PASS" if why2 == "" else "UNCLEAR", "econ officials", "Investigate", "starts an investigation",
		"%s investigated_day=%s" % [why2, str((_office(rid).get("official", {}) as Dictionary).get("investigated_day", "?"))])
	var why3 := press(fnd(pg, "Fire"))
	await ff(4)
	var f2 := _office(rid)
	check(why3 == "" and not bool(f2.get("filled", false)), "econ officials", "Fire", "office %s empty" % rid,
		"%s filled=%s" % [why3, str(f2.get("filled"))], await shot("official_fired"))

func _office(rid: String) -> Dictionary:
	for r in (_snap().get("officials", {}) as Dictionary).get("roles", []):
		if str(r.get("id", "")) == rid or str(r.get("role", "")) == rid:   # role is the int index, id the "governor" name
			return r
	return {}

func e_contracts() -> void:
	var pg = main.econ_screen.pages.contracts
	for b in pg.find_children("Sec_*", "Button", true, false):
		var why := press(b)
		await settle()
		check(why == "", "econ contracts", String(b.name), "shows the section", why)
	var secs: Array = pg.find_children("Sec_*", "Button", true, false)
	if not secs.is_empty():
		press(secs[0])
		await settle()
	var kinds: Array = pg.find_children("Kind_*", "Button", true, false)
	if not kinds.is_empty():
		press(kinds[0])
		await settle()
	var n0 := _n_contracts()
	var why := press(fnd(pg, "Post"))
	await ff(4)
	var n1 := _n_contracts()
	check(why == "" and n1 == n0 + 1, "econ contracts", "Post", "one more contract (%d -> %d)" % [n0, n0 + 1],
		"%s %d contracts, status '%s'" % [why, n1, _short(String(main.econ_screen.status_label.text))], await shot("contract_posted"))
	await ff(Defs.DAY_TICKS)
	await e_contract_award(pg)
	var cn: Array = pg.find_children("Cancel_*", "Button", true, false)
	if not cn.is_empty():
		var cname := String(cn.back().name)       # the row is rebuilt (freed) after the press
		var ccid := int(cname.trim_prefix("Cancel_"))
		var st0 := _contract_state(ccid)
		var why3 := press(cn.back())
		await ff(4)
		# contracts.gd:189 cancel() keeps the item and sets state "cancelled" (it moves to History), so the
		# check is that contract's state, not the item count.
		var st1 := _contract_state(ccid)
		row("PASS" if why3 == "" and st1 == "cancelled" else ("NOEFFECT" if why3 == "" else "FAIL"), "econ contracts",
			cname, "cancels it (state -> cancelled)", "%s #%d state '%s' -> '%s', button gone %s" % [why3, ccid, st0, st1,
			fnd(pg, cname) == null])
	var ab = fnd(pg, "Auto")
	if ab != null:
		var why4 := press(ab)
		await ff(4)
		row("PASS" if why4 == "" else "FAIL", "econ contracts", "Auto-award", "toggles auto-award", "%s text '%s'" % [why4,
			String(ab.text)])
		press(ab)
		await ff(4)

## Lane fs-fix-econ #6 (the Award step SKIPped: the menu's build tender had no builder, and the sim-side seeded tender
## never reached the page, no tick ran after it): the Award step through the real controls only. The form posts a
## supply job a company can take (the active company with the most spare capacity of a deliverable good, read from
## the sim to pick it): Kind_supply, the Good picker's arrows until the plaque shows that good, Per day down to its
## least, Days up to 30, Budget up to its top, Post. contracts.post gathers the bids at once, so after a few ticks
## the Award_<cid>_<fid> row is on the Open list; pressing it signs, and the shown text (status line, the Active
## row's company and price) must match the sim's contract.
func e_contract_award(pg) -> void:
	var e = main.econ_screen.source.econ()
	var fi = e.firms
	var best := -1
	var bcap := 0
	for fid in int(fi.n):
		if int(fi.status_of(fid)) != DE.FS_ACTIVE:
			continue
		var g := int(fi.out_good(fid))
		if g < 0 or g >= DE.G or bool(DE.GOOD_SERVICE[g]) or not pg._goods.has(g):
			continue
		var cap: int = int(fi.capacity_day(fid)) * 30 + int(fi.inv_out[fid]) - int(e.contracts.backlog(fid))
		if cap > bcap:
			best = fid
			bcap = cap
	if best < 0:
		row("FAIL", "econ contracts", "Award", "an active company to bid", "no active company makes a deliverable good")
		return
	var g := int(fi.out_good(best))
	var why := press(fnd(pg, "Kind_supply"))
	await settle()
	var gi: int = pg._goods.find(g)
	for _i in pg._goods.size():
		if int(pg.good_step.value) == gi:
			break
		why += press(pg.good_step.plus if int(pg.good_step.value) < gi else pg.good_step.minus)
	for _i in 200:
		if pg.per_step.minus.disabled or int(pg.per_step.value) <= int(pg.per_step.lo):
			break
		why += press(pg.per_step.minus)
	for _i in 60:
		if int(pg.days_step.value) >= 30 or pg.days_step.plus.disabled:
			break
		why += press(pg.days_step.plus)
	for _i in 200:
		if int(pg.budget_step.value) >= int(pg.budget_step.hi) or pg.budget_step.plus.disabled:
			break
		why += press(pg.budget_step.plus)
	await settle()
	var gname := EUI.good_name(g)
	check(why == "" and int(pg.good_step.value) == gi and String(pg.good_step.plaque.text) == gname, "econ contracts",
		"Post a job form", "supply of %s, %d a day for %d d, budget %s" % [gname, int(pg.per_step.value),
		int(pg.days_step.value), pg.money(int(pg.budget_step.value))], "%s plaque '%s' (#%d %s, room %d)" % [why,
		String(pg.good_step.plaque.text), best, fi.name_of(best), bcap])
	var cid := int(e.contracts.next_cid)
	var budget := int(pg.budget_step.value)
	why = press(fnd(pg, "Post"))
	await ff(4)
	press(fnd(pg, "Sec_open"))
	await settle()
	var it := _contract_item(cid)
	var aw: Array = []
	for b in pg.find_children("Award_%d_*" % cid, "Button", true, false):
		aw.append(b)
	if aw.is_empty():
		row("FAIL", "econ contracts", "Award", "a bid on contract #%d to award" % cid, "%s state '%s', %d bids, budget %d, no-bid why %d, status '%s'" % [
			why, String(it.get("state", "?")), (it.get("bids", []) as Array).size(), budget, int(e.contracts._nb_why),
			_short(String(main.econ_screen.status_label.text))], await shot("contract_no_bid"))
		return
	# The button for this company's bid, else the first one shown.
	var ab = aw[0]
	for b in aw:
		if String(b.name) == "Award_%d_%d" % [cid, best]:
			ab = b
	var an := String(ab.name)
	var afid := int(an.split("_")[2])
	var bid := {}
	for x in it.get("bids", []):
		if int(x.get("fid", -1)) == afid:
			bid = x
	var tip := String(ab.tooltip_text)
	check(not bid.is_empty() and tip.contains(pg._fname(afid)) and tip.contains(pg.money(int(bid.get("price", 0)))),
		"econ contracts", an + " tooltip", "the sim's bid: %s for %s" % [pg._fname(afid), pg.money(int(bid.get("price", 0)))],
		"'%s'" % _short(tip))
	var why2 := press(ab)
	await ff(4)
	it = _contract_item(cid)
	var price := int(it.get("price", 0))
	var ok := why2 == "" and String(it.get("state", "")) == "awarded" and int(it.get("fid", -1)) == afid and price == int(bid.get("price", -1))
	var st := String(main.econ_screen.status_label.text)
	var want_st := "Awarded #%d to %s for %s." % [cid, pg._fname(afid), pg.money(price)]
	row("PASS" if ok and st == want_st else ("NOEFFECT" if why2 == "" and not ok else "FAIL"), "econ contracts", an,
		"awards contract #%d to #%d (state -> awarded), status '%s'" % [cid, afid, want_st], "%s state '%s' fid %d price %d, status '%s'" % [
		why2, String(it.get("state", "?")), int(it.get("fid", -1)), price, _short(st)], await shot("contract_awarded"))
	# The Active list shows the signed contract with the sim's company and price.
	press(fnd(pg, "Sec_active"))
	await settle()
	var texts := _label_texts(pg)
	var nm: String = pg._fname(afid)
	var pm: String = pg.money_short(price)
	check(texts.has(nm) and texts.has(pm), "econ contracts", "Sec_active", "contract #%d row: %s, %s" % [cid, nm, pm],
		"labels hold name %s, price %s" % [texts.has(nm), texts.has(pm)], await shot("contract_active"))
	press(fnd(pg, "Sec_open"))
	await settle()

func _label_texts(n: Node) -> Dictionary:
	var out := {}
	for l in n.find_children("*", "Label", true, false):
		out[String((l as Label).text).strip_edges()] = true
	return out

func _contract_state(cid: int) -> String:
	for it in ((_snap().get("contracts", {}) as Dictionary).get("items", []) as Array):
		if int(it.get("cid", -1)) == cid:
			return String(it.get("state", ""))
	return "?"

func _contract_item(cid: int) -> Dictionary:
	for it in ((_snap().get("contracts", {}) as Dictionary).get("items", []) as Array):
		if int(it.get("cid", -1)) == cid:
			return it
	return {}

func _n_contracts() -> int:
	return ((_snap().get("contracts", {}) as Dictionary).get("items", []) as Array).size()

func e_exchange() -> void:
	var pg = main.econ_screen.pages.exchange
	var stocks: Array = pg.find_children("Stock_*", "Button", true, false)
	var seeded := ""
	if stocks.is_empty():
		# Hook 5: the exchange opens only at a quarter end with enough companies. Open it (sim side) and list the
		# active company with the largest book equity, then drive Buy/Sell with the real buttons.
		var closed := _note_text(fnd(pg, "Closed"))
		seeded = _seed_listing()
		await ff(4)
		await settle()
		stocks = pg.find_children("Stock_*", "Button", true, false)
		if stocks.is_empty():
			row("SKIP", "econ exchange", "Buy/Sell", "a listed stock", "none listed: closed '%s'; seed: %s" % [closed, seeded])
			return
		print("GOVQA exchange %s" % seeded)
	press(stocks[0])
	await settle()
	var fid := int(String(stocks[0].name).substr(6))
	var h0 := _gov_shares(fid)
	var why := press(fnd(pg, "Buy"))
	await ff(4)
	var h1 := _gov_shares(fid)
	row("PASS" if why == "" and h1 > h0 else ("NOEFFECT" if why == "" else "FAIL"), "econ exchange", "Buy",
		"the treasury buys shares of #%d" % fid, "%s gov_shares %d -> %d, status '%s'" % [why, h0, h1,
		_short(String(main.econ_screen.status_label.text))], await shot("exchange_buy"))
	var why2 := press(fnd(pg, "Sell"))
	await ff(4)
	var h2 := _gov_shares(fid)
	row("PASS" if why2 == "" and h2 < h1 else ("NOEFFECT" if why2 == "" else "FAIL"), "econ exchange", "Sell",
		"sells them", "%s gov_shares %d -> %d, status '%s'" % [why2, h1, h2, _short(String(main.econ_screen.status_label.text))])
	for nm in ["SetPayout", "SetJobs"]:
		var w := press(fnd(pg, nm))
		await ff(4)
		row("PASS" if w == "" else ("SKIP" if w == "hidden" else "FAIL"), "econ exchange", nm, "sends a directive", "%s status '%s'" % [
			w, _short(String(main.econ_screen.status_label.text))])

## Hook 5: open the exchange if shut and list (IPO) the active company with the largest book equity.
func _seed_listing() -> String:
	var e = main.econ_screen.source.econ()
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
		return "opened day %d, no active company with equity" % d
	var ok: bool = x._ipo(e, best, d)
	x._snap_ok = false
	e._snap_dirty = true      # govfix2: econ.snapshot() is cached until the next hour; the page reads that
	return "opened day %d, IPO #%d (equity %d) %s" % [d, best, best_eq, "ok" if ok else "refused"]

func _gov_shares(fid: int) -> int:
	for r in (_snap().get("exch", {}) as Dictionary).get("stocks", []):
		if int(r.get("fid", -1)) == fid:
			return int(r.get("gov_shares", 0))
	return -1

## Lane v023-freightui: the Freight page. Empty state first (no carriers or lines in real play yet: round 3 wires the
## routes), then the cap stepper + Apply, the loss-cover toggle, then hook 6 (one carrier with a barge line and one town
## barge line, sim side) so Buy out and Sell can be pressed. Every check reads the sim (econ.freight) AND the page.
## Lane simp-a: while the Freight tab is hidden (no carriers yet) each new snapshot sends the window back to a shown
## tab, so the empty-state controls are reopened by code after every step. Setup only: every check still reads the sim.
func _freight_back() -> void:
	if main.econ_screen.current != "freight":
		main.econ_screen.show_page("freight")
		await settle()

func e_freight() -> void:
	var pg = main.econ_screen.pages.freight
	var e = main.econ_screen.source.econ()
	var fr = e.freight
	var snap := _snap()
	var sf: Dictionary = snap.get("freight", {})
	var nat := int((snap.get("market", {}) as Dictionary).get("price", [])[DE.FREIGHT])
	# Price line = the sim's national freight price
	var want_p := "Freight %s a slot" % EUI.money(snap, nat)
	check(txt(pg, "FreightPrice") == want_p, "econ freight", "Price", "'%s'" % want_p, "'%s'" % txt(pg, "FreightPrice"))
	# Empty state: honest notes while the sim has no companies / lines
	var n_co: int = fr.co_st.size()
	var n_ln: int = fr.ln_co.size()
	var nc = fnd(pg, "NoCarriers")
	var nl = fnd(pg, "NoLines")
	check(nc != null and nl != null and nc.is_visible_in_tree() == (n_co == 0) and nl.is_visible_in_tree() == (n_ln == 0),
		"econ freight", "Empty notes", "shown exactly when the sim has no carriers (%d) / lines (%d)" % [n_co, n_ln],
		"NoCarriers %s, NoLines %s" % [str(nc.is_visible_in_tree()) if nc != null else "missing",
		str(nl.is_visible_in_tree()) if nl != null else "missing"], await shot("freight_empty"))
	# Cap: the first + from off starts at today's price (rounded down to a step); Apply sets the sim's cap
	var r := lever_row(pg, "freight_cap")
	if r.step == null:
		row("FAIL", "econ freight", "Cap stepper", "Step_freight_cap", "missing")
		return
	var c0: int = fr.cap
	var why := press(r.plus)
	await _frames(2)
	var shown_v := int(r.step.value)
	var step: int = pg.CAP_STEP
	var want_v: int = c0 + step if c0 > 0 else mini(maxi(step, nat / step * step), int(pg.CAP_HI))
	check(why == "" and shown_v == want_v, "econ freight", "Cap +", "stepper %d -> %d (%s)" % [c0, want_v,
		"first + starts at today's price" if c0 == 0 else "one step"], "%s stepper %d, state '%s'" % [why, shown_v,
		txt(pg, "CapState")])
	var why2 := press(r.apply)
	await ff(4)
	await _freight_back()
	var c1: int = fr.cap
	check(why2 == "" and c1 == shown_v and int((_snap().get("freight", {}) as Dictionary).get("cap", -1)) == c1, "econ freight",
		"Cap Apply", "sim cap %d -> %d, snapshot follows" % [c0, shown_v], "%s sim cap %d, status '%s'" % [why2, c1,
		_short(String(main.econ_screen.status_label.text))])
	snap = _snap()
	sf = snap.get("freight", {})
	var nat1 := int((snap.get("market", {}) as Dictionary).get("price", [])[DE.FREIGHT])
	var want_st := "No cap" if c1 <= 0 else ("Binding" if bool(sf.get("binding", false)) else
		("Holds the price" if c1 <= nat1 else "Not binding"))
	check(txt(pg, "CapState") == want_st and int(r.step.value) == c1, "econ freight", "Cap state",
		"'%s' (cap %d, price %d, binding %s), stepper keeps the sim value" % [want_st, c1, nat1, str(sf.get("binding", false))],
		"'%s', stepper %d" % [txt(pg, "CapState"), int(r.step.value)], await shot("freight_cap"))
	# Minus + Apply: one step down
	await _freight_back()
	var why3 := press(r.minus)
	await _frames(2)
	var why4 := press(r.apply)
	await ff(4)
	await _freight_back()
	check(why3 == "" and why4 == "" and int(fr.cap) == maxi(0, c1 - step), "econ freight", "Cap - / Apply",
		"sim cap %d -> %d" % [c1, maxi(0, c1 - step)], "%s%s sim cap %d" % [why3, why4, int(fr.cap)])
	# Loss cover: on, then off again
	for want_on in [true, false]:
		await _freight_back()
		var cb = fnd(pg, "Cover_freight")
		var w := press(cb)
		await ff(4)
		await _freight_back()
		var on: bool = fr.cover
		check(w == "" and on == want_on and String(cb.text) == ("Loss cover: on" if on else "Loss cover: off") and
			bool(cb.button_pressed) == on, "econ freight", "Loss cover", "sim cover -> %s, button text follows" % str(want_on),
			"%s cover=%s text '%s'" % [w, str(on), String(cb.text) if cb != null else "missing"])
	# Hook 6: a carrier (barge, its founding cash from the richest households) with one line, and one town barge line
	var co: int = fr.found(0)
	var ln_c := -1
	if co >= 0:
		ln_c = fr.add_line(co, 0, 2, 12, true)
	var ln_t: int = fr.add_line(-1, 0, 2, 12, true)
	e._snap_dirty = true
	print("GOVQA freight hook: company %d, its line %d, town line %d" % [co, ln_c, ln_t])
	await ff(4)
	await _freight_back()
	if co < 0 or ln_c < 0 or ln_t < 0:
		row("SKIP", "econ freight", "Buy out / Sell", "a carrier and a town line", "hook refused: company %d line %d town %d" % [
			co, ln_c, ln_t], await shot("freight_hook"))
		return
	var crow = fnd(pg, "Carrier_%d" % co)
	var lrow = fnd(pg, "Line_%d" % ln_c)
	var cname: String = fr.company_name(co)
	var ccell := String(crow.get_child(0).text) if crow != null else "missing"
	var lowner := String(lrow.get_child(1).text) if lrow != null else "missing"
	check(crow != null and crow.is_visible_in_tree() and ccell == cname and lowner == cname and
		not fnd(pg, "NoCarriers").is_visible_in_tree(), "econ freight", "Carrier row",
		"'%s' listed, its line run by it" % cname, "row '%s', line run by '%s'" % [ccell, lowner], await shot("freight_carrier"))
	var trow = fnd(pg, "Line_%d" % ln_t)
	check(trow != null and String(trow.get_child(1).text) == "The town", "econ freight", "Town line row", "run by 'The town'",
		"'%s'" % (String(trow.get_child(1).text) if trow != null else "missing"))
	# Buy out: the company closes, its line becomes a town line, the treasury pays fair value + 20 %
	var gov0: int = e.ledger.bal(DE.ACC_GOV)
	var why5 := press(fnd(pg, "BuyOut_%d" % co))
	await ff(4)
	var gone: bool = int(fr.co_st[co]) == fr.CO_GONE
	var lco: int = fr.ln_co[ln_c]
	crow = fnd(pg, "Carrier_%d" % co)
	lrow = fnd(pg, "Line_%d" % ln_c)
	var bo = fnd(pg, "BuyOut_%d" % co)
	check(why5 == "" and gone and lco == -1 and crow != null and String(crow.get_child(5).text) == "closed" and bo != null and
		not bo.is_visible_in_tree() and lrow != null and String(lrow.get_child(1).text) == "The town", "econ freight", "Buy out",
		"company closed, its line a town line; row says closed, button gone", "%s gone=%s line co %d, treasury %+d, row '%s', line '%s', status '%s'" % [
		why5, str(gone), lco, e.ledger.bal(DE.ACC_GOV) - gov0, String(crow.get_child(5).text) if crow != null else "missing",
		String(lrow.get_child(1).text) if lrow != null else "missing", _short(String(main.econ_screen.status_label.text))],
		await shot("freight_bought"))
	# Sell the town line: a new family company takes it over
	var n0: int = fr.co_st.size()
	var why6 := press(fnd(pg, "Sell_%d" % ln_t))
	await ff(4)
	var nco: int = fr.ln_co[ln_t]
	trow = fnd(pg, "Line_%d" % ln_t)
	var new_name: String = fr.company_name(nco) if nco >= 0 else ""
	var nrow = fnd(pg, "Carrier_%d" % nco) if nco >= 0 else null
	if why6 == "" and nco < 0 and toast_now().contains("afford"):
		row("NOEFFECT", "econ freight", "Sell", "a new carrier runs the line", "the sim refused: '%s'" % _short(toast_now()))
		return
	check(why6 == "" and nco >= n0 and int(fr.co_st[nco]) == fr.CO_ACTIVE and trow != null and
		String(trow.get_child(1).text) == new_name and nrow != null and nrow.is_visible_in_tree(), "econ freight", "Sell",
		"a new carrier runs the line; both rows say so", "%s line co %d '%s', line row '%s', status '%s'" % [why6, nco, new_name,
		String(trow.get_child(1).text) if trow != null else "missing", _short(String(main.econ_screen.status_label.text))],
		await shot("freight_sold"))
	layout("econ freight seeded", pg, main.econ_screen.panel)

func e_news() -> void:
	var pg = main.econ_screen.pages.news
	for b in pg.find_children("Filter_*", "Button", true, false):
		var why := press(b)
		await settle()
		var n := 0
		for l in pg.find_children("*", "Label", true, false):
			if l.is_visible_in_tree():
				n += 1
		check(why == "" and b.button_pressed, "econ news", String(b.name), "filter lit, list redrawn", "%s %d labels, empty '%s'" % [
			why, n, txt(pg, "Empty")])
	var first: Array = pg.find_children("Filter_*", "Button", true, false)
	if not first.is_empty():
		press(first[0])
		await settle()

# --- lane v021-statefirm: a fully state-owned company's Jobs / Pay controls (Owen 12-11: "yes") ---------------------
# Real buttons only: Firm_<id> row, Nationalise, JobsStepper/Plus, PayStepper/Plus, JobsAuto, PayAuto, PrivatiseFirm.
# One private firm per window size (1024x600, then 1280x720); the window is put back to the run's size afterwards.

func e_state_firm() -> void:
	var es = main.econ_screen
	if not es.is_open() or not es.source.layer_running("business"):
		row("SKIP", "econ statefirm", "page", "business page", "Economy window closed or layer not running")
		return
	var size0: Vector2i = root.size
	var used := {}
	for sz in [Vector2i(1024, 600), Vector2i(1280, 720)]:
		root.size = sz
		await _frames(4)
		await settle()
		await _state_firm_case(sz, used)
	root.size = size0
	await _frames(4)
	await settle()

func _sf_pick(pg, used: Dictionary):
	var snap := _snap()
	var best = null
	for f in pg.find_children("Firm_*", "Button", true, false):
		var id := int(String(f.name).substr(5))
		if used.has(id) or not f.is_visible_in_tree():
			continue
		if EUI.firm_col(snap, id, "state") != 0 or EUI.firm_col(snap, id, "status") != DE.FS_ACTIVE:
			continue
		if EUI.firm_col(snap, id, "listed") != 0:
			continue
		if best == null or EUI.firm_col(snap, id, "workers") > EUI.firm_col(snap, int(String(best.name).substr(5)), "workers"):
			best = f
	return best

## The card's staff and money lines as the page writes them, from the sim's snapshot.
func _sf_lines(snap: Dictionary, fid: int) -> Array:
	var wage := EUI.firm_col(snap, fid, "wage")
	var mkt := EUI.firm_col(snap, fid, "wage_mkt")
	var vs := (" (%s of market)" % EUI.pct(wage * DE.BP / mkt)) if mkt > 0 and wage > 0 else ""
	var wk := EUI.firm_col(snap, fid, "workers")
	var wn := EUI.firm_col(snap, fid, "want")
	var sw := ("%s staff, %s posts (%s over)" % [EUI.num(wk), EUI.num(wn), EUI.num(wk - wn)]) if wk > wn \
		else ("Staff %s of %s posts" % [EUI.num(wk), EUI.num(wn)])
	var staff := "%s, %s a day%s" % [sw, EUI.money(snap, wage), vs]
	var mon := "Cash %s, debt %s, payroll %s a day" % [EUI.money(snap, EUI.firm_col(snap, fid, "cash")),
		EUI.money(snap, EUI.firm_col(snap, fid, "debt")), EUI.money(snap, EUI.firm_col(snap, fid, "payroll"))]
	return [staff, mon]

func _state_firm_case(sz: Vector2i, used: Dictionary) -> void:
	var es = main.econ_screen
	var pg = es.pages.business
	var where := "econ statefirm %dx%d" % [sz.x, sz.y]
	await econ_page("business")
	press(fnd(pg, "View_sectors"))
	await settle()
	var img_sz := Vector2i(root.get_texture().get_size())
	check(img_sz == sz, where, "window", "the window is %dx%d" % [sz.x, sz.y], "%dx%d" % [img_sz.x, img_sz.y])
	var fb = _sf_pick(pg, used)
	if fb == null:
		row("SKIP", where, "Firm_*", "a private, unlisted, running company", "none left")
		return
	var fid := int(String(fb.name).substr(5))
	used[fid] = true
	press(fb)
	await settle()
	# Private: the Jobs/Pay row is not offered; the locked button says why on hover.
	var lk = fnd(pg, "StateCtlLocked")
	var ctl = fnd(pg, "StateFirmCtl")
	var lt := String(lk.tooltip_text) if lk != null else "<missing>"
	check(lk != null and lk.is_visible_in_tree() and lk.disabled and lt.contains("Nationalise") and
			(ctl == null or not ctl.is_visible_in_tree()), where, "StateCtlLocked (private)",
		"no Jobs/Pay row; a disabled 'Jobs & pay' button says why on hover",
		"visible=%s disabled=%s tip '%s'" % [str(lk != null and lk.is_visible_in_tree()), str(lk != null and lk.disabled),
		_short(lt)], await shot("statefirm_private_%dx%d" % [sz.x, sz.y]))
	var nt := String(fnd(pg, "Nationalise").tooltip_text) if fnd(pg, "Nationalise") != null else "<missing>"
	check(nt.contains("you can then set here"), where, "Nationalise hover", "promises you can then set its jobs and pay",
		"'%s'" % _short(nt))
	# Nationalise with the real button.
	var why := press(fnd(pg, "Nationalise"))
	await ff(2 * HOUR)
	var snap := _snap()
	ctl = fnd(pg, "StateFirmCtl")
	check(why == "" and EUI.firm_col(snap, fid, "state") == 1 and ctl != null and ctl.is_visible_in_tree() and
			EUI.firm_col(snap, fid, "ov_jobs") == -1 and EUI.firm_col(snap, fid, "ov_pay") == 0, where, "Nationalise",
		"firm #%d state-owned, the Jobs/Pay row shows, both on Auto" % fid, "%s state=%d ov_jobs=%d ov_pay=%d row=%s" % [why,
		EUI.firm_col(snap, fid, "state"), EUI.firm_col(snap, fid, "ov_jobs"), EUI.firm_col(snap, fid, "ov_pay"),
		str(ctl != null and ctl.is_visible_in_tree())], await shot("statefirm_nationalised_%dx%d" % [sz.x, sz.y]))
	if EUI.firm_col(snap, fid, "state") != 1 or ctl == null:
		return
	var jst = fnd(pg, "JobsStepper")
	var pst = fnd(pg, "PayStepper")
	var ja = fnd(pg, "JobsAuto")
	var pa = fnd(pg, "PayAuto")
	check(ja != null and pa != null and ja.button_pressed and pa.button_pressed, where, "JobsAuto / PayAuto",
		"both lit (Auto) after Nationalise", "jobs %s pay %s" % [str(ja != null and ja.button_pressed),
		str(pa != null and pa.button_pressed)])
	# Jobs: three presses of + (or - when it is already at the most posts its size allows). merge-cd: a small firm
	# (a level-1 charter farm has 2 posts) has room for fewer: press only as often as the stepper allows, at least once.
	var j0: int = int(jst.value)
	var jmax := EUI.firm_col(snap, fid, "jmax")
	var jdir := 1 if j0 + 3 <= jmax or jmax - j0 >= j0 else -1
	var jb = fnd(jst, "Plus") if jdir > 0 else fnd(jst, "Minus")
	var jn := mini(3, maxi(1, jmax - j0 if jdir > 0 else j0))
	var jwhy := ""
	for k in jn:
		jwhy += press(jb)
		await _frames(2)
	var want_j := clampi(j0 + jn * jdir, 0, jmax)
	# Pay: two presses of + (5 % each), or - at the 200 % top.
	var p0: int = int(pst.value)
	var pdir := 1 if p0 + 2 * CE.STATE_PAY_STEP <= CE.STATE_PAY_MAX else -1
	var pb = fnd(pst, "Plus") if pdir > 0 else fnd(pst, "Minus")
	var pwhy := ""
	for k in 2:
		pwhy += press(pb)
		await _frames(2)
	var want_p := clampi(p0 + 2 * pdir * CE.STATE_PAY_STEP, CE.STATE_PAY_MIN, CE.STATE_PAY_MAX)
	await ff(2 * HOUR)
	snap = _snap()
	var oj := EUI.firm_col(snap, fid, "ov_jobs")
	var op := EUI.firm_col(snap, fid, "ov_pay")
	check(jwhy == "" and oj == want_j and EUI.firm_col(snap, fid, "want") == want_j and
			String(jst.plaque.text) == EUI.num(want_j) and not ja.button_pressed and not ja.disabled, where,
		"JobsStepper/%s x%d" % [jb.name, jn], "sim posts = %s (was %s), plaque shows it, Auto unlit" % [EUI.num(want_j), EUI.num(j0)],
		"%s ov_jobs=%d posts=%d plaque '%s' auto=%s" % [jwhy, oj, EUI.firm_col(snap, fid, "want"), jst.plaque.text,
		str(ja.button_pressed)])
	check(pwhy == "" and op == want_p and String(pst.plaque.text) == EUI.pct(want_p) and not pa.button_pressed and
			not pa.disabled, where, "PayStepper/%s x2" % pb.name, "sim pay order %s (was %s), plaque shows it, Auto unlit" % [
		EUI.pct(want_p), EUI.pct(p0)], "%s ov_pay=%d plaque '%s' auto=%s status '%s'" % [pwhy, op, pst.plaque.text,
		str(pa.button_pressed), _short(String(es.status_label.text))])
	# Step two days: the company keeps the posts and pays the ordered level (or the minimum wage, if that is higher).
	await ff(2 * Defs.DAY_TICKS)
	snap = _snap()
	var wage := EUI.firm_col(snap, fid, "wage")
	var mkt := EUI.firm_col(snap, fid, "wage_mkt")
	var wbp := wage * DE.BP / mkt if mkt > 0 else 0
	var st := EUI.firm_col(snap, fid, "status")
	var ln := _sf_lines(snap, fid)
	var sh: String = await shot("statefirm_set_%dx%d" % [sz.x, sz.y])
	if st == DE.FS_ACTIVE or st == DE.FS_DISTRESS:
		check(EUI.firm_col(snap, fid, "want") == want_j and EUI.firm_col(snap, fid, "ov_jobs") == want_j, where,
			"posts after 2 days", "the company still keeps %s posts" % EUI.num(want_j), "posts %d, workers %d, status %d" % [
			EUI.firm_col(snap, fid, "want"), EUI.firm_col(snap, fid, "workers"), st], sh)
		check(wbp >= want_p - 300, where, "wage after 2 days", "one worker's day wage >= about %s of market" % EUI.pct(want_p),
			"%s a day = %s of market %s" % [EUI.money(snap, wage), EUI.pct(wbp), EUI.money(snap, mkt)], sh)
	else:
		row("UNCLEAR", where, "after 2 days", "a running company", "status %d (shut or failing): orders not checked" % st, sh)
	check(String(pg.d_staff.text) == String(ln[0]), where, "staff line",
		"card = sim: '%s'" % ln[0], "'%s'" % pg.d_staff.text, sh)
	check(String(pg.d_money.text) == String(ln[1]), where, "money line", "card = sim: '%s'" % ln[1], "'%s'" % pg.d_money.text, sh)
	var tip := String(jst.plus.tooltip_text)
	check(tip.contains("own cash") and tip.contains("bankrupt"), where, "JobsStepper hover",
		"says it pays from its own cash and what happens if it runs out", "'%s'" % _short(tip))
	layout(where + " card", pg.d_box.get_parent(), es.panel)
	# Auto with the real buttons: both orders cleared in the sim.
	var jaw := press(ja)
	await _frames(2)
	var paw := press(pa)
	await ff(2 * HOUR)
	snap = _snap()
	check(jaw == "" and paw == "" and EUI.firm_col(snap, fid, "ov_jobs") == -1 and EUI.firm_col(snap, fid, "ov_pay") == 0 and
			ja.button_pressed and pa.button_pressed, where, "JobsAuto + PayAuto", "both orders back to Auto in the sim, buttons lit",
		"%s%s ov_jobs=%d ov_pay=%d lit %s/%s" % [jaw, paw, EUI.firm_col(snap, fid, "ov_jobs"), EUI.firm_col(snap, fid, "ov_pay"),
		str(ja.button_pressed), str(pa.button_pressed)], await shot("statefirm_auto_%dx%d" % [sz.x, sz.y]))
	# Set one order again, then Privatise with the real button: it is private and both settings are Auto.
	var pf = fnd(pg, "PrivatiseFirm")
	if pf == null or not pf.is_visible_in_tree() or pf.disabled:
		row("SKIP", where, "PrivatiseFirm", "Privatise offered", "hidden or disabled")
		return
	press(fnd(jst, "Plus") if int(jst.value) < jmax else fnd(jst, "Minus"))
	await ff(2 * HOUR)
	var oj1 := EUI.firm_col(_snap(), fid, "ov_jobs")
	var ptip := String(pf.tooltip_text)
	var pfw := press(pf)
	await ff(2 * HOUR)
	snap = _snap()
	check(pfw == "" and oj1 >= 0 and EUI.firm_col(snap, fid, "state") == 0 and EUI.firm_col(snap, fid, "ov_jobs") == -1 and
			EUI.firm_col(snap, fid, "ov_pay") == 0 and ptip.contains("back to Auto"), where, "PrivatiseFirm",
		"private again; the jobs order (set to %d) is cleared to Auto; the hover said so" % oj1,
		"%s state=%d ov_jobs=%d ov_pay=%d tip '%s'" % [pfw, EUI.firm_col(snap, fid, "state"), EUI.firm_col(snap, fid, "ov_jobs"),
		EUI.firm_col(snap, fid, "ov_pay"), _short(ptip)], await shot("statefirm_privatised_%dx%d" % [sz.x, sz.y]))
