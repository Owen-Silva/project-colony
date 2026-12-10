extends RefCounted
## Quit-time audio teardown (game/audio/music.gd and game/alerts.gd call it from _exit_tree).
## A player still playing when the game quits leaves its playback in the AudioServer's list: the engine's own stop on
## tree exit only marks it, and the audio thread removes it on its next mix. At quit the engine tears down before that
## mix, so the playback (and the stream it holds, e.g. a song .ogg) outlives the resource check and Godot prints
## "N resources still in use at exit". stop_and_flush() stops the players itself and blocks until the audio thread has
## started two new mixes (the first one after the stop drops the playback; the second proves the first finished),
## capped at MAX_WAIT_MS. No wait when nothing was playing. Measured: ~170 ms on the headless (Dummy) driver.

const MAX_WAIT_MS := 500
const MIXES := 2

## Stops every player that has a playback and waits for the audio thread to drop them. Returns the ms waited,
## or -1 when nothing was playing (no wait).
static func stop_and_flush(players: Array) -> int:
	var stopped := false
	for p in players:
		# Any player kind: sfx.gd's positional sounds are AudioStreamPlayer2D (an `as AudioStreamPlayer` cast skipped
		# them). Validity first: a freed player cannot be cast or asked anything.
		if not is_instance_valid(p) or not (p is AudioStreamPlayer or p is AudioStreamPlayer2D or p is AudioStreamPlayer3D):
			continue
		# has_stream_playback, not `playing`: during tree exit `playing` already reads false while the playback is live.
		if p.has_stream_playback():
			p.stop()
			stopped = true
	if not stopped:
		return -1
	return wait_mixes(MIXES, MAX_WAIT_MS)

## Blocks until `n` new audio mixes have started (AudioServer.get_time_since_last_mix drops at each one) or `cap_ms`
## passed. Returns the ms waited.
static func wait_mixes(n: int, cap_ms: int) -> int:
	var t0 := Time.get_ticks_msec()
	var prev := AudioServer.get_time_since_last_mix()
	var seen := 0
	while seen < n and Time.get_ticks_msec() - t0 < cap_ms:
		OS.delay_usec(500)
		var s := AudioServer.get_time_since_last_mix()
		if s < prev:
			seen += 1
		prev = s
	return Time.get_ticks_msec() - t0
