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
## Multiplayer (lane mp-creatures, net/MP_CONTRACT.md 7): one creature list for the shared world. Spawn zones,
## herd checks and "far" are per PRESENT player (hero and home); an offline hero is out of the world (never a
## target, a zone or a keep-alive). Targets are the nearest present hero or any colony's colonist (agent ids are
## world-unique); light comes from every colony's campfires; the safe radius holds round every colony's crate.
## Every loop runs in pid order (players, then each colony's agents in list order), so every machine agrees.
## With one player each loop has one entry and the RNG draws, targets and saves are exactly the old ones.
## One player online (single-player, N=1): step() runs the pre-multiplayer single-hero code instead (e987d01b's
## step inline, its helpers under *1 names; lane mp-creatures4): the MP path's per-tick player scan and per-creature
## lookups made a one-player tick ~3% slower. Both paths give the same results with one present player (hashes equal).
##
## Creature fields: id, k (Defs.Creature), x, y, px, py (SUB; px/py = last tick, for render
## interpolation), hp, s (state: idle/walk/flee for grazers, hunt/leave/gone for stalkers),
## tx, ty (walk target, SUB), t (state timer), ax, ay (herd anchor tile), cd (bite cooldown),
## hit (hit-flash ticks), stun, sd (sideways-slide direction), tg (target: -1 none, 0 hero,
## else a colonist id; multiplayer: -1 - pid for player pid >= 1's hero, see hero_tg), held (stage 2: id of the ranch worker coming to lead this grazer to a
## pen, 0 = wild; a held grazer stands still unless it is spooked into fleeing).

const Defs = preload("res://sim/defs.gd")
const T = Defs.Terrain
const C = Defs.Creature
const SUB := Defs.SUB
const Pathfind = preload("res://sim/pathfind.gd")
const Raids = preload("res://sim/army/raids.gd")
const Sun = preload("res://sim/sun.gd")   # lane sun-l1: a stalker's local night (Sun.night_arc)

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

var _fires: Array = []      # derived each tick: finished campfire tiles (every colony's, pid order)
# Derived at the top of every step() (not saved; heroes do not move and presence does not change inside a step):
# the PRESENT players (and those elsewhere in space, see _scan_players) in pid order, with their hero tile / hero
# position (SUB) / home tile / home centre (SUB).
var _pres := PackedInt32Array()
var _hero_t: Array[Vector2i] = []
var _hero_s: Array[Vector2i] = []
var _home_t: Array[Vector2i] = []
var _home_s: Array[Vector2i] = []
var _n1 := false            # exactly one present player of two or more (fast paths below use _hero0 / _home0)
var _hero0 := Vector2i.ZERO
var _home0 := Vector2i.ZERO
var _acol = null            # the colony _agent() found its colonist in
## Army H12 (lane army-raids-wire): the sim's raids object (sim/army/raids.gd), set by Sim; NOT saved. Read only at a
## multiplayer spawn: each present player's night pack is Raids.creature_pack(per, raids.colony_mod_bp(pid, tick)),
## so a shielded colony (offline, return window, new-colony / re-protection) gets no pack. null = unchanged.
var raids = null
## Diagnostic only (army-wire-b; coordinator decision 2): night packs cut to zero by a colony shield since this object
## was made. Not saved, not hashed, no sim effect (the peace tool reads it for `PEACE first_army ... kind=pack_shield`).
var shield_skipped := 0

