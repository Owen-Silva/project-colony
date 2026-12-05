extends RefCounted
## The colony: stockpile, buildings and colonists. Pure sim state + rules (no nodes, Input or
## wall-clock); the Sim owns one and calls tick() once per sim tick.
##
## Population is anonymous: the player sees counts and assigns NUMBERS of workers. Inside the sim
## each colonist is still a lightweight agent (position, assignment, carried goods, task) so they
## can be watched walking, working and hauling. Everything an agent knows is plain data in
## `agents` (Dictionaries, id order); a later stage can swap far/large populations for counts.
##
## The stockpile is colony-wide (`stock`); storage buildings (the crate, storage) are where goods
## are dropped off / picked up, and their capacity caps what haulers bring in.
##
## Determinism: agents and buildings are processed in id order, randomness only from the sim's
## RNG, at most PATHS_PER_TICK path searches per tick (the rest wait a tick).

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T = Defs.Terrain
const R = Defs.Res

const PATHS_PER_TICK := 4
const MAX_BUILDERS := 3
const BUILD_SHIFT := 60          # builders re-think every 2 s so new priorities get picked up
const WANDER_WAIT := 75
const SKIP_TICKS := 1800         # an unreachable resource tile is ignored for a minute
const FARM_FIELDS := 12
const TILLABLE := [T.GRASS, T.DIRT, T.SAND, T.GRAVEL]

var world
var rng: RandomNumberGenerator   # the sim's RNG (shared, never re-seeded here)
var difficulty: int = Defs.Difficulty.CHILL
var tick := 0                    # mirrored from the sim at the start of each tick

var stock := [0, 0, 0, 0]        # colony stockpile by Defs.Res
var stock_reserved := [0, 0, 0, 0]   # promised to haulers who are on their way to pick it up
var storage_incoming := 0        # units on their way INTO storage (capacity reservation)
var buildings: Array = []        # Dictionaries, id order (see _new_building)
var agents: Array = []           # Dictionaries, id order (see _new_agent)
var next_id := 1
var home := Vector2i.ZERO        # the landing crate tile: colony centre
var regrow := {}                 # tile key -> [ready tick, from terrain, to terrain]
var reserved := {}               # tile key -> agent id (resource/field tiles being worked)
var eat_timer := 0
var hunger := 0                  # missed meals, colony-wide
var produced := [0, 0, 0, 0]     # lifetime production (stats, tests)

# Hazard state the sim sets at the start of each colony step (derived; not saved).
var night_call := false          # colonists head for (and stay in) shelter
var cold_now := false            # night: colonists outside shelter and campfire warmth get cold
var storm_now := false
var move_pct := 100              # storm slow-down
var events: Array = []           # the sim's event list (view-only messages)

var _paths_left := 0
var _by_id := {}                 # derived: id -> building

static var _ring_cache: Array = []

# --- Setup ---------------------------------------------------------------------------

func _init(p_world, p_rng: RandomNumberGenerator) -> void:
	world = p_world
	rng = p_rng

## Lands the colony next to the hero: a supply crate (first storage) and the colonists.
func land(hero: Vector2i) -> void:
	var crate := Vector2i(-1, -1)
	for off: Vector2i in _rings(6):
		if maxi(absi(off.x), absi(off.y)) < 2:
			continue
		var p := Vector2i(posmod(hero.x + off.x, Defs.WORLD_W), hero.y + off.y)
		if world.passable(p.x, p.y):
			crate = p
			break
	if crate.x < 0:
		crate = Vector2i(posmod(hero.x + 2, Defs.WORLD_W), hero.y)
	home = crate
	var b := _new_building("crate", crate.x, crate.y)
	b["done"] = true
	_add_building(b)
	for r in Defs.RES_COUNT:
		stock[r] = Defs.START_STOCK[r]
	add_colonists(Defs.START_COLONISTS)
	eat_timer = Defs.EAT_INTERVAL / maxi(1, agents.size())

## Adds n colonists on free tiles around the crate (landing; bench).
func add_colonists(n: int) -> void:
	var placed := 0
	for off: Vector2i in _rings(8):
		if placed >= n:
			break
		var p := Vector2i(posmod(home.x + off.x, Defs.WORLD_W), home.y + off.y)
		if off == Vector2i.ZERO or not world.passable(p.x, p.y):
			continue
		var taken := false
		for a in agents:
			if _agent_tile(a) == p:
				taken = true
				break
		if taken:
			continue
		agents.append(_new_agent(p))
		placed += 1

func _new_agent(p: Vector2i) -> Dictionary:
	var x := p.x * Defs.SUB + Defs.SUB / 2
	var y := p.y * Defs.SUB + Defs.SUB / 2
	var a := {"id": next_id, "x": x, "y": y, "px": x, "py": y, "b": 0, "carry": -1, "amt": 0,
		"path": [], "task": {}, "work": 0, "wait": 0}
	a.merge(_agent_v3(), true)
	next_id += 1
	return a

