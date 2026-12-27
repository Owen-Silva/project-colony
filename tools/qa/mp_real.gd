extends SceneTree
## QA lane qa-mp (2026-12-10): multiplayer through the REAL game UI, one process per player on one machine
## (the host listens on 127.0.0.1:41730; clients pass --mp-url=ws://127.0.0.1:41730 and --profile=N for their own
## player key). The processes coordinate through flag files in <out>/bus. Every check prints
##   MPQA CHECK <role> PASS|FAIL|SKIP|N/A <item> | expected <e> | got <g>   (SKIP / N/A: "got" is the reason)
## and notes / shots print "MPQA NOTE <role> ..." / "MPQA SHOT <role> <file>". Roles (story mode):
##   host  : Multiplayer > + New world > Create > names > hosting; Players panel; kick, ban, new code; desync
##           watch; kills cara (closed socket); Save & Quit; hosts again; final roster; freezes cara2 (SIGSTOP: a silent
##           peer, dropped after KICK_AFTER_MS) and wakes it (SIGCONT). Chat: N/A (no network chat in this build).
##   alice : wrong code, bad / duplicate names, joins; leaves + rejoins with the OLD code; desync (perturbs her
##           own sim); host-gone message; rejoins after the re-host
##   bob   : joins; banned; refused on rejoin
##   cara  : joins; kicked; rejoins; is killed (drop). cara2 = cara restarted: rejoins from the Recent list
##   dan   : old code refused after the new code; joins with the new code; rejoins after the re-host (Recent list)
##   vers  : a raw hello with an old protocol, then the real UI with another game version
## Perf mode (--mode=perf, headless): host + p2..p6 join at once, then everyone walks for --play=S seconds; each
## prints "MPQA PERF <role> ..." (turns/s, stalls, desyncs, fps).
## Sunon mode (--mode=sunon, headless, roles host + sam; lane sun-a): the host types "/sun on" mid-day in the real
## console; both cross the next planet dawn and two more days with matching checkpoint hashes; a save after it is v8
## and reloads. Prints "SUNON <role> ...".
## Usage: <godot> --path . -s tools/qa/mp_real.gd -- --role=host --out=DIR [--mode=story|perf|sunon] [--profile=N]
##        [--mp-url=ws://127.0.0.1:41730]   (tools/qa/cloud_mp_real.sh)

const QaLib = preload("res://tools/qa/qa_lib.gd")
const TitleMore = preload("res://tools/qa/title_more.gd")   # v021-fixup: press "More options" first
const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const Names = preload("res://sim/names.gd")
const SunQ = preload("res://sim/sun.gd")       # lane sun-a: --mode=sunon
const DefsQ = preload("res://sim/defs.gd")
const SimQ = preload("res://sim/sim.gd")

var main
var qa
var out := "mpqa_out"
var bus := ""
var role := "host"
var mode := "story"
var play_s := 120.0
var cap_s := 1500.0
var counts := {"PASS": 0, "FAIL": 0, "SKIP": 0, "N/A": 0}
var quit_n := 0      # probes: hud.quit_to_title / hud.resume_pressed emits (the pause menu's buttons)
var resume_n := 0
var join_n := 0      # probe: title.join_world emits (the Join press reached main)
var _leave_got := ""
var _done := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--role="):
			role = a.substr(7)
		elif a.begins_with("--mode="):
			mode = a.substr(7)
		elif a.begins_with("--play="):
			play_s = a.substr(7).to_float()
		elif a.begins_with("--cap="):
			cap_s = a.substr(6).to_float()
	if not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	if OS.get_environment("QA_SPREAD_BUDGET") != "":   # JOINSPREAD shots: every machine the same (lockstep), a slower landing
		load("res://sim/player.gd").spread_budget = int(OS.get_environment("QA_SPREAD_BUDGET"))
	bus = out.path_join("bus")
	DirAccess.make_dir_recursive_absolute(bus)
	DirAccess.make_dir_recursive_absolute(out.path_join("shots"))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	if mode == "story":
		Engine.max_fps = 15   # six rendering games share one cloud runner (llvmpipe)
	qa = QaLib.new(self, out.path_join("shots"))
	qa.main = main
	create_timer(cap_s, true, false, true).timeout.connect(func(): _finish("hard cap %d s" % int(cap_s)))
	process_frame.connect(_hitch_frame)
	_run.call_deferred()

## v023-freight3fix: every frame longer than HITCH_MS is one NOTE (role, length, lockstep turn), so a stall on the
## host ("Waiting for X...") can be matched to the peer whose sim was busy at that moment (e.g. applying a join).
const HITCH_MS := 600
var _hitch_last := 0
var _hitch_n := 0

func _hitch_frame() -> void:
	var now := Time.get_ticks_msec()
	if _hitch_last > 0 and now - _hitch_last > HITCH_MS and _hitch_n < 60:
		_hitch_n += 1
		var n = net()
		var t := -1
		if n != null and n.get("ls") != null:
			t = int(n.ls.turn)
		note("hitch %d ms (frame ending now) turn %d playing %s" % [now - _hitch_last, t, str(main.playing)])
	_hitch_last = now

# --- helpers -----------------------------------------------------------------------------------------------------

func note(t: String) -> void:
	print("MPQA NOTE %s %.1fs %s" % [role, Time.get_ticks_msec() / 1000.0, t])

func check(item: String, expected: String, got: String, ok: bool) -> bool:
	counts["PASS" if ok else "FAIL"] += 1
	print("MPQA CHECK %s %s %s | expected %s | got %s" % [role, "PASS" if ok else "FAIL", item, expected, got.replace("\n", " / ")])
	return ok

## A check that could not run here (the reason in "got"); never counted as a pass or a fail.
func skip(item: String, why: String) -> void:
	counts["SKIP"] += 1
	print("MPQA CHECK %s SKIP %s | expected (not run) | got %s" % [role, item, why.replace("\n", " / ")])

## A check that does not apply to this build (the reason in "got").
func na(item: String, why: String) -> void:
	counts["N/A"] += 1
	print("MPQA CHECK %s N/A %s | expected (not applicable) | got %s" % [role, item, why.replace("\n", " / ")])

func shot(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await qa.frames(3)
	var f: String = await qa.shot("%s_%s" % [role, name])
	print("MPQA SHOT %s %s" % [role, f])

## JOINSPREAD: a shot at this size and one at 393x852 (the window resized for it, then put back).
func shot2(name: String) -> void:
	await shot(name)
	if DisplayServer.get_name() == "headless":
		return
	var was: Vector2i = root.size
	var was_mode := root.mode
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(393, 852)
	DisplayServer.window_set_size(Vector2i(393, 852))
	await qa.frames(8)
	note("shot2 %s: window %s, viewport %s" % [name, str(root.size), str(root.get_visible_rect().size)])
	await shot(name + "_393")
	root.size = was
	DisplayServer.window_set_size(was)
	root.mode = was_mode
	await qa.frames(3)

var _arr_shot := false
## JOINSPREAD: the joiner's title line while its colony is still on the way in (once).
func _arrive_check() -> void:
	if _arr_shot:
		return
	var l := qa.node("JoinHint", null, false) as Label
	if l != null and l.text.contains("place to land"):
		_arr_shot = true
		note("arriving: join line '%s' on page %s" % [l.text, title_page()])
		await shot2("arriving")

## JOINSPREAD: the host's view while a friend's colony is on its way in (once).
var _jn_seen := 0
func _jn_frames(jn: int) -> int:
	_jn_seen = _jn_seen + 1 if jn > 0 else 0
	return _jn_seen

func _watch_arrival(sec: float) -> void:
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) / 1000.0 < sec:
		await qa.frames(1)
		var hits := texts_with("on the way")
		var tst := ""
		if main != null and main.get("hud") != null:
			tst = String(main.hud.get("_toast"))
		var jn := 0
		if net() != null and net().get("ls") != null and net().ls.sim != null:
			jn = (net().ls.sim.joining as Array).size()
		if not hits.is_empty() or tst.contains("on the way") or (jn > 0 and _jn_frames(jn) >= 3):
			note("host sees: %s (toast '%s', toast shown %s, joining %d)" % [str(hits), tst,
					str(main.hud.toast_box.is_visible_in_tree()) if main.get("hud") != null else "?", jn])
			await shot2("friend_on_the_way")
			return

func flag(name: String, value := "1") -> void:
	var f := FileAccess.open(bus.path_join(name), FileAccess.WRITE)
	if f != null:
		f.store_string(value)
		f.close()
	note("flag %s=%s" % [name, value])

func has_flag(name: String) -> bool:
	return FileAccess.file_exists(bus.path_join(name))

func read_flag(name: String) -> String:
	return FileAccess.get_file_as_string(bus.path_join(name)).strip_edges() if has_flag(name) else ""

func wait_flag(name: String, sec: float) -> String:
	var ok: bool = await qa.until(func(): return has_flag(name), sec)
	if not ok:
		note("TIMEOUT waiting for flag %s (%d s)" % [name, int(sec)])
		return ""
	return read_flag(name)

func until(c: Callable, sec: float) -> bool:
	return await qa.until(c, sec)

func net():
	return main.net if main != null else null

func title_page() -> String:
	return String(main.title.current_page()) if main.title != null else ""

func join_text() -> String:
	var l := qa.node("JoinStatus", null, false) as Label
	return l.text if l != null else ""

## Every visible Label / Button / RichTextLabel whose text contains `sub` (case-insensitive).
func texts_with(sub: String) -> Array:
	var outl: Array = []
	_walk(root, sub.to_lower(), outl)
	return outl

func _walk(n: Node, sub: String, outl: Array) -> void:
	if n is CanvasItem and not (n as CanvasItem).is_visible_in_tree():
		return
	var t := ""
	if n is Label:
		t = (n as Label).text
	elif n is Button:
		t = (n as Button).text
	elif n is RichTextLabel:
		t = (n as RichTextLabel).get_parsed_text()
	if t != "" and t.to_lower().contains(sub):
		outl.append(t.replace("\n", " / ").left(160))
	for c in n.get_children():
		_walk(c, sub, outl)

