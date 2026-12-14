extends SceneTree
## Trade caravans and letter couriers by water and air (lane v023-views2): screenshots + bench in the real game
## (--no-title --mp-players=2, I am player 0). Everything shown comes from real sim calls on the real generated world:
## ports by transport.add_port on real shore / river / dry tiles, sea routes planned by WaterRoute.plan over real water,
## trade routes by Trade.cmd_route (the sim's own route_check), caravans by trade.plan + _dispatch (as
## tests/test_trade_sea.gd), letters by the letter command with "mode" / "pts" (as tests/test_letters_transport.gd).
## The sim is paused; time moves by stepping trade / letters to the scene's tick (their own step functions).
## Shots (--out=DIR), each scene at zoom 2x (full + crop round the vessel) and 0.5x (full):
##   cv_ship_in/out     a sea caravan's ship sailing out of my harbour (leg sailb)
##   cv_plane_in/out    a cargo-plane caravan in the air on its way to my airport (leg sail)
##   c_ship_in/out      a letter by ship, out of my harbour     (+ hover_c_ship: the card says "Ship from ..."; the
##                      plate "Ship · <colony>"; likewise hover_c_barge / hover_c_plane)
##   c_barge_in/out     a letter by barge on a river
##   c_plane_in/out     a letter by plane, climbing out of my airport (+ hover_c_plane)
##   contact_sheet.png  every scene: zoom-in crop | zoom-out full, one row per scene
## Prints "V2 SITE ..", "V2 SCENE <name> ride=<0|1> walkers=<n> kind=<k> alt=<a> face=<f> rot=<r>", "V2 SHOT <path>",
## "V2 HOVER <name> <text>", "V2 FAIL ..." and "V2 done: fails N".
## --v2bench: no shots; the ship caravan (sailb) and three letters (ship, barge, plane) round my harbour, frames with
## them drawn vs none (caravans swapped out of trade, letters_override empty), A B A B A B, the tick scrubbed over a
## SCRUB-tick window every frame. Prints "V2 PERF n=<0|1> .." per window and "V2 PERF loss_pct=..". Runs on an old
## tree too (no new layer API used in bench mode): tools/qa/cloud_transport_views2.sh runs it on base and head.
## Usage: <godot> --path . --resolution 1280x720 -s tools/qa/transport_views2_shots.gd -- --no-title --mp-players=2 --seed=11 --out=DIR [--v2bench]

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Trade = preload("res://sim/trade.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const Transport = preload("res://sim/transport/transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const MeView = preload("res://game/me_view.gd")
const CourierLayer = preload("res://game/courier_layer.gd")
const T = Defs.Terrain
const R = Defs.Res

const FAR_CURSOR := Vector2(-4000, -4000)
const SEARCH := 220
const COAST_SEARCH := 36
const PERF_WARM := 60
const PERF_N := 240
const PERF_WINDOWS := 6
const SCRUB := 90
const SCENES := ["cv_plane", "cv_ship", "c_ship", "c_barge", "c_plane"]   # the plane first: the ship's sailb comes later (run 1: the plane was home by then)

var main
var out := "shots"
var bench := false
var _t := 0.0
var _step := 0
var _fails := 0
var _prev_us := 0
var _home := Vector2i.ZERO
var _sea := Vector2i(-1, -1)
var _river := Vector2i(-1, -1)
var _rdir := Vector2i(1, 0)
var _rlen := 0
var _ports := {}                  # name -> port id
var _berth := Vector2i(-1, -1)    # my harbour's berth (water) and land tile
var _land := Vector2i(-1, -1)
var _sam_berth := Vector2i(-1, -1)
var _cv := {}                     # "ship" / "plane" -> caravan dict (the sim's)
var _wire := {}                   # letter mode -> pts wire [[x, y], ...] (water modes)
var _c := {}                      # scene name -> courier dict (the sim's)
var _sc := 0
var _sub := 0
var _pos := Vector2.ZERO          # the scene's vessel tile position
var _done_shots: Array = []
# bench
var _pf := 0
var _pf_k := 0
var _t0 := 0
var _keep: Array = []
var _empty_letters
var _wall := PackedInt32Array()
var _lay := PackedInt32Array()
var _meds := {0: [], 1: []}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--v2bench":   # not --bench: game/bench.gd owns that flag (it runs its own bench and quits)
			bench = true
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _finalize() -> void:
	CourierLayer.letters_override = null

func _process(d: float) -> bool:
	_t += d
	var now := Time.get_ticks_usec()
	var frame_us := now - _prev_us if _prev_us > 0 else 0
	_prev_us = now
	var s = main.sim if main != null else null
	if _step == 0:
		if _t > 3.0:
			root.gui_disable_input = true
			main.mouse_override = FAR_CURSOR
			main.set_hand("")
			if s.players.size() > 1:
				s.players[0].name = "Sam"
				s.players[1].name = "Jake"
			s.paused = true
			_home = Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
			_setup(s)
			_step = 2 if bench else 1
			_t = 0.0
		return false
	if _step == 1:
		return _scene_step(s)
	if _step == 2:
		_bench_setup(s)
		_step = 3
		_t = 0.0
		return false
	if _step == 3:
		if _t > 2.5:
			_step = 4
		return false
	return _perf(s, frame_us)

# --- world sites ---------------------------------------------------------------------------------------

func _water(s, x: int, y: int) -> bool:
	return y > 0 and y < Defs.WORLD_H - 1 and int(s.world.terrain_peek(posmod(x, Defs.WORLD_W), y)) == T.WATER

func _wrapv(v: Vector2i) -> Vector2i:
	return Vector2i(posmod(v.x, Defs.WORLD_W), v.y)

## Open water (12 tiles every way) round `c` within `rad`, spiral on a 2-tile grid, else (-1, -1).
func _open_sea(s, c: Vector2i, rad: int, o := 12) -> Vector2i:
	for r in range(0, rad, 2):
		for oy in range(-r, r + 1, 2):
			for ox in range(-r, r + 1, 2):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := c + Vector2i(ox, oy)
				if not _water(s, p.x, p.y):
					continue
				var open := true
				for k: Vector2i in [Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 12), Vector2i(0, -12), Vector2i(8, 8),
						Vector2i(-8, 8), Vector2i(8, -8), Vector2i(-8, -8), Vector2i(6, 0), Vector2i(-6, 0)]:
					if not _water(s, p.x + k.x * o / 12, p.y + k.y * o / 12):
						open = false
						break
				if open:
					return _wrapv(p)
	return Vector2i(-1, -1)

