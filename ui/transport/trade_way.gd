extends RefCounted
## reach-3: how the traders of a civilization can come to MY colony (the Trade screen's By land / By ship / By plane).
## `way` answers for one civ and one mode: the route record the sim would keep, or the sim's own reason why not
## (Trade.route_check: the same checks in the same order as when the command arrives). Nothing here is sent or saved.
##
## A ship needs a water route, and finding one is work: SeaJob looks for the shore nearest their capital that lies on
## the same water as my harbour, then lets the transport lines' planner (sim/transport/water_route.gd) find the way
## from there to my berth. The screen calls `step` once a frame, so a search never holds a frame up (STEP_US). A route
## that was found (or not) is kept until the water, the harbour or their capital changes.
##
## Following a whole known way tile by tile again takes some 30 ms too. The sim does that when it must (a command, the
## daily check) and remembers it; the screen reads what the sim remembers and else follows the way itself, a piece a
## frame (CheckJob, `check`). It never writes into the sim's memory.

const Defs = preload("res://sim/defs.gd")
const Trade = preload("res://sim/trade.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const STEP_US := 3000             # a step stops at the first piece of work past this (under 4 ms a frame)
const CHECK_US := 2000            # the same for following a known way: its last piece goes past this
const FINDING := 0
const OK := 1
const BAD := 2
const OFF := 3                   # lane left-ui: the player stopped this search (`stop`); `resume` lets it start again
const TRIES := 4                 # shores tried when the way from the nearest one is too narrow or on other water
const UNKNOWN := -2              # `check` / `mode_now`: a way is being followed, ask again later
const PIECE := 24                # tiles followed in one go, about: a longer piece alone took 2.9 ms on a slow machine
const KNOWN_MAX := 512           # answers remembered
const TRY_GAP := 12              # ... each at least this many tiles from the ones that failed

## The search for one civ and one harbour. pts: their shore first, my berth last ([] with `reason` set: none).
class SeaJob:
	extends RefCounted
	var pts: Array = []
	var reason := 0
	var tries := 0
	var _w
	var _cap: Vector2i
	var _berth: Vector2i
	var _body := -2              # the harbour's water (-2 = not looked up yet)
	var _r := 0                  # the ring being looked at, and how far round it
	var _i := 0
	var _best := Vector2i(-1, -1)
	var _bd := 1 << 30
	var _failed: Array = []
	var _look_t := Vector2i(-1, -1)   # a shore tile found, its water not known yet, and its distance
	var _look_d := 0
	var _fl = null               # the running walk through one water (WaterRoute.Flood)
	var _plan = null
	var _old = null              # a plan that is over, being thrown away a little at a time
	var _end := false            # the answer is known: only _old is left to clear
	var _far := false            # a way was found but it is too long for a ship: the words shown if no shore works
	var _range := int(DT.vdef(DT.V_SHIP).get("range", 0))   # (tests set a shorter one)

	func _init(world, capital: Vector2i, berth: Vector2i) -> void:
		_w = world
		_cap = capital
		_berth = berth

	## Works for about `budget` microseconds. True = done.
	func step(budget: int) -> bool:
		var end := Time.get_ticks_usec() + budget
		if _body == -2 and not _end:
			_body = _body_of(_berth, end)
			if _body == -2:
				return false
			if _body == -1:
				reason = Lines.R_NO_WATER
				return true
		while Time.get_ticks_usec() < end:
			if _old != null:
				if not bool(_old.scrap(end - Time.get_ticks_usec())):
					return false
				_old = null
			elif _end:
				return true
			elif _plan != null:
				if not bool(_plan.step(maxi(200, end - Time.get_ticks_usec()))):
					return false
				reason = int(_plan.reason)
				_old = _plan
				_plan = null
				if reason == Lines.R_OK and (_old.result as Array).size() >= 2:
					pts = (_old.result as Array).duplicate()
					_end = true
					continue
				if reason == Lines.R_OK:
					reason = Lines.R_NO_WATER
				_failed.append(_best)
				_far = _far or reason == Lines.R_FAR
				if _far:
					reason = Lines.R_FAR
				if tries >= TRIES:               # too long from here can be short enough from the next shore
					_end = true
					continue
				_r = 0
				_i = 0
				_best = Vector2i(-1, -1)
				_bd = 1 << 30
			elif _look_t.x >= 0:
				var id := _body_of(_look_t, end)
				if id == -2:
					return false
				if id == _body:
					_bd = _look_d
					_best = _look_t
				_look_t = Vector2i(-1, -1)
			elif _r > Trade.COAST_R or _bd <= _r:
				if _bd == 1 << 30:
					if tries == 0:
						reason = Trade.R_NOT_COASTAL
					return true
				tries += 1
				var vd := DT.vdef(DT.V_SHIP)
				_plan = WaterRoute.new(_w, _best, _berth, bool(vd.get("deep", false)), _range)
			else:
				_look()
		return false

	## No answer is wanted any more: what is left to do is to clear up, a little at a time as always.
	func stop() -> void:
		_end = true
		_fl = null
		if _plan != null:
			_old = _plan
			_plan = null

	## One tile of ring _r round the capital.
	func _look() -> void:
		var side := 2 * _r
		var t := _cap
		if _r > 0:
			var k := _i % side
			match _i / side:
				0: t = _cap + Vector2i(-_r + k, -_r)
				1: t = _cap + Vector2i(_r, -_r + k)
				2: t = _cap + Vector2i(_r - k, _r)
				_: t = _cap + Vector2i(-_r, _r - k)
		_i += 1
		if _i >= maxi(1, 4 * side):
			_i = 0
			_r += 1
		if t.y < 1 or t.y >= Defs.WORLD_H - 1:
			return
		t.x = posmod(t.x, Defs.WORLD_W)
		var d: int = Trade.road_tiles(_cap, t)
		if d > Trade.COAST_R or d >= _bd or not _wide(t):
			return
		for f: Vector2i in _failed:
			if Trade.road_tiles(f, t) < TRY_GAP:
				return
		_look_t = t
		_look_d = d

	## WaterRoute.component_of a little at a time (a sea nobody looked at yet takes most of a second): the same id, or
	## -2 = not known yet, ask again next step.
	func _body_of(t: Vector2i, end: int) -> int:
		var c = WaterRoute._cache_of(_w)
		if _fl == null:
			var x := Defs.wrap_x(t.x)
			var bk: int = (t.y >> 3) * WaterRoute.BW + (x >> 3)
			var l: int = c.block(_w, bk)[1][(t.y & 7) * WaterRoute.B + (x & 7)]
			if l == 0:
				return -1
			var r: int = c.lookup(_w, bk * 64 + l)
			if r != -1:
				return r
			_fl = WaterRoute.Flood.new(c, _w, bk * 64 + l)
		while true:
			for nb: int in _fl.next_blocks():
				if not c.fresh(_w, nb):
					c.block(_w, nb)
					if Time.get_ticks_usec() >= end:
						return -2
			_fl.dl = end
			if bool(_fl.unit()):
				break
			if Time.get_ticks_usec() >= end:
				return -2
		var id: int = _fl.id
		_fl = null
		return id

	func _wet(x: int, y: int) -> bool:
		return int(_w.terrain_peek(x, y)) == Defs.Terrain.WATER

	## A ship lies in water two tiles wide.
	func _wide(t: Vector2i) -> bool:
		if not _wet(t.x, t.y):
			return false
		for q: Vector2i in [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			if _wet(t.x + q.x, t.y) and _wet(t.x, t.y + q.y) and _wet(t.x + q.x, t.y + q.y):
				return true
		return false

## WaterRoute.validate for a vessel kind, a piece at a time: the same answer. rc once `step` said true.
class CheckJob:
	extends RefCounted
	var pts: Array
	var rc := 0
	var _w
	var _deep: bool
	var _p: Array = []           # the same way with its long legs cut where the walk along them passes
	var _i := 0
	var _tight := 0              # a tile too shallow or narrow was met; land further on still goes before it
	var _over := false

	func _init(world, route: Array, vkind: int = DT.V_SHIP) -> void:
		var vd := DT.vdef(vkind)
		pts = route.duplicate()
		_w = world
		_deep = bool(vd.get("deep", false))
		rc = WaterRoute.validate(world, pts, _deep, 0)       # nothing is that short: only the points are looked at
		if rc == Lines.R_FAR and WaterRoute.length_of(world, pts) <= int(vd.get("range", 0)):
			rc = 0
		_over = rc != 0
		if not _over:
			_cut()

	## A leg's walk repeats itself gcd(dx, dy) times, so it can be cut there and stays the same walk.
	func _cut() -> void:
		_p = [pts[0]]
		for i in range(1, pts.size()):
			var a: Vector2i = pts[i - 1]
			var d := Vector2i(Defs.wrap_dx(pts[i].x, a.x), pts[i].y - a.y)
			var n := absi(d.x) + absi(d.y)
			if n > PIECE:
				var g := absi(d.x)
				var h := absi(d.y)
				while h != 0:
					var x := g % h
					g = h
					h = x
				var u := d / g
				var per := maxi(1, PIECE / (n / g))
				for k in range(per, g, per):
					_p.append(Vector2i(Defs.wrap_x(a.x + u.x * k), a.y + u.y * k))
			_p.append(pts[i])

	func step(budget: int) -> bool:
		var end := Time.get_ticks_usec() + budget
		while not _over:
			var j := _i
			var n := 0
			while j < _p.size() - 1 and n < PIECE:
				n += absi(Defs.wrap_dx(_p[j + 1].x, _p[j].x)) + absi(_p[j + 1].y - _p[j].y)
				j += 1
			var c: int = WaterRoute.validate(_w, _p.slice(_i, j + 1), _deep, 1 << 30)
			_i = j
			if c == Lines.R_BLOCKED:
				rc = c
				_over = true
			else:
				_tight = c if c != 0 else _tight
				if _i == _p.size() - 1:
					rc = _tight
					_over = true
			if Time.get_ticks_usec() >= end:
				break
		return _over

var job_fn := Callable()         # tests: (world, capital, berth) -> a job like SeaJob
var searches := 0                # tests: searches started
var worst_us := 0                # tests: the longest single step
var _done := {}                  # key -> {pts, rc, map}
var _run = null
var _run_key := ""
var _run_map: Array = []
var _run_for: Array = []         # [civ id, port id] it was asked for ([] = stopped), and since when (msec)
var _run_t0 := 0
var _off := {}                   # [civ id, port id] of the searches the player stopped
var checked := false             # a followed way is over since the screen last looked
var _known := {}                 # a ship way's points -> its check, for the water of _known_ver
var _known_ver: Array = []
var _check = null                # the running CheckJob

func clear() -> void:
	_done = {}
	_run = null
	_run_key = ""
	_run_for = []
	_off = {}
	_known = {}
	_check = null

func busy() -> bool:
	return _run != null

## Seconds the search for civ cid's ships to my port has been going on, or -1 = another one is on now, it waits its turn.
func secs(cid: int, port_id: int) -> int:
	return (Time.get_ticks_msec() - _run_t0) / 1000 if _run != null and _run_for == [cid, port_id] else -1

## The player does not want to wait for this way: `way` says OFF until `resume` (or until the screen is made anew).
func stop(cid: int, port_id: int) -> void:
	_off[[cid, port_id]] = true
	if _run == null or _run_for != [cid, port_id]:
		return
	_run_key = ""
	_run_for = []
	if _run.has_method("stop"):
		_run.stop()
	else:
		_run = null

func resume(cid: int, port_id: int) -> void:
	_off.erase([cid, port_id])

## My ports a trader's ship (plane) can use, nearest to my colony first.
static func ports(sim, tr, mode: int) -> Array:
	var tp = sim.get("transport")
	if tp == null or mode == DT.M_FOOT:
		return []
	var home: Vector2i = tr._col(sim).home
	var kinds := DT.mode_ports(mode)
	var out: Array = []
	for p in tp.ports_of(int(tr.pid)):
		if kinds.has(int(p.kind)):
			out.append([Trade.road_tiles(p.land, home), int(p.id)])
	out.sort()                   # the distance, then the id
	return out

## Trade.route_check without ever following a whole way in one go: UNKNOWN while that is being done (`step`).
func check(sim, tr, cid: int, r: Dictionary) -> int:
	if int(r.mode) != DT.M_SHIP or sim.transport == null or sim.transport.water != WaterRoute:
		return tr.route_check(sim, cid, r)
	var rc: int = tr.route_check(sim, cid, {"mode": r.mode, "port": r.port, "pts": []})
	if rc != Lines.R_TAMPERED:                             # TAMPERED: all is well but the route itself, left out here
		return rc
	var pts: Array = r.pts
	if pts.size() < 2 or pts[pts.size() - 1] != sim.transport.port(int(r.port)).berth:
		return rc
	if Trade.road_tiles(tr._capital(sim, cid), pts[0]) > Trade.COAST_R:
		return Trade.R_NOT_COASTAL
	var ver := _ver_of(sim.world)
	if tr._water_seen == ver and tr._water_ok.has(pts):    # the sim followed it on this very water
		return int(tr._water_ok[pts])
	if ver != _known_ver or _known.size() >= KNOWN_MAX:
		_known_ver = ver
		_known = {}
		_check = null
	if _known.has(pts):
		return int(_known[pts])
	if _check == null:
		_check = CheckJob.new(sim.world, pts)
	return UNKNOWN

static func _ver_of(world) -> Array:                      # the one Trade._check_water remembers by
	return [world.get_instance_id(), int(world.water_ver), int(world.load_ver)]

## Trade.mode_for from `check`, or UNKNOWN.
func mode_now(sim, tr, cid: int) -> int:
	var r: Dictionary = tr.routes.get(cid, {})
	if r.is_empty() or int(r.mode) != DT.M_SHIP:
		return tr.mode_for(sim, cid)
	var by_land: bool = tr.land_ok(cid)
	var rc := check(sim, tr, cid, r)
	if rc == UNKNOWN:
		return UNKNOWN
	if rc != 0:
		return DT.M_FOOT if by_land else -1
	if bool(r.force) or not by_land:
		return DT.M_SHIP
	return DT.M_SHIP if tr.route_eta(sim, cid, r) * 100 < tr.eta_of(sim, cid, DT.M_FOOT) * Trade.SEA_PICK_PCT else DT.M_FOOT

## How civ cid's traders can come by `mode` (ship or plane) to my port `port_id`:
## {st: FINDING / OK / BAD / OFF, rec (a routes[] record), rc (Trade.route_reason_text)}; again: the last answer, asked anew;
## check: FINDING because a way that is known already is being followed again.
func way(sim, tr, cid: int, mode: int, port_id: int) -> Dictionary:
	var rec := {"mode": mode, "port": port_id, "pts": [], "force": true, "bad": 0}
	if mode == DT.M_PLANE:
		rec.pts = tr._air_pts(sim, cid, port_id)
	var rc: int = tr.route_check(sim, cid, rec)
	if mode == DT.M_PLANE or rc != Lines.R_TAMPERED:      # TAMPERED: all is well but the route itself, still empty
		return {"st": OK if rc == 0 else BAD, "rec": rec, "rc": rc}
	var cur: Dictionary = tr.routes.get(cid, {})
	if not cur.is_empty() and int(cur.mode) == mode and int(cur.port) == port_id:
		rc = check(sim, tr, cid, cur)
		if rc == UNKNOWN:
			return {"st": FINDING, "rec": rec, "rc": 0, "check": true}
		if rc == 0:
			rec.pts = (cur.pts as Array).duplicate()
			return {"st": OK, "rec": rec, "rc": 0}
	var a: Vector2i = tr._capital(sim, cid)
	var b: Vector2i = sim.transport.port(port_id).berth
	var key := "%s|%s" % [a, b]
	var map := [int(sim.world.water_ver), int(sim.world.pass_ver), int(sim.world.load_ver)]
	var got: Dictionary = _done.get(key, {})
	if not got.is_empty():
		rec.pts = (got.pts as Array).duplicate()
		rc = int(got.rc)
		if rc == 0 and got.map != map:                     # the planner found it on this very water: nothing to follow again
			rc = check(sim, tr, cid, rec)
			if rc == UNKNOWN:
				return {"st": FINDING, "rec": rec, "rc": 0, "check": true}
		if rc == 0 or got.map == map:                      # a way that still passes stays good after a change elsewhere
			return {"st": OK if rc == 0 else BAD, "rec": rec, "rc": rc}
	if _off.has([cid, port_id]):
		return {"st": OFF, "rec": rec, "rc": 0}
	if _run == null:
		_run_for = [cid, port_id]
		_run_t0 = Time.get_ticks_msec()
		_run = job_fn.call(sim.world, a, b) if job_fn.is_valid() else SeaJob.new(sim.world, a, b)
		_run_key = key
		_run_map = map
		searches += 1
	if not got.is_empty():
		return {"st": BAD, "rec": rec, "rc": rc, "again": true}   # the last answer stands while the new search runs
	return {"st": FINDING, "rec": rec, "rc": 0}

## One step of the search, or of the way being followed (that goes first). True = it finished in this call.
func step(budget: int = STEP_US) -> bool:
	if _run == null and _check == null:
		return false
	var t0 := Time.get_ticks_usec()
	if _check != null:
		var done := true
		if _ver_of(_check._w) != _known_ver:                # the water changed under it: whoever asks again starts anew
			_check = null
		elif _check.step(mini(budget, CHECK_US)):
			_known[_check.pts] = _check.rc
			_check = null
		else:
			done = false
		worst_us = maxi(worst_us, Time.get_ticks_usec() - t0)
		checked = checked or done
		return done
	var fin: bool = _run.step(budget)
	worst_us = maxi(worst_us, Time.get_ticks_usec() - t0)
	if fin:
		if _run_key != "":                                  # else it was stopped: no answer
			_done[_run_key] = {"pts": _run.pts, "rc": _run.reason, "map": _run_map}
		_run = null
		_run_for = []
		_run_key = ""
	return fin
