extends RefCounted
## Courier land route planner (letters). Runs on the SENDER's client before the letter command is sent; the
## sim only checks the route's geometry (check()) and the host gates it against its map (land_ok()).
## Integers only, fixed tie-breaks, no time-dependent choices: the result is identical however a Job is
## sliced (step(1) repeated, step(2000) repeated, plan()), cold or warm chunk cache, any world instance.
##
## Search (hierarchical, all in a local FRAME centred on `from`'s chunk):
##   1. Coarse A* over (8x8 block, 4-way component) nodes inside the from/to block box + MARGIN_B blocks.
##      Unit cost per block step, weighted Manhattan h (f = 4g + 5h, w = 1.25: still complete inside the
##      window, so "no coarse route" = no land route in the window), ties by distance to the from->to line.
##      A chunk with no closed terrain and no buildings labels all 16 of its blocks open in one native count.
##   2. Fine tile A* (STEP_T straight / STEP_TD diagonal, no corner cutting) over the corridor = route blocks
##      plus their 8 neighbours. Guided by the coarse route: h = octile distance to the next waypoint (centre
##      of every WAYPT_K-th route block, last = `to`) + the octile length of the waypoint chain after it.
##      No fine cap: each corridor tile is expanded at most once, so the fine search is complete in the
##      corridor (and the corridor always holds a path, because the coarse route's components connect).
##
## Endpoints: the `from` and `to` tiles are treated as open even when blocked (a colony home tile is a building)
## or impassable. keys[0] == from and the last key == to; every tile in between is passable land, not in a
## building, or a SWIM tile. Caps: MAX_REACH (Chebyshev from->to), MAX_COARSE nodes, MAX_BLOCKS labelled blocks,
## MAX_STEPS.
##
## Swimming (v0.21): couriers cross short water. No continuous run of water tiles on a route is longer than
## SWIM_RUN (= Defs.SWIM_RUN_MAX, the army's rule, under the ~10-tile breath). A water tile is usable at all only
## when its 4-way water distance to open land (or an endpoint) is <= NEAR_R (= SWIM_RUN / 2): "near water". The
## coarse level treats near water as open, so its 4-way components are a true relaxation of every route the fine
## level may take (coarse "no route" = no route in the window), and any coarse route has a fine route in its
## corridor (hop via the nearest land: <= NEAR_R + NEAR_R water tiles in a row). The fine level searches
## (tile, water run) states: a step onto water costs STEP_W / STEP_WD (SWIM_SPEED_PCT) and adds 1 to the run, a
## step onto land resets it; a state is skipped when the same tile was already closed with a run no longer.
## When the coarse heap empties the window widens (MARGIN_B, x2, x4, clamped to the frame) and the coarse search
## restarts (labels kept, caps cumulative). A failed Job sets `reason`: R_FAR (beyond MAX_REACH, or a cap hit with
## no long water on the straight line), R_WATER (the straight from->to line has a water run > SWIM_RUN), R_NONE.
##
## Route string (encode/decode/check/land_ok): one char per step, keys[0] implicit, direction table
##   '0' E (+1, 0)   '1' SE (+1,+1)   '2' S (0,+1)   '3' SW (-1,+1)
##   '4' W (-1, 0)   '5' NW (-1,-1)   '6' N (0,-1)   '7' NE (+1,-1)       (x wraps east-west, y does not)
##
## Job is the inner class CourierRoute.Job (no separate file).

const Defs = preload("res://sim/defs.gd")

const STEP_T := 16               # = Letters.STEP_T (ticks per straight step)
const STEP_TD := 23              # = Letters.STEP_TD (ticks per diagonal step)
const GOAL_R := 2                # check(): the route's last tile must be within Chebyshev GOAL_R of `to`
const BLOCK := 8                 # component block side (tiles); label arrays assume 8 (64 tiles + 1 flag)
const CS := Defs.CHUNK_SIZE
const CSH := 5                   # log2(CS): land_ok's chunk maths (tests check 1 << CSH == CS)
const FRAME := 4096              # local frame (tiles) centred on `from`'s chunk; the search never leaves it
const FRAME_BW := FRAME / BLOCK  # 512 blocks
const HB := Defs.WORLD_H / BLOCK
const MAX_REACH := 1536
const MARGIN_B := 32
const MAX_BLOCKS := 2048
const MAX_COARSE := 2048
const MAX_STEPS := 4096
const WAYPT_K := 4               # fine guidance: one waypoint every WAYPT_K route blocks
const CHECK_EVERY := 8           # Job.step reads the clock every CHECK_EVERY work units (a fine unit is ~10-40 us)
const CR_MAX := 1048575          # line-distance tie-break, clamped to 20 bits
const SWIM_RUN := Defs.SWIM_RUN_MAX            # longest run of water tiles a courier swims (8; breath ~10 tiles)
const NEAR_R := SWIM_RUN / 2                   # a usable water tile is within this many 4-way water steps of land
const STEP_W := STEP_T * 100 / Defs.SWIM_SPEED_PCT     # 40 ticks per straight swim step (= Letters)
const STEP_WD := STEP_TD * 100 / Defs.SWIM_SPEED_PCT   # 57 ticks per diagonal swim step (= Letters)
const WATER := Defs.Terrain.WATER
const WIDEN := [MARGIN_B, MARGIN_B * 2, MARGIN_B * 4]   # coarse window margins (blocks), tried in order
const R_OK := 0                  # Job.reason
const R_FAR := 1
const R_WATER := 2
const R_NONE := 3

const SIDE_X := [1, -1, 0, 0]    # east, west, south, north
const SIDE_Y := [0, 0, 1, -1]
const EDGE_A := [[7, 15, 23, 31, 39, 47, 55, 63], [0, 8, 16, 24, 32, 40, 48, 56],
	[56, 57, 58, 59, 60, 61, 62, 63], [0, 1, 2, 3, 4, 5, 6, 7]]
