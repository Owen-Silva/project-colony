extends RefCounted
## The whole game state + the rules that advance it one fixed tick at a time.
## Never touches nodes, Input, or wall-clock time. Only Commands change it.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Colony = preload("res://sim/colony.gd")
const Creatures = preload("res://sim/creatures.gd")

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

var difficulty: int = Defs.Difficulty.CHILL   # part B's new-game picker sets it (command "difficulty")
var colony                                    # sim/colony.gd: stockpile, buildings, colonists
var hero_gather: int = -1                     # tile key the hero is gathering by hand, -1 = none
var hero_work: int = 0                        # ticks spent on it

# Stage 1B: day/night, weather, hero health and combat, creatures, exploration.
var day_time: int = Defs.START_DAY_TIME   # ticks since sunrise, 0..DAY_TICKS-1
var day: int = 1
var storm_t: int = 0                      # ticks left of the current storm (0 = clear)
var storm_next: int = Defs.STORM_FIRST    # tick the next storm hits
var hero_hp: int = Defs.HERO_HP
var hero_down: int = 0                    # ticks until the knocked-out hero respawns (0 = up)
var hero_calm: int = 0                    # ticks since the hero last took damage
var hero_cold: int = 0                    # seconds the hero has been out in the night cold
var hero_cd: int = 0                      # ticks until the hero can swing again
var hero_swing: int = 0                   # ticks left of the current swing (view)
var attack_on: bool = false               # attack intent (held), from the "attack" command
var attack_id: int = 0                    # preferred target creature (0 = nearest in reach)
var game_over: bool = false               # Hard only: every colonist dead and the hero down
var explored := {}                        # chunk key -> true (map view)
var creatures                             # sim/creatures.gd
var events: Array = []                    # view-only messages for toasts (not saved, not hashed)

var _queue: Array = []   # pending command dictionaries, in arrival order

## Start a fresh world. spawn_x / spawn_y >= 0 pick where to search for a landing spot (bench/tests).
func new_game(world_seed: int, spawn_x: int = -1, spawn_y: int = -1) -> void:
	seed = world_seed
	tick = 0
	world = World.new(seed)
	rng.seed = _rng_seed(seed)
	var sx := spawn_x if spawn_x >= 0 else rng.randi_range(0, Defs.WORLD_W - 1)
	var sy := spawn_y if spawn_y >= 0 else Defs.WORLD_H / 2 + rng.randi_range(-Defs.WORLD_H / 8, Defs.WORLD_H / 8)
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
	hero_gather = -1
	hero_work = 0
	_reset_survival()
	colony = Colony.new(world, rng)
	colony.difficulty = difficulty
	colony.events = events
	colony.land(hero_tile())
	_reveal()

func _reset_survival() -> void:
	day_time = Defs.START_DAY_TIME
	day = 1
	storm_t = 0
	storm_next = Defs.STORM_FIRST
	hero_hp = Defs.HERO_HP
	hero_down = 0
	hero_calm = 0
	hero_cold = 0
	hero_cd = 0
	hero_swing = 0
	attack_on = false
	attack_id = 0
	game_over = false
	explored = {}
	creatures = Creatures.new()
	events.clear()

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

## A row near the middle of the map with open land across the seam (x = W-half .. half-1),
## for tests and the bench that need the colony right on the seam.
static func seam_row(w, half: int = 8, rows: int = 10) -> int:
	for y in range(Defs.WORLD_H / 2, Defs.WORLD_H - Defs.POLAR_BAND - 200):
		var ok := true
		for dy in rows:
			for x in range(-half, half):
				if not w.passable(x, y + dy):
					ok = false
					break
			if not ok:
				break
		if ok:
			return y + rows / 2
	return Defs.WORLD_H / 2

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
		"place":
			var kind := String(cmd.get("kind", ""))
			var x := int(cmd.get("x", 0))
			var y := int(cmd.get("y", 0))
			if placement_error(kind, x, y) == "":
				colony.place(kind, x, y)
		"cancel":
			colony.cancel(int(cmd.get("id", 0)))
		"workers":
			colony.set_workers(int(cmd.get("id", 0)), int(cmd.get("n", 0)))
		"gather":
			var gx := int(cmd.get("x", -1))
			var gy := int(cmd.get("y", 0))
			var gk := -1 if gx < 0 else Defs.tkey(gx, gy)
			if gk != hero_gather:
				hero_gather = gk
				hero_work = 0
		"difficulty":
			difficulty = clampi(int(cmd.get("value", 1)), 0, Defs.DIFFICULTY_NAMES.size() - 1)
			colony.difficulty = difficulty
		"attack":
			attack_on = bool(cmd.get("on", false))
			attack_id = int(cmd.get("id", 0))
		_:
			push_warning("Sim: unknown command %s" % [cmd])

