extends RefCounted
## Player settings, persisted to user://settings.cfg. Not part of the sim.

const PATH := "user://settings.cfg"
const VERSION := 2                    # 2 = lane sfx: master + per-group sound volume and mute (v1 sfx_volume -> ui)
const FPS_CAPS := [0, 60, 120, 144]   # 0 = uncapped
const MUSIC_BUS := "Music"            # default_bus_layout.tres (music_bus_index() adds it if missing)
const MUSIC_DEFAULT := 70             # 0..100; 0 = silent (the bus is muted and no song is decoded)
const MASTER_DEFAULT := 100
## Sound groups (lane sfx): each has its own bus under Master, a volume 0..100 and a mute switch (Options > Sound).
const GROUPS := ["ui", "actions", "ambience", "creatures", "citizens"]
const GROUP_BUS := {"ui": "UI", "actions": "Actions", "ambience": "Ambience", "creatures": "Creatures", "citizens": "Citizens"}
const GROUP_LABEL := {"ui": "Interface", "actions": "Hero actions", "ambience": "Ambience", "creatures": "Creatures", "citizens": "Citizens"}
const GROUP_DEFAULT := {"ui": 70, "actions": 80, "ambience": 60, "creatures": 70, "citizens": 50}
const SFX_BUS := "UI"                 # lane qol-alerts' done-alert chimes now play on the UI group's bus
const SFX_DEFAULT := 70               # = GROUP_DEFAULT.ui
const ALERT_KINDS := ["research", "building", "milestone", "trade"]   # game/alerts.gd; Options switches

var fps_cap := 0
var vsync := false
var master_volume := MASTER_DEFAULT
var master_mute := false
var music_volume := MUSIC_DEFAULT
var music_mute := false
var volumes := GROUP_DEFAULT.duplicate()            # group -> 0..100 (0 = that bus is muted)
var mutes := {"ui": false, "actions": false, "ambience": false, "creatures": false, "citizens": false}
## The old single "Sounds" volume (v1) = the UI group now; kept so v1 callers still work.
var sfx_volume: int:
	get:
		return int(volumes["ui"])
	set(v):
		volumes["ui"] = clampi(v, 0, 100)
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
	music_mute = bool(cf.get_value("audio", "music_mute", false))
	master_volume = clampi(int(cf.get_value("audio", "master_volume", MASTER_DEFAULT)), 0, 100)
	master_mute = bool(cf.get_value("audio", "master_mute", false))
	for g: String in GROUPS:
		volumes[g] = clampi(int(cf.get_value("audio", g + "_volume", GROUP_DEFAULT[g])), 0, 100)
		mutes[g] = bool(cf.get_value("audio", g + "_mute", false))
	# v1 files: one "Sounds" volume (the alert chimes) -> the Interface group
	if not cf.has_section_key("audio", "ui_volume") and cf.has_section_key("audio", "sfx_volume"):
		volumes["ui"] = clampi(int(cf.get_value("audio", "sfx_volume", SFX_DEFAULT)), 0, 100)
	for k in ALERT_KINDS:
		alerts[k] = bool(cf.get_value("alerts", k, true))
	death_waypoint = bool(cf.get_value("gameplay", "death_waypoint", true))

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("meta", "version", VERSION)
	cf.set_value("display", "fps_cap", fps_cap)
	cf.set_value("display", "vsync", vsync)
	cf.set_value("audio", "master_volume", master_volume)
	cf.set_value("audio", "master_mute", master_mute)
	cf.set_value("audio", "music_volume", music_volume)
	cf.set_value("audio", "music_mute", music_mute)
	for g: String in GROUPS:
		cf.set_value("audio", g + "_volume", int(volumes[g]))
		cf.set_value("audio", g + "_mute", bool(mutes[g]))
	for k in ALERT_KINDS:
		cf.set_value("alerts", k, bool(alerts.get(k, true)))
	cf.set_value("gameplay", "death_waypoint", death_waypoint)
	cf.save(path)

func apply() -> void:
	Engine.max_fps = fps_cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	apply_audio()

## Master, Music and every sound group onto their buses (live; the Options sliders call this alone). A bus is
## muted when its switch is off, its volume is 0 or the master is silent, so players can skip work on a muted bus.
func apply_audio() -> void:
	var master_off := master_mute or master_volume <= 0
	AudioServer.set_bus_volume_db(0, music_db(master_volume))
	AudioServer.set_bus_mute(0, master_off)
	var bi := music_bus_index()
	AudioServer.set_bus_volume_db(bi, music_db(music_volume))
	AudioServer.set_bus_mute(bi, master_off or music_mute or music_volume <= 0)
	for g: String in GROUPS:
		var gi := group_bus_index(g)
		AudioServer.set_bus_volume_db(gi, music_db(int(volumes[g])))
		AudioServer.set_bus_mute(gi, master_off or not group_on(g))

## The group's own switch and volume (not the master): is it meant to sound?
func group_on(g: String) -> bool:
	return not bool(mutes.get(g, false)) and int(volumes.get(g, 0)) > 0

## Does this group reach the speakers (master and the group both on)?
func group_audible(g: String) -> bool:
	return not master_mute and master_volume > 0 and group_on(g)

## Linear gain 0..1 a group ends at (master x group, both on the squared curve); 0 when muted. For tests and meters.
func group_gain(g: String) -> float:
	if not group_audible(g):
		return 0.0
	return db_to_linear(music_db(master_volume)) * db_to_linear(music_db(int(volumes[g])))

## Options > Sound rows by key: "master", "music" or a group. Volume 0..100.
func level(key: String) -> int:
	if key == "master":
		return master_volume
	if key == "music":
		return music_volume
	return int(volumes.get(key, 0))

func set_level(key: String, v: int) -> void:
	v = clampi(v, 0, 100)
	if key == "master":
		master_volume = v
	elif key == "music":
		music_volume = v
	elif volumes.has(key):
		volumes[key] = v

func muted(key: String) -> bool:
	if key == "master":
		return master_mute
	if key == "music":
		return music_mute
	return bool(mutes.get(key, false))

func set_muted(key: String, on: bool) -> void:
	if key == "master":
		master_mute = on
	elif key == "music":
		music_mute = on
	elif mutes.has(key):
		mutes[key] = on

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

## The alert chimes' bus (lane qol-alerts; now the UI group's bus); adds it if the layout lacks it.
static func sfx_bus_index() -> int:
	return _bus_index(SFX_BUS)

## A sound group's bus index ("ui", "actions", ...); adds the bus (sending to Master) if the layout lacks it.
static func group_bus_index(g: String) -> int:
	return _bus_index(String(GROUP_BUS.get(g, "UI")))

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
