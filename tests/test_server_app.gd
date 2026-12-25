extends RefCounted
## Lane server-mode (sm-app-server): the server process (game/server_main.gd, `-- --server <world_id>`) and the
## title's Multiplayer > Run as server (game/main.gd run_server). The server runs in-process here: main gets its args
## in `server_argv` and a `server_quit` hook instead of quitting the test run; the title's spawn goes through
## `server_spawn`. The real two-process run (a headless server + a client joining it) is tools/cloud_server_win.sh.
## Uses only user://test_tmp/<pid>/server_app*/, fixed test keys and this process's own ports (NetPorts.own_port): never the player's key or name.

const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Contract = preload("res://ui/contract.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const ServerMain = preload("res://game/server_main.gd")
const Console = preload("res://ui/console.gd")
const Settings = preload("res://ui/settings.gd")

const KEY := "5e5e5e005e5e5e005e5e5e005e5e5e005e5e5e005e5e5e005e5e5e005e5e5e00"

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

## A port nobody listens on (never the game's own 41730).
static func free_port() -> int:
	return NetPorts.own_port()

## net/session.gd has this field (sm-net's server mode).
## A main that runs as a server: `args` are its user args (after --), its worlds under `dir`.
static func _server(t, dir: String, args: Array):
	var m = load("res://game/main.gd").new()
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	m.mp_key = KEY
	m.server_argv = args
	m.server_quit = func(_code: int): pass   # (server_main keeps the code in exit_code)
	t.root.add_child(m)
	return m

## A normal main (title up), its worlds under `dir`.
static func _game(t, dir: String):
	var m = load("res://game/main.gd").new()
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.mp_key = KEY
	m.host_port = free_port()
	m.title.remember_name = false   # never the player's saved name
	return m

static func _drop_server(t, m) -> void:
	if m == null:
		return
	if m.is_inside_tree():
		t.root.remove_child(m)   # (server_main._exit_tree saves a running world and lets the port go)
	m.free()

static func _end(m, was: int) -> void:
	m._srv_pid = 0
	m._server_unwatch()
	if m.net != null:
		m._net_close()
	Contract.unbind_net()
	Session.mp_ui = was
	for w in m.world_store.list_worlds():
		m.world_store.delete_world(String(w.id))
	m.queue_free()

static func _pump(sessions: Callable, done: Callable, ms: int, after := Callable()) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions.call():
			if x != null and is_instance_valid(x):
				x.tick(0.0)
		if after.is_valid():
			after.call()   # e.g. server_main._process: it runs after its session each frame (session priority -10)
		OS.delay_usec(500)

## n engine frames of a server in a synchronous test: its session polls, then server_main._process (their order).
static func _frames(s, n: int) -> void:
	for i in n:
		if s.net != null and is_instance_valid(s.net):
			s.net.tick(0.0)
		s._process(0.0)

func test_server_app_args(t) -> void:
	t.check(ServerMain.wanted(["--server", "w"]) and ServerMain.wanted(["--server=w"]) and not ServerMain.wanted(["--mp"]) and not ServerMain.wanted([]),
		"--server (or --server=<id>) in the user args makes a server")
	t.check(ServerMain.server_id(["--port=5", "--server", "my-world"]) == "my-world" and ServerMain.server_id(["--server=w2"]) == "w2"
		and ServerMain.server_id(["--server", "--port=5"]) == "", "the world id follows --server")
	t.check(ServerMain.opt(["--name=Ann B", "--port=41801"], "port") == "41801" and ServerMain.opt(["--name=Ann B"], "name") == "Ann B"
		and ServerMain.opt([], "civ") == "", "--<name>=<value> options")
	var Main = load("res://game/main.gd")
	var dev: Array = Main.server_args("w1", "Ann", "Ann Folk", 41801, 1, false, "C:/games/colony/")
	t.check(dev == ["--path", "C:/games/colony", "--headless", "--", "--server", "w1", "--name=Ann", "--civ=Ann Folk", "--port=41801"],
		"editor build: the project's path, headless, the world, names and port (%s)" % [dev])
	var ex: Array = Main.server_args("w1", "Ann", "Ann Folk", 41801, 3, true, "res://")
	t.check(ex == ["--headless", "--", "--server", "w1", "--name=Ann", "--civ=Ann Folk", "--port=41801", "--profile=3"],
		"exported build: no --path; this copy's --profile goes along (%s)" % [ex])
	t.check(ServerMain.READY_LINE % [41801, "w1", "ABCD-EFGH"] == "COLONY SERVER READY port=41801 world=w1 code=ABCD-EFGH", "the READY line")

## A world with only its meta (as Create leaves it) lands, is saved, and is hosted as a server; Stop saves and exits 0;
## a second server on it loads that save and keeps its invite code.
func scene_test_server_app_lands_hosts_stops(t) -> void:
	var dir := _tmp(t) + "server_app_land/"
	var store = WorldStore.new(dir + "worlds/")
	var meta: Dictionary = store.create_world("Srv Land", 2468, Defs.Difficulty.CHILL, "")
	var id := String(meta.get("id", ""))
	t.check(id != "" and not store.has_save(id), "a meta-only world (%s)" % id)
	var port := free_port()
	var m = _server(t, dir, ["--server", id, "--port=%d" % port, "--name=Admin", "--civ=Testers"])
	var s = m.server
	t.check(s != null and m.title == null and m.hud == null and not m.is_processing(), "main handed over to the server: no title, HUD or game loop")
	if s == null:
		_drop_server(t, m)
		return
	t.check(s.state == "ready" and s.exit_code == -1 and s.why == "", "the server is up (state %s, exit %d, why '%s')" % [s.state, s.exit_code, s.why])
	if s.net == null:
		_drop_server(t, m)
		store.delete_world(id)
		return
	s.net.log_lines = false
	t.check(String(s.net.role) == "host" and m.net == s.net, "its session hosts (role %s)" % s.net.role)
	t.check(bool(s.net.server) and int(s.net.my_pid) == -1, "server mode: the server plays no colony (my_pid %d)" % s.net.my_pid)
	t.check(String(s.net.my_name) == "Admin" and String(s.net.my_civ) == "Testers", "colony 0's names from --name / --civ")
	t.check(Session.port_problem(port) != "", "it listens on --port %d" % port)
	t.check(s.ready_line == "COLONY SERVER READY port=%d world=%s code=%s" % [port, id, s.net.code], "READY line: %s" % s.ready_line)
	t.check(not s.ready_line.contains(KEY) and not s.ready_line.contains(KEY.substr(0, 8)), "the READY line never shows the key")
	t.check(store.has_save(id) and s.saves == 1 and s.save_error == "", "the new world was saved before hosting")
	var back = Sim.new()
	t.check(store.load_sim(id, back) == "" and back.seed == 2468, "the saved world loads (seed %d)" % back.seed)
	t.check(FileAccess.file_exists(store.world_dir(id) + "mp.json"), "mp.json next to the world's save")
	t.check(m.sim == s.sim and m.world_id == id and not bool(s.sim.paused), "main.sim / world_id are the server's world, not paused")
	# a new invite code (a ban makes one too) must not leave the dead one in ready_line (join-3)
	var first := String(s.net.code)
	s.net.rotate_code()
	_frames(s, 1)
	t.check(String(s.net.code) != first and not s.ready_line.contains(first) and s.ready_line == ServerMain.READY_LINE % [port, id, s.net.code]
		and s._shown_code == String(s.net.code), "after a new code: %s" % s.ready_line)
	t.check(ServerMain.CODE_LINE % ["w1", "ABCD-EFGH"] == "COLONY SERVER NEW CODE world=w1 code=ABCD-EFGH", "the line it prints")
	var code := String(s.net.code)
	# Stop (the admin's Stop server: the session's stop_requested; else server_main.stop()).
	if s.net.has_method("stop_server"):
		t.check(String(s.net.stop_server()) == "", "Stop server accepted")
	else:
		s.stop()
	t.check(s.state == "stopping" and s.exit_code == -1, "Stop waits for the session to send the refusals (state %s)" % s.state)
	_frames(s, 2)
	t.check(s.state == "stopping", "still flushing after 2 more frames' polls (state %s)" % s.state)
	_frames(s, 1)
	t.check(s.state == "done" and s.exit_code == ServerMain.EXIT_OK and s.saves == 2 and s.save_error == "",
		"Stop saves, closes and quits 0 (state %s, exit %d, saves %d)" % [s.state, s.exit_code, s.saves])
	t.check(Session.port_problem(port) == "", "the port is free again")
	_drop_server(t, m)
	# Again: the saved world loads (no new landing) and keeps its invite code.
	var m2 = _server(t, dir, ["--server=" + id, "--port=%d" % port])
	var s2 = m2.server
	t.check(s2 != null and s2.state == "ready" and s2.saves == 0 and s2.sim.seed == 2468, "a second run loads the save (state %s)" % (s2.state if s2 != null else "none"))
	if s2 != null and s2.net != null:
		s2.net.log_lines = false
		t.check(String(s2.net.code) == code, "the invite code is kept (%s)" % s2.net.code)
		t.root.remove_child(m2)   # leaving the tree while hosting: saves and lets the port go
		t.check(s2.saves == 1 and s2.state == "done" and Session.port_problem(port) == "", "closing a running server saves it (saves %d)" % s2.saves)
	_drop_server(t, m2)
	store.delete_world(id)

## A new world on a server starts with the shared clock and the old storms, while a new single-player world has the real
## sun and live weather; the new-world settings are put back, and a save keeps the sky it has.
func scene_test_server_app_new_world_sky(t) -> void:
	var dir := _tmp(t) + "server_app_sky/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Sky", 8642, Defs.Difficulty.CHILL, "").get("id", ""))
	var port := free_port()
	var sun: bool = Sim.sun_new_worlds
	var wx: bool = Sim.weather_new_worlds
	var m = _server(t, dir, ["--server", id, "--port=%d" % port])
	var s = m.server
	t.check(s != null and s.state == "ready" and s.sim != null, "the server is up")
	if s == null or s.sim == null:
		_drop_server(t, m)
		store.delete_world(id)
		return
	if s.net != null:
		s.net.log_lines = false
	t.check(not s.sim.sun_on and not s.sim.sun_pending, "a new server world: the real sun is off")
	t.check(not s.sim.weather_on and not s.sim.wx_pending, "a new server world: live weather is off")
	t.check(Sim.sun_new_worlds == sun and Sim.weather_new_worlds == wx, "the new-world settings are back as they were")
	var one = load("res://game/main.gd").new_sim(8642, Defs.Difficulty.CHILL)
	t.check(one.sun_on and one.weather_on, "a new single-player world has both (sun %s, weather %s)" % [one.sun_on, one.weather_on])
	_drop_server(t, m)
	var back = Sim.new()
	t.check(store.load_sim(id, back) == "" and not back.sun_on and not back.weather_on, "the server's save has both off too")
	# To turn both on for that world its owner stops the server, opens the world in the game, types both and saves.
	for line in ["/sun on", "/weather on"]:
		var r: Dictionary = Console.parse(line, back.tick, back.seed, true, back)
		t.check(r.cmd is Dictionary and not r.error, "%s is a command (%s)" % [line, r.reply])
		if r.cmd is Dictionary:
			back.enqueue(r.cmd)
	for i in 3:
		back.step()
	t.check(store.save_sim(id, back, Settings.VERSION) == "", "saved after both were typed")
	m = _server(t, dir, ["--server", id, "--port=%d" % port])
	s = m.server
	t.check(s != null and s.state == "ready" and s.sim != null and (s.sim.sun_on or s.sim.sun_pending) and (s.sim.weather_on or s.sim.wx_pending),
		"the server goes on with the sun and live weather on or coming on")
	if s != null and s.net != null:
		s.net.log_lines = false
	_drop_server(t, m)
	# A world that was saved with both on (played alone first) is hosted as it was saved.
	var id2 := String(store.create_world("Srv Sky On", 8642, Defs.Difficulty.CHILL, "").get("id", ""))
	t.check(store.save_sim(id2, one, Settings.VERSION) == "", "the single-player world is saved")
	m = _server(t, dir, ["--server", id2, "--port=%d" % port])
	s = m.server
	t.check(s != null and s.state == "ready" and s.sim != null and s.sim.sun_on and s.sim.weather_on, "a save with both on is hosted with both on")
	if s != null and s.net != null:
		s.net.log_lines = false
	_drop_server(t, m)
	store.delete_world(id)
	store.delete_world(id2)