const EDGE_B := [[0, 8, 16, 24, 32, 40, 48, 56], [7, 15, 23, 31, 39, 47, 55, 63],
	[0, 1, 2, 3, 4, 5, 6, 7], [56, 57, 58, 59, 60, 61, 62, 63]]
const DIR_X := [1, 1, 0, -1, -1, -1, 0, 1]
const DIR_Y := [0, 1, 1, 1, 0, -1, -1, -1]
const D_OF := [5, 6, 7, 4, -1, 0, 3, 2, 1]   # index (dy+1)*3 + (dx+1) -> direction char value

## Debug/tests only (never read by the sim): [coarse nodes expanded, blocks labelled, fine tiles expanded,
## route blocks, chunks touched] of the last plan() call.
static var last_stats := PackedInt32Array([0, 0, 0, 0, 0])
static var last_phase_us := PackedInt32Array()   # debug/tests: plan()'s time per Job phase (PH_* index)
static var last_reason := 0                       # R_* of the last plan() call (R_OK when it found a route)
static var last_swims := 0                        # debug/tests: water tiles on the last plan()'s route


static func plan(world, from: Vector2i, to: Vector2i) -> PackedInt32Array:
	var j := Job.new(world, from, to)
	while not j.step(1 << 40):
		pass
	last_stats = PackedInt32Array([j.cpops, j.nlab, j.fexp, j.rblocks, j.chunks.size()])
	last_phase_us = j.phase_us
	last_reason = j.reason
	last_swims = j.swims
	return j.keys

static func encode(keys: PackedInt32Array) -> String:
	var n := keys.size()
	if n < 2:
		return ""
	var b := PackedByteArray()
	b.resize(n - 1)
	for i: int in range(1, n):
		var a := keys[i - 1]
		var c := keys[i]
		var dx := Defs.wrap_dx(c % Defs.WORLD_W, a % Defs.WORLD_W)
		var dy := c / Defs.WORLD_W - a / Defs.WORLD_W
		if absi(dx) > 1 or absi(dy) > 1 or (dx == 0 and dy == 0):
			return ""
		var d: int = D_OF[(dy + 1) * 3 + dx + 1]
		b[i - 1] = 48 + d
	return b.get_string_from_ascii()

