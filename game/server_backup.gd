extends RefCounted
## Lane server-prep: dated copies of a server's world, and the repair of its small files after a crash.
##   <world>/backups/<YYYY-MM-DD_HH-MM-SS>/   world.json + meta.json + mp.json (who owns which colony, the invite code)
## The name is this PC's local time: a person picks a backup by when it was, not by the in-game day (the store's own
## world.day<N>.json copies hold in-game days: seven of them are under two hours of play, and they leave mp.json out).
## game/server_main.gd calls after_save after each landed save: a copy when the newest is EVERY_S old or from another
## date. prune keeps the KEEP_LAST newest, plus the newest of each of the KEEP_DAYS latest dates.
## A copy is made as <name>.part and renamed when whole, so a listed backup is never half of one.
## Restore (the server must be off): `-- --server <id> --restore=<name|latest>` (game/server_main.gd), or the host kit
## (tools/host/HOST.md). It keeps what it replaces as one more backup.
## Lane save-safe: all of a backup goes back, or nothing. Its files are first written beside the world's (<file>.restore), a copy
## of the world's own next to them (<file>.before), and every one is read back. Then restore.json is written: from there until
## it is deleted the world is half swapped, and undo_restore (each start of a server, each opening of a world) puts the
## .before files back. Deleting restore.json is the moment the restore is done.

const WorldStore = preload("res://game/world_store.gd")
const Universe = preload("res://sim/space/universe.gd")

const DIR := "backups"
const EVERY_S := 1800
const KEEP_LAST := 12
const KEEP_DAYS := 14
const MP_FILE := "mp.json"
const MP_PREV := "mp.prev.json"     # mp.json as of the last save
const PART := ".part"
const JOURNAL := "restore.json"     # {backup, kept, had: {file: md5 before}, put: {file: md5 of the backup's}}
const NEW := ".restore"
const BEFORE := ".before"
const LEAVE := "restore.leave"      # _leave has begun: it is only finished, never decided again
const ALL := [MP_FILE, WorldStore.META_FILE, WorldStore.SAVE_FILE]

## Seconds since 1970 on this PC's wall clock (its time zone added): the clock the names are made from.
static func local_now() -> int:
	return int(Time.get_unix_time_from_system()) + 60 * int(Time.get_time_zone_from_system().bias)

static func name_of(local_s: int) -> String:
	return Time.get_datetime_string_from_unix_time(local_s).replace("T", "_").replace(":", "-")

## A backup name's local seconds, or -1 when the name is not one.
static func time_of(name: String) -> int:
	if name.length() != 19 or name[10] != "_":
		return -1
	# (the engine prints an error for a month or day that does not exist: a folder made by hand)
	var y := int(name.left(4))
	var mon := int(name.substr(5, 2))
	var leap := y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)
	if mon < 1 or mon > 12 or int(name.substr(8, 2)) < 1 or int(name.substr(11, 2)) > 23 \
			or int(name.substr(14, 2)) > 59 or int(name.substr(17, 2)) > 59 \
			or int(name.substr(8, 2)) > [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][mon - 1]:
		return -1
	var t := int(Time.get_unix_time_from_datetime_string(name.left(10) + "T" + name.substr(11).replace("-", ":"))) \
		if name.replace("-", "").replace("_", "").is_valid_int() else -1
	return t if t > 0 and name_of(t) == name else -1

static func root(world_dir: String) -> String:
	return world_dir.path_join(DIR) + "/"

## Backup names, newest first.
static func names(world_dir: String) -> Array:
	var out: Array = []
	if DirAccess.dir_exists_absolute(root(world_dir)):
		for d in DirAccess.get_directories_at(root(world_dir)):
			if time_of(d) >= 0:
				out.append(String(d))
	out.sort()
	out.reverse()
	return out

static func due(world_dir: String, now: int) -> bool:
	var all := names(world_dir)
	if all.is_empty():
		return true
	var last := time_of(all[0])
	return now - last >= EVERY_S or String(all[0]).left(10) != name_of(now).left(10)

