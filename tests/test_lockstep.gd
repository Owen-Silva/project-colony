extends RefCounted
## Lane lockstep: multiplayer turn engine (net/lockstep.gd) and session (net/session.gd).
## Loopback tests wire a host and a client Lockstep in memory (every message goes through JSON like on the wire);
## the WebSocket test runs a real host and client Session over localhost in this process.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")   # lane flaky-tests: OS-picked ports, retried
const Bot = preload("res://tests/lockstep_bot.gd")

## Host + one client in memory. Messages queue up and are delivered by pump() (ordered, like a socket).
class Loop extends RefCounted:
	var host = Lockstep.new()
	var cl = Lockstep.new()
	var to_cl: Array = []          # [kind, payload]
	var to_host: Array = []
	var cut := false               # hold the client's messages (a stalled player); they arrive when cut ends
	var held: Array = []
	var desyncs: Array = []
	var reloads := 0
	func _init(seed: int, world = null) -> void:   # `world`: host this one (join-3), not a new game
		var s = world if world != null else Sim.new()
		if world == null:
			s.new_game(seed)
		host.pace = false
		cl.pace = false
		host.start_host(s, "Host")
		host.bundle_out.connect(func(t): to_cl.append(["b", t]))
		host.snapshot_out.connect(func(slots, u, text): to_cl.append(["snap", [u, text, host.roster.duplicate(true)]]))
		host.desynced.connect(func(i): desyncs.append(i))
		cl.desynced.connect(_cl_desync)
		cl.to_host.connect(func(m): (held if cut else to_host).append(JSON.stringify(m)))
		cl.reloaded.connect(func(_s): reloads += 1)
	## As the session does: the client tells the host it saw a desync (a second trigger for the reload).
	func _cl_desync(i: Dictionary) -> void:
		desyncs.append(i)
		(held if cut else to_host).append(JSON.stringify({"t": "desync_seen", "info": i}))
	## Drop the lambdas (they hold this Loop: a cycle) so the sims are freed.
	func dispose() -> void:
		for o in [host, cl]:
			o.stop()
			for sg in o.get_signal_list():
				for c in o.get_signal_connection_list(sg.name):
					o.disconnect(sg.name, c.callable)
	## The guest joins on slot 1 as a new colony; returns its pid (1: the host's colony is 0).
	func join() -> int:
		return host.host_add_player(1, "Guest")
	func pump() -> void:
		if not cut and not held.is_empty():
			to_host.append_array(held)
			held.clear()
		for m in to_cl:
			if m[0] == "b":
				if cl.sim != null:
					cl.client_bundle(JSON.parse_string(m[1]))
			else:
				var s2 = Sim.new()
				SaveSystem.from_json(m[1][1], s2)
				var r = JSON.parse_string(JSON.stringify(m[1][2]))
				if cl.sim != null:
					cl.client_snap(s2, m[1][0], r)        # a resync (Session._snap_chunk does the same)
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
	## Up to n host turns, each followed by the client catching up; bots act on their own machine.
	func run(n: int, hb = null, cb = null) -> void:
		for i in n:
			if hb != null:
				hb.act(host.sim, host.turn)
			if host.ready():
				host.run_next()
			pump()
			if cl.sim != null:
				if cb != null:
					cb.act(cl.sim, cl.turn)
				if cl.ready():
					cl.run_next()
			pump()

