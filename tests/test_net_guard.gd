extends RefCounted
## Lane net-fix: what the host does with messages no real client sends. Real WebSockets on 127.0.0.1 (tests/net_rig.gd).

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")

const SAM := "guard-sam-key-0123456789abcdef"

## A2: a desync report counts only from a player in the world, its log line is short, and there is one per few seconds.
func test_net_guard_desync_report(t) -> void:
	var r = Rig.new(t, "ng_desync")
	if r.h == null:
		return
	var x = r.raw()
	r.pump(func(): return x.open(), 3000)
	x.say({"t": "desync_seen", "info": {"turn": 5}})
	r.wait(200)
	t.check(r.logged("saw a desync") == 0, "a stranger's desync report is not logged")
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c), "Sam is in: '%s'" % r.ended(c))
	var long := "x".repeat(20000)
	for i in 50:
		c._send_client({"t": "desync_seen", "info": {"turn": "soon", "why": long}})
	c._send_client({"t": "desync_seen", "info": [1, 2]})
	r.wait(300)
	t.check(r.logged("saw a desync") == 1, "51 reports, one line: %d" % r.logged("saw a desync"))
	var size := 0
	for l in r.logs:
		size = maxi(size, String(l).length())
	t.check(size < 1000, "the longest log line has %d characters" % size)
	t.check(r.logged("sent the world to Sam again") >= 1, "the report still gets Sam the host's world again")
	r.stop()

## A4: silent connections are few, and do not keep a friend out.
func test_net_guard_waiting_connections(t) -> void:
	var r = Rig.new(t, "ng_waiting")
	if r.h == null:
		return
	for i in 20:
		r.raw()
	r.wait(500)
	var n: int = r.h._peers.size()
	t.check(n > 0 and n <= Session.MAX_WAITING, "20 silent connections: %d are kept" % n)
	r.wait(Session.WAIT_GRACE_MS)
	var c = r.join(SAM, "Sam")
	t.check(r.inside(c), "a friend still gets in: '%s'" % r.ended(c))
	t.check(r.h._peers.size() <= Session.MAX_WAITING + 1, "%d connections with him" % r.h._peers.size())
	r.pump(func(): return r.h._peers.size() == 1, Session.HELLO_TIMEOUT_MS + Session.KICK_AFTER_MS + 2000)
	t.check(r.h._peers.size() == 1 and r.inside(c), "the silent ones are gone in the end, he is not")
	r.stop()

## A4: a first message that is not a short hello ends the connection.
func test_net_guard_first_message(t) -> void:
	var r = Rig.new(t, "ng_first")
	if r.h == null:
		return
	var says: Array = [{"t": "ping", "ms": 1}, {"t": "admin", "op": "stop"}, {"t": 5}, {}, [1, 2], "hello", 7,
		{"t": "hello", "key": "k".repeat(Session.HELLO_MAX_BYTES)}]
	for m in says:
		var x = r.raw()
		r.pump(func(): return x.open(), 3000)
		x.say(m)
		r.pump(func(): return x.closed(), 3000)
		t.check(x.closed() and x.got.is_empty(), "%s: hung up, no answer" % str(m).left(40))
	var b = r.raw()
	r.pump(func(): return b.open(), 3000)
	b.ws.send(PackedByteArray([1, 2, 3]), WebSocketPeer.WRITE_MODE_BINARY)
	r.pump(func(): return b.closed(), 3000)
	t.check(b.closed(), "a binary message: hung up")
	t.check(r.h._peers.is_empty(), "nobody is left")
	t.check(r.logged("no hello") == 1, "one log line for all of them: %d" % r.logged("no hello"))
	r.stop()

## C1: a hello or names with fields of the wrong type is refused in words; the host goes on.
func test_net_guard_hello_types(t) -> void:
	var r = Rig.new(t, "ng_types")
	if r.h == null:
		return
	var good := {"t": "hello", "proto": Session.PROTO, "ver": Session.game_version(), "code": r.h.code,
		"key": "guard-types-key-0123456789"}
	var odd: Array = [5, [], {}, null, true]
	for field in ["proto", "ver", "key", "code"]:
		for v in odd:
			var m: Dictionary = good.duplicate()
			m[field] = v
			var x = r.raw()
			r.pump(func(): return x.open(), 3000)
			x.say(m)
			r.pump(func(): return x.why() != "" or x.closed(), 3000)
			t.check(x.why() != "", "hello with %s = %s is refused: '%s'" % [field, str(v), x.why()])
	var y = r.raw()
	r.pump(func(): return y.open(), 3000)
	good["claim"] = [1]
	y.say(good)
	r.pump(func(): return not y.got.is_empty(), 3000)
	t.check(y.why() == "" and not y.got.is_empty() and y.got[0].t == "who", "an odd claim is no claim: %s" % [y.got])
	for v in odd:
		y.got.clear()
		y.say({"t": "names", "name": v, "civ": v})
		r.pump(func(): return not y.got.is_empty(), 3000)
		t.check(not y.got.is_empty() and y.got[0].t == "names_refused", "names = %s: pick again" % str(v))
	y.got.clear()
	y.say({"t": "names", "name": "Sam", "civ": "Samland"})
	r.pump(func(): return not y.got.is_empty(), 3000)
	t.check(not y.got.is_empty() and y.got[0].t == "welcome", "and proper names are welcome")
	r.stop()

## A4: a full world of friends joining at the same moment, with strangers about, and one of them coming back.
func test_net_guard_all_join_at_once(t) -> void:
	var r = Rig.new(t, "ng_all")
	if r.h == null:
		return
	r.raw()
	r.raw()
	var names := ["Ann", "Bob", "Cal", "Dee", "Eve"]
	var cs: Array = []
	for nm in names:
		cs.append(r.client("guard-%s-key-0123456789abcdef" % nm, nm))
	var all_in := func() -> bool:
		for c in cs:
			if not r.inside(c):
				return false
		return true
	r.pump(all_in, 60000)
	for i in names.size():
		t.check(r.inside(cs[i]), "%s is in: '%s'" % [names[i], r.ended(cs[i])])
	t.check(r.h.ls.host_next_pid() == Session.MAX_COLONIES, "six colonies: %d" % r.h.ls.host_next_pid())
	r.leave(cs[2])
	var again = r.join("guard-Cal-key-0123456789abcdef", "Cal")
	t.check(r.inside(again) and again.my_pid >= 1, "Cal comes back: '%s'" % r.ended(again))
	r.stop()
