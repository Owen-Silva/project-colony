extends SceneTree
## Lane own-levers: the new controls in the running game (main.tscn) at one window size, with real clicks and drags:
## Government, Laws with the two steppers (no minister, then an Education minister, overruled and handed back) and
## Command mode's zone tool with three kinds painted. Pictures of each.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/own_levers_qa.gd --no-title -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_own_levers_qa.sh (four sizes, and the tower card by clicks_shots.gd).
## Output: "OWNLEVERS ROW <PASS|FAIL> | what | got", then "OWNLEVERS SUMMARY res=.. pass=.. fail=.. errors=.. shots=..".

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("OWNLEVERS error: %s:%d: %s" % [file, line, why if why != "" else code])

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const AreaStyle = preload("res://game/area_style.gd")
const ZoneTool = preload("res://game/zone_tool.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const Ed = preload("res://tests/test_edminister.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const EDU := 16

var main
var s
var qa
var out := "shots"
var tag := "x"
var laws_only := false          # the Laws page alone (a 320 px window: the zone part needs more room)
var errs := Errs.new()
var npass := 0
var nfail := 0
var nshot := 0

func _initialize() -> void:
	OS.add_logger(errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a == "--laws":
			laws_only = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(ok: bool, what: String, got = "") -> void:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("OWNLEVERS ROW %s | %s | %s" % ["PASS" if ok else "FAIL", what, str(got).replace("\n", " / ")])

func shot(name: String) -> void:
	await qa.wait(0.3)
	nshot += 1
	await qa.shot("own_%02d_%s_%s" % [nshot, name, tag])

func vp() -> Vector2:
	return root.get_visible_rect().size

func attach(w) -> void:
	s = w
	main.prefs.path = "user://own_levers_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()

func _run() -> void:
	await qa.frames(30)
	attach(Ed._town(43))
	await qa.wait(1.5)
	await laws()
	if not laws_only:
		var town = Sim.new()
		town.new_game(7171)
		Sandbox.setup_new(town, Sandbox.START_TOWN, true)
		attach(town)
		await qa.wait(1.5)
		await zones()
	print("OWNLEVERS SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

# --- Laws ---------------------------------------------------------------------------------------------------------

func gov_button(name: String) -> Button:
	return main.cit_ui.gov.root.find_child(name, true, false) as Button

func law_list() -> ScrollContainer:
	var g = main.cit_ui.gov
	return g.page_scroll if g.phone else g.pages.laws.find_child("LawRows", true, false).get_parent()

## The Laws rows stand in a list, on a phone the whole page is one: wheel it until the button's middle is inside the list.
## qa.scroll_into_view stops once it is inside the window, which below the list is a place where nothing can be clicked.
## A row the list's edge would cut is not drawn and takes no click (ui/whole_rows.gd): then it is wheeled on until it is whole.
func gov_scroll(b: Control) -> bool:
	var sc := law_list()
	var list: Rect2 = QaLib.rect_of(sc).intersection(Rect2(Vector2.ZERO, vp()))
	for i in 40:
		var y := QaLib.rect_of(b).get_center().y
		if y > list.position.y + 14.0 and y < list.end.y - 14.0 and _drawn(b):
			return true
		await qa.wheel(list.get_center(), y < list.get_center().y, 1)
		await qa.frames(3)
	return false

## No box around the control is hidden by the list (its alpha is 0 then).
func _drawn(c: Control) -> bool:
	var p: Node = c
	while p is Control:
		if (p as Control).modulate.a <= 0.0:
			return false
		p = p.get_parent()
	return true

## The labels of the Laws page that stand far taller than their words (a wrap at a width the page no longer has).
func too_tall() -> Array:
	var out: Array = []
	for l: Label in main.cit_ui.gov.pages.laws.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and l.size.y > (l.get_line_count() + 1) * l.get_line_height() + 40.0:
			out.append("%s %s" % [l.name, l.size])
	return out

## Scroll to a button and click it. Off the screen is a FAIL row (the panel is wider than a small window).
func gov_click(name: String) -> void:
	var b := gov_button(name)
	await gov_scroll(b)
	await qa.wait(0.2)
	var r: Rect2 = QaLib.rect_of(b)
	if not Rect2(Vector2.ZERO, vp()).encloses(r):
		print("OWNLEVERS note: %s is off the screen at %s: %s, pressed directly" % [name, tag, r])
		b.pressed.emit()
	else:
		await qa.point(r.get_center())
		await qa.frames(2)
		var on: Control = root.gui_get_hovered_control()
		if on != b:
			print("OWNLEVERS note: %s at %s: %s, the pointer is on %s" % [name, tag, r, on.get_path() if on != null else "nothing"])
			await shot("under_" + name)
		await qa.click(b)
	await qa.wait(0.5)

func laws() -> void:
	var g = main.cit_ui.gov
	await qa.tap(KEY_6)
	await qa.wait(0.4)
	check(g.is_open(), "6 opens Government", g.is_open())
	g.show_tab("laws")
	await qa.wait(0.3)
	await gov_click("SchoolUp_study_grant")
	await gov_click("SchoolUp_study_grant")
	await gov_click("SchoolUp_post_bonus")
	check(GovScreen.school_value(s, "study_grant") == 2 and GovScreen.school_value(s, "post_bonus") == 1, "+ twice and + once",
		"%d and %d" % [GovScreen.school_value(s, "study_grant"), GovScreen.school_value(s, "post_bonus")])
	await gov_click("SchoolDown_study_grant")
	check(GovScreen.school_value(s, "study_grant") == 1, "- once", GovScreen.school_value(s, "study_grant"))
	await shot("laws_no_minister")
	var off = s.colony.econ.officials
	Ed._fund(s.colony.econ)
	Ed._send(s, CE.hire_official(s.tick, "education", int(off.candidates(EDU)[0].cand)))
	await qa.wait(1.2)
	check(off.filled(EDU) and g.school_lock.row.is_visible_in_tree(), "an Education minister is named", (g.school_lock.label as Label).text)
	await gov_scroll(gov_button("SchoolUp_post_bonus"))
	await shot("laws_minister")
	for end: Array in [["laws_top", "Law_rations_off", true], ["laws_end", "Imm_closed", false]]:
		await qa.wheel(QaLib.rect_of(law_list()).get_center(), end[2], 40)
		await qa.frames(6)
		var b := gov_button(end[1])
		check(QaLib.rect_of(law_list()).encloses(QaLib.rect_of(b)) and _drawn(b), "%s: %s is whole in the list" % [end[0], end[1]], "%s in %s" % [QaLib.rect_of(b), QaLib.rect_of(law_list())])
		await shot(end[0])
	var v := GovScreen.school_value(s, "study_grant")
	var up := v < CE.SCHOOL_LEVER_MAX
	await gov_click("SchoolUp_study_grant" if up else "SchoolDown_study_grant")
	check(off.is_held(EDU, "school:study_grant") and gov_button("HandBack_school").is_visible_in_tree(), "a press overrules him", (g.school_lock.label as Label).text)
	var got: bool = await gov_scroll(gov_button("HandBack_school"))
	var hb: Rect2 = QaLib.rect_of(gov_button("HandBack_school"))
	check(got and Rect2(Vector2.ZERO, vp()).encloses(hb), "Hand back is whole on the screen", hb)
	await shot("laws_overruled")
	await gov_click("HandBack_school")
	check(not off.is_held(EDU, "school:study_grant") and not gov_button("HandBack_school").is_visible_in_tree(), "Hand back gives it back", (g.school_lock.label as Label).text)
	if tag == "1280x720":
		# the window is made smaller while the page is open: it folds into the phone list, no line keeps an old wrap
		root.size = Vector2i(1024, 768)
		await qa.wait(1.0)
		var tall := too_tall()
		check(vp() == Vector2(1024, 768) and g.phone and tall.is_empty(), "a smaller window folds the page well", "%s phone %s page %.0f tall %s" % [vp(),
			g.phone, (g.pages.laws as Control).size.y, tall.slice(0, 4)])
		await shot("laws_resized")
		root.size = Vector2i(1280, 720)
		await qa.wait(1.0)
	await qa.tap(KEY_6)
	await qa.wait(0.3)

# --- Zones --------------------------------------------------------------------------------------------------------

func ground(p: Vector2) -> Vector2:
	for r in range(0, 300, 12):
		for d: Vector2 in [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0), Vector2(-1, -1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1)]:
			var q := p + d * r
			if Rect2(Vector2.ZERO, vp()).grow(-20.0).has_point(q) and qa.ui_at(q) == null:
				return q
	print("OWNLEVERS note: no open ground near %s" % p)
	return p

func drag(a: Vector2, b: Vector2, name := "") -> void:
	await qa.press(a)
	for i in range(1, 9):
		await qa.point(a.lerp(b, i / 8.0))
	await qa.wait(0.2)
	if name != "":
		await shot(name)
		var tr: Rect2 = main.command.tag_rect
		var over: Array = main.command._tag_blocks().filter(func(r: Rect2): return r.intersects(tr))
		check(tr.has_area() and Rect2(Vector2.ZERO, vp()).encloses(tr) and over.is_empty(), "%s: the label is clear of every card" % name, "%s, goal cards %s, over it %s" % [tr, main.hud._goal_cards_rect(), over])
	await qa.release()
	await qa.wait(0.5)

func of_kind(kind: String) -> int:
	return ZoneTool.split(ZoneTool.painted(s.colony)).get(ZoneTool.z_of(kind), {}).size()

func zones() -> void:
	s.day_time = Defs.NIGHT_START / 2
	await qa.cmd_set(true)
	await qa.wait(1.0)
	var screen := Rect2(Vector2.ZERO, vp())
	var zb: Button = main.command.buttons[AreaStyle.ZONES]
	check(zb.is_visible_in_tree() and screen.encloses(QaLib.rect_of(zb)), "the Zones button is whole on the screen", QaLib.rect_of(zb))
	await qa.click(zb)
	await qa.wait(0.3)
	check(qa.cmd_tool() == "zone_homes", "a click holds Homes", qa.cmd_tool())
	for kind: String in AreaStyle.ZONE_KINDS:
		var r: Rect2 = QaLib.rect_of(main.command.zone_buttons[kind])
		check(screen.encloses(r), "%s is whole on the screen" % kind, r)
	var card: Rect2 = main.command.zone_card.get_global_rect()
	for o: Rect2 in main.command._keep_outs():
		check(not card.intersects(o), "the kinds lie clear of the rest", "%s and %s" % [card, o])
	await qa.until(func(): return String(main.hud.toast_text()) == "", 12.0)
	var z := vp()
	var spots := [["zone_homes", Vector2(0.2, 0.36), Vector2(0.4, 0.52)], ["zone_workshops", Vector2(0.45, 0.36), Vector2(0.62, 0.52)],
		["zone_farms", Vector2(0.22, 0.56), Vector2(0.42, 0.7)], ["zone_shops", Vector2(0.46, 0.56), Vector2(0.64, 0.7)]]
	for i in spots.size():
		var kind := String(spots[i][0])
		if qa.cmd_tool() != kind:
			await qa.click(main.command.zone_buttons[kind])
		await drag(ground(z * spots[i][1]), ground(z * spots[i][2]), ["zone_homes_drag", "", "zone_drag", ""][i])
		check(of_kind(kind) > 0, "a drag paints " + kind, of_kind(kind))
		if i == 2:
			await shot("zone_three_kinds")
	await shot("zone_four_kinds")
	s.day_time = Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
	await qa.wait(1.0)
	await shot("zone_night")
	s.day_time = Defs.NIGHT_START / 2
	await qa.click(main.command.zone_buttons[AreaStyle.ZONE_CLEAR])
	var n := of_kind("zone_homes")
	await drag(ground(z * Vector2(0.2, 0.36)), ground(z * Vector2(0.3, 0.45)), "zone_clear_drag")
	check(of_kind("zone_homes") < n, "Clear takes paint away", "%d to %d" % [n, of_kind("zone_homes")])
	await qa.click(zb)
	check(qa.cmd_tool() == "" and not main.command.zone_card.visible, "Zones again puts it away", qa.cmd_tool())
	await shot("zone_away")
	await qa.cmd_set(false)
