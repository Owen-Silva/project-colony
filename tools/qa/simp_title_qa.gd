extends SceneTree
## Lane v021-simp-title click-through QA: the Display setting (Windowed / Borderless fullscreen / Fullscreen) from the
## title's Options and the in-game Options, F11 and Alt+Enter both ways, the saved settings.cfg, and the one-button
## Create New World page (Name + Create; "More options" folded) creating a Survival + Chill world with the defaults.
## Presses the REAL controls (buttons clicked, the real OptionButton selected, real key events), never internal setters.
##   xvfb-run ... godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/simp_title_qa.gd \
##       -- --window-mode-test --out=shots
## --window-mode-test is the opt-in that lets this harness change the window mode (Settings.WINDOW_OPT_IN); without
## it no harness or test run touches the window mode. Prints SIMPTITLE PASS / FAIL lines and "SIMPTITLE GATE OK".

const QA = preload("res://tools/qa/qa_lib.gd")
const Settings = preload("res://ui/settings.gd")
const Defs = preload("res://sim/defs.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				return
			count += 1
			print("SIMPTITLE error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var qa
var out := "shots"
var fails := 0
var passes := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
		print("SIMPTITLE PASS %s %s" % [what, detail])
	else:
		fails += 1
		print("SIMPTITLE FAIL %s %s" % [what, detail])
	return ok

func _win() -> String:
	return "mode %d size %s pos %s screen %s borderless %s root %s" % [DisplayServer.window_get_mode(),
		DisplayServer.window_get_size(), DisplayServer.window_get_position(), DisplayServer.screen_get_size(),
		DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS), root.size]

func _cfg_mode() -> String:
	var c := ConfigFile.new()
	if c.load("user://settings.cfg") != OK:
		return "<no settings.cfg>"
	return String(c.get_value("display", "window_mode", "<unset>"))

## Waits for the window to reach `m` (a settings name); fullscreen kinds must also fill the screen.
func _wait_mode(m: String) -> bool:
	return await qa.until(func(): return _mode_ok(m), 4.0)

func _mode_ok(m: String) -> bool:
	if DisplayServer.window_get_mode() != Settings.mode_constant(m):
		return false
	var sz := DisplayServer.window_get_size()
	if m == "windowed":
		return sz.x >= Settings.WINDOWED_MIN.x and sz.y >= Settings.WINDOWED_MIN.y
	return sz == DisplayServer.screen_get_size() and root.size == DisplayServer.screen_get_size()

func _assert_mode(tag: String, m: String) -> void:
	var ok: bool = await _wait_mode(m)
	await qa.frames(4)
	check("%s window is %s" % [tag, m], ok, _win())
	check("%s settings.cfg saved %s" % [tag, m], _cfg_mode() == m, "cfg '%s' settings '%s'" % [_cfg_mode(), main.settings.window_mode])
	if m == "windowed":
		var deco: bool = not DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)
		var sz := DisplayServer.window_get_size()
		check("%s windowed is decorated, not tiny" % tag, deco and sz.x >= 800 and sz.y >= 450, _win())

func _pick(o: OptionButton, m: String) -> void:
	var i := Settings.WINDOW_MODES.find(m)
	await qa.click(o)            # the real control, opened like a player would
	await qa.frames(3)
	var pop := o.get_popup()
	if pop != null and pop.visible:
		pop.hide()
	o.select(i)
	o.item_selected.emit(i)
	await qa.frames(3)

func _key(k: Key, alt := false) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.alt_pressed = alt
		e.pressed = down
		Input.parse_input_event(e)
		await qa.frames(2)

## A "Loading world..." cover is up: the landing one (chunks.cover, up until the land is baked, at most
## LandingCover.cap_ms) or game/prewarm.gd's. While prewarm's is up its _input eats every key press (F11 and Esc
## too), so a key pressed then is lost; on a slow runner the cover outlasted frames(10) (lane v034-join j14).
func _covered() -> bool:
	if main.chunks != null and is_instance_valid(main.chunks.cover) and not main.chunks.cover.is_queued_for_deletion():
		return true
	for n in main.get_children():
		if n.get_script() != null and n.get_script().resource_path == "res://game/prewarm.gd" \
				and not n.is_queued_for_deletion() and is_instance_valid(n.cover) and not n._over:
			return true
	return false

func _in_view(c: Control) -> bool:
	var r := c.get_global_rect()
	return Rect2(Vector2.ZERO, Vector2(root.size)).encloses(r.grow(-1))

