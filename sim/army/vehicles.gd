extends RefCounted
## Army vehicles (v0.2.1 lane L7; army-modern.md 7.2 / 9.2). One instance per Army (`army.veh`). Pure sim:
## integer math only, every ordering by ascending id or FIFO, so two runs (and a save / load) hash the same.
##
## What lives here (the per-row columns fuel / fuelmax / mover / crew / qual / vwp live in units.gd):
##   * mover profiles: terrain cost per mover (speed_pct, may_enter, step_cost),
##   * fuel burn per tile crossed (burn),
##   * the vehicle path queue: one A* path per (squad, mover) owner, at most PATHS_PER_TICK new searches a tick,
##   * repair: F_REPAIR rows mend damaged friendly vehicles (1 PARTS per 100 hp; free without a parts hook),
##   * wrecks: a dead vehicle leaves a salvage pile,
##   * bail-out records: a dead crewed row (F_CREW, crew > 0) leaves [tick, faction, squad, kind, x, y, crew, u]
##     for lane L5 to spawn the crew from (take_bailouts()).
## Every saved / hashed section is empty on an army with no vehicles, so such an army saves and hashes as before.

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Ships = preload("res://sim/army/ship.gd")
const T = Defs.Terrain

const BURN_WHEELED := 1           # fuel per tile crossed
const BURN_TRACKED := 2
const BURN_SHIP := 1              # navy N2: fuel per tile sailed (fuelmax 500-900 = that many tiles)
const BURN_AIR := 1               # navy-n3: fuel per tile of flight time, also while holding (fuelmax 600-900; air.gd)
const ROAD_PCT := Defs.ROAD_SPEED_PCT   # wheeled on a road
const FOREST_PCT := 50                  # tracked in forest
const STUCK_PATH := 8                   # ticks without progress before a vehicle asks for a path
const PATHS_PER_TICK := 4               # new A* searches a tick (FIFO)
const PATH_MAX := 256                   # tiles kept per path
const EXPAND_MAX := 4000                # A* node expansions per search
const WIN_PAD := 24                     # A* window: start / goal bounding box + this many tiles
const WIN_MAX := 128                    # window side cap (tiles)
const REPAIR_HP := 10                   # hp a second per mechanic
const REPAIR_REACH := 384               # SUB (1.5 tiles)
const PARTS_HP := 100                   # hp one PARTS buys
const WRECK_HP := 2000                  # salvage pile hp (x MILLI)
const WRECK_STEEL_PCT := 30             # salvage yields this % of the vehicle's steel (caller's crew job)
const BAIL_W := 8                       # bail-out record width
const BAIL_MAX := 256                   # oldest dropped past this many unread records
const WRECK_W := 7                      # wreck record width: id, tx, ty, kind, faction, hp (milli), tick
const Q_W := 5                          # queue entry: tick, owner, u, goal x (SUB), goal y (SUB)
const P_HEAD := 5                       # path header: mover, faction, goal tile key, nav version, length

## Bail-out records, flat BAIL_W ints each: tick, faction, squad, kind, x (SUB), y (SUB), crew, row id. Saved.
var bail := PackedInt32Array()
## Wrecks, flat WRECK_W ints each, ascending id. Saved.
var wrecks := PackedInt32Array()
var wreck_next := 0
## Paid-for repair hp (milli) per vehicle row (row id -> milli). Saved.
var credit := {}
## Paths: owner -> PackedInt32Array [mover, faction, goal tk, nav version, len, tile keys ...]. Saved.
var paths := {}
## Path requests waiting, flat Q_W ints, FIFO (same tick: ascending owner). Saved.
var queue := PackedInt32Array()
## (tests, arena) road tiles when the army has no Sim: tile key -> 1. Never saved.
var arena_roads := {}
## Hook: parts_take.call(faction, n) -> PARTS actually taken. Invalid = repair is free (arena, tests).
var parts_take := Callable()

# derived (rebuilt when dirty): live vehicle rows and repairer rows, ascending
var _veh := PackedInt32Array()
var _rep := PackedInt32Array()
var dirty := true

