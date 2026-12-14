extends SceneTree
## Transport ports in the real game (lane v023-art-tr): runs the real game (--no-title --mp-players=2, I am player 0),
## finds a harbour site on open water and an airport site near it (both inside one 1280x720 1x screen), adds them as
## finished buildings of mine (Colony._new_building / _add_building, then Sim.port_built: the real port path, so the
## ports sit on main.sim.transport), docks my ship at the harbour and my cargo plane on the runway, sails a rival ship
## in from the sea and lands a passenger plane. Shots (default) to --out=DIR:
##   ingame_day.png / ingame_night.png          the full 1280x720 1x screen (day held at DAY_T, night at NIGHT_T)
##   ingame_<day|night>_harbour.png / _runway.png  2x crops of each port
## Prints "PORT SITE ..", "PORT SHOT <path> <size>", "PORT VIEW .." and "PORT FAIL .." lines, then "PORT DONE fails N".
## Bench (--port-bench): the same scene, the sim running, plus BENCH_N vessels sailing round the ports on the transport
## override (VesselLayer.transport_override); PERF_WARM frames then PERF_N measured, day then night. Prints
## "PORT BENCH mode=<day|night> frames=.. med_us=.. p95_us=.. shown=..". Uses only APIs that exist at the base
## 3cca22b7 too: tools/cloud_transport_art.sh runs it on both trees for the A/B.
## Usage: <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/transport_port_shots.gd --
##   --no-title --mp-players=2 --seed=11 --out=DIR [--port-bench]

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Transport = preload("res://sim/transport/transport.gd")
const VesselLayer = preload("res://game/vessel_layer.gd")
const T = Defs.Terrain

const FAR_CURSOR := Vector2(-4000, -4000)
const DAY_T := 5000                     # mid-morning
const NIGHT_T := Defs.NIGHT_START + 30 * 45
const SEARCH := 240                     # tiles round home searched for open sea
const SEAS := 8                         # open-sea points tried (each at least 16 tiles from the others)
const VIEW := Vector2i(34, 18)          # both ports fit inside this many tiles (1280x720 at 1x = 40 x 22.5)
const FAMS := [3, 8]                    # family crests on the harbour / airport pennants (shots)
const BENCH_N := 40
const PERF_WARM := 90
const PERF_N := 300

var main
var out := "shots"
var bench := false
var _t := 0.0
var _step := 0
var _fails := 0
var _home := Vector2i.ZERO
var _hb := Vector2i(-1, -1)             # harbour top-left tile
var _ab := Vector2i(-1, -1)             # airport top-left tile
var _bh: Dictionary = {}
var _ba: Dictionary = {}
var _v := {}
var _hold := -1                         # day_time held each frame (-1 = none)
# bench
var _prev_us := 0
var _k := 0
var _phase := 0
var _on := false
var _wall := PackedInt32Array()
var _bench: Array = []
var _btr

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--port-bench":
			bench = true
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _finalize() -> void:
	VesselLayer.transport_override = null

func _layer():
	if main == null or main.colony_view == null:
		return null
	for c in main.colony_view.get_children():
		if c.get_script() == VesselLayer:
			return c
	return null

func _process(d: float) -> bool:
	_t += d
	var now := Time.get_ticks_usec()
	var frame_us := now - _prev_us if _prev_us > 0 else 0
	_prev_us = now
	var s = main.sim if main != null else null
	if s != null and _hold >= 0:
		s.day_time = _hold
		s.storm_t = 0
		s.storm_next = s.tick + 30 * 3600
	match _step:
		0:
			if _t > 3.0:
				root.gui_disable_input = true
				main.mouse_override = FAR_CURSOR
				main.set_hand("")
				_home = Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
				_hold = DAY_T
				if _layer() == null:
					_fail("no vessel layer under colony_view")
					return _done()
				if not _find_sites(s):
					return _done()
				main._set_zoom(1.0)
				_hero_to(s, _dry(s, _mid()))
				_next()
		1:
			if _t > 3.0:                 # the sim ran: the hero's sight has explored round the ports
				if not bench:
					s.paused = true
				_build(s)
				_next()
		2:
			if bench:
				return _bench_step(s, frame_us)
			if _t > 0.8:
				_shots("day")
				_hold = NIGHT_T
				_next()
		3:
			if _t > 1.5:
				_shots("night")
				return _done()
	return false

# --- sites -----------------------------------------------------------------------------------------------

func _water(s, x: int, y: int) -> bool:
	return int(s.world.terrain_peek(posmod(x, Defs.WORLD_W), y)) == T.WATER