# --- Tick -----------------------------------------------------------------------

func step() -> void:
	apply_due()
	prev_x = hero_x
	prev_y = hero_y
	if hero_down == 0:
		_move_hero()
		_tick_hero_gather()
		_tick_hero_attack()
	# Day/night clock, then hazards (cold, storms), then creatures, then the colony.
	_tick_clock()
	_tick_weather()
	_tick_hero_health()
	colony.night_call = shelter_call()
	colony.cold_now = is_night()
	colony.storm_now = storm_t > 0
	colony.move_pct = Defs.STORM_SPEED_PCT if storm_t > 0 else 100
	creatures.step(self)
	colony.step(tick)
	if tick % 15 == 0:
		_reveal()
	if not game_over and difficulty == Defs.Difficulty.HARD and colony.population() == 0 and hero_down > 0:
		game_over = true
		event("The colony is lost: every colonist is dead.")
	tick += 1

# --- Day / night and weather ---------------------------------------------------------

func is_night() -> bool:
	return day_time >= Defs.NIGHT_START

## Colonists head for (and stay in) shelter: night, just before it, a storm or one about to hit.
func shelter_call() -> bool:
	return day_time >= Defs.NIGHT_START - Defs.DUSK_CALL or storm_t > 0 \
		or storm_next - tick <= Defs.STORM_CALL

## Seconds until the next storm hits if it is within the warning window, else -1.
func storm_warning() -> int:
	if storm_t > 0 or storm_next - tick > Defs.STORM_WARN:
		return -1
	return maxi(0, storm_next - tick) / Defs.TICK_RATE

func _tick_clock() -> void:
	day_time += 1
	if day_time >= Defs.DAY_TICKS:
		day_time = 0
		day += 1

func _tick_weather() -> void:
	if storm_t > 0:
		storm_t -= 1
		if storm_t == 0:
			storm_next = tick + rng.randi_range(Defs.STORM_GAP[0], Defs.STORM_GAP[1])
			event("The storm has passed.")
	elif tick >= storm_next:
		storm_t = rng.randi_range(Defs.STORM_LEN[0], Defs.STORM_LEN[1])
		event("A storm hits! Everyone slows down; colonists take shelter.")

## Bench/tests: start a storm now for `ticks`.
func debug_storm(ticks: int) -> void:
	storm_t = ticks
	storm_next = tick

func event(msg: String) -> void:
	events.append(msg)
	if events.size() > 20:
		events.pop_front()

# --- Hero health, combat, respawn ------------------------------------------------------

func hero_near_shelter() -> bool:
	var h := hero_tile()
	for b in colony.buildings:
		if b.done and b.kind == "shelter" and Defs.tile_dist(h, colony.center(b)) <= Defs.SHELTER_WARM_RADIUS:
			return true
	return false

func hero_warm() -> bool:
	return colony.near_campfire(hero_tile(), Defs.WARM_RADIUS) or hero_near_shelter()

