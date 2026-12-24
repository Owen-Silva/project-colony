extends RefCounted
## Lane v021-drop (net/MP_CONTRACT.md "Silence and time-outs"): the host's silence rule, Session.peer_late /
## Session.load_done. A player loading a world (a joiner from its welcome until its view is built; every player at a
## join's or resync's round trip until a checkpoint hash past it) is never dropped by the 10 s KICK_AFTER_MS rule, only
## after LOAD_MS; one whose load has just ended gets 30 s (v031-settle); a player in the world still goes after
## KICK_AFTER_MS; a time-out reaches the guest as a line (4001 close, close_why), never a bare "Lost connection".

const Session = preload("res://net/session.gd")
const World = preload("res://sim/world.gd")
const Rig = preload("res://tests/net_rig.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")

static func _peer(state: String, seen: int, extra := {}) -> Dictionary:
	var p := {"state": state, "t0": 1000, "seen": seen, "slot": 1, "pid": 1, "name": "Bob"}
	p.merge(extra, true)
	return p

func test_mp_drop_constants(t) -> void:
	t.check(Session.KICK_AFTER_MS == 10000, "KICK_AFTER_MS is 10 s (Owen 12-16): %d" % Session.KICK_AFTER_MS)
	t.check(Session.LOAD_MS >= 90000 and Session.LOAD_MS > Session.KICK_AFTER_MS * 4,
		"LOAD_MS leaves a slow PC time to load: %d" % Session.LOAD_MS)

func test_mp_drop_hello_and_naming(t) -> void:
	var h := _peer("hello", 1000)
	t.check(not Session.peer_late(h, 1000 + Session.HELLO_TIMEOUT_MS), "hello: on time at the limit")
	t.check(Session.peer_late(h, 1001 + Session.HELLO_TIMEOUT_MS), "hello: late past HELLO_TIMEOUT_MS")
	t.check(Session.peer_late(_peer("proving", 1000), 1001 + Session.HELLO_TIMEOUT_MS), "proving: the same limit, from connecting")
	var n := _peer("naming", 1000)
	t.check(not Session.peer_late(n, 1000 + Session.KICK_AFTER_MS * 5), "naming: a person typing is no silence")
	t.check(Session.peer_late(n, 1001 + Session.NAMING_TIMEOUT_MS), "naming: late past NAMING_TIMEOUT_MS")

func test_mp_drop_joiner_loading_is_not_dropped(t) -> void:
	# Welcomed at 5000 (its last word: names), waiting for its join turn and then loading: silent all along.
	var j := _peer("joining", 5000, {"load_ms": 5000, "load_u": 0})
	t.check(not Session.peer_late(j, 5000 + Session.KICK_AFTER_MS + 1), "joining: not late after 10 s of silence")
	t.check(not Session.peer_late(j, 5000 + Session.LOAD_MS), "joining: not late at LOAD_MS")
	t.check(Session.peer_late(j, 5001 + Session.LOAD_MS), "joining: late past LOAD_MS")
	# Its world was sent at 9000 (now active, loading from turn 300): LOAD_MS from then, not from its last word.
	var a := _peer("active", 5000, {"load_ms": 9000, "load_u": 300})
	t.check(not Session.peer_late(a, 9000 + 60000), "world sent 60 s ago, still loading: kept")
	t.check(Session.peer_late(a, 9001 + Session.LOAD_MS), "world sent LOAD_MS ago and still silent: late")
	# A word after the load began, then silence: LOAD_MS from that word while still loading.
	a["seen"] = 20000
	t.check(not Session.peer_late(a, 20000 + Session.LOAD_MS), "loading: LOAD_MS from its last word")