## Water here and 6..12 tiles out every way.
func _open(s, p: Vector2i) -> bool:
	if not _water(s, p.x, p.y):
		return false
	for k: Vector2i in [Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 12), Vector2i(0, -12), Vector2i(8, 8),
			Vector2i(-8, 8), Vector2i(8, -8), Vector2i(-8, -8), Vector2i(6, 0), Vector2i(-6, 0)]:
		if not _water(s, p.x + k.x, p.y + k.y):
			return false
	return true

## Open-sea points round home, nearest first (spiral on a 2-tile grid), each 16+ tiles from the others.
func _seas(s) -> Array:
	var got: Array = []
	for r in range(0, SEARCH, 2):
		for oy in range(-r, r + 1, 2):
			for ox in range(-r, r + 1, 2):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := _home + Vector2i(ox, oy)
				if not _open(s, p):
					continue
				var near := false
				for q: Vector2i in got:
					if maxi(absi(q.x - p.x), absi(q.y - p.y)) < 16:
						near = true
						break
				if not near:
					got.append(p)
					if got.size() >= SEAS:
						return got
	return got

## A finished `kind` fits with its top-left at t: passable, free footprint and a good transport site.
func _fits(s, kind: String, t: Vector2i) -> bool:
	var sz: Vector2i = s.colony.def(kind).size
	for oy in sz.y:
		for ox in sz.x:
			var x := t.x + ox
			var y := t.y + oy
			if not Defs.is_passable(s.world.tile(x, y)) or s.world.blocked.has(Defs.tkey(x, y)):
				return false
	return String(s.colony.transport_site(kind, t.x, t.y).e) == ""

## A harbour on the coast near an open-sea point, then the nearest airport that keeps a 2-tile gap and fits in VIEW.
func _find_sites(s) -> bool:
	var seas := _seas(s)
	var hs: Vector2i = s.colony.def("harbour").size
	var as_: Vector2i = s.colony.def("airport").size
	for sea: Vector2i in seas:
		# walk from the open sea towards home to the coast
		var c := Vector2i(-1, -1)
		var n := maxi(absi(_home.x - sea.x), absi(_home.y - sea.y))
		for i in range(1, n + 1):
			var p := Vector2i(Vector2(sea).lerp(Vector2(_home), float(i) / float(n)).round())
			if not _water(s, p.x, p.y):
				c = p
				break
		if c.x < 0:
			continue
		var hb := _nearest_fit(s, "harbour", c - hs / 2, 8, func(_q: Vector2i) -> bool: return true)
		if hb.x < 0:
			continue
		var fit_ap := func(t: Vector2i) -> bool:
			var lo := Vector2i(mini(hb.x, t.x), mini(hb.y, t.y))
			var hi := Vector2i(maxi(hb.x + hs.x, t.x + as_.x), maxi(hb.y + hs.y, t.y + as_.y))
			if hi.x - lo.x > VIEW.x or hi.y - lo.y > VIEW.y:
				return false
			var gap_x := maxi(t.x - (hb.x + hs.x), hb.x - (t.x + as_.x))
			var gap_y := maxi(t.y - (hb.y + hs.y), hb.y - (t.y + as_.y))
			return maxi(gap_x, gap_y) >= 2
		var ab := _nearest_fit(s, "airport", hb + hs / 2 - as_ / 2, 18, fit_ap)
		if ab.x < 0:
			print("PORT SITE harbour %s fits but no airport near it (sea %s)" % [hb, sea])
			continue
		_hb = hb
		_ab = ab
		print("PORT SITE home %s sea %s coast %s harbour %s airport %s" % [_home, sea, c, _hb, _ab])
		return true
	_fail("no harbour + airport pair within %d tiles of home (%d open-sea points tried)" % [SEARCH, seas.size()])
	return false

## The top-left nearest `at` (square rings out to r) where `kind` fits and ok(t) holds, else (-1, -1).
func _nearest_fit(s, kind: String, at: Vector2i, r: int, ok: Callable) -> Vector2i:
	for k in range(0, r + 1):
		for oy in range(-k, k + 1):
			for ox in range(-k, k + 1):
				if maxi(absi(ox), absi(oy)) != k:
					continue
				var t := at + Vector2i(ox, oy)
				if ok.call(t) and _fits(s, kind, t):
					return t
	return Vector2i(-1, -1)

func _mid() -> Vector2i:
	var hs: Vector2i = main.sim.colony.def("harbour").size
	var as_: Vector2i = main.sim.colony.def("airport").size
	return (_hb + hs / 2 + _ab + as_ / 2) / 2