## The nearest river (a straight water run >= 10 tiles, at most 6 wide) to home (tools/vessel_shots.gd).
func _find_river(s) -> void:
	for r in range(0, SEARCH, 2):
		for oy in range(-r, r + 1, 2):
			for ox in range(-r, r + 1, 2):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := _home + Vector2i(ox, oy)
				if not _water(s, p.x, p.y):
					continue
				for d: Vector2i in [Vector2i(1, 0), Vector2i(0, 1)]:
					var run := 0
					while run < 24 and _water(s, p.x + d.x * run, p.y + d.y * run):
						run += 1
					var q := Vector2i(d.y, d.x)
					var wide := 1
					while wide < 8 and _water(s, p.x + q.x * wide, p.y + q.y * wide):
						wide += 1
					var back := 1
					while back < 8 and _water(s, p.x - q.x * back, p.y - q.y * back):
						back += 1
					if run >= 10 and wide + back - 1 <= 6:
						_river = _wrapv(p)
						_rdir = d
						_rlen = run
						return

## Walk from open water `sea` toward `to` until the shore: [last water tile (berth), first dry tile (land)].
func _shore(s, sea: Vector2i, to: Vector2i) -> Array:
	var a := Vector2(sea)
	var dx := float(Defs.wrap_dx(to.x, sea.x))
	var b := a + Vector2(dx, float(to.y - sea.y))
	var n := maxi(1, int(a.distance_to(b)))
	var last := sea
	for i in n + 1:
		var p := Vector2i((a + (b - a) * (float(i) / float(n))).round())
		if not _water(s, p.x, p.y):
			return [_wrapv(last), _wrapv(p)]
		last = p
	return [_wrapv(last), _wrapv(last)]

## The nearest dry, passable tile to `t` (spiral, radius 12), else `t`.
func _dry(s, t: Vector2i) -> Vector2i:
	for r in range(0, 13):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := t + Vector2i(ox, oy)
				if p.y > 0 and p.y < Defs.WORLD_H - 1 and not _water(s, p.x, p.y) and s.world.passable(posmod(p.x, Defs.WORLD_W), p.y):
					return _wrapv(p)
	return _wrapv(t)

var last_plan_reason := 0

func _plan(s, a: Vector2i, b: Vector2i, deep: bool, max_len: int) -> Array:
	var p = WaterRoute.plan(s.world, a, b, deep, max_len)
	last_plan_reason = int(p.reason)
	return p.result if int(p.reason) == WaterRoute.R_NONE and not (p.result as Array).is_empty() else []

## Up to n open-sea tiles round c within rad, at least gap tiles apart (spiral order: nearest first).
func _open_seas(s, c: Vector2i, rad: int, n: int, gap: int) -> Array:
	var out_: Array = []
	for r in range(0, rad, 4):
		for oy in range(-r, r + 1, 4):
			for ox in range(-r, r + 1, 4):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := c + Vector2i(ox, oy)
				if not _water(s, p.x, p.y):
					continue
				var far := true
				for q: Vector2i in out_:
					if absi(Defs.wrap_dx(q.x, p.x)) + absi(q.y - p.y) < gap:
						far = false
						break
				if not far or _open_sea(s, p, 2) != _wrapv(p):
					continue
				out_.append(_wrapv(p))
				if out_.size() >= n:
					return out_
	return out_

## The sea by home that a civ's ship can reach: for the nearest seas, the nearest coastal civs, a real water route.
## Sets _sea (else the nearest open sea) and _ship_civ.
var _ship_civ := -1

func _pick_sea(s) -> void:
	var tr = s.trade
	var seas := _open_seas(s, _home, SEARCH * 2, 5, 60)
	print("V2 SITE seas near home %s" % [seas])
	_sea = seas[0] if not seas.is_empty() else Vector2i(-1, -1)
	var ids: Array = []
	for cid in s.civs.civ_ids():
		if int(tr.dist_of(cid)) >= 0 and bool(s.civs.civ(cid).get("alive", false)):
			ids.append(cid)
	ids.sort_custom(func(a, b): return int(tr.dist_of(a)) < int(tr.dist_of(b)))
	var shores: Array = []
	for cid in ids.slice(0, 12):
		var cap: Vector2i = tr._capital(s, cid)
		for o in [4, 0]:
			var sh := _open_sea(s, cap, COAST_SEARCH, o)
			if sh.x >= 0:
				shores.append([cid, sh])
				break
	for sea: Vector2i in seas:
		for cs: Array in shores:
			var pts := _plan(s, cs[1], sea, true, int(DT.vdef(DT.V_SHIP).range))
			print("V2 SITE sea %s <- civ %d shore %s: reason %d, %d pts" % [sea, cs[0], cs[1], last_plan_reason, pts.size()])
			if pts.size() >= 2:
				_sea = sea
				_ship_civ = int(cs[0])
				return

