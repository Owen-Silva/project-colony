extends RefCounted
## MP-NET (net/MP_CONTRACT.md): colonies tied to player keys (rejoin, kick, ban), invite codes, the 6-colony cap,
## name checks, the sliced desync report and mp.json. Loopback tests wire one host and several client Locksteps in
## memory (every message goes through JSON like on the wire); the WebSocket tests run real host and client Sessions
## over ws://127.0.0.1 in this process (OS-picked ports; keys fixed per player; mp.json in t.tmp_dir).

const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")
const NetPorts = preload("res://tests/net_ports.gd")

const HOST_KEY := "host-key-0123456789abcdef"
const SAM_KEY := "sam-key-0123456789abcdef"
const BOB_KEY := "bob-key-0123456789abcdef"
const ANN_KEY := "ann-key-0123456789abcdef"

## A host and any number of clients in memory, one slot each. Messages queue up and are delivered by pump()
## (ordered per client, like a socket). The host's part requests are answered at once (the client's window_recs).
class Hub extends RefCounted:
	var host = Lockstep.new()
	var cls := {}                  # slot -> client Lockstep
	var q := {}                    # slot -> [kind, payload] for that client
	var up: Array = []             # [slot, JSON text] client -> host
	var desyncs: Array = []
	var firsts: Array = []         # host.stopped when each desync was reported
	var parts: Array = []          # [text, info] from desync_part
	var requests: Array = []       # [slot, pid, type]
	var drive := false             # every machine makes PLAYER commands (moves, waypoints) as it runs
	var acted := 0
	var _last := {}                # machine -> last turn it acted on
	func _init(seed: int) -> void:
		var s = Sim.new()
		s.new_game(seed)
		host.pace = false
		host.start_host(s, "Host")
		host.bundle_out.connect(_on_bundle)
		host.snapshot_out.connect(_on_snapshot)
		host.desynced.connect(_on_host_desync)
		host.desync_part.connect(_on_part)
		host.request.connect(_on_request)
		host.want_parts.connect(_on_want_parts)
	func _on_bundle(text: String) -> void:
		for k in q:
			q[k].append(["b", text])
	func _on_snapshot(slots: Array, u: int, text: String) -> void:
		for k in slots:
			if q.has(k):
				q[k].append(["snap", [u, text, JSON.stringify(host.roster)]])
	func _on_host_desync(info: Dictionary) -> void:
		desyncs.append(info)
		firsts.append(String(info.get("why", "")))
	func _on_client_desync(info: Dictionary) -> void:
		desyncs.append(info)
	func _on_part(text: String, info: Dictionary) -> void:
		parts.append([text, info])
	func _on_request(slot: int, pid: int, cmd: Dictionary) -> void:
		requests.append([slot, pid, String(cmd.get("type", ""))])
	func _on_want_parts(slot: int, u: int) -> void:
		if cls.has(slot):   # through JSON, as on the wire
			host.host_parts(slot, u, JSON.parse_string(JSON.stringify(cls[slot].window_recs(u))))
	func _on_up(m: Dictionary, slot: int) -> void:
		up.append([slot, JSON.stringify(m)])
	## A connection on a new slot: pid -1 = a new colony, else that colony comes back. Returns the pid.
	func join(slot: int, name: String, pid := -1) -> int:
		var cl = Lockstep.new()
		cl.pace = false
		cls[slot] = cl
		q[slot] = []
		cl.to_host.connect(_on_up.bind(slot))
		cl.desynced.connect(_on_client_desync)
		return host.host_add_player(slot, name, pid)
	func leave(slot: int) -> void:
		host.host_remove_player(slot)
		_drop(cls[slot])
		cls.erase(slot)
		q.erase(slot)
	func pump() -> void:
		for k in q:
			var cl = cls[k]
			for m in q[k]:
				if m[0] == "b":
					if cl.sim != null:
						cl.client_bundle(JSON.parse_string(m[1]))
				else:
					var s2 = Sim.new()
					SaveSystem.from_json(m[1][1], s2)
					if cl.sim != null:
						cl.client_snap(s2, m[1][0], JSON.parse_string(m[1][2]))   # a resync (Session._snap_chunk)
					else:
						cl.start_client(s2, k, m[1][0], JSON.parse_string(m[1][2]))
			q[k].clear()
		var batch := up
		up = []
		for e in batch:
			var m = JSON.parse_string(e[1])
			if m.t == "in":
				host.host_input(e[0], int(m.u), m.c)
			elif m.t == "hash":
				host.host_hash(e[0], int(m.u), int(m.h), int(m.tick))
	## Up to n host turns, each followed by every client catching up.
	func run(n: int) -> void:
		for i in n:
			_act(host)
			if host.ready():
				host.run_next()
			pump()
			for k in cls:
				var cl = cls[k]
				if cl.sim != null:
					_act(cl)
					if cl.ready():
						cl.run_next()
			pump()
	## Every client at the host's turn (the host waits for nobody meanwhile).
	func settle() -> void:
		for g in 60:
			pump()
			var behind := false
			for k in cls:
				var cl = cls[k]
				if cl.sim != null and cl.turn < host.turn:
					behind = true
					if cl.ready():
						cl.run_next()
			pump()
			if not behind:
				return
	func _act(ls) -> void:
		var pid: int = ls.my_pid()
		if not drive or ls.sim == null or pid < 0 or pid >= ls.sim.players.size() or int(_last.get(ls, -1)) == ls.turn:
			return
		_last[ls] = ls.turn
		acted += Driver.act(ls.sim, pid, ls.turn)
	func dispose() -> void:
		for k in cls:
			_drop(cls[k])
		_drop(host)
		cls.clear()
		_last.clear()
	func _drop(o) -> void:
		o.stop()
		for sg in o.get_signal_list():
			for c in o.get_signal_connection_list(sg.name):
				o.disconnect(sg.name, c.callable)

