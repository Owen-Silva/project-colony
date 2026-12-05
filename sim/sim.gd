extends RefCounted
## The whole game state + the rules that advance it one fixed tick at a time.
## Never touches nodes, Input, or wall-clock time. Only Commands change it.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")

var seed: int = 0
var tick: int = 0
var world
var rng := RandomNumberGenerator.new()   # the only randomness source in the sim

# Hero, in fixed-point SUB units. x wraps to [0, WORLD_W_SUB).
var hero_x: int = 0
var hero_y: int = 0
var prev_x: int = 0      # position at the start of the last tick (for render interpolation)
var prev_y: int = 0
var move_dx: int = 0     # current movement intent, -1..1 per axis
var move_dy: int = 0

# Time controls are sim state too (set via commands) so they replay identically.
var paused: bool = false
var speed: int = 1

var _queue: Array = []   # pending command dictionaries, in arrival order

## Start a fresh world. spawn_x >= 0 picks the column to search for a landing spot (bench/tests).
func new_game(world_seed: int, spawn_x: int = -1) -> void:
	seed = world_seed
	tick = 0
	world = World.new(seed)
	rng.seed = _rng_seed(seed)
	var sx := spawn_x if spawn_x >= 0 else rng.randi_range(0, Defs.WORLD_W - 1)
	var sy := Defs.WORLD_H / 2 + rng.randi_range(-Defs.WORLD_H / 8, Defs.WORLD_H / 8)
	var spot := find_landing(sx, sy)
	hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	move_dx = 0
	move_dy = 0
	paused = false
	speed = 1
	_queue.clear()

static func _rng_seed(s: int) -> int:
	return (s * 2654435761 + 0x5bd1e995) & 0x7fffffffffff

## Nearest tile (square rings outward) whose 3x3 neighbourhood is all passable.
func find_landing(sx: int, sy: int) -> Vector2i:
	for r in 400:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(sx + ox, Defs.WORLD_W)
				var y := sy + oy
				if _clear3(x, y):
					return Vector2i(x, y)
	return Vector2i(posmod(sx, Defs.WORLD_W), sy)

func _clear3(x: int, y: int) -> bool:
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if not world.passable(x + ox, y + oy):
				return false
	return true

# --- Commands -------------------------------------------------------------------

func enqueue(cmd: Dictionary) -> void:
	_queue.append(cmd)

func pending_count() -> int:
	return _queue.size()

## Apply every queued command due at or before the current tick (late ones apply now).
## Called at the start of step(), and by the clock while paused so "unpause" can land.
func apply_due() -> void:
	if _queue.is_empty():
		return
	var keep: Array = []
	for cmd in _queue:
		if int(cmd.get("tick", 0)) <= tick:
			_apply(cmd)
		else:
			keep.append(cmd)
	_queue = keep

func _apply(cmd: Dictionary) -> void:
	match String(cmd.get("type", "")):
		"move":
			move_dx = clampi(int(cmd.get("dx", 0)), -1, 1)
			move_dy = clampi(int(cmd.get("dy", 0)), -1, 1)
		"pause":
			paused = bool(cmd.get("on", false))
		"speed":
			speed = clampi(int(cmd.get("value", 1)), 1, 3)
		_:
			push_warning("Sim: unknown command %s" % [cmd])

# --- Tick -----------------------------------------------------------------------

func step() -> void:
	apply_due()
	prev_x = hero_x
	prev_y = hero_y
	_move_hero()
	tick += 1

func _move_hero() -> void:
	if move_dx == 0 and move_dy == 0:
		return
	var v := Defs.HERO_SPEED if (move_dx == 0 or move_dy == 0) else Defs.HERO_SPEED_DIAG
	if move_dx != 0:
		_move_axis(move_dx * v, 0)
	if move_dy != 0:
		_move_axis(0, move_dy * v)

## Move along one axis as far as possible (up to amount) without overlapping impassable tiles.
func _move_axis(ax: int, ay: int) -> void:
	var amount := absi(ax + ay)
	var sx := signi(ax)
	var sy := signi(ay)
	if not hero_free(hero_x, hero_y) or hero_free(hero_x + ax, hero_y + ay):
		_set_hero(hero_x + ax, hero_y + ay)
		return
	var lo := 0
	var hi := amount
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if hero_free(hero_x + sx * mid, hero_y + sy * mid):
			lo = mid
		else:
			hi = mid
	_set_hero(hero_x + sx * lo, hero_y + sy * lo)

func _set_hero(x: int, y: int) -> void:
	hero_x = posmod(x, Defs.WORLD_W_SUB)
	hero_y = clampi(y, 0, Defs.WORLD_H_SUB - 1)

static func _fdiv(a: int, b: int) -> int:
	return (a - posmod(a, b)) / b

## True if the hero hitbox centred at (x, y) overlaps no impassable tile.
func hero_free(x: int, y: int) -> bool:
	var h := Defs.HERO_HALF
	var tx0 := _fdiv(x - h, Defs.SUB)
	var tx1 := _fdiv(x + h - 1, Defs.SUB)
	var ty0 := _fdiv(y - h, Defs.SUB)
	var ty1 := _fdiv(y + h - 1, Defs.SUB)
	for ty in range(ty0, ty1 + 1):
		for tx in range(tx0, tx1 + 1):
			if not world.passable(tx, ty):
				return false
	return true

func hero_tile() -> Vector2i:
	return Vector2i(hero_x / Defs.SUB, hero_y / Defs.SUB)

# --- State ----------------------------------------------------------------------

## Everything that defines the game state, in a fixed order (used by tests and saves).
func state_array() -> Array:
	return [seed, tick, hero_x, hero_y, prev_x, prev_y, move_dx, move_dy, paused, speed, rng.state, _queue.size()]

func state_hash() -> int:
	return hash(state_array())

## Plain-data snapshot. Big ints are strings because JSON numbers are doubles.
func to_dict() -> Dictionary:
	var q: Array = []
	for c in _queue:
		q.append(c.duplicate())
	return {
		"seed": str(seed), "tick": tick,
		"hero": [hero_x, hero_y], "prev": [prev_x, prev_y], "move": [move_dx, move_dy],
		"paused": paused, "speed": speed, "rng_state": str(rng.state), "queue": q,
	}

func from_dict(d: Dictionary) -> void:
	seed = String(d["seed"]).to_int()
	world = World.new(seed)
	rng.seed = _rng_seed(seed)
	rng.state = String(d["rng_state"]).to_int()
	tick = int(d["tick"])
	hero_x = int(d["hero"][0]); hero_y = int(d["hero"][1])
	prev_x = int(d["prev"][0]); prev_y = int(d["prev"][1])
	move_dx = int(d["move"][0]); move_dy = int(d["move"][1])
	paused = bool(d["paused"])
	speed = int(d["speed"])
	_queue.clear()
	for c in d.get("queue", []):
		var cmd: Dictionary = c.duplicate()
		cmd["tick"] = int(cmd.get("tick", 0))
		for k in ["dx", "dy", "value"]:
			if cmd.has(k):
				cmd[k] = int(cmd[k])
		_queue.append(cmd)
