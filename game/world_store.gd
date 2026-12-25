extends RefCounted
## Multiple world saves: one folder per world under `root` (default user://worlds/).
##   <root>/<id>/meta.json.old    the meta.json before it (see _write_atomic): read when meta.json is gone or broken
##   <root>/<id>/meta.json        name, planet name, seed, difficulty, dates, play time (+ any keys main adds, e.g. "hotbar")
##   <root>/<id>/world.json       the sim save (sim/save_system.gd format), written via a tmp file
##   <root>/<id>/world.prev.json  the previous good save (load falls back to it and sets load_note for the player)
##   <root>/<id>/world.tmp.json   a save being written; left behind only by one that was cut off (see load_sim)
##   <root>/<id>/world.day<N>.json  a copy of the first world.json saved on in-game day N in this run (N unpadded);
##                                  only the KEEP_DAYS highest days are kept, older ones are deleted after each new copy
##   <root>/<id>/world.unread-<unix>.json / world.unsaved-<unix>.json  newer files a fallback load kept (never deleted here)
## The id is the folder name: a filesystem-safe slug of the world's first name (+ "-2", "-3"... if taken).
## Renaming changes the display name only. Every function returns quietly on bad input (no engine errors).

const SaveSystem = preload("res://sim/save_system.gd")
const Names = preload("res://sim/names.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")

const ROOT := "user://worlds/"
const META_VERSION := 1
const META_FILE := "meta.json"
const SAVE_FILE := "world.json"
const PREV_FILE := "world.prev.json"
const TMP_FILE := "world.tmp.json"
const COPY_FILE := "world.copy.json" # _tmp_into_place: a copy of world.tmp.json on its way to world.json
const DELETED := ".deleted-"         # <id>.deleted-<pid>-<n>: a world on its way out (delete_world); no world list shows it
const BACKUP_PREFIX := "world.day"   # + <N> + ".json", see _backup_day_of
const KEEP_DAYS := 7
const OLD_AFTER_S := 60              # _swap_in: a file younger than this may not be on the disk yet, only in its cache
const INT_KEYS := ["version", "seed", "difficulty", "created", "last_played", "play_time"]
const LEGACY_FILES := ["quick.json", "auto_0.json", "auto_1.json", "auto_2.json"]
const RESERVED := ["con", "prn", "aux", "nul", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
	"lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"]

var root: String
var _frac := {}          # id -> fractional play seconds not yet written
var load_note := ""      # set by load_sim: "" or what the player must be told (an older save was loaded, files kept)
var refused := ""   # why the last rename_world / write_into / delete_world was false: "name" (empty), "held" (another process has the world), "files"; "" = done
var undo_notes := {}     # id -> what write_into's undoing of a restore had to tell: told when the world is next opened
var _backed := {}        # id -> the in-game day whose world.day<N>.json this store already wrote in this run
var _thread: Thread = null   # save_sim_start's writer: one save at a time (every save, load and delete waits for it)
var _tmp_only := {}      # id -> true: load_sim found world.tmp.json as the only good save and could not put it in place
var _stuck := {}         # id -> true: load_sim could not read world.json, loaded world.prev.json, and the bad file is still there
static var gate := Callable()   # tests only: gate.call(op, from, to) before a move, a copy or a delete; false = it fails
var _saving := {}        # what _thread saves: _job's dictionary (the thread sets copied; read after it ends)

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _thread != null:
		_thread.wait_to_finish()   # (never dropped half-written; the writer is static and holds nothing of this object)

func _init(dir: String = ROOT) -> void:
	root = dir if dir.ends_with("/") else dir + "/"
	if DirAccess.dir_exists_absolute(root):
		for d in DirAccess.get_directories_at(root):   # what a cut-off delete left
			if _is_deleted(d):
				_remove_tree(root + d)

static func _now() -> int:
	return int(Time.get_unix_time_from_system())

func world_dir(id: String) -> String:
	return root + id + "/"

