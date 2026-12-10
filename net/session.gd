extends Node
## Multiplayer session (lane lockstep): WebSocket transport, the join handshake and the status line around
## net/lockstep.gd (the turn engine).
## Host: listens on 127.0.0.1:PORT only; a Cloudflare Tunnel forwards wss://<DEFAULT_URL host> to it, so friends
## never touch a router (research/multiplayer-tunnel.md). Client: connects to url_from_args() (DEFAULT_URL, or
## --mp-url=... / COLONY_MP_URL for local tests) and sends hello {code, name, key}. The host checks the invite code,
## the game version and the name lock (names are tied to each install's secret player key), then lists the player
## in the next turn; after that turn every machine reloads from JSON and the joiner gets the host's save text.
## Messages are JSON text frames ("t" = kind; a frame without "t" is a turn bundle); the save travels as
## zstd-compressed binary chunks.
## MP-NET handshake (plan section 3): hello {proto, ver, code, key} -> who {known, name, civ}. A known key (it owns a
## colony here) gets welcome {slot, pid, name} at once, without the invite code. A new key needs the code, then sends
## names {name, civ}; the host checks them live (names_refused {field, why}) and locks key -> new colony in mp.json
## (net/world_mp.gd) when the welcome goes out. Slot = this connection, pid = the colony (never reused). Leaving or
## dropping takes the hero out of the world (player_offline); rejoining brings it back home (player_online).
## Host admin: kick (they can rejoin), ban (refused at hello), new invite code (known players still rejoin).
## Move to a new PC (claims): the host makes a one-time claim code for one colony (new_claim(pid); 8 characters like the
## invite code, 24 h of real time, a new one replaces it, cancel_claim(pid)); it lives in mp.json only and is never sent
## to anyone. A hello carrying it, hello {proto, ver, code, key, claim}, rebinds that colony to the new key (no invite
## code needed: the claim code is the stronger, one-colony proof), the old key lets go (refused afterwards: "moved to
## another PC") and the welcome is the colony's own (its names; plus "code" = the invite code, for Rejoin). A wrong,
## used or expired claim code is refused and the connection closes (one guess per connection, like the invite code).
## The host's colony can't be claimed; a banned key can't claim. Ownership data only: the sim and its hash never change.
## Ping (lane ping-list, PROTO 4): outside the lockstep stream. Every PING_EVERY_MS the host sends each active peer
## ping {ms} (its own clock), the peer echoes pong {ms}, and the host keeps a smoothed round trip per peer (net/ping.gd);
## the host then broadcasts pings {p: {"<pid>": ms}, late: [pid]} to every active peer. A client pings the host the same
## way for its own row (my_ping). "wait" also carries "pids" (who the world waits for). players_info() rows gain
## "ping" (ms, -1 = none: offline, the host's row, not measured yet) and "late". Never in the sim or the hash.

signal attached(sim, first: bool)   # show this sim (first = we just joined; false = re-attach after a join round trip)
signal ended(why: String)           # the session is over (refused, host gone, connection lost)
signal status(text: String)         # connecting / waiting / desync lines (the join page and the in-game line)
signal need_names                   # client: the host does not know this key; call send_names(name, civ)
signal names_refused(field: String, why: String)   # client: pick again ("name" / "civ"); unconnected = ended(why)
signal world_request(pid: int, cmd: Dictionary)   # host: a player asked for a WORLD change (grant: grant(cmd))
signal roster_changed               # host: someone joined, left, was kicked or banned (players_info changed)
signal pings_changed                # a ping table went out (host) or arrived (client), or who the world waits for changed

