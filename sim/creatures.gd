extends RefCounted
## Creatures (stage 1B). Plain-Dict agents in id order, stepped by Sim after the hazards and
## before the colony. Never touches nodes, Input or wall-clock; randomness = the sim's RNG.
##  - Grazer (peaceful): wanders in small herds on grassland; the hero can hunt it (it and its
##    herd flee when hit); a kill puts food straight into the stockpile. Spawning keeps a few
##    around the colony (and around the hero when he is away from it).
##  - Night stalker (hostile): spawns at night (not on Peaceful) away from campfire light and
##    outside SAFE_RADIUS of the crate, hunts the nearest hero/colonist, never steps into
##    campfire light, and runs off and despawns at dawn.
## Local only: creatures spawn around the hero and the colony and are removed when far from
## both. Movement is a straight line with per-axis and sideways fallbacks (no A*): cheap.
##
## Creature fields: id, k (Defs.Creature), x, y, px, py (SUB; px/py = last tick, for render
## interpolation), hp, s (state: idle/walk/flee for grazers, hunt/leave/gone for stalkers),
## tx, ty (walk target, SUB), t (state timer), ax, ay (herd anchor tile), cd (bite cooldown),
## hit (hit-flash ticks), stun, sd (sideways-slide direction), tg (target: -1 none, 0 hero,
## else a colonist id), held (stage 2: id of the ranch worker coming to lead this grazer to a
## pen, 0 = wild; a held grazer stands still unless it is spooked into fleeing).

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain
const C = Defs.Creature
const SUB := Defs.SUB
const Pathfind = preload("res://sim/pathfind.gd")

static var reach_checks := 0      # debug/bench: herd-spot reach checks run (QA-2)
static var reach_usec := 0        # ... and their total cost in microseconds
static var warm_calls := 0        # debug/bench (creature-perf): background warm-ups of the home herd area that did work
static var reach_cold := 0        # debug/bench (creature-perf): reach checks whose area was not ready (search first)
const HERD_R_MIN := 16            # herd spots: this many tiles (Chebyshev) from the colony / hero at least ...
const HERD_R_MAX := 40            # ... and at most
const WARM_GAP := 3               # creature-perf: the home herd area is readied on every WARM_GAP-th tick of a spawn cycle
                                  # (never a spawn tick) while a home herd check is due; once ready or not due, only
const WARM_RECHECK := 45          # ... the calls at spawn_timer WARM_RECHECK and WARM_GAP (just before the spawn) look again
var _warm_ready := false          # derived (not saved): the home herd area was found ready (or no check due) this cycle

var list: Array = []
var next_id := 1
var spawn_timer := 0
var night_ticks := 0        # ticks since nightfall (first stalker waits a little)

var _fires: Array = []      # derived each tick: finished campfire tiles

func step(sim) -> void:
	refresh(sim)
	var night: bool = sim.is_night()
	night_ticks = night_ticks + 1 if night else 0
	spawn_timer -= 1
	if spawn_timer <= 0:
		spawn_timer = Defs.CREATURE_SPAWN_EVERY
		_spawn(sim, night)
		_warm_ready = false
	elif spawn_timer % WARM_GAP == 0 and (not _warm_ready or spawn_timer == WARM_GAP or spawn_timer == WARM_RECHECK):
		_warm_home(sim)
	var gone: Array = []
	for c in list:
		c.px = c.x
		c.py = c.y
		if c.hit > 0:
			c.hit -= 1
		if c.k == C.GRAZER:
			_tick_grazer(sim, c)
		else:
			_tick_stalker(sim, c, night)
		if c.hp <= 0 or c.s == "gone" or _far(sim, c):
			gone.append(c)
	for c in gone:
		list.erase(c)

## Rebuilds the derived light cache from the colony. Sim calls it at the start of every tick
## (QA-1: the hero's attack runs before step() and used a stale or, after a load, empty cache)
## and after loading a save.
func refresh(sim) -> void:
	_fires = sim.colony.campfire_tiles()

# --- Queries ----------------------------------------------------------------------------

static func tile_of(c: Dictionary) -> Vector2i:
	return Vector2i(c.x / SUB, c.y / SUB)

