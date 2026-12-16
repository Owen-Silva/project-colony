extends SceneTree
## Controls / menus / screens checklist for Project Colony, driven by REAL input (tools/qa/qa_lib.gd: keys,
## clicks and the wheel go through Input.parse_input_event at real UI node centres found by name/text).
##
## Run (windowed, a real renderer; under xvfb on cloud: tools/qa/cloud_checklist.sh):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/checklist.gd -- \
##       --out=qa_out/checklist --res=1280x720,1366x768,1920x1080 --seed=7 [--cap=720] [--sandbox=0]
##
## Starts at the title (Singleplayer > Create New World > name + seed + Chill > Create), then for each resolution:
## HUD shot, movement + gait, menu bar keys 1-9 and clicks, every letter / F key in the NOTES Controls table,
## the hand (picker, wheel, Q), More rows, every screen (open, shot, fits the viewport, Esc closes), the Esc order,
## the pause menu, command mode (V / slot 2, Z X F K, a dragged work area checked in sim.orders, the area menu:
## priority / type / pause / Esc / remove), B waypoints (new, Esc, typed name + Enter, map pin, edit, delete with
## confirm) and Trade slot 7 (+ Economy slot 6 state). Then once (res "sandbox_<last size>"): Save & Quit to Title,
## a Sandbox / Developed town world created by clicks, the town (buildings, colonists, charter), every slot opens or
## hints MenuRegistry.HINT_BUILDING, nothing locked in the picker, instant build. Keys of screens not on this
## build print SKIP with the reason, never FAIL.
##
## Output: one line per item `CHECK PASS|FAIL|SKIP <res> <item>: expected <x> got <y>`, `CHECKLIST <res>: ...`
## per resolution, `CHECKLIST TOTAL: ...` at the end, and <out>/checklist.json + <out>/*.png.
## Never hangs: every wait has a timeout, each section has one (a hung section is a FAIL), the run has a hard cap.

const QaLib = preload("res://tools/qa/qa_lib.gd")
const TitleMore = preload("res://tools/qa/title_more.gd")
const EconUI = preload("res://ui/econ/econ_ui.gd")         # v021-fixup: which economy tabs apply yet   # v021-fixup: press "More options" first
const Defs = preload("res://sim/defs.gd")
const MenuReg = preload("res://ui/menu_registry.gd")
const SandboxSim = preload("res://sim/sandbox.gd")
const Contract = preload("res://ui/contract.gd")
const Commands = preload("res://sim/commands.gd")
const Charter = preload("res://sim/charter.gd")         # v021-check: the citizens Developed town signs at its Town Hall
const OrdersRules = preload("res://sim/orders.gd")      # v021-check: what a right click on a tile orders (gather / dig vs walk)

const SECTION_TIMEOUT_S := 150.0
const WORLD_NAME := "QA check s7"        # every world this tool makes starts "QA check " (cleanup deletes only those)
const SANDBOX_NAME := "QA check sandbox"

var qa
var main
var out := "user://qa/checklist"
var resolutions: Array = [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
var seed_text := "7"
var cap_s := 720.0
var do_sandbox := true        # --sandbox=0 skips the sandbox world section
var only: Array = []          # --only=a,b: run only these section names (re-runs of single pieces)

var res := ""                 # current resolution label "WxH"
var items: Array = []         # every check (json)
var counts := {}              # res -> {"PASS": n, "FAIL": n, "SKIP": n}
var _summarised := {}         # res -> its CHECKLIST line was printed
var _sec_done := false
var _finished := false

func _initialize() -> void:
	# QA run 2: the night budget ended; queued runs after this time quit before touching worlds or settings.
	if int(Time.get_unix_time_from_system()) > 1796554080 and not OS.get_cmdline_user_args().has("--late"):
		print("CHECKLIST NOTE: after the QA run 2 cut-off; quitting without running (pass --late to override)")
		quit(4)
		return
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--res="):
			resolutions = []
			for r in a.substr(6).split(",", false):
				var p := r.split("x")
				if p.size() == 2:
					resolutions.append(Vector2i(p[0].to_int(), p[1].to_int()))
		elif a.begins_with("--seed="):
			seed_text = a.substr(7)
		elif a.begins_with("--cap="):
			cap_s = a.substr(6).to_float()
		elif a.begins_with("--sandbox="):
			do_sandbox = a.substr(10) != "0"
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(",", false))
	if not out.begins_with("user://") and not out.begins_with("res://") and not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	create_timer(cap_s, true, false, true).timeout.connect(_on_cap)
	_run.call_deferred()

func _on_cap() -> void:
	if _finished:
		return
	print("CHECK FAIL %s hard cap: expected the run to finish within %d s got still running" % [res, int(cap_s)])
	_count("FAIL")
	_finish(3)

# --- Recording ----------------------------------------------------------------------------------------

func _count(result: String) -> void:
	if not counts.has(res):
		counts[res] = {"PASS": 0, "FAIL": 0, "SKIP": 0}
	counts[res][result] += 1

## One checklist line + json item.
func check(key: String, item: String, expected: String, got: String, ok: bool, shot := "") -> bool:
	var result := "PASS" if ok else "FAIL"
	if not ok:
		got += _ctx()
	_record(result, key, item, expected, got, shot)
	return ok

func skip(key: String, item: String, expected: String, reason: String) -> void:
	_record("SKIP", key, item, expected, reason, "")

func _record(result: String, key: String, item: String, expected: String, got: String, shot: String) -> void:
	var line := "CHECK %s %s %s: expected %s got %s" % [result, res, item, expected, got]
	print(line)
	qa.log_lines.append(line)
	_count(result)
	items.append({"res": res, "key": key, "item": item, "expected": expected, "got": got, "result": result, "shot": shot})

## Slot 4 (Tab in single player): the overview, or in a citizens world the citizens People screen (cit_ui swaps
## the slot), so ask the menu registry rather than the overview alone.
func _people_open() -> bool:
	return main.menus.is_open(main.menus.slot_of("people"))

func _people_panel() -> Control:
	if main.cit_ui != null and main.cit_ui.people != null and main.cit_ui.people.is_open():
		return main.cit_ui.people.panel
	return main.overview.panel

## State worth seeing on a FAIL: focus owner, open screens.
func _ctx() -> String:
	var f: Control = root.get_viewport().gui_get_focus_owner()
	var open: Array = []
	if main.get("sim") != null:
		if main.console.is_open(): open.append("console")
		if main.inventory.is_open(): open.append("build")
		if main.tech_screen.is_open(): open.append("tech")
		if _people_open(): open.append("people")
		if main.storage_screen.is_open(): open.append("storage")
		if main.hud.menu_open(): open.append("pause/options")
		if main.map_view.visible: open.append("map")
		if main.menu_bar != null and main.menu_bar.more_open(): open.append("more")
		if qa.cmd_on(): open.append("command(tool '%s')" % qa.cmd_tool())
		if qa.area_menu_open(): open.append("area menu")
		if "wp_dialog" in main and qa.wp_open(): open.append("waypoint")
		if "trade_screen" in main and main.trade_screen != null and main.trade_screen.is_open(): open.append("trade")
	return " [focus=%s open=%s]" % [f.name if f != null else "none", ",".join(open) if not open.is_empty() else "none"]

func _summary(r: String) -> void:
	var c: Dictionary = counts.get(r, {"PASS": 0, "FAIL": 0, "SKIP": 0})
	_summarised[r] = true
	print("CHECKLIST %s: %d pass, %d fail, %d skip" % [r, c.PASS, c.FAIL, c.SKIP])

func _finish(code: int) -> void:
	if _finished:
		return
	_finished = true
	var tp := 0
	var tf := 0
	var ts := 0
	for r in counts:
		tp += counts[r].PASS
		tf += counts[r].FAIL
		ts += counts[r].SKIP
	for r in counts:
		if not _summarised.has(r):
			_summary(r)
	print("CHECKLIST TOTAL: %d pass, %d fail, %d skip (%.0f s real, cursor fallbacks %d)" % [tp, tf, ts, qa.real_s(), qa.cursor_fallbacks])
	qa.save_json("checklist.json", {"total": {"pass": tp, "fail": tf, "skip": ts}, "counts": counts, "items": items,
		"real_s": qa.real_s(), "cursor_fallbacks": qa.cursor_fallbacks})
	qa.save_text("checklist.log", "\n".join(qa.log_lines) + "\n")
	quit(code if code != 0 else (1 if tf > 0 else 0))

# --- Sections ----------------------------------------------------------------------------------------

func _guarded(fn: Callable) -> void:
	await fn.call()
	_sec_done = true

## Runs one section with a timeout; a hung section is a FAIL, then Esc-clear and carry on.
func section(name: String, fn: Callable, timeout := SECTION_TIMEOUT_S) -> void:
	if _finished or (name != "title" and not only.is_empty() and not only.has(name.replace(" ", "_"))):
		return
	print("SECTION %s %s t=%.1f" % [res, name, qa.real_s()])
	_sec_done = false
	_guarded.call(fn)
	var ok: bool = await qa.until(func(): return _sec_done, timeout)
	if not ok:
		check("-", "section %s" % name, "finishes within %d s" % int(timeout), "timed out (hung)", false)
	await qa.release_all_keys()
	if main.get("sim") != null and main.playing:
		if not await qa.esc_clear(8):
			check("Esc", "after %s" % name, "every screen closed", "something still open (stuck modal)", false)
		if qa.cmd_on():                       # command mode is not a modal: esc_clear leaves it on
			if not await qa.cmd_set(false):
				check("V", "after %s" % name, "command mode off", "still on after V", false)

func _run() -> void:
	res = "title"
	await qa.wait(1.0)
	await section("title", _title, 90.0)
	if not main.playing:
		check("-", "game start", "main.playing", "false: cannot run the in-game checklist", false)
		_finish(1)
		return
	await qa.wait(2.0)
	for r: Vector2i in resolutions:
		if _finished:
			return
		res = "%dx%d" % [r.x, r.y]
		await qa.set_window(r)
		await qa.wait(0.6)
		await section("hud", _hud)
		await section("move", _move)
		await section("arrows", _arrows)
		await section("menu keys", _menu_keys)
		await section("menu clicks", _menu_clicks)
		await section("letter keys", _letter_keys)
		await section("hand", _hand)
		await section("locked tiles", _locked_tiles)
		await section("zoom", _zoom_probe)
		await section("function keys", _function_keys)
		await section("console", _console)
		await section("screens", _screens)
		await section("more rows", _more_rows)
		await section("esc order", _esc_order)
		await section("pause menu", _pause_menu)
		await section("command mode", _command_mode)
		await section("waypoints", _waypoints)
		await section("trade + economy", _trade_econ)
		await section("mouse actions", _mouse_actions, 220.0)
		await section("orders", _orders, 220.0)
		await section("map extra", _map_more)
		await section("console cmds", _console_cmds, 220.0)
		await section("options", _options)
		_summary(res)
	if do_sandbox and not _finished:
		var last := res
		res = "sandbox_" + last
		await section("sandbox title", _sandbox_title, 300.0)
		if main.playing and main.sim.colony.sandbox:
			await section("sandbox town", _sandbox_town)
			await section("sandbox slots", _sandbox_slots)
			await section("sandbox build", _sandbox_build)
			await section("sandbox panels", _sandbox_panels, 220.0)
			await section("economy tabs", _econ_tabs, 200.0)
		else:
			check("-", "sandbox world", "playing a sandbox world", "playing %s" % main.playing, false)
		_summary(res)
	_finish(0)

# --- Helpers -----------------------------------------------------------------------------------------

func _shot(name: String) -> String:
	return await qa.shot("%s_%s" % [res, name])

func _vp() -> Rect2:
	return root.get_visible_rect()

## [fits, "rect text"] for a Control's on-screen rect vs the viewport.
func _fit(c: Control) -> Array:
	if c == null:
		return [false, "no node"]
	var r: Rect2 = QaLib.rect_of(c)
	var ok := _vp().grow(1.0).encloses(r)
	return [ok, "rect (%d,%d %dx%d) in viewport %dx%d" % [r.position.x, r.position.y, r.size.x, r.size.y, _vp().size.x, _vp().size.y]]

func _until(cond: Callable, sec := 2.0) -> bool:
	return await qa.until(cond, sec)

## Waits until c's on-screen rect has held still for `still` real seconds (at most `sec`); returns how far its
## centre moved from where it was when called (0 = it never moved).
func _settle(c: Control, still: float, sec: float) -> float:
	var start: Vector2 = QaLib.center_of(c)
	var r: Rect2 = QaLib.rect_of(c)
	var since := Time.get_ticks_msec()
	var end := since + int(sec * 1000)
	while Time.get_ticks_msec() < end and Time.get_ticks_msec() - since < int(still * 1000):
		await qa.frames(1)
		var r2: Rect2 = QaLib.rect_of(c)
		if not r2.is_equal_approx(r):
			r = r2
			since = Time.get_ticks_msec()
	return start.distance_to(QaLib.center_of(c))

func _reg():
	return main.menus

func _center() -> Vector2:
	return _vp().size * 0.5

# --- Title -------------------------------------------------------------------------------------------

func _title() -> void:
	var ok: bool = await _until(func(): return main.title != null and main.title.visible, 15.0)
	check("-", "title shows", "title visible", str(ok), ok, await _shot("title"))
	var sp: Button = qa.button("Singleplayer")
	if not check("click", "title Singleplayer button", "a visible 'Singleplayer' button", "found" if sp else "none", sp != null):
		await _title_fallback()
		return
	await qa.click(sp)
	ok = await _until(func(): return main.title.current_page() == "worlds", 5.0)
	check("click", "Singleplayer -> world list", "page worlds", main.title.current_page(), ok, await _shot("title_worlds"))
	var cnw := qa.node("CreateNewWorld") as Control
	if cnw == null:
		check("click", "Create New World button", "node CreateNewWorld", "none", false)
		await _title_fallback()
		return
	await qa.click(cnw)
	ok = await _until(func(): return main.title.current_page() == "create", 5.0)
	check("click", "Create New World -> create page", "page create", main.title.current_page(), ok)
	var wn := qa.node("WorldName") as LineEdit
	ok = await TitleMore.open(qa)
	check("click", "More options unfolds the create form", "MoreOptionsBox visible", str(qa.node("MoreOptionsBox") != null), ok)
	var sd := (await TitleMore.find(qa, "Seed")) as LineEdit
	if wn == null or sd == null:
		check("type", "create page fields", "LineEdits WorldName + Seed", "WorldName %s Seed %s" % [wn != null, sd != null], false)
		await _title_fallback()
		return
	await qa.fill(wn, WORLD_NAME)
	await qa.fill(sd, seed_text)
	check("type", "world name typed", WORLD_NAME, wn.text, wn.text == WORLD_NAME)
	check("type", "seed typed", seed_text, sd.text, sd.text == seed_text)
	var chill := (await TitleMore.find(qa, "Diff_Chill")) as Button
	if chill != null:
		await qa.click(chill)
		check("click", "difficulty Chill", "Diff_Chill pressed", str(chill.button_pressed), chill.button_pressed, await _shot("title_create"))
	else:
		check("click", "difficulty Chill", "node Diff_Chill", "none", false)
	var create := qa.node("Create") as Control
	if create == null:
		check("click", "Create button", "node Create", "none", false)
		await _title_fallback()
		return
	await qa.click(create)
	ok = await _until(func(): return bool(main.playing), 40.0)
	check("click", "Create -> playing", "main.playing true", str(main.playing), ok)
	if ok:
		_note_own_world()
		check("-", "world seed", seed_text, str(main.sim.seed), str(main.sim.seed) == seed_text)

## QA C2-1: the world this run created, by id (its name gets " (2)" when a killed run left a "QA check s7" behind;
## the world list steps then picked that old world by name and loaded its tick-0 creation save).
func _note_own_world() -> void:
	_own_world = String(main.world_id)
	var nm := _meta_name(_own_world)
	if nm != WORLD_NAME:
		print("CHECKLIST NOTE world '%s' (id %s): another world already had the name '%s'; the world list steps use the id" % [nm, _own_world, WORLD_NAME])

## Real input failed on the title: start the world directly so the in-game checklist still runs (already a FAIL).
func _title_fallback() -> void:
	print("CHECKLIST NOTE title by real input failed: starting the world through title.create_from_form (not real input)")
	main.title.create_from_form(WORLD_NAME, seed_text, 1)
	var ok: bool = await _until(func(): return bool(main.playing), 40.0)
	if ok:
		_note_own_world()

# --- HUD + movement -------------------------------------------------------------------------------------

func _hud() -> void:
	var vp := _vp()
	check("-", "window size", res, "%dx%d" % [vp.size.x, vp.size.y], "%dx%d" % [vp.size.x, vp.size.y] == res)
	var s := await _shot("hud")
	var f := _fit(main.menu_bar.bar)
	check("-", "menu bar fits", "inside the viewport", f[1], f[0], s)
	for i in 9:
		var slot := qa.node("Menu%d" % (i + 1)) as Control
		if slot == null:
			check("-", "Menu%d slot" % (i + 1), "visible node", "none", false)
			continue
		var fs := _fit(slot)
		if not fs[0]:
			check("-", "Menu%d slot fits" % (i + 1), "inside the viewport", fs[1], false)

func _hero() -> Vector2i:
	return Vector2i(main.sim.hero_x, main.sim.hero_y)

func _hold_move(k: Key, sec: float) -> Vector2i:
	var a := _hero()
	await qa.hold_key(k, sec)
	await qa.wait(0.3)
	return _hero() - a

func _move() -> void:
	if main.sim.paused:
		await qa.tap(KEY_P)
		await _until(func(): return not main.sim.paused, 2.0)
	for kd in [[KEY_D, "D right", Vector2i(1, 0)], [KEY_A, "A left", Vector2i(-1, 0)], [KEY_S, "S down", Vector2i(0, 1)], [KEY_W, "W up", Vector2i(0, -1)]]:
		var d: Vector2i = await _hold_move(kd[0], 1.0)
		var dirv: Vector2i = kd[2]
		var moved_right_way := (d.x * dirv.x + d.y * dirv.y) > 0
		check(OS.get_keycode_string(kd[0]), "%s moves the hero" % kd[1], "hero moves %s" % str(dirv), "delta %s (sub-units)" % str(d), moved_right_way)
	# Gait: sent with the move intent (main.gait); the sim ignores it until sprint/sneak land.
	qa.key(KEY_CTRL, true)
	qa.key(KEY_D, true)
	await qa.wait(0.4)
	var g: String = main.gait
	qa.key(KEY_D, false)
	qa.key(KEY_CTRL, false)
	await qa.frames(2)
	check("Ctrl", "Ctrl+D sprint gait", "gait sprint", g, g == "sprint")
	qa.key(KEY_SHIFT, true)
	qa.key(KEY_A, true)
	await qa.wait(0.4)
	g = main.gait
	qa.key(KEY_A, false)
	qa.key(KEY_SHIFT, false)
	await qa.frames(2)
	check("Shift", "Shift+A sneak gait", "gait sneak", g, g == "sneak")
	# Double-tap W: the game times the two presses with its own frame clock (main._now, SPRINT_TAP_S 0.3 s), so
	# the taps are one frame apart; on a slow software renderer even that can exceed the window (then SKIP).
	await qa.wait(0.5)
	qa.key(KEY_W, true)
	await qa.frames(1)
	var t1: float = main._now
	qa.key(KEY_W, false)
	await qa.frames(1)
	qa.key(KEY_W, true)
	await qa.frames(1)
	var gap: float = main._now - t1
	await qa.wait(0.25)
	g = main.gait
	qa.key(KEY_W, false)
	await qa.frames(2)
	var window_s: float = float(main.get("SPRINT_TAP_S")) if main.get("SPRINT_TAP_S") != null else 0.3
	if g != "sprint" and gap > window_s:
		skip("W W", "double-tap W sprint", "gait sprint", "frames too slow to tap twice in %.2f s (gap %.2f s, got %s)" % [window_s, gap, g])
	else:
		check("W W", "double-tap W sprint", "gait sprint", "%s (tap gap %.2f s)" % [g, gap], g == "sprint")
	await qa.wait(0.3)
	check("-", "gait back to walk", "walk", main.gait, main.gait == "walk")

# --- Menu bar -------------------------------------------------------------------------------------------

func _slot_name(i: int) -> String:
	return String(_reg().entry(i).get("name", "slot %d" % (i + 1)))

## Opens/closes slot i (0-based) by key (by_click false) or by clicking Menu<i+1>.
func _slot_check(i: int, by_click: bool) -> void:
	var how := "click Menu%d" % (i + 1) if by_click else "key %d" % (i + 1)
	var key := "click" if by_click else str(i + 1)
	var nm := _slot_name(i)
	var reg = _reg()
	if by_click:
		if not await qa.click_menu_slot(i + 1):
			check(key, "%s %s" % [how, nm], "visible node Menu%d" % (i + 1), "none", false)
			return
	else:
		await qa.tap((KEY_1 + i) as Key)
	await qa.frames(3)
	if reg.is_unlocked(i):
		var ok: bool = await _until(func(): return reg.is_open(i), 2.0)
		var s := await _shot("menu%d_%s" % [i + 1, "click" if by_click else "key"])
		check(key, "%s opens %s" % [how, nm], "is_open(%d) true, bar shows it open" % i,
			"is_open %s, bar open_index %d" % [ok, main.menu_bar.open_index()], ok and main.menu_bar.open_index() == i, s)
		if by_click:
			if not await qa.click_menu_slot(i + 1):
				check(key, "%s again closes %s" % [how, nm], "visible node Menu%d while %s is open" % [i + 1, nm], "slot hidden/covered", false)
				return
		else:
			await qa.tap((KEY_1 + i) as Key)
		ok = await _until(func(): return not reg.is_open(i), 2.0)
		check(key, "%s again closes %s" % [how, nm], "is_open(%d) false" % i, "is_open %s" % (not ok), ok)
	else:
		var hint: String = reg.hint(i)
		var hb := main.menu_bar.hint_box as Control
		var shown: bool = await _until(func(): return hb.visible, 1.0)
		var txt: String = main.menu_bar.hint_label.text
		var s := await _shot("menu%d_locked_%s" % [i + 1, "click" if by_click else "key"])
		check(key, "%s locked %s stays closed" % [how, nm], "is_open false", "is_open %s" % reg.is_open(i), not reg.is_open(i))
		check(key, "%s locked %s shows MenuHint" % [how, nm], "MenuHint visible with '%s'" % hint,
			"visible %s text '%s'" % [shown, txt], shown and txt.find(hint) >= 0, s)
		var fh := _fit(hb)
		check(key, "%s MenuHint fits" % how, "inside the viewport", fh[1], fh[0])
		if by_click:
			await qa.click_menu_slot(i + 1)
		else:
			await qa.tap((KEY_1 + i) as Key)
		await qa.frames(3)
		check(key, "%s again: locked %s still closed" % [how, nm], "is_open false", "is_open %s" % reg.is_open(i), not reg.is_open(i))

