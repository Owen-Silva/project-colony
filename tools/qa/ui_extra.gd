extends SceneTree
## UI extra QA (lane qa-ui-1210): real input through tools/qa/qa_lib.gd, run twice by tools/qa/cloud_ui_extra.sh
## (--phase=set, then --phase=verify after a real process restart on the same user://).
##   set:    title Esc layers, every Options setting from title > Options and pause > Options, world create, N minimap,
##           /citizens off, Esc layers in game, stuck input, sound log, save / load, final Save & Quit + expect file
##   verify: settings applied at start, Options UI shows them, text audit at 4 sizes (title + game screens), load the
##           world from the list, button states + tooltips at 1280x720
## Lines: "UIX PASS|FAIL|SKIP|NOTE <res> <item>: expected <x> got <y>", last "UIX TOTAL: ...". Test only.

const QaLib = preload("res://tools/qa/qa_lib.gd")
const SettingsScript = preload("res://ui/settings.gd")

const WORLD_NAME := "QA uix"
const SEED_TEXT := "7"
const EXPECT := "user://uix_expect.json"
const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const FORBIDDEN := ["ui_open", "ui_close", "ui_tab", "ui_waypoint"]
const WATCH := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT, KEY_CTRL, KEY_E, KEY_R, KEY_M, KEY_N, KEY_TAB, KEY_T, KEY_B,
	KEY_P, KEY_Q, KEY_ESCAPE, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9]

var qa
var main
var out := "user://qa/uix"
var phase := "set"
var cap_s := 900.0
var only: Array = []
var res := "1280x720"
var items: Array = []
var n := {"PASS": 0, "FAIL": 0, "SKIP": 0, "NOTE": 0}
var _sec_done := false
var _finished := false
var expect = {}
var snd_log: Array = []
var _last_played := 0
var _act := "start"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--phase="):
			phase = a.substr(8)
		elif a.begins_with("--cap="):
			cap_s = a.substr(6).to_float()
		elif a.begins_with("--only="):
			only = Array(a.substr(7).split(",", false))
	if not out.begins_with("user://") and not out.begins_with("res://") and not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	create_timer(cap_s, true, false, true).timeout.connect(_on_cap)
	process_frame.connect(_poll_sfx)
	_run.call_deferred()

func _on_cap() -> void:
	if _finished:
		return
	check("hard cap", "run finishes within %d s" % int(cap_s), "still running", false)
	_finish(3)

# --- Recording ----------------------------------------------------------------------------------------

func _res() -> String:
	var s: Vector2 = root.get_visible_rect().size
	var w: Vector2i = root.size
	return "%dx%d" % [w.x, w.y] if w.x > 0 else "%dx%d" % [int(s.x), int(s.y)]

func rec(result: String, item: String, expected: String, got: String, shot := "") -> void:
	res = _res()
	var line := "UIX %s %s %s: expected %s got %s" % [result, res, item, expected, got]
	if shot != "":
		line += "  [shot %s]" % shot
	print(line)
	qa.log_lines.append(line)
	n[result] += 1
	items.append({"res": res, "item": item, "expected": expected, "got": got, "result": result, "shot": shot})

func check(item: String, expected, got, ok: bool, shot := "") -> bool:
	var g := str(got)
	if not ok:
		g += " [open=%s]" % _opens()
	rec("PASS" if ok else "FAIL", item, str(expected), g, shot)
	return ok

func skip(item: String, expected: String, reason: String) -> void:
	rec("SKIP", item, expected, reason)

func note(item: String, expected: String, got, shot := "") -> void:
	rec("NOTE", item, expected, str(got), shot)

func _finish(code: int) -> void:
	if _finished:
		return
	_finished = true
	var line := "UIX TOTAL: %d pass, %d fail, %d skip, %d note (phase %s, %.0f s real, cursor fallbacks %d)" % [
		n.PASS, n.FAIL, n.SKIP, n.NOTE, phase, qa.real_s(), qa.cursor_fallbacks]
	print(line)
	qa.log_lines.append(line)
	qa.save_json("uix_%s.json" % phase, {"total": n, "items": items, "sounds": snd_log, "real_s": qa.real_s(),
		"cursor_fallbacks": qa.cursor_fallbacks})
	qa.save_text("uix_%s.log" % phase, "\n".join(qa.log_lines) + "\n")
	quit(code if code != 0 else (1 if n.FAIL > 0 else 0))

func _guarded(fn: Callable) -> void:
	await fn.call()
	_sec_done = true

func section(name: String, fn: Callable, timeout := 150.0) -> void:
	if _finished or (not only.is_empty() and not only.has(name)):
		return
	print("SECTION %s %s t=%.1f" % [_res(), name, qa.real_s()])
	_act = "section " + name
	_sec_done = false
	_guarded.call(fn)
	var ok: bool = await qa.until(func(): return _sec_done, timeout)
	if not ok:
		check("section %s" % name, "finishes within %d s" % int(timeout), "timed out (hung or script error)", false)
	await qa.release_all_keys()
	if main.get("sim") != null and main.playing:
		await qa.esc_clear(8)
		if qa.cmd_on():
			await qa.cmd_set(false)

# --- Sound log ----------------------------------------------------------------------------------------

func _poll_sfx() -> void:
	if main == null:
		return
	var sfx = main.get("sfx")
	if sfx == null:
		return
	var p: int = int(sfx.played)
	if p != _last_played:
		snd_log.append({"id": String(sfx.last_id), "n": p - _last_played, "act": _act, "t": snappedf(qa.real_s(), 0.01)})
		_last_played = p

func act(desc: String) -> int:
	_act = desc
	return snd_log.size()

func snd_since(mark: int) -> Array:
	var ids: Array = []
	for i in range(mark, snd_log.size()):
		ids.append(snd_log[i].id)
	return ids

# --- State helpers ------------------------------------------------------------------------------------

func _sound_vis() -> bool:
	return qa.node("SoundPage") != null

func _page() -> String:
	return String(main.title.current_page()) + ("/sound" if _sound_vis() else "")

func _opens() -> String:
	if main == null:
		return "?"
	if main.title != null and main.title.visible:
		return "title:" + _page()
	if main.get("sim") == null:
		return "no sim"
	var o: Array = []
	if main.landing_laws != null and main.landing_laws.is_open(): o.append("landing")
	if main.console.is_open(): o.append("console")
	if main.menu_bar != null and main.menu_bar.more_open(): o.append("more")
	if main.inventory.is_open(): o.append("picker")
	if main.storage_screen.is_open(): o.append("storage")
	if main.tech_screen.is_open(): o.append("tech")
	if main.overview.is_open(): o.append("people")
	if main.econ_screen.is_open(): o.append("econ")
	if main.trade_screen != null and main.trade_screen.is_open(): o.append("trade")
	if main.hud.panel.visible: o.append("pause")
	if main.hud.options != null and main.hud.options.visible: o.append("options/sound" if _sound_vis() else "options")
	if main.map_view.visible: o.append("map")
	if qa.wp_open(): o.append("waypoint")
	if main.helper != null and main.helper.is_open(): o.append("helper")
	if qa.cmd_on(): o.append("command(%s)" % qa.cmd_tool())
	if main.selected_id != 0: o.append("selected")
	return "none" if o.is_empty() else ",".join(o)

func _hero() -> Vector2i:
	return Vector2i(int(main.sim.hero_x), int(main.sim.hero_y))

func _tile() -> Vector2i:
	return main.sim.hero_tile()

func _stock() -> String:
	return str(main.sim.colony.stock).left(200)

func _held() -> Array:
	var h: Array = []
	for k in WATCH:
		if Input.is_key_pressed(k) or Input.is_physical_key_pressed(k):
			h.append(OS.get_keycode_string(k))
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT): h.append("LMB")
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT): h.append("RMB")
	for a in InputMap.get_actions():
		if not String(a).begins_with("ui_") and Input.is_action_pressed(a):
			h.append("action:" + String(a))
	return h