# A* scratch, allocated once (WIN_MAX^2), generation-stamped so a search never clears them
var _g := PackedInt32Array()
var _par := PackedInt32Array()
var _seen := PackedInt32Array()
var _shut := PackedInt32Array()
var _hk := PackedInt64Array()
var _gen := 0

# navy-slow: ship path memo (derived, never saved). A ship's search reads only the water map (Ships.sail_ok), so a
# search from the same tile to the same goal tile finds the same path until a tile turns to or from water. A ship whose
# goal it cannot reach asks again every STUCK_PATH ticks from where it sits; each search there runs out its whole
# water window (~1000 expansions, ~12 ms); a few such ships (a fleet in FIGHT chasing a target on land) slowed the shared
# sim 3-5x for as long as the chase lasted (day ~16 of the 2-player navy soak). The
# memo answers the repeat with what the search would store (same path, vwp, sweep), so the game and its hash are
# unchanged. Key (start tile, goal tile key); cleared when the water map or a load changes it.
const SMEMO_MAX := 256
var _smemo := {}
var _smemo_ver := Vector2i(-1, -1)
var _tick_wv := Vector2i(-2, -2)    # the water version veh.tick saw (= the one Los' chunks were read at this tick)

func is_empty() -> bool:
	return bail.is_empty() and wrecks.is_empty() and wreck_next == 0 and credit.is_empty() and paths.is_empty() \
		and queue.is_empty()

# --- Mover profiles -----------------------------------------------------------------------------------

## Speed % of mover `mv` standing on terrain `t` (road: tile is a road).
static func speed_pct(mv: int, t: int, road: bool) -> int:
	if mv == AD.Mover.WHEELED:
		return ROAD_PCT if road else 100
	if mv == AD.Mover.TRACKED:
		return FOREST_PCT if t == T.FOREST else 100
	return 100

## May mover `mv` drive onto terrain `t`? Wheeled vehicles keep out of forest and rough ground (boulders).
static func may_enter(mv: int, t: int) -> bool:
	if mv == AD.Mover.WHEELED:
		return t != T.FOREST and t != T.BOULDER
	if mv == AD.Mover.SHIP:
		return t == T.WATER    # navy N2: a ship sails water only (the channel rule: Ships.sail_ok)
	return true

## v0.2.2 bridges: true if (tx, ty) is a deck too weak for a vehicle (a footbridge or a stone bridge: level 1-2).
static func deck_low(world, tx: int, ty: int) -> bool:
	if world == null or world.decks.is_empty():
		return false
	var lv: int = int(world.decks.get(Defs.tkey(tx, ty), 0))
	return lv > 0 and lv < 3

## A* step cost onto terrain `t` (10 straight / 14 diagonal, scaled by the profile).
static func step_cost(mv: int, t: int, road: bool, diag: bool) -> int:
	var c := 14 if diag else 10
	if mv == AD.Mover.WHEELED and road:
		return 9 if diag else 7
	if mv == AD.Mover.TRACKED and t == T.FOREST:
		return c * 2
	return c

static func burn(mv: int) -> int:
	if mv == AD.Mover.SHIP:
		return BURN_SHIP
	if mv == AD.Mover.FLY:
		return BURN_AIR
	return BURN_TRACKED if mv == AD.Mover.TRACKED else BURN_WHEELED

## Is tile key `k` a road (any colony's)?
func is_road(army, k: int) -> bool:
	var s = army.sim
	if s == null:
		return not arena_roads.is_empty() and arena_roads.has(k)
	for p in s.players:
		if p != null and p.colony != null and not p.colony.roads.is_empty() and p.colony.roads.has(k):
			return true
	return false

## (world.water_ver, world.load_ver), or (-1, -1) for a world without them (no ship memo then).
static func water_ver(army) -> Vector2i:
	var w = army.los.world
	if w != null and "water_ver" in w and "load_ver" in w:
		return Vector2i(int(w.water_ver), int(w.load_ver))
	return Vector2i(-1, -1)

static func nav_version(army) -> int:
	var w = army.los.walls
	if w != null and "nav_version" in w:
		return int(w.nav_version)
	return 0

