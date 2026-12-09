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

signal attached(sim, first: bool)   # show this sim (first = we just joined; false = re-attach after a join round trip)
signal ended(why: String)           # the session is over (refused, host gone, connection lost)
signal status(text: String)         # connecting / waiting / desync lines (the join page and the in-game line)

const Lockstep = preload("res://net/lockstep.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")

const PROTO := 1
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
var players_path := ""              # host: name locks (key hash -> name); "" = not kept on disk
var line := ""                      # the current status line
var log_lines := true               # print joins / leaves / desyncs

var _server: TCPServer
var _peers := {}                    # peer id -> {"ws", "slot", "state" (hello/joining/active), "q", "t0", "seen", "name", "kh"}
var _next_peer := 1
var _next_slot := 1
var _players := {}                  # host: key hash -> {"name"}
var _ws: WebSocketPeer              # client
var _hello_sent := false
var _snap := {}                     # client: the snapshot header being received
var _snap_buf := PackedByteArray()   # client: its chunks so far
var _host_wait: Array = []          # client: names the host says it waits for
var _waiting_sent: Array = []       # host: last "wait" broadcast
var _ended := false
var _label: Label

func _init() -> void:
	ls.reloaded.connect(func(s): attached.emit(s, false))
	ls.bundle_out.connect(_broadcast_bundle)
	ls.to_host.connect(_send_client)
	ls.snapshot_out.connect(_send_snapshot)
	ls.desynced.connect(_on_desync)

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
	code = new_code()
	my_name = name
	_load_players()
	_lock_name(player_key(), name)
	ls.start_host(sim, name)
	_say("Hosting: friends join with code %s" % code)
	return ""

func _poll_host() -> void:
	while _server != null and _server.is_connection_available():
		var ws := WebSocketPeer.new()
		ws.inbound_buffer_size = WS_BUFFER
		ws.outbound_buffer_size = WS_BUFFER
		ws.max_queued_packets = 8192
		ws.accept_stream(_server.take_connection())
		_peers[_next_peer] = {"ws": ws, "slot": -1, "state": "hello", "q": [], "t0": Time.get_ticks_msec(),
			"seen": Time.get_ticks_msec(), "name": "", "kh": ""}
		_next_peer += 1
	var now := Time.get_ticks_msec()
	for id in _peers.keys():
		var p: Dictionary = _peers[id]
		var ws: WebSocketPeer = p.ws
		ws.poll()
		var st := ws.get_ready_state()
		if st == WebSocketPeer.STATE_CLOSED or (p.state == "hello" and now - int(p.t0) > HELLO_TIMEOUT_MS) \
				or (p.state != "hello" and now - int(p.seen) > KICK_AFTER_MS):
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

func _host_msg(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	match String(m.get("t", "")):
		"hello":
			if p.state == "hello":
				_hello(id, m)
		"in":
			if p.state != "hello" and m.get("c") is Array:
				ls.host_input(int(p.slot), int(m.get("u", -1)), m.c)
		"hash":
			if p.state == "active":
				ls.host_hash(int(p.slot), int(m.get("u", -1)), int(m.get("h", 0)), int(m.get("tick", 0)))
		"desync_seen":
			_log("%s saw a desync: %s" % [String(p.name), JSON.stringify(m.get("info", {}))])
			_say("%s's world no longer matches (desync): they need to rejoin." % String(p.name))

func _hello(id: int, m: Dictionary) -> void:
	var p: Dictionary = _peers[id]
	var why := ""
	var name := String(m.get("name", "")).strip_edges()
	var key := String(m.get("key", ""))
	if int(m.get("proto", 0)) != PROTO or String(m.get("ver", "")) != game_version():
		why = "Version mismatch: you have %s, the host has %s. Update the game first." % [String(m.get("ver", "?")), game_version()]
	elif normalize_code(String(m.get("code", ""))) != normalize_code(code):
		why = "Wrong invite code."
	elif key.length() < 16:
		why = "Bad player key."
	elif ls.roster.size() + _joining() >= 6:
		why = "The world is full (6 players)."
	else:
		why = name_error(name)
	if why == "":
		var kh := key.sha256_text()
		for q in _peers.values():
			if q.kh == kh:
				why = "You are already in this world."
		if why == "":
			name = _lock_name(key, name)
			if name.begins_with("!"):
				why = name.substr(1)
	if why != "":
		_queue(id, JSON.stringify({"t": "refuse", "why": why}))
		_flush(id)
		p.ws.close(4001, why.left(120))   # the reason rides on the close too
		p.state = "closing"
		_log("refused a player: " + why)
		return
	p.slot = _next_slot
	_next_slot += 1
	p.name = name
	p.kh = key.sha256_text()
	p.state = "joining"
	ls.host_add_player(int(p.slot), name)
	_queue(id, JSON.stringify({"t": "welcome", "slot": p.slot, "name": name}))
	_log("%s is joining (slot %d)" % [name, p.slot])

func _joining() -> int:
	var n := 0
	for p in _peers.values():
		if p.state == "joining":
			n += 1
	return n

func _drop(id: int, why: String) -> void:
	var p: Dictionary = _peers[id]
	if int(p.slot) >= 0:
		ls.host_remove_player(int(p.slot))
		_log("%s %s" % [String(p.name), why])
		_say("%s %s" % [String(p.name), why])
	if p.ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		p.ws.close()
	_peers.erase(id)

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
		if p.state != "joining" or not slots.has(int(p.slot)):
			continue
		_queue(id, JSON.stringify({"t": "snap", "u": turn, "me": p.slot, "roster": ls.roster, "parts": parts,
			"raw": raw.size(), "z": z.size()}))
		for i in parts:
			_queue(id, z.slice(i * CHUNK, mini((i + 1) * CHUNK, z.size())))
		p.state = "active"
		_log("sent the world to %s: %d KB (%d KB packed), turn %d" % [p.name, raw.size() / 1024, z.size() / 1024, turn])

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

func _on_desync(info: Dictionary) -> void:
	_log("DESYNC " + JSON.stringify(info))
	if role == "host":
		for id in _peers:
			_queue(id, JSON.stringify({"t": "desync", "why": ls.stopped, "info": info}))
	else:
		_send_client({"t": "desync_seen", "info": info})

## Host: the name this key is locked to. A known key keeps its first name; a new key cannot take a used name.
## Returns the name, or "!" + the reason.
func _lock_name(key: String, name: String) -> String:
	var kh := key.sha256_text()
	if _players.has(kh):
		return String(_players[kh].name)
	for k in _players:
		if String(_players[k].name).to_lower() == name.to_lower():
			return "!That name is taken in this world. Pick another."
	_players[kh] = {"name": name}
	_save_players()
	return name

func _load_players() -> void:
	_players = {}
	if players_path != "" and FileAccess.file_exists(players_path):
		var d = JSON.parse_string(FileAccess.get_file_as_string(players_path))
		if typeof(d) == TYPE_DICTIONARY:
			_players = d

func _save_players() -> void:
	if players_path == "":
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(players_path.get_base_dir()))
	var f := FileAccess.open(players_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_players, "\t"))