func _valid_id(id: String) -> bool:
	return id != "" and id != "." and id != ".." and not id.contains("/") and not id.contains("\\") and not id.contains(":") \
		and not _is_deleted(id)

## Only the very names delete_world gives: a folder the player named himself is never taken for one.
static func _is_deleted(id: String) -> bool:
	var n := id.get_slice(DELETED, id.get_slice_count(DELETED) - 1).split("-")
	return id.contains(DELETED) and n.size() == 2 and n[0].is_valid_int() and n[1].is_valid_int()

func has_save(id: String) -> bool:
	if not _valid_id(id):
		return false
	return FileAccess.file_exists(world_dir(id) + SAVE_FILE) or FileAccess.file_exists(world_dir(id) + PREV_FILE) \
		or _save_tick(world_dir(id) + TMP_FILE) >= 0   # (its first save, whole, cut off before the rename: see load_sim)

# --- Listing and metadata ---------------------------------------------------------

## Meta dicts, most recently played first (ties: newest created, then id).
func list_worlds() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(root):
		return out
	for d in DirAccess.get_directories_at(root):
		var m := world_meta(d)
		if not m.is_empty():
			out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.last_played != b.last_played:
			return a.last_played > b.last_played
		if a.created != b.created:
			return a.created > b.created
		return String(a.id) < String(b.id))
	return out

func world_meta(id: String) -> Dictionary:
	if not _valid_id(id):
		return {}
	var m := read_atomic(world_dir(id) + META_FILE)
	if m.is_empty():
		return {}
	m["id"] = id                       # the folder is the truth
	for k in INT_KEYS:
		m[k] = int(m.get(k, 0))
	if not m.has("name") or String(m.name) == "":
		m["name"] = id
	if not m.has("planet_name") or String(m.planet_name) == "":
		m["planet_name"] = Names.planet_name(int(m.seed))
	return m

## Lane v021-names: the one rule for a world's shown name. The saved meta planet_name (the host's Reroll pick or a typed
## name; a guest gets it in the welcome's "world") wins; Names.planet_name(seed) is only the fallback for an old save
## or a host that sent none. UI/meta only: it never enters the sim, its hash or a lockstep checkpoint.
static func shown_planet(meta_name, seed: int) -> String:
	var n := clean_text(String(meta_name)) if meta_name != null else ""
	return n if n != "" else Names.planet_name(seed)

## Writes meta.json (all keys kept, unknown ones too). The world folder must exist.
func save_meta(meta: Dictionary) -> bool:
	var id := String(meta.get("id", ""))
	if not _valid_id(id) or not DirAccess.dir_exists_absolute(world_dir(id)):
		return false
	var m := meta.duplicate(true)
	m["version"] = META_VERSION
	return _write_atomic(world_dir(id) + META_FILE, JSON.stringify(m, "\t"))

## Writes a small JSON file so that a crash or a power cut at any moment leaves one that read_atomic can read: the new
## one goes to <path>.tmp, the one before it is kept as <path>.old. keep_old false (the lock): no .old.
## A .tmp that waits for a move that failed is the only copy of what it holds: it goes in place before it is written over.
static func _write_atomic(path: String, text: String, keep_old: bool = true) -> bool:
	var tmp := path + ".tmp"
	if keep_old and FileAccess.file_exists(tmp) and _json(path).is_empty() and not _json(tmp).is_empty() and not _swap_in(tmp, path):
		return false
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	if FileAccess.get_file_as_string(tmp) != text:   # (a full disk: the file that is there stays)
		return false
	return _swap_in(tmp, path) if keep_old else _move(tmp, path) == OK

## tmp becomes path, and what was there <path>.old. Never one rename over the old file: on Windows the engine removes that
## one first. The .old stays: a power cut later can still turn a file just written into zeros. So a file written moments
## ago never pushes out an .old that is safely on the disk (two writes come together at each save). When the last move
## fails, tmp stays and path may be gone (Windows: see above): read_atomic then reads the .tmp. The .old, which can be many
## writes older, is never put in its place.
static func _swap_in(tmp: String, path: String) -> bool:
	var old := path + ".old"
	if not _json(path).is_empty() and (_json(old).is_empty() or _now() - int(FileAccess.get_modified_time(path)) >= OLD_AFTER_S):
		if FileAccess.file_exists(old):
			_remove(old)
		if _move(path, old) != OK:
			return false
	return _move(tmp, path) == OK