## Which of these names (newest first) go: see the header.
static func expired(all: Array) -> Array:
	var gone: Array = []
	var dates := {}
	for i in all.size():
		var date := String(all[i]).left(10)
		var first := not dates.has(date)
		dates[date] = true
		if i >= KEEP_LAST and not (first and dates.size() <= KEEP_DAYS):
			gone.append(all[i])
	return gone

static func prune(world_dir: String) -> void:
	for n in expired(names(world_dir)):
		if not WorldStore._remove_tree(root(world_dir) + n):
			push_warning("Server backup: could not delete the old backup %s" % n)

## After a landed save: remember mp.json, and make a dated copy when one is due. {name, error} ("" = none made / fine).
static func after_save(world_dir: String, now: int) -> Dictionary:
	if good(world_dir + MP_FILE):
		DirAccess.copy_absolute(world_dir + MP_FILE, world_dir + MP_PREV)
	if not due(world_dir, now):
		return {"name": "", "error": ""}
	var r := make(world_dir, now)
	if r.error == "":
		prune(world_dir)
	return r

## Copy the world's files as they are on disk now. {name, error}.
static func make(world_dir: String, now: int) -> Dictionary:
	var name := name_of(now)
	while DirAccess.dir_exists_absolute(root(world_dir) + name):   # (two in one second, or the clock went back)
		now += 1
		name = name_of(now)
	if not _looks_whole(world_dir + WorldStore.SAVE_FILE):
		return {"name": "", "error": "the world's save is missing or unreadable"}
	var part := root(world_dir) + name + PART
	var err := DirAccess.make_dir_recursive_absolute(part)
	if err == OK:
		for f in [WorldStore.SAVE_FILE, WorldStore.META_FILE, MP_FILE]:
			var src: String = world_dir + f
			if f != WorldStore.SAVE_FILE and not _looks_whole(src):   # (a write was cut off)
				for s in _spares(world_dir, f):
					if _looks_whole(s):
						src = s
						break
			if err == OK and _looks_whole(src):
				err = DirAccess.copy_absolute(src, part.path_join(f))
				if err == OK and _size(part.path_join(f)) != _size(src):   # (a full disk)
					err = ERR_FILE_CORRUPT
	if err == OK:
		err = DirAccess.rename_absolute(part, root(world_dir) + name)
	if err != OK:
		if DirAccess.dir_exists_absolute(part):
			WorldStore._remove_tree(part)
		return {"name": "", "error": error_string(err)}
	return {"name": name, "error": ""}

## Put backup `name` ("latest" = the newest) back as the world. {name, kept, error}: kept = the backup made of what was
## there. Nothing in the world changes unless the backup's save loads. The caller holds the world's lock.
static func restore(world_dir: String, name: String, now: int) -> Dictionary:
	var all := names(world_dir)
	if name == "latest" and not all.is_empty():
		name = all[0]
	if not all.has(name):
		return {"name": name, "kept": "", "error": "there is no backup called '%s'" % name}
	var from := root(world_dir) + name + "/"
	var why := WorldStore._load_checked(from + WorldStore.SAVE_FILE, Universe.new())
	if why == "":
		why = undo_restore(world_dir).error   # (one before this that was cut off)
	if why != "":
		return {"name": name, "kept": "", "error": why}
	var kept := ""
	if good(world_dir + WorldStore.SAVE_FILE):
		var k := make(world_dir, now)
		if k.error != "":
			return {"name": name, "kept": "", "error": "could not keep a copy of the world as it is now: %s" % k.error}
		kept = k.name
	why = _swap_all(world_dir, from, {"backup": name, "kept": kept, "had": {}, "put": {}})
	if why != "":
		return {"name": name, "kept": kept, "error": why}
	prune(world_dir)
	return {"name": name, "kept": kept, "error": ""}

