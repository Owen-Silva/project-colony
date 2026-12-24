extends RefCounted
## Lane orders-hard S2, S3, S4, S-a (v0.3.1): what one player, or anybody who only knocks, can make the host do over and
## over. The limits live in net/session.gd, never in the sim. A friend on a bad line must notice none of them.

const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const Session = preload("res://net/session.gd")

## A host without a world or a socket, with one player per pid.
static func _host(pids: Array):
	var h = Session.new()
	h.log_lines = false
	h.role = "host"
	for pid: int in pids:
		h._peers[100 + pid] = {"ws": WebSocketPeer.new(), "slot": pid + 1, "pid": pid, "state": "active", "name": "P%d" % pid,
			"q": [], "rtt": -1}
	return h

static func _count(h, id: int, kind: String) -> int:
	var n := 0
	for pkt in h._peers[id].q:
		var m = JSON.parse_string(pkt) if pkt is String else null
		if m is Dictionary and String(m.get("t", "")) == kind:
			n += 1
	return n

func test_limits_pings(t) -> void:
	var h = _host([1, 2])
	for i in 5:   # a line that stood still for 10 s
		h._host_msg(101, {"t": "ping", "ms": i})
	t.check(_count(h, 101, "pong") == 5, "five pings at once are all answered: %d" % _count(h, 101, "pong"))
	for i in 100:
		h._host_msg(102, {"t": "ping", "ms": i})
	var n := _count(h, 102, "pong")
	t.check(n > 0 and n <= 24, "100 pings at once get a few pongs: %d" % n)   # (24: the 2 s may turn over once)
	h._host_msg(101, {"t": "ping", "ms": 9})
	t.check(_count(h, 101, "pong") == 6, "the other player's ping is answered meanwhile")
	var p: Dictionary = h._peers[102]
	p["ping_t"] = int(p.get("ping_t", 0)) - Session.PING_EVERY_MS
	h._host_msg(102, {"t": "ping", "ms": 5})
	t.check(_count(h, 102, "pong") == n + 1 and String(p.state) == "active", "and his own again 2 s later: nobody is cut")
	h.free()

func test_limits_world_requests(t) -> void:
	var h = _host([1, 2])
	var got: Array = []
	h.world_request.connect(func(pid: int, cmd: Dictionary): got.append([pid, String(cmd.type), cmd.get("value", cmd.get("on"))]))
	h._on_request(2, 1, Commands.set_paused(1, true))
	t.check(got == [[1, "pause", true]], "the first request arrives at once: %s" % str(got))
	for i in 50:
		h._on_request(2, 1, Commands.set_speed(i, 1 + i % 3))
		h._on_request(2, 1, Commands.set_difficulty(i, Defs.Difficulty.HARD))
		h._on_request(2, 1, Commands.set_paused(2 + i, true))
	t.check(got.size() == 1 and h.world_requests().size() == 1, "150 more in the same moment show nothing: %d" % got.size())
	h._on_request(3, 2, Commands.set_paused(1, true))
	t.check(got.size() == 2 and got[1][0] == 2, "another player's request does not wait for his")
	if not h.has_method("_late_asks"):
		t.check(false, "the host keeps what came too soon (no _late_asks)")
		h.free()
		return
	var now := Time.get_ticks_msec()
	h._late_asks(now)
	t.check(got.size() == 2, "still nothing before the wait is over")
	h._late_asks(now + Session.ASK_EVERY_MS)
	t.check(got.size() == 3 and got[2] == [1, "speed", 1 + 49 % 3], "then one follows by itself, the newest of its type: %s" % str(got.slice(2)))
	h._ask_at[1] -= Session.ASK_EVERY_MS
	h._late_asks(Time.get_ticks_msec())
	t.check(got.size() == 4 and got[3][1] == "difficulty", "and the next one a wait later: %s" % str(got.slice(3)))
	h._ask_at[1] -= Session.ASK_EVERY_MS
	h._late_asks(Time.get_ticks_msec())
	t.check(got.size() == 4 and h._ask_wait.is_empty(), "the pause is on the card already: not shown twice")
	h.free()

## An Allow ends the wait; a Deny does not; what a player who left had waiting is forgotten.
func test_limits_world_requests_allowed(t) -> void:
	var h = _host([1])
	var got: Array = []
	h.world_request.connect(func(_pid: int, cmd: Dictionary): got.append(cmd))
	h._on_request(2, 1, Commands.set_paused(1, true))
	h.deny(got[0], 1)
	h._on_request(2, 1, Commands.set_paused(2, true))
	t.check(got.size() == 1, "asked again right after a Deny: it waits")
	h._late_asks(Time.get_ticks_msec() + Session.ASK_EVERY_MS)
	t.check(got.size() == 2, "and comes when the wait is over")
	h.grant(got[1], 1)
	h._on_request(2, 1, Commands.set_paused(3, false))
	t.check(got.size() == 3, "right after an Allow the next one comes at once")
	h._on_request(2, 1, Commands.set_speed(3, 2))
	h._peers.clear()
	h._late_asks(Time.get_ticks_msec() + Session.ASK_EVERY_MS)
	t.check(got.size() == 3 and h._ask_wait.is_empty(), "he left: nothing more comes")
	h.free()

func test_limits_desync_parts(t) -> void:
	var h = _host([1])
	var named: Array = []
	h.ls.desync_part.connect(func(text: String, _info: Dictionary): named.append(text))
	h.ls._recs = {9: [100, "agents", 5, []]}
	var msg := {"t": "parts", "u": 9.0, "p": [[9, 100, "agents", 6, []]]}
	for i in 20:
		h._host_msg(101, msg)
	t.check(named.is_empty(), "records nobody asked for are not read: %d" % named.size())
	h._want_parts(2, 9)
	h._want_parts(2, 9)
	t.check(_count(h, 101, "parts?") == 1, "the host asks once per window: %d" % _count(h, 101, "parts?"))
	for i in 20:
		h._host_msg(101, msg)
	t.check(named.size() == 1, "asked for, they are read once: %s" % str(named).left(200))
	h.free()

## Anybody can connect and be refused, as often as he likes, with any version text.
func test_limits_refusals_in_the_log(t) -> void:
	var h = Session.new()
	h.log_lines = false
	h.role = "host"
	var lines: Array = []
	h.log_tap = func(text: String): lines.append(text)
	for i in 100:
		h._peers[1 + i] = {"ws": WebSocketPeer.new(), "slot": -1, "pid": -1, "state": "hello", "name": "", "q": []}
		h._hello(1 + i, {"proto": -1, "ver": "v%d" % i})
	var told := 0
	for i in 100:
		if String(h._peers[1 + i].state) == "closing":
			told += 1
	t.check(told == 100, "every one of them is refused: %d" % told)
	t.check(lines.size() >= 1 and lines.size() <= 3, "100 refusals write a line now and then: %d" % lines.size())
	t.check(h._log_at.size() <= 3, "and the limit does not remember every version text: %d" % h._log_at.size())
	h.free()