func step(sim) -> void:
	var ps: Array = sim.players
	if ps.size() != 1 or not ps[0].present or ps[0].colony == null:
		_step_mp(sim)           # two or more players, or one offline (an MP world opened alone) or with no colony
		return
	# One player online (N=1): e987d01b's single-hero step, inline so single-player pays one check and no extra call
	# (see "One player" below). Two changes, same results: refresh(sim) is inlined (one player: sim.colony is his),
	# and the despawn check (e987d01b's _far) reads the hero tile and the home once per tick, not once per creature
	# (nothing in this step moves the hero or the home).
	_fires = sim.colony.campfire_tiles()
	var night: bool = sim.is_night()
	night_ticks = night_ticks + 1 if night else 0
	spawn_timer -= 1
	if spawn_timer <= 0:
		spawn_timer = Defs.CREATURE_SPAWN_EVERY
		_spawn1(sim, night)
		_warm_ready = false
	elif spawn_timer % WARM_GAP == 0 and (not _warm_ready or spawn_timer == WARM_GAP or spawn_timer == WARM_RECHECK):
		_warm_home1(sim)
	var ht: Vector2i = sim.hero_tile()
	var hm: Vector2i = sim.colony.home
	var sun: bool = sim.sun_on   # lane sun-l1: a stalker leaves at ITS dawn (local time where it stands)
	var arc: Vector2i = Sun.night_arc(sim.day_time) if sun else Vector2i.ZERO   # night columns, once a step (= sim.is_night_at)
	var gone: Array = []
	for c in list:
		c.px = c.x
		c.py = c.y
		if c.hit > 0:
			c.hit -= 1
		if c.k == C.GRAZER:
			_tick_grazer1(sim, c)
		else:
			_tick_stalker1(sim, c, (posmod(c.x / SUB - arc.x, Defs.WORLD_W) < arc.y) if sun else night)
		if c.hp <= 0 or c.s == "gone":
			gone.append(c)
		else:
			var p := Vector2i(c.x / SUB, c.y / SUB)
			if Defs.tile_dist(p, ht) > Defs.CREATURE_DESPAWN and Defs.tile_dist(p, hm) > Defs.CREATURE_DESPAWN:
				gone.append(c)
	for c in gone:
		list.erase(c)

## Two or more players, or one who is offline or on another planet: every present player, in pid order.
func _step_mp(sim) -> void:
	refresh(sim)
	_scan_players(sim)
	var night: bool = sim.is_night()
	night_ticks = night_ticks + 1 if night else 0
	spawn_timer -= 1
	if spawn_timer <= 0:
		spawn_timer = Defs.CREATURE_SPAWN_EVERY
		_spawn(sim, night)
		_warm_ready = false
	elif spawn_timer % WARM_GAP == 0 and (not _warm_ready or spawn_timer == WARM_GAP or spawn_timer == WARM_RECHECK):
		_warm_home(sim)
	var sun: bool = sim.sun_on   # lane sun-l1: a stalker leaves at ITS dawn (local time where it stands)
	var arc: Vector2i = Sun.night_arc(sim.day_time) if sun else Vector2i.ZERO   # night columns, once a step (= sim.is_night_at)
	var gone: Array = []
	for c in list:
		c.px = c.x
		c.py = c.y
		if c.hit > 0:
			c.hit -= 1
		if c.k == C.GRAZER:
			_tick_grazer(sim, c)
		else:
			_tick_stalker(sim, c, (posmod(c.x / SUB - arc.x, Defs.WORLD_W) < arc.y) if sun else night)
		if c.hp <= 0 or c.s == "gone" or _far(c):
			gone.append(c)
	for c in gone:
		list.erase(c)

## Rebuilds the derived light cache from the colony. Sim calls it at the start of every tick
## (QA-1: the hero's attack runs before step() and used a stale or, after a load, empty cache)
## and after loading a save.
func refresh(sim) -> void:
	var ps: Array = sim.players
	if ps.size() == 1 and sim.colony != null:
		_fires = sim.colony.campfire_tiles()      # one player: always acting (sim.colony is his)
		return
	_fires = []
	for p in ps:
		if p.colony != null:
			_fires.append_array(p.colony.campfire_tiles())