func _menu_keys() -> void:
	for i in 9:
		await _slot_check(i, false)
		await qa.esc_clear()
	# One menu at a time: 1 then 5 leaves only Tech open.
	var reg = _reg()
	await qa.tap(KEY_1)
	await qa.tap(KEY_5)
	await qa.frames(3)
	check("1,5", "one menu at a time (1 then 5)", "Tech open, Build closed", "tech %s build %s" % [reg.is_open(4), reg.is_open(0)],
		reg.is_open(4) and not reg.is_open(0))
	await qa.esc_clear()

func _menu_clicks() -> void:
	for i in 9:
		await _slot_check(i, true)
		await qa.esc_clear()
	# A menu opened by a click closes with ONE Esc (the click must not leave anything holding Esc).
	var reg = _reg()
	if await qa.click_menu_slot(4):
		await _until(func(): return reg.is_open(3), 2.0)
		var f: Control = root.get_viewport().gui_get_focus_owner()
		var fn: String = f.name if f != null else "none"
		await qa.tap(KEY_ESCAPE)
		var ok: bool = await _until(func(): return not reg.is_open(3), 1.0)
		check("click,Esc", "click Menu4 opens People, one Esc closes it", "closed after 1 Esc", "open %s (focus before Esc %s)" % [
			reg.is_open(3), fn], ok)
		await qa.esc_clear()

# --- Letter keys -------------------------------------------------------------------------------------

## Key opens a screen, same key closes it.
func _toggle(k: Key, label: String, is_open: Callable) -> void:
	var kn := OS.get_keycode_string(k)
	await qa.tap(k)
	var ok: bool = await _until(is_open, 2.0)
	check(kn, "%s opens %s" % [kn, label], "open", "open %s" % ok, ok)
	await qa.tap(k)
	var closed: bool = await _until(func(): return not is_open.call(), 2.0)
	check(kn, "%s again closes %s" % [kn, label], "closed", "closed %s" % closed, closed)
	await qa.esc_clear()

func _letter_keys() -> void:
	await _toggle(KEY_E, "Build picker", func(): return main.inventory.is_open())
	await _toggle(KEY_R, "Tech", func(): return main.tech_screen.is_open())
	await _toggle(KEY_M, "Map", func(): return main.map_view.visible)
	await _toggle(KEY_TAB, "People/overview", _people_open)   # single player: Tab = slot 4 (citizens People or overview)
	# M = menu slot 3 shows as open on the bar.
	await qa.tap(KEY_M)
	await qa.frames(3)
	check("M", "M marks bar slot 3 open", "open_index 2", str(main.menu_bar.open_index()), main.menu_bar.open_index() == 2)
	# P on the map: power overlay (lane s3b).
	if "power_overlay" in main.map_view:
		var before: bool = main.map_view.power_overlay
		var paused0: bool = main.sim.paused
		await qa.tap(KEY_P)
		await qa.frames(3)
		var s := await _shot("map_power")
		check("P", "P on the map toggles the power overlay", "power_overlay %s" % (not before), str(main.map_view.power_overlay),
			main.map_view.power_overlay != before, s)
		check("P", "P on the map does not pause", "paused %s" % paused0, str(main.sim.paused), main.sim.paused == paused0)
		await qa.tap(KEY_P)
		await qa.frames(2)
	else:
		skip("P", "P on the map: power overlay", "overlay toggles", "map_view has no power_overlay (lane s3b not on this base)")
	# C / H centre the map.
	await qa.esc_clear()

# --- Hand: picker, wheel, Q ----------------------------------------------------------------------------

## Unlocked catalog tiles whose centre is inside the visible catalog scroll.
func _pickable_tiles() -> Array:
	var outl: Array = []
	var sc := qa.node("CatalogScroll") as Control
	var sr: Rect2 = QaLib.rect_of(sc) if sc != null else _vp()
	for id in main.inventory.tiles:
		var t: Control = main.inventory.tiles[id]
		if t == null or not t.is_visible_in_tree() or main.inventory.is_locked(id):
			continue
		if sr.has_point(QaLib.center_of(t)):
			outl.append(id)
	return outl

func _pick_by_click(id: String) -> bool:
	if not main.inventory.is_open():
		await qa.tap(KEY_E)
		await _until(func(): return main.inventory.is_open(), 2.0)
	var t: Control = main.inventory.tiles.get(id)
	if t == null:
		return false
	await qa.click(t)
	return await _until(func(): return main.build_kind == id and not main.inventory.is_open(), 2.0)

func _hand() -> void:
	await qa.tap(KEY_E)
	await _until(func(): return main.inventory.is_open(), 2.0)
	var ids := _pickable_tiles()
	if ids.size() < 2:
		check("E", "picker has 2 unlocked visible buildings", ">= 2", str(ids), false)
		await qa.esc_clear()
		return
	var a: String = ids[0]
	var b: String = ids[1]
	var ok: bool = await _pick_by_click(a)
	check("click", "picker click holds %s and closes" % a, "build_kind %s, picker closed" % a,
		"build_kind '%s' picker open %s" % [main.build_kind, main.inventory.is_open()], ok, await _shot("hand_" + a))
	ok = await _pick_by_click(b)
	check("click", "picker click holds %s" % b, "build_kind %s" % b, "'%s'" % main.build_kind, ok)
	# Wheel while holding: swaps the hand and the one off-hand slot (lane qol: main.swap_hand; the 9-slot recent strip
	# this check was written for is gone). Picking b after a put a in the off-hand: wheel down = hold a, off-hand [b].
	var recent0: Array = main.recent.duplicate()
	var k0: String = main.build_kind
	await qa.wheel(_center(), false, 1)
	await qa.frames(2)
	var expect := String(recent0[0]) if not recent0.is_empty() else ""
	check("wheel", "wheel down swaps the hand and the off-hand", "build_kind %s, off-hand ['%s'] (was %s)" % [expect, k0, str(recent0)],
		"build_kind '%s' off-hand %s" % [main.build_kind, str(main.recent)],
		recent0 == [a] and k0 == b and main.build_kind == expect and main.recent == [k0])
	await qa.wheel(_center(), true, 1)
	await qa.frames(2)
	check("wheel", "wheel up cycles back", "build_kind %s" % k0, "'%s'" % main.build_kind, main.build_kind == k0)
	# Q empties the hand.
	await qa.tap(KEY_Q)
	await qa.frames(2)
	check("Q", "Q empties the hand", "build_kind ''", "'%s' (recent %s)" % [main.build_kind, str(main.recent)],
		main.build_kind == "" and main.recent.has(k0))
	var z0: float = main.zoom
	await qa.wheel(_center(), false, 1)
	await qa.frames(2)
	check("wheel", "wheel with an empty hand does nothing", "build_kind '' zoom %.2f" % z0,
		"build_kind '%s' zoom %.2f" % [main.build_kind, main.zoom], main.build_kind == "" and is_equal_approx(main.zoom, z0))
	# Ctrl+wheel zooms.
	await qa.wheel(_center(), true, 1, true)
	await qa.frames(3)
	var z1: float = main.zoom
	check("Ctrl+wheel", "Ctrl+wheel up zooms in", "zoom > %.2f (or max 3)" % z0, "%.2f" % z1, z1 > z0 or is_equal_approx(z0, 3.0))
	await qa.wheel(_center(), false, 1, true)
	await qa.frames(3)
	check("Ctrl+wheel", "Ctrl+wheel down zooms out", "zoom < %.2f" % z1, "%.2f" % main.zoom, main.zoom < z1)
	if not is_equal_approx(main.zoom, z0):
		await qa.wheel(_center(), z0 > main.zoom, 1, true)

# --- Function keys, pause, speed, minimap -------------------------------------------------------------------

func _function_keys() -> void:
	# P pauses without a menu.
	var p0: bool = main.sim.paused
	await qa.tap(KEY_P)
	var ok: bool = await _until(func(): return main.sim.paused != p0, 2.0)
	check("P", "P toggles pause", "paused %s" % (not p0), str(main.sim.paused), ok and not main.hud.menu_open())
	await qa.tap(KEY_P)
	ok = await _until(func(): return main.sim.paused == p0, 2.0)
	check("P", "P again unpauses", "paused %s" % p0, str(main.sim.paused), ok)
	# - / = speed.
	var s0: int = main.sim.speed
	await qa.tap(KEY_EQUAL)
	ok = await _until(func(): return main.sim.speed == mini(s0 + 1, 3), 2.0)
	check("=", "= speeds up", "speed %d" % mini(s0 + 1, 3), str(main.sim.speed), ok and main.sim.speed != s0 or s0 == 3)
	await qa.tap(KEY_EQUAL)
	await qa.tap(KEY_EQUAL)
	ok = await _until(func(): return main.sim.speed == 3, 2.0)
	check("=", "= caps at 3x", "speed 3", str(main.sim.speed), ok)
	await qa.tap(KEY_MINUS)
	ok = await _until(func(): return main.sim.speed == 2, 2.0)
	check("-", "- slows down", "speed 2", str(main.sim.speed), ok)
	await qa.tap(KEY_MINUS)
	await qa.tap(KEY_MINUS)
	ok = await _until(func(): return main.sim.speed == 1, 2.0)
	check("-", "- floors at 1x", "speed 1", str(main.sim.speed), ok)
	# F1 hide HUD.
	var h0: bool = main.hud_hidden
	await qa.tap(KEY_F1)
	await qa.frames(3)
	var s := await _shot("f1_hud_hidden")
	check("F1", "F1 hides the HUD", "hud_hidden %s" % (not h0), str(main.hud_hidden), main.hud_hidden != h0, s)
	await qa.tap(KEY_F1)
	await qa.frames(2)
	check("F1", "F1 again shows the HUD", "hud_hidden %s" % h0, str(main.hud_hidden), main.hud_hidden == h0)
	# F2 screenshot file.
	await qa.tap(KEY_F2)
	await qa.frames(3)
	var path: String = main.last_screenshot
	check("F2", "F2 saves a screenshot", "a file under user://screenshots/", "'%s' exists %s" % [path, FileAccess.file_exists(path) if path != "" else false],
		path != "" and FileAccess.file_exists(path))
	# F3 debug.
	var d0: bool = main.hud.debug_label.visible
	await qa.tap(KEY_F3)
	await qa.frames(3)
	s = await _shot("f3_debug")
	check("F3", "F3 toggles the debug text", "visible %s" % (not d0), str(main.hud.debug_label.visible), main.hud.debug_label.visible != d0, s)
	await qa.tap(KEY_F3)
	await qa.frames(2)
	# F5 zoom presets cycle.
	var seen: Array = [main.zoom]
	for i in 5:
		await qa.tap(KEY_F5)
		await qa.frames(2)
		seen.append(main.zoom)
	var distinct := {}
	for z in seen:
		distinct[snappedf(z, 0.01)] = true
	check("F5", "F5 cycles the zoom presets", "5 presets, back to %.2f after 5" % seen[0], str(seen),
		distinct.size() == 5 and is_equal_approx(seen[5], seen[0]))
	# N minimap.
	if main.minimap == null:
		skip("N", "N toggles the minimap", "minimap toggles", "main.minimap is null (no minimap on this base)")
	else:
		var m0: bool = main.prefs.minimap
		await qa.tap(KEY_N)
		await qa.frames(3)
		s = await _shot("n_minimap")
		check("N", "N toggles the minimap", "prefs.minimap %s" % (not m0), "%s (minimap visible %s)" % [main.prefs.minimap, main.minimap.visible],
			main.prefs.minimap != m0, s)
		await qa.tap(KEY_N)
		await qa.frames(2)
		check("N", "N again restores the minimap", "prefs.minimap %s" % m0, str(main.prefs.minimap), main.prefs.minimap == m0)

# --- Console ----------------------------------------------------------------------------------------

func _console() -> void:
	var c = main.console
	await qa.tap(KEY_T)
	var ok: bool = await _until(func(): return c.is_open(), 2.0)
	check("T", "T opens the console", "console open, empty line", "open %s text '%s'" % [ok, c.edit.text], ok and c.edit.text == "")
	# The log keeps the last MAX_LINES (8) lines, so a count is no proof once it is full (the 2nd/3rd size): the
	# answer is proven by its own text, the help reply's last line, landing as the newest log line.
	var n0: int = c.lines.size()
	var want: String = String(c.help_text().split("\n")[-1])
	if not c.lines.is_empty() and String(c.lines.back()[0]) == want:
		c.print_line("(qa: help check)")   # setup: so an earlier /help answer can't pass this one
	await qa.type_text("/help")
	check("T", "typing into the console", "'/help'", "'%s'" % c.edit.text, c.edit.text == "/help", await _shot("console_typed"))
	await qa.tap(KEY_ENTER)
	ok = await _until(func(): return not c.is_open(), 2.0)
	var last: String = String(c.lines.back()[0]) if not c.lines.is_empty() else ""
	check("Enter", "/help + Enter answers and closes", "newest log line '%s', console closed" % want,
		"lines %d -> %d, newest '%s', open %s" % [n0, c.lines.size(), last, c.is_open()], ok and last == want)
	await qa.tap(KEY_SLASH, false, false, 47)
	ok = await _until(func(): return c.is_open(), 2.0)
	check("/", "/ opens the console with '/'", "open, text '/'", "open %s text '%s'" % [ok, c.edit.text], ok and c.edit.text == "/")
	await qa.tap(KEY_M)
	await qa.frames(2)
	check("/", "keys type while the console is open (M doesn't open the map)", "map closed", "map visible %s" % main.map_view.visible,
		not main.map_view.visible)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not c.is_open(), 2.0)
	check("Esc", "Esc closes the console", "closed", "open %s" % c.is_open(), ok and not main.hud.menu_open())

# --- Screens: open, shot, fit, Esc ---------------------------------------------------------------------

func _screen(id: String, key: Key, is_open: Callable, panel_of: Callable) -> void:
	var kn := "Esc" if key == KEY_ESCAPE else OS.get_keycode_string(key)
	await qa.tap(key)
	var ok: bool = await _until(is_open, 2.0)
	await qa.wait(0.3)
	var s := await _shot("screen_" + id)
	check(kn, "screen %s opens (%s)" % [id, kn], "open", "open %s" % ok, ok, s)
	if not ok:
		return
	var f := _fit(panel_of.call())
	check(kn, "screen %s fits" % id, "panel inside the viewport", f[1], f[0], s)
	await qa.tap(KEY_ESCAPE)
	var closed: bool = await _until(func(): return not is_open.call(), 2.0)
	check("Esc", "Esc closes screen %s" % id, "closed, no pause menu", "closed %s pause %s" % [closed, main.hud.menu_open()],
		closed and (id == "pause" or not main.hud.menu_open()))
	await qa.esc_clear()

func _screens() -> void:
	await _screen("build", KEY_E, func(): return main.inventory.is_open(), func(): return main.inventory.panel)
	await _screen("map", KEY_M, func(): return main.map_view.visible, func(): return main.map_view)
	await _screen("people", KEY_TAB, _people_open, _people_panel)
	await _screen("tech", KEY_R, func(): return main.tech_screen.is_open(), func(): return main.tech_screen.panel)
	await _screen("more", KEY_9, func(): return main.menu_bar.more_open(), func(): return main.menu_bar.more)
	await _screen("console", KEY_T, func(): return main.console.is_open(), func(): return main.console.box)
	await _screen("pause", KEY_ESCAPE, func(): return main.hud.panel.visible, func(): return main.hud.panel)
	skip("right-click", "screen storage", "opens + fits + Esc closes", "needs a storage building in reach (none at a fresh start)")

# --- More rows -------------------------------------------------------------------------------------------

func _more_click(action: String) -> bool:
	await qa.esc_clear()
	await qa.tap(KEY_9)
	if not await _until(func(): return main.menu_bar.more_open(), 2.0):
		check("9", "More opens for row %s" % action, "More popup open", "closed", false)
		return false
	var b: Control = main.menu_bar.more_buttons.get(action)
	if b == null or not b.is_visible_in_tree():
		check("click", "More row %s" % action, "visible button", "none", false)
		return false
	await qa.click(b)
	await qa.frames(3)
	return true

func _more_rows() -> void:
	if await _more_click("options"):
		var ok: bool = await _until(func(): return main.hud.options != null and main.hud.options.visible, 2.0)
		var s := await _shot("more_options")
		check("click", "More > Options opens Options", "options visible", "options visible %s" % ok, ok, s)
		if ok:
			var f := _fit(main.hud.options)
			check("click", "Options panel fits", "inside the viewport", f[1], f[0], s)
			await qa.tap(KEY_ESCAPE)
			ok = await _until(func(): return not main.hud.options.visible and main.hud.panel.visible, 2.0)
			check("Esc", "Esc in Options goes back to the pause menu", "options closed, pause menu shown",
				"options %s pause %s" % [main.hud.options.visible, main.hud.panel.visible], ok)
			await qa.tap(KEY_ESCAPE)
			ok = await _until(func(): return not main.hud.menu_open(), 2.0)
			check("Esc", "Esc again closes the pause menu", "closed", "menu_open %s" % main.hud.menu_open(), ok)
	if await _more_click("save"):
		var ok: bool = await _until(func(): return String(main.hud._toast).begins_with("Save"), 2.0)
		check("click", "More > Save saves", "toast 'Saved'", "toast '%s'" % main.hud._toast, ok and main.hud._toast == "Saved",
			await _shot("more_save"))
	if await _more_click("help"):
		var hp: Control = main.hud_survival.help
		var ok: bool = await _until(func(): return hp.visible, 2.0)
		var s := await _shot("more_controls")
		await qa.wait(1.5)
		check("click", "More > Controls shows the controls card (stays until closed: helpfix)", "help visible, still after 1.5 s",
			"visible %s, after 1.5 s %s (t %.1f)" % [ok, hp.visible, main.hud_survival._help_t], ok and hp.visible, s)
		var f := _fit(hp)
		check("click", "controls card fits", "inside the viewport", f[1], f[0], s)
	if await _more_click("console"):
		var ok: bool = await _until(func(): return main.console.is_open(), 2.0)
		check("click", "More > Console opens the console", "console open", str(ok), ok, await _shot("more_console"))
	if await _more_click("overview"):
		var ok: bool = await _until(func(): return main.overview.is_open(), 2.0)
		check("click", "More > Overview opens People", "overview open, bar slot 4", "open %s bar %d" % [ok, main.menu_bar.open_index()],
			ok and main.menu_bar.open_index() == 3, await _shot("more_overview"))
	await qa.esc_clear()

# --- Esc order + pause menu ---------------------------------------------------------------------------------

func _esc_order() -> void:
	# Map, then the console over it: Esc closes console > map > opens pause > closes pause.
	await qa.tap(KEY_M)
	await _until(func(): return main.map_view.visible, 2.0)
	await qa.tap(KEY_T)
	var ok: bool = await _until(func(): return main.console.is_open(), 2.0)
	check("M,T", "console opens over the map", "map + console open", "map %s console %s" % [main.map_view.visible, main.console.is_open()],
		ok and main.map_view.visible, await _shot("esc_stack"))
	await qa.tap(KEY_ESCAPE)
	await qa.frames(3)
	check("Esc", "Esc 1 closes the console first", "console closed, map open",
		"console %s map %s" % [main.console.is_open(), main.map_view.visible], not main.console.is_open() and main.map_view.visible)
	await qa.tap(KEY_ESCAPE)
	await qa.frames(3)
	check("Esc", "Esc 2 closes the map", "map closed, no pause menu", "map %s pause %s" % [main.map_view.visible, main.hud.menu_open()],
		not main.map_view.visible and not main.hud.menu_open())
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return main.hud.panel.visible and main.sim.paused, 2.0)
	check("Esc", "Esc 3 opens the pause menu (sim paused)", "pause menu, paused", "menu %s paused %s" % [main.hud.panel.visible, main.sim.paused], ok)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not main.hud.menu_open() and not main.sim.paused, 2.0)
	check("Esc", "Esc 4 closes the pause menu (sim runs)", "closed, unpaused", "menu %s paused %s" % [main.hud.menu_open(), main.sim.paused], ok)
	# Build picker + More: More closes the picker (one menu at a time), Esc closes More.
	await qa.tap(KEY_E)
	await qa.tap(KEY_9)
	await qa.frames(3)
	check("E,9", "9 replaces the Build picker with More", "More open, picker closed",
		"more %s picker %s" % [main.menu_bar.more_open(), main.inventory.is_open()], main.menu_bar.more_open() and not main.inventory.is_open())
	await qa.tap(KEY_ESCAPE)
	await qa.frames(3)
	check("Esc", "Esc closes More", "More closed, no pause menu", "more %s pause %s" % [main.menu_bar.more_open(), main.hud.menu_open()],
		not main.menu_bar.more_open() and not main.hud.menu_open())
	skip("Esc", "Esc with colonists selected stops + clears them", "selection cleared", "needs a colonist selection (play_driver covers orders)")
	skip("Esc", "Esc closes a building panel", "panel closed", "needs an own building in reach (none at a fresh start)")