func _tick_hero_health() -> void:
	if hero_down > 0:
		if not game_over:
			hero_down -= 1
			if hero_down == 0:
				_respawn()
		return
	hero_calm += 1
	if tick % Defs.TICK_RATE == 0:
		var dmg := 0
		if is_night() and not hero_warm():
			hero_cold += 1
			var every: int = Defs.HERO_COLD_EVERY[difficulty]
			if hero_cold > Defs.HERO_COLD_GRACE and hero_cold % every == 0 and hero_hp > Defs.HERO_COLD_FLOOR[difficulty]:
				dmg += Defs.HERO_COLD_DMG[difficulty]
		else:
			hero_cold = maxi(0, hero_cold - 3)
		if storm_t > 0 and not hero_near_shelter():
			dmg += Defs.STORM_DMG[difficulty]
		if dmg > 0:
			hurt_hero(dmg, "the cold" if is_night() else "the storm")
	if hero_calm >= Defs.HERO_REGEN_DELAY and hero_cold == 0 and hero_hp < Defs.HERO_HP \
			and tick % Defs.HERO_REGEN_EVERY == 0:
		hero_hp += 1

func hurt_hero(dmg: int, cause: String) -> void:
	if hero_down > 0 or dmg <= 0:
		return
	hero_hp -= dmg
	hero_calm = 0
	if hero_hp <= 0:
		hero_hp = 0
		hero_down = Defs.HERO_RESPAWN_TICKS
		hero_gather = -1
		hero_work = 0
		hero_cold = 0
		event("You were knocked out by %s. Back at base in %d s." % [cause, Defs.HERO_RESPAWN_TICKS / Defs.TICK_RATE])

## Back on your feet next to the first shelter, else next to the supply crate.
func _respawn() -> void:
	var at = null
	for b in colony.buildings:
		if b.done and b.kind == "shelter":
			at = b
			break
	if at == null:
		at = colony.building(colony.buildings[0].id) if not colony.buildings.is_empty() else null
	var spot: Vector2i = colony.home
	if at != null:
		for k in colony._ring_goals(at):
			var p := Defs.key_tile(k)
			if hero_free(p.x * Defs.SUB + Defs.SUB / 2, p.y * Defs.SUB + Defs.SUB / 2):
				spot = p
				break
	hero_x = spot.x * Defs.SUB + Defs.SUB / 2
	hero_y = spot.y * Defs.SUB + Defs.SUB / 2
	prev_x = hero_x
	prev_y = hero_y
	hero_hp = Defs.HERO_HP
	hero_calm = 0
	hero_cold = 0
	event("You're back at base.")

func _tick_hero_attack() -> void:
	if hero_cd > 0:
		hero_cd -= 1
	if hero_swing > 0:
		hero_swing -= 1
	if not attack_on or hero_cd > 0:
		return
	hero_cd = Defs.HERO_ATTACK_TICKS
	hero_swing = 6
	var c = creatures.in_reach(self, attack_id)
	if c != null:
		creatures.hit(self, c, Defs.HERO_DMG)

func _reveal() -> void:
	var cx := hero_x / Defs.SUB / Defs.CHUNK_SIZE
	var cy := hero_y / Defs.SUB / Defs.CHUNK_SIZE
	var r := Defs.REVEAL_CHUNKS
	for dy in range(-r, r + 1):
		var y := cy + dy
		if y < 0 or y >= Defs.WORLD_HEIGHT_CHUNKS:
			continue
		for dx in range(-r, r + 1):
			explored[World.chunk_key(cx + dx, y)] = true

## Hand gathering: the hero works the target tile while it stays in reach and gatherable.
func _tick_hero_gather() -> void:
	if hero_gather < 0:
		return
	var p := Defs.key_tile(hero_gather)
	if not can_hero_gather(p):
		hero_gather = -1
		hero_work = 0
		return
	hero_work += 1
	if hero_work >= Defs.HERO_WORK_TICKS:
		colony.hero_harvest(p)
		hero_gather = -1
		hero_work = 0

func can_hero_gather(p: Vector2i) -> bool:
	return Defs.tile_dist(hero_tile(), Vector2i(posmod(p.x, Defs.WORLD_W), p.y)) <= Defs.HERO_REACH \
		and Defs.GATHER.has(world.tile(p.x, p.y)) and not world.blocked.has(Defs.tkey(p.x, p.y))