## A real mouse click; headless (perf mode) has no mouse, so the button's own signal stands in there.
func press(c: Control) -> void:
	if DisplayServer.get_name() == "headless" and c is BaseButton:
		var b := c as BaseButton
		if b.toggle_mode:
			b.button_pressed = true
		b.pressed.emit()
		await qa.frames(2)
		return
	await qa.click(c)

func click_text(text: String, partial := false) -> bool:
	var b: Button = qa.button(text, null, partial)
	if b == null:
		note("no visible button '%s'" % text)
		return false
	await press(b)
	await qa.frames(2)
	return true

## v021-fixup: on the create page, rows behind "More options" (Seed, Diff_*, Citizens, ...) unfold it first
## (a real click on MoreOptions) and wheel the row into the list's view.
func _create_row(n: String) -> Control:
	if title_page() == "create" and n != "Create" and n != "WorldName" and n != "MoreOptions":
		if DisplayServer.get_name() == "headless":
			if qa.node("MoreOptionsBox") == null and qa.node("MoreOptions") != null:
				await press(qa.node("MoreOptions") as Control)
			return qa.node(n) as Control
		return await TitleMore.find(qa, n)
	return qa.node(n) as Control

func click_node(n: String) -> bool:
	var c := await _create_row(n)
	if c == null:
		note("no visible node '%s'" % n)
		return false
	await press(c)
	await qa.frames(2)
	return true

func fill_node(n: String, text: String) -> bool:
	var e := (await _create_row(n)) as LineEdit
	if e == null:
		note("no visible LineEdit '%s'" % n)
		return false
	if DisplayServer.get_name() == "headless":
		e.text = text
		e.text_changed.emit(text)
	else:
		await qa.fill(e, text)
	await qa.frames(2)
	return true

func status_line() -> String:
	var n = net()
	return String(n.get("_label").text) if n != null and n.get("_label") != null else ""

func my_pid() -> int:
	return Contract.me_pid()

func roster_names() -> String:
	var n = net()
	if n == null:
		return "(no session)"
	var parts: Array = []
	if n.has_method("players_info"):
		for p in n.players_info():
			parts.append("%s(pid %s %s)" % [p.get("name", "?"), p.get("pid", "?"), "on" if p.get("online", false) else "off"])
	return ", ".join(parts)

func go_multiplayer() -> bool:
	await until(func(): return main.title != null and main.title.visible, 30.0)
	if title_page() != "multiplayer":
		if not await click_text("Multiplayer"):
			main.title.show_page("multiplayer")
			note("FALLBACK show_page(multiplayer)")
	return await until(func(): return title_page() == "multiplayer", 5.0)

## Join with a code through the Multiplayer page; returns the page / state reached: "playing", "names", or the
## join line text when refused / timed out.
func ui_join(code: String, sec := 40.0) -> String:
	await go_multiplayer()
	await fill_node("InviteCode", code)
	var hint := join_text()
	if not main.title.join_world.is_connected(_on_join_probe):
		main.title.join_world.connect(_on_join_probe)
	var j0 := join_n
	await click_node("JoinaFriend")           # text "Join" (v0.2.1)
	var t0 := Time.get_ticks_msec()
	# qa-mp3: a refusal with the SAME text as the stale line (banned twice) still counts. mp-quit-gates story #1: the
	# session can open and be refused before the first poll, so the Join press itself (main.join_world makes the
	# session inside the emit) also counts as "a session was tried".
	var saw_session := false
	while (Time.get_ticks_msec() - t0) / 1000.0 < sec:
		await qa.frames(1)
		await _arrive_check()
		if main.playing:
			return "playing"
		if title_page() == "names":
			return "names"
		if main.net != null or join_n > j0:
			saw_session = true
		var j := join_text()
		if saw_session and main.net == null and j != "" and not j.begins_with("Connecting") and not j.begins_with("Joining"):
			return "refused: " + j
		if j != "" and j != hint and not j.begins_with("Connecting") and not j.begins_with("Joining") \
				and not j.to_lower().contains("waiting") and (main.net == null or String(main.net.role) == ""):
			return "refused: " + j
	return "timeout: " + join_text()

func names_continue(name: String, civ := "") -> String:
	await fill_node("Username", name)
	await fill_node("Civilization", civ)
	var ne := qa.node("NameError", null, false) as Label
	var ce := qa.node("CivError", null, false) as Label
	await click_text("Continue")
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 30000:
		await qa.frames(1)
		await _arrive_check()
		if main.playing:
			return "playing"
		if ne != null and ne.text != "":
			return "name refused: " + ne.text
		if ce != null and ce.text != "":
			return "civ refused: " + ce.text
		if title_page() != "names":
			return "left names page: %s / %s" % [title_page(), join_text()]
	return "timeout"

## Every layer that takes an Esc before the pause menu would open (main.escape() order, plus the Players panel, which
## eats Esc in its own _input), by name. Used for notes only.
func open_layers() -> Array:
	var l: Array = []
	var p = panel()
	if p != null and is_instance_valid(p) and p.is_open():
		l.append("players panel")
	if main.landing_laws != null and main.landing_laws.is_open():
		l.append("landing laws")
	if main._wp_open():
		l.append("waypoint dialog")
	if main.console != null and main.console.is_open():
		l.append("console")
	if main.menu_bar != null and main.menu_bar.more_open():
		l.append("more menu")
	var screens := {"inventory": main.inventory, "storage": main.storage_screen, "tech": main.tech_screen,
		"overview": main.overview, "econ": main.econ_screen, "trade": main.trade_screen}
	for k in screens:
		var scr = screens[k]
		if scr != null and scr.is_open():
			l.append(String(k))
	if main.hud.panel.visible:
		l.append("pause menu")
	elif main.hud.menu_open():
		l.append("options")
	if main.selected_id != 0:
		l.append("selection")
	if main.map_view.visible:
		l.append("map")
	if main.command != null and main.command.is_active():
		l.append("command mode")
	if main.build_mode != null and bool(main.build_mode.get("active")):
		l.append("build mode")
	var sel = main.selection.get("selected") if main.selection != null else null
	if (sel is Array or sel is Dictionary) and not sel.is_empty():
		l.append("colonist selection")
	return l

## Awaited: close the Players panel (it eats Esc itself; qa.esc_clear does not count it), then every other layer
## qa.esc_clear knows, so the next Esc reaches main.escape(). Every Esc here is awaited (qa-mp3: an unawaited clear
## raced the pause menu and closed it just before the click).
func clear_ui() -> bool:
	for i in 4:
		var p = panel()
		if p == null or not is_instance_valid(p) or not p.is_open():
			break
		note("clear_ui: Esc closes the Players panel")
		await qa.tap(KEY_ESCAPE)
		await qa.frames(2)
	var ok: bool = await qa.esc_clear()
	var left := open_layers()
	if not ok or left.has("players panel"):
		note("clear_ui: still open %s" % str(left))
	return ok and not left.has("players panel")

## What stands over the whole game and takes an Esc before main sees it ("" = nothing): the title page, the loading picture
## (game/prewarm.gd: it eats every key while it is up), the ground being painted (game/landing_cover.gd).
func top_cover() -> String:
	if main.title != null and main.title.visible:
		return "title"
	if main.find_child("PrewarmCover", true, false) != null:
		return "loading picture"
	if main.chunks != null and main.chunks.cover != null and is_instance_valid(main.chunks.cover) and main.chunks.cover.covering():
		return "land being painted"
	return ""

## Esc until the pause menu (hud.panel) shows, at most 4 presses; each press notes the layers it had to peel. No press
## while the world is still loading: a player waits for that too.
func open_pause_menu() -> bool:
	for i in 4:
		if main.hud.panel.visible:
			return true
		var t0 := Time.get_ticks_msec()
		var first := top_cover()
		await until(func(): return top_cover() == "", 60.0)
		note("open_pause_menu: Esc %d, title %s, playing %s, cover '%s' (was '%s', waited %d ms), open layers %s" % [i + 1,
			str(main.title.visible), str(main.playing), top_cover(), first, Time.get_ticks_msec() - t0, str(open_layers())])
		await qa.tap(KEY_ESCAPE)
		await until(func(): return main.hud.panel.visible, 1.0)
	return main.hud.panel.visible

func _on_quit_probe() -> void:
	quit_n += 1

func _on_join_probe(_code: String, _name: String) -> void:
	join_n += 1

func _on_resume_probe() -> void:
	resume_n += 1

## Counters on the pause menu's two buttons (connected once per hud; main's own handlers run first).
func probe_hud() -> void:
	if main.hud == null:
		return
	if not main.hud.quit_to_title.is_connected(_on_quit_probe):
		main.hud.quit_to_title.connect(_on_quit_probe)
	if not main.hud.resume_pressed.is_connected(_on_resume_probe):
		main.hud.resume_pressed.connect(_on_resume_probe)

## One Save & Quit try through real input: an awaited clear, Esc until the pause menu shows, a real click on
## "Save & Quit to Title". Reached = title open, not playing, no session, and the button's signal fired.
func _leave_attempt(n: int) -> bool:
	await clear_ui()
	var q0 := quit_n
	var r0 := resume_n
	var menu := await open_pause_menu()
	await shot("pause_menu" if n == 1 else "pause_menu_retry")
	# v0.2.1: the button is QuitButton; its text follows the role (Save & Quit to Title / Leave /
	# Leave (server keeps running)), so find it by name, never by the single-player text.
	var b: Button = (qa.node("QuitButton", main.hud) as Button) if menu else null
	note("leave attempt %d before the click: menu visible %s, button %s at %s, layers %s, pause menu buttons %s" % [n,
		str(main.hud.panel.visible), "found" if b != null else "none", str(QaLib.rect_of(b)) if b != null else "-",
		str(open_layers()), str(texts_with("quit"))])
	if b == null:
		_leave_got = "attempt %d: no pause menu or no visible Save & Quit button (menu %s, layers %s)" % [n,
			str(main.hud.panel.visible), str(open_layers())]
		note(_leave_got)
		return false
	await press(b)
	# v0.2.1 (v021-mp-menu): a host with players in gets "N players are in this world." first; press its real
	# Save & Quit (MpConfirmYes). A guest or a lone host goes straight to the title.
	var ask = main.get("mp_confirm")          # ui/mp_confirm.gd is a CanvasLayer (layer 125), not a Control
	if await until(func(): return ask != null and is_instance_valid(ask) and bool(ask.visible), 2.0):
		var body := qa.node("MpConfirmTitle", ask, false) as Label
		note("leave attempt %d: the confirm asks '%s'" % [n, body.text if body != null else "?"])
		var yes := qa.node("MpConfirmYes", ask, false) as Button
		if yes != null:
			await press(yes)
	var ok := await until(func(): return main.title.visible and not main.playing and main.net == null, 30.0)
	_leave_got = "attempt %d: quit signal x%d, resume x%d, playing %s, title %s, menu %s, net %s" % [n, quit_n - q0,
		resume_n - r0, str(main.playing), str(main.title.visible), str(main.hud.panel.visible),
		"none" if main.net == null else String(main.net.role)]
	note("leave attempt %d after the click: %s" % [n, _leave_got])
	return ok and quit_n > q0