func test_mp_drop_in_world_silence_still_drops(t) -> void:
	var a := _peer("active", 50000)
	t.check(not Session.peer_late(a, 50000 + Session.KICK_AFTER_MS), "active: on time at KICK_AFTER_MS")
	t.check(Session.peer_late(a, 50001 + Session.KICK_AFTER_MS), "active: late past KICK_AFTER_MS")
	a["load_ms"] = 0   # a load that ended long ago is the 10 s rule again
	t.check(Session.peer_late(a, 50001 + Session.KICK_AFTER_MS), "active, load done: 10 s rule")
	var c := _peer("closing", 1000, {"closing_ms": 80000})
	t.check(not Session.peer_late(c, 80000 + Session.KICK_AFTER_MS), "closing: time to take the close")
	t.check(Session.peer_late(c, 80001 + Session.KICK_AFTER_MS), "closing: gone after KICK_AFTER_MS")
	var r := _peer("closing", 70000)   # _refuse (no closing_ms): as before, from its last word
	t.check(Session.peer_late(r, 70001 + Session.KICK_AFTER_MS), "refused: gone KICK_AFTER_MS after its last word")

func test_mp_drop_load_done_needs_a_hash_past_the_load(t) -> void:
	t.check(not Session.load_done(300, {"t": "in", "u": 310, "c": []}), "an input (sent ahead) does not end a load")
	t.check(not Session.load_done(300, {"t": "ping", "ms": 5}), "a ping does not end a load")
	t.check(not Session.load_done(300, {"t": "hash", "u": 299.0, "h": 1, "tick": 9}), "a hash before the load does not")
	t.check(Session.load_done(300, {"t": "hash", "u": 300.0, "h": 1, "tick": 9}), "a hash at the load's turn does")
	t.check(Session.load_done(300, {"t": "hash", "u": 389, "h": 1, "tick": 9}), "a later hash does")
	t.check(not Session.load_done(300, {"t": "hash", "u": "389"}), "a malformed turn does not")
	t.check(not Session.load_done(300, {"t": "loaded", "u": 299.0}), "the word about an older load does not")
	t.check(Session.load_done(300, {"t": "loaded", "u": 300.0}), "'loaded' for this turn does")
	t.check(not Session.load_done(300, {"t": "loaded", "u": "300"}), "a malformed 'loaded' does not")

## v031-settle: a slow PC's first pictures after a load can hold its game up for 11 to 14 s (two release checks saw it):
## while its last word came within 30 s of the load's end, a player may be silent for 30 s, and hold the world up for 30.
func test_mp_drop_settling_silence(t) -> void:
	var p := _peer("active", 205000, {"load_ms": 0, "settle_ms": 200000})   # last word 5 s after its load ended
	t.check(not Session.peer_late(p, 205000 + 13000), "5 s after its load, 13 s of silence: kept")
	t.check(not Session.peer_late(p, 205000 + 30000), "... 30 s: kept")
	t.check(Session.peer_late(p, 205000 + 31000), "... 31 s: late")
	p["seen"] = 230000
	t.check(not Session.peer_late(p, 230000 + 13000), "last word 30 s after its load: still the long wait")
	p["seen"] = 231000
	t.check(Session.peer_late(p, 231000 + 11000), "last word 31 s after its load, 11 s of silence: late")
	t.check(not Session.peer_late(p, 231000 + 10000), "... 10 s: on time")
	p["seen"] = 199000   # its load was over before the host's, which opened the window: no word since
	t.check(not Session.peer_late(p, 199000 + 13000), "no word since its load ended, 13 s: kept")

func test_mp_drop_settling_input(t) -> void:
	var p := _peer("active", 205000, {"load_ms": 0, "settle_ms": 200000, "held": 16000})
	t.check(not Session.input_late(p, 205000), "5 s after its load, 16 s without input: kept")
	p["held"] = 30000
	t.check(not Session.input_late(p, 205000), "... 30 s: kept")
	p["held"] = 31000
	t.check(Session.input_late(p, 205000), "... 31 s: late")
	p["seen"] = 231000
	p["held"] = 16000
	t.check(Session.input_late(p, 231000), "31 s after its load, 16 s without input: late")
	p["held"] = 15000
	t.check(not Session.input_late(p, 231000), "... 15 s: on time")

