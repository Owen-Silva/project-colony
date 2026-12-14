extends SceneTree
## Vessel screenshots + perf (lane v022-tr-views): runs the real game (--no-title --mp-players=2, I am player 0) with
## a real Transport (sim/transport/transport.gd) and vessels placed directly in it on a real generated world. The
## perf windows hand theirs to the view through VesselLayer.transport_override; every shot scene is the in-game path
## (v0.2.3 int): the Transport sits on main.sim.transport (sim/transport/API.md 1) with no override, and each shot
## fails ("VESSEL FAIL") unless the layer is reading main.sim.transport. Saves to --out=DIR:
##   river_1x.png (+ _crop)     a river barge sailing a river near home, a second barge docked at the river's end
##   xray_sea_1x.png (+ _crop)  the same before the sea is explored: my ship as an x-ray ghost, the migrant ship hidden
##   sea_1x.png (+ _crop)       a cargo ship sailing open water and a migrant ship sailing in to a harbour
##   planes_1x.png (+ _crop_air, _crop_ground)  a cargo plane in the air (shadow below) and one on the ground
##   zoom_out_0.5x.png          the sea scene with a plane flying over it at 0.5x
##   zoom_in_2x.png (+ _crop)   the river barge at 2x
##   hover_ship.png (+ _crop)   the card over my ship (my hero aboard + cargo)
##   hover_plane.png (+ _crop)  the card over the flying plane
##   hover_rival.png (+ _crop)  the card over player 2's barge (kind, owner, moving only)
## Perf first (1280x720, 1x, the sim running): frame windows with 0 and 50 vessels on screen, A B A B, each after a
## warm-up. Prints "VESSEL PERF n=<0|50> frames=.. med_us=.. p95_us=.. layer_med_us=.. layer_max_us=.." per window
## and "VESSEL PERF loss_pct=.. (med 0: .., med 50: ..)" (median frame time of both 50-windows vs both 0-windows).
## Also "VESSEL SHOT <path> <size>", "VESSEL HOVER <name> <text>", "VESSEL SITE ..." and "VESSEL FAIL ..." lines.
## Usage: <godot> --path . --resolution 1280x720 -s tools/vessel_shots.gd -- --no-title --mp-players=2 --seed=11 --out=DIR
## Cloud: tools/cloud_vessel_shots.sh.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Transport = preload("res://sim/transport/transport.gd")
const VesselLayer = preload("res://game/vessel_layer.gd")
const T = Defs.Terrain

const FAR_CURSOR := Vector2(-4000, -4000)
const PERF_WARM := 60
const PERF_N := 240
const PERF_WINDOWS := 6                # A B A B A B
const RIVER_RUN := 15                 # tiles of river used (barges sail r0 -> r0 + dir * this)
const SEARCH := 260                    # tiles round home searched for a river and open sea