func _pause_menu() -> void:
	await qa.esc_clear()
	await qa.tap(KEY_ESCAPE)
	var ok: bool = await _until(func(): return main.hud.panel.visible, 2.0)
	var s := await _shot("pause_menu")
	check("Esc", "pause menu opens", "panel visible", str(ok), ok, s)
	await qa.tap(KEY_1)
	await qa.frames(3)
	check("1", "menu keys do nothing in the pause menu", "Build closed", "build %s" % _reg().is_open(0), not _reg().is_open(0))
	var resume: Button = qa.button("Resume")
	if resume == null:
		check("click", "pause Resume", "visible button", "none", false)
	else:
		await qa.click(resume)
		ok = await _until(func(): return not main.hud.menu_open() and not main.sim.paused, 2.0)
		check("click", "Resume closes the pause menu", "closed, unpaused", "menu %s paused %s" % [main.hud.menu_open(), main.sim.paused], ok)
	await qa.tap(KEY_ESCAPE)
	await _until(func(): return main.hud.panel.visible, 2.0)
	var opt: Button = qa.button("Options")
	if opt == null:
		check("click", "pause Options", "visible button", "none", false)
	else:
		await qa.click(opt)
		ok = await _until(func(): return main.hud.options != null and main.hud.options.visible, 2.0)
		s = await _shot("pause_options")
		check("click", "pause > Options opens Options", "options visible", str(ok), ok, s)
		var done: Button = qa.button("Done")
		if done != null:
			await qa.click(done)
			ok = await _until(func(): return not main.hud.options.visible and main.hud.panel.visible, 2.0)
			check("click", "Options Done goes back to the pause menu", "options closed, pause shown",
				"options %s pause %s" % [main.hud.options.visible, main.hud.panel.visible], ok)
		else:
			check("click", "Options Done button", "visible 'Done'", "none", false)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not main.hud.menu_open() and not main.sim.paused, 2.0)
	check("Esc", "Esc closes the pause menu, sim runs", "closed, unpaused", "menu %s paused %s" % [main.hud.menu_open(), main.sim.paused], ok)
	if not do_sandbox:
		skip("click", "Save & Quit to Title", "back on the title", "covered by the sandbox section (--sandbox=0)")

# --- Command mode: V / slot 2, tools Z X F K, work areas, the area menu (game/command_mode.gd, ui/area_menu.gd) ----

func _cmd_state() -> String:
	return "active %s tool '%s' zoom %.2f bar open %d" % [qa.cmd_on(), qa.cmd_tool(), main.zoom, main.menu_bar.open_index()]

## Command mode internals worth seeing when Esc misbehaves.
func _cmd_diag() -> String:
	var cm = main.command
	var f: Control = root.get_viewport().gui_get_focus_owner()
	return "focus %s drag %d area_on %s gliding %s menu %s selected_id %d sel %s map %s help %s pause %s" % [
		f.name if f != null else "none", int(cm._drag), cm._area_on,
		cm._gliding, qa.area_menu_open(), int(main.selected_id), str(main.selection.ids()) if main.selection != null else "-",
		main.map_view.visible, main.hud_survival.help.visible, main.hud.menu_open()]

## Tiles between the tile under the screen centre and the hero (wrap-aware).
func _cam_off_hero() -> int:
	return Defs.tile_dist(main.screen_to_tile(_center()), _hero_tile())

## polish2: the tile a right-click order gathers (OrdersRules.gatherable: a tree / rock / boulder / bush / ripe crop,
## no building) nearest `c` within `reach` tiles (ring by ring), or null. v023-rclick: NOT hero_step != "": that
## also matches a pile lying on the ground ("take", e.g. the stone a mined boulder leaves), which colonists walk to.
func _gatherable_near(c: Vector2i, reach: int):
	var s = main.sim
	for r in range(0, reach + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var tt := Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y + dy)
				if OrdersRules.gatherable(s.colony, Defs.tkey(tt.x, tt.y)) and main.building_at(tt) == 0:
					return tt
	return null

## polish2 setup: the hero (and so the camera) onto free ground 2-4 tiles from `t` (the sim's tp cheat, enqueued
## straight to the sim: setup, not the console under test). True when he got there.
func _hero_beside(t: Vector2i) -> bool:
	var s = main.sim
	for r in range(2, 5):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var q := Vector2i(posmod(t.x + dx, Defs.WORLD_W), t.y + dy)
				if not s.hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2) or main.building_at(q) != 0:
					continue
				s.enqueue(Contract.cheat(s.tick, "tp", [q.x, q.y]))
				await _until(func(): return _hero_tile() == q, 2.0)
				return _hero_tile() == q
	return false

## The hero's tile (sim.hero_x / hero_y are sub-tile units; _hero() keeps those for the movement deltas).
func _hero_tile() -> Vector2i:
	return main.sim.hero_tile()

func _area(aid: int):
	return main.sim.orders.areas.get(aid)

func _area_text(aid: int) -> String:
	var ar = _area(aid)
	if ar == null:
		return "area %d gone (areas %s)" % [aid, str(main.sim.orders.areas.keys())]
	return "area %d kind %s open %d prio %d paused %d at (%d,%d) %dx%d" % [aid, ar.kind, int(ar.open), int(ar.prio),
		int(ar.paused), int(ar.x), int(ar.y), int(ar.w), int(ar.h)]

func _area_mid(aid: int) -> Vector2i:
	var ar = _area(aid)
	return Vector2i(posmod(int(ar.x) + int(ar.w) / 2, Defs.WORLD_W), int(ar.y) + int(ar.h) / 2)

## Clicks the area menu button `text`; false (+ FAIL) if it is not there.
func _menu_click(text: String) -> bool:
	var b: Button = qa.area_menu_button(text)
	if b == null:
		check("click", "area menu button '%s'" % text, "a visible button", "none (menu open %s)" % qa.area_menu_open(), false)
		return false
	await qa.click(b)
	return true

func _command_mode() -> void:
	if not ("command" in main) or main.command == null:
		for k in ["V", "Z", "X", "F", "K"]:
			skip(k, "%s (command mode)" % k, "command mode / area tool", "no main.command on this build")
		return
	var reg = _reg()
	var z0: float = main.zoom
	var hero0 := _hero()
	# V enters: the live world zoomed out, the COMMAND card, bar slot 2 shown open.
	await qa.tap(KEY_V)
	var ok: bool = await _until(func(): return qa.cmd_on(), 2.0)
	await qa.wait(0.5)
	var s := await _shot("cmd_enter")
	check("V", "V enters command mode", "active, bar slot 2 open, zoom <= 0.5", _cmd_state(),
		ok and reg.is_open(1) and main.menu_bar.open_index() == 1 and main.zoom <= 0.51, s)
	var card: Control = main.command.card
	var fc := _fit(card)
	check("V", "COMMAND card shows and fits", "visible inside the viewport", "visible %s %s" % [card.is_visible_in_tree(), fc[1]],
		card.is_visible_in_tree() and fc[0])
	if not ok:
		return
	# Z X F K arm their tool (command mode's own state + the card button held down).
	for kind in ["chop", "mine", "gather", "clear"]:
		var k: Key = QaLib.tool_key(kind)
		var kn := OS.get_keycode_string(k)
		await qa.tap(k)
		var armed: bool = await _until(func(): return qa.cmd_tool() == kind, 1.0)
		var b: Button = main.command.buttons.get(kind)
		var ts := ""
		if kind == "chop":
			ts = await _shot("cmd_tool_chop")
		check(kn, "%s arms the %s tool" % [kn, kind], "tool %s, card button held down" % kind,
			"tool '%s' button pressed %s" % [qa.cmd_tool(), str(b.button_pressed) if b != null else "no button"],
			armed and b != null and b.button_pressed, ts)
	await qa.tap(KEY_K)
	ok = await _until(func(): return qa.cmd_tool() == "", 1.0)
	check("K", "K again puts the Clear all tool away", "tool ''", "tool '%s'" % qa.cmd_tool(), ok and qa.cmd_on())
	var gb: Button = main.command.buttons.get("gather")
	if gb != null and gb.is_visible_in_tree():
		await qa.click(gb)
		ok = await _until(func(): return qa.cmd_tool() == "gather", 1.0)
		check("click", "click the card's Gather button arms Gather", "tool gather", "tool '%s'" % qa.cmd_tool(), ok)
	else:
		check("click", "card Gather button", "a visible button", "none", false)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return qa.cmd_tool() == "", 1.0)
	check("Esc", "Esc with a tool armed puts it away, mode stays", "tool '', active", _cmd_state(), ok and qa.cmd_on())
	await _cmd_areas()
	# WASD pans the command camera; the hero stays put (hero read right before: a night knock-out moves him).
	hero0 = _hero()
	await qa.hold_key(KEY_D, 0.7)
	await qa.wait(0.3)
	var away := _cam_off_hero()
	check("D", "D pans the command camera, the hero stays", "camera > 2 tiles off the hero, hero at %s" % hero0,
		"camera %d tiles off, hero at %s" % [away, _hero()], away > 2 and _hero() == hero0)
	# V leaves: the camera glides back to the hero, the player's zoom comes back.
	await qa.tap(KEY_V)
	ok = await _until(func(): return not qa.cmd_on(), 2.0)
	await qa.wait(0.8)
	var off := _cam_off_hero()
	check("V", "V leaves command mode, camera back on the hero", "inactive, slot 2 closed, zoom %.2f, camera <= 1 tile off" % z0,
		"%s, camera %d tiles off" % [_cmd_state(), off], ok and not reg.is_open(1) and is_equal_approx(main.zoom, z0) and off <= 1,
		await _shot("cmd_left"))
	# Menu slot 2 by click enters; Esc (nothing armed) leaves.
	if not await qa.click_menu_slot(2):
		check("click", "click Menu2 enters command mode", "visible node Menu2", "none", false)
		return
	ok = await _until(func(): return qa.cmd_on(), 2.0)
	await qa.wait(0.5)
	check("click", "click Menu2 enters command mode", "active, bar slot 2 open", _cmd_state(), ok and main.menu_bar.open_index() == 1)
	await qa.hold_key(KEY_A, 0.5)
	await qa.wait(0.3)
	var diag := _cmd_diag()
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not qa.cmd_on(), 2.0)
	await qa.wait(0.8)
	off = _cam_off_hero()
	var s2 := await _shot("cmd_esc_leave")
	check("Esc", "Esc (no tool) leaves command mode, camera back", "inactive, zoom %.2f, camera <= 1 tile off" % z0,
		"%s, camera %d tiles off; before Esc: %s" % [_cmd_state(), off, diag], ok and is_equal_approx(main.zoom, z0) and off <= 1, s2)
	if not ok:
		diag = _cmd_diag()
		await qa.tap(KEY_ESCAPE)
		var ok2: bool = await _until(func(): return not qa.cmd_on(), 2.0)
		qa.say("NOTE", "command mode Esc #1 did not leave (%s); Esc #2 leaves: %s" % [diag, ok2])
	if qa.cmd_on():
		await qa.cmd_set(false)

## Z drag = a chop area; right click with a tool; the area menu (priority, pause, type, assign, Esc, remove); K drag.
func _cmd_areas() -> void:
	var areas: Dictionary = main.sim.orders.areas
	await qa.cmd_arm("chop")
	var spot: Array = qa.area_spot("chop", _hero_tile(), 4, 3, 3)
	if spot.is_empty():
		check("Z drag", "trees on screen for a chop area", "a 4x3 rect with >= 3 trees near the hero, on screen",
			"none within 28 tiles", false, await _shot("cmd_no_trees"))
		return
	var aid: int = await qa.area_drag(spot[0], spot[1])
	var ar = _area(aid)
	check("Z drag", "Z + left drag marks a chop area (sim)", "new open chop area at (%d,%d) 4x3" % [spot[0].x, spot[0].y],
		_area_text(aid) if aid != 0 else "no new area (areas %s)" % str(areas.keys()),
		ar != null and String(ar.kind) == "chop" and int(ar.open) == 1 and int(ar.x) == spot[0].x and int(ar.y) == spot[0].y
		and int(ar.w) == 4 and int(ar.h) == 3, await _shot("cmd_chop_area"))
	check("Z drag", "the tool stays armed after the drag", "tool chop", "tool '%s'" % qa.cmd_tool(), qa.cmd_tool() == "chop")
	if ar == null:
		await qa.cmd_arm("")
		return
	await qa.click(main.tile_to_screen(_area_mid(aid)), MOUSE_BUTTON_RIGHT)
	await qa.frames(3)
	check("right click", "right-click with a tool armed puts it away (no menu)", "tool '', area menu closed",
		"tool '%s' menu %s" % [qa.cmd_tool(), qa.area_menu_open()], qa.cmd_tool() == "" and not qa.area_menu_open())
	await qa.esc_clear()
	var ok: bool = await qa.open_area_menu(aid)
	var menu = main.selection.menu
	check("right click", "right-click the area opens its menu", "menu open for area %d, title 'Chop area'" % aid,
		"open %s title '%s'" % [ok, menu.title.text], ok and String(menu.title.text).findn("chop") >= 0, await _shot("cmd_area_menu"))
	if not ok:
		return
	var fm := _fit(menu.card)
	check("-", "area menu fits", "inside the viewport", fm[1], fm[0])
	for pr in [["High", 2], ["Low", 0]]:
		if await _menu_click(pr[0]):
			var want: int = pr[1]
			ok = await _until(func(): return _area(aid) != null and int(_area(aid).prio) == want, 2.0)
			check("click", "area menu Priority %s sets prio %d (sim), menu stays open" % pr, "prio %d, menu open" % want,
				"%s, menu %s" % [_area_text(aid), qa.area_menu_open(aid)], ok and qa.area_menu_open(aid))
	if await _menu_click("Clear all"):
		ok = await _until(func(): return _area(aid) != null and String(_area(aid).kind) == "clear", 2.0)
		check("click", "area menu Change type Clear all (sim)", "kind clear, menu open", "%s, menu %s" % [_area_text(aid),
			qa.area_menu_open(aid)], ok and qa.area_menu_open(aid))
	var asg: Button = menu.assign_button
	check("-", "area menu Assign selected is off with nobody selected", "disabled", "text '%s' disabled %s" % [asg.text, asg.disabled],
		asg.disabled)
	if await _menu_click("Pause"):
		ok = await _until(func(): return _area(aid) != null and int(_area(aid).paused) == 1 and not qa.area_menu_open(), 2.0)
		check("click", "area menu Pause pauses it (sim) and closes", "paused 1, menu closed", "%s, menu %s" % [_area_text(aid),
			qa.area_menu_open()], ok)
	if await qa.open_area_menu(aid) and await _menu_click("Resume"):
		ok = await _until(func(): return _area(aid) != null and int(_area(aid).paused) == 0, 2.0)
		check("click", "area menu Resume (sim)", "paused 0", _area_text(aid), ok)
	await qa.esc_clear()
	ok = await qa.open_area_menu(aid)
	await qa.tap(KEY_ESCAPE)
	await qa.frames(3)
	check("Esc", "Esc closes the area menu first, command mode stays", "menu closed, active, area kept",
		"reopened %s menu %s active %s area %s" % [ok, qa.area_menu_open(), qa.cmd_on(), _area(aid) != null],
		ok and not qa.area_menu_open() and qa.cmd_on() and _area(aid) != null)
	if await qa.open_area_menu(aid) and await _menu_click("Remove"):
		ok = await _until(func(): return _area(aid) == null and not qa.area_menu_open(), 2.0)
		check("click", "area menu Remove removes the area (sim) and closes", "area gone, menu closed",
			"%s, menu %s" % [_area_text(aid), qa.area_menu_open()], ok, await _shot("cmd_removed"))
	# K: a Clear all area by drag, then removed through its menu.
	await qa.cmd_arm("clear")
	spot = qa.area_spot("clear", _hero_tile(), 3, 3, 2)
	if spot.is_empty():
		check("K drag", "gatherables on screen for a Clear all area", "a 3x3 rect with >= 2 near the hero", "none", false)
		await qa.cmd_arm("")
		return
	aid = await qa.area_drag(spot[0], spot[1])
	ar = _area(aid)
	check("K drag", "K + left drag marks a Clear all area (sim)", "new open clear area at (%d,%d) 3x3" % [spot[0].x, spot[0].y],
		_area_text(aid) if aid != 0 else "no new area", ar != null and String(ar.kind) == "clear" and int(ar.open) == 1)
	await qa.cmd_arm("")
	if ar != null and await qa.open_area_menu(aid) and await _menu_click("Remove"):
		await _until(func(): return _area(aid) == null, 2.0)
		check("click", "Clear all area removed by its menu", "area gone", _area_text(aid), _area(aid) == null)

# --- Waypoints: B, the dialog, edit + delete from the map (ui/waypoint_dialog.gd) --------------------------------

func _waypoints() -> void:
	if not ("wp_dialog" in main) or main.wp_dialog == null or main.sim.get("explore") == null:
		skip("B", "B new waypoint dialog", "dialog", "no main.wp_dialog / sim.explore on this build")
		return
	var dlg = main.wp_dialog
	var wps: Array = main.sim.explore.waypoints
	var n0 := wps.size()
	var hero := _hero_tile()
	await qa.tap(KEY_B)
	var ok: bool = await _until(func(): return qa.wp_open(), 2.0)
	await qa.frames(2)
	var f: Control = root.get_viewport().gui_get_focus_owner()
	check("B", "B opens the New waypoint dialog, name box focused", "open, title 'New waypoint', focus Name",
		"open %s title '%s' focus %s" % [ok, dlg.title.text, f.name if f != null else "none"],
		ok and String(dlg.title.text) == "New waypoint" and f == dlg.edit, await _shot("wp_new"))
	var fp := _fit(dlg.panel)
	check("B", "waypoint dialog fits", "inside the viewport", fp[1], fp[0])
	check("B", "the dialog's tile is the hero's", "tile %s" % hero, "tile %s" % dlg.tile, dlg.tile == hero)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not qa.wp_open(), 2.0)
	await qa.frames(3)
	check("Esc", "Esc cancels the dialog, nothing added", "closed, %d waypoints" % n0, "open %s, %d waypoints" % [qa.wp_open(), wps.size()],
		ok and wps.size() == n0 and not main.hud.menu_open())
	var letters := "ABCDEFG"
	var nm := "QA Camp " + letters[counts.size() % letters.length()]
	var w: Dictionary = await qa.wp_create(nm)
	check("B, type, Enter", "typed name + Enter creates the waypoint (sim)", "'%s' at %s, dialog closed" % [nm, hero],
		("id %d '%s' at (%d,%d), dialog open %s" % [int(w.id), w.name, int(w.x), int(w.y), qa.wp_open()]) if not w.is_empty()
		else "none (names %s)" % str(wps.map(func(x): return String(x.name))),
		not w.is_empty() and Vector2i(int(w.x), int(w.y)) == hero and not qa.wp_open())
	if w.is_empty():
		await qa.esc_clear()
		return
	var id := int(w.id)
	var sp = await qa.wp_map_point(id)
	check("M", "the waypoint shows on the map (pin hit test)", "map open, waypoint_at finds %d" % id,
		"map %s point %s" % [main.map_view.visible, str(sp)], main.map_view.visible and sp != null, await _shot("wp_map"))
	if sp == null:
		await qa.esc_clear()
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	ok = await _until(func(): return qa.wp_open() and int(dlg.wp_id) == id, 2.0)
	check("right click", "map right-click the pin opens Edit waypoint", "title 'Edit waypoint', Hide + Delete shown",
		"open %s title '%s' hide %s delete %s" % [qa.wp_open(), dlg.title.text, dlg.hide_btn.is_visible_in_tree(), dlg.delete_btn.is_visible_in_tree()],
		ok and String(dlg.title.text) == "Edit waypoint" and dlg.hide_btn.is_visible_in_tree() and dlg.delete_btn.is_visible_in_tree(),
		await _shot("wp_edit"))
	if not ok:
		await qa.esc_clear()
		return
	# Edit: a new name + Enter renames it in the sim.
	var nm2 := nm.replace("Camp", "Edited")
	await qa.fill(dlg.edit, nm2)
	await qa.tap(KEY_ENTER)
	ok = await _until(func(): return String(main.sim.explore.waypoint(id).get("name", "")) == nm2 and not qa.wp_open(), 3.0)
	check("type, Enter", "editing the name + Enter renames it (sim)", "'%s', dialog closed" % nm2,
		"'%s' open %s" % [main.sim.explore.waypoint(id).get("name", "(gone)"), qa.wp_open()], ok)
	await _wp_hide(id)
	# Delete asks once ("Delete?" + Yes), then removes it.
	sp = await qa.wp_map_point(id)
	if sp == null:
		check("M", "edited waypoint still on the map", "pin hit", "none", false)
		await qa.esc_clear()
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	await _until(func(): return qa.wp_open() and int(dlg.wp_id) == id, 2.0)
	await qa.click(dlg.delete_btn)
	await qa.frames(3)
	check("click", "Delete asks to confirm first", "button 'Yes', 'Delete?' shown, waypoint kept",
		"button '%s' confirm %s kept %s" % [dlg.delete_btn.text, dlg.confirm_label.is_visible_in_tree(), not main.sim.explore.waypoint(id).is_empty()],
		String(dlg.delete_btn.text) == "Yes" and dlg.confirm_label.is_visible_in_tree() and not main.sim.explore.waypoint(id).is_empty(),
		await _shot("wp_delete_confirm"))
	await qa.click(dlg.delete_btn)
	ok = await _until(func(): return main.sim.explore.waypoint(id).is_empty() and not qa.wp_open(), 3.0)
	check("click", "Yes deletes the waypoint (sim), dialog closes", "waypoint %d gone" % id,
		"gone %s open %s" % [main.sim.explore.waypoint(id).is_empty(), qa.wp_open()], ok)
	await qa.esc_clear()

# --- Trade (slot 7) and Economy (slot 6, state only) ----------------------------------------------------------

