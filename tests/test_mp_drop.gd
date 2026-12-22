extends RefCounted
## Lane v021-drop (net/MP_CONTRACT.md "Silence and time-outs"): the host's silence rule, Session.peer_late /
## Session.load_done. A player loading a world (a joiner from its welcome until its view is built; every player at a
## join's or resync's round trip until a checkpoint hash past it) is never dropped by the 10 s KICK_AFTER_MS rule, only
## after LOAD_MS; a player in the world (load done) still goes after KICK_AFTER_MS; a time-out reaches the guest as a
## line (4001 close, close_why), never a bare "Lost connection".

const Session = preload("res://net/session.gd")
const World = preload("res://sim/world.gd")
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
