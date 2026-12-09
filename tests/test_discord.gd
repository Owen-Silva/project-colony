extends RefCounted
## Discord Rich Presence (lane discord): frame encoding, details text, rate limiting, the no-Discord no-op, the
## "Show on Discord" toggle, and a loopback through the REAL transport of this OS (Windows: a pipe:// server made
## by this test; Linux/macOS: a UDSServer socket in t.tmp_dir) standing in for Discord.

const Ipc = preload("res://game/discord/discord_ipc.gd")
const Presence = preload("res://game/discord/discord_presence.gd")
const Settings = preload("res://ui/settings.gd")
const OptionsPanel = preload("res://ui/options_panel.gd")

## Fake connection: records writes, serves queued bytes.
class FakeConn:
	extends RefCounted
	var peek_every_frame := true
	var handshake_written := true
	var writes: Array = []
	var inbox := PackedByteArray()
	var alive := true
	var closed := false
	func pump() -> int:
		return 1 if alive else -1
	func write(b: PackedByteArray) -> bool:
		if not alive:
			return false
		writes.append(b)
		return true
	func available() -> int:
		return inbox.size() if alive else -1
	func read(n: int) -> PackedByteArray:
		var out := inbox.slice(0, n)
		inbox = inbox.slice(n)
		return out
	func close() -> void:
		closed = true
		alive = false
	func frames() -> Array:
		var all := PackedByteArray()
		for w: PackedByteArray in writes:
			all.append_array(w)
		return Ipc.decode(all).frames
	func activity_frames() -> Array:
		return frames().filter(func(f): return f[0] == Ipc.OP_FRAME and f[1].get("cmd") == "SET_ACTIVITY")

static func _ready_frame() -> PackedByteArray:
	return Ipc.encode(Ipc.OP_FRAME, {"cmd": "DISPATCH", "evt": "READY", "data": {"v": 1, "user": {"username": "u"}}})

## A client on a fake connection, already past READY at t=0.
static func _ready_client(fc: FakeConn):
	var c = Ipc.Client.new("123", func(_hs): return fc)
	c.want(Presence.activity("In the menus", 1000))
	c.tick(0)
	fc.inbox.append_array(_ready_frame())
	c.tick(1)
	return c

func test_discord_frame_handshake(t) -> void:
	var b := Ipc.handshake("1580014381390102581")
	t.check(b.decode_u32(0) == 0, "handshake opcode 0, got %d" % b.decode_u32(0))
	t.check(b.decode_u32(4) == b.size() - 8, "length field = payload bytes (%d vs %d)" % [b.decode_u32(4), b.size() - 8])
	var j = JSON.parse_string(b.slice(8).get_string_from_utf8())
	t.check(j is Dictionary and int(j.v) == 1 and j.client_id == "1580014381390102581", "handshake JSON: %s" % str(j))
	var raw := b.slice(8).get_string_from_utf8()
	t.check(raw.contains("\"client_id\":\"1580014381390102581\""), "client id stays a string (no float): %s" % raw)

func test_discord_frame_set_activity(t) -> void:
	var act := Presence.activity("Day 12 · 34 colonists", 1765000000)
	var b := Ipc.set_activity(4242, act, "7")
	t.check(b.decode_u32(0) == 1, "SET_ACTIVITY is a FRAME (op 1)")
	t.check(b.decode_u32(4) == b.size() - 8, "length matches the UTF-8 byte count (the · is 2 bytes)")
	var raw := b.slice(8).get_string_from_utf8()
	var j: Dictionary = JSON.parse_string(raw)
	t.check(j.cmd == "SET_ACTIVITY" and j.nonce == "7", "cmd + nonce: %s" % raw)
	t.check(raw.contains("\"pid\":4242") and raw.contains("\"start\":1765000000"), "pid and start are JSON integers: %s" % raw)
	t.check(j.args.activity.details == "Day 12 · 34 colonists", "details: %s" % str(j.args.activity.details))
	t.check(j.args.activity.assets.large_image == "sprout", "large image key sprout")
	var clear: Dictionary = JSON.parse_string(Ipc.set_activity(1, null, "8").slice(8).get_string_from_utf8())
	t.check(not clear.args.has("activity") and int(clear.args.pid) == 1, "clear = SET_ACTIVITY without activity: %s" % str(clear))