static func _to_wire(pts: Array) -> Array:
	var out_: Array = []
	for p in pts:
		out_.append([int(p.x), int(p.y)])
	return out_

# --- setup (real sim calls) ----------------------------------------------------------------------------

func _setup(s) -> void:
	if s.transport == null:
		s.transport = Transport.new()
	var tp = s.transport
	if s.letters == null:
		s.letters = Letters.new()
	_pick_sea(s)
	_find_river(s)
	print("V2 SITE home %s sea %s river %s dir %s run %d" % [_home, _sea, _river, _rdir, _rlen])
	var sam: Vector2i = s.players[1].colony.home if s.players.size() > 1 else _home + Vector2i(200, 0)
	# river docks first: a barge letter leaves from the first dock-or-harbour of each side, so the docks get the lower ids.
	# Mine at one end, Sam's at the other (the sim checks Sam has a dock; the river is by my home)
	if _river.x >= 0:
		var r1 := _wrapv(_river + _rdir * clampi(_rlen - 1, 1, 20))
		_ports.dock = tp.add_port(s, 0, DT.P_DOCK, 0, _river, _dry(s, _river))
		_ports.sam_dock = tp.add_port(s, 1, DT.P_DOCK, 0, r1, _dry(s, r1))
		var pts := _plan(s, _river, r1, false, int(DT.vdef(DT.V_BARGE).range))
		_wire[DT.M_BARGE] = _to_wire(pts if pts.size() >= 2 else [_river, r1])
		print("V2 SITE river docks %s -> %s (%d pts, plan reason %d)" % [_river, r1, (_wire[DT.M_BARGE] as Array).size(), last_plan_reason])
	else:
		_fail("no river within %d tiles of home" % SEARCH)
	# my harbour on the real shore between the open sea and home; my airport on dry land by home
	if _sea.x >= 0:
		var sh := _shore(s, _sea, _home)
		_berth = sh[0]
		_land = _dry(s, sh[1])
		_ports.harbour = tp.add_port(s, 0, DT.P_HARBOUR, 0, _berth, _land)
	else:
		_fail("no open sea within %d tiles of home" % SEARCH)
	var ap := _dry(s, _home + Vector2i(5, 3))
	_ports.air = tp.add_port(s, 0, DT.P_AIRPORT, 0, ap, ap)
	# Sam's harbour: open sea by Sam's home with a real water route from mine; else further along my sea
	if _berth.x >= 0:
		var cands: Array = []
		var ss := _open_sea(s, sam, 120)
		if ss.x >= 0:
			cands.append(_shore(s, ss, sam))
		for off: Vector2i in [Vector2i(40, 0), Vector2i(-40, 0), Vector2i(0, 40), Vector2i(0, -40), Vector2i(28, 28), Vector2i(-28, 28)]:
			var q := _wrapv(_sea + off)
			if _water(s, q.x, q.y):
				cands.append([q, _dry(s, q)])
		for cd: Array in cands:
			var pts := _plan(s, _berth, cd[0], true, int(DT.vdef(DT.V_SHIP).range))
			if pts.size() >= 2:
				_sam_berth = cd[0]
				_ports.sam_harbour = tp.add_port(s, 1, DT.P_HARBOUR, 0, cd[0], cd[1])
				_wire[DT.M_SHIP] = _to_wire(pts)
				print("V2 SITE sam harbour %s (%s) route %d pts" % [cd[0], "by Sam's home" if cd == cands[0] and ss.x >= 0 else "fallback along my sea", pts.size()])
				break
		if _sam_berth.x < 0:
			_fail("no water route from my harbour to a harbour for Sam")
	var sap := _dry(s, sam)
	_ports.sam_air = tp.add_port(s, 1, DT.P_AIRPORT, 0, sap, sap)
	_caravans(s)