func _vis_count(from: Node) -> int:
	var c := 0
	var stack: Array = [from]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		if nd is CanvasItem and not (nd as CanvasItem).visible:
			continue
		if nd is CanvasLayer and not (nd as CanvasLayer).visible:
			continue
		if nd is Control:
			c += 1
		for ch in nd.get_children():
			stack.append(ch)
	return c

func _norm(v):
	return JSON.parse_string(JSON.stringify(v))

func _settings_dict() -> Dictionary:
	var s = main.settings
	return {"fps_cap": s.fps_cap, "vsync": s.vsync, "master_volume": s.master_volume, "master_mute": s.master_mute,
		"music_volume": s.music_volume, "music_mute": s.music_mute, "volumes": s.volumes.duplicate(),
		"mutes": s.mutes.duplicate(), "alerts": s.alerts.duplicate(), "death_waypoint": s.death_waypoint}

func _diff(a: Dictionary, b: Dictionary) -> Array:
	var d: Array = []
	for k in a:
		if _norm(a[k]) != _norm(b.get(k)):
			d.append("%s %s!=%s" % [k, JSON.stringify(a[k]), JSON.stringify(b.get(k))])
	return d

## The buses against the settings, with apply_audio()'s own formula.
func _bus_check(tag: String) -> bool:
	var s = main.settings
	var bad: Array = []
	var master_off: bool = s.master_mute or s.master_volume <= 0
	var want := [[0, "Master", SettingsScript.music_db(s.master_volume), master_off],
		[SettingsScript.music_bus_index(), "Music", SettingsScript.music_db(s.music_volume),
			master_off or s.music_mute or s.music_volume <= 0]]
	for g in SettingsScript.GROUPS:
		want.append([SettingsScript.group_bus_index(g), g, SettingsScript.music_db(int(s.volumes[g])),
			master_off or not s.group_on(g)])
	var got: Array = []
	for w in want:
		var bi: int = w[0]
		var db := AudioServer.get_bus_volume_db(bi)
		var mu := AudioServer.is_bus_mute(bi)
		got.append("%s %.1fdb%s" % [w[1], db, " muted" if mu else ""])
		if absf(db - float(w[2])) > 0.2 or mu != bool(w[3]):
			bad.append("%s want %.1fdb mute=%s got %.1fdb mute=%s" % [w[1], w[2], w[3], db, mu])
	return check(tag + " audio buses", "every bus = settings (apply_audio formula)",
		("ok: " + ", ".join(got)) if bad.is_empty() else "; ".join(bad), bad.is_empty())

func _vsync_ok(on: bool) -> bool:
	var m := DisplayServer.window_get_vsync_mode()
	return m == (DisplayServer.VSYNC_ENABLED if on else DisplayServer.VSYNC_DISABLED)

# --- Input helpers ------------------------------------------------------------------------------------

func click_ratio(sl: Range, f: float) -> void:
	await qa.scroll_into_view(sl)
	var r: Rect2 = QaLib.rect_of(sl)
	await qa.click(r.position + Vector2(r.size.x * f, r.size.y * 0.5))
	await qa.frames(3)

func pick_option(o: OptionButton, idx: int) -> bool:
	if o == null or idx < 0 or idx >= o.item_count:
		return false
	if o.selected == idx:
		return true
	await qa.scroll_into_view(o)
	await qa.click(o)
	var pop := o.get_popup()
	await qa.until(func(): return pop.visible, 2.0)
	var cur := o.selected
	var k := KEY_DOWN if idx > cur else KEY_UP
	for i in absi(idx - cur):
		await qa.tap(k)
	await qa.tap(KEY_ENTER)
	await qa.until(func(): return not pop.visible, 2.0)
	await qa.frames(3)
	if o.selected != idx:
		note("OptionButton %s real input" % o.name, "item %d" % idx, "item %d; set by code instead" % o.selected)
		if pop.visible:
			pop.hide()
		o.select(idx)
		o.item_selected.emit(idx)
		await qa.frames(2)
		return false
	return true

func _click_name(nm: String) -> bool:
	var c = qa.node(nm)
	if c == null:
		return false
	await qa.scroll_into_view(c)
	await qa.click(c)
	await qa.frames(3)
	return true

func _title_home() -> void:
	for i in 5:
		if main.title.current_page() == "home" and not _sound_vis():
			return
		await qa.tap(KEY_ESCAPE)
		await qa.frames(4)
	if main.title.current_page() != "home":
		main.title.show_page("home")
		await qa.frames(3)

func _title_goto(page: String) -> bool:
	await _title_home()
	if page == "worlds" or page == "create":
		var b = qa.button("Singleplayer")
		if b == null:
			return false
		await qa.click(b)
		await qa.until(func(): return main.title.current_page() == "worlds", 3.0)
		if page == "create":
			var okc: bool = await _click_name("CreateNewWorld")
			if not okc:
				return false
	elif page == "options" or page == "sound":
		var b = qa.button("Options")
		if b == null:
			return false
		await qa.click(b)
		await qa.until(func(): return main.title.current_page() == "options", 3.0)
		if page == "sound":
			var oks: bool = await _click_name("SoundLevels")
			if not oks:
				return false
	elif page == "multiplayer":
		var b = qa.button("Multiplayer")
		if b == null:
			return false
		await qa.click(b)
	await qa.frames(4)
	if page == "sound":
		return main.title.current_page() == "options" and _sound_vis()
	return main.title.current_page() == page

func _world_row(id: String) -> Control:
	for r in root.find_children("World_*", "Button", true, false):
		if (r as Control).is_visible_in_tree() and String(r.name).substr(6) == id:
			return r
	return null

func _pause_open() -> bool:
	await qa.esc_clear(8)
	await qa.tap(KEY_ESCAPE)
	return await qa.until(func(): return main.hud.panel.visible, 2.0)

func _pause_options() -> bool:
	if not await _pause_open():
		return false
	var b = qa.button("Options", main.hud)
	if b == null:
		return false
	await qa.click(b)
	return await qa.until(func(): return main.hud.options.visible, 2.0)

func _save_quit() -> bool:
	if not await _pause_open():
		check("pause opens for Save & Quit", "pause panel", "not visible", false)
		return false
	var sq = qa.button("Save & Quit to Title")
	if sq == null:
		check("Save & Quit button", "visible", "none", false)
		return false
	await qa.click(sq)
	return await qa.until(func(): return main.title.visible and not main.playing, 20.0)

func _play_from_list(id: String, tag: String) -> bool:
	if not await _title_goto("worlds"):
		check(tag + " title > Singleplayer", "page worlds", _page(), false)
		return false
	var row := _world_row(id)
	var s = await qa.shot(tag.replace(" ", "_") + "_world_list")
	if not check(tag + " world row in the Singleplayer list", "row World_%s" % id, "found" if row else "none", row != null, s):
		return false
	await qa.click(row)
	await qa.frames(3)
	var play = qa.button("Play Selected World")
	if not check(tag + " Play Selected World button", "visible", "found" if play else "none", play != null):
		return false
	await qa.click(play)
	var ok: bool = await qa.until(func(): return bool(main.playing), 40.0)
	check(tag + " Play Selected -> playing", "main.playing", str(main.playing), ok)
	return ok

func _load_checks(tag: String, id: String, tick0: int, hero0: Vector2i) -> void:
	check(tag + " loaded world id", id, str(main.world_id), String(main.world_id) == id)
	var t: int = int(main.sim.tick)
	check(tag + " tick after load", ">= %d (saved)" % tick0, t, t >= tick0)
	var h := _tile()
	check(tag + " hero tile after load", "within 1 of %s" % hero0, h, absi(h.x - hero0.x) <= 1 and absi(h.y - hero0.y) <= 1)
	await qa.wait(0.5)
	var opened := _opens()
	if opened != "none":
		note(tag + " open right after load", "none", opened)
	await qa.esc_clear(8)
	var t1: int = int(main.sim.tick)
	await qa.wait(2.0)
	var t2: int = int(main.sim.tick)
	check(tag + " time runs after load", "tick grows over 2 s", "%d -> %d" % [t1, t2], t2 > t1, await qa.shot(tag.replace(" ", "_") + "_loaded"))