## The nearest dry, passable tile to `t` outside both ports (spiral, radius 10), else `t`.
func _dry(s, t: Vector2i) -> Vector2i:
	for r in range(0, 11):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := t + Vector2i(ox, oy)
				if _in(p, _hb, s.colony.def("harbour").size) or _in(p, _ab, s.colony.def("airport").size):
					continue
				if not _water(s, p.x, p.y) and s.world.passable(posmod(p.x, Defs.WORLD_W), p.y):
					return p
	return t

func _in(p: Vector2i, at: Vector2i, sz: Vector2i) -> bool:
	return p.x >= at.x - 1 and p.y >= at.y - 1 and p.x <= at.x + sz.x and p.y <= at.y + sz.y

# --- scene -----------------------------------------------------------------------------------------------

func _put(s, kind: String, at: Vector2i, fam: int) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, at.x, at.y)
	b.done = true
	if not bench:
		b.own = fam
	s.colony._add_building(b)
	s.port_built(s.colony, b)
	return b

func _build(s) -> void:
	if not bench:
		main.colony_view.owners_on = true    # the family pennants (the Owners view)
	_bh = _put(s, "harbour", _hb, FAMS[0])
	_ba = _put(s, "airport", _ab, FAMS[1])
	var tr = s.transport
	if tr == null:
		_fail("no sim.transport after Sim.port_built")
		return
	var hp: int = tr.port_of_building(int(_bh.id))
	var ap: int = tr.port_of_building(int(_ba.id))
	if hp == 0 or ap == 0:
		_fail("port_built made no port (harbour %d, airport %d)" % [hp, ap])
		return
	var now := int(s.tick)
	var hberth: Vector2i = tr.ports[hp].berth
	var aberth: Vector2i = tr.ports[ap].berth
	var hc := _hb + Vector2i(2, 2)
	var dd := hberth - hc
	var o := Vector2i(signi(dd.x), 0) if absi(dd.x) > absi(dd.y) else Vector2i(0, signi(dd.y))
	var rival := 1 if s.players.size() > 1 else 0
	_v.ship = _mk(tr, 0, DT.V_SHIP)
	_docked(tr, _v.ship, hp)
	_v.sea = _mk(tr, rival, DT.V_SHIP)
	_sailing(_v.sea, hberth + o * 13 + Vector2i(o.y, o.x) * 5, hberth + o * 2, hp, now, 0.55)
	_v.cargo = _mk(tr, 0, DT.V_CARGO_PLANE)
	_docked(tr, _v.cargo, ap)
	_v.air = _mk(tr, rival, DT.V_PASSENGER_PLANE)
	_sailing(_v.air, aberth + Vector2i(0, -40), aberth + Vector2i(0, -2), ap, now, 0.82)
	print("PORT SCENE harbour bid %d port %d berth %s out %s, airport bid %d port %d berth %s, vessels %d" % [
		int(_bh.id), hp, hberth, o, int(_ba.id), ap, aberth, tr.vessels.size()])

func _mk(tr, pid: int, kind: int) -> Dictionary:
	var v := Vessel.make(tr._new_id(), pid, kind, 0, 0, Vector2i.ZERO, 0)
	tr.vessels[int(v.id)] = v
	return v

func _sailing(v: Dictionary, a: Vector2i, b: Vector2i, to: int, now: int, f: float) -> void:
	v.pts = [a, b]
	v.st = Vessel.ST_SAILING
	v.at = 0
	v.to = to
	Vessel.forget(v)
	var lt := Vessel.leg_ticks(v)
	v.t0 = now - int(float(lt) * f)
	v.t1 = int(v.t0) + lt

func _docked(tr, v: Dictionary, port_id: int) -> void:
	v.pts = [tr.ports[port_id].berth]
	v.st = Vessel.ST_LOADING
	v.at = port_id
	v.to = 0
	v.t1 = Vessel.FAR
	Vessel.forget(v)

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

# --- bench -----------------------------------------------------------------------------------------------