## The present players' heroes and homes for this step (see _pres). The acting player's live hero is the compat one.
## SPACE: a player whose hero is on another planet counts too (Sim.online): his hunters need the herds round his home.
## His own place in the lists is his home then, and nothing runs from him or to him (_nearest_hero, _hero_ok).
func _scan_players(sim) -> void:
	# Written in place (resized only when the present count changes): no per-tick allocations at N=1.
	var ps: Array = sim.players
	var n := 0
	for p in ps:
		if p.colony != null and sim.online(p.pid):
			n += 1
	if n != _pres.size():
		_pres.resize(n)
		_hero_t.resize(n)
		_hero_s.resize(n)
		_home_t.resize(n)
		_home_s.resize(n)
	var act: int = sim.acting
	var i := 0
	for p in ps:
		if p.colony == null or not sim.online(p.pid):
			continue
		var h: Vector2i = p.colony.home
		var hs: Vector2i
		if not p.present:
			hs = Vector2i(h.x * SUB + SUB / 2, h.y * SUB + SUB / 2)
		elif p.pid == act:
			hs = Vector2i(sim.hero_x, sim.hero_y)
		else:
			hs = Vector2i(p.hero.x, p.hero.y)
		_pres[i] = p.pid
		_hero_s[i] = hs
		_hero_t[i] = Vector2i(hs.x / SUB, hs.y / SUB)
		_home_t[i] = h
		_home_s[i] = Vector2i(h.x * SUB + SUB / 2, h.y * SUB + SUB / 2)
		i += 1
	_n1 = n == 1
	if _n1:
		_hero0 = _hero_t[0]
		_home0 = _home_t[0]

## Target code of player `pid`'s hero: 0 for player 0 (as before multiplayer: saves and hashes unchanged), -1 - pid
## for the others (-2, -3, ...; -1 stays "no target"; colonists are > 0).
static func hero_tg(pid: int) -> int:
	return 0 if pid == 0 else -1 - pid

## The hero pid a target code names, or -1 (no target, or a colonist).
static func tg_pid(tg: int) -> int:
	if tg == 0:
		return 0
	return -1 - tg if tg <= -2 else -1

## Player `pid`'s hero position (SUB), live (the acting player's is the compat one).
static func _hero_pos(sim, pid: int) -> Vector2i:
	if pid == sim.acting:
		return Vector2i(sim.hero_x, sim.hero_y)
	var h = sim.players[pid].hero
	return Vector2i(h.x, h.y)

static func _hero_down(sim, pid: int) -> bool:
	if pid == sim.acting:
		return sim.hero_down != 0
	return sim.players[pid].hero.down != 0

## Colonist `id` in any colony (pid order; ids are world-unique), or null. Sets _acol to its colony.
func _agent(sim, id: int):
	var ps: Array = sim.players
	if ps.size() == 1:
		_acol = ps[0].colony
		return _acol.agent(id) if _acol != null else null
	for p in ps:
		if p.colony == null:
			continue
		var a = p.colony.agent(id)
		if a != null:
			_acol = p.colony
			return a
	return null

## Index into _pres of the present hero nearest (SUB) to x, y (`up`: not knocked out only), -1 none; ties: lower pid.
func _nearest_hero(sim, x: int, y: int, up: bool) -> int:
	var best := -1
	var best_d := 0
	var many: bool = _pres.size() > 1
	for i in _pres.size():
		if not sim.players[_pres[i]].present or (up and _hero_down(sim, _pres[i])):
			continue
		var d: int = _sub_dist(x, y, _hero_s[i].x, _hero_s[i].y) if many else 0
		if best < 0 or d < best_d:
			best = i
			best_d = d
	return best

## Index into _pres of the present home nearest (SUB) to x, y, -1 none; ties: lower pid.
func _nearest_home(x: int, y: int) -> int:
	var best := -1
	var best_d := 0
	var many: bool = _pres.size() > 1
	for i in _pres.size():
		var d: int = _sub_dist(x, y, _home_s[i].x, _home_s[i].y) if many else 0
		if best < 0 or d < best_d:
			best = i
			best_d = d
	return best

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
func _reaches_colony(sim, p: Vector2i, col = null) -> bool:
	if col == null:
		col = sim.colony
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
## mp-creatures: every online player's home area in pid order, still one chunk per call (the first with work).
## Reads sim.players itself (not _pres): tests call it on its own.
func _warm_home(sim) -> void:
	_warm_ready = true
	var n := 0
	for q in sim.players:
		if q.colony != null and sim.online(q.pid):
			n += 1
	if count(C.GRAZER) >= Defs.GRAZER_MAX * n:
		return
	for q in sim.players:
		if q.colony == null or not sim.online(q.pid):
			continue
		var col = q.colony
		if col.buildings.is_empty():
			continue
		var home: Vector2i = col.home
		if count_near_open(C.GRAZER, home, Defs.CREATURE_ZONE, int(sim.tick)) >= Defs.GRAZER_HOME_MIN:
			continue
		var goals: Dictionary = col._ring_goals(col.buildings[0]).duplicate()
		var hy := Defs.WORLD_HEIGHT_CHUNKS * Defs.CHUNK_SIZE - 1
		goals[Defs.tkey(posmod(home.x - HERD_R_MAX, Defs.WORLD_W), clampi(home.y - HERD_R_MAX, 0, hy))] = true
		goals[Defs.tkey(posmod(home.x + HERD_R_MAX, Defs.WORLD_W), clampi(home.y + HERD_R_MAX, 0, hy))] = true
		if Pathfind.warm_area(sim.world, home, goals):
			warm_calls += 1
			_warm_ready = false             # more may be left: keep going every WARM_GAP ticks
			return