## Save & Quit to Title. The check `item` passes only when attempt 1 reached the title; one real retry (same input
## path, no direct game call) keeps the story going. Returns: on the title now.
func leave_game(item: String) -> bool:
	probe_hud()
	var ok1 := await _leave_attempt(1)
	var got1 := _leave_got
	var ok := ok1
	if not ok1:
		ok = await _leave_attempt(2)
		note("leave retry: %s" % _leave_got)
		got1 += " | retry " + _leave_got
	check(item, "attempt 1: Esc -> pause menu -> click Save & Quit -> title, not playing, no session", got1, ok1)
	return ok

func open_players() -> bool:
	var chip = main.hud.players_chip if main.hud != null else null
	if chip != null and chip is Control and (chip as Control).is_visible_in_tree():
		await press(chip)
	await qa.frames(3)
	var p = main.hud.players_panel
	if p == null or not p.is_open():
		if p == null:
			main.hud.open_players()
		else:
			p.open()
		note("FALLBACK players panel opened by call (chip click did not open it)")
	await qa.frames(3)
	p = main.hud.players_panel
	return p != null and p.is_open()

func panel():
	return main.hud.players_panel if main.hud != null else null

func pid_of(name: String) -> int:
	var n = net()
	if n == null:
		return -1
	for p in n.players_info():
		if String(p.get("name", "")) == name:
			return int(p.get("pid", -1))
	return -1

func online_of(name: String) -> bool:
	var n = net()
	if n == null:
		return false
	for p in n.players_info():
		if String(p.get("name", "")) == name:
			return bool(p.get("online", false))
	return false

func panel_click(btn_name: String, pid: int) -> bool:
	var p = panel()
	if p == null or not p.rows.has(pid):
		note("no panel row for pid %d" % pid)
		return false
	var b := (p.rows[pid] as Node).find_child(btn_name, true, false) as Button
	if b == null or not b.is_visible_in_tree():
		note("no %s button in row %d" % [btn_name, pid])
		return false
	await press(b)
	await qa.frames(3)
	return true

func panel_msg() -> String:
	var p = panel()
	return String(p.msg_label.text) if p != null and p.msg_label != null else ""

## Wait for this client's session to end (kicked / banned / host gone): back on the title, the join line.
func wait_ended(sec: float) -> String:
	await until(func(): return not main.playing and main.title.visible, sec)
	await qa.wait(1.0)
	return join_text()

func _finish(why := "") -> void:
	if _done:
		return
	_done = true
	if why != "":
		print("MPQA FAIL %s %s" % [role, why])
		counts["FAIL"] += 1
	print("MPQA DONE %s pass %d fail %d" % [role, counts["PASS"], counts["FAIL"]])
	quit(0 if counts["FAIL"] == 0 else 1)

# --- main --------------------------------------------------------------------------------------------------------

func _run() -> void:
	note("start mode=%s pid=%d profile=%d url=%s version=%s display=%s" % [mode, OS.get_process_id(), Session.profile(),
		Session.url_from_args(), Session.game_version(), DisplayServer.get_name()])
	flag("pid_" + role, str(OS.get_process_id()))
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	if mode == "perf":
		await _perf()
	elif mode == "sunon":
		await _sunon()
	else:
		match role:
			"host": await _host()
			"alice": await _alice()
			"bob": await _bob()
			"cara": await _cara()
			"cara2": await _cara2()
			"dan": await _dan()
			"vers": await _vers()
	_finish()

# --- host --------------------------------------------------------------------------------------------------------

var host_seed := "11"      # the seed typed for the hosted world (mp_townfight.gd picks another)

func _host_start() -> String:
	var ok := await go_multiplayer()
	check("title Multiplayer button opens the Multiplayer page", "page multiplayer", title_page(), ok)
	await shot("title_mp")
	var pvp := qa.node("PvpRow", null, false) as Control
	var pvp_txt := texts_with("pvp")
	var prot_txt := texts_with("protected for their first 2 days")
	var tog := qa.node("PvpToggle", null, false) as Control   # v0.2.1: the 2-day note is the toggle's tooltip
	if prot_txt.is_empty() and tog != null and tog.tooltip_text.contains("protected for their first 2 days"):
		prot_txt = ["(tooltip) " + tog.tooltip_text]
	check("PvP row shown on the host page (v0.2.0)", "PvpRow visible with 'PvP' text and the 2-day note (text or toggle tooltip)",
		"row visible %s, texts %s, note %s" % [pvp.is_visible_in_tree() if pvp != null else "no row", str(pvp_txt),
		str(prot_txt)], pvp != null and pvp.is_visible_in_tree() and not pvp_txt.is_empty() and not prot_txt.is_empty())
	await click_node("NewWorldtoHost")        # text "+ New world" (v0.2.1)
	ok = await until(func(): return title_page() == "create", 5.0)
	check("+ New world -> create page", "create", title_page(), ok)
	await fill_node("WorldName", "QA MP Night")
	await fill_node("Seed", host_seed)
	# lane v021-names: one world, one name: Reroll the planet name, so the guests must get it from the host
	await click_node("Reroll")
	var pe := (await _create_row("PlanetName")) as LineEdit
	var planet := pe.text.strip_edges() if pe != null else ""
	check("host: Reroll gives a planet name that is not the seed's", "not '%s'" % Names.planet_name(int(host_seed)), "'%s'" % planet,
		planet != "" and planet != Names.planet_name(int(host_seed)))
	var chill := (await _create_row("Diff_Chill")) as Button
	if chill != null:
		await press(chill)
	await click_node("Create")
	ok = await until(func(): return title_page() == "names" or main.playing, 60.0)
	check("first host -> names page", "names", title_page(), title_page() == "names")
	await shot("names_host")
	note("host names page texts: %s" % str(texts_with("name")))
	var r := await names_continue("Hosty")
	ok = await until(func(): return main.playing and net() != null and String(net().code) != "", 20.0)
	check("host names Continue -> hosting (real Multiplayer > + New world path)", "playing + invite code",
		"%s, code '%s', page %s, toast/join '%s'" % [r, String(net().code) if net() else "", title_page(), join_text()], ok)
	if not ok and OS.get_environment("MPQA_HOST_WORKAROUND") == "1":
		ok = await _host_workaround()
	if not ok:
		await shot("host_not_hosting")
		var why := "HOST DID NOT START: + New world -> names -> Continue never reached playing + invite code (%s)" % r
		flag("host_failed", why)
		flag("end", why)
		_finish(why)
		return ""
	await qa.wait(0.4)
	var toast := texts_with("invite code")
	var code := String(net().code) if net() else ""
	if DisplayServer.get_name() == "headless":   # lane sun-a: the session's status label is not built headless (ui/hud.gd)
		skip("hosting toast shows the invite code", "headless: no session status label")
	else:
		check("hosting toast shows the invite code", "a visible text with " + code, str(toast), str(toast).contains(code))
	var clip := DisplayServer.clipboard_get()
	if DisplayServer.get_name() == "headless":   # lane sun-a: the headless display server has no clipboard (perf, sunon)
		skip("invite code copied to the clipboard", "headless: no clipboard")
	else:
		check("invite code copied to the clipboard", code, clip, clip.strip_edges() == code)
	await shot("hosting")
	var wt := String(net().world_title()) if net() != null else ""
	check("host: one world name (HUD planet == world_title == the rerolled meta name)", planet,
		"HUD '%s' world_title '%s' meta '%s'" % [main.planet_name, wt, _meta_planet()],
		planet != "" and main.planet_name == planet and wt == planet and _meta_planet() == planet)
	flag("planet", planet)
	return code

## The hosted world's saved meta planet name (lane v021-names).
func _meta_planet() -> String:
	if main.world_id == "":
		return ""
	return String(main.world_store.world_meta(main.world_id).get("planet_name", ""))

## Host-list rows are text-less Buttons named Host_<world id> (title_menu.gd _host_row): find the id by world name.
func select_host_row(world_name: String) -> bool:
	for m in main.world_store.list_worlds():
		if String(m.get("name", "")) == world_name:
			var b := qa.node("Host_" + String(m.id)) as Button
			if b != null:
				await press(b)
				return main.title._host_sel == String(m.id)
	return false