## Every way it can't start says why on one line and quits with its code: port busy 2, no world 3, bad --port 4.
func scene_test_server_app_start_failures(t) -> void:
	var dir := _tmp(t) + "server_app_fail/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Fail", 1111, Defs.Difficulty.CHILL, "").get("id", ""))
	var port := free_port()
	var hold := TCPServer.new()
	t.check(hold.listen(port, "127.0.0.1") == OK, "the test holds port %d" % port)
	var m = _server(t, dir, ["--server", id, "--port=%d" % port])
	var s = m.server
	t.check(s.state == "failed" and s.exit_code == ServerMain.EXIT_PORT and s.net == null and s.why == Session.port_problem(port),
		"port busy: exit 2 with the port line (exit %d, '%s')" % [s.exit_code, s.why])
	t.check(not store.has_save(id), "a busy port lands nothing")
	_drop_server(t, m)
	hold.stop()
	m = _server(t, dir, ["--server", "no-such-world", "--port=%d" % port])
	t.check(m.server.exit_code == ServerMain.EXIT_WORLD and m.server.why.contains("no-such-world"), "no such world: exit 3 ('%s')" % m.server.why)
	_drop_server(t, m)
	m = _server(t, dir, ["--server", "--port=%d" % port])
	t.check(m.server.exit_code == ServerMain.EXIT_WORLD, "no world id: exit 3")
	_drop_server(t, m)
	m = _server(t, dir, ["--server", id, "--port=abc"])
	t.check(m.server.exit_code == ServerMain.EXIT_HOST and m.server.why.contains("--port=abc"), "a bad --port: exit 4 ('%s')" % m.server.why)
	_drop_server(t, m)
	store.delete_world(id)

