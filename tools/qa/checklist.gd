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
## hints "This screen is being built", nothing locked in the picker, instant build. Keys of screens not on this
## build print SKIP with the reason, never FAIL.
##
## Output: one line per item `CHECK PASS|FAIL|SKIP <res> <item>: expected <x> got <y>`, `CHECKLIST <res>: ...`
## per resolution, `CHECKLIST TOTAL: ...` at the end, and <out>/checklist.json + <out>/*.png.
## Never hangs: every wait has a timeout, each section has one (a hung section is a FAIL), the run has a hard cap.

const QaLib = preload("res://tools/qa/qa_lib.gd")
const Defs = preload("res://sim/defs.gd")
const MenuReg = preload("res://ui/menu_registry.gd")
const SandboxSim = preload("res://sim/sandbox.gd")

const SECTION_TIMEOUT_S := 150.0

var qa
var main
var out := "user://qa/checklist"
var resolutions: Array = [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
var seed_text := "7"
var cap_s := 720.0
var do_sandbox := true        # --sandbox=0 skips the sandbox world section

var res := ""                 # current resolution label "WxH"
var items: Array = []         # every check (json)
var counts := {}              # res -> {"PASS": n, "FAIL": n, "SKIP": n}
var _summarised := {}         # res -> its CHECKLIST line was printed
var _sec_done := false
var _finished := false

func _initialize() -> void:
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

## State worth seeing on a FAIL: focus owner, open screens.
func _ctx() -> String:
	var f: Control = root.get_viewport().gui_get_focus_owner()
	var open: Array = []
	if main.get("sim") != null:
		if main.console.is_open(): open.append("console")
		if main.inventory.is_open(): open.append("build")
		if main.tech_screen.is_open(): open.append("tech")
		if main.overview.is_open(): open.append("people")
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
	if _finished:
		return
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
		await section("menu keys", _menu_keys)
		await section("menu clicks", _menu_clicks)
		await section("letter keys", _letter_keys)
		await section("hand", _hand)
		await section("function keys", _function_keys)
		await section("console", _console)
		await section("screens", _screens)
		await section("more rows", _more_rows)
		await section("esc order", _esc_order)
		await section("pause menu", _pause_menu)
		await section("command mode", _command_mode)
		await section("waypoints", _waypoints)
		await section("trade + economy", _trade_econ)
		_summary(res)
	if do_sandbox and not _finished:
		var last := res
		res = "sandbox_" + last
		await section("sandbox title", _sandbox_title, 120.0)
		if main.playing and main.sim.colony.sandbox:
			await section("sandbox town", _sandbox_town)
			await section("sandbox slots", _sandbox_slots)
			await section("sandbox build", _sandbox_build)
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
	var sd := qa.node("Seed") as LineEdit
	if wn == null or sd == null:
		check("type", "create page fields", "LineEdits WorldName + Seed", "WorldName %s Seed %s" % [wn != null, sd != null], false)
		await _title_fallback()
		return
	await qa.fill(wn, "QA Checklist")
	await qa.fill(sd, seed_text)
	check("type", "world name typed", "QA Checklist", wn.text, wn.text == "QA Checklist")
	check("type", "seed typed", seed_text, sd.text, sd.text == seed_text)
	var chill := qa.node("Diff_Chill") as Button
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
		check("-", "world seed", seed_text, str(main.sim.seed), str(main.sim.seed) == seed_text)

## Real input failed on the title: start the world directly so the in-game checklist still runs (already a FAIL).
func _title_fallback() -> void:
	print("CHECKLIST NOTE title by real input failed: starting the world through title.create_from_form (not real input)")
	main.title.create_from_form("QA Checklist", seed_text, 1)
	await _until(func(): return bool(main.playing), 40.0)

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
	await _toggle(KEY_TAB, "People/overview", func(): return main.overview.is_open())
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
	# Wheel while holding: down = next in the recent strip (wraps, no reorder).
	var recent0: Array = main.recent.duplicate()
	var k0: String = main.build_kind
	await qa.wheel(_center(), false, 1)
	await qa.frames(2)
	var expect := String(recent0[posmod(recent0.find(k0) + 1, recent0.size())])
	check("wheel", "wheel down cycles the recent strip", "build_kind %s, recent unchanged" % expect,
		"build_kind '%s' recent %s" % [main.build_kind, str(main.recent)], main.build_kind == expect and main.recent == recent0)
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
	var n0: int = c.lines.size()
	await qa.type_text("/help")
	check("T", "typing into the console", "'/help'", "'%s'" % c.edit.text, c.edit.text == "/help", await _shot("console_typed"))
	await qa.tap(KEY_ENTER)
	ok = await _until(func(): return not c.is_open(), 2.0)
	check("Enter", "/help + Enter answers and closes", "more log lines, console closed",
		"lines %d -> %d, open %s" % [n0, c.lines.size(), c.is_open()], ok and c.lines.size() > n0)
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
	await _screen("people", KEY_TAB, func(): return main.overview.is_open(), func(): return main.overview.panel)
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
	check("1", "menu keys do nothing in the pause menu", "Build closed", "build %s" % main.inventory.is_open(), not main.inventory.is_open())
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
	var st: String = "unlocked" if reg.is_unlocked(ei) else "locked, hint '%s'" % reg.hint(ei)
	skip("6", "Economy slot 6 (state recorded only)", "-", "%s; main.econ_screen %s; the Economy window lands separately" % [st,
		"present" if "econ_screen" in main else "absent"])
	if "econ_screen" in main and reg.is_unlocked(ei):
		await _toggle(KEY_G, "Economy", func(): return reg.is_open(ei))
	else:
		skip("G", "G economy window", "opens/closes", "no main.econ_screen on this build (lands separately)")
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
	var c := qa.node(nm) as Control
	if c == null:
		check("click", what, "visible node %s" % nm, "none", false)
		return false
	if not await qa.scroll_into_view(c):
		var f := _fit(c)
		check("click", what, "node %s on screen" % nm, f[1], false, await _shot("offscreen_" + nm))
		return false
	await qa.click(c)
	return true

func _sandbox_title() -> void:
	await qa.esc_clear()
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
	var row := _world_row_named("QA Checklist")
	check("-", "world list shows the saved QA Checklist world", "a World_* row with 'QA Checklist'", row.name if row != null else "none",
		row != null, await _shot("worlds_after_quit"))
	if not await _title_click("CreateNewWorld", "Create New World"):
		return
	await _until(func(): return main.title.current_page() == "create", 5.0)
	var wn := qa.node("WorldName") as LineEdit
	var sd := qa.node("Seed") as LineEdit
	if wn == null or sd == null:
		check("type", "create page fields", "WorldName + Seed", "missing", false)
		return
	await qa.fill(wn, "QA Sandbox")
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

## The world list row (Button World_<id>) with a Label reading `nm`, or null.
func _world_row_named(nm: String) -> Control:
	for r in root.find_children("World_*", "Button", true, false):
		if not (r as Control).is_visible_in_tree():
			continue
		for l in r.find_children("*", "Label", true, false):
			if String((l as Label).text).strip_edges() == nm:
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
	check("-", "Developed town chartered", "colony.econ set", "econ %s" % (c.econ != null), c.econ != null)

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
	# Instant build: a 1x1 / small building placed by the picker + ghost + right click is finished at once.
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
		check("right click", "instant build spot", "a free %s spot 2-6 tiles from the hero, on screen" % kind, "none", false,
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
	await qa.click(pos, MOUSE_BUTTON_RIGHT)
	var placed := func():
		for pb in main.sim.colony.buildings:
			if String(pb.kind) == kind and int(pb.x) == target.x and int(pb.y) == target.y:
				return pb
		return null
	await _until(func(): return placed.call() != null, 2.0)
	var b = placed.call()
	check("right click", "instant build: the placed %s is finished at once" % kind, "a done %s at %s" % [kind, target],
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