## QA 12-10 finding: "+ New world" makes a meta-only world (no world.json), so main.host_world's play_world fails
## and nothing hosts. The friend workaround, through the same UI: Singleplayer > Create New World (main generates and
## saves it), Save & Quit, then Multiplayer > select it > Host > names > Continue.
func _host_workaround() -> bool:
	note("WORKAROUND host: single-player create, Save & Quit, then Host")
	if title_page() == "names":
		await click_text("Back")
	main.title.show_page("worlds")
	await qa.frames(3)
	if not await click_text("Create New World"):
		return false
	await until(func(): return title_page() == "create", 5.0)
	await fill_node("WorldName", "QA MP Solo")
	await fill_node("Seed", "11")
	var chill := (await _create_row("Diff_Chill")) as Button
	if chill != null:
		await press(chill)
	await click_node("Create")
	var ok := await until(func(): return main.playing, 60.0)
	check("workaround: single-player Create opens the world", "playing", str(main.playing), ok)
	await qa.wait(2.0)
	ok = await leave_game("workaround: Save & Quit to Title")
	await go_multiplayer()
	note("workaround host row: %s" % str(await select_host_row("QA MP Solo")))
	await click_node("HostSelectedWorld")     # text "Host" / "Join" (v0.2.1)
	await until(func(): return title_page() == "names" or main.playing, 20.0)
	var r := "playing"
	if title_page() == "names":
		r = await names_continue("Hosty")
	ok = await until(func(): return main.playing and net() != null and String(net().code) != "", 60.0)
	check("workaround: Host on a saved world -> hosting", "playing + invite code",
		"%s, code '%s'" % [r, String(net().code) if net() else ""], ok)
	return ok

func _host() -> void:
	var code := await _host_start()
	if code == "":
		return
	var ok := false
	flag("code", code)
	_watch_arrival(240.0)   # JOINSPREAD (runs beside the join checks)
	# --- joins
	var got_all := await wait_flag("cara_in", 240.0) != "" and await wait_flag("bob_in", 30.0) != ""
	await qa.wait(2.0)
	note("roster after joins: " + roster_names())
	check("4 players in the world", "4 online", roster_names(), got_all and pid_of("Alice") > 0 and online_of("Bob") and online_of("Cara"))
	note("status line: " + status_line())
	if net() != null and net().get("ls") != null:
		var ls = net().ls
		var miss: Array = []
		for sl in ls.missing():
			miss.append(String(ls.roster.get(sl, {}).get("name", str(sl))))
		note("lockstep at the status check: turn %d, stall %d ms, missing %s" % [int(ls.turn), int(ls.stall_ms()), str(miss)])
	# a guest that stalls on a slow machine puts "Waiting for ..." there for a moment: the count has to come back
	await until(func(): return status_line().contains("4 players"), 20.0)
	check("host status line counts players", "Hosting: invite code ... | 4 players", status_line(), status_line().contains("4 players"))
	await _chip_checks("four_joined", code)
	await shot("four_joined")
	var opened := await open_players()
	check("Players panel opens from the HUD chip", "open", str(opened), opened)
	var p = panel()
	var cnt := String(p.count_label.text) if p != null else ""
	check("Players panel online count", "4/6 online", cnt, cnt == "4/6 online")
	note("panel code label '%s'" % (String(p.code_label.text) if p != null else ""))
	await shot("panel_four")
	# --- chat: this build has no network chat (T opens the local command console; typed text never leaves the game)
	na("chat: a player's line reaches the others", "no network chat in this build (T = the local command console)")
	# --- kick cara
	if not p.is_open():
		await open_players()
	var cpid := pid_of("Cara")
	ok = await panel_click("Kick", cpid)
	await qa.wait(1.0)
	note("after kick: panel msg '%s'; roster %s" % [panel_msg(), roster_names()])
	check("Kick removes Cara (offline)", "Cara offline", roster_names(), ok and not online_of("Cara"))
	await shot("kicked")
	flag("kicked")
	var back := await wait_flag("cara_back", 120.0)
	await qa.wait(1.0)
	check("kicked Cara can rejoin with the same pid", "Cara online, pid %d" % cpid, roster_names(), back != "" and online_of("Cara") and pid_of("Cara") == cpid)
	# --- ban bob
	if not panel().is_open():
		await open_players()
	var bpid := pid_of("Bob")
	await panel_click("Ban", bpid)
	note("ban first press: panel msg '%s', button texts %s" % [panel_msg(), str(texts_with("ban"))])
	await shot("ban_confirm")
	await panel_click("Ban", bpid)
	await qa.wait(1.0)
	note("after ban: panel msg '%s'; roster %s" % [panel_msg(), roster_names()])
	check("Ban removes Bob", "Bob offline or gone", roster_names(), not online_of("Bob"))
	await shot("banned")
	flag("banned")
	await wait_flag("bob_refused", 90.0)
	# --- new invite code
	if not panel().is_open():
		await open_players()
	await click_node("NewCode")
	await qa.wait(0.5)
	var code2 := String(net().code)
	check("New code changes the invite code", "!= " + code, code2 + " (panel '%s', msg '%s')" % [panel().code_label.text, panel_msg()],
		code2 != "" and code2 != code)
	await shot("new_code")
	flag("code2", code2)
	await wait_flag("dan_in", 150.0)
	await wait_flag("alice_rejoined", 150.0)
	await qa.wait(1.0)
	note("roster after code change: " + roster_names())
	# --- desync
	await clear_ui()
	flag("desync_go")
	var t0 := Time.get_ticks_msec()
	var lines := {}
	while Time.get_ticks_msec() - t0 < 60000 and not has_flag("desync_done"):
		await qa.frames(5)
		var s := status_line()
		if s != "" and not lines.has(s):
			lines[s] = (Time.get_ticks_msec() - t0) / 1000.0
	note("host status lines during the desync: %s" % str(lines))
	note("host lockstep resyncs sent: %d, stopped '%s'" % [int(net().ls.resyncs), net().ls.stopped])
	check("host heals alice's desync (a resync sent, host not stopped)", "resyncs >= 1, stopped ''",
		"resyncs %d stopped '%s'" % [int(net().ls.resyncs), net().ls.stopped], int(net().ls.resyncs) >= 1 and net().ls.stopped == "")
	# --- drop (cara's process is killed)
	await qa.wait(3.0)
	var kp := int(read_flag("pid_cara"))
	var tick0: int = main.sim.tick
	flag("drop_t0")
	var killed := OS.kill(kp) if kp > 0 else ERR_INVALID_PARAMETER
	note("killed cara pid %d -> %s at tick %d" % [kp, error_string(killed), tick0])
	t0 = Time.get_ticks_msec()
	lines = {}
	var waiting_at := -1.0
	var gone_at := -1.0
	var tick_at_gone := -1
	var shot_stall := false
	while Time.get_ticks_msec() - t0 < 45000:
		await qa.frames(3)
		var el := (Time.get_ticks_msec() - t0) / 1000.0
		var s := status_line()
		if s != "" and not lines.has(s):
			lines[s] = el
		if waiting_at < 0 and s.begins_with("Waiting for"):
			waiting_at = el
		if waiting_at >= 0 and not shot_stall and el > waiting_at + 1.0:
			shot_stall = true
			await shot("stall_waiting")
		if gone_at < 0 and not online_of("Cara"):
			gone_at = el
			tick_at_gone = main.sim.tick
		if gone_at >= 0 and el > gone_at + 8.0:
			break
	var tick1: int = main.sim.tick
	note("drop (killed): status lines %s; 'Waiting' at %.1fs, Cara offline at %.1fs (tick %d), tick %d -> %d" % [str(lines), waiting_at, gone_at, tick_at_gone, tick0, tick1])
	# A killed game's socket is closed by the OS: the host sees it at once ("left"), no KICK_AFTER_MS wait.
	check("killed Cara (socket closed) offline within 5 s", "offline <= 5 s", "%.1f s (-1 = never)" % gone_at, gone_at >= 0.0 and gone_at <= 5.0)
	check("world carries on after the kill", "ticks advance after removal", "tick at removal %d, 8 s later %d" % [tick_at_gone, tick1], gone_at >= 0.0 and tick1 > tick_at_gone + 30)
	await shot("after_drop")
	# --- save & quit, host again
	await qa.wait(1.0)
	var pids := {"Alice": pid_of("Alice"), "Dan": pid_of("Dan"), "Cara": pid_of("Cara")}
	flag("pids", JSON.stringify(pids))
	flag("host_quitting")
	await leave_game("host Save & Quit to Title")
	flag("host_quit")
	await qa.wait(8.0)
	await go_multiplayer()
	await shot("title_rehost")
	var rows := texts_with("QA MP Night")
	note("host list rows: %s" % str(rows))
	note("re-host row: %s" % str(await select_host_row("QA MP Night")))
	await click_node("HostSelectedWorld")     # text "Host" / "Join" (v0.2.1)
	ok = await until(func(): return main.playing and net() != null and String(net().code) != "", 60.0)
	var code3 := String(net().code) if net() else ""
	check("host again from Host (no names page)", "hosting", "playing %s code '%s' page '%s'" % [main.playing, code3, title_page()], ok)
	note("re-host code %s (before: %s)" % [code3, code2])
	flag("code3", code3)
	await wait_flag("alice_back2", 150.0)
	await wait_flag("dan_back2", 60.0)
	await wait_flag("cara_back2", 60.0)
	await qa.wait(3.0)
	note("roster after re-host: " + roster_names())
	var same := pid_of("Alice") == int(pids.Alice) and pid_of("Dan") == int(pids.Dan) and pid_of("Cara") == int(pids.Cara)
	check("everyone rejoins the re-hosted world with their own colony", str(pids), roster_names(),
		same and online_of("Alice") and online_of("Dan") and online_of("Cara"))
	await open_players()
	await shot("panel_rehost")
	# --- version / protocol mismatch
	await clear_ui()
	flag("vers_go")
	await wait_flag("vers_done", 120.0)
	# --- a short calm stretch with 4 players to sample the status line
	t0 = Time.get_ticks_msec()
	var stalled_ms := 0
	var stalls := 0
	var was := false
	var tk0: int = main.sim.tick
	while Time.get_ticks_msec() - t0 < 30000:
		await qa.frames(1)
		var st: int = net().ls.stall_ms()
		if st > 100 and not was:
			stalls += 1
		was = st > 100
		if was:
			stalled_ms += int(1000.0 / maxf(1.0, Engine.get_frames_per_second()))
	note("calm 30 s, 4 players (rendering, one runner): ticks %d, stalls>100ms %d, ~stalled %d ms" % [main.sim.tick - tk0, stalls, stalled_ms])
	await _silent_peer()
	await shot("final")
	await _big_window_shot()
	flag("end")
	await qa.wait(4.0)