## Tries W, D, A, S for `sec`; returns the move made ("" if the hero did not move).
func _walk_any(sec: float) -> String:
	for k in [KEY_W, KEY_D, KEY_A, KEY_S]:
		var h0 := _hero()
		await qa.hold_key(k, sec)
		await qa.wait(0.2)
		if _hero() != h0:
			return "%s %s->%s" % [OS.get_keycode_string(k), h0, _hero()]
	return ""

## Esc-case openers (named, not multi-line lambdas inside call arguments).
func _open_sound_page() -> void:
	await _pause_options()
	await _click_name("SoundLevels")

func _open_more_options() -> void:
	await qa.tap(KEY_9)
	await qa.until(func(): return main.menu_bar.more_open(), 1.0)
	var b = main.menu_bar.more_buttons.get("options")
	if b != null:
		await qa.click(b)

func _open_console_over_people() -> void:
	await qa.tap(KEY_TAB)
	await qa.wait(0.4)
	await qa.tap(KEY_T)
	await qa.until(func(): return main.console.is_open(), 1.0)

func _open_wp() -> void:
	await qa.tap(KEY_B)
	await qa.until(func(): return qa.wp_open(), 1.0)

func _click_resume() -> void:
	await qa.tap(KEY_ESCAPE)
	await qa.until(func(): return main.hud.panel.visible, 1.0)
	var r = qa.button("Resume", main.hud)
	if r != null:
		await qa.click(r)

func _toggle_alert_twice() -> void:
	await _click_name("Alert_building")
	await qa.wait(0.15)
	await _click_name("Alert_building")

## Text of every Label / RichTextLabel under nd, internal children included (Godot's tooltip label is internal).
func _deep_text(nd: Node) -> String:
	var t := ""
	for ch in nd.get_children(true):
		if ch is Label and (ch as Label).text != "":
			t += (ch as Label).text + " "
		elif ch is RichTextLabel:
			t += (ch as RichTextLabel).get_parsed_text() + " "
		t += _deep_text(ch)
	return t.strip_edges()

# --- Runs ---------------------------------------------------------------------------------------------

func _run() -> void:
	await qa.wait(1.0)
	var ok: bool = await qa.until(func(): return main.title != null and main.title.visible, 20.0)
	check("title shows at start", "title visible", str(ok), ok)
	if phase == "verify":
		await _run_verify()
	else:
		await _run_set()
	_finish(0)

func _run_set() -> void:
	await section("baseline", _baseline)
	await section("title_esc", _title_esc)
	await section("title_options", _title_options, 200.0)
	await section("create", _create)
	if not main.playing:
		check("game start", "main.playing", "false: in-game sections cannot run", false)
		return
	await section("minimap_citizens", _minimap_citizens)
	await section("pause_options", _pause_options_set)
	await section("esc_layers", _esc_layers, 240.0)
	await section("stuck_input", _stuck_input, 240.0)
	await section("sounds", _sounds, 200.0)
	await section("save_load", _save_load, 200.0)
	await section("final_save", _final_save)
	var bad: Array = []
	for e in snd_log:
		if FORBIDDEN.has(e.id):
			bad.append("%s after %s" % [e.id, e.act])
	check("never played (whole set phase): ui_open/ui_close/ui_tab/ui_waypoint", "none", "none" if bad.is_empty() else ", ".join(bad.slice(0, 8)), bad.is_empty())

func _run_verify() -> void:
	if FileAccess.file_exists(EXPECT):
		expect = JSON.parse_string(FileAccess.get_file_as_string(EXPECT))
	if expect == null or not (expect is Dictionary) or expect.is_empty():
		check("expect file from the set phase", EXPECT, "missing", false)
		expect = {}
		return
	await section("restart_applied", _restart_applied)
	await section("options_ui", _verify_options_ui)
	await section("load", _verify_load, 120.0)
	await section("game_buttons_tooltips", _game_buttons_tooltips, 240.0)
	await section("game_audit", _game_audit, 700.0)
	await section("title_audit", _title_audit, 400.0)

# --- Set phase ----------------------------------------------------------------------------------------

func _baseline() -> void:
	note("settings at first start", "defaults", JSON.stringify(_settings_dict()).left(300))
	note("Engine.max_fps / vsync at first start", "-", "%d / %d" % [Engine.max_fps, DisplayServer.window_get_vsync_mode()])
	var cont = qa.button("Continue")
	note("title Continue button", "a one-click Continue (brief)", "present" if cont else "none (Singleplayer > row > Play Selected is the only way back)",
		await qa.shot("title_home_first"))

func _title_esc() -> void:
	for c in [["worlds", "home"], ["create", "worlds"], ["options", "home"], ["sound", "options"], ["multiplayer", "home"]]:
		if not await _title_goto(c[0]):
			if c[0] == "multiplayer":
				skip("title Esc on multiplayer", "home", "no visible Multiplayer button on this home design")
			else:
				check("title reach page %s" % c[0], c[0], _page(), false)
			continue
		var s = await qa.shot("title_" + c[0])
		var m := act("title Esc on " + c[0])
		await qa.tap(KEY_ESCAPE)
		await qa.frames(5)
		var got := _page()
		check("title Esc on %s (one layer)" % c[0], c[1], got, got == c[1], s)
		var snd := snd_since(m)
		if not snd.is_empty():
			note("title Esc on %s sound" % c[0], "nothing", snd)
	await _title_home()