static func _move(from: String, to: String) -> Error:
	return DirAccess.rename_absolute(from, to) if not gate.is_valid() or gate.call("move", from, to) else FAILED

static func _copy(from: String, to: String) -> Error:
	return DirAccess.copy_absolute(from, to) if not gate.is_valid() or gate.call("copy", from, to) else FAILED

static func _remove(path: String) -> Error:
	return DirAccess.remove_absolute(path) if not gate.is_valid() or gate.call("remove", path, "") else FAILED

## The JSON object _write_atomic wrote ({} = none, or unreadable). With that file missing or broken, a crash or a power
## cut came between: the new one, written to its end, waits as .tmp, or else the one before it as .old. Neither ever wins
## over a good file that is there.
static func read_atomic(path: String) -> Dictionary:
	for p in [path, path + ".tmp", path + ".old"]:
		var d := _json(p)
		if not d.is_empty():
			return d
	return {}

## The JSON object in a file, {} = none (no engine error on garbage).
static func _json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var j := JSON.new()
	return j.data if j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary else {}

static func slug(name: String) -> String:
	var s := ""
	var dash := false
	for c in name.strip_edges().to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			s += c
			dash = false
		elif not dash and s != "":
			s += "-"
			dash = true
	s = s.trim_suffix("-").left(32).trim_suffix("-")
	if s == "":
		s = "world"
	if RESERVED.has(s):
		s = "world-" + s
	return s

## Accented Latin letters -> their plain letter (the pixel font is ASCII only).
const _FOLD := {"a": "àáâãäåāăą", "c": "çćč", "d": "ďđ",
	"e": "èéêëēėęě", "g": "ğ", "i": "ìíîïīı",
	"l": "ł", "n": "ñńň", "o": "òóôõöøōő",
	"r": "ř", "s": "śšş", "t": "ť", "u": "ùúûüūůű",
	"y": "ýÿ", "z": "źżž"}
const _FOLD_PAIRS := {"ß": "ss", "æ": "ae", "Æ": "AE", "œ": "oe", "Œ": "OE"}

## Text the pixel font can draw: accented letters lose their accent, other glyphs the font lacks are
## dropped, runs of spaces collapse. Used on every stored world / planet name and on display (old saves).
static func clean_text(text: String) -> String:
	var out := ""
	for ch in text:
		if PixelFont.GLYPHS.has(ch):
			out += ch
		elif _FOLD_PAIRS.has(ch):
			out += _FOLD_PAIRS[ch]
		else:
			var low := ch.to_lower()
			var hit := ""
			for base in _FOLD:
				if String(_FOLD[base]).contains(low):
					hit = base.to_upper() if low != ch else base
					break
			out += hit if hit != "" else (" " if ch == "	" else "")
	while out.contains("  "):
		out = out.replace("  ", " ")
	return out.strip_edges()

## `name` made unique among the other worlds (case-insensitive): "Alpha" -> "Alpha (2)", "Alpha (3)"...
## `except_id` = the world being renamed (its own current name never counts as taken).
func unique_name(name: String, except_id: String = "") -> String:
	var taken := {}
	for m in list_worlds():
		if String(m.get("id", "")) != except_id:
			taken[String(m.get("name", "")).to_lower()] = true
	if not taken.has(name.to_lower()):
		return name
	var base := name
	var rx := RegEx.create_from_string(r"^(.*\S) \((\d+)\)$")   # "Alpha (2)" -> base "Alpha"
	var hit := rx.search(name)
	if hit != null:
		base = hit.get_string(1)
	var n := 2
	while taken.has(("%s (%d)" % [base, n]).to_lower()):
		n += 1
	return "%s (%d)" % [base, n]