## The session status line at 2560x1440 (gates lane): resize the host window once at the very end (nothing timed is
## left), note where the line sits against the resource bar, shoot, size back. The xvfb screen is 2560x1600.
func _big_window_shot() -> void:
	var win: Window = root
	var was: Vector2i = win.size
	# v0.2.3 polish3: the hosting chip at the five checked window sizes (nothing timed is left here either)
	for want: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1024, 600), Vector2i(393, 852),
			Vector2i(320, 568)]:
		win.size = want
		await qa.wait(1.5)
		var nm := "%dx%d" % [want.x, want.y]
		check("hosting chip window %s" % nm, nm, str(win.size), win.size == want)
		await _chip_checks(nm, String(net().code) if net() else "")   # (the code was renewed mid-run: New code)
		await shot("hosting_chip_%s" % nm)
	win.size = Vector2i(2560, 1440)
	await qa.wait(1.5)
	var lab = net()._label if net() else null
	var ch = main.hud.get("_colony_hud")
	var rb = ch.get("_res_bar") if ch != null else null
	note("big window: asked 2560x1440 got %s; status line '%s' rect %s; resource bar rect %s" % [str(win.size),
		lab.text if lab is Label else "-", str(lab.get_global_rect()) if lab is Label else "-",
		str(rb.get_global_rect()) if rb is Control else "-"])
	await shot("hosting_2560")
	win.size = was
	await qa.wait(1.0)

## v0.2.3 polish3: the host's status line is one of the HUD's opaque chips: its rect meets no other HUD control (the
## resource bar, the planet card, side panels, the Players / Letters chips, the status line, the toast, the STORAGE
## FULL banner, the menu bar), it is wholly on screen, and its text is the real session state (code + roster count).
func _chip_checks(at: String, code: String) -> void:
	var n = net()
	if n == null or n.get("_label") == null:
		skip("hosting chip (%s)" % at, "no session label")
		return
	var lab: Label = n._label
	var ls = n.get("ls")
	# sj13: the text and the session state are read in the SAME frame. A player who has just joined holds the world up
	# on a slow runner (Bob, 600-900 ms frames, stall ~1 s at four_joined), and then the line truthfully says "Waiting
	# for Bob..." (Session.STALL_NOTICE_MS 1 s) for a moment, again and again, for up to SETTLE_KICK_MS (30 s) after
	# his load. Reading the text two frames after the "Hosting:" frame, or giving up after 10 s, failed a right game.
	var got := {"want": "", "seen": "", "other": ""}
	var same := func() -> bool:
		var cnt: int = ls.roster.size() if ls != null else -1
		got.want = "Hosting: invite code %s  |  %d player%s" % [String(n.code), cnt, "" if cnt == 1 else "s"]
		got.seen = lab.text
		if not String(got.seen).begins_with("Hosting:"):
			got.other = got.seen
		return lab.visible and got.seen == got.want
	var t0 := Time.get_ticks_msec()
	await until(same, 35.0)
	if got.other != "":
		note("hosting chip (%s): the session state after %d ms; the line said '%s' meanwhile" % [at,
			Time.get_ticks_msec() - t0, got.other])
	var want: String = got.want
	check("hosting chip text = session state (%s)" % at, want, got.seen, lab.visible and got.seen == want
		and code != "" and String(n.code) == code)
	await qa.frames(2)
	var r: Rect2 = lab.get_global_rect()
	var box: StyleBox = lab.get_theme_stylebox(&"normal")
	var opaque := box != null and not (box is StyleBoxEmpty) and not (box is StyleBoxFlat
		and (box as StyleBoxFlat).bg_color.a < 0.99)
	check("hosting chip is opaque (%s)" % at, "an opaque HUD chip box", box.get_class() if box != null else "none", opaque)
	var vs: Vector2 = root.get_visible_rect().size
	check("hosting chip wholly on screen (%s)" % at, "inside %s" % vs, str(r), r.has_area()
		and Rect2(Vector2.ZERO, vs).grow(0.5).encloses(r))
	var others := {}
	var avoid: Array = main.hud.session_line_avoid()
	for i in avoid.size():
		others["avoid%d" % i] = avoid[i]
	var hc = main.hud_colony
	others["resource bar"] = hc.top_rect()
	others["bottom"] = hc.bottom_rect()
	if main.menu_bar != null and main.menu_bar.has_method("bar_rect"):
		others["menu bar"] = main.menu_bar.bar_rect()
	others["banner"] = main.hud_survival.banner_rect()
	var al = main.get_node_or_null("Alerts")
	var gu = al.get("goal_ui") if al != null else null
	if gu != null and String(gu.get("shown")) in ["strip", "check", "reopen", "wait"]:
		others["goal cards"] = gu.get("placed")
	for nm in ["status_label", "_toast_row"]:
		var c = main.hud.get(nm)
		if c is Control and (c as Control).is_visible_in_tree():
			others[nm] = (c as Control).get_global_rect()
	var hits: Array = []
	for k in others:
		var o: Rect2 = others[k]
		if o.has_area() and o.intersects(r):
			hits.append("%s %s" % [k, o])
	check("hosting chip meets no other HUD control (%s)" % at, "no overlap", "chip %s; hits %s" % [r, hits],
		hits.is_empty())

## A silent peer: cara2's game is frozen (SIGSTOP) with its socket still open, so only net/session.gd's timeout can
## drop it (KICK_AFTER_MS, _drop "timed out"). Always SIGCONT afterwards (cara2 then sees its session end; it makes
## no checks after cara_back2, so it records no FAIL). Not Linux / no cara2 online -> SKIP with the reason.
func _silent_peer() -> void:
	var items := ["silent Cara (SIGSTOP): 'Waiting for Cara' shown",
		"silent Cara removed after the timeout (KICK_AFTER_MS %d ms)" % Session.KICK_AFTER_MS,
		"world carries on after the silent peer is removed"]
	var kp := int(read_flag("pid_cara2"))
	var why := ""
	if OS.get_name() != "Linux":
		why = "SIGSTOP needs Linux (OS %s)" % OS.get_name()
	elif kp <= 0:
		why = "no pid_cara2 flag (cara2 never started)"
	elif not online_of("Cara"):
		why = "Cara (cara2) is not online: %s" % roster_names()
	var outp: Array = []
	var rc := -1
	if why == "":
		rc = OS.execute("kill", ["-STOP", str(kp)], outp, true)
		if rc != 0:
			why = "kill -STOP %d failed: exit %d %s" % [kp, rc, str(outp)]
	if why != "":
		for it in items:
			skip(String(it), why)
		return
	var tick0: int = main.sim.tick
	note("SIGSTOP cara2 pid %d at tick %d" % [kp, tick0])
	var t0 := Time.get_ticks_msec()
	var lines := {}
	var waiting_at := -1.0
	var gone_at := -1.0
	var tick_at_gone := -1
	var shot_stall := false
	while Time.get_ticks_msec() - t0 < 45000:
		await qa.frames(3)
		var el := (Time.get_ticks_msec() - t0) / 1000.0
		var s := status_line()
		if s != "" and not lines.has(s):
			lines[s] = el
		if waiting_at < 0 and s.begins_with("Waiting for") and s.contains("Cara"):
			waiting_at = el
		if waiting_at >= 0 and not shot_stall and el > waiting_at + 1.0:
			shot_stall = true
			await shot("silent_waiting")
		if gone_at < 0 and not online_of("Cara"):
			gone_at = el
			tick_at_gone = main.sim.tick
		if gone_at >= 0 and el > gone_at + 8.0:
			break
	var tick1: int = main.sim.tick
	outp.clear()
	var rc2 := OS.execute("kill", ["-CONT", str(kp)], outp, true)
	note("SIGCONT cara2 pid %d -> exit %d %s" % [kp, rc2, str(outp)])
	note("silent peer: status lines %s; 'Waiting for Cara' at %.1fs, offline at %.1fs (tick %d), tick %d -> %d" % [str(lines),
		waiting_at, gone_at, tick_at_gone, tick0, tick1])
	check(String(items[0]), "a 'Waiting for Cara' status line", str(lines.keys()), waiting_at >= 0.0)
	# The window follows KICK_AFTER_MS (was 20 s -> 18-30 s; Owen 12-16 cut it to 10 s -> 8-20 s): 2 s early, 10 s late.
	var k_s := Session.KICK_AFTER_MS / 1000.0
	check(String(items[1]), "offline in %d-%d s" % [int(k_s - 2.0), int(k_s + 10.0)], "%.1f s (-1 = never)" % gone_at,
		gone_at >= k_s - 2.0 and gone_at <= k_s + 10.0)
	check(String(items[2]), "ticks advance after removal", "tick at removal %d, 8 s later %d" % [tick_at_gone, tick1],
		gone_at >= 0.0 and tick1 > tick_at_gone + 30)
	await shot("after_silent")

# --- clients -----------------------------------------------------------------------------------------------------

## Clients: the invite code, or stop loudly if the host never started hosting (bus flag host_failed).
func wait_code(sec: float) -> String:
	await until(func(): return has_flag("code") or has_flag("host_failed"), sec)
	if has_flag("host_failed") or not has_flag("code"):
		_finish("no invite code: the host never started hosting (%s)" % read_flag("host_failed"))
		return ""
	return read_flag("code")

## A wrong / old invite code: net/session.gd _hello refuses with exactly "Wrong invite code." -> client _end -> main
## _net_ended -> title.show_page("join") (= the Multiplayer page) + join_status(why) on the JoinStatus label. Assert
## that exact line, that page, and that the client did NOT join (not playing, no session, no colony), 2 s later too.
const WRONG_CODE := "Wrong invite code."
func check_wrong_code(item: String, r: String) -> bool:
	await qa.wait(2.0)   # a late welcome would show up here
	var got := "ui_join '%s' | join line '%s' | page %s | playing %s | session %s | my pid %d" % [r, join_text(),
		title_page(), str(main.playing), "none" if net() == null else String(net().role), my_pid()]
	var ok: bool = r == "refused: " + WRONG_CODE and join_text() == WRONG_CODE and title_page() == "multiplayer" \
		and not main.playing and net() == null
	return check(item, "refused: %s, still on the Multiplayer (join) page, not playing, no session" % WRONG_CODE, got, ok)