## Title > Multiplayer > Run as server: names first (never hosted), then the server process is started with this
## copy's arguments (never a key), the Host column says it is starting, retries while it starts, and says every failure.
func scene_test_server_app_title_spawn(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _game(t, _tmp(t) + "server_app_spawn/")
	var id := String(m.world_store.create_world("Spawn World", 1357, Defs.Difficulty.CHILL, "").get("id", ""))
	var calls: Array = []
	m.server_spawn = func(exe: String, args: Array) -> int:
		calls.append([exe, args])
		return 4242
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	t.check(m.title._server_btn != null and not m.title._server_btn.disabled and m.title._server_btn.text == "Host as a server",
		"Host as a server is on the Host column, enabled with a world selected")
	t.check(m.title.server_selected() and m.title.current_page() == "names", "a never-hosted world asks for names first (page %s)" % m.title.current_page())
	m.title._join_name.text = "Hosty"
	m.title._name_changed("Hosty")
	t.check(m.title.names_continue(), "names Continue accepted")
	t.check(calls.size() == 1, "the server process was started once (%d)" % calls.size())
	if calls.size() != 1:
		_end(m, was)
		return
	var args: Array = calls[0][1]
	t.check(String(calls[0][0]) == OS.get_executable_path(), "this game's own executable")
	var tail: Array = args.slice(args.find("--"))
	t.check(args.has("--headless") and tail.slice(0, 3) == ["--", "--server", id] and tail.has("--port=%d" % m.host_port)
		and tail.has("--civ=" + m.title.host_civ), "args: headless, --server <id>, the names page's civ, the port (%s)" % [args])
	t.check(args.has("--path") == not OS.has_feature("template"), "--path only when not exported")
	var leak := false
	for a in args:
		leak = leak or String(a).contains(KEY) or String(a).contains(KEY.substr(0, 8))
	t.check(not leak, "no key in the arguments")
	t.check(not m.world_store.has_save(id) and not m.playing and m.title.visible, "the title lands nothing itself (the server does)")
	t.check(m._srv_pid == 4242 and m.net != null and String(m.net.role) == "client", "joining 127.0.0.1:%d" % m.host_port)
	t.check(m.title._host_label.text == "Starting the server..." and m.title._host_label.visible, "Host column: '%s'" % m.title._host_label.text)
	t.check(m.title.names_continue() and calls.size() == 1 and m.title._host_label.text == "Starting the server...",
		"Continue again while it starts: no second server")
	if m.net != null:
		m.net.log_lines = false
	# Nothing listens there: the join fails, and is tried again while the server starts.
	_pump(func(): return [m.net], func(): return m.net == null, 6000)
	t.check(m.net == null and m._srv_pid == 4242 and m._srv_retry_at > 0, "an unreachable server is tried again (pid %d)" % m._srv_pid)
	t.check(m.title._host_label.text == "Starting the server...", "no 'Could not reach' flash while it starts ('%s')" % m.title._host_label.text)
	m._srv_retry_at = 0
	m._server_watch()
	t.check(m.net != null and String(m.net.role) == "client", "the next try")
	if m.net != null:
		m.net.log_lines = false
	m._srv_until = 0   # 20 s gone
	_pump(func(): return [m.net], func(): return m.net == null, 6000)
	t.check(m._srv_pid == 0 and m.net == null and m.title._host_label.text.contains("did not open"),
		"after 20 s it gives up and says so ('%s')" % m.title._host_label.text)
	# A process that would not start, and a busy port.
	m.server_spawn = func(_exe: String, _args: Array) -> int: return -1
	m.run_server(id)
	t.check(m.title._host_label.text == "Could not start the server." and m.net == null, "a failed start says so ('%s')" % m.title._host_label.text)
	var hold := TCPServer.new()
	hold.listen(m.host_port, "127.0.0.1")
	calls.clear()
	m.server_spawn = func(exe: String, args2: Array) -> int:
		calls.append([exe, args2])
		return 1
	m.run_server(id)
	t.check(calls.is_empty() and m.title._host_label.text == Session.port_problem(m.host_port), "a busy port starts nothing and says why ('%s')" % m.title._host_label.text)
	hold.stop()
	_end(m, was)

## The whole Run as server flow with the server in this process: the title's join gets colony 0 (this install's key)
## as the server's admin; Stop server saves, ends the server with 0 and sends the player back to the title.
func scene_test_server_app_title_joins(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var dir := _tmp(t) + "server_app_join/"
	var m = _game(t, dir)
	var id := String(m.world_store.create_world("Joined World", 9753, Defs.Difficulty.CHILL, "").get("id", ""))
	var holder: Array = []
	m.server_spawn = func(_exe: String, args: Array) -> int:
		holder.append(_server(t, dir, args.slice(args.find("--") + 1)))
		return 777
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	m.title.server_selected()
	m.title._join_name.text = "Hosty"
	m.title._name_changed("Hosty")
	m.title.names_continue()
	t.check(holder.size() == 1 and holder[0].server != null and holder[0].server.state == "ready", "the server started")
	if holder.size() != 1 or holder[0].server == null or holder[0].server.net == null:
		for x in holder:
			_drop_server(t, x)
		_end(m, was)
		return
	var srv = holder[0].server
	srv.net.log_lines = false
	srv.net.ls.pace = false   # turns every tick (tick(0.0) has no frame time), as tests/test_server_mode.gd does
	if m.net != null:
		m.net.log_lines = false
	_pump(func(): return [srv.net, m.net], func(): return m.playing or m._srv_pid == 0, 15000)
	t.check(m.playing and not m.title.visible and m.net != null, "the title's join is in the world (label '%s')" % m.title._host_label.text)
	if m.playing and m.net != null:
		t.check(String(m.net.role) == "client" and int(m.net.my_pid) == 0, "this install's key plays colony 0 (pid %d)" % m.net.my_pid)
		if m.net.has_method("is_admin"):
			t.check(bool(m.net.is_admin()), "and is the server's admin")
		t.check(m.sim != null and m.sim.seed == 9753 and m.world_store.has_save(id), "the server's world (seed %d), saved by the server" % (m.sim.seed if m.sim != null else -1))
		t.check(m._srv_pid == 0 and m.net.ended.is_connected(m._net_ended) and not m.net.ended.is_connected(m._server_ended),
			"handed over to the normal joined-world handlers")
		t.check(Contract.session() == m.net, "the join is MY session")
		# The admin is a joined player here, so the console refuses both (HOST.md says how a server's owner turns them on).
		for line in ["/sun on", "/weather on"]:
			t.check(String(Console.parse(line, m.sim.tick, m.sim.seed, m.console._is_host(), m.sim).reply) == Console.HOST_ONLY, "%s is refused on a joined server" % line)
		if m.net.has_method("stop_server"):
			t.check(String(m.net.stop_server()) == "", "Stop server asked")
			_pump(func(): return [srv.net, m.net], func(): return srv.state == "done" and m.net == null, 8000, func(): srv._process(0.0))
			t.check(srv.state == "done" and srv.exit_code == ServerMain.EXIT_OK and srv.save_error == "", "the server saved and quit 0 (state %s)" % srv.state)
			t.check(not m.playing and m.net == null and m.title.visible, "the player is back on the title")
	_drop_server(t, holder[0])
	_end(m, was)

## Lane sm2-net (b): Stop never quits inside the session's tick: a joined player gets "The server was stopped." (the
## refusal, not a lost connection), and the server quits only on the 3rd frame (2 full session polls after the Stop).
func scene_test_server_app_stop_flushes(t) -> void:
	var dir := _tmp(t) + "server_app_flush/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Flush", 1357, Defs.Difficulty.CHILL, "").get("id", ""))
	var port := free_port()
	var m = _server(t, dir, ["--server", id, "--port=%d" % port])
	var s = m.server
	t.check(s != null and s.net != null and s.state == "ready", "the server is up")
	if s == null or s.net == null:
		_drop_server(t, m)
		store.delete_world(id)
		return
	s.net.log_lines = false
	s.net.ls.pace = false
	var c = Session.new()
	c.log_lines = false
	c.key_override = "flush-sam-key-0123456789abcdef"
	c.ls.pace = false
	var got := [""]
	var landed := [false]
	c.ended.connect(func(w: String): got[0] = w)
	c.attached.connect(func(_s, _f): landed[0] = true)
	t.check(String(c.start_join("ws://127.0.0.1:%d" % port, String(s.net.code), "Sam", "", "")) == "", "Sam joins")
	_pump(func(): return [s.net, c], func(): return landed[0] or got[0] != "", 8000)
	t.check(landed[0], "Sam is in the world ('%s')" % got[0])
	t.check(String(s.net.stop_server()) == "" and s.state == "stopping", "Stop: the server is stopping (state %s)" % s.state)
	var frames := 0
	while s.state == "stopping" and frames < 50:
		s.net.tick(0.0)   # (engine order: the session, priority -10, then server_main)
		c.tick(0.0)
		s._process(0.0)
		frames += 1
		OS.delay_usec(500)
	t.check(s.state == "done" and s.exit_code == ServerMain.EXIT_OK and frames == 3,
		"it quit 0 on the 3rd frame after Stop (frames %d, state %s)" % [frames, s.state])
	_pump(func(): return [c], func(): return got[0] != "", 3000)
	t.check(got[0] == "The server was stopped.", "Sam got the refusal, not a lost connection: '%s'" % got[0])
	c.close()
	c.free()
	_drop_server(t, m)
	store.delete_world(id)