func test_discord_decode_partial_frames(t) -> void:
	var two := Ipc.encode(1, {"a": 1})
	two.append_array(Ipc.encode(3, {"b": 2}))
	var half := two.slice(0, two.size() - 3)
	var d := Ipc.decode(half)
	t.check(d.frames.size() == 1 and int(d.frames[0][0]) == 1, "one whole frame out of a frame and a half")
	t.check(d.rest.size() == two.size() - 3 - Ipc.encode(1, {"a": 1}).size(), "the partial frame is kept for later")
	var bad := PackedByteArray([1, 0, 0, 0, 255, 255, 255, 127])
	t.check(Ipc.decode(bad).bad, "an absurd length flags the stream as bad")

func test_discord_details_text(t) -> void:
	t.check(Presence.details_text(false, 5, 9) == "In the menus", "title screen text")
	t.check(Presence.details_text(true, 12, 34) == "Day 12 · 34 colonists", "world text: %s" % Presence.details_text(true, 12, 34))
	t.check(Presence.details_text(true, 1, 1) == "Day 1 · 1 colonist", "singular colonist")
	t.check(Presence.details_text(true, 999, 1000).length() <= 32, "stays short")

func test_discord_handshake_then_ready_then_first_send(t) -> void:
	var fc := FakeConn.new()
	var c = _ready_client(fc)
	t.check(c.is_ready(), "READY reached")
	t.check(fc.activity_frames().size() == 0, "nothing sent in the READY tick itself")
	c.tick(2)
	t.check(fc.activity_frames().size() == 1, "first activity goes out right after READY")

func test_discord_slow_ready_still_counts_then_times_out(t) -> void:
	var fc := FakeConn.new()
	fc.peek_every_frame = false             # like the Windows pipe: peeks back off
	var c = Ipc.Client.new("123", func(_hs): return fc)
	c.want(Presence.activity("In the menus", 1))
	for ms in range(0, 6000, 16):
		c.tick(ms)
	fc.inbox.append_array(_ready_frame())
	for ms in range(6000, 8000, 16):
		c.tick(ms)
	t.check(c.is_ready(), "a READY 6 s late is still read")
	var fc2 := FakeConn.new()
	var c2 = Ipc.Client.new("123", func(_hs): return fc2)
	c2.want(Presence.activity("In the menus", 1))
	for ms in range(0, 10100, 16):
		c2.tick(ms)
	t.check(c2.state == Ipc.Client.IDLE and fc2.closed, "no READY in 10 s: hang up quietly")

func test_discord_rate_limit_and_only_on_change(t) -> void:
	var fc := FakeConn.new()
	var c = _ready_client(fc)
	c.tick(2)
	var n0: int = fc.activity_frames().size()
	for ms in range(3, 60000, 500):        # same text for a minute: no resend
		c.want(Presence.activity("In the menus", 1000))
		c.tick(ms)
	t.check(fc.activity_frames().size() == n0, "unchanged activity is never resent (%d)" % fc.activity_frames().size())
	c.last_send_ms = 100000
	c.want(Presence.activity("Day 1 · 6 colonists", 2000))
	c.tick(100000 + 5000)
	c.want(Presence.activity("Day 1 · 7 colonists", 2000))
	c.tick(100000 + 14999)
	t.check(fc.activity_frames().size() == n0, "changes inside 15 s wait")
	c.tick(100000 + 15000)
	var acts := fc.activity_frames()
	t.check(acts.size() == n0 + 1, "one send at 15 s (%d)" % (acts.size() - n0))
	t.check(acts[acts.size() - 1][1].args.activity.details == "Day 1 · 7 colonists", "the newest text wins")