var main
var out := "shots"
var _t := 0.0
var _step := 0
var _fails := 0
var _home := Vector2i.ZERO
var _river := Vector2i(-1, -1)         # a river tile with a straight water run along _rdir
var _rdir := Vector2i(1, 0)
var _rlen := 0
var _sea := Vector2i(-1, -1)
var _tr                                 # the Transport shown
var _empty                              # a Transport with no vessels (perf baseline)
var _v := {}                            # name -> vessel record
var _ports := {}                        # name -> port id
# perf
var _pf := 0
var _pf_k := 0
var _prev_us := 0
var _wall := PackedInt32Array()
var _lay := PackedInt32Array()
var _meds := {0: [], 50: []}
var _lmeds: Array = []                 # layer median per 50-window
var _bench: Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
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
	match _step:
		0:
			if _t > 3.0:
				root.gui_disable_input = true
				main.mouse_override = FAR_CURSOR
				main.set_hand("")
				if s.players.size() > 1:
					s.players[0].name = "Sam"
					s.players[1].name = "Jake"
				_home = Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
				if _layer() == null:
					_fail("no vessel layer under colony_view (hook missing)")
					return _done()
				_find_sites(s)
				_empty = Transport.new()
				VesselLayer.transport_override = _empty
				main._set_zoom(1.0)
				_next()
		1:
			if _perf(s, frame_us):
				s.paused = true          # vessels hold still between placing and capture (hover hit boxes)
				_build_scene(s)
				_next()
		2:
			if _river.x < 0:
				_fail("no river found within %d tiles of home" % SEARCH)
				_step = 5
				_t = 0.0
			else:
				_hero_to(s, _river + _rdir * (RIVER_RUN / 2) + Vector2i(_rdir.y, _rdir.x) * 3)
				_next()
		3:
			if _t > 2.5:
				_place_all(s)
				_next()
		4:
			if _t > 0.4:
				_shot("river_1x")
				_crop("river_1x_crop", _screen_of(_v.barge), Vector2i(160, 100), 4)
				main._set_zoom(2.0)
				_next()
		5:
			if _t > 1.5:
				if _river.x >= 0:
					_place_all(s)
				_step = 6
				_t = 0.0
		6:
			if _t > 0.4:
				if _river.x >= 0:
					_shot("zoom_in_2x")
					_crop("zoom_in_2x_crop", _screen_of(_v.barge), Vector2i(240, 150), 2)
				main._set_zoom(1.0)
				if _sea.x < 0:
					_fail("no open sea found within %d tiles of home" % SEARCH)
				_hero_to(s, (_sea if _sea.x >= 0 else _home) + Vector2i(0, 4))
				_next()
		7:
			if _t > 2.5:
				_place_all(s)
				_next()
		8:
			if _t > 0.4:
				# the sea is still unexplored (the sim is paused): my ship shows as an x-ray ghost, the migrant
				# ship (arrivals have no ghost) is hidden
				_shot("xray_sea_1x")
				_crop("xray_sea_1x_crop", _screen_of(_v.ship), Vector2i(200, 120), 3)
				s.paused = false         # let the hero explore round the sea
				_next()
		9:
			if _t > 3.0:
				s.paused = true
				_place_all(s)
				_next()
		10:
			if _t > 0.4:
				_shot("sea_1x")
				_crop("sea_1x_crop", _screen_of(_v.ship), Vector2i(200, 120), 3)
				_hover_at(_v.ship, Vector2(0, -14))
				_next()
		11:
			if _t > 0.5:
				_hover_shot("hover_ship", _v.ship)
				main.mouse_override = FAR_CURSOR
				main._set_zoom(0.5)
				_next()
		12:
			if _t > 1.5:
				_place_all(s)
				_next()
		13:
			if _t > 0.4:
				_shot("zoom_out_0.5x")
				main._set_zoom(1.0)
				_hero_to(s, _home)
				_next()
		14:
			if _t > 2.5:
				_place_all(s)
				_next()
		15:
			if _t > 0.4:
				_shot("planes_1x")
				_crop("planes_1x_crop_air", _screen_of(_v.plane), Vector2i(160, 120), 4)
				_crop("planes_1x_crop_ground", _screen_of(_v.parked), Vector2i(160, 120), 4)
				_hover_at(_v.plane, Vector2.ZERO)
				_next()
		16:
			if _t > 0.5:
				_hover_shot("hover_plane", _v.plane)
				_hover_at(_v.rival, Vector2(0, -6))
				_next()
		17:
			if _t > 0.5:
				_hover_shot("hover_rival", _v.rival)
				main.mouse_override = FAR_CURSOR
				return _done()
	return false

# --- sites -----------------------------------------------------------------------------------------------

func _water(s, x: int, y: int) -> bool:
	return int(s.world.terrain_peek(posmod(x, Defs.WORLD_W), y)) == T.WATER

