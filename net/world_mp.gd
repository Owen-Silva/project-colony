extends RefCounted
## MP-NET: the host's private record of one multiplayer world, user://worlds/<id>/mp.json (never in world.json, never
## sent to anyone): the invite code, which player key owns which colony (sha256(key) -> pid), and the banned keys.
## {"code": "ABCD-EFGH", "players": {"<sha256 hex>": pid}, "banned": ["<sha256 hex>"], "created": unix seconds,
##  "claims": {"<pid>": {"code": "ABCD-EFGH", "expires": unix seconds}}, "moved": ["<sha256 hex>"]}
## Claims (move a colony to a new PC): the host makes a one-time claim code for one colony; a hello carrying it binds
## that colony to the new key and the old key lets go. One per colony (a new one replaces it), CLAIM_TTL real seconds,
## gone on first use or cancel. Pending claims are kept in mp.json across host sessions (an mp.json without "claims"
## = none). Host-only data: never in world.json, the sim, the lockstep hash or any message to another player.
## Only the host reads or writes it. path "" = kept in memory only (tests, tools).
## The first time a world is hosted after MP-NET, the old name locks (user://mp/players_<world>.json,
## {"<sha256 hex>": {"name": String}}) are moved in: a lock whose name matches a colony's player name keeps that colony.

var path := ""
var code := ""
var players := {}          # key hash -> pid
var banned: Array = []     # key hashes
var created := 0
var moved: Array = []      # key hashes whose colony was claimed by another PC (refused with a clear reason)
var claims := {}           # pid (int) -> {"code": "ABCD-EFGH", "expires": unix seconds}

const CLAIM_TTL := 86400   # a claim code works for 24 h of real time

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
	claims = {}
	moved = []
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
			var cl = d.get("claims", {})   # (absent before claims: none pending)
			if typeof(cl) == TYPE_DICTIONARY:
				for k in cl:
					var e = cl[k]
					if typeof(e) == TYPE_DICTIONARY and String(k).is_valid_int() and String(e.get("code", "")) != "":
						claims[int(k)] = {"code": String(e.code), "expires": int(e.get("expires", 0))}
			var mv = d.get("moved", [])
			if typeof(mv) == TYPE_ARRAY:
				for k in mv:
					moved.append(String(k))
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
		var cl := {}
		for pid in claims:
			cl[str(pid)] = claims[pid]
		f.store_string(JSON.stringify({"code": code, "players": players, "banned": banned, "created": created,
			"claims": cl, "moved": moved}, "\t"))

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

static func now() -> int:
	return int(Time.get_unix_time_from_system())

# --- Claims (move a colony to a new PC) ---------------------------------------------------------------------------

## A new claim code for colony pid (replaces its old one), valid until t + CLAIM_TTL.
func set_claim(pid: int, c: String, t: int) -> void:
	claims[pid] = {"code": c, "expires": t + CLAIM_TTL}
	save()

## Colony pid's claim {code, expires} while it still works at time t, else {}.
func claim_of(pid: int, t: int) -> Dictionary:
	var e: Dictionary = claims.get(pid, {})
	if e.is_empty() or int(e.expires) <= t:
		return {}
	return e

func cancel_claim(pid: int) -> void:
	if claims.erase(pid):
		save()

## The colony a claim code (normalized: upper case, no dash) is for: pid >= 0, -1 = no such code (wrong, used or
## cancelled), -2 = it expired.
func claim_pid(norm_code: String, t: int) -> int:
	if norm_code == "":
		return -1
	for pid in claims:
		if String(claims[pid].code).replace("-", "") == norm_code:
			return int(pid) if int(claims[pid].expires) > t else -2
	return -1

## Use colony pid's claim: the new key owns it, every older key of it lets go (remembered in `moved`), the code is gone.
func take_claim(pid: int, kh: String) -> void:
	claims.erase(pid)
	var old := pid_key(pid)
	if old != "" and old != kh and not moved.has(old):
		moved.append(old)
	moved.erase(kh)
	lock(kh, pid)   # (saves)

## This key's colony was moved to another PC (and it owns none now).
func was_moved(kh: String) -> bool:
	return moved.has(kh) and pid_of(kh) < 0
