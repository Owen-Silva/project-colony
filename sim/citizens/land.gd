extends RefCounted
## Self-running citizens: land use (CITIZENS_CONTRACT.md section 5, plan 2.2). Integer only.
##
## Three layers, all inside the build radius round the town centre (a square of side 2 * radius + 1 tiles):
##   zones:  Owen's paint (DefsCit.Zone). Sparse: a Dictionary tkey -> zone holds only non-Open tiles; reads are
##           O(1) lookups, and anything that iterates them (save, canonical) sorts the keys first.
##   trails: wear 0..TRAIL_MAX per tile (PackedByteArray). walked() adds 1 (O(1)); the decay slice takes 1 off
##           TRAIL_DECAY_PER_TICK tiles a tick, round-robin, so unused trails fade. >= TRAIL_WORN reads as a trail.
##   value:  0..100 per VALUE_CELL x VALUE_CELL cell. A sweep first visits the buildings (VALUE_CELLS_PER_TICK a
##           tick: depots / wells / market square in range +, workshops next door -), then refreshes
##           VALUE_CELLS_PER_TICK cells a tick (+ nearness to the centre, + a path or road crossing the cell's
##           middle row or column). Phase 3 gives trails and value more depth.
## If the build radius grows (stage), the grids are rebuilt round the same centre, keeping the wear that overlaps.
## Saved through JSON (numbers come back as floats: every read is int()); grids travel as base64.

const Defs = preload("res://sim/defs.gd")
const DefsCit = preload("res://sim/citizens/defs_cit.gd")

const VALUE_BASE := 20
const VALUE_CENTRE := 30          # at the centre, falling to 0 at the edge of the radius
const VALUE_PATH := 15
const VALUE_ROAD := 25
const VALUE_DEPOT := 15
const VALUE_DEPOT_RANGE := 12     # tiles
const VALUE_SERVICE := 10         # well, market square
const VALUE_SERVICE_RANGE := 12
const VALUE_WORKSHOP := -20       # the workshop's own cell and its 8 neighbours
const VALUE_INITIAL := 20

var host = null
var _cx := 0
var _cy := 0
var _r := 0
var _side := 0
var _zones: Dictionary = {}       # tkey -> zone (non-Open only)
var _wear := PackedByteArray()    # _side * _side
var _decay_pos := 0
var _cside := 0                   # value cells per side
var _value := PackedByteArray()   # _cside * _cside, 0..100
var _acc := PackedInt32Array()    # building influence being gathered this sweep
var _acc_done := PackedInt32Array()   # the last finished building pass (what the cell refresh reads)
var _bids := PackedInt32Array()   # building ids of the current sweep
var _bpos := 0
var _cpos := 0
var _phase := 0                   # 0 = visiting buildings, 1 = refreshing cells

func setup(h) -> void:
	host = h
	var c: Vector2i = host.cit_center()
	_cx = Defs.wrap_x(c.x)
	_cy = c.y
	_zones.clear()
	_alloc(maxi(1, int(host.cit_radius())))

func _alloc(r: int) -> void:
	_r = r
	_side = 2 * r + 1
	_wear = PackedByteArray()
	_wear.resize(_side * _side)
	_wear.fill(0)
	_decay_pos = 0
	_cside = (_side + DefsCit.VALUE_CELL - 1) / DefsCit.VALUE_CELL
	_value = PackedByteArray()
	_value.resize(_cside * _cside)
	_value.fill(VALUE_INITIAL)
	_acc = PackedInt32Array()
	_acc.resize(_cside * _cside)
	_acc.fill(0)
	_acc_done = PackedInt32Array()
	_acc_done.resize(_cside * _cside)
	_acc_done.fill(0)
	_bids = PackedInt32Array()
	_bpos = 0
	_cpos = 0
	_phase = 0

## Index of a tile in the trail grid, -1 outside the radius square.
func _idx(x: int, y: int) -> int:
	var dx := Defs.wrap_dx(x, _cx)
	var dy := y - _cy
	if dx < -_r or dx > _r or dy < -_r or dy > _r:
		return -1
	return (dy + _r) * _side + (dx + _r)