## Far from every present hero and every present player's home (an offline player keeps nothing alive).
func _far(c: Dictionary) -> bool:
	var p := tile_of(c)
	if _n1:
		return Defs.tile_dist(p, _hero0) > Defs.CREATURE_DESPAWN and Defs.tile_dist(p, _home0) > Defs.CREATURE_DESPAWN
	for z: Vector2i in _hero_t:
		if Defs.tile_dist(p, z) <= Defs.CREATURE_DESPAWN:
			return false
	for z: Vector2i in _home_t:
		if Defs.tile_dist(p, z) <= Defs.CREATURE_DESPAWN:
			return false
	return true

# --- Spawning ---------------------------------------------------------------------------

## Per present player in pid order: herds by the home (else by a hero away from it), then night stalkers round the
## hero (and the home while he is away). The grazer cap is GRAZER_MAX per present player.
func _spawn(sim, night: bool) -> void:
	var cap: int = Defs.GRAZER_MAX * _pres.size()
	for i in _pres.size():
		var hero: Vector2i = _hero_t[i]
		var home: Vector2i = _home_t[i]
		if count(C.GRAZER) < cap:
			if count_near_open(C.GRAZER, home, Defs.CREATURE_ZONE, int(sim.tick)) < Defs.GRAZER_HOME_MIN:
				_spawn_herd(sim, home, sim.players[_pres[i]].colony)
			elif Defs.tile_dist(hero, home) > Defs.CREATURE_ZONE \
					and count_near(C.GRAZER, hero, Defs.CREATURE_ZONE) < Defs.GRAZER_HERO_MIN:
				_spawn_herd(sim, hero, null)
	var per: int = Defs.STALKER_PER_ZONE[sim.difficulty]
	if sim.sun_on:
		_spawn_sun(sim, per)   # lane sun-l1: each zone's own local night (and a joiner's first-night grace)
		return
	if not night or per <= 0 or night_ticks < int(Defs.STALKER_FIRST_SPAWN[sim.difficulty]):
		return
	for i in _pres.size():
		var hero: Vector2i = _hero_t[i]
		var home: Vector2i = _home_t[i]
		var n := per if raids == null else Raids.creature_pack(per, raids.colony_mod_bp(_pres[i], int(sim.tick)))
		if n <= 0:
			if per > 0:
				shield_skipped += 1   # diagnostic only (not saved, not hashed)
			continue   # shielded colony: no pack round its hero or home
		_spawn_stalker(sim, hero, n)
		if Defs.tile_dist(hero, home) > Defs.CREATURE_ZONE:
			_spawn_stalker(sim, home, n)

## Lane sun-l1 (sun on): _spawn's night packs, per present player in pid order, each zone (round the hero; round the
## home too while the hero is away) only once it has been local night there for STALKER_FIRST_SPAWN (counted from a
## joiner's landing on its first night: sim.sun_night_age).
func _spawn_sun(sim, per: int) -> void:
	if per <= 0:
		return
	var first := int(Defs.STALKER_FIRST_SPAWN[sim.difficulty])
	for i in _pres.size():
		var pid: int = _pres[i]
		var hero: Vector2i = _hero_t[i]
		var home: Vector2i = _home_t[i]
		var at_hero: bool = sim.sun_night_age(pid, hero.x) >= first
		var at_home: bool = Defs.tile_dist(hero, home) > Defs.CREATURE_ZONE and sim.sun_night_age(pid, home.x) >= first
		if not at_hero and not at_home:
			continue
		var n := per if raids == null else Raids.creature_pack(per, raids.colony_mod_bp(pid, int(sim.tick)))
		if n <= 0:
			shield_skipped += 1   # diagnostic only (not saved, not hashed)
			continue   # shielded colony: no pack round its hero or home
		if at_hero:
			_spawn_stalker(sim, hero, n)
		if at_home:
			_spawn_stalker(sim, home, n)

