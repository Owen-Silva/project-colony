extends RefCounted
## Lane helper: the "?" helper panel (ui/helper/) against a fake endpoint (a local TCPServer speaking just enough
## HTTP/1.1). Contract: server/helper/API.md. The client is stepped in a loop here (scene tests run in one frame);
## in the game the panel steps it once per frame from _process.

const HelperClient = preload("res://ui/helper/helper_client.gd")
const HelperPanel = preload("res://ui/helper/helper_panel.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")

## Minimal HTTP server: answers every request with the reply queued for its path (or `fallback`), after
## `delay_ms`; `silent` = accept and never answer. Records each request (path, headers, parsed JSON body).
class FakeServer:
	var server := TCPServer.new()
	var port := 0
	var peers: Array = []
	var replies := {}            # path -> [status, body String]
	var delay_ms := 0
	var silent := false
	var hangup := false         # close the socket right after the reply
	var cut := 0                 # send this many bytes fewer than Content-Length says
	var requests: Array = []

	func start() -> bool:
		if server.listen(0, "127.0.0.1") != OK:
			return false
		port = server.get_local_port()
		return port > 0

	func stop() -> void:
		for p in peers:
			(p.s as StreamPeerTCP).disconnect_from_host()
		peers.clear()
		server.stop()

	func url() -> String:
		return "http://127.0.0.1:%d" % port

	func step() -> void:
		while server.is_connection_available():
			peers.append({"s": server.take_connection(), "buf": PackedByteArray(), "done": false, "t": 0})
		for p in peers:
			var s: StreamPeerTCP = p.s
			s.poll()
			if p.done:
				continue
			var n := s.get_available_bytes()
			if n > 0:
				var got: Array = s.get_partial_data(n)
				p.buf.append_array(got[1])
			var raw: PackedByteArray = p.buf
			var txt := raw.get_string_from_ascii()
			var he := txt.find("\r\n\r\n")
			if he < 0:
				continue
			var head := txt.substr(0, he).split("\r\n")
			var clen := 0
			for h in head:
				if h.to_lower().begins_with("content-length:"):
					clen = h.substr(15).strip_edges().to_int()
			if raw.size() < he + 4 + clen:
				continue
			if p.t == 0:
				p.t = Time.get_ticks_msec()
				var path := head[0].split(" ")[1]
				var body := raw.slice(he + 4, he + 4 + clen).get_string_from_utf8()
				requests.append({"line": head[0], "path": path, "headers": head, "body": JSON.parse_string(body)})
			if silent or Time.get_ticks_msec() - int(p.t) < delay_ms:
				continue
			var req: Dictionary = requests[requests.size() - 1]
			var rep: Array = replies.get(req.path, [404, "{\"ok\":false,\"error\":\"not_found\"}"])
			var bytes := String(rep[1]).to_utf8_buffer()
			var hdr := "HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" \
				% [int(rep[0]), bytes.size()]
			s.put_data(hdr.to_ascii_buffer() + bytes.slice(0, bytes.size() - cut))
			p.done = true
			if hangup:
				s.disconnect_from_host()

## Steps `client` (and the server) until a result comes back. Records the slowest single poll() in "worst_us".
func _run(client, srv: FakeServer, max_ms := 4000, delta := 0.016) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var worst := 0
	while Time.get_ticks_msec() - t0 < max_ms:
		var a := Time.get_ticks_usec()
		var r: Dictionary = client.poll(delta)
		worst = maxi(worst, Time.get_ticks_usec() - a)
		if not r.is_empty():
			r["worst_us"] = worst
			return r
		if srv != null:
			srv.step()
		OS.delay_msec(1)
	return {"error": "test_timeout", "worst_us": worst}

