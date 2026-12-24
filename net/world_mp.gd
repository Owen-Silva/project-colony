extends RefCounted
## MP-NET: the host's private record of one multiplayer world, user://worlds/<id>/mp.json (never in world.json, never
## sent to anyone): the invite code, which player owns which colony (PlayerId's id -> pid; "id1-<sha256 hex>", or a bare
## "<sha256 hex>" of an old key: see "Old keys"), and who is banned.
## {"code": "ABCD-EFGH", "players": {"<sha256 hex>": pid}, "banned": ["<sha256 hex>"], "created": unix seconds,
##  "claims": {"<pid>": {"code": "ABCD-EFGH", "expires": unix seconds}}, "moved": ["<sha256 hex>"], "settings": {"pvp": true}}
## Claims (move a colony to a new PC): the host makes a one-time claim code for one colony; a hello carrying it binds
## that colony to the new key and the old key lets go. One per colony (a new one replaces it), CLAIM_TTL real seconds,
## gone on first use or cancel. Pending claims are kept in mp.json across host sessions (an mp.json without "claims"
## = none). Host-only data: never in world.json, the sim, the lockstep hash or any message to another player.
## "settings" = the host's lobby settings (SETTINGS_DEFAULT; optional: a missing key or file = the default). They reach
## the sim only as WORLD commands the host grants (net/session.gd, MP_CONTRACT "Lobby settings").
## Only the host reads or writes it. path "" = kept in memory only (tests, tools).
## Links (lane server-mode: "Link another PC"): a link code ADDS a key to a colony (the colony's other keys keep it),
## so one player can play from two PCs (one connection at a time). Several key hashes may map to one pid in
## "players"; "linked": {"<sha256 hex>": unix seconds it was linked} names the added ones (the colony's original key
## is the one not in it); "links": {"<pid>": {"code", "expires"}} are pending link codes (same format, CLAIM_TTL and
## one use as claims). Both are saved ONLY when non-empty, so a world that never linked keeps the old file shape.
## "old_off": true (saved only then): old keys no longer work here (lane net-key).
## The first time a world is hosted after MP-NET, the old name locks (user://mp/players_<world>.json,
## {"<sha256 hex>": {"name": String}}) are moved in: a lock whose name matches a colony's player name keeps that colony.

const PlayerId = preload("res://net/player_id.gd")

var path := ""
var code := ""
var players := {}          # key hash -> pid
var banned: Array = []     # key hashes
var created := 0
var moved: Array = []      # key hashes whose colony was claimed by another PC (refused with a clear reason)
var claims := {}           # pid (int) -> {"code": "ABCD-EFGH", "expires": unix seconds}
var linked := {}           # key hash -> unix seconds it was linked to its colony (an added PC; see "Links")
var links := {}            # pid (int) -> {"code": "ABCD-EFGH", "expires": unix seconds}: pending link codes

const CLAIM_TTL := 86400   # a claim code works for 24 h of real time
var settings := defaults()  # lobby settings (host only): key -> value, only SETTINGS_DEFAULT keys, each of its type

## Lobby settings and their defaults. "difficulty" joins here later (wave 2); only "pvp" is wired.
const SETTINGS_DEFAULT := {"pvp": true}

static func defaults() -> Dictionary:
	return SETTINGS_DEFAULT.duplicate(true)

var old_off := false       # lane net-key: the admin switched old keys off (see "Old keys")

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

## (An old key's entry: from before lane net-key. Players are known by PlayerId's ids now.)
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
	linked = {}
	links = {}
	old_off = false
	settings = defaults()
	var from := path
	if path != "" and not FileAccess.file_exists(path):   # (a crash just before save()'s rename: the new one waits as .tmp)
		from += ".tmp"
	if path != "" and FileAccess.file_exists(from):
		var d = JSON.parse_string(FileAccess.get_file_as_string(from))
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
			claims = _codes(d.get("claims", {}))   # (absent before claims: none pending)
			links = _codes(d.get("links", {}))     # (absent before links: none pending)
			var lk = d.get("linked", {})           # (absent before links: no added PCs)
			if typeof(lk) == TYPE_DICTIONARY:
				for k in lk:
					if players.has(String(k)):
						linked[String(k)] = int(lk[k])
			var mv = d.get("moved", [])
			if typeof(mv) == TYPE_ARRAY:
				for k in mv:
					moved.append(String(k))
			old_off = d.get("old_off") is bool and d.old_off   # (absent: old keys still work)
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

## {pid: {code, expires}} from a saved "claims" / "links" object (anything else: none).
static func _codes(raw) -> Dictionary:
	var out := {}
	if typeof(raw) == TYPE_DICTIONARY:
		for k in raw:
			var e = raw[k]
			if typeof(e) == TYPE_DICTIONARY and String(k).is_valid_int() and String(e.get("code", "")) != "":
				out[int(k)] = {"code": String(e.code), "expires": int(e.get("expires", 0))}
	return out

static func _wire(codes: Dictionary) -> Dictionary:
	var out := {}
	for pid in codes:
		out[str(pid)] = codes[pid]
	return out

func save() -> void:
	if path == "":
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	# Lane server-prep: whole or not at all (path.tmp, then renamed over path). Written in place, a power cut here left
	# half a file, and every friend was a stranger afterwards.
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f != null:
		var d := {"code": code, "players": players, "banned": banned, "created": created, "claims": _wire(claims),
			"moved": moved}
		if settings != defaults():   # (only once a setting left its default: an untouched world keeps the old shape)
			d["settings"] = settings
		if not linked.is_empty():   # (only once a PC was linked: a world without links keeps the old shape)
			d["linked"] = linked
		if not links.is_empty():
			d["links"] = _wire(links)
		if old_off:
			d["old_off"] = true
		f.store_string(JSON.stringify(d, "\t"))
		var wrote := f.get_error() == OK
		f.close()
		if not wrote or DirAccess.rename_absolute(tmp, path) != OK:
			push_warning("Could not write %s: it stays as it was" % path)
	else:
		push_warning("Could not write %s: it stays as it was" % path)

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

