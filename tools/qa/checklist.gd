extends SceneTree
## Controls / menus / screens checklist for Project Colony, driven by REAL input (tools/qa/qa_lib.gd: keys,
## clicks and the wheel go through Input.parse_input_event at real UI node centres found by name/text).
##
## Run (windowed, a real renderer; under xvfb on cloud: tools/qa/cloud_checklist.sh):
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/checklist.gd -- \
##       --out=qa_out/checklist --res=1280x720,1366x768,1920x1080 --seed=7 [--cap=720]
##
## Starts at the title (Singleplayer > Create New World > name + seed + Chill > Create), then for each resolution:
## HUD shot, movement + gait, menu bar keys 1-9 and clicks, every letter / F key in the NOTES Controls table,
## the hand (picker, wheel, Q), More rows, every screen (open, shot, fits the viewport, Esc closes), the Esc order
## and the pause menu. Keys of lanes not on this base print SKIP with the reason, never FAIL.
##
## Output: one line per item `CHECK PASS|FAIL|SKIP <res> <item>: expected <x> got <y>`, `CHECKLIST <res>: ...`
## per resolution, `CHECKLIST TOTAL: ...` at the end, and <out>/checklist.json + <out>/*.png.
## Never hangs: every wait has a timeout, each section has one (a hung section is a FAIL), the run has a hard cap.

const QaLib = preload("res://tools/qa/qa_lib.gd")

const SECTION_TIMEOUT_S := 150.0

var qa
var main
var out := "user://qa/checklist"
var resolutions: Array = [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
var seed_text := "7"
var cap_s := 720.0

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
		await section("other lanes", _other_lanes)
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
		check("click", "More > Controls shows the controls card", "help visible (timer reset)",
			"visible %s t %.1f" % [hp.visible, main.hud_survival._help_t], ok and main.hud_survival._help_t > 1.0, s)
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
	skip("click", "Save & Quit to Title", "back on the title", "would end the run's world (left to play_driver)")

# --- Keys of other lanes (V Z X F K, B, G) -----------------------------------------------------------------

func _props_matching(sub: String) -> Array:
	var r: Array = []
	for p in main.get_property_list():
		if String(p.name).findn(sub) >= 0:
			r.append(String(p.name))
	return r

func _other_lanes() -> void:
	var reg = _reg()
	# V command mode (lane command): main.command_mode backs menu slot 2.
	if "command_mode" in main and reg.is_unlocked(1):
		await qa.tap(KEY_V)
		var ok: bool = await _until(func(): return reg.is_open(1), 2.0)
		check("V", "V opens command mode", "slot 2 open", str(ok), ok, await _shot("command_mode"))
		for k in ["Z", "X", "F", "K"]:
			skip(k, "%s area tool in command mode" % k, "tool selected", "tool API of lane command not known to this checklist yet")
		await qa.tap(KEY_V)
		ok = await _until(func(): return not reg.is_open(1), 2.0)
		check("V", "V again leaves command mode", "slot 2 closed", str(ok), ok)
	else:
		for k in ["V", "Z", "X", "F", "K"]:
			skip(k, "%s (command mode)" % k, "command mode / area tool", "no main.command_mode: lane command not on this base")
	# G economy (lane econui).
	if "econ_screen" in main and reg.is_unlocked(5):
		await _toggle(KEY_G, "Economy", func(): return reg.is_open(5))
	else:
		skip("G", "G economy window", "opens/closes", "no main.econ_screen: lane econui not on this base")
	# B waypoint dialog (lane mapfog).
	var wp := _props_matching("waypoint")
	if wp.is_empty():
		skip("B", "B new waypoint dialog", "dialog opens, Esc cancels", "no waypoint member on main: lane mapfog not on this base")
	else:
		await qa.tap(KEY_B)
		await qa.frames(4)
		var dlg: Node = null
		for n in root.find_children("*aypoint*", "Control", true, false):
			if QaLib.visible_in_tree(n):
				dlg = n
				break
		check("B", "B opens a waypoint dialog", "a visible *Waypoint* node", str(dlg.name) if dlg != null else "none (members %s)" % str(wp),
			dlg != null, await _shot("waypoint"))
		await qa.tap(KEY_ESCAPE)
		await qa.frames(3)