func count(kind: int) -> int:
	var n := 0
	for c in list:
		if c.k == kind:
			n += 1
	return n

func count_near(kind: int, at: Vector2i, r: int) -> int:
	var n := 0
	for c in list:
		if c.k == kind and Defs.tile_dist(tile_of(c), at) <= r:
			n += 1
	return n

## count_near without grazers a ranch worker found walled off (QA-2: `wall` = tick until which a
## colonist found no path to it). Walled herds no longer stop a reachable one spawning by the colony.
func count_near_open(kind: int, at: Vector2i, r: int, now: int) -> int:
	var n := 0
	for c in list:
		if c.k == kind and int(c.get("wall", 0)) <= now and Defs.tile_dist(tile_of(c), at) <= r:
			n += 1
	return n

## QA-2 cheap path check: a bounded A* (GRAZER_REACH_EXPAND nodes) from a herd spot to the crate.
## Runs only when a herd is about to spawn by the colony (at most once per CREATURE_SPAWN_EVERY,
## and only while fewer than GRAZER_HOME_MIN reachable grazers are near). Measured (laptop, warm):
## ~0.7-1.0 ms for a walled spot, ~2.1-2.4 ms for an open one; a pocket flood was slower (5.8 ms).
## Anything it misses is caught by the ranch: a rancher's failed path marks the grazer `wall`.
func _reaches_colony(sim, p: Vector2i) -> bool:
	var col = sim.colony
	if col.buildings.is_empty():
		return true
	var t0 := Time.get_ticks_usec()
	var crate: Dictionary = col.buildings[0]
	var goals: Dictionary = col._ring_goals(crate)
	# simfix4: the component check first (`check_first`): a spot with no way inside the search area was a full
	# GRAZER_REACH_EXPAND-node search (6-13 ms steps on the cloud runner, seeds 2, 6 and 16). Same answer.
	# perf5: that check runs on a budget of ORACLE_LABELS relabels and said "don't know" whenever more chunks were
	# stale (tick 0, after buildings went down), so the 1000-node search ran anyway (4-7 ms; seed 2 asks from spots
	# across water 15 times a game). Here the check runs in full first when the search would be boxed in its area
	# (`_boxed`: then it never leaves it, so "no open ground joins them there" means it fails); "joined" lets the
	# search skip its own check (that check only ends searches that can't succeed). Same answer either way.
	# creature-perf: the full check generated terrain and labelled chunks when its area was cold (the landing tick, a
	# herd spot past what the colony had loaded: 2-8 chunks, 6-18 ms on the cloud runner). `_warm_home` now readies the
	# whole home herd area on spread ticks, so the check runs only when its area is ready (then it is a flood over cached
	# labels); a cold area (the landing tick) goes straight to the bounded search, whose own check never generates.
	# The answer is the search's either way: "not joined in the boxed area" == "no path"; time only.
	var boxed := _boxed(col, p, goals)
	var k := -1
	if boxed and Pathfind.area_ready(sim.world, p, goals):
		k = Pathfind.connected(sim.world, p, goals, true)
	elif boxed:
		reach_cold += 1
	var ok := false
	if k != 0:
		ok = Pathfind.find(sim.world, p, goals, col.center(crate), Defs.GRAZER_REACH_EXPAND, k == -1 and not boxed,
			k != 1) != null
	reach_checks += 1
	reach_usec += Time.get_ticks_usec() - t0
	return ok

func by_id(id: int):
	for c in list:
		if c.id == id:
			return c
	return null

## True if a campfire lights this tile (night stalkers never step into it).
func lit(p: Vector2i) -> bool:
	for f: Vector2i in _fires:
		if Defs.tile_dist(p, f) <= Defs.LIGHT_RADIUS:
			return true
	return false

static func _sub_dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_delta_sub(ax, bx)), absi(ay - by))

## The creature the hero's swing hits: `prefer` if it is in reach, else the nearest in reach.
func in_reach(sim, prefer: int):
	var best = null
	var best_d := Defs.HERO_ATTACK_REACH + 1
	for c in list:
		var d := _sub_dist(c.x, c.y, sim.hero_x, sim.hero_y)
		if d > Defs.HERO_ATTACK_REACH:
			continue
		if c.id == prefer:
			return c
		if d < best_d:
			best = c
			best_d = d
	return best

