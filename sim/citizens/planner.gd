extends RefCounted
## Self-running citizens: the site planner (CITIZENS_CONTRACT.md section 5, plan 2.2 and 1.7). Integer only.
##
## A queue of site searches, one per household, served FIFO: only the head request works, so the per-tick budget
## is shared by construction. Each search is a small state machine:
##   START   -> read the request, snapshot the building ids.
##   COLLECT -> read buildings (one per budget unit): homes, workshops, depots, the nearest campfire, the input source.
##   PATCH   -> (forager / woodcutter / quarry) count gather tiles in 8x8 cells within PLAN_PATCH_RADIUS of home,
##              one 8-tile row per unit; the densest cell (ties to the lower cell index) becomes the anchor.
##   SCAN    -> candidate top-left tiles on rings round the anchor (ring 0 outwards, a fixed order per ring); each
##              gets the cheap checks and the integer score of plan 2.2; the best KEEP are kept (ties to the lower
##              tile key y * 65536 + wrap_x(x)).
##   CONFIRM -> one host.cit_placement_error per PLAN_FULL_EVERY ticks, never when tick % ECON_SLOT_TICKS <=
##              ECON_SLOT_GUARD, best first; the first "" is the answer. Lane cit-perf: before each candidate's full
##              check, host.cit_warm(kind, x, y, part) for part 0..WARM_PARTS-1, one part a tick (a part the host
##              has nothing to do for is skipped in the same tick), so the colony's placement floods (0.2-1 ms
##              each on the cloud runner, 2-2.7 ms together) land on separate ticks; then the check reads them.
##              At most one heavy host call (a warm part or the full check) a tick, none on econ slot ticks.
## Frontage (plan 2.2 step 1) comes out of the scan's score: a footprint whose side touches a path, road or worn
## trail scores +40 (+20 more for a road), worth 20 tiles of commute, so homes line the path when one is near and
## form rings round the fire when none is. Homes anchor on the town centre; when its rings hold no spot they try
## rings round existing homes (up to MAX_ANCHORS - 1 of them, ascending id).
## Cheap checks: every footprint tile inside the build radius (Chebyshev, as Colony.placement_error), passable, not
## a building, not a path or road, not in a Reserve, not in a zone that forbids the kind; a farm only on soil; the
## 1-tile ring round the footprint holds no building (the gap rule) and the footprint does not plug a 1-tile lane
## (impassable ground on two opposite sides).
## Budget units (<= PLAN_CHEAP_PER_TICK a tick): one building read, one 8-tile patch row, or PLAN_SCAN_COST for one
## candidate (its ~60 host reads).
## Save: the whole in-flight state is saved (queue, head scratch, kept candidates), so a loaded game continues the
## search exactly where it stopped.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-CIT: plot size (building-levels 4.7)

enum St { START, COLLECT, PATCH, SCAN, CONFIRM }
enum Cls { HOME, FARM, GATHER, WORKSHOP, OTHER }

const KEEP := 4                     # candidates kept for the full check
const WARM_PARTS := 3               # host.cit_warm parts before a full check (lane cit-perf)
const NEG := -(1 << 40)             # "rejected" score
const TC_SIDE := 64                 # tile cache window side, tiles (lane cit-perf-3; see _tc_v)
const MAX_ANCHORS := 8              # homes: the centre plus up to 7 existing homes
const FARM_RING := 28               # farm: rings round home (plan: soil within ~20 tiles; cit-bal 20 -> 28: Easy s10's
                                    # 8 families found no free soil within 20 tiles 34-44 times in the hour)
const GATHER_RING := 10             # gatherers: rings round the densest cell's centre
const PATCH_CELL := 8
const PATCH_SIDE := 2 * DefsCit.PLAN_PATCH_RADIUS / PATCH_CELL    # 6 cells a side
const DEPOT_NEAR := 12
const INDUSTRY_NEAR := 4            # top-left to top-left, tiles
const SCORE_FRONT := 40
const SCORE_ROAD := 20
const SCORE_ZONE := 30
const SCORE_DEPOT := 15
const SCORE_INDUSTRY := -60
const SCORE_ON_RESOURCE := -3       # per footprint tile a gatherer would cover of its own resource
const FARM_KINDS := ["farm", "forager", "ranch"]
const RAW_KINDS := ["woodcutter", "quarry"]
const FRONT_WORDS := ["", "path", "road", "trail"]
const GATHER_WORDS := {"woodcutter": "forest", "quarry": "rock", "forager": "berry bushes"}

var host = null
var land = null

# --- Queue (FIFO; index 0 = the head being worked) ------------------------------------------------------------------
var _q_hid := PackedInt32Array()
var _q_kind := PackedStringArray()
var _q_hx := PackedInt32Array()
var _q_hy := PackedInt32Array()
var _q_tick := PackedInt32Array()
var _results := {}                  # hid -> result Dictionary (lookups only; saved in ascending hid)
var _last_full := -DefsCit.PLAN_FULL_EVERY