func _run() -> void:
	await qa.frames(10)
	# --- the boot check itself (pure): every harness shape stays off, only a real launch applies the mode ---
	check("boot: shot harness args -> no mode change", not Settings.boot_window_mode_for("x11",
		["--path", ".", "--rendering-driver", "opengl3", "--resolution", "1280x720", "-s", "tools/qa/goal_shots.gd"],
		["--no-title", "--seed=11", "--out=shots"]))
	check("boot: -s script without user args -> no change", not Settings.boot_window_mode_for("x11",
		["-s", "tools/run_tests.gd"], []))
	check("boot: --no-title dev run -> no change", not Settings.boot_window_mode_for("windows", ["--no-title"], []))
	check("boot: headless -> no change", not Settings.boot_window_mode_for("headless", [], []))
	check("boot: plain launch -> applies", Settings.boot_window_mode_for("windows", [], []))
	check("boot: editor run -> applies", Settings.boot_window_mode_for("windows",
		["--path", "C:/x", "--remote-debug", "tcp://127.0.0.1:6007", "--editor-pid", "42"], []))
	check("boot: opt-in flag -> applies", Settings.boot_window_mode_for("x11", ["-s", "x.gd"], [Settings.WINDOW_OPT_IN]))
	# --- boot: the default (no settings.cfg yet on a fresh runner) is Borderless fullscreen ---
	var t_ok: bool = await qa.until(func(): return main.title != null and main.title.visible, 15.0)
	check("title shows", t_ok)
	check("boot default mode is borderless", String(main.settings.window_mode) == Settings.WINDOW_MODE_DEFAULT,
		"settings '%s'" % main.settings.window_mode)
	var b_ok: bool = await _wait_mode("borderless")
	check("boot applied Borderless fullscreen (fills the screen)", b_ok, _win())
	await qa.frames(6)
	await qa.shot("simp_01_title_borderless")
	# --- title > Options > Display ---
	var ob: Button = qa.button("Options")
	if not check("title Options button", ob != null):
		_end()
		return
	await qa.click(ob)
	var opt_ok: bool = await qa.until(func(): return main.title.current_page() == "options", 3.0)
	check("title Options page opens", opt_ok, main.title.current_page())
	var disp := qa.node("Display") as OptionButton
	if not check("Display picker shown on title Options", disp != null and disp.is_visible_in_tree()):
		_end()
		return
	check("Display shows Borderless fullscreen", disp.get_item_text(disp.selected) == "Borderless fullscreen",
		disp.get_item_text(disp.selected))
	await qa.shot("simp_02_title_options_borderless")
	await _pick(disp, "windowed")
	await _assert_mode("title Options Windowed:", "windowed")
	check("windowed back at 1280x720", DisplayServer.window_get_size() == Settings.WINDOWED_SIZE, _win())
	var panel: Control = disp.get_parent()
	while panel != null and not (panel is PanelContainer):
		panel = panel.get_parent()
	if panel != null:
		check("title Options panel fits the 1280x720 window", _in_view(panel), "rect %s view %s" % [panel.get_global_rect(), root.size])
	await qa.shot("simp_03_title_options_windowed")
	await _pick(disp, "fullscreen")
	await _assert_mode("title Options Fullscreen:", "fullscreen")
	await qa.shot("simp_04_title_options_fullscreen")
	await _pick(disp, "borderless")
	await _assert_mode("title Options Borderless:", "borderless")
	# --- F11 / Alt+Enter on the title ---
	await _key(KEY_F11)
	await _assert_mode("title F11 #1:", "windowed")
	check("Display picker follows F11", disp.get_item_text(disp.selected) == "Windowed", disp.get_item_text(disp.selected))
	await _key(KEY_F11)
	await _assert_mode("title F11 #2 (back to last fullscreen):", "borderless")
	await _pick(disp, "fullscreen")
	await _assert_mode("title Options Fullscreen again:", "fullscreen")
	await _key(KEY_ENTER, true)
	await _assert_mode("title Alt+Enter #1:", "windowed")
	await _key(KEY_ENTER, true)
	await _assert_mode("title Alt+Enter #2 (back to exclusive):", "fullscreen")
	await _pick(disp, "windowed")
	await _assert_mode("title back to Windowed:", "windowed")
	# leave Options (Esc = the title's back)
	await qa.tap(KEY_ESCAPE)
	await qa.until(func(): return main.title.current_page() == "home", 3.0)
	check("Esc leaves Options to home", main.title.current_page() == "home", main.title.current_page())
	# --- Create New World: Name + Create, More options folded ---
	var sp: Button = qa.button("Singleplayer")
	if not check("Singleplayer button", sp != null):
		_end()
		return
	await qa.click(sp)
	await qa.until(func(): return main.title.current_page() == "worlds", 4.0)
	var cnw := qa.node("CreateNewWorld") as Control
	if cnw == null:
		cnw = qa.button("Create New World")
	if not check("Create New World button", cnw != null, main.title.current_page()):
		_end()
		return
	await qa.click(cnw)
	var c_ok: bool = await qa.until(func(): return main.title.current_page() == "create", 4.0)
	check("create page opens", c_ok, main.title.current_page())
	await qa.frames(4)
	var wn := qa.node("WorldName") as LineEdit
	var summary := qa.node("CreateSummary") as Label
	var create := qa.node("Create") as Button
	var more := qa.node("MoreOptions") as Button
	check("form shows Name + Create + More options", wn != null and create != null and more != null)
	check("summary reads 'Survival, Chill'", summary != null and summary.text == "Survival, Chill",
		summary.text if summary != null else "<none>")
	check("More options folded by default", qa.node("MoreOptionsBox") == null and qa.node("Seed") == null
		and qa.node("Diff_Chill") == null and qa.node("Citizens") == null)
	check("no seed echo / note line", qa.node("CreateNote") == null)
	check("Create in view (1280x720)", create != null and _in_view(create))
	await qa.shot("simp_05_create_default")
	if more == null:
		_end()
		return
	await qa.click(more)
	await qa.frames(4)
	var seed_edit := qa.node("Seed") as LineEdit
	var chill := qa.node("Diff_Chill") as Button
	check("More options opens: world type, seed, wage jobs, citizens, difficulty",
		qa.node("MoreOptionsBox") != null and seed_edit != null and chill != null and qa.node("Citizens") != null
		and qa.node("Jobs") != null and qa.node("Type_Survival") != null,
		"seed %s chill %s citizens %s jobs %s type %s" % [seed_edit != null, chill != null, qa.node("Citizens") != null,
			qa.node("Jobs") != null, qa.node("Type_Survival") != null])
	check("one sentence under citizens + jobs", qa.node("CitizensNote") != null and qa.node("JobsNote") != null)
	check("defaults: Chill pressed, seed empty", chill != null and chill.button_pressed and seed_edit != null and seed_edit.text == "")
	check("More options button says Hide options", more.text == "Hide options", more.text)
	# v024-simp (item 15): no row of the list half cut at the box's bottom edge (Difficulty was, at 1280x720)
	var box := qa.node("MoreOptionsBox") as Control
	var cut: Array = []
	if box != null and box.get_child_count() > 0:
		var bottom := box.get_global_rect().end.y
		for ch in box.get_child(0).get_children():
			var cc := ch as Control
			if cc == null or not cc.visible or cc.size.y <= 0.0:
				continue
			var r := cc.get_global_rect()
			if r.position.y < bottom - 0.5 and r.end.y > bottom + 0.5:
				cut.append("%s %s" % [cc.name, r])
	check("no More options row cut at the bottom", box != null and cut.is_empty(),
		"box %s; cut: %s" % [box.get_global_rect() if box != null else "missing", ", ".join(cut) if not cut.is_empty() else "none"])
	await qa.shot("simp_06_create_more_options")
	var ts := qa.node("Type_Sandbox") as Button
	if ts != null:
		await qa.click(ts)
		await qa.frames(4)
		check("Sandbox shows Instant build", qa.node("InstantBuild") != null)
		check("summary follows Sandbox", summary != null and summary.text.begins_with("Sandbox"), summary.text if summary else "")
		await qa.shot("simp_07_create_sandbox")
		var tsv := qa.node("Type_Survival") as Button
		if tsv != null:
			await qa.click(tsv)
			await qa.frames(4)
	check("summary back to 'Survival, Chill'", summary != null and summary.text == "Survival, Chill", summary.text if summary else "")
	await qa.click(more)
	await qa.frames(4)
	check("More options folds again", qa.node("MoreOptionsBox") == null and more.text == "More options", more.text)
	if wn != null and wn.text.strip_edges() == "":
		await qa.fill(wn, "Simp Title QA")
	print("SIMPTITLE world name '%s'" % (wn.text if wn != null else ""))
	# --- Create with the defaults: a Survival + Chill world ---
	await qa.click(create)
	var g_ok: bool = await qa.until(func(): return not main.title.visible and main.sim != null, 20.0)
	if not check("Create starts a game", g_ok, "title %s" % main.title.visible):
		_end()
		return
	await qa.frames(10)
	var t_cov := Time.get_ticks_msec()
	var uncovered: bool = await qa.until(func(): return not _covered(), 45.0)
	await qa.frames(4)
	check("loading cover gone before any key", uncovered, "after %d ms" % (Time.get_ticks_msec() - t_cov))
	var col = main.my_colony()
	var meta: Dictionary = main.world_store.world_meta(main.world_id) if main.world_id != "" else {}
	check("new world is Chill", int(main.sim.difficulty) == Defs.Difficulty.CHILL, "difficulty %d" % main.sim.difficulty)
	check("new world is Survival (no sandbox, no developed city)", col != null and not col.sandbox
		and String(meta.get("world_type", "survival")) == "survival" and String(meta.get("dev_start", "")) != "city", str(meta))
	check("self-running citizens on (today's default)", col != null and col.cit != null)
	print("SIMPTITLE world meta %s" % str(meta))
	await qa.shot("simp_08_new_world")
	# the Landing laws card (new citizens world): Esc keeps the defaults
	if main.landing_laws != null and main.landing_laws.is_open():
		await qa.tap(KEY_ESCAPE)
		check("Esc closes the Landing laws card", await qa.until(func(): return not main.landing_laws.is_open(), 3.0))
	check("still windowed in game", DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED, _win())
	# --- in-game: Esc > Options > Display, F11 / Alt+Enter ---
	await _key(KEY_F11)
	await _assert_mode("game F11 #1:", "windowed" if main.settings.last_full == "" else String(main.settings.last_full))
	await qa.shot("simp_09_game_f11_full")
	await _key(KEY_F11)
	await _assert_mode("game F11 #2:", "windowed")
	for i in 4:                  # Esc closes what is open first (the Controls card on a new world), then pauses
		await qa.tap(KEY_ESCAPE)
		if await qa.until(func(): return main.hud.panel.visible, 1.5):
			print("SIMPTITLE pause menu after %d Esc" % (i + 1))
			break
	var gob: Button = qa.button("Options", main.hud.panel)
	if not check("pause menu Options button", gob != null, "pause %s" % main.hud.panel.visible):
		_end()
		return
	await qa.click(gob)
	var go_ok: bool = await qa.until(func(): return main.hud.options != null and main.hud.options.visible, 3.0)
	check("in-game Options opens", go_ok)
	var gd: OptionButton = main.hud.options.display_option
	check("in-game Display picker visible, shows Windowed", gd != null and gd.is_visible_in_tree()
		and gd.get_item_text(gd.selected) == "Windowed", gd.get_item_text(gd.selected) if gd != null else "<none>")
	check("in-game Options panel fits the window", _in_view(main.hud.options), "rect %s view %s" % [main.hud.options.get_global_rect(), root.size])
	await qa.shot("simp_10_game_options_windowed")
	await _pick(gd, "borderless")
	await _assert_mode("game Options Borderless:", "borderless")
	check("in-game Options panel fits fullscreen", _in_view(main.hud.options), "rect %s view %s" % [main.hud.options.get_global_rect(), root.size])
	await qa.shot("simp_11_game_options_borderless")
	await _pick(gd, "fullscreen")
	await _assert_mode("game Options Fullscreen:", "fullscreen")
	await _key(KEY_F11)
	await _assert_mode("game F11 from Options:", "windowed")
	check("in-game picker follows F11", gd.get_item_text(gd.selected) == "Windowed", gd.get_item_text(gd.selected))
	await _key(KEY_ENTER, true)
	await _assert_mode("game Alt+Enter back:", "fullscreen")
	await _pick(gd, "windowed")
	await _assert_mode("game Options Windowed:", "windowed")
	await qa.shot("simp_12_game_options_windowed_again")
	_end()

func _end() -> void:
	check("no script errors", _errs.count == 0, "%d" % _errs.count)
	print("SIMPTITLE summary: %d pass, %d fail" % [passes, fails])
	if fails == 0:
		print("SIMPTITLE GATE OK")
	else:
		print("SIMPTITLE GATE BAD")
	quit(0 if fails == 0 else 1)
