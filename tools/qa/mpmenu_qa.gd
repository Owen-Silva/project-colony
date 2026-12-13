extends SceneTree
## Lane v021-mp-menu click-through QA: the simpler Multiplayer page, leaving and coming back to your own server, the
## pause menu's labels per role, the quit questions, and a reason banner for every disconnect and failed join.
## Presses the REAL controls (buttons clicked, codes typed, Esc pressed); the only shortcuts are fixtures: a world made
## through the store, an in-process host Session for the kick / host-closed / wrong-code cases (its kick and close are
## the host's own calls), the join URL through COLONY_MP_URL, and the version setting changed for the mismatch case.
##   xvfb-run ... godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/mpmenu_qa.gd -- --out=shots
## The server is a REAL second process (Host as a server spawns this Godot with --headless -- --server <id>).
## Prints MPMENU PASS / FAIL lines, "MPMENU SUMMARY pass=N fail=M" and "MPMENU GATE OK" only when fail=0.

const QA = preload("res://tools/qa/qa_lib.gd")
const Session = preload("res://net/session.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const WorldLock = preload("res://game/world_lock.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Names = preload("res://sim/names.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			if (why + code).contains("res://game/audio/") or (why + code).contains(".ogg"):
				return
			count += 1
			print("MPMENU error: %s:%d: %s" % [file, line, why if why != "" else code])

const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1024, 600)]

var main
var qa
var out := "shots"
var fails := 0
var passes := 0
var _errs := Errs.new()
var _quits := 0          # main.game_quit calls (the title's Quit / the quit question's answers)
var _host                # the in-process host Session (wrong code, kick, host closed)
var _guest               # the in-process guest Session (the host's N-players question)
var _world := ""         # the world run as a server
const PLANET := "Kestrel Deep"   # lane v021-names: Harbor's saved (rerolled/typed) planet name, never the seed's
const HOST_PLANET := "Amber Hollow"   # lane v021-names: the in-process host's saved planet name (its seed 31337's is not)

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
	main.game_quit = func() -> void: _quits += 1
	_run.call_deferred()

func check(what: String, ok: bool, detail: String = "") -> bool:
	if ok:
		passes += 1
		print("MPMENU PASS %s %s" % [what, detail])
	else:
		fails += 1
		print("MPMENU FAIL %s %s" % [what, detail])
	return ok

func _run() -> void:
	await qa.frames(30)
	await qa.set_window(SIZES[0])
	Session.save_name("Owen")
	var steps := [_step_host_banners, _step_unreachable, _step_server, _step_version, _step_join_and_stop_leave,
		_step_title_stop, _step_quit_question, _step_host_players]
	for s in steps:
		await s.call()
		await _settle()
	_cleanup()
	check("no script errors", _errs.count == 0, "errors %d" % _errs.count)
	print("MPMENU SUMMARY pass=%d fail=%d" % [passes, fails])
	if fails == 0:
		print("MPMENU GATE OK")
	quit(0 if fails == 0 else 1)

# --- Steps ---------------------------------------------------------------------------------------