## The nearest river (a straight water run of >= 10 tiles at most 6 wide) and open sea (water 12 tiles out every
## way) to home, spiral search on a 2-tile grid.
func _find_sites(s) -> void:
	for r in range(0, SEARCH, 2):
		for oy in range(-r, r + 1, 2):
			for ox in range(-r, r + 1, 2):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := _home + Vector2i(ox, oy)
				if not _water(s, p.x, p.y):
					continue
				if _river.x < 0:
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
							_river = p
							_rdir = d
							_rlen = run
							break
				if _sea.x < 0:
					var open := true
					for k: Vector2i in [Vector2i(12, 0), Vector2i(-12, 0), Vector2i(0, 12), Vector2i(0, -12), Vector2i(8, 8),
							Vector2i(-8, 8), Vector2i(8, -8), Vector2i(-8, -8), Vector2i(6, 0), Vector2i(-6, 0)]:
						if not _water(s, p.x + k.x, p.y + k.y):
							open = false
							break
					if open:
						_sea = p
				if _river.x >= 0 and _sea.x >= 0:
					break
	print("VESSEL SITE home %s river %s dir %s run %d sea %s" % [_home, _river, _rdir, _rlen, _sea])

## The scene's transport: ports (dock at the river's end, harbour at sea, two airports) and the vessels.
func _build_scene(s) -> void:
	_tr = Transport.new()
	var r0 := _river if _river.x >= 0 else _home + Vector2i(0, 6)
	var r1 := r0 + _rdir * clampi(_rlen - 1, 1, RIVER_RUN)
	var sea := _sea if _sea.x >= 0 else _home + Vector2i(0, 8)
	_ports.dock = _tr.add_port(s, 0, DT.P_DOCK, 0, r1, r1 - Vector2i(_rdir.y, _rdir.x))
	_ports.dock0 = _tr.add_port(s, 0, DT.P_DOCK, 0, r0, r0)
	_ports.harbour = _tr.add_port(s, 0, DT.P_HARBOUR, 0, sea + Vector2i(-3, 0), sea + Vector2i(-4, 0))
	var ap := _dry(s, _home + Vector2i(5, 3))
	_ports.air = _tr.add_port(s, 0, DT.P_AIRPORT, 0, ap, ap)
	_ports.air2 = _tr.add_port(s, 0, DT.P_AIRPORT, 0, _home + Vector2i(120, -40), _home + Vector2i(119, -40))
	_v.barge = _mk(0, DT.V_BARGE)
	_v.barge.hold[Defs.Res.LOGS] = 60
	_v.barge.hold[Defs.Res.PLANKS] = 25
	_v.docked = _mk(0, DT.V_BARGE)
	_v.rival = _mk(1 if s.players.size() > 1 else 0, DT.V_BARGE)
	_v.rival.hold[Defs.Res.STONE] = 40
	_v.ship = _mk(0, DT.V_SHIP)
	_v.ship.hero = 1
	_v.ship.hold[Defs.Res.BREAD] = 40
	_v.ship.hold[Defs.Res.WOOL] = 20
	_v.plane = _mk(0, DT.V_CARGO_PLANE)
	_v.plane.hold[Defs.Res.PARTS] = 12
	_v.parked = _mk(0, DT.V_CARGO_PLANE)
	_v.sea_plane = _mk(0, DT.V_CARGO_PLANE)
	VesselLayer.transport_override = null   # v0.2.3 int: the in-game path, the layer reads sim.transport
	s.transport = _tr
	print("VESSEL REALSIM sim.transport ports=%d vessels=%d override=null" % [_tr.ports.size(), _tr.vessels.size()])

## The nearest dry, passable tile to `t` (spiral, radius 10), else `t`.
func _dry(s, t: Vector2i) -> Vector2i:
	for r in range(0, 11):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var p := t + Vector2i(ox, oy)
				if not _water(s, p.x, p.y) and s.world.passable(posmod(p.x, Defs.WORLD_W), p.y):
					return p
	return t