## The files of backup folder `from` become the world's, all of them or none. "" or why not.
static func _swap_all(world_dir: String, from: String, j: Dictionary) -> String:
	var now_mp := _read(world_dir + MP_FILE)   # {} = there is none: the backup's goes back as it is
	for s in _spares(world_dir, MP_FILE):   # (a write was cut off: who is banned now stands in one of these)
		now_mp = _read(s) if now_mp.is_empty() else now_mp
	for f in ALL:   # (the world itself last)
		var dst: String = world_dir + f
		var ok := true
		if f == MP_FILE and not now_mp.is_empty():
			var back := _read(from + f) if FileAccess.file_exists(from + f) else now_mp
			ok = not back.is_empty() and _write(dst + NEW, JSON.stringify(_keep_door(back, now_mp), "\t"))
		elif FileAccess.file_exists(from + f):
			ok = _copied(from + f, dst + NEW) and good(dst + NEW)
		else:
			continue
		if ok and FileAccess.file_exists(dst):
			ok = _copied(dst, dst + BEFORE)
			j.had[f] = FileAccess.get_md5(dst)
		if not ok:
			_clear(world_dir)
			return "could not write %s" % f
		j.put[f] = FileAccess.get_md5(dst + NEW)
	if not WorldStore._write_atomic(world_dir + JOURNAL, JSON.stringify(j, "\t"), false):
		if FileAccess.file_exists(world_dir + JOURNAL):
			return _undone(world_dir, JOURNAL)
		_clear(world_dir)
		return "could not write %s" % JOURNAL
	for f in j.put:
		if WorldStore._move(world_dir + f + NEW, world_dir + f) != OK:
			return _undone(world_dir, f)
	if WorldStore._remove(world_dir + JOURNAL) != OK:
		return _undone(world_dir, JOURNAL)
	# Done. What it replaced stays the way a write leaves it: the world as world.prev.json, the small files as .old.
	for f in j.had:
		var old: String = WorldStore.PREV_FILE if f == WorldStore.SAVE_FILE else f + ".old"
		if good(world_dir + f + BEFORE):
			WorldStore._move(world_dir + f + BEFORE, world_dir + old)
	_clear(world_dir)
	return ""

static func _undone(world_dir: String, f: String) -> String:
	var e: String = undo_restore(world_dir).error
	return "could not write %s; the world is as it was" % f if e == "" else "could not write %s; %s" % [f, e]

## Before a world is read: a restore that was cut off half way is undone, so its files are again those from before it. The
## caller holds the world's lock. {note, error}: note = what to tell when there was one; error = the world must not be opened
## now (its files are still a mix; the next call goes on from there). With no restore.json only leftovers are deleted.
## A file that is neither from before the restore nor from a backup was written since (an older build of the game does not
## know restore.json and played on): then no file is touched, see _leave.
static func undo_restore(world_dir: String) -> Dictionary:
	if not FileAccess.file_exists(world_dir + JOURNAL):
		_clear(world_dir)
		return {"note": "", "error": ""}
	var j := _read(world_dir + JOURNAL)
	var had: Dictionary = j.had if j.get("had") is Dictionary else {}
	var put: Dictionary = j.put if j.get("put") is Dictionary else {}
	var told := not (had.is_empty() and put.is_empty())   # (false: a power cut left it unreadable, the copies themselves tell)
	var leave := FileAccess.file_exists(world_dir + LEAVE)
	for f in ALL:
		var p: String = world_dir + f
		var md5 := FileAccess.get_md5(p) if FileAccess.file_exists(p) else "none"
		if md5 == "":
			return {"note": "", "error": "a restore was cut off half way and %s can not be read yet: try again" % f}
		if told:
			leave = leave or (put.has(f) and good(p) and not md5 in [put[f], had.get(f, "")])
			continue
		if good(p + BEFORE):
			had[f] = FileAccess.get_md5(p + BEFORE)
		elif FileAccess.file_exists(p + BEFORE):
			leave = true
		leave = leave or (good(p) and not _from_restore(world_dir, f, md5))
	if leave:
		return _leave(world_dir)
	var note := "" if had.is_empty() and put.is_empty() else "A restore was cut off half way: the world is as it was before it"
	for f in had:
		var p: String = world_dir + f
		if FileAccess.file_exists(p) and FileAccess.get_md5(p) == had[f]:
			continue
		if not FileAccess.file_exists(p + BEFORE) or FileAccess.get_md5(p + BEFORE) != had[f]:   # (a power cut: the backup made of it)
			var k: String = root(world_dir) + String(j.get("kept", "")) + "/" + f
			var from := k if FileAccess.file_exists(k) and FileAccess.get_md5(k) in [had[f], ""] else p + BEFORE
			if from != k and (not FileAccess.file_exists(from) or FileAccess.get_md5(from) != ""):
				note += "; %s could not be put back" % f   # (no copy of it is left: waiting would bring nothing)
				continue
			if from != k or not _copied(k, p + BEFORE):   # (a full disk, or a file that can not be read just now)
				return {"note": "", "error": "a restore was cut off half way and %s can not be put back yet: try again" % f}
		if WorldStore._move(p + BEFORE, p) != OK:
			return {"note": "", "error": "a restore was cut off half way and %s can not be put back yet: try again" % f}
	for f in put:
		if not had.has(f) and FileAccess.file_exists(world_dir + f) and WorldStore._remove(world_dir + f) != OK:
			return {"note": "", "error": "a restore was cut off half way and %s can not be deleted yet: try again" % f}
	if WorldStore._remove(world_dir + JOURNAL) != OK:
		return {"note": "", "error": "a restore was cut off half way and %s can not be deleted yet: try again" % JOURNAL}
	_clear(world_dir)
	return {"note": note, "error": ""}