## Stage 1B colonist fields: health, seconds out in the cold, downed (Chill), the shelter
## they have a place in (id) and whether they are inside it.
static func _agent_v3() -> Dictionary:
	return {"hp": Defs.COLONIST_HP, "cold": 0, "down": false, "sh": 0, "inside": false}

func _new_building(kind: String, x: int, y: int) -> Dictionary:
	var d: Dictionary = Defs.BUILDINGS[kind]
	var b := {"id": next_id, "kind": kind, "x": posmod(x, Defs.WORLD_W), "y": y,
		"w": d.size.x, "h": d.size.y, "done": false, "progress": 0,
		"delivered": [0, 0, 0, 0], "incoming": [0, 0, 0, 0],
		"out": [0, 0, 0, 0], "out_res": [0, 0, 0, 0], "inp": [0, 0, 0, 0], "inp_inc": [0, 0, 0, 0],
		"workers": 0, "skip": [], "field": []}
	next_id += 1
	return b

func _add_building(b: Dictionary) -> void:
	buildings.append(b)
	_by_id[b.id] = b
	for t in footprint(b):
		world.blocked[t] = b.id

# --- Queries (also used by the UI; read-only) ---------------------------------------------

func building(id: int):
	return _by_id.get(id)

static func def(kind: String) -> Dictionary:
	return Defs.BUILDINGS[kind]

func footprint(b: Dictionary) -> Array:
	var out: Array = []
	for oy in b.h:
		for ox in b.w:
			out.append(Defs.tkey(b.x + ox, b.y + oy))
	return out

func center(b: Dictionary) -> Vector2i:
	return Vector2i(posmod(b.x + b.w / 2, Defs.WORLD_W), b.y + b.h / 2)

func capacity() -> int:
	var c := 0
	for b in buildings:
		if b.done:
			c += int(def(b.kind).get("store", 0))
	return c

func stock_total() -> int:
	return stock[0] + stock[1] + stock[2] + stock[3]

func storage_free() -> int:
	return capacity() - stock_total() - storage_incoming

func idle_count() -> int:
	var n := 0
	for a in agents:
		if a.b == 0:
			n += 1
	return n

func population() -> int:
	return agents.size()

## Work speed in percent (100 = normal). The single place that scales colonist output:
## hunger now; part B adds cold/night/storm modifiers here.
func productivity() -> int:
	var pop := maxi(1, agents.size())
	return maxi(Defs.HUNGER_FLOOR[difficulty], 100 - Defs.HUNGER_STEP[difficulty] * hunger / pop)

## How many colonists completed shelters can house (protection from cold/storms).
func shelter_capacity() -> int:
	var n := 0
	for b in buildings:
		if b.done and b.kind == "shelter":
			n += Defs.SHELTER_CAP
	return n

## True if a tile is within warmth range of a finished campfire.
func near_campfire(t: Vector2i, radius: int = Defs.WARM_RADIUS) -> bool:
	for b in buildings:
		if b.done and b.kind == "campfire" and Defs.tile_dist(t, Vector2i(b.x, b.y)) <= radius:
			return true
	return false

func campfire_tiles() -> Array:
	var out: Array = []
	for b in buildings:
		if b.done and b.kind == "campfire":
			out.append(Vector2i(b.x, b.y))
	return out

func agent(id: int):
	for a in agents:
		if a.id == id:
			return a
	return null

func sheltered_count() -> int:
	var n := 0
	for a in agents:
		if a.inside:
			n += 1
	return n

func downed_count() -> int:
	var n := 0
	for a in agents:
		if a.down:
			n += 1
	return n

func _slots_used(shelter_id: int) -> int:
	var n := 0
	for a in agents:
		if a.sh == shelter_id:
			n += 1
	return n

## Hunting: food straight into the stockpile (capped by storage). Returns what fitted.
func add_food(n: int) -> int:
	var got := mini(n, maxi(0, capacity() - stock_total() - storage_incoming))
	stock[R.FOOD] += got
	produced[R.FOOD] += n
	return got

func _event(msg: String) -> void:
	events.append(msg)
	if events.size() > 20:
		events.pop_front()

## Damage a colonist. Hard: at 0 hp they die (now, or when `defer`, by the caller; returns
## true). Chill/Peaceful: at 0 hp they are downed instead and never die.
func hurt(a: Dictionary, dmg: int, cause: String, defer: bool = false) -> bool:
	if dmg <= 0 or a.hp <= 0 and difficulty == Defs.Difficulty.HARD:
		return false
	a.hp -= dmg
	if a.hp > 0:
		return false
	if difficulty == Defs.Difficulty.HARD:
		if not defer:
			_kill(a, cause)
		return true
	a.hp = 0
	if not a.down:
		a.down = true
		_event("A colonist is down (%s). They recover in a shelter." % cause)
	return false