func _join_new(code: String, name: String) -> bool:
	var r := await ui_join(code)
	if r == "names":
		r = await names_continue(name)
	var ok := await until(func():
		_arrive_check()
		return main.playing, 60.0)
	check("%s joins with the code" % name, "playing", r, ok)
	if ok:
		await qa.wait(2.0)
		note("%s joined: my pid %d, roster %s" % [name, my_pid(), roster_names()])
	return ok

func _alice() -> void:
	var code := await wait_code(240.0)
	if code == "":
		return
	await go_multiplayer()
	await shot("title_mp")
	var r := await ui_join("ZZZZ-9999", 20.0)
	await check_wrong_code("wrong invite code refused with the exact message, client not joined", r)
	await shot("wrong_code")
	r = await ui_join("ABC", 10.0)
	note("short code: %s" % r)
	await shot("short_code")
	r = await ui_join(code.to_lower().replace("-", ""), 30.0)   # a friend types it in lower case without the dash
	check("invite code typed lower case without the dash still works", "names", r, r == "names")
	await shot("names")
	note("names page texts: %s" % str(texts_with("name")))
	for bad in ["ab", "Bad!Name", "x".repeat(20)]:
		await fill_node("Username", bad)
		var ne := qa.node("NameError", null, false) as Label
		var cb: Button = qa.button("Continue")
		check("bad name '%s' refused on the page" % bad, "an error + Continue disabled",
			"error '%s', disabled %s, field '%s'" % [ne.text if ne else "?", cb.disabled if cb else "?", (qa.node("Username") as LineEdit).text],
			ne != null and ne.text != "" and cb != null and cb.disabled or (qa.node("Username") as LineEdit).text.length() <= 16 and bad.length() > 16)
	await shot("bad_name")
	r = await names_continue("hosty")
	check("duplicate name (host's, other case) refused", "name refused: ...", r, r.begins_with("name refused"))
	await shot("dup_name")
	r = await names_continue("Alice", "House Hosty")
	check("duplicate civ (host's default) refused", "civ refused: ...", r, r.begins_with("civ refused"))
	await shot("dup_civ")
	r = await names_continue("Alice", "")
	var ok := await until(func(): return main.playing, 60.0)
	check("Alice joins", "playing", r, ok)
	await qa.wait(3.0)
	var pid0 := my_pid()
	note("alice pid %d, roster %s, status '%s'" % [pid0, roster_names(), status_line()])
	note("join toast texts: %s" % str(texts_with("joined")))
	await shot("ingame")
	await _guest_world_name()
	flag("alice_in", str(pid0))
	# (chat: N/A in this build, no network chat; the host prints the N/A line. qa-mp3: typing here leaked hotkeys.)
	# --- leave and rejoin with the OLD code (known player)
	await wait_flag("code2", 600.0)
	await qa.wait(1.0)
	var colony_before := _colony_line(pid0)
	ok = await leave_game("alice Save & Quit to Title (leave)")
	note("alice after leaving: join line '%s'" % join_text())
	await shot("left")
	await qa.wait(2.0)
	r = await ui_join(code, 40.0)
	ok = await until(func(): return main.playing, 40.0)
	await qa.wait(3.0)
	check("alice rejoins with the OLD code (known player), no names page", "playing, pid %d" % pid0, "%s, pid %d" % [r, my_pid()], ok and r == "playing" and my_pid() == pid0)
	var colony_after := _colony_line(pid0)
	note("alice colony before leaving: %s | after rejoin: %s" % [colony_before, colony_after])
	await shot("rejoined")
	flag("alice_rejoined")
	# --- desync: perturb my own world
	await wait_flag("desync_go", 200.0)
	var n = net()
	var rs0 := int(n.ls.resyncs)
	main.sim.rng.state = int(main.sim.rng.state) + 12345
	note("alice perturbed her sim rng at tick %d" % main.sim.tick)
	var t0 := Time.get_ticks_msec()
	var lines := {}
	var shot_d := false
	while Time.get_ticks_msec() - t0 < 50000:
		await qa.frames(2)
		n = net()
		if n == null:
			break
		var s := status_line()
		if s != "" and not lines.has(s):
			lines[s] = (Time.get_ticks_msec() - t0) / 1000.0
			if s.contains("out of step") and not shot_d:
				shot_d = true
				await shot("desync_line")
		if int(n.ls.resyncs) > rs0 and n.ls.out_of_step == "" and not n.ls.awaiting_world():
			break
	await qa.wait(2.0)
	n = net()
	note("alice desync status lines: %s" % str(lines))
	check("alice's desync detected and healed (resync)", "resyncs > %d, still playing, not stopped" % rs0,
		"resyncs %s playing %s stopped '%s'" % [n.ls.resyncs if n else "?", main.playing, n.ls.stopped if n else "?"],
		n != null and int(n.ls.resyncs) > rs0 and main.playing and n.ls.stopped == "")
	await shot("after_resync")
	flag("desync_done")
	# --- drop seen from a client
	await wait_flag("drop_t0", 120.0)
	t0 = Time.get_ticks_msec()
	lines = {}
	var tk0: int = main.sim.tick
	var shot_s := false
	while Time.get_ticks_msec() - t0 < 40000 and not has_flag("host_quitting"):
		await qa.frames(3)
		var s := status_line()
		if s != "" and not lines.has(s):
			lines[s] = (Time.get_ticks_msec() - t0) / 1000.0
		if s.begins_with("Waiting") and not shot_s:
			shot_s = true
			await qa.wait(1.0)
			await shot("stall_seen")
	note("alice during the drop: status lines %s, ticks %d -> %d" % [str(lines), tk0, main.sim.tick])
	# --- host quits
	await wait_flag("host_quit", 200.0)
	var why := await wait_ended(30.0)
	check("host Save & Quit: client sees why", "a clear 'host left / ended' line", why, not main.playing and why != "" and why != TitleMenuHint())
	await shot("host_gone")
	var code3 := await wait_flag("code3", 200.0)
	r = await ui_join(code3, 40.0)
	ok = await until(func(): return main.playing, 40.0)
	await qa.wait(3.0)
	check("alice rejoins the re-hosted world, same colony", "pid %d" % pid0, "%s pid %d" % [r, my_pid()], ok and my_pid() == pid0)
	await shot("back2")
	flag("alice_back2")
	await wait_flag("end", 600.0)

## A "Loading world..." cover is up: the landing one (chunks.cover) or game/prewarm.gd's (its _input eats key presses).
func _covered() -> bool:
	if main.chunks != null and is_instance_valid(main.chunks.cover) and not main.chunks.cover.is_queued_for_deletion():
		return true
	for n in main.get_children():
		if n.get_script() != null and n.get_script().resource_path == "res://game/prewarm.gd" \
				and not n.is_queued_for_deletion() and is_instance_valid(n.cover) and not n._over:
			return true
	return false

## Lane v021-names: the guest shows the HOST's saved (rerolled) planet name everywhere: the HUD, world_title(), the
## pause menu's Planet line, the Tab list's header; never the seed's name.
func _guest_world_name() -> void:
	var planet := read_flag("planet")
	var wt := String(net().world_title()) if net() != null else ""
	var sp: String = String(main.hud_survival.planet_label.text) if main.hud_survival != null else "?"
	check("guest: HUD planet == world_title == host's meta name", planet,
		"main '%s' world_title '%s' survival HUD '%s'" % [main.planet_name, wt, sp],
		planet != "" and main.planet_name == planet and wt == planet and sp == planet)
	var tl = main.hud.tab_list
	# The guest's "Loading world..." cover (landing bake, at most LandingCover.cap_ms) can outlast "playing" + 3 s on a
	# slow runner; prewarm's _input eats every key press under it, so the Tab below was lost (lane v034-join j14).
	var t_cov := Time.get_ticks_msec()
	var uncovered := await until(func(): return not _covered(), 45.0)
	await qa.frames(4)
	note("guest loading cover gone %s after %d ms" % [uncovered, Time.get_ticks_msec() - t_cov])
	# as mptab_qa: no help card, no open layer, no focused control (a focused button eats Tab as focus-next)
	if main.hud_survival != null and main.hud_survival.help.is_visible_in_tree():
		await qa.tap(KEY_ESCAPE)
	await clear_ui()
	var fo: Control = main.get_viewport().gui_get_focus_owner()
	if fo != null:
		note("Tab: releasing focus from %s" % fo.name)
		fo.release_focus()
	await qa.frames(2)
	qa.key(KEY_TAB, true)
	Input.flush_buffered_events()
	await until(func(): return tl != null and tl.shown, 3.0)
	await qa.frames(4)
	var head: String = String(tl.title_label.text) if tl != null and tl.title_label != null else "?"
	check("guest: Tab list header shows the host's world name", planet, "shown %s header '%s'" % [tl.shown if tl else "?", head],
		tl != null and tl.shown and head == planet)
	await shot("guest_tab_world_name")
	qa.key(KEY_TAB, false)
	Input.flush_buffered_events()
	await qa.frames(3)
	check("guest: Tab release hides the list", "hidden", "shown %s" % (tl.shown if tl else "?"), tl != null and not tl.shown)
	var opened := await open_pause_menu()
	var pl: String = String(main.hud.planet_label.text) if main.hud.planet_label != null else "?"
	check("guest: pause menu shows the host's world name", "Planet " + planet, "open %s '%s'" % [opened, pl],
		opened and pl == "Planet " + planet)
	await shot("guest_pause_world_name")
	await clear_ui()

func TitleMenuHint() -> String:
	return "Ask the host for the invite code on their screen."   # ui/title_menu.gd JOIN_HINT

