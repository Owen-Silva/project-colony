extends RefCounted
## Finds and instances home-screen designs. A design is res://ui/home/designs/<id>/design.tscn whose root
## emits singleplayer_pressed / options_pressed / quit_pressed and has `planet_name` + `version_text`
## (contract: ~/.claude/engineering/project-colony/home-designs/BASE.md). "basic" is the built-in fallback.

const DESIGNS_DIR := "res://ui/home/designs/"
const BASIC := "res://ui/home/basic_home.tscn"
const SIGNALS := ["singleplayer_pressed", "options_pressed", "quit_pressed"]

static func design_path(id: String) -> String:
	return BASIC if id == "basic" else DESIGNS_DIR + id + "/design.tscn"

## "basic" first, then every designs/<id>/ folder holding a design.tscn, sorted.
static func list_designs() -> Array:
	var out: Array = ["basic"]
	if not DirAccess.dir_exists_absolute(DESIGNS_DIR):
		return out
	var ids: Array = []
	for d in DirAccess.get_directories_at(DESIGNS_DIR):
		if ResourceLoader.exists(DESIGNS_DIR + d + "/design.tscn"):
			ids.append(d)
	ids.sort()
	out.append_array(ids)
	return out

## First real design if any, else "basic".
static func default_design() -> String:
	var l := list_designs()
	return l[1] if l.size() > 1 else "basic"

## Display name for the Options picker: "valley_dawn" -> "Valley Dawn".
static func display_name(id: String) -> String:
	return "Basic (built-in)" if id == "basic" else id.replace("-", "_").capitalize()

## The instanced design root (meta "design_id" = the id actually loaded). Falls back to basic when the id
## is missing, fails to load or instance, or lacks the contract signals.
static func load_design(id: String) -> Node:
	if id != "basic" and id != "" and not id.contains("/") and not id.contains(".."):
		var n := _try(design_path(id))
		if n != null:
			n.set_meta("design_id", id)
			return n
	var b := _try(BASIC)
	if b == null:
		b = Control.new()           # never happens unless the repo is broken; keeps the menu alive
		for s in SIGNALS:
			b.add_user_signal(s)
	b.set_meta("design_id", "basic")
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