func _spawn_stalker(sim, z: Vector2i, per: int) -> void:
	if count_near(C.STALKER, z, Defs.CREATURE_ZONE) < per:
		var p := _find_spot(sim, z, 22, 34, C.STALKER)
		if p.x >= 0:
			spawn(C.STALKER, p)

## `col`: the colony whose home `around` is (its ranch must reach the herd), null for a herd by a hero.
func _spawn_herd(sim, around: Vector2i, col) -> void:
	var p := _find_spot(sim, around, HERD_R_MIN, HERD_R_MAX, C.GRAZER)
	if p.x < 0:
		return
	if col != null and not _reaches_colony(sim, p, col):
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
## Inside SAFE_RADIUS of any colony's crate (offline players' too).
static func _near_crate(sim, p: Vector2i) -> bool:
	for q in sim.players:
		if q.colony != null and Defs.tile_dist(p, q.colony.home) <= Defs.SAFE_RADIUS:
			return true
	return false

## Closer than r tiles to a present hero.
func _near_hero(p: Vector2i, r: int) -> bool:
	for z: Vector2i in _hero_t:
		if Defs.tile_dist(p, z) < r:
			return true
	return false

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
			if _near_crate(sim, p) or lit(p) or _near_hero(p, 16):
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
			var hi := _nearest_hero(sim, c.x, c.y, false)     # flee the nearest present hero
			if hi >= 0:
				_away(sim, c, _hero_s[hi].x, _hero_s[hi].y, Defs.GRAZER_FLEE_SPEED, false)
			if c.t <= 0:
				var p := tile_of(c)
				c.s = "idle"
				c.t = 45
				c.ax = p.x
				c.ay = p.y

func _tick_stalker(sim, c: Dictionary, night: bool) -> void:
	if c.cd > 0:
		c.cd -= 1
	if not night:
		# Dawn: run off (away from the nearest present colony) and vanish.
		if c.s != "leave":
			c.s = "leave"
			c.t = Defs.DAWN_LEAVE_TICKS
		c.t -= 1
		var mi := _nearest_home(c.x, c.y)
		if mi >= 0:
			_away(sim, c, _home_s[mi].x, _home_s[mi].y, Defs.STALKER_SPEED * 3 / 2, false)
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
	if _leave_alone(sim, c):
		return
	if (sim.tick + c.id) % 15 == 0 or not _target_ok(sim, c):
		_retarget(sim, c)
	var tgt := _target_pos(sim, c)
	var speed := Defs.STALKER_SPEED if c.tg != -1 else Defs.STALKER_SPEED / 2
	if _sub_dist(c.x, c.y, tgt.x, tgt.y) > Defs.STALKER_BITE_REACH:
		_toward(sim, c, tgt.x, tgt.y, speed, true)
	if c.tg != -1 and c.cd <= 0 and _sub_dist(c.x, c.y, tgt.x, tgt.y) <= Defs.STALKER_BITE_REACH:
		c.cd = Defs.STALKER_BITE_TICKS
		var dmg: int = Defs.STALKER_DMG[sim.difficulty]
		var hp := tg_pid(c.tg)
		if hp >= 0:
			bite_hero(sim, dmg, hp)
		else:
			var a = _agent(sim, c.tg)
			if a != null:
				_acol.hurt(a, dmg, "a night stalker")

## Lane fs-fix-ui (play-1216b R6: the hero was knocked out every night on Chill, even from full health): on Chill a
## night stalker's bite never takes a hero below CHILL_BITE_FLOOR. It still stalks, bites and stops the regen, so it
## scares; with cold's own Chill floor (Defs.HERO_COLD_FLOOR) a full-health hero always lives through the night.
## Hard is unchanged. pid -1 = the acting player.
const CHILL_BITE_FLOOR := Defs.HERO_HP / 2