## perf5: true if Pathfind.find from `p` to `goals` keeps its search inside the component check's area (the
## `boxed` test of Pathfind._find_win: every goal and the whole `_region` inside its window, one tile in).
static func _boxed(col, p: Vector2i, goals: Dictionary) -> bool:
	if goals.is_empty():
		return false
	var reg: Rect2i = col._region_tiles(p, goals.keys())
	if reg.size.x == 0:
		return false
	var sxm := posmod(p.x, Defs.WORLD_W)
	var h: int = Pathfind.HALF
	var w: int = Pathfind.WIN
	for k: int in goals:
		var gt := Defs.key_tile(k)
		var gx := Defs.wrap_dx(gt.x, p.x) + h
		var gy := gt.y - p.y + h
		if gx < 0 or gx >= w or gy < 0 or gy >= w:
			return false
	return reg.position.x - sxm + h >= 1 and reg.end.x - 1 - sxm + h <= w - 2 		and reg.position.y - p.y + h >= 1 and reg.end.y - 1 - p.y + h <= w - 2

## creature-perf: ready ONE chunk of the home herd area (Pathfind.warm_area: generate its terrain or label it) while
## the next spawn will look for a herd spot by the colony (fewer than GRAZER_HOME_MIN open grazers near it, as in
## `_spawn`): rare, so a colony with its herds pays ~2 creature counts per spawn cycle. Once the area is found ready (or
## no check is due) in a cycle, only the calls at WARM_RECHECK and WARM_GAP ticks before the spawn look again (a look
## that gets to warm_area syncs the building tiles and compares ~50 chunk snapshots: ~0.1-0.2 ms).
## The area = every reach check's area at once: the crate's ring plus the two far corners of the spot square
## (home +- HERD_R_MAX), so any spot's area lies inside it. Time only: labels and generated terrain are caches; the
## checks' answers and every search's result are a pure function of the world.
func _warm_home(sim) -> void:
	var col = sim.colony
	_warm_ready = true
	if col.buildings.is_empty() or count(C.GRAZER) >= Defs.GRAZER_MAX:
		return
	var home: Vector2i = col.home
	if count_near_open(C.GRAZER, home, Defs.CREATURE_ZONE, int(sim.tick)) >= Defs.GRAZER_HOME_MIN:
		return
	var goals: Dictionary = col._ring_goals(col.buildings[0]).duplicate()
	var hy := Defs.WORLD_HEIGHT_CHUNKS * Defs.CHUNK_SIZE - 1
	goals[Defs.tkey(posmod(home.x - HERD_R_MAX, Defs.WORLD_W), clampi(home.y - HERD_R_MAX, 0, hy))] = true
	goals[Defs.tkey(posmod(home.x + HERD_R_MAX, Defs.WORLD_W), clampi(home.y + HERD_R_MAX, 0, hy))] = true
	if Pathfind.warm_area(sim.world, home, goals):
		warm_calls += 1
		_warm_ready = false             # more may be left: keep going every WARM_GAP ticks

func _far(sim, c: Dictionary) -> bool:
	var p := tile_of(c)
	return Defs.tile_dist(p, sim.hero_tile()) > Defs.CREATURE_DESPAWN \
		and Defs.tile_dist(p, sim.colony.home) > Defs.CREATURE_DESPAWN

# --- Spawning ---------------------------------------------------------------------------

func _spawn(sim, night: bool) -> void:
	var hero: Vector2i = sim.hero_tile()
	var home: Vector2i = sim.colony.home
	var away: bool = Defs.tile_dist(hero, home) > Defs.CREATURE_ZONE
	if count(C.GRAZER) < Defs.GRAZER_MAX:
		if count_near_open(C.GRAZER, home, Defs.CREATURE_ZONE, int(sim.tick)) < Defs.GRAZER_HOME_MIN:
			_spawn_herd(sim, home)
		elif away and count_near(C.GRAZER, hero, Defs.CREATURE_ZONE) < Defs.GRAZER_HERO_MIN:
			_spawn_herd(sim, hero)
	var per: int = Defs.STALKER_PER_ZONE[sim.difficulty]
	if not night or per <= 0 or night_ticks < int(Defs.STALKER_FIRST_SPAWN[sim.difficulty]):
		return
	var zones: Array = [hero]
	if away:
		zones.append(home)
	for z: Vector2i in zones:
		if count_near(C.STALKER, z, Defs.CREATURE_ZONE) < per:
			var p := _find_spot(sim, z, 22, 34, C.STALKER)
			if p.x >= 0:
				spawn(C.STALKER, p)