func test_discord_no_discord_is_a_quiet_noop(t) -> void:
	var calls := [0]
	var c = Ipc.Client.new("123", func(_hs): calls[0] += 1; return null)
	c.want(Presence.activity("In the menus", 1))
	for ms in range(0, 59999, 250):
		c.tick(ms)
	t.check(calls[0] == 1, "one connect attempt per minute, got %d" % calls[0])
	c.tick(60000)
	t.check(calls[0] == 2, "retried after 60 s")
	t.check(not c.is_ready() and c.conn == null, "still idle")
	# The real transport of this OS, aimed at a name nobody serves: null, no engine error (the runner counts them).
	var none = Ipc.default_connector("colony-test-none-%d-" % OS.get_process_id(), [t.tmp_dir.rstrip("/")])
	t.check(none.call(Ipc.handshake("123")) == null, "real connector finds no Discord")
	var lost := FakeConn.new()
	var c2 = _ready_client(lost)
	lost.alive = false
	c2.want(Presence.activity("Day 2 · 3 colonists", 5))
	c2.tick(20000)
	t.check(c2.state == Ipc.Client.IDLE and c2.next_try_ms == 80000, "a dead pipe drops quietly and retries in 60 s")

func test_discord_close_from_discord_backs_off(t) -> void:
	var fc := FakeConn.new()
	var c = Ipc.Client.new("bad", func(_hs): return fc)
	c.want(Presence.activity("In the menus", 1))
	c.tick(0)
	fc.inbox.append_array(Ipc.encode(Ipc.OP_CLOSE, {"code": 4000, "message": "Invalid Client ID"}))
	c.tick(5)
	t.check(c.state == Ipc.Client.IDLE and c.next_try_ms == 60005, "CLOSE (bad id) drops and waits a minute")
	t.check(c.last_error.contains("Invalid Client ID"), "reason kept: %s" % c.last_error)

func test_discord_ping_gets_pong(t) -> void:
	var fc := FakeConn.new()
	var c = _ready_client(fc)
	fc.inbox.append_array(Ipc.encode(Ipc.OP_PING, {"x": 1}))
	c.tick(3)
	var pongs := fc.frames().filter(func(f): return f[0] == Ipc.OP_PONG)
	t.check(pongs.size() == 1, "PING answered with PONG")

func test_discord_toggle_saved_and_clears(t) -> void:
	var s = Settings.new()
	s.path = t.tmp_dir + "settings.cfg"
	t.check(s.discord_on(), "default ON")
	s.set_discord_on(false)
	s.fps_cap = 60
	s.save_cfg()                          # the other settings' save must not lose it
	var s2 = Settings.new()
	s2.path = s.path
	s2.load_cfg()
	t.check(not s2.discord_on(), "OFF survives a restart and a save_cfg()")
	t.check(s2.fps_cap == 60, "settings.cfg untouched by the Discord key")
	# Opted out: the presence node wants nothing, and a connected client clears and hangs up.
	var p = Presence.new()
	var main := FakeMain.new()
	main.settings = s2
	t.check(p.desired(main) == null, "opted out = nothing to show")
	s2.set_discord_on(true)
	var d = p.desired(main)
	t.check(d is Dictionary and d.details == "In the menus", "opted in on the title: %s" % str(d))
	var fc := FakeConn.new()
	var c = _ready_client(fc)
	c.tick(2)
	c.want(null)
	c.tick(3)
	var acts := fc.activity_frames()
	t.check(acts.size() == 2 and not acts[1][1].args.has("activity"), "toggle off sends a clear")
	t.check(fc.closed and c.state == Ipc.Client.IDLE, "and hangs up")
	for ms in range(4, 200000, 1000):
		c.tick(ms)
	t.check(c.connects == 1, "no reconnects while off (%d)" % c.connects)
	main.free()
	p.free()

func test_discord_world_details_and_elapsed(t) -> void:
	var p = Presence.new()
	var main := FakeMain.new()
	main.playing = true
	main.sim = _FakeSim.new()
	main.sim.day = 12
	main.sim.colony.n = 34
	var d: Dictionary = p.desired(main)
	t.check(d.details == "Day 12 · 34 colonists", "real day + population: %s" % d.details)
	var start := int(d.timestamps.start)
	t.check(absi(start - int(Time.get_unix_time_from_system())) <= 2, "elapsed counts from the world load")
	main.sim.day = 13
	t.check(int(p.desired(main).timestamps.start) == start, "same world keeps its start time")
	t.check(not Presence.active_for_run(), "headless runs never touch Discord")
	main.free()
	p.free()

