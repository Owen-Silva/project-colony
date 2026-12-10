extends RefCounted
## MP-NET: the host's private record of one multiplayer world, user://worlds/<id>/mp.json (never in world.json, never
## sent to anyone): the invite code, which player key owns which colony (sha256(key) -> pid), and the banned keys.
## {"code": "ABCD-EFGH", "players": {"<sha256 hex>": pid}, "banned": ["<sha256 hex>"], "created": unix seconds,
##  "settings": {"pvp": true}}
## "settings" = the host's lobby settings (SETTINGS_DEFAULT; optional: a missing key or file = the default). They reach
## the sim only as WORLD commands the host grants (net/session.gd, MP_CONTRACT "Lobby settings").
## Only the host reads or writes it. path "" = kept in memory only (tests, tools).
## The first time a world is hosted after MP-NET, the old name locks (user://mp/players_<world>.json,
## {"<sha256 hex>": {"name": String}}) are moved in: a lock whose name matches a colony's player name keeps that colony.

var path := ""
var code := ""
var players := {}          # key hash -> pid
var banned: Array = []     # key hashes
var created := 0
var settings := defaults()  # lobby settings (host only): key -> value, only SETTINGS_DEFAULT keys, each of its type

## Lobby settings and their defaults. "difficulty" joins here later (wave 2); only "pvp" is wired.
const SETTINGS_DEFAULT := {"pvp": true}

static func defaults() -> Dictionary:
	return SETTINGS_DEFAULT.duplicate(true)

static func path_for(world_id: String) -> String:
	return "user://worlds/%s/mp.json" % world_id

static func legacy_path_for(world_id: String) -> String:
	return "user://mp/players_%s.json" % world_id

## The world id from an old-style players path ("user://mp/players_<id>.json"), or "".
static func world_id_from_legacy(p: String) -> String:
	var f := p.get_file()
	if f.begins_with("players_") and f.ends_with(".json"):
		return f.substr(8, f.length() - 13)
	return ""

static func key_hash(key: String) -> String:
	return key.sha256_text()

## Load (or start) the record at p_path. `legacy`: an old name-lock file to move in once; `names`: pid -> player name
## of the world's colonies (for the move). Returns true when the record was created now (first host).
func open(p_path: String, legacy := "", names: Array = []) -> bool:
	path = p_path
	players = {}
	banned = []
	code = ""
	settings = defaults()
	if path != "" and FileAccess.file_exists(path):
		var d = JSON.parse_string(FileAccess.get_file_as_string(path))
		if typeof(d) == TYPE_DICTIONARY:
			code = String(d.get("code", ""))
			var pl = d.get("players", {})
			if typeof(pl) == TYPE_DICTIONARY:
				for k in pl:
					players[String(k)] = int(pl[k])
			var bn = d.get("banned", [])
			if typeof(bn) == TYPE_ARRAY:
				for k in bn:
					banned.append(String(k))
			created = int(d.get("created", 0))
			_load_settings(d.get("settings", {}))
			return false
	created = int(Time.get_unix_time_from_system())
	if legacy != "" and FileAccess.file_exists(legacy):
		var old = JSON.parse_string(FileAccess.get_file_as_string(legacy))
		if typeof(old) == TYPE_DICTIONARY:
			for k in old:
				var e = old[k]
				var n := String(e.get("name", "")) if typeof(e) == TYPE_DICTIONARY else String(e)
				for pid in names.size():
					if n != "" and String(names[pid]).to_lower() == n.to_lower() and pid_key(pid) == "":
						players[String(k)] = pid
						break
	return true

func save() -> void:
	if path == "":
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"code": code, "players": players, "banned": banned, "created": created,
			"settings": settings}, "\t"))

## Known keys only, each kept as its default's type (bool / int); anything else in the file is ignored.
func _load_settings(st) -> void:
	if typeof(st) != TYPE_DICTIONARY:
		return
	var keys := SETTINGS_DEFAULT.keys()
	keys.sort()
	for k in keys:
		if not st.has(k):
			continue
		var v = st[k]
		match typeof(SETTINGS_DEFAULT[k]):
			TYPE_BOOL:
				if typeof(v) == TYPE_BOOL or typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
					settings[k] = bool(v)
			TYPE_INT:
				if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
					settings[k] = int(v)

## A lobby setting's value (its default when unset; null for an unknown key).
func setting(k: String):
	return settings.get(k, SETTINGS_DEFAULT.get(k))

## Set a known lobby setting and save. Returns true when the value changed (false: unknown key or the same value).
func set_setting(k: String, v) -> bool:
	if not SETTINGS_DEFAULT.has(k) or typeof(v) != typeof(SETTINGS_DEFAULT[k]):
		return false
	if settings.has(k) and settings[k] == v:
		return false
	settings[k] = v
	save()
	return true

## The colony this key owns, or -1.
func pid_of(kh: String) -> int:
	return int(players.get(kh, -1))

## The key hash owning this colony, or "".
func pid_key(pid: int) -> String:
	for k in players:
		if int(players[k]) == pid:
			return String(k)
	return ""

## Tie a key to a colony (any older key of that colony lets go: one key per colony).
func lock(kh: String, pid: int) -> void:
	for k in players.keys():
		if int(players[k]) == pid and k != kh:
			players.erase(k)
	players[kh] = pid
	save()

func forget(kh: String) -> void:
	if players.erase(kh):
		save()

func ban(kh: String) -> void:
	if kh != "" and not banned.has(kh):
		banned.append(kh)
		save()

func is_banned(kh: String) -> bool:
	return banned.has(kh)

func set_code(c: String) -> void:
	code = c
	save()
