extends RefCounted
## UI-only preferences, persisted to user://ui_prefs.cfg. Kept apart from ui/settings.gd (its save_cfg
## rewrites settings.cfg from scratch, so keys added there by others would be lost).

const PATH := "user://ui_prefs.cfg"
const VERSION := 1

var path := PATH
var home_design := ""     # "" = HomeLoader.default_design()
var minimap := true
var citizens := true      # lane cit-bal: new worlds land with self-running citizens (/citizens on|off sets it)
var jobs := false         # lane v021-J2: new worlds (and disk loads) get wage jobs and skills (/jobs on|off sets it)

func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		return
	home_design = str(cf.get_value("home", "design", ""))
	minimap = bool(cf.get_value("hud", "minimap", true))
	citizens = bool(cf.get_value("game", "citizens_new_worlds", true))
	jobs = bool(cf.get_value("game", "jobs_new_worlds", false))

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.load(path)             # keep keys we don't know about
	cf.set_value("meta", "version", VERSION)
	cf.set_value("home", "design", home_design)
	cf.set_value("hud", "minimap", minimap)
	cf.set_value("game", "citizens_new_worlds", citizens)
	cf.set_value("game", "jobs_new_worlds", jobs)
	cf.save(path)
