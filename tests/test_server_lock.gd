extends RefCounted
## Lane sm2-lock: one process per world folder (game/world_lock.gd), the title's Join for a world a server runs, and
## the admin's quit stopping the server its game started. Patterns from tests/test_server_app.gd.
## "Another process" in-process: the lock holds this process's pid and WorldLock.own_pid pretends we are someone else.
## Not testable headless (said in the lane report): a real second process, taskkill /F of the game or the server, the
## Windows tasklist path (the suite runs on Linux: /proc), the window close (NOTIFICATION_WM_CLOSE_REQUEST ordering
## against the tree's auto quit, and the frames before the quit).

const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const Defs = preload("res://sim/defs.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const ServerMain = preload("res://game/server_main.gd")
const App = preload("res://tests/test_server_app.gd")

const OTHER := 999999999     # "we" are this pid while the lock holds the real one (= another live process)
const DEAD := 1073741823     # above any pid_max: no such process

static func _write(dir: String, l: Dictionary) -> void:
	var f := FileAccess.open(WorldLock.path(dir), FileAccess.WRITE)
	f.store_string(JSON.stringify(l))
	f.close()

func test_world_lock_take_refuse_stale_release(t) -> void:
	WorldLock.own_pid = 0
	var dir: String = App._tmp(t) + "world_lock_basic/w1/"
	DirAccess.make_dir_recursive_absolute(dir)
	DirAccess.remove_absolute(WorldLock.path(dir))
	var me := OS.get_process_id()
	t.check(WorldLock.read(dir).is_empty() and WorldLock.holder(dir).is_empty(), "no lock: free")
	t.check(WorldLock.take(dir, "game").is_empty(), "take a free folder")
	var l := WorldLock.read(dir)
	t.check(int(l.get("pid", 0)) == me and String(l.get("kind", "")) == "game" and int(l.get("started", 0)) > 0
		and String(l.get("exe", "")) == OS.get_executable_path().get_file(), "the lock: pid, kind, started, exe (%s)" % [l])
	t.check(WorldLock.holder(dir).is_empty() and WorldLock.take(dir, "game").is_empty(), "this process's own lock is free to it")
	t.check(WorldLock.alive(me) and not WorldLock.alive(DEAD) and not WorldLock.alive(0), "alive: this process yes, no such pid no")
	# Another live process holds it: refused, nothing written, not released.
	WorldLock.own_pid = OTHER
	var h := WorldLock.holder(dir)
	t.check(int(h.get("pid", 0)) == me and String(h.get("kind", "")) == "game", "another process's live lock holds (%s)" % [h])
	t.check(not WorldLock.take(dir, "server", 41999).is_empty() and String(WorldLock.read(dir).get("kind", "")) == "game", "take is refused, the lock unchanged")
	t.check(not WorldLock.release(dir) and FileAccess.file_exists(WorldLock.path(dir)), "release never removes another process's lock")
	# A server lock: live in its start grace, then only while its port answers.
	var port: int = App.free_port(41880)
	_write(dir, {"pid": me, "port": port, "kind": "server", "started": int(Time.get_unix_time_from_system()), "exe": ""})
	t.check(not WorldLock.holder(dir).is_empty(), "a server lock is live while it starts (port not open yet)")
	_write(dir, {"pid": me, "port": port, "kind": "server", "started": int(Time.get_unix_time_from_system()) - 1000, "exe": ""})
	t.check(WorldLock.holder(dir).is_empty(), "a server past its start grace whose port is closed: stale")
	var hold := TCPServer.new()
	hold.listen(port, "127.0.0.1")
	t.check(int(WorldLock.holder(dir).get("port", 0)) == port, "... and live while its port answers")
	hold.stop()
	# Stale: the process is gone. Taken over.
	_write(dir, {"pid": DEAD, "port": 0, "kind": "game", "started": 1, "exe": ""})
	t.check(WorldLock.holder(dir).is_empty() and WorldLock.take(dir, "server", port).is_empty(), "a dead process's lock is stale: taken")
	t.check(int(WorldLock.read(dir).get("pid", 0)) == OTHER and String(WorldLock.read(dir).get("kind", "")) == "server", "and replaced by mine")
	t.check(not WorldLock.release(dir, "game") and WorldLock.release(dir, "server") and not FileAccess.file_exists(WorldLock.path(dir)),
		"release: only my lock of that kind")
	WorldLock.own_pid = 0
	var f := FileAccess.open(WorldLock.path(dir), FileAccess.WRITE)
	f.store_string("{not json")
	f.close()
	t.check(WorldLock.read(dir).is_empty() and WorldLock.take(dir, "game").is_empty() and WorldLock.release(dir), "an unreadable lock is free")
	DirAccess.remove_absolute(dir)

## A game has the world open: a server on it refuses with one line and exit 3 (nothing landed); once the game leaves,
## the server takes the world (a "server" lock) and lets it go when it stops.
func scene_test_world_lock_server_refused_while_game_open(t) -> void:
	WorldLock.own_pid = 0
	var was: int = Session.mp_ui
	var dir: String = App._tmp(t) + "world_lock_srv/"
	var m = App._game(t, dir)
	var id := String(m.world_store.create_world("Lock Srv", 4321, Defs.Difficulty.CHILL, "").get("id", ""))
	var wdir: String = m.world_store.world_dir(id)
	t.check(m._land_new_world(id) == "" and m._lock_id == id, "the game opened the world")
	var l := WorldLock.read(wdir)
	t.check(String(l.get("kind", "")) == "game" and int(l.get("pid", 0)) == OS.get_process_id(), "the game holds it (%s)" % [l])
	var port: int = App.free_port()
	WorldLock.own_pid = OTHER   # the server is another process
	var s1 = App._server(t, dir, ["--server", id, "--port=%d" % port])
	var s = s1.server
	t.check(s != null and s.state == "failed" and s.exit_code == ServerMain.EXIT_WORLD and s.why.contains("is open in Project Colony"),
		"a server on a world a game has open: exit 3 ('%s')" % (s.why if s != null else ""))
	t.check(s != null and s.net == null and Session.port_problem(port) == "", "it hosts nothing")
	t.check(String(WorldLock.read(wdir).get("kind", "")) == "game", "the game's lock is untouched")
	WorldLock.own_pid = 0
	App._drop_server(t, s1)
	m.quit_to_title()
	t.check(m._lock_id == "" and WorldLock.read(wdir).is_empty(), "leaving the world lets it go")
	var s2 = App._server(t, dir, ["--server", id, "--port=%d" % port])
	s = s2.server
	t.check(s != null and s.state == "ready", "the server starts once the game left (state %s)" % (s.state if s != null else "none"))
	if s != null and s.net != null:
		s.net.log_lines = false
	l = WorldLock.read(wdir)
	t.check(String(l.get("kind", "")) == "server" and int(l.get("port", 0)) == port and int(l.get("pid", 0)) == OS.get_process_id(),
		"the server holds it with its port (%s)" % [l])
	App._drop_server(t, s2)
	t.check(WorldLock.read(wdir).is_empty(), "a stopped server lets it go")
	App._end(m, was)

## A server runs the world (another process): the title's Play does not open it, says so with the port, and offers
## Join the Server, which goes the Run as server way (run_server) and joins it: no second server is started.
## The game only joined it, so its quit never stops it.
func scene_test_world_lock_title_joins_running_server(t) -> void:
	WorldLock.own_pid = 0
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var dir: String = App._tmp(t) + "world_lock_join/"
	var m = App._game(t, dir)
	var id := String(m.world_store.create_world("Lock Join", 8642, Defs.Difficulty.CHILL, "").get("id", ""))
	var port: int = App.free_port(41900)
	var sm = App._server(t, dir, ["--server", id, "--port=%d" % port])
	var srv = sm.server
	t.check(srv != null and srv.state == "ready" and srv.net != null, "a server runs the world")
	if srv == null or srv.net == null:
		App._drop_server(t, sm)
		App._end(m, was)
		return
	srv.net.log_lines = false
	srv.net.ls.pace = false
	WorldLock.own_pid = OTHER   # this game is another process than that server
	var calls: Array = []
	m.server_spawn = func(exe: String, args: Array) -> int:
		calls.append([exe, args])
		return 1
	m.title.show_page("worlds")
	m.title.select_world(id)
	m.title.play_selected()
	t.check(not m.playing and m.title.visible and m._lock_id == "", "Play did not open it")
	t.check(m.load_error == m.busy_line(WorldLock.read(m.world_store.world_dir(id))) and m.load_error.contains("running as a server (port %d)" % port),
		"why: '%s'" % m.load_error)
	t.check(m.title._busy_label.visible and m.title._busy_label.text == m.load_error and m.title._busy_btn.visible
		and m.title._busy_btn.text == "Join the Server", "the Select World page says it and offers Join the Server")
	m.title._busy_btn.pressed.emit()
	t.check(calls.is_empty(), "no second server started (%d)" % calls.size())
	t.check(m.title.current_page() == "multiplayer" and m._srv_pid == OS.get_process_id() and m._srv_port == port
		and m.net != null and String(m.net.role) == "client", "joining the running server on its port (%d)" % m._srv_port)
	t.check(m.title._host_label.text == "Joining the server on port %d..." % port, "Host column: '%s'" % m.title._host_label.text)
	t.check(not m.title._busy_label.visible and not m.title._busy_btn.visible, "the note is gone")
	if m.net != null:
		m.net.log_lines = false
	App._pump(func(): return [srv.net, m.net], func(): return m.playing or m._srv_pid == 0, 15000)
	t.check(m.playing and m.net != null and m.world_id == "" and m._lock_id == "", "in the server's world as a joined player (no game lock)")
	if m.playing and m.net != null:
		t.check(int(m.net.my_pid) == 0 and bool(m.net.is_admin()), "this install's key: colony 0, admin")
		t.check(m._srv_own == 0 and m._srv_in == 0 and not m._stop_own_server() and srv.state == "ready",
			"a server it only joined is never stopped by its quit")
	WorldLock.own_pid = 0
	App._drop_server(t, sm)
	App._end(m, was)

## Run as server started the server (the spawn stub runs it in this process): quitting as its admin asks it to stop;
## it saves, exits 0 and lets the world go.
func scene_test_world_lock_quit_stops_own_server(t) -> void:
	WorldLock.own_pid = 0
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var dir: String = App._tmp(t) + "world_lock_quit/"
	var m = App._game(t, dir)
	var id := String(m.world_store.create_world("Lock Quit", 7531, Defs.Difficulty.CHILL, "").get("id", ""))
	var holder: Array = []
	m.server_spawn = func(_exe: String, args: Array) -> int:
		holder.append(App._server(t, dir, args.slice(args.find("--") + 1)))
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
			App._drop_server(t, x)
		App._end(m, was)
		return
	var srv = holder[0].server
	srv.net.log_lines = false
	srv.net.ls.pace = false
	if m.net != null:
		m.net.log_lines = false
	App._pump(func(): return [srv.net, m.net], func(): return m.playing or m._srv_pid == 0, 15000)
	t.check(m.playing and m.net != null and m._srv_own == 777, "joined the server it started (own %d)" % m._srv_own)
	if m.playing and m.net != null:
		t.check(m._srv_in == m.net.get_instance_id() and bool(m.net.is_admin()), "as its admin, on that server")
		t.check(String(WorldLock.read(m.world_store.world_dir(id)).get("kind", "")) == "server", "the server holds the world")
		t.check(m._stop_own_server(), "quit as admin: Stop server asked")
		# the server quits from its _process after the flush frames (no engine frames here: run it after each poll)
		App._pump(func(): return [srv.net, m.net], func(): return srv.state == "done" and m.net == null, 8000, func(): srv._process(0.0))
		t.check(srv.state == "done" and srv.exit_code == ServerMain.EXIT_OK and srv.save_error == "",
			"the server saved and quit 0 (state %s, exit %d)" % [srv.state, srv.exit_code])
		t.check(WorldLock.read(m.world_store.world_dir(id)).is_empty(), "and let the world go")
	App._drop_server(t, holder[0])
	App._end(m, was)