# --- Test counters (not saved, not hashed) --------------------------------------------------------------------------
var cheap_last := 0                 # budget units used by the last step
var cheap_max := 0                  # the most units any step used
var full_calls := 0                 # cit_placement_error calls made by step
var full_on_slot := 0               # of those, on an econ slot tick (must stay 0)
var full_min_gap := 1 << 30         # smallest tick gap between two full checks
var warm_calls := 0                 # host.cit_warm parts that did work (lane cit-perf)

# --- Head scratch (reused; saved) -----------------------------------------------------------------------------------
var _state: int = St.START
var _hid := 0
var _kind := ""
var _cls: int = Cls.OTHER
var _sw := 1
var _sh := 1
var _pw := 1        # v0.2.4 LV-CIT (building-levels 4.7): the plot kept free for the next level (derived, not saved):
var _ph := 1        # a levelled 2x2 sits at the NW of a 3x3 plot, so Levels.grow_anchor's first try (grow SE) fits
var _hx := 0
var _hy := 0
var _ax := 0
var _ay := 0
var _cx := 0
var _cy := 0
var _rad := 0
var _bi := 0
var _fire_x := 0
var _fire_y := 0
var _has_fire := 0
var _in_res := -1
var _in_x := 0
var _in_y := 0
var _has_in := 0
var _dep_x := 0
var _dep_y := 0
var _has_dep := 0
var _anchor_i := 0
var _d := 0
var _k := 0
var _dmax := 0
var _pc := 0                        # patch: unit index (cell * PATCH_CELL + row)
var _px := 0
var _py := 0
var _best_n := 0
var _ci := 0
var _warm := 0                      # CONFIRM: warm parts done for candidate _ci (lane cit-perf)
var _bids := PackedInt32Array()
var _homes := PackedInt32Array()    # x, y pairs (top-left)
var _works := PackedInt32Array()    # x, y pairs
var _deps := PackedInt32Array()     # x, y pairs (finished depots)
var _cells := PackedInt32Array()    # PATCH_SIDE * PATCH_SIDE gather counts
var _gather := PackedInt32Array()   # terrain ids this kind gathers
var _best_s := PackedInt64Array()
var _best_x := PackedInt32Array()
var _best_y := PackedInt32Array()
var _best_f := PackedInt32Array()   # frontage: 0 none, 1 path, 2 road, 3 trail

# per-step / per-candidate scratch
var _used := 0
var _rx := 0
var _ry := 0
var _c_front := 0
# Tile cache (lane cit-perf-3): host.cit_tile3 values read during the current step, in a TC_SIDE square window placed at
# the step's first read (reads outside it go straight to the host). Lifetime = one step() up to its next heavy host
# call: _tc_gen moves on at the start of every step and after every cit_warm / full check, so a cached value is only
# ever reused while no sim code but the planner's own pure reads has run, and the planner writes nothing in the world.
# Consecutive ring candidates share most of their footprint + ring tiles, so a step's scan does far fewer host calls.
# Never saved (a value never outlives the step that read it).
var _tc_v := PackedInt32Array()
var _tc_g := PackedInt32Array()     # generation stamp per window cell; a cell is valid when == _tc_gen
var _tc_gen := 1
var _tc_x0 := 0                     # window origin (x wrapped), -1 << 30 in y = not placed this generation
var _tc_y0 := -(1 << 30)

# Profiling (lane cit-perf-3, bench only: tools/perf/cit_tick_bench.gd --prof): citizens._step_prof hands over its
# prof_clock (a usec counter; nothing here reads a clock itself); usec summed into `prof` per state served by step:
# [START, COLLECT, PATCH, SCAN, CONFIRM warm part, CONFIRM full check, candidates scanned, searches started]. Never saved.
var prof_clock := Callable()
var prof := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0])

func _init() -> void:
	_cells.resize(PATCH_SIDE * PATCH_SIDE)
	_cells.fill(0)
	_best_s.resize(KEEP)
	_best_x.resize(KEEP)
	_best_y.resize(KEEP)
	_best_f.resize(KEEP)
	_tc_v.resize(TC_SIDE * TC_SIDE)
	_tc_g.resize(TC_SIDE * TC_SIDE)
	_tc_g.fill(0)

func setup(h, l) -> void:
	host = h
	land = l

# --- Public API -----------------------------------------------------------------------------------------------------

## Queue a search for household hid (replaces any search or unread result it had).
func request(hid: int, kind: String, home: Vector2i, tick: int) -> void:
	cancel(hid)
	_q_hid.append(hid)
	_q_kind.append(kind)
	_q_hx.append(home.x)
	_q_hy.append(home.y)
	_q_tick.append(tick)