static func bite_hero(sim, dmg: int, pid := -1) -> void:
	if sim.difficulty == Defs.Difficulty.CHILL:
		var hp: int = sim.hero_hp if pid < 0 or pid == sim.acting else int(sim.players[pid].hero.hp)
		dmg = mini(dmg, hp - CHILL_BITE_FLOOR)
		if dmg <= 0:
			return
	sim.hurt_hero(dmg, "a night stalker", pid)

## playfix-1222 (the knock-out loop on Hard: 6 s of protection, then the same stalker again): for HERO_RESPAWN_CALM
## ticks after a hero comes back, the stalkers round him walk away and hunt nobody there. Hitting one ends it (hit()).
## A guard above that is a ride on a vessel (Sim.ABOARD_GUARD): nothing changes there.
static func _calm(guard: int, down: int) -> bool:
	return guard > 0 and guard <= Defs.HERO_RESPAWN_CALM and down == 0

## True when stalker c keeps off a present hero who just came back (pid order; the first one near enough decides).
func _leave_alone(sim, c: Dictionary) -> bool:
	for i in _pres.size():
		var pid: int = _pres[i]
		if not sim.players[pid].present:   # SPACE: his place in the list is his home, and his guard stands still while he is away
			continue
		var h = null if pid == sim.acting else sim.players[pid].hero
		if _calm(sim.hero_guard if h == null else h.guard, sim.hero_down if h == null else h.down) \
				and _walk_off(sim, c, _hero_t[i], _hero_s[i]):
			return true
	return false

## One step away from a hero at tile `at` (`from` in SUB) when within HERO_CALM_TILES, or a wait just outside.
## False = too far off to care. No random draw: the side it slides round a wall comes from its id.
func _walk_off(sim, c: Dictionary, at: Vector2i, from: Vector2i) -> bool:
	var d := Defs.tile_dist(tile_of(c), at)
	if d > Defs.HERO_CALM_TILES + Defs.HERO_CALM_EDGE:
		return false
	c.tg = -1
	if d <= Defs.HERO_CALM_TILES:
		if c.sd == 0:
			c.sd = 1 if c.id % 2 == 0 else -1
		_away(sim, c, from.x, from.y, Defs.STALKER_SPEED, true)
	return true

func _nearest_fire(p: Vector2i) -> Vector2i:
	var best: Vector2i = _fires[0]
	for f: Vector2i in _fires:
		if Defs.tile_dist(p, f) < Defs.tile_dist(p, best):
			best = f
	return best

## Hero (0) or a colonist out in the open, not downed, not in campfire light.
## mp-creatures: a hero target is any present player's (hero_tg code); colonists come from every colony.
func _valid_target(sim, tg: int) -> bool:
	var hp := tg_pid(tg)
	if hp >= 0:
		return _hero_ok(sim, hp)
	var a = _agent(sim, tg) if tg > 0 else null
	return a != null and _agent_ok(a)

## Player pid's hero can be hunted: present (online), up, not guarded, not in campfire light.
## QA-1: a hero just back from a knock-out (hero_guard) is left alone.
func _hero_ok(sim, pid: int) -> bool:
	var p = sim.player(pid)
	if p == null or not p.present:
		return false
	if pid == sim.acting:
		return sim.hero_down == 0 and sim.hero_guard == 0 and not lit(sim.hero_tile())
	var h = p.hero
	return h.down == 0 and h.guard == 0 and not lit(h.tile())

func _agent_ok(a: Dictionary) -> bool:
	return not a.inside and not a.down and a.hp > 0 and not lit(Vector2i(a.x / SUB, a.y / SUB))

func _target_ok(sim, c: Dictionary) -> bool:
	return c.tg == -1 or _valid_target(sim, c.tg)

## The nearest valid target within STALKER_AGGRO: present heroes in pid order, then every colony's colonists (pid
## order, then list order); the first at the smallest distance wins.
func _retarget(sim, c: Dictionary) -> void:
	var here := tile_of(c)
	c.tg = -1
	var best_d := Defs.STALKER_AGGRO + 1
	for i in _pres.size():
		var pid: int = _pres[i]
		if _hero_ok(sim, pid):
			var d := Defs.tile_dist(here, _hero_t[i])
			if d < best_d:
				best_d = d
				c.tg = hero_tg(pid)
	for p in sim.players:
		if p.colony == null:
			continue
		for a in p.colony.agents:
			var d := Defs.tile_dist(here, Vector2i(a.x / SUB, a.y / SUB))
			if d < best_d and _agent_ok(a):
				best_d = d
				c.tg = a.id