## An in-process host: a wrong code, then the right one (names first), the guest's pause menu, Leave (no banner),
## Rejoin + kick, Rejoin + the host closing.
func _step_host_banners() -> void:
	var s = Sim.new()
	s.new_game(31337)
	_host = Session.new()
	_host.log_lines = false
	_host.key_override = "qa-mpmenu-host-0123456789abcdef"
	_host.players_path = "user://qa_mpmenu_players.json"
	_host.world_name = HOST_PLANET     # as main.host_world: the host's meta name goes out in every welcome
	root.add_child(_host)
	var err: String = NetPorts.start_host(_host, s, "Hosty")
	if not check("in-process host listens", err == "", err):
		return
	OS.set_environment("COLONY_MP_URL", "ws://127.0.0.1:%d" % NetPorts.port_of(_host))
	# wrong code
	await _mp_page()
	check("a fresh page has no banner", main.title.banner_text() == "", main.title.banner_text())
	await _three("mp_page")
	await _join_code("AAAA-AAAA")
	var ok: bool = await qa.until(func(): return main.title.banner_text() != "", 10.0)
	check("wrong code: banner", ok and main.title.banner_text() == "Wrong invite code.", "'%s'" % main.title.banner_text())
	await qa.shot("banner_wrong_code")
	# the right code: names, then in
	await _join_code(String(_host.code))
	await _names("Sam")
	ok = await _wait_playing(20.0)
	check("right code: in the world as a guest", ok and main.menu_role() == "guest", "role %s" % main.menu_role())
	if not ok:
		return
	var q: Button = await _pause()
	var sl = qa.node("StopLeaveButton", null, false)
	check("guest pause: 'Leave'", q != null and q.text == "Leave", "'%s'" % (q.text if q != null else "none"))
	check("guest pause: no Stop server & Leave", sl == null or not (sl as Control).is_visible_in_tree())
	await qa.shot("pause_guest")
	if q != null:
		await qa.click(q)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 10.0)
	check("Leave goes to the title", ok)
	check("Leave on purpose shows no banner", main.title.banner_text() == "", "'%s'" % main.title.banner_text())
	await _mp_page()
	await _recent_name("guest left", HOST_PLANET, 31337)
	# Rejoin, then the host kicks me
	if await _rejoin():
		var pid := _guest_pid(_host)
		check("the host sees me", pid > 0, "pid %d" % pid)
		_host.kick(pid)
		ok = await qa.until(func(): return main.title.visible and main.title.banner_text() != "", 10.0)
		check("kicked: banner", ok and main.title.banner_text() == "You were kicked.", "'%s'" % main.title.banner_text())
		check("kicked: back on the Multiplayer page", main.title.current_page() == "multiplayer", main.title.current_page())
		await qa.shot("banner_kicked")
	# Rejoin, then the host closes the world
	if await _rejoin():
		_host.close()
		ok = await qa.until(func(): return main.title.visible and main.title.banner_text() != "", 10.0)
		check("host closed: banner", ok and main.title.banner_text() == "The host closed the world.",
			"'%s'" % main.title.banner_text())
		await qa.shot("banner_host_closed")
	_host.close()
	_host.queue_free()
	_host = null

## Nothing listens on the port: the banner says the host could not be reached.
func _step_unreachable() -> void:
	OS.set_environment("COLONY_MP_URL", "ws://127.0.0.1:%d" % NetPorts.os_port())
	await _mp_page()
	await _join_code("ABCD-2345")
	var ok: bool = await qa.until(func(): return main.title.banner_text() != "", 15.0)
	var b: String = main.title.banner_text()
	check("unreachable: banner", ok and (b == Session.UNREACHABLE or b == Session.TIMED_OUT), "'%s'" % b)
	await qa.shot("banner_unreachable")

## Host as a server (a REAL second process), names first, in as its admin, the admin's pause menu, Leave, and the
## world shows Running with Join + Stop server (never Host) at 3 sizes.
func _step_server() -> void:
	check("the typed planet name is not the seed's", PLANET != Names.planet_name(4242), Names.planet_name(4242))
	_world = String(main.world_store.create_world("Harbor", 4242, Defs.Difficulty.CHILL, PLANET).get("id", ""))
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	if not await _select(_world):
		return
	var sb = qa.node("RunAsServer")
	check("Host as a server button", sb != null and (sb as Button).text == "Host as a server",
		"'%s'" % ((sb as Button).text if sb != null else "none"))
	if sb == null:
		return
	await qa.click(sb)
	await _names("Owen")
	var ok: bool = await _wait_playing(60.0)
	check("Host as a server: in as its admin", ok and main.menu_role() == "admin", "role %s pid %d" % [main.menu_role(), main._srv_own])
	if not ok:
		return
	check("the server is a real process", main._srv_own > 0 and OS.is_process_running(main._srv_own), "pid %d" % main._srv_own)
	# lane v021-names: one world, one name: the server sends its saved planet name; the joined HUD shows it
	check("in the world: the HUD's planet is the saved name", String(main.planet_name) == PLANET, "'%s'" % main.planet_name)
	var wt: String = String(main.net.world_title()) if main.net != null and main.net.has_method("world_title") else ""
	check("in the world: world_title() is the saved name", wt == PLANET, "'%s'" % wt)
	var q: Button = await _pause()
	var sl = qa.node("StopLeaveButton")
	check("admin pause: 'Leave (server keeps running)'", q != null and q.text == "Leave (server keeps running)",
		"'%s'" % (q.text if q != null else "none"))
	check("admin pause: 'Stop server & Leave'", sl != null and (sl as Button).text == "Stop server & Leave")
	await qa.shot("pause_admin")
	if q != null:
		await qa.click(q)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 10.0)
	check("admin Leave goes to the title", ok)
	check("admin Leave shows no banner", main.title.banner_text() == "", "'%s'" % main.title.banner_text())
	check("the server keeps running", _held(), str(WorldLock.holder(main.world_store.world_dir(_world))))
	await _mp_page()
	await _running_page("left the server")
	await _three("mp_running")
	await qa.set_window(SIZES[1])                # lane v021-names: the Running tag at 1920x1080 too
	await qa.frames(6)
	var row1920 = qa.node("Host_" + _world)
	_tag_size("1920x1080", row1920.find_child("RunningTag", true, false) if row1920 != null else null, row1920)
	await qa.shot("mp_running_tag_1920x1080")
	await qa.set_window(SIZES[0])