## PLAYER commands only (WORLD ones would turn into requests): the hero walks about, waypoints near home.
class Driver:
	static func act(s, pid: int, u: int) -> int:
		if not bool(s.players[pid].present):
			return 0
		var n := 0
		var k := u + pid * 7
		if k % 20 == 0:
			var dirs: Array = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
			var d: Vector2i = dirs[int(floor(k / 20.0)) % 4]
			s.enqueue(Commands.move(s.tick, d.x, d.y))
			n += 1
		elif k % 20 == 9:
			s.enqueue(Commands.move(s.tick, 0, 0))
			n += 1
		if k % 45 == 30:
			var home: Vector2i = s.players[pid].colony.home
			s.enqueue(Commands.waypoint_add(s.tick, home.x + 3, home.y - 3, "D%d mark %d" % [pid, u], pid % 4))
			n += 1
		return n

## What a client Session saw.
class Probe extends RefCounted:
	var ended := ""
	var sim = null
	var asked := 0                 # need_names
	var refused: Array = []        # [field, why]
	func _init(c, names := false) -> void:
		c.ls.pace = false
		c.ended.connect(_on_ended)
		c.attached.connect(_on_attached)
		if names:                  # as MP-UI: pick names when asked and again when refused
			c.need_names.connect(_on_need_names)
			c.names_refused.connect(_on_refused)
	func _on_ended(w: String) -> void:
		ended = w
	func _on_attached(s, _first: bool) -> void:
		sim = s
	func _on_need_names() -> void:
		asked += 1
	func _on_refused(f: String, w: String) -> void:
		refused.append([f, w])

static func _has_wp(pl, name: String) -> bool:
	for w in pl.explore.waypoints:
		if String(w.get("name", "")) == name:
			return true
	return false

static func _wp_count(pl, prefix: String) -> int:
	var n := 0
	for w in pl.explore.waypoints:
		if String(w.get("name", "")).begins_with(prefix):
			n += 1
	return n

# --- Loopback ------------------------------------------------------------------------------------------------------