func cancel(hid: int) -> void:
	_results.erase(hid)
	var i := _q_hid.find(hid)
	if i < 0:
		return
	if i == 0:
		_state = St.START
	_q_hid.remove_at(i)
	_q_kind.remove_at(i)
	_q_hx.remove_at(i)
	_q_hy.remove_at(i)
	_q_tick.remove_at(i)

## {} while pending (or nothing asked); else the answer, which is cleared by this read.
func result(hid: int) -> Dictionary:
	if not _results.has(hid):
		return {}
	var r: Dictionary = _results[hid]
	_results.erase(hid)
	return r

func pending() -> int:
	return _q_hid.size()

func step(tick: int) -> void:
	_used = 0
	var slot_ok: bool = tick % DefsCit.ECON_SLOT_TICKS > DefsCit.ECON_SLOT_GUARD
	var full_ok: bool = tick - _last_full >= DefsCit.PLAN_FULL_EVERY and slot_ok
	var heavy := false                 # one heavy host call a tick: a warm part or the full check
	var guard := 0
	_tc_new()
	var pon := prof_clock.is_valid()
	var p_slot := -1
	var p_t := 0
	while not _q_hid.is_empty() and _used < DefsCit.PLAN_CHEAP_PER_TICK and guard < 64:
		guard += 1
		if pon:
			var now := int(prof_clock.call())
			if p_slot >= 0:
				prof[p_slot] += now - p_t
			p_t = now
			p_slot = _state
			if _state == St.CONFIRM and _warm >= WARM_PARTS:
				p_slot = 5
			elif _state == St.START:
				prof[7] += 1
		if _state == St.START:
			_start()
		elif _state == St.COLLECT:
			while _used < DefsCit.PLAN_CHEAP_PER_TICK and _bi < _bids.size():
				_collect_one(_bids[_bi])
				_bi += 1
				_used += 1
			if _bi >= _bids.size():
				_after_collect()
		elif _state == St.PATCH:
			var units := PATCH_SIDE * PATCH_SIDE * PATCH_CELL
			while _used < DefsCit.PLAN_CHEAP_PER_TICK and _pc < units:
				_patch_row()
				_pc += 1
				_used += 1
			if _pc >= units:
				_after_patch()
		elif _state == St.SCAN:
			# A candidate costs PLAN_SCAN_COST units (about 60 host reads, vs 8 for a patch row).
			while _used + DefsCit.PLAN_SCAN_COST <= DefsCit.PLAN_CHEAP_PER_TICK and _d <= _dmax:
				_scan_one()
				_used += DefsCit.PLAN_SCAN_COST
				if pon:
					prof[6] += 1
			if _d > _dmax:
				_after_scan()
			else:
				break     # this tick's budget is spent
		else:
			if heavy or not slot_ok:
				break
			if _warm < WARM_PARTS:
				var part := _warm
				_warm += 1
				var warmed := bool(host.cit_warm(_kind, _best_x[_ci], _best_y[_ci], part))
				_tc_new()
				if warmed:
					heavy = true
					warm_calls += 1
				continue
			if not full_ok:
				break
			full_ok = false
			heavy = true
			_confirm(tick)
			_tc_new()
	if pon and p_slot >= 0:
		prof[p_slot] += int(prof_clock.call()) - p_t
	cheap_last = _used
	cheap_max = maxi(cheap_max, _used)

# --- States ---------------------------------------------------------------------------------------------------------

func _start() -> void:
	_hid = _q_hid[0]
	_kind = _q_kind[0]
	_hx = _q_hx[0]
	_hy = _q_hy[0]
	var c: Vector2i = host.cit_center()
	_cx = c.x
	_cy = c.y
	_rad = host.cit_radius()
	_best_n = 0
	_ci = 0
	_bi = 0
	_has_fire = 0
	_has_in = 0
	_has_dep = 0
	_in_res = -1
	_anchor_i = 0
	_d = 0
	_k = 0
	_pc = 0
	_warm = 0
	_homes.clear()
	_works.clear()
	_deps.clear()
	_gather.clear()
	if not Defs.has_kind(_kind):
		_finish(false, 0, 0, 0, "%s: unknown building" % _kind)
		return
	var bd: Dictionary = Defs.bdef(_kind)
	var sz: Vector2i = bd["size"]
	_sw = sz.x
	_sh = sz.y
	_derive_kind()
	_bids = host.cit_building_ids()
	_state = St.COLLECT