## Two caravans to me: a ship from the nearest coastal civ with a real water route to my harbour, a cargo plane
## from another civ in flying range. Real route commands; plan + dispatch as tests/test_trade_sea.gd.
func _caravans(s) -> void:
	var tr = MeView.trade(s, 0)
	if tr != s.trade:
		_fail("player 0's trade is not sim.trade")
	var ids: Array = []
	for cid in s.civs.civ_ids():
		if int(tr.dist_of(cid)) >= 0 and bool(s.civs.civ(cid).get("alive", false)):
			ids.append(cid)
	ids.sort_custom(func(a, b): return int(tr.dist_of(a)) < int(tr.dist_of(b)))
	if _ship_civ >= 0:                # the civ _pick_sea found a route for goes first
		ids.erase(_ship_civ)
		ids.push_front(_ship_civ)
	var ship_cid := -1
	if _berth.x >= 0:
		for cid in ids.slice(0, 16):
			var cap: Vector2i = tr._capital(s, cid)
			var pts: Array = []
			var shore := Vector2i(-1, -1)
			for o in [4, 2, 0]:
				shore = _open_sea(s, cap, COAST_SEARCH, o)
				if shore.x < 0:
					continue
				pts = _plan(s, shore, _berth, true, int(DT.vdef(DT.V_SHIP).range))
				if pts.size() >= 2:
					break
			print("V2 SITE civ %d dist %d capital %s shore %s sea route %d pts (reason %d)" % [cid, int(tr.dist_of(cid)), cap, shore, pts.size(), last_plan_reason])
			if pts.size() < 2:
				continue
			tr.meet(s, cid, "explored")
			s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, int(_ports.harbour), pts, true))
			s.apply_due()
			print("V2 SITE ship route civ %d from %s: reason %d, %d pts" % [cid, shore, int(tr.last_reason), pts.size()])
			if int(tr.last_reason) == 0:
				ship_cid = cid
				break
	if ship_cid < 0:                  # no civ shares my home sea: a second harbour of mine on a coastal civ's own sea
		ship_cid = _far_harbour(s, tr, ids)
	if ship_cid < 0:
		_fail("no coastal civ with a sea route to a harbour of mine")
	else:
		_cv.ship = _dispatch(s, tr, ship_cid, DT.M_SHIP)
	for cid in ids:
		if cid == ship_cid:
			continue
		if AirRoute.check(tr._capital(s, cid), s.transport.port(int(_ports.air)).berth, DT.V_CARGO_PLANE) != 0:
			continue
		tr.meet(s, cid, "explored")
		s.enqueue(Trade.cmd_route(cid, DT.M_PLANE, int(_ports.air), [], true))
		s.apply_due()
		print("V2 SITE air route civ %d: reason %d" % [cid, int(tr.last_reason)])
		if int(tr.last_reason) == 0:
			_cv.plane = _dispatch(s, tr, cid, DT.M_PLANE)
			break
	if not _cv.has("plane") or _cv.plane.is_empty():
		_fail("no civ in flying range for a plane caravan")

## A harbour of mine out on a coastal civ's sea (ports may stand anywhere; route_check wants a shore within COAST_R of
## their capital and a real water route to my berth). The berth is picked from a flood fill over the water from the
## civ's shore, so it is in the same water body by construction (run 5: every _open_seas pick round civ 0's shore was
## another body, reason 1): coastal water (land within 3 tiles, so the hero has a dry spot by the ship), 30..90 flood
## steps out. Returns the civ id, or -1.
func _far_harbour(s, tr, ids: Array) -> int:
	var rng := int(DT.vdef(DT.V_SHIP).range)
	for cid in ids.slice(0, 16):
		var cap: Vector2i = tr._capital(s, cid)
		for o in [4, 2, 0]:
			var shore := _open_sea(s, cap, COAST_SEARCH, o)
			if shore.x < 0:
				continue
			var cands := _flood_berths(s, shore, 30, 90, 12)
			print("V2 SITE far harbour civ %d shore %s (open %d): %d coastal berths in its water" % [cid, shore, o, cands.size()])
			var tries := 0
			for far: Vector2i in cands:
				var pts := _plan(s, shore, far, true, rng)
				print("V2 SITE far harbour civ %d shore %s -> %s: reason %d, %d pts" % [cid, shore, far, last_plan_reason, pts.size()])
				tries += 1
				if pts.size() < 2:
					if tries >= 6:
						break
					continue
				_ports.far_harbour = s.transport.add_port(s, 0, DT.P_HARBOUR, 0, far, _dry(s, far))
				tr.meet(s, cid, "explored")
				s.enqueue(Trade.cmd_route(cid, DT.M_SHIP, int(_ports.far_harbour), pts, true))
				s.apply_due()
				print("V2 SITE ship route civ %d to my far harbour %s: reason %d" % [cid, far, int(tr.last_reason)])
				if int(tr.last_reason) == 0:
					_far_berth = far
					return cid
				break
			if tries > 0:
				break
	return -1

var _far_berth := Vector2i(-1, -1)

## Coastal water tiles reached by a 4-way flood over water from `from`, lo..hi steps out, at least 10 tiles apart,
## the farthest first (up to n). Coastal = a dry tile within 3 tiles; open = water 2 tiles every way (a ship's draught).
func _flood_berths(s, from: Vector2i, lo: int, hi: int, n: int) -> Array:
	var seen := {from: 0}
	var q: Array = [from]
	var head := 0
	var ring: Array = []
	while head < q.size() and seen.size() < 60000:
		var c: Vector2i = q[head]
		head += 1
		var d: int = seen[c]
		if d >= lo:
			ring.append(c)
		if d >= hi:
			continue
		for k: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nb := _wrapv(c + k)
			if seen.has(nb) or not _water(s, nb.x, nb.y):
				continue
			seen[nb] = d + 1
			q.append(nb)
	ring.reverse()                     # BFS order reversed: the farthest first
	var out_: Array = []
	for c: Vector2i in ring:
		var coast := false
		for k: Vector2i in [Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
			if not _water(s, c.x + k.x, c.y + k.y):
				coast = true
				break
		if not coast:
			continue
		var open := true
		for k: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, -1)]:
			if not _water(s, c.x + k.x, c.y + k.y):
				open = false
				break
		if not open:
			continue
		var far := true
		for q2: Vector2i in out_:
			if absi(Defs.wrap_dx(q2.x, c.x)) + absi(q2.y - c.y) < 10:
				far = false
				break
		if far:
			out_.append(c)
			if out_.size() >= n:
				break
	return out_

