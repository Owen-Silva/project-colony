extends SceneTree
## Lane srv-rehearse (2026-12-22): one friend whose PC or line gives trouble, for tools/cloud_server_trouble.sh. Plays
## through the same Session, at its real pace, and prints what this player would READ, the moment it changes:
##   TR pid=<os pid>                                  once, first
##   TR say  who= t= <the line at the top of the screen, or the join page's line>
##   TR news who= t= <a new line in the bottom-left list>
##   TR in   who= t= pid= join_ms= tick=              in the world (join_ms from pressing Join)
##   TR end  who= t= <why the session ended>          back on the join page with this text
##   TR gap  who= t= ms=                              the world stood still this long (250 ms or more)
##   TR beat who= t= tick= online=                    every 10 s
##   TR froze who= t= load= after_ms= ms= pid=        --freeze: stood still for ms, after_ms after it said "loaded"
##   TR bye  who= t= pid=                             --until came: it leaves
## godot --headless --path . -s tools/qa/server_trouble.gd -- --name=Ann --port=P --t0=<unix s> --until=<s>
##   [--host=ADDR] [--code=C] [--profile=N] [--rejoin=S: press Join again S seconds after an end] [--bot] [--speed=N]
##   [--fast_until=<s>: speed 3 until then (the owner), then --speed] [--stop: ask the server to stop at --until]
##   [--freeze=<s> --freeze_load=<n>: one frame of s seconds right after "loaded" for its n-th load (1 = its own join,
##   2 = the next join of somebody else), as a slow PC's first pictures of a world do]

const Session = preload("res://net/session.gd")
const Bot = preload("res://tests/lockstep_bot.gd")
const Commands = preload("res://sim/commands.gd")

var o := {}
var net = null
var bot = null
var t0 := 0.0
var said := ""
var pressed := 0
var again_at := 0
var inside := false
var last_turn := -1
var moved := 0
var acted := -1
var beat := 0.0
var fast := false
var over := false
var telling := -1      # the session's _loaded_u a frame ago: 0 or more = it is about to say "loaded"
var loads := 0
var told := 0          # when the last frame ran: "loaded" went out after it

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else ""
	t0 = String(o.get("t0", "0")).to_float()
	print("TR pid=%d" % OS.get_process_id())
	_join()

func _t() -> float:
	return Time.get_unix_time_from_system() - t0

func _out(kind: String, text: String) -> void:
	print("TR %s who=%s t=%.1f %s" % [kind, String(o.get("name", "?")), _t(), text.replace("\n", " / ")])

func _join() -> void:
	again_at = 0
	inside = false
	said = ""
	net = Session.new()
	net.log_lines = false
	pressed = Time.get_ticks_msec()
	var mine = net
	net.attached.connect(func(s, first):
		if mine == net:
			_in(s, first))
	net.ended.connect(func(why):
		if mine == net:
			_ended(why))
	net.status.connect(func(t): _say(t))
	net.need_names.connect(func(): mine.send_names(String(o.get("name", "Ann")), String(o.get("civ", ""))))
	net.names_refused.connect(func(field, why): _refused(String(field), String(why)))
	net.sys_line.connect(func(l): _out("news", String(l.text)))
	root.add_child(net)
	var err: String = net.start_join("ws://%s:%s" % [o.get("host", "127.0.0.1"), o.get("port", "41730")], String(o.get("code", "")), String(o.get("name", "Ann")), String(o.get("civ", "")))
	if err != "":
		_ended(err)

func _refused(field: String, why: String) -> void:
	_out("no", "%s: %s" % [field, why])
	# what a player does next: another name, a 2 behind it
	var n := String(o.get("name", "Ann")) + ("2" if field == "name" else "")
	var c := String(o.get("civ", "")) + ("2" if field != "name" else "")
	o["civ"] = c
	net.send_names(n, c)

func _in(s, first: bool) -> void:
	if first:
		_out("in", "pid=%d join_ms=%d tick=%d" % [int(net.my_pid), Time.get_ticks_msec() - pressed, int(s.tick)])
		if o.has("bot"):
			bot = Bot.new(0 if int(net.my_pid) == 0 else 1, int(net.my_pid))
		if net.is_admin():
			fast = o.has("fast_until") and _t() < String(o.fast_until).to_float()
			s.enqueue(Commands.set_speed(s.tick, 3 if fast else int(o.get("speed", "1"))))
			s.enqueue(Commands.set_paused(s.tick, false))
	inside = true
	last_turn = -1

func _say(t: String) -> void:
	# (counting numbers would be a line each: one line per wording)
	if t != said:
		said = t
		_out("say", t if t != "" else "(nothing)")

func _ended(why: String) -> void:
	if inside or why != "":
		_out("end", why)
	inside = false
	bot = null
	if net != null:
		var n = net
		net = null
		n.close()
		n.queue_free()
	if o.has("rejoin") and not over:
		again_at = Time.get_ticks_msec() + int(String(o.rejoin).to_float() * 1000.0)
	else:
		quit(0)

## --freeze: the main thread stands still, so nothing is read or sent, just as in a long frame.
func _freeze() -> void:
	var u = net.get("_loaded_u")   # (null = the old release's session, which never says "loaded")
	var was := telling
	telling = int(u) if u != null else -1
	var before := told
	told = Time.get_ticks_msec()
	if was < 0 or telling >= 0:
		return
	loads += 1
	if not o.has("freeze") or loads != int(o.get("freeze_load", "1")):
		return
	var at := Time.get_ticks_msec()
	OS.delay_msec(int(String(o.freeze).to_float() * 1000.0))
	_out("froze", "load=%d after_ms=%d ms=%d pid=%d" % [loads, at - before, Time.get_ticks_msec() - at, int(net.my_pid)])

func _process(_d: float) -> bool:
	var ms := Time.get_ticks_msec()
	if again_at > 0 and ms >= again_at:
		_join()
		return false
	if net == null:
		return false
	if _t() >= String(o.get("until", "60")).to_float() and not over:
		over = true
		if o.has("stop") and net.is_admin():
			_out("stop", str(net.stop_server()))
		else:
			_out("bye", "pid=%d" % int(net.my_pid))
			net.close()
			quit(0)
		return false
	_freeze()
	var s = net.ls.sim
	if not inside or s == null:
		return false
	var top = net.get("line_now")   # (kept without a window; null = the old release's session, which has no such word)
	if top != null:
		_say(String(top))
	if int(net.ls.turn) != last_turn:
		if last_turn >= 0 and ms - moved >= 250:
			_out("gap", "ms=%d" % (ms - moved))
		last_turn = int(net.ls.turn)
		moved = ms
		if bot != null and net.ls.ready() and last_turn != acted and not s.is_night():
			acted = last_turn
			bot.act(s, last_turn)
	if fast and _t() >= String(o.fast_until).to_float():
		fast = false
		s.enqueue(Commands.set_speed(s.tick, int(o.get("speed", "1"))))
	if _t() >= beat:
		beat = _t() + 10.0
		var on := 0
		for p in s.players:
			on += 1 if bool(p.present) else 0
		_out("beat", "tick=%d online=%d" % [int(s.tick), on])
	return false