## Loopback through the real transport of this OS: the test plays Discord.
func test_discord_loopback_real_transport(t) -> void:
	var base := "colony-test-%d-ipc-" % OS.get_process_id()
	var server_in := func(): return PackedByteArray()
	var server_out := func(_b: PackedByteArray): pass
	var cleanup := func(): pass
	var dirs := []
	if OS.get_name() == "Windows":
		var srv := FileAccess.open("pipe://..\\%s0" % base, FileAccess.READ_WRITE)     # creates the server pipe
		t.check(srv != null, "test server pipe created")
		if srv == null:
			return
		server_in = func():
			var n := int(srv.get_length())
			return srv.get_buffer(n) if n > 0 else PackedByteArray()
		server_out = func(b: PackedByteArray): srv.store_buffer(b)
		cleanup = func(): srv.close()
	else:
		var dir := ProjectSettings.globalize_path(t.tmp_dir).rstrip("/")
		if (dir + "/" + base + "0").length() > 100:
			print("SKIP test_discord.gd loopback: socket path too long (%s)" % dir)
			return
		var srv := UDSServer.new()
		t.check(srv.listen(dir + "/" + base + "0") == OK, "test socket listening")
		var peer := [null]
		server_in = func():
			if peer[0] == null and srv.is_connection_available():
				peer[0] = srv.take_connection()
			if peer[0] == null:
				return PackedByteArray()
			peer[0].poll()
			var n: int = peer[0].get_available_bytes()
			return peer[0].get_data(n)[1] if n > 0 else PackedByteArray()
		server_out = func(b: PackedByteArray): peer[0].put_data(b)
		cleanup = func():
			if peer[0] != null:
				peer[0].disconnect_from_host()
			srv.stop()
		dirs = [dir]
	var c = Ipc.Client.new("1580014381390102581", Ipc.default_connector(base, dirs))
	c.want(Presence.activity("Day 3 · 8 colonists", 1765000000))
	var got := PackedByteArray()
	var frames := []
	var ready_sent := false
	var now := 0
	for i in 400:
		c.tick(now)
		got.append_array(server_in.call())
		var d := Ipc.decode(got)
		got = d.rest
		for f: Array in d.frames:
			frames.append(f)
			if f[0] == Ipc.OP_HANDSHAKE and not ready_sent:
				ready_sent = true
				server_out.call(_ready_frame())
		if frames.any(func(f): return f[0] == Ipc.OP_FRAME):
			break
		now += 20
		OS.delay_msec(5)
	t.check(frames.size() >= 1 and frames[0][0] == Ipc.OP_HANDSHAKE and frames[0][1].client_id == "1580014381390102581",
		"server got the handshake: %s" % str(frames.slice(0, 1)))
	t.check(c.is_ready(), "client reached READY over the real transport (state %d, %s)" % [c.state, c.last_error])
	var acts := frames.filter(func(f): return f[0] == Ipc.OP_FRAME)
	t.check(acts.size() == 1 and acts[0][1].args.activity.details == "Day 3 · 8 colonists", "server got SET_ACTIVITY: %s" % str(acts))
	c.conn.close()                        # hang up before the server end goes away (peeking a dead pipe logs an error)
	c.conn = null
	c.state = Ipc.Client.IDLE
	cleanup.call()

func scene_test_discord_options_row(t) -> void:
	var s = Settings.new()
	s.path = t.tmp_dir + "settings_opt.cfg"
	var panel = OptionsPanel.new()
	panel.settings = s
	t.root.add_child(panel)
	var row = panel.find_child("ShowOnDiscord", true, false)
	t.check(row is CheckButton, "Options has a Show on Discord switch")
	if row is CheckButton:
		t.check(row.button_pressed and row.text == "On", "default ON")
		var vrow: Node = panel.vsync_check.get_parent()
		t.check(row.get_parent().get_index() == vrow.get_index() + 1, "sits right under VSync")
		row.button_pressed = false
		t.check(row.text == "Off", "says Off")
		var s2 = Settings.new()
		s2.path = s.path
		t.check(not s2.discord_on(), "the switch saves at once")
	panel.queue_free()

## Minimal stand-ins for game/main.gd and the sim (presence reads only these fields).
class FakeMain:
	extends Node
	var playing := false
	var settings = null
	var sim = null
class _FakeSim:
	extends RefCounted
	var day := 1
	var colony := _FakeColony.new()
class _FakeColony:
	extends RefCounted
	var n := 0
	func population() -> int:
		return n
