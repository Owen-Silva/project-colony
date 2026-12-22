extends SceneTree
## Server mode check client (lane sm-app-server; used by tools/cloud_server_win.sh). One job per run, one result line:
##   godot --headless --path . -s tools/server_join_check.gd -- --create=<name>
##       makes a meta-only world in user://worlds/ (a server lands it on first start)   -> "CHECK WORLD <id>"
##   godot --headless --path . -s tools/server_join_check.gd -- --join --port=P [--code=C] [--name=N] [--stop]
##                                                                [--profile=N] [--timeout=S]
##       joins ws://127.0.0.1:P with this install's key (or --profile=N's), waits for the world, then leaves or (--stop,
##       admin only) asks the server to stop and waits for it to close     -> "CHECK JOIN OK pid=.. admin=.. stop=.."
##       --hold=S (lane server-prep): stays in the world S seconds first; the OK line then ends with
##       "held=.. ticks=<first>-><last> gap_ms=<longest time the world stood still>", and a connection that ends early
##       prints "CHECK BAD ended after <s> s: <what the player reads>". --ver=X joins as a game of version X.
##       --host=NAME (lane net-key): dials ws://NAME:P instead of 127.0.0.1. --log: prints the session's own log lines.
##   godot --headless --path . -s tools/server_join_check.gd -- --spawn=<id> --port=P [--timeout=S]
##       the title's Run as server path: starts the server like main.run_server does (main.server_args +
##       OS.create_process, no console), joins it (retrying while it starts), asks it to stop as its admin and waits
##       for the process to exit                                  -> "CHECK JOIN OK pid=0 admin=true stop=true ... exited=yes"
##   godot --headless --path . -s tools/server_join_check.gd -- --saved=<id>
##       whether that world has a save                                       -> "CHECK SAVED yes|no"
## Failures print "CHECK BAD <why>" and quit 1. Never prints the player key.

const Session = preload("res://net/session.gd")
const WorldStore = preload("res://game/world_store.gd")

var opts := {}
var net = null
var want_stop := false
var got := false
var stopping := false
var deadline := 0
var result := ""
var spawn_pid := 0     # --spawn: the server process
var retry_at := 0      # --spawn: when to try joining again (0 = not waiting)
var hold_until := 0    # --hold: when to leave (0 = not holding)
var held_from := 0
var tick0 := 0
var last_tick := -1
var moved_at := 0
var gap_ms := 0
var exit_wait := false # --spawn: the server closed us; wait for its process to end

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if not s.begins_with("--"):
			continue
		var eq := s.find("=")
		if eq < 0:
			opts[s.substr(2)] = ""
		else:
			opts[s.substr(2, eq - 2)] = s.substr(eq + 1)
	if opts.has("ver"):
		ProjectSettings.set_setting("application/config/version", String(opts.ver))
	if opts.has("create"):
		var meta: Dictionary = WorldStore.new().create_world(String(opts.create), 424242, 1, "")
		if meta.is_empty():
			_done("CHECK BAD could not create the world", 1)
		else:
			_done("CHECK WORLD %s" % meta.id, 0)
		return
	if opts.has("saved"):
		_done("CHECK SAVED %s" % ("yes" if WorldStore.new().has_save(String(opts.saved)) else "no"), 0)
		return
	if not (opts.has("join") or opts.has("spawn")) or not String(opts.get("port", "")).is_valid_int():
		_done("CHECK BAD usage: --create=<name> | --saved=<id> | --join --port=P [--code=C] [--stop] | --spawn=<id> --port=P", 1)
		return
	want_stop = opts.has("stop") or opts.has("spawn")
	deadline = Time.get_ticks_msec() + 1000 * int(opts.get("timeout", "60"))
	if opts.has("spawn"):
		var m = load("res://game/main.gd")
		var args: Array = m.server_args(String(opts.spawn), "Owner", "Owners", int(opts.port), Session.profile(),
			OS.has_feature("template"), ProjectSettings.globalize_path("res://"))
		spawn_pid = OS.create_process(OS.get_executable_path(), args, false)
		if spawn_pid <= 0:
			_done("CHECK BAD could not start the server process", 1)
			return
		print("CHECK SPAWNED %s" % " ".join(PackedStringArray(args.slice(args.find("--headless")))))
	_join()

