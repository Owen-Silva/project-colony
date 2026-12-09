extends RefCounted
## Discord Rich Presence over Discord's local IPC, in plain GDScript (no SDK, no GDExtension).
##
## Wire format (Discord RPC over IPC): every frame is opcode (u32 LE) + payload length (u32 LE) + UTF-8 JSON.
## The client sends HANDSHAKE {"v":1,"client_id":APP_ID}; Discord answers FRAME {"cmd":"DISPATCH","evt":"READY"};
## then FRAME {"cmd":"SET_ACTIVITY","args":{"pid","activity"},"nonce"} (activity omitted = clear).
##
## Transports (both are engine built-ins, both non-blocking for reads):
##  - Windows: named pipe \\.\pipe\discord-ipc-N through Godot's own pipe FileAccess ("pipe://"). Godot maps
##    pipe://NAME to \\.\pipe\LOCAL\NAME, so the name is "..\discord-ipc-N" (Win32 path normalisation turns
##    \\.\pipe\LOCAL\..\discord-ipc-N into \\.\pipe\discord-ipc-N). get_length() = PeekNamedPipe = bytes waiting,
##    so a read never waits. If the pipe does not exist Godot CREATES a server pipe of that name instead; writing to
##    it fails (no client), so the handshake write doubles as the "is it really Discord" check and the pipe is
##    closed at once. Peeking a pipe Discord has closed prints one engine error, so pipes are only peeked for a
##    few seconds after each write (backing off), never every frame.
##  - macOS / Linux: the Unix socket discord-ipc-N in $XDG_RUNTIME_DIR, $TMPDIR, $TMP, $TEMP or /tmp (plus the
##    flatpak/snap sub-folders), through StreamPeerUDS (Godot 4.5+). The socket file must exist before connecting
##    (a failed connect prints an engine error); a socket that refused once is skipped until its file changes.
##
## Client is a small state machine driven by tick(now_ms) from the presence node: connect at most every RETRY_MS,
## SET_ACTIVITY at most every MIN_SEND_MS and only when the activity changed. Every failure is silent: drop the
## connection, try again later.

const OP_HANDSHAKE := 0
const OP_FRAME := 1
const OP_CLOSE := 2
const OP_PING := 3
const OP_PONG := 4
const HEADER := 8
const MAX_PAYLOAD := 65536          # a larger length means a corrupt stream: drop it
const PIPE_COUNT := 10              # Discord takes the first free of discord-ipc-0..9
const Ipc = preload("res://game/discord/discord_ipc.gd")   # self: the inner classes call the static helpers

## One IPC frame: opcode + length + JSON.
static func encode(op: int, payload: Variant) -> PackedByteArray:
	var body := JSON.stringify(payload).to_utf8_buffer()
	var out := PackedByteArray()
	out.resize(HEADER)
	out.encode_u32(0, op)
	out.encode_u32(4, body.size())
	out.append_array(body)
	return out

## Splits whole frames off the front of `buf`. Returns {"frames": [[op, payload], ...], "rest": bytes, "bad": bool}.
## A frame whose JSON does not parse comes back with payload null.
static func decode(buf: PackedByteArray) -> Dictionary:
	var frames := []
	var at := 0
	var bad := false
	while buf.size() - at >= HEADER:
		var op := buf.decode_u32(at)
		var n := buf.decode_u32(at + 4)
		if n > MAX_PAYLOAD:
			bad = true
			break
		if buf.size() - at - HEADER < n:
			break
		var text := buf.slice(at + HEADER, at + HEADER + n).get_string_from_utf8()
		var j := JSON.new()
		frames.append([op, j.data if j.parse(text) == OK else null])
		at += HEADER + n
	return {"frames": frames, "rest": buf.slice(at), "bad": bad}

static func handshake(app_id: String) -> PackedByteArray:
	return encode(OP_HANDSHAKE, {"v": 1, "client_id": app_id})

## activity null = clear the presence.
static func set_activity(pid: int, activity: Variant, nonce: String) -> PackedByteArray:
	var args := {"pid": pid}
	if activity != null:
		args["activity"] = activity
	return encode(OP_FRAME, {"cmd": "SET_ACTIVITY", "args": args, "nonce": nonce})


## ---- Transports. Interface: pump() -> 1 open / 0 connecting / -1 dead; write(bytes) -> bool;
## ---- available() -> int (bytes waiting, never blocks); read(n) -> bytes; close(); peek_every_frame: bool.

## Windows named pipe (Godot's pipe FileAccess).
class PipeConn:
	extends RefCounted
	var f: FileAccess
	var peek_every_frame := false
	var handshake_written := true       # open_pipe() wrote it (that write is its "is this Discord" check)
	func _init(file: FileAccess) -> void:
		f = file
	func pump() -> int:
		return 1 if f != null else -1
	func write(b: PackedByteArray) -> bool:
		return f != null and f.store_buffer(b)
	func available() -> int:
		return int(f.get_length()) if f != null else -1
	func read(n: int) -> PackedByteArray:
		return f.get_buffer(n) if f != null else PackedByteArray()
	func close() -> void:
		if f != null:
			f.close()
		f = null