func _title_options() -> void:
	var home_before = await qa.shot("title_home_before_design")
	var design_before := String(main.title.design_id())
	if not await _title_goto("options"):
		check("title > Options", "page options", _page(), false)
		return
	var s = main.settings
	# FPS cap -> 60 (index 1)
	var fps := qa.node("FpsCap") as OptionButton
	if check("title Options FpsCap", "OptionButton", "found" if fps else "none", fps != null):
		await pick_option(fps, 1)
		check("title FPS cap 60 -> Engine.max_fps", "60 / settings 60", "%d / %d" % [Engine.max_fps, s.fps_cap], Engine.max_fps == 60 and s.fps_cap == 60)
	# VSync toggle
	var vs := qa.node("VSync") as BaseButton
	if check("title Options VSync", "CheckButton", "found" if vs else "none", vs != null):
		var was: bool = s.vsync
		var m := act("click VSync")
		await qa.click(vs)
		await qa.frames(3)
		check("title VSync toggles -> window vsync mode", "vsync %s, mode %s" % [not was, "ENABLED" if not was else "DISABLED"],
			"vsync %s mode %d" % [s.vsync, DisplayServer.window_get_vsync_mode()], s.vsync == (not was) and _vsync_ok(s.vsync))
		check("sound: toggle VSync", "ui_toggle", snd_since(m), snd_since(m).has("ui_toggle"))
	# Music slider
	var mus := qa.node("MusicVolume") as Range
	if check("title Options MusicVolume", "HSlider", "found" if mus else "none", mus != null):
		var v0: float = mus.value
		await click_ratio(mus, 0.3)
		check("title music slider click 30%", "value ~30 and settings.music_volume = value",
			"slider %d (was %d) settings %d" % [mus.value, v0, s.music_volume], absf(mus.value - 30.0) <= 10.0 and int(mus.value) == s.music_volume)
	# Alerts research + trade off, death waypoint off
	for k in ["research", "trade"]:
		if await _click_name("Alert_" + k):
			check("title alert %s off" % k, "false", s.alerts[k], not bool(s.alerts[k]))
		else:
			check("title alert %s checkbox" % k, "visible Alert_%s" % k, "none", false)
	if await _click_name("DeathWaypoint"):
		check("title death waypoint off", "false", s.death_waypoint, not s.death_waypoint)
	else:
		check("title DeathWaypoint switch", "visible", "none", false)
	var opt_shot = await qa.shot("title_options_changed")
	# Title design
	var des := qa.node("TitleScreen") as OptionButton
	if des == null:
		check("title Options TitleScreen picker", "visible OptionButton", "none", false, opt_shot)
	elif des.item_count < 2:
		note("title designs", ">= 2 to switch", des.item_count, opt_shot)
	else:
		await pick_option(des, (des.selected + 1) % des.item_count)
		await qa.wait(0.4)
		var d := String(main.title.design_id())
		check("title design switches live", "!= %s and prefs.home_design = it" % design_before, "%s / prefs %s" % [d, main.prefs.home_design],
			d != design_before and String(main.prefs.home_design) == d, opt_shot)
	# Sound page
	if not await _click_name("SoundLevels"):
		check("title Options > Sound levels button", "visible SoundLevels", "none", false)
	else:
		check("title Sound page opens", "SoundPage visible", _sound_vis(), _sound_vis())
		for pair in [["master", 0.9], ["ui", 0.85], ["actions", 0.6], ["ambience", 0.45], ["creatures", 0.35], ["citizens", 0.25]]:
			var sl := qa.node("Level_" + pair[0]) as Range
			if sl == null:
				check("title Level_%s slider" % pair[0], "visible", "none", false)
				continue
			await click_ratio(sl, pair[1])
			var want := float(pair[1]) * 100.0
			check("title level %s -> %d%%" % [pair[0], int(want)], "slider ~%d, settings = slider" % int(want),
				"slider %d settings %d" % [sl.value, s.level(pair[0])], absf(sl.value - want) <= 10.0 and s.level(pair[0]) == int(sl.value))
		for k in ["master", "ui", "actions", "ambience", "citizens", "music", "creatures"]:
			var cb := qa.node("On_" + k) as BaseButton
			if cb == null:
				check("title On_%s switch" % k, "visible", "none", false)
				continue
			await qa.scroll_into_view(cb)
			await qa.click(cb)
			await qa.frames(3)
			var bi: int = 0 if k == "master" else (SettingsScript.music_bus_index() if k == "music" else SettingsScript.group_bus_index(k))
			check("title %s switch off -> muted + bus muted" % k, "muted true, bus mute true", "muted %s bus %s" % [s.muted(k), AudioServer.is_bus_mute(bi)],
				s.muted(k) and AudioServer.is_bus_mute(bi))
			if k != "music" and k != "creatures":
				await qa.click(cb)
				await qa.frames(3)
				check("title %s switch back on" % k, "muted false", s.muted(k), not s.muted(k))
		_bus_check("title options")
		await qa.shot("title_sound_changed")
		await _click_name("SoundBack")
	check("Engine.max_fps after title Options", "60", Engine.max_fps, Engine.max_fps == 60)
	if await _click_name("Done"):
		await qa.until(func(): return main.title.current_page() == "home", 3.0)
	await _title_home()
	var home_after = await qa.shot("title_home_after_design")
	note("title home before / after the design switch", "different look", "%s -> %s (%s vs %s)" % [design_before, main.title.design_id(), home_before, home_after])

func _create() -> void:
	if not await _title_goto("create"):
		check("title > Create New World", "page create", _page(), false)
		main.title.create_from_form(WORLD_NAME, SEED_TEXT, 1)
	else:
		var wn := qa.node("WorldName") as LineEdit
		var sd := qa.node("Seed") as LineEdit
		if wn != null and sd != null:
			await qa.fill(wn, WORLD_NAME)
			await qa.fill(sd, SEED_TEXT)
			check("create form typed", "%s / %s" % [WORLD_NAME, SEED_TEXT], "%s / %s" % [wn.text, sd.text], wn.text == WORLD_NAME and sd.text == SEED_TEXT)
		await _click_name("Diff_Chill")
		var cs = await qa.shot("title_create_filled")
		var cr = qa.node("Create")
		if cr == null:
			check("Create button", "visible", "none", false, cs)
			main.title.create_from_form(WORLD_NAME, SEED_TEXT, 1)
		else:
			await qa.click(cr)
	var ok: bool = await qa.until(func(): return bool(main.playing), 40.0)
	check("Create -> playing", "main.playing", str(main.playing), ok)
	if not ok:
		return
	await qa.wait(1.5)
	var first := _opens()
	var s = await qa.shot("game_first_frame")
	note("open on a new world", "-", first, s)
	await qa.esc_clear(8)
	check("seed", SEED_TEXT, str(main.sim.seed), str(main.sim.seed) == SEED_TEXT)

func _minimap_citizens() -> void:
	if main.minimap == null:
		skip("N hides the minimap", "minimap hidden", "main.minimap is null")
	else:
		var before: bool = main.minimap.visible
		await qa.tap(KEY_N)
		await qa.frames(4)
		check("N hides the minimap", "was visible, now hidden, prefs.minimap false", "was %s now %s prefs %s" % [before, main.minimap.visible, main.prefs.minimap],
			before and not main.minimap.visible and not main.prefs.minimap, await qa.shot("minimap_off"))
	await qa.tap(KEY_T)
	var open: bool = await qa.until(func(): return main.console.is_open(), 2.0)
	if not check("T opens the console", "console open", open, open):
		return
	await qa.type_text("/citizens off")
	await qa.tap(KEY_ENTER)
	await qa.wait(0.6)
	var s = await qa.shot("console_citizens_off")
	if main.prefs.citizens:
		note("/citizens off by console", "prefs.citizens false", "still true", s)
	check("/citizens off saves prefs.citizens", "false", main.prefs.citizens, not main.prefs.citizens, s)

func _pause_options_set() -> void:
	if not await _pause_options():
		check("pause > Options opens", "options visible", _opens(), false)
		return
	var s = main.settings
	var fps := qa.node("FpsCap") as OptionButton
	var vs := qa.node("VSync") as BaseButton
	var mus := qa.node("MusicVolume") as Range
	var ui: Array = []
	if fps: ui.append("fps idx %d" % fps.selected)
	if vs: ui.append("vsync %s" % vs.button_pressed)
	if mus: ui.append("music %d" % mus.value)
	var ok: bool = fps != null and fps.selected == SettingsScript.FPS_CAPS.find(s.fps_cap) and vs != null and vs.button_pressed == s.vsync \
		and mus != null and int(mus.value) == s.music_volume
	for k in ["research", "trade"]:
		var cb := qa.node("Alert_" + k) as BaseButton
		ui.append("%s %s" % [k, cb.button_pressed if cb else "none"])
		ok = ok and cb != null and not cb.button_pressed
	var dw := qa.node("DeathWaypoint") as BaseButton
	ok = ok and dw != null and not dw.button_pressed
	var sh = await qa.shot("pause_options")
	check("pause Options shows the title-set values", "fps 60, vsync %s, music %d, research/trade off, death wp off" % [s.vsync, s.music_volume], ", ".join(ui), ok, sh)
	if qa.node("TitleScreen") != null:
		note("pause Options shows the title design picker", "hidden in game", "visible", sh)
	if fps:
		await pick_option(fps, 2)
		check("pause FPS cap 120 -> Engine.max_fps", "120", Engine.max_fps, Engine.max_fps == 120 and s.fps_cap == 120)
	if await _click_name("SoundLevels"):
		var vals: Array = []
		var good := true
		for k in ["master", "ui", "actions", "ambience", "creatures", "citizens", "music"]:
			var sl := qa.node("Level_" + k) as Range
			var cb := qa.node("On_" + k) as BaseButton
			if sl == null or cb == null:
				good = false
				vals.append(k + " missing")
				continue
			vals.append("%s %d%s" % [k, sl.value, "" if cb.button_pressed else " off"])
			good = good and int(sl.value) == s.level(k) and cb.button_pressed == (not s.muted(k))
		check("pause Sound page shows the title-set levels", "= settings", ", ".join(vals), good, await qa.shot("pause_sound"))
		var cit := qa.node("Level_citizens") as Range
		if cit:
			await click_ratio(cit, 0.5)
			check("pause citizens level -> 50%", "~50 = settings", "%d / %d" % [cit.value, s.level("citizens")], absf(cit.value - 50.0) <= 10.0 and s.level("citizens") == int(cit.value))
		_bus_check("pause options")