## A different game version: the server refuses and the banner says why.
func _step_version() -> void:
	if not _held():
		check("version: needs the running server", false)
		return
	var port: int = int(WorldLock.holder(main.world_store.world_dir(_world)).get("port", 0))
	OS.set_environment("COLONY_MP_URL", "ws://127.0.0.1:%d" % port)
	var was = ProjectSettings.get_setting("application/config/version")
	ProjectSettings.set_setting("application/config/version", "9.9.9")
	await _mp_page()
	await _join_code("ABCD-2345")
	var ok: bool = await qa.until(func(): return main.title.banner_text() != "", 15.0)
	ProjectSettings.set_setting("application/config/version", was)
	var b: String = main.title.banner_text()
	check("version mismatch: banner", ok and b != "" and b != "Wrong invite code." and b != Session.UNREACHABLE
		and (b.contains("9.9.9") or b.findn("version") >= 0 or b.findn("update") >= 0), "'%s'" % b)
	await qa.shot("banner_version")
	check("the server still runs after a refused join", _held())

## The Running world's Join gets me back in; Stop server & Leave stops it (no banner) and the page shows Host again.
func _step_join_and_stop_leave() -> void:
	if not _held():
		check("join: needs the running server", false)
		return
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	await _select(_world)
	var hb = qa.node("HostSelectedWorld")
	check("Running world: the primary button is Join", hb != null and (hb as Button).text == "Join",
		"'%s'" % ((hb as Button).text if hb != null else "none"))
	if hb == null:
		return
	await qa.click(hb)
	var ok: bool = await _wait_playing(30.0)
	check("Join: back in as the admin", ok and main.menu_role() == "admin", "role %s" % main.menu_role())
	if not ok:
		return
	await _pause()
	var sl = qa.node("StopLeaveButton")
	if not check("Stop server & Leave shows", sl != null):
		return
	await qa.click(sl)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 15.0)
	check("Stop server & Leave goes to the title", ok)
	check("Stop server & Leave shows no banner", main.title.banner_text() == "", "'%s'" % main.title.banner_text())
	ok = await qa.until(func(): return not _held(), 15.0)
	check("the server stopped and let the world go", ok, str(WorldLock.holder(main.world_store.world_dir(_world))))
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	await _select(_world)
	await _stopped_page("after Stop server & Leave")
	await qa.shot("mp_after_stop_leave")

## Host as a server again (hosted before: no names), Leave, then the title's Stop server button.
func _step_title_stop() -> void:
	if not await _start_server_and_leave("title stop"):
		return
	await _mp_page()
	await _running_page("before Stop server")
	var st = qa.node("StopServer")
	if not check("Stop server button shows", st != null):
		return
	await qa.click(st)
	var ok: bool = await qa.until(func(): return not _held(), 15.0)
	check("title Stop server: the server let the world go", ok)
	ok = await qa.until(func(): return _host_status() == "Server stopped.", 10.0)
	check("title Stop server: 'Server stopped.'", ok, "'%s'" % _host_status())
	await _stopped_page("after the title's Stop server")
	await qa.shot("mp_after_title_stop")

