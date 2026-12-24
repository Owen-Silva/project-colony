extends RefCounted
## Lane net-left: a friend who closes the game has left. Their connection breaks under the host's next message, before the
## host has polled it: that is no fault of the host, and everyone reads "Sam left" once.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")

const SAM := "left-sam-key-0123456789abcdef"
const BOB := "left-bob-key-0123456789abcdef"

## Sam's game is gone, and the host sends to Sam until the socket breaks under a message, without a poll in between.
## True = it broke that way (what these tests are about).
static func _gone_under_a_send(r, sam) -> bool:
	var p: Dictionary = r.row("Sam")
	var id: int = r.h._peers.find_key(p)
	r.leave(sam)
	for i in 400:
		if p.ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return true
		if r.h._peers.has(id):
			r.h._queue(id, JSON.stringify({"t": "wait", "who": [], "pids": []}))
		r.h._flush_all()
		OS.delay_msec(2)
	return false

static func _lines(s, text: String) -> int:
	var n := 0
	for l in s.sys_lines:
		if String(l.text) == text:
			n += 1
	return n

static func _no_fault(t, r, when: String) -> void:
	t.check(r.logged("could not be sent") == 0, "%s: no send fault in the log: %s" % [when, str(r.logs.slice(-6))])
	t.check(r.logged("refused a player") == 0, "%s: nobody was refused" % when)
	t.check(r.logged("Sam left") == 1, "%s: the log has 'Sam left' once: %d" % [when, r.logged("Sam left")])
	t.check(r.logged("drop Sam") == 1, "%s: and one line on the connection: %d" % [when, r.logged("drop Sam")])

func test_net_left_closing_the_game(t) -> void:
	var r = Rig.new(t, "nleft_play")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.turns(10) and r.inside(sam) and r.inside(bob), "Sam and Bob play")
	t.check(String(r.row("Sam").state) == "active", "Sam is in the turns")
	var slot := int(r.row("Sam").slot)
	t.check(_gone_under_a_send(r, sam), "the connection breaks under a message")
	t.check(r.pump(func(): return _lines(bob, "Sam left") > 0, 4000), "Bob reads 'Sam left'")
	t.check(r.turns(30) and r.inside(bob), "Bob and the host play on")
	_no_fault(t, r, "playing")
	t.check(_lines(bob, "Sam left") == 1 and _lines(r.h, "Sam left") == 1, "one line each: Bob %d, the host %d" % [
		_lines(bob, "Sam left"), _lines(r.h, "Sam left")])
	t.check(r.row("Sam").is_empty() and not r.h.ls.roster.has(slot), "Sam's place in the turns is free")
	sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and sam.my_pid == 1, "Sam comes back to the same colony: '%s'" % r.ended(sam))
	r.stop()

## Back within the same moment: the new connection asks before the host has looked at the broken one.
func test_net_left_back_at_once(t) -> void:
	var r = Rig.new(t, "nleft_back")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.turns(10) and r.inside(sam), "Sam plays")
	t.check(_gone_under_a_send(r, sam), "the connection breaks under a message")
	sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and sam.my_pid == 1, "Sam is back in: '%s'" % r.ended(sam))
	t.check(r.turns(30) and r.inside(sam), "and plays on")
	_no_fault(t, r, "back at once")
	var mine := 0
	for s in r.h.ls.roster:
		if r.h.ls.pid_of_slot(int(s)) == 1:
			mine += 1
	t.check(mine == 1 and r.h._peers.size() == 1, "one place in the turns for Sam: %d, connections %d" % [mine, r.h._peers.size()])
	r.stop()

## Closed while the world is still on its way to them: nobody saw them join, so nobody reads that they left.
func test_net_left_while_joining(t) -> void:
	var r = Rig.new(t, "nleft_join")
	if r.h == null:
		return
	var bob = r.join(BOB, "Bob")
	t.check(r.turns(10) and r.inside(bob), "Bob plays")
	var sam = r.client(SAM, "Sam")
	# (The world goes out in the turn after the welcome, within one tick of the host: here only its connections run.)
	var t0 := Time.get_ticks_msec()
	while String(r.row("Sam").get("state", "")) != "joining" and Time.get_ticks_msec() - t0 < 8000:
		r.h._poll_host()
		r.h._flush_all()
		sam.tick(0.0)
		OS.delay_usec(500)
	t.check(String(r.row("Sam").get("state", "")) == "joining", "Sam is joining")
	if r.row("Sam").is_empty():
		r.stop()
		return
	t.check(_gone_under_a_send(r, sam), "the connection breaks under a message")
	t.check(r.pump(func(): return r.row("Sam").is_empty(), 4000), "the host lets the connection go")
	t.check(r.turns(30) and r.inside(bob), "Bob and the host play on")
	_no_fault(t, r, "joining")
	t.check(_lines(bob, "Sam left") == 0, "no line for Bob")
	t.check(r.h.ls.roster.size() == 2, "no place in the turns is held for Sam: %s" % str(r.h.ls.roster.keys()))
	r.stop()

## A game that stops answering is let go once, and the log says so once (its line may take 10 s more to end).
func test_net_left_silence_once(t) -> void:
	var r = Rig.new(t, "nleft_silent")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.turns(10) and r.inside(sam), "Sam plays")
	var p: Dictionary = r.row("Sam")
	t.check(r.pump(func(): return int(p.load_ms) == 0, 8000), "Sam's game has loaded the world (until then it may be silent)")
	r.clients.erase(sam)   # (frozen: its socket stays open, nobody reads it)
	r.wait(200)   # (what it sent before that is read)
	p.seen = int(p.seen) - 10 * Session.KICK_AFTER_MS
	r.pump(func(): return String(p.state) == "closing", 2000)
	t.check(String(p.state) == "closing" and r.logged("silence timer") == 1, "let go for its silence: %s" % String(p.state))
	if String(p.state) != "closing":
		r.clients.append(sam)
		r.stop()
		return
	p.closing_ms = int(p.closing_ms) - 2 * Session.KICK_AFTER_MS
	p.seen = int(p.seen) - 10 * Session.KICK_AFTER_MS
	t.check(r.pump(func(): return r.row("Sam").is_empty(), 2000), "the connection ends")
	t.check(r.logged("silence timer") == 1, "one line for one player: %d" % r.logged("silence timer"))
	t.check(r.logged("Sam timed out") == 1 and r.logged("Sam left") == 0, "it timed out, it did not leave")
	r.clients.append(sam)
	r.stop()
