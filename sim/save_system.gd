extends RefCounted
## Versioned saves. Format: JSON object
##   { "format": "project-colony-save", "version": SAVE_VERSION, "settings_version": N,
##     "saved_at": unix, "sim": Sim.to_dict() }
## The world itself is never saved: it regenerates from the seed; "sim" carries the player's
## changes on top (sim.diffs) and the colony (sim.colony).
## v1 (foundation): hero only. v2: + colony, world diffs, difficulty, hero gathering.
## Older versions are migrated in _migrate(), never rejected.

const SAVE_FORMAT := "project-colony-save"
const SAVE_VERSION := 2
const QUICK_PATH := "user://saves/quick.json"

static func to_json(sim, settings_version: int) -> String:
	var d := {
		"format": SAVE_FORMAT, "version": SAVE_VERSION, "settings_version": settings_version,
		"saved_at": int(Time.get_unix_time_from_system()), "sim": sim.to_dict(),
	}
	return JSON.stringify(d, "\t")

## Returns "" on success, else an error message. sim is filled in place.
static func from_json(text: String, sim) -> String:
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return "not a JSON object"
	var d: Dictionary = parsed
	if d.get("format", "") != SAVE_FORMAT:
		return "wrong format tag"
	var v := int(d.get("version", 0))
	if v < 1 or v > SAVE_VERSION:
		return "unsupported save version %d (this build reads 1..%d)" % [v, SAVE_VERSION]
	d = _migrate(d, v)
	sim.from_dict(d["sim"])
	return ""

static func _migrate(d: Dictionary, from_version: int) -> Dictionary:
	if from_version < 2:
		# v1 had no colony or world changes: load as a fresh landing at the saved hero position.
		var s: Dictionary = d["sim"]
		s["colony"] = null
		s["diffs"] = []
		d["version"] = 2
	return d

static func save_file(path: String, sim, settings_version: int) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return "cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())]
	f.store_string(to_json(sim, settings_version))
	f.close()
	return ""

static func load_file(path: String, sim) -> String:
	if not FileAccess.file_exists(path):
		return "no save at %s" % path
	return from_json(FileAccess.get_file_as_string(path), sim)
