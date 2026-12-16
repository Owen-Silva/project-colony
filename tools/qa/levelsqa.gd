extends SceneTree
## v0.2.4 LV-D: the building levels UI driven through its REAL controls in the running game (main.tscn), the govqa way:
## a building is selected the way a click selects it (main.select_building), the panel's Upgrade / Cancel buttons, the
## build dock's Level chips (key 1 opens Build mode) and the tech screen's Stage tabs (R) are fired with the same
## `pressed` signal a click fires (a disabled or hidden button is never pressed: it is reported). Never sends a sim
## command itself. After each press the sim is stepped and both are checked: the sim's state AND the text the panel
## then shows, rebuilt here from sim/levels.gd (beds, workers, goods, work, the refusal reason word for word).
##
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/levelsqa.gd -- --out=shots --tag=1280x720
## Cloud: tools/qa/cloud_levelsqa.sh (xvfb so the real UI draws).
## Output: "LEVELSQA ROW <PASS|FAIL> | <where> | <control> | <should> | <got> | <shot>", then
## "LEVELSQA SUMMARY res=.. pass=.. fail=.. errors=.. shots=..". Exit 0 when fail == 0 and errors == 0.
## Hooks (state set directly, said in a row): a house set on fire, a family owner on one house, one house turned into an
## L2 stone house, Sandbox + Instant build.

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("LEVELSQA error: %s:%d: %s" % [file, line, why if why != "" else code])

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")
const Contract = preload("res://ui/contract.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const LV = preload("res://tests/test_levels_sim.gd")

const SEED := 7171
const SETTLE_S := 0.4

var main
var s
var c
var h: Vector2i
var out := "shots"
var tag := "x"
var errs := Errs.new()
var npass := 0
var nfail := 0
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

# --- Plumbing -----------------------------------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func settle() -> void:
	await _frames(2)
	await create_timer(SETTLE_S).timeout
	await _frames(2)

## Steps the sim n ticks (held paused), then lets the panels poll.
func ff(n: int) -> void:
	for i in n:
		s.step()
	await settle()

func check(ok: bool, where: String, control: String, should: String, got: String) -> bool:
	if ok:
		npass += 1
	else:
		nfail += 1
	print("LEVELSQA ROW %s | %s | %s | %s | %s | %s" % ["PASS" if ok else "FAIL", where, control, should,
		got.replace("\n", " / "), last_shot])
	return ok

func shot(name: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	nshot += 1
	var p := out.path_join("levelsqa_%02d_%s_%s.png" % [nshot, name, tag])
	img.save_png(p)
	last_shot = p.get_file()
	print("LEVELSQA SHOT %s %s" % [p, img.get_size()])

## Fires a button the way a click does ("" = pressed) or says why it could not be clicked.
func press(b) -> String:
	if b == null:
		return "missing"
	if not b.is_visible_in_tree():
		return "hidden"
	if b.disabled:
		return "disabled"
	if b.toggle_mode:
		b.set_pressed_no_signal(not b.button_pressed)
		b.toggled.emit(b.button_pressed)
	b.pressed.emit()
	return ""

func key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame

func lp():
	return main.hud_colony.levels

func lines() -> Array:
	return Array(String(lp().info.text).split("\n"))

func has_line(want: String) -> bool:
	return lines().has(want)

## The goods of a step as the panel must word them, from the sim's own numbers.
func goods_want(cost: Array) -> String:
	var parts: Array = []
	for r in cost.size():
		if int(cost[r]) > 0:
			parts.append("%d %s (have %d)" % [int(cost[r]), Defs.RES_NAMES[r], LevelsPanel._have(c, r)])
	return "free" if parts.is_empty() else ", ".join(parts)

func select(id: int) -> void:
	main.select_building(id)
	await settle()

# --- Run ----------------------------------------------------------------------------------------------------------

func _run() -> void:
	await _frames(30)
	var r: Array = LV._arena(SEED)
	s = r[0]
	c = r[1]
	h = r[2]
	var a = LV._built(c, h, "house", 12, 12)
	var p = LV._built(c, h, "house", 17, -2)
	var sh = LV._built(c, h, "house", 12, 4)
	if sh != null:                       # hook: an L2 stone house (as tests/test_levels_view.gd), L3 waits on research
		sh.lv = 2
		sh.kind = "stone_house"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main._set_zoom(0.75)
	main.mouse_override = Vector2(4, 4)
	s.paused = true
	print("LEVELSQA world seed=%d tick=%d house=%s private=%s stone=%s" % [SEED, s.tick, str(a != null), str(p != null), str(sh != null)])
	if a == null or p == null or sh == null:
		check(false, "setup", "-", "three buildings placed", "a=%s p=%s sh=%s" % [a != null, p != null, sh != null])
		_finish()
		return
	await panel_public(a)
	await panel_upgrade_cancel(a)
	await panel_blocked_fire(a)
	await panel_blocked_research(sh)
	await panel_private(p)
	await sandbox_instant(a)
	await panel_works_fold()
	await dock_picker()
	await tech_pages()
	_finish()

func _finish() -> void:
	print("LEVELSQA SUMMARY res=%s pass=%d fail=%d errors=%d shots=%d" % [tag, npass, nfail, errs.count, nshot])
	quit(0 if nfail == 0 and errs.count == 0 else 1)

# --- Building panel -----------------------------------------------------------------------------------------------

func panel_public(a) -> void:
	var w := "panel/public"
	await select(int(a.id))
	await shot("panel_public")
	var P = lp()
	check(P.visible, w, "select a house", "levels section shown", str(P.visible))
	check(String(main.hud_colony._title.text) == Levels.level_name("house", 1) and String(P.badge.text) == "L1"
		and P.badge.is_visible_in_tree(), w, "title", "L1 badge + level name",
		"%s / %s" % [P.badge.text, main.hud_colony._title.text])
	check(String(P.head.text) == "Level 1 of %d" % Levels.max_level("house"), w, "head", "Level 1 of max", String(P.head.text))
	check(has_line("Public. Next: L2 " + Levels.level_name("house", 2)), w, "owner + next", "Public. Next: L2 named", String(P.info.text))
	check(not String(P.info.text).contains("[yes]") and not String(P.info.text).contains("Owner: the town"), w, "plain words",
		"no [yes] / Owner: the town", String(P.info.text))
	check(has_line("Beds %d -> %d" % [Levels.beds("house", 1), Levels.beds("house", 2)]), w, "beds", "sim beds now -> next",
		String(P.info.text))
	var gw := goods_want(Levels.step_cost("house", 2))
	var cw := "Costs: %s, %d work" % [gw, Levels.step_work("house", 2)]
	check(has_line(cw), w, "goods + work", cw, String(P.info.text))
	var why: String = Levels.can_upgrade(c, a, 2)
	check(why == "" and not P.up_btn.disabled and String(P.up_btn.text) == "Upgrade to level 2" and not P.why.visible, w,
		"Upgrade button", "live, no red line (sim: '%s')" % why, "%s disabled=%s" % [P.up_btn.text, str(P.up_btn.disabled)])

func panel_upgrade_cancel(a) -> void:
	var w := "panel/upgrade"
	var P = lp()
	var pr := press(P.up_btn)
	await ff(3)
	check(pr == "" and int(a.get("up", 0)) == 2, w, "press Upgrade", "the sim starts L1 -> L2", "press='%s' up=%s" % [pr, str(a.get("up", "-"))])
	await ff(30)
	await shot("panel_upgrading")
	check(String(P.head.text) == "Upgrading to L2 " + Levels.level_name("house", 2), w, "head", "Upgrading to L2 ..", String(P.head.text))
	var pct := clampi(int(a.get("up_prog", 0)) / maxi(1, Levels.step_work("house", 2)), 0, 100)
	check(has_line("Work done: %d%%" % pct), w, "progress", "Work done: %d%% (sim up_prog)" % pct, String(P.info.text))
	var dl: Array = a.get("up_dl", [])
	var cost: Array = Levels.step_cost("house", 2)
	var want: Array = []
	for r in cost.size():
		if int(cost[r]) > 0:
			want.append("%d/%d %s" % [int(dl[r]) if r < dl.size() else 0, int(cost[r]), Defs.RES_NAMES[r]])
	check(has_line("Goods: " + ", ".join(want)), w, "delivered", "Goods: " + ", ".join(want), String(P.info.text))
	check(has_line("It keeps working at level 1 until then."), w, "keeps working", "said", String(P.info.text))
	check(P.cancel_btn.is_visible_in_tree() and not P.up_btn.is_visible_in_tree(), w, "buttons", "Cancel shown, no Upgrade",
		"cancel=%s up=%s" % [str(P.cancel_btn.visible), str(P.up_btn.visible)])
	pr = press(P.cancel_btn)
	await ff(3)
	check(pr == "" and not a.has("up") and Levels.lv(a) == 1, w, "press Cancel", "the sim stops the step, still L1",
		"press='%s' up=%s lv=%d" % [pr, str(a.has("up")), Levels.lv(a)])
	check(P.up_btn.is_visible_in_tree() and not P.up_btn.disabled and not P.cancel_btn.is_visible_in_tree(), w, "after Cancel",
		"Upgrade live again", String(P.up_btn.text))

func panel_blocked_fire(a) -> void:
	var w := "panel/blocked"
	a.fire = 40                          # hook: the house burns
	await ff(1)
	await select(int(a.id))
	var P = lp()
	var why: String = Levels.can_upgrade(c, a, 2)
	await shot("panel_blocked_fire")
	check(why != "" and String(P.why.text) == "Can't upgrade: " + why and P.why.visible, w, "red line (hook: fire)",
		"the sim's reason word for word: " + why, String(P.why.text))
	var pr := press(P.up_btn)
	await ff(2)
	check(pr == "disabled" and not a.has("up"), w, "press greyed Upgrade", "can't be pressed, nothing starts",
		"press='%s' up=%s" % [pr, str(a.has("up"))])
	a.erase("fire")
	await ff(1)

func panel_blocked_research(sh) -> void:
	var w := "panel/research"
	await select(int(sh.id))
	var P = lp()
	var why: String = Levels.can_upgrade(c, sh, 3)
	var gate: String = Levels.gate_tech("stone_house", 3)
	await shot("panel_blocked_research")
	check(why != "" and String(P.why.text) == "Can't upgrade: " + why, w, "red line", "sim: " + why, String(P.why.text))
	if gate != "" and not c.tech.unlocked(gate):
		var cross: String = LevelsPanel.CROSS + " %s researched" % c.tech.name_of(gate)
		check(String(P.info.text).contains("What it needs: ") and String(P.info.text).contains(cross), w, "needs line", cross,
			String(P.info.text))
	check(P.up_btn.disabled, w, "Upgrade", "greyed", str(P.up_btn.disabled))

func panel_private(p) -> void:
	var w := "panel/private"
	p.own = 1                            # hook: a family owns this house
	await ff(1)
	await select(int(p.id))
	var P = lp()
	var d: Dictionary = Growth.desirability(c, p)
	await shot("panel_private")
	check(String(P.info.text).begins_with("Family-owned. Next: L") and has_line("The owners upgrade it when it pays."), w, "who decides", "owners line",
		String(P.info.text))
	check(has_line("Land value %d of %d" % [int(d.score), int(d.need)]), w, "land value",
		"Land value %d of %d (desirability)" % [int(d.score), int(d.need)], String(P.info.text))
	check(not P.up_btn.is_visible_in_tree() and not P.cancel_btn.is_visible_in_tree(), w, "buttons", "none (families decide)",
		"up=%s cancel=%s" % [str(P.up_btn.visible), str(P.cancel_btn.visible)])

func sandbox_instant(a) -> void:
	var w := "panel/sandbox"
	c.sandbox = true                     # hook: Sandbox with Instant build (doc 3.11)
	c.instant_build = true
	await ff(1)
	await select(int(a.id))
	var P = lp()
	var pr := press(P.up_btn)
	await ff(3)
	check(pr == "" and Levels.lv(a) == 2 and not a.has("up"), w, "press Upgrade (instant build)", "L2 at once",
		"press='%s' lv=%d up=%s" % [pr, Levels.lv(a), str(a.has("up"))])
	check(String(P.head.text) == "Level 2 of %d" % Levels.max_level("house") and String(P.badge.text) == "L2",
		w, "panel after", "Level 2, badge L2", "%s / %s" % [P.head.text, P.badge.text])
	await shot("panel_sandbox_l2")
	c.sandbox = false
	c.instant_build = false
	main.deselect()

## A works building (machine shop): its panel is full at 1280x720, so the details start folded behind the badge.
func panel_works_fold() -> void:
	var w := "panel/works"
	var b: Dictionary = c._new_building("machine_shop", posmod(h.x + 20, Defs.WORLD_W), h.y + 20)
	b.done = true
	c._add_building(b)
	await ff(1)
	await select(int(b.id))
	var P = lp()
	var at := Levels.lv(b)
	check(P.badge.is_visible_in_tree() and String(P.badge.text) == "L%d" % at and not P.visible, w, "select a machine shop",
		"badge L%d, details folded" % at, "badge=%s '%s' details=%s" % [P.badge.is_visible_in_tree(), P.badge.text, P.visible])
	check(String(main.hud_colony._title.text) == Levels.level_name("machine_shop", at), w, "title", "level name",
		String(main.hud_colony._title.text))
	var view: Rect2 = root.get_visible_rect().grow(1)
	var pr0: Rect2 = main.hud_colony.panel.get_global_rect()
	check(view.encloses(pr0), w, "folded panel", "on screen", "%s in %s" % [pr0, view])
	var pr := press(P.badge)
	await settle()
	check(pr == "" and P.is_visible_in_tree() and String(P.head.text) == "Level %d of %d" % [at, Levels.max_level("machine_shop")],
		w, "press the L badge", "details shown", "press='%s' shown=%s head='%s'" % [pr, P.is_visible_in_tree(), P.head.text])
	await shot("panel_works_open")
	pr = press(P.badge)
	await settle()
	check(pr == "" and not P.visible and P.badge.is_visible_in_tree(), w, "press it again", "details folded",
		"press='%s' shown=%s" % [pr, P.visible])
	await shot("panel_works_folded")
	main.deselect()

# --- Build dock level picker --------------------------------------------------------------------------------------

func dock_picker() -> void:
	var w := "dock/levels"
	await key(KEY_1)
	await _frames(40)
	var dock = main.build_mode.dock
	check(dock != null and dock.is_visible_in_tree(), w, "key 1", "Build mode dock shown", str(dock != null))
	if dock == null:
		return
	var want := ""
	for pr in dock.place_levels("homes"):
		if Contract.locked_text(s, String(pr[0])) == "":
			want = String(pr[0])
	check(dock.family_shown("homes") == want, w, "default level", "highest unlocked: " + want, dock.family_shown("homes"))
	var row: Control = dock.rows[dock.family_shown("homes")]
	dock.scroll.ensure_control_visible(row)
	await _frames(3)
	await shot("dock_level_picker")
	var chips: Array = dock._chips[dock.family_shown("homes")]
	var pr0 := press(chips[0][0])
	await settle()
	check(pr0 == "" and dock.family_shown("homes") == "shelter" and String(main.build_kind) == "shelter" and dock.hand == "shelter",
		w, "press Level 0", "Shelter row shown and in hand", "press='%s' shown=%s hand=%s" % [pr0, dock.family_shown("homes"), main.build_kind])
	await shot("dock_level_0")
	var shown := 0
	for pr in dock.place_levels("homes"):
		shown += 1 if (dock.rows[pr[0]] as Control).visible else 0
	check(shown == 1, w, "one entry", "one homes row shown", str(shown))
	await key(KEY_ESCAPE)                # Esc drops the hand, Esc again leaves Build mode
	await key(KEY_ESCAPE)
	await settle()
	check(not main.build_mode.active and String(main.build_kind) == "", w, "Esc, Esc", "hand dropped, Build mode left",
		"active=%s hand=%s" % [str(main.build_mode.active), main.build_kind])

# --- Tech screen stage pages --------------------------------------------------------------------------------------

func tech_pages() -> void:
	var w := "tech/stages"
	main.open_tech()
	await settle()
	var ts = main.tech_screen
	var tabs: Dictionary = ts.stage_tabs
	check(tabs.keys() == [3, 4, 6, 8] and ts.stage_row.is_visible_in_tree(), w, "open R", "4 stage tabs", str(tabs.keys()))
	var tab_words: Array = []
	for k in tabs:
		tab_words.append(String((tabs[k] as Button).text))
	check(tab_words == ["Settlement", "Town", "City", "Space age"], w, "tab names", "Settlement / Town / City / Space age",
		str(tab_words))
	check(ts.page == 3 and ts.cards.has("brickmaking"), w, "first page", "stage 3 with Brickmaking", "page %d" % ts.page)
	names_fit(ts, w)
	await shot("tech_stage3")
	var pr := press(tabs.get(4))
	await settle()
	var open4: bool = c.tech.stage_open(4)
	var note4 := "Town cards are open: the town charter is signed." if open4 else \
		"Town cards open when you sign the town charter (Town Hall). Read them now, research them then."
	check(pr == "" and ts.page == 4 and ts.cards.has("cement") and ts.cards.has("high_rise") and not ts.cards.has("mining"), w,
		"press Stage 4", "cement + high-rise page", "press='%s' page=%d" % [pr, ts.page])
	check(String(ts.stage_note.text) == note4, w, "stage note", note4, String(ts.stage_note.text))
	if not open4:
		check(String(ts.status.text).begins_with("Researching: nothing. Town cards aren't open yet."), w, "status line", "says the stage is closed",
			String(ts.status.text))
	names_fit(ts, w)
	await shot("tech_stage4")
	pr = press(tabs.get(8))
	await settle()
	check(pr == "" and ts.page == 8 and ts.cards.has("arcologies"), w, "press Stage 8", "arcologies page", "page %d" % ts.page)
	check(String(ts.stage_note.text) == "Space age cards aren't open yet. Read them now, research them later.", w, "stage 8 note",
		"closed", String(ts.stage_note.text))
	names_fit(ts, w)
	await shot("tech_stage8")
	ts.close()
	await settle()

## Every card name on the page fits its card (no cut words): the drawn width of the text vs the label's width.
func names_fit(ts, w: String) -> void:
	var cut: Array = []
	for id in ts.cards:
		var l: Label = ts.parts[id].name
		var f: Font = l.get_theme_font(&"font")
		var tw := 0.0
		for ln in l.text.split("\n"):          # v024-simp: a long name takes two lines; each must fit
			tw = maxf(tw, f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x)
		if tw > l.size.x + 0.5:
			cut.append("%s %d>%d" % [l.text, int(tw), int(l.size.x)])
	check(cut.is_empty(), w, "card names, page %d" % ts.page, "every name fits its card", ", ".join(cut) if not cut.is_empty() else "all fit")