func _cell(x: int, y: int) -> int:
	var dx := Defs.wrap_dx(x, _cx)
	var dy := y - _cy
	if dx < -_r or dx > _r or dy < -_r or dy > _r:
		return -1
	return ((dy + _r) / DefsCit.VALUE_CELL) * _cside + (dx + _r) / DefsCit.VALUE_CELL

# --- Zones ----------------------------------------------------------------------------------------------------------

func zone_at(x: int, y: int) -> int:
	return int(_zones.get(Defs.tkey(x, y), DefsCit.Zone.OPEN))

## False while no tile holds a zone, i.e. zone_at is Zone.OPEN everywhere (planner._check skips its reads; cit-perf-3).
func has_zones() -> bool:
	return not _zones.is_empty()

## Paint a rectangle (inclusive corners, any order; x wraps). Zone.OPEN erases.
func paint(x0: int, y0: int, x1: int, y1: int, zone: int) -> void:
	# Clipped to the radius square (zones are only read inside it), so a huge rectangle from a command costs at
	# most _side * _side writes instead of hanging the tick.
	var ya := maxi(maxi(mini(y0, y1), _cy - _r), 0)
	var yb := mini(mini(maxi(y0, y1), _cy + _r), Defs.WORLD_H - 1)
	var xa := mini(x0, x1)
	var span := maxi(x0, x1) - xa        # tiles east of xa (x wraps)
	var z := clampi(zone, 0, DefsCit.ZONE_NAMES.size() - 1)
	for y in range(ya, yb + 1):
		for dx in range(-_r, _r + 1):
			var x := _cx + dx
			if posmod(x - xa, Defs.WORLD_W) > span:
				continue
			var k := Defs.tkey(x, y)
			if z == DefsCit.Zone.OPEN:
				_zones.erase(k)
			else:
				_zones[k] = z

# --- Trails ---------------------------------------------------------------------------------------------------------

func walked(x: int, y: int) -> void:
	var i := _idx(x, y)
	if i >= 0 and _wear[i] < DefsCit.TRAIL_MAX:
		_wear[i] += 1

func trail(x: int, y: int) -> int:
	# _idx(x, y) with Defs.wrap_dx inlined (lane cit-perf-3: planner._check reads up to ~12 of these per candidate).
	var dx := posmod(x - _cx, Defs.WORLD_W)
	if dx > Defs.WORLD_W / 2:
		dx -= Defs.WORLD_W
	var dy := y - _cy
	if dx < -_r or dx > _r or dy < -_r or dy > _r:
		return 0
	return int(_wear[(dy + _r) * _side + (dx + _r)])

func is_trail(x: int, y: int) -> bool:
	return trail(x, y) >= DefsCit.TRAIL_WORN

# --- Land value -----------------------------------------------------------------------------------------------------

func value_at(x: int, y: int) -> int:
	var c := _cell(x, y)
	return 0 if c < 0 else int(_value[c])

## v0.2.4 LV-CIT: the part of value_at that is the cell's place alone: VALUE_BASE plus the centre falloff (0 outside the
## field). Pure geometry from the centre and radius (no state, nothing saved); _refresh_cell adds roads, depots,
## services and workshops on top. sim/levels_growth.gd splits LAND into "centre" and the rest with it.
func centre_at(x: int, y: int) -> int:
	var c := _cell(x, y)
	if c < 0:
		return 0
	var half := DefsCit.VALUE_CELL / 2
	var d := maxi(absi((c % _cside) * DefsCit.VALUE_CELL + half - _r), absi((c / _cside) * DefsCit.VALUE_CELL + half - _r))
	return VALUE_BASE + maxi(0, VALUE_CENTRE - d * VALUE_CENTRE / maxi(1, _r))

# --- Step -----------------------------------------------------------------------------------------------------------