## Day then night: PERF_WARM frames, then PERF_N measured frame times (the sim running, the ports on screen).
func _bench_step(s, frame_us: int) -> bool:
	if not _on:
		_on = true
		_bench_on(s)
	_bench_turn(s)
	_k += 1
	if _k > PERF_WARM:
		_wall.append(frame_us)
	if _k >= PERF_WARM + PERF_N:
		var w := Array(_wall)
		w.sort()
		var ly = _layer()
		print("PORT BENCH mode=%s frames=%d med_us=%d p95_us=%d shown=%d darkness=%.2f ports_on_screen=%s" % [
			"day" if _phase == 0 else "night", w.size(), int(w[w.size() / 2]), int(w[int(w.size() * 0.95)]),
			int(ly.shown_count) if ly != null else -1, float(main.night.darkness), str(_on_screen())])
		_wall.clear()
		_k = 0
		_phase += 1
		if _phase == 1:
			_hold = NIGHT_T
		else:
			return _done()
	return false

## BENCH_N vessels on a 10 x 4 grid round the two ports (all on screen): barges, ships and both planes, short legs.
func _bench_on(s) -> void:
	_btr = Transport.new()
	var m := _mid()
	var p: int = _btr.add_port(s, 0, DT.P_DOCK, 0, m, m)
	var now := int(s.tick)
	for i in BENCH_N:
		var kind: int = [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE, DT.V_PASSENGER_PLANE][i % 4]
		var a := m + Vector2i(-15 + (i % 10) * 3, -7 + (i / 10) * 4)
		var v := Vessel.make(_btr._new_id(), i % 2, kind, 0, 0, a, now)
		_btr.vessels[int(v.id)] = v
		_sailing(v, a, a + Vector2i(4, 1), p, now, float(i % 7) / 7.0)
		_bench.append(v)
	VesselLayer.transport_override = _btr

## Turn each bench vessel round at the end of its leg (so they keep moving on screen).
func _bench_turn(s) -> void:
	var now := int(s.tick)
	for v: Dictionary in _bench:
		if now >= int(v.t1):
			var a: Vector2i = v.pts[1]
			var b: Vector2i = v.pts[0]
			_sailing(v, a, b, int(v.to), now, 0.0)

func _on_screen() -> bool:
	var r := root.get_visible_rect()
	return r.has_point(main.tile_to_screen(_hb + Vector2i(2, 2))) and r.has_point(main.tile_to_screen(_ab + Vector2i(1, 6)))

# --- shots -----------------------------------------------------------------------------------------------

func _shots(mode: String) -> void:
	var ly = _layer()
	for nm: String in _v:
		if ly == null or ly.node_of(int(_v[nm].id)) == null:
			_fail("%s: vessel %s not drawn" % [mode, nm])
	var cv = main.colony_view
	for b: Dictionary in [_bh, _ba]:
		if not cv.port_views.has(b.id):
			_fail("%s: no port view for %s %d" % [mode, b.kind, int(b.id)])
	var hs := main.tile_to_screen(_hb + Vector2i(2, 2)) as Vector2
	var as_ := main.tile_to_screen(_ab + Vector2i(1, 6)) as Vector2
	print("PORT VIEW %s darkness %.2f harbour key %s at %s fog %s, airport key %s at %s fog %s, on screen %s" % [
		mode, float(main.night.darkness), cv.port_key(_bh), hs, main.fog_hides_at(hs), cv.port_key(_ba), as_,
		main.fog_hides_at(as_), _on_screen()])
	if not _on_screen():
		_fail("%s: a port is off the screen" % mode)
	_shot("ingame_" + mode)
	_crop("ingame_%s_harbour" % mode, hs, Vector2i(300, 220), 2)
	_crop("ingame_%s_runway" % mode, as_ + Vector2(0, -20), Vector2i(220, 470), 2)

func _shot(nm: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(nm + ".png")
	img.save_png(p)
	print("PORT SHOT %s %s" % [p, img.get_size()])

func _crop(nm: String, centre: Vector2, size: Vector2i, k: int) -> void:
	var img: Image = root.get_texture().get_image()
	var isz := img.get_size()
	var o := Vector2i(centre) - size / 2
	o.x = clampi(o.x, 0, maxi(0, isz.x - size.x))
	o.y = clampi(o.y, 0, maxi(0, isz.y - size.y))
	var sz := Vector2i(mini(size.x, isz.x), mini(size.y, isz.y))
	var r := img.get_region(Rect2i(o, sz))
	r.resize(sz.x * k, sz.y * k, Image.INTERPOLATE_NEAREST)
	var p := out.path_join(nm + ".png")
	r.save_png(p)
	print("PORT SHOT %s %s" % [p, r.get_size()])

func _next() -> void:
	_step += 1
	_t = 0.0

func _fail(msg: String) -> void:
	_fails += 1
	print("PORT FAIL " + msg)

func _done() -> bool:
	print("PORT DONE fails %d" % _fails)
	return true
