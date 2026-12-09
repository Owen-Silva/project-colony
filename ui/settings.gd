extends RefCounted
## Player settings, persisted to user://settings.cfg. Not part of the sim.

const PATH := "user://settings.cfg"
const VERSION := 1
const FPS_CAPS := [0, 60, 120, 144]   # 0 = uncapped
const MUSIC_BUS := "Music"            # default_bus_layout.tres (music_bus_index() adds it if missing)
const MUSIC_DEFAULT := 70             # 0..100; 0 = silent (the bus is muted and no song is decoded)

var fps_cap := 0
var vsync := false
var music_volume := MUSIC_DEFAULT
var path := PATH                      # tests point this at a temp file

func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		return
	fps_cap = int(cf.get_value("display", "fps_cap", 0))
	if not FPS_CAPS.has(fps_cap):
		fps_cap = 0
	vsync = bool(cf.get_value("display", "vsync", false))
	music_volume = clampi(int(cf.get_value("audio", "music_volume", MUSIC_DEFAULT)), 0, 100)

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("meta", "version", VERSION)
	cf.set_value("display", "fps_cap", fps_cap)
	cf.set_value("display", "vsync", vsync)
	cf.set_value("audio", "music_volume", music_volume)
	cf.save(path)

func apply() -> void:
	Engine.max_fps = fps_cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	apply_audio()

## Music volume onto the Music bus (live; the Options slider calls this alone).
func apply_audio() -> void:
	var bi := music_bus_index()
	AudioServer.set_bus_volume_db(bi, music_db(music_volume))
	AudioServer.set_bus_mute(bi, music_volume <= 0)

## Slider 0..100 -> bus dB. Squared so the slider feels even to the ear: 70 = -6.2 dB, 50 = -12 dB, 10 = -40 dB.
static func music_db(v: int) -> float:
	var f := clampf(float(v) / 100.0, 0.0, 1.0)
	return linear_to_db(maxf(f * f, 0.00001))

## The Music bus index; adds the bus (sending to Master) if the bus layout did not load.
static func music_bus_index() -> int:
	var bi := AudioServer.get_bus_index(MUSIC_BUS)
	if bi < 0:
		AudioServer.add_bus()
		bi = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bi, MUSIC_BUS)
		AudioServer.set_bus_send(bi, &"Master")
	return bi

# ---- Discord presence (lane discord): "Show on Discord", default ON. Its own one-key file next to settings.cfg
# (settings_discord.cfg) because save_cfg() rewrites settings.cfg from scratch; read lazily on first ask.
var _discord_on = null

func discord_path() -> String:
	return path.get_basename() + "_discord.cfg"

func discord_on() -> bool:
	if _discord_on == null:
		var cf := ConfigFile.new()
		_discord_on = cf.load(discord_path()) != OK or bool(cf.get_value("discord", "presence", true))
	return bool(_discord_on)

func set_discord_on(on: bool) -> void:
	_discord_on = on
	var cf := ConfigFile.new()
	cf.set_value("discord", "presence", on)
	cf.save(discord_path())