func step(_tick: int) -> void:
	if host == null:
		return
	var r: int = host.cit_radius()
	if r != _r and r > 0:
		_regrid(r)
	# Trail decay slice: the next cnt cells from _decay_pos (wrapping), each worn cell one less.
	# CPU (lane cit-perf-2): as one or two contiguous runs, and a run with no worn cell (one native slice + count)
	# skips the per-cell loop. Same cells touched, same values, same _decay_pos as the old one-cell-at-a-time loop.
	var n := _wear.size()
	var cnt := mini(DefsCit.TRAIL_DECAY_PER_TICK, n)
	if cnt > 0:
		var end := _decay_pos + cnt
		var e1 := mini(end, n)
		_decay_run(_decay_pos, e1)
		if end > n:
			_decay_run(0, end - n)
		_decay_pos = end - n if end >= n else end
	# Value sweep slice.
	if _phase == 0:
		if _bpos == 0 and _bids.is_empty():
			_bids = host.cit_building_ids()   # once per sweep
		var lim := mini(_bpos + DefsCit.VALUE_CELLS_PER_TICK, _bids.size())
		while _bpos < lim:
			_influence(_bids[_bpos])
			_bpos += 1
		if _bpos >= _bids.size():
			_acc_done = _acc.duplicate()   # CPU (cit0): native copy, not a ~290-cell GDScript loop in one tick
			_acc.fill(0)
			_phase = 1
			_cpos = 0
	else:
		var total := _value.size()
		var lim2 := mini(_cpos + DefsCit.VALUE_CELLS_PER_TICK, total)
		while _cpos < lim2:
			_refresh_cell(_cpos)
			_cpos += 1
		if _cpos >= total:
			_phase = 0
			_bpos = 0
			_bids = PackedInt32Array()

func _decay_run(a: int, b: int) -> void:
	if b <= a:
		return
	var seg := _wear.slice(a, b)
	if seg.count(0) == b - a:
		return
	for i in range(a, b):
		if _wear[i] > 0:
			_wear[i] -= 1

## Add one building's influence to the cells it reaches.
func _influence(bid: int) -> void:
	var b: Dictionary = host.cit_building_pos(bid)   # CPU (lane cit-perf-2): kind, x, y, done only
	if b.is_empty() or not bool(b.get("done", false)):
		return
	var kind: String = str(b.get("kind", ""))
	var add := 0
	var rng := 0
	if DefsCit.DEPOT_KINDS.has(kind):
		add = VALUE_DEPOT
		rng = VALUE_DEPOT_RANGE
	elif kind == "well" or kind == "market_square":
		add = VALUE_SERVICE
		rng = VALUE_SERVICE_RANGE
	elif DefsCit.WORKSHOP_KINDS.has(kind):
		add = VALUE_WORKSHOP
		rng = DefsCit.VALUE_CELL
	else:
		return
	var bx: int = int(b.get("x", 0))
	var by: int = int(b.get("y", 0))
	# Cells whose box lies within rng tiles of the building's top-left (cell steps; clipped to the grid).
	var dx := Defs.wrap_dx(bx, _cx) + _r
	var dy := by - _cy + _r
	var c0x := (dx - rng) / DefsCit.VALUE_CELL if dx - rng >= 0 else 0
	var c0y := (dy - rng) / DefsCit.VALUE_CELL if dy - rng >= 0 else 0
	var c1x := mini((dx + rng) / DefsCit.VALUE_CELL, _cside - 1) if dx + rng >= 0 else -1
	var c1y := mini((dy + rng) / DefsCit.VALUE_CELL, _cside - 1) if dy + rng >= 0 else -1
	for cy in range(c0y, c1y + 1):
		for cx in range(c0x, c1x + 1):
			_acc[cy * _cside + cx] += add

func _refresh_cell(c: int) -> void:
	var cxi := c % _cside
	var cyi := c / _cside
	var tx0 := _cx - _r + cxi * DefsCit.VALUE_CELL
	var ty0 := _cy - _r + cyi * DefsCit.VALUE_CELL
	var half := DefsCit.VALUE_CELL / 2
	var d := maxi(absi(cxi * DefsCit.VALUE_CELL + half - _r), absi(cyi * DefsCit.VALUE_CELL + half - _r))
	var v := VALUE_BASE + maxi(0, VALUE_CENTRE - d * VALUE_CENTRE / maxi(1, _r))
	# A path or road crossing the cell: its middle row and middle column (every straight line crosses one).
	var best: int = host.cit_road_cross(tx0, ty0, half)   # CPU (lane cit-perf-2): one host call, not 16
	if best == 1:
		v += VALUE_PATH
	elif best >= 2:
		v += VALUE_ROAD
	v += _acc_done[c]
	_value[c] = clampi(v, 0, 100)