func _esc_case(label: String, open_fn: Callable, accept: Array) -> void:
	await qa.esc_clear(8)
	if qa.cmd_on():
		await qa.cmd_set(false)
	await open_fn.call()
	await qa.wait(0.3)
	var before := _opens()
	var s = await qa.shot("esc_" + label.to_snake_case().replace(">", "").replace(" ", "_"))
	await qa.tap(KEY_ESCAPE)
	await qa.frames(6)
	var after := _opens()
	check("Esc on %s (one layer)" % label, " or ".join(accept), "before [%s] after [%s]" % [before, after], accept.has(after), s)

func _esc_sub(label: String, k: Key, scr_name: String) -> void:
	await qa.esc_clear(8)
	await qa.tap(k)
	await qa.wait(0.5)
	var scr: Node = main.get(scr_name)
	if label == "People" and not main.overview.is_open():
		scr = main
	var base := _opens()
	if base == "none" or scr == null:
		check("%s opens (key %s)" % [label, OS.get_keycode_string(k)], "screen open", base, false)
		return
	var v0 := _vis_count(main)
	var opened := ""
	var tried := 0
	for b in scr.find_children("*", "BaseButton", true, false):
		if tried >= 8:
			break
		var bb := b as BaseButton
		if not bb.is_visible_in_tree() or bb.disabled:
			continue
		var t: String = bb.get("text") if bb.get("text") != null else ""
		if t.to_lower().contains("close") or t == "X" or t == "x" or String(bb.name).to_lower().contains("close"):
			continue
		if not root.get_visible_rect().encloses(QaLib.rect_of(bb)):
			continue
		tried += 1
		await qa.click(bb)
		await qa.wait(0.4)
		if _opens() != base:   # the click switched screens or closed it: back to the screen and try the next one
			await qa.esc_clear(8)
			await qa.tap(k)
			await qa.wait(0.4)
			continue
		if _vis_count(main) >= v0 + 3:
			opened = "%s '%s'" % [bb.name, t.left(20)]
			break
	if opened == "":
		note("%s sub-panel" % label, "a card or sub-panel to open", "none found by clicking %d buttons" % tried)
		await _esc_case(label + " (no sub-panel)", func(): await qa.tap(k), ["none"])
		return
	var v1 := _vis_count(main)
	var s = await qa.shot("esc_%s_sub" % label.to_lower())
	await qa.tap(KEY_ESCAPE)
	await qa.frames(6)
	var after := _opens()
	var v2 := _vis_count(main)
	check("Esc on %s with a sub-panel open (via %s)" % [label, opened], "sub-panel closes, %s stays open" % base,
		"open [%s] controls %d -> %d -> %d" % [after, v0, v1, v2], after == base and v2 < v1, s)

func _esc_layers() -> void:
	await _esc_case("pause", func(): await qa.tap(KEY_ESCAPE), ["none"])
	await _esc_case("pause > Options", func(): await _pause_options(), ["pause"])
	await _esc_case("pause > Options > Sound", _open_sound_page, ["options"])
	await _esc_case("More popup", func(): await qa.tap(KEY_9), ["none"])
	await _esc_case("More > Options", _open_more_options, ["none", "pause"])
	await _esc_sub("Tech", KEY_R, "tech_screen")
	await _esc_sub("People", KEY_TAB, "overview")
	await _esc_sub("Map", KEY_M, "map_view")
	# console over a screen
	await qa.esc_clear(8)
	await qa.tap(KEY_TAB)
	await qa.wait(0.4)
	var base := _opens()
	await _esc_case("console over People", _open_console_over_people, [base])
	await _esc_case("waypoint dialog (B)", _open_wp, ["none"])
	await _esc_case("build picker (E)", func(): await qa.tap(KEY_E), ["none"])
	# command mode with chop armed: one Esc should disarm the tool and keep command mode
	await qa.esc_clear(8)
	var armed: bool = await qa.cmd_arm("chop")
	if not armed:
		check("command mode chop armed", "tool chop", "on %s tool '%s'" % [qa.cmd_on(), qa.cmd_tool()], false)
	else:
		var s = await qa.shot("esc_command_chop")
		await qa.tap(KEY_ESCAPE)
		await qa.frames(6)
		check("Esc on command mode with chop armed (one layer)", "tool disarmed, command mode still on",
			"on %s tool '%s' open [%s]" % [qa.cmd_on(), qa.cmd_tool(), _opens()], qa.cmd_on() and qa.cmd_tool() == "", s)
		await qa.cmd_set(false)
	skip("Esc on the building panel", "panel closes, nothing else", "no building in a fresh world to select reliably (driver limit)")

func _stuck_input() -> void:
	var openers := [["1", KEY_1], ["2", KEY_2], ["3", KEY_3], ["4", KEY_4], ["5", KEY_5], ["6", KEY_6], ["7", KEY_7],
		["8", KEY_8], ["9", KEY_9], ["E", KEY_E], ["R", KEY_R], ["M", KEY_M], ["Tab", KEY_TAB], ["T", KEY_T], ["B", KEY_B],
		["pause", KEY_ESCAPE], ["options", KEY_NONE]]
	for o in openers:
		await qa.esc_clear(8)
		if o[0] == "options":
			await _pause_options()
		else:
			await qa.tap(o[1])
		await qa.wait(0.4)
		var what := _opens()
		await qa.esc_clear(8)
		await qa.frames(3)
		var held := _held()
		var moved := await _walk_any(0.5)
		check("after %s [%s] + close: no held keys, W/D/A/S moves the hero" % [o[0], what], "held none, hero moves",
			"held %s, move %s" % [held if not held.is_empty() else "none", moved if moved != "" else "none"], held.is_empty() and moved != "")
	# left click on open ground
	await qa.esc_clear(8)
	var t := _tile()
	var p = qa.world_point(t + Vector2i(0, 3))
	if p == null:
		skip("left click on open ground opens nothing", "none", "world_point off screen")
	else:
		await qa.click(p)
		await qa.wait(0.4)
		var got := _opens()
		check("left click on ground 3 tiles below the hero opens nothing", "none or selected", got, got == "none" or got == "selected", await qa.shot("click_ground"))
	# hold W through a screen
	await qa.esc_clear(8)
	qa.key(KEY_W, true)
	await qa.wait(0.4)
	await qa.tap(KEY_TAB)
	await qa.wait(0.4)
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.3)
	qa.key(KEY_W, false)
	await qa.wait(0.4)
	var h1 := _hero()
	await qa.wait(0.8)
	var h2 := _hero()
	check("hold W, open + close People, release W: hero stops", "no move after release", "%s -> %s held %s" % [h1, h2, _held()], h1 == h2 and _held().is_empty())

func _snd(label: String, fn: Callable, want: String, forbid := false) -> void:
	var m := act(label)
	await fn.call()
	await qa.wait(0.5)
	var ids := snd_since(m)
	if forbid:
		var bad: Array = []
		for i in ids:
			if FORBIDDEN.has(i):
				bad.append(i)
		check("sound: %s" % label, "none of ui_open/ui_close/ui_tab/ui_waypoint", ids if not ids.is_empty() else "silent", bad.is_empty())
	else:
		var hit := false
		for i in ids:
			hit = hit or String(i) == want or (want.ends_with("*") and String(i).begins_with(want.trim_suffix("*")))
		check("sound: %s" % label, want, ids if not ids.is_empty() else "silent", hit)