## The title's Quit while my server runs: the question at 3 sizes; Esc stays; Keep it running quits and leaves it;
## Stop it stops it, then quits.
func _step_quit_question() -> void:
	if not await _start_server_and_leave("quit question"):
		return
	await _home()
	var qb: Button = qa.button("Quit")
	if not check("title Quit button", qb != null):
		return
	await qa.click(qb)
	await qa.frames(4)
	var c = main.mp_confirm
	var t: String = c.title_label.text if c != null else ""
	check("Quit asks while my server runs", c != null and c.is_open() and t == "Harbor is still running as a server",
		"'%s'" % t)
	check("the answers are Stop it / Keep it running", c != null and c.yes_btn.text == "Stop it" and c.no_btn.text == "Keep it running")
	check("nothing quit yet", _quits == 0, "quits %d" % _quits)
	await _three("quit_question", c.panel if c != null else null)
	await qa.tap(KEY_ESCAPE)
	await qa.frames(3)
	check("Esc closes the question and stays", not c.is_open() and _quits == 0 and _held(), "quits %d" % _quits)
	await qa.click(qa.button("Quit"))
	await qa.frames(4)
	if c.is_open():
		await qa.click(c.no_btn)
	await qa.frames(4)
	check("Keep it running: quits, server still runs", _quits == 1 and _held(), "quits %d held %s" % [_quits, _held()])
	await qa.click(qa.button("Quit"))
	await qa.frames(4)
	check("asks again while it still runs", c.is_open())
	if c.is_open():
		await qa.click(c.yes_btn)
	var ok: bool = await qa.until(func(): return _quits == 2, 20.0)
	check("Stop it: quits after the server stops", ok, "quits %d" % _quits)
	ok = await qa.until(func(): return not _held(), 15.0)
	check("Stop it: the server let the world go", ok)

## Hosting in this game with a friend in: Save & Quit asks first; Cancel stays; Save & Quit closes it for them.
func _step_host_players() -> void:
	main.host_port = NetPorts.os_port()
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	await _select(_world)
	var hb = qa.node("HostSelectedWorld")
	check("a stopped world's primary button is Host", hb != null and (hb as Button).text == "Host",
		"'%s'" % ((hb as Button).text if hb != null else "none"))
	if hb == null:
		return
	await qa.click(hb)
	var ok: bool = await _wait_playing(20.0)
	check("Host: in as the host", ok and main.menu_role() == "host", "role %s" % main.menu_role())
	if not ok:
		return
	var q: Button = await _pause()
	check("host pause: 'Save & Quit to Title'", q != null and q.text == "Save & Quit to Title", "'%s'" % (q.text if q != null else "none"))
	await qa.esc_clear()
	check("alone: no question to ask", main.quit_players() == 0)
	_guest = Session.new()
	_guest.log_lines = false
	_guest.key_override = "qa-mpmenu-guest-0123456789abcdef"
	var gone := [""]
	_guest.ended.connect(func(w): gone[0] = w)
	root.add_child(_guest)
	_guest.start_join("ws://127.0.0.1:%d" % main.host_port, String(main.net.code), "Guesty")
	ok = await qa.until(func(): return main.quit_players() == 1, 20.0)
	if not check("a friend joined", ok, "players %d" % main.quit_players()):
		return
	q = await _pause()
	if q != null:
		await qa.click(q)
	await qa.frames(4)
	var c = main.mp_confirm
	check("Save & Quit asks: '1 player is in this world.'", c.is_open() and c.title_label.text == "1 player is in this world."
		and c.body_label.text == "Quitting saves and closes it for everyone.", "'%s'" % c.title_label.text)
	check("the answers are Save & Quit / Cancel", c.yes_btn.text == "Save & Quit" and c.no_btn.text == "Cancel")
	await _three("host_players_question", c.panel)
	await qa.click(c.no_btn)
	await qa.frames(4)
	check("Cancel stays in the world", main.playing and not c.is_open())
	q = qa.node("QuitButton") as Button
	if q == null:
		q = await _pause()
	if q != null:
		await qa.click(q)
	await qa.frames(4)
	if c.is_open():
		await qa.click(c.yes_btn)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 15.0)
	check("Save & Quit closes the world", ok)
	ok = await qa.until(func(): return gone[0] != "", 10.0)
	check("the friend is told the host closed it", ok and gone[0] == "The host closed the world.", "'%s'" % gone[0])

# --- Helpers ---------------------------------------------------------------------------------------

func _settle() -> void:
	await qa.frames(10)

func _cleanup() -> void:
	for s in [_host, _guest]:
		if s != null and is_instance_valid(s):
			s.close()
	if main._srv_own > 0 and OS.is_process_running(main._srv_own):
		print("MPMENU note: killing the server process %d left running" % main._srv_own)
		OS.kill(main._srv_own)

func _held() -> bool:
	return _world != "" and String(WorldLock.holder(main.world_store.world_dir(_world)).get("kind", "")) == "server"

func _host_status() -> String:
	var l = main.title.find_child("HostStatus", true, false)
	return String(l.text) if l != null and (l as Control).is_visible_in_tree() else ""

## The title's home page (Quit shows), through its Back buttons.
func _home() -> void:
	for i in 4:
		if qa.button("Quit") != null:
			return
		var bk: Button = qa.button("Back", main.title)
		if bk == null:
			break
		await qa.click(bk)
		await qa.frames(6)