func _regrid(r: int) -> void:
	var old := _wear
	var old_r := _r
	var old_side := _side
	_alloc(r)
	var m := mini(old_r, r)
	for dy in range(-m, m + 1):
		for dx in range(-m, m + 1):
			_wear[(dy + r) * _side + dx + r] = old[(dy + old_r) * old_side + dx + old_r]

# --- Save / hash ----------------------------------------------------------------------------------------------------

func _zone_keys() -> Array:
	var keys: Array = _zones.keys()
	keys.sort()
	return keys

func to_save() -> Dictionary:
	var zk: Array = []
	var zv: Array = []
	for k in _zone_keys():
		zk.append(int(k))
		zv.append(int(_zones[k]))
	return {"v": 1, "cx": _cx, "cy": _cy, "r": _r, "zk": zk, "zv": zv,
		"wear": Marshalls.raw_to_base64(_wear), "decay": _decay_pos,
		"value": Marshalls.raw_to_base64(_value), "phase": _phase, "bpos": _bpos, "cpos": _cpos,
		"bids": Array(_bids), "acc": Array(_acc), "acc_done": Array(_acc_done)}

## Restores zones, wear, value and the value sweep where it stood, so a loaded game hashes as the one that saved.
func from_save(d: Dictionary) -> void:
	if d.is_empty():
		return
	_cx = int(d.get("cx", _cx))
	_cy = int(d.get("cy", _cy))
	_alloc(maxi(1, int(d.get("r", _r))))
	_zones.clear()
	var zk: Array = d.get("zk", [])
	var zv: Array = d.get("zv", [])
	for i in mini(zk.size(), zv.size()):
		_zones[int(zk[i])] = int(zv[i])
	var ws := str(d.get("wear", ""))
	if ws != "":
		var w := Marshalls.base64_to_raw(ws)
		if w.size() == _wear.size():
			_wear = w
	_decay_pos = clampi(int(d.get("decay", 0)), 0, maxi(0, _wear.size() - 1))
	var vs := str(d.get("value", ""))
	if vs != "":
		var v := Marshalls.base64_to_raw(vs)
		if v.size() == _value.size():
			_value = v
	var acc := _i32(d.get("acc", []))
	var acc_done := _i32(d.get("acc_done", []))
	if acc.size() == _acc.size() and acc_done.size() == _acc_done.size():
		_acc = acc
		_acc_done = acc_done
		_bids = _i32(d.get("bids", []))
		_phase = clampi(int(d.get("phase", 0)), 0, 1)
		_bpos = clampi(int(d.get("bpos", 0)), 0, _bids.size())
		_cpos = clampi(int(d.get("cpos", 0)), 0, _value.size())

func _i32(a) -> PackedInt32Array:
	var out := PackedInt32Array()
	if a is Array:
		var arr: Array = a
		for v in arr:
			out.append(int(v))
	return out

## small-8: what the save keeps and canonical() does not show, for the live checkpoints alone (net/lockstep.gd _seat_more).
func rest_words() -> Array:
	return [_bids, _acc, _acc_done]

func canonical() -> Array:
	var out: Array = [_cx, _cy, _r, _decay_pos, _phase, _bpos, _cpos]
	for k in _zone_keys():
		out.append(int(k))
		out.append(int(_zones[k]))
	var ws := 0
	for i in _wear.size():
		ws = (ws * 31 + int(_wear[i]) + i) & 0x7fffffff
	out.append(ws)
	var vs := 0
	for i in _value.size():
		vs = (vs * 31 + int(_value[i])) & 0x7fffffff
	out.append(vs)
	return out