func _kill(a: Dictionary, cause: String) -> void:
	_release(a)
	if a.b != 0:
		var b = building(a.b)
		if b != null:
			b.workers -= 1
	agents.erase(a)
	_event("A colonist died (%s). %d left." % [cause, agents.size()])

## "" if a building of this kind can go at (x, y) (top-left tile), else why not.
func placement_error(kind: String, x: int, y: int) -> String:
	if not Defs.BUILDINGS.has(kind) or not def(kind).get("buildable", true):
		return "unknown building"
	var s: Vector2i = def(kind).size
	for oy in s.y:
		for ox in s.x:
			var tx := x + ox
			var ty := y + oy
			if Defs.tile_dist(Vector2i(posmod(tx, Defs.WORLD_W), ty), home) > Defs.COLONY_RADIUS:
				return "too far from the colony"
			if not Defs.is_passable(world.tile(tx, ty)):
				return "blocked by terrain"
			if world.blocked.has(Defs.tkey(tx, ty)):
				return "overlaps a building"
	return ""

# --- Player actions (called by Sim._apply for commands) ------------------------------------

func place(kind: String, x: int, y: int) -> int:
	if placement_error(kind, x, y) != "":
		return 0
	var b := _new_building(kind, x, y)
	for t in footprint(b):
		var p := Defs.key_tile(t)
		world.set_tile(p.x, p.y, T.DIRT)     # cleared ground: part of the world-change layer
		if reserved.has(t):
			_drop_task_on_tile(t)
	_add_building(b)
	return b.id

## Cancels a construction site: everything delivered or on its way comes back to the stockpile.
func cancel(id: int) -> bool:
	var b = building(id)
	if b == null or b.done:
		return false
	for a in agents:
		var t: Dictionary = a.task
		if t.is_empty():
			continue
		if int(t.get("b", 0)) == id or int(t.get("to", 0)) == id or int(t.get("from", 0)) == id:
			var carried_for_site: bool = t.k == "haul" and int(t.get("to", 0)) == id and t.s == "dst"
			_release(a)
			if carried_for_site and a.carry >= 0:
				stock[a.carry] += a.amt
				a.carry = -1
				a.amt = 0
	for r in Defs.RES_COUNT:
		stock[r] += b.delivered[r]
	_remove_building(b)
	return true

func set_workers(id: int, n: int) -> void:
	var b = building(id)
	if b == null or not b.done:
		return
	var want := clampi(n, 0, int(def(b.kind).cap))
	while b.workers < want:
		var pick = null
		for a in agents:
			if a.b == 0:
				pick = a
				break
		if pick == null:
			break
		_release(pick)
		pick.b = id
		b.workers += 1
	while b.workers > want:
		for i in range(agents.size() - 1, -1, -1):
			var a: Dictionary = agents[i]
			if a.b == id:
				_release(a)
				a.b = 0
				b.workers -= 1
				break

func complete(b: Dictionary) -> void:
	b.done = true
	b.progress = int(def(b.kind).build) * 100
	if b.kind == "farm":
		b.field = _pick_field(b)

## Bench/tests: finish a site instantly as if fully supplied and built.
func debug_complete(id: int) -> void:
	var b = building(id)
	if b == null or b.done:
		return
	for a in agents:
		if int(a.task.get("b", 0)) == id or int(a.task.get("to", 0)) == id:
			_release(a)
	b.delivered = def(b.kind).cost.duplicate()
	complete(b)

func _remove_building(b: Dictionary) -> void:
	for t in footprint(b):
		world.blocked.erase(t)
	for a in agents:
		if a.b == b.id:
			a.b = 0
	buildings.erase(b)
	_by_id.erase(b.id)

# --- Tick ---------------------------------------------------------------------------

func step(now: int) -> void:
	tick = now
	_paths_left = PATHS_PER_TICK
	if now % 30 == 0:
		_tick_regrow()
		_tick_health()
	_tick_food()
	for a in agents:
		_tick_agent(a)

func _tick_food() -> void:
	if agents.is_empty():
		return
	eat_timer -= 1
	if eat_timer > 0:
		return
	eat_timer = maxi(1, Defs.EAT_INTERVAL / agents.size())
	if stock[R.FOOD] - stock_reserved[R.FOOD] > 0:
		stock[R.FOOD] -= 1
		hunger = maxi(0, hunger - 1)
	else:
		hunger = mini(hunger + 1, agents.size() * 10)

func _tick_regrow() -> void:
	var ready: Array = []
	for k in regrow:
		if regrow[k][0] <= tick:
			ready.append(k)
	for k in ready:
		var e: Array = regrow[k]
		regrow.erase(k)
		var p := Defs.key_tile(k)
		if world.tile(p.x, p.y) == e[1] and not world.blocked.has(k):
			world.set_tile(p.x, p.y, e[2])