## Where it is heading (SUB): its target, else prowl toward the hero (or the colony if he is down).
## mp-creatures: no target = prowl toward the nearest present hero who is up, else the nearest present home.
func _target_pos(sim, c: Dictionary) -> Vector2i:
	var hp := tg_pid(c.tg)
	if hp >= 0:
		return _hero_pos(sim, hp)
	if c.tg == -1:
		var hi := _nearest_hero(sim, c.x, c.y, true)
		if hi >= 0:
			return _hero_s[hi]
	else:
		var a = _agent(sim, c.tg)
		if a != null:
			return Vector2i(a.x, a.y)
	var mi := _nearest_home(c.x, c.y)
	return _home_s[mi] if mi >= 0 else Vector2i(c.x, c.y)

## The hero hit it. Grazers (and their herd) flee, or die and feed the colony; stalkers reel back.
func hit(sim, c: Dictionary, dmg: int) -> void:
	c.hp -= dmg
	c.hit = 6
	if c.k == C.GRAZER:
		if c.hp <= 0:
			# Stage 2: the kill goes into the hero's pack as meat (DESIGN "Hero carrying").
			var got: int = sim.pack_add(Defs.Res.MEAT, Defs.GRAZER_MEAT)
			if sim.colony != null: sim.colony.produced[Defs.Res.MEAT] += Defs.GRAZER_MEAT
			sim.event("Hunted a grazer: +%d meat in your pack%s" % [got, "" if got == Defs.GRAZER_MEAT else " (pack full)"],
				sim.acting)    # the hunter (hit() runs in his hero phase)
			return
		var here := tile_of(c)
		for o in list:
			if o.k == C.GRAZER and o.hp > 0 and Defs.tile_dist(tile_of(o), here) <= 8:
				o.s = "flee"
				o.t = Defs.GRAZER_FLEE_TICKS
	else:
		if _calm(sim.hero_guard, 0):
			sim.hero_guard = 0      # playfix-1222: he picked the fight, so the calm after a knock-out is over
		c.stun = 8
		_away(sim, c, sim.hero_x, sim.hero_y, SUB / 2, true)    # knock-back
		if c.hp <= 0:
			sim.event("Night stalker slain.", sim.acting)

# --- One player (N=1) ------------------------------------------------------------------------
# lane mp-creatures4: step() runs these when the world has one player and he is online (single-player). They are
# e987d01b's (pre-multiplayer) single-hero helpers (its step is inline in step()), verbatim but for the *1 names: one
# hero (sim.hero_x / hero_y, the compat names, always the only player's), one colony (sim.colony), target 0 = the hero.
# No player scan, no per-creature nearest-hero / nearest-home lookups. With one present player the multiplayer
# functions above give the same results (same RNG draws, targets, moves; the perf A/B's hashes prove it), so a world
# can switch paths between ticks (a second player joining or leaving) with nothing to carry over: the one-player step
# reads none of the derived player lists and _step_mp rebuilds them on its first tick.

func _warm_home1(sim) -> void:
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

func _spawn1(sim, night: bool) -> void:
	var hero: Vector2i = sim.hero_tile()
	var home: Vector2i = sim.colony.home
	var away: bool = Defs.tile_dist(hero, home) > Defs.CREATURE_ZONE
	if count(C.GRAZER) < Defs.GRAZER_MAX:
		if count_near_open(C.GRAZER, home, Defs.CREATURE_ZONE, int(sim.tick)) < Defs.GRAZER_HOME_MIN:
			_spawn_herd1(sim, home)
		elif away and count_near(C.GRAZER, hero, Defs.CREATURE_ZONE) < Defs.GRAZER_HERO_MIN:
			_spawn_herd1(sim, hero)
	var per: int = Defs.STALKER_PER_ZONE[sim.difficulty]
	var zones: Array = [hero]
	if sim.sun_on:   # lane sun-l1: each zone's own local night (pid 0: no grace)
		var first := int(Defs.STALKER_FIRST_SPAWN[sim.difficulty])
		if per <= 0:
			return
		zones = []
		if sim.sun_night_age(0, hero.x) >= first:
			zones.append(hero)
		if away and sim.sun_night_age(0, home.x) >= first:
			zones.append(home)
	else:
		if not night or per <= 0 or night_ticks < int(Defs.STALKER_FIRST_SPAWN[sim.difficulty]):
			return
		if away:
			zones.append(home)
	for z: Vector2i in zones:
		if count_near(C.STALKER, z, Defs.CREATURE_ZONE) < per:
			var p := _find_spot1(sim, z, 22, 34, C.STALKER)
			if p.x >= 0:
				spawn(C.STALKER, p)