func _trade_econ() -> void:
	var reg = _reg()
	var ti: int = reg.slot_of("trade")
	if not ("trade_screen" in main) or main.trade_screen == null or ti < 0:
		skip("7", "Trade slot 7", "trade screen", "no main.trade_screen on this build")
	else:
		var met: bool = main.sim.trade != null and main.sim.trade.any_met()
		check("-", "Trade slot %d unlock follows first contact" % (ti + 1), "unlocked %s (met %s)" % [met, met],
			"unlocked %s" % reg.is_unlocked(ti), reg.is_unlocked(ti) == met or reg.sandbox_on())
		await qa.tap((KEY_1 + ti) as Key)
		await qa.frames(3)
		if reg.is_unlocked(ti):
			await _trade_opens(str(ti + 1))
		else:
			var hb := main.menu_bar.hint_box as Control
			var shown: bool = await _until(func(): return hb.visible, 1.0)
			var txt: String = main.menu_bar.hint_label.text
			check(str(ti + 1), "Trade before contact: locked with its hint", "closed, MenuHint '%s'" % MenuReg.HINT_TRADE,
				"open %s hint visible %s '%s'" % [main.trade_screen.is_open(), shown, txt],
				not main.trade_screen.is_open() and shown and txt.find(MenuReg.HINT_TRADE) >= 0, await _shot("trade_locked"))
	var ei: int = reg.slot_of("economy")
	if reg.is_unlocked(ei):
		await _toggle(KEY_G, "Economy", func(): return reg.is_open(ei))
	else:
		for kk in [[KEY_G, "G"], [(KEY_1 + ei) as Key, str(ei + 1)]]:
			await qa.esc_clear()
			await qa.tap(kk[0])
			var hb := main.menu_bar.hint_box as Control
			var shown: bool = await _until(func(): return hb.visible, 1.0)
			check(kk[1], "Economy before the charter: %s keeps it closed with its hint" % kk[1], "closed, MenuHint '%s'" % reg.hint(ei),
				"open %s hint %s '%s'" % [main.econ_screen.is_open(), shown, main.menu_bar.hint_label.text],
				not main.econ_screen.is_open() and shown, await _shot("econ_locked_" + kk[1]))
	await qa.esc_clear()

## Trade slot pressed: the screen is open, fits, Esc closes it.
func _trade_opens(key: String) -> void:
	var ok: bool = await _until(func(): return main.trade_screen.is_open(), 2.0)
	var s := await _shot("trade_open")
	var f := _fit(main.trade_screen.panel)
	check(key, "Trade screen opens", "open, bar slot 7 open", "open %s bar %d" % [ok, main.menu_bar.open_index()],
		ok and main.menu_bar.open_index() == 6, s)
	check(key, "Trade screen fits", "inside the viewport", f[1], f[0])
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not main.trade_screen.is_open(), 2.0)
	check("Esc", "Esc closes the Trade screen", "closed", "open %s" % main.trade_screen.is_open(), ok)

# --- Sandbox world (once, at the last size): title by clicks, the town, every slot, picker, instant build ------------

## Clicks a title Control found by name, scrolling it into view first. False (+ FAIL) when missing / off-screen.
func _title_click(nm: String, what: String) -> bool:
	if main.title.current_page() == "create" and nm != "Create":
		await TitleMore.open(qa)           # v021-fixup: rows behind "More options"
	var c := qa.node(nm) as Control
	if c == null:
		check("click", what, "visible node %s" % nm, "none", false)
		return false
	var seen := false
	if TitleMore.inside(qa, c):
		seen = await TitleMore.reveal(qa, c)
	else:
		seen = await qa.scroll_into_view(c)
	if not seen:
		var f := _fit(c)
		check("click", what, "node %s on screen" % nm, f[1], false, await _shot("offscreen_" + nm))
		return false
	await qa.click(c)
	return true

func _sandbox_title() -> void:
	await qa.esc_clear()
	if _own_world == "":
		_own_world = String(main.world_id)
	_quit_tick = int(main.sim.tick)
	_quit_hero = _hero_tile()
	await qa.tap(KEY_ESCAPE)
	await _until(func(): return main.hud.panel.visible, 2.0)
	var sq: Button = qa.button("Save & Quit to Title")
	if sq == null:
		check("click", "pause > Save & Quit to Title", "visible button", "none", false)
		return
	await qa.click(sq)
	var ok: bool = await _until(func(): return main.title.visible and not main.playing, 20.0)
	check("click", "Save & Quit to Title returns to the title", "title visible, not playing",
		"title %s playing %s" % [main.title.visible, main.playing], ok, await _shot("quit_title"))
	if not ok:
		return
	var sp: Button = qa.button("Singleplayer")
	if sp == null:
		check("click", "title Singleplayer button", "visible", "none", false)
		return
	await qa.click(sp)
	await _until(func(): return main.title.current_page() == "worlds", 5.0)
	var row := _world_row_id(_own_world)    # QA C2-1: by id, never by name (a killed run's same-named world)
	check("-", "world list shows the saved QA check world", "the row World_%s (this run's world)" % _own_world, row.name if row != null else "none",
		row != null, await _shot("worlds_after_quit"))
	if row != null:
		await _world_list_ops(row)
		if main.playing:
			check("-", "back on the title after the world list checks", "title", "playing", false)
			return
		if main.title.current_page() != "worlds":
			await qa.tap(KEY_ESCAPE)
			await _until(func(): return main.title.current_page() == "worlds", 3.0)
	if not await _title_click("CreateNewWorld", "Create New World"):
		return
	await _until(func(): return main.title.current_page() == "create", 5.0)
	var wn := qa.node("WorldName") as LineEdit
	var sd := (await TitleMore.find(qa, "Seed")) as LineEdit
	if wn == null or sd == null:
		check("type", "create page fields", "WorldName + Seed", "missing", false)
		return
	await qa.fill(wn, SANDBOX_NAME)
	await qa.fill(sd, seed_text)
	if await _title_click("Type_Sandbox", "World type Sandbox"):
		var box := qa.node("SandboxOptions", null, false) as Control
		ok = await _until(func(): return main.title.world_type == "sandbox" and box != null and box.is_visible_in_tree(), 2.0)
		check("click", "World type Sandbox shows the sandbox rows", "world_type sandbox, SandboxOptions visible",
			"world_type %s rows %s" % [main.title.world_type, box != null and box.is_visible_in_tree()], ok)
	if await _title_click("Start_Developedtown", "Start Developed town"):
		check("click", "Start: Developed town", "sandbox_start town", main.title.sandbox_start, main.title.sandbox_start == "town")
	var ib := qa.node("InstantBuild") as Button
	if ib != null:
		var on0: bool = main.title.instant_build
		if await _title_click("InstantBuild", "Instant build toggle"):
			await qa.frames(2)
			check("click", "Instant build toggles by click", "instant_build %s" % (not on0), "%s '%s'" % [main.title.instant_build, ib.text],
				main.title.instant_build != on0)
		if not main.title.instant_build:
			await _title_click("InstantBuild", "Instant build back on")
			await qa.frames(2)
	check("-", "Instant build: On", "instant_build true, text 'Instant build: On'",
		"%s '%s'" % [main.title.instant_build, ib.text if ib != null else "no button"],
		main.title.instant_build and ib != null and ib.text == "Instant build: On", await _shot("sandbox_create"))
	if not await _title_click("Create", "Create (sandbox)"):
		return
	ok = await _until(func(): return bool(main.playing), 60.0)
	check("click", "Create -> sandbox world playing", "main.playing true", str(main.playing), ok)
	await qa.wait(2.0)

## The visible world list row (Button World_<id>) for world `id`, or null. QA C2-1: rows are found by id only; by
## name the run once picked a killed run's leftover "QA check s7" (tick-0 save) instead of its own "QA check s7 (2)".
func _world_row_id(id: String) -> Control:
	if id == "":
		return null
	for r in root.find_children("World_*", "Button", true, false):
		if (r as Control).is_visible_in_tree() and _row_id(r) == id:
			return r
	return null

func _sandbox_town() -> void:
	var c = main.sim.colony
	var plan: int = SandboxSim.TOWN_PLAN.size()
	var done := 0
	var total := 0
	for b in c.buildings:
		if String(b.kind) == "crate":
			continue
		total += 1
		if b.done:
			done += 1
	var s := await _shot("sandbox_town")
	check("-", "sandbox flags on", "colony.sandbox true, instant_build true", "sandbox %s instant %s" % [c.sandbox, c.instant_build],
		c.sandbox and c.instant_build, s)
	check("-", "Developed town buildings", ">= %d finished (TOWN_PLAN)" % plan, "%d finished of %d" % [done, total], done >= plan)
	check("-", "Developed town colonists", ">= %d" % SandboxSim.TOWN_COLONISTS, str(c.population()),
		c.population() >= SandboxSim.TOWN_COLONISTS)
	# A citizens Developed town (every title-made world since lane cit-bal) starts pre-charter by design (sim/sandbox.gd:
	# NO_CHARTER: the families run it). Owen 12-13: "make sure when you sign the charter the transition to currency works
	# properly": sign it here through the Town Hall panel's real buttons, then check the money it brings in.
	if c.cit != null:
		check("-", "Developed town (citizens) starts pre-charter", "colony.econ null, not chartered",
			"econ %s chartered %s" % [c.econ != null, Charter.chartered(c)], c.econ == null and not Charter.chartered(c))
		await _sign_charter_by_clicks()
	check("-", "Developed town chartered", "colony.econ set", "econ %s" % (c.econ != null), c.econ != null)

## Right click the Town Hall, click Sign the town charter, then Sign it; the sim charters the town (econ, currency,
## handover of the families' goods) and the panel names the money. Every step by real clicks; text vs sim.
func _sign_charter_by_clicks() -> void:
	var c = main.sim.colony
	var hall = null
	for b in c.buildings:
		if String(b.kind) == Charter.KIND and b.done:
			hall = b
	if hall == null:
		check("-", "a finished Town Hall in the Developed town", "one", "none", false)
		return
	await qa.esc_clear()
	await _unpause()
	await _walk_near(Vector2i(int(hall.x), int(hall.y)), 2, 30)
	var sp = _bpoint(int(hall.id))
	if sp == null:
		check("right click", "Town Hall on screen", "a clickable tile", "none (dist %d)" % _bdist(hall), false, await _shot("charter_hall_offscreen"))
		return
	var panel: Control = main.hud_colony.panel
	var cp = main.hud_colony.charter
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	var ok: bool = await _until(func(): return panel.visible and main.selected_id == int(hall.id) and cp.visible, 2.0)
	check("right click", "right click the Town Hall opens its panel with the charter", "panel + CharterPanel visible, selected %d" % int(hall.id),
		"panel %s charter %s selected %d" % [panel.visible, cp.visible, main.selected_id], ok, await _shot("charter_panel"))
	if not ok:
		await qa.esc_clear()
		return
	var sign_btn: Button = cp.sign_btn
	var info0: String = cp.info.text
	var want0: String = cp.EXPLAIN_CIT + "\n" + Charter.CITIZENS_NOTE
	check("-", "Town Hall panel explains the charter (citizens)", "Sign button shown, text = EXPLAIN_CIT + CITIZENS_NOTE",
		"sign %s, text '%s'" % [sign_btn.is_visible_in_tree(), info0.left(60)], sign_btn.is_visible_in_tree() and info0 == want0)
	await qa.scroll_into_view(sign_btn)
	await qa.click(sign_btn)
	ok = await _until(func(): return cp.confirm_row.is_visible_in_tree(), 2.0)
	var shown_panel: Rect2 = QaLib.rect_of(panel)       # lane v021-charter: the rects the moment the confirm shows
	var shown_yes: Rect2 = QaLib.rect_of(cp.yes_btn)
	check("click", "Sign the town charter asks to confirm", "confirm row shown, 'Sign the town charter now?'",
		"confirm %s, text '%s'" % [cp.confirm_row.is_visible_in_tree(), cp.info.text.left(60)],
		ok and cp.info.text.begins_with("Sign the town charter now?"), await _shot("charter_confirm"))
	if not ok:
		await qa.esc_clear()
		return
	# lane v021-charter: the panel must not re-lay out while the confirm shows (it used to stay tall and narrow for up
	# to one 4x/s refresh, then jump wide; colony_hud.gd re-places it on min-size change now). Rects at show time vs
	# ~2 s later (8 panel refreshes; read before the confirm shot), and "Sign it" read again just before the press.
	await qa.wait(2.0)
	var later_panel: Rect2 = QaLib.rect_of(panel)
	var later_yes: Rect2 = QaLib.rect_of(cp.yes_btn)
	check("-", "Town Hall panel keeps its size while the charter confirm is open", "panel rect at show = rect 2 s later",
		"shown %s, 2 s later %s; Sign it %s -> %s" % [shown_panel, later_panel, shown_yes, later_yes],
		_same_rect(shown_panel, later_panel) and _same_rect(shown_yes, later_yes), await _shot("charter_confirm_later"))
	# r6 sandbox (shots charter_confirm vs charter_signed): with the confirm row and the small-town warning the panel
	# first lays out tall and narrow (it overlaps the bottom cluster, so _place_panel narrows it), then on the next 4x/s
	# refresh settles short and wide; "Sign it" moved ~85 px left, the press/release landed on its old spot and nothing
	# happened. Click it where it rests: wait until its rect holds still for 0.6 s (longer than one panel refresh).
	var moved: float = await _settle(cp.yes_btn, 0.6, 4.0)
	var press_yes: Rect2 = QaLib.rect_of(cp.yes_btn)    # read just before the press: where the click will land
	check("-", "Sign it is where it was shown, right before the press", "rect %s" % shown_yes,
		"rect %s (moved %.0f px while settling)" % [press_yes, moved] + ("" if _same_rect(shown_yes, press_yes) else
		": the Town Hall panel moved after the confirm showed, a player's click would miss"), _same_rect(shown_yes, press_yes))
	await qa.click(cp.yes_btn)
	ok = await _until(func(): return Charter.chartered(c) and c.econ != null, 10.0)
	await qa.frames(6)                       # the panel refreshes 4x a second
	var cur: String = Charter.currency_name(c)
	var sym: String = Charter.currency_symbol(c)
	# currency_name/symbol are "" until the town is chartered (sim/charter.gd), so a failed sign used to print an
	# expectation of "the  ()"; say so instead of a blank-looking expectation.
	var want1: String = "Signed. The town's money is the %s (%s)." % [cur, sym] if Charter.chartered(c) else \
		"Signed. The town's money is the <name> (<sym>). (not chartered: no currency yet)"
	check("click", "Sign it charters the town", "chartered, colony.econ set", "chartered %s econ %s (Sign it moved %.0f px before it settled)" % [
		Charter.chartered(c), c.econ != null, moved], ok, await _shot("charter_signed"))
	check("-", "charter: the panel names the town's money", "'%s'" % want1, "'%s'" % cp.info.text.left(want1.length() + 10),
		ok and cur != "" and sym != "" and cp.info.text.begins_with(want1))
	check("-", "charter: the families' goods went to the public stores", "cit.chartered true, no family claims",
		"cit.chartered %s claims %d" % [bool(c.cit.chartered), _family_claims(c)], bool(c.cit.chartered) and _family_claims(c) == 0)
	check("-", "charter: the Sign button is gone", "hidden", "visible %s" % sign_btn.is_visible_in_tree(), not sign_btn.is_visible_in_tree())
	main.deselect()
	await qa.frames(3)

## Two screen rects the same to within 1 px (a re-laid-out panel moves tens of px).
static func _same_rect(a: Rect2, b: Rect2) -> bool:
	return absf(a.position.x - b.position.x) <= 1.0 and absf(a.position.y - b.position.y) <= 1.0 and \
		absf(a.size.x - b.size.x) <= 1.0 and absf(a.size.y - b.size.y) <= 1.0

func _family_claims(c) -> int:
	var hh = c.cit.hh
	var n := 0
	if hh == null:
		return 0
	for v in hh.claims:
		n += int(v)
	return n

func _sandbox_slots() -> void:
	var reg = _reg()
	check("-", "menu registry sandbox on", "sandbox_on true", str(reg.sandbox_on()), reg.sandbox_on())
	for i in 9:
		var nm := _slot_name(i)
		var k := str(i + 1)
		var has_screen: bool = MenuReg._has_screen(reg.entry(i))
		await qa.esc_clear()
		await qa.tap((KEY_1 + i) as Key)
		await qa.frames(3)
		if has_screen:
			var ok: bool = await _until(func(): return reg.is_open(i), 2.0)
			if i == 1:
				await qa.wait(0.5)
			check(k, "sandbox slot %d %s opens" % [i + 1, nm], "unlocked, open", "unlocked %s open %s" % [reg.is_unlocked(i), ok],
				reg.is_unlocked(i) and ok, await _shot("sb_menu%d" % (i + 1)))
			if i == reg.slot_of("trade") and ok:
				var f := _fit(main.trade_screen.panel)
				check(k, "sandbox Trade screen fits", "inside the viewport", f[1], f[0])
			await qa.tap((KEY_1 + i) as Key)
			ok = await _until(func(): return not reg.is_open(i), 2.0)
			check(k, "sandbox slot %d %s same key closes" % [i + 1, nm], "closed", "open %s" % reg.is_open(i), ok)
		else:
			var hb := main.menu_bar.hint_box as Control
			var shown: bool = await _until(func(): return hb.visible, 1.0)
			var txt: String = main.menu_bar.hint_label.text
			check(k, "sandbox slot %d %s: no screen yet -> hint" % [i + 1, nm], "closed, MenuHint '%s'" % MenuReg.HINT_BUILDING,
				"open %s hint visible %s '%s'" % [reg.is_open(i), shown, txt],
				not reg.is_open(i) and shown and txt.find(MenuReg.HINT_BUILDING) >= 0, await _shot("sb_menu%d_hint" % (i + 1)))
		if qa.cmd_on():
			await qa.cmd_set(false)
	await qa.esc_clear()

func _sandbox_build() -> void:
	await qa.tap(KEY_E)
	var ok: bool = await _until(func(): return main.inventory.is_open(), 2.0)
	var locked: Array = []
	var n := 0
	for id in main.inventory.tiles:
		n += 1
		if main.inventory.is_locked(id):
			locked.append(id)
	check("E", "sandbox Build picker: nothing locked", "open, 0 locked of all tiles", "open %s, %d locked of %d %s" % [ok, locked.size(), n,
		str(locked)], ok and n > 0 and locked.is_empty(), await _shot("sb_picker"))
	# Instant build: a 1x1 / small building placed by the picker + ghost + left click is finished at once.
	var kind := ""
	for k in ["campfire", "well", "house"]:
		if main.inventory.tiles.has(k):
			kind = k
			break
	if kind == "":
		check("E", "a small building in the picker", "campfire / well / house tile", "none", false)
		await qa.esc_clear()
		return
	var t: Control = main.inventory.tiles[kind]
	await qa.scroll_into_view(t)
	await qa.click(t)
	ok = await _until(func(): return main.build_kind == kind and not main.inventory.is_open(), 2.0)
	check("click", "sandbox picker click holds %s" % kind, "build_kind %s" % kind, "'%s'" % main.build_kind, ok)
	var target = _free_spot(kind)          # (after the picker closed: it covers the middle of the screen)
	if target == null:
		check("left click", "instant build spot", "a free %s spot 2-6 tiles from the hero, on screen" % kind, "none", false,
			await _shot("sb_no_spot"))
		await qa.esc_clear()
		await qa.tap(KEY_Q)
		return
	var sz: Vector2i = Defs.bdef(kind).size
	var px: float = Defs.TILE_PX * float(main.zoom)
	var pos: Vector2 = main.tile_to_screen(target) + Vector2(sz - Vector2i.ONE) * 0.5 * px
	for i in 4:
		await qa.point(pos)
		await qa.frames(2)
		if main.ghost_tile == target:
			break
		pos += Vector2(Vector2i(Defs.wrap_dx(target.x, main.ghost_tile.x), target.y - main.ghost_tile.y)) * px
	await qa.click(pos)   # simp-b: one place rule (simp-a item 1), left click places
	var placed := func():
		for pb in main.sim.colony.buildings:
			if String(pb.kind) == kind and int(pb.x) == target.x and int(pb.y) == target.y:
				return pb
		return null
	await _until(func(): return placed.call() != null, 2.0)
	var b = placed.call()
	check("left click", "instant build: the placed %s is finished at once" % kind, "a done %s at %s" % [kind, target],
		("done %s" % b.done) if b != null else "nothing placed (ghost %s ok %s err '%s')" % [main.ghost_tile, main.ghost_ok,
		main.sim.placement_error(kind, target.x, target.y)], b != null and bool(b.done), await _shot("sb_instant"))
	await qa.tap(KEY_Q)
	await qa.frames(2)
	check("Q", "Q empties the hand (sandbox)", "build_kind ''", "'%s'" % main.build_kind, main.build_kind == "")

## A tile near the hero (2..6 tiles) where `kind` can go and whose ghost point is on screen, clear of the HUD.
func _free_spot(kind: String):
	var h := _hero_tile()
	var sz: Vector2i = Defs.bdef(kind).size
	for r in range(2, 7):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if main.sim.placement_error(kind, t.x, t.y) != "":
					continue
				if qa.world_point(t) == null or qa.world_point(t + sz - Vector2i.ONE) == null:
					continue
				return t
	return null

# --- Q2 additions (lane qanight-check, QA run 2): every control by real input ------------------------------

## Setup only (never the control being checked): a console line run as if typed + Enter.
func _setup_cmd(line: String) -> void:
	main.console.submit(line)
	await qa.frames(3)

func _pause_sim() -> void:
	if not main.sim.paused:
		await qa.tap(KEY_P)
		await _until(func(): return main.sim.paused, 2.0)
	await qa.frames(2)