func _dispatch(s, tr, cid: int, mode: int) -> Dictionary:
	var c = s.civs.life.civ[cid]     # stock both sides so a deal plans (as tests/test_trade_sea.gd _prime)
	var keep = s.colony.stock.duplicate()
	c.wealth = 1000000
	if mode == DT.M_PLANE:           # planes carry light goods only: the civ brings wool you lack, you give cloth
		c.food = 0
		c.goods = maxi(int(c.gneed), 1) * 15
		s.colony.stock[R.LOGS] = 20
		s.colony.stock[R.WOOL] = 0
		s.colony.stock[R.CLOTH] = 100
		if s.colony.cit != null:
			s.colony.cit.pub[R.CLOTH] = 100
	else:
		c.food = maxi(int(c.need), 1000) * 20
		c.goods = 0
		s.colony.stock[R.LOGS] = 150
		s.colony.stock[R.FOOD] = 20
		s.colony.stock[R.STONE] = 10
	var p: Dictionary = tr.plan(s, cid, s.tick)
	if not bool(p.get("ok", false)) or int(p.get("mode", -1)) != mode:
		_fail("civ %d: no %d deal planned (%s)" % [cid, mode, p])
		for i in keep.size():
			s.colony.stock[i] = keep[i]
		return {}
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	for i in keep.size():            # the starting stock back (the shots should not wear a storage-full banner)
		s.colony.stock[i] = mini(int(keep[i]), int(s.colony.stock[i])) if i == R.LOGS or i == R.BREAD else keep[i]
	var cv: Dictionary = tr.caravans[tr.caravans.size() - 1]
	print("V2 SITE caravan %d by %d from civ %d, leg %s, sea %d pts" % [int(cv.id), mode, cid, cv.leg, (cv.get("sea", []) as Array).size()])
	return cv

## Step trade (and letters) at their due ticks until caravan cv is on `leg`.
func _until_leg(s, cv: Dictionary, leg: String) -> bool:
	var tr = s.trade
	var guard := 0
	while String(cv.leg) != leg and guard < 200000 and tr.caravans.has(cv):
		var due: int = tr.next_due
		if s.letters != null and int(s.letters.next_due) > s.tick and int(s.letters.next_due) < due:
			due = int(s.letters.next_due)
		s.tick = maxi(s.tick, due)
		if s.tick >= int(tr.next_due):
			tr.step(s)
		if s.letters != null and s.tick >= int(s.letters.next_due):
			s.letters.step(s)
		guard += 1
	return String(cv.leg) == leg

func _letter(s, mode: int) -> Dictionary:
	var c := Commands.letter(s.tick, 1, "views2 by mode %d" % mode, "", 0, "")
	c["mode"] = mode
	c["pts"] = _wire.get(mode, [])
	c["by"] = 0
	var n0: int = s.letters.couriers.size()
	if s.transport != null:          # the transport's own check (stateless): why a letter would be refused
		var vr: Dictionary = s.transport.apply_ship_letter(s, 0, {"to": 1, "mode": mode, "n": 0, "pts": c.pts})
		print("V2 SITE letter by mode %d: transport reason %d, %d pts" % [mode, int(vr.get("reason", -1)), (c.pts as Array).size()])
	s.enqueue_net(c)
	s.apply_due()
	for cc in s.letters.couriers:
		if int(cc.get("mode", 0)) == mode and int(cc.pid) == 0 and int(cc.t0) == int(s.tick):
			return cc
	_fail("letter by mode %d not sent (couriers %d -> %d)" % [mode, n0, s.letters.couriers.size()])
	return {}

## Set the scene's sim moment; returns false when it cannot be made.
func _prep(s, nm: String) -> bool:
	var ticks: Array = []
	var air := false
	match nm:
		"cv_ship", "cv_plane":
			var cv: Dictionary = _cv.get(nm.substr(3), {})
			if cv.is_empty():
				return false
			var leg := "sailb" if nm == "cv_ship" else "sail"
			if not _until_leg(s, cv, leg):
				_fail("%s never reached %s (leg %s)" % [nm, leg, cv.leg])
				return false
			var t0 := int(cv.t0)
			var t1 := int(cv.t1)
			air = nm == "cv_plane"
			if air:
				ticks = [maxi(t0 + 1, t1 - 15 * 3), maxi(t0 + 1, t1 - 10 * 3), maxi(t0 + 1, t1 - 20 * 3)]
			else:                    # a few tiles out from either end (my berth / their shore), the nearest land in reach
				for k in [10, 8, 6, 5, 4, 3, 2]:
					ticks.append(mini(t0 + k * 9, (t0 + t1) / 2))
					ticks.append(maxi(t1 - k * 9, (t0 + t1) / 2))
			for i in ticks.size():
				ticks[i] = clampi(maxi(s.tick, int(ticks[i])), t0, t1 - 1)
		_:
			var mode: int = {"c_ship": DT.M_SHIP, "c_barge": DT.M_BARGE, "c_plane": DT.M_PLANE}[nm]
			if mode != DT.M_PLANE and not _wire.has(mode):
				return false
			var c := _letter(s, mode)
			if c.is_empty():
				return false
			_c[nm] = c
			air = mode == DT.M_PLANE
			var tiles: int = {DT.M_SHIP: 8, DT.M_BARGE: 6, DT.M_PLANE: 15}[mode]
			var cum: PackedInt32Array = s.letters.cum_of(c)
			var total := int(cum[cum.size() - 1]) if not cum.is_empty() else 0
			var tpt := int(DT.LETTER_TPT.get(mode, 6))
			for k in range(tiles, 1, -1):
				ticks.append(int(c.t0) + mini(k * tpt, maxi(1, total / 2)))
	# the first tick whose vessel has a dry spot for the hero in view but off the close-up crop (the camera follows
	# the hero; run 5's hero 5 tiles up = 320 screen px at zoom 2 put the barge on the screen's bottom edge and the
	# ship off screen)
	_spot = Vector2i(-1, -1)
	for tk in ticks:
		s.tick = int(tk)
		_pos = _pos_now(s, nm)
		_spot = _hero_spot(s, _aim_tile(air))
		if _spot.x >= 0:
			break
	if _spot.x < 0:
		_fail("%s: no dry spot for the hero near the vessel at ticks %s (pos %s)" % [nm, ticks, _pos])
		_spot = _dry(s, Vector2i(_pos.round()) + Vector2i(0, -3))
	print("V2 AIM %s tick %d vessel tile %s hero tile %s" % [nm, int(s.tick), _pos, _spot])
	return true