func _join() -> void:
	retry_at = 0
	if net != null:
		net.close()
		net.queue_free()
	net = Session.new()
	net.log_lines = opts.has("log")
	root.add_child(net)
	net.attached.connect(_attached)
	net.ended.connect(_ended)
	net.need_names.connect(_need_names)
	net.names_refused.connect(_names_refused)
	net.admin_note.connect(_admin_note)
	var err: String = net.start_join("ws://%s:%d" % [String(opts.get("host", "127.0.0.1")), int(opts.port)], String(opts.get("code", "")),
		String(opts.get("name", "Checker")))
	if err != "":
		_done("CHECK BAD join: %s" % err, 1)

func _attached(_sim, first: bool) -> void:
	if not first or got:
		return
	got = true
	var admin: bool = bool(net.is_admin())
	result = "CHECK JOIN OK pid=%d admin=%s stop=%s" % [int(net.my_pid), admin, want_stop]
	if opts.has("hold"):
		held_from = Time.get_ticks_msec()
		hold_until = held_from + 1000 * int(opts.hold)
		deadline = maxi(deadline, hold_until + 60000)
		tick0 = int(net.ls.sim.tick)
		last_tick = tick0
		moved_at = held_from
		print("CHECK IN pid=%d admin=%s tick=%d" % [int(net.my_pid), admin, tick0])
		return
	_leave_or_stop()

func _leave_or_stop() -> void:
	if not want_stop:
		_done(result, 0)
		return
	if not bool(net.is_admin()):
		_done("CHECK BAD --stop needs the admin (pid %d is not)" % int(net.my_pid), 1)
		return
	var err: String = net.stop_server()
	if err != "":
		_done("CHECK BAD stop: %s" % err, 1)
		return
	stopping = true

func _need_names() -> void:
	net.send_names(String(opts.get("name", "Checker")))

func _names_refused(_field: String, why: String) -> void:
	_done("CHECK BAD names refused: %s" % why, 1)

func _admin_note(op: String, why: String) -> void:
	if why != "":
		_done("CHECK BAD admin %s: %s" % [op, why], 1)

func _ended(why: String) -> void:
	if stopping and spawn_pid > 0:
		result += " closed=\"%s\"" % why
		exit_wait = true
	elif stopping:
		_done(result + " closed=\"%s\"" % why, 0)
	elif spawn_pid > 0 and not got and OS.is_process_running(spawn_pid):
		retry_at = Time.get_ticks_msec() + 500   # still starting: try again (as main._server_ended does)
	elif held_from > 0:
		_done("CHECK BAD ended after %d s: %s" % [(Time.get_ticks_msec() - held_from) / 1000, why], 1)
	else:
		_done("CHECK BAD ended before the world arrived: %s" % why, 1)

func _process(_delta: float) -> bool:
	if hold_until > 0 and deadline > 0 and net != null and net.ls.sim != null:
		var now := Time.get_ticks_msec()
		if int(net.ls.sim.tick) != last_tick:
			last_tick = int(net.ls.sim.tick)
			moved_at = now
		gap_ms = maxi(gap_ms, now - moved_at)
		if now >= hold_until:
			hold_until = 0
			result += " held=%d ticks=%d->%d gap_ms=%d" % [(now - held_from) / 1000, tick0, last_tick, gap_ms]
			_leave_or_stop()
	if deadline > 0 and exit_wait and not OS.is_process_running(spawn_pid):
		_done(result + " exited=yes", 0)
	if deadline > 0 and retry_at > 0 and Time.get_ticks_msec() >= retry_at:
		_join()
	if deadline > 0 and Time.get_ticks_msec() > deadline:
		_done("CHECK BAD timed out (%s)" % ("waiting for the server to close" if stopping else "waiting for the world"), 1)
	return false

func _done(line: String, code: int) -> void:
	if deadline < 0:
		return
	deadline = -1
	print(line)
	if code != 0 and spawn_pid > 0 and OS.is_process_running(spawn_pid):
		OS.kill(spawn_pid)
	if net != null:
		var n = net
		net = null
		n.close()
	quit(code)