## Setup: /tp the hero to a free tile rmin..maxr rings from t (nearest first) and wait till it is there. True = the
## hero ended rmin..maxr from t (the sim may pick a neighbour when a family's new site took the tile meanwhile:
## /tp lands on the nearest free tile). False = none free / landed out of that range.
## rmin 1 for a gather target: the hero standing ON the bush is not "a gatherable tile 1..r away" (r3 1920).
func _tp_near(t: Vector2i, maxr: int, rmin := 0) -> bool:
	var s = main.sim
	for r in range(rmin, maxr + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var q := Vector2i(posmod(t.x + dx, Defs.WORLD_W), t.y + dy)
				if s.hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
					var h0 := _hero_tile()
					await _setup_cmd("/tp %d %d" % [q.x, q.y])
					if not await _until(func(): return _hero_tile() == q, 2.0):
						await _until(func(): return _hero_tile() != h0, 1.0)
					var h := _hero_tile()
					var d: int = maxi(absi(Defs.wrap_dx(h.x, t.x)), absi(h.y - t.y))
					return d >= rmin and d <= maxr
	return false

func _unpause() -> void:
	if main.sim.paused:
		await qa.tap(KEY_P)
		await _until(func(): return not main.sim.paused, 2.0)

## Holds WASD toward tile t until the hero is within `within` tiles (Chebyshev). False if it never got there.
func _walk_near(t: Vector2i, within: int, max_steps := 16) -> bool:
	for i in max_steps:
		var h := _hero_tile()
		var dx: int = Defs.wrap_dx(t.x, h.x)
		var dy: int = t.y - h.y
		if maxi(absi(dx), absi(dy)) <= within:
			return true
		var k: Key = (KEY_D if dx > 0 else KEY_A) if absi(dx) >= absi(dy) else (KEY_S if dy > 0 else KEY_W)
		await qa.hold_key(k, 0.35)
	var h2 := _hero_tile()
	return maxi(absi(Defs.wrap_dx(t.x, h2.x)), absi(t.y - h2.y)) <= within

## Screen point of building id: its tile nearest the hero that is on screen and clear of the HUD, or null.
func _bpoint(id: int):
	var b = main.sim.colony.building(id)
	if b == null:
		return null
	var sz: Vector2i = Defs.bdef(b.kind).size
	var h := _hero_tile()
	var best = null
	var bd := 1 << 30
	for oy in sz.y:
		for ox in sz.x:
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			if main.building_at(t) != id:
				continue
			var sp = qa.world_point(t)
			if sp == null:
				continue
			var d: int = maxi(absi(Defs.wrap_dx(t.x, h.x)), absi(t.y - h.y))
			if d < bd:
				bd = d
				best = sp
	return best

## Distance (tiles, Chebyshev) from the hero to building b's nearest tile.
func _bdist(b) -> int:
	var sz: Vector2i = Defs.bdef(b.kind).size
	var h := _hero_tile()
	var best := 1 << 30
	for oy in sz.y:
		for ox in sz.x:
			var t := Vector2i(posmod(int(b.x) + ox, Defs.WORLD_W), int(b.y) + oy)
			best = mini(best, maxi(absi(Defs.wrap_dx(t.x, h.x)), absi(t.y - h.y)))
	return best

## Nearest gatherable tile 1..maxr from the hero, on screen and clear of the HUD, no building on it; or null.
func _gather_tile(maxr: int):
	var s = main.sim
	var h := _hero_tile()
	for r in range(1, maxr + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.hero_step(t) == "" or main.building_at(t) != 0:
					continue
				if qa.world_point(t) == null:
					continue
				return t
	return null

## Nearest tile the hero can gather 1..maxr from the hero (on screen or not), no building on it; or null.
func _gather_tile_world(maxr: int):
	var s = main.sim
	var h := _hero_tile()
	for r in range(1, maxr + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if s.hero_step(t) != "" and main.building_at(t) == 0:
					return t
	return null

## A free spot for `kind` rmin..rmax tiles from the hero, its ghost corners on screen; or null.
func _free_spot_r(kind: String, rmin: int, rmax: int):
	var h := _hero_tile()
	var sz: Vector2i = Defs.bdef(kind).size
	for r in range(rmin, rmax + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if main.sim.placement_error(kind, t.x, t.y) != "":
					continue
				if qa.world_point(t) == null or qa.world_point(t + sz - Vector2i.ONE) == null:
					continue
				return t
	return null

## A left-hold walk for `kind` over fresh ground: [start, dir, step_tiles, free_spots] or null. The walk is 8 pointer
## steps of step_tiles from start's ghost point along dir; picks the start 2-6 tiles from the hero and the direction
## whose walk crosses the most free spots (>= 3 needed) that are in place reach, on screen and clear of the HUD.
func _hold_path(kind: String):
	var h := _hero_tile()
	var sz: Vector2i = Defs.bdef(kind).size
	var best = null
	for r in range(2, 7):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t0 := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if main.sim.placement_error(kind, t0.x, t0.y) != "":
					continue
				for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var sd: int = sz.x if dir.x != 0 else sz.y
					var step: float = (sd + 1) * 0.5
					var n := 0
					var last := -1000
					for i in range(0, 9):
						var k: int = roundi(i * step)
						if k - last < sd:
							continue   # overlaps the spot counted before it
						var t := Vector2i(posmod(t0.x + dir.x * k, Defs.WORLD_W), t0.y + dir.y * k)
						var far := t + sz - Vector2i.ONE
						if main.sim.placement_error(kind, t.x, t.y) != "" or main._dist(t) > main.PLACE_REACH \
								or main._dist(far) > main.PLACE_REACH:
							continue
						if qa.world_point(t) == null or qa.world_point(far) == null:
							continue
						n += 1
						last = k
					if n >= 3 and (best == null or n > int(best[3])):
						best = [t0, dir, step, n]
				if best != null and int(best[3]) >= 6:
					return best
	return best

## Points the ghost of the held building at `target` (top-left) and returns that screen point.
func _aim_ghost(kind: String, target: Vector2i) -> Vector2:
	var sz: Vector2i = Defs.bdef(kind).size
	var px: float = Defs.TILE_PX * float(main.zoom)
	var pos: Vector2 = main.tile_to_screen(target) + Vector2(sz - Vector2i.ONE) * 0.5 * px
	for i in 4:
		await qa.point(pos)
		await qa.frames(2)
		if main.ghost_tile == target:
			break
		pos += Vector2(Vector2i(Defs.wrap_dx(target.x, main.ghost_tile.x), target.y - main.ghost_tile.y)) * px
	return pos

func _building_at_xy(kind: String, t: Vector2i):
	for b in main.sim.colony.buildings:
		if String(b.kind) == kind and int(b.x) == t.x and int(b.y) == t.y:
			return b
	return null

# Arrow keys move like WASD.
func _arrows() -> void:
	await _unpause()
	for kd in [[KEY_RIGHT, "Right arrow", Vector2i(1, 0)], [KEY_LEFT, "Left arrow", Vector2i(-1, 0)],
			[KEY_DOWN, "Down arrow", Vector2i(0, 1)], [KEY_UP, "Up arrow", Vector2i(0, -1)]]:
		var d: Vector2i = await _hold_move(kd[0], 0.8)
		var dirv: Vector2i = kd[2]
		check(OS.get_keycode_string(kd[0]), "%s moves the hero" % kd[1], "hero moves %s" % str(dirv), "delta %s (sub-units)" % str(d),
			(d.x * dirv.x + d.y * dirv.y) > 0)

# Survival Build picker: locked (tech) tiles dim with a lock and can't be picked.
func _locked_tiles() -> void:
	await qa.tap(KEY_E)
	if not await _until(func(): return main.inventory.is_open(), 2.0):
		check("E", "Build picker opens (locked tiles)", "open", "closed", false)
		return
	var locked: Array = []
	for id in main.inventory.tiles:
		if main.inventory.is_locked(id):
			locked.append(id)
	var s := await _shot("picker_locked")
	check("E", "survival Build picker has locked tiles", ">= 1 locked (tech)", "%d locked: %s" % [locked.size(), ",".join(locked.slice(0, 6))],
		not locked.is_empty(), s)
	for id in locked:
		var t: Control = main.inventory.tiles[id]
		if t == null or not t.is_visible_in_tree():
			continue
		if not await qa.scroll_into_view(t):
			continue
		var hk: String = main.build_kind
		await qa.click(t)
		await qa.frames(3)
		check("click", "clicking locked tile %s picks nothing" % id, "hand unchanged, picker open, hint '%s'" % String(main.inventory._locked.get(id, "")),
			"hand '%s' open %s" % [main.build_kind, main.inventory.is_open()], main.build_kind == hk and main.inventory.is_open(),
			await _shot("picker_locked_click"))
		break
	await qa.esc_clear()

# Left hold: break a gatherable tile in reach; attack a creature. With a building in hand, left hold places it
# (holding keeps placing; simp-a item 1); empty-handed, left hold on a site takes it down (cancel). Right click the storage = storage
# screen; Deposit all empties the pack.
func _mouse_actions() -> void:
	await _unpause()
	await qa.esc_clear()
	await qa.tap(KEY_Q)
	await _setup_cmd("/time set day")
	await _setup_cmd("/weather clear")
	var s = main.sim
	# Left hold on a gatherable tile.
	var reach: int = mini(int(main.BREAK_REACH), int(Defs.HERO_REACH))
	var t = _gather_tile(maxi(1, reach - 1))
	if t == null:
		# Setup: a citizens town's families clear the trees round the hearth, so walk to the nearest gatherable tile.
		# /tp beside it (setup; r2: the greedy WASD walk stuck on the lake shore at 1280 and 1366).
		var far = _gather_tile_world(40)
		if far != null and await _tp_near(far, maxi(1, reach - 2), 1):
			await _until(func(): return _gather_tile(maxi(1, reach - 1)) != null, 2.0)
			t = _gather_tile(maxi(1, reach - 1))
	if t == null:
		check("left hold", "a gatherable tile in break reach on screen", "tile within %d" % reach, "none", false, await _shot("lhold_no_tile"))
	else:
		var tile0: int = s.world.tile(t.x, t.y)
		var p0: int = s.pack_total()
		var pos: Vector2 = qa.world_point(t)
		await qa.press(pos)
		var ok: bool = await _until(func(): return s.pack_total() != p0 or s.world.tile(t.x, t.y) != tile0, 12.0)
		var sh := await _shot("lhold_break")
		await qa.release()
		check("left hold", "left hold on a gatherable tile in reach breaks it", "pack grows or the tile changes within 12 s",
			"tile %s: %d -> %d, pack %d -> %d, left_mode '%s'" % [t, tile0, s.world.tile(t.x, t.y), p0, s.pack_total(), main._left_mode], ok, sh)
	# Left click/hold on a creature: attack it.
	var g0: int = s.creatures.list.size()
	await _setup_cmd("/spawn grazer 1")
	await _until(func(): return s.creatures.list.size() > g0, 2.0)
	var cr = null
	var cd := 1 << 30
	var h := _hero_tile()
	for c in s.creatures.list:
		var d: int = maxi(absi(Defs.wrap_dx(int(c.x) / Defs.SUB, h.x)), absi(int(c.y) / Defs.SUB - h.y))
		if int(c.k) == Defs.Creature.GRAZER and d < cd:
			cd = d
			cr = c
	if cr == null:
		check("left click", "attack a creature", "a spawned grazer", "none spawned", false)
	else:
		var hp0: int = int(cr.hp)
		var cid: int = int(cr.id)
		# Setup: /tp beside the grazer (r2 1366: a fleeing grazer outran the greedy WASD chase, hp never dropped).
		await _tp_near(Vector2i(int(cr.x) / Defs.SUB, int(cr.y) / Defs.SUB), 1)
		# v023-rclick: press on the grazer's body (creature_at's own hit point: sprite centre, 10 art px above its
		# feet; r(polish2 49494338300) 1920 at zoom 0.5 aimed at the feet of a grazer on the move and the hold ran
		# with no target, creature_at 0), then HOLD: the game chases it (main._chase_step), so no /tp follows it
		# any more: the hero has to get there himself. A press that lands just off a moving grazer (left mode
		# not "attack") is let go and pressed again, as a player would.
		var hit := false
		var t0: float = qa.real_s()
		var pressed := false
		var mode0 := ""
		var tries := 0
		var h0: Vector2i = _hero_tile()
		while qa.real_s() - t0 < 8.0:
			var c2 = s.creatures.by_id(cid)
			if c2 == null or int(c2.hp) < hp0:
				hit = true
				break
			var sp: Vector2 = main.sub_to_screen(int(c2.x), int(c2.y)) + Vector2(0, -10) * main.zoom
			if not pressed:
				await qa.press(sp)
				pressed = true
				tries += 1
				mode0 = main._left_mode
				if mode0 != "attack" and tries < 6:
					await qa.release()
					pressed = false
					continue
			else:
				await qa.point(sp)
			await qa.wait(0.15)
		var chased: int = maxi(absi(Defs.wrap_dx(_hero_tile().x, h0.x)), absi(_hero_tile().y - h0.y))
		var cid_held: int = main._attack_click_id
		if pressed:
			await qa.release()
		var c3 = s.creatures.by_id(cid)
		check("left click", "left hold on a grazer attacks it (and chases it)", "its hp drops below %d (or it dies) within 8 s" % hp0,
			"grazer %d hp %s, left_mode at the press '%s' (%d press(es)), held target %d, hero moved %d tile(s)" % [cid,
				str(c3.hp) if c3 != null else "dead/gone", mode0, tries, cid_held, chased], hit,
			await _shot("attack"))
	# Left click places the building in hand; left hold + move keeps placing; Q, then left hold on a site cancels it.
	await _setup_cmd("/give logs 200")
	await _setup_cmd("/give stone 200")
	var kind := ""
	for k in ["campfire", "well", "house", "shelter"]:
		if main.inventory.tiles.has(k) and not main.inventory.is_locked(k):
			kind = k
			break
	if kind == "":
		check("E", "a small unlocked building in the picker", "campfire / well / house / shelter", "none", false)
		return
	if not await _pick_by_click(kind):
		check("click", "picker click holds %s" % kind, "build_kind %s" % kind, "'%s'" % main.build_kind, false)
		await qa.esc_clear()
		return
	var spot = _free_spot_r(kind, 2, maxi(2, reach - 1))
	if spot == null:
		check("left click", "a free %s spot in reach" % kind, "spot 2-%d tiles from the hero" % (reach - 1), "none", false, await _shot("place_no_spot"))
		await qa.tap(KEY_Q)
		return
	var n0: int = s.colony.buildings.size()
	var pos2: Vector2 = await _aim_ghost(kind, spot)
	await qa.click(pos2)
	await _until(func(): return _building_at_xy(kind, spot) != null, 2.0)
	var site = _building_at_xy(kind, spot)
	check("left click", "left click places the %s in hand (a site)" % kind, "a %s at %s" % [kind, spot],
		("placed, done %s" % site.done) if site != null else "nothing (ghost %s ok %s err '%s')" % [main.ghost_tile, main.ghost_ok,
		s.placement_error(kind, spot.x, spot.y)], site != null, await _shot("place_click"))
	# Left hold + move across fresh ground.
	# Setup (r5 1920: the hero stood on a thin shore, the fixed walk to the right ran into water after one site):
	# start where the walk crosses >= 3 free, in-reach, on-screen spots, in whichever of the 4 directions has them.
	var px: float = Defs.TILE_PX * float(main.zoom)
	var path = _hold_path(kind)
	if path == null:
		check("left hold", "fresh ground for a left-hold walk", ">= 3 free %s spots in a row in reach" % kind, "none",
			false, await _shot("place_hold_no_path"))
	else:
		var start: Vector2i = path[0]
		var dir: Vector2i = path[1]
		var step: float = path[2]
		var a: Vector2 = await _aim_ghost(kind, start)
		var n1: int = s.colony.buildings.size()
		await qa.press(a)
		for i in range(1, 9):
			await qa.point(a + Vector2(dir) * (i * step * px))
			await qa.frames(3)
		await qa.release()
		await qa.frames(3)
		check("left hold", "holding left while moving keeps placing on fresh ground", ">= 2 new %s sites" % kind,
			"%d new (walk from %s dir %s, %d free spots on it)" % [s.colony.buildings.size() - n1, start, dir, path[3]],
			s.colony.buildings.size() - n1 >= 2, await _shot("place_hold"))
	await qa.tap(KEY_Q)
	await qa.frames(2)
	check("Q", "Q empties the hand after placing", "build_kind ''", "'%s'" % main.build_kind, main.build_kind == "")
	# Left hold on the first site: cancel (take down).
	if site != null:
		var sid: int = int(site.id)
		var sp = _bpoint(sid)
		if sp == null:
			check("left hold", "site on screen for take-down", "point", "none", false)
		else:
			await qa.press(sp)
			var gone: bool = await _until(func(): return s.colony.building(sid) == null, 4.0)
			await qa.release()
			check("left hold", "left hold 1.6 s on own site takes it down (cancel)", "site %d gone within 4 s" % sid,
				"gone %s (decon_t %.2f)" % [gone, main.decon_t], gone, await _shot("site_cancel"))
	await _storage_deposit("")

## Right click the nearest storage (walk to it) -> storage screen; Deposit all; V-4: the last Pack row reachable.
func _storage_deposit(tag: String) -> void:
	var s = main.sim
	var best = null
	var bd := 1 << 30
	for b in s.colony.buildings:
		if b.done and Contract.is_storage(s, int(b.id)):
			var d := _bdist(b)
			if d < bd:
				bd = d
				best = b
	if best == null:
		check("right click", "a storage to open%s" % tag, "a finished storage / crate", "none", false)
		return
	# Setup: /tp beside the store (r3: the WASD walk stopped at 5 / 8 tiles, the crate under the HUD at zoom 3x
	# and the walk stuck at 1366). Walking is checked in its own section; this one is about the storage screen.
	if _bdist(best) > 2:
		var bsz: Vector2i = Defs.bdef(best.kind).size
		if not await _tp_near(Vector2i(int(best.x), int(best.y)), maxi(bsz.x, bsz.y) + 1, 1):
			await _walk_near(Vector2i(int(best.x), int(best.y)), int(main.PLACE_REACH) - 3)
	# Setup: room in the stores, then food in the pack. The citizens town hauls its stores full all the time (r4 1920:
	# Storage 528/530 with the last 2 spaces promised to haulers on the way, room_for(food) 0; the screen rightly said
	# "Storage is full: nothing in your pack fits" and moved nothing; r1 1366 and the storage lane the same). Take
	# logs / stone out till 20+ food fits (the sim's give with a negative n, as /give iron's setup), then 3 food.
	await _free_room(s, Defs.Res.FOOD, 20)
	var room_f: int = int(s.colony.room_for(Defs.Res.FOOD))
	if s.pack_count(Defs.Res.FOOD) == 0:
		if s.pack_limit() - s.pack_total() < 3:   # a full pack: make room for the food (setup)
			var most := 0
			for r in Defs.RES_COUNT:
				if s.pack_count(r) > s.pack_count(most):
					most = r
			s.pack_take(most, 3)
		s.pack_add(Defs.Res.FOOD, 3)
		await qa.frames(2)
	await _until(func(): return _bpoint(int(best.id)) != null, 1.5)   # the camera catching up after the /tp
	var sp = _bpoint(int(best.id))
	if sp == null:
		check("right click", "storage %s on screen%s" % [best.kind, tag], "a clickable tile", "none (dist %d)" % _bdist(best), false, await _shot("storage_offscreen" + tag))
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	var ss = main.storage_screen
	var ok: bool = await _until(func(): return ss.is_open(), 2.0)
	var sh := await _shot("storage" + tag)
	check("right click", "right click the %s opens the storage screen%s" % [best.kind, tag], "open", "open %s (dist %d)" % [ok, _bdist(best)], ok, sh)
	if not ok:
		await qa.esc_clear()
		return
	var f := _fit(ss.panel)
	check("-", "storage screen fits%s" % tag, "inside the viewport", f[1], f[0])
	# V-4: the last resource row of the pack column can be scrolled to.
	var last: Control = null
	for i in range(ss.row_cells.size() - 1, -1, -1):
		var cells: Array = ss.row_cells[i]
		if not cells.is_empty() and (cells[0] as Control).is_visible_in_tree():
			last = cells[0]
			break
	if last != null:
		var reach_ok: bool = await qa.scroll_into_view(last)
		check("wheel", "storage: the last row is reachable (V-4)%s" % tag, "on screen after wheel", "%s %s" % [reach_ok, _fit(last)[1]],
			reach_ok, await _shot("storage_scrolled" + tag))
	var btn := qa.node("DepositAll", ss) as Button
	var p0: int = s.pack_total()
	if btn == null:
		check("click", "Deposit all button%s" % tag, "node DepositAll", "none", false)
	elif btn.disabled:
		check("click", "Deposit all%s" % tag, "enabled with %d in the pack" % p0, "disabled", p0 == 0)
	else:
		await qa.click(btn)
		ok = await _until(func(): return s.pack_total() < p0, 2.0)
		check("click", "Deposit all empties the pack%s" % tag, "pack < %d" % p0, "pack %d (room for food %d at setup, now %d; note '%s')" % [
			s.pack_total(), room_f, int(s.colony.room_for(Defs.Res.FOOD)), ss.dep_note.text], ok)
	await qa.tap(KEY_ESCAPE)
	ok = await _until(func(): return not ss.is_open(), 2.0)
	check("Esc", "Esc closes the storage screen%s" % tag, "closed", "open %s" % ss.is_open(), ok)
	# Esc with a tooltip showing (a player resting the mouse on a control, e.g. Deposit all's "Storage is full..."):
	# ONE press closes the screen. r4 1920: Godot's GUI took that Esc to hide the tooltip, so the screen stayed open.
	if ok:
		await _storage_esc_tooltip(best, tag)

## The storage screen closes on ONE Esc while a tooltip shows over it (game fix v021-check: main._input).
func _storage_esc_tooltip(best, tag: String) -> void:
	var ss = main.storage_screen
	var sp = _bpoint(int(best.id))
	if sp == null:
		check("right click", "storage on screen again for the tooltip Esc%s" % tag, "a clickable tile", "none", false)
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	if not await _until(func(): return ss.is_open(), 2.0):
		check("right click", "storage screen opens again%s" % tag, "open", "closed", false)
		return
	var tip: Control = null
	var todo: Array[Node] = [ss.panel]
	while not todo.is_empty() and tip == null:
		var n: Node = todo.pop_front()
		var c := n as Control
		if c != null and c.is_visible_in_tree() and c.tooltip_text != "" and c.mouse_filter != Control.MOUSE_FILTER_IGNORE \
				and _vp().grow(-8).has_point(QaLib.rect_of(c).get_center()):
			tip = c
		todo.append_array(n.get_children())
	if tip == null:
		check("-", "a control with a tooltip on the storage screen%s" % tag, "one (Family cells / Deposit all)", "none", false)
		await qa.esc_clear()
		return
	await qa.point(QaLib.rect_of(tip).get_center())
	var shown: bool = await _until(func(): return _tooltip_popup(ss.root) != null, 3.0)
	var sh := await _shot("storage_tooltip" + tag)
	check("hover", "resting the mouse on '%s' shows its tooltip%s" % [tip.name, tag], "a tooltip", "shown %s" % shown, shown, sh)
	await qa.tap(KEY_ESCAPE)
	var ok: bool = await _until(func(): return not ss.is_open(), 1.0)
	check("Esc", "ONE Esc closes the storage screen with a tooltip showing%s" % tag, "closed",
		"open %s, tooltip %s" % [ss.is_open(), _tooltip_popup(ss.root) != null], ok, await _shot("storage_tooltip_esc" + tag))
	if ss.is_open():
		await qa.esc_clear()

## The visible tooltip popup under `n` (Godot parents it to the control it belongs to), or null.
func _tooltip_popup(n: Node) -> PopupPanel:
	var todo: Array[Node] = [n]
	while not todo.is_empty():
		var x: Node = todo.pop_back()
		var pp := x as PopupPanel
		if pp != null and pp.visible and pp.theme_type_variation == &"TooltipPanel":
			return pp
		todo.append_array(x.get_children(true))
	return null

# --- Orders: select colonists (click, Shift+click, box), right click orders, right drag area, Stop, Esc ----------

## Screen point that selects colonist a (its body, as selection.colonist_at reads it), on screen and clear of
## the HUD; or null.
func _agent_sp(a) -> Variant:
	if a == null or bool(a.get("inside", false)):
		return null
	var sel = main.selection
	var base: Vector2 = sel._to_screen(main.colony_view._lerp_pos(a))
	var z: float = main.zoom
	for up in [12.0, 8.0, 16.0, 4.0, 20.0]:
		var sp: Vector2 = base - Vector2(0, up * z)
		if not _vp().grow(-48).has_point(sp) or qa.ui_at(sp) != null:
			continue
		if sel.colonist_at(sp) == int(a.id):
			return sp
	return null

## True when a plain left press at sp would break / take down instead of selecting (by design).
func _hold_acts(sp: Vector2) -> bool:
	var t: Vector2i = main.screen_to_tile(sp)
	var bid: int = main.building_at(t)
	if bid != 0:
		return main._dist(t) <= main.BREAK_REACH
	return Defs.GATHER.has(main.sim.world.tile(t.x, t.y)) and main._dist(t) <= main.break_reach()

func _agent_by_id(id: int):
	for a in main.sim.colony.agents:
		if int(a.id) == id:
			return a
	return null

## A screen point on open ground (passable, nothing to gather, no building, no colonist within 2 tiles) near `near`.
func _ground_sp(near: Vector2i, rmin := 2, rmax := 8) -> Variant:
	var s = main.sim
	for r in range(rmin, rmax + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var t := Vector2i(posmod(near.x + dx, Defs.WORLD_W), near.y + dy)
				if not s.world.passable(t.x, t.y) or s.hero_step(t) != "" or main.building_at(t) != 0:
					continue
				# Open ground = what a right click orders a walk to (Orders._target): never a ripe crop or a bare stump
				# (hero_step says "" for both, but a target order gathers / digs them: r4 1280 got k 'gather').
				var tk := Defs.tkey(t.x, t.y)
				if OrdersRules.gatherable(s.colony, tk) or OrdersRules.diggable(s.colony, tk):
					continue
				var crowd := false
				for a in s.colony.agents:
					if maxi(absi(Defs.wrap_dx(int(a.x) / Defs.SUB, t.x)), absi(int(a.y) / Defs.SUB - t.y)) <= 2:
						crowd = true
						break
				if crowd or s.creatures.count_near(Defs.Creature.GRAZER, t, 2) > 0 or s.creatures.count_near(Defs.Creature.STALKER, t, 2) > 0:
					continue
				var sp = qa.world_point(t, 48.0)
				if sp != null and main.selection.colonist_at(sp) == 0:
					return [t, sp]
	return null

## Creatures whose centre is within `reach` SUB of my hero's centre on both axes (selection_layer._box_allowed's test).
func _creatures_near_hero(reach: int) -> int:
	var s = main.sim
	var hx: int = int(s.hero_x)                # single player: the compat fields (MeView pid 0), as _box_allowed reads
	var hy: int = int(s.hero_y)
	var n := 0
	for c in s.creatures.list:
		if absi(Defs.wrap_delta_sub(c.x, hx)) <= reach and absi(c.y - hy) <= reach:
			n += 1
	return n

## Setup: /tp the hero to the nearest free tile (3..14 tiles off) with no creature within `clear` tiles.
func _tp_clear_of_creatures(clear: int) -> bool:
	var s = main.sim
	var h := _hero_tile()
	for r in range(3, 15):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var q := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if not s.hero_free(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2):
					continue
				var crowded := false
				for c in s.creatures.list:
					if maxi(absi(Defs.wrap_dx(int(c.x) / Defs.SUB, q.x)), absi(int(c.y) / Defs.SUB - q.y)) <= clear:
						crowded = true
						break
				if crowded:
					continue
				await _setup_cmd("/tp %d %d" % [q.x, q.y])
				await _until(func(): return _hero_tile() == q, 2.0)
				return _hero_tile() == q
	return false

func _order_k(id: int) -> String:
	var o: Dictionary = main.sim.orders.get_order(id)
	return String(o.get("k", "")) if not o.is_empty() else ""

func _orders() -> void:
	var sel = main.selection
	if sel == null:
		skip("-", "orders", "selection layer", "no main.selection on this build")
		return
	await _unpause()
	await qa.esc_clear()
	await qa.tap(KEY_Q)
	var s = main.sim
	var z0: float = main.zoom
	# Setup: no creature in the hero's reach. The game rule (selection_layer._box_allowed): with a creature in reach a
	# held left keeps swinging and never boxes. The mouse section before this one /tps the hero beside a grazer, so
	# r4's box at 1366 and 1920 started next to it (box allowed false). /tp a few tiles clear of every creature.
	if _creatures_near_hero(Defs.HERO_ATTACK_REACH + 3 * Defs.SUB) > 0:
		await _tp_clear_of_creatures(5)
	main._set_zoom(1.0)                  # setup: more colonists on screen
	await qa.frames(4)
	# Citizens on (every new game world since lane cit-bal): only the works crew take orders (selection_layer.selectable,
	# lane cit-view); a click on a private citizen shows their card instead. So the orders use crew members only.
	var vis: Array = []
	var priv := 0
	for a in s.colony.agents:
		if _agent_sp(a) != null:
			if sel.selectable(int(a.id)):
				vis.append(int(a.id))
			elif priv == 0:
				priv = int(a.id)
	if vis.size() < 1:
		# setup: walk the hero home where the colonists are
		await _walk_near(Vector2i(int(s.colony.home.x), int(s.colony.home.y)), 3, 30)
		for a in s.colony.agents:
			if _agent_sp(a) != null:
				if sel.selectable(int(a.id)):
					vis.append(int(a.id))
				elif priv == 0:
					priv = int(a.id)
	# Setup: pause (P, the real key) while clicking people. The works crew walk all the time, and on the CI's software
	# renderer (a few frames a second at 1920) a colonist moved off the point between reading it and the press (r2:
	# plain click, Shift+click and the box all missed a walker). Selection works the same paused; the orders below
	# run unpaused.
	await _pause_sim()
	var cit_on: bool = sel.cit_view != null and main.sim.colony.cit != null
	if cit_on and priv != 0:
		var pp = _agent_sp(_agent_by_id(priv))
		if pp != null:
			await qa.click(pp, MOUSE_BUTTON_LEFT, true)
			await qa.frames(3)
			var cv = sel.cit_view
			check("Shift+click", "a private citizen is not selected; their card shows (citizens: crew only)",
				"selected [], card agent:%d" % priv, "selected %s, card %s '%s'" % [str(sel.selected.keys()), cv.tip_layer.visible, cv.tip_what],
				sel.selected.is_empty() and cv.tip_layer.visible and String(cv.tip_what) == "agent:%d" % priv, await _shot("orders_private"))
			sel.clear()
		else:
			skip("Shift+click", "a private citizen is not selected; their card shows (citizens: crew only)", "selected [], card",
				"private citizen %d has no screen point" % priv)
	elif cit_on:
		skip("Shift+click", "a private citizen is not selected; their card shows (citizens: crew only)", "selected [], card",
			"no private citizen on screen")
	if vis.is_empty():
		var crew := 0
		for a in s.colony.agents:
			if sel.selectable(int(a.id)):
				crew += 1
		check("-", "selectable colonists (works crew) on screen for orders", ">= 1", "0 on screen, %d selectable of %d" % [crew,
			s.colony.agents.size()], false, await _shot("orders_none"))
		await _unpause()
		main._set_zoom(z0)
		return
	# Click a colonist (one a plain press would select: not standing on a tree / own building in reach).
	var id1: int = vis[0]
	for vid in vis:
		var vp_ = _agent_sp(_agent_by_id(vid))
		if vp_ != null and not _hold_acts(vp_):
			id1 = vid
			break
	vis.erase(id1)
	vis.push_front(id1)
	var a1 = _agent_by_id(id1)
	var hold_note := "on a tree/building in reach: plain press breaks by design" if _agent_sp(a1) != null and _hold_acts(_agent_sp(a1)) else "free"
	await qa.click(_agent_sp(a1))
	await qa.frames(3)
	var how := "click (%s)" % hold_note
	if not sel.selected.has(id1):
		await qa.click(_agent_sp(a1), MOUSE_BUTTON_LEFT, true)
		await qa.frames(3)
		how = "Shift+click (plain click did not select)"
	check("click", "left click a colonist selects it", "selected [%d]" % id1, "%s via %s" % [str(sel.selected.keys()), how],
		sel.selected.has(id1) and sel.selected.size() == 1 and (how.begins_with("click") or hold_note != "free"), await _shot("orders_select"))
	# smallfix: the two Shift+click checks always report (PASS / FAIL / SKIP with why), so the total stays the same.
	var sc_why := ""
	var id2 := -1
	var p2 = null
	if vis.size() < 2:
		sc_why = "only %d colonist on screen (needs 2)" % vis.size()
	else:
		id2 = vis[1]
		p2 = _agent_sp(_agent_by_id(id2))
		if p2 == null:
			sc_why = "second colonist %d has no screen point" % id2
	if sc_why != "":
		skip("Shift+click", "Shift+click adds a second colonist", "2 selected", sc_why)
		skip("Shift+click", "Shift+click again toggles it off", "only %d" % id1, sc_why)
	else:
		await qa.click(p2, MOUSE_BUTTON_LEFT, true)
		await qa.frames(3)
		check("Shift+click", "Shift+click adds a second colonist", "2 selected", str(sel.selected.keys()), sel.selected.size() == 2 and sel.selected.has(id2))
		p2 = _agent_sp(_agent_by_id(id2))
		if p2 != null:
			await qa.click(p2, MOUSE_BUTTON_LEFT, true)
			await qa.frames(3)
			check("Shift+click", "Shift+click again toggles it off", "only %d" % id1, str(sel.selected.keys()), sel.selected.size() == 1 and sel.selected.has(id1))
		else:
			skip("Shift+click", "Shift+click again toggles it off", "only %d" % id1, "second colonist %d left the screen after the add" % id2)
	# Click open ground clears.
	var g = _ground_sp(_hero_tile())
	if g != null:
		await qa.click(g[1])
		await qa.frames(3)
		check("click", "click on open ground clears the selection", "none selected", str(sel.selected.keys()), sel.selected.is_empty())
	else:
		skip("click", "click on open ground clears the selection", "none selected", "no open ground near the hero on screen")
	# Box select from open ground.
	a1 = _agent_by_id(id1)
	var c1 = _agent_sp(a1)
	if c1 != null:
		var box_a: Vector2 = c1 + Vector2(-70, -70)
		for off in [Vector2(-70, -70), Vector2(70, -70), Vector2(-70, 70), Vector2(70, 70), Vector2(-100, -40), Vector2(100, 40)]:
			var cand: Vector2 = c1 + off
			var ct: Vector2i = main.screen_to_tile(cand)
			# polish2 item 6: open ground as the game reads it (selection_layer._left_press): no building and no
			# gatherable tile (a tree/rock in the hero's reach makes a held left chop it: no box), no creature under it.
			if _vp().grow(-40).has_point(cand) and qa.ui_at(cand) == null and sel.colonist_at(cand) == 0 and main.building_at(ct) == 0 \
					and main.sim.hero_step(ct) == "" and not Defs.GATHER.has(main.sim.world.tile(ct.x, ct.y)) and main.creature_at(cand) == 0:
				box_a = cand
				break
		var box_b: Vector2 = c1 + (c1 - box_a)
		var bt: Vector2i = main.screen_to_tile(box_a)
		var start_ok: bool = qa.ui_at(box_a) == null and sel.colonist_at(box_a) == 0
		var start_gather: bool = Defs.GATHER.has(main.sim.world.tile(bt.x, bt.y))
		var near_c: int = _creatures_near_hero(Defs.HERO_ATTACK_REACH + Defs.SUB)   # the game's box rule reach
		await qa.drag(box_a, box_b, MOUSE_BUTTON_LEFT, 10)
		await qa.frames(3)
		var a_end = _agent_by_id(id1)
		var end_sp = _agent_sp(a_end) if a_end != null else null
		var in_box: bool = end_sp != null and Rect2(box_a, Vector2.ZERO).expand(box_b).has_point(end_sp)
		check("left drag", "box select from open ground takes the colonist", "%d selected" % id1,
			"%s (start free %s, tile %s gatherable %s, creatures in the hero's reach %d, colonist inside %s, in the box at release %s)" % [
				str(sel.selected.keys()), start_ok, bt, start_gather, near_c, str(bool(a_end.get("inside", false))) if a_end != null else "gone", in_box],
			sel.selected.has(id1), await _shot("orders_box"))
	else:
		skip("left drag", "box select from open ground takes the colonist", "%d selected" % id1, "colonist %d has no screen point" % id1)
	# Make sure exactly id1 is selected for the orders.
	if not sel.selected.has(id1) or sel.selected.size() != 1:
		sel.clear()
		var cp = _agent_sp(_agent_by_id(id1))
		if cp != null:
			await qa.click(cp, MOUSE_BUTTON_LEFT, true)
			await qa.frames(3)
	if not sel.selected.has(id1):
		check("-", "a selected colonist for the orders", "selected", "none", false)
		await _unpause()
		main._set_zoom(z0)
		return
	await _unpause()
	# Right click a gatherable tile -> gather order.
	var gt = null
	var an = _agent_by_id(id1)
	# r5 1920: the box now starts clear of creatures, so it can take a colonist in the middle of town, more than
	# 8 tiles from any tree/rock (skip). Look out to 16 tiles; the tile must still be on screen and the order the same.
	for r in range(1, 17):
		var found := false
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var tt := Vector2i(posmod(int(an.x) / Defs.SUB + dx, Defs.WORLD_W), int(an.y) / Defs.SUB + dy)
				# v023-rclick: what the order gathers (OrdersRules.gatherable), not what the hero could work
				# (hero_step): r(int 61951dc1, polish2 49493171401, 49494338300) 1280 picked (13115, 1918), the boulder
				# the left-hold check had just mined: grass + a stone pile, hero_step "take", so the order was walk.
				if OrdersRules.gatherable(s.colony, Defs.tkey(tt.x, tt.y)) and main.building_at(tt) == 0 and qa.world_point(tt, 48.0) != null and sel.colonist_at(qa.world_point(tt, 48.0)) == 0:
					gt = tt
					found = true
					break
			if found:
				break
		if found:
			break
	if gt == null:
		# polish2: r(v023j) 1920 skipped here ("none on screen"): the colonist stood in town with every tree / rock in
		# 16 tiles off screen or under the HUD. Setup (positional, not under test): take the gatherable tile nearest
		# the colonist out to 40 tiles and bring the camera to it (the camera follows the hero: the sim's tp cheat
		# puts him on free ground 2-4 tiles off it), so the right click below runs at every resolution.
		var far = _gatherable_near(Vector2i(int(an.x) / Defs.SUB, int(an.y) / Defs.SUB), 40)
		if far != null and await _hero_beside(far):
			await qa.frames(4)
			if qa.world_point(far, 48.0) != null and sel.colonist_at(qa.world_point(far, 48.0)) == 0:
				gt = far
	if gt != null:
		await qa.click(qa.world_point(gt, 48.0), MOUSE_BUTTON_RIGHT)
		var ok: bool = await _until(func(): return _order_k(id1) == "gather", 2.0)
		check("right click", "right click a tree/rock with a selection = gather order", "order k gather at %s" % gt,
			"k '%s' %s" % [_order_k(id1), str(s.orders.get_order(id1))], ok, await _shot("orders_gather"))
	else:
		skip("right click", "gather order", "a gatherable tile near the colonist", "none on screen")
	# Right click open ground -> walk.
	g = _ground_sp(_hero_tile(), 3, 9)
	if g != null:
		await qa.click(g[1], MOUSE_BUTTON_RIGHT)
		var ok2: bool = await _until(func(): return _order_k(id1) in ["walk", "hold"], 2.0)
		check("right click", "right click open ground = walk order", "k walk/hold", "k '%s' (tile %s, terrain %d)" % [_order_k(id1), g[0],
			s.world.tile(g[0].x, g[0].y)], ok2)
	else:
		skip("right click", "right click open ground = walk order", "k walk/hold", "no open ground 3-9 tiles from the hero on screen")
	# Right click a construction site -> build.
	var site = null
	for b in s.colony.buildings:
		if not b.done and _bpoint(int(b.id)) != null:
			site = b
			break
	if site == null:
		var k := ""
		for kk in ["campfire", "well", "house"]:
			if not main.inventory.is_locked(kk):
				k = kk
				break
		var spot = _free_spot_r(k, 2, 6) if k != "" else null
		if spot != null:
			s.enqueue(Commands.place(s.tick, k, spot.x, spot.y))   # setup: a site to order onto
			await _until(func(): return _building_at_xy(k, spot) != null, 2.0)
			site = _building_at_xy(k, spot)
	if site != null and _bpoint(int(site.id)) != null:
		await qa.click(_bpoint(int(site.id)), MOUSE_BUTTON_RIGHT)
		var ok3: bool = await _until(func(): return _order_k(id1) == "build", 2.0)
		check("right click", "right click a site with a selection = build order", "k build (site %d)" % int(site.id),
			"k '%s' %s" % [_order_k(id1), str(s.orders.get_order(id1))], ok3, await _shot("orders_build"))
	else:
		skip("right click", "build order", "a construction site on screen", "none")
	# Right click a finished building -> work there (job change) or walk next to it.
	var fb = null
	for b in s.colony.buildings:
		if b.done and _bpoint(int(b.id)) != null:
			fb = b
			break
	if fb != null:
		var job0 = _agent_by_id(id1).get("b", 0)
		await qa.click(_bpoint(int(fb.id)), MOUSE_BUTTON_RIGHT)
		await qa.wait(0.6)
		var an2 = _agent_by_id(id1)
		var changed: bool = int(an2.get("b", 0)) == int(fb.id) and int(job0) != int(fb.id)
		var k4 := _order_k(id1)
		check("right click", "right click a finished %s = job change or walk next to it" % fb.kind, "job -> %d or k walk/hold" % int(fb.id),
			"job %s -> %s, k '%s'" % [job0, an2.get("b", 0), k4], changed or k4 in ["walk", "hold"], await _shot("orders_building"))
	else:
		skip("right click", "right click a finished building = job change or walk next to it", "job change or k walk/hold",
			"no finished building on screen")
	# Right drag = work area for the selection. Over things to gather: a work area over bare ground is refused by
	# design ("Nothing to gather in that area", orders._area; r3 dragged over open ground at all 3 sizes).
	var at = gt if gt != null and qa.world_point(gt, 48.0) != null else _gather_tile(12)
	if at == null:
		check("right drag", "a gatherable tile on screen to drag a work area over", "a tile", "none", false, await _shot("orders_area_none"))
	else:
		var na: int = s.orders.areas.size()
		var px: float = Defs.TILE_PX * float(main.zoom)
		var a2: Vector2 = qa.world_point(at, 48.0) if qa.world_point(at, 48.0) != null else qa.world_point(at)
		var b2: Vector2 = a2 + Vector2(3, 2) * px
		await qa.drag(a2, b2, MOUSE_BUTTON_RIGHT, 10)
		var ok5: bool = await _until(func(): return _order_k(id1) == "area" or s.orders.areas.size() > na, 2.0)
		check("right drag", "right drag with a selection = a work area", "k area / a new area",
			"k '%s' areas %d -> %d" % [_order_k(id1), na, s.orders.areas.size()], ok5, await _shot("orders_area"))
	# Selection panel Stop.
	if _order_k(id1) == "" and gt != null and qa.world_point(gt, 48.0) != null:
		await qa.click(qa.world_point(gt, 48.0), MOUSE_BUTTON_RIGHT)
		await _until(func(): return _order_k(id1) != "", 2.0)
	var stop: Button = sel.panel.stop_button if sel.panel != null else null
	if stop != null and stop.is_visible_in_tree():
		var sh := await _shot("orders_panel")
		var f := _fit(sel.panel.card)   # sel.panel is the CanvasLayer (selection_panel.gd); its card is the Control
		check("-", "selection panel fits", "inside the viewport", f[1], f[0], sh)
		var k0 := _order_k(id1)
		await qa.click(stop)
		var ok6: bool = await _until(func(): return _order_k(id1) == "", 2.0)
		check("click", "selection panel Stop drops the orders, keeps the selection", "no order, still selected",
			"k '%s' -> '%s', selected %s" % [k0, _order_k(id1), sel.selected.has(id1)], ok6 and sel.selected.has(id1))
	else:
		check("-", "selection panel Stop button", "visible", "none/hidden", false, await _shot("orders_no_panel"))
	# Esc: stop + clear.
	if gt != null and qa.world_point(gt, 48.0) != null:
		if not sel.selected.has(id1):
			var cp2 = _agent_sp(_agent_by_id(id1))
			if cp2 != null:
				await qa.click(cp2, MOUSE_BUTTON_LEFT, true)
		await qa.click(qa.world_point(gt, 48.0), MOUSE_BUTTON_RIGHT)
		await _until(func(): return _order_k(id1) != "", 2.0)
	var k1 := _order_k(id1)
	await qa.tap(KEY_ESCAPE)
	var ok7: bool = await _until(func(): return sel.selected.is_empty() and _order_k(id1) == "", 2.0)
	check("Esc", "Esc on a selection stops their orders and clears it", "no order, none selected, no pause menu",
		"k '%s' -> '%s', selected %s, pause %s" % [k1, _order_k(id1), str(sel.selected.keys()), main.hud.menu_open()],
		ok7 and not main.hud.menu_open())
	main._set_zoom(z0)
	await qa.esc_clear()

# --- Map: fog, wheel zoom, drag pan, C / H -------------------------------------------------------------

func _map_more() -> void:
	await qa.esc_clear()
	await qa.tap(KEY_M)
	if not await _until(func(): return main.map_view.visible, 2.0):
		check("M", "map opens", "visible", "hidden", false)
		return
	var mv = main.map_view
	var s = main.sim
	var c := _center()
	var ppt0: float = mv.ppt
	await qa.wheel(c, false, 3)
	await qa.frames(3)
	var sh := await _shot("map_zoomed_out")
	check("wheel", "map wheel down zooms out", "ppt < %.2f" % ppt0, "ppt %.2f" % mv.ppt, mv.ppt < ppt0, sh)
	# Fog: unexplored tiles on screen are covered; sample pixels of explored vs unexplored tiles.
	var img: Image = root.get_texture().get_image()
	var ex: Array = []
	var un: Array = []
	var vp := _vp()
	for gy in range(1, 24):
		for gx in range(1, 40):
			var sp := Vector2(vp.size.x * gx / 40.0, vp.size.y * gy / 24.0)
			if qa.ui_at(sp) != null:
				continue
			var tt: Vector2i = mv.screen_to_tile(sp)
			var col: Color = img.get_pixelv(Vector2i(sp * Vector2(img.get_size()) / vp.size))
			if s.explore.is_explored(posmod(tt.x, Defs.WORLD_W), tt.y):
				ex.append(col)
			else:
				un.append(col)
	var spread := func(arr: Array) -> float:
		if arr.is_empty():
			return -1.0
		var m := Color(0, 0, 0)
		for cc in arr:
			m += cc
		m /= arr.size()
		var v := 0.0
		for cc in arr:
			v += absf(cc.r - m.r) + absf(cc.g - m.g) + absf(cc.b - m.b)
		return v / arr.size()
	var su: float = spread.call(un)
	var se: float = spread.call(ex)
	var mean := func(arr: Array) -> Color:
		var m := Color(0, 0, 0)
		for cc in arr:
			m += cc
		return m / maxf(1.0, float(arr.size()))
	var mu: Color = mean.call(un)
	var me: Color = mean.call(ex)
	var dist: float = absf(mu.r - me.r) + absf(mu.g - me.g) + absf(mu.b - me.b)
	check("M", "map fog: unexplored tiles drawn as fog (differs from explored terrain)", "unexplored and explored samples, mean colours differ > 0.15",
		"%d unexplored (mean %s spread %.3f), %d explored (mean %s spread %.3f), diff %.3f; by eye: see shot" % [un.size(), mu.to_html(false), su,
		ex.size(), me.to_html(false), se, dist], un.size() > 0 and ex.size() > 0 and dist > 0.15, await _shot("map_fog"))
	# Drag pan.
	var mx0: float = mv.mcx
	var my0: float = mv.mcy
	await qa.drag(c, c + Vector2(160, 90), MOUSE_BUTTON_LEFT, 8)
	await qa.frames(2)
	check("left drag", "map left drag pans", "centre moves left/up", "mcx %.1f -> %.1f, mcy %.1f -> %.1f" % [mx0, mv.mcx, my0, mv.mcy],
		mv.mcx < mx0 - 1.0 and mv.mcy < my0 - 0.5, await _shot("map_panned"))
	await qa.tap(KEY_C)
	await qa.frames(2)
	var hx: float = s.colony.home.x + 0.5
	check("C", "C centres the map on the colony", "centre ~ home (%.1f, %.1f)" % [hx, s.colony.home.y + 0.5],
		"(%.1f, %.1f)" % [mv.mcx, mv.mcy], absf(fposmod(mv.mcx - hx + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5) < 2.0 and absf(mv.mcy - s.colony.home.y - 0.5) < 2.0)
	await qa.drag(c, c + Vector2(-150, 60), MOUSE_BUTTON_LEFT, 8)
	await qa.tap(KEY_H)
	await qa.frames(2)
	var hrx: float = s.hero_x / float(Defs.SUB)
	var hry: float = s.hero_y / float(Defs.SUB)
	check("H", "H centres the map on the hero", "centre ~ hero (%.1f, %.1f)" % [hrx, hry], "(%.1f, %.1f)" % [mv.mcx, mv.mcy],
		absf(fposmod(mv.mcx - hrx + Defs.WORLD_W * 0.5, Defs.WORLD_W) - Defs.WORLD_W * 0.5) < 2.0 and absf(mv.mcy - hry) < 2.0)
	await qa.wheel(c, true, 3)
	await qa.frames(2)
	check("wheel", "map wheel up zooms back in", "ppt %.2f" % ppt0, "ppt %.2f" % mv.ppt, absf(mv.ppt - ppt0) < 0.01, await _shot("map_zoomed_in"))
	await qa.tap(KEY_ESCAPE)
	var ok: bool = await _until(func(): return not mv.visible, 2.0)
	check("Esc", "Esc closes the map", "hidden", "visible %s" % mv.visible, ok)

# --- Console commands typed for real ---------------------------------------------------------------

func _con(line: String) -> String:
	await qa.tap(KEY_T)
	if not await _until(func(): return main.console.is_open(), 2.0):
		return "(console did not open)"
	await qa.frames(2)
	await qa.type_text(line)
	var typed: String = main.console.edit.text
	await qa.tap(KEY_ENTER)
	await _until(func(): return not main.console.is_open(), 2.0)
	await qa.wait(0.5)
	return typed

## Console lines that start with `prefix` (the sim's events land here; the view clears sim.events every frame).
## The newest entry of the client's message history (main.helper.events: MY sim lines, fed where main toasts them),
## as a mark for _ev_since. null = no history yet (or no helper).
func _ev_mark():
	if main.helper == null or not ("events" in main.helper) or main.helper.events == null:
		return null
	var it: Array = main.helper.events.items()
	return it[-1] if not it.is_empty() else null

## The newest sim line starting with `prefix` added to that history after `mark` (entries are new arrays: identity
## tells old from new; a 40-slot ring, so far more than a few seconds of lines). "" = none.
func _ev_since(mark, prefix: String) -> String:
	if main.helper == null or not ("events" in main.helper) or main.helper.events == null:
		return ""
	var it: Array = main.helper.events.items()
	for i in range(it.size() - 1, -1, -1):
		if mark != null and is_same(it[i], mark):
			break
		var msg := String(it[i][2])
		if msg.begins_with(prefix):
			return msg
	return ""

func _con_count(prefix: String) -> int:
	var n := 0
	for l in main.console.lines:
		if String(l[0]).begins_with(prefix):
			n += 1
	return n

## Setup, not under test: free `want` room for good `r` in the stores. The citizens town hauls its stores full all
## the time, so each try withdraws 60 of the most-stocked good that is not food and not `r` (the sim's give with a
## negative n; r(v023-outglue2) 1920: logs / stone ran out, 6 tries left room 0).
func _free_room(s, r: int, want: int) -> void:
	for i in 8:
		if int(s.colony.room_for(r)) >= want:
			return
		var most := -1
		for g in Defs.RES_COUNT:
			if g == r or s.colony.is_food(g):
				continue
			if most < 0 or int(s.colony.stock[g]) > int(s.colony.stock[most]):
				most = g
		if most < 0 or int(s.colony.stock[most]) <= 0:
			return
		if s.colony.cit != null:
			# Citizens world: the sim's withdraw (the console's give -n) only takes the public share, so the grown
			# town (r3 1920) kept room 0 after 8 tries. Take the households' share too (as a raid does; setup only).
			s.colony.stock_take(most, 60)
		else:
			s.enqueue(Contract.cheat(s.tick, "give", [Defs.RES_IDS[most], -60]))
		await _until(func(): return int(s.colony.room_for(r)) >= want, 1.0)

func _log_tail() -> String:
	var lines: Array = main.console.lines
	return String(lines[-1][0]) if not lines.is_empty() else ""

func _console_cmds() -> void:
	await qa.esc_clear()
	await _unpause()
	var s = main.sim
	var typed := await _con("/seed")
	check("T, typed", "/seed answers the seed", "a line with %s" % str(s.seed), "typed '%s' -> '%s'" % [typed, _log_tail()],
		_log_tail().find(str(s.seed)) >= 0)
	typed = await _con("/time set night")
	check("T, typed", "/time set night", "is_night true", "typed '%s' night %s day_time %d" % [typed, s.is_night(), s.day_time], s.is_night(),
		await _shot("con_night"))
	typed = await _con("/time set day")
	check("T, typed", "/time set day", "is_night false", "typed '%s' night %s day_time %d" % [typed, s.is_night(), s.day_time], not s.is_night())
	typed = await _con("/time set 1000")
	check("T, typed", "/time set 1000", "day_time ~1000", "typed '%s' day_time %d" % [typed, s.day_time], s.day_time >= 1000 and s.day_time < 1400)
	typed = await _con("/weather storm")
	check("T, typed", "/weather storm", "storm_t > 0", "typed '%s' storm_t %d" % [typed, s.storm_t], s.storm_t > 0, await _shot("con_storm"))
	typed = await _con("/weather clear")
	check("T, typed", "/weather clear", "storm_t 0", "typed '%s' storm_t %d" % [typed, s.storm_t], s.storm_t == 0)
	# Iron, not stone: in a citizens world the families and the works crew haul stone into the stores all the time,
	# so a stone count moved by more than the gift (r1: +9, +12). Nobody touches iron on day 1, so the gift is exact.
	# Setup: room in the stores first. The grown town runs its stores full (r3: 488/530, room_for 0 when read, room
	# again by the tick the gift ran, so "min(7, room)" expected 0 and got 7). Take logs out till 40+ is free, then
	# the gift must be exactly +7.
	# r(v023-outglue2) 1920: the grown town moves iron too (14 -> 15 with room 0 after 4 tries; then 14 -> 14 after
	# a "Gave 7 iron" line). That line was the console's own reply, typed before the sim ran: it claimed 7 whatever
	# the sim gave. polish2: the console now replies "Asked to give 7 iron"; the only "Gave 7 iron." line is the sim's
	# (it prints deposit_goods' return, what went into stock: "Gave 3 iron (storage full)." when less fit). Sim lines
	# never reach the console: main toasts the newest and clears sim.events each frame, so the check reads the
	# client's message history (helper.events, the same feed) for entries new since the command.
	# The stock must rise by exactly 7 whenever the 2.5 s control windows just before and just after show no iron
	# movement, citizens world or not; only when a control moved is the stock reported, not judged (the line still
	# must say 7). Room is freed again after the control window (other goods only, never iron), so it is there when
	# the gift lands.
	var ri: int = Defs.Res.IRON
	await _free_room(s, ri, 40)
	var c0: int = int(s.colony.stock[ri])
	var tc0 := Time.get_ticks_msec()
	await qa.wait(2.5)
	var ir_end: int = int(s.colony.stock[ri])
	var control: int = absi(ir_end - c0)
	await _free_room(s, ri, 40)
	var room_i: int = int(s.colony.room_for(ri))
	var ir0: int = int(s.colony.stock[ri])
	control += absi(ir0 - ir_end)      # (none expected: _free_room never touches iron)
	var ev_mark = _ev_mark()
	var asked0: int = _con_count("Asked to give 7 iron")
	var tg0 := Time.get_ticks_msec()
	typed = await _con("/give iron 7")
	var asked1: int = _con_count("Asked to give 7 iron")
	var delta: int = int(s.colony.stock[ri]) - ir0
	var p0: int = int(s.colony.stock[ri])
	await qa.wait(2.5)
	control += absi(int(s.colony.stock[ri]) - p0)   # and a window after: the town moving iron on either side
	var gave_line: String = _ev_since(ev_mark, "Gave ")
	var judged: bool = control == 0
	check("T, typed", "/give iron 7", "reply 'Asked to give 7 iron', a new sim line 'Gave 7 iron.', iron %d -> %d (%s; room %d)" % [
			ir0, ir0 + 7, "exact: control windows still" if judged else "reported: the town moved iron in a control window", room_i],
		"typed '%s' asked line %s sim line '%s' iron %d (delta %d, control %d in %d ms + 2.5 s after, citizens %s) last '%s'" % [typed,
			asked1 > asked0, gave_line, p0, delta, control, tg0 - tc0, s.colony.cit != null, _log_tail()],
		asked1 > asked0 and gave_line.begins_with("Gave 7 iron.") and (delta == 7 or not judged))
	var h0 := _hero_tile()
	# A free target tile: /tp lands on the nearest free tile, so a target inside the grown town (r2 1920: buildings)
	# landed 4 tiles off. On free ground the hero must land exactly on it.
	# r3: a target right on the lake shore landed 1-2 tiles off (sim event "Teleported to 18679" for 18681): pick
	# open ground with a margin (every tile 2 rings round it hero-free, no building within 3), so the exact landing
	# is the game's rule under test, not the shoreline's.
	var tx: int = h0.x + 12
	for off in range(12, 61):
		var fx: int = posmod(h0.x + off, Defs.WORLD_W)
		var open := true
		for oy in range(-3, 4):
			for ox in range(-3, 4):
				var qx: int = posmod(fx + ox, Defs.WORLD_W)
				if main.building_at(Vector2i(qx, h0.y + oy)) != 0 or (maxi(absi(ox), absi(oy)) <= 2 and \
						not s.hero_free(qx * Defs.SUB + Defs.SUB / 2, (h0.y + oy) * Defs.SUB + Defs.SUB / 2)):
					open = false
					break
			if not open:
				break
		if open:
			tx = h0.x + off
			break
	var txw: int = posmod(tx, Defs.WORLD_W)
	typed = await _con("/tp %d %d" % [tx, h0.y])
	var h1 := _hero_tile()
	# The game's rule: the typed tile when it is free, else the nearest free one. Exact unless the tile was taken
	# by the time the command ran (still taken now = the nearest-free rule, then within 1 tile).
	var free_now: bool = s.hero_free(txw * Defs.SUB + Defs.SUB / 2, h0.y * Defs.SUB + Defs.SUB / 2)
	var dtp: int = maxi(absi(Defs.wrap_dx(h1.x, txw)), absi(h1.y - h0.y))
	check("T, typed", "/tp x y", "hero on (%d, %d)" % [txw, h0.y], "typed '%s' hero %s, target free now %s" % [typed, h1, free_now],
		dtp == 0 or (not free_now and dtp <= 1), await _shot("con_tp"))
	await _con("/tp %d %d" % [h0.x, h0.y])
	var gz0: int = s.creatures.count(Defs.Creature.GRAZER)
	typed = await _con("/spawn grazer 2")
	check("T, typed", "/spawn grazer 2", "grazers %d -> %d" % [gz0, gz0 + 2], "typed '%s' grazers %d" % [typed, s.creatures.count(Defs.Creature.GRAZER)],
		s.creatures.count(Defs.Creature.GRAZER) >= gz0 + 2)
	var d0: int = s.difficulty
	typed = await _con("/difficulty hard")
	check("T, typed", "/difficulty hard", "difficulty %s" % Defs.DIFFICULTY_NAMES.find("Hard"), "typed '%s' difficulty %d" % [typed, s.difficulty],
		s.difficulty == Defs.DIFFICULTY_NAMES.find("Hard"))
	await _con("/difficulty %s" % String(Defs.DIFFICULTY_NAMES[d0]).to_lower())
	check("T, typed", "/difficulty back", "difficulty %d" % d0, "%d" % s.difficulty, s.difficulty == d0)
	typed = await _con("/speed 3")
	check("T, typed", "/speed 3", "speed 3", "typed '%s' speed %d" % [typed, s.speed], s.speed == 3)
	typed = await _con("/speed 1")
	check("T, typed", "/speed 1", "speed 1", "typed '%s' speed %d" % [typed, s.speed], s.speed == 1)
	# History: Up / Down.
	await qa.tap(KEY_T)
	await _until(func(): return main.console.is_open(), 2.0)
	await qa.tap(KEY_UP)
	var u1: String = main.console.edit.text
	await qa.tap(KEY_UP)
	var u2: String = main.console.edit.text
	await qa.tap(KEY_DOWN)
	var d1: String = main.console.edit.text
	check("Up/Down", "console history: Up, Up, Down", "'/speed 1', '/speed 3', '/speed 1'", "'%s', '%s', '%s'" % [u1, u2, d1],
		u1 == "/speed 1" and u2 == "/speed 3" and d1 == "/speed 1")
	await qa.tap(KEY_ESCAPE)
	await _until(func(): return not main.console.is_open(), 2.0)
	# Tab completes.
	await qa.tap(KEY_T)
	await _until(func(): return main.console.is_open(), 2.0)
	await qa.type_text("/wea")
	await qa.tap(KEY_TAB)
	await qa.frames(2)
	var tc: String = main.console.edit.text
	var still: bool = main.console.is_open()
	var foc: Control = root.get_viewport().gui_get_focus_owner()
	check("Tab", "console Tab completes /wea", "'/weather' and the console keeps focus, People closed",
		"'%s' open %s focus %s people %s" % [tc, still, foc.name if foc != null else "none", main.overview.is_open()],
		tc.begins_with("/weather") and still and foc == main.console.edit and not main.overview.is_open(), await _shot("con_tab"))
	await qa.esc_clear()

# --- Options: each control changes and reads back; originals restored ------------------------------------

func _options() -> void:
	await qa.esc_clear()
	await qa.wait(0.3)
	await qa.tap(KEY_ESCAPE)
	var esc2 := ""
	if not await _until(func(): return main.hud.panel.visible, 1.5):
		esc2 = " (first Esc did not open the pause menu; sel %s)" % str(main.selection.selected.keys())
		await qa.tap(KEY_ESCAPE)
		await _until(func(): return main.hud.panel.visible, 1.5)
	var ob: Button = qa.button("Options")
	if ob == null:
		check("click", "pause > Options", "button", "none; pause %s%s" % [main.hud.panel.visible, esc2], false, await _shot("opt_no_pause"))
		await qa.esc_clear()
		return
	await qa.click(ob)
	var op = main.hud.options
	if not await _until(func(): return op != null and op.visible, 2.0):
		check("click", "pause > Options opens", "visible", "hidden", false)
		await qa.esc_clear()
		return
	var st = main.settings
	var v0: bool = st.vsync
	await qa.click(op.vsync_check)
	await qa.frames(3)
	var vt: String = op.vsync_check.text
	check("click", "Options VSync toggles", "settings.vsync %s, window vsync follows" % (not v0),
		"vsync %s mode %d text '%s'" % [st.vsync, DisplayServer.window_get_vsync_mode(), vt], st.vsync != v0, await _shot("opt_vsync"))
	await qa.click(op.vsync_check)
	await qa.frames(3)
	check("click", "Options VSync back", "vsync %s" % v0, str(st.vsync), st.vsync == v0)
	for pair in [[op.fps_option, "FPS cap"], [op.design_option, "Title screen"]]:
		var o: OptionButton = pair[0]
		if o == null or not o.is_visible_in_tree():
			skip("click", "Options %s" % pair[1], "a visible OptionButton", "not shown in game")
			continue
		var i0: int = o.selected
		await qa.click(o)
		var pop: PopupMenu = o.get_popup()
		var opened: bool = await _until(func(): return pop.visible, 1.5)
		await qa.tap(KEY_DOWN if i0 < o.item_count - 1 else KEY_UP)
		await qa.tap(KEY_ENTER)
		await qa.frames(3)
		var i1: int = o.selected
		var read := "fps_cap %d max_fps %d" % [st.fps_cap, Engine.max_fps] if o == op.fps_option else "design '%s'" % op._current_design()
		check("click, keys", "Options %s changes (popup, arrow, Enter)" % pair[1], "selected != %d" % i0,
			"popup %s, selected %d, %s" % [opened, i1, read], opened and i1 != i0, await _shot("opt_" + pair[1].replace(" ", "_")))
		if i1 != i0:
			await qa.click(o)
			await _until(func(): return pop.visible, 1.5)
			await qa.tap(KEY_UP if i1 > i0 else KEY_DOWN)
			await qa.tap(KEY_ENTER)
			await qa.frames(3)
			if o.selected != i0:
				o.select(i0)                         # restore (not the checked control)
				o.item_selected.emit(i0)
			check("click, keys", "Options %s restored" % pair[1], "selected %d" % i0, str(o.selected), o.selected == i0)
		if pop.visible:
			await qa.tap(KEY_ESCAPE)
	var done := qa.node("Done", op) as Button
	if done != null:
		await qa.click(done)
		var ok: bool = await _until(func(): return not op.visible, 2.0)
		check("click", "Options Done closes", "options hidden", "visible %s" % op.visible, ok)
	await qa.esc_clear()

# --- Waypoint Hide (edit dialog) -------------------------------------------------------------------------

func _wp_hide(id: int) -> void:
	var dlg = main.wp_dialog
	var sp = await qa.wp_map_point(id)
	if sp == null:
		check("M", "waypoint pin for Hide", "pin hit", "none", false)
		return
	await qa.click(sp, MOUSE_BUTTON_RIGHT)
	if not await _until(func(): return qa.wp_open() and int(dlg.wp_id) == id, 2.0):
		check("right click", "edit dialog for Hide", "open", "closed", false)
		return
	await qa.click(dlg.hide_btn)
	var ok: bool = await _until(func(): return bool(main.sim.explore.waypoint(id).get("hidden", false)), 2.0)
	check("click", "edit dialog Hide hides the waypoint (sim)", "hidden true, dialog closed",
		"hidden %s open %s" % [main.sim.explore.waypoint(id).get("hidden", "?"), qa.wp_open()], ok and not qa.wp_open(), await _shot("wp_hidden"))
	# Show again: the eye button on its row in the map's waypoint list (hidden pins can't be hit).
	var mv = main.map_view
	if not mv.visible:
		await qa.tap(KEY_M)
		await _until(func(): return mv.visible, 2.0)
	await qa.frames(3)
	var idx: int = mv._row_ids.find(id)
	if idx < 0 or idx >= mv._row_parts.size():
		check("-", "hidden waypoint still listed on the map", "a row for %d" % id, "none (%d rows)" % mv._row_parts.size(), false, await _shot("wp_hidden_norow"))
		return
	var eye: Control = mv._row_parts[idx][4]
	await qa.scroll_into_view(eye)
	await qa.click(eye)
	ok = await _until(func(): return not bool(main.sim.explore.waypoint(id).get("hidden", true)), 2.0)
	check("click", "the list row's eye shows the hidden waypoint again", "hidden false, tooltip was 'Show on the map'",
		"hidden %s" % main.sim.explore.waypoint(id).get("hidden", "?"), ok, await _shot("wp_shown"))

# --- Title world list: rename, Play Selected World (loads, time runs), delete (only a "QA check " world) ----------

var _quit_tick := -1
var _own_world := ""          # main.world_id of the world this run created (the world list steps find rows by id)
var _quit_hero := Vector2i.ZERO

func _row_id(row: Control) -> String:
	return String(row.name).substr(6) if row != null else ""

func _meta_name(id: String) -> String:
	var p := ProjectSettings.globalize_path(String(main.worlds_dir).path_join(id).path_join("meta.json"))
	if not FileAccess.file_exists(p):
		return ""
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	return String(d.get("name", "")) if d is Dictionary else ""

func _save_quit() -> bool:
	await qa.esc_clear()
	_quit_tick = int(main.sim.tick)
	_quit_hero = _hero_tile()
	await qa.tap(KEY_ESCAPE)
	await _until(func(): return main.hud.panel.visible, 2.0)
	var sq: Button = qa.button("Save & Quit to Title")
	if sq == null:
		check("click", "pause > Save & Quit to Title", "visible button", "none", false)
		return false
	await qa.click(sq)
	var ok: bool = await _until(func(): return main.title.visible and not main.playing, 20.0)
	if ok:
		var sp: Button = qa.button("Singleplayer")
		if sp != null:
			await qa.click(sp)
			ok = await _until(func(): return main.title.current_page() == "worlds", 5.0)
	return ok

func _world_list_ops(row: Control) -> void:
	var id := _row_id(row)
	if not _meta_name(id).begins_with("QA check "):
		check("-", "world list ops target", "a 'QA check ' world", "'%s' (id %s): skipped for safety" % [_meta_name(id), id], false)
		return
	# Evidence: the files Save & Quit wrote (copied before the load / delete below).
	var wdir := ProjectSettings.globalize_path(String(main.worlds_dir).path_join(id))
	var ev := ProjectSettings.globalize_path(qa.out).path_join("save_evidence_" + res)
	DirAccess.make_dir_recursive_absolute(ev)
	var ticks := []
	for fn in ["world.json", "world.prev.json", "meta.json"]:
		if FileAccess.file_exists(wdir.path_join(fn)):
			DirAccess.copy_absolute(wdir.path_join(fn), ev.path_join(fn))
			if fn != "meta.json":
				var d = JSON.parse_string(FileAccess.get_file_as_string(wdir.path_join(fn)))
				ticks.append("%s %s" % [fn, ("tick " + str((d.get("sim", {}) as Dictionary).get("tick", "?"))) if d is Dictionary else "UNPARSEABLE"])
	check("-", "Save & Quit wrote a readable world.json at the quit tick", "world.json parses, tick >= %d" % _quit_tick,
		"%s; toast '%s'" % [", ".join(ticks), main.hud._toast], ticks.size() > 0 and String(ticks[0]).begins_with("world.json tick") and
		String(ticks[0]).get_slice(" ", 2).to_int() >= _quit_tick - 2)
	await qa.click(row)
	await qa.frames(2)
	check("click", "click a world row selects it", "selected %s" % id, String(main.title._selected), String(main.title._selected) == id)
	var rn: Button = qa.button("Rename")
	if rn == null:
		check("click", "world list Rename button", "visible", "none", false)
		return
	await qa.click(rn)
	await _until(func(): return main.title.current_page() == "rename", 3.0)
	var ed := qa.node("RenameEdit") as LineEdit
	var new_name := WORLD_NAME + " renamed"
	var want: String = main.world_store.unique_name(new_name, id)   # a leftover "QA check s7 renamed" makes it " (2)"
	if ed == null:
		check("click", "Rename page", "RenameEdit", "page %s" % main.title.current_page(), false)
		await qa.tap(KEY_ESCAPE)
		return
	await qa.fill(ed, new_name)
	var sh := await _shot("world_rename")
	var sv: Button = qa.button("Save")
	if sv != null:
		await qa.click(sv)
	var ok: bool = await _until(func(): return main.title.current_page() == "worlds" and _world_row_id(id) != null and _meta_name(id) == want, 3.0)
	check("type, click", "Rename + Save renames the world", "row World_%s, meta.json name '%s'" % [id, want],
		"page %s row %s meta '%s'" % [main.title.current_page(), _world_row_id(id) != null, _meta_name(id)], ok, sh)
	# Play Selected World: loads where we left, time runs.
	row = _world_row_id(id)
	if row == null:
		return
	await qa.click(row)
	var pl: Button = qa.button("Play Selected World")
	if pl == null:
		check("click", "Play Selected World button", "visible", "none", false)
		return
	await qa.click(pl)
	ok = await _until(func(): return bool(main.playing), 40.0)
	await qa.wait(0.5)
	var t1: int = int(main.sim.tick) if ok else -1
	await qa.wait(2.0)
	var t2: int = int(main.sim.tick) if ok else -1
	var h := _hero_tile() if ok else Vector2i.ZERO
	check("click", "Play Selected World loads the save and time runs", "playing, world %s, tick >= %d and rising, hero at %s" % [id, _quit_tick, _quit_hero],
		"playing %s world '%s' tick %d -> %d, hero %s, paused %s" % [main.playing, main.world_id, t1, t2, h, main.sim.paused if ok else "-"],
		ok and String(main.world_id) == id and t1 >= _quit_tick - 2 and t2 > t1 and maxi(absi(h.x - _quit_hero.x), absi(h.y - _quit_hero.y)) <= 1,
		await _shot("world_loaded"))
	if not ok:
		return
	# Back to the list and delete it (a QA check world only).
	if not await _save_quit():
		check("click", "Save & Quit again", "world list", "page %s" % main.title.current_page(), false)
		return
	row = _world_row_id(id)
	if row == null or _row_id(row) != id:
		check("-", "renamed world in the list", "row", "none", false)
		return
	await qa.click(row)
	await qa.frames(2)
	if String(main.title._selected) != id or not _meta_name(id).begins_with("QA check "):
		check("-", "delete target is the QA check world", id, String(main.title._selected), false)
		return
	var del: Button = qa.button("Delete")
	if del == null:
		check("click", "world list Delete button", "visible", "none", false)
		return
	await qa.click(del)
	await _until(func(): return main.title.current_page() == "delete", 3.0)
	sh = await _shot("world_delete_confirm")
	if String(main.title._selected) != id:
		check("-", "delete page target", id, String(main.title._selected), false)
		await qa.tap(KEY_ESCAPE)
		return
	var cd := qa.node("ConfirmDelete") as Button
	if cd == null:
		check("click", "Delete page ConfirmDelete", "button", "none (page %s)" % main.title.current_page(), false)
		await qa.tap(KEY_ESCAPE)
		return
	await qa.click(cd)
	var dir := ProjectSettings.globalize_path(String(main.worlds_dir).path_join(id))
	ok = await _until(func(): return main.title.current_page() == "worlds" and _world_row_id(id) == null and not DirAccess.dir_exists_absolute(dir), 3.0)
	check("click", "Delete + confirm removes the world (row + folder)", "row gone, folder gone",
		"page %s row %s folder %s" % [main.title.current_page(), _world_row_id(id) != null, DirAccess.dir_exists_absolute(dir)], ok, sh)

# --- Sandbox: building panel by right click (+ / -), take down a finished building, storage -----------------

func _sandbox_panels() -> void:
	await qa.esc_clear()
	await _unpause()
	var s = main.sim
	var c = s.colony
	# A finished building with a workers slot, nearest the hero.
	var best = null
	var bd := 1 << 30
	for b in c.buildings:
		if not b.done or Contract.is_storage(s, int(b.id)) or int(Defs.bdef(b.kind).get("cap", 0)) <= 0:
			continue
		var d := _bdist(b)
		if d < bd:
			bd = d
			best = b
	if best == null:
		check("-", "a finished building with workers", "one", "none", false)
	else:
		await _walk_near(Vector2i(int(best.x), int(best.y)), int(main.PLACE_REACH) - 3, 30)
		var sp = _bpoint(int(best.id))
		var panel: Control = main.hud_colony.panel
		if sp == null:
			check("right click", "%s on screen" % best.kind, "point", "none (dist %d)" % _bdist(best), false, await _shot("sb_panel_offscreen"))
		else:
			await qa.click(sp, MOUSE_BUTTON_RIGHT)
			var ok: bool = await _until(func(): return panel.visible and main.selected_id == int(best.id), 2.0)
			var sh := await _shot("sb_building_panel")
			check("right click", "right click own %s opens its panel" % best.kind, "panel visible, selected %d" % int(best.id),
				"visible %s selected %d" % [panel.visible, main.selected_id], ok, sh)
			if ok:
				var f := _fit(panel)
				check("-", "building panel fits", "inside the viewport", f[1], f[0])
				var w0: int = int(best.workers)
				var cap: int = int(Defs.bdef(best.kind).get("cap", 0))
				var plus: Button = qa.button("+", panel)
				var minus: Button = qa.button("-", panel)
				var first: Button = minus if w0 >= cap else plus
				var second: Button = plus if first == minus else minus
				var hc = main.hud_colony
				if c.cit != null:
					# Citizens world (lane bldg-crew, colony_hud._show_building): no workers - / + (families and the works
					# crew choose their jobs); the crew box (who works here, Add crew / Move) takes the row's place.
					var crew_on: bool = hc.crew != null and (hc.crew as Control).is_visible_in_tree()
					check("click", "panel: no workers - / +, the crew box instead (citizens)", "no - / +, crew box visible",
						"plus %s minus %s crew box %s" % [plus != null, minus != null, crew_on], plus == null and minus == null and crew_on)
				elif first == null or second == null:
					check("click", "panel workers - / + buttons", "both", "plus %s minus %s" % [plus != null, minus != null], false)
				else:
					await qa.click(first)
					var ok1: bool = await _until(func(): return int(best.workers) != w0, 1.5)
					var w1: int = int(best.workers)
					await qa.click(second)
					var ok2: bool = await _until(func(): return int(best.workers) == w0, 1.5)
					check("click", "panel workers %s then %s" % [first.text, second.text], "%d -> %d -> %d" % [w0, w0 + (1 if first == plus else -1), w0],
						"%d -> %d -> %d (idle %d)" % [w0, w1, int(best.workers), c.idle_count()], ok1 and ok2)
				await qa.tap(KEY_ESCAPE)
				ok = await _until(func(): return not panel.visible, 2.0)
				check("Esc", "Esc closes the building panel", "hidden", "visible %s" % panel.visible, ok)
	# Take down a finished building: instant-build a campfire, hold left on it.
	var kind := "campfire" if main.inventory.tiles.has("campfire") else ""
	if kind != "" and await _pick_by_click(kind):
		var spot = _free_spot_r(kind, 2, 4)
		if spot != null:
			var pos: Vector2 = await _aim_ghost(kind, spot)
			await qa.click(pos)   # simp-b: left click places
			await _until(func(): return _building_at_xy(kind, spot) != null, 2.0)
		await qa.tap(KEY_Q)
		var b = _building_at_xy(kind, spot) if spot != null else null
		if b != null and b.done:
			var bid: int = int(b.id)
			var sp2 = _bpoint(bid)
			if sp2 != null:
				var logs0: int = int(c.stock[0])
				await qa.press(sp2)
				var gone: bool = await _until(func(): return c.building(bid) == null or not bool(c.building(bid).done) or c.building(bid).get("decon", false), 4.0)
				await qa.release()
				var bb = c.building(bid)
				check("left hold", "left hold 1.6 s on own finished campfire takes it down", "removed / marked for take-down within 4 s",
					"%s (logs %d -> %d)" % ["gone" if bb == null else str(bb), logs0, int(c.stock[0])], gone, await _shot("sb_decon"))
		else:
			check("right click", "instant campfire for the take-down check", "a done campfire", "none (spot %s)" % str(spot), false)
	await _storage_deposit(" (sandbox)")

# --- Economy window (sandbox Developed town, chartered): slot 6 / G, every tab, a lever ------------------------

func _econ_tabs() -> void:
	var es = main.econ_screen
	var reg = _reg()
	var ei: int = reg.slot_of("economy")
	if es == null or ei < 0:
		check("-", "economy window on main", "main.econ_screen + slot", "screen %s slot %d" % [es != null, ei], false)
		return
	await qa.esc_clear()
	await _unpause()
	await qa.tap(KEY_EQUAL)          # 3x so a lever change shows up in the snapshot sooner
	await qa.tap(KEY_EQUAL)
	var ok := false
	var cu = main.cit_ui
	if cu != null and cu.is_on():
		# Citizens world (v021-simp-names, ui/cit_ui.gd): slot 6 / G open the Government screen; the Economy window is
		# Y (cit_ui.ECON_KEY) or Government > Economy. The old non-citizens keys are checked in the else branch.
		var gov = cu.gov
		await qa.tap((KEY_1 + ei) as Key)
		ok = await _until(func(): return gov.is_open(), 2.0)
		check(str(ei + 1), "slot %d opens the Government screen (citizens sandbox, chartered)" % (ei + 1), "open, bar slot %d" % (ei + 1),
			"open %s bar %d unlocked %s" % [ok, main.menu_bar.open_index() + 1, reg.is_unlocked(ei)], ok, await _shot("gov_open_6"))
		await qa.tap((KEY_1 + ei) as Key)
		ok = await _until(func(): return not gov.is_open(), 2.0)
		check(str(ei + 1), "slot %d again closes it" % (ei + 1), "closed", "open %s" % gov.is_open(), ok)
		await qa.tap(KEY_G)
		ok = await _until(func(): return gov.is_open(), 2.0)
		check("G", "G opens the Government screen (citizens)", "open", "open %s" % gov.is_open(), ok)
		await qa.esc_clear()
		await qa.tap(cu.ECON_KEY)
		ok = await _until(func(): return es.is_open(), 2.0)
		check("Y", "Y opens the economy window (citizens, chartered)", "open", "open %s" % es.is_open(), ok, await _shot("econ_open_y"))
	else:
		await qa.tap((KEY_1 + ei) as Key)
		ok = await _until(func(): return es.is_open(), 2.0)
		var sh := await _shot("econ_open_6")
		check(str(ei + 1), "slot %d opens the economy window (sandbox, chartered)" % (ei + 1), "open, bar slot %d" % (ei + 1),
			"open %s bar %d unlocked %s" % [ok, main.menu_bar.open_index() + 1, reg.is_unlocked(ei)], ok, sh)
		await qa.tap((KEY_1 + ei) as Key)
		ok = await _until(func(): return not es.is_open(), 2.0)
		check(str(ei + 1), "slot %d again closes it" % (ei + 1), "closed", "open %s" % es.is_open(), ok)
		await qa.tap(KEY_G)
		ok = await _until(func(): return es.is_open(), 2.0)
		check("G", "G opens the economy window", "open", "open %s" % es.is_open(), ok)
	if not ok:
		return
	await qa.wait(0.8)
	var f := _fit(es.panel)
	check("-", "economy window fits", "inside the viewport", f[1], f[0])
	check("-", "economy window: chartered (not 'No economy yet')", "charter box hidden", "charter box %s" % es.charter_box.visible,
		not es.charter_box.visible)
	var states: Array = []
	for pg in es.PAGES:
		var pid: String = pg[0]
		var tb: Button = es.tab_buttons.get(pid)
		# v0.2.1: Prices, Businesses, Exchange and Officials show only once they apply (econ_ui.gd tab_has_content:
		# Businesses once a firm exists after the charter, Officials once a candidate or official exists). A hidden
		# tab is right only when the snapshot says it does not apply yet; it is never clicked (nothing to click).
		var applies: bool = bool(es._snap.get("chartered", false)) and es.source.layer_running(pid) \
			and EconUI.tab_has_content(es._snap, pid)
		if pid in EconUI.CONTENT_TABS:
			var shown: bool = tb != null and tb.is_visible_in_tree()
			check("-", "economy tab %s shown only when it applies" % pg[1], "shown %s (applies %s)" % [applies, applies],
				"shown %s" % shown, shown == applies)
			if not applies:
				states.append("%s=hidden (not yet)" % pg[1])
				continue
		if tb == null or not tb.is_visible_in_tree():
			check("click", "economy tab %s" % pg[1], "visible tab button", "none", false)
			continue
		await qa.click(tb)
		await qa.wait(0.6)
		var shp := await _shot("econ_" + pid)
		var idle: bool = es.idle_box.visible
		var page: Control = es.pages.get(pid)
		var state := "Not running yet" if idle else ("shown" if page != null and page.visible else "blank")
		states.append("%s=%s" % [pg[1], state])
		check("click", "economy tab %s opens" % pg[1], "current %s, page or 'Not running yet' shown" % pid,
			"current %s, %s" % [es.current, state], es.current == pid and state != "blank", shp)
	print("CHECKLIST ECON TABS %s: %s" % [res, "; ".join(states)])
	# A lever: sales tax +1 step, Apply; the command reaches the sim (snapshot gov.tax.sales).
	await qa.click(es.tab_buttons["levers"])
	await qa.wait(0.5)
	if es.idle_box.visible:
		skip("click", "economy lever reaches the sim", "levers page running", "Taxes & levers says Not running yet")
	else:
		var step := qa.node("Step_sales", es.panel) as Control
		var ap := qa.node("TaxApply", es.panel) as Button   # simp-c item 3: one Apply on the Tax rates card
		if step == null or ap == null:
			check("click", "Taxes & levers: sales tax row", "Step_sales + TaxApply", "step %s apply %s" % [step != null, ap != null], false)
		else:
			var v0: int = int(((es._snap.get("gov", {}) as Dictionary).get("tax", {}) as Dictionary).get("sales", -1))
			var plus := qa.node("Plus", step) as Button
			if plus != null and not await qa.scroll_into_view(plus):
				check("click", "sales tax + on screen", "visible", _fit(plus)[1], false)
			if plus != null:
				await qa.click(plus)
				await qa.frames(3)
			var n0: int = es.sent.size()
			var en: bool = not ap.disabled
			await qa.click(ap)
			await qa.frames(3)
			var sent: bool = await _until(func(): return es.sent.size() > n0, 2.0)
			var sh2 := await _shot("econ_lever_sent")
			check("click", "sales tax + and Apply send a command", "Apply enabled, a command sent", "apply enabled %s, sent %d -> %d %s" % [en, n0, es.sent.size(),
				str(es.sent[-1]) if not es.sent.is_empty() else ""], en and sent, sh2)
			var reached: bool = await _until(func(): return int(((es._snap.get("gov", {}) as Dictionary).get("tax", {}) as Dictionary).get("sales", -1)) != v0, 25.0)
			var v1: int = int(((es._snap.get("gov", {}) as Dictionary).get("tax", {}) as Dictionary).get("sales", -1))
			check("-", "the sales tax change reaches the sim (snapshot)", "gov.tax.sales != %d within 25 s at 3x" % v0, "sales %d -> %d" % [v0, v1], reached,
				await _shot("econ_lever_applied"))
	await qa.tap(KEY_G)
	ok = await _until(func(): return not es.is_open(), 2.0)
	check("G", "G closes the economy window", "closed", "open %s" % es.is_open(), ok)
	await qa.tap(KEY_MINUS)
	await qa.tap(KEY_MINUS)

# --- Zoom probe: F5 through every preset with frame timing (the 1920x1080 run hung at F5) --------------------

func _zoom_probe() -> void:
	await qa.esc_clear()
	for i in 6:
		var z0: float = main.zoom
		var t0: int = Time.get_ticks_msec()
		qa.key(KEY_F5, true)
		await qa.frames(1)
		var t1: int = Time.get_ticks_msec()
		qa.key(KEY_F5, false)
		await qa.frames(1)
		var t2: int = Time.get_ticks_msec()
		print("ZOOMPROBE %s F5 %d: zoom %.2f -> %.2f, press frame %d ms, next frame %d ms" % [res, i + 1, z0, main.zoom, t1 - t0, t2 - t1])
		var f0: int = Engine.get_frames_drawn()
		var t3: int = Time.get_ticks_msec()
		await qa.wait(1.0)
		var fr: int = Engine.get_frames_drawn() - f0
		print("ZOOMPROBE %s   at zoom %.2f: %d frames in %d ms" % [res, main.zoom, fr, Time.get_ticks_msec() - t3])
		if is_equal_approx(main.zoom, 0.25):
			var h0 := _hero_tile()
			var t4: int = Time.get_ticks_msec()
			await qa.hold_key(KEY_D, 1.0)
			print("ZOOMPROBE %s   at 0.25 hold D 1 s: hero %s -> %s, took %d ms" % [res, h0, _hero_tile(), Time.get_ticks_msec() - t4])
		await _shot("zoomprobe_%d" % (i + 1))
	check("F5", "zoom probe: six F5 presses finish", "back to the start zoom", "zoom %.2f" % main.zoom, true)