var _spot := Vector2i(-1, -1)      # the scene's hero tile

func _pos_now(s, nm: String, tf := -1.0) -> Vector2:
	if tf < 0.0:
		tf = float(s.tick)
	if nm.begins_with("cv_"):
		return s.trade.pos_of(_cv[nm.substr(3)], tf)[0]
	return s.letters.courier_pos(_c[nm], tf)[0]

## The vessel's drawn middle in tiles: a boat's hull rises ~0.5 tile over its waterline anchor, a flying plane
## sits Rides.ALT_MAX px over its ground point.
func _aim_tile(air: bool) -> Vector2:
	return _pos + Vector2(0.0, -40.0 / Defs.TILE_PX if air else -0.5)

## A dry, passable tile for the hero (= the camera centre) near `aim`: in view at zoom 2 (64 screen px a tile) with
## the aim inside a centred 320x200 crop (|dx| <= 7, |dy| <= 3), but the hero and its name off that crop
## (4+ tiles to the side, or 3 tiles above / below). Nearest first; (-1, -1) when none.
func _hero_spot(s, aim: Vector2) -> Vector2i:
	var a := Vector2i(aim.round())
	var best := Vector2i(-1, -1)
	var bd := 1 << 30
	for dy in range(-3, 4):
		for dx in range(-7, 8):
			if absi(dx) < 4 and absi(dy) < 3:
				continue
			var p := a + Vector2i(dx, dy)
			if p.y <= 0 or p.y >= Defs.WORLD_H - 1 or _water(s, p.x, p.y) or not s.world.passable(posmod(p.x, Defs.WORLD_W), p.y):
				continue
			var d := dx * dx + dy * dy * 2
			if d < bd:
				bd = d
				best = _wrapv(p)
	return best

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	MeView.explore(s, 0).reveal_now(s)

# --- shots ---------------------------------------------------------------------------------------------

func _ride(nm: String) -> Node2D:
	if nm.begins_with("cv_"):
		var cv: Dictionary = _cv.get(nm.substr(3), {})
		return main.caravan_layer.ride_of(int(cv.id)) if not cv.is_empty() else null
	var c: Dictionary = _c.get(nm, {})
	return main.courier_layer.ride_of(int(c.id)) if not c.is_empty() else null

func _report(nm: String) -> void:
	var r := _ride(nm)
	var walkers := 0
	var info := "kind=- alt=- face=- rot=-"
	if nm.begins_with("cv_"):
		walkers = int(main.caravan_layer.walkers_of(int(_cv[nm.substr(3)].id)))
		if r != null:
			var rd = main.caravan_layer._rides.live[int(_cv[nm.substr(3)].id)]
			info = "kind=%d alt=%.1f face=%.0f rot=%.2f z=%d" % [int(rd.kind), rd.alt, rd.face, r.rotation, r.z_index]
	else:
		var id := int(_c[nm].id)
		walkers = 1 if main.courier_layer.node_of(id) != null and main.courier_layer.node_of(id).visible else 0
		if r != null:
			var rd = main.courier_layer._rides.live[id]
			info = "kind=%d alt=%.1f face=%.0f rot=%.2f z=%d" % [int(rd.kind), rd.alt, rd.face, r.rotation, r.z_index]
	var wet := _water(main.sim, floori(_pos.x), floori(_pos.y))
	print("V2 SCENE %s tick=%d pos=%s water=%s ride=%d walkers=%d %s" % [nm, int(main.sim.tick), _pos, wet, 1 if r != null and r.visible else 0, walkers, info])
	if r == null or not r.visible:
		_fail("%s: no vessel drawn" % nm)
	if walkers != 0:
		_fail("%s: walker / cart still drawn (%d)" % [nm, walkers])
	if not nm.begins_with("cv_"):     # the name plate names the vessel, as the hover card does
		var word: String = {"c_ship": "Ship", "c_plane": "Plane", "c_barge": "Barge"}[nm]
		var plates: Array = []
		for i in main.courier_layer.label_count():
			plates.append(main.courier_layer.label_at(i))
		print("V2 PLATES %s %s" % [nm, plates])
		if not plates.has(word + " · " + CourierLayer.colony_name(main.sim, 0)):
			_fail("%s: no '%s · ...' plate (%s)" % [nm, word, plates])