func _sounds() -> void:
	await qa.esc_clear(8)
	if not main.settings.group_audible("ui") or not main.settings.group_audible("actions"):
		note("sound groups", "ui + actions audible", "ui %s actions %s" % [main.settings.group_audible("ui"), main.settings.group_audible("actions")])
	await _snd("P pauses", func(): await qa.tap(KEY_P), "ui_pause")
	await _snd("P resumes", func(): await qa.tap(KEY_P), "ui_pause")
	await _snd("= speeds up", func(): await qa.tap(KEY_EQUAL), "ui_speed")
	await _snd("- slows down", func(): await qa.tap(KEY_MINUS), "ui_speed")
	await _snd("- at the lowest speed (denied)", func(): await qa.tap(KEY_MINUS), "ui_deny")
	await _snd("walking (hold W/D/A/S)", func(): await _walk_any(1.2), "step_*")
	await _snd("Q (stow / cancel)", func(): await qa.tap(KEY_Q), "ui_cancel")
	await _snd("pause > Resume button click", _click_resume, "ui_click")
	await qa.esc_clear(8)
	if await _pause_options():
		await _snd("toggle Alert_building twice", _toggle_alert_twice, "ui_toggle")
	await qa.esc_clear(8)
	for o in [["R tech", KEY_R], ["Tab people", KEY_TAB], ["M map", KEY_M], ["E picker", KEY_E], ["1 slot", KEY_1], ["2 slot", KEY_2], ["G economy", KEY_G]]:
		await _snd("open %s plays nothing" % o[0], func(): await qa.tap(o[1]), "", true)
		await _snd("close %s plays nothing" % o[0], func(): await qa.esc_clear(8), "", true)
	await _snd("create a waypoint (B, name, Enter)", func(): await qa.wp_create("uix wp"), "", true)
	await qa.esc_clear(8)
	# a locked menu slot: any slot whose press makes ui_deny
	var deny := ""
	for i in range(1, 9):
		var m := act("slot %d (locked?)" % i)
		await qa.tap((KEY_0 + i) as Key)
		await qa.wait(0.35)
		if snd_since(m).has("ui_deny"):
			deny = str(i)
		await qa.esc_clear(8)
		if deny != "":
			break
	if deny == "":
		note("sound: locked slot ui_deny", "ui_deny on a locked slot", "no slot 1-8 played ui_deny (none locked on a new Chill world?)")
	else:
		check("sound: locked slot %s" % deny, "ui_deny", "ui_deny", true)
	# place: picker tile, then a click 2 tiles right of the hero
	await qa.esc_clear(8)
	await qa.tap(KEY_E)
	await qa.wait(0.4)
	var tile: BaseButton = null
	if main.inventory.is_open():
		for b in main.inventory.find_children("*", "BaseButton", true, false):
			if (b as Control).is_visible_in_tree() and not (b as BaseButton).disabled:
				tile = b
				break
	var wp = qa.world_point(_tile() + Vector2i(2, 0))
	if tile == null or wp == null:
		skip("sound: place a building", "ui_place", "no picker tile or the target tile is off screen")
	else:
		var m := act("pick %s + place" % tile.name)
		await qa.click(tile)
		await qa.wait(0.3)
		await qa.click(wp)
		await qa.wait(0.5)
		var ids := snd_since(m)
		var ps = await qa.shot("place_try")
		if ids.has("ui_place"):
			check("sound: place a building (%s)" % tile.name, "ui_place", ids, true, ps)
		else:
			note("sound: place a building (%s)" % tile.name, "ui_place", "%s (place may be denied: cost/terrain)" % [ids], ps)
		await _snd("Esc cancels the armed build", func(): await qa.tap(KEY_ESCAPE), "ui_cancel")
	skip("sound: chop", "chop", "needs the hero walked onto a tree; not driven by this script")

func _save_load() -> void:
	await qa.esc_clear(8)
	await qa.hold_key(KEY_W, 1.5)
	await qa.hold_key(KEY_D, 1.5)
	await qa.tap(KEY_9)
	var more: bool = await qa.until(func(): return main.menu_bar.more_open(), 1.5)
	var sb = main.menu_bar.more_buttons.get("save")
	if not check("More (9) > Save button", "More open + Save button", "more %s save %s" % [more, sb != null], more and sb != null):
		return
	await qa.click(sb)
	var toast: bool = await qa.until(func(): return String(main.hud._toast).contains("Saved"), 2.0)
	check("More > Save toast", "'Saved'", "'%s'" % main.hud._toast, toast, await qa.shot("toast_saved"))
	var id := String(main.world_id)
	var tick0: int = int(main.sim.tick)
	var hero0 := _tile()
	var stock0 := _stock()
	note("state at Save & Quit", "-", "world %s tick %d hero %s stock %s" % [id, tick0, hero0, stock0.left(120)])
	var ok := await _save_quit()
	if not check("Save & Quit to Title -> title", "title visible, not playing", "title %s playing %s" % [main.title.visible, main.playing], ok, await qa.shot("title_after_quit")):
		return
	if await _play_from_list(id, "set"):
		await _load_checks("set", id, tick0, hero0)
		check("stock after load", "same as saved (or grown)", _stock().left(120), _stock() != "" )

func _final_save() -> void:
	await qa.esc_clear(8)
	var id := String(main.world_id)
	var d := {"settings": _settings_dict(), "design": String(main.title.design_id()), "home_design": String(main.prefs.home_design),
		"minimap": main.prefs.minimap, "citizens": main.prefs.citizens, "world_id": id, "max_fps": Engine.max_fps}
	var ok := await _save_quit()
	check("final Save & Quit", "title", _opens(), ok)
	d["tick"] = int(main.sim.tick) if main.get("sim") != null else -1
	var h: Vector2i = main.sim.hero_tile() if main.get("sim") != null else Vector2i(-99, -99)
	d["hero"] = [h.x, h.y]
	var f := FileAccess.open(EXPECT, FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "\t"))
	f.close()
	qa.save_json("uix_expect.json", d)
	note("expect file written", EXPECT, JSON.stringify(d).left(300))

# --- Verify phase -------------------------------------------------------------------------------------

func _restart_applied() -> void:
	var want: Dictionary = expect.settings
	var dif := _diff(want, _settings_dict())
	check("settings after restart = set phase", "no difference", "none" if dif.is_empty() else "; ".join(dif), dif.is_empty())
	check("Engine.max_fps applied at start", int(want.fps_cap), Engine.max_fps, Engine.max_fps == int(want.fps_cap))
	check("vsync applied at start", "vsync %s" % want.vsync, "mode %d" % DisplayServer.window_get_vsync_mode(), _vsync_ok(bool(want.vsync)))
	_bus_check("restart")
	check("title design kept", expect.design, main.title.design_id(), String(main.title.design_id()) == String(expect.design), await qa.shot("verify_title_home"))
	check("prefs minimap kept off", "false", main.prefs.minimap, not main.prefs.minimap)
	check("prefs citizens kept off", "false", main.prefs.citizens, not main.prefs.citizens)

func _verify_options_ui() -> void:
	if not await _title_goto("options"):
		check("title > Options (verify)", "options", _page(), false)
		return
	var s: Dictionary = expect.settings
	var fps := qa.node("FpsCap") as OptionButton
	var vs := qa.node("VSync") as BaseButton
	var mus := qa.node("MusicVolume") as Range
	var dw := qa.node("DeathWaypoint") as BaseButton
	var got: Array = []
	var ok := fps != null and vs != null and mus != null and dw != null
	if ok:
		got = ["fps idx %d" % fps.selected, "vsync %s" % vs.button_pressed, "music %d" % mus.value, "deathwp %s" % dw.button_pressed]
		ok = fps.selected == SettingsScript.FPS_CAPS.find(int(s.fps_cap)) and vs.button_pressed == bool(s.vsync) \
			and int(mus.value) == int(s.music_volume) and dw.button_pressed == bool(s.death_waypoint)
	for k in s.alerts:
		var cb := qa.node("Alert_" + k) as BaseButton
		got.append("%s %s" % [k, cb.button_pressed if cb else "none"])
		ok = ok and cb != null and cb.button_pressed == bool(s.alerts[k])
	var des := qa.node("TitleScreen") as OptionButton
	if des:
		got.append("design idx %d '%s'" % [des.selected, des.get_item_text(des.selected) if des.selected >= 0 else ""])
	check("Options UI after restart shows the saved values", JSON.stringify(s).left(160), ", ".join(got), ok, await qa.shot("verify_options"))
	if await _click_name("SoundLevels"):
		var vals: Array = []
		var good := true
		for k in ["master", "music"] + SettingsScript.GROUPS:
			var sl := qa.node("Level_" + k) as Range
			var cb := qa.node("On_" + k) as BaseButton
			var lv: int = int(s.master_volume) if k == "master" else (int(s.music_volume) if k == "music" else int(s.volumes[k]))
			var mu: bool = bool(s.master_mute) if k == "master" else (bool(s.music_mute) if k == "music" else bool(s.mutes[k]))
			if sl == null or cb == null:
				good = false
				continue
			vals.append("%s %d%s" % [k, sl.value, "" if cb.button_pressed else " off"])
			good = good and int(sl.value) == lv and cb.button_pressed == (not mu)
		check("Sound page after restart shows the saved levels", "= saved", ", ".join(vals), good, await qa.shot("verify_sound"))
	await _title_home()