## The version word of u's stored paths: a land vehicle whose faction has allies keys its paths on who they are, since
## an ally's gates are open to it (pacts-2). A new or ended alliance so makes every path searched before it stale, and
## a joiner sees that from the saved path alone. No ally (and any ship, which reads no walls) = nav_version as before.
static func path_version(army, u: int) -> int:
	var m: int = army.ally_mask[army.faction[u]] if not army.ally_mask.is_empty() else 0
	return -m if m != 0 and army.mover[u] != AD.Mover.SHIP else nav_version(army)

# --- Rows ---------------------------------------------------------------------------------------------

func _rebuild(army) -> void:
	dirty = false
	_veh.resize(0)
	_rep.resize(0)
	for u in army.n:
		if army.state[u] == AD.St.FREE:
			continue
		var f: int = army.flags[u]
		if (f & AD.F_VEHICLE) != 0:
			_veh.append(u)
		if (f & AD.F_REPAIR) != 0:
			_rep.append(u)

## Anything to do in tick()? (queued paths, or vehicles and mechanics both on the field)
func busy(army) -> bool:
	if not queue.is_empty():
		return true
	if dirty:
		_rebuild(army)
	return not _veh.is_empty() and not _rep.is_empty()

## A row died (Army._die, before the row frees). Removed rows (kill(): discharge, hand-offs) leave nothing.
func on_dead(army, u: int, now: int, cause: String) -> void:
	var f: int = army.flags[u]
	if (f & (AD.F_VEHICLE | AD.F_REPAIR)) != 0:
		dirty = true
	if (f & AD.F_VEHICLE) != 0:
		credit.erase(u)
	if cause == "removed":
		return
	if (f & AD.F_VEHICLE) != 0:
		wrecks.append_array([wreck_next, army.x[u] >> 8, army.y[u] >> 8, army.kind[u], army.faction[u],
			WRECK_HP * AD.MILLI, now])
		wreck_next += 1
	if (f & AD.F_CREW) != 0 and army.crew[u] > 0:
		if bail.size() >= BAIL_MAX * BAIL_W:
			bail = bail.slice(BAIL_W)
		bail.append_array([now, army.faction[u], army.squad[u], army.kind[u], army.x[u], army.y[u], army.crew[u], u])

## Bail-out records waiting (lane L5).
func bail_n() -> int:
	return bail.size() / BAIL_W

## Hand the bail-out records to the caller and forget them (flat BAIL_W ints each, oldest first).
func take_bailouts() -> PackedInt32Array:
	var out := bail
	bail = PackedInt32Array()
	return out

func wreck_n() -> int:
	return wrecks.size() / WRECK_W

## Index of wreck `id` in wreck order, -1 none.
func wreck_index(id: int) -> int:
	for i in range(0, wrecks.size(), WRECK_W):
		if wrecks[i] == id:
			return i / WRECK_W
	return -1

## Salvage: hurt wreck `id` by `milli`; when its pile is gone it is removed and its kind returned (the caller pays
## WRECK_STEEL_PCT % of that kind's steel), else -1.
func salvage(id: int, milli: int) -> int:
	var i := wreck_index(id)
	if i < 0:
		return -1
	var at := i * WRECK_W
	wrecks[at + 5] -= milli
	if wrecks[at + 5] > 0:
		return -1
	var k := wrecks[at + 3]
	var nw := wrecks.slice(0, at)
	nw.append_array(wrecks.slice(at + WRECK_W))
	wrecks = nw
	return k

# --- Tick: path queue, repair -------------------------------------------------------------------------