func _spawn_herd(sim, around: Vector2i) -> void:
	var p := _find_spot(sim, around, HERD_R_MIN, HERD_R_MAX, C.GRAZER)
	if p.x < 0:
		return
	if around == sim.colony.home and not _reaches_colony(sim, p):
		return                  # QA-2: a herd by the colony must be one its ranch can walk to (seed 2)
	var n: int = sim.rng.randi_range(2, 4)
	var made := 0
	for off in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 1)]:
		if made >= n:
			break
		var q := Vector2i(posmod(p.x + off.x, Defs.WORLD_W), p.y + off.y)
		if sim.world.passable(q.x, q.y):
			var c := spawn(C.GRAZER, q)
			c.ax = p.x
			c.ay = p.y
			c.t = sim.rng.randi_range(10, 120)
			made += 1

## A random tile rmin..rmax (Chebyshev) from `center` that suits the kind, or (-1, -1).
func _find_spot(sim, center: Vector2i, rmin: int, rmax: int, kind: int) -> Vector2i:
	var w = sim.world
	for i in 12:
		var dx: int = sim.rng.randi_range(-rmax, rmax)
		var dy: int = sim.rng.randi_range(-rmax, rmax)
		if maxi(absi(dx), absi(dy)) < rmin:
			continue
		var p := Vector2i(posmod(center.x + dx, Defs.WORLD_W), center.y + dy)
		if not w.passable(p.x, p.y):
			continue
		if kind == C.GRAZER:
			if w.tile(p.x, p.y) != T.GRASS:
				continue
		else:
			if Defs.tile_dist(p, sim.colony.home) <= Defs.SAFE_RADIUS or lit(p) \
					or Defs.tile_dist(p, sim.hero_tile()) < 16:
				continue
		return p
	return Vector2i(-1, -1)

## Adds a creature at a tile (spawning; tests and the bench call it directly too).
func spawn(kind: int, p: Vector2i) -> Dictionary:
	var x := posmod(p.x, Defs.WORLD_W) * SUB + SUB / 2
	var y := p.y * SUB + SUB / 2
	var c := {"id": next_id, "k": kind, "x": x, "y": y, "px": x, "py": y,
		"hp": Defs.GRAZER_HP if kind == C.GRAZER else Defs.STALKER_HP,
		"s": "idle" if kind == C.GRAZER else "hunt", "tx": x, "ty": y, "t": 0,
		"ax": posmod(p.x, Defs.WORLD_W), "ay": p.y, "cd": 0, "hit": 0, "stun": 0, "sd": 0, "tg": -1, "held": 0}
	next_id += 1
	list.append(c)
	return c

# --- Behaviour ------------------------------------------------------------------------------

func _tick_grazer(sim, c: Dictionary) -> void:
	if int(c.get("held", 0)) != 0 and c.s != "flee":
		return                  # stage 2: a ranch worker is coming to lead it away; it waits
	match c.s:
		"idle":
			c.t -= 1
			if c.t <= 0:
				var p := Vector2i(posmod(c.ax + sim.rng.randi_range(-5, 5), Defs.WORLD_W), c.ay + sim.rng.randi_range(-5, 5))
				if sim.world.passable(p.x, p.y):
					c.tx = p.x * SUB + SUB / 2
					c.ty = p.y * SUB + SUB / 2
					c.s = "walk"
				else:
					c.t = 30
		"walk":
			if _toward(sim, c, c.tx, c.ty, Defs.GRAZER_SPEED, false) != 1:
				c.s = "idle"
				c.t = sim.rng.randi_range(60, 200)
		"flee":
			c.t -= 1
			_away(sim, c, sim.hero_x, sim.hero_y, Defs.GRAZER_FLEE_SPEED, false)
			if c.t <= 0:
				var p := tile_of(c)
				c.s = "idle"
				c.t = 45
				c.ax = p.x
				c.ay = p.y

