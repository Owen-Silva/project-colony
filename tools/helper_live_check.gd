extends SceneTree
## Manual release check (never run by the suite): sends ONE real question through ui/helper/helper_client.gd to the
## live helper (DEFAULT_URL) and prints the HTTP status, `kind`, the first 80 characters of the answer and `remaining`.
## Uses a fixed throwaway install id, never a player's. Each run is one real Anthropic call (about $0.002).
##   godot --headless --path . -s tools/helper_live_check.gd [--helper-url=<base>]
## Exits 0 on a 200 answer, 1 otherwise.

const HelperClient = preload("res://ui/helper/helper_client.gd")
const THROWAWAY_ID := "0123456789abcdef0123456789abcdef"
const QUESTION := "How does farming work?"

var _client
var _wall := 0.0

func _initialize() -> void:
	var id_path := "user://helper_live_check_id.cfg"
	var cf := ConfigFile.new()
	cf.set_value("helper", "install_id", THROWAWAY_ID)
	cf.save(id_path)
	_client = HelperClient.new()
	_client.id_path = id_path
	for a in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if a.begins_with("--helper-url="):
			_client.base_url = a.substr(13)
	print("live check: POST %s/v1/ask install_id=%s question=\"%s\"" % [_client.base_url, THROWAWAY_ID, QUESTION])
	_client.start("/v1/ask", {"question": HelperClient.clean_question(QUESTION)})

func _process(delta: float) -> bool:
	_wall += delta
	var r: Dictionary = _client.poll(delta)
	if r.is_empty():
		return false
	var d: Dictionary = r.get("data", {})
	var answer := String(d.get("answer", ""))
	print("status: %d" % int(r.get("status", 0)))
	print("ok: %s  error: \"%s\"" % [str(r.get("ok", false)), String(r.get("error", ""))])
	print("kind: %s" % String(d.get("kind", "")))
	print("answer[0:80]: %s" % answer.substr(0, 80).replace("\n", " "))
	print("remaining: %s  limit: %s" % [str(d.get("remaining", "")), str(d.get("limit", ""))])
	print("seconds: %.1f" % _wall)
	if not r.get("ok", false):
		var raw: PackedByteArray = _client._body
		print("debug: body bytes %d (content-length %d): %s" % [raw.size(), _client._body_len,
			raw.get_string_from_utf8().substr(0, 200).replace("\n", " ")])
	quit(0 if r.get("ok", false) else 1)
	return true