func test_lockstep_loopback_two_players_stay_equal(t) -> void:
	var L := Loop.new(424242)
	var hb := Bot.new(0)
	var cb := Bot.new(1)
	L.run(40, hb)                              # the host plays alone first
	L.join()
	L.run(900, hb, cb)
	t.check(L.cl.sim != null, "client got the world")
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	t.check(L.cl.turn >= 800, "client ran turns: %d (host %d)" % [L.cl.turn, L.host.turn])
	# Bring both to the same turn and compare the full hash.
	var guard := 0
	while L.cl.turn < L.host.turn and guard < 50:
		L.pump()
		if L.cl.ready():
			L.cl.run_next()
		L.pump()
		guard += 1
	t.check(L.cl.turn == L.host.turn, "same turn: %d vs %d" % [L.cl.turn, L.host.turn])
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim), "same state hash at turn %d (tick %d)" % [L.host.turn, L.host.sim.tick])
	t.check(L.host.sim.tick == L.cl.sim.tick, "same tick %d / %d" % [L.host.sim.tick, L.cl.sim.tick])
	t.check(L.host.sim.tick > 900, "speed changes ran: tick %d after %d turns" % [L.host.sim.tick, L.host.turn])
	# Both players' commands landed on both machines: the guest's waypoint is on the host (on the guest's own colony's
	# map, players[1]), the host's speed on the guest.
	t.check(L.host.sim.players.size() == 2 and L.cl.sim.players.size() == 2, "two colonies: %d / %d" % [L.host.sim.players.size(), L.cl.sim.players.size()])
	var guest_wp := false
	for w in L.host.sim.players[1].explore.waypoints:
		if String(w.get("name", "")).begins_with("P1 "):
			guest_wp = true
	t.check(guest_wp, "the guest's waypoint reached the host")
	var host_wp := false
	for w in L.host.sim.players[0].explore.waypoints:
		if String(w.get("name", "")).begins_with("P1 "):
			host_wp = true
	t.check(not host_wp, "the guest's waypoint is not on the host's map")
	t.check(hb.log_cmds > 20 and cb.log_cmds > 20, "both bots acted: %d / %d" % [hb.log_cmds, cb.log_cmds])
	L.dispose()

func test_lockstep_join_round_trip_mid_game(t) -> void:
	var L := Loop.new(7)
	var hb := Bot.new(0)
	L.run(200, hb)
	var before: int = L.host.sim.tick
	t.check(L.join() == 1, "the guest gets colony 1")
	L.run(3, hb)
	t.check(L.cl.sim != null and L.cl.sim != L.host.sim, "joined after %d ticks" % before)
	t.check(Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim) or L.cl.turn != L.host.turn, "same state right after the join")
	L.run(200, hb, Bot.new(1))
	t.check(L.desyncs.is_empty(), "no desync after a mid-game join: %s" % [L.desyncs])
	L.dispose()

## The guard for desync recovery (a player reloads the host's world mid-game): with two colonies and both players
## acting, a world loaded from the host's save mid-run equals the live one, then and at every later turn, when a
## replica fed the host's bundles runs it beside the live game.
func test_lockstep_two_player_save_load_mid_run_equals_live(t) -> void:
	var L := Loop.new(31337)
	var hb := Bot.new(0)
	var cb := Bot.new(1)
	L.run(120, hb)
	L.join()
	L.run(240, hb, cb)
	t.check(L.cl.sim != null and L.desyncs.is_empty(), "two colonies running, no desync: %s" % [L.desyncs])
	t.check(L.host.sim.players.size() >= 2, "two colonies (%d)" % L.host.sim.players.size())
	var copy = Sim.new()
	var err := SaveSystem.from_json(SaveSystem.to_json(L.host.sim, L.host.settings_version), copy)
	t.check(err == "", "the save loads: '%s'" % err)
	t.check(Lockstep.state_hash(copy) == Lockstep.state_hash(L.host.sim), "loaded == live at tick %d" % L.host.sim.tick)
	var feed: Array = []
	var tap := func(tx: String) -> void: feed.append(tx)
	L.host.bundle_out.connect(tap)
	var rep = Lockstep.new()
	rep.pace = false
	rep.start_client(copy, 9, L.host.turn, L.host.roster.duplicate(true))
	var rounds := 0
	for r in 6:
		L.run(Lockstep.HASH_EVERY * 2, hb, cb)
		for tx in feed:
			rep.client_bundle(JSON.parse_string(tx))
		feed.clear()
		while rep.ready():
			rep.run_next()
		if rep.turn != L.host.turn:
			t.check(false, "round %d: the replica is at turn %d, the host at %d" % [r, rep.turn, L.host.turn])
			break
		var same: bool = Lockstep.state_hash(rep.sim) == Lockstep.state_hash(L.host.sim)
		t.check(same, "round %d: loaded copy == live at turn %d (tick %d)" % [r, rep.turn, L.host.sim.tick])
		if not same:
			break
		rounds += 1
	var cps := 0
	for u in rep._hashes:
		if L.host._hashes.has(u):
			t.check(int(rep._hashes[u]) == int(L.host._hashes[u]), "checkpoint %d agrees" % int(u))
			cps += 1
	t.check(rounds == 6 and cps >= 6, "%d rounds, %d checkpoints compared" % [rounds, cps])
	t.check(L.desyncs.is_empty(), "the live game stayed in step: %s" % [L.desyncs])
	L.host.bundle_out.disconnect(tap)
	rep.stop()
	L.dispose()

