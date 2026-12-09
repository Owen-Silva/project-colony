extends RefCounted
## Player settings, persisted to user://settings.cfg. Not part of the sim.

const PATH := "user://settings.cfg"
const VERSION := 1
const FPS_CAPS := [0, 60, 120, 144]   # 0 = uncapped
const MUSIC_BUS := "Music"            # default_bus_layout.tres (music_bus_index() adds it if missing)
const MUSIC_DEFAULT := 70             # 0..100; 0 = silent (the bus is muted and no song is decoded)
const SFX_BUS := "SFX"                # lane qol-alerts: done-alert chimes (default_bus_layout.tres; sfx_bus_index() adds it)
const SFX_DEFAULT := 70
const ALERT_KINDS := ["research", "building", "milestone", "trade"]   # game/alerts.gd; Options switches

var fps_cap := 0
var vsync := false
var music_volume := MUSIC_DEFAULT
var sfx_volume := SFX_DEFAULT         # 0..100; 0 = the SFX bus is muted and no chime plays
var alerts := {"research": true, "building": true, "milestone": true, "trade": true}   # done alerts per kind
var death_waypoint := true            # a "Last knocked out" waypoint where the hero went down (main.gd reads it)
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
	sfx_volume = clampi(int(cf.get_value("audio", "sfx_volume", SFX_DEFAULT)), 0, 100)
	for k in ALERT_KINDS:
		alerts[k] = bool(cf.get_value("alerts", k, true))
	death_waypoint = bool(cf.get_value("gameplay", "death_waypoint", true))

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("meta", "version", VERSION)
	cf.set_value("display", "fps_cap", fps_cap)
	cf.set_value("display", "vsync", vsync)
	cf.set_value("audio", "music_volume", music_volume)
	cf.set_value("audio", "sfx_volume", sfx_volume)
	for k in ALERT_KINDS:
		cf.set_value("alerts", k, bool(alerts.get(k, true)))
	cf.set_value("gameplay", "death_waypoint", death_waypoint)
	cf.save(path)

func apply() -> void:
	Engine.max_fps = fps_cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	apply_audio()

## Music and SFX volume onto their buses (live; the Options sliders call this alone).
func apply_audio() -> void:
	var bi := music_bus_index()
	AudioServer.set_bus_volume_db(bi, music_db(music_volume))
	AudioServer.set_bus_mute(bi, music_volume <= 0)
	var si := sfx_bus_index()
	AudioServer.set_bus_volume_db(si, music_db(sfx_volume))
	AudioServer.set_bus_mute(si, sfx_volume <= 0)

## Is the done alert for this kind switched on? (Unknown kinds: on.)
func alert_on(kind: String) -> bool:
	return bool(alerts.get(kind, true))

## Slider 0..100 -> bus dB. Squared so the slider feels even to the ear: 70 = -6.2 dB, 50 = -12 dB, 10 = -40 dB.
static func music_db(v: int) -> float:
	var f := clampf(float(v) / 100.0, 0.0, 1.0)
	return linear_to_db(maxf(f * f, 0.00001))

## The Music bus index; adds the bus (sending to Master) if the bus layout did not load.
static func music_bus_index() -> int:
	return _bus_index(MUSIC_BUS)

## The SFX bus index (lane qol-alerts); adds the bus (sending to Master) if the layout lacks it.
static func sfx_bus_index() -> int:
	return _bus_index(SFX_BUS)

static func _bus_index(bus_name: String) -> int:
	var bi := AudioServer.get_bus_index(bus_name)
	if bi < 0:
		AudioServer.add_bus()
		bi = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bi, bus_name)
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