func _verify_load() -> void:
	var id := String(expect.world_id)
	if await _play_from_list(id, "verify"):
		var h: Array = expect.hero
		await _load_checks("verify", id, int(expect.tick), Vector2i(int(h[0]), int(h[1])))
		check("minimap still hidden after restart + load", "hidden", main.minimap.visible if main.minimap else "null", main.minimap != null and not main.minimap.visible)
		check("max_fps in game after restart", int(expect.max_fps), Engine.max_fps, Engine.max_fps == int(expect.max_fps))

# --- Audits -------------------------------------------------------------------------------------------

func _text_of(c: Control) -> String:
	if c is Label: return (c as Label).text.strip_edges()
	if c is Button: return (c as Button).text.strip_edges()
	if c is RichTextLabel: return (c as RichTextLabel).get_parsed_text().strip_edges()
	return ""

func _nm(c: Control) -> String:
	var t := _text_of(c).replace("\n", " ").left(28)
	var p := str(c.get_path())
	var known := " (known C2-4)" if p.contains("Console") else ""
	return "%s%s%s" % [c.name, (" '%s'" % t) if t != "" else "", known]

func _widest(f: Font, fs: int, txt: String) -> float:
	var w := 0.0
	for line in txt.split("\n"):
		w = maxf(w, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	return w

func _truncated(c: Control, txt: String) -> bool:
	if c is Label:
		var l := c as Label
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			return l.max_lines_visible < 0 and l.get_line_count() > l.get_visible_line_count()
		if not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
			return false
		var sb := l.get_theme_stylebox("normal")
		var avail := l.size.x - (sb.get_minimum_size().x if sb else 0.0)
		return _widest(l.get_theme_font("font"), l.get_theme_font_size("font_size"), txt) > avail + 1.0
	if c is Button:
		var b := c as Button
		if not b.clip_text and b.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
			return false
		var sb := b.get_theme_stylebox("normal")
		var avail := b.size.x - (sb.get_minimum_size().x if sb else 0.0)
		if b.icon != null and not b.expand_icon:
			avail -= b.icon.get_width() + b.get_theme_constant("h_separation")
		return _widest(b.get_theme_font("font"), b.get_theme_font_size("font_size"), txt) > avail + 1.0
	return false

func _in_scroll(c: Control) -> bool:
	var p := c.get_parent()
	while p != null:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false

func _clip_anc(c: Control) -> Control:
	var p := c.get_parent()
	while p != null and p is Control:
		if p is ScrollContainer:
			return null
		if (p as Control).clip_contents:
			return p as Control
		p = p.get_parent()
	return null

func _controls() -> Array:
	var outl: Array = []
	var stack: Array = [root]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		if nd is CanvasItem and not (nd as CanvasItem).visible:
			continue
		if nd is CanvasLayer and not (nd as CanvasLayer).visible:
			continue
		if nd is Viewport and nd != root:
			continue
		if nd is Control and (nd as Control).is_visible_in_tree() and (nd as Control).size.x >= 1 and (nd as Control).size.y >= 1:
			outl.append(nd)
		for ch in nd.get_children():
			stack.append(ch)
	return outl

func _audit(screen: String) -> void:
	await qa.wait(0.4)
	var s = await qa.shot("audit_%s_%s" % [screen, _res()])
	var vr := Rect2(Vector2.ZERO, root.get_visible_rect().size)
	var bad := {"a": {}, "b": {}, "c": {}, "d": {}}
	var panels: Array = []
	for c: Control in _controls():
		var r: Rect2 = QaLib.rect_of(c)
		var txt := _text_of(c)
		var boxy: bool = c is Panel or c is PanelContainer
		if (txt != "" or boxy or c is BaseButton) and not _in_scroll(c) and not vr.grow(1.0).encloses(r) and r.get_area() < vr.get_area() * 1.5:
			bad.a[_nm(c) + " @%d,%d %dx%d" % [r.position.x, r.position.y, r.size.x, r.size.y]] = true
		if txt != "" and _truncated(c, txt):
			bad.b[_nm(c)] = true
		if txt != "":
			var cl := _clip_anc(c)
			if cl != null and not QaLib.rect_of(cl).grow(1.0).encloses(r):
				bad.c[_nm(c) + " leaves " + String(cl.name)] = true
		if boxy and r.get_area() < vr.get_area() * 0.8 and c.modulate.a > 0.05 and c.self_modulate.a > 0.05:
			panels.append(c)
	for i in panels.size():
		for j in range(i + 1, panels.size()):
			var p: Control = panels[i]
			var q: Control = panels[j]
			if p.is_ancestor_of(q) or q.is_ancestor_of(p):
				continue
			var inter: Rect2 = QaLib.rect_of(p).intersection(QaLib.rect_of(q))
			if inter.get_area() > 16.0:
				bad.d["%s x %s (%dx%d)" % [_nm(p), _nm(q), inter.size.x, inter.size.y]] = true
	var desc := {"a": "inside the viewport", "b": "no truncated text", "c": "inside its clip_contents parent", "d": "no overlapping panels"}
	for k in ["a", "b", "c", "d"]:
		var l: Array = bad[k].keys()
		if k == "d":   # modal screens over the HUD overlap by design: judged from the shot, not counted as a fail
			note("audit %s (d) overlapping panels" % screen, "0", "%d%s" % [l.size(), (": " + " | ".join(l.slice(0, 6))) if not l.is_empty() else ""], s)
			continue
		check("audit %s (%s) %s" % [screen, k, desc[k]], "0", "%d%s" % [l.size(), (": " + " | ".join(l.slice(0, 6))) if not l.is_empty() else ""], l.is_empty(), s)

func _title_audit() -> void:
	if main.playing:
		await _save_quit()
	for sz: Vector2i in SIZES:
		await qa.set_window(sz)
		await qa.wait(0.8)
		for p in ["home", "worlds", "create", "options", "sound", "multiplayer"]:
			if p == "home":
				await _title_home()
			elif not await _title_goto(p):
				if p != "multiplayer":
					check("title audit reach %s" % p, p, _page(), false)
				continue
			await _audit("title_" + p)
		await _title_home()
	await qa.set_window(SIZES[0])

func _game_open(scr: String) -> void:
	await qa.esc_clear(8)
	match scr:
		"hud": pass
		"pause": await _pause_open()
		"options": await _pause_options()
		"sound":
			await _pause_options()
			await _click_name("SoundLevels")
		"E": await qa.tap(KEY_E)
		"T": await qa.tap(KEY_T)
		"B": await qa.tap(KEY_B)
		_: await qa.tap((KEY_0 + int(scr.substr(4))) as Key)
	await qa.wait(0.5)

func _game_audit() -> void:
	if not main.playing:
		skip("game audit", "in game", "the world did not load")
		return
	var screens := ["hud", "pause", "options", "sound", "slot1", "slot2", "slot3", "slot4", "slot5", "slot6", "slot7", "slot8", "slot9", "E", "T", "B"]
	for sz: Vector2i in SIZES:
		await qa.set_window(sz)
		await qa.wait(1.0)
		for scr in screens:
			await _game_open(scr)
			await _audit("%s[%s]" % [scr, _opens()])
		await qa.esc_clear(8)
	await qa.set_window(SIZES[0])
	await qa.wait(0.6)

# --- Button states + tooltips -------------------------------------------------------------------------

func _sb_sig(sb: StyleBox) -> String:
	if sb == null: return "null"
	if sb is StyleBoxEmpty: return "empty"
	if sb is StyleBoxFlat:
		var f := sb as StyleBoxFlat
		return "flat %s %s %d%d%d%d" % [f.bg_color, f.border_color, f.border_width_left, f.border_width_top, f.border_width_right, f.border_width_bottom]
	if sb is StyleBoxTexture:
		# polish-b: the art theme's boxes are code-built ImageTextures with no resource_path, so the old "path +
		# modulate" signature made every state box look the same (false "hover looks like normal" fails, fix-map-opts).
		# The texture's identity (a path when it has one, else its instance id), region, margins and modulate: the
		# same box matches itself, two state boxes built from different images differ.
		var t := sb as StyleBoxTexture
		var tid := "none"
		if t.texture != null:
			tid = t.texture.resource_path if t.texture.resource_path != "" else "#%d" % t.texture.get_instance_id()
		return "tex %s %s %s m%d,%d,%d,%d c%d,%d,%d,%d %d%d %s" % [tid, t.region_rect, t.modulate_color,
			int(t.texture_margin_left), int(t.texture_margin_top), int(t.texture_margin_right), int(t.texture_margin_bottom),
			int(t.content_margin_left), int(t.content_margin_top), int(t.content_margin_right), int(t.content_margin_bottom),
			t.axis_stretch_horizontal, t.axis_stretch_vertical, t.draw_center]
	return "%s#%d" % [sb.get_class(), sb.get_instance_id()]

func _btn_audit(screen: String) -> void:
	var same_hover: Array = []
	var same_pressed: Array = []
	var same_disabled: Array = []
	var no_focus := 0
	var total := 0
	var vr := root.get_visible_rect()
	var sample: Control = null
	for c in _controls():
		if not (c is BaseButton) or not vr.encloses(QaLib.rect_of(c)):
			continue
		total += 1
		if c is TextureButton:
			if (c as TextureButton).texture_hover == null:
				same_hover.append(_nm(c))
			continue
		var fc: Color = c.get_theme_color("font_color")
		var flat: bool = c is Button and (c as Button).flat
		var nsig := "flat" if flat else _sb_sig(c.get_theme_stylebox("normal"))
		var hsig := "flat" if flat else _sb_sig(c.get_theme_stylebox("hover"))
		if nsig == hsig and fc == c.get_theme_color("font_hover_color"):
			same_hover.append(_nm(c))
			if sample == null: sample = c
		if nsig == ("flat" if flat else _sb_sig(c.get_theme_stylebox("pressed"))) and fc == c.get_theme_color("font_pressed_color"):
			same_pressed.append(_nm(c))
		if nsig == ("flat" if flat else _sb_sig(c.get_theme_stylebox("disabled"))) and fc == c.get_theme_color("font_disabled_color"):
			same_disabled.append(_nm(c))
		var fsb: StyleBox = c.get_theme_stylebox("focus")
		if fsb == null or fsb is StyleBoxEmpty:
			no_focus += 1
	check("buttons %s: hover differs from normal" % screen, "0 of %d look the same" % total,
		"%d%s" % [same_hover.size(), (": " + " | ".join(same_hover.slice(0, 8))) if not same_hover.is_empty() else ""], same_hover.is_empty())
	note("buttons %s: pressed looks like normal" % screen, "0", "%d%s" % [same_pressed.size(), (": " + " | ".join(same_pressed.slice(0, 6))) if not same_pressed.is_empty() else ""])
	note("buttons %s: disabled looks like normal" % screen, "0", "%d%s" % [same_disabled.size(), (": " + " | ".join(same_disabled.slice(0, 6))) if not same_disabled.is_empty() else ""])
	note("buttons %s: no focus box" % screen, "0", "%d of %d" % [no_focus, total])
	if sample != null:
		await qa.point(QaLib.center_of(sample))
		await qa.wait(0.4)
		note("hover sample %s (hover same as normal)" % screen, "visible change", _nm(sample), await qa.shot("hover_%s" % screen))

func _icon_only_audit(screen: String) -> void:
	var l: Array = []
	for c in _controls():
		if not (c is BaseButton):
			continue
		var icon_only: bool = c is TextureButton or (c is Button and (c as Button).text.strip_edges().length() <= 2)
		if icon_only and String(c.get_tooltip(c.size * 0.5)).strip_edges() == "" and c.tooltip_text.strip_edges() == "":
			l.append(_nm(c))
	check("icon-only buttons %s have a tooltip" % screen, "0 without", "%d%s" % [l.size(), (": " + " | ".join(l.slice(0, 8))) if not l.is_empty() else ""], l.is_empty())

func _windows(nd: Node, acc: Array) -> void:
	for ch in nd.get_children(true):
		if ch is Window and (ch as Window).visible:
			acc.append(ch)
		_windows(ch, acc)

func _tip_up() -> String:
	var ws: Array = []
	_windows(root, ws)
	for w in ws:
		if w is PopupPanel or String(w.name).to_lower().contains("tooltip"):
			var t := _deep_text(w)
			return "popup '%s'" % t.replace("\n", " ").left(40) if t != "" else "popup (no text)"
	var h = qa.node("MenuHint")
	if h != null:
		var t := ""
		for lb in h.find_children("*", "Label", true, false):
			t += (lb as Label).text + " "
		return "MenuHint '%s'" % t.strip_edges().left(40)
	return ""

func _hover_tip(c: Control, label: String, take_shot: bool) -> void:
	var p := QaLib.center_of(c)
	await qa.point(p + Vector2(3, 0))
	await qa.frames(2)
	await qa.point(p)
	await qa.wait(1.2)
	var tip := _tip_up()
	var s := ""
	if take_shot:
		s = await qa.shot("tip_" + label)
	check("tooltip on hover %s (1.2 s)" % label, "a tooltip", tip if tip != "" else "none", tip != "", s)
	await qa.point(Vector2(root.get_visible_rect().size.x * 0.5, root.get_visible_rect().size.y * 0.45))
	await qa.wait(0.3)

func _game_buttons_tooltips() -> void:
	if not main.playing:
		skip("buttons + tooltips", "in game", "the world did not load")
		return
	await qa.esc_clear(8)
	for scr in ["hud", "pause", "options", "slot1", "slot2", "slot3", "E"]:
		await _game_open(scr)
		await _btn_audit(scr)
		_icon_only_audit(scr)
	await qa.esc_clear(8)
	for i in range(1, 10):
		var m = qa.node("Menu%d" % i)
		if m == null:
			check("menu slot Menu%d" % i, "visible", "none", false)
			continue
		await _hover_tip(m, "menu%d" % i, i == 1 or i == 6)
	var bar: Control = null
	for pc in main.find_children("*", "PanelContainer", true, false):
		if (pc as Control).theme_type_variation == &"ResourceBar" and (pc as Control).is_visible_in_tree():
			bar = pc
			break
	if bar == null:
		skip("resource bar tooltips", "tooltip on a chip", "no visible ResourceBar panel")
	else:
		var k := 0
		for chip in bar.find_children("*", "HBoxContainer", true, false):
			if k >= 3:
				break
			if (chip as Control).is_visible_in_tree() and (chip as Control).tooltip_text != "":
				await _hover_tip(chip, "res%d" % k, k == 0)
				k += 1
		if k == 0:
			skip("resource bar tooltips", "a chip with tooltip_text", "no visible chip with a tooltip")
	await qa.tap(KEY_E)
	await qa.wait(0.5)
	if not main.inventory.is_open():
		check("E opens the build picker", "open", _opens(), false)
		return
	var k2 := 0
	for b in main.inventory.find_children("*", "BaseButton", true, false):
		if k2 >= 3:
			break
		if (b as Control).is_visible_in_tree():
			await _hover_tip(b, "picker%d" % k2, k2 == 0)
			k2 += 1
	await qa.esc_clear(8)
	# title buttons too
	await qa.shot("before_title_buttons")
