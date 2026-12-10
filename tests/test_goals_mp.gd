extends RefCounted
## Lane goal-cards (sim/goals.gd): goal cards in 2-player lockstep. A host and a client Lockstep wired in memory (the
## tests/test_lockstep.gd loopback, copied: every message goes through JSON like on the wire). pid 0 (host) and pid 1
## (client) pick DIFFERENT goals through their own Sim.enqueue; both machines end with the same state hash, and each
## player's goal is their own on both machines (then pid 1 drops its goal and pid 0's stays).

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")

class Loop extends RefCounted:
	var host = Lockstep.new()
	var cl = Lockstep.new()
	var to_cl: Array = []
	var to_host: Array = []
	var desyncs: Array = []
	func _init(seed: int) -> void:
		var s = Sim.new()
		s.new_game(seed)
		host.pace = false
		cl.pace = false
		host.start_host(s, "Host")
		host.bundle_out.connect(func(t): to_cl.append(["b", t]))
		host.snapshot_out.connect(func(slots, u, text): to_cl.append(["snap", [u, text, host.roster.duplicate(true)]]))
		host.desynced.connect(func(i): desyncs.append(i))
		cl.desynced.connect(func(i): desyncs.append(i))
		cl.to_host.connect(func(m): to_host.append(JSON.stringify(m)))
	func dispose() -> void:
		for o in [host, cl]:
			o.stop()
			for sg in o.get_signal_list():
				for c in o.get_signal_connection_list(sg.name):
					o.disconnect(sg.name, c.callable)
	func join() -> int:
		return host.host_add_player(1, "Guest")
	func pump() -> void:
		for m in to_cl:
			if m[0] == "b":
				if cl.sim != null:
					cl.client_bundle(JSON.parse_string(m[1]))
			else:
				var s2 = Sim.new()
				SaveSystem.from_json(m[1][1], s2)
				var r = JSON.parse_string(JSON.stringify(m[1][2]))
				if cl.sim != null:
					cl.client_snap(s2, m[1][0], r)
				else:
					cl.start_client(s2, 1, m[1][0], r)
		to_cl.clear()
		for t in to_host:
			var m = JSON.parse_string(t)
			if m.t == "in":
				host.host_input(1, int(m.u), m.c)
			elif m.t == "hash":
				host.host_hash(1, int(m.u), int(m.h), int(m.tick))
			elif m.t == "desync_seen":
				host.host_resync(1, int(m.info.turn))
		to_host.clear()
	func run(n: int) -> void:
		for i in n:
			if host.ready():
				host.run_next()
			pump()
			if cl.sim != null and cl.ready():
				cl.run_next()
			pump()
	## Bring the client to the host's turn.
	func settle() -> void:
		var guard := 0
		while cl.sim != null and cl.turn < host.turn and guard < 60:
			pump()
			if cl.ready():
				cl.run_next()
			pump()
			guard += 1

static func _goals(s, pid: int):
	return s.players[pid].goals

func test_goals_mp_two_players_own_goals(t) -> void:
	var L := Loop.new(515151)
	L.run(30)
	L.join()
	L.run(60)
	t.check(L.cl.sim != null, "the client got the world")
	if L.cl.sim == null:
		L.dispose()
		return
	t.check(L.host.sim.players.size() == 2 and L.cl.sim.players.size() == 2, "two colonies on both machines")
	var hs = L.host.sim
	var cs = L.cl.sim
	var o0: Array = _goals(hs, 0).offer(hs.players[0].colony, 0)
	var o1: Array = _goals(cs, 1).offer(cs.players[1].colony, 1)
	t.check(not o0.is_empty() and not o1.is_empty(), "both players are offered cards: %s / %s" % [o0, o1])
	t.check(o0.is_empty() or o1.is_empty() or o0[0] != o1[0], "the two players' first offers differ (rotation by pid): %s / %s" % [o0, o1])
	# Each player picks from its own offer: pid 0 roof, pid 1 food (both tier 1, so open on a fresh landing).
	hs.enqueue(Commands.goal_pick(hs.tick, "roof"))
	cs.enqueue(Commands.goal_pick(cs.tick, "food"))
	L.run(Lockstep.INPUT_DELAY + 20)
	L.settle()
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	t.check(L.cl.turn == L.host.turn, "same turn: %d / %d" % [L.cl.turn, L.host.turn])
	for pair in [["host", hs], ["client", cs]]:
		var s = pair[1]
		t.check(_goals(s, 0).active == "roof", "%s: pid 0's goal is roof ('%s')" % [pair[0], _goals(s, 0).active])
		t.check(_goals(s, 1).active == "food", "%s: pid 1's goal is food ('%s')" % [pair[0], _goals(s, 1).active])
	t.check(Lockstep.state_hash(cs) == Lockstep.state_hash(hs), "same state hash at turn %d (tick %d)" % [L.host.turn, hs.tick])
	t.check(hs.state_hash() == cs.state_hash(), "same sim state_hash")
	# Step on through several goal checks (30-tick cadence): still equal.
	L.run(120)
	L.settle()
	t.check(L.desyncs.is_empty() and Lockstep.state_hash(cs) == Lockstep.state_hash(hs), "still equal after %d ticks" % hs.tick)
	# pid 1 drops its goal; pid 0's stays.
	cs.enqueue(Commands.goal_op(cs.tick, "drop"))
	hs.enqueue(Commands.goal_op(hs.tick, "dismiss"))   # an op that does nothing visible with an active goal: state only
	L.run(Lockstep.INPUT_DELAY + 20)
	L.settle()
	for pair in [["host", hs], ["client", cs]]:
		var s = pair[1]
		t.check(_goals(s, 0).active == "roof" and _goals(s, 0).dismissed, "%s: pid 0 still on roof (dismissed set)" % pair[0])
		t.check(_goals(s, 1).active == "" and not _goals(s, 1).dismissed, "%s: pid 1 dropped its goal" % pair[0])
	t.check(L.desyncs.is_empty() and Lockstep.state_hash(cs) == Lockstep.state_hash(hs), "equal after the drop")
	# The 2-player save carries both players' goals.
	var copy = Sim.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(hs, L.host.settings_version), copy)
	t.check(err == "" and Lockstep.state_hash(copy) == Lockstep.state_hash(hs), "the host's save loads equal: '%s'" % err)
	t.check(err == "" and copy.players.size() == 2 and _goals(copy, 0).active == "roof", "loaded: pid 0's goal")
	L.dispose()
