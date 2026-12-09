extends SceneTree
## Lane lockstep: two real game instances over a localhost WebSocket (run as two processes; tools/cloud_lockstep_duo.sh).
## Host: a new world (seed), the balance player (tests/test_balance.gd Player: builds a real colony) plus the
## scripted multiplayer bot, opened with an invite code it writes to <out>/code.txt. Client: waits for the code,
## joins mid-game, plays the bot as slot 1, stalls once (sleeps STALL_MS: the host must wait), leaves at half time and
## rejoins with the same key (name lock keeps its name). Both run turns as fast as inputs allow (no real-time pacing).
## The host stops at join tick + MINUTES game minutes. Each prints "DUO cp u=.. tick=.. h=.." at every hash checkpoint
## (the job compares both logs), "DUO desync ..." on a desync, and "DUO end ..." with turns, ticks, commands per slot.
## --start=town: the host starts the sandbox's developed, chartered town instead (economy on; bots only).
## godot --headless --path . -s tools/lockstep_duo.gd -- --role=host|client [--minutes=30 --seed=4242 --port=41731 --out=duo_out --start=town]

const Defs = preload("res://sim/defs.gd")
const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const TB = preload("res://tests/test_balance.gd")

const STALL_MS := 2500
const TURNS_PER_FRAME := 24
const WALL_LIMIT_MS := 25 * 60 * 1000

var role := "host"
var minutes := 30
var seed_v := 4242
var port := 41731
var out := "duo_out"
var start := "survival"          # "town": the sandbox's developed, chartered town (economy running), bots only
var ses
var bot
var player                       # host: the balance player
var join_tick := -1
var target_tick := -1
var t_start := 0
var last_think := -1
var stalled := false
var left_once := false
var rejoin_at := 0
var joins := 0
var cps := 0
var max_stall := 0
var done := false
var ended_why := ""

func _on_attached(sim, first: bool) -> void:
	if first:
		print("DUO joined at turn %d tick %d" % [ses.ls.turn, sim.tick])

func _on_ended(why: String) -> void:
	print("DUO ended: " + why)
	ended_why = why

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"minutes": minutes = int(kv[1])
				"seed": seed_v = int(kv[1])
				"port": port = int(kv[1])
				"out": out = kv[1]
				"start": start = kv[1]
	DirAccess.make_dir_recursive_absolute(out)
	t_start = Time.get_ticks_msec()
	if role == "host":
		player = TB.Player.new(seed_v, Defs.Difficulty.CHILL)
		if start == "town":
			preload("res://sim/sandbox.gd").setup_new(player.s, "town", true)
		bot = Bot.new(0)
		ses = _session("duo-host-key-0123456789abcdef")
		ses.players_path = out + "/players.json"
		var err: String = ses.start_host(player.s, "Owen", port)
		if err != "":
			print("DUO error: " + err)
			quit(2)
			return
		var f := FileAccess.open(out + "/code.txt", FileAccess.WRITE)
		f.store_string(ses.code)
		f.close()
		print("DUO host up: port %d code %s seed %d minutes %d" % [port, ses.code, seed_v, minutes])
	else:
		bot = Bot.new(1)
		_join()

func _session(key: String):
	var s = Session.new()
	s.drive = false
	s.key_override = key
	s.ls.pace = false
	s.ls.turns_per_advance = 1
	s.ls.checkpoint.connect(func(u, tk, h):
		cps += 1
		print("DUO cp u=%d tick=%d h=%d" % [u, tk, h]))
	s.ls.desynced.connect(func(info): print("DUO desync %s" % JSON.stringify(info)))
	s.attached.connect(_on_attached)
	s.ended.connect(_on_ended)
	root.add_child(s)
	return s

func _join() -> void:
	var code := ""
	var t0 := Time.get_ticks_msec()
	while code == "" and Time.get_ticks_msec() - t0 < 60000:
		if FileAccess.file_exists(out + "/code.txt"):
			code = FileAccess.get_file_as_string(out + "/code.txt").strip_edges()
		else:
			OS.delay_msec(100)
	ses = _session("duo-guest-key-0123456789abcdef")
	var err: String = ses.start_join("ws://127.0.0.1:%d" % port, code, "Sam")
	joins += 1
	print("DUO client joining with %s: %s" % [code, err if err != "" else "ok"])

func _process(_delta: float) -> bool:
	if done:
		return true
	if Time.get_ticks_msec() - t_start > WALL_LIMIT_MS:
		_finish("wall-clock limit")
		return true
	for i in TURNS_PER_FRAME:              # one turn per inner step: the bots act between turns
		if done:
			break
		if role == "host":
			_host_frame()
		else:
			_client_frame()
	return done

func _host_frame() -> void:
	var ls = ses.ls
	if ls.sim != player.s:
		player.s = ls.sim                    # the world was re-loaded for a joiner: same game, new object
	if join_tick < 0 and ls.roster.size() > 1:
		join_tick = ls.sim.tick
		target_tick = join_tick + minutes * 60 * Defs.TICK_RATE
		print("DUO guest in at tick %d; running to tick %d" % [join_tick, target_tick])
	if join_tick < 0 and ls.sim.tick > 40 * 60 * Defs.TICK_RATE:
		_finish("no guest")                  # never alone for more than 40 game minutes
		return
	var s = ls.sim
	if ls.ready():
		if start != "town" and s.tick / TB.THINK_TICKS != last_think:
			last_think = s.tick / TB.THINK_TICKS
			player._think()
		if start != "town":
			player._hero()
		bot.act(s, ls.turn)
	ses.tick(0.0)
	max_stall = maxi(max_stall, ls.stall_ms())
	if target_tick >= 0 and s.tick >= target_tick:
		_finish("target reached")

func _client_frame() -> void:
	if rejoin_at > 0:
		if Time.get_ticks_msec() >= rejoin_at:
			rejoin_at = 0
			_join()
		return
	var ls = ses.ls
	if ls.sim != null and ls.ready():
		bot.act(ls.sim, ls.turn)
	ses.tick(0.0)
	if ls.sim == null:
		return
	if not stalled and ls.turns_run == 2000:
		stalled = true
		print("DUO client stalls %d ms at turn %d" % [STALL_MS, ls.turn])
		OS.delay_msec(STALL_MS)
	if not left_once and ls.turns_run >= 6000:
		left_once = true
		print("DUO client leaves at turn %d tick %d (rejoins in 1 s)" % [ls.turn, ls.sim.tick])
		_report()
		ses.close()
		ses.queue_free()
		rejoin_at = Time.get_ticks_msec() + 1000
		return
	if ls.stopped != "":
		_finish("stopped: " + ls.stopped)
	elif ended_why != "":
		_finish("host closed")

func _report() -> void:
	var ls = ses.ls
	print("DUO end role=%s turn=%d tick=%d day=%d pop=%d buildings=%d cmds=%s checkpoints=%d joins=%d max_stall_ms=%d ms=%d stopped='%s'" % [
		role, ls.turn, ls.sim.tick if ls.sim != null else -1, ls.sim.day if ls.sim != null else -1,
		ls.sim.colony.population() if ls.sim != null else -1, ls.sim.colony.buildings.size() if ls.sim != null else -1,
		JSON.stringify(ls.ran_cmds), cps, joins, max_stall, Time.get_ticks_msec() - t_start, ls.stopped])

func _finish(why: String) -> void:
	if done:
		return
	done = true
	print("DUO finish (%s)" % why)
	_report()
	ses.close()
	quit(0 if (why == "target reached" or why == "host closed") and ses.ls.stopped == "" else 1)