## The key hash owning this colony (its original key; a linked one if only linked keys are left), or "".
func pid_key(pid: int) -> String:
	var ks := keys_of(pid)
	return String(ks[0]) if not ks.is_empty() else ""

## Every key hash of colony pid: the original (unlinked) key first, then the linked ones by the time they were linked.
func keys_of(pid: int) -> Array:
	var own: Array = []
	var added: Array = []
	for k in players:
		if int(players[k]) == pid:
			if linked.has(k):
				added.append([int(linked[k]), String(k)])
			else:
				own.append(String(k))
	added.sort()
	for e in added:
		own.append(e[1])
	return own

## Tie a key to a colony as its own key: any older unlinked key of that colony lets go (one own key per colony); the
## PCs linked to it keep it.
func lock(kh: String, pid: int) -> void:
	for k in players.keys():
		if int(players[k]) == pid and k != kh and not linked.has(k):
			players.erase(k)
	players[kh] = pid
	save()

func forget(kh: String) -> void:
	var a := players.erase(kh)
	var b := linked.erase(kh)
	if a or b:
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

## Use colony pid's claim: the new key owns it, every older key of it (linked PCs too) lets go (remembered in
## `moved`), the code is gone.
func take_claim(pid: int, kh: String) -> void:
	claims.erase(pid)
	for old in keys_of(pid):
		if old != kh:
			if not moved.has(old):
				moved.append(old)
			players.erase(old)
			linked.erase(old)
	moved.erase(kh)
	linked.erase(kh)
	lock(kh, pid)   # (saves)

## This key's colony was moved to another PC (and it owns none now).
func was_moved(kh: String) -> bool:
	return moved.has(kh) and pid_of(kh) < 0

# --- Links (add another PC to a colony; lane server-mode) ---------------------------------------------------------

## A new link code for colony pid (replaces its old one), valid until t + CLAIM_TTL.
func set_link(pid: int, c: String, t: int) -> void:
	links[pid] = {"code": c, "expires": t + CLAIM_TTL}
	save()

## Colony pid's link code {code, expires} while it still works at time t, else {}.
func link_of(pid: int, t: int) -> Dictionary:
	var e: Dictionary = links.get(pid, {})
	if e.is_empty() or int(e.expires) <= t:
		return {}
	return e

func cancel_link(pid: int) -> void:
	if links.erase(pid):
		save()

## The colony a link code (normalized) is for: pid >= 0, -1 = no such code (wrong, used or cancelled), -2 = expired.
func link_pid(norm_code: String, t: int) -> int:
	if norm_code == "":
		return -1
	for pid in links:
		if String(links[pid].code).replace("-", "") == norm_code:
			return int(pid) if int(links[pid].expires) > t else -2
	return -1

## Use colony pid's link code: this key is ADDED to the colony (its other keys keep it), the code is gone.
## t = the time it was linked (-1 = now).
func take_link(pid: int, kh: String, t := -1) -> void:
	links.erase(pid)
	players[kh] = pid
	linked[kh] = t if t >= 0 else now()
	moved.erase(kh)
	save()

## Remove a linked PC: the key is forgotten (it can join again only with the invite code, as a NEW colony, or with a
## new link code).
func unlink(kh: String) -> void:
	forget(kh)

func is_linked(kh: String) -> bool:
	return linked.has(kh)

## A code (normalized) already in use here: the invite code, a claim code or a link code (expired ones count until
## replaced, so a new code never equals any stored one).
func code_taken(norm_code: String) -> bool:
	if norm_code == "":
		return false
	if code.replace("-", "") == norm_code:
		return true
	for pid in claims:
		if String(claims[pid].code).replace("-", "") == norm_code:
			return true
	for pid in links:
		if String(links[pid].code).replace("-", "") == norm_code:
			return true
	return false

# --- Old keys (lane net-key) ----------------------------------------------------------------------------------------
# An entry without PlayerId.ID_PREFIX is the hash of an old secret key. Its player proves it once, together with their
# new id, and the entry becomes that id's.

static func is_old(kh: String) -> bool:
	return not kh.begins_with(PlayerId.ID_PREFIX)

## The old entry `proof` (PlayerId.old_proof over `text`) belongs to: a banned one first, then owners, then moved ones.
## "" = none here.
func old_entry(text: String, proof: String) -> String:
	for list in [banned, players.keys(), moved]:
		for k in list:
			if String(k) != "" and is_old(String(k)) and PlayerId.old_proof(String(k), text) == proof:
				return String(k)
	return ""

## The player of the old entry `from` is `kh` from now on: same colony, still its own PC or a linked one.
func carry(from: String, kh: String) -> void:
	players[kh] = players[from]
	players.erase(from)
	if linked.has(from):
		linked[kh] = linked[from]
		linked.erase(from)
	moved.erase(kh)
	save()

## The colonies with a PC that still has to move off its old key.
func old_pids() -> Array:
	var out: Array = []
	for k in players:
		if is_old(String(k)) and not out.has(int(players[k])):
			out.append(int(players[k]))
	out.sort()
	return out

func set_old_off(off: bool) -> void:
	if old_off != off:
		old_off = off
		save()
