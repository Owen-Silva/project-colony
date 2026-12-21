extends RefCounted
## Lane net-fix B7 and C5: a message that is too big for the socket, and a header of the host's world that is wrong.

const Rig = preload("res://tests/net_rig.gd")
const Session = preload("res://net/session.gd")

const SAM := "send-sam-key-0123456789abcdef"
const BOB := "send-bob-key-0123456789abcdef"

static func _wait_line(who: String) -> String:
	return JSON.stringify({"t": "wait", "who": [who], "pids": []})

## Big messages arrive, in order and whole, also several at once (each waits for room).
func test_net_send_big_messages_arrive(t) -> void:
	var r = Rig.new(t, "nsend_big")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(sam), "Sam is in: '%s'" % r.ended(sam))
	var id: int = r.h._peer_of_pid(1)
	var big := 3 * 1024 * 1024
	for ch in ["a", "b", "c"]:
		r.h._queue(id, _wait_line(ch.repeat(big)))
	r.h._queue(id, JSON.stringify({"t": "desync_part", "why": "the last one", "info": {}}))
	var got := func(): return not sam._host_wait.is_empty() and String(sam._host_wait[0]).begins_with("c")
	t.check(r.pump(got, 20000) and String(sam._host_wait[0]).length() == big, "three of 3 MB arrive whole, the last one last")
	t.check(r.turns(30) and r.inside(sam) and int(r.row("Sam").slot) >= 0, "and Sam plays on: '%s'" % r.ended(sam))
	r.stop()

## One the socket never takes: that player is told and dropped at once; the others play on.
func test_net_send_too_big_drops_one(t) -> void:
	var r = Rig.new(t, "nsend_huge")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	var bob = r.join(BOB, "Bob")
	t.check(r.inside(sam) and r.inside(bob), "Sam and Bob are in")
	r.h._queue(r.h._peer_of_pid(1), _wait_line("x".repeat(Session.WS_BUNDLES + 1024)))
	r.pump(func(): return r.ended(sam) != "", 8000)
	t.check(r.ended(sam) == Session.T_NO_SEND, "Sam is told: '%s'" % r.ended(sam))
	t.check(r.logged("could not be sent") == 1, "the log has it once: %d" % r.logged("could not be sent"))
	t.check(r.turns(60) and r.inside(bob), "Bob and the host play on")
	r.leave(sam)
	sam = r.join(SAM, "Sam")
	t.check(r.inside(sam) and sam.my_pid == 1, "and Sam can come back: '%s'" % r.ended(sam))
	r.stop()

## C5: only a header with sizes and fields that make sense is gone by; a wrong one ends the join in words.
func test_net_send_snapshot_header(t) -> void:
	var good := {"t": "snap", "u": 5.0, "me": 1.0, "roster": {}, "parts": 1.0, "raw": 5000000.0, "z": 400000.0}
	t.check(Session.snap_ok(good), "a real one")
	for bad in [["raw", 1.0e12], ["raw", -1.0], ["raw", "9"], ["z", 1.0e12], ["z", null], ["roster", []], ["u", "x"], ["me", {}],
			["parts", []]]:
		var m := good.duplicate()
		m[bad[0]] = bad[1]
		t.check(not Session.snap_ok(m), "%s = %s is not one" % [bad[0], str(bad[1])])
	var r = Rig.new(t, "nsend_snap")
	if r.h == null:
		return
	var sam = r.join(SAM, "Sam")
	t.check(r.inside(sam), "Sam is in")
	good["raw"] = 1.0e12
	r.h._queue(r.h._peer_of_pid(1), JSON.stringify(good))
	r.pump(func(): return r.ended(sam) != "", 5000)
	t.check(r.ended(sam) == Session.T_BAD_SNAP, "a host stating a world of 1 TB: '%s'" % r.ended(sam))
	r.stop()