## Once a second: cold exposure, storm damage (Hard), healing, getting back up.
func _tick_health() -> void:
	var dead: Array = []
	for a in agents:
		var warm: bool = a.inside or near_campfire(_agent_tile(a))
		var dmg := 0
		var cause := "the cold"
		if cold_now and not warm:
			a.cold += 1
			if a.cold > Defs.COLD_GRACE:
				dmg += Defs.COLD_DMG[difficulty]
		else:
			a.cold = maxi(0, a.cold - 3)
		if storm_now and not a.inside and Defs.STORM_DMG[difficulty] > 0:
			dmg += Defs.STORM_DMG[difficulty]
			cause = "the storm"
		if dmg > 0:
			if hurt(a, dmg, cause, true):
				dead.append([a, cause])
		elif a.hp < Defs.COLONIST_HP and (warm or not cold_now):
			a.hp = mini(Defs.COLONIST_HP, a.hp + (Defs.HEAL_SHELTER if a.inside else Defs.HEAL_WARM))
		if a.down and a.hp >= Defs.DOWN_UP_HP:
			a.down = false
	for e in dead:
		_kill(e[0], e[1])

func _tick_agent(a: Dictionary) -> void:
	a.px = a.x
	a.py = a.y
	# Night, storms and injuries come first: drop the job (keep what you carry) and take shelter.
	var k: String = a.task.get("k", "")
	if night_call or a.down:
		if k != "shelter":
			_release(a)
			a.wait = 0
			a.task = {"k": "shelter", "s": "go"}
	elif k == "shelter":
		_release(a)            # morning / storm over: come out and get back to work
		a.wait = 0
	if a.wait > 0:
		a.wait -= 1
		return
	if not a.path.is_empty():
		_move(a)
		return
	if a.task.is_empty():
		_think(a)
		if a.task.is_empty():
			return
	var t: Dictionary = a.task
	if t.get("mv", false):
		t.mv = false
		_arrive(a)
	elif t.get("w", false):
		_work(a)
	else:
		_go(a)

func _move(a: Dictionary) -> void:
	var nk: int = a.path[a.path.size() - 1]
	var n := Defs.key_tile(nk)
	if not world.passable(n.x, n.y):
		a.path.clear()           # something was built in the way: plan again next tick
		a.task.mv = false
		return
	var tx := n.x * Defs.SUB + Defs.SUB / 2
	var ty := n.y * Defs.SUB + Defs.SUB / 2
	var dx := Defs.wrap_delta_sub(tx, a.x)
	var dy: int = ty - a.y
	var sp := Defs.COLONIST_SPEED if (dx == 0 or dy == 0) else Defs.COLONIST_SPEED_DIAG
	var pct := move_pct
	if a.cold > 0:
		pct = pct * Defs.COLD_SLOW_PCT / 100
	if a.down:
		pct = pct * Defs.DOWN_SPEED_PCT / 100
	if pct < 100:
		sp = maxi(1, sp * pct / 100)
	a.x = posmod(a.x + clampi(dx, -sp, sp), Defs.WORLD_W_SUB)
	a.y += clampi(dy, -sp, sp)
	if a.x == tx and a.y == ty:
		a.path.pop_back()

static func _agent_tile(a: Dictionary) -> Vector2i:
	return Vector2i(a.x / Defs.SUB, a.y / Defs.SUB)

# --- Deciding what to do -------------------------------------------------------------

func _think(a: Dictionary) -> void:
	if a.carry >= 0:
		if storage_free() >= a.amt:
			storage_incoming += a.amt
			a.task = {"k": "haul", "s": "dst", "from": -1, "to": 0, "r": a.carry, "n": a.amt}
		else:
			a.wait = 60
		return
	if a.b != 0:
		var b = building(a.b)
		if b == null:
			a.b = 0
		else:
			_think_worker(a, b)
			return
	_think_idle(a)

func _think_worker(a: Dictionary, b: Dictionary) -> void:
	var d := def(b.kind)
	if _avail_out_total(b) >= Defs.OUTPUT_CAP:
		if not _haul_out(a, b, 1):
			a.wait = 60
		return
	if d.has("gather"):
		var tk := _find_gather(b, d.gather, int(d.radius))
		if tk < 0:
			a.wait = 90
			return
		reserved[tk] = a.id
		a.task = {"k": "gather", "s": "go", "b": b.id, "t": tk}
	elif b.kind == "sawmill":
		if b.inp[R.LOGS] > 0:
			a.task = {"k": "mill", "s": "go", "b": b.id}
		elif b.inp_inc[R.LOGS] > 0:
			a.wait = 30
		elif not _haul_in(a, b, R.LOGS):
			a.wait = 60
	elif b.kind == "farm":
		var job := _farm_job(b)
		if job.is_empty():
			a.wait = 60
			return
		reserved[job[0]] = a.id
		a.task = {"k": "farm", "s": "go", "b": b.id, "t": job[0], "op": job[1]}
	else:
		a.wait = 90