## Keys including the start; empty on an empty route, > MAX_STEPS, a bad char, or a tile off the map (y).
static func decode(start: Vector2i, route: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	var b := route.to_ascii_buffer()
	var n := b.size()
	if n < 1 or n > MAX_STEPS or route.length() != n or start.y < 0 or start.y >= Defs.WORLD_H:
		return out
	var x := Defs.wrap_x(start.x)
	var y := start.y
	out.resize(n + 1)
	out[0] = y * Defs.WORLD_W + x
	for k: int in n:
		var d := b[k] - 48
		if d < 0 or d > 7:
			return PackedInt32Array()
		var ddx: int = DIR_X[d]
		var ddy: int = DIR_Y[d]
		x += ddx
		if x < 0:
			x += Defs.WORLD_W
		elif x >= Defs.WORLD_W:
			x -= Defs.WORLD_W
		y += ddy
		if y < 0 or y >= Defs.WORLD_H:
			return PackedInt32Array()
		out[k + 1] = y * Defs.WORLD_W + x
	return out

## Geometry: 1..MAX_STEPS valid chars, every tile on the map, last tile within GOAL_R of `to`. With a world, also
## the swim rule: no run of water tiles (wet_of) longer than SWIM_RUN.
static func check(start: Vector2i, route: String, to: Vector2i, world = null) -> bool:
	var keys := decode(start, route)
	if keys.is_empty():
		return false
	var last := keys[keys.size() - 1]
	var dx := Defs.wrap_dx(to.x, last % Defs.WORLD_W)
	if maxi(absi(dx), absi(to.y - last / Defs.WORLD_W)) > GOAL_R:
		return false
	return world == null or max_run(wet_of(world, keys)) <= SWIM_RUN

## Swim flags of a route (one byte per key, 1 = a water tile the courier swims). The two endpoints (the homes) are
## never swum. Reads world.terrain_peek: never generates a chunk, same answer on every peer whatever its cache holds.
static func wet_of(world, keys: PackedInt32Array) -> PackedByteArray:
	var n := keys.size()
	var out := PackedByteArray()
	out.resize(n)
	out.fill(0)
	var ww: int = Defs.WORLD_W
	for i: int in range(1, n - 1):
		var k := keys[i]
		if world.terrain_peek(k % ww, k / ww) == WATER:
			out[i] = 1
	return out

## Longest run of consecutive swim flags.
static func max_run(wet: PackedByteArray) -> int:
	var best := 0
	var run := 0
	for v: int in wet:
		if v != 0:
			run += 1
			best = maxi(best, run)
		else:
			run = 0
	return best

# --- letters by vessel (v0.2.3 lane F) ----------------------------------------------------------------------------
# A letter sent by barge, ship or plane (Letters mode M_BARGE / M_SHIP / M_PLANE) does not walk: its courier rides
# the vessel's polyline (the client-planned WaterRoute.result, or AirRoute.route for a plane), port berth to port
# berth. The courier record keeps the polyline as tile keys in travel order, exactly like a walking path (one key per
# waypoint instead of per tile), so Letters.courier_pos / tile_at / leg_end and the leg-1 reversal work unchanged; the
# only difference is the time per step, which is the leg length (Vessel.leg_len: Chebyshev, x wraps) times the mode's
# ticks per tile (DT.LETTER_TPT) instead of STEP_T / STEP_W. Integers only, so every peer agrees.

const MODE_FOOT := 0             # = DT.M_FOOT (sim/transport/defs_transport.gd; tests check the mirror)

## Waypoints (Array of Vector2i) as tile keys in travel order; x wrapped into [0, WORLD_W). Empty on a bad point.
static func pts_keys(pts: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for p in pts:
		if typeof(p) != TYPE_VECTOR2I or p.y < 0 or p.y >= Defs.WORLD_H:
			return PackedInt32Array()
		out.append(Defs.tkey(posmod(p.x, Defs.WORLD_W), p.y))
	return out

## Cumulative ticks per waypoint index (cum[0] = 0) for a vessel courier: each leg costs its Chebyshev length (x
## wraps) times tpt. The total equals Transport.letter_ticks(mode, pts) for the same polyline.
static func vessel_cum(keys: PackedInt32Array, tpt: int) -> PackedInt32Array:
	var cum := PackedInt32Array()
	cum.resize(keys.size())
	var t := 0
	for i in keys.size():
		if i > 0:
			var a := Defs.key_tile(keys[i - 1])
			var b := Defs.key_tile(keys[i])
			t += maxi(absi(Defs.wrap_dx(b.x, a.x)), absi(b.y - a.y)) * tpt
		cum[i] = t
	return cum

## Host gate, read-only: "" when every step tile except the first and last (the two homes) is passable land or
## water and not inside a building, and no run of water tiles is longer than SWIM_RUN; else the reason
## ("building", "terrain" = impassable land, "water" = a swim longer than SWIM_RUN). Buildings are checked on
## every tile; terrain only in chunks the host already has loaded (world.has_chunk): it never generates a chunk,
## so it cannot change sim state or diff counts. Terrain in chunks the host has not loaded is trusted (same
## generator, same seed; the sim's own swim check at apply time is the authority).
static func land_ok(world, start: Vector2i, route: String) -> String:
	var b := route.to_ascii_buffer()
	var n := b.size()
	if n < 1 or n > MAX_STEPS or route.length() != n:
		return "length"
	var y := start.y
	var hh: int = Defs.WORLD_H
	var ww: int = Defs.WORLD_W
	if y < 0 or y >= hh:
		return "start"
	var x := Defs.wrap_x(start.x)
	var blk: Dictionary = world.blocked
	var pa: Array = Defs.PASSABLE
	var dxa := PackedInt32Array(DIR_X)
	var dya := PackedInt32Array(DIR_Y)
	var cm := CS - 1
	var ccx := -1
	var ccy := -1
	var bytes := PackedByteArray()
	var have := false
	var run := 0
	for k: int in n:
		var d := b[k] - 48
		if d < 0 or d > 7:
			return "char"
		x += dxa[d]
		if x < 0:
			x += ww
		elif x >= ww:
			x -= ww
		y += dya[d]
		if y < 0 or y >= hh:
			return "edge"
		if k == n - 1:
			break
		if blk.has(y * ww + x):
			return "building"
		var cx := x >> CSH
		var cy := y >> CSH
		if cx != ccx or cy != ccy:
			ccx = cx
			ccy = cy
			have = world.has_chunk(cx, cy)
			if have:
				bytes = world.get_chunk(cx, cy)
		run += 1
		if have:
			var tt: int = bytes[((y & cm) << CSH) | (x & cm)]
			if tt != WATER:
				run = 0
				if not pa[tt]:
					return "terrain"
			elif run > SWIM_RUN:
				return "water"
		else:
			run = 0
	return ""


## Resumable, time-sliced route search. step(budget_usec) does work until the budget is spent (the clock is
## read every CHECK_EVERY work units, so pauses fall only between units) and returns true when finished.
## Every unit is small: chunk generation is a unit of its own (_ensure) and is not started when the slice has
## already done work and the slowest generation timed so far would overrun the budget; the corridor, the
## blocked-tile scan and the trace are cut into batches. None of this changes the result, only where pauses fall.
class Job:
	extends RefCounted
	const PH_INIT := 0
	const PH_COARSE := 1
	const PH_COR := 2
	const PH_FINE := 3
	const PH_BLK := 4      # bucket world.blocked into chunks, BLK_BATCH keys per unit
	const PH_START := 5    # label the from/to blocks, seed the coarse heap
	const PH_CORB := 6     # corridor: one route block (and its 8 neighbours) per unit
	const PH_SIZE := 7     # size the dense fine arrays, waypoints
	const PH_TRACE := 8    # walk fpar back, TRACE_BATCH tiles per unit
	const PH_LINE := 9     # failed: scan the straight from->to line for a long water run (the reason), LINE_BATCH tiles
	const LINE_BATCH := 64
	const BLK_BATCH := 256
	const TRACE_BATCH := 64
	const GEN_EST_US := 1500   # assumed cost of one chunk generation until one has been timed

	var done := false
	var keys := PackedInt32Array()     # empty = no route
	var reason := R_OK                 # set when done: R_OK with a route, else R_FAR / R_WATER / R_NONE
	var swims := 0                     # water tiles on the route (debug/tests)
	var stats := {}                    # debug only
	var phase_us := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])   # debug/tests: time per phase (PH_* index)
	var _phs := 0
	var _lph := 0
	var world
	var phase := PH_INIT
	var fromv := Vector2i.ZERO
	var tov := Vector2i.ZERO
	var ox := 0                        # world x of local x 0 (a multiple of CS: blocks never straddle chunks)
	var labs := {}                     # block key -> PackedByteArray(65): [0..63] labels (0 closed), [64] 1 = all open
	var wets := {}                     # block key -> PackedByteArray(64): 1 = an open (near) water tile; absent = none
	var _lbfs := false                 # the last label() call ran the near-water search (an expensive unit)
	var _wi := 0                       # WIDEN index of the current coarse window
	var chunks := {}                   # chunk key -> terrain bytes
	var copen := {}                    # chunk key -> true when the whole chunk is open
	var bchunks := {}                  # chunk keys holding building tiles
	var closed_ids: Array = []
	var full := PackedByteArray()
	var shut := PackedByteArray()
	var nlab := 0
	var cpops := 0
	var fexp := 0
	var rblocks := 0
	var nsteps := 0
	var _wk := 0
	# frame (local tiles / blocks)
	var sx := 0
	var sy := 0
	var tx := 0
	var ty := 0
	var ldx := 0
	var ldy := 0
	var lnorm := 1
	var sbk := -1
	var tbk := -1
	var si := 0
	var ti := 0
	var tbx := 0
	var tby := 0
	var wbx0 := 0
	var wbx1 := 0
	var wby0 := 0
	var wby1 := 0
	var hp := PackedInt64Array()       # binary heap: priorities
	var hn := PackedInt64Array()       # ... and nodes (ties: lower node first)
	# coarse
	var cg := {}
	var cpar := {}
	var cclosed := {}
	var cgoal := -1
	# corridor / fine (dense: slot = corridor block, node = slot * 64 + tile index)
	var ckeys := PackedInt32Array()
	var cidx := {}
	var cpos := 0
	var gx0 := 0
	var gy0 := 0
	var gw := 0
	var gh := 0
	var gslot := PackedInt32Array()
	var sbxa := PackedInt32Array()
	var sbya := PackedInt32Array()
	var snv := PackedInt32Array()
	var fopen := PackedByteArray()
	var fcl := PackedByteArray()
	var fg := PackedInt32Array()
	var fpar := PackedInt32Array()
	var rbx := PackedInt32Array()
	var rby := PackedInt32Array()
	var vxa := PackedInt32Array()
	var vya := PackedInt32Array()
	var vrem := PackedInt32Array()
	var snid := -1
	var tnid := -1
	var wg := {}                       # water state (tid << 4 | run) -> best g pushed
	var wpar := {}                     # water state -> parent state
	# failure: straight-line water scan
	var _lkind := 0                    # 0 = a cap was hit, 1 = no route in the widest window
	var _li := 0
	var _ln := 0
	var _lrun := 0
	var _lwet := false
	var _nb := PackedInt32Array([-1, -1, -1, -1, -1, -1, -1, -1])
	# unit bookkeeping (slicing only: none of it changes the result)
	var sbx0 := 0
	var sby0 := 0
	var _bkeys: Array = []
	var _bpos := 0
	var _rpos := 0
	var cbx0 := 0
	var cbx1 := -1
	var cby0 := 0
	var cby1 := -1
	var _tn := -1
	var _tout := PackedInt32Array()
	var _t0 := 0
	var _budget := 0
	var _did := 0
	var _yield := false
	var _gen_us := 0                   # slowest timed chunk generation so far (0 = none timed yet)
	var worst_gen_us := 0              # debug/tests

	func _init(w, from: Vector2i, to: Vector2i) -> void:
		world = w
		fromv = from
		tov = to

	func step(budget_usec: int) -> bool:
		if done:
			return true
		nsteps += 1
		_t0 = Time.get_ticks_usec()
		_budget = budget_usec
		_did = 0
		_yield = false
		_phs = _t0
		_lph = phase
		while not done:
			if phase == PH_FINE:
				_fine_unit()
			elif phase == PH_COARSE:
				_coarse_unit()
			elif phase == PH_COR:
				_cor_unit()
			elif phase == PH_CORB:
				_corb_unit()
			elif phase == PH_TRACE:
				_trace_unit()
			elif phase == PH_BLK:
				_blk_unit()
			elif phase == PH_START:
				_start_unit()
			elif phase == PH_SIZE:
				_size_unit()
			elif phase == PH_LINE:
				_line_unit()
			else:
				_init_unit()
			if phase != _lph:
				var pnow := Time.get_ticks_usec()
				phase_us[_lph] += pnow - _phs
				_phs = pnow
				_lph = phase
			if _yield:
				break
			_did += 1
			_wk += 1
			if _wk >= CHECK_EVERY:
				_wk = 0
				if Time.get_ticks_usec() - _t0 >= budget_usec:
					break
		phase_us[_lph] += Time.get_ticks_usec() - _phs
		return done

	## Local block (bx, by)'s chunk is cached (or off the map): true. Otherwise generate it as a unit of its own and
	## return false (the caller returns and its unit runs again), or, when this slice has already done work and the
	## generation would overrun the budget, set _yield and return false without generating.
	func _ensure(bx: int, by: int) -> bool:
		if by < 0 or by >= HB:
			return true
		var cx := posmod(bx * BLOCK + ox, Defs.WORLD_W) / CS
		var cy := (by * BLOCK) / CS
		var ck := cy * Defs.WORLD_WIDTH_CHUNKS + cx
		if chunks.has(ck):
			return true
		var est := _gen_us if _gen_us > 0 else GEN_EST_US
		var now := Time.get_ticks_usec()
		if _did > 0 and now - _t0 + est > _budget:
			_yield = true
			return false
		_load_chunk(cx, cy, ck)
		var dt := Time.get_ticks_usec() - now
		_gen_us = maxi(_gen_us, dt)
		worst_gen_us = _gen_us
		_wk = CHECK_EVERY
		return false

	## The chunks under local tiles (x0, y0)..(x1, y1) (a box at most CS tiles a side: its 4 corners cover them).
	func _ensure_box(x0: int, y0: int, x1: int, y1: int) -> bool:
		return _ensure(x0 >> 3, y0 >> 3) and _ensure(x1 >> 3, y0 >> 3) and _ensure(x0 >> 3, y1 >> 3) \
			and _ensure(x1 >> 3, y1 >> 3)

	## Terrain byte at local tile (lx, ly) (y on the map); loads its chunk only as a fallback (callers ensure first).
	func _terr(lx: int, ly: int) -> int:
		var wx := posmod(lx + ox, Defs.WORLD_W)
		var cx := wx / CS
		var cy := ly / CS
		var ck := cy * Defs.WORLD_WIDTH_CHUNKS + cx
		var bytes = chunks.get(ck)
		if bytes == null:
			bytes = _load_chunk(cx, cy, ck)
			_wk = CHECK_EVERY
		return bytes[(ly % CS) * CS + (wx % CS)]

	func _load_chunk(cx: int, cy: int, ck: int) -> PackedByteArray:
		var bytes: PackedByteArray = world.get_chunk(cx, cy)
		chunks[ck] = bytes
		var op := not bchunks.has(ck)
		if op:
			for t: int in closed_ids:
				if bytes.count(t) > 0:
					op = false
					break
		copen[ck] = op
		return bytes

	func _finish(out: PackedInt32Array) -> void:
		keys = out
		done = true
		stats = {"coarse": cpops, "blocks": nlab, "fine": fexp, "route_blocks": rblocks,
			"chunks": chunks.size(), "slots": sbxa.size(), "steps": nsteps, "swims": swims, "reason": reason,
			"widen": _wi}
		hp = PackedInt64Array()
		hn = PackedInt64Array()

	func _init_unit() -> void:
		var fx := Defs.wrap_x(fromv.x)
		var fy := fromv.y
		var dxt := Defs.wrap_dx(tov.x, fx)
		if fy < 0 or fy >= Defs.WORLD_H or tov.y < 0 or tov.y >= Defs.WORLD_H:
			reason = R_NONE
			_finish(PackedInt32Array())
			return
		if maxi(absi(dxt), absi(tov.y - fy)) > MAX_REACH:
			reason = R_FAR
			_finish(PackedInt32Array())
			return
		if dxt == 0 and tov.y == fy:
			_finish(PackedInt32Array([fy * Defs.WORLD_W + fx]))
			return
		ox = fx - fx % CS - FRAME / 2
		full.resize(65)
		full.fill(1)
		shut.resize(65)
		shut.fill(0)
		var pa: Array = Defs.PASSABLE
		for t: int in pa.size():
			if not pa[t]:
				closed_ids.append(t)
		var bl: Dictionary = world.blocked
		_bkeys = bl.keys()
		_bpos = 0
		sx = fx - ox
		sy = fy
		tx = sx + dxt
		ty = tov.y
		ldx = tx - sx
		ldy = ty - sy
		lnorm = maxi(1, maxi(absi(ldx), absi(ldy)))
		var sbx := sx >> 3
		var sby := sy >> 3
		tbx = tx >> 3
		tby = ty >> 3
		sbk = sby * FRAME_BW + sbx
		tbk = tby * FRAME_BW + tbx
		si = ((sy & 7) << 3) | (sx & 7)
		ti = ((ty & 7) << 3) | (tx & 7)
		sbx0 = sbx
		sby0 = sby
		_window(WIDEN[0])
		phase = PH_BLK

	## Coarse window = the from/to block box + margin m blocks, clamped to the frame. True when it grew.
	func _window(m: int) -> bool:
		var a := maxi(0, mini(sbx0, tbx) - m)
		var b := mini(FRAME_BW - 1, maxi(sbx0, tbx) + m)
		var c := maxi(0, mini(sby0, tby) - m)
		var d := mini(HB - 1, maxi(sby0, tby) + m)
		var grew := a < wbx0 or b > wbx1 or c < wby0 or d > wby1 or wbx1 < wbx0
		wbx0 = a
		wbx1 = b
		wby0 = c
		wby1 = d
		return grew

	func _blk_unit() -> void:
		var n := mini(_bpos + BLK_BATCH, _bkeys.size())
		for i: int in range(_bpos, n):
			var k: int = _bkeys[i]
			bchunks[((k / Defs.WORLD_W) / CS) * Defs.WORLD_WIDTH_CHUNKS + (k % Defs.WORLD_W) / CS] = true
		_bpos = n
		_wk += 4
		if _bpos >= _bkeys.size():
			_bkeys = []
			phase = PH_START

	func _start_unit() -> void:
		var r := NEAR_R
		if not _ensure_box(sbx0 * BLOCK - r, sby0 * BLOCK - r, sbx0 * BLOCK + BLOCK - 1 + r, sby0 * BLOCK + BLOCK - 1 + r) \
				or not _ensure_box(tbx * BLOCK - r, tby * BLOCK - r, tbx * BLOCK + BLOCK - 1 + r, tby * BLOCK + BLOCK - 1 + r):
			return
		var ls := label(sbx0, sby0)
		var lt := label(tbx, tby)
		var snode := (sbk << 6) | ls[si]
		cgoal = (tbk << 6) | lt[ti]
		cg[snode] = 0
		_push(_cprio(sbx0, sby0, 0), snode)
		phase = PH_COARSE

	## Labels of local block (bx, by): 4-way components of its open tiles (open land and near water), numbered in
	## row-major order of their first tile; a fully open block is the shared `full` array. The from/to tiles count
	## as open land. Near-water tiles also go in wets[bk]. Callers ensure the chunks within NEAR_R of the block.
	func label(bx: int, by: int) -> PackedByteArray:
		var bk := by * FRAME_BW + bx
		var have = labs.get(bk)
		if have != null:
			return have
		_lbfs = false
		nlab += 1
		_wk += 2
		if by < 0 or by >= HB:
			labs[bk] = shut
			return shut
		var y0 := by * BLOCK
		var wx0 := posmod(bx * BLOCK + ox, Defs.WORLD_W)
		var cx := wx0 / CS
		var cy := y0 / CS
		var ck := cy * Defs.WORLD_WIDTH_CHUNKS + cx
		var hasb := bchunks.has(ck)
		var bytes = chunks.get(ck)
		if bytes == null:   # fallback only: every caller _ensure()s the chunk first
			bytes = _load_chunk(cx, cy, ck)
			_wk = CHECK_EVERY
		if copen[ck]:
			labs[bk] = full
			return full
		var base := (y0 % CS) * CS + (wx0 % CS)
		if not hasb:
			var allo := true
			for r: int in BLOCK:
				var row: PackedByteArray = bytes.slice(base + r * CS, base + r * CS + BLOCK)
				for t: int in closed_ids:
					if row.count(t) > 0:
						allo = false
						break
				if not allo:
					break
			if allo:
				labs[bk] = full
				return full
		var pa: Array = Defs.PASSABLE
		var blk: Dictionary = world.blocked
		var om := PackedByteArray()
		om.resize(64)
		for i: int in 64:
			var r := i >> 3
			var c := i & 7
			var o := 0
			var tt: int = bytes[base + r * CS + c]
			if pa[tt]:
				if not hasb or not blk.has((y0 + r) * Defs.WORLD_W + wx0 + c):
					o = 1
			elif tt == WATER:
				o = 2
			om[i] = o
		if bk == sbk:
			om[si] = 1
		if bk == tbk:
			om[ti] = 1
		if om.count(2) > 0:
			_near(bx, by, om, bk)
		if om.count(1) == 64:
			labs[bk] = full
			return full
		var lab := PackedByteArray()
		lab.resize(65)
		lab.fill(0)
		var m := 0
		var st := PackedInt32Array()
		for i: int in 64:
			if om[i] == 0 or lab[i] != 0:
				continue
			m += 1
			lab[i] = m
			st.append(i)
			while not st.is_empty():
				var j := st[st.size() - 1]
				st.resize(st.size() - 1)
				var c := j & 7
				if c < 7 and om[j + 1] == 1 and lab[j + 1] == 0:
					lab[j + 1] = m
					st.append(j + 1)
				if c > 0 and om[j - 1] == 1 and lab[j - 1] == 0:
					lab[j - 1] = m
					st.append(j - 1)
				if j < 56 and om[j + 8] == 1 and lab[j + 8] == 0:
					lab[j + 8] = m
					st.append(j + 8)
				if j >= 8 and om[j - 8] == 1 and lab[j - 8] == 0:
					lab[j - 8] = m
					st.append(j - 8)
		labs[bk] = lab
		return lab

	## Water tiles of a block (om 2) become open (1, and flagged in wets[bk]) when their 4-way water distance to open
	## land or an endpoint is <= NEAR_R, else closed (0). Breadth-first over the block plus a NEAR_R apron: every
	## such path stays inside it.
	func _near(bx: int, by: int, om: PackedByteArray, bk: int) -> void:
		_lbfs = true
		_wk = CHECK_EVERY
		var r := NEAR_R
		var a := BLOCK + 2 * r
		var x0 := bx * BLOCK - r
		var y0 := by * BLOCK - r
		var pa: Array = Defs.PASSABLE
		var blk: Dictionary = world.blocked
		var ww: int = Defs.WORLD_W
		var cls := PackedByteArray()
		cls.resize(a * a)
		cls.fill(0)
		var dist := PackedByteArray()
		dist.resize(a * a)
		dist.fill(255)
		var q := PackedInt32Array()
		for ry: int in a:
			var ly := y0 + ry
			if ly < 0 or ly >= Defs.WORLD_H:
				continue
			var inb := ry >= r and ry < r + BLOCK
			for rx: int in a:
				var lx := x0 + rx
				var c := 0
				if inb and rx >= r and rx < r + BLOCK:
					c = om[((ry - r) << 3) | (rx - r)]
				elif (lx == sx and ly == sy) or (lx == tx and ly == ty):
					c = 1
				else:
					var tt := _terr(lx, ly)
					if pa[tt]:
						if not blk.has(ly * ww + posmod(lx + ox, ww)):
							c = 1
					elif tt == WATER:
						c = 2
				var i := ry * a + rx
				cls[i] = c
				if c == 1:
					dist[i] = 0
					q.append(i)
		var h := 0
		while h < q.size():
			var i := q[h]
			h += 1
			var nd := dist[i] + 1
			if nd > r:
				continue
			var cx := i % a
			if cx + 1 < a and cls[i + 1] == 2 and dist[i + 1] == 255:
				dist[i + 1] = nd
				q.append(i + 1)
			if cx > 0 and cls[i - 1] == 2 and dist[i - 1] == 255:
				dist[i - 1] = nd
				q.append(i - 1)
			if i + a < a * a and cls[i + a] == 2 and dist[i + a] == 255:
				dist[i + a] = nd
				q.append(i + a)
			if i >= a and cls[i - a] == 2 and dist[i - a] == 255:
				dist[i - a] = nd
				q.append(i - a)
		var wm := PackedByteArray()
		var any := false
		for i: int in 64:
			if om[i] != 2:
				continue
			if dist[((i >> 3) + r) * a + (i & 7) + r] <= r:
				om[i] = 1
				if not any:
					any = true
					wm.resize(64)
					wm.fill(0)
				wm[i] = 1
			else:
				om[i] = 0
		if any:
			wets[bk] = wm

	func _push(p: int, n: int) -> void:
		var i := hp.size()
		hp.append(p)
		hn.append(n)
		while i > 0:
			var up := (i - 1) >> 1
			var pp := hp[up]
			if pp < p or (pp == p and hn[up] <= n):
				break
			hp[i] = pp
			hn[i] = hn[up]
			i = up
		hp[i] = p
		hn[i] = n

	func _pop() -> int:
		var top := hn[0]
		var last := hp.size() - 1
		var p := hp[last]
		var n := hn[last]
		hp.resize(last)
		hn.resize(last)
		if last > 0:
			var i := 0
			while true:
				var c := 2 * i + 1
				if c >= last:
					break
				if c + 1 < last and (hp[c + 1] < hp[c] or (hp[c + 1] == hp[c] and hn[c + 1] < hn[c])):
					c += 1
				if hp[c] > p or (hp[c] == p and hn[c] >= n):
					break
				hp[i] = hp[c]
				hn[i] = hn[c]
				i = c
			hp[i] = p
			hn[i] = n
		return top

	func _cprio(bx: int, by: int, g: int) -> int:
		var h := absi(bx - tbx) + absi(by - tby)
		var cx := bx * BLOCK + 4 - sx
		var cy := by * BLOCK + 4 - sy
		var cr := mini(absi(cx * ldy - cy * ldx) / lnorm, CR_MAX)
		return ((g * 4 + h * 5) << 40) | (cr << 20) | mini(h, CR_MAX)

	func _coarse_unit() -> void:
		if hp.is_empty():
			# no route in this window: widen it (labels kept, caps cumulative) and search again
			while _wi + 1 < WIDEN.size():
				_wi += 1
				if _window(WIDEN[_wi]):
					cg = {}
					cpar = {}
					cclosed = {}
					phase = PH_START
					return
			_fail(1)
			return
		var node := hn[0]
		if cclosed.has(node):
			_pop()
			return
		var c := node & 63
		var bk := node >> 6
		var bx := bk % FRAME_BW
		var by := bk / FRAME_BW
		# chunks first (each one a unit of its own): the block, its 4 neighbours and their NEAR_R aprons, so the
		# expansion below never generates terrain
		var b0 := bx * BLOCK - BLOCK - NEAR_R
		var b1 := by * BLOCK - BLOCK - NEAR_R
		var e := 3 * BLOCK + 2 * NEAR_R - 1
		if not _ensure_box(b0, b1, b0 + e, b1 + e):
			return
		# labels next: one that runs the near-water search is a unit of its own
		if not labs.has(bk):
			label(bx, by)
			if _lbfs:
				return
		for s: int in 4:
			var ex: int = bx + SIDE_X[s]
			var ey: int = by + SIDE_Y[s]
			if ex < wbx0 or ex > wbx1 or ey < wby0 or ey > wby1:
				continue
			if not labs.has(ey * FRAME_BW + ex):
				label(ex, ey)
				if _lbfs:
					return
		_pop()
		cclosed[node] = true
		cpops += 1
		if cpops > MAX_COARSE or nlab > MAX_BLOCKS:
			_fail(0)
			return
		if node == cgoal:
			_route(node)
			return
		var la := label(bx, by)
		var g: int = cg[node]
		for s: int in 4:
			var nx: int = bx + SIDE_X[s]
			var ny: int = by + SIDE_Y[s]
			if nx < wbx0 or nx > wbx1 or ny < wby0 or ny > wby1:
				continue
			var lb := label(nx, ny)
			var ea: Array = EDGE_A[s]
			var eb: Array = EDGE_B[s]
			var seen := 0
			for j: int in 8:
				if la[ea[j]] != c:
					continue
				var b: int = lb[eb[j]]
				if b == 0 or (seen & (1 << b)) != 0:
					continue
				seen |= 1 << b
				var m := ((ny * FRAME_BW + nx) << 6) | b
				if cclosed.has(m):
					continue
				var og = cg.get(m)
				if og != null and og <= g + 1:
					continue
				cg[m] = g + 1
				cpar[m] = node
				_push(_cprio(nx, ny, g + 1), m)

	## Coarse route found: list its blocks. The corridor (route blocks + 8 neighbours, each tagged with the highest
	## route index it touches) is built one route block per unit (PH_CORB), then sized (PH_SIZE).
	func _route(goal: int) -> void:
		var chain := PackedInt32Array()
		var n: int = goal
		while true:
			chain.append(n >> 6)
			var p = cpar.get(n)
			if p == null:
				break
			n = p
		chain.reverse()
		rblocks = chain.size()
		rbx.resize(rblocks)
		rby.resize(rblocks)
		for i: int in rblocks:
			rbx[i] = chain[i] % FRAME_BW
			rby[i] = chain[i] / FRAME_BW
		cbx0 = FRAME_BW
		cbx1 = -1
		cby0 = HB
		cby1 = -1
		_rpos = 0
		hp = PackedInt64Array()
		hn = PackedInt64Array()
		phase = PH_CORB

	func _corb_unit() -> void:
		var i := _rpos
		for dy: int in range(-1, 2):
			var by := rby[i] + dy
			if by < 0 or by >= HB:
				continue
			for dx: int in range(-1, 2):
				var bx := rbx[i] + dx
				if bx < 0 or bx >= FRAME_BW:
					continue
				var k := by * FRAME_BW + bx
				if not cidx.has(k):
					ckeys.append(k)
				cidx[k] = i
				cbx0 = mini(cbx0, bx)
				cbx1 = maxi(cbx1, bx)
				cby0 = mini(cby0, by)
				cby1 = maxi(cby1, by)
		_rpos += 1
		if _rpos >= rblocks:
			phase = PH_SIZE

	## Dense fine arrays (slot = corridor block, node = slot * 64 + tile index) and the waypoints: centre of every
	## WAYPT_K-th route block, then `to`; vrem = octile chain length after each waypoint.
	func _size_unit() -> void:
		gx0 = cbx0
		gy0 = cby0
		gw = cbx1 - cbx0 + 1
		gh = cby1 - cby0 + 1
		gslot.resize(gw * gh)
		gslot.fill(-1)
		var ns := ckeys.size()
		sbxa.resize(ns)
		sbya.resize(ns)
		snv.resize(ns)
		for s: int in ns:
			var k := ckeys[s]
			sbxa[s] = k % FRAME_BW
			sbya[s] = k / FRAME_BW
			gslot[(sbya[s] - gy0) * gw + sbxa[s] - gx0] = s
		fopen.resize(ns * 64)
		fopen.fill(0)
		fcl.resize(ns * 64)
		fcl.fill(0)
		fg.resize(ns * 64)
		fg.fill(0x7fffffff)
		fpar.resize(ns * 64)
		fpar.fill(-1)
		var j := WAYPT_K
		while j < rblocks - 1:
			vxa.append(rbx[j] * BLOCK + 4)
			vya.append(rby[j] * BLOCK + 4)
			j += WAYPT_K
		vxa.append(tx)
		vya.append(ty)
		var nv := vxa.size()
		vrem.resize(nv)
		vrem[nv - 1] = 0
		for q: int in range(nv - 2, -1, -1):
			var ax := absi(vxa[q] - vxa[q + 1])
			var ay := absi(vya[q] - vya[q + 1])
			vrem[q] = STEP_T * maxi(ax, ay) + (STEP_TD - STEP_T) * mini(ax, ay) + vrem[q + 1]
		_wk += 8
		cpos = 0
		phase = PH_COR

	## One corridor block per unit: its open tiles (its chunk generated first, as a unit of its own) and its
	## waypoint index. After the last one, seed the fine heap.
	func _cor_unit() -> void:
		var k := ckeys[cpos]
		var bx := k % FRAME_BW
		var by := k / FRAME_BW
		if not _ensure_box(bx * BLOCK - NEAR_R, by * BLOCK - NEAR_R, bx * BLOCK + BLOCK - 1 + NEAR_R,
				by * BLOCK + BLOCK - 1 + NEAR_R):
			return
		var lab := label(bx, by)
		var base := cpos << 6
		var wm = wets.get(k)
		var alo := lab[64] == 1
		for i: int in 64:
			if alo or lab[i] != 0:
				fopen[base + i] = 2 if wm != null and wm[i] == 1 else 1
		var ci: int = cidx[k]
		snv[cpos] = mini(ci / WAYPT_K, vxa.size() - 1)
		cpos += 1
		if cpos < ckeys.size():
			return
		snid = _tid(sx, sy)
		tnid = _tid(tx, ty)
		if snid < 0 or tnid < 0:
			_fail(1)
			return
		fg[snid] = 0
		_push(0, snid << 4)
		phase = PH_FINE

	func _tid(nx: int, ny: int) -> int:
		var gx := (nx >> 3) - gx0
		var gy := (ny >> 3) - gy0
		if gx < 0 or gy < 0 or gx >= gw or gy >= gh:
			return -1
		var s := gslot[gy * gw + gx]
		if s < 0:
			return -1
		var id := (s << 6) | ((ny & 7) << 3) | (nx & 7)
		if fopen[id] == 0:
			return -1
		return id

	## Fine states are (tile, water run): state = node << 4 | run. Land tiles (run 0) keep g / parent / closed in
	## the dense fg / fpar / fcl; water states keep g / parent in wg / wpar. fcl[node] = 1 + the shortest run the
	## tile was closed with (0 = never): a state with a run no shorter is dominated and skipped.
	func _fine_unit() -> void:
		if hp.is_empty():
			_fail(1)
			return
		var st := _pop()
		var nid := st >> 4
		var r := st & 15
		var fc := fcl[nid]
		if fc != 0 and r >= fc - 1:
			return
		fcl[nid] = r + 1
		fexp += 1
		if nid == tnid:
			_tn = st
			_tout = PackedInt32Array()
			phase = PH_TRACE
			return
		var s := nid >> 6
		var x := sbxa[s] * BLOCK + (nid & 7)
		var y := sbya[s] * BLOCK + ((nid >> 3) & 7)
		var g: int = fg[nid] if r == 0 else wg[st]
		for d: int in 8:
			_nb[d] = _tid(x + DIR_X[d], y + DIR_Y[d])
		for d: int in 8:
			var m := _nb[d]
			if m < 0:
				continue
			var diag := (d & 1) == 1
			if diag and (_nb[d - 1] < 0 or _nb[(d + 1) & 7] < 0):
				continue
			var ng := g
			var ms := m << 4
			var fm := fcl[m]
			if fopen[m] == 2:
				var nr := r + 1
				if nr > SWIM_RUN or (fm != 0 and nr >= fm - 1):
					continue
				ng += STEP_WD if diag else STEP_W
				ms |= nr
				var ow = wg.get(ms)
				if ow != null and ng >= ow:
					continue
				wg[ms] = ng
				wpar[ms] = st
			else:
				if fm != 0:
					continue
				ng += STEP_TD if diag else STEP_T
				if ng >= fg[m]:
					continue
				fg[m] = ng
				fpar[m] = st
			var mx: int = x + DIR_X[d]
			var my: int = y + DIR_Y[d]
			var v := snv[m >> 6]
			var ax := absi(mx - vxa[v])
			var ay := absi(my - vya[v])
			var h := STEP_T * maxi(ax, ay) + (STEP_TD - STEP_T) * mini(ax, ay) + vrem[v]
			var cr := mini(absi((mx - sx) * ldy - (my - sy) * ldx) / lnorm, CR_MAX)
			_push(((ng + h) << 40) | (cr << 20) | mini(h, CR_MAX), ms)

	## Walk the parents back from `to`'s state, TRACE_BATCH tiles per unit.
	func _trace_unit() -> void:
		var c := 0
		while _tn >= 0 and c < TRACE_BATCH:
			var nid := _tn >> 4
			var s := nid >> 6
			_tout.append(Defs.tkey(sbxa[s] * BLOCK + (nid & 7) + ox, sbya[s] * BLOCK + ((nid >> 3) & 7)))
			if (_tn & 15) != 0:
				swims += 1
				_tn = wpar[_tn]
			else:
				_tn = fpar[nid]
			c += 1
		_wk += 2
		if _tn >= 0:
			return
		_tout.reverse()
		if _tout.size() - 1 > MAX_STEPS:
			swims = 0
			_fail(0)
			return
		_finish(_tout)

	## No route: clear the search and scan the straight from->to line for the reason (kind 0 = a cap was hit,
	## 1 = no route in the widest window).
	func _fail(kind: int) -> void:
		hp = PackedInt64Array()
		hn = PackedInt64Array()
		_lkind = kind
		_ln = maxi(absi(ldx), absi(ldy))
		_li = 1
		_lrun = 0
		_lwet = false
		phase = PH_LINE

	## LINE_BATCH tiles of the straight line (endpoints excluded, chunks generated as units of their own): a water
	## run longer than SWIM_RUN means R_WATER; otherwise R_FAR after a cap, R_NONE after an exhausted window.
	func _line_unit() -> void:
		var n := mini(_li + LINE_BATCH, _ln)
		while _li < n and not _lwet:
			var lx := sx + _rdiv(ldx * _li, _ln)
			var ly := sy + _rdiv(ldy * _li, _ln)
			if not _ensure(lx >> 3, ly >> 3):
				return
			if _terr(lx, ly) == WATER:
				_lrun += 1
				if _lrun > SWIM_RUN:
					_lwet = true
			else:
				_lrun = 0
			_li += 1
		_wk += 2
		if not _lwet and _li < _ln:
			return
		if _lwet:
			reason = R_WATER
		elif _lkind == 0:
			reason = R_FAR
		else:
			reason = R_NONE
		_finish(PackedInt32Array())

	## a / b rounded half away from zero (b > 0), integers only.
	static func _rdiv(a: int, b: int) -> int:
		if a >= 0:
			return (2 * a + b) / (2 * b)
		return -((-2 * a + b) / (2 * b))
