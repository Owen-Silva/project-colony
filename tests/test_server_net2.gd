extends RefCounted
## Lane sm2-net (net/MP_CONTRACT.md "WORLD requests"): a player's WORLD request (pause, speed, difficulty, ...) on a
## normal host is the host's world_request, answered with grant / deny (the wire is unchanged); on a server it goes to
## the admin client (world_ask) and only colony 0's grant / deny comes back (world_done says why not); one request per
## colony per type, ASK_SECONDS to answer. idle() reads none of the lockstep's privates. Real WebSockets on 127.0.0.1,
## fixed test keys (never the player's), mp.json in t.tmp_dir, free ports from 41880 up.

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WorldRequests = preload("res://ui/world_requests.gd")

const HOST_KEY := "net2-host-key-0123456789abcdef"
const SAM_KEY := "net2-sam-key-0123456789abcdef"

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(_on_ended)
		c.attached.connect(_on_attached)
	func _on_ended(w: String) -> void:
		ended = w
	func _on_attached(s, _first: bool) -> void:
		sim = s

## world_request (the host, or a server's admin client): [pid, cmd] in arrival order.
class Req extends RefCounted:
	var got: Array = []
	func _init(c) -> void:
		c.world_request.connect(_on_req)
	func _on_req(pid: int, cmd: Dictionary) -> void:
		got.append([pid, cmd])

## world_note (the server's world_done "why"), in arrival order.
class WNote extends RefCounted:
	var got: Array = []
	func _init(c) -> void:
		c.world_note.connect(_on_note)
	func _on_note(why: String) -> void:
		got.append(why)

static func _free_port(from: int) -> int:
	var p := from
	while Session.port_problem(p) != "" and p < from + 9:
		p += 1
	return p

func _start(t, port: int, mp: String, as_server: bool):
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = mp
	h.server = as_server
	var err: String = h.start_host(s, "Owen", port)
	t.check(err == "", "%s listens on %d: %s" % ["server" if as_server else "host", port, err])
	if err != "":
		h.free()
		return null
	h.ls.pace = false
	return h

func _client(key: String):
	var c = Session.new()
	c.log_lines = false
	c.key_override = key
	return c

func _join(sessions: Array, c, pr, url: String, code: String, name: String) -> String:
	var err: String = c.start_join(url, code, name, "", "")
	if err != "":
		return err
	_pump(sessions + [c], func(): return pr.sim != null or pr.ended != "", 6000)
	return pr.ended

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			if is_instance_valid(x):
				x.tick(0.0)
		OS.delay_usec(500)

func _run(sessions: Array, n: int) -> void:
	var h = sessions[0]
	var goal: int = h.ls.turn + n
	_pump(sessions, func(): return h.ls.turn >= goal, 8000)

func _equal(t, h, c, what: String) -> void:
	_pump([h, c], func(): return c.ls.turn >= h.ls.turn, 3000)
	t.check(c.ls.turn == h.ls.turn and Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(h.ls.sim),
		"%s: same state at turn %d / %d" % [what, h.ls.turn, c.ls.turn])

func _close(sessions: Array) -> void:
	for x in sessions:
		if x != null and is_instance_valid(x):
			x.close()
			x.free()

## Sam (a client) asks for a WORLD change through his own lockstep, as the game's buttons do.
static func _ask(s, cmd: Dictionary) -> void:
	s.ls.local_command(cmd)

# --- Tests ---------------------------------------------------------------------------------------------------------

