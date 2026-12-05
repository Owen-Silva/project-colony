extends RefCounted
## Player settings, persisted to user://settings.cfg. Not part of the sim.

const PATH := "user://settings.cfg"
const VERSION := 1
const FPS_CAPS := [0, 60, 120, 144]   # 0 = uncapped

var fps_cap := 0
var vsync := false

func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(PATH) != OK:
		return
	fps_cap = int(cf.get_value("display", "fps_cap", 0))
	if not FPS_CAPS.has(fps_cap):
		fps_cap = 0
	vsync = bool(cf.get_value("display", "vsync", false))

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("meta", "version", VERSION)
	cf.set_value("display", "fps_cap", fps_cap)
	cf.set_value("display", "vsync", vsync)
	cf.save(PATH)

func apply() -> void:
	Engine.max_fps = fps_cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