const Lockstep = preload("res://net/lockstep.gd")
const WorldMp = preload("res://net/world_mp.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Ping = preload("res://net/ping.gd")
const Names = preload("res://sim/names.gd")

const PROTO := 4                    # 3: bundles may carry "rs" (a desynced player reloads the host's world)
									# 4: ping / pong / pings messages and "wait".pids (lane ping-list; session layer only)
const PING_EVERY_MS := 2000         # ping round + pings table broadcast interval
const MAX_COLONIES := 6
const NAMING_TIMEOUT_MS := 300000   # a new player picking names (MP-UI) may take its time
const PORT := 41730
const DEFAULT_URL := "wss://colony.atlasstudio.software"
const CHUNK := 32768
const MAX_BUFFERED := 262144        # bytes queued in a socket before we hold further sends
const WS_BUFFER := 1 << 20
const HELLO_TIMEOUT_MS := 10000
const KICK_AFTER_MS := 20000        # a connected player silent this long is dropped (the world must not freeze forever)
const STALL_NOTICE_MS := 1000
const CODE_ALPHABET := "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
const KEY_PATH := "user://player_key.txt"
const NAME_PATH := "user://player_name.txt"

var ls = Lockstep.new()
var role := ""                      # "host" / "client"
var code := ""                      # host: the invite code
var my_name := ""
var alpha := 1.0
var drive := true                   # false: the owner calls tick(delta) (headless tools)
var key_override := ""              # tests/tools: a fixed player key (two instances on one machine)
var world_id := ""                  # host: the world folder id (mp.json lives in user://worlds/<id>/)
var mp_path := ""                   # host, tests/tools: mp.json's path ("" = from world_id / players_path)
var players_path := ""              # host, before MP-NET: user://mp/players_<id>.json (gives the world id; moved in)
var wm = WorldMp.new()              # host: the world's mp.json (code, key -> pid, bans)
var my_civ := ""
var my_pid := -1                    # client: my colony (from the welcome)
var claim := ""                     # client: a claim code to send in the hello (move my colony to this PC), or ""
var clock_override := -1            # tests: the host's unix time for claims (-1 = the real clock)
var line := ""                      # the current status line
var log_lines := true               # print joins / leaves / desyncs
var my_ping := -1                   # client: my smoothed round trip to the host in ms (-1 = not measured yet)
var _pings := {}                    # pid -> smoothed round trip ms (host: its own measurements; client: the last table)
var _late: Array = []               # pids the world waits for right now (host: ls.missing(); client: "wait".pids)
var _ping_at := 0                   # next ping round (Time.get_ticks_msec)

var _server: TCPServer
var _peers := {}                    # peer id -> {"ws", "slot", "state" (hello/naming/joining/active/closing), "q", "t0",
									#   "seen", "name", "civ", "kh", "pid", "rtt" (smoothed ms, -1 = none yet)}
var _next_peer := 1
var _next_slot := 1
var _host_kh := ""
var _new_seats := {}                # host: pid -> [name, civ] of colonies made this session (until they land)
var _ws: WebSocketPeer              # client
var _hello_sent := false
var _snap := {}                     # client: the snapshot header being received
var _snap_buf := PackedByteArray()   # client: its chunks so far
var _host_wait: Array = []          # client: names the host says it waits for
var _waiting_sent: Array = []       # host: last "wait" broadcast
var _ended := false
var _label: Label
var _note := ""                     # a short line shown for NOTE_MS (a healed desync), then the usual line again
var _note_until := 0
const NOTE_MS := 5000

func _init() -> void:
	ls.reloaded.connect(func(s): attached.emit(s, false))
	ls.bundle_out.connect(_broadcast_bundle)
	ls.to_host.connect(_send_client)
	ls.snapshot_out.connect(_send_snapshot)
	ls.desynced.connect(_on_desync)
	ls.want_parts.connect(_want_parts)
	ls.desync_part.connect(_on_desync_part)
	ls.resynced.connect(_on_resynced)
	ls.resync_refused.connect(_on_resync_refused)
	ls.request.connect(func(_slot, pid, cmd): world_request.emit(pid, cmd))

func _ready() -> void:
	process_priority = -10          # before main._process, which reads `alpha`
	if DisplayServer.get_name() != "headless":
		var layer := CanvasLayer.new()
		layer.layer = 18
		add_child(layer)
		_label = Label.new()
		_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
		_label.position = Vector2(-300, 6)
		_label.custom_minimum_size = Vector2(600, 0)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.add_theme_font_size_override("font_size", 16)
		_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_label.add_theme_constant_override("outline_size", 5)
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(_label)

func _process(delta: float) -> void:
	if drive:
		tick(delta)

## One frame: network in, turns, network out, status line.
func tick(delta: float) -> void:
	if role == "host":
		_poll_host()
	elif role == "client":
		_poll_client()
	if ls.sim != null and ls.stopped == "":
		alpha = ls.advance(delta)
	if ls.sim != null and role != "" and Time.get_ticks_msec() >= _ping_at:
		_ping_round(Time.get_ticks_msec())
	if role == "host":
		_flush_all()
	_update_line()

# --- Host ----------------------------------------------------------------------------------------------------------

## Open a running world to friends. Returns "" or an error.
func start_host(sim, name: String, port: int = PORT) -> String:
	_server = TCPServer.new()
	var err := _server.listen(port, "127.0.0.1")
	if err != OK:
		return "could not listen on port %d (%s)" % [port, error_string(err)]
	role = "host"
	my_pid = 0
	_host_kh = WorldMp.key_hash(player_key())
	_open_world(sim)
	var first: bool = not sim.mp_world()
	if not first and String(sim.players[0].name) != "":
		my_name = String(sim.players[0].name)   # the host's colony keeps its name
		my_civ = String(sim.players[0].civ)
	else:
		my_name = name
		if my_civ == "":
			my_civ = default_civ(name)
	code = wm.code if wm.code != "" else new_code()
	wm.set_code(code)
	wm.lock(_host_kh, 0)
	ls.start_host(sim, my_name, 0)
	if String(sim.players[0].name) == "":   # the host's colony has no names yet (a single-player world opens to
		# friends, or an mp world from before names): it gets them
		ls.host_sys(Commands.player_names(0, 0, my_name, my_civ, int(sim.players[0].color)))
	for pl in sim.players:   # nobody else is here yet: their heroes leave the world until they rejoin
		if int(pl.pid) != 0 and bool(pl.present):
			ls.host_sys(Commands.player_offline(0, int(pl.pid)))
	_say("Hosting: friends join with code %s" % code)
	return ""

## Lane server-mode: "" when this PC can host on `port`, else a plain line saying why not (one host per port: another
## copy of the game, or a Colony server, already hosts here). The probe listens and lets go at once.
static func port_problem(port: int = PORT) -> String:
	var probe := TCPServer.new()
	var err := probe.listen(port, "127.0.0.1")
	probe.stop()
	if err == OK:
		return ""
	return "Port %d is busy: another Project Colony (or a Colony server) is already hosting on this PC. Close it, then host again." % port

## mp.json: mp_path, else user://worlds/<world_id>/mp.json (the id also comes from the old players_path). The old
## user://mp/players_<id>.json name locks move in for colonies whose names match.
func _open_world(sim) -> void:
	var p := mp_path
	var id := world_id
	if id == "" and players_path != "":
		id = WorldMp.world_id_from_legacy(players_path)
	if p == "" and id != "":
		p = WorldMp.path_for(id)
	var legacy := players_path if players_path != "" else (WorldMp.legacy_path_for(id) if id != "" else "")
	var names: Array = []
	for pl in sim.players:
		names.append(String(pl.name))
	wm = WorldMp.new()
	wm.open(p, legacy, names)

func _poll_host() -> void:
	while _server != null and _server.is_connection_available():
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = WS_BUFFER
		ws.outbound_buffer_size = WS_BUFFER
		ws.max_queued_packets = 8192
		ws.accept_stream(_server.take_connection())
		_peers[_next_peer] = {"ws": ws, "slot": -1, "state": "hello", "q": [], "t0": Time.get_ticks_msec(),
			"seen": Time.get_ticks_msec(), "name": "", "civ": "", "kh": "", "pid": -1, "rtt": -1}
		_next_peer += 1
	var now := Time.get_ticks_msec()
	for id in _peers.keys():
		if not _peers.has(id):   # dropped while handling another peer (same key reconnected)
			continue
		var p: Dictionary = _peers[id]
		var ws: WebSocketPeer = p.ws
		ws.poll()
		var st := ws.get_ready_state()
		var late := false
		match String(p.state):
			"hello": late = now - int(p.t0) > HELLO_TIMEOUT_MS
			"naming": late = now - int(p.t0) > NAMING_TIMEOUT_MS   # a person is typing: no silence rule
			_: late = now - int(p.seen) > KICK_AFTER_MS
		if st == WebSocketPeer.STATE_CLOSED or late:
			_drop(id, "left" if st == WebSocketPeer.STATE_CLOSED else "timed out")
			continue
		while st == WebSocketPeer.STATE_OPEN and ws.get_available_packet_count() > 0:
			var pkt := ws.get_packet()
			p.seen = now
			if not ws.was_string_packet():
				continue
			var m = JSON.parse_string(pkt.get_string_from_utf8())
			if typeof(m) != TYPE_DICTIONARY:
				continue
			_host_msg(id, m)
			if not _peers.has(id):   # dropped (kicked, refused names twice...): peer ids are never reused
				break

func _host_msg(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	match String(m.get("t", "")):
		"hello":
			if p.state == "hello":
				_hello(id, m)
		"names":
			if p.state == "naming":
				_names(id, m)
		"parts":
			if p.state == "active" and m.get("p") is Array:
				ls.host_parts(int(p.slot), int(m.get("u", -1)), m.p)
		"in":
			if int(p.slot) >= 0 and m.get("c") is Array:
				ls.host_input(int(p.slot), int(m.get("u", -1)), m.c)
		"hash":
			if p.state == "active":
				ls.host_hash(int(p.slot), int(m.get("u", -1)), int(m.get("h", 0)), int(m.get("tick", 0)))
		"ping":   # a client measuring its own round trip: echo at once (queued, sent this frame)
			if p.state == "active":
				_queue(id, JSON.stringify({"t": "pong", "ms": m.get("ms", 0)}))
		"pong":
			if p.state == "active" and (m.get("ms") is float or m.get("ms") is int):
				p.rtt = Ping.smooth(int(p.rtt), Time.get_ticks_msec() - int(m.ms))
		"desync_seen":
			var info = m.get("info", {})
			_log("%s saw a desync: %s" % [String(p.name), JSON.stringify(info)])
			if p.state == "active" and int(p.slot) >= 0:
				ls.host_resync(int(p.slot), int(info.get("turn", -1)) if info is Dictionary else -1)

## hello {proto, ver, code, key[, claim]} -> who {known, name, civ}. A key that owns a colony here comes back to it at once
## (no invite code needed: the code only lets new players in). A new key needs the code and a free colony, then names.
## A claim code (host: new_claim) moves its colony to this key instead; see the header and net/MP_CONTRACT.md.
func _hello(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	var why := ""
	var key := String(m.get("key", ""))
	var kh := WorldMp.key_hash(key)
	var pid := -1
	var claim_c := normalize_code(String(m.get("claim", "")))
	var claimed := -1
	if int(m.get("proto", 0)) != PROTO or String(m.get("ver", "")) != game_version():
		why = "Version mismatch: you have %s, the host has %s. Update the game first." % [String(m.get("ver", "?")), game_version()]
	elif key.length() < 16:
		why = "Bad player key."
	elif wm.is_banned(kh):
		why = "You can't join this world"
	elif kh == _host_kh:
		why = "That is the host's own player key. To run a second copy on this PC, start it with --profile=2."
	elif claim_c != "":   # move a colony to this PC
		var cp := wm.claim_pid(claim_c, _now())
		var mine := wm.pid_of(kh)
		if cp == -2:
			why = "That claim code has expired. Ask the host for a new one."
		elif cp <= 0 or cp >= ls.host_next_pid():
			why = "Wrong claim code. Check it, or ask the host for a new one (each code works once)."
		elif mine >= 0 and mine != cp and mine < ls.host_next_pid():
			why = "This PC already has a colony in this world, so it can't take another one."
		else:
			claimed = cp
			pid = cp
	elif wm.was_moved(kh):
		why = "The host moved your colony to another PC. Ask the host if that was a mistake."
	else:
		pid = wm.pid_of(kh)
		if pid >= ls.host_next_pid():   # locked, but its colony never landed (the host closed first): start over
			wm.forget(kh)
			pid = -1
		if pid < 0:
			if normalize_code(String(m.get("code", ""))) != normalize_code(code):
				why = "Wrong invite code."
			elif ls.host_next_pid() + _count("naming") >= MAX_COLONIES:
				why = "This world has %d colonies" % MAX_COLONIES
	if why != "":
		_refuse(id, why)
		return
	for other in _peers.keys():   # the same player again (a crash, a new window): the old connection goes
		if other != id and String(_peers[other].kh) == kh:
			_drop(other, "reconnected")
	if claimed >= 0:
		for other in _peers.keys():   # the colony's old PC, if it is still here, goes (its key no longer owns it)
			if other != id and int(_peers[other].pid) == claimed and String(_peers[other].state) != "closing":
				var op: Dictionary = _peers[other]
				if int(op.slot) >= 0:            # as kick(): the slot goes now, the reason rides on a 4001 close
					ls.host_remove_player(int(op.slot))
					op.slot = -1
					_log("%s moved to a new PC" % String(op.name))
					_say("%s moved to a new PC" % String(op.name))
					roster_changed.emit()
				_refuse(other, "The host moved your colony to another PC.")
		wm.take_claim(claimed, kh)
		_log("colony %d moved to a new PC (claim code used)" % claimed)
	p.kh = kh
	if pid >= 0:
		var nm := _seat(pid)
		_queue(id, JSON.stringify({"t": "who", "known": true, "name": nm[0], "civ": nm[1]}))
		_welcome(id, pid, nm[0], nm[1], code if claimed >= 0 else "")
	else:
		p.state = "naming"
		p.t0 = Time.get_ticks_msec()
		_queue(id, JSON.stringify({"t": "who", "known": false, "name": "", "civ": ""}))

## names {name, civ} from a new player: checked now (both lists, the AI civs); the colony is theirs from the welcome.
func _names(id: int, m: Dictionary) -> void:
	var name := String(m.get("name", "")).strip_edges()
	var civ := String(m.get("civ", "")).strip_edges()
	if civ == "":
		civ = default_civ(name)
	var bad := names_problem(name, civ)
	if not bad.is_empty():
		_queue(id, JSON.stringify({"t": "names_refused", "field": bad[0], "why": bad[1]}))
		return
	if ls.host_next_pid() >= MAX_COLONIES:
		_refuse(id, "This world has %d colonies" % MAX_COLONIES)
		return
	var pid := ls.host_next_pid()
	wm.lock(String(_peers[id].kh), pid)
	_new_seats[pid] = [name, civ]
	_welcome(id, pid, name, civ)

## [field, why] if these names cannot be used here, else []. Names are unique ignoring case across every colony's
## player and civ names (and the AI civs'), counting colonies promised but not yet landed.
func names_problem(name: String, civ: String) -> Array:
	var e := name_error(name)
	if e != "":
		return ["name", e]
	e = name_error(civ)
	if e != "":
		return ["civ", e.replace("A name", "A civ name")]
	if name.to_lower() == civ.to_lower():
		return ["civ", "Pick a civ name that is not your name."]
	var used := {}
	var s = ls.sim
	if s != null:
		for pl in s.players:
			used[String(pl.name).to_lower()] = true
			used[String(pl.civ).to_lower()] = true
		if s.civs != null:
			for cid in s.civs.civ_ids():
				used[String(s.civs.civ_name(cid)).to_lower()] = true
	for pid in _new_seats:
		used[String(_new_seats[pid][0]).to_lower()] = true
		used[String(_new_seats[pid][1]).to_lower()] = true
	if role == "host":   # the host's names may still be on their way into the world (first bundle)
		used[my_name.to_lower()] = true
		used[my_civ.to_lower()] = true
	used.erase("")
	if used.has(name.to_lower()):
		return ["name", "That name is taken in this world. Pick another."]
	if used.has(civ.to_lower()):
		return ["civ", "That civ name is taken in this world. Pick another."]
	return []

func _welcome(id: int, pid: int, name: String, civ: String, invite := "") -> void:
	var p: Dictionary = _peers[id]
	p.slot = _next_slot
	_next_slot += 1
	p.name = name
	p.civ = civ
	p.pid = pid
	p.state = "joining"
	ls.host_add_player(int(p.slot), name, pid, civ)
	var w := {"t": "welcome", "slot": p.slot, "pid": pid, "name": name, "civ": civ}
	if invite != "":   # a claim: the joiner never typed the invite code (the title's Rejoin list keeps it)
		w["code"] = invite
	_queue(id, JSON.stringify(w))
	_log("%s is joining (slot %d, colony %d)" % [name, p.slot, pid])
	roster_changed.emit()

## [name, civ] of colony pid (landed, or promised in this session).
func _seat(pid: int) -> Array:
	var s = ls.sim
	if s != null and pid < s.players.size():
		return [String(s.players[pid].name), String(s.players[pid].civ)]
	return _new_seats.get(pid, ["player %d" % pid, ""])

func _refuse(id: int, why: String) -> void:
	var p: Dictionary = _peers[id]
	_queue(id, JSON.stringify({"t": "refuse", "why": why}))
	_flush(id)
	p.ws.close(4001, why.left(120))   # the reason rides on the close too
	p.state = "closing"
	_log("refused a player: " + why)

func _count(state: String) -> int:
	var n := 0
	for p in _peers.values():
		if p.state == state:
			n += 1
	return n

func _drop(id: int, why: String) -> void:
	var p: Dictionary = _peers[id]
	if int(p.slot) >= 0:
		ls.host_remove_player(int(p.slot))
		p.slot = -1
		_log("%s %s" % [String(p.name), why])
		_say("%s %s" % [String(p.name), why])
		roster_changed.emit()
	if p.ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		p.ws.close()
	_peers.erase(id)

# --- Host admin (MP-UI's player list) ----------------------------------------------------------------------------

## Remove a player now: their colony stays (offline) and they can rejoin. Returns "" or why not.
func kick(pid: int, why := "Removed by the host") -> String:
	if role != "host" or pid == 0:
		return "The host cannot remove themselves."
	var id := _peer_of_pid(pid)
	if id < 0:
		return "That player is not here."
	var p: Dictionary = _peers[id]
	_say("%s was removed" % String(p.name))
	_log("%s was removed (%s)" % [String(p.name), why])
	if int(p.slot) >= 0:
		ls.host_remove_player(int(p.slot))
		p.slot = -1
	_refuse(id, why)
	roster_changed.emit()
	return ""

## Kick and never let this player's key back in (their colony stays, offline).
func ban(pid: int) -> String:
	if role != "host" or pid == 0:
		return "The host cannot ban themselves."
	var kh := wm.pid_key(pid)
	if kh == "":
		for p in _peers.values():
			if int(p.pid) == pid:
				kh = String(p.kh)
	if kh == "":
		return "No player key is known for that colony."
	wm.ban(kh)
	if _peer_of_pid(pid) >= 0:
		kick(pid, "You can't join this world")
	roster_changed.emit()
	return ""

## A new invite code: the old one stops working for new players; everyone who has a colony still rejoins.
func rotate_code() -> String:
	code = new_code()
	wm.set_code(code)
	_say("New invite code: %s" % code)
	return code

## Move colony pid to a new PC: a new one-time claim code for it (any older one stops). Returns "" or why not;
## the code is claim_info(pid).code.
func new_claim(pid: int) -> String:
	if role != "host":
		return "Only the host can move a colony."
	if pid == 0 or pid == my_pid:
		return "The host's own colony can't be moved."
	if pid < 0 or pid >= ls.host_next_pid():
		return "That colony has not joined yet."
	var c := new_code()
	while c == code or wm.claim_pid(normalize_code(c), -1) >= 0:   # never equal to the invite or another claim
		c = new_code()
	wm.set_claim(pid, c, _now())
	_log("made a claim code for colony %d" % pid)
	roster_changed.emit()
	return ""

## Host: colony pid's working claim {code, expires (unix seconds)}, or {}.
func claim_info(pid: int) -> Dictionary:
	return wm.claim_of(pid, _now()) if role == "host" else {}

## Host: stop colony pid's claim code. Returns "" or why not.
func cancel_claim(pid: int) -> String:
	if role != "host":
		return "Only the host can move a colony."
	if wm.claim_of(pid, _now()).is_empty():
		return "That colony has no claim code."
	wm.cancel_claim(pid)
	roster_changed.emit()
	return ""

func _now() -> int:
	return clock_override if clock_override >= 0 else WorldMp.now()

## Everyone with a colony here: [{pid, name, civ, color, online, host, me, banned, claim, ping, late}] (host and
## clients; claim = the host's working claim code for that colony, "" otherwise and always "" on clients; ping = ping_of;
## late = the world is waiting for this player now).
func players_info() -> Array:
	var out: Array = []
	var s = ls.sim
	if s == null:
		return out
	var on := {}
	for slot in ls.roster:
		on[int(ls.roster[slot].get("pid", slot))] = true
	var n: int = ls.host_next_pid() if role == "host" else s.players.size()
	for pid in n:
		var nm := _seat(pid)
		out.append({"pid": pid, "name": nm[0], "civ": nm[1],
			"color": int(s.players[pid].color) if pid < s.players.size() else pid % 6,
			"online": on.has(pid), "host": pid == 0, "me": pid == my_pid,
			"banned": role == "host" and wm.is_banned(wm.pid_key(pid)),
			"claim": String(wm.claim_of(pid, _now()).get("code", "")) if role == "host" else "",
			"ping": ping_of(pid) if on.has(pid) else -1, "late": _late.has(pid)})
	return out

## A player's round trip in ms, or -1 (the host's own colony: the list shows "Host"; not measured yet; offline).
## A client's own row is its own measurement; everyone else's comes from the host's table.
func ping_of(pid: int) -> int:
	if pid == 0:
		return -1
	if role == "client" and pid == my_pid:
		return my_ping
	return int(_pings.get(pid, -1))

## The world's name for lists (the planet name, as the title's Rejoin list shows it), "" before a world is attached.
func world_title() -> String:
	return Names.planet_name(int(ls.sim.seed)) if ls.sim != null else ""

## Pids the world is waiting for right now (the host's "Waiting for ..." line).
func late_pids() -> Array:
	return _late.duplicate()

## Every PING_EVERY_MS. Host: broadcast the table measured so far, then ping every active peer. Client: ping the host.
func _ping_round(now: int) -> void:
	_ping_at = now + PING_EVERY_MS
	if role == "host":
		var table := {}
		for id in _peers:
			var p: Dictionary = _peers[id]
			if p.state == "active" and int(p.slot) >= 0 and int(p.pid) >= 0 and int(p.rtt) >= 0:
				table[int(p.pid)] = int(p.rtt)
		_pings = table
		var msg := JSON.stringify({"t": "pings", "p": Ping.to_wire(table), "late": _late})
		var ping := JSON.stringify({"t": "ping", "ms": now})
		for id in _peers:
			if _peers[id].state == "active":
				_queue(id, msg)
				_queue(id, ping)
		pings_changed.emit()
	elif role == "client":
		_send_client({"t": "ping", "ms": now})

## Host: grant a WORLD request (world_request) as asked; it runs for everyone in the next bundle.
func grant(cmd: Dictionary) -> void:
	if role == "host":
		ls.host_sys(cmd)

func _peer_of_pid(pid: int) -> int:
	for id in _peers:
		if int(_peers[id].pid) == pid and int(_peers[id].slot) >= 0:
			return id
	return -1

func _peer_of_slot(slot: int) -> int:
	for id in _peers:
		if int(_peers[id].slot) == slot:
			return id
	return -1

func _broadcast_bundle(text: String) -> void:
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, text)

func _send_snapshot(slots: Array, turn: int, text: String) -> void:
	var raw := text.to_utf8_buffer()
	var z := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var parts := ceili(float(z.size()) / CHUNK)
	for id in _peers:
		var p: Dictionary = _peers[id]
		# A joiner, or an active player whose world fell out of step (a resync: it goes on from this world).
		if (p.state != "joining" and p.state != "active") or not slots.has(int(p.slot)):
			continue
		var again: bool = p.state == "active"
		_queue(id, JSON.stringify({"t": "snap", "u": turn, "me": p.slot, "roster": ls.roster, "parts": parts,
			"raw": raw.size(), "z": z.size()}))
		for i in parts:
			_queue(id, z.slice(i * CHUNK, mini((i + 1) * CHUNK, z.size())))
		p.state = "active"
		_log("sent the world to %s%s: %d KB (%d KB packed), turn %d" % [p.name, " again (desync)" if again else "",
			raw.size() / 1024, z.size() / 1024, turn])

func _queue(id: int, pkt) -> void:
	_peers[id].q.append(pkt)

func _flush_all() -> void:
	for id in _peers:
		_flush(id)

func _flush(id: int) -> void:
	var p: Dictionary = _peers[id]
	var ws: WebSocketPeer = p.ws
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var q: Array = p.q
	var sent := 0
	while sent < q.size() and ws.get_current_outbound_buffered_amount() < MAX_BUFFERED:
		var pkt = q[sent]
		if pkt is String:
			ws.send_text(pkt)
		else:
			ws.send(pkt, WebSocketPeer.WRITE_MODE_BINARY)
		sent += 1
	if sent > 0:
		p.q = q.slice(sent)

## A checkpoint differs. Nobody stops any more: the host reloads that player's world from its own at the next bundle
## (Lockstep.host_resync); a client tells the host (desync_seen, a second trigger) and shows "reloading" meanwhile.
func _on_desync(info: Dictionary) -> void:
	_log("DESYNC " + JSON.stringify(info))
	if role == "host":
		if bool(info.get("healing", false)):
			var who := String(ls.roster.get(int(info.get("who", -1)), {}).get("name", "A player"))
			_note_for("%s's world fell out of step: sending them yours." % who)
	else:
		_send_client({"t": "desync_seen", "info": info})

## The desync healed: this machine loaded the host's world (client), or sent it (host).
func _on_resynced(info: Dictionary) -> void:
	_log("RESYNC " + JSON.stringify(info))
	if role == "client":
		_note_for("Your world fell out of step with the host's: reloaded it. Carry on.")

## Host: a player desynced RESYNC_MAX times in a few minutes (a reload does not fix it): drop them; they can rejoin.
func _on_resync_refused(slot: int, why: String) -> void:
	var id := _peer_of_slot(slot)
	if id < 0:
		return
	var p: Dictionary = _peers[id]
	_log("%s keeps desyncing: dropped (%s)" % [String(p.name), why])
	_note_for("%s keeps falling out of step: they need to rejoin." % String(p.name))
	ls.host_remove_player(slot)
	p.slot = -1
	_refuse(id, why)
	roster_changed.emit()

func _note_for(t: String) -> void:
	_note = t
	_note_until = Time.get_ticks_msec() + NOTE_MS
	status.emit(t)

## Host: a window hash differed; ask that player for its per-part records to name the part (section 2 report).
func _want_parts(slot: int, u: int) -> void:
	var id := _peer_of_slot(slot)
	if id >= 0:
		_queue(id, JSON.stringify({"t": "parts?", "u": u}))

## Host: the part that differs is known (the desync is healing meanwhile); it goes in every log, for the bug report.
func _on_desync_part(text: String, info: Dictionary) -> void:
	_log("DESYNC PART %s %s" % [text, JSON.stringify(info)])
	for id in _peers:
		if _peers[id].state == "active":
			_queue(id, JSON.stringify({"t": "desync_part", "why": text, "info": info}))

# --- Client --------------------------------------------------------------------------------------------------------

## Join a world. name / civ are used if the host does not know this player key yet (a new colony): with nothing
## connected to need_names they are sent at once; MP-UI connects need_names and calls send_names itself. A player
## who already has a colony there comes back to it (its names are kept; the code may be blank or old).
func start_join(url: String, p_code: String, name: String, civ := "", p_claim := "") -> String:
	var why := name_error(name.strip_edges()) if name.strip_edges() != "" or need_names.get_connections().is_empty() else ""
	if why != "":
		return why
	var nc := normalize_code(p_code).length()
	if nc != 8 and nc != 0:
		return "An invite code has 8 letters and numbers."
	var cc := normalize_code(p_claim).length()
	if cc != 8 and cc != 0:
		return "A claim code has 8 letters and numbers."
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = WS_BUFFER
	_ws.outbound_buffer_size = WS_BUFFER
	_ws.max_queued_packets = 8192
	var err := _ws.connect_to_url(url)
	if err != OK:
		return "Could not connect (%s)." % error_string(err)
	role = "client"
	code = p_code
	claim = p_claim.strip_edges()
	my_name = name.strip_edges()
	my_civ = civ.strip_edges()
	_say("Connecting...")
	return ""

## Client: the names for a new colony (after need_names or names_refused).
func send_names(name: String, civ := "") -> void:
	my_name = name.strip_edges()
	my_civ = civ.strip_edges() if civ.strip_edges() != "" else default_civ(my_name)
	_send_client({"t": "names", "name": my_name, "civ": my_civ})
	_say("Joining...")

func _poll_client() -> void:
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN and not _hello_sent:
		_hello_sent = true
		var hello := {"t": "hello", "proto": PROTO, "ver": game_version(), "code": code, "key": player_key()}
		if normalize_code(claim) != "":
			hello["claim"] = claim
		_send_client(hello)
		_say("Joining...")
	while _ws.get_available_packet_count() > 0 and not _ended:   # (also after a close: a refusal arrives just before it)
		var pkt := _ws.get_packet()
		if not _ws.was_string_packet():
			_snap_chunk(pkt)
			continue
		var m = JSON.parse_string(pkt.get_string_from_utf8())
		if typeof(m) != TYPE_DICTIONARY:
			continue
		if not m.has("t"):
			ls.client_bundle(m)
			continue
		match String(m.t):
			"refuse":
				_end(String(m.get("why", "The host refused.")))
				return
			"who":
				if bool(m.get("known", false)):
					my_name = String(m.get("name", my_name))
					my_civ = String(m.get("civ", my_civ))
				elif need_names.get_connections().is_empty():
					send_names(my_name, my_civ)
				else:
					_say("Pick your names")
					need_names.emit()
			"names_refused":
				var why := String(m.get("why", "Pick other names."))
				if names_refused.get_connections().is_empty():
					_end(why)
					return
				_say(why)
				names_refused.emit(String(m.get("field", "name")), why)
			"welcome":
				my_name = String(m.get("name", my_name))
				my_civ = String(m.get("civ", my_civ))
				my_pid = int(m.get("pid", -1))
				if String(m.get("code", "")) != "":   # a claim: the invite code for the Rejoin list
					code = String(m.code)
				_say("Downloading the world...")
			"parts?":
				_send_client({"t": "parts", "u": int(m.get("u", -1)), "p": ls.window_recs(int(m.get("u", -1)))})
			"ping":   # the host measuring me: echo at once
				_send_client({"t": "pong", "ms": m.get("ms", 0)})
			"pong":
				if m.get("ms") is float or m.get("ms") is int:
					my_ping = Ping.smooth(my_ping, Time.get_ticks_msec() - int(m.ms))
			"pings":
				_pings = Ping.parse_table(m.get("p", {}))
				_late = _int_list(m.get("late", []))
				pings_changed.emit()
			"desync_part":
				_log("DESYNC PART %s %s" % [String(m.get("why", "")), JSON.stringify(m.get("info", {}))])
			"snap":
				_snap = m.duplicate()
				_snap_buf = PackedByteArray()
				if int(m.get("parts", 0)) == 0:
					_snap_chunk(PackedByteArray())
			"wait":
				_host_wait = m.get("who", [])
				var late := _int_list(m.get("pids", []))
				if late != _late:
					_late = late
					pings_changed.emit()
			"desync":
				ls._stop(String(m.get("why", "Desync")))
				_say(ls.stopped)
	if st == WebSocketPeer.STATE_CLOSED and not _ended:
		var r := _ws.get_close_reason()
		if _ws.get_close_code() == 4001 and r != "":   # _refuse: the close frame can overtake the "refuse" message
			_end(r)
		else:
			_end("The host closed the world." if ls.sim != null else ("Could not reach the host (%s)." % (r if r != "" else "code %d" % _ws.get_close_code())))

func _snap_chunk(pkt: PackedByteArray) -> void:
	if _snap.is_empty():
		return
	_snap_buf.append_array(pkt)
	if _snap_buf.size() < int(_snap.z):
		return
	var text: String = _snap_buf.decompress(int(_snap.raw), FileAccess.COMPRESSION_ZSTD).get_string_from_utf8()
	_snap_buf = PackedByteArray()
	var s = Sim.new()
	var err := SaveSystem.from_json(text, s)
	if err != "":
		_end("The world did not load: " + err)
		return
	if ls.sim != null:                 # a resync: the host's world replaces mine at my "rs" bundle (Lockstep.client_snap)
		var u := int(_snap.u)
		var roster: Dictionary = _snap.roster
		_snap = {}
		ls.client_snap(s, u, roster)
		return
	ls.start_client(s, int(_snap.me), int(_snap.u), _snap.roster)
	_snap = {}
	_say("")
	attached.emit(s, true)

func _send_client(m: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(m))

# --- Both ----------------------------------------------------------------------------------------------------------

func close() -> void:
	ls.stop()
	if _server != null:
		_server.stop()
		_server = null
	for id in _peers:
		_peers[id].ws.close()
	_peers.clear()
	if _ws != null:
		_ws.close()
	role = ""
	_pings.clear()
	_late = []
	my_ping = -1

func _end(why: String) -> void:
	_ended = true
	_say(why)
	_log("session ended: " + why)
	ls.stop()
	ended.emit(why)

func _update_line() -> void:
	var t := ""
	if ls.stopped != "":
		t = ls.stopped + " Leave and rejoin to continue."
	elif ls.out_of_step != "" or ls.awaiting_world():
		t = "Your world fell out of step with the host's. Reloading it..."
	elif _note != "" and Time.get_ticks_msec() < _note_until:
		t = _note
	elif ls.sim != null and ls.stall_ms() > STALL_NOTICE_MS:
		if role == "host":
			var names: Array = []
			var pids: Array = []
			for s in ls.missing():
				names.append(String(ls.roster.get(s, {}).get("name", "player %d" % s)))
				pids.append(int(ls.roster.get(s, {}).get("pid", s)))
			t = "Waiting for %s..." % ", ".join(names)
			if names != _waiting_sent:
				_waiting_sent = names
				_late = pids
				pings_changed.emit()
				for id in _peers:
					if _peers[id].state == "active":
						_queue(id, JSON.stringify({"t": "wait", "who": names, "pids": pids}))
		else:
			t = "Waiting for %s..." % (", ".join(_host_wait) if not _host_wait.is_empty() else "the host")
	elif role == "host":
		if not _waiting_sent.is_empty():
			_waiting_sent = []
			_late = []
			pings_changed.emit()
			for id in _peers:
				if _peers[id].state == "active":
					_queue(id, JSON.stringify({"t": "wait", "who": [], "pids": []}))
		t = "Hosting: invite code %s  |  %d player%s" % [code, ls.roster.size(), "" if ls.roster.size() == 1 else "s"]
	elif ls.sim == null:
		t = line
	if _label != null:
		_label.text = t

static func _int_list(raw) -> Array:
	var out: Array = []
	if raw is Array:
		for v in raw:
			if v is int or v is float:
				out.append(int(v))
	return out

func _say(t: String) -> void:
	line = t
	status.emit(t)

func _log(t: String) -> void:
	if log_lines:
		print("MP %s: %s" % [role, t])

# --- Helpers -------------------------------------------------------------------------------------------------------

static func new_code() -> String:
	var b := Crypto.new().generate_random_bytes(8)
	var s := ""
	for i in 8:
		s += CODE_ALPHABET[b[i] % CODE_ALPHABET.length()]
	return s.substr(0, 4) + "-" + s.substr(4)

static func normalize_code(c: String) -> String:
	var out := ""
	for ch in c.to_upper():
		if CODE_ALPHABET.contains(ch) or (ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z"):
			out += ch
	return out

## Names: 3-16 characters, letters, numbers and spaces (DESIGN "Names").
static func name_error(n: String) -> String:
	if n.length() < 3 or n.length() > 16:
		return "A name has 3 to 16 characters."
	var re := RegEx.create_from_string("^[A-Za-z0-9 ]+$")
	if re.search(n) == null:
		return "A name uses only letters, numbers and spaces."
	return ""

static func game_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version", "0"))

## A new colony's civ name when the player gave none: "House <name>" (16 characters at most).
static func default_civ(name: String) -> String:
	return ("House " + name.strip_edges()).left(16).strip_edges()

## This install's secret player key (created once): the world ties your colony to it.
func player_key() -> String:
	if key_override != "":
		return key_override
	var kp := key_path()
	if FileAccess.file_exists(kp):
		var k := FileAccess.get_file_as_string(kp).strip_edges()
		if k.length() >= 32:
			return k
	var key := Crypto.new().generate_random_bytes(32).hex_encode()
	var f := FileAccess.open(kp, FileAccess.WRITE)
	if f != null:
		f.store_string(key)
	return key

## --profile=N (N >= 2, before or after --): a second copy of the game on the same PC is another player, with its
## own key and name (user://player_key_N.txt). Tests set profile_n directly (-1 = read the args).
static var profile_n := -1

static func profile() -> int:
	if profile_n < 0:
		profile_n = 1
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a).begins_with("--profile=") and String(a).substr(10).is_valid_int():
				profile_n = maxi(1, int(String(a).substr(10)))
	return profile_n

static func key_path() -> String:
	return KEY_PATH if profile() <= 1 else "user://player_key_%d.txt" % profile()

static func name_path() -> String:
	return NAME_PATH if profile() <= 1 else "user://player_name_%d.txt" % profile()

## The player's name as typed last time on the Join page (user://player_name.txt).
static func saved_name(fallback: String) -> String:
	var np := name_path()
	if FileAccess.file_exists(np):
		var n := FileAccess.get_file_as_string(np).strip_edges()
		if name_error(n) == "":
			return n
	return fallback

static func save_name(n: String) -> void:
	var f := FileAccess.open(name_path(), FileAccess.WRITE)
	if f != null:
		f.store_string(n.strip_edges())

## Multiplayer shows in every build (v0.1.9, friends server): the title's Host / Join buttons and the Join page are
## there without any flag. --no-mp (before or after --) hides them again (a kill switch for a broken tunnel). Tests
## set mp_ui = 1 / 0 directly (-1 = read the args).
static var mp_ui := -1

static func mp_enabled() -> bool:
	if mp_ui < 0:
		mp_ui = 1
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a) == "--no-mp":
				mp_ui = 0
	return mp_ui == 1

## The server to join: --mp-url=... (after --), COLONY_MP_URL, or DEFAULT_URL.
static func url_from_args() -> String:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if String(a).begins_with("--mp-url="):
			return String(a).substr(9)
	var e := OS.get_environment("COLONY_MP_URL")
	return e if e != "" else DEFAULT_URL