## Normal hosting: Sam's pause is the host's world_request (the "Sam asks to pause the world" row); deny drops it, grant
## runs it for everyone in the next bundle; one request per colony per type; it runs out after ASK_SECONDS. Sam's end
## sees none of the server-only messages (world_ask / world_done).
func test_server_net2_normal_host_world_requests(t) -> void:
	var port := _free_port(41880)
	var h = _start(t, port, t.tmp_dir + "net2_host/mp.json", false)
	if h == null:
		return
	h.ask_every_ms = 0   # (orders-hard S3's wait between two requests: tests/test_v031_limits.gd)
	var url := "ws://127.0.0.1:%d" % port
	var hr := Req.new(h)
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	var sr := Req.new(s)
	var sn := WNote.new(s)
	var why := _join([h], s, sp, url, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins a normal host as colony 1: '%s'" % why)
	if sp.sim == null:
		_close([s, h])
		return
	t.check(not s.server_mode() and not s.is_admin() and h.is_admin(), "normal hosting: the host answers, Sam does not")
	_ask(s, Commands.set_paused(s.ls.sim.tick, true))
	_pump([h, s], func(): return hr.got.size() > 0, 4000)
	t.check(hr.got.size() == 1 and int(hr.got[0][0]) == 1 and String(hr.got[0][1].get("type", "")) == "pause",
		"the host gets world_request(1, pause): %s" % str(hr.got))
	if hr.got.size() != 1:
		_close([s, h])
		return
	var cmd: Dictionary = hr.got[0][1]
	var reqs: Array = h.world_requests()
	t.check(reqs.size() == 1 and int(reqs[0].pid) == 1 and reqs[0].cmd == cmd, "world_requests lists it: %s" % str(reqs))
	t.check(WorldRequests.pending(h).size() == 1 and WorldRequests.words(cmd) == "pause the world",
		"the host's row: 'Sam asks to %s'" % WorldRequests.words(cmd))
	_run([h, s], Lockstep.INPUT_DELAY * 2 + 10)
	t.check(not h.ls.sim.paused and not s.ls.sim.paused, "nothing changes before an answer")
	t.check(h.deny(cmd, 1) == "" and h.world_requests().is_empty(), "Deny: the request is gone")
	_run([h, s], Lockstep.INPUT_DELAY * 2 + 10)
	t.check(not h.ls.sim.paused and not s.ls.sim.paused, "denied: the world keeps running")
	# Asked again, and allowed: the host's next bundle pauses it for everyone.
	hr.got.clear()
	_ask(s, Commands.set_paused(s.ls.sim.tick, true))
	_pump([h, s], func(): return hr.got.size() > 0, 4000)
	t.check(hr.got.size() == 1 and h.world_requests().size() == 1, "Sam asks again: %s" % str(hr.got))
	if hr.got.size() == 1:
		var again: Dictionary = hr.got[0][1]
		var outs: Array = []   # (the host runs several turns per tick: watch the bundles, not the turn count)
		var rec := func(text: String): outs.append(text)
		h.ls.bundle_out.connect(rec)
		t.check(h.grant(again, 1) == "" and h.world_requests().is_empty(), "Allow: answered")
		_pump([h, s], func(): return h.ls.sim.paused, 3000)
		h.ls.bundle_out.disconnect(rec)
		t.check(h.ls.sim.paused and outs.size() > 0 and String(outs[0]).find("\"pause\"") >= 0,
			"the very next bundle carries the pause (%d bundles out: %s)" % [outs.size(), String(outs[0]).left(160) if outs.size() > 0 else "-"])
		_pump([h, s], func(): return s.ls.sim.paused, 3000)
		t.check(s.ls.sim.paused, "and Sam's")
		_equal(t, h, s, "after the grant")
	# One request per colony per type: a newer one replaces the older.
	hr.got.clear()
	_ask(s, Commands.set_difficulty(s.ls.sim.tick, Defs.Difficulty.HARD))
	_ask(s, Commands.set_difficulty(s.ls.sim.tick, Defs.Difficulty.PEACEFUL))
	_pump([h, s], func(): return hr.got.size() >= 2, 4000)
	reqs = h.world_requests()
	t.check(hr.got.size() == 2 and reqs.size() == 1 and int(reqs[0].cmd.get("value", -1)) == Defs.Difficulty.PEACEFUL,
		"two difficulty asks keep the newer one: %s" % str(reqs))
	if reqs.size() == 1:
		t.check(WorldRequests.words(reqs[0].cmd) == "set the difficulty to Peaceful", "its row: '%s'" % WorldRequests.words(reqs[0].cmd))
	# Not answered in ASK_SECONDS: gone.
	h.clock_override = h._now() + Session.ASK_SECONDS + 1
	t.check(h.world_requests().is_empty(), "an unanswered request runs out after %d s" % Session.ASK_SECONDS)
	h.clock_override = -1
	_run([h, s], 6)
	t.check(sr.got.is_empty() and sn.got.is_empty() and s.world_requests().is_empty(),
		"Sam's end got no world_ask / world_done (normal hosting's wire is unchanged)")
	_equal(t, h, s, "normal host, end")
	_close([s, h])

## A server: Sam's request goes to the admin client (colony 0), not to the windowless server; only the admin's grant /
## deny counts (Sam's own, or a forged admin message from Sam, is NOT_ADMIN); a second answer is ASK_GONE; with no
## admin online the request is dropped.
func test_server_net2_server_asks_the_admin(t) -> void:
	var port := _free_port(41883)
	var h = _start(t, port, t.tmp_dir + "net2_srv/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	var hr := Req.new(h)
	var a = _client(HOST_KEY)
	var ap := Probe.new(a)
	var why := _join([h], a, ap, url, "", "Owen")
	t.check(ap.sim != null and a.my_pid == 0 and a.is_admin() and a.server_mode(), "the admin plays colony 0: '%s'" % why)
	if ap.sim == null:
		_close([a, h])
		return
	var ar := Req.new(a)
	var an := WNote.new(a)
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	var sn := WNote.new(s)
	why = _join([h, a], s, sp, url, h.code, "Sam")
	t.check(sp.sim != null and s.my_pid == 1, "Sam joins the server as colony 1: '%s'" % why)
	if sp.sim == null:
		_close([s, a, h])
		return
	var all := [h, a, s]
	_ask(s, Commands.set_paused(s.ls.sim.tick, true))
	_pump(all, func(): return ar.got.size() > 0, 4000)
	t.check(ar.got.size() == 1 and int(ar.got[0][0]) == 1 and String(ar.got[0][1].get("type", "")) == "pause",
		"the admin client gets Sam's pause: %s" % str(ar.got))
	t.check(hr.got.is_empty(), "the server itself shows nothing (no window there)")
	var on_srv: Array = h.world_requests()
	var on_admin: Array = a.world_requests()
	t.check(on_srv.size() == 1 and on_admin.size() == 1 and String(on_srv[0].id) == String(on_admin[0].id)
		and int(on_admin[0].pid) == 1, "the same request on both ends: %s / %s" % [str(on_srv), str(on_admin)])
	t.check(WorldRequests.pending(a).size() == 1 and WorldRequests.pending(s).is_empty(), "the Allow / Deny row: the admin's only")
	if on_admin.size() != 1:
		_close([s, a, h])
		return
	var ask_id := String(on_admin[0].id)
	var cmd: Dictionary = on_admin[0].cmd
	t.check(s.grant(cmd) == Session.NOT_ADMIN, "Sam cannot grant his own request")
	s._send_client({"t": "admin", "op": "grant", "pid": 1, "id": ask_id})
	_pump(all, func(): return sn.got.size() > 0, 3000)
	t.check(sn.got.size() == 1 and String(sn.got[0]) == Session.NOT_ADMIN, "a forged grant from Sam is refused: %s" % str(sn.got))
	_run(all, Lockstep.INPUT_DELAY * 2 + 10)
	t.check(not h.ls.sim.paused and h.world_requests().size() == 1, "still not paused; the request still waits for the admin")
	t.check(a.grant(cmd, 1) == "" and a.world_requests().is_empty(), "the admin's Allow is sent")
	_pump(all, func(): return h.ls.sim.paused and a.ls.sim.paused and s.ls.sim.paused, 4000)
	t.check(h.ls.sim.paused and a.ls.sim.paused and s.ls.sim.paused, "granted: the world pauses for everyone")
	t.check(h.world_requests().is_empty() and an.got.is_empty(), "the server ran it (no note back): %s" % str(an.got))
	t.check(a.grant(cmd, 1) == Session.ASK_GONE, "a second Allow: that request is gone")
	a._send_client({"t": "admin", "op": "grant", "pid": 1, "id": ask_id})
	_pump(all, func(): return an.got.size() > 0, 3000)
	t.check(an.got.size() == 1 and String(an.got[0]) == Session.ASK_GONE, "the server says so too: %s" % str(an.got))
	_equal(t, h, a, "admin after the grant")
	_equal(t, h, s, "Sam after the grant")
	# Deny: dropped on the server too.
	var d0: int = int(h.ls.sim.difficulty)
	var want: int = Defs.Difficulty.HARD if d0 != Defs.Difficulty.HARD else Defs.Difficulty.PEACEFUL
	ar.got.clear()
	_ask(s, Commands.set_difficulty(s.ls.sim.tick, want))
	_pump(all, func(): return ar.got.size() > 0, 4000)
	on_admin = a.world_requests()
	t.check(ar.got.size() == 1 and on_admin.size() == 1, "the admin gets Sam's difficulty: %s" % str(ar.got))
	if on_admin.size() == 1:
		t.check(a.deny(on_admin[0].cmd, 1) == "", "the admin's Deny is sent")
		_pump(all, func(): return h.world_requests().is_empty(), 3000)
		t.check(h.world_requests().is_empty(), "the server forgot it")
		_run(all, Lockstep.INPUT_DELAY * 2 + 10)
		t.check(int(h.ls.sim.difficulty) == d0 and int(s.ls.sim.difficulty) == d0, "denied: the difficulty stays")
	# No admin online: dropped (logged), nothing waits for an answer.
	_close([a])
	all = [h, s]
	_pump(all, func(): return not bool(h.ls.sim.players[0].present), 3000)
	t.check(not bool(h.ls.sim.players[0].present), "the admin's colony goes offline")
	_ask(s, Commands.set_difficulty(s.ls.sim.tick, want))
	_run(all, Lockstep.INPUT_DELAY * 2 + 10)
	t.check(h.world_requests().is_empty() and hr.got.is_empty() and int(h.ls.sim.difficulty) == d0,
		"with no admin online the request is dropped: %s" % str(h.world_requests()))
	_equal(t, h, s, "Sam, no admin")
	_close([s, h])

## idle() (no turns on an empty server) knows a queued roster / SYS command must still go out without reading the
## lockstep's private lists: false while one waits or a join is pending, true once its bundle is out.
func test_server_net2_idle_without_lockstep_privates(t) -> void:
	for path in ["res://net/session.gd", "res://game/server_main.gd"]:
		var src := FileAccess.get_file_as_string(path)
		t.check(src != "" and src.find("ls._") < 0, "%s reads none of the lockstep's privates (no ls._)" % path)
	var port := _free_port(41886)
	var h = _start(t, port, t.tmp_dir + "net2_idle/mp.json", true)
	if h == null:
		return
	var url := "ws://127.0.0.1:%d" % port
	_pump([h], func(): return h.idle(), 1500)
	t.check(h.idle(), "an empty server is idle once its start-up turn is out")
	var t0: int = h.ls.turn
	h._host_sys(Commands.set_speed(h.ls.sim.tick, 2))
	t.check(not h.idle(), "not idle while a SYS command waits for its bundle")
	_pump([h], func(): return h.idle(), 2000)
	t.check(h.idle() and h.ls.turn > t0, "its bundle went out (turn %d -> %d, speed %d), idle again" % [t0, h.ls.turn, int(h.ls.sim.speed)])
	var s = _client(SAM_KEY)
	var sp := Probe.new(s)
	t.check(String(s.start_join(url, h.code, "Sam", "", "")) == "", "Sam starts joining")
	_pump([h, s], func(): return not h.idle(), 3000)
	t.check(not h.idle(), "not idle while Sam's join is pending")
	_pump([h, s], func(): return sp.sim != null or sp.ended != "", 6000)
	t.check(sp.sim != null, "Sam is in: '%s'" % sp.ended)
	_close([s])
	_pump([h], func(): return h.idle(), 3000)
	t.check(h.idle(), "idle again once Sam left and the roster change went out")
	_close([h])