## Class, gather terrain and input good of _kind (also rebuilt by from_save).
func _derive_kind() -> void:
	_gather.clear()
	_pw = _sw
	_ph = _sh
	if Levels.has_levels(_kind):
		var l2: Vector2i = Levels.size(_kind, 2)
		_pw = maxi(_sw, l2.x)
		_ph = maxi(_sh, l2.y)
	if DefsCit.HOME_KINDS.has(_kind):
		_cls = Cls.HOME
	elif _kind == "farm":
		_cls = Cls.FARM
	elif GATHER_WORDS.has(_kind):
		_cls = Cls.GATHER
		var g: Array = Defs.bdef(_kind).get("gather", [])
		for t in g:
			_gather.append(int(t))
	elif DefsCit.WORKSHOP_KINDS.has(_kind):
		_cls = Cls.WORKSHOP
		var u: Array = DefsCit.UNITS_DAY.get(_kind, [-1, 0, -1, 0])
		_in_res = int(u[2])
	else:
		_cls = Cls.OTHER

func _collect_one(bid: int) -> void:
	var b: Dictionary = host.cit_building_pos(bid)   # CPU (lane cit-perf-2): kind, x, y, done only
	if b.is_empty():
		return
	var kind: String = str(b.get("kind", ""))
	var x: int = int(b.get("x", 0))
	var y: int = int(b.get("y", 0))
	var done: bool = bool(b.get("done", false))
	if DefsCit.HOME_KINDS.has(kind):
		_homes.append(x)
		_homes.append(y)
	elif DefsCit.WORKSHOP_KINDS.has(kind):
		_works.append(x)
		_works.append(y)
	if not done:
		return
	if kind == "campfire":
		if _has_fire == 0 or _dist(x, y, _cx, _cy) < _dist(_fire_x, _fire_y, _cx, _cy):
			_fire_x = x
			_fire_y = y
			_has_fire = 1
	elif DefsCit.DEPOT_KINDS.has(kind):
		_deps.append(x)
		_deps.append(y)
		if _has_dep == 0 or _dist(x, y, _hx, _hy) < _dist(_dep_x, _dep_y, _hx, _hy):
			_dep_x = x
			_dep_y = y
			_has_dep = 1
	if _in_res >= 0 and DefsCit.UNITS_DAY.has(kind):
		var u: Array = DefsCit.UNITS_DAY[kind]
		if int(u[0]) == _in_res and (_has_in == 0 or _dist(x, y, _hx, _hy) < _dist(_in_x, _in_y, _hx, _hy)):
			_in_x = x
			_in_y = y
			_has_in = 1

func _after_collect() -> void:
	_d = 0
	_k = 0
	if _cls == Cls.HOME:
		_ax = _cx
		_ay = _cy
		_dmax = DefsCit.PLAN_HOME_RING_MAX
		_state = St.SCAN
	elif _cls == Cls.FARM:
		_ax = _hx
		_ay = _hy
		_dmax = FARM_RING
		_state = St.SCAN
	elif _cls == Cls.GATHER:
		_cells.fill(0)
		_pc = 0
		_state = St.PATCH
	elif _cls == Cls.WORKSHOP:
		var dx := _hx
		var dy := _hy
		if _has_dep == 1:
			dx = _dep_x
			dy = _dep_y
		var ix := dx
		var iy := dy
		if _has_in == 1:
			ix = _in_x
			iy = _in_y
		_ax = Defs.wrap_x(dx + Defs.wrap_dx(ix, dx) / 2)
		_ay = dy + (iy - dy) / 2
		_dmax = DefsCit.PLAN_HOME_RING_MAX
		_state = St.SCAN
	else:
		_ax = _hx
		_ay = _hy
		_dmax = DefsCit.PLAN_HOME_RING_MAX
		_state = St.SCAN

## One row of 8 tiles of one patch cell.
func _patch_row() -> void:
	var cell := _pc / PATCH_CELL
	var row := _pc % PATCH_CELL
	var tx0 := _hx - DefsCit.PLAN_PATCH_RADIUS + (cell % PATCH_SIDE) * PATCH_CELL
	var ty := _hy - DefsCit.PLAN_PATCH_RADIUS + (cell / PATCH_SIDE) * PATCH_CELL + row
	var n := 0
	for i in PATCH_CELL:
		var t: int = host.cit_terrain(tx0 + i, ty)
		if _gather.has(t):
			n += 1
	_cells[cell] += n

func _after_patch() -> void:
	var best := -1
	var best_n := 0
	for c in _cells.size():
		if _cells[c] > best_n:
			best_n = _cells[c]
			best = c
	if best < 0:
		_finish(false, 0, 0, 0, "no %s within %d tiles of home" % [GATHER_WORDS.get(_kind, "resources"),
			DefsCit.PLAN_PATCH_RADIUS])
		return
	_px = Defs.wrap_x(_hx - DefsCit.PLAN_PATCH_RADIUS + (best % PATCH_SIDE) * PATCH_CELL + PATCH_CELL / 2)
	_py = _hy - DefsCit.PLAN_PATCH_RADIUS + (best / PATCH_SIDE) * PATCH_CELL + PATCH_CELL / 2
	_ax = _px
	_ay = _py
	_dmax = GATHER_RING
	_d = 0
	_k = 0
	_state = St.SCAN