## Steps a panel the way the game does (its _process) until it has nothing in flight.
func _drive(p, srv: FakeServer, max_ms := 4000) -> int:
	var t0 := Time.get_ticks_msec()
	var worst := 0
	while Time.get_ticks_msec() - t0 < max_ms:
		var a := Time.get_ticks_usec()
		p._process(0.016)
		worst = maxi(worst, Time.get_ticks_usec() - a)
		if not p.client.busy() and p._queue.is_empty():
			return worst
		if srv != null:
			srv.step()
		OS.delay_msec(1)
	return -1

func _client(t, srv: FakeServer) -> RefCounted:
	var c = HelperClient.new()
	c.base_url = srv.url() if srv != null else "http://127.0.0.1:9"
	c.id_path = t.tmp_dir + "helper_id.cfg"
	return c

func _now() -> int:
	return int(Time.get_unix_time_from_system())

# --- Pure tests -----------------------------------------------------------------------------------

func test_helper_install_id_random_stable_and_repaired(t) -> void:
	var path: String = t.tmp_dir + "helper_id_a.cfg"
	var a := HelperClient.install_id(path)
	var b := HelperClient.install_id(path)
	t.check(HelperClient.valid_id(a), "id is not 32 lowercase hex: %s" % a)
	t.check(a == b, "id changed between calls: %s / %s" % [a, b])
	var other := HelperClient.install_id(t.tmp_dir + "helper_id_b.cfg")
	t.check(other != a, "two installs got the same id")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("[helper]\ninstall_id=\"not-an-id\"\n")
	f.close()
	var c := HelperClient.install_id(path)
	t.check(HelperClient.valid_id(c) and c != a, "a broken id file was not replaced with a fresh id")
	t.check(not HelperClient.valid_id("ABCDEF0123456789ABCDEF0123456789"), "upper-case hex accepted")

func test_helper_question_cleaning_and_ascii_fold(t) -> void:
	t.check(HelperClient.clean_question("   why?  ") == "why?", "question not trimmed")
	t.check(HelperClient.clean_question("x".repeat(450)).length() == 400, "question not cut to 400")
	t.check(HelperClient.clean_question("   ") == "", "blank question not empty")
	var folded := HelperPanel.ascii_fold("A ‘log’ — 2 planks × 3 → 6… 世\u0007")
	t.check(folded == "A 'log' - 2 planks x 3 -> 6... ?", "ascii fold: [%s]" % folded)

func test_helper_status_and_ask_send_only_id_and_question(t) -> void:
	var srv := FakeServer.new()
	t.check(srv.start(), "fake server did not start")
	srv.replies["/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 150, "limit": 150, "resets_at": _now() + 3600, "request_pending": false, "paused": false})]
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "answer": "Two planks per log.", "remaining": 149, "limit": 150, "resets_at": _now() + 3600})]
	var c = _client(t, srv)
	t.check(c.start("/v1/status", {}), "status did not start")
	t.check(not c.start("/v1/ask", {}), "a second request started while one is running")
	var r := _run(c, srv)
	t.check(bool(r.get("ok", false)) and int(r.data.get("remaining", -1)) == 150, "status: %s" % r)
	c.start("/v1/ask", {"question": "How does the sawmill work?"})
	r = _run(c, srv)
	t.check(bool(r.get("ok", false)) and String(r.data.get("answer", "")) == "Two planks per log.", "ask: %s" % r)
	t.check(srv.requests.size() == 2, "server saw %d requests" % srv.requests.size())
	var id := HelperClient.install_id(c.id_path)
	var st: Dictionary = srv.requests[0]
	var ask: Dictionary = srv.requests[1]
	t.check(st.line.begins_with("POST /v1/status ") and ask.line.begins_with("POST /v1/ask "), "request lines: %s / %s" % [st.line, ask.line])
	t.check(st.body is Dictionary and st.body.keys() == ["install_id"] and st.body.install_id == id, "status body: %s" % [st.body])
	var keys: Array = ask.body.keys()
	keys.sort()
	t.check(keys == ["install_id", "question"], "ask body carries more than the id and the question: %s" % [keys])
	t.check(ask.body.install_id == id and ask.body.question == "How does the sawmill work?", "ask body: %s" % [ask.body])
	for h: String in ask.headers:
		t.check(not h.to_lower().begins_with("cookie") and not h.to_lower().begins_with("authorization"), "unexpected header: %s" % h)
		# "Connection: close" made the live (TLS) server hang up after the body, and the body was lost.
		t.check(h.to_lower().replace(" ", "") != "connection:close", "client asks the server to close: %s" % h)
	srv.stop()

