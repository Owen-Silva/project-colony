extends SceneTree
## Real Discord check (no window): connects to the running Discord app, shows the presence for ~20 s, clears it.
## <console exe> --headless --path . -s tools/discord_check.gd     → "DISCORD: READY as <user>" or why not.
## `-- --base=NAME-ipc-` aims it at another pipe/socket name (a stand-in server) instead of discord-ipc-.
## Uses the same IPC client and the same constants as the game (game/discord/).

const Ipc = preload("res://game/discord/discord_ipc.gd")
const Presence = preload("res://game/discord/discord_presence.gd")
const HOLD_MS := 20000

var c
var t0 := 0
var ready_at := -1
var cleared := false

func _init() -> void:
	var base := "discord-ipc-"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--base="):
			base = a.trim_prefix("--base=")
	c = Ipc.Client.new(Presence.APP_ID, Ipc.default_connector(base))
	c.want(Presence.activity("Discord check (headless)", int(Time.get_unix_time_from_system())))
	t0 = Time.get_ticks_msec()
	print("DISCORD: app id %s, image %s" % [Presence.APP_ID, Presence.IMAGE_KEY])

func _process(_d: float) -> bool:
	var now := Time.get_ticks_msec()
	c.tick(now)
	if ready_at < 0 and c.is_ready():
		ready_at = now
		print("DISCORD: READY as %s after %d ms" % [c.ready_user if c.ready_user != "" else "?", now - t0])
	if ready_at < 0 and c.state == Ipc.Client.IDLE and c.connects > 0:
		print("DISCORD: not connected (%s). Is the Discord desktop app running?" % (c.last_error if c.last_error != "" else "no discord-ipc pipe/socket"))
		return true
	if ready_at >= 0 and now - ready_at >= HOLD_MS:
		print("DISCORD: sends=%d, last error='%s'; clearing" % [c.sends, c.last_error])
		c.want(null)
		c.tick(now)
		print("DISCORD: cleared and closed")
		return true
	if now - t0 > HOLD_MS + 15000:
		print("DISCORD: timed out (state %d, %s)" % [c.state, c.last_error])
		return true
	return false
