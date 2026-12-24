extends RefCounted
## Player settings, persisted to user://settings.cfg. Not part of the sim.

signal window_mode_changed   # Options > Display or F11 changed window_mode (the Options picker follows)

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
## v021-simp-title: Options > Display. "borderless" = DisplayServer.WINDOW_MODE_FULLSCREEN (no video mode change),
## "fullscreen" = WINDOW_MODE_EXCLUSIVE_FULLSCREEN. New players (no saved choice) start in borderless fullscreen.
const WINDOW_MODES := ["windowed", "borderless", "fullscreen"]
const WINDOW_MODE_NAMES := ["Windowed", "Borderless fullscreen", "Fullscreen"]
const WINDOW_MODE_DEFAULT := "borderless"
const WINDOWED_SIZE := Vector2i(1280, 720)   # Windowed with no earlier window size: 1280x720, centred
const WINDOWED_MIN := Vector2i(800, 450)     # never come back to a tiny window
## Real launches only: harnesses (-s scripts), tests, headless and any run with user args (`-- ...`) keep their window,
## unless they pass this user arg to opt in (tools/qa/simp_title_qa.gd).
const WINDOW_OPT_IN := "--window-mode-test"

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
var join_told := false                # first-hour: the building rule was told at the first join of a friend's world
var window_mode := WINDOW_MODE_DEFAULT   # one of WINDOW_MODES (Options > Display; F11 flips it)
var last_full := WINDOW_MODE_DEFAULT     # the fullscreen kind F11 returns to ("borderless" / "fullscreen")
var _win_size := Vector2i.ZERO           # the window's size before it went fullscreen (this run only)
var path := PATH                      # tests point this at a temp file

func load_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		return
	fps_cap = int(cf.get_value("display", "fps_cap", 0))
	if not FPS_CAPS.has(fps_cap):
		fps_cap = 0
	vsync = bool(cf.get_value("display", "vsync", false))
	window_mode = String(cf.get_value("display", "window_mode", WINDOW_MODE_DEFAULT))
	if not WINDOW_MODES.has(window_mode):
		window_mode = WINDOW_MODE_DEFAULT
	last_full = String(cf.get_value("display", "last_fullscreen", window_mode if window_mode != "windowed" else WINDOW_MODE_DEFAULT))
	if last_full != "borderless" and last_full != "fullscreen":
		last_full = WINDOW_MODE_DEFAULT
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
	join_told = bool(cf.get_value("hints", "join_told", false))

func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("meta", "version", VERSION)
	cf.set_value("display", "fps_cap", fps_cap)
	cf.set_value("display", "vsync", vsync)
	cf.set_value("display", "window_mode", window_mode)
	cf.set_value("display", "last_fullscreen", last_full)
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
	cf.set_value("hints", "join_told", join_told)
	cf.save(path)

func apply() -> void:
	Engine.max_fps = fps_cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	apply_audio()

# ---- Display (v021-simp-title): Windowed / Borderless fullscreen / Fullscreen. apply() never touches the window
# mode; main.gd calls apply_window_mode() at boot only when boot_window_mode() says this is a real launch, and the
# Options picker / F11 (a player's own action) call set_window_mode() / toggle_fullscreen().

## Is this a real game launch whose window the saved Display choice may change? Not headless, no -s/--script
## (harnesses, tests, tools), no user args after `--` (bench, shots, --no-title, servers); a harness opts in with
## WINDOW_OPT_IN.
static func boot_window_mode() -> bool:
	var user := Array(OS.get_cmdline_user_args())
	var ml := Engine.get_main_loop()
	if ml != null and ml.get_script() != null and not user.has(WINDOW_OPT_IN):
		return false                     # a -s harness / test script owns the SceneTree: never a real launch
	return boot_window_mode_for(DisplayServer.get_name(), Array(OS.get_cmdline_args()), user)

static func boot_window_mode_for(display: String, args: Array, user_args: Array) -> bool:
	if display == "headless":
		return false
	if user_args.has(WINDOW_OPT_IN):
		return true
	if not user_args.is_empty():
		return false
	for a in args:
		var s := String(a)
		if s == "-s" or s == "--script" or s.begins_with("--script=") or s == "--headless" or s == "--no-title" \
				or s == "--resolution" or s.begins_with("--resolution="):
			return false
	return true

static func mode_constant(m: String) -> int:
	match m:
		"windowed":
			return DisplayServer.WINDOW_MODE_WINDOWED
		"fullscreen":
			return DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	return DisplayServer.WINDOW_MODE_FULLSCREEN

## The saved mode's name for a live DisplayServer mode (maximized / minimized count as windowed).
static func mode_name(c: int) -> String:
	if c == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
		return "fullscreen"
	if c == DisplayServer.WINDOW_MODE_FULLSCREEN:
		return "borderless"
	return "windowed"

## Pick a Display mode (Options): remember it, apply it to the window and save.
func set_window_mode(m: String) -> void:
	if not WINDOW_MODES.has(m):
		return
	window_mode = m
	if m != "windowed":
		last_full = m
	apply_window_mode()
	save_cfg()
	window_mode_changed.emit()

## The fullscreen shortcut: F11 (no Ctrl/Alt/Meta), or Alt+Enter. Presses only, no key repeat.
static func is_fullscreen_key(e: InputEvent) -> bool:
	if not (e is InputEventKey) or not e.pressed or e.echo:
		return false
	var k := e as InputEventKey
	var code := k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
	if code == KEY_F11:
		return not (k.ctrl_pressed or k.alt_pressed or k.meta_pressed)
	return (code == KEY_ENTER or code == KEY_KP_ENTER) and k.alt_pressed and not (k.ctrl_pressed or k.meta_pressed or k.shift_pressed)

## F11 / Alt+Enter: Windowed <-> the last fullscreen kind; saved.
func toggle_fullscreen() -> void:
	set_window_mode(last_full if window_mode == "windowed" else "windowed")

## Put the main window in window_mode. Windowed comes back decorated at the size it had before fullscreen (or
## WINDOWED_SIZE), centred on its screen and never smaller than WINDOWED_MIN. No-op headless.
func apply_window_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var want := mode_constant(window_mode)
	var cur := DisplayServer.window_get_mode()
	if want == DisplayServer.WINDOW_MODE_WINDOWED:
		if cur == DisplayServer.WINDOW_MODE_WINDOWED or cur == DisplayServer.WINDOW_MODE_MAXIMIZED:
			return
		if cur != DisplayServer.WINDOW_MODE_MINIMIZED:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		var scr := DisplayServer.window_get_current_screen()
		var area := DisplayServer.screen_get_usable_rect(scr)
		var sz := _win_size if _win_size.x >= WINDOWED_MIN.x and _win_size.y >= WINDOWED_MIN.y else WINDOWED_SIZE
		if area.size.x > 0 and area.size.y > 0:          # fits the screen; WINDOWED_MIN unless the screen is smaller
			sz = sz.clamp(WINDOWED_MIN.min(area.size), area.size)
		DisplayServer.window_set_size(sz)
		if area.size.x > 0 and area.size.y > 0:
			DisplayServer.window_set_position(area.position + (area.size - sz) / 2)
		return
	if cur == want:
		return
	if cur == DisplayServer.WINDOW_MODE_WINDOWED:
		_win_size = DisplayServer.window_get_size()
	DisplayServer.window_set_mode(want)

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