## Unix socket (StreamPeerUDS); the first write (the handshake) waits for the connect to finish.
class SocketConn:
	extends RefCounted
	var s: StreamPeerUDS
	var peek_every_frame := true
	var handshake_written := false      # the client writes it once the connect completes
	func _init(peer: StreamPeerUDS) -> void:
		s = peer
	func pump() -> int:
		if s == null:
			return -1
		s.poll()
		match s.get_status():
			StreamPeerSocket.STATUS_CONNECTED:
				return 1
			StreamPeerSocket.STATUS_CONNECTING:
				return 0
		return -1
	func write(b: PackedByteArray) -> bool:
		return pump() == 1 and s.put_data(b) == OK
	func available() -> int:
		return s.get_available_bytes() if pump() == 1 else -1
	func read(n: int) -> PackedByteArray:
		var r: Array = s.get_partial_data(n)
		return r[1] if int(r[0]) == OK else PackedByteArray()
	func close() -> void:
		if s != null:
			s.disconnect_from_host()
		s = null

## Windows: first discord-ipc-N that takes the handshake. `base` is only changed by tests.
static func open_pipe(hs: PackedByteArray, base := "discord-ipc-") -> PipeConn:
	for i in PIPE_COUNT:
		var f := FileAccess.open("pipe://..\\%s%d" % [base, i], FileAccess.READ_WRITE)
		if f == null:
			continue
		if f.store_buffer(hs):
			return PipeConn.new(f)
		f.close()                    # we made a server pipe (no Discord on this name): let the name go at once
	return null

## Folders Discord may put its socket in (macOS: $TMPDIR; Linux: $XDG_RUNTIME_DIR, flatpak/snap sub-folders).
static func socket_dirs() -> Array:
	var bases := []
	for env in ["XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP"]:
		var v := OS.get_environment(env)
		if v != "" and not bases.has(v):
			bases.append(v)
	if not bases.has("/tmp"):
		bases.append("/tmp")
	var out := []
	for b: String in bases:
		for sub in ["", "app/com.discordapp.Discord", "snap.discord", ".flatpak/com.discordapp.Discord/xdg-run"]:
			out.append(b.path_join(sub) if sub != "" else b)
	return out

## Existing socket files, in try order. `dead` = {path: modified_time} of sockets that refused a connect.
static func socket_paths(dirs: Array, dead: Dictionary, base := "discord-ipc-") -> Array:
	var out := []
	for d: String in dirs:
		if not DirAccess.dir_exists_absolute(d):
			continue
		var da := DirAccess.open(d)
		if da == null:
			continue
		for i in PIPE_COUNT:
			var name := "%s%d" % [base, i]
			if not da.file_exists(name):
				continue
			var p := d.path_join(name)
			if dead.has(p) and int(dead[p]) == int(FileAccess.get_modified_time(p)):
				continue
			out.append(p)
	return out

## macOS / Linux: connects to the first socket that accepts. The handshake is written by the client once open.
static func open_socket(dead: Dictionary, base := "discord-ipc-", dirs: Array = []) -> SocketConn:
	if not ClassDB.class_exists("StreamPeerUDS"):
		return null
	for p: String in socket_paths(dirs if not dirs.is_empty() else socket_dirs(), dead, base):
		var s := StreamPeerUDS.new()
		if s.connect_to_host(p) == OK:
			return SocketConn.new(s)
		dead[p] = int(FileAccess.get_modified_time(p))   # stale socket file (Discord crashed): skip until it changes
	return null