## Join, leave and rejoin with three machines and commands running: pids come from the host, a colony stays offline
## when its player leaves and comes back on rejoin (same pid, hero present, buildings kept); everyone stays equal.
func test_mp_net_loopback_join_leave_rejoin(t) -> void:
	var H := Hub.new(2024)
	H.drive = true
	H.run(40)
	t.check(H.join(1, "Sam") == 1, "Sam gets colony 1")
	H.run(120)
	t.check(H.join(2, "Bob") == 2, "Bob gets colony 2")
	H.run(120)
	var hs = H.host.sim
	t.check(hs.players.size() == 3 and String(hs.players[1].name) == "Sam" and String(hs.players[2].name) == "Bob",
		"three colonies: %d" % hs.players.size())
	t.check(H.cls[1].my_pid() == 1 and H.cls[2].my_pid() == 2, "each client knows its colony: %d / %d" % [H.cls[1].my_pid(), H.cls[2].my_pid()])
	t.check(_wp_count(hs.players[1], "D1 ") > 0 and _wp_count(hs.players[2], "D2 ") > 0 and _wp_count(hs.players[0], "D1 ") == 0,
		"each player's waypoints land on their own colony")
	var nb: int = hs.players[1].colony.buildings.size()
	var np: int = hs.players[1].colony.population()
	H.leave(1)
	H.run(30)
	hs = H.host.sim
	t.check(not bool(hs.players[1].present) and bool(hs.players[2].present), "Sam's colony is offline, Bob's is not")
	t.check(hs.players.size() == 3, "the colony stays: %d" % hs.players.size())
	t.check(not bool(H.cls[2].sim.players[1].present), "Bob sees Sam leave")
	t.check(H.join(3, "Sam", 1) == 1, "Sam comes back to colony 1 on a new slot")
	H.run(120)
	hs = H.host.sim
	t.check(hs.players.size() == 3, "no new colony for a rejoin: %d" % hs.players.size())
	t.check(bool(hs.players[1].present) and bool(H.cls[3].sim.players[1].present) and bool(H.cls[2].sim.players[1].present),
		"Sam's hero is back on every machine")
	t.check(H.cls[3].my_pid() == 1 and String(hs.players[1].name) == "Sam", "the rejoin plays colony 1")
	t.check(hs.players[1].colony.buildings.size() >= nb and hs.players[1].colony.population() > 0,
		"Sam's colony intact: %d buildings (had %d), %d people (had %d)" % [hs.players[1].colony.buildings.size(), nb,
			hs.players[1].colony.population(), np])
	t.check(H.join(4, "Ann") == 3, "a new player after a rejoin gets colony 3, not a reused one")
	H.run(120)
	H.settle()
	t.check(H.desyncs.is_empty(), "no desync across join / leave / rejoin: %s" % [H.desyncs])
	t.check(H.acted > 40, "commands ran: %d" % H.acted)
	for k in H.cls:
		t.check(H.cls[k].turn == H.host.turn and Lockstep.state_hash(H.cls[k].sim) == Lockstep.state_hash(H.host.sim),
			"slot %d equal to the host at turn %d (client turn %d)" % [k, H.host.turn, H.cls[k].turn])
	H.dispose()

## A client cannot act as someone else: `by` is stamped from its slot, a SYS command from it is dropped, its WORLD
## commands (cheat, pause) become requests to the host.
func test_mp_net_loopback_spoofed_by_is_restamped(t) -> void:
	var H := Hub.new(77)
	H.join(1, "Sam")
	H.run(30)
	var cl = H.cls[1]
	t.check(cl.sim != null, "Sam has the world")
	if cl.sim == null:
		H.dispose()
		return
	var home: Vector2i = cl.sim.players[1].colony.home
	var w = Commands.waypoint_add(cl.sim.tick, home.x + 2, home.y - 2, "Spoof mark", 1)
	w["by"] = 0
	cl.local_command(w)
	var off = Commands.player_offline(0, 0)
	off["by"] = -1
	cl.local_command(off)
	cl.local_command(Commands.cheat(cl.sim.tick, "give", ["logs", 40], 0))
	cl.local_command(Commands.set_paused(cl.sim.tick, true))
	H.run(Lockstep.INPUT_DELAY * 2 + 10)
	var hs = H.host.sim
	t.check(_has_wp(hs.players[1], "Spoof mark") and not _has_wp(hs.players[0], "Spoof mark"),
		"a waypoint sent with by = 0 lands on the sender's colony")
	t.check(bool(hs.players[0].present), "a player's SYS command is dropped")
	t.check(not hs.paused, "a player's pause is not applied")
	var types: Array = []
	for r in H.requests:
		types.append(r[2])
		t.check(r[0] == 1 and r[1] == 1, "a request names its sender: %s" % [r])
	t.check(types == ["cheat", "pause"], "WORLD commands became requests: %s" % [types])
	H.settle()
	t.check(H.desyncs.is_empty() and Lockstep.state_hash(cl.sim) == Lockstep.state_hash(hs), "no desync: %s" % [H.desyncs])
	H.dispose()