func _mk(pid: int, kind: int) -> Dictionary:
	var v := Vessel.make(_tr._new_id(), pid, kind, 0, 0, Vector2i.ZERO, 0)
	_tr.vessels[int(v.id)] = v
	return v

## Re-place every vessel for the current tick (the sim runs between shots).
func _place_all(s) -> void:
	var now := int(s.tick)
	var r0 := _river if _river.x >= 0 else _home + Vector2i(0, 6)
	var r1 := r0 + _rdir * clampi(_rlen - 1, 1, RIVER_RUN)
	var sea := _sea if _sea.x >= 0 else _home + Vector2i(0, 8)
	_sailing(_v.barge, r0, r1, _ports.dock, now, 0.45)
	_docked(_v.docked, _ports.dock, Vessel.ST_LOADING)
	_sailing(_v.rival, r1, r0, _ports.dock0, now, 0.75)
	_sailing(_v.ship, sea + Vector2i(10, 2), sea + Vector2i(-3, 0), _ports.harbour, now, 0.55)
	_sailing(_v.sea_plane, sea + Vector2i(-30, -6), sea + Vector2i(30, -6), _ports.air2, now, 0.5)
	_sailing(_v.plane, _home + Vector2i(-40, -3), _home + Vector2i(40, -3), _ports.air2, now, 0.5)
	_docked(_v.parked, _ports.air, Vessel.ST_LOADING)
	_tr.arrivals = [{"id": 7001, "pid": 0, "n": 6, "port": _ports.harbour, "tile": _tr.ports[_ports.harbour].land,
		"t1": now + DT.ARRIVE_TICKS / 3}]

func _sailing(v: Dictionary, a: Vector2i, b: Vector2i, to: int, now: int, f: float) -> void:
	v.pts = [a, b]
	v.st = Vessel.ST_SAILING
	v.at = 0
	v.to = to
	Vessel.forget(v)
	var lt := Vessel.leg_ticks(v)
	v.t0 = now - int(float(lt) * f)
	v.t1 = int(v.t0) + lt

func _docked(v: Dictionary, port_id: int, st: int) -> void:
	v.pts = [_tr.ports[port_id].berth]
	v.st = st
	v.at = port_id
	v.to = 0
	v.t1 = Vessel.FAR
	Vessel.forget(v)

func _hero_to(s, t: Vector2i) -> void:
	s.hero_x = t.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

# --- perf ------------------------------------------------------------------------------------------------

## A B A B: 0 vessels, 50 on screen, 0, 50. Each phase: PERF_WARM frames, then PERF_N measured.
func _perf(s, frame_us: int) -> bool:
	var n := 50 if _pf % 2 == 1 else 0
	if _pf_k == 0:
		if n == 50:
			_bench_on(s)
		else:
			VesselLayer.transport_override = _empty
	_pf_k += 1
	if n == 50:
		_bench_turn(s)
	if _pf_k > PERF_WARM:
		var ly = _layer()
		_wall.append(frame_us)
		_lay.append(int(ly.last_usec) if n == 50 else 0)
	if _pf_k >= PERF_WARM + PERF_N:
		_win_print(n)
		_pf += 1
		_pf_k = 0
		_wall.clear()
		_lay.clear()
		if _pf >= PERF_WINDOWS:
			var m0 := _mean(_meds[0])
			var m50 := _mean(_meds[50])
			print("VESSEL PERF loss_pct=%.2f (med 0: %.0f us, med 50: %.0f us; shown %d; layer share of the 50-frame %.2f%%)" % [
				(m50 / maxf(1.0, m0) - 1.0) * 100.0, m0, m50, int(_layer().shown_count), _mean(_lmeds) / maxf(1.0, m50) * 100.0])
			return true
	return false