func create_world(name: String, seed: int, difficulty: int, planet_name: String) -> Dictionary:
	name = clean_text(name)
	if name == "":
		name = "New World"
	name = unique_name(name)
	planet_name = clean_text(planet_name)
	if planet_name == "":
		planet_name = Names.planet_name(seed)
	var base := slug(name)
	var id := base
	var n := 2
	while DirAccess.dir_exists_absolute(world_dir(id)) or FileAccess.file_exists(root + id):
		id = "%s-%d" % [base, n]
		n += 1
	if DirAccess.make_dir_recursive_absolute(world_dir(id)) != OK:
		return {}
	var now := _now()
	var meta := {"version": META_VERSION, "id": id, "name": name, "planet_name": planet_name, "seed": seed,
		"difficulty": difficulty, "created": now, "last_played": now, "play_time": 0}
	if not save_meta(meta):
		return {}
	return meta

## Blank (after clean_text) is refused; a name another world uses gets a " (2)" suffix.
func rename_world(id: String, name: String) -> bool:
	name = clean_text(name)
	refused = "name"
	return name != "" and write_into(id, func() -> bool:
		var m := world_meta(id)
		if m.is_empty():
			return false
		m["name"] = unique_name(name, id)
		return save_meta(m))

## Lane bid-order: the title page writes into a world's folder only through this: `job` (true = written) runs under the
## world's lock and after a restore that was cut off half way is undone, as when the world is opened. A file written before
## that would be neither from before the restore nor from the backup, and the mix of both would stay (server_backup.gd).
## False, and nothing written, when another process has the world or the undoing can not be finished now (`refused` says which).
func write_into(id: String, job: Callable) -> bool:
	refused = "files"
	if not _valid_id(id) or not DirAccess.dir_exists_absolute(world_dir(id)):
		return false
	save_wait()
	var dir := world_dir(id)
	var lock = load("res://game/world_lock.gd")   # (both preload this file)
	var mine: bool = int(lock.read(dir).get("pid", 0)) == lock.me()
	if not mine and not lock.take(dir, "game").is_empty():
		refused = "held"
		return false
	var u: Dictionary = load("res://game/server_backup.gd").undo_restore(dir)
	if u.note != "":
		undo_notes[id] = u.note
	if u.error != "":
		push_warning("WorldStore '%s': %s" % [id, u.error])
	var ok: bool = u.error == "" and job.call()
	if not mine:
		lock.release(dir, "game")
	if ok:
		refused = ""
	return ok

## Lane small-7: under the world's lock too (which goes with the folder): a world another process has open stays whole.
## The folder leaves the list in one move, then its files go: nobody can open a half deleted world. It can not be moved
## (Windows: a file in it is open): nothing is deleted. Files that will not go now are gone after the next start (_init).
func delete_world(id: String) -> bool:
	refused = "files"
	if not _valid_id(id) or not DirAccess.dir_exists_absolute(world_dir(id)):
		return false
	save_wait()
	var lock = load("res://game/world_lock.gd")
	if not lock.take(world_dir(id), "game").is_empty():
		refused = "held"
		return false
	var gone := "%s%s%s%d-%d" % [root, id, DELETED, OS.get_process_id(), Time.get_ticks_usec()]
	if _move(root + id, gone) != OK:
		lock.release(world_dir(id), "game")
		refused = "held"
		return false
	_frac.erase(id)
	_backed.erase(id)
	_remove_tree(gone)
	refused = ""
	return true

static func _remove_tree(dir: String) -> bool:
	dir = dir if dir.ends_with("/") else dir + "/"
	for f in DirAccess.get_files_at(dir):
		if DirAccess.remove_absolute(dir + f) != OK:
			return false
	for d in DirAccess.get_directories_at(dir):
		if not _remove_tree(dir + d):
			return false
	return DirAccess.remove_absolute(dir) == OK

