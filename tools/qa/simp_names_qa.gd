extends SceneTree
## Lane v021-simp-names: click-through QA of the naming / findability fixes in the running game (main.tscn), through
## REAL controls only: keys are InputEventKey events (Input.parse_input_event), buttons get the `pressed` signal a
## click fires (a hidden or disabled button is never pressed: reported). World set-up (placing a finished Town Hall)
## is state, the charter itself is signed through the Town Hall panel's Sign / Confirm buttons, like govqa.
##
##   1. survival world (citizens off, main's own new world): slot 6 is "Economy"; 6 and G show its lock hint; Y does
##      nothing; the Controls card (More > Controls > More keys) says "6 Economy (G)"; the map's key card has the
##      squad-letters note; More > "Ask the helper (F4)" opens the helper; "How this works" folds the privacy text.
##      Then the charter: 6 opens the Economy window, G closes it, Y still does nothing.
##   2. citizens world before the charter (govqa's town): slot 6 is "Government"; 6 / G open and close Government;
##      Y and the title row's "Economy (Y)" refuse with the lock (toast / Economy tab); the Controls card says
##      "6 Government (G)" and "Y the Economy window"; the People screen's renamed rows and the wrapped Why lines.
##   3. the same town chartered: Y opens / closes the Economy window, also over the map; "Economy (Y)" opens it from
##      Government; the charter panel names "Economy window (Y".
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/simp_names_qa.gd -- --out=shots
## Cloud: tools/qa/cloud_simp_names.sh. Prints "SIMPNAMES PASS|FAIL | <what> | <got>" lines, "SIMPNAMES SHOT <png>",
## "SIMPNAMES SUMMARY pass=.. fail=.. errors=.." and exits 0 only when fail == 0 and errors == 0.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const T = preload("res://tests/test_citizens_charter.gd")
const HelperPanel = preload("res://ui/helper/helper_panel.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const GameTheme = preload("res://ui/game_theme.gd")

const SETTLE_S := 0.6

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("SIMPNAMES error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots"
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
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
		while k < 900 and int(s.tick) < until:
			s.step()
			k += 1
		s.paused = true
		await process_frame
	await settle()

func check(ok: bool, what: String, got: String) -> bool:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("SIMPNAMES %s | %s | %s" % ["PASS" if ok else "FAIL", what, got.replace("\n", " / ")])
	return ok

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("simp_%02d_%s.png" % [nshot, name])
	img.save_png(p)
	print("SIMPNAMES SHOT %s %s" % [p, img.get_size()])

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame
	await settle()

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
	b.pressed.emit()
	await settle()
	return ""

func srect(c: Control) -> Rect2:
	var xf: Transform2D = c.get_global_transform_with_canvas()
	return Rect2(xf.origin, c.size * xf.get_scale())

## Every visible Label / Button with text under scope: on screen, inside `panel`, not trimmed (an unwrapped line wider
## than its box), no two overlapping. "" when clean.
func layout_bad(scope: Control, panel: Control) -> String:
	var vr: Rect2 = root.get_visible_rect().grow(1)
	var pr: Rect2 = srect(panel).grow(2)
	var leaves: Array = []
	var bad: Array = []
	var stack: Array = [scope]
	while not stack.is_empty():
		var n = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if not (n is Control) or not n.is_visible_in_tree():
			continue
		if not ((n is Label) or (n is Button)) or String(n.text).strip_edges() == "":
			continue
		var r := srect(n)
		var sv := _scroll_view(n)
		if sv.size != Vector2.ZERO:
			if not sv.intersects(r):
				continue                 # scrolled out of view: not on screen, not a fault
			r = sv.intersection(r)       # what shows of a row scrolled half out
		leaves.append([n, r])
		if not vr.encloses(r):
			bad.append("off-screen %s" % n.name)
		elif not pr.encloses(r):
			bad.append("outside panel %s %s" % [n.name, r])
		var f: Font = n.get_theme_font(&"font")
		var fs: int = n.get_theme_font_size(&"font_size")
		if f != null and not ((n is Label) and (n.autowrap_mode != TextServer.AUTOWRAP_OFF or n.clip_text)):
			var w := 0.0
			for ln in String(n.text).split("\n"):
				w = maxf(w, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
			if w > n.size.x - (16.0 if n is Button else 0.0) + 1.0:
				bad.append("trimmed %s '%s' (%d > %d)" % [n.name, String(n.text).left(24), int(w), int(n.size.x)])
		if (n is Label) and n.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING and n.autowrap_mode != TextServer.AUTOWRAP_OFF \
				and n.get_line_count() > n.get_visible_line_count():
			bad.append("cut lines %s" % n.name)
	for i in leaves.size():
		for j in range(i + 1, leaves.size()):
			var a: Rect2 = leaves[i][1]
			var b: Rect2 = leaves[j][1]
			if a.grow(-1).intersects(b.grow(-1)) and not leaves[i][0].is_ancestor_of(leaves[j][0]) \
					and not leaves[j][0].is_ancestor_of(leaves[i][0]):
				bad.append("overlap %s / %s" % [leaves[i][0].name, leaves[j][0].name])
	return "; ".join(bad.slice(0, 8))

## The screen rect of the ScrollContainer `n` sits in (an empty Rect2 when none). A clip_text Label is a deliberate
## one-line strip (its tooltip holds the whole text): not "trimmed".
func _scroll_view(n: Control) -> Rect2:
	var p = n.get_parent()
	while p != null:
		if p is ScrollContainer:
			return srect(p)
		p = p.get_parent()
	return Rect2()

func slot6_name() -> String:
	return String(main.menus.entry(main.menus.slot_of("economy")).get("name", ""))

func hint_text() -> String:
	return String(main.menu_bar.hint_label.text).replace("\n", " ") if main.menu_bar.hint_box.visible else ""

func toast_text() -> String:
	return String(main.hud._toast_label.text) if main.hud.toast_box.visible else ""

## Closes whatever is open with Esc (never on an empty world: Esc there opens the pause menu).
func close_all() -> void:
	for i in 4:
		var any: bool = main._modal() or main.menus.open_slot() >= 0 or main.hud_survival.help.visible \
			or (main.cit_ui != null and (main.cit_ui.gov.is_open() or main.cit_ui.people.is_open()))
		if not any:
			break
		if main.hud.menu_open():
			await press(main.hud._resume)
		else:
			await key(KEY_ESCAPE)

func place_hall() -> void:
	var c = s.colony
	if Charter.hall_done(c):
		return
	c.tech.unlock("civics")
	var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
	var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
	if hid != 0:
		c.debug_complete(hid)

## Signs through the Town Hall panel's real Sign / Confirm buttons; returns the charter panel (for its text).
func sign_charter(where: String):
	var c = s.colony
	var hid := 0
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hid = int(b.id)
	main.select_building(hid)
	await settle()
	var hc = main.hud_colony
	var why: String = await press(fnd(hc, "SignCharter"))
	var why2: String = await press(fnd(hc, "ConfirmCharter"))
	await ff(Defs.DAY_TICKS)
	check(hid != 0 and why == "" and why2 == "" and Charter.chartered(c), where + ": charter signed (Sign + Confirm)",
		"hall=%d %s/%s chartered=%s" % [hid, why, why2, str(Charter.chartered(c))])
	return hc

## More (key 9) > the item `action`.
func more(action: String) -> String:
	await key(KEY_9)
	if not main.menu_bar.more_open():
		return "More did not open"
	return await press(main.menu_bar.more_buttons.get(action))

## More > Controls, then "More keys" when the card shows the starter list. Returns the card's text.
func controls_card() -> String:
	var why: String = await more("help")
	if why != "":
		return "<More > Controls: %s>" % why
	var hs = main.hud_survival
	if not hs.help_full:
		await press(hs.help_more)
	return String(hs.help_label.text) if hs.help.visible else "<card hidden>"

# --- Run --------------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	s = main.sim
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.mouse_override = Vector2(4, 4)
	await settle()
	await survival_pass()
	await citizens_pass()
	print("SIMPNAMES SUMMARY pass=%d fail=%d errors=%d shots=%d" % [npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

func survival_pass() -> void:
	var W := "survival"
	check(not UiApi.on(s) and main.playing, W + ": a survival world (citizens off) is playing", "cit_on=%s playing=%s" % [
		str(UiApi.on(s)), str(main.playing)])
	check(slot6_name() == "Economy", W + ": slot 6 is named Economy", slot6_name())
	await key(KEY_6)
	var h6 := hint_text()
	check(h6.begins_with("Economy:") and not main.econ_screen.is_open(), W + ": key 6 before the charter shows Economy's lock hint", h6)
	await shot("survival_6_locked")
	main.menu_bar.hint_label.text = ""      # the bubble stays up HINT_S: G must write it again
	await key(KEY_G)
	var hg := hint_text()
	check(hg.begins_with("Economy:") and not main.econ_screen.is_open(), W + ": G before the charter shows the same hint", hg)
	await settle()
	var t0 := toast_text()
	await key(KEY_Y)
	check(not main.econ_screen.is_open() and toast_text() == t0 and not main._modal(), W + ": Y does nothing (not a survival key)",
		"econ=%s toast='%s'" % [str(main.econ_screen.is_open()), toast_text()])
	# Controls card
	var card: String = await controls_card()
	check(card.contains("6 Economy (G)") and not card.contains("Government") and not card.contains("Y the Economy"),
		W + ": Controls card names slot 6 Economy (G)", card.left(400))
	for head in SurvivalHud.HELP_HEADS:
		check(card.contains(String(head) + "\n"), W + ": Controls card has the heading " + String(head), "")
	check(card.contains("F4 ask the helper"), W + ": Controls card keeps F4 ask the helper", "")
	var cb := layout_bad(main.hud_survival.help, main.hud_survival.help)
	check(cb == "", W + ": Controls card fits (no trim / overlap)", cb)
	var hr := srect(main.hud_survival.help)
	check(root.get_visible_rect().encloses(hr), W + ": Controls card on screen at %s" % str(root.get_visible_rect().size), str(hr))
	await shot("survival_controls")
	await close_all()
	# Map key card
	await key(KEY_M)
	var mv = main.map_view
	var kp: Control = fnd(mv, "MapKeys")
	var last := ""
	if mv.visible and mv._key_labels.size() >= 2:
		last = "%s | %s" % [mv._key_labels[-2].text, mv._key_labels[-1].text]
	check(mv.visible and last == "G F E B H X | squads: map only", W + ": map key card ends with the squad-letters note", last)
	if kp != null:
		var kb := layout_bad(kp, kp)
		check(kb == "" and root.get_visible_rect().encloses(srect(kp)), W + ": map key card fits", kb + " " + str(srect(kp)))
		var vs: Vector2 = root.get_visible_rect().size
		var pack_right: float = vs.x * 0.5 + 131.0 * float(GameTheme.scale_for(vs))   # colony_hud's Pack box right edge
		check(srect(kp).position.x >= pack_right, W + ": map key card clear of the Pack box (right edge %.0f)" % pack_right, str(srect(kp)))
	await shot("survival_map_legend")
	await close_all()
	# More > Ask the helper
	var hp = main.helper
	var why: String = await more("helper")
	check(why == "" and hp != null and hp.is_open(), W + ": More > Ask the helper (F4) opens the helper",
		"%s open=%s label='%s'" % [why, str(hp != null and hp.is_open()), str(main.menu_bar.more_buttons.get("helper").text) if main.menu_bar.more_buttons.has("helper") else "?"])
	if hp != null and hp.is_open():
		var hb: Button = fnd(hp.root, "HelperHowItWorks")
		var pl: Label = hp.privacy_label
		check(hb != null and hb.is_visible_in_tree() and not pl.visible, W + ": helper privacy folded by default behind How this works",
			"button=%s privacy visible=%s" % [hb.text if hb != null else "missing", str(pl.visible)])
		await shot("helper_folded")
		var w2: String = await press(hb)
		check(w2 == "" and pl.is_visible_in_tree() and pl.text == HelperPanel.PRIVACY_TEXT, W + ": How this works shows the privacy text word for word",
			"%s visible=%s same=%s" % [w2, str(pl.is_visible_in_tree()), str(pl.text == HelperPanel.PRIVACY_TEXT)])
		var pb := layout_bad(hp.panel, hp.panel)
		check(pb == "" and root.get_visible_rect().encloses(srect(hp.panel)), W + ": helper panel fits with the text shown", pb)
		await shot("helper_how_open")
		var w3: String = await press(hb)
		check(w3 == "" and not pl.visible, W + ": How this works again folds it", "visible=%s" % str(pl.visible))
		await key(KEY_F4)
		check(not hp.is_open(), W + ": F4 closes the helper", "open=%s" % str(hp.is_open()))
		await key(KEY_F4)
		check(hp.is_open(), W + ": F4 opens the helper (the same panel)", "open=%s" % str(hp.is_open()))
		await close_all()
	# Chartered survival world: 6 opens the Economy window, G closes it, Y never does anything
	place_hall()
	await settle()
	await sign_charter(W)
	main.deselect()
	await settle()
	await key(KEY_6)
	check(main.econ_screen.is_open(), W + ": chartered: key 6 opens the Economy window", "econ=%s" % str(main.econ_screen.is_open()))
	await shot("survival_econ_6")
	await key(KEY_G)
	check(not main.econ_screen.is_open(), W + ": G closes it", "econ=%s" % str(main.econ_screen.is_open()))
	await key(KEY_G)
	check(main.econ_screen.is_open(), W + ": G opens it", "econ=%s" % str(main.econ_screen.is_open()))
	await key(KEY_Y)
	check(main.econ_screen.is_open(), W + ": Y does not close it (no survival meaning)", "econ=%s" % str(main.econ_screen.is_open()))
	await close_all()
	await key(KEY_Y)
	check(not main.econ_screen.is_open(), W + ": chartered: Y still opens nothing", "econ=%s" % str(main.econ_screen.is_open()))
	await close_all()

func citizens_pass() -> void:
	var W := "citizens"
	HostColony.jobs_new_worlds = true
	s = T._town(T.SEED)
	HostColony.jobs_new_worlds = false
	place_hall()
	main._attach(s)
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	s.paused = true
	await _frames(40)            # cit_ui's 0.5 s sync timer swaps slot 6
	await settle()
	var gov = main.cit_ui.gov
	check(UiApi.on(s) and slot6_name() == "Government", W + ": slot 6 is named Government", "cit_on=%s name=%s" % [str(UiApi.on(s)), slot6_name()])
	await key(KEY_6)
	check(gov.is_open() and not main.econ_screen.is_open(), W + ": key 6 opens Government", "gov=%s" % str(gov.is_open()))
	var eh: Button = gov.econ_header_button
	check(eh != null and eh.is_visible_in_tree() and eh.text == "Economy (Y)", W + ": Government's title row shows Economy (Y)",
		eh.text if eh != null else "missing")
	var gb := layout_bad(gov.panel, gov.panel)
	check(gb == "", W + ": Government panel fits with the new button", gb)
	await shot("cit_gov_header")
	await key(KEY_G)
	check(not gov.is_open(), W + ": G closes Government", "gov=%s" % str(gov.is_open()))
	await key(KEY_G)
	check(gov.is_open(), W + ": G opens Government", "gov=%s" % str(gov.is_open()))
	var w1: String = await press(eh)
	check(w1 == "" and gov.is_open() and gov.current == "economy" and not main.econ_screen.is_open(),
		W + ": before the charter Economy (Y) shows the Economy tab's lock note", "%s current=%s econ=%s" % [w1, gov.current,
		str(main.econ_screen.is_open())])
	await shot("cit_econ_header_locked")
	await close_all()
	await key(KEY_Y)
	var ty := toast_text()
	check(not main.econ_screen.is_open() and ty.begins_with("Economy:"), W + ": before the charter Y says what unlocks the Economy window", ty)
	await shot("cit_y_locked")
	await close_all()
	# Controls card
	var card: String = await controls_card()
	check(card.contains("6 Government (G)") and card.contains("Y the Economy window") and not card.contains("6 Economy (G)"),
		W + ": Controls card names 6 Government (G) and Y the Economy window", card.left(400))
	var cb := layout_bad(main.hud_survival.help, main.hud_survival.help)
	check(cb == "" and root.get_visible_rect().encloses(srect(main.hud_survival.help)), W + ": Controls card fits", cb)
	await shot("cit_controls")
	await close_all()
	# People screen
	await ff(Defs.DAY_TICKS)      # the families have made plans and have reasons to show
	var ps = main.cit_ui.people
	await key(KEY_4)
	check(ps.is_open(), W + ": key 4 opens People", "people=%s" % str(ps.is_open()))
	var fam: Button = null
	for b in fnd(ps.root, "List").find_children("Family_*", "Button", true, false):
		fam = b
		break
	var wf: String = await press(fam)
	var heads := "%s / %s / %s" % [_t(ps.root, "H_plan"), _t(ps.root, "H_goods"), _t(ps.root, "H_owns")]
	check(wf == "" and heads == "Doing next / Stock / Buildings", W + ": People rows read Doing next / Stock / Buildings", wf + " " + heads)
	var why_box: Control = fnd(ps.root, "Why")
	var nwrap := 0
	var nwhy := 0
	if why_box != null:
		for l in why_box.find_children("*", "Label", true, false):
			if l.is_visible_in_tree() and String(l.text).length() > 0:
				nwhy += 1
				if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
					nwrap += 1
	check(nwhy > 0, W + ": the Why list has lines", "%d lines, %d wrapping" % [nwhy, nwrap])
	var pb := layout_bad(ps.panel, ps.panel)
	check(pb == "", W + ": People screen fits at %s (no cut Why line, no overlap)" % str(root.get_visible_rect().size), pb)
	await shot("cit_people")
	await close_all()
	# Chartered: Y, Economy (Y), Y on the map, the charter panel's text
	var hc = await sign_charter(W)
	var cp_txt := ""
	for l in hc.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and String(l.text).contains("Signed."):
			cp_txt = l.text
	check(cp_txt.contains("Economy window (Y"), W + ": the charter panel points to the Economy window (Y)", cp_txt)
	await shot("cit_charter_panel")
	main.deselect()
	await settle()
	await key(KEY_Y)
	check(main.econ_screen.is_open() and not gov.is_open(), W + ": chartered: Y opens the Economy window", "econ=%s" % str(main.econ_screen.is_open()))
	await shot("cit_y_econ")
	await key(KEY_Y)
	check(not main.econ_screen.is_open(), W + ": Y again closes it", "econ=%s" % str(main.econ_screen.is_open()))
	await key(KEY_G)
	check(gov.is_open() and not main.econ_screen.is_open(), W + ": chartered: G still opens Government", "gov=%s" % str(gov.is_open()))
	var w2: String = await press(gov.econ_header_button)
	check(w2 == "" and main.econ_screen.is_open() and not gov.is_open(), W + ": Economy (Y) opens the Economy window (Government closes)",
		"%s econ=%s gov=%s" % [w2, str(main.econ_screen.is_open()), str(gov.is_open())])
	await key(KEY_G)
	check(not main.econ_screen.is_open(), W + ": G closes the Economy window", "econ=%s" % str(main.econ_screen.is_open()))
	await key(KEY_6)
	var ob: Button = fnd(gov.root, "OpenEcon")
	await press(fnd(gov.root, "Tab_economy"))
	check(ob != null and ob.is_visible_in_tree() and ob.text == "Open the Economy window (Y)", W + ": the Economy tab's button names Y",
		ob.text if ob != null else "missing")
	await shot("cit_econ_tab")
	await close_all()
	await key(KEY_M)
	check(main.map_view.visible, W + ": M opens the map", "map=%s" % str(main.map_view.visible))
	await key(KEY_Y)
	check(main.econ_screen.is_open(), W + ": Y works on the map too", "econ=%s map=%s" % [str(main.econ_screen.is_open()), str(main.map_view.visible)])
	await shot("cit_y_from_map")
	await close_all()

func _t(scope: Node, nm: String) -> String:
	var n = fnd(scope, nm)
	return String(n.text) if n != null and "text" in n else "<missing %s>" % nm