## The title's Multiplayer page, through its real buttons.
func _mp_page() -> bool:
	for i in 5:
		if main.title.visible and main.title.current_page() == "multiplayer":
			return true
		var b: Button = qa.button("Multiplayer", main.title)
		if b == null:
			b = qa.button("Back", main.title)
		if b == null:
			break
		await qa.click(b)
		await qa.frames(6)
	return check("on the Multiplayer page", main.title.current_page() == "multiplayer", main.title.current_page())

## Type a code in the invite box and press Join.
func _join_code(code: String) -> void:
	await _mp_page()
	var e = qa.node("InviteCode")
	var j = qa.node("JoinaFriend")
	if not check("invite box and Join button", e != null and j != null and (j as Button).text == "Join"):
		return
	await qa.fill(e, code)
	await qa.click(j)
	await qa.frames(4)

## The names page (a world that does not know me yet): type a name, press Continue.
func _names(nm: String) -> void:
	var ok: bool = await qa.until(func(): return main.playing or main.title.current_page() == "names", 20.0)
	if not ok or main.playing:
		return
	await qa.frames(4)
	await qa.fill(main.title._join_name, nm)
	await qa.click(main.title._continue_btn)
	await qa.frames(4)

func _wait_playing(sec: float) -> bool:
	var ok: bool = await qa.until(func(): return main.playing and main.net != null, sec)
	await qa.frames(20)
	return ok

## Esc until the pause menu shows; its quit button.
func _pause() -> Button:
	for i in 5:
		var q = qa.node("QuitButton")
		if q != null:
			return q as Button
		await qa.tap(KEY_ESCAPE)
		await qa.frames(4)
	return qa.node("QuitButton") as Button

## The Recent list's Rejoin button; true once in the world.
func _rejoin() -> bool:
	await _mp_page()
	var rb: Button = qa.button("Rejoin", main.title, true)
	if not check("a Rejoin button", rb != null):
		return false
	await qa.click(rb)
	await _names("Sam")
	return check("Rejoin: in the world", await _wait_playing(20.0))

func _guest_pid(h) -> int:
	for p in h.players_info():
		if bool(p.get("online", false)) and not bool(p.get("me", false)):
			return int(p.get("pid", 0))
	return 0

## Click world id's row in the Host list.
func _select(id: String) -> bool:
	var row = qa.node("Host_" + id)
	if not check("the world's Host row", row != null, id):
		return false
	await qa.click(row)
	await qa.frames(4)
	return true

## Start world _world as a server from the title (hosted before: no names), get in, Leave.
func _start_server_and_leave(tag: String) -> bool:
	await _mp_page()
	main.title.refresh_hosts()
	await qa.frames(4)
	await _select(_world)
	var sb = qa.node("RunAsServer")
	if not check("%s: Host as a server shows" % tag, sb != null):
		return false
	await qa.click(sb)
	await _names("Owen")
	var ok: bool = await _wait_playing(60.0)
	if not check("%s: in as the admin" % tag, ok and main.menu_role() == "admin", "role %s" % main.menu_role()):
		return false
	var q: Button = await _pause()
	if q != null:
		await qa.click(q)
	ok = await qa.until(func(): return main.title.visible and not main.playing, 10.0)
	return check("%s: left, the server runs on" % tag, ok and _held())

## The page for a world that runs as a server: Running tag, Join (never Host), Stop server.
func _running_page(tag: String) -> void:
	main.title.refresh_hosts()
	await qa.frames(4)
	await _select(_world)
	var row = qa.node("Host_" + _world)
	var tag_n = row.find_child("RunningTag", true, false) if row != null else null
	check("%s: the world shows Running" % tag, tag_n != null and (tag_n as Control).is_visible_in_tree())
	var nw := 0.0
	if row != null:
		for l in row.find_children("*", "Label", true, false):
			if (l as Label).text == "Harbor":
				nw = (l as Label).size.x
	check("%s: the row still shows the world's name" % tag, nw >= 40.0, "name width %.0f" % nw)
	_tag_size(tag, tag_n, row)
	var hb = qa.node("HostSelectedWorld")
	check("%s: primary button is Join" % tag, hb != null and (hb as Button).text == "Join",
		"'%s'" % ((hb as Button).text if hb != null else "none"))
	check("%s: no Host button anywhere" % tag, qa.button("Host", main.title) == null)
	var st = qa.node("StopServer")
	check("%s: Stop server shows" % tag, st != null)
	var sv = qa.node("RunAsServer", null, false)
	check("%s: Host as a server is not offered" % tag, sv == null or not (sv as Control).is_visible_in_tree() or (sv as Button).disabled)