func add_play_time(id: String, seconds: float) -> void:
	var m := world_meta(id)
	if m.is_empty() or seconds <= 0.0:
		return
	var total: float = float(_frac.get(id, 0.0)) + seconds
	var whole := int(floor(total))
	_frac[id] = total - whole
	if whole > 0:
		m["play_time"] = int(m.play_time) + whole
		save_meta(m)

# --- Sim saves ------------------------------------------------------------------

## "" = ok. Writes world.tmp.json, checks it parses, keeps the old world.json as world.prev.json, then swaps.
func save_sim(id: String, sim, settings_version: int) -> String:
	save_wait()
	if world_meta(id).is_empty():
		return "no world '%s'" % id
	var job := _job(id, int(sim.day))
	return _landed(job, _write_save(world_dir(id), SaveSystem.to_json(sim, settings_version), job))

## save_sim with everything after the copy of the world on a thread of its own: the text, the file, the check, the swap
## and the day copy. "" = started; ask save_poll() each frame, or save_wait(), for how it went. A save still running is
## waited for first, so two never overlap. Only world files are touched on the thread: meta.json is written when it is
## collected, on the caller's thread.
func save_sim_start(id: String, sim, settings_version: int) -> String:
	save_wait()
	if world_meta(id).is_empty():
		return "no world '%s'" % id
	var d := SaveSystem.to_save_copy(sim, settings_version)   # the sim steps on while this is written
	_saving = _job(id, int(sim.day))
	_thread = Thread.new()
	if _thread.start(_write_copy.bind(world_dir(id), d, _saving)) == OK:
		return ""
	_thread = null   # no thread to be had: the old way
	return _landed(_saving, _write_save(world_dir(id), SaveSystem.to_text(d), _saving))

func save_busy() -> bool:
	return _thread != null

## {} while a started save runs (or there is none), else {id, error}: once for each started save.
func save_poll() -> Dictionary:
	return save_wait() if _thread != null and not _thread.is_alive() else {}

## Waits for a started save to land: {id, error}, or {} when none ran.
func save_wait() -> Dictionary:
	if _thread == null:
		return {}
	var got = _thread.wait_to_finish()   # (null when a script error ended the writer)
	_thread = null
	return {"id": _saving.id, "error": _landed(_saving, got)}

## day_copy: this save also makes the day's copy; copied: it did. in_place: the new world.json is there.
func _job(id: String, day: int) -> Dictionary:
	return {"id": id, "day": day, "day_copy": not (_backed.has(id) and int(_backed[id]) == day), "copied": false, "in_place": false,
		"tmp_only": _tmp_only.has(id), "stuck": _stuck.has(id)}

## got: what the writer gave back. No reason and no new file = it broke off.
func _landed(job: Dictionary, got) -> String:
	if not job.stuck:
		_stuck.erase(job.id)   # (the bad file is out of the way, whatever became of the save)
	if got is String and got != "":
		return got
	if not job.in_place:
		return "the save broke off before it was done"
	_tmp_only.erase(job.id)
	if job.copied:
		_backed[job.id] = job.day
	var m := world_meta(job.id)
	if not m.is_empty():
		m["last_played"] = _now()
		save_meta(m)
	return ""

static func _write_copy(dir: String, d: Dictionary, job: Dictionary) -> String:
	return _write_save(dir, SaveSystem.to_text(d), job)