func test_helper_error_codes_reach_the_caller(t) -> void:
	var srv := FakeServer.new()
	t.check(srv.start(), "fake server did not start")
	var c = _client(t, srv)
	var cases := [
		[429, {"ok": false, "error": "limit", "remaining": 0, "limit": 150, "resets_at": _now() + 60, "request_pending": false}, "limit"],
		[429, {"ok": false, "error": "burst", "retry_after": 2}, "burst"],
		[503, {"ok": false, "error": "paused", "resets_at": _now() + 60}, "paused"],
		[503, {"ok": false, "error": "unavailable"}, "unavailable"],
		[502, {"ok": false, "error": "upstream"}, "upstream"],
		[400, {"ok": false, "error": "bad_request", "message": "Question too long."}, "bad_request"],
	]
	for cs in cases:
		srv.replies["/v1/ask"] = [cs[0], JSON.stringify(cs[1])]
		c.start("/v1/ask", {"question": "q"})
		var r := _run(c, srv)
		t.check(not r.ok and r.error == cs[2] and int(r.status) == int(cs[0]), "%s: got %s" % [cs[2], r])
	srv.replies["/v1/ask"] = [200, "<html>not json</html>"]
	c.start("/v1/ask", {"question": "q"})
	var bad := _run(c, srv)
	t.check(not bad.ok and bad.error == "bad_response", "non-JSON body: %s" % bad)
	srv.stop()

## "Network calls must never block a frame": with the server answering 300 ms late, no single step takes long.
func test_helper_poll_never_blocks(t) -> void:
	var srv := FakeServer.new()
	t.check(srv.start(), "fake server did not start")
	srv.delay_ms = 300
	srv.replies["/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 3, "limit": 150, "resets_at": _now() + 60})]
	var c = _client(t, srv)
	var t0 := Time.get_ticks_msec()
	c.start("/v1/status", {})
	var r := _run(c, srv)
	var took := Time.get_ticks_msec() - t0
	t.check(r.get("ok", false), "delayed status failed: %s" % r)
	t.check(took >= 290, "the 300 ms delay was not observed (%d ms): the test proves nothing" % took)
	t.check(int(r.worst_us) < 20000, "a single poll() took %d us (blocking)" % int(r.worst_us))
	srv.stop()

func test_helper_offline_and_timeout(t) -> void:
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var dead_port := probe.get_local_port()
	probe.stop()   # nothing listens there now
	var c = _client(t, null)
	c.base_url = "http://127.0.0.1:%d" % dead_port
	c.start("/v1/status", {})
	var r := _run(c, null)
	t.check(not r.ok and r.error == "offline", "closed port: %s" % r)
	t.check(int(r.worst_us) < 20000, "offline poll blocked for %d us" % int(r.worst_us))
	c.base_url = "not a url"
	c.start("/v1/status", {})
	r = _run(c, null)
	t.check(r.error == "offline", "bad base url: %s" % r)
	var srv := FakeServer.new()
	srv.start()
	srv.silent = true
	c.base_url = srv.url()
	c.start("/v1/ask", {"question": "q"})
	r = _run(c, srv, 4000, 1.0)   # 1 s of game time per step: the TIMEOUT_S budget runs out fast
	t.check(not r.ok and r.error == "timeout", "silent server: %s" % r)
	t.check(not c.busy(), "client still busy after a timeout")
	srv.stop()

## A server that hangs up the moment the reply is sent still gives a full answer; a body cut short does not.
func test_helper_server_hangs_up_after_reply(t) -> void:
	var srv := FakeServer.new()
	srv.start()
	srv.hangup = true
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "answer": "Farms grow grain.", "remaining": 3, "limit": 150, "resets_at": 0})]
	var c = _client(t, srv)
	c.start("/v1/ask", {"question": "q"})
	var r := _run(c, srv)
	t.check(r.get("ok", false) and String(r.data.get("answer", "")) == "Farms grow grain.", "hang-up after reply: %s" % r)
	srv.stop()
	srv = FakeServer.new()
	srv.start()
	srv.hangup = true
	srv.cut = 5
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "answer": "Farms grow grain.", "remaining": 3, "limit": 150, "resets_at": 0})]
	c = _client(t, srv)
	c.start("/v1/ask", {"question": "q"})
	r = _run(c, srv)
	t.check(not r.get("ok", false) and r.error == "bad_response", "cut body: %s" % r)
	srv.stop()