## join-wait: a load is told once and answered once. Nothing answers a load the host never told of, one answered already,
## or a turn the host has not reached.
func test_mp_drop_one_answer_for_each_load(t) -> void:
	var s = Session.new()
	var p := _peer("active", 5000)
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 300}, 400), "no load was told: no answer to it")
	s._load_told(p, 300)
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 299}, 300), "the word about an older turn is none")
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 9000000}, 300), "nor about a turn that is still to come")
	t.check(not Session._load_answered(p, {"t": "in", "u": 300}, 300), "nor an input")
	t.check(Session._load_answered(p, {"t": "loaded", "u": 300.0}, 300), "its own word is")
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 300}, 300), "... once")
	t.check(not Session._load_answered(p, {"t": "hash", "u": 389}, 389), "... and no hash after it is one more")
	s._load_told(p, 420)
	s._load_told(p, 420)
	t.check(Session._load_answered(p, {"t": "loaded", "u": 431}, 440), "a joiner whose colony lands late names a later turn")
	t.check(not Session._load_answered(p, {"t": "loaded", "u": 431}, 440), "told twice, still one load")
	s.free()

## The same with real connections: Bob, who has loaded, says so again and names turns to come; then Sam joins. He gets no
## new 30 s from any of it.
func test_mp_drop_loaded_again_gives_no_time(t) -> void:
	var r = Rig.new(t, "drop_again")
	if r.h == null:
		return
	var x = r.knock("drop-agn-bob-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return String(r.row("Bob").get("state", "")) == "active", 20000), "Bob is sent the world: '%s'" % x.why())
	var u := int(r.row("Bob").get("load_u", 0))
	x.say({"t": "loaded", "u": u})
	t.check(r.pump(func(): return int(r.row("Bob").get("settle_ms", 0)) > 0, 5000), "his load is over")
	var at := int(r.row("Bob").get("settle_ms", 0))
	r.wait(50)
	x.say({"t": "loaded", "u": u})
	x.say({"t": "loaded", "u": 900000000})
	r.wait(200)
	t.check(int(r.row("Bob").get("settle_ms", 0)) == at, "the same word again, and one about a turn to come: no new 30 s")
	r.stop()

## Sam's game has loaded the world for Bob's join while the host still loads it: his 30 s are there from his word on.
func test_mp_drop_loaded_before_the_host(t) -> void:
	var r = Rig.new(t, "drop_fast")
	if r.h == null:
		return
	var c = r.join("drop-fst-sam-0123456789abcdef", "Sam")
	t.check(r.inside(c) and r.turns(10), "Sam is in: '%s'" % r.ended(c))
	var sam: Dictionary = r.row("Sam")
	t.check(r.pump(func(): return int(sam.get("load_ms", 1)) == 0, 5000), "his own load is over")
	sam.settle_ms = 1   # ... and long ago
	r.h.ls.pace = true
	r.h.ls.step_ms = 0  # the host loads over several frames
	var x = r.knock("drop-fst-bob-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	var t0 := Time.get_ticks_msec()
	while not r.h.ls.loading() and Time.get_ticks_msec() - t0 < 10000:
		r.h.tick(0.01)
		if not r.h.ls.loading():
			c.tick(0.01)
		x.poll()
		OS.delay_msec(1)
	t.check(r.h.ls.loading(), "the host loads for Bob's join: '%s'" % x.why())
	# A slow host: it reads what comes, and its load goes no further.
	t0 = Time.get_ticks_msec()
	while int(sam.settle_ms) <= 1 and Time.get_ticks_msec() - t0 < 3000:
		c.tick(0.01)
		r.h._poll_host()
		OS.delay_msec(1)
	t.check(int(sam.settle_ms) > 1 and int(sam.load_ms) == 0, "Sam has loaded first, and his 30 s have begun")
	sam.seen = int(sam.seen) - 13000
	r.h._poll_host()
	t.check(r.h.ls.loading() and r.logged("Sam timed out") == 0 and String(r.row("Sam").get("state", "")) == "active",
		"13 s of silence while the host still loads: kept")
	r.stop()

## Sam's line dies in the moment Bob's join goes out: his game never says that it loads. He keeps the 10 s he had, and the
## join gives him no 120. Ann's game says it, and may be silent for as long as a slow PC loads.
func test_mp_drop_join_gives_a_dead_line_no_time(t) -> void:
	var r = Rig.new(t, "drop_dead_join")
	if r.h == null:
		return
	var c = r.join("drop-ded-sam-0123456789abcdef", "Sam")
	var ann = r.join("drop-ded-ann-0123456789abcdef", "Ann")
	t.check(r.inside(c) and r.inside(ann) and r.turns(10), "Sam and Ann are in: '%s' '%s'" % [r.ended(c), r.ended(ann)])
	var sam: Dictionary = r.row("Sam")
	t.check(r.pump(func(): return int(sam.get("load_ms", 1)) == 0 and int(r.row("Ann").get("load_ms", 1)) == 0, 5000), "their own loads are over")
	sam.settle_ms = 0   # ... and so are the 30 s after it (1 is not long ago: this test's process is seconds old)
	var a: Dictionary = r.row("Ann")
	a.settle_ms = 0
	var began := [0]
	r.h.ls.snapshot_out.connect(func(_s, _u, _x):
		r.clients.erase(c)   # Sam's game gets no word of it
		r.clients.erase(ann))   # (Ann's is asked below, one step at a time)
	ann.attached.connect(func(_s, _first): began[0] = int(ann._loading_u))
	var x = r.knock("drop-ded-bob-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return String(r.row("Bob").get("state", "")) == "active", 20000), "Bob is sent the world: '%s'" % x.why())
	t.check(int(a.get("load_ms", 0)) == 0, "nobody has said yet that he loads")
	var u := int(a.get("load_u", 0))
	var t0 := Time.get_ticks_msec()
	while began[0] == 0 and Time.get_ticks_msec() - t0 < 5000:
		ann.tick(0.0)
		OS.delay_msec(1)
	t.check(u > 0 and began[0] == u, "Ann's game says it loads before the slow part begins: %d of %d" % [began[0], u])
	r.h._host_msg(_id_of(r, "Ann"), {"t": "loading", "u": u})   # (her "loaded" may be on its way too: its word alone here)
	var at := int(a.get("load_ms", 0))
	t.check(at > 0 and not Session.peer_late(a, at + 110000), "she may load for 110 s")
	a.load_ms = 777
	r.h._host_msg(_id_of(r, "Ann"), {"t": "loading", "u": u})
	r.h._host_msg(_id_of(r, "Ann"), {"t": "loading", "u": u + 1})
	t.check(int(a.load_ms) == 777, "the word counts once for a load, and only for one the host told of")
	a.load_ms = at
	sam.seen = int(sam.seen) - 11000
	r.wait(100)
	t.check(r.logged("Sam timed out") > 0, "Sam is out after 10 s, as without the join")
	t.check(r.logged("Ann timed out") == 0, "Ann is not")
	for e in [c, ann]:
		e.close()
		e.free()
	r.stop()

static func _id_of(r, who: String) -> int:
	for id in r.h._peers:
		if String(r.h._peers[id].get("name", "")) == who:
			return id
	return -1

## Bob joins, and Sam's line goes dead right after Sam's world stands again, before his next checkpoint (his hashes are
## held back here): the world waits 30 s for him, never 120. Bob's game (a bare connection) really loads: he is kept.
func test_mp_drop_line_dead_after_a_join(t) -> void:
	var r = Rig.new(t, "drop_after_join")
	if r.h == null:
		return
	var c = r.join("drop-sam-key-0123456789abcdef", "Sam")
	t.check(r.inside(c) and r.turns(10), "Sam is in: '%s'" % r.ended(c))
	c.ls.to_host.disconnect(c._send_client)
	c.ls.to_host.connect(func(m):
		if String(m.t) != "hash":
			c._send_client(m))
	var again := [0]
	c.attached.connect(func(_s, _first): again[0] += 1)
	var x = r.knock("drop-bob-key-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return again[0] > 0 and String(r.row("Bob").get("state", "")) == "active", 20000),
		"Bob is sent the world, Sam's is loaded again: '%s'" % x.why())
	r.wait(300)                 # Sam's next frames: his word is with the host
	r.clients.erase(c)          # and now his game says nothing more
	# As if 13 s had passed, then 31: his last word is moved back. Never load_ms: the test is seconds old, so that would reach 0,
	# which means "not loading". Bob's row is asked about a later time instead.
	var sam: Dictionary = r.row("Sam")
	t.check(int(sam.get("load_ms", 1)) == 0, "the host knows Sam's load is over")
	sam.seen = int(sam.seen) - 13000
	r.wait(200)
	t.check(r.logged("Sam timed out") == 0, "13 s of silence right after his load: kept")
	sam.seen = int(sam.seen) - 18000
	r.wait(200)
	t.check(r.logged("Sam timed out") > 0, "31 s: Sam is out, long before 120")
	t.check(r.logged("silence timer (30 s: the silence limit after a load)") == 1, "the log says which limit it was")
	var b: Dictionary = r.row("Bob")
	var now := Time.get_ticks_msec()
	t.check(String(b.get("state", "")) == "active" and int(b.get("load_ms", 0)) > 0, "Bob is still loading")
	t.check(not b.is_empty() and not Session.peer_late(b, now + 11000), "... and kept after 11 s of silence")
	t.check(not b.is_empty() and not Session.peer_late(b, now + 60000), "... and after 60 s")
	c.close()
	c.free()
	r.stop()

## v031-settle: Sam's game says "loaded" and then freezes for 13 s: once just joined, once as the older player while Ann
## joins. Each time everybody reads who is waited for, and he plays on in his colony without a new copy of the world.
func test_mp_drop_freeze_after_loaded(t) -> void:
	var r = Rig.new(t, "drop_freeze")
	if r.h == null:
		return
	var c = r.join("drop-frz-sam-0123456789abcdef", "Sam")
	_freeze(t, r, c, null, "just joined")
	var ann = r.join("drop-frz-ann-0123456789abcdef", "Ann")
	t.check(r.inside(ann), "Ann is in: '%s'" % r.ended(ann))
	_freeze(t, r, c, ann, "Ann joins")
	t.check(r.logged("again (desync)") == 0, "nobody needed a new copy of the world")
	r.stop()

func _freeze(t, r, c, other, when: String) -> void:
	r.pump(func(): return int(r.row("Sam").get("load_ms", 1)) == 0, 20000)
	t.check(r.inside(c) and int(r.row("Sam").get("load_ms", 1)) == 0, "%s: Sam's load is over: '%s'" % [when, r.ended(c)])
	var pid: int = c.my_pid
	r.clients.erase(c)   # his game stands still
	r.wait(100)          # what it had sent is read
	var sam: Dictionary = r.row("Sam")
	if not sam.is_empty():
		sam.seen = int(sam.seen) - 13000
	r.pump(func(): return r.h.line_now == "Waiting for Sam..." and (other == null or other.line_now == "Waiting for Sam..."), 4000)
	t.check(r.h.line_now == "Waiting for Sam...", "%s: the host reads who is waited for: '%s'" % [when, r.h.line_now])
	if other != null:
		t.check(other.line_now == "Waiting for Sam...", "%s: so does the other player: '%s'" % [when, other.line_now])
	t.check(r.logged("Sam timed out") == 0, "%s: 13 s frozen right after his load: not timed out" % when)
	r.clients.append(c)
	t.check(r.turns(40) and r.inside(c), "%s: he plays on: '%s'" % [when, r.ended(c)])
	t.check(int(r.row("Sam").get("pid", -9)) == pid and c.my_pid == pid, "%s: in the same colony" % when)
	t.check(other == null or r.inside(other), "%s: the other player is still in" % when)

## While a player loads, the turn the world stands at waits for it: that wait is the load's, and is not held against it
## when the load ends a moment before its first input is here.
func test_mp_drop_long_load_is_not_held_against_him(t) -> void:
	var r = Rig.new(t, "drop_held")
	if r.h == null:
		return
	var x = r.knock("drop-held-bob-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return int(r.row("Bob").get("held", 0)) > 0, 10000), "the world waits for Bob, who loads: '%s'" % x.why())
	var b: Dictionary = r.row("Bob")
	b["held"] = 40000   # a slow PC: 40 s of it
	x.say({"t": "loaded", "u": int(b.get("load_u", 0))})
	r.wait(500)
	t.check(r.logged("has loaded the world") > 0, "the host has his word")
	t.check(r.logged("Bob timed out") == 0 and String(r.row("Bob").get("state", "")) == "active", "he is not taken out for it: '%s'" % x.why())
	r.stop()

## join-wait: the long wait for a player who has just loaded is there once. Bob holds the world up for 29 s, sends one input
## and holds it up again: the second time he has the ordinary 15 s, not 30 more.
func test_mp_drop_long_wait_is_there_once(t) -> void:
	var r = Rig.new(t, "drop_once")
	if r.h == null:
		return
	var x = r.knock("drop-onc-bob-0123456789abcdef", r.h.code)
	x.say({"t": "names", "name": "Bob", "civ": "Bobland"})
	t.check(r.pump(func(): return String(r.row("Bob").get("state", "")) == "active", 20000), "Bob is sent the world: '%s'" % x.why())
	x.say({"t": "loaded", "u": int(r.row("Bob").get("load_u", 0))})
	t.check(r.pump(func(): return int(r.row("Bob").get("settle_ms", 0)) > 0 and r.h.ls.missing().size() == 1 and r.h.ls.stall_ms() > 0, 5000),
		"he has loaded, and the world waits for him")
	r.wait(20)
	_hold(r, 29000)
	t.check(r.logged("Bob timed out") == 0, "29 s: kept")
	var u: int = r.h.ls.turn
	x.say({"t": "in", "u": u, "c": []})
	t.check(r.pump(func(): return r.h.ls.turn > u and r.h.ls.stall_ms() > 0, 5000), "one input: the world goes on, and waits again")
	r.wait(20)
	_hold(r, 14000)
	t.check(r.logged("Bob timed out") == 0, "14 s more: kept, as any player")
	_hold(r, 2500)
	t.check(r.logged("Bob timed out") == 1, "16 s more: out")
	t.check(r.logged("(15 s: the limit for holding the world up)") == 1, "and the log names that limit")
	r.stop()

## The host counts `ms` more of waiting, in its own steps.
func _hold(r, ms: int) -> void:
	for i in ms / Session.HELD_STEP_MS:
		if r.logged("Bob timed out") == 0:
			r.h._watch_inputs(Time.get_ticks_msec(), Session.HELD_STEP_MS)

## The same player opens the game a second time: the first window says why it is out, in a friend's game and on a server.
func test_mp_drop_same_player_twice(t) -> void:
	for server in [false, true]:
		var r = Rig.new(t, "drop_twice_%s" % server, server)
		if r.h == null:
			return
		var a = r.join("drop-twice-key-0123456789abcdef", "Sam")
		t.check(r.inside(a) and r.turns(10), "Sam is in: '%s'" % r.ended(a))
		var b = r.join("drop-twice-key-0123456789abcdef", "Sam")
		r.pump(func(): return r.ended(a) != "", 5000)
		t.check(r.ended(a) == "You joined this world from another window or computer, so it closed here.",
			"the first window: '%s'" % r.ended(a))
		t.check(r.inside(b) and r.turns(10), "the second is in: '%s'" % r.ended(b))
		r.stop()

func test_mp_slow_wait_log(t) -> void:
	var s = Session.new()
	s.role = "host"
	s.server = true
	s.log_lines = false
	var logs: Array = []
	s.log_tap = func(line): logs.append(line)
	s._wait_log_at = 60000
	s._peers = {1: _peer("active", 0), 2: _peer("active", 0, {"slot": 2, "pid": 0, "name": "Sam"})}
	s.ls.sim = {"paused": false}
	s.ls.roster = {1: {"from": 1}, 2: {"from": 1}}
	s.ls.turn = 1
	s.ls.last_stall_ms = 1000
	var msg := {"t": "in", "u": 1, "c": []}
	s._polled_ms = 1266
	s._host_msg(1, msg, 0, 16)   # missing for exactly 250 ms at the last poll
	s._polled_ms = 1620
	s._host_msg(1, msg)   # duplicate while Sam is still missing
	s._host_msg(2, {"t": "in", "u": 4, "c": []})   # input sent ahead
	s._host_msg(2, msg)
	s.ls.turn = 2
	s.ls.last_stall_ms = 2000
	msg.u = 2
	s._polled_ms = 2267
	s._host_msg(1, msg, 0, 16)
	s._polled_ms = 2400
	s._host_msg(2, msg)
	s._log_waits(59999)
	t.check(logs.is_empty(), "no early summary")
	s._log_waits(60000)
	t.check(logs == ["net: last minute waited for Bob 1 time, longest 251 ms, Sam 2 times, longest 620 ms"],
		"one line with each player's own waits: %s" % str(logs))
	logs.clear()
	s.ls.turn = 3
	s.ls.last_stall_ms = 119900
	s._log_waits(120000)
	t.check(logs.is_empty(), "a quiet minute prints nothing")
	s._polled_ms = 120200
	msg.u = 3
	s._host_msg(1, msg)
	s._host_msg(2, msg)
	s._peers.erase(1)
	s._peers[3] = _peer("active", 0)   # Bob rejoined
	s._log_waits(179999)
	t.check(logs.is_empty(), "a quiet minute also resets the timer")
	s._log_waits(180000)
	t.check(logs == ["net: last minute waited for Sam 1 time, longest 300 ms"], "new minute and new peers start fresh")
	s.free()

func test_mp_slow_wait_host_pause(t) -> void:
	var s = Session.new()
	s.role = "host"
	s.log_lines = false
	var logs: Array = []
	s.log_tap = func(line): logs.append(line)
	s._wait_log_at = 60000
	s._peers = {1: _peer("active", 0)}
	s.ls.sim = {"paused": false}
	s.ls.roster = {1: {"from": 1}}
	s.ls.turn = 1
	s.ls.last_stall_ms = 1000
	s._polled_ms = 1500
	s._log_waits(1500, 500)
	s._host_msg(1, {"t": "in", "u": 1, "c": []}, 0, 500)
	s._log_waits(60000)
	t.check(logs == ["net: last minute this PC paused 1 time, longest 500 ms"],
		"input was ready after the host paused: %s" % str(logs))
	logs.clear()
	s.ls.turn = 2
	s.ls.last_stall_ms = 61000
	s._polled_ms = 61636
	s._host_msg(1, {"t": "in", "u": 2, "c": []}, 0, 16)
	s._log_waits(63000, 810)
	s._log_waits(64000, 251)
	s._log_waits(120000)
	t.check(logs == ["net: last minute waited for Bob 1 time, longest 620 ms; this PC paused 2 times, longest 810 ms"],
		"one line counts the wait and this PC's pauses separately: %s" % str(logs))
	s.free()

func test_mp_slow_wait_exclusions(t) -> void:
	var s = Session.new()
	s.role = "host"
	s.ls.sim = {"paused": true}
	s.ls.roster = {1: {"from": 1}}
	s.ls.turn = 1
	var p := _peer("active", 0)
	s._note_wait(p, 500)
	s.ls.sim.paused = false
	p.state = "joining"
	s._note_wait(p, 500)
	p.state = "active"
	p["load_ms"] = 100
	s._note_wait(p, 500)
	p.load_ms = 0
	p["loaded_during"] = 1
	s._note_wait(p, 500)
	t.check(not p.has("wait_count"), "pause, join and load time do not count")
	s.ls.turn = 2
	s._note_wait(p, 500)
	t.check(int(p.get("wait_count", 0)) == 1, "a later turn counts normally")
	s._wait_log_at = 60000
	s._log_waits(1000, 250)
	s.ls.sim.paused = true
	s._log_waits(1500, 500)
	s.ls.sim.paused = false
	s.ls.stopped = "stopped"
	s._log_waits(2000, 500)
	s.ls.stopped = ""
	s.server = true
	s._log_waits(2500, 500)
	s.log_lines = false
	s._peers = {1: _peer("joining", 0, {"pid": -1, "q": []})}
	s._send_snapshot([1], 2, "{}")
	s._log_waits(3000, 500)
	t.check(s._pause_count == 0, "250 ms, paused, stopped, idle and saving a join snapshot do not count")
	s._log_waits(3500, 500)
	t.check(s._pause_count == 1, "only the gap with the snapshot is skipped")
	s.free()

func test_mp_drop_guest_gets_a_reason(t) -> void:
	var line: String = Session.T_TIMED_OUT_GUEST % (Session.KICK_AFTER_MS / 1000)
	t.check(line.length() <= 120, "the reason fits a close frame (_refuse sends 120 chars): %d" % line.length())
	t.check(Session.close_why(4001, line, true, false) == line, "a time-out shows its line in the world")
	t.check(Session.close_why(4001, line, false, false) == line, "and while joining")
	t.check(line.contains("10 seconds") and line.contains("Join again"), "worded: %s" % line)
	var host_line: String = Session.T_TIMED_OUT_HOST % ["Bob", Session.KICK_AFTER_MS / 1000]
	t.check(host_line.begins_with("Bob timed out") and host_line.contains("10 s"), "host line: %s" % host_line)

## The guest side of the same drop: the round trip at a join or resync re-attaches the view to a new World, and
## ChunkRenderer.setup used to wait there for its running chunk task. That task is low priority, so on a busy PC it
## sat behind a just-joined game's warm-up work (biome bake, army/civ art) and the guest froze 17-45 s (mp_real
## 7dac49fc: "chunks.setup 45193"). Now setup never waits: the task is marked stale and its bytes are dropped.
func scene_test_mp_drop_world_swap_never_waits(t) -> void:
	var r = ChunkRenderer.new()
	t.root.add_child(r)
	var a = World.new(31337)
	r.world = a
	r._agen = a.gen.clone()
	r._task_key = Vector2i(3, 2)
	var gate := [false]
	r._task = WorkerThreadPool.add_task(_stuck_task.bind(gate), true, "test: running chunk task")
	var b = World.new(31337)
	var t0 := Time.get_ticks_msec()
	r.setup(b)
	var ms := Time.get_ticks_msec() - t0
	t.check(ms < 2000, "setup(new World) waited %d ms for a running chunk task" % ms)
	t.check(r._task >= 0 and r._task_stale, "running task kept and marked stale (task %d, stale %s)" % [r._task, r._task_stale])
	t.check(r.world == b and r._agen == null, "view on the new World with no WorldGen of the old one")
	gate[0] = true
	r.drain_async()
	t.check(r._task == -1 and not r._task_stale, "stale task reaped")
	t.check(not a.has_chunk(3, 2) and not b.has_chunk(3, 2), "stale bytes never adopted")
	r.queue_free()

## A chunk task still running at the swap (as if stuck in the low-priority queue): ends when the gate opens, 5 s at most.
func _stuck_task(gate: Array) -> void:
	var t_end := Time.get_ticks_msec() + 5000
	while not gate[0] and Time.get_ticks_msec() < t_end:
		OS.delay_msec(2)