func _scan_one() -> void:
	_ring_pt(_d, _k)
	var x := _ax + _rx - (_sw - 1) / 2
	var y := _ay + _ry - (_sh - 1) / 2
	var s := _check(x, y)
	if s > NEG:
		_keep(s, x, y, _c_front)
	_k += 1
	var cnt := 1
	if _d > 0:
		cnt = 8 * _d
	if _k >= cnt:
		_k = 0
		_d += 1

func _after_scan() -> void:
	if _best_n > 0:
		_ci = 0
		_state = St.CONFIRM
		return
	# Homes: try rings round existing homes before giving up.
	if _cls == Cls.HOME and _anchor_i + 1 < MAX_ANCHORS and (_anchor_i + 1) * 2 <= _homes.size():
		_anchor_i += 1
		_ax = _homes[(_anchor_i - 1) * 2]
		_ay = _homes[(_anchor_i - 1) * 2 + 1]
		_d = 0
		_k = 0
		_dmax = DefsCit.PLAN_HOME_RING_MAX
		return
	_finish(false, 0, 0, 0, "no room for a %s near home" % _kind)

func _confirm(tick: int) -> void:
	var x: int = _best_x[_ci]
	var y: int = _best_y[_ci]
	if full_calls > 0:
		full_min_gap = mini(full_min_gap, tick - _last_full)
	full_calls += 1
	if tick % DefsCit.ECON_SLOT_TICKS <= DefsCit.ECON_SLOT_GUARD:
		full_on_slot += 1
	_last_full = tick
	_warm = 0
	var err: String = host.cit_placement_error(_kind, x, y)
	if err == "":
		_finish(true, x, y, int(_best_s[_ci]), _reason(x, y, _best_f[_ci]))
		return
	_ci += 1
	if _ci >= _best_n:
		_finish(false, 0, 0, 0, "no room for a %s near home (%s)" % [_kind, err])

func _finish(ok: bool, x: int, y: int, score: int, reason: String) -> void:
	_results[_hid] = {"ok": ok, "kind": _kind, "x": Defs.wrap_x(x), "y": y, "score": score, "reason": reason}
	if not _q_hid.is_empty() and _q_hid[0] == _hid:
		_q_hid.remove_at(0)
		_q_kind.remove_at(0)
		_q_hx.remove_at(0)
		_q_hy.remove_at(0)
		_q_tick.remove_at(0)
	_state = St.START

# --- Candidates -----------------------------------------------------------------------------------------------------

## Point k of ring d round the origin (ring 0 = the origin; ring d > 0 has 8 d points, clockwise from the top-left).
func _ring_pt(d: int, k: int) -> void:
	if d == 0:
		_rx = 0
		_ry = 0
		return
	var s := 2 * d
	if k < s:
		_rx = -d + k
		_ry = -d
	elif k < 2 * s:
		_rx = d
		_ry = -d + (k - s)
	elif k < 3 * s:
		_rx = d - (k - 2 * s)
		_ry = d
	else:
		_rx = -d
		_ry = d - (k - 3 * s)

