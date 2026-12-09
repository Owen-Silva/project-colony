extends Node
## Background music (autoload "Music"), Minecraft style: calm songs now and then while you play, quiet gaps between.
## Schedule: game/audio/music_scheduler.gd (first song 20-60 s after a world loads, 90-240 s gaps, never the same
## song twice in a row). Fades in over FADE_IN_S, fades out over FADE_OUT_S when the world is left (and over a song's
## last FADE_OUT_S). Plays only in a world (main.gd `playing`), never on the title screen; keeps playing in the pause
## menu. Runs on real time: a Timer with ignore_time_scale ticks every POLL_S and measures real elapsed ms, so game
## speed (1x-3x) and pause change nothing (process_mode ALWAYS). No per-frame work outside the short fade tweens.
## Songs stream from OGG Vorbis on the "Music" bus (volume: ui/settings.gd, Options). The next song is loaded on a
## background thread during the gap, so starting it never stutters. A muted Music bus (volume 0) skips songs entirely:
## nothing is decoded. Credits: game/audio/music/CREDITS.md and the Options panel.
## Bench/test-only arg: --music-first=<seconds> overrides the first song's delay (e.g. 0 to measure a playing song).

const Scheduler = preload("res://game/audio/music_scheduler.gd")
const Settings = preload("res://ui/settings.gd")
const AudioExit = preload("res://game/audio/audio_exit.gd")

const SONGS := [
	"res://game/audio/music/solace.ogg",
	"res://game/audio/music/meadow_thoughts.ogg",
	"res://game/audio/music/november_snow.ogg",
	"res://game/audio/music/underwater_theme.ogg",
]
const FADE_IN_S := 3.0
const FADE_OUT_S := 2.0
const POLL_S := 0.5
const MAX_DT := 2.0          # a long hitch (loading a world) never fast-forwards the schedule by more than this

var songs: Array = SONGS
var scheduler
var player: AudioStreamPlayer
var auto_poll := true        # tests set false before add_child and call poll() themselves
var world_fn := Callable()   # () -> bool; empty = the main scene's `playing`
var first_delay_override := -1.0
var current := -1            # index of the song playing now (-1: none)

var _timer: Timer
var _last_us := 0
var _in_world := false
var _fade := 0.0
var _ending := false         # the end-of-song fade has started
var _tween: Tween
var _streams := {}           # path -> AudioStream (the current and the next song only)
var _requested: Array = []   # paths with a background load in flight

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	scheduler = Scheduler.new(songs.size())
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if String(a).begins_with("--music-first="):
			first_delay_override = maxf(0.0, String(a).get_slice("=", 1).to_float())
	player = AudioStreamPlayer.new()
	player.name = "MusicPlayer"
	Settings.music_bus_index()            # makes the bus if the layout lacks it
	player.bus = StringName(Settings.MUSIC_BUS)
	player.volume_db = linear_to_db(0.0001)
	player.finished.connect(_on_finished)
	add_child(player)
	if auto_poll:
		_timer = Timer.new()
		_timer.wait_time = POLL_S
		_timer.ignore_time_scale = true
		_timer.timeout.connect(_on_timer)
		add_child(_timer)
		_timer.start()
	_last_us = Time.get_ticks_usec()

## Quit (or leaving the tree): stop the song and wait for the audio thread to drop it, so the song's .ogg is not
## "still in use at exit" (game/audio/audio_exit.gd). No wait when no song is playing.
func _exit_tree() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	AudioExit.stop_and_flush([player])

func _on_timer() -> void:
	var now := Time.get_ticks_usec()
	var dt := clampf(float(now - _last_us) / 1000000.0, 0.0, MAX_DT)
	_last_us = now
	poll(dt, _world_now())

func _world_now() -> bool:
	if world_fn.is_valid():
		return bool(world_fn.call())
	var s: Node = get_tree().current_scene if is_inside_tree() else null
	return s != null and "playing" in s and bool(s.playing)