## A desync is reported with its tick, then heals by itself: the client reloads the host's world (no rejoin), nobody
## stops, and the next checkpoints agree.
func test_lockstep_desync_is_reported_with_tick(t) -> void:
	var L := Loop.new(99)
	L.join()
	L.run(50)
	L.cl.sim.colony.stock[0] += 7                # a bug on one machine
	L.run(Lockstep.HASH_EVERY * 2 + 10)
	t.check(not L.desyncs.is_empty(), "desync reported")
	if not L.desyncs.is_empty():
		var d: Dictionary = L.desyncs[0]
		t.check(int(d.tick) > 0 and int(d.turn) > 0, "desync has a tick: %s" % [d])
		t.check(String(d.get("why", "")).begins_with("Desync at tick"), "clear message: '%s'" % String(d.get("why", "")))
	t.check(L.host.stopped == "" and L.cl.stopped == "", "nobody stops: '%s' / '%s'" % [L.host.stopped, L.cl.stopped])
	t.check(L.host.resyncs == 1 and L.cl.resyncs == 1, "the host sent its world once, the client loaded it once (%d, %d)"
		% [L.host.resyncs, L.cl.resyncs])
	t.check(L.cl.out_of_step == "" and not L.cl.awaiting_world(), "the client is back in step: '%s'" % L.cl.out_of_step)
	var n := L.desyncs.size()
	L.run(Lockstep.HASH_EVERY * 4)
	t.check(L.desyncs.size() == n, "no desync after the reload: %s" % [L.desyncs.slice(n)])
	var same := 0
	for u in L.cl._hashes:
		if L.host._hashes.has(u):
			t.check(int(L.cl._hashes[u]) == int(L.host._hashes[u]), "checkpoint %d agrees after the reload" % int(u))
			same += 1
	t.check(same >= 3, "%d checkpoints compared after the reload" % same)
	while L.cl.ready():
		L.cl.run_next()
	t.check(L.cl.turn == L.host.turn and Lockstep.state_hash(L.cl.sim) == Lockstep.state_hash(L.host.sim),
		"same world at turn %d / %d" % [L.cl.turn, L.host.turn])
	L.dispose()

func test_lockstep_stalled_player_pauses_the_world(t) -> void:
	var L := Loop.new(5)
	L.join()
	L.run(30)
	L.cut = true                                 # the guest stops sending
	var at: int = L.host.turn
	L.run(40)
	t.check(L.host.turn <= at + Lockstep.INPUT_DELAY + 1, "host waits for the guest: turn %d -> %d" % [at, L.host.turn])
	t.check(L.host.missing() == [1], "waiting for slot 1: %s" % [L.host.missing()])
	var tick_stalled: int = L.host.sim.tick
	L.run(5)
	t.check(L.host.sim.tick == tick_stalled, "the sim does not move while stalled")
	L.cut = false
	L.run(40)
	t.check(L.host.turn > at + 20, "resumes when the guest is back: %d" % L.host.turn)
	t.check(L.desyncs.is_empty(), "no desync after a stall")
	L.dispose()