func _tick_stalker(sim, c: Dictionary, night: bool) -> void:
	if c.cd > 0:
		c.cd -= 1
	var home: Vector2i = sim.colony.home
	if not night:
		# Dawn: run off (away from the colony) and vanish.
		if c.s != "leave":
			c.s = "leave"
			c.t = Defs.DAWN_LEAVE_TICKS
		c.t -= 1
		_away(sim, c, home.x * SUB + SUB / 2, home.y * SUB + SUB / 2, Defs.STALKER_SPEED * 3 / 2, false)
		if c.t <= 0:
			c.s = "gone"
		return
	var here := tile_of(c)
	if lit(here):
		# A campfire was lit next to it: back out of the light first.
		var f := _nearest_fire(here)
		_away(sim, c, f.x * SUB + SUB / 2, f.y * SUB + SUB / 2, Defs.STALKER_SPEED, false)
		return
	if c.stun > 0:
		c.stun -= 1
		return
	if (sim.tick + c.id) % 15 == 0 or not _target_ok(sim, c):
		_retarget(sim, c)
	var tgt := _target_pos(sim, c)
	var speed := Defs.STALKER_SPEED if c.tg >= 0 else Defs.STALKER_SPEED / 2
	if _sub_dist(c.x, c.y, tgt.x, tgt.y) > Defs.STALKER_BITE_REACH:
		_toward(sim, c, tgt.x, tgt.y, speed, true)
	if c.tg >= 0 and c.cd <= 0 and _sub_dist(c.x, c.y, tgt.x, tgt.y) <= Defs.STALKER_BITE_REACH:
		c.cd = Defs.STALKER_BITE_TICKS
		var dmg: int = Defs.STALKER_DMG[sim.difficulty]
		if c.tg == 0:
			sim.hurt_hero(dmg, "a night stalker")
		else:
			var a = sim.colony.agent(c.tg)
			if a != null:
				sim.colony.hurt(a, dmg, "a night stalker")

func _nearest_fire(p: Vector2i) -> Vector2i:
	var best: Vector2i = _fires[0]
	for f: Vector2i in _fires:
		if Defs.tile_dist(p, f) < Defs.tile_dist(p, best):
			best = f
	return best

## Hero (0) or a colonist out in the open, not downed, not in campfire light.
func _valid_target(sim, tg: int) -> bool:
	if tg == 0:   # QA-1: a hero just back from a knock-out (hero_guard) is left alone
		return sim.hero_down == 0 and sim.hero_guard == 0 and not lit(sim.hero_tile())
	var a = sim.colony.agent(tg)
	return a != null and not a.inside and not a.down and a.hp > 0 \
		and not lit(Vector2i(a.x / SUB, a.y / SUB))

func _target_ok(sim, c: Dictionary) -> bool:
	return c.tg < 0 or _valid_target(sim, c.tg)

func _retarget(sim, c: Dictionary) -> void:
	var here := tile_of(c)
	c.tg = -1
	var best_d := Defs.STALKER_AGGRO + 1
	if _valid_target(sim, 0):
		var d := Defs.tile_dist(here, sim.hero_tile())
		if d < best_d:
			best_d = d
			c.tg = 0
	for a in sim.colony.agents:
		var d := Defs.tile_dist(here, Vector2i(a.x / SUB, a.y / SUB))
		if d < best_d and _valid_target(sim, a.id):
			best_d = d
			c.tg = a.id

## Where it is heading (SUB): its target, else prowl toward the hero (or the colony if he is down).
func _target_pos(sim, c: Dictionary) -> Vector2i:
	if c.tg == 0 or (c.tg < 0 and sim.hero_down == 0):
		return Vector2i(sim.hero_x, sim.hero_y)
	if c.tg > 0:
		var a = sim.colony.agent(c.tg)
		if a != null:
			return Vector2i(a.x, a.y)
	var h: Vector2i = sim.colony.home
	return Vector2i(h.x * SUB + SUB / 2, h.y * SUB + SUB / 2)