## 50 vessels on a 10 x 5 grid round my hero (all on a 1280x720 1x screen): barges, ships, planes, short legs.
func _bench_on(s) -> void:
	var tr = Transport.new()
	var h := Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)
	var p: int = tr.add_port(s, 0, DT.P_DOCK, 0, h, h)
	_bench.clear()
	for i in 50:
		var kind: int = [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE][i % 3]
		var a := h + Vector2i(-15 + (i % 10) * 3, -8 + (i / 10) * 4)
		var v := Vessel.make(tr._new_id(), i % 2, kind, 0, 0, a, int(s.tick))
		tr.vessels[int(v.id)] = v
		_sailing(v, a, a + Vector2i(4, 1), p, int(s.tick), float(i % 7) / 7.0)
		_bench.append(v)
	VesselLayer.transport_override = tr

## Turn each bench vessel round at the end of its leg (so they keep moving on screen).
func _bench_turn(s) -> void:
	var now := int(s.tick)
	for v: Dictionary in _bench:
		if now >= int(v.t1):
			var a: Vector2i = v.pts[1]
			var b: Vector2i = v.pts[0]
			_sailing(v, a, b, int(v.to), now, 0.0)

func _win_print(n: int) -> void:
	var w := Array(_wall)
	w.sort()
	var l := Array(_lay)
	l.sort()
	var med := int(w[w.size() / 2]) if not w.is_empty() else -1
	var p95 := int(w[int(w.size() * 0.95)]) if not w.is_empty() else -1
	_meds[n].append(float(med))
	if n == 50 and not l.is_empty():
		_lmeds.append(float(l[l.size() / 2]))
	print("VESSEL PERF n=%d frames=%d med_us=%d p95_us=%d layer_med_us=%d layer_max_us=%d" % [n, w.size(), med, p95,
		int(l[l.size() / 2]) if not l.is_empty() else -1, int(l[l.size() - 1]) if not l.is_empty() else -1])

func _mean(a: Array) -> float:
	var t := 0.0
	for x in a:
		t += float(x)
	return t / maxf(1.0, float(a.size()))

# --- shots -----------------------------------------------------------------------------------------------

func _done() -> bool:
	var ly = _layer()
	if ly != null:
		print("VESSEL SHOT done: fails %d, pool %d, work_frames %d, worst_usec %d" % [_fails, ly.pool_size(), ly.work_frames, ly.worst_usec])
	else:
		print("VESSEL SHOT done: fails %d" % _fails)
	return true

func _next() -> void:
	_step += 1
	_t = 0.0

func _fail(msg: String) -> void:
	_fails += 1
	print("VESSEL FAIL " + msg)

func _screen_of(v: Dictionary) -> Vector2:
	var ly = _layer()
	var n = ly.node_of(int(v.id)) if ly != null else null
	if n == null:
		_fail("vessel %d (%s) not drawn" % [int(v.id), DT.vdef(int(v.kind)).get("name", "?")])
		return root.get_visible_rect().size * 0.5
	return (n as Node2D).get_global_transform_with_canvas().origin

func _hover_at(v: Dictionary, off: Vector2) -> void:
	main.mouse_override = _screen_of(v) + off * float(main.zoom)

func _hover_shot(nm: String, v: Dictionary) -> void:
	var ly = _layer()
	var txt: String = ly.hover_text() if ly != null else ""
	print("VESSEL HOVER %s %s" % [nm, txt.replace("\n", " | ")])
	if txt == "":
		_fail("no card over %s (vessel %d)" % [nm, int(v.id)])
	_shot(nm)
	_crop(nm + "_crop", main.mouse_override, Vector2i(320, 160), 2)

func _shot(nm: String) -> void:
	if _tr != null and (VesselLayer.transport_override != null or VesselLayer.transport_of(main.sim) != _tr):
		_fail("%s: the layer is not reading main.sim.transport (override %s)" % [nm, VesselLayer.transport_override])
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(nm + ".png")
	img.save_png(p)
	print("VESSEL SHOT %s %s" % [p, img.get_size()])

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
	print("VESSEL SHOT %s %s" % [p, r.get_size()])