func test_lockstep_leave_unblocks_the_host(t) -> void:
	var L := Loop.new(11)
	L.join()
	L.run(30)
	L.cut = true
	L.run(20)
	var at: int = L.host.turn
	L.host.host_remove_player(1)
	L.run(20)
	t.check(L.host.turn >= at + 19, "host runs on after the guest left: %d -> %d" % [at, L.host.turn])
	L.dispose()

## WORLD commands: the host's pause and speed apply at once; a guest's pause or speed-up is a request to the host
## (request signal, not applied); a guest's resume or slow-down applies at once.
func test_lockstep_pause_and_speed_are_shared(t) -> void:
	var L := Loop.new(3)
	var reqs: Array = []
	L.host.request.connect(func(slot, pid, cmd): reqs.append([slot, pid, String(cmd.get("type", ""))]))
	t.check(L.join() == 1, "the guest gets colony 1")
	L.run(20)
	L.cl.sim.enqueue(Commands.set_paused(L.cl.sim.tick, true))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(not L.host.sim.paused and not L.cl.sim.paused, "a guest's pause is not applied: %s / %s" % [L.host.sim.paused, L.cl.sim.paused])
	t.check(reqs.size() == 1 and reqs[0] == [1, 1, "pause"], "a guest's pause reaches the host as a request: %s" % [reqs])
	L.host.sim.enqueue(Commands.set_paused(L.host.sim.tick, true))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(L.host.sim.paused and L.cl.sim.paused, "the host's pause pauses both")
	var tk: int = L.host.sim.tick
	L.run(10)
	t.check(L.host.sim.tick == tk, "paused: no ticks")
	L.cl.sim.enqueue(Commands.set_paused(L.cl.sim.tick, false))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(not L.host.sim.paused and not L.cl.sim.paused, "a guest's resume applies at once")
	L.host.sim.enqueue(Commands.set_speed(L.host.sim.tick, 3))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(L.host.sim.speed == 3 and L.cl.sim.speed == 3, "the host's speed reaches the guest: %d / %d" % [L.host.sim.speed, L.cl.sim.speed])
	var t0: int = L.host.sim.tick
	var u0: int = L.host.turn
	L.run(10)
	t.check(L.host.sim.tick - t0 == 3 * (L.host.turn - u0), "3x: 3 ticks per turn (%d ticks / %d turns)" % [L.host.sim.tick - t0, L.host.turn - u0])
	L.cl.sim.enqueue(Commands.set_speed(L.cl.sim.tick, 1))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(L.host.sim.speed == 1 and L.cl.sim.speed == 1, "a guest's slow-down applies at once: %d / %d" % [L.host.sim.speed, L.cl.sim.speed])
	L.cl.sim.enqueue(Commands.set_speed(L.cl.sim.tick, 2))
	L.run(Lockstep.INPUT_DELAY + 4)
	t.check(L.host.sim.speed == 1 and L.cl.sim.speed == 1, "a guest's speed-up is not applied: %d / %d" % [L.host.sim.speed, L.cl.sim.speed])
	t.check(reqs.size() == 2 and reqs[1] == [1, 1, "speed"], "a guest's speed-up reaches the host as a request: %s" % [reqs])
	t.check(L.desyncs.is_empty(), "no desync: %s" % [L.desyncs])
	L.dispose()

func test_lockstep_names_and_codes(t) -> void:
	t.check(Session.name_error("Owen") == "", "Owen ok")
	t.check(Session.name_error("ab") != "" and Session.name_error("x".repeat(17)) != "", "length 3-16")
	t.check(Session.name_error("Bad_Name!") != "", "letters, numbers, spaces only")
	var c := Session.new_code()
	t.check(c.length() == 9 and c[4] == "-" and Session.normalize_code(c.to_lower()).length() == 8, "code %s" % c)
	t.check(Session.normalize_code(" ab cd-ef 12 ") == "ABCDEF12", "codes ignore case, spaces, dashes")

