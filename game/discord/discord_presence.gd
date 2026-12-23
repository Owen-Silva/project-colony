extends Node
## Autoload "DiscordPresence": shows "Playing Project Colony" on the player's Discord (Rich Presence), with a
## details line ("In the menus" / "Day 12 · 34 colonists"), the time since the world loaded and the sprout art.
## Transport and protocol: game/discord/discord_ipc.gd. Opt-out: Options > "Show on Discord" (ui/settings.gd
## discord_on()). Off in headless runs (tests, bench, cloud) and when Discord is not running (silent, retried
## every minute). Reads the game state once a second from the main scene (game/main.gd: playing, sim, settings);
## nothing in the game calls this node.

const Ipc = preload("res://game/discord/discord_ipc.gd")
const MeView = preload("res://game/me_view.gd")

## The Discord application "Project Colony" (public id, not a secret). Its art asset key is IMAGE_KEY.
const APP_ID := "1580014381390102581"
const IMAGE_KEY := "sprout"
const CHECK_MS := 1000              # how often the game state is read (sending is limited by the client)

var client                          # Ipc.Client, null when presence is off for this run
var _launch_s := 0                  # unix seconds the game started (menus' elapsed time)
var _world_key := 0                 # instance id of the sim being shown (a new one = a newly loaded world)
var _world_start_s := 0
var _next_check := 0

func _ready() -> void:
	_launch_s = int(Time.get_unix_time_from_system())
	if not active_for_run():
		set_process(false)
		return
	client = Ipc.Client.new(APP_ID, Ipc.default_connector())

## Presence needs a real window and an application id; headless runs never touch Discord.
static func active_for_run() -> bool:
	return APP_ID != "" and DisplayServer.get_name() != "headless" and not Engine.is_editor_hint()

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if now >= _next_check:
		_next_check = now + CHECK_MS
		client.want(desired(get_tree().current_scene))
	client.tick(now)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if client != null:
			client.disconnect_now()

## The short line under "Project Colony". playing = in a world.
static func details_text(playing: bool, day: int, colonists: int) -> String:
	if not playing:
		return "In the menus"
	if colonists < 0:
		return "Day %d" % day        # no colony on this world
	return "Day %d · %d colonist%s" % [day, colonists, "" if colonists == 1 else "s"]

static func _pop(c) -> int:
	return int(c.population()) if c != null else -1

static func activity(details: String, start_s: int) -> Dictionary:
	return {
		"details": details,
		"timestamps": {"start": start_s},
		"assets": {"large_image": IMAGE_KEY, "large_text": "Project Colony"},
	}

## MP-VIEW: the second line in a shared world ("Playing with 2 friends"); friends = other present players.
static func friends_text(friends: int) -> String:
	return "Playing with %d friend%s" % [friends, "" if friends == 1 else "s"]

## Other players whose hero is in the world (offline ones are not company).
static func friends_present(sim, me: int) -> int:
	var n := 0
	for pid in sim.players.size():
		if pid != me and MeView.present(sim, pid):
			n += 1
	return n

## What Discord should show for this main scene (null = show nothing: opted out, or no game scene).
func desired(main: Node) -> Variant:
	if main == null or not ("playing" in main):
		return null
	var st = main.get("settings")
	if st != null and st.has_method("discord_on") and not st.discord_on():
		return null
	var sim = main.get("sim")
	var playing := bool(main.playing) and sim != null
	if not playing:
		_world_key = 0
		return activity(details_text(false, 0, 0), _launch_s)
	var key: int = sim.get_instance_id()
	if key != _world_key:
		_world_key = key
		_world_start_s = int(Time.get_unix_time_from_system())
	if sim.get("players") != null and MeView.is_mp(sim):
		# MP-VIEW: MY colony's numbers, plus who I am playing with. Single player keeps the line below.
		var mv = main.get("me")
		var me: int = int(mv) if mv != null else 0
		var a := activity(details_text(true, int(sim.day), _pop(MeView.colony(sim, me))), _world_start_s)
		a["state"] = friends_text(friends_present(sim, me))
		return a
	return activity(details_text(true, int(sim.day), _pop(sim.colony)), _world_start_s)