## The hero hit it. Grazers (and their herd) flee, or die and feed the colony; stalkers reel back.
func hit(sim, c: Dictionary, dmg: int) -> void:
	c.hp -= dmg
	c.hit = 6
	if c.k == C.GRAZER:
		if c.hp <= 0:
			# Stage 2: the kill goes into the hero's pack as meat (DESIGN "Hero carrying").
			var got: int = sim.pack_add(Defs.Res.MEAT, Defs.GRAZER_MEAT)
			sim.colony.produced[Defs.Res.MEAT] += Defs.GRAZER_MEAT
			sim.event("Hunted a grazer: +%d meat in your pack%s" % [got, "" if got == Defs.GRAZER_MEAT else " (pack full)"])
			return
		var here := tile_of(c)
		for o in list:
			if o.k == C.GRAZER and o.hp > 0 and Defs.tile_dist(tile_of(o), here) <= 8:
				o.s = "flee"
				o.t = Defs.GRAZER_FLEE_TICKS
	else:
		c.stun = 8
		_away(sim, c, sim.hero_x, sim.hero_y, SUB / 2, true)    # knock-back
		if c.hp <= 0:
			sim.event("Night stalker slain.")

# --- Movement -------------------------------------------------------------------------------

## Step away from a point (SUB).
func _away(sim, c: Dictionary, fx: int, fy: int, speed: int, avoid_light: bool) -> void:
	var dx := signi(Defs.wrap_delta_sub(c.x, fx))
	var dy := signi(c.y - fy)
	if dx == 0 and dy == 0:
		dx = 1
	_toward(sim, c, c.x + dx * SUB * 4, c.y + dy * SUB * 4, speed, avoid_light)

## One step toward (tx, ty) in SUB. 0 = already there, 1 = moved, 2 = blocked.
## Tries the straight step, then each axis alone, then slides sideways (keeping the same side
## while blocked) so creatures work their way around obstacles without path searches.
func _toward(sim, c: Dictionary, tx: int, ty: int, speed: int, avoid_light: bool) -> int:
	var dx := Defs.wrap_delta_sub(tx, c.x)
	var dy: int = ty - c.y
	if dx == 0 and dy == 0:
		return 0
	var sp := speed if (dx == 0 or dy == 0) else maxi(1, speed * 7 / 10)
	var mx := clampi(dx, -sp, sp)
	var my := clampi(dy, -sp, sp)
	if _try(sim, c, mx, my, avoid_light):
		c.sd = 0
		return 1
	if (mx != 0 and _try(sim, c, mx, 0, avoid_light)) or (my != 0 and _try(sim, c, 0, my, avoid_light)):
		return 1
	if c.sd == 0:
		c.sd = 1 if sim.rng.randi_range(0, 1) == 0 else -1
	if _try(sim, c, -signi(my) * c.sd * speed, signi(mx) * c.sd * speed, avoid_light):
		return 1
	c.sd = -c.sd
	return 2

func _try(sim, c: Dictionary, mx: int, my: int, avoid_light: bool) -> bool:
	if mx == 0 and my == 0:
		return false
	var nx := posmod(c.x + mx, Defs.WORLD_W_SUB)
	var ny: int = c.y + my
	if ny < 0:
		return false
	var p := Vector2i(nx / SUB, ny / SUB)
	if not sim.world.passable(p.x, p.y):
		return false
	if avoid_light and lit(p) and not lit(tile_of(c)):
		return false
	c.x = nx
	c.y = ny
	return true

# --- Save / hash ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"list": list.duplicate(true), "next_id": next_id, "spawn_timer": spawn_timer, "night_ticks": night_ticks}

func from_dict(d0: Dictionary) -> void:
	var d: Dictionary = _ints(d0)
	list = d.get("list", [])
	next_id = int(d.get("next_id", 1))
	spawn_timer = int(d.get("spawn_timer", 0))
	night_ticks = int(d.get("night_ticks", 0))

func canonical() -> String:
	return JSON.stringify(to_dict(), "", true)

## JSON turns ints into floats; creature state has no real floats.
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