## One colony part differs on one machine: the checkpoint reports the tick first ("Desync at tick"), then the host
## asks for that player's per-part records and names the part.
func test_mp_net_sliced_desync_names_the_part(t) -> void:
	var H := Hub.new(99)
	H.join(1, "Sam")
	H.run(40)
	var cs = H.cls[1].sim
	t.check(cs != null, "Sam has the world")
	if cs == null:
		H.dispose()
		return
	var pr = cs.players[1].colony.produced           # lifetime stats: nothing reads it, so only this part differs
	pr[0] += 7
	cs.players[1].colony.produced = pr
	H.run(Lockstep.HASH_EVERY * 5)                  # one slice per turn: a few windows cover every part
	t.check(not H.desyncs.is_empty(), "desync reported")
	t.check(not H.firsts.is_empty() and String(H.firsts[0]).begins_with("Desync at tick"), "first the tick: %s" % [H.firsts])
	t.check(H.parts.size() == 1, "one part report: %s" % [H.parts])
	if not H.parts.is_empty():
		var text: String = H.parts[0][0]
		t.check(text.begins_with("Desync in Sam's colony (produced) at tick "), "names the part: '%s'" % text)
		t.check(int(H.parts[0][1].get("who", -1)) == 1, "the report names slot 1: %s" % [H.parts[0][1]])
	# The report is for the log; the desync heals by itself: Sam loads the host's world, nobody stops.
	t.check(H.host.stopped == "" and H.cls[1].stopped == "", "nobody stops: '%s' / '%s'" % [H.host.stopped,
		H.cls[1].stopped])
	t.check(H.host.resyncs == 1 and H.cls[1].resyncs == 1, "one reload sent and loaded (%d, %d)" % [H.host.resyncs,
		H.cls[1].resyncs])
	var n := H.desyncs.size()
	H.run(Lockstep.HASH_EVERY * 5)
	t.check(H.desyncs.size() == n, "no desync after the reload: %s" % [H.desyncs.slice(n)])
	H.settle()
	t.check(H.cls[1].turn == H.host.turn and Lockstep.state_hash(H.cls[1].sim) == Lockstep.state_hash(H.host.sim),
		"same world after the reload (turn %d / %d)" % [H.cls[1].turn, H.host.turn])
	H.dispose()

# --- WebSocket -----------------------------------------------------------------------------------------------------

## Lane flaky-tests: hosts listen on a port the OS says is free, retried on a bind failure (tests/net_ports.gd); the
## fixed per-PID ports (44000-49999) once failed "Already in use" on the runner. The port is NetPorts.port_of(h).
func _host(t, mp: String, sim = null, key := HOST_KEY):
	var s = sim
	if s == null:
		s = Sim.new()
		s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = key
	h.mp_path = mp
	var err: String = NetPorts.start_host(h, s, "Owen")
	t.check(err == "", "host listens on %d: %s" % [NetPorts.port_of(h) if err == "" else -1, err])
	if err != "":
		h.free()
		return null
	h.ls.pace = false
	return h

func _client(key: String):
	var c = Session.new()
	c.log_lines = false
	c.key_override = key
	return c

## Start a join and pump until the world arrives or the session ends.
func _join(sessions: Array, c, pr: Probe, url: String, code: String, name: String, civ := "") -> String:
	var err: String = c.start_join(url, code, name, civ)
	if err != "":
		return err
	_pump(sessions + [c], func(): return pr.sim != null or pr.ended != "", 6000)
	return pr.ended

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

## n more host turns with every machine driving its colony.
func _play(sessions: Array, n: int) -> int:
	var h = sessions[0]
	var goal: int = h.ls.turn + n
	var last := {}
	var acted := 0
	var t0 := Time.get_ticks_msec()
	for x in sessions:
		x.ls.turns_per_advance = 1          # one turn per tick: the driver sees every turn
	while h.ls.turn < goal and Time.get_ticks_msec() - t0 < 15000:
		for x in sessions:
			var ls = x.ls
			var pid: int = ls.my_pid()
			if ls.sim != null and ls.stopped == "" and pid >= 0 and pid < ls.sim.players.size() and int(last.get(x, -1)) != ls.turn:
				last[x] = ls.turn
				acted += Driver.act(ls.sim, pid, ls.turn)
			x.tick(0.0)
		OS.delay_usec(200)
	return acted

func _equal(t, h, c, what: String) -> void:
	_pump([h, c], func(): return c.ls.turn >= h.ls.turn, 3000)
	t.check(c.ls.turn == h.ls.turn and Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(h.ls.sim),
		"%s: same state at turn %d / %d" % [what, h.ls.turn, c.ls.turn])

func _close(sessions: Array) -> void:
	for x in sessions:
		if x != null and is_instance_valid(x):
			x.close()
			x.free()

