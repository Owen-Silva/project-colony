extends RefCounted
## Lane v021-drop (net/MP_CONTRACT.md "Silence and time-outs"): the host's silence rule, Session.peer_late /
## Session.load_done. A player loading a world (a joiner from its welcome until its view is built; every player at a
## join's or resync's round trip until a checkpoint hash past it) is never dropped by the 10 s KICK_AFTER_MS rule, only
## after LOAD_MS; a player in the world (load done) still goes after KICK_AFTER_MS; a time-out reaches the guest as a
## line (4001 close, close_why), never a bare "Lost connection".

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
	a["load_ms"] = 0   # a finished load (load_done cleared it) is the 10 s rule again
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

## A player who is done before the host is (its word comes first) gets no long wait at all; the next load is a new one.
func test_mp_drop_loaded_before_the_host(t) -> void:
	var s = Session.new()
	var p := _peer("active", 5000, {"loaded_u": 300})
	s._loading(p, 300)
	t.check(int(p.get("load_ms", 0)) == 0, "loaded before the host was: the 10 s rule")
	s._loading(p, 420)
	t.check(int(p.get("load_ms", 0)) > 0 and int(p.load_u) == 420, "the next join is a new load")
	var j := _peer("joining", 5000)
	s._loading(j, 0)
	t.check(int(j.get("load_ms", 0)) > 0, "a joiner from its welcome on")
	s.free()

## Bob joins, and Sam's line goes dead right after Sam's world stands again, before his next checkpoint (his hashes are
## held back here): the world waits 10 s for him, not 120. Bob's game (a bare connection) really loads: he is kept.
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
	# As if 11 s had passed: his last word is moved back. Never load_ms: the test is seconds old, so that would reach 0,
	# which means "not loading". Bob's row is asked about a later time instead.
	var sam: Dictionary = r.row("Sam")
	sam.seen = int(sam.seen) - Session.KICK_AFTER_MS - 1000
	r.wait(200)
	t.check(r.logged("Sam timed out") > 0, "11 s of silence after his load: Sam is out")
	var b: Dictionary = r.row("Bob")
	var now := Time.get_ticks_msec()
	t.check(String(b.get("state", "")) == "active" and int(b.get("load_ms", 0)) > 0, "Bob is still loading")
	t.check(not b.is_empty() and not Session.peer_late(b, now + 11000), "... and kept after 11 s of silence")
	t.check(not b.is_empty() and not Session.peer_late(b, now + 60000), "... and after 60 s")
	c.close()
	c.free()
	r.stop()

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