## Real sockets: host + client Session in this process over ws://127.0.0.1. Wrong code refused; a name another
## key holds is refused; the right code joins and both stay equal while bots play.
func test_lockstep_websocket_localhost(t) -> void:
	var s = Sim.new()
	s.new_game(31337)
	var host = Session.new()
	host.log_lines = false
	host.key_override = "host-key-0123456789abcdef"
	host.players_path = t.tmp_dir + "players.json"
	var err: String = NetPorts.start_host(host, s, "Owen")
	t.check(err == "", "host listens: %s" % err)
	if err != "":
		host.free()
		return
	host.ls.pace = false
	var url := "ws://127.0.0.1:%d" % NetPorts.port_of(host)
	# 1. wrong code
	var bad = Session.new()
	bad.log_lines = false
	bad.key_override = "bad-key-0123456789abcdef"
	var ended := [""]
	bad.ended.connect(func(w): ended[0] = w)
	bad.start_join(url, "AAAA-AAAA", "Sam")
	_pump([host, bad], func(): return ended[0] != "", 3000)
	t.check(ended[0].contains("Wrong invite code"), "wrong code refused: '%s'" % ended[0])
	bad.close(); bad.free()
	# 2. right code joins
	var cl = Session.new()
	cl.log_lines = false
	cl.key_override = "client-key-0123456789abcdef"
	var got := [null]
	cl.attached.connect(func(sim, first): got[0] = sim)
	t.check(cl.start_join(url, host.code.to_lower(), "Sam") == "", "join starts")
	_pump([host, cl], func(): return got[0] != null, 5000)
	t.check(got[0] != null, "client got the world over the socket")
	cl.ls.pace = false
	# 3. a different key asking for a taken name
	var dup = Session.new()
	dup.log_lines = false
	dup.key_override = "other-key-0123456789abcdef"
	var ended2 := [""]
	dup.ended.connect(func(w): ended2[0] = w)
	dup.start_join(url, host.code, "owen")
	_pump([host, cl, dup], func(): return ended2[0] != "", 3000)
	t.check(ended2[0].contains("taken"), "name lock: '%s'" % ended2[0])
	dup.close(); dup.free()
	# 4. play: both bots, many turns
	var hb := Bot.new(0)
	var cb := Bot.new(1)
	var desync := [false]
	host.ls.desynced.connect(func(_i): desync[0] = true)
	cl.ls.desynced.connect(func(_i): desync[0] = true)
	var t0 := Time.get_ticks_msec()
	while host.ls.turn < 400 and Time.get_ticks_msec() - t0 < 20000:
		hb.act(host.ls.sim, host.ls.turn)
		if cl.ls.sim != null:
			cb.act(cl.ls.sim, cl.ls.turn)
		host.tick(0.0)
		cl.tick(0.0)
		OS.delay_usec(200)
	_pump([host, cl], func(): return cl.ls.turn >= host.ls.turn, 3000)
	t.check(host.ls.turn >= 400, "ran 400 turns over the socket: %d" % host.ls.turn)
	t.check(not desync[0], "no desync over the socket")
	t.check(cl.ls.turn == host.ls.turn and Lockstep.state_hash(cl.ls.sim) == Lockstep.state_hash(host.ls.sim),
		"same state at turn %d / %d" % [host.ls.turn, cl.ls.turn])
	# 5. the client leaves: the host runs on
	cl.close()
	var at: int = host.ls.turn
	_pump([host], func(): return host.ls.turn > at + 30, 3000)
	t.check(host.ls.turn > at + 30, "host runs on after the client left: %d -> %d" % [at, host.ls.turn])
	host.close()
	host.free(); cl.free()

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

