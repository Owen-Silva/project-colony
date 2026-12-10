extends RefCounted
## Colony helper client: one JSON POST at a time to the helper proxy (contract: server/helper/API.md).
## Never blocks a frame: HTTPClient in non-blocking mode (name lookup, connect, TLS and body all step forward
## inside poll()), and the owner calls poll() once per frame while busy() (the panel does it from _process).
## Tests drive poll() in a loop against a local fake endpoint.
##
## Sends the per-install id (random, kept in user://helper_id.cfg) and, for /v1/ask, the question text plus the
## optional "world" text summary (ui/helper/world_snapshot.gd: only what the asking player can see, at most
## WORLD_MAX characters). Headers: Content-Type, Accept, User-Agent "ProjectColony-helper". No save file.

signal finished(result: Dictionary)

const DEFAULT_URL := "https://colony-helper.atlasstudio.software"
const ID_PATH := "user://helper_id.cfg"
## Whole request, from start() to the last body byte. Longer than the Worker's worst case: its Anthropic call
## is 25 s per attempt with one retry (server/helper/src/app.js), and an answer that lands after the game gave
## up still counts against the day's questions. test_helper_timeout_outlasts_the_worker checks the two agree.
const TIMEOUT_S := 60.0
const MAX_BODY := 64 * 1024      # a longer response is cut off and reported as bad_response
const QUESTION_MAX := 400        # API.md: 1-400 characters after trimming
const WORLD_MAX := 6000          # API.md: the optional world snapshot, at most 6000 characters

var base_url := DEFAULT_URL
var id_path := ID_PATH

var _http: HTTPClient = null
var _host := ""
var _port := 0
var _tls := false
var _path := ""
var _payload := ""
var _sent := false
var _code := 0
var _body := PackedByteArray()
var _body_len := -1               # the response's Content-Length (-1 = unknown or chunked)
var _t0 := 0.0
var _clock := 0.0                # seconds since start(), advanced by poll(delta)

## Result handed to `finished` (and returned by poll() on the step that ends a request):
##   {"path": String, "status": int (HTTP code, 0 = none), "ok": bool (2xx with "ok": true),
##    "error": "" | "offline" | "timeout" | "bad_response" | <the server's "error" code>, "data": Dictionary}

func busy() -> bool:
	return _http != null

## Starts POST <base_url><path> with `fields` + install_id as the JSON body. False if a request is already
## running or the base URL can't be parsed (then `finished` fires with "offline" on the next poll).
func start(path: String, fields: Dictionary = {}) -> bool:
	if busy():
		return false
	var body := fields.duplicate()
	body["install_id"] = install_id(id_path)
	_payload = JSON.stringify(body)
	_path = path
	_sent = false
	_code = 0
	_body = PackedByteArray()
	_body_len = -1
	_clock = 0.0
	_http = HTTPClient.new()
	_http.blocking_mode_enabled = false
	if not _parse_url(base_url):
		_fail_later = "offline"
		return true
	var err := _http.connect_to_host(_host, _port, TLSOptions.client() if _tls else null)
	if err != OK:
		_fail_later = "offline"
	return true

var _fail_later := ""

## One non-blocking step. Returns {} while running, else the result (also emitted as `finished`).
func poll(delta: float = 0.0) -> Dictionary:
	if _http == null:
		return {}
	_clock += delta
	if _fail_later != "":
		var why := _fail_later
		_fail_later = ""
		return _finish(why)
	if _clock > TIMEOUT_S:
		return _finish("timeout")
	_http.poll()
	var st := _http.get_status()
	match st:
		HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING:
			return {}
		HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR, \
				HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			if _body_complete():
				return _finish("")   # the server hung up after the whole body: that is a full answer
			return _finish("offline" if not _sent or _code == 0 else "bad_response")
		HTTPClient.STATUS_CONNECTED:
			if not _sent:
				# No "Connection: close": over TLS, a server that hangs up right after the body can drop the
				# body's last record before it is read (seen live: HTTP 200 with an empty body). cancel() and
				# _finish() close the socket themselves.
				var headers := PackedStringArray(["Content-Type: application/json", "Accept: application/json",
					"User-Agent: ProjectColony-helper"])
				if _http.request(HTTPClient.METHOD_POST, _path, headers, _payload) != OK:
					return _finish("offline")
				_sent = true
				return {}
			if _http.has_response():
				_code = _http.get_response_code()
				return _finish("")
			return {}
		HTTPClient.STATUS_BODY:
			_code = _http.get_response_code()
			_body_len = _http.get_response_body_length()
			# Read everything that has arrived (non-blocking reads), not one chunk per frame.
			while _http.get_status() == HTTPClient.STATUS_BODY:
				var chunk := _http.read_response_body_chunk()
				if chunk.is_empty():
					break
				_body.append_array(chunk)
				if _body.size() > MAX_BODY:
					return _finish("bad_response")
			if _body_complete():
				return _finish("")
			return {}
		HTTPClient.STATUS_DISCONNECTED:
			if _sent and _code != 0:
				return _finish("")
			return _finish("offline")
	return {}

func _body_complete() -> bool:
	return _sent and _code != 0 and _body_len >= 0 and _body.size() >= _body_len

## Stops any running request without a result (the panel closing never leaves a socket open).
func cancel() -> void:
	if _http != null:
		_http.close()
	_http = null
	_fail_later = ""

func _finish(why: String) -> Dictionary:
	var res := {"path": _path, "status": _code, "ok": false, "error": why, "data": {}}
	if why == "":
		var j := JSON.new()   # not JSON.parse_string: a bad body is a normal error here, not an engine error
		var parsed = j.data if _body.size() > 0 and j.parse(_body.get_string_from_utf8()) == OK else null
		if parsed is Dictionary:
			res.data = parsed
			res.ok = _code >= 200 and _code < 300 and bool(parsed.get("ok", false))
			if not res.ok:
				res.error = String(parsed.get("error", "bad_response"))
		else:
			res.error = "bad_response"
	if _http != null:
		_http.close()
	_http = null
	finished.emit(res)
	return res

func _parse_url(url: String) -> bool:
	var u := url.strip_edges()
	if u.begins_with("https://"):
		_tls = true
		u = u.substr(8)
	elif u.begins_with("http://"):
		_tls = false
		u = u.substr(7)
	else:
		return false
	var slash := u.find("/")
	var prefix := ""
	if slash >= 0:
		prefix = u.substr(slash).rstrip("/")
		u = u.substr(0, slash)
	_port = 443 if _tls else 80
	var colon := u.rfind(":")
	if colon > 0:
		_port = u.substr(colon + 1).to_int()
		u = u.substr(0, colon)
	_host = u
	_path = prefix + _path
	return _host != "" and _port > 0 and _port < 65536

# --- Install id ----------------------------------------------------------------------------------

## The random id for this game install (32 lowercase hex), made once and kept at `path`. It identifies
## nothing but this copy of the game: no name, no account, no hardware data.
static func install_id(path: String = ID_PATH) -> String:
	var cf := ConfigFile.new()
	if cf.load(path) == OK:
		var v := String(cf.get_value("helper", "install_id", ""))
		if valid_id(v):
			return v
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	cf.set_value("helper", "install_id", id)
	cf.save(path)
	return id

static func valid_id(v: String) -> bool:
	if v.length() != 32:
		return false
	for c in v:
		if not "0123456789abcdef".contains(c):
			return false
	return true

## The question as it will be sent: trimmed and cut to QUESTION_MAX characters ("" = nothing to send).
static func clean_question(q: String) -> String:
	return q.strip_edges().substr(0, QUESTION_MAX).strip_edges()