## Without restore.json to tell: is this file (its md5) one that stood there before the restore, or one a backup put there?
static func _from_restore(world_dir: String, f: String, md5: String) -> bool:
	var p := world_dir + f
	var from: Array = [p + BEFORE, p + NEW]
	for n in names(world_dir):
		from.append(root(world_dir) + n + "/" + f)
	for k in from:
		if FileAccess.file_exists(k) and FileAccess.get_md5(k) == md5:
			return true
	if f != MP_FILE:
		return false
	var was := _read(p + BEFORE)   # (mp.json goes in with the code and the bans of then: _swap_all)
	for s in _spares(world_dir, f):
		was = _read(s) if was.is_empty() else was
	return from.any(func(k: String) -> bool: return not was.is_empty() and JSON.stringify(_keep_door(_read(k), was), "\t").md5_text() == md5)

## Somebody may have played on since the restore was cut off: the world stays as it is, and the files from before the restore
## are kept next to it as <file>.before-<unix>.
static func _leave(world_dir: String) -> Dictionary:
	var why := "a restore was cut off half way and %s can not be moved yet: try again"
	if not FileAccess.file_exists(world_dir + LEAVE) and not _write(world_dir + LEAVE, "{}"):
		return {"note": "", "error": why % LEAVE}
	var n := int(Time.get_unix_time_from_system())
	while FileAccess.file_exists(world_dir + "restore.bad-%d.json" % n) or ALL.any(func(f: String) -> bool: return FileAccess.file_exists(world_dir + "%s%s-%d" % [f, BEFORE, n])):
		n += 1
	for f in ALL:
		if FileAccess.file_exists(world_dir + f + BEFORE) and WorldStore._move(world_dir + f + BEFORE, world_dir + "%s%s-%d" % [f, BEFORE, n]) != OK:
			return {"note": "", "error": why % (f + BEFORE)}
	if WorldStore._move(world_dir + JOURNAL, world_dir + "restore.bad-%d.json" % n) != OK:   # (last: without it _clear deletes)
		return {"note": "", "error": why % JOURNAL}
	_clear(world_dir)
	return {"note": "A restore was cut off half way and the world was played since: it stays as it is, the files from before the restore are kept (*%s-%d)" % [BEFORE, n], "error": ""}

## The files a restore puts beside the world's. (Only when no restore.json stands there.)
static func _clear(world_dir: String) -> void:
	for f in ALL:
		for e in [NEW, BEFORE]:
			if FileAccess.file_exists(world_dir + f + e):
				WorldStore._remove(world_dir + f + e)
	for f in [JOURNAL + ".tmp", LEAVE]:
		if FileAccess.file_exists(world_dir + f):
			WorldStore._remove(world_dir + f)