## Contract: the game waits longer than the Worker can take (Anthropic timeout x attempts), or a slow answer is
## counted against the player's day while the panel says it took too long.
func test_helper_timeout_outlasts_the_worker(t) -> void:
	var src := FileAccess.get_file_as_string("res://server/helper/src/app.js")
	var re := RegEx.new()
	re.compile("maxRetries:\\s*(\\d+)")
	var m_retries := re.search(src)
	re.compile("timeout:\\s*([\\d_]+)")
	var m_timeout := re.search(src)
	t.check(m_retries != null and m_timeout != null, "app.js: maxRetries / timeout not found")
	if m_retries == null or m_timeout == null:
		return
	var attempts := m_retries.get_string(1).to_int() + 1
	var per_try_s := m_timeout.get_string(1).replace("_", "").to_int() / 1000.0
	var worker_s := attempts * per_try_s + 5.0   # + retry backoff, D1 reads and writes
	t.check(HelperClient.TIMEOUT_S >= worker_s, "client gives up at %.0f s, the Worker can take %.0f s" \
		% [HelperClient.TIMEOUT_S, worker_s])

func test_helper_base_url_with_path_prefix(t) -> void:
	var srv := FakeServer.new()
	srv.start()
	srv.replies["/proxy/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 1, "limit": 150, "resets_at": 0})]
	var c = _client(t, srv)
	c.base_url = srv.url() + "/proxy/"
	c.start("/v1/status", {})
	var r := _run(c, srv)
	t.check(r.get("ok", false) and srv.requests[0].path == "/proxy/v1/status", "prefix: %s / %s" % [r, srv.requests])
	srv.stop()

## Export + discoverability: the Worker folder never ships in the game, and F4 is on the controls card.
func test_helper_server_excluded_and_key_documented(t) -> void:
	t.check(FileAccess.file_exists("res://server/.gdignore"), "server/.gdignore missing (Godot would import node_modules)")
	var cfg := FileAccess.get_file_as_string("res://export_presets.cfg")
	var n := 0
	for line in cfg.split("\n"):
		if line.begins_with("exclude_filter="):
			t.check(line.contains("server/*"), "a preset does not exclude server/*: %s" % line)
			n += 1
	t.check(n >= 2, "expected 2 export presets, found %d exclude lines" % n)
	t.check(SurvivalHud.HELP_TEXT.contains("F4 ask the helper"), "F4 is not on the controls card")
	t.check(SurvivalHud.HELP_TEXT.contains("U cut-away view (in Command mode)") and SurvivalHud.help_text(true).contains("U cut-away"), "U cut-away is not on the controls card")
	t.check(HelperPanel.KEY == KEY_F4, "panel key is not F4")

# --- Scene tests ----------------------------------------------------------------------------------

func _panel(t, srv: FakeServer) -> CanvasLayer:
	var holder := Node.new()
	t.root.add_child(holder)
	var p := HelperPanel.attach(holder)
	p.main = null   # standalone: no game behind it
	p.client.base_url = srv.url()
	p.client.id_path = t.tmp_dir + "helper_panel_id.cfg"
	return p

func scene_test_helper_panel_ask_limit_request_more(t) -> void:
	var srv := FakeServer.new()
	t.check(srv.start(), "fake server did not start")
	var reset := _now() + 2 * 3600 + 600
	srv.replies["/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 150, "limit": 150, "resets_at": reset, "request_pending": false, "paused": false})]
	var p = _panel(t, srv)
	t.check(not p.is_open() and not p.root.visible, "panel open before open()")
	p.open()
	t.check(p.is_open() and p.root.visible, "open() did not show it")
	t.check(_drive(p, srv) >= 0, "status never came back")
	t.check(p.status_label.text.begins_with("150 of 150 questions left today (resets in 2h"), "status: %s" % p.status_label.text)
	# The privacy text, word for word, and the three claims the brief requires.
	var priv: String = p.privacy_label.text
	t.check(priv == HelperPanel.PRIVACY_TEXT, "privacy label differs from PRIVACY_TEXT")
	for claim in ["Owen's server", "Anthropic", "only what you can see", "never what letters say", "never stores the summary", "never the answers", "after 30 days", "review"]:
		t.check(priv.contains(claim), "privacy text lacks \"%s\"" % claim)
	# Ask: the answer lands in the log (typography folded for the pixel font), the count drops.
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "answer": "A sawmill saws 1 log into 2 planks — every 6 s per worker.", "remaining": 149, "limit": 150, "resets_at": reset})]
	p.ask("   How does the sawmill work?   ")
	t.check(p.ask_button.disabled and p.status_label.text == "Thinking...", "no busy state while asking: %s" % p.status_label.text)
	t.check(_drive(p, srv) >= 0, "ask never came back")
	var texts: Array = p.log_box.get_children().map(func(l): return l.text)
	t.check(texts.has("You: How does the sawmill work?"), "question not in the log: %s" % [texts])
	t.check(texts.has("Helper: A sawmill saws 1 log into 2 planks - every 6 s per worker."), "answer not in the log: %s" % [texts])
	t.check(p.status_label.text.begins_with("149 of 150"), "count did not drop: %s" % p.status_label.text)
	t.check(not p.ask_button.disabled and p.edit.text == "", "ask button / text box not reset")
	var ask: Dictionary = srv.requests[srv.requests.size() - 1]
	t.check(ask.body.question == "How does the sawmill work?" and ask.body.size() == 2, "sent: %s" % [ask.body])
	# A strategy question: the proxy's fixed line is shown as it comes.
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "strategy", "answer": "I only explain how the game works.", "remaining": 148, "limit": 150, "resets_at": reset})]
	p.ask("Where should I put my army?")
	_drive(p, srv)
	t.check(p.log_box.get_child(p.log_box.get_child_count() - 1).text == "Helper: I only explain how the game works.", "strategy line not shown")
	# Burst and paused.
	srv.replies["/v1/ask"] = [429, JSON.stringify({"ok": false, "error": "burst", "retry_after": 3})]
	p.ask("again")
	_drive(p, srv)
	t.check(p.log_box.get_child(p.log_box.get_child_count() - 1).text.begins_with("Helper: One question every 3 seconds"), "burst message missing")
	# The limit: the message, the status line and the Request more button.
	srv.replies["/v1/ask"] = [429, JSON.stringify({"ok": false, "error": "limit", "remaining": 0, "limit": 150, "resets_at": reset, "request_pending": false})]
	p.ask("one more")
	_drive(p, srv)
	t.check(p.log_box.get_child(p.log_box.get_child_count() - 1).text.contains("used today's 150 questions"), "limit message missing")
	t.check(p.status_label.text.begins_with("No questions left today"), "status at limit: %s" % p.status_label.text)
	t.check(p.request_button.visible, "Request more not offered at the limit")
	srv.replies["/v1/request-more"] = [200, JSON.stringify({"ok": true, "request_pending": true, "already": false})]
	p.request_button.pressed.emit()
	t.check(_drive(p, srv) >= 0, "request-more never came back")
	var rq: Dictionary = srv.requests[srv.requests.size() - 1]
	t.check(rq.path == "/v1/request-more" and rq.body.keys() == ["install_id"], "request-more sent: %s %s" % [rq.path, rq.body])
	t.check(not p.request_button.visible and p.status_label.text.contains("Request sent"), "after request: %s" % p.status_label.text)
	srv.replies["/v1/ask"] = [503, JSON.stringify({"ok": false, "error": "paused", "resets_at": reset})]
	p.ask("still there?")
	_drive(p, srv)
	t.check(p.status_label.text.contains("resting"), "paused status: %s" % p.status_label.text)
	t.check(p.log_box.get_child(p.log_box.get_child_count() - 1).text.contains("daily reset (00:00 UTC)"), "budget pause message missing")
	# Switched off by hand (or no key): its own wording, no reset time, no Request more; a budget pause after it
	# goes back to the daily-reset wording.
	srv.replies["/v1/ask"] = [503, JSON.stringify({"ok": false, "error": "unavailable"})]
	p.ask("are you off?")
	_drive(p, srv)
	var off_msg: String = p.log_box.get_child(p.log_box.get_child_count() - 1).text
	t.check(off_msg == "Helper: " + HelperPanel.MSG.unavailable and off_msg.contains("paused for now"), "unavailable message: %s" % off_msg)
	t.check(not off_msg.contains("reset") and not off_msg.contains("UTC"), "unavailable message names a reset: %s" % off_msg)
	t.check(p.status_label.text == "The helper is paused for now. Try again later.", "unavailable status: %s" % p.status_label.text)
	t.check(not p.request_button.visible, "Request more offered while switched off")
	# The status poll: unavailable -> paused-for-now; a status without the field (older Worker) -> daily-reset wording.
	p._on_result({"path": "/v1/status", "ok": true, "error": "", "data": {"ok": true, "remaining": 0, "limit": 150, "resets_at": reset, "request_pending": false, "paused": true, "unavailable": true}})
	t.check(p.status_label.text == "The helper is paused for now. Try again later." and not p.request_button.visible, "status unavailable: %s" % p.status_label.text)
	p._on_result({"path": "/v1/status", "ok": true, "error": "", "data": {"ok": true, "remaining": 0, "limit": 150, "resets_at": reset, "request_pending": false, "paused": true}})
	t.check(p.status_label.text == "The helper is resting until the daily reset.", "status paused (no unavailable field): %s" % p.status_label.text)
	srv.replies["/v1/ask"] = [503, JSON.stringify({"ok": false, "error": "paused", "resets_at": reset})]
	p.ask("and now?")
	_drive(p, srv)
	t.check(p.status_label.text == "The helper is resting until the daily reset.", "budget pause after off: %s" % p.status_label.text)
	# Offline: a dead address shows the offline line and frees the button.
	var probe := TCPServer.new()
	probe.listen(0, "127.0.0.1")
	var dead := probe.get_local_port()
	probe.stop()
	p.client.base_url = "http://127.0.0.1:%d" % dead
	p.ask("hello?")
	t.check(_drive(p, null) >= 0, "offline ask never finished")
	t.check(p.log_box.get_child(p.log_box.get_child_count() - 1).text.begins_with("Helper: Can't reach the helper"), "offline message missing")
	t.check(not p.ask_button.disabled, "ask button stuck after going offline")
	p.close()
	t.check(not p.is_open() and not p.root.visible, "close() did not hide it")
	srv.stop()
	p.get_parent().queue_free()