## Lane v021-names: the Running tag's text is as big as the row's name (the pixel font's 2x step, not the tiny 1x).
func _tag_size(tag: String, tag_n, row) -> void:
	var tl: Label = (tag_n as Node).get_child(0) as Label if tag_n != null and (tag_n as Node).get_child_count() > 0 else null
	var nl: Label = null
	if row != null:
		for l in row.find_children("*", "Label", true, false):
			if (l as Label).text == "Harbor":
				nl = l as Label
	if not check("%s: the Running tag and name labels" % tag, tl != null and nl != null):
		return
	var tf := tl.get_theme_font_size("font_size")
	var nf := nl.get_theme_font_size("font_size")
	check("%s: Running tag font %d >= row name font %d" % [tag, tf, nf], tf >= nf and tf >= 18, "tag %d name %d" % [tf, nf])
	var th := tl.get_theme_font("font").get_height(tf)
	var nh := nl.get_theme_font("font").get_height(nf)
	check("%s: Running tag text height %.0f >= name height %.0f" % [tag, th, nh], th >= nh - 0.5, "tag %.1f name %.1f" % [th, nh])

## Lane v021-names: the Recent row of a joined world shows the host's saved planet name, not the seed's.
func _recent_name(tag: String, planet: String, seed: int) -> void:
	check("%s: the host's planet name is not its seed's" % tag, planet != Names.planet_name(seed), Names.planet_name(seed))
	var found := false
	var txt := ""
	for b in main.title.find_children("Rejoin_*", "Button", true, false):
		var e = (b as Button).get_meta(&"rejoin", {})
		txt = (b as Button).text
		if String((e as Dictionary).get("world", "")) == planet:
			found = true
			check("%s: Recent row text shows '%s'" % [tag, planet], txt.contains(planet), "'%s'" % txt)
	check("%s: Recent has the saved planet name" % tag, found, "last row '%s'" % txt)
	for b in main.title.find_children("Rejoin_*", "Button", true, false):
		check("%s: no Recent row shows the seed's name" % tag, not String((b as Button).text).contains(Names.planet_name(seed)),
			"'%s'" % (b as Button).text)
	await qa.shot("mp_recent_real_name")

## The page for a world no server holds: no Running tag, Host again, no Stop server.
func _stopped_page(tag: String) -> void:
	main.title.refresh_hosts()
	await qa.frames(4)
	var row = qa.node("Host_" + _world)
	var tag_n = row.find_child("RunningTag", true, false) if row != null else null
	check("%s: no Running tag" % tag, tag_n == null or not (tag_n as Control).is_visible_in_tree())
	var hb = qa.node("HostSelectedWorld")
	check("%s: primary button is Host" % tag, hb != null and (hb as Button).text == "Host",
		"'%s'" % ((hb as Button).text if hb != null else "none"))
	check("%s: no Stop server" % tag, qa.node("StopServer") == null)

## Shots at the 3 sizes, each checked for controls past the window edge (from = what to check; null = the title).
func _three(name: String, from: Node = null) -> void:
	for sz in SIZES:
		await qa.set_window(sz)
		await qa.frames(6)
		_clip("%s %dx%d" % [name, sz.x, sz.y], from if from != null else main.title)
		await qa.shot("%s_%dx%d" % [name, sz.x, sz.y])
	await qa.set_window(SIZES[0])

func _clip(tag: String, from: Node) -> void:
	var vp := root.get_visible_rect().grow(1.0)
	var bad := []
	for n in from.find_children("*", "Control", true, false):
		var c := n as Control
		if c == null or not c.is_visible_in_tree() or not (c is Button or c is LineEdit or c is Label):
			continue
		if c is Label and (c as Label).text == "":
			continue
		if _in_scroll(c, from):
			continue
		var r: Rect2 = QA.rect_of(c)
		if not vp.encloses(r):
			bad.append("%s %s" % [c.name, r])
		elif c is Button and not (c as Button).clip_text and c.get_combined_minimum_size().x > c.size.x + 1.0:
			bad.append("%s squeezed" % c.name)
	check("%s: nothing clipped" % tag, bad.is_empty(), str(bad.slice(0, 6)))

func _in_scroll(c: Node, stop: Node) -> bool:
	var p := c.get_parent()
	while p != null and p != stop:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false
