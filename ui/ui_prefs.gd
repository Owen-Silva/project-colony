extends RefCounted
## UI-only preferences, persisted to user://ui_prefs.cfg. Kept apart from ui/settings.gd (its save_cfg
## rewrites settings.cfg from scratch, so keys added there by others would be lost).

const PATH := "user://ui_prefs.cfg"
const VERSION := 1
const GOALS_OPEN_MAX := 40      # worlds kept in goals_open (the newest)

var path := PATH
var home_design := ""     # "" = HomeLoader.default_design()
var minimap := true
var citizens := true      # lane cit-bal: new worlds land with self-running citizens (/citizens on|off sets it)
var jobs := false         # lane v021-J2: new worlds (and disk loads) get wage jobs and skills (/jobs on|off sets it)
var sleep_told := {}      # first-hour: world key -> Vector2i(nights the sleep hint came by itself there, day of the last one); game/sleep.gd stops at 3
var goals_open: Array = []  # playfix-1222: worlds whose folded goal cards were opened again (they never fold twice)

func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		return
	home_design = str(cf.get_value("home", "design", ""))
	minimap = bool(cf.get_value("hud", "minimap", true))
	citizens = bool(cf.get_value("game", "citizens_new_worlds", true))
	jobs = bool(cf.get_value("game", "jobs_new_worlds", false))
	var open: Variant = cf.get_value("hud", "goals_open", [])
	goals_open = (open as Array).slice(-GOALS_OPEN_MAX) if open is Array else []
	var told: Variant = cf.get_value("hud", "sleep_told", {})
	sleep_told = told if told is Dictionary else {}

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.load(path)             # keep keys we don't know about
	cf.set_value("meta", "version", VERSION)
	cf.set_value("home", "design", home_design)
	cf.set_value("hud", "minimap", minimap)
	cf.set_value("game", "citizens_new_worlds", citizens)
	cf.set_value("game", "jobs_new_worlds", jobs)
	cf.set_value("hud", "goals_open", goals_open.slice(-GOALS_OPEN_MAX))
	while sleep_told.size() > GOALS_OPEN_MAX:
		sleep_told.erase(sleep_told.keys()[0])   # the oldest world
	cf.set_value("hud", "sleep_told", sleep_told)
	cf.save(path)