## With job.stuck (world.json is there, load_sim could not read it) the bad file moves aside first. When it will not go,
## world.prev.json is the only good save in place: it is not touched, and the new save waits in world.tmp.json.
static func _write_save(dir: String, text: String, job: Dictionary) -> String:
	job.stuck = job.stuck and FileAccess.file_exists(dir + SAVE_FILE) and _move(dir + SAVE_FILE, dir + _unread_name(dir)) != OK
	if not _tmp_into_place(dir, bool(job.tmp_only)):
		return "the last save still waits in %s and can not be moved into place" % TMP_FILE
	var f := FileAccess.open(dir + TMP_FILE, FileAccess.WRITE)
	if f == null:
		return "cannot write %s (%s)" % [dir + TMP_FILE, error_string(FileAccess.get_open_error())]
	f.store_string(text)
	f.close()
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(dir + TMP_FILE)) != OK:
		return "save check failed (tmp file unreadable)"
	if job.stuck:
		return "%s is unreadable and can not be moved out of the way: this save waits in %s" % [SAVE_FILE, TMP_FILE]
	if FileAccess.file_exists(dir + SAVE_FILE):
		if FileAccess.file_exists(dir + PREV_FILE):
			_remove(dir + PREV_FILE)
		if _move(dir + SAVE_FILE, dir + PREV_FILE) != OK:
			return "cannot keep the previous save"
	if _move(dir + TMP_FILE, dir + SAVE_FILE) != OK:
		return "cannot move the new save into place"
	job.in_place = true
	if job.day_copy:
		job.copied = _backup_day(String(job.id), dir, int(job.day))
	return ""

## Before anything writes over world.tmp.json: with no world.json there (or, only: with one load_sim could not read), a whole
## save in it that is newer than world.prev.json is the world. It goes in place first, by a copy when it can not be moved
## (a virus scanner that holds it still lets it be read). false = it could not, and nothing may be written over it. With a
## world.json there this looks at no file's text.
static func _tmp_into_place(dir: String, only: bool = false) -> bool:
	if FileAccess.file_exists(dir + SAVE_FILE) and not only:
		return true
	if not FileAccess.file_exists(dir + TMP_FILE):
		return true
	var tick := _save_tick(dir + TMP_FILE)
	if tick < 0 or (not only and tick <= _save_tick(dir + PREV_FILE)):
		return true
	if FileAccess.file_exists(dir + SAVE_FILE) and _move(dir + SAVE_FILE, dir + _unread_name(dir)) != OK:
		return false
	if _move(dir + TMP_FILE, dir + SAVE_FILE) == OK:
		return true
	if _copy(dir + TMP_FILE, dir + COPY_FILE) == OK and _save_tick(dir + COPY_FILE) == tick \
			and _move(dir + COPY_FILE, dir + SAVE_FILE) == OK:
		return true
	if FileAccess.file_exists(dir + COPY_FILE):
		_remove(dir + COPY_FILE)
	return false

## A name no kept file has yet (on Windows a move over one would take it away first).
static func _unread_name(dir: String) -> String:
	var n := _now()
	while FileAccess.file_exists(dir + "world.unread-%d.json" % n):
		n += 1
	return "world.unread-%d.json" % n

## After a landed save: copies world.json to world.day<N>.json (overwriting) the first time this store saves world id
## on day N, then deletes every world.day<N>.json but the KEEP_DAYS highest N. Never fails the save: a problem is a
## push_warning (and the copy is retried on the next save that day).
static func _backup_day(id: String, dir: String, day: int) -> bool:
	var err := DirAccess.copy_absolute(dir + SAVE_FILE, dir + "%s%d.json" % [BACKUP_PREFIX, day])
	if err != OK:
		push_warning("WorldStore '%s': day %d backup not written (%s)" % [id, day, error_string(err)])
		return false
	var found: Array = []   # [day, file name]
	for f in DirAccess.get_files_at(dir):
		var n := _backup_day_of(f)
		if n >= 0:
			found.append([n, f])
	if found.size() <= KEEP_DAYS:
		return true
	found.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	for i in range(KEEP_DAYS, found.size()):
		var gone := String(found[i][1])
		if DirAccess.remove_absolute(dir + gone) != OK:
			push_warning("WorldStore '%s': old backup %s not deleted" % [id, gone])
	return true

## N for a file named exactly world.day<N>.json (N = 1-18 ASCII digits), else -1.
static func _backup_day_of(file: String) -> int:
	if not file.begins_with(BACKUP_PREFIX) or not file.ends_with(".json"):
		return -1
	var digits := file.substr(BACKUP_PREFIX.length(), file.length() - BACKUP_PREFIX.length() - 5)
	if digits.is_empty() or digits.length() > 18:
		return -1
	for c in digits:
		if c < "0" or c > "9":
			return -1
	return digits.to_int()