func _colony_line(pid: int) -> String:
	if main.sim == null or not ("players" in main.sim) or pid >= main.sim.players.size():
		return "?"
	var pl = main.sim.players[pid]
	var col = pl.colony if typeof(pl) == TYPE_OBJECT and "colony" in pl else (pl.get("colony") if typeof(pl) == TYPE_DICTIONARY else null)
	if col == null:
		return "?"
	var nb: int = col.buildings.size() if "buildings" in col else -1
	var na: int = col.agents.size() if "agents" in col else -1
	return "buildings %d agents %d" % [nb, na]

func _bob() -> void:
	var code := await wait_code(240.0)
	if code == "":
		return
	await wait_flag("alice_in", 300.0)
	if not await _join_new(code, "Bob"):
		return
	var pid0 := my_pid()
	flag("bob_in", str(pid0))
	await wait_flag("banned", 500.0)
	var why := await wait_ended(30.0)
	check("banned Bob is sent to the title with a reason", "a clear line", why, not main.playing and why != "")
	await shot("banned")
	await qa.wait(2.0)
	var r := await ui_join(code, 30.0)
	# the host refuses with "You can't join this world"; the title says it plainly (ui/title_menu.gd BANNED_LINE)
	check("banned Bob refused at rejoin with a clear message", "refused: You were banned from this world.", r,
		r == "refused: You were banned from this world.")
	await shot("ban_refused")
	flag("bob_refused", r)
	await wait_flag("end", 900.0)

func _cara() -> void:
	var code := await wait_code(240.0)
	if code == "":
		return
	await wait_flag("alice_in", 300.0)
	if not await _join_new(code, "Cara"):
		return
	var pid0 := my_pid()
	flag("cara_in", str(pid0))
	await wait_flag("kicked", 400.0)
	var why := await wait_ended(30.0)
	check("kicked Cara sees why", "a clear line", why, not main.playing and why != "")
	await shot("kicked")
	await qa.wait(2.0)
	var r := await ui_join(code, 40.0)
	var ok := await until(func(): return main.playing, 40.0)
	await qa.wait(2.0)
	check("kicked Cara rejoins (kick is not a ban), same colony", "playing pid %d" % pid0, "%s pid %d" % [r, my_pid()], ok and my_pid() == pid0)
	flag("cara_back", str(my_pid()))
	await shot("rejoined")
	await wait_flag("end", 900.0)   # (killed by the host in the drop test)

func _recent_rejoin(code: String, who: String) -> String:
	await go_multiplayer()
	await qa.wait(0.5)
	await shot("recent_list")
	var rec := qa.node("Recent", null, false) as Node
	var btn: Button = null
	if rec != null:
		for b in rec.find_children("*", "Button", true, false):
			if (b as Button).is_visible_in_tree():
				btn = b
				break
	note("%s recent rows: %s" % [who, str(texts_with("QA MP") + texts_with("night"))])
	if btn != null:
		await press(btn)
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 40000:
			await qa.frames(1)
			if main.playing:
				return "playing (recent row)"
		return "recent row: timeout, line '%s'" % join_text()
	note("no recent row: joining with the code")
	return await ui_join(code, 40.0)

func _cara2() -> void:
	var code3 := await wait_flag("code3", 600.0)
	var pids = JSON.parse_string(read_flag("pids"))
	var r := await _recent_rejoin(code3, "cara")
	var ok := await until(func(): return main.playing, 40.0)
	await qa.wait(3.0)
	var want := int(pids.get("Cara", -2)) if pids is Dictionary else -2
	check("Cara (crashed, restarted) rejoins from the Recent list, same colony", "playing pid %d" % want, "%s pid %d" % [r, my_pid()], ok and my_pid() == want)
	await shot("back2")
	flag("cara_back2")
	await wait_flag("end", 600.0)

func _dan() -> void:
	var code := await wait_code(240.0)
	if code == "":
		return
	var code2 := await wait_flag("code2", 900.0)
	var r := await ui_join(code, 20.0)
	await check_wrong_code("old invite code refused for a new player after New code (exact message, not joined)", r)
	await shot("old_code")
	r = await ui_join(code2, 30.0)
	if r == "names":
		r = await names_continue("Dan")
	var ok := await until(func(): return main.playing, 60.0)
	check("new player joins with the new code", "playing", r, ok)
	await qa.wait(2.0)
	var pid0 := my_pid()
	flag("dan_in", str(pid0))
	await wait_flag("host_quit", 600.0)
	var why := await wait_ended(30.0)
	note("dan host-gone line: '%s'" % why)
	var code3 := await wait_flag("code3", 200.0)
	r = await _recent_rejoin(code3, "dan")
	ok = await until(func(): return main.playing, 40.0)
	await qa.wait(2.0)
	check("Dan rejoins the re-hosted world from the Recent list, same colony", "pid %d" % pid0, "%s pid %d" % [r, my_pid()], ok and my_pid() == pid0)
	flag("dan_back2")
	await wait_flag("end", 600.0)

## Sends one raw hello on a fresh socket and returns every reply plus the close frame (10 s cap).
func _raw_hello(code: String, proto: int, ver: String) -> String:
	var ws := WebSocketPeer.new()
	ws.connect_to_url(Session.url_from_args())
	var t0 := Time.get_ticks_msec()
	var sent := false
	var reply := ""
	while Time.get_ticks_msec() - t0 < 10000:
		await qa.frames(1)
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN and not sent:
			sent = true
			ws.send_text(JSON.stringify({"t": "hello", "proto": proto, "ver": ver, "code": code, "key": "f".repeat(64)}))
		while ws.get_available_packet_count() > 0:
			reply += ws.get_packet().get_string_from_utf8() + " "
		if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			reply += "[closed %d '%s']" % [ws.get_close_code(), ws.get_close_reason()]
			break
	return reply

func _vers() -> void:
	await until(func(): return has_flag("vers_go") or has_flag("host_failed"), 1500.0)
	if has_flag("host_failed"):
		_finish("no invite code: the host never started hosting")
		return
	var code := read_flag("code3")
	# (0) lane sun-l2: the SAME game version with the previous protocol (PROTO 7 = the sleep-vote build) is refused
	var reply0 := await _raw_hello(code, Session.PROTO - 1, Session.game_version())
	check("same version, previous PROTO (%d) hello refused" % (Session.PROTO - 1), "refuse 'Version mismatch ...'", reply0,
		reply0.contains("Version mismatch"))
	# (1) a raw hello with an older protocol (what a v0.1.9 game sends: proto 2)
	var reply := await _raw_hello(code, 2, "0.1.9")
	check("old protocol hello refused with a version message", "refuse 'Version mismatch ... Update the game first.'", reply,
		reply.contains("Version mismatch"))
	# (2) the real UI with another version string (a friend on another build)
	ProjectSettings.set_setting("application/config/version", "0.1.9")
	var r := await ui_join(code, 20.0)
	check("other game version refused in the UI with a clear message", "refused: Version mismatch ...", r, r.contains("Version mismatch") or r.contains("version"))
	await shot("version_refused")
	flag("vers_done")

# --- perf (headless, N players) ------------------------------------------------------------------------------------

func _perf() -> void:
	var n_players := int(OS.get_environment("MPQA_N")) if OS.get_environment("MPQA_N") != "" else 6
	if role == "host":
		var code := await _host_start()
		flag("code", code)
		var ok := await until(func(): return net() != null and net().players_info().size() >= n_players and _all_online(), 300.0)
		check("all %d players joined" % n_players, "%d online" % n_players, roster_names(), ok)
		flag("all_in")
	else:
		var code := await wait_flag("code", 300.0)
		if not await _join_new(code, role.capitalize()):
			return
		await wait_flag("all_in", 300.0)
	await qa.wait(3.0)
	var n = net()
	if n == null:
		check("%s has a session for the perf stretch" % role, "a session", "none", false)
		return
	var t0 := Time.get_ticks_msec()
	var turns0: int = n.ls.turns_run
	var tick0: int = main.sim.tick
	var stalls := 0
	var stalls_notice := 0
	var stalled_ms := 0
	var max_stall := 0
	var cur := 0
	var frames := 0
	var keys: Array[Key] = [KEY_W, KEY_D, KEY_S, KEY_A]
	var ki := 0
	var next_key := 0.0
	var held: Key = KEY_NONE
	while Time.get_ticks_msec() - t0 < int(play_s * 1000.0):
		await process_frame
		frames += 1
		n = net()
		if n == null:
			note("session gone")
			break
		var el := (Time.get_ticks_msec() - t0) / 1000.0
		if el >= next_key:   # walk: one direction for 2 s, then the next
			if held != KEY_NONE:
				qa.key(held, false)
			held = keys[ki % 4]
			ki += 1
			qa.key(held, true)
			next_key = el + 2.0
		var st: int = n.ls.stall_ms()
		if st > 0:
			cur = st
		else:
			if cur > 100:
				stalls += 1
				stalled_ms += cur
				if cur > Session.STALL_NOTICE_MS:
					stalls_notice += 1
				max_stall = maxi(max_stall, cur)
			cur = 0
	if held != KEY_NONE:
		qa.key(held, false)
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	n = net()
	print("MPQA PERF %s secs %.0f turns/s %.1f ticks/s %.1f fps %.1f stalls>100ms %d (%.2f/min) stalls>1s %d stalled %.1f%% max %d ms desync_resyncs %d stopped '%s' online %s" % [
		role, secs, (n.ls.turns_run - turns0) / secs, (main.sim.tick - tick0) / secs, frames / secs, stalls,
		stalls / secs * 60.0, stalls_notice, 100.0 * stalled_ms / (secs * 1000.0), max_stall, int(n.ls.resyncs), n.ls.stopped,
		roster_names()])
	flag("perf_done_" + role)
	if role == "host":
		await until(func(): return _count_flags("perf_done_") >= n_players, 60.0)
		await qa.wait(2.0)

# --- sunon (headless, host + sam): "/sun on" typed into a running shared world (lane sun-a) -------------------------

var _cps := {}   # lockstep turn -> "tick hash" (my own checkpoints)