func tick(army, now: int) -> void:
	if not queue.is_empty():
		_tick_wv = water_ver(army)
		var done := 0
		while done < PATHS_PER_TICK and not queue.is_empty():
			var owner := queue[1]
			var u := queue[2]
			var gx := queue[3]
			var gy := queue[4]
			queue = queue.slice(Q_W)
			done += 1
			if army.is_live(u) and army.mover[u] != 0 and not army.ships.route.has(u):   # navy N2: a planned route never searches
				_solve(army, owner, u, gx, gy)
	if dirty:
		_rebuild(army)
	if _veh.is_empty() or _rep.is_empty() or now % AD.TPS != 0:
		return
	var amt := REPAIR_HP * AD.MILLI
	var r2 := REPAIR_REACH * REPAIR_REACH
	for r in _rep:
		var rs: int = army.state[r]
		if rs == AD.St.FREE or rs == AD.St.DOWNED or rs == AD.St.ROUT:
			continue
		var fac: int = army.faction[r]
		for v in _veh:
			if army.state[v] == AD.St.FREE or army.faction[v] != fac or army.hp[v] >= army.hpmax[v]:
				continue
			var dx := Defs.wrap_delta_sub(army.x[v], army.x[r])
			var dy: int = army.y[v] - army.y[r]
			if dx * dx + dy * dy > r2:
				continue
			var a := mini(amt, army.hpmax[v] - army.hp[v])
			if parts_take.is_valid():
				var c: int = credit.get(v, 0)
				if c < a:
					if int(parts_take.call(fac, 1)) <= 0:
						continue    # no parts: this mechanic tries the next vehicle
					c += PARTS_HP * AD.MILLI
				c -= a
				if c > 0:
					credit[v] = c
				else:
					credit.erase(v)
			army.hp[v] += a
			break   # one vehicle a second per mechanic (lowest id in reach)

# --- Paths --------------------------------------------------------------------------------------------

## Path owner of row u: its squad (or itself when squadless), per mover. Navy N2: movers 0..3 (FOOT..SHIP) keep the
## v0.2.1 key (base << 2 | mover, under 2^23), so old saves and hashes are unchanged; FLY (4) and any later mover get
## a key in their own range at 2^30 and up (base << 3 | mover: 3 bits, movers up to 7; still an int32 for the queue).
static func owner_of(army, u: int) -> int:
	var sq: int = army.squad[u]
	var base: int = sq if sq >= 0 else 1000000 + u
	var mv: int = army.mover[u]
	if mv < 4:
		return (base << 2) | mv
	return (1 << 30) | (base << 3) | mv

## u (not following a path) is stuck on its way to SUB (gx, gy): reuse its owner's path when it fits, else queue
## a search (one entry per owner).
func request(army, u: int, gx: int, gy: int, now: int) -> void:
	var owner := owner_of(army, u)
	var gk := Defs.tkey(posmod(gx, Defs.WORLD_W_SUB) >> 8, gy >> 8)
	var p: PackedInt32Array = paths.get(owner, PackedInt32Array())
	if not p.is_empty() and p[0] == army.mover[u] and p[1] == army.faction[u] and p[2] == gk \
			and p[3] == path_version(army, u) and p[4] > 0:
		_join(army, u, p)
		if army.vwp[u] > 0:
			return
	for i in range(0, queue.size(), Q_W):
		if queue[i + 1] == owner:
			return
	# FIFO; entries of the same tick by ascending owner
	var at := queue.size()
	while at > 0 and queue[at - Q_W] == now and queue[at - Q_W + 1] > owner:
		at -= Q_W
	var e := PackedInt32Array([now, owner, u, gx, gy])
	if at == queue.size():
		queue.append_array(e)
	else:
		var nq := queue.slice(0, at)
		nq.append_array(e)
		nq.append_array(queue.slice(at))
		queue = nq

## Start u at the waypoint nearest it (ties: the later one) on path p.
func _join(army, u: int, p: PackedInt32Array) -> void:
	var ux: int = army.x[u] >> 8
	var uy: int = army.y[u] >> 8
	var best := -1
	var bd := 1 << 30
	var ww := Defs.WORLD_W
	for i in p[4]:
		var k := p[P_HEAD + i]
		# navy-perf: the wrapped tile delta inline (Defs.wrap_delta_sub on whole tiles << 8, then >> 8: same value)
		var dx := posmod(k % ww - ux, ww)
		if dx > ww / 2:
			dx -= ww
		dx = absi(dx)
		var dy := absi(k / ww - uy)
		var d := maxi(dx, dy)
		if d <= bd:
			bd = d
			best = i
	army.vwp[u] = best + 1 if best >= 0 and bd <= 2 else 0