## One scheduler step: `dt` real seconds passed, `in_world` = a world is running (not the title screen).
func poll(dt: float, in_world: bool) -> void:
	if not _requested.is_empty():
		_collect()
	if in_world != _in_world:
		_in_world = in_world
		if in_world:
			scheduler.enter_world()
			if first_delay_override >= 0.0:
				scheduler.countdown = first_delay_override
			_prefetch(scheduler.next)
		else:
			scheduler.leave_world()
			if player.playing:
				_fade_to(0.0, FADE_OUT_S, stop_now)
			else:
				stop_now()
	var idx: int = scheduler.tick(dt)
	if idx >= 0:
		_start(idx)
	elif current >= 0 and player.playing and not _ending and _in_world:
		var length := player.stream.get_length() if player.stream != null else 0.0
		if length > FADE_OUT_S * 2.0 and player.get_playback_position() >= length - FADE_OUT_S:
			_ending = true
			_fade_to(0.0, maxf(0.1, length - player.get_playback_position()))

func is_playing_song() -> bool:
	return current >= 0 and player != null and player.playing

## Stop at once (no fade) and drop every loaded song but the one due next.
func stop_now() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	current = -1
	_ending = false
	if player != null:
		player.stop()
		player.stream = null
	_set_fade(0.0)
	var keep: String = songs[scheduler.next] if scheduler != null and scheduler.next >= 0 else ""
	for p in _streams.keys():
		if p != keep:
			_streams.erase(p)

func _start(i: int) -> void:
	var bi := Settings.music_bus_index()
	if bi >= 0 and AudioServer.is_bus_mute(bi):
		# Music volume 0: count the song as played (the gap follows) without decoding anything.
		scheduler.song_finished()
		_prefetch(scheduler.next)
		return
	var s := _stream_for(i)
	if s == null:
		scheduler.song_finished()
		return
	if _tween != null:
		_tween.kill()
		_tween = null
	current = i
	_ending = false
	player.stream = s
	_set_fade(0.0)
	player.play()
	_fade_to(1.0, FADE_IN_S)

func _on_finished() -> void:
	if current < 0:
		return
	if _tween != null:
		_tween.kill()
		_tween = null
	current = -1
	_ending = false
	player.stream = null
	_set_fade(0.0)
	scheduler.song_finished()
	_prefetch(scheduler.next)

func _stream_for(i: int) -> AudioStream:
	var p: String = songs[i]
	_collect()
	var s: AudioStream = _streams.get(p)
	if s == null and _requested.has(p):
		_requested.erase(p)
		s = ResourceLoader.load_threaded_get(p) as AudioStream   # normally finished long ago (started during the wait)
	if s == null and ResourceLoader.exists(p):
		s = load(p) as AudioStream
	for k in _streams.keys():
		if k != p:
			_streams.erase(k)
	if s != null:
		_streams[p] = s
	return s

## Start loading song `i` on a background thread (no-op if loaded or already loading).
func _prefetch(i: int) -> void:
	if i < 0 or i >= songs.size():
		return
	var p: String = songs[i]
	if _streams.has(p) or _requested.has(p) or not ResourceLoader.exists(p):
		return
	if ResourceLoader.load_threaded_request(p) == OK:
		_requested.append(p)

## Pick up finished background loads (kept only while in a world: the title screen holds no song in memory).
func _collect() -> void:
	for p in _requested.duplicate():
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_requested.erase(p)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			var s = ResourceLoader.load_threaded_get(p)
			if _in_world and s is AudioStream:
				_streams[p] = s

func _set_fade(f: float) -> void:
	_fade = clampf(f, 0.0, 1.0)
	if player != null:
		player.volume_db = linear_to_db(maxf(_fade, 0.0001))

func _fade_to(target: float, secs: float, then: Callable = Callable()) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.set_ignore_time_scale(true)
	_tween.tween_method(_set_fade, _fade, target, secs)
	if then.is_valid():
		_tween.tween_callback(then)
