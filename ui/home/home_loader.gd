extends RefCounted
## Finds and instances home-screen designs. A design is res://ui/home/designs/<id>/design.tscn whose root
## emits singleplayer_pressed / options_pressed / quit_pressed and has `planet_name` + `version_text`
## (contract: ~/.claude/engineering/project-colony/home-designs/BASE.md). basic_home.tscn is a hidden
## last-resort fallback only: it is never listed, never a default and never saved as a choice.

const DESIGNS_DIR := "res://ui/home/designs/"
const BASIC := "res://ui/home/basic_home.tscn"
const FALLBACK_ID := "basic"          # meta id of the hidden fallback; never listed or selectable
const PREFERRED_DEFAULT := "valley_dawn"
const SIGNALS := ["singleplayer_pressed", "options_pressed", "quit_pressed"]

static func design_path(id: String) -> String:
	return DESIGNS_DIR + id + "/design.tscn"

## Every designs/<id>/ folder holding a design.tscn, sorted. Never includes the hidden fallback.
static func list_designs() -> Array:
	var ids: Array = []
	if not DirAccess.dir_exists_absolute(DESIGNS_DIR):
		return ids
	for d in DirAccess.get_directories_at(DESIGNS_DIR):
		if d != FALLBACK_ID and ResourceLoader.exists(DESIGNS_DIR + d + "/design.tscn"):
			ids.append(d)
	ids.sort()
	return ids

## "valley_dawn" if present, else the first real design ("" only if the repo has no designs at all).
static func default_design() -> String:
	var l := list_designs()
	if l.has(PREFERRED_DEFAULT):
		return PREFERRED_DEFAULT
	return String(l[0]) if not l.is_empty() else ""

## A saved choice made valid: a listed design stays, anything else ("basic", missing, "") -> default.
static func resolve(id: String) -> String:
	return id if list_designs().has(id) else default_design()

## Display name for the Options picker: "valley_dawn" -> "Valley Dawn".
static func display_name(id: String) -> String:
	return id.replace("-", "_").capitalize()

## The instanced design root (meta "design_id" = the id actually loaded). An unlisted id maps to the
## default design; if that fails to load or instance, or lacks the contract signals, the hidden basic
## fallback is used (meta "design_id" = FALLBACK_ID).
static func load_design(id: String) -> Node:
	for cand in [resolve(id), default_design()]:
		if cand != "":
			var n := _try(design_path(cand))
			if n != null:
				n.set_meta("design_id", cand)
				return n
	var b := _try(BASIC)
	if b == null:
		b = Control.new()           # never happens unless the repo is broken; keeps the menu alive
		for s in SIGNALS:
			b.add_user_signal(s)
	b.set_meta("design_id", FALLBACK_ID)
	return b

static func _try(path: String) -> Node:
	if not ResourceLoader.exists(path):
		return null
	var ps = load(path)
	if not (ps is PackedScene):
		return null
	var n: Node = ps.instantiate()
	if n == null:
		return null
	for s in SIGNALS:
		if not n.has_signal(s):
			n.free()
			return null
	return n