## The tile key u steers to on its path toward goal tile gk, -1 = none (steer straight). Returns with wp_vwp set to
## u's new vwp: the caller (Army._vstep) writes it (no copy of the army column here).
var wp_vwp := 0
func waypoint(army, u: int, gk: int) -> int:
	var i: int = army.vwp[u] - 1
	wp_vwp = 0
	var p: PackedInt32Array = paths.get(owner_of(army, u), PackedInt32Array())
	if p.is_empty() or p[2] != gk or p[3] != path_version(army, u) or p[0] != army.mover[u] or i >= p[4]:
		return -1
	var k := p[P_HEAD + i]
	if k == army.tk[u]:
		i += 1
		if i >= p[4]:
			return -1
		k = p[P_HEAD + i]
	wp_vwp = i + 1
	return k

## Bounded A* from u's tile to SUB (gx, gy) for u's mover and faction; stores the path (or the best partial one
## toward the goal) under owner and starts u on it.
func _solve(army, owner: int, u: int, gx: int, gy: int) -> void:
	var los = army.los
	var mv: int = army.mover[u]
	var fac: int = army.faction[u]
	var sx: int = army.x[u] >> 8
	var sy: int = army.y[u] >> 8
	var tx := posmod(gx, Defs.WORLD_W_SUB) >> 8
	var ty := gy >> 8
	var gk := Defs.tkey(tx, ty)
	var ship := mv == AD.Mover.SHIP
	var mk := Vector3i(-1, -1, -1)
	if ship:
		# navy-slow: the memo only when no tile turned to / from water since this tick's chunk reads (Los caches them a tick)
		var wv := water_ver(army)
		if wv.x >= 0 and wv == _tick_wv:
			if wv != _smemo_ver:
				_smemo.clear()
				_smemo_ver = wv
			mk = Vector3i(posmod(sx, Defs.WORLD_W), sy, gk)
			var hit = _smemo.get(mk)
			if hit != null:
				var hp: PackedInt32Array = (hit as PackedInt32Array).duplicate()
				hp[1] = fac                    # header: faction and nav version as the search would write them
				hp[3] = nav_version(army)      # (a ship's search reads neither)
				paths[owner] = hp
				if hp[4] > 0:
					army.vwp[u] = 1
				_sweep(army)
				return
	# window in start-relative x (wrap-safe): [ox, ox + ww) x [oy, oy + wh), start always inside; a goal outside it
	# gets the best partial path toward it
	var rdx := Defs.wrap_delta_sub(tx << 8, sx << 8) >> 8
	var ox := sx + mini(0, rdx) - WIN_PAD
	var ww := absi(rdx) + 2 * WIN_PAD + 1
	if ww > WIN_MAX:
		ww = WIN_MAX
		ox = sx - WIN_PAD if rdx > 0 else sx - (WIN_MAX - WIN_PAD - 1)
	var oy := maxi(0, mini(sy, ty) - WIN_PAD)
	var wh := mini(maxi(sy, ty) + WIN_PAD, Defs.WORLD_H - 1) - oy + 1
	if wh > WIN_MAX:
		oy = maxi(0, sy - WIN_PAD if ty >= sy else sy - (WIN_MAX - WIN_PAD - 1))
		wh = mini(WIN_MAX, Defs.WORLD_H - oy)
	var cells := ww * wh
	if ship:
		Ships.sail_clear()   # navy N2: this search's channel memo (each tile's answer worked out once per search)
	if _g.size() < WIN_MAX * WIN_MAX:
		_g.resize(WIN_MAX * WIN_MAX)
		_par.resize(WIN_MAX * WIN_MAX)
		_seen.resize(WIN_MAX * WIN_MAX)
		_shut.resize(WIN_MAX * WIN_MAX)
		_seen.fill(0)
		_shut.fill(0)
	_gen += 1
	if _gen >= 0x7fffffff:
		_gen = 1
		_seen.fill(0)
		_shut.fill(0)
	var gen := _gen
	var lgx := sx + rdx - ox      # goal in window coords (may lie outside)
	var lgy := ty - oy
	var s0 := (sy - oy) * ww + (sx - ox)
	_g[s0] = 0
	_par[s0] = -1
	_seen[s0] = gen
	_hk.resize(0)
	_hk.append((_h(mv, sx - ox, sy - oy, lgx, lgy) << 20) | s0)
	var best := s0
	var bh := _h(mv, sx - ox, sy - oy, lgx, lgy)
	var found := -1
	var nexp := 0
	while not _hk.is_empty() and nexp < EXPAND_MAX:
		var c := int(_pop() & 0xfffff)
		if _shut[c] == gen:
			continue
		_shut[c] = gen
		nexp += 1
		var cx := c % ww
		var cy := c / ww
		if cx == lgx and cy == lgy:
			found = c
			break
		var ch := _h(mv, cx, cy, lgx, lgy)
		if ch < bh or (ch == bh and c < best):
			bh = ch
			best = c
		var wx := ox + cx
		var wy := oy + cy
		for d in 8:
			var ddx: int = AD_DX8[d]
			var ddy: int = AD_DY8[d]
			var nx := cx + ddx
			var ny := cy + ddy
			if nx < 0 or ny < 0 or nx >= ww or ny >= wh:
				continue
			var ni := ny * ww + nx
			if _shut[ni] == gen:
				continue
			var diag := ddx != 0 and ddy != 0
			if ship:
				# navy N2: a ship sails tiles of a channel at least 2 wide (WaterRoute's ship rule; a bridge deck is gravel,
				# so it blocks) and never squeezes diagonally past a land corner; plain 10 / 14 steps
				if not Ships.sail_ok_memo(los, wx + ddx, wy + ddy):
					continue
				if diag and (not Ships.sail_ok_memo(los, wx + ddx, wy) or not Ships.sail_ok_memo(los, wx, wy + ddy)):
					continue
				var sg := _g[c] + (14 if diag else 10)
				if _seen[ni] == gen and _g[ni] <= sg:
					continue
				_seen[ni] = gen
				_g[ni] = sg
				_par[ni] = c
				_push(((sg + _h(mv, nx, ny, lgx, lgy)) << 20) | ni)
				continue
			var nt: int = los.tile(wx + ddx, wy + ddy)
			if not may_enter(mv, nt) or not los.walkable(wx + ddx, wy + ddy, fac):
				continue
			if nt == T.GRAVEL and deck_low(los.world, wx + ddx, wy + ddy):
				continue   # v0.2.2: only a steel road bridge carries vehicles (the search goes round)
			if diag:
				if not los.walkable(wx + ddx, wy, fac) or not los.walkable(wx, wy + ddy, fac):
					continue
				if not may_enter(mv, los.tile(wx + ddx, wy)) or not may_enter(mv, los.tile(wx, wy + ddy)):
					continue
			var road := mv == AD.Mover.WHEELED and is_road(army, Defs.tkey(posmod(wx + ddx, Defs.WORLD_W), wy + ddy))
			var ng := _g[c] + step_cost(mv, nt, road, diag)
			if _seen[ni] == gen and _g[ni] <= ng:
				continue
			_seen[ni] = gen
			_g[ni] = ng
			_par[ni] = c
			_push(((ng + _h(mv, nx, ny, lgx, lgy)) << 20) | ni)
	var end := found if found >= 0 else best
	# walk back (end .. start), then store start-exclusive in forward order, capped at PATH_MAX
	var rev := PackedInt32Array()
	var c2 := end
	while c2 != s0 and c2 >= 0 and rev.size() < cells:
		rev.append(Defs.tkey(posmod(ox + c2 % ww, Defs.WORLD_W), oy + c2 / ww))
		c2 = _par[c2]
	var ln := mini(rev.size(), PATH_MAX)
	var p := PackedInt32Array([mv, fac, gk, path_version(army, u), ln])
	for i in ln:
		p.append(rev[rev.size() - 1 - i])
	paths[owner] = p
	if mk.x >= 0:
		if _smemo.size() >= SMEMO_MAX:
			_smemo.clear()
		_smemo[mk] = p.duplicate()
	if ln > 0:
		army.vwp[u] = 1
	# a path is dropped when its owner's last row goes (paths of dead owners are swept here, ascending)
	_sweep(army)