## Rejoin by key (same colony, any code), a spoofed `by`, kick (can rejoin), ban (cannot), no desync throughout.
func test_mp_net_websocket_rejoin_kick_ban(t) -> void:
	var h = _host(t, t.tmp_dir + "mp_rejoin/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	var desyncs: Array = []
	h.ls.desynced.connect(func(i): desyncs.append(i))
	# Sam joins: colony 1.
	var c = _client(SAM_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, h.code, "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam joined as colony 1: pid %d '%s'" % [c.my_pid, why])
	if pr.sim == null:
		_close([h, c])
		return
	c.ls.desynced.connect(func(i): desyncs.append(i))
	var acted := _play([h, c], 150)
	t.check(acted > 10, "commands ran: %d" % acted)
	t.check(h.ls.sim.players.size() == 2 and String(h.ls.sim.players[1].name) == "Sam" and bool(h.ls.sim.players[1].present),
		"Sam's colony is on the host")
	var info: Array = h.players_info()
	t.check(info.size() == 2 and info[1].name == "Sam" and info[1].online and not info[1].banned and info[0].host,
		"players_info: %s" % [info])
	# A command claiming to be the host's lands on Sam's colony.
	var home: Vector2i = c.ls.sim.players[1].colony.home
	var w = Commands.waypoint_add(c.ls.sim.tick, home.x + 2, home.y - 2, "Spoof mark", 1)
	w["by"] = 0
	c.ls.local_command(w)
	_play([h, c], 30)
	t.check(_has_wp(h.ls.sim.players[1], "Spoof mark") and not _has_wp(h.ls.sim.players[0], "Spoof mark"), "a spoofed by is restamped")
	_equal(t, h, c, "after play")
	var nb: int = h.ls.sim.players[1].colony.buildings.size()
	# Sam leaves: the colony stays, offline.
	_close([c])
	_pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	t.check(not bool(h.ls.sim.players[1].present) and h.ls.sim.players.size() == 2, "Sam's colony stays, offline")
	t.check(not h.players_info()[1].online, "players_info shows Sam offline")
	# Sam rejoins with the same key and no code: the same colony.
	c = _client(SAM_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1 and h.ls.sim.players.size() == 2, "Sam is back on colony 1: pid %d '%s'" % [c.my_pid, why])
	if pr.sim == null:
		_close([h, c])
		return
	c.ls.desynced.connect(func(i): desyncs.append(i))
	_play([h, c], 60)
	t.check(bool(h.ls.sim.players[1].present) and bool(c.ls.sim.players[1].present), "Sam's hero is back")
	t.check(h.ls.sim.players[1].colony.buildings.size() >= nb and _has_wp(h.ls.sim.players[1], "Spoof mark"),
		"Sam's colony intact: %d buildings (had %d)" % [h.ls.sim.players[1].colony.buildings.size(), nb])
	_equal(t, h, c, "after the rejoin")
	# Kick: the session ends with the reason; the colony stays; Sam can come back.
	t.check(h.kick(1) == "", "kick")
	_pump([h, c], func(): return pr.ended != "", 3000)
	t.check(pr.ended == "Removed by the host", "kicked: '%s'" % pr.ended)
	_close([c])
	_pump([h], func(): return not bool(h.ls.sim.players[1].present), 3000)
	t.check(not bool(h.ls.sim.players[1].present), "a kicked player's colony goes offline")
	c = _client(SAM_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam rejoins after a kick: pid %d '%s'" % [c.my_pid, why])
	if pr.sim != null:
		c.ls.desynced.connect(func(i): desyncs.append(i))
		_play([h, c], 30)
	# Ban: the session ends; the key never gets back in, with or without the code.
	t.check(h.ban(1) == "", "ban")
	_pump([h, c], func(): return pr.ended != "", 3000)
	t.check(pr.ended == "You can't join this world", "banned: '%s'" % pr.ended)
	_close([c])
	for code in ["", h.code]:
		c = _client(SAM_KEY)
		pr = Probe.new(c)
		why = _join([h], c, pr, url, code, "Sam")
		t.check(pr.sim == null and why == "You can't join this world", "a banned key is refused (code '%s'): '%s'" % [code, why])
		_close([c])
	info = h.players_info()
	t.check(info.size() == 2 and info[1].banned and not info[1].online, "players_info shows the ban: %s" % [info])
	t.check(h.ls.sim.players.size() == 2, "the banned player's colony stays")
	t.check(desyncs.is_empty(), "no desync: %s" % [desyncs])
	_close([h])

## Invite codes and keys: the host's own key and a short key are refused; a known player rejoins with an old or
## blank code after rotate_code; a new key needs the current code.
func test_mp_net_websocket_codes_and_keys(t) -> void:
	var h = _host(t, t.tmp_dir + "mp_codes/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	var c = _client(HOST_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, h.code, "Sam")
	t.check(why.contains("host's own player key") and why.contains("--profile=2"), "the host's own key: '%s'" % why)
	_close([c])
	c = _client("short-key")
	pr = Probe.new(c)
	why = _join([h], c, pr, url, h.code, "Sam")
	t.check(why == "Bad player key.", "a short key: '%s'" % why)
	_close([c])
	c = _client(SAM_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, h.code, "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam joins with the code: '%s'" % why)
	_close([c])
	var old: String = h.code
	var nc: String = h.rotate_code()
	t.check(nc != old and h.code == nc and Session.normalize_code(nc).length() == 8, "a new code: %s -> %s" % [old, nc])
	for code in [old, ""]:
		c = _client(SAM_KEY)
		pr = Probe.new(c)
		why = _join([h], c, pr, url, code, "Sam")
		t.check(pr.sim != null and c.my_pid == 1, "Sam rejoins with code '%s': pid %d '%s'" % [code, c.my_pid, why])
		_close([c])
	c = _client(BOB_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, old, "Bob")
	t.check(why == "Wrong invite code.", "a new key with the old code: '%s'" % why)
	_close([c])
	c = _client(BOB_KEY)
	pr = Probe.new(c)
	why = _join([h], c, pr, url, nc.to_lower(), "Bob")
	t.check(pr.sim != null and c.my_pid == 2, "a new key with the new code: pid %d '%s'" % [c.my_pid, why])
	t.check(h.ls.sim.players.size() == 3 or h.ls.host_next_pid() == 3, "Bob's colony is 2")
	_close([c, h])

## names_refused: a taken player name, a taken civ name (the host's), an AI civ's name and a civ equal to the name;
## the player picks again in the same session and joins.
func test_mp_net_websocket_names_refused(t) -> void:
	var h = _host(t, t.tmp_dir + "mp_names/mp.json")
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	var c = _client(SAM_KEY)
	var pr := Probe.new(c, true)
	t.check(c.start_join(url, h.code, "") == "", "a join with names to pick later starts")
	_pump([h, c], func(): return pr.asked > 0 or pr.ended != "", 4000)
	t.check(pr.asked == 1 and pr.ended == "", "asked for names: %d '%s'" % [pr.asked, pr.ended])
	var tries: Array = [["owen", "Sam Folk", "name", "That name is taken in this world. Pick another."],
		["Sam", "house owen", "civ", "That civ name is taken in this world. Pick another."],
		["Sam", "sam", "civ", "Pick a civ name that is not your name."]]
	var ai := ""
	if h.ls.sim.civs != null:
		for cid in h.ls.sim.civs.civ_ids():
			var n := String(h.ls.sim.civs.civ_name(cid))
			if Session.name_error(n) == "" and n.to_lower() != "sam":
				ai = n
				break
	t.check(ai != "", "the world has an AI civ with a usable name")
	if ai != "":
		tries.append(["Sam", ai.to_upper(), "civ", "That civ name is taken in this world. Pick another."])
		tries.append([ai, "Sam Folk", "name", "That name is taken in this world. Pick another."])
	for e in tries:
		var n0 := pr.refused.size()
		c.send_names(e[0], e[1])
		_pump([h, c], func(): return pr.refused.size() > n0 or pr.sim != null or pr.ended != "", 3000)
		t.check(pr.refused.size() == n0 + 1 and pr.refused[-1] == [e[2], e[3]],
			"'%s' / '%s' refused: %s" % [e[0], e[1], pr.refused.slice(n0)])
	t.check(pr.sim == null and pr.ended == "", "still picking: '%s'" % pr.ended)
	c.send_names("Sam", "Sam Folk")
	_pump([h, c], func(): return pr.sim != null or pr.ended != "", 5000)
	t.check(pr.sim != null and c.my_pid == 1, "then the names are taken: pid %d '%s'" % [c.my_pid, pr.ended])
	if pr.sim != null:
		_pump([h, c], func(): return c.ls.sim.players.size() > 1, 3000)
		var hp = h.ls.sim.players[1]
		var cp = c.ls.sim.players[1] if c.ls.sim.players.size() > 1 else null
		t.check(String(hp.name) == "Sam" and String(hp.civ) == "Sam Folk" and cp != null and String(cp.civ) == "Sam Folk",
			"Sam's colony has the names on both: %s / %s" % [hp.name, hp.civ])
		t.check(String(h.ls.sim.players[0].name) == "Owen" and String(h.ls.sim.players[0].civ) == "House Owen",
			"the host's names: %s / %s" % [h.ls.sim.players[0].name, h.ls.sim.players[0].civ])
	# A second new key asking for Sam's names now.
	var d = _client(BOB_KEY)
	var pd := Probe.new(d)
	var why := _join([h, c], d, pd, url, h.code, "sam", "Bob Folk")
	t.check(why == "That name is taken in this world. Pick another.", "Sam's name is locked: '%s'" % why)
	_close([d, c, h])

## Six colonies at most: colonies promised and players picking names count; a known player still gets back in.
func test_mp_net_websocket_six_colony_cap(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.players[0].name = "Owen"
	s.players[0].civ = "House Owen"
	var made := 0
	for n in ["Ada", "Ben", "Cal", "Dee"]:
		if s.add_player(n, n + " Folk", s.players.size()) != null:
			made += 1
	t.check(made == 4 and s.players.size() == 5, "four more colonies: %d" % s.players.size())
	var mp: String = t.tmp_dir + "mp_cap/mp.json"
	var wm := WorldMp.new()
	wm.open(mp)
	wm.lock(Session.PlayerId.labelled(ANN_KEY).id, 1)            # Ada's key
	var h = _host(t, mp, s)
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	t.check(h.ls.host_next_pid() == 5, "next colony 5: %d" % h.ls.host_next_pid())
	var url := "ws://127.0.0.1:%d" % port
	var a = _client(SAM_KEY)                          # picking names: holds the last colony
	var pa := Probe.new(a, true)
	a.start_join(url, h.code, "")
	_pump([h, a], func(): return pa.asked > 0 or pa.ended != "", 4000)
	t.check(pa.asked == 1, "Sam is picking names: '%s'" % pa.ended)
	var b = _client(BOB_KEY)
	var pb := Probe.new(b)
	var why := _join([h, a], b, pb, url, h.code, "Bob")
	t.check(why == "This world has 6 colonies", "full while someone picks names: '%s'" % why)
	_close([b])
	a.send_names("Sam", "Sam Folk")
	_pump([h, a], func(): return pa.sim != null or pa.ended != "", 5000)
	t.check(pa.sim != null and a.my_pid == 5, "Sam gets the sixth colony: pid %d '%s'" % [a.my_pid, pa.ended])
	b = _client(BOB_KEY)
	pb = Probe.new(b)
	why = _join([h, a], b, pb, url, h.code, "Bob")
	t.check(why == "This world has 6 colonies", "full: '%s'" % why)
	_close([b])
	var k = _client(ANN_KEY)                          # Ada owns colony 1: the cap does not apply
	var pk := Probe.new(k)
	why = _join([h, a], k, pk, url, "", "Ada")
	t.check(pk.sim != null and k.my_pid == 1, "a known player rejoins a full world: pid %d '%s'" % [k.my_pid, why])
	_play([h, a, k], 60)
	t.check(h.ls.sim.players.size() == 6, "six colonies: %d" % h.ls.sim.players.size())
	_equal(t, h, a, "six colonies")
	_close([k, a, h])

## mp.json keeps the code, the key -> colony locks and the bans: a new host session on the saved world reads them.
func test_mp_net_mp_json_survives_a_new_host_session(t) -> void:
	var mp: String = t.tmp_dir + "mp_keep/mp.json"
	var h = _host(t, mp)
	if h == null:
		return
	var port: int = NetPorts.port_of(h)
	var url := "ws://127.0.0.1:%d" % port
	for e in [[SAM_KEY, "Sam", 1], [BOB_KEY, "Bob", 2]]:
		var c = _client(e[0])
		var pr := Probe.new(c)
		var why := _join([h], c, pr, url, h.code, e[1])
		t.check(pr.sim != null and c.my_pid == e[2], "%s joins: pid %d '%s'" % [e[1], c.my_pid, why])
		_play([h, c], 20)
		_close([c])
	t.check(h.ban(2) == "", "ban Bob while he is away")
	_pump([h], func(): return h.ls.sim.players.size() == 3 and not bool(h.ls.sim.players[2].present), 3000)
	var code: String = h.rotate_code()   # a new code is kept too
	var d = JSON.parse_string(FileAccess.get_file_as_string(mp))
	t.check(typeof(d) == TYPE_DICTIONARY, "mp.json written at %s" % mp)
	if typeof(d) != TYPE_DICTIONARY:
		_close([h])
		return
	t.check(String(d.get("code", "")) == code, "mp.json has the code")
	t.check(int(d.players.get(Session.PlayerId.labelled(SAM_KEY).id, -1)) == 1 and int(d.players.get(Session.PlayerId.labelled(HOST_KEY).id, -1)) == 0,
		"mp.json has the locks: %s" % [d.players])
	t.check((d.banned as Array).has(Session.PlayerId.labelled(BOB_KEY).id), "mp.json has the ban")
	t.check(not JSON.stringify(d).contains(SAM_KEY), "keys are stored hashed")
	var text := SaveSystem.to_json(h.ls.sim, h.ls.settings_version)    # save the game, quit
	_close([h])
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(text, s2) == "", "the save loads")
	h = _host(t, mp, s2)                 # the restarted host: a fresh free port (the clients rejoin by url)
	if h == null:
		return
	url = "ws://127.0.0.1:%d" % NetPorts.port_of(h)
	t.check(h.code == code, "the code survives: %s / %s" % [h.code, code])
	t.check(h.wm.pid_of(Session.PlayerId.labelled(SAM_KEY).id) == 1 and h.wm.is_banned(Session.PlayerId.labelled(BOB_KEY).id), "locks and bans survive")
	t.check(String(h.ls.sim.players[0].name) == "Owen", "the host keeps its colony's name")
	var c = _client(SAM_KEY)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1 and h.ls.sim.players.size() == 3, "Sam is back on colony 1: pid %d '%s'" % [c.my_pid, why])
	var b = _client(BOB_KEY)
	var pb := Probe.new(b)
	why = _join([h, c], b, pb, url, code, "Bob")
	t.check(why == "You can't join this world", "Bob is still banned: '%s'" % why)
	var info: Array = h.players_info()
	t.check(info.size() == 3 and info[2].banned and not info[1].banned and info[1].online, "players_info: %s" % [info])
	_close([b, c, h])

## An old user://mp/players_<id>.json name lock moves into mp.json for the colony with that name; the host's colony
## gets its names when it never had them.
func test_mp_net_legacy_players_file_moves_in(t) -> void:
	var s = Sim.new()
	s.new_game(808)
	t.check(s.add_player("Sam", "Sam Folk", 1) != null, "Sam's colony")
	t.check(s.mp_world() and String(s.players[0].name) == "", "an mp world whose host colony has no names")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(t.tmp_dir + "mp"))
	var legacy: String = t.tmp_dir + "mp/players_w808.json"
	var f := FileAccess.open(legacy, FileAccess.WRITE)
	f.store_string(JSON.stringify({WorldMp.key_hash(SAM_KEY): {"name": "sam"}, WorldMp.key_hash(BOB_KEY): {"name": "Nobody"}}))
	f.close()
	t.check(WorldMp.world_id_from_legacy(legacy) == "w808", "world id from the old name")
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.players_path = legacy
	h.mp_path = t.tmp_dir + "worlds/w808/mp.json"
	var err: String = NetPorts.start_host(h, s, "Owen")
	t.check(err == "", "host listens: %s" % err)
	if err != "":
		h.free()
		return
	var port: int = NetPorts.port_of(h)
	h.ls.pace = false
	t.check(h.wm.pid_of(WorldMp.key_hash(SAM_KEY)) == 1 and h.wm.pid_of(WorldMp.key_hash(BOB_KEY)) == -1,
		"Sam's lock moved in, the unknown name did not: %s" % [h.wm.players])
	t.check(FileAccess.file_exists(h.mp_path), "mp.json written")
	var url := "ws://127.0.0.1:%d" % port
	var c = _client(SAM_KEY)
	c.old_key_override = SAM_KEY   # (this PC had the old key before it had an id)
	var pr := Probe.new(c)
	var why := _join([h], c, pr, url, "", "Sam")
	t.check(pr.sim != null and c.my_pid == 1, "Sam rejoins colony 1 without a code: pid %d '%s'" % [c.my_pid, why])
	_play([h, c], 20)
	t.check(String(h.ls.sim.players[0].name) == "Owen" and String(h.ls.sim.players[0].civ) == "House Owen",
		"the host's colony got its names: '%s' / '%s'" % [h.ls.sim.players[0].name, h.ls.sim.players[0].civ])
	if pr.sim != null:
		_equal(t, h, c, "after the legacy rejoin")
	_close([c, h])

## --profile=N: a second copy on one PC has its own key and name files.
func test_mp_net_profile_key_path(t) -> void:
	var was: int = Session.profile_n
	Session.profile_n = 2
	t.check(Session.profile() == 2, "profile 2")
	t.check(Session.key_path() == "user://player_key_2.txt" and Session.name_path() == "user://player_name_2.txt",
		"profile 2 files: %s %s" % [Session.key_path(), Session.name_path()])
	Session.profile_n = 1
	t.check(Session.key_path() != "user://player_key_2.txt" and not Session.key_path().ends_with("_1.txt"),
		"profile 1 keeps the plain file: %s" % Session.key_path())
	Session.profile_n = was