# --- Client --------------------------------------------------------------------------------------------------------

func start_join(url: String, p_code: String, name: String) -> String:
	var why := name_error(name.strip_edges())
	if why != "":
		return why
	if normalize_code(p_code).length() != 8:
		return "An invite code has 8 letters and numbers."
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = WS_BUFFER
	_ws.outbound_buffer_size = WS_BUFFER
	_ws.max_queued_packets = 8192
	var err := _ws.connect_to_url(url)
	if err != OK:
		return "Could not connect (%s)." % error_string(err)
	role = "client"
	code = p_code
	my_name = name.strip_edges()
	_say("Connecting...")
	return ""

func _poll_client() -> void:
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN and not _hello_sent:
		_hello_sent = true
		_send_client({"t": "hello", "proto": PROTO, "ver": game_version(), "code": code, "name": my_name, "key": player_key()})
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
			"welcome":
				my_name = String(m.get("name", my_name))
				_say("Downloading the world...")
			"snap":
				_snap = m.duplicate()
				_snap_buf = PackedByteArray()
				if int(m.get("parts", 0)) == 0:
					_snap_chunk(PackedByteArray())
			"wait":
				_host_wait = m.get("who", [])
			"desync":
				ls._stop(String(m.get("why", "Desync")))
				_say(ls.stopped)
	if st == WebSocketPeer.STATE_CLOSED and not _ended:
		var r := _ws.get_close_reason()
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
	elif ls.sim != null and ls.stall_ms() > STALL_NOTICE_MS:
		if role == "host":
			var names: Array = []
			for s in ls.missing():
				names.append(String(ls.roster.get(s, {}).get("name", "player %d" % s)))
			t = "Waiting for %s..." % ", ".join(names)
			if names != _waiting_sent:
				_waiting_sent = names
				for id in _peers:
					if _peers[id].state == "active":
						_queue(id, JSON.stringify({"t": "wait", "who": names}))
		else:
			t = "Waiting for %s..." % (", ".join(_host_wait) if not _host_wait.is_empty() else "the host")
	elif role == "host":
		if not _waiting_sent.is_empty():
			_waiting_sent = []
			for id in _peers:
				if _peers[id].state == "active":
					_queue(id, JSON.stringify({"t": "wait", "who": []}))
		t = "Hosting: invite code %s  |  %d player%s" % [code, ls.roster.size(), "" if ls.roster.size() == 1 else "s"]
	elif ls.sim == null:
		t = line
	if _label != null:
		_label.text = t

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

## This install's secret player key (created once): the world ties your name (and later your colony) to it.
func player_key() -> String:
	if key_override != "":
		return key_override
	if FileAccess.file_exists(KEY_PATH):
		var k := FileAccess.get_file_as_string(KEY_PATH).strip_edges()
		if k.length() >= 32:
			return k
	var key := Crypto.new().generate_random_bytes(32).hex_encode()
	var f := FileAccess.open(KEY_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(key)
	return key

## The player's name as typed last time on the Join page (user://player_name.txt).
static func saved_name(fallback: String) -> String:
	if FileAccess.file_exists(NAME_PATH):
		var n := FileAccess.get_file_as_string(NAME_PATH).strip_edges()
		if name_error(n) == "":
			return n
	return fallback

static func save_name(n: String) -> void:
	var f := FileAccess.open(NAME_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(n.strip_edges())

## Multiplayer is hidden from players until the tunnel is live: the title's Host / Join buttons and the Join page
## exist only when the game runs with --mp (before or after --). Tests set mp_ui = 1 / 0 directly (-1 = read the args).
static var mp_ui := -1

static func mp_enabled() -> bool:
	if mp_ui < 0:
		mp_ui = 0
		for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
			if String(a) == "--mp":
				mp_ui = 1
	return mp_ui == 1

## The server to join: --mp-url=... (after --), COLONY_MP_URL, or DEFAULT_URL.
static func url_from_args() -> String:
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if String(a).begins_with("--mp-url="):
			return String(a).substr(9)
	var e := OS.get_environment("COLONY_MP_URL")
	return e if e != "" else DEFAULT_URL