## The cheap checks and the score of a footprint at top-left (x, y); NEG = rejected. Sets _c_front.
func _check(x: int, y: int) -> int:
	_c_front = 0
	var on_res := 0
	var zone_ok := false
	# Lane cit-perf-3: one host.cit_tile3 per tile (terrain, building, road) instead of three calls; no zone reads
	# while land holds no zone (zone_at is then Zone.OPEN everywhere: never RESERVE, forbids nothing, matches nothing).
	var zones := land != null and bool(land.has_zones())
	var half_w := Defs.WORLD_W / 2
	for oy in _ph:                    # LV-CIT: the whole plot is free ground (the lot's own tiles and its room to grow)
		var ty := y + oy
		if absi(ty - _cy) > _rad:
			return NEG
		for ox in _pw:
			var tx := x + ox
			var dx := posmod(tx - _cx, Defs.WORLD_W)        # Defs.wrap_dx(tx, _cx), inlined
			if dx > half_w:
				dx -= Defs.WORLD_W
			if absi(dx) > _rad:
				return NEG
			var v := _tile3(tx, ty)
			var t := v >> 12
			if t < 0 or t >= Defs.TERRAIN_COUNT or not Defs.PASSABLE[t]:
				return NEG
			var lot := ox < _sw and oy < _sh
			if lot and _cls == Cls.FARM and not _is_soil(t):
				return NEG
			if (v & 4095) != 0:
				return NEG
			if zones:
				var z := int(land.zone_at(tx, ty))
				if z == DefsCit.Zone.RESERVE or _forbids(z):
					return NEG
				if ox == 0 and oy == 0 and _matches(z):
					zone_ok = true
			if lot and _gather.has(t):
				on_res += 1
	# The 1-tile ring: no building (gap rule); impassable ground on two opposite sides = a lane plugged.
	var ob_n := false
	var ob_s := false
	var ob_w := false
	var ob_e := false
	var road_f := 0
	var trail_f := false
	var soil := 0
	# LV-CIT: the ring stays round the lot (not the plot), so neighbours keep today's pitch; the plot's spare SE strip
	# (checked above: free ground, no building or road) is part of this ring, and the gap rule keeps it unbuilt.
	for ry in range(-1, _sh + 1):
		for rx in range(-1, _sw + 1):
			var inside_x := rx >= 0 and rx < _sw
			var inside_y := ry >= 0 and ry < _sh
			if inside_x and inside_y:
				continue
			var tx2 := x + rx
			var ty2 := y + ry
			var v2 := _tile3(tx2, ty2)
			if (v2 & 1) != 0:
				return NEG
			var corner := not inside_x and not inside_y
			var t2 := v2 >> 12
			if t2 < 0 or t2 >= Defs.TERRAIN_COUNT or not Defs.PASSABLE[t2]:
				if not corner:
					if ry < 0:
						ob_n = true
					elif ry >= _sh:
						ob_s = true
					elif rx < 0:
						ob_w = true
					else:
						ob_e = true
				continue
			if _is_soil(t2):
				soil += 1
			if corner:
				continue
			var rd := (v2 >> 1) & 2047
			if rd > road_f:
				road_f = rd
			elif rd == 0 and not trail_f and _trail(tx2, ty2) >= DefsCit.TRAIL_WORN:
				trail_f = true
	if (ob_n and ob_s) or (ob_w and ob_e):
		return NEG
	if road_f >= 2:
		_c_front = 2
	elif road_f == 1:
		_c_front = 1
	elif trail_f:
		_c_front = 3
	# Score (plan 2.2).
	var s := 0
	if _c_front > 0:
		s += SCORE_FRONT
	if _c_front == 2:
		s += SCORE_ROAD
	if zone_ok:
		s += SCORE_ZONE
	if _cls == Cls.HOME:
		s -= 2 * _dist(x, y, _ax, _ay)
		if land != null:
			s += int(land.value_at(x, y)) / 4
		if _near_any(_works, x, y, INDUSTRY_NEAR):
			s += SCORE_INDUSTRY
	else:
		s -= 2 * _dist(x, y, _hx, _hy)
	if _cls == Cls.GATHER:
		s -= 2 * _dist(x, y, _px, _py)
		s += SCORE_ON_RESOURCE * on_res
	elif _cls == Cls.WORKSHOP:
		if _has_in == 1:
			s -= 2 * _dist(x, y, _in_x, _in_y)
		if _near_any(_homes, x, y, INDUSTRY_NEAR):
			s += SCORE_INDUSTRY
	elif _cls == Cls.FARM:
		s += soil
	if _near_any(_deps, x, y, DEPOT_NEAR):
		s += SCORE_DEPOT
	return s

func _keep(s: int, x: int, y: int, f: int) -> void:
	var key := y * 65536 + Defs.wrap_x(x)
	var pos := _best_n
	for i in _best_n:
		var ki: int = _best_y[i] * 65536 + Defs.wrap_x(_best_x[i])
		if s > _best_s[i] or (s == _best_s[i] and key < ki):
			pos = i
			break
	if pos >= KEEP:
		return
	var j := mini(_best_n, KEEP - 1)
	while j > pos:
		_best_s[j] = _best_s[j - 1]
		_best_x[j] = _best_x[j - 1]
		_best_y[j] = _best_y[j - 1]
		_best_f[j] = _best_f[j - 1]
		j -= 1
	_best_s[pos] = s
	_best_x[pos] = x
	_best_y[pos] = y
	_best_f[pos] = f
	_best_n = mini(_best_n + 1, KEEP)

# --- Helpers --------------------------------------------------------------------------------------------------------

## A new tile cache generation: every cached value is dropped and the window is placed again at the next read.
func _tc_new() -> void:
	_tc_gen += 1
	_tc_y0 = -(1 << 30)
	if _tc_gen >= (1 << 30):
		_tc_gen = 1
		_tc_g.fill(0)

## host.cit_tile3(x, y) through the step's tile cache (same value: the host's tiles cannot change inside a generation).
func _tile3(x: int, y: int) -> int:
	if _tc_y0 == -(1 << 30):
		_tc_x0 = posmod(x - TC_SIDE / 2, Defs.WORLD_W)
		_tc_y0 = y - TC_SIDE / 2
	var gx := posmod(x - _tc_x0, Defs.WORLD_W)
	var gy := y - _tc_y0
	if gx >= TC_SIDE or gy < 0 or gy >= TC_SIDE:
		return int(host.cit_tile3(x, y))
	var i := gy * TC_SIDE + gx
	if _tc_g[i] == _tc_gen:
		return _tc_v[i]
	var v := int(host.cit_tile3(x, y))
	_tc_v[i] = v
	_tc_g[i] = _tc_gen
	return v

