extends SceneTree
## Lane host-030: one friend on the friends server for tools/host_030_test.ps1, through the real Session. Joins, plays with
## the scripted Bot (builds near home), joins again when the connection ends, and leaves when the driver says so.
## godot --headless --path . -s tools/qa/host_friend.gd -- --port=P --name=N --ctl=<file> [--code=C] [--host=NAME] [--profile=N] [--once]
##   --ctl: the friend stays until this file exists.  --once: no joining again.
## Prints:
##   FRIEND in pid= tick= ms= first= towns=<pid:buildings:signature,...>   the world is there (ms since the join was sent)
##   FRIEND cp tick= h=                             every lockstep checkpoint
##   FRIEND tick <n>                                about once a second, the newest tick shown to the player
##   FRIEND ended tick= why=<what the player reads>
##   FRIEND DESYNC / RESYNCED ...
##   FRIEND left pid= tick= placed= towns=...       once, last
## A signature is the sorted kind@x,y of every building of that colony. Never prints the key or the code.

const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

var a := {"port": "41730", "name": "Friend", "ctl": "", "code": "", "host": "127.0.0.1"}
var net = null
var bot = null
var pid := -1
var placed := 0
var last_turn := -1
var last_tick := 0
var sent_ms := 0
var again_at := -1
var say_at := 0
var done := false

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := String(arg).trim_prefix("--").split("=", true, 1)
		a[kv[0]] = kv[1] if kv.size() == 2 else ""
	Engine.max_fps = 60
	_join()

func _join() -> void:
	again_at = -1
	bot = null
	last_turn = -1
	if net != null:
		net.close()
		net.queue_free()
	var mine = Session.new()
	net = mine
	net.log_lines = false
	root.add_child(net)
	net.attached.connect(func(_sim, first: bool): _in(first))
	net.need_names.connect(func(): mine.send_names(String(a.name)))
	net.names_refused.connect(func(_field, why): print("FRIEND names refused: %s" % why))
	net.ended.connect(func(why):
		if mine != net or done:
			return
		print("FRIEND ended tick=%d why=%s" % [last_tick, why])
		bot = null
		if not a.has("once"):
			again_at = Time.get_ticks_msec() + 3000)
	net.ls.checkpoint.connect(func(_u, tick, h): print("FRIEND cp tick=%d h=%d" % [tick, h]))
	net.ls.desynced.connect(func(info): print("FRIEND DESYNC tick=%s" % str(info.get("tick", "?"))))
	net.ls.resynced.connect(func(_info): print("FRIEND RESYNCED"))
	sent_ms = Time.get_ticks_msec()
	var err: String = net.start_join("ws://%s:%s" % [a.host, a.port], String(a.code), String(a.name), "")
	if err != "":
		print("FRIEND ended tick=0 why=%s" % err)
		again_at = sent_ms + 3000

func _in(first: bool) -> void:
	pid = int(net.my_pid)
	if bot == null:
		bot = Bot.new(0 if pid == 0 else 1, pid)
	last_tick = int(net.ls.sim.tick)
	print("FRIEND in pid=%d tick=%d ms=%d first=%s towns=%s" % [pid, last_tick, Time.get_ticks_msec() - sent_ms, first, _towns()])

func _towns() -> String:
	var out: Array = []
	for i in net.ls.sim.players.size():
		var all: Array = []
		for b in net.ls.sim.players[i].colony.buildings:
			all.append("%s@%d,%d" % [b.kind, int(b.x), int(b.y)])
		all.sort()
		out.append("%d:%d:%s" % [i, all.size(), "|".join(PackedStringArray(all)).md5_text().left(8)])
	return ",".join(PackedStringArray(out))

func _process(_delta: float) -> bool:
	if done:
		return true
	var now := Time.get_ticks_msec()
	if String(a.ctl) != "" and FileAccess.file_exists(String(a.ctl)):
		done = true
		var on: bool = net != null and net.ls.sim != null and bot != null
		print("FRIEND left pid=%d tick=%d placed=%d towns=%s" % [pid, int(net.ls.sim.tick) if on else -1, placed, _towns() if on else "-"])
		if net != null:
			net.close()
		quit(0)
		return true
	if again_at >= 0 and now >= again_at:
		_join()
	if bot != null and net.ls.sim != null:
		last_tick = int(net.ls.sim.tick)
		if int(net.ls.turn) != last_turn:
			last_turn = int(net.ls.turn)
			bot.act(net.ls.sim, last_turn)
			placed = bot.placed
		if now >= say_at:
			say_at = now + 1000
			print("FRIEND tick %d" % last_tick)
	elif a.has("once") and again_at < 0 and now - sent_ms > 60000 and bot == null:
		print("FRIEND ended tick=0 why=(nothing for 60 s)")
		sent_ms = now + 600000
	return false