const AD_DX8 := [1, 1, 0, -1, -1, -1, 0, 1]
const AD_DY8 := [0, 1, 1, 1, 0, -1, -1, -1]

static func _h(mv: int, x0: int, y0: int, x1: int, y1: int) -> int:
	var dx := absi(x1 - x0)
	var dy := absi(y1 - y0)
	var lo := mini(dx, dy)
	var hi := maxi(dx, dy)
	if mv == AD.Mover.WHEELED:
		return 7 * hi + 2 * lo
	return 10 * hi + 4 * lo

# binary min-heap on _hk (key = f << 20 | cell: ties break on the cell index, deterministic)
func _push(k: int) -> void:
	_hk.append(k)
	var i := _hk.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if _hk[p] <= k:
			break
		_hk[i] = _hk[p]
		i = p
	_hk[i] = k

func _pop() -> int:
	var top := _hk[0]
	var last := _hk[_hk.size() - 1]
	_hk.resize(_hk.size() - 1)
	var n := _hk.size()
	if n == 0:
		return top
	var i := 0
	while true:
		var l := 2 * i + 1
		if l >= n:
			break
		var r := l + 1
		var m := l if r >= n or _hk[l] <= _hk[r] else r
		if _hk[m] >= last:
			break
		_hk[i] = _hk[m]
		i = m
	_hk[i] = last
	return top

