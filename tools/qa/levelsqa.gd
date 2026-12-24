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
const Tech = preload("res://sim/tech.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const Growth = preload("res://sim/levels_growth.gd")
const Contract = preload("res://ui/contract.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const LL = preload("res://game/art/levels_ladder.gd")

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
		sh.kind = "stone_house"
		c.set_lv(sh, 2)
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
	await place_at_level()
	await picker_strip()
	await lineup_cut()
	await panel_power(sh, p)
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
	check(String(P.head.text) == "Level 1 of %d" % LevelsPanel.top_here(c, "house", 1), w, "head", "Level 1 of max", String(P.head.text))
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

## Placed and finished (hook) on the first free lot near home + (ox, oy); null if none.
func built_near(kind: String, ox: int, oy: int, r: int):
	for d in range(0, r + 1):
		for y in range(-d, d + 1):
			for x in range(-d, d + 1):
				if maxi(absi(x), absi(y)) == d:
					var b = LV._built(c, h, kind, ox + x, oy + y)
					if b != null:
						return b
	return null

## The power the next level adds: the player's button warns with the numbers, a family's home is held back with them.
## Runs last (every research done by then).
func panel_power(sh, p) -> void:
	var w := "panel/power"
	c.tech.chartered = true              # hook: a signed charter and the open level research, so L4 may start
	for n in Tech.LEVELS_NODES:
		if int(n.stage) <= Tech.STAGE_OPEN_MAX:
			c.tech.done[n.id] = true
	c.set_lv(sh, 3)                      # hook: both stand at L3, the next level draws power
	p.kind = "stone_house"
	c.set_lv(p, 3)
	p.own = 1
	await ff(1)
	await select(int(sh.id))
	var P = lp()
	var add := Levels.power_use("stone_house", 4)
	check(Levels.can_upgrade(c, sh, 4) == "", w, "the sim", "L4 may start", Levels.can_upgrade(c, sh, 4))
	var want := "Power: level 4 needs %d more, and no power pole reaches it." % add
	await shot("panel_power_no_pole")
	check(P.warn.is_visible_in_tree() and String(P.warn.text) == want and not P.up_btn.disabled, w, "no pole", want, String(P.warn.text))
	var pole = built_near("power_pole", 15, 4, 3)
	var gen = built_near("coal_generator", 18, 5, 4)
	check(pole != null and gen != null, w, "setup", "a pole and a coal plant", "pole=%s plant=%s" % [pole != null, gen != null])
	if pole == null or gen == null:
		return
	gen.fuel = 0                         # hook: a cold plant, then a running one
	await ff(1)
	want = "Power: level 4 needs %d more, the grid has 0 to spare. Everything on it would slow down." % add
	await shot("panel_power_short")
	check(P.warn.is_visible_in_tree() and String(P.warn.text) == want and not P.up_btn.disabled, w, "short grid", want, String(P.warn.text))
	gen.fuel = 50
	await ff(1)
	var spare := int(Growth.power_look(c, sh, 4).spare)
	check(spare >= add and not P.warn.is_visible_in_tree(), w, "enough power (%d to spare)" % spare, "no warning", String(P.warn.text))
	gen.fuel = 0
	await ff(1)
	var pr := press(P.up_btn)
	await ff(3)
	check(pr == "" and int(sh.get("up", 0)) == 4, w, "press Upgrade while warned", "the step starts", "press='%s' up=%s" % [pr, str(sh.get("up", "-"))])
	await select(int(p.id))
	var d: Dictionary = Growth.desirability(c, p)
	await shot("panel_power_family")
	var held := ""
	for l in lines():
		if String(l).begins_with("Held back: "):
			held = String(l)
	want = "" if String(d.block) == "" else "Held back: " + LevelsPanel.held_text(c, p, d)
	check(held == want and String(d.block) != "", w, "a family's home", want, held)
	# hook: a road, a well and a pole by it, the plant running, and two neighbours' steps under way that take its power
	for tx in range(-1, int(p.w) + 1):
		c.roads[Defs.tkey(int(p.x) + tx, int(p.y) + int(p.h))] = 1
	var well = built_near("well", 20, -1, 5)
	var pole2 = built_near("power_pole", 16, 0, 3)
	var other = built_near("house", 12, 7, 4)
	check(well != null and pole2 != null and other != null, w, "setup 2", "a well, a pole and a home",
		"well=%s pole=%s home=%s" % [well != null, pole2 != null, other != null])
	if well == null or pole2 == null or other == null:
		return
	other.kind = "stone_house"
	c.set_lv(other, 3)
	var started: String = Levels.apply_upgrade(c, {"id": int(other.id), "to": 4, "by": 0})
	check(started == "", w, "the neighbour's step", "starts", started)
	gen.fuel = 50
	await ff(1)
	await select(int(p.id))
	d = Growth.desirability(c, p)
	var look: Dictionary = Growth.power_look(c, p, 4)
	await shot("panel_power_waits")
	held = ""
	for l in lines():
		if String(l).begins_with("Held back: "):
			held = String(l)
	want = "Held back: it needs %d more power, its grid has %d to spare" % [int(look.add), maxi(0, int(look.spare))]
	check(String(d.block) == "low_power" and held == want, w, "a family's home waits on power", want, "%s [%s]" % [held, str(d.block)])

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
	check(String(P.head.text) == "Level 2 of %d" % LevelsPanel.top_here(c, "house", 2) and String(P.badge.text) == "L2",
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
	check(pr == "" and P.is_visible_in_tree() and String(P.head.text) == "Level %d of %d" % [at, LevelsPanel.top_here(c, "machine_shop", at)],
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
	# lv-port-2: the live scroll bar is as wide as its art and clear of the cards (a sliver of it read as "(")
	var vb: Rect2 = dock.scroll.get_v_scroll_bar().get_global_rect()
	var k := float(GameTheme.ui_scale)
	check(vb.size.x >= 8.0 * k and vb.position.x >= row.get_global_rect().end.x + 3.0 * k - 0.5
		and dock.scroll.get_global_rect().grow(0.5).encloses(vb), w, "scroll bar", "8 art px wide, 3 clear of the cards, inside the list",
		"bar %s card %s list %s" % [vb, row.get_global_rect(), dock.scroll.get_global_rect()])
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
	var note8 := "Open now: Space alloys, Rocketry, Space flight. Not in the game yet: Arcologies." if open4 else \
		"After the town charter: Space alloys, Rocketry, Space flight. Not in the game yet: Arcologies."
	check(String(ts.stage_note.text) == note8, w, "stage 8 note", note8, String(ts.stage_note.text))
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

# --- v024-simp: place at a level, the E picker's strip, the L1 / L2 art lineup, the U cut-away ---------------------

## The building at top-left tile t (null = none).
func bld_at(t: Vector2i):
	for b in c.buildings:
		if int(b.x) == t.x and int(b.y) == t.y:
			return b
	return null

## Waits (up to n frames) until the view draws building b with the sprite its level wants; returns the key drawn.
func drawn_key(b, n := 300) -> String:
	var want := LL.sprite_name(Levels.look(b), String(b.kind))
	var got := ""
	for i in n:
		var e = main.colony_view._bld.get(int(b.id))
		got = String(e.key) if e != null else "(not drawn)"
		if got == want:
			break
		await process_frame
	return got

## A free lot for the hand near the hero, on screen and clear of the dock: [tile, its screen point] ([] = none).
func lot_for_hand(kind: String, lv: int) -> Array:
	var ht: Vector2i = main.my_hero_tile()
	var sz: Vector2i = main.hand_size()
	var vp: Vector2 = root.get_visible_rect().size
	for r in range(3, 16):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				for t in [ht + Vector2i(dx, dy), ht + Vector2i(dy, dx)]:
					if main.my_placement_error(kind, t.x, t.y, lv) != "":
						continue
					var sp: Vector2 = main.tile_to_screen(t + Vector2i((sz.x - 1) / 2, (sz.y - 1) / 2))
					if sp.x < vp.x * 0.15 or sp.x > vp.x * 0.85 or sp.y < vp.y * 0.15 or sp.y > vp.y * 0.85:
						continue
					if main.build_mode.over_ui(sp):
						continue
					return [t, sp]
	return []

## A left click at screen point sp, the way a mouse sends it (press, then release on the same spot).
func click(sp: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = sp
		e.global_position = sp
		e.pressed = down
		Input.parse_input_event(e)
		await process_frame

## The dock chip of row `id` at level l, scrolled into view (null = none).
func dock_chip(dock, id: String, l: int):
	if dock.rows.has(id):
		dock.scroll.ensure_control_visible(dock.rows[id])
	for ch in dock._chips.get(id, []):
		if int(ch[2]) == l:
			return ch[0]
	return null

## Places the hand with a real left click on a free lot; true = a building of that kind now stands at the lot.
func place_hand(w: String, what: String) -> Array:
	var kind := String(main.build_kind)
	var lot := lot_for_hand(kind, int(main.build_lv))
	if lot.is_empty():
		check(false, w, what, "a free lot near the hero", "none found")
		return []
	main.mouse_override = lot[1]
	await settle()
	await click(lot[1])
	await ff(2)
	var how := "left click"
	if bld_at(lot[0]) == null:            # the click did not reach build mode (said in the row): the same call it makes
		main._update_ghost_at(lot[1])
		main.try_place()
		await ff(2)
		how = "try_place (the click's own call; the click did not land)"
	var b = bld_at(lot[0])
	return [lot[0], lot[1], b, how]

func place_at_level() -> void:
	var w := "place/level"
	c.tech.unlock_all(true)              # hook: every research done, every level unlocked (said here)
	for r in c.stock.size():             # hook: goods for every step
		c.stock[r] = int(c.stock[r]) + 999
	await key(KEY_1)
	await _frames(40)
	var dock = main.build_mode.dock
	dock.refresh(s)
	await settle()
	var b2 = dock_chip(dock, "woodcutter", 2)
	await _frames(3)
	var pr := press(b2)
	await settle()
	check(pr == "" and String(main.build_kind) == "woodcutter" and int(main.build_lv) == 2, w, "dock chip L2 (woodcutter)",
		"woodcutter in hand at L2", "press='%s' hand=%s lv=%d" % [pr, main.build_kind, int(main.build_lv)])
	var sz: Vector2i = Levels.size("woodcutter", 2)
	var lot := lot_for_hand("woodcutter", 2)
	if lot.is_empty():
		check(false, w, "find a lot", "a free lot near the hero", "none")
		return
	main.mouse_override = lot[1]
	await settle()
	var cv = main.colony_view
	check(String(cv.ghost_kind) == "woodcutter" and int(cv.ghost_lv) == 2 and cv.ghost_tile == lot[0] and cv.ghost_ok
		and main.hand_size() == sz, w, "ghost under the mouse", "L2 woodcutter ghost, %dx%d, at %s, green" % [sz.x, sz.y, str(lot[0])],
		"%s L%d at %s ok=%s size=%s" % [cv.ghost_kind, int(cv.ghost_lv), str(cv.ghost_tile), str(cv.ghost_ok), str(main.hand_size())])
	var mv = main.map_view
	mv.ghost = ["woodcutter", lot[0], true]    # the map's ghost (drawn only with the map open) sizes by the same level
	check(mv.ghost_size() == sz, w, "map ghost size", str(sz), str(mv.ghost_size()))
	mv.ghost = []
	await shot("place_ghost_l2")
	var got := await place_hand(w, "click to place (L2)")
	if got.is_empty():
		return
	var b = got[2]
	check(b != null and String(b.kind) == "woodcutter" and Levels.lv(b) == 2 and int(b.w) == sz.x and int(b.h) == sz.y, w,
		"placed by " + String(got[3]), "sim: woodcutter L2, %dx%d" % [sz.x, sz.y],
		"%s L%d %dx%d" % [b.kind, Levels.lv(b), int(b.w), int(b.h)] if b != null else "nothing placed")
	if b == null:
		return
	c.debug_complete(int(b.id))          # hook: built at once (the view then draws its level's art)
	await ff(1)
	var k2 := await drawn_key(b)
	check(k2 == LL.sprite_name(Levels.look(b), "woodcutter"), w, "drawn (L2)", LL.sprite_name(Levels.look(b), "woodcutter"), k2)
	# L1: the base level chip, then a new L1 works kind (its own L1 picture, never a higher level's)
	var b1 = dock_chip(dock, "woodcutter", 1)
	await _frames(3)
	pr = press(b1)
	await settle()
	check(pr == "" and String(main.build_kind) == "woodcutter" and int(main.build_lv) == -1, w, "dock chip L1 (woodcutter)",
		"woodcutter in hand at its base level (lv -1)", "press='%s' hand=%s lv=%d" % [pr, main.build_kind, int(main.build_lv)])
	got = await place_hand(w, "click to place (L1)")
	var drawn: Array = []
	if not got.is_empty() and got[2] != null:
		b = got[2]
		c.debug_complete(int(b.id))
		await ff(1)
		var k1 := await drawn_key(b)
		check(Levels.lv(b) == 1 and k1 == "building/woodcutter", w, "placed L1 by " + String(got[3]), "L1, drawn building/woodcutter",
			"L%d, %s" % [Levels.lv(b), k1])
		drawn.append(b)
	# a works kind (sawmill): its own L1 picture. The NEW_L1 works kinds (kiln, cement works, glassworks, electronics
	# plant, alloy foundry) are not live yet (Defs.BUILDINGS_LEVELS: no dock row, nothing can place one), so not here.
	var kc = dock_chip(dock, "sawmill", 1)
	await _frames(3)
	pr = press(kc)
	await settle()
	check(pr == "" and String(main.build_kind) == "sawmill" and int(main.build_lv) == -1, w, "dock chip L1 (sawmill)",
		"sawmill in hand at its base level (lv -1)", "press='%s' hand=%s lv=%d" % [pr, main.build_kind, int(main.build_lv)])
	got = await place_hand(w, "click to place (sawmill L1)")
	if not got.is_empty() and got[2] != null:
		b = got[2]
		c.debug_complete(int(b.id))
		await ff(1)
		var kk := await drawn_key(b)
		var want := LL.sprite_name(Levels.look(b), "sawmill")
		check(Levels.lv(b) == 1 and kk == want and not kk.begins_with("lv/works_2"), w, "placed sawmill by " + String(got[3]),
			"L1, drawn " + want, "L%d, %s" % [Levels.lv(b), kk])
	await key(KEY_ESCAPE)
	await settle()
	await shot("placed_levels")
	await key(KEY_ESCAPE)
	await settle()
	check(not main.build_mode.active and String(main.build_kind) == "", w, "Esc, Esc", "hand dropped, Build mode left",
		"active=%s hand=%s" % [str(main.build_mode.active), main.build_kind])

func picker_strip() -> void:
	var w := "picker/levels"
	await key(KEY_E)
	await _frames(20)
	var inv = main.inventory
	check(inv.is_open(), w, "key E", "picker open", str(inv.is_open()))
	if not inv.is_open() or not inv.tiles.has("woodcutter"):
		return
	inv.tiles["woodcutter"].mouse_entered.emit()   # the pointer over the Woodcutter tile
	await settle()
	var nm := String(Contract.entry("woodcutter").get("name", "woodcutter"))
	check(inv.lv_chips.size() == Levels.max_level("woodcutter") and String(inv._lv_name.text).replace("\n", " ") == nm, w,
		"point at Woodcutter", "%s, chips 1..%d" % [nm, Levels.max_level("woodcutter")],
		"%s, %d chips" % [String(inv._lv_name.text).replace("\n", " "), inv.lv_chips.size()])
	await shot("picker_level_strip")
	var pr := press(inv.lv_chips[1][0] if inv.lv_chips.size() > 1 else null)
	await settle()
	check(pr == "" and not inv.is_open() and String(main.build_kind) == "woodcutter" and int(main.build_lv) == 2, w,
		"press chip 2", "picker closed, woodcutter L2 in hand",
		"press='%s' open=%s hand=%s lv=%d" % [pr, str(inv.is_open()), main.build_kind, int(main.build_lv)])
	# the picker hands the building over outside Build mode (as a plain tile pick does): Q empties the hand
	await key(KEY_Q)
	await settle()
	check(String(main.build_kind) == "" and not inv.is_open(), w, "key Q", "hand emptied", main.build_kind)

## A rect of tiles clear of every building (one tile of space around).
func lot_free(x: int, y: int, w: int, hh: int) -> bool:
	var ht: Vector2i = main.my_hero_tile()
	if Rect2i(x - 1, y - 1, w + 2, hh + 2).has_point(ht):
		return false
	for b in c.buildings:
		if Rect2i(x - 1, y - 1, w + 2, hh + 2).intersects(Rect2i(int(b.x), int(b.y), int(b.w), int(b.h))):
			return false
	return true

## One row of [kind, lv] laid left to right from (x, y); returns the placed buildings.
func lay_row(pairs: Array, x: int, y: int) -> Array:
	var out: Array = []
	for pr in pairs:
		var sz: Vector2i = Levels.size(String(pr[0]), int(pr[1]))
		var n := 0
		while not lot_free(x, y, sz.x, sz.y) and n < 30:
			x += 1
			n += 1
		var id: int = c.place_checked(String(pr[0]), x, y, int(pr[1]))
		if id > 0:
			c.debug_complete(id)
			out.append(c.building(id))
		x += sz.x + 1
	return out

func lineup_cut() -> void:
	var w := "view/lineup"
	main._set_zoom(0.5)
	var vp: Vector2 = root.get_visible_rect().size
	main.mouse_override = vp * 0.5
	var ht: Vector2i = main.my_hero_tile()
	var works: Array = []
	for k in Levels.FAMILY:
		if String(Levels.FAMILY[k]) == "works" and Defs.has_kind(String(k)):   # live kinds only (not BUILDINGS_LEVELS)
			works.append(String(k))
	var others := ["farm", "woodcutter", "quarry", "forager", "ranch", "mine", "research_hut", "coal_generator", "wind_turbine"]
	var skipped: Array = []
	for k in Levels.FAMILY:
		if String(Levels.FAMILY[k]) == "works" and not Defs.has_kind(String(k)):
			skipped.append(String(k))
	print("LEVELSQA lineup works=%s skipped (not live yet)=%s" % [str(works), str(skipped)])
	var rows: Array = []
	for l in [1, 2]:
		var pw: Array = []
		var po: Array = []
		for k in works:
			pw.append([k, l])
		for k in others:
			po.append([k, l])
		rows.append(pw)
		rows.append(po)
	var placed: Array = []
	placed += lay_row(rows[0], ht.x - 38, ht.y - 12)   # works L1 (on screen under the top bar at 1280x720)
	placed += lay_row(rows[2], ht.x - 38, ht.y - 8)    # works L2
	placed += lay_row(rows[1], ht.x - 38, ht.y + 6)    # the other kinds L1
	placed += lay_row(rows[3], ht.x - 38, ht.y + 11)   # the other kinds L2
	print("LEVELSQA lineup placed=%d of %d" % [placed.size(), works.size() * 2 + others.size() * 2])
	# hook: the +999 goods (place/level's) are spent down to what storage holds, so the STORAGE FULL banner (it
	# covered the works rows at 1920x1080) is not in the shot
	var cap: int = c.capacity()
	var kept_stock = c.stock.duplicate()
	for _n in 12:
		if c.stock_total() <= cap / 2:
			break
		for r in c.stock.size():
			c.stock[r] = int(c.stock[r]) / 2
	print("LEVELSQA lineup stock %d/%d" % [c.stock_total(), cap])
	await ff(1)
	for i in 900:
		if not main.colony_view.levels_view.atlas.busy():
			break
		await process_frame
	await settle()
	var bad: Array = []
	var l1_lv: Array = []
	for b in placed:
		var want := LL.sprite_name(Levels.look(b), String(b.kind))
		var e = main.colony_view._bld.get(int(b.id))
		var got := String(e.key) if e != null else "(not drawn)"
		if got != want:
			bad.append("%s L%d %s!=%s" % [b.kind, Levels.lv(b), got, want])
		if Levels.lv(b) <= 1 and got.begins_with("lv/") and not got.begins_with("lv/works_1:"):
			l1_lv.append("%s %s" % [b.kind, got])
	check(bad.is_empty() and placed.size() == works.size() * 2 + others.size() * 2, w, "L1 / L2 of every kind",
		"each drawn with its own level's sprite", "%d placed; %s" % [placed.size(), ", ".join(bad) if not bad.is_empty() else "all match"])
	check(l1_lv.is_empty(), w, "L1 buildings", "never a higher level's picture", ", ".join(l1_lv) if not l1_lv.is_empty() else "none")
	await shot("lineup_l1_l2")
	c.stock = kept_stock                 # the goods back for the cut-away's towers
	# The cut-away (U in command mode): the tallest level of four kinds
	w = "view/cutaway"
	var tall: Array = []
	for k in ["research_hut", "sawmill", "storage", "house"]:
		var pa: Array = Levels.place_as(k, Levels.max_level(k))
		if not pa.is_empty():
			tall.append(pa)
	var towers := lay_row(tall, ht.x - 20, ht.y - 3)
	await ff(1)
	for i in 900:
		if not main.colony_view.levels_view.atlas.busy():
			break
		await process_frame
	await key(KEY_V)
	await settle()
	var fade = main.colony_view.levels_view.fade
	var cb: Button = main.command.buttons.get("cut")
	check(main.command.is_active() and towers.size() == tall.size() and not fade.cut_on and fade.cut_count == 0, w, "key V",
		"command mode on, %d towers, drawn whole" % tall.size(),
		"active=%s towers=%d cut_on=%s cut=%d" % [str(main.command.is_active()), towers.size(), str(fade.cut_on), fade.cut_count])
	await shot("cut_off")
	await key(KEY_U)
	await settle()
	check(fade.cut_on and fade.cut_count > 0 and cb != null and cb.button_pressed, w, "key U", "cut-away on, towers cut, button down",
		"cut_on=%s cut=%d button=%s" % [str(fade.cut_on), fade.cut_count, str(cb.button_pressed) if cb != null else "missing"])
	await shot("cut_on")
	await key(KEY_U)
	await settle()
	check(not fade.cut_on and fade.cut_count == 0 and cb != null and not cb.button_pressed, w, "key U again", "off, drawn whole",
		"cut_on=%s cut=%d" % [str(fade.cut_on), fade.cut_count])
	await key(KEY_V)
	await settle()
	check(not main.command.is_active(), w, "key V again", "command mode left", str(main.command.is_active()))
	main._set_zoom(0.75)
	main.mouse_override = Vector2(4, 4)
