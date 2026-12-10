## Recent multiplayer worlds: the title's Rejoin buttons (MP-UI). One JSON file, user://mp/recent.json:
## [{code, world, host, url, t}] newest first, at most MAX, one entry per world + host (compared trimmed, any case), so a
## host's new invite code replaces the old one instead of adding a second Rejoin button. The newest entry wins, so it keeps
## the newest code. Entries with no world and no host fall back to the invite code (without its dash and case). Old files
## (written when the list was keyed by code) clean up on the next load the same way. Every function takes the file path ("" = PATH) so tests and shot tools never touch the real file.
extends RefCounted

const Session = preload("res://net/session.gd")

const PATH := "user://mp/recent.json"
const MAX := 5

static func _path(p: String) -> String:
	return p if p != "" else PATH

## The saved list, cleaned: entries with a code, newest first, deduped by world + host (and by code), capped. A missing or broken file = [].
static func load_list(p := "") -> Array:
	var fp := _path(p)
	if not FileAccess.file_exists(fp):
		return []
	var j := JSON.new()                  # an instance: a broken file is a return code, not a logged engine error
	if j.parse(FileAccess.get_file_as_string(fp)) != OK:
		return []
	var data = j.data
	return clean(data) if typeof(data) == TYPE_ARRAY else []

static func save_list(list: Array, p := "") -> bool:
	var fp := _path(p)
	DirAccess.make_dir_recursive_absolute(fp.get_base_dir())
	var f := FileAccess.open(fp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(clean(list), "\t"))
	return true

## Remember a world we just joined (moves it to the top). t < 0 = now. Returns the saved list.
static func add(code: String, world: String, host: String, url: String, t: int = -1, p := "") -> Array:
	if Session.normalize_code(code) == "":
		return load_list(p)
	var e := {"code": display_code(code), "world": world.strip_edges(), "host": host.strip_edges(), "url": url.strip_edges(),
		"t": t if t >= 0 else int(Time.get_unix_time_from_system())}
	var list := [e]
	list.append_array(load_list(p))
	list = clean(list)
	save_list(list, p)
	return list

## Drop the entries of a world (same world + host, or the same invite code; blank arguments match nothing), e.g. after
## a ban. Saves only when something went. Returns the list left.
static func forget(code: String, world: String, host: String, p := "") -> Array:
	var list := load_list(p)
	var kc := Session.normalize_code(code)
	var kw := key({"world": world, "host": host, "code": ""}) if world.strip_edges() != "" or host.strip_edges() != "" else ""
	var out: Array = []
	for e in list:
		if (kc != "" and Session.normalize_code(String(e.code)) == kc) or (kw != "" and key(e) == kw):
			continue
		out.append(e)
	if out.size() != list.size():
		save_list(out, p)
	return out

## Valid entries only, newest first (a stable sort: equal times keep their order), one per world + host and one per
## code (an older entry sharing either with a newer one is dropped), at most MAX.
static func clean(list: Array) -> Array:
	var out: Array = []
	for e in list:
		if typeof(e) != TYPE_DICTIONARY or Session.normalize_code(String(e.get("code", ""))) == "":
			continue
		out.append({"code": display_code(String(e.code)), "world": String(e.get("world", "")),
			"host": String(e.get("host", "")), "url": String(e.get("url", "")), "t": int(e.get("t", 0))})
	var sorted: Array = []
	for e in out:                                    # insertion sort: stable, and the list is tiny
		var i := sorted.size()
		while i > 0 and int(sorted[i - 1].t) < int(e.t):
			i -= 1
		sorted.insert(i, e)
	var seen := {}
	var res: Array = []
	for e in sorted:
		var kc := "c:" + Session.normalize_code(String(e.code))
		var kw := key(e)
		if seen.has(kc) or seen.has(kw):
			continue
		seen[kc] = true
		seen[kw] = true
		res.append(e)
		if res.size() >= MAX:
			break
	return res

## The dedup key of an entry: "w:<world>|<host>" (trimmed, lower case), or "c:<CODE>" when both are blank.
static func key(e: Dictionary) -> String:
	var w := String(e.get("world", "")).strip_edges().to_lower()
	var h := String(e.get("host", "")).strip_edges().to_lower()
	if w == "" and h == "":
		return "c:" + Session.normalize_code(String(e.get("code", "")))
	return "w:" + w + "|" + h

## "abcd1234" / "ABCD-1234" -> "ABCD-1234" (8 characters get the dash; anything else is shown as typed, upper case).
static func display_code(c: String) -> String:
	var n := Session.normalize_code(c)
	return n.left(4) + "-" + n.substr(4) if n.length() == 8 else n