func _scene_step(s) -> bool:
	if _sc >= SCENES.size():
		_sheet()
		print("V2 done: fails %d, caravan ride pool %d, courier ride pool %d" % [_fails, main.caravan_layer.ride_pool_size(), main.courier_layer.ride_pool_size()])
		return true
	var nm: String = SCENES[_sc]
	match _sub:
		0:
			if not _prep(s, nm):
				_fail("%s: scene not made" % nm)
				_sc += 1
				return false
			# hero 5 tiles above (off the crop), the HUD off for the close-ups (F1, as a player would) so no panel
			# covers the vessel; it comes back for the zoomed-out shot
			_hero_to(s, _spot)
			main.hud_hidden = true
			main._set_zoom(2.0)
			_sub = 1
			_t = 0.0
		1:
			if _t > 2.5:
				_report(nm)
				_shot(nm + "_in")
				var r := _ride(nm)
				var at := _drawn_screen(nm)
				_aim_report(nm, at)
				_crop(nm + "_in_crop", at if r != null else root.get_visible_rect().size * 0.5, Vector2i(320, 200), 2)
				if nm == "c_ship" or nm == "c_plane" or nm == "c_barge":
					if r != null:
						main.mouse_override = at
					_sub = 2
				else:
					main.hud_hidden = false
					main._set_zoom(0.5)
					_sub = 3
				_t = 0.0
		2:
			if _t > 0.6:
				var txt: String = main.courier_layer.hover_text()
				print("V2 HOVER %s %s" % [nm, txt.replace("\n", " | ")])
				var word: String = {"c_ship": "Ship", "c_plane": "Plane", "c_barge": "Barge"}[nm]
				if not txt.begins_with(word + " from "):
					_fail("%s: hover card does not say %s (%s)" % [nm, word, txt])
				_shot("hover_" + nm)
				_crop("hover_" + nm + "_crop", main.mouse_override, Vector2i(360, 180), 2)
				main.mouse_override = FAR_CURSOR
				main.hud_hidden = false
				main._set_zoom(0.5)
				_sub = 3
				_t = 0.0
		3:
			if _t > 1.5:
				_shot(nm + "_out")
				_done_shots.append(nm)
				_sc += 1
				_sub = 0
				_t = 0.0
	return false

## Screen point of the vessel's drawn middle: the body sprite's rect centre through its canvas transform (where
## the pixels are, mirror / rotation / altitude included).
func _drawn_screen(nm: String) -> Vector2:
	var rd = _ride_data(nm)
	if rd == null:
		return root.get_visible_rect().size * 0.5
	var sp: Sprite2D = rd.body
	return sp.get_global_transform_with_canvas() * sp.get_rect().get_center()

func _ride_data(nm: String):
	if nm.begins_with("cv_"):
		var cv: Dictionary = _cv.get(nm.substr(3), {})
		return main.caravan_layer._rides.live.get(int(cv.id)) if not cv.is_empty() and main.caravan_layer._rides != null else null
	var c: Dictionary = _c.get(nm, {})
	return main.courier_layer._rides.live.get(int(c.id)) if not c.is_empty() and main.courier_layer._rides != null else null

## Evidence for "where is the boat drawn": the sim position projected by main (sub_to_screen, the same projection the
## hero and every walker use) against the vessel node's canvas origin and its drawn middle; the hero's screen point;
## and whether the drawn middle is inside the close-up crop (fails the scene when not).
func _aim_report(nm: String, at: Vector2) -> void:
	var rd = _ride_data(nm)
	var sim_scr: Vector2 = main.sub_to_screen(int(round(_pos.x * Defs.SUB)), int(round(_pos.y * Defs.SUB)))
	var node_scr := Vector2.INF
	var alt := 0.0
	if rd != null:
		node_scr = (rd.node as Node2D).get_global_transform_with_canvas().origin
		alt = float(rd.alt)
	# the layers draw at tf = tick - 1 + alpha (interpolated, as walkers): the node must lie on the projected
	# tick-1 .. tick segment (run 1: the plane 8 px behind its tick position, ships 2 px, all along their heading)
	var p0 := _pos_now(main.sim, nm, float(main.sim.tick) - 1.0)
	var lift := Vector2(0.0, alt * float(main.zoom))
	var a0: Vector2 = main.sub_to_screen(int(round(p0.x * Defs.SUB)), int(round(p0.y * Defs.SUB))) - lift
	var a1: Vector2 = sim_scr - lift
	var seg_off: float = INF if rd == null else node_scr.distance_to(Geometry2D.get_closest_point_to_segment(node_scr, a0, a1))
	var hero_scr: Vector2 = main.sub_to_screen(int(main.sim.hero_x), int(main.sim.hero_y))
	var vs: Vector2 = root.get_visible_rect().size
	var crop := _crop_rect(at, Vector2i(320, 200), Vector2i(vs))
	var off := node_scr - (sim_scr - Vector2(0.0, alt * float(main.zoom)))
	print("V2 AIM %s sim->screen %s node %s (off %s, alt %.1f; tick-1..tick segment %s..%s, off it %.1f) drawn %s hero %s view %s crop %s inside %s hero_in_crop %s" % [nm, sim_scr.round(),
		node_scr.round(), off.round(), alt, a0.round(), a1.round(), seg_off, at.round(), hero_scr.round(), vs, crop, crop.has_point(at), crop.has_point(hero_scr)])
	if rd != null and seg_off > 2.0 * float(main.zoom) + 1.0:
		_fail("%s: vessel drawn %.1f screen px off its sim track (tick-1..tick)" % [nm, seg_off])
	if not crop.grow(-8.0).has_point(at):
		_fail("%s: vessel not inside the close-up crop (drawn %s, crop %s)" % [nm, at.round(), crop])

func _crop_rect(centre: Vector2, size: Vector2i, isz: Vector2i) -> Rect2:
	var o := Vector2i(centre) - Vector2i(size.x / 2, size.y * 3 / 5)
	o.x = clampi(o.x, 0, maxi(0, isz.x - size.x))
	o.y = clampi(o.y, 0, maxi(0, isz.y - size.y))
	return Rect2(Vector2(o), Vector2(mini(size.x, isz.x), mini(size.y, isz.y)))