static func _copied(src: String, dst: String) -> bool:
	return WorldStore._copy(src, dst) == OK and FileAccess.get_md5(dst) == FileAccess.get_md5(src)

static func _write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return FileAccess.get_file_as_string(path) == text

## Lane fix-1222: a restore turns back the world, not who may come in. The mp.json put back (d) gets the invite code of the one
## it replaces (`was`), and its ban list exactly: everyone banned now stays banned, and nobody else is (a friend forgiven
## since the backup stays forgiven). With no ban list there, the backup's stays. Done before it is written, so a restore cut
## off halfway never leaves the old door open.
static func _keep_door(d: Dictionary, was: Dictionary) -> Dictionary:
	d = d.duplicate()
	if was.get("code") is String and was.code != "":
		d["code"] = was.code
	var banned: Array = d.banned if d.get("banned") is Array else []
	if was.get("banned") is Array:
		banned = was.banned.filter(func(k): return k is String)
	d["banned"] = banned
	return d

## Where a small file still stands when a write of it was cut off, best first.
static func _spares(world_dir: String, f: String) -> Array:
	var near: Array = [world_dir + f + ".old"]   # (the one before it: WorldStore._swap_in)
	if f == MP_FILE:
		near.append(world_dir + MP_PREV)
		if FileAccess.get_modified_time(near[1]) >= FileAccess.get_modified_time(near[0]):
			near.reverse()
	return [world_dir + f + ".tmp"] + near   # (.tmp: a crash between writing it and the rename)

## Before a server loads a world: meta.json and mp.json that a crash or a power cut left missing or cut short come back
## from their newest good copy (without meta.json there is no world; without mp.json every friend is a stranger who
## lands a new colony). A bad file stays next to it as <file>.bad-<unix>. Returns one line per file it put back.
static func repair(world_dir: String) -> Array:
	var notes: Array = []
	for f in [WorldStore.META_FILE, MP_FILE]:
		if good(world_dir + f):
			continue
		var from := _spares(world_dir, f)
		for n in names(world_dir):
			from.append(root(world_dir) + n + "/" + f)
		for src in from:
			if not good(src):
				continue
			var was := "missing"
			if FileAccess.file_exists(world_dir + f):
				was = "unreadable"
				DirAccess.rename_absolute(world_dir + f, world_dir + "%s.bad-%d" % [f, int(Time.get_unix_time_from_system())])
			if _put(src, world_dir + f):
				notes.append("%s was %s: put back from %s" % [f, was, String(src).trim_prefix(world_dir)])
				if FileAccess.file_exists(world_dir + f + ".tmp"):
					DirAccess.remove_absolute(world_dir + f + ".tmp")   # (used up: it must not win over a newer copy later)
			break
	return notes

## A file that holds a JSON object (no engine error on garbage).
static func good(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var j := JSON.new()
	return j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary

## The JSON object in a file; {} when there is none or it can't be read.
static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var j := JSON.new()
	return j.data if j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary else {}

## Starts with { and ends with }: not empty, not cut short, not the zeros a power cut leaves. make's check, because
## friends are playing while it runs and good() on a big city's save takes too long (tools/qa/backup_bench.gd). The
## save was parsed when it was written (WorldStore.save_sim), and restore loads a backup before it trusts it.
static func _looks_whole(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 2 or f.get_8() != 0x7B:
		return false
	f.seek(maxi(0, f.get_length() - 8))
	return f.get_buffer(8).get_string_from_ascii().strip_edges().ends_with("}")

static func _size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else -1

## Never a moment without the file or the one before it (meta.json and mp.json).
static func _put(src: String, dst: String) -> bool:
	var tmp := dst + ".new"
	if DirAccess.copy_absolute(src, tmp) != OK or not good(tmp):
		return false
	return WorldStore._swap_in(tmp, dst)