## Wired into the real game: F4 opens it over the world, it counts as modal (no hero movement while typing), keys
## stop at the panel (3 does not open the map underneath), Esc closes it before the pause menu, and it never opens
## over the console. Events go through the real viewport (push_input), so the input order is the game's.
func scene_test_helper_in_main_f4_modal_esc(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "helper_saves/"
	m.worlds_dir = t.tmp_dir + "helper_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	var p = m.helper
	t.check(p != null and p.get_parent() == m, "main has no helper panel")
	if p == null:
		m.queue_free()
		return
	p.client.base_url = "http://127.0.0.1:9"   # never the real host from a test
	p.client.id_path = t.tmp_dir + "helper_main_id.cfg"
	t.check(not p.is_open() and not m._modal(), "helper open at start")
	_push(t, KEY_F4)
	t.check(p.is_open() and m._modal(), "F4 did not open the helper (or it is not modal)")
	_push(t, KEY_3)
	t.check(not m.map_view.visible, "3 opened the map under the helper")
	_push(t, KEY_ESCAPE)
	t.check(not p.is_open() and not m.hud.menu_open(), "Esc did not close the helper first (pause menu %s)" % m.hud.menu_open())
	_push(t, KEY_F4)
	_push(t, KEY_F4)
	t.check(not p.is_open(), "F4 again did not close it")
	m.open_console("")
	_push(t, KEY_F4)
	t.check(not p.is_open(), "F4 opened the helper over the console")
	m.console.close()
	p.client.cancel()
	m.queue_free()

func _push(t, k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		t.root.push_input(e)

## A stand-in for game/main.gd: just the fields world_snapshot.gd reads (no camera: no on-screen view part).
class FakeMain:
	extends Node
	var sim
	var me := 0
	var net = null
	var selected_id := 0

## Lane helper-world: with a game behind the panel an ask sends exactly install_id + question + world, and the
## world is at most HelperClient.WORLD_MAX; with none (title screen) no world key (the test above: body.size() 2).
func scene_test_helper_panel_ask_sends_world(t) -> void:
	var srv := FakeServer.new()
	t.check(srv.start(), "fake server did not start")
	var reset := _now() + 3600
	srv.replies["/v1/status"] = [200, JSON.stringify({"ok": true, "remaining": 150, "limit": 150, "resets_at": reset, "request_pending": false, "paused": false})]
	srv.replies["/v1/ask"] = [200, JSON.stringify({"ok": true, "kind": "answer", "answer": "ok", "remaining": 149, "limit": 150, "resets_at": reset})]
	var p = _panel(t, srv)
	var fm := FakeMain.new()
	fm.sim = load("res://sim/sim.gd").new()
	fm.sim.new_game(4242)
	t.root.add_child(fm)
	p.main = fm
	p.open()
	t.check(_drive(p, srv) >= 0, "status never came back")
	p.ask("why is nobody working?")
	t.check(_drive(p, srv) >= 0, "ask never came back")
	var ask: Dictionary = srv.requests[srv.requests.size() - 1]
	var keys: Array = ask.body.keys()
	keys.sort()
	t.check(keys == ["install_id", "question", "world"], "ask with a game sends: %s" % [keys])
	var w := String(ask.body.get("world", ""))
	t.check(w.length() > 0 and w.length() <= HelperClient.WORLD_MAX, "world length %d" % w.length())
	t.check(w.contains("== Game") and w.contains("== My colony =="), "world lacks its sections: %s" % w.substr(0, 300))
	# lane v021-ownerflags: the HUD line stays one line (the top bar's status text has a newline in it).
	var hud_at := w.find("HUD: ")
	t.check(hud_at >= 0 and w.substr(hud_at).get_slice("\n", 0).contains("Storage"), "the snapshot's HUD line broke in two: %s" % w.substr(maxi(0, hud_at), 160))
	# No game: no world key.
	p.main = null
	p.ask("and now?")
	t.check(_drive(p, srv) >= 0, "second ask never came back")
	ask = srv.requests[srv.requests.size() - 1]
	t.check(ask.body.size() == 2 and not ask.body.has("world"), "ask without a game sent: %s" % [ask.body.keys()])
	fm.queue_free()
	srv.stop()
