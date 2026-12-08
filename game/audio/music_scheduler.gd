extends RefCounted
## Minecraft-style music schedule: pure logic on real seconds, no nodes (game/audio/music.gd drives it).
## In a world: the first song starts FIRST_DELAY_MIN..MAX s after the world loads; after each song a random
## GAP_MIN..MAX s of quiet, then another song, never the same one twice in a row. Out of a world: nothing.
## The next song is picked when the wait starts, so the player can load it in the background before it is due.

const FIRST_DELAY_MIN := 20.0
const FIRST_DELAY_MAX := 60.0
const GAP_MIN := 90.0
const GAP_MAX := 240.0

enum State { OFF, WAITING, PLAYING }

var state: int = State.OFF
var countdown := 0.0       # real seconds left before `next` starts (WAITING only)
var last := -1             # the song started most recently (-1: none yet); kept across worlds
var next := -1             # the song due when the countdown ends (WAITING only)
var count := 0             # number of songs
var rng := RandomNumberGenerator.new()

## `seed_value` 0 = random; tests pass a fixed seed.
func _init(song_count: int, seed_value: int = 0) -> void:
	count = song_count
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()

## A world was loaded or started: wait FIRST_DELAY_MIN..MAX s for the first song.
func enter_world() -> void:
	_wait(rng.randf_range(FIRST_DELAY_MIN, FIRST_DELAY_MAX))

## Back to the title screen (or quitting): no song is due.
func leave_world() -> void:
	state = State.OFF
	countdown = 0.0
	next = -1

## The current song ended (or was skipped): wait GAP_MIN..MAX s for the next one.
func song_finished() -> void:
	if state == State.PLAYING:
		_wait(rng.randf_range(GAP_MIN, GAP_MAX))

## Advance by `dt` real seconds. Returns the song index to start now, or -1.
func tick(dt: float) -> int:
	if state != State.WAITING:
		return -1
	countdown -= dt
	if countdown > 0.0:
		return -1
	state = State.PLAYING
	countdown = 0.0
	last = next
	next = -1
	return last

## A random song that is not `last` (any song when there is no last one).
func pick_next() -> int:
	if count <= 0:
		return -1
	if count == 1:
		return 0
	if last < 0 or last >= count:
		return rng.randi_range(0, count - 1)
	var i := rng.randi_range(0, count - 2)
	return i + 1 if i >= last else i

func _wait(secs: float) -> void:
	if count <= 0:
		state = State.OFF
		return
	state = State.WAITING
	countdown = secs
	next = pick_next()
