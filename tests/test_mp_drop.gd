extends RefCounted
## Lane v021-drop (net/MP_CONTRACT.md "Silence and time-outs"): the host's silence rule, Session.peer_late /
## Session.load_done. A player loading a world (a joiner from its welcome until its view is built; every player at a
## join's or resync's round trip until a checkpoint hash past it) is never dropped by the 20 s KICK_AFTER_MS rule, only
## after LOAD_MS; a player in the world (load done) still goes after KICK_AFTER_MS; a time-out reaches the guest as a
## line (4001 close, close_why), never a bare "Lost connection".

const Session = preload("res://net/session.gd")

static func _peer(state: String, seen: int, extra := {}) -> Dictionary:
	var p := {"state": state, "t0": 1000, "seen": seen, "slot": 1, "pid": 1, "name": "Bob"}
	p.merge(extra, true)
	return p

func test_mp_drop_constants(t) -> void:
	t.check(Session.KICK_AFTER_MS == 20000, "KICK_AFTER_MS unchanged: %d" % Session.KICK_AFTER_MS)
	t.check(Session.LOAD_MS >= 90000 and Session.LOAD_MS > Session.KICK_AFTER_MS * 4,
		"LOAD_MS leaves a slow PC time to load: %d" % Session.LOAD_MS)

func test_mp_drop_hello_and_naming(t) -> void:
	var h := _peer("hello", 1000)
	t.check(not Session.peer_late(h, 1000 + Session.HELLO_TIMEOUT_MS), "hello: on time at the limit")
	t.check(Session.peer_late(h, 1001 + Session.HELLO_TIMEOUT_MS), "hello: late past HELLO_TIMEOUT_MS")
	var n := _peer("naming", 1000)
	t.check(not Session.peer_late(n, 1000 + Session.KICK_AFTER_MS * 5), "naming: a person typing is no silence")
	t.check(Session.peer_late(n, 1001 + Session.NAMING_TIMEOUT_MS), "naming: late past NAMING_TIMEOUT_MS")

func test_mp_drop_joiner_loading_is_not_dropped(t) -> void:
	# Welcomed at 5000 (its last word: names), waiting for its join turn and then loading: silent all along.
	var j := _peer("joining", 5000, {"load_ms": 5000, "load_u": 0})
	t.check(not Session.peer_late(j, 5000 + Session.KICK_AFTER_MS + 1), "joining: not late after 20 s of silence")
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
	a["load_ms"] = 0   # a finished load (load_done cleared it) is the 20 s rule again
	t.check(Session.peer_late(a, 50001 + Session.KICK_AFTER_MS), "active, load done: 20 s rule")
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

func test_mp_drop_guest_gets_a_reason(t) -> void:
	var line: String = Session.T_TIMED_OUT_GUEST % 20
	t.check(line.length() <= 120, "the reason fits a close frame (_refuse sends 120 chars): %d" % line.length())
	t.check(Session.close_why(4001, line, true, false) == line, "a time-out shows its line in the world")
	t.check(Session.close_why(4001, line, false, false) == line, "and while joining")
	t.check(line.contains("20 seconds") and line.contains("Join again"), "worded: %s" % line)
	var host_line: String = Session.T_TIMED_OUT_HOST % ["Bob", 20]
	t.check(host_line.begins_with("Bob timed out") and host_line.contains("20 s"), "host line: %s" % host_line)