func _shot(nm: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(nm + ".png")
	img.save_png(p)
	print("V2 SHOT %s %s" % [p, img.get_size()])

func _crop(nm: String, centre: Vector2, size: Vector2i, k: int) -> void:
	var img: Image = root.get_texture().get_image()
	var isz := img.get_size()
	var o := Vector2i(centre) - Vector2i(size.x / 2, size.y * 3 / 5)
	o.x = clampi(o.x, 0, maxi(0, isz.x - size.x))
	o.y = clampi(o.y, 0, maxi(0, isz.y - size.y))
	var sz := Vector2i(mini(size.x, isz.x), mini(size.y, isz.y))
	var r := img.get_region(Rect2i(o, sz))
	r.resize(sz.x * k, sz.y * k, Image.INTERPOLATE_NEAREST)
	var p := out.path_join(nm + ".png")
	r.save_png(p)
	print("V2 SHOT %s %s" % [p, r.get_size()])

## One row per scene: the zoom-in crop (640x400) | the zoom-out full shot (640x360), 8 px gaps.
func _sheet() -> void:
	var cw := 640
	var ch := 400
	var sheet := Image.create(cw * 2 + 24, (ch + 8) * maxi(1, _done_shots.size()) + 8, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.12, 0.12, 0.14))
	var row := 0
	for nm: String in _done_shots:
		var y := 8 + row * (ch + 8)
		var a := Image.load_from_file(out.path_join(nm + "_in_crop.png"))
		if a != null and not a.is_empty():
			a.convert(Image.FORMAT_RGBA8)
			a.resize(cw, ch, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(a, Rect2i(0, 0, cw, ch), Vector2i(8, y))
		var b := Image.load_from_file(out.path_join(nm + "_out.png"))
		if b != null and not b.is_empty():
			b.convert(Image.FORMAT_RGBA8)
			b.resize(cw, 360, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(b, Rect2i(0, 0, cw, 360), Vector2i(cw + 16, y + 20))
		row += 1
	var p := out.path_join("contact_sheet.png")
	sheet.save_png(p)
	print("V2 SHOT %s %s rows %s" % [p, sheet.get_size(), _done_shots])

func _fail(msg: String) -> void:
	_fails += 1
	print("V2 FAIL " + msg)

# --- bench ---------------------------------------------------------------------------------------------

## The ship caravan sailing out of my harbour and three letters leaving at the same tick, camera on the harbour.
func _bench_setup(s) -> void:
	var cv: Dictionary = _cv.get("ship", {})
	if not cv.is_empty() and _until_leg(s, cv, "sailb"):
		s.tick = maxi(s.tick, int(cv.t0))
	for mode in [DT.M_SHIP, DT.M_BARGE, DT.M_PLANE]:
		if mode == DT.M_PLANE or _wire.has(mode):
			_letter(s, mode)
	_t0 = int(s.tick)
	_hero_to(s, _dry(s, (_berth if _berth.x >= 0 else _home) + Vector2i(0, 6)))
	main._set_zoom(1.0)
	_empty_letters = Letters.new()
	print("V2 BENCH setup tick %d caravans %d couriers %d" % [_t0, s.trade.caravans.size(), s.letters.couriers.size()])

func _set_shown(s, on: bool) -> void:
	var tr = s.trade
	if on and not _keep.is_empty():
		tr.caravans = _keep
		_keep = []
		tr.version += 1
	elif not on and _keep.is_empty() and not tr.caravans.is_empty():
		_keep = tr.caravans
		tr.caravans = []
		tr.version += 1
	CourierLayer.letters_override = null if on else _empty_letters

## A B A B A B: none, drawn, ... Each: PERF_WARM frames, then PERF_N measured; tick scrubbed every frame.
func _perf(s, frame_us: int) -> bool:
	var n := _pf % 2
	if _pf_k == 0:
		_set_shown(s, n == 1)
	s.tick = _t0 + (_pf_k % SCRUB)
	_pf_k += 1
	if _pf_k > PERF_WARM:
		_wall.append(frame_us)
		_lay.append(int(main.caravan_layer.last_usec) + int(main.courier_layer.last_usec))
	if _pf_k >= PERF_WARM + PERF_N:
		var w := Array(_wall)
		w.sort()
		var l := Array(_lay)
		l.sort()
		var med := int(w[w.size() / 2])
		_meds[n].append(float(med))
		var cl = main.caravan_layer
		var rides = cl.get(&"rides_shown")
		print("V2 PERF n=%d frames=%d med_us=%d p95_us=%d layers_med_us=%d layers_max_us=%d caravans_drawn=%d walkers=%d rides=%s couriers=%d" % [
			n, w.size(), med, int(w[int(w.size() * 0.95)]), int(l[l.size() / 2]), int(l[l.size() - 1]),
			int(cl.caravans_drawn), int(cl.walkers_shown), str(rides), int(main.courier_layer.couriers_shown)])
		_pf += 1
		_pf_k = 0
		_wall.clear()
		_lay.clear()
		if _pf >= PERF_WINDOWS:
			var m0 := _mean(_meds[0])
			var m1 := _mean(_meds[1])
			print("V2 PERF loss_pct=%.2f (med none: %.0f us, med drawn: %.0f us)" % [(m1 / maxf(1.0, m0) - 1.0) * 100.0, m0, m1])
			_set_shown(s, true)
			print("V2 done: fails %d" % _fails)
			return true
	return false

func _mean(a: Array) -> float:
	var t := 0.0
	for x in a:
		t += float(x)
	return t / maxf(1.0, float(a.size()))