## Drop paths whose owner has no live row (squad gone or solo row freed).
func _sweep(army) -> void:
	if paths.size() < 8:
		return
	var keep := {}
	for u in army.n:
		if army.state[u] != AD.St.FREE and army.mover[u] != 0:
			keep[owner_of(army, u)] = true
	var ks := paths.keys()
	ks.sort()
	for k in ks:
		if not keep.has(k):
			paths.erase(k)

# --- Save / hash --------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var d := {}
	if not bail.is_empty():
		d["bail"] = Array(bail)
	if not wrecks.is_empty():
		d["wrecks"] = Array(wrecks)
	if wreck_next != 0:
		d["wid"] = wreck_next
	if not credit.is_empty():
		var c := []
		var ks := credit.keys()
		ks.sort()
		for k in ks:
			c.append(int(k))
			c.append(int(credit[k]))
		d["credit"] = c
	if not paths.is_empty():
		var pd := {}
		for k in paths:
			pd[str(k)] = Array(paths[k])
		d["paths"] = pd
	if not queue.is_empty():
		d["queue"] = Array(queue)
	return d

func from_dict(d: Dictionary) -> void:
	bail = PackedInt32Array(_ints(d.get("bail", [])))
	wrecks = PackedInt32Array(_ints(d.get("wrecks", [])))
	wreck_next = int(d.get("wid", 0))
	credit = {}
	var c: Array = d.get("credit", [])
	for i in range(0, c.size() - 1, 2):
		credit[int(c[i])] = int(c[i + 1])
	paths = {}
	var pd: Dictionary = d.get("paths", {})
	for k in pd:
		paths[int(k)] = PackedInt32Array(_ints(pd[k]))
	queue = PackedInt32Array(_ints(d.get("queue", [])))
	dirty = true

static func _ints(a) -> Array:
	var out := []
	for v in a:
		out.append(int(v))
	return out

## Deterministic summary (empty while is_empty()).
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if is_empty():
		return out
	out.append(bail.size())
	out.append_array(bail)
	out.append(wrecks.size())
	out.append_array(wrecks)
	out.append(wreck_next)
	var ks := credit.keys()
	ks.sort()
	out.append(ks.size())
	for k in ks:
		out.append(int(k))
		out.append(int(credit[k]))
	ks = paths.keys()
	ks.sort()
	out.append(ks.size())
	for k in ks:
		out.append(int(k))
		var p: PackedInt32Array = paths[k]
		out.append(p.size())
		out.append_array(p)
	out.append(queue.size())
	out.append_array(queue)
	return out