func _think_idle(a: Dictionary) -> void:
	# 1. Supply construction sites.
	for b in buildings:
		if b.done:
			continue
		var cost: Array = def(b.kind).cost
		for r in Defs.RES_COUNT:
			var rem: int = cost[r] - b.delivered[r] - b.incoming[r]
			var avail: int = stock[r] - stock_reserved[r]
			if rem > 0 and avail > 0:
				var n := mini(Defs.CARRY_MAX, mini(rem, avail))
				stock_reserved[r] += n
				b.incoming[r] += n
				a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
				return
	# 2. Build supplied sites.
	for b in buildings:
		if b.done or not _supplied(b):
			continue
		if _count_tasks("build", b.id) < MAX_BUILDERS:
			a.task = {"k": "build", "s": "go", "b": b.id}
			return
	# 3. Empty building outputs into storage (the fullest first).
	var best = null
	var best_n := 2
	for b in buildings:
		if b.done and _avail_out_total(b) > best_n:
			best = b
			best_n = _avail_out_total(b)
	if best != null and _haul_out(a, best, 1):
		return
	# 4. Feed staffed sawmills from storage.
	for b in buildings:
		if b.done and b.kind == "sawmill" and b.workers > 0 and _haul_in(a, b, R.LOGS):
			return
	# 5. Nothing to do: wander near the crate.
	var p := Vector2i(posmod(home.x + rng.randi_range(-4, 4), Defs.WORLD_W), home.y + rng.randi_range(-4, 4))
	if world.passable(p.x, p.y):
		a.task = {"k": "wander", "s": "go", "t": Defs.tkey(p.x, p.y)}
	else:
		a.wait = 30

func _supplied(b: Dictionary) -> bool:
	var cost: Array = def(b.kind).cost
	for r in Defs.RES_COUNT:
		if b.delivered[r] < cost[r]:
			return false
	return true

func _count_tasks(kind: String, bid: int) -> int:
	var n := 0
	for a in agents:
		if a.task.get("k", "") == kind and int(a.task.get("b", 0)) == bid:
			n += 1
	return n

func _avail_out_total(b: Dictionary) -> int:
	var n := 0
	for r in Defs.RES_COUNT:
		n += b.out[r] - b.out_res[r]
	return n

## Haul from a building's output to storage. False if nothing to take or no room.
func _haul_out(a: Dictionary, b: Dictionary, min_n: int) -> bool:
	var best_r := -1
	var best_n := 0
	for r in Defs.RES_COUNT:
		var n: int = b.out[r] - b.out_res[r]
		if n > best_n:
			best_r = r
			best_n = n
	var n := mini(Defs.CARRY_MAX, mini(best_n, storage_free()))
	if best_r < 0 or n < min_n:
		return false
	b.out_res[best_r] += n
	storage_incoming += n
	a.task = {"k": "haul", "s": "src", "from": b.id, "to": 0, "r": best_r, "n": n}
	return true

## Haul a resource from storage into a building's input (sawmill logs).
func _haul_in(a: Dictionary, b: Dictionary, r: int) -> bool:
	var space: int = Defs.SAWMILL_INPUT_CAP - b.inp[r] - b.inp_inc[r]
	var avail: int = stock[r] - stock_reserved[r]
	var n := mini(Defs.CARRY_MAX, mini(space, avail))
	if n <= 0 or (space < 2 and b.inp[r] > 0):
		return false
	stock_reserved[r] += n
	b.inp_inc[r] += n
	a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
	return true

## Nearest gatherable, unreserved tile around a building (fixed ring order = deterministic).
func _find_gather(b: Dictionary, types: Array, radius: int) -> int:
	var c := center(b)
	var skip := {}
	var keep: Array = []
	for e in b.skip:
		if e[1] > tick:
			skip[e[0]] = true
			keep.append(e)
	b.skip = keep
	for off: Vector2i in _rings(radius):
		var x := c.x + off.x
		var y := c.y + off.y
		var tk := Defs.tkey(x, y)
		if reserved.has(tk) or skip.has(tk):
			continue
		if types.has(world.tile(x, y)) and not world.blocked.has(tk):
			return tk
	return -1

## Next farm job: [tile key, "harvest"|"plant"|"till"] or [].
func _farm_job(b: Dictionary) -> Array:
	for op in ["harvest", "plant", "till"]:
		for tk in b.field:
			if reserved.has(tk) or world.blocked.has(tk):
				continue
			var p := Defs.key_tile(tk)
			var t: int = world.tile(p.x, p.y)
			if (op == "harvest" and t == T.RIPE) or (op == "plant" and t == T.FARMLAND) or (op == "till" and TILLABLE.has(t)):
				return [tk, op]
	return []