## "" if a building can be placed with its top-left at (x, y), else the reason (UI ghost uses it).
func placement_error(kind: String, x: int, y: int) -> String:
	var e: String = colony.placement_error(kind, x, y)
	if e != "":
		return e
	var s: Vector2i = Defs.BUILDINGS[kind].size
	var h := Defs.HERO_HALF
	var hx0 := _fdiv(hero_x - h, Defs.SUB)
	var hx1 := _fdiv(hero_x + h - 1, Defs.SUB)
	var hy0 := _fdiv(hero_y - h, Defs.SUB)
	var hy1 := _fdiv(hero_y + h - 1, Defs.SUB)
	for ty in range(hy0, hy1 + 1):
		for tx in range(hx0, hx1 + 1):
			var rx := Defs.wrap_dx(tx, x)
			if rx >= 0 and rx < s.x and ty >= y and ty < y + s.y:
				return "the hero is standing there"
	return ""

func _move_hero() -> void:
	if move_dx == 0 and move_dy == 0:
		return
	var v := Defs.HERO_SPEED if (move_dx == 0 or move_dy == 0) else Defs.HERO_SPEED_DIAG
	if storm_t > 0:
		v = v * Defs.STORM_SPEED_PCT / 100
	if hero_cold > 0:
		v = v * Defs.HERO_COLD_SLOW_PCT / 100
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
	return [seed, tick, hero_x, hero_y, prev_x, prev_y, move_dx, move_dy, paused, speed, rng.state, _queue.size(),
		difficulty, hero_gather, hero_work, colony.canonical(), world.diffs_to_array(),
		day_time, day, storm_t, storm_next, hero_hp, hero_down, hero_calm, hero_cold, hero_cd, hero_swing,
		attack_on, attack_id, game_over, creatures.canonical(), explored.size()]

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
		"difficulty": difficulty, "hero_gather": hero_gather, "hero_work": hero_work,
		"colony": colony.to_dict(), "diffs": world.diffs_to_array(),
		"day_time": day_time, "day": day, "weather": [storm_t, storm_next],
		"hero_health": [hero_hp, hero_down, hero_calm, hero_cold, hero_cd, hero_swing],
		"attack": [attack_on, attack_id], "game_over": game_over,
		"creatures": creatures.to_dict(), "explored": explored.keys(),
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
		for k in ["dx", "dy", "value", "x", "y", "id", "n"]:   # (bools like "on" survive JSON)
			if cmd.has(k):
				cmd[k] = int(cmd[k])
		_queue.append(cmd)
	difficulty = int(d.get("difficulty", Defs.Difficulty.CHILL))
	hero_gather = int(d.get("hero_gather", -1))
	hero_work = int(d.get("hero_work", 0))
	world.diffs_from_array(d.get("diffs", []))
	_reset_survival()
	colony = Colony.new(world, rng)
	colony.difficulty = difficulty
	colony.events = events
	if typeof(d.get("colony")) == TYPE_DICTIONARY:
		colony.from_dict(d["colony"])
	else:
		colony.land(hero_tile())   # v1 save (no colony yet): a fresh landing where the hero stood
	# v3 (stage 1B). Older saves (migrated) lack these: morning, clear sky, full health.
	day_time = int(d.get("day_time", Defs.START_DAY_TIME))
	day = int(d.get("day", 1))
	var w: Array = d.get("weather", [0, tick + Defs.STORM_FIRST])
	storm_t = int(w[0]); storm_next = int(w[1])
	var hh: Array = d.get("hero_health", [Defs.HERO_HP, 0, 0, 0, 0, 0])
	hero_hp = int(hh[0]); hero_down = int(hh[1]); hero_calm = int(hh[2])
	hero_cold = int(hh[3]); hero_cd = int(hh[4]); hero_swing = int(hh[5])
	var at: Array = d.get("attack", [false, 0])
	attack_on = bool(at[0]); attack_id = int(at[1])
	game_over = bool(d.get("game_over", false))
	if typeof(d.get("creatures")) == TYPE_DICTIONARY:
		creatures.from_dict(d["creatures"])
	if d.has("explored"):
		for k in d["explored"]:
			explored[int(k)] = true
	else:
		_reveal()