func _dist(ax: int, ay: int, bx: int, by: int) -> int:
	return maxi(absi(Defs.wrap_dx(ax, bx)), absi(ay - by))

func _near_any(pairs: PackedInt32Array, x: int, y: int, r: int) -> bool:
	var i := 0
	while i + 1 < pairs.size():
		if _dist(x, y, pairs[i], pairs[i + 1]) <= r:
			return true
		i += 2
	return false

func _is_soil(t: int) -> bool:
	return t == Defs.Terrain.GRASS or t == Defs.Terrain.DIRT or t == Defs.Terrain.FARMLAND

func _zone(x: int, y: int) -> int:
	if land == null:
		return DefsCit.Zone.OPEN
	return int(land.zone_at(x, y))

func _trail(x: int, y: int) -> int:
	if land == null:
		return 0
	return int(land.trail(x, y))

func _forbids(z: int) -> bool:
	if z == DefsCit.Zone.HOMES:
		return _cls != Cls.HOME
	if z == DefsCit.Zone.FARMS:
		return not FARM_KINDS.has(_kind)
	if z == DefsCit.Zone.WORKSHOPS:
		return _cls == Cls.HOME or FARM_KINDS.has(_kind)
	return false

func _matches(z: int) -> bool:
	if z == DefsCit.Zone.HOMES:
		return _cls == Cls.HOME
	if z == DefsCit.Zone.FARMS:
		return FARM_KINDS.has(_kind)
	if z == DefsCit.Zone.WORKSHOPS:
		return _cls == Cls.WORKSHOP or RAW_KINDS.has(_kind)
	return false

func _dir_word(x: int, y: int) -> String:
	var dx := Defs.wrap_dx(x, _hx)
	var dy := y - _hy
	var ns := "north" if dy < 0 else "south"
	var ew := "east" if dx > 0 else "west"
	if absi(dx) > 2 * absi(dy):
		return ew
	if absi(dy) > 2 * absi(dx):
		return ns
	return "%s-%s" % [ns, ew]

func _reason(x: int, y: int, f: int) -> String:
	if _cls == Cls.HOME:
		var fx := _cx
		var fy := _cy
		var what := "the crate"
		if _has_fire == 1:
			fx = _fire_x
			fy = _fire_y
			what = "the fire"
		var fd := _dist(x, y, fx, fy)
		if f > 0:
			return "home: fronts the %s, %d tiles from %s" % [FRONT_WORDS[f], fd, what]
		if _anchor_i > 0:
			return "home: beside the neighbours, %d tiles from %s" % [fd, what]
		return "home: in the ring round %s, %d tiles out" % [what, fd]
	var hd := _dist(x, y, _hx, _hy)
	if _cls == Cls.FARM:
		return "farm: on soil %d tiles from home" % hd
	if _cls == Cls.GATHER:
		if hd == 0:
			return "%s: densest %s, right by home" % [_kind, GATHER_WORDS.get(_kind, "patch")]
		return "%s: densest %s %d tiles %s" % [_kind, GATHER_WORDS.get(_kind, "patch"), hd, _dir_word(x, y)]
	if _cls == Cls.WORKSHOP:
		var dd := hd
		if _has_dep == 1:
			dd = _dist(x, y, _dep_x, _dep_y)
		if _has_in == 1:
			return "%s: between the depot and its supplier, %d tiles from the depot" % [_kind, dd]
		return "%s: %d tiles from the depot" % [_kind, dd]
	if f > 0:
		return "%s: fronts the %s, %d tiles from home" % [_kind, FRONT_WORDS[f], hd]
	return "%s: %d tiles from home" % [_kind, hd]

# --- Save / hash ----------------------------------------------------------------------------------------------------

func _scalars() -> Array:
	return [_state, _hid, _cls, _sw, _sh, _hx, _hy, _ax, _ay, _cx, _cy, _rad, _bi, _fire_x, _fire_y, _has_fire,
		_in_res, _in_x, _in_y, _has_in, _dep_x, _dep_y, _has_dep, _anchor_i, _d, _k, _dmax, _pc, _px, _py,
		_best_n, _ci, _last_full, _warm]

func _set_scalars(a: Array) -> void:
	if a.size() < 33:
		_state = St.START
		return
	_warm = clampi(int(a[33]), 0, WARM_PARTS) if a.size() > 33 else 0   # lane cit-perf (older saves: none done)
	_state = int(a[0]); _hid = int(a[1]); _cls = int(a[2]); _sw = int(a[3]); _sh = int(a[4])
	_hx = int(a[5]); _hy = int(a[6]); _ax = int(a[7]); _ay = int(a[8]); _cx = int(a[9]); _cy = int(a[10])
	_rad = int(a[11]); _bi = int(a[12]); _fire_x = int(a[13]); _fire_y = int(a[14]); _has_fire = int(a[15])
	_in_res = int(a[16]); _in_x = int(a[17]); _in_y = int(a[18]); _has_in = int(a[19])
	_dep_x = int(a[20]); _dep_y = int(a[21]); _has_dep = int(a[22]); _anchor_i = int(a[23])
	_d = int(a[24]); _k = int(a[25]); _dmax = int(a[26]); _pc = int(a[27]); _px = int(a[28]); _py = int(a[29])
	_best_n = clampi(int(a[30]), 0, KEEP); _ci = int(a[31]); _last_full = int(a[32])