## ---- Client: connection + rate-limited SET_ACTIVITY. Time is passed in (tests drive it).
class Client:
	extends RefCounted
	const RETRY_MS := 60000             # connect attempts while Discord is not there
	const MIN_SEND_MS := 15000          # Discord rate-limits SET_ACTIVITY (about 5 per 20 s): we stay far under
	const READY_TIMEOUT_MS := 10000
	const REPLY_WINDOW_MS := 4000       # after a write, peek for the answer this long (backing off), then stop
	const PEEK_MAX_GAP_MS := 1000
	enum { IDLE, WAIT_READY, READY }

	var app_id := ""
	var pid := 0
	var connector: Callable             # func(handshake: PackedByteArray) -> conn or null
	var state := IDLE
	var conn = null
	var next_try_ms := 0
	var wanted = null                   # activity Dictionary, or null = nothing to show
	var wanted_json := "null"
	var sent_json := ""                 # what Discord currently has from us ("" = unknown / nothing sent)
	var last_send_ms := -1000000000
	var connects := 0                   # connect attempts (tests / diagnostics)
	var sends := 0                      # SET_ACTIVITY frames written
	var ready_user := ""                # the Discord username from READY (diagnostics only, never shown)
	var last_error := ""
	var _hs_sent := false
	var _rx := PackedByteArray()
	var _await_until := 0
	var _next_peek := 0
	var _peek_gap := 16
	var _ready_deadline := 0
	var _nonce := 0

	func _init(id: String, open_conn: Callable) -> void:
		app_id = id
		connector = open_conn
		pid = OS.get_process_id()

	func is_ready() -> bool:
		return state == READY

	## What to show (Dictionary) or null to clear. Cheap to call every check: it only stores the JSON.
	func want(activity: Variant) -> void:
		wanted = activity
		wanted_json = JSON.stringify(activity)

	func tick(now: int) -> void:
		match state:
			IDLE:
				if wanted != null and now >= next_try_ms:
					_connect(now)
			WAIT_READY:
				var st: int = conn.pump()
				if st < 0:
					_drop(now, "connection lost")
					return
				if st == 1 and not _hs_sent:
					_hs_sent = true
					if not conn.write(Ipc.handshake(app_id)):
						_drop(now, "handshake write failed")
						return
					_arm(now)
				_poll(now)
				if state == WAIT_READY and now >= _ready_deadline:
					_drop(now, "no READY")
			READY:
				if wanted == null:
					disconnect_now()                # opt-out / quit: clear, then hang up (Discord clears on hang-up too)
					return
				if wanted_json != sent_json and now - last_send_ms >= MIN_SEND_MS:
					if not _send(now, wanted):
						return
				_poll(now)

	## Clears our activity (best effort) and closes the connection. No reconnect until something is wanted again.
	func disconnect_now() -> void:
		if conn != null:
			if state == READY and sent_json != "" and sent_json != "null":
				conn.write(Ipc.set_activity(pid, null, _next_nonce()))
			conn.write(Ipc.encode(Ipc.OP_CLOSE, {}))
			conn.close()
		conn = null
		state = IDLE
		sent_json = ""
		_hs_sent = false
		_rx = PackedByteArray()

	func _connect(now: int) -> void:
		connects += 1
		next_try_ms = now + RETRY_MS
		var hs := Ipc.handshake(app_id)
		conn = connector.call(hs)
		if conn == null:
			return
		state = WAIT_READY
		_hs_sent = bool(conn.handshake_written)
		_ready_deadline = now + READY_TIMEOUT_MS
		_arm(now)
		_await_until = _ready_deadline         # keep peeking (backing off) until READY or the timeout

	func _send(now: int, activity: Variant) -> bool:
		if not conn.write(Ipc.set_activity(pid, activity, _next_nonce())):
			_drop(now, "write failed")
			return false
		sends += 1
		sent_json = JSON.stringify(activity)
		last_send_ms = now
		_arm(now)
		return true

	func _next_nonce() -> String:
		_nonce += 1
		return str(_nonce)

	func _arm(now: int) -> void:
		_await_until = now + REPLY_WINDOW_MS
		_next_peek = now
		_peek_gap = 16

	func _poll(now: int) -> void:
		if conn == null:
			return
		if not conn.peek_every_frame and (now > _await_until or now < _next_peek):
			return
		var n: int = conn.available()
		if n < 0:
			_drop(now, "connection lost")
			return
		if n == 0:
			_next_peek = now + _peek_gap
			_peek_gap = mini(_peek_gap * 2, PEEK_MAX_GAP_MS)
			return
		_rx.append_array(conn.read(mini(n, Ipc.MAX_PAYLOAD)))
		var d := Ipc.decode(_rx)
		_rx = d.rest
		if d.bad:
			_drop(now, "bad frame")
			return
		for fr: Array in d.frames:
			_handle(now, int(fr[0]), fr[1])
			if conn == null:
				return
		_next_peek = now

	func _handle(now: int, op: int, p: Variant) -> void:
		var msg: Dictionary = p if p is Dictionary else {}
		match op:
			Ipc.OP_PING:
				conn.write(Ipc.encode(Ipc.OP_PONG, p))
			Ipc.OP_CLOSE:
				_drop(now, "closed by Discord: %s" % str(msg.get("message", msg.get("code", ""))))
			Ipc.OP_FRAME:
				if str(msg.get("evt", "")) == "READY":
					state = READY
					var data: Dictionary = msg.get("data", {}) if msg.get("data") is Dictionary else {}
					var user: Dictionary = data.get("user", {}) if data.get("user") is Dictionary else {}
					ready_user = str(user.get("username", ""))
					last_send_ms = -1000000000      # first activity goes out at once
				elif str(msg.get("evt", "")) == "ERROR":
					var data: Dictionary = msg.get("data", {}) if msg.get("data") is Dictionary else {}
					last_error = str(data.get("message", "error"))

	func _drop(now: int, why: String) -> void:
		last_error = why
		if conn != null:
			conn.close()
		conn = null
		state = IDLE
		sent_json = ""
		_hs_sent = false
		_rx = PackedByteArray()
		next_try_ms = now + RETRY_MS

## The real connector for this OS (Windows pipe, else Unix socket). `base` is only changed by tests.
static func default_connector(base := "discord-ipc-", dirs: Array = []) -> Callable:
	if OS.get_name() == "Windows":
		return func(hs: PackedByteArray): return Ipc.open_pipe(hs, base)
	var dead := {}
	return func(_hs: PackedByteArray): return Ipc.open_socket(dead, base, dirs)