func _spawn_herd1(sim, around: Vector2i) -> void:
	var p := _find_spot1(sim, around, HERD_R_MIN, HERD_R_MAX, C.GRAZER)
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

func _find_spot1(sim, center: Vector2i, rmin: int, rmax: int, kind: int) -> Vector2i:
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

func _tick_grazer1(sim, c: Dictionary) -> void:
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

func _tick_stalker1(sim, c: Dictionary, night: bool) -> void:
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
	if sim.hero_guard > 0 and _calm(sim.hero_guard, sim.hero_down) and _walk_off(sim, c, sim.hero_tile(), Vector2i(sim.hero_x, sim.hero_y)):
		return
	if (sim.tick + c.id) % 15 == 0 or not _target_ok1(sim, c):
		_retarget1(sim, c)
	var tgt := _target_pos1(sim, c)
	var speed := Defs.STALKER_SPEED if c.tg >= 0 else Defs.STALKER_SPEED / 2
	if _sub_dist(c.x, c.y, tgt.x, tgt.y) > Defs.STALKER_BITE_REACH:
		_toward(sim, c, tgt.x, tgt.y, speed, true)
	if c.tg >= 0 and c.cd <= 0 and _sub_dist(c.x, c.y, tgt.x, tgt.y) <= Defs.STALKER_BITE_REACH:
		c.cd = Defs.STALKER_BITE_TICKS
		var dmg: int = Defs.STALKER_DMG[sim.difficulty]
		if c.tg == 0:
			bite_hero(sim, dmg)
		else:
			var a = sim.colony.agent(c.tg)
			if a != null:
				sim.colony.hurt(a, dmg, "a night stalker")

## Hero (0) or a colonist out in the open, not downed, not in campfire light.
func _valid_target1(sim, tg: int) -> bool:
	if tg == 0:   # QA-1: a hero just back from a knock-out (hero_guard) is left alone
		return sim.hero_down == 0 and sim.hero_guard == 0 and not lit(sim.hero_tile())
	var a = sim.colony.agent(tg)
	return a != null and not a.inside and not a.down and a.hp > 0 \
		and not lit(Vector2i(a.x / SUB, a.y / SUB))

func _target_ok1(sim, c: Dictionary) -> bool:
	return c.tg < 0 or _valid_target1(sim, c.tg)

func _retarget1(sim, c: Dictionary) -> void:
	var here := tile_of(c)
	c.tg = -1
	var best_d := Defs.STALKER_AGGRO + 1
	if _valid_target1(sim, 0):
		var d := Defs.tile_dist(here, sim.hero_tile())
		if d < best_d:
			best_d = d
			c.tg = 0
	for a in sim.colony.agents:
		var d := Defs.tile_dist(here, Vector2i(a.x / SUB, a.y / SUB))
		if d < best_d and _valid_target1(sim, a.id):
			best_d = d
			c.tg = a.id

## Where it is heading (SUB): its target, else prowl toward the hero (or the colony if he is down).
func _target_pos1(sim, c: Dictionary) -> Vector2i:
	if c.tg == 0 or (c.tg < 0 and sim.hero_down == 0):
		return Vector2i(sim.hero_x, sim.hero_y)
	if c.tg > 0:
		var a = sim.colony.agent(c.tg)
		if a != null:
			return Vector2i(a.x, a.y)
	var h: Vector2i = sim.colony.home
	return Vector2i(h.x * SUB + SUB / 2, h.y * SUB + SUB / 2)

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