func _result_keys() -> Array:
	var keys: Array = _results.keys()
	keys.sort()
	return keys

func to_save() -> Dictionary:
	var res: Array = []
	for h in _result_keys():
		var r: Dictionary = _results[h]
		res.append([int(h), 1 if bool(r["ok"]) else 0, str(r["kind"]), int(r["x"]), int(r["y"]), int(r["score"]),
			str(r["reason"])])
	var best: Array = []
	for i in KEEP:
		best.append_array([int(_best_s[i]), int(_best_x[i]), int(_best_y[i]), int(_best_f[i])])
	return {"v": 1, "q_hid": Array(_q_hid), "q_kind": Array(_q_kind), "q_hx": Array(_q_hx), "q_hy": Array(_q_hy),
		"q_tick": Array(_q_tick), "results": res, "st": _scalars(), "kind": _kind, "bids": Array(_bids),
		"homes": Array(_homes), "works": Array(_works), "deps": Array(_deps), "cells": Array(_cells), "best": best}

func from_save(d: Dictionary) -> void:
	if d.is_empty():
		return
	_q_hid = _i32(d.get("q_hid", []))
	_q_kind = PackedStringArray()
	var qk: Array = d.get("q_kind", [])
	for k in qk:
		_q_kind.append(str(k))
	_q_hx = _i32(d.get("q_hx", []))
	_q_hy = _i32(d.get("q_hy", []))
	_q_tick = _i32(d.get("q_tick", []))
	var n := mini(mini(_q_hid.size(), _q_kind.size()), mini(mini(_q_hx.size(), _q_hy.size()), _q_tick.size()))
	_q_hid.resize(n)
	_q_kind.resize(n)
	_q_hx.resize(n)
	_q_hy.resize(n)
	_q_tick.resize(n)
	_results.clear()
	var res: Array = d.get("results", [])
	for e in res:
		var r: Array = e
		if r.size() < 7:
			continue
		_results[int(r[0])] = {"ok": int(r[1]) == 1, "kind": str(r[2]), "x": int(r[3]), "y": int(r[4]),
			"score": int(r[5]), "reason": str(r[6])}
	_set_scalars(d.get("st", []))
	_kind = str(d.get("kind", ""))
	_bids = _i32(d.get("bids", []))
	_homes = _i32(d.get("homes", []))
	_works = _i32(d.get("works", []))
	_deps = _i32(d.get("deps", []))
	var cells := _i32(d.get("cells", []))
	if cells.size() == PATCH_SIDE * PATCH_SIDE:
		_cells = cells
	var best: Array = d.get("best", [])
	if best.size() == KEEP * 4:
		for i in KEEP:
			_best_s[i] = int(best[i * 4])
			_best_x[i] = int(best[i * 4 + 1])
			_best_y[i] = int(best[i * 4 + 2])
			_best_f[i] = int(best[i * 4 + 3])
	if _state != St.START:
		if n == 0 or _q_hid[0] != _hid or _q_kind[0] != _kind or not Defs.has_kind(_kind):
			_state = St.START
		else:
			var keep_res := _in_res
			_derive_kind()
			_in_res = keep_res

func _i32(a) -> PackedInt32Array:
	var out := PackedInt32Array()
	if a is Array:
		var arr: Array = a
		for v in arr:
			out.append(int(v))
	return out

## small-8: what the save keeps and canonical() does not show, for the live checkpoints alone (net/lockstep.gd _seat_more).
func rest_words() -> Array:
	var out: Array = [_bids, _homes, _works, _deps, _cells, _best_s, _best_x, _best_y, _best_f]
	for h in _result_keys():
		out.append([int(h), bool(_results[h]["ok"]), str(_results[h]["kind"])])
	return out

func canonical() -> Array:
	var out: Array = [_q_hid.size()]
	for i in _q_hid.size():
		out.append_array([_q_hid[i], _q_kind[i], _q_hx[i], _q_hy[i], _q_tick[i]])
	out.append_array(_scalars())
	out.append(_kind)
	for i in _best_n:
		out.append_array([int(_best_s[i]), _best_x[i], _best_y[i], _best_f[i]])
	for h in _result_keys():
		var r: Dictionary = _results[h]
		out.append_array([int(h), int(r["x"]), int(r["y"]), int(r["score"]), str(r["reason"])])
	return out