func _pick_field(b: Dictionary) -> Array:
	var out: Array = []
	var c := center(b)
	for off: Vector2i in _rings(int(def(b.kind).radius)):
		if out.size() >= FARM_FIELDS:
			break
		var x := c.x + off.x
		var y := c.y + off.y
		var tk := Defs.tkey(x, y)
		if world.blocked.has(tk):
			continue
		# keep a walkway: skip the ring of tiles touching the farm building itself
		var rx := Defs.wrap_dx(x, b.x)
		if rx >= -1 and rx <= b.w and y >= b.y - 1 and y <= b.y + b.h:
			continue
		var t: int = world.tile(x, y)
		if TILLABLE.has(t) or t == T.FARMLAND or t == T.CROP or t == T.RIPE:
			out.append(tk)
	return out

# --- Doing it -----------------------------------------------------------------------

## Plan the walk for the current stage; arrive at once if already there.
func _go(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var goals := {}
	var aim := Vector2i.ZERO
	match t.k:
		"haul":
			var bid: int = t.from if t.s == "src" else t.to
			var b = _nearest_storage(a) if bid == 0 else building(bid)
			if b == null:
				_abort(a)
				return
			goals = _ring_goals(b)
			aim = center(b)
		"gather", "farm":
			if t.s == "go":
				var p := Defs.key_tile(t.t)
				goals = _tile_goals(p, t.k == "farm")
				aim = p
			else:
				var b = building(t.b)
				if b == null:
					_abort(a)
					return
				goals = _ring_goals(b)
				aim = center(b)
		"build", "mill":
			var b = building(t.b)
			if b == null:
				_abort(a)
				return
			goals = _ring_goals(b)
			aim = center(b)
		"wander":
			var p := Defs.key_tile(t.t)
			if world.passable(p.x, p.y):
				goals[t.t] = true
			aim = p
		"shelter":
			var b = _refuge(a)
			if b == null:
				a.wait = 30
				return
			t.dest = b.id
			if b.kind == "shelter":
				a.sh = b.id
			goals = _ring_goals(b)
			aim = center(b)
	if _paths_left <= 0:
		return               # out of path budget this tick: try again next tick
	_paths_left -= 1
	var path = Pathfind.find(world, _agent_tile(a), goals, aim)
	if path == null and t.k == "shelter":
		a.sh = 0                 # can't get there: huddle where you are until the call ends
		t.w = true
		return
	if path == null:
		if t.k == "gather" and t.s == "go":
			var b = building(t.b)
			if b != null:
				b.skip.append([t.t, tick + SKIP_TICKS])
		_abort(a)
		a.wait = 30
		return
	if path.is_empty():
		_arrive(a)
	else:
		a.path = path
		t.mv = true

func _arrive(a: Dictionary) -> void:
	var t: Dictionary = a.task
	match t.k:
		"haul":
			if t.s == "src":
				_pickup(a)
			else:
				_deliver(a)
		"gather":
			if t.s == "go":
				var p := Defs.key_tile(t.t)
				var cur: int = world.tile(p.x, p.y)
				var g = Defs.GATHER.get(cur)
				var b = building(t.b)
				if g == null or b == null or not def(b.kind).gather.has(cur):
					_abort(a)
					return
				t.w = true
				a.work = int(g[3]) * 100
			else:
				var b = building(t.b)
				if b != null and a.carry >= 0:
					b.out[a.carry] += a.amt
					a.carry = -1
					a.amt = 0
				_end(a)
		"farm":
			if t.s == "go":
				t.w = true
				a.work = (Defs.FARM_HARVEST_TICKS if t.op == "harvest" else Defs.FARM_PLANT_TICKS) * 100
			else:
				var b = building(t.b)
				if b != null and a.carry >= 0:
					b.out[a.carry] += a.amt
					a.carry = -1
					a.amt = 0
				_end(a)
		"build":
			var b = building(t.b)
			if b == null or b.done:
				_end(a)
				return
			t.w = true
			a.work = BUILD_SHIFT * 100
		"mill":
			var b = building(t.b)
			if b == null or b.inp[R.LOGS] <= 0:
				_end(a)
				return
			b.inp[R.LOGS] -= 1
			t.w = true
			a.work = Defs.SAWMILL_TICKS * 100
		"wander":
			_end(a)
			a.wait = WANDER_WAIT + rng.randi_range(0, 60)
		"shelter":
			var b = building(int(t.get("dest", 0)))
			if b == null:
				_release(a)
				return
			a.inside = b.kind == "shelter"
			t.w = true             # stay until the call is over (see _tick_agent)

## Where to sit out the night/storm: the shelter we have a place in, else the nearest shelter
## with room, else the nearest campfire (warm, lit), else the nearest storage (cold, dark).
func _refuge(a: Dictionary):
	if a.sh != 0 and building(a.sh) != null:
		return building(a.sh)
	var at := _agent_tile(a)
	var best = null
	var best_d := 1 << 30
	for kind in ["shelter", "campfire"]:
		for b in buildings:
			if not b.done or b.kind != kind:
				continue
			if kind == "shelter" and _slots_used(b.id) >= Defs.SHELTER_CAP:
				continue
			var d := Defs.tile_dist(at, center(b))
			if d < best_d:
				best = b
				best_d = d
		if best != null:
			return best
	return _nearest_storage(a)

func _work(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if t.k == "shelter":
		return                     # sitting it out
	var prod := productivity()
	if t.k == "build":
		var b = building(t.b)
		if b == null or b.done:
			_end(a)
			return
		b.progress += prod
		if b.progress >= int(def(b.kind).build) * 100:
			complete(b)
			_end(a)
			return
	a.work -= prod
	if a.work > 0:
		return
	t.w = false
	match t.k:
		"gather":
			var p := Defs.key_tile(t.t)
			var cur: int = world.tile(p.x, p.y)
			var g = Defs.GATHER.get(cur)
			reserved.erase(t.t)
			if g == null:
				_end(a)
				return
			_harvest_tile(p, cur)
			a.carry = g[0]
			a.amt = g[1]
			produced[g[0]] += g[1]
			t.s = "back"
		"farm":
			var p := Defs.key_tile(t.t)
			var cur: int = world.tile(p.x, p.y)
			reserved.erase(t.t)
			match t.op:
				"till":
					if TILLABLE.has(cur):
						world.set_tile(p.x, p.y, T.FARMLAND)
					_end(a)
				"plant":
					if cur == T.FARMLAND:
						world.set_tile(p.x, p.y, T.CROP)
						regrow[t.t] = [tick + Defs.CROP_GROW_TICKS, T.CROP, T.RIPE]
					_end(a)
				"harvest":
					if cur != T.RIPE:
						_end(a)
						return
					world.set_tile(p.x, p.y, T.FARMLAND)
					a.carry = R.FOOD
					a.amt = Defs.CROP_YIELD
					produced[R.FOOD] += Defs.CROP_YIELD
					t.s = "back"
		"mill":
			var b = building(t.b)
			if b != null:
				b.out[R.PLANKS] += Defs.SAWMILL_PLANKS_PER_LOG
				produced[R.PLANKS] += Defs.SAWMILL_PLANKS_PER_LOG
			_end(a)
		_:
			_end(a)   # build shift over: re-think (keeps building if still the top job)

## A gatherable tile was used up: change it and schedule regrowth where it applies.
func _harvest_tile(p: Vector2i, cur: int) -> void:
	var g: Array = Defs.GATHER[cur]
	world.set_tile(p.x, p.y, g[2])
	var tk := Defs.tkey(p.x, p.y)
	if cur == T.BUSH:
		regrow[tk] = [tick + Defs.BUSH_REGROW_TICKS, T.BUSH_PICKED, T.BUSH]
	elif cur == T.FOREST:
		regrow[tk] = [tick + Defs.STUMP_REGROW_TICKS, T.STUMP, T.FOREST]

## The hero gathered a tile by hand: yield goes straight into the stockpile.
func hero_harvest(p: Vector2i) -> int:
	var cur: int = world.tile(p.x, p.y)
	var g = Defs.GATHER.get(cur)
	if g == null:
		return 0
	var tk := Defs.tkey(p.x, p.y)
	if reserved.has(tk):
		_drop_task_on_tile(tk)
	_harvest_tile(p, cur)
	var n := mini(int(g[1]), maxi(0, capacity() - stock_total()))
	stock[g[0]] += n
	produced[g[0]] += int(g[1])
	return n

func _pickup(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var r: int = t.r
	var n: int = t.n
	var take := 0
	if t.from == 0:
		take = mini(n, stock[r])
		stock_reserved[r] -= n
		stock[r] -= take
	else:
		var b = building(t.from)
		if b != null:
			take = mini(n, b.out[r])
			b.out_res[r] -= n
			b.out[r] -= take
	t.from = -1                     # source settled
	if take < n:
		_unreserve_dest(t, n - take)
		t.n = take
	if take <= 0:
		_end(a)
		return
	a.carry = r
	a.amt = take
	t.s = "dst"

func _deliver(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var r: int = t.r
	if t.to == 0:
		stock[r] += a.amt
		storage_incoming -= t.n
	else:
		var b = building(t.to)
		if b == null:
			_end(a)
			return
		if b.done:
			b.inp[r] += a.amt
			b.inp_inc[r] -= t.n
		else:
			b.delivered[r] += a.amt
			b.incoming[r] -= t.n
	a.carry = -1
	a.amt = 0
	_end(a)

func _unreserve_dest(t: Dictionary, n: int) -> void:
	if t.to == 0:
		storage_incoming -= n
		return
	var b = building(t.to)
	if b == null:
		return
	if b.done:
		b.inp_inc[t.r] -= n
	else:
		b.incoming[t.r] -= n

## Undo every reservation the current task holds; the agent keeps whatever it carries.
func _release(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if not t.is_empty():
		match t.k:
			"haul":
				if t.s == "src" and t.from != -1:
					if t.from == 0:
						stock_reserved[t.r] -= t.n
					else:
						var b = building(t.from)
						if b != null:
							b.out_res[t.r] -= t.n
				_unreserve_dest(t, t.n)
			"gather", "farm":
				if t.has("t") and reserved.get(t.t, -1) == a.id:
					reserved.erase(t.t)
			"mill":
				if t.get("w", false):
					var b = building(t.b)
					if b != null:
						b.inp[R.LOGS] += 1
			"shelter":
				a.sh = 0
				a.inside = false
	_end(a)

func _abort(a: Dictionary) -> void:
	_release(a)

func _end(a: Dictionary) -> void:
	a.task = {}
	a.path = []
	a.work = 0

## Someone else took this tile (hero, a footprint): the agent working it gives up.
func _drop_task_on_tile(tk: int) -> void:
	var id: int = reserved[tk]
	for a in agents:
		if a.id == id:
			_release(a)
			return
	reserved.erase(tk)

func _nearest_storage(a: Dictionary):
	var best = null
	var best_d := 1 << 30
	var at := _agent_tile(a)
	for b in buildings:
		if b.done and def(b.kind).has("store"):
			var d := Defs.tile_dist(at, center(b))
			if d < best_d:
				best = b
				best_d = d
	return best

## Passable tiles touching a building's footprint (where colonists stand to use it).
func _ring_goals(b: Dictionary) -> Dictionary:
	var out := {}
	for oy in range(-1, b.h + 1):
		for ox in range(-1, b.w + 1):
			if ox >= 0 and ox < b.w and oy >= 0 and oy < b.h:
				continue
			if world.passable(b.x + ox, b.y + oy):
				out[Defs.tkey(b.x + ox, b.y + oy)] = true
	return out

## Tiles to stand on to work a resource tile: its neighbours (and itself if walkable).
func _tile_goals(p: Vector2i, include_self: bool) -> Dictionary:
	var out := {}
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if (ox == 0 and oy == 0) and not include_self:
				continue
			if world.passable(p.x + ox, p.y + oy):
				out[Defs.tkey(p.x + ox, p.y + oy)] = true
	return out

## Square-ring offsets out to radius, nearest first (Chebyshev, then Euclidean, then y, x).
static func _rings(radius: int) -> Array:
	if _ring_cache.is_empty():
		var all: Array = []
		for oy in range(-20, 21):
			for ox in range(-20, 21):
				all.append(Vector2i(ox, oy))
		all.sort_custom(func(p, q):
			var cp := maxi(absi(p.x), absi(p.y))
			var cq := maxi(absi(q.x), absi(q.y))
			if cp != cq: return cp < cq
			var ep: int = p.x * p.x + p.y * p.y
			var eq: int = q.x * q.x + q.y * q.y
			if ep != eq: return ep < eq
			if p.y != q.y: return p.y < q.y
			return p.x < q.x)
		_ring_cache = all
	var n := (2 * radius + 1) * (2 * radius + 1)
	return _ring_cache.slice(0, mini(n, _ring_cache.size()))

# --- Save / hash ----------------------------------------------------------------------

func to_dict() -> Dictionary:
	var rg: Array = []
	for k in regrow:
		rg.append([k, regrow[k][0], regrow[k][1], regrow[k][2]])
	var rs: Array = []
	for k in reserved:
		rs.append([k, reserved[k]])
	return {
		"stock": stock.duplicate(), "stock_reserved": stock_reserved.duplicate(),
		"storage_incoming": storage_incoming, "buildings": buildings.duplicate(true),
		"agents": agents.duplicate(true), "next_id": next_id, "home": [home.x, home.y],
		"regrow": rg, "reserved": rs, "eat_timer": eat_timer, "hunger": hunger,
		"produced": produced.duplicate(),
	}

func from_dict(d0: Dictionary) -> void:
	var d: Dictionary = _ints(d0)
	stock = d.stock
	stock_reserved = d.stock_reserved
	storage_incoming = d.storage_incoming
	buildings = d.buildings
	agents = d.agents
	next_id = d.next_id
	home = Vector2i(d.home[0], d.home[1])
	regrow.clear()
	for e in d.regrow:
		regrow[e[0]] = [e[1], e[2], e[3]]
	reserved.clear()
	for e in d.reserved:
		reserved[e[0]] = e[1]
	eat_timer = d.eat_timer
	hunger = d.hunger
	produced = d.produced
	for a in agents:
		a.merge(_agent_v3(), false)     # v2 saves: colonists come back healthy and outside
	_by_id.clear()
	world.blocked.clear()
	for b in buildings:
		_by_id[b.id] = b
		for t in footprint(b):
			world.blocked[t] = b.id

## JSON turns ints into floats; colony state has no real floats, so cast them all back.
static func _ints(v):
	match typeof(v):
		TYPE_FLOAT:
			return int(v)
		TYPE_ARRAY:
			var out: Array = []
			for e in v:
				out.append(_ints(e))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = _ints(v[k])
			return out
	return v

## Canonical text of the state (sorted keys) for hashing.
func canonical() -> String:
	return JSON.stringify(to_dict(), "", true)