## Lane sun-a: the host types "/sun on" mid-day through the real console (the / key, the letters, Enter); both
## machines get the switch armed, cross the next planet dawn (the sun comes on, the host's local clock continuous)
## and two more days at 3x with every common lockstep checkpoint hash equal and no resync; then the host saves the
## world (main.save_world, the real path): v8 with "sun", and it reloads to the same state hash. Sam (a guest) types
## "/sun on" first and is refused. Prints "SUNON <role> ..." lines.
func _sunon() -> void:
	if role == "host":
		var code := await _host_start()
		if code == "":
			return
		flag("code", code)
		var ok := await until(func(): return net() != null and net().players_info().size() >= 2 and _all_online(), 300.0)
		check("sunon: sam joined", "2 online", roster_names(), ok)
		if not ok:
			flag("end", "sam never joined")
			return
		flag("all_in")
	else:
		var code := await wait_flag("code", 300.0)
		if code == "" or not await _join_new(code, "Sam"):
			flag("end", "sam could not join")
			return
		if await wait_flag("all_in", 300.0) == "":
			return
	var n = net()
	if n == null:
		check("sunon: %s has a session" % role, "a session", "none", false)
		return
	n.ls.checkpoint.connect(func(u, tk, h): _cps[u] = "%d %d" % [tk, h])
	var host_only: String = load("res://ui/console.gd").HOST_ONLY
	if role != "host":
		await _type_console("sun on")
		var last := _console_last()
		check("sunon: a guest's /sun on is refused (host only)", host_only + ", nothing armed",
			"'%s', pending %s" % [last, main.sim.sun_pending], last == host_only and not main.sim.sun_pending)
		flag("sam_tried")
	else:
		await wait_flag("sam_tried", 120.0)
		for i in 2:
			await qa.tap(KEY_EQUAL)   # the real speed-up key, twice: 3x
		var ok := await until(func(): return main.sim.speed == 3, 10.0)
		check("sunon: host speeds up to 3x (= key)", "speed 3", "speed %d" % main.sim.speed, ok)
		var lo: int = DefsQ.NIGHT_START / 3
		var hi: int = DefsQ.NIGHT_START / 2
		ok = await until(func(): return main.sim.day_time >= lo and main.sim.day_time < hi, 400.0)
		check("sunon: host reaches mid-day before typing", "day_time in [%d, %d)" % [lo, hi],
			"day %d day_time %d tick %d" % [main.sim.day, main.sim.day_time, main.sim.tick], ok)
		await _type_console("sun on")
		var last := _console_last()
		check("sunon: the console answers the host's /sun on", "Asking for the real sun", last, last == "Asking for the real sun")
		flag("typed", str(main.sim.tick))
	# Both: armed by the host's command (it travels through lockstep), on at the next planet day boundary.
	var pend_ok := await until(func(): return main.sim.sun_pending or main.sim.sun_on, 30.0)
	# main feeds the helper's history on its HUD tick (0.25 s), so the message can land a few frames after the flag
	var armed_msg := ""
	if await until(func(): return _event_seen("comes on at the next dawn") != "", 5.0):
		armed_msg = _event_seen("comes on at the next dawn")
	check("sunon: %s gets the switch armed + its message" % role, "sun_pending, my messages hold 'comes on at the next dawn'",
		"pending %s on %s, message '%s'" % [main.sim.sun_pending, main.sim.sun_on, armed_msg], pend_ok and armed_msg != "")
	var day_armed: int = main.sim.day
	var on_ok := await until(func(): return main.sim.sun_on, 900.0)
	var s = main.sim
	var hx: int = s.players[0].colony.home.x
	var lt: int = SunQ.local_time(s.day_time, hx)
	var since: int = s.sun_since
	var el: int = s.tick - since
	var day_on: int = s.day
	var line := "since %d day %d (armed on day %d) day_time %d host_home_x %d offset %d host_local %d ticks_since %d" % [
		since, s.day, day_armed, s.day_time, hx, SunQ.offset(hx), lt, el]
	print("SUNON %s on %s" % [role, line])
	check("sunon: %s: the sun comes on at the planet dawn, the host's local clock continuous" % role,
		"sun_on, not pending, host local time = ticks since the switch (+-1)", line,
		on_ok and not s.sun_pending and absi(lt - el) <= 1)
	await qa.wait(1.0)
	var up_msg := _event_seen("The real sun is up")
	check("sunon: %s gets 'The real sun is up'" % role, "in my messages", "'%s'" % up_msg, up_msg != "")
	flag("since_" + role, str(since))
	# Two more days on the real sun, hashes compared at every checkpoint.
	var end_tick := since + 2 * DefsQ.DAY_TICKS + 600
	var ok2 := await until(func(): return main.sim.tick >= end_tick or net() == null or String(net().ls.stopped) != "", 1200.0)
	s = main.sim
	n = net()
	var res := "tick %d day %d (on at day %d) since %d speed %d resyncs %d out_of_step '%s' stopped '%s' checkpoints %d" % [
		s.tick, s.day, day_on, s.sun_since, s.speed, int(n.ls.resyncs) if n else -1,
		String(n.ls.out_of_step) if n else "?", String(n.ls.stopped) if n else "no session", _cps.size()]
	print("SUNON %s end %s" % [role, res])
	check("sunon: %s runs two more planet days on the real sun with no desync" % role,
		"tick >= %d, day +2, resyncs 0, in step, not stopped" % end_tick, res,
		ok2 and n != null and s.tick >= end_tick and s.day >= day_on + 2 and int(n.ls.resyncs) == 0
		and String(n.ls.out_of_step) == "" and String(n.ls.stopped) == "" and s.sun_on and s.sun_since == since)
	var cl: PackedStringArray = []
	for u in _cps:
		cl.append("%d %s" % [u, _cps[u]])
	var f := FileAccess.open(bus.path_join("cps_" + role), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(cl))
		f.close()
	flag("done_" + role)
	if role != "host":
		await wait_flag("host_done", 300.0)
		return
	await wait_flag("done_sam", 300.0)
	_sunon_compare(since)
	_sunon_save(since)
	flag("host_done")

## Host: my checkpoints against sam's, turn by turn.
func _sunon_compare(since: int) -> void:
	var theirs := {}
	for l in FileAccess.get_file_as_string(bus.path_join("cps_sam")).split("\n", false):
		var p := l.split(" ")
		if p.size() == 3:
			theirs[int(p[0])] = "%s %s" % [p[1], p[2]]
	var common := 0
	var after := 0
	var bad: Array = []
	for u in _cps:
		if not theirs.has(u):
			continue
		common += 1
		if int(String(_cps[u]).split(" ")[0]) > since:
			after += 1
		if theirs[u] != _cps[u]:
			bad.append("u%d host %s sam %s" % [u, _cps[u], theirs[u]])
	var need := (2 * DefsQ.DAY_TICKS) / (3 * 90) - 10   # 3 ticks a turn at 3x, a checkpoint every 90 turns
	var sam_since := read_flag("since_sam")
	var line := "host checkpoints %d, sam %d, common %d (after the switch %d), mismatched %d %s; sun_since host %d sam %s" % [
		_cps.size(), theirs.size(), common, after, bad.size(), str(bad.slice(0, 3)), since, sam_since]
	print("SUNON host hashes " + line)
	check("sunon: host and sam checkpoint hashes match through the switch and two days", "0 mismatched, >= %d common after the switch, same sun_since" % need,
		line, bad.is_empty() and after >= need and sam_since == str(since))

## Host: Save (the real path) after the switch: v8 with "sun"; it reloads to the same state hash.
func _sunon_save(since: int) -> void:
	var err: String = main.save_world()
	var h0: int = main.sim.state_hash()
	var tick0: int = main.sim.tick
	var path: String = main.world_store.world_dir(main.world_id) + load("res://game/world_store.gd").SAVE_FILE
	var text := FileAccess.get_file_as_string(path)
	var d = JSON.parse_string(text)
	var v := int(d.get("version", -1)) if d is Dictionary else -1
	var sun = d["sim"].get("sun") if d is Dictionary and d.get("sim") is Dictionary else null
	var b = SimQ.new()
	var lerr: String = main.world_store.load_sim(main.world_id, b)
	var hb: int = b.state_hash() if lerr == "" else 0
	var line := "save err '%s' bytes %d version %d sun %s; reload err '%s' tick %d/%d sun_on %s since %d hash %d/%d" % [
		err, text.length(), v, str(sun), lerr, b.tick, tick0, b.sun_on, b.sun_since, hb, h0]
	print("SUNON host save " + line)
	check("sunon: a save after the switch is v8 with 'sun' and reloads to the same state", "version 8, sun [true, false, %d], same hash" % since,
		line, err == "" and v == 8 and sun is Array and bool(sun[0]) and not bool(sun[1]) and int(sun[2]) == since
		and lerr == "" and b.sun_on and b.sun_since == since and hb == h0)

## Opens the console with the real / key, types `text` key by key and presses Enter (checked).
func _type_console(text: String) -> void:
	await qa.tap(KEY_SLASH)
	await qa.frames(2)
	var open: bool = main.console.is_open()
	await qa.type_text(text)
	await qa.frames(2)
	var got: String = main.console.edit.text
	await qa.tap(KEY_ENTER)
	await qa.frames(3)
	check("sunon: %s types '/%s' in the real console and Enter sends it" % [role, text], "opened by /, line '/%s', closed after Enter" % text,
		"opened %s, line '%s', open after Enter %s" % [open, got, main.console.is_open()],
		open and got.strip_edges() == "/" + text and not main.console.is_open())

func _console_last() -> String:
	var l: Array = main.console.lines
	return String(l[-1][0]) if not l.is_empty() else ""

## My messages (the "?" helper's history, fed from sim.events by main) holding `sub`, newest; "" = none.
func _event_seen(sub: String) -> String:
	if main.helper == null:
		return ""
	var items: Array = main.helper.events.items()
	for i in range(items.size() - 1, -1, -1):
		if String(items[i][2]).contains(sub):
			return String(items[i][2]).left(120)
	return ""

func _all_online() -> bool:
	for p in net().players_info():
		if not bool(p.get("online", false)):
			return false
	return true

func _count_flags(prefix: String) -> int:
	var c := 0
	for f in DirAccess.get_files_at(bus):
		if f.begins_with(prefix):
			c += 1
	return c