## main.gd wiring: a running game opens to a guest; the guest's join re-attaches the host's view to the reloaded sim;
## UI commands go out through the session (not straight into the sim); the Esc menu does not pause a shared world;
## the Join page shows a bad code; Save & Quit closes the session.
func scene_test_lockstep_main_hosts_a_guest(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1                          # as if launched with --mp (the title builds the Join page; join_world runs)
	var m = t._new_main()
	m._process(0.05)
	m.net = Session.new()
	m.net.log_lines = false
	m.net.key_override = "main-host-key-0123456789"
	m.add_child(m.net)
	m.net.attached.connect(m._net_attached)
	t.check(NetPorts.start_host(m.net, m.sim, "Owen") == "", "main hosts")
	var port: int = NetPorts.port_of(m.net)
	var cl = Session.new()
	cl.log_lines = false
	cl.key_override = "main-guest-key-0123456789"
	var got := [null]
	cl.attached.connect(func(s, _f): got[0] = s)
	cl.start_join("ws://127.0.0.1:%d" % port, m.net.code, "Sam")
	var old_sim = m.sim
	var t0 := Time.get_ticks_msec()
	while got[0] == null and Time.get_ticks_msec() - t0 < 5000:
		m.net.tick(0.04)
		m._process(0.04)
		cl.tick(0.04)
		OS.delay_usec(500)
	t.check(got[0] != null, "guest joined the main game")
	t.check(m.sim != old_sim and m.sim == m.net.ls.sim, "host view re-attached to the reloaded sim")
	var q0: int = m.sim.pending_count()
	m.change_speed(1)
	t.check(m.sim.pending_count() == q0 and m.net.ls._outbox.size() == 1, "UI command went to the session")
	m.open_menu()
	var pauses := 0
	for c in m.net.ls._outbox:
		if String(c.get("type", "")) == "pause":
			pauses += 1
	t.check(pauses == 0, "Esc menu does not pause a shared world")
	m.close_menu()
	t0 = Time.get_ticks_msec()
	while (cl.ls.sim == null or cl.ls.sim.speed != m.sim.speed or m.sim.speed == 1) and Time.get_ticks_msec() - t0 < 5000:
		m.net.tick(0.04)
		m._process(0.04)
		cl.tick(0.04)
		OS.delay_usec(500)
	t.check(m.sim.speed == 2 and cl.ls.sim != null and cl.ls.sim.speed == 2, "speed reached both: %d / %d" % [m.sim.speed, cl.ls.sim.speed if cl.ls.sim != null else -1])
	m.quit_to_title()
	t.check(m.net == null, "Save & Quit closes the session")
	cl.close()
	cl.free()
	# The Join page: a bad code never connects and says why.
	m.title.show_page("join")
	m.title._join_name.text = "Sam"
	m.title._join_code.text = "abc"
	m.title._join_pressed()
	t.check(m.net == null and m.title.banner_text().contains("8 letters"), "bad code: '%s'" % m.title.banner_text())
	Session.mp_ui = was
	m.queue_free()

## Multiplayer shows without any flag (v0.1.9); with --no-mp (mp_ui 0) nothing about it shows: no Host / Join
## buttons, no Join page, and main refuses to host or join.
func scene_test_lockstep_hidden_with_no_mp_flag(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = -1
	t.check(Session.mp_enabled(), "the suite runs without --no-mp: multiplayer shows by default")
	Session.mp_ui = 1
	var m1 = t._new_main()
	var texts1 := []
	for b in m1.title.find_children("*", "Button", true, false):
		texts1.append(String(b.text))
	t.check(texts1.has("Host") and texts1.has("Join") and m1.title.find_child("HostSelectedWorld", true, false) != null
		and m1.title.find_child("JoinaFriend", true, false) != null, "multiplayer buttons missing by default: %s" % str(texts1))
	t.check(m1.title._pages.has("join"), "Join page not built by default")
	m1.free()
	Session.mp_ui = 0
	var m = t._new_main()
	var texts := []
	for b in m.title.find_children("*", "Button", true, false):
		texts.append(String(b.text))
	t.check(m.title.find_child("HostSelectedWorld", true, false) == null and m.title.find_child("JoinaFriend", true, false) == null,
		"multiplayer buttons shown: %s" % str(texts))
	t.check(not m.title._pages.has("join"), "Join page built with --no-mp")
	m.title.show_page("join")
	t.check(m.title._page != "join", "Join page opened with --no-mp")
	m.join_world("ABCD-1234", "Sam")
	t.check(m.net == null, "join_world ran with --no-mp")
	Session.mp_ui = was                      # only now: join_world reads the flag when called
	m.queue_free()