## "" = ok. world.json first; if it is missing or unreadable, world.prev.json. Never silent: after any load, load_note
## is "" (world.json loaded, nothing newer on disk) or the message the player must see (the previous save was used,
## or a newer save never landed). Newer files are never overwritten: an unreadable world.json is moved aside to
## world.unread-<unix>.json and a leftover world.tmp.json (a save that failed before its swap) to
## world.unsaved-<unix>.json when it is newer than what loaded, both kept in the world folder (the next save would otherwise rotate the bad
## world.json over the good world.prev.json and write over the tmp). A save that was cut off between its two renames left no
## world.json: a world.tmp.json that loads and is newer than world.prev.json is the world, and becomes world.json. So is one
## that loads when neither of the other two does.
func load_sim(id: String, sim) -> String:
	load_note = ""
	save_wait()
	if not _valid_id(id):
		return "bad world id"
	var dir := world_dir(id)
	_tmp_only.erase(id)
	_stuck.erase(id)
	if not FileAccess.file_exists(dir + SAVE_FILE) and _save_tick(dir + TMP_FILE) > _save_tick(dir + PREV_FILE) \
			and _load_checked(dir + TMP_FILE, sim) == "":
		_tmp_into_place(dir)   # (it can not be: the next save tries again before it writes)
		load_note = "The last save was cut off: loaded what it had written (day %d)." % int(sim.day)
		push_warning("WorldStore '%s': %s" % [id, load_note])
		return ""
	var err := _load_checked(dir + SAVE_FILE, sim)
	var notes: Array = []
	if err != "":
		var err2 := _load_checked(dir + PREV_FILE, sim)
		if err2 != "":
			if _load_checked(dir + TMP_FILE, sim) != "":
				return "%s; previous save: %s" % [err, err2]
			notes.append("The last save was cut off: loaded what it had written (day %d)." % int(sim.day))
			if FileAccess.file_exists(dir + SAVE_FILE):
				notes.append(_keep_aside(dir, SAVE_FILE, _unread_name(dir), "Bad file"))
			if FileAccess.file_exists(dir + SAVE_FILE) or not _tmp_into_place(dir, true):
				_tmp_only[id] = true
			load_note = " ".join(notes)
			push_warning("WorldStore '%s': %s" % [id, load_note])
			return ""
		var why := "missing" if not FileAccess.file_exists(dir + SAVE_FILE) else "unreadable (%s)" % err.get_slice(" at ", 0)
		notes.append("Latest save %s: loaded the one before it (day %d)." % [why, int(sim.day)])
		if FileAccess.file_exists(dir + SAVE_FILE):
			notes.append(_keep_aside(dir, SAVE_FILE, _unread_name(dir), "Bad file"))
			if FileAccess.file_exists(dir + SAVE_FILE):
				_stuck[id] = true
	# A leftover tmp newer than what loaded is a save that never landed (an older or unparseable one is
	# a failed write the save already reported; the next save writes over it).
	if FileAccess.file_exists(dir + TMP_FILE) and _save_tick(dir + TMP_FILE) > int(sim.tick):
		notes.append(_keep_aside(dir, TMP_FILE, "world.unsaved-%d.json" % _now(), "An unfinished newer save"))
	load_note = " ".join(notes)
	if load_note != "":
		push_warning("WorldStore '%s': %s" % [id, load_note])
	return ""

## Moves dir/file to dir/kept (a copy if the move fails) and says where it went, for load_note.
static func _keep_aside(dir: String, file: String, kept: String, what: String) -> String:
	if _move(dir + file, dir + kept) == OK:
		return "%s kept as %s." % [what, kept]
	if _copy(dir + file, dir + kept) == OK:
		return "%s copied to %s." % [what, kept]
	return "%s (%s) could not be kept: copy it out of the world folder before saving." % [what, file]

## The sim tick inside a save file, or -1 (missing / not a save).
static func _save_tick(path: String) -> int:
	if not FileAccess.file_exists(path):
		return -1
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or typeof(j.data) != TYPE_DICTIONARY:
		return -1
	var s = (j.data as Dictionary).get("sim")
	return int((s as Dictionary).get("tick", -1)) if s is Dictionary else -1

## Pre-checks the JSON with a JSON instance (no engine error on garbage) before handing it to SaveSystem.
static func _load_checked(path: String, sim) -> String:
	if not FileAccess.file_exists(path):
		return "no save at %s" % path
	var text := FileAccess.get_file_as_string(path)
	var j := JSON.new()
	if j.parse(text) != OK or typeof(j.data) != TYPE_DICTIONARY:
		return "corrupt save at %s" % path
	return SaveSystem.from_json(text, sim)

# --- Stage-1B saves -> worlds ------------------------------------------------------

## Turns user://saves/quick.json + auto_0..2.json into worlds (one per distinct seed, newest file wins),
## then moves every migrated file into saves_dir/migrated/ (never deleted). Idempotent. Returns worlds created.
func migrate_legacy(saves_dir: String = "user://saves/") -> int:
	saves_dir = saves_dir if saves_dir.ends_with("/") else saves_dir + "/"
	var groups := {}           # seed string -> Array of {path, text, saved_at, difficulty}
	for fname in LEGACY_FILES:
		var path: String = saves_dir + fname
		if not FileAccess.file_exists(path):
			continue
		var text := FileAccess.get_file_as_string(path)
		var j := JSON.new()
		if j.parse(text) != OK or typeof(j.data) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = j.data
		if d.get("format", "") != SaveSystem.SAVE_FORMAT or typeof(d.get("sim")) != TYPE_DICTIONARY:
			continue
		var info: Dictionary = d.get("info", {}) if typeof(d.get("info")) == TYPE_DICTIONARY else {}
		var s: Dictionary = d.sim
		var seed_s := str(info.get("seed", s.get("seed", "0")))
		var diff := int(info.get("difficulty", s.get("difficulty", 1)))
		var at := int(d.get("saved_at", FileAccess.get_modified_time(path)))
		if not groups.has(seed_s):
			groups[seed_s] = []
		groups[seed_s].append({"path": path, "text": text, "saved_at": at, "difficulty": diff})
	var seeds := groups.keys()
	seeds.sort_custom(func(a, b) -> bool: return _newest(groups[a]).saved_at > _newest(groups[b]).saved_at)
	var made := 0
	for seed_s in seeds:
		var best: Dictionary = _newest(groups[seed_s])
		var seed := int(String(seed_s).to_int())
		var wname := "Landing (from 1B)" if made == 0 else "Landing %d (from 1B)" % (made + 1)
		var meta := create_world(wname, seed, int(best.difficulty), Names.planet_name(seed))
		if meta.is_empty():
			continue
		var f := FileAccess.open(world_dir(meta.id) + SAVE_FILE, FileAccess.WRITE)
		if f == null:
			delete_world(meta.id)
			continue
		f.store_string(best.text)
		f.close()
		meta["created"] = int(best.saved_at)
		meta["last_played"] = int(best.saved_at)
		save_meta(meta)
		made += 1
		DirAccess.make_dir_recursive_absolute(saves_dir + "migrated/")
		for e in groups[seed_s]:
			var src: String = e.path
			var dst := saves_dir + "migrated/" + src.get_file()
			var k := 2
			while FileAccess.file_exists(dst):
				dst = saves_dir + "migrated/" + src.get_file().get_basename() + "_%d.json" % k
				k += 1
			DirAccess.rename_absolute(src, dst)
	return made

static func _newest(entries: Array) -> Dictionary:
	var best: Dictionary = entries[0]
	for e in entries:
		if int(e.saved_at) > int(best.saved_at):
			best = e
	return best
