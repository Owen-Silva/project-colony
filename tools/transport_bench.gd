extends SceneTree
## Lane v023-k: frame-time bench of a busy port world in the REAL game (main.tscn, 1280x720, vsync off, max_fps 0).
## Player 0 (single player, --seed) builds through real sim commands while the sim is paused and stepped by hand:
## host cheats (sandbox, instant, the transport tech, gives), three harbours on one water, three airports, a Storage
## beside every port (so ports load from stock), then lines: two cargo-ship lines, a river-barge line (between two
## harbours, else two docks) and three cargo-plane lines, with goods and fuel in stock so they keep moving. The sim is
## fast-forwarded WARM_TICKS, unpaused at 1x with the camera at home (zoom ZOOM), and frames are timed in WINDOWS
## windows of FRAMES frames after WARM_FRAMES warm-up frames. Frame = wall time between SceneTree _process calls.
## Prints "TBENCH BUILD ..." / "TBENCH LINE ..." lines, "TBENCH window k med_us=.. p95_us=.. moving=.." per window and
##   TBENCH result med_us=<median of the window medians> p95_us=.. fps=.. ports=.. lines=.. vessels=.. moving_mean=..
## or "TBENCH FAIL <why>". tools/cloud_transport_bench.sh runs it on a base tree and the tip, interleaved.
## Usage: <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/transport_bench.gd -- --no-title
##   [--seed=11] [--frames=600] [--windows=3]

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const TLines = preload("res://sim/transport/lines.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const FAR_CURSOR := Vector2(-4000, -4000)
const WARM_TICKS := 1800          # 60 s of sim before timing, so vessels are spread along their routes
const WARM_FRAMES := 120
const ZOOM := 0.5
const MAX_ROUTES := 48
const PAIR_MIN := 24

var main
var s
var _t := 0.0
var _step := 0
var _prev_us := 0
var _frames := 600
var _windows := 3
var _k := 0
var _win: Array = []
var _moving: Array = []
var _meds: Array = []
var _p95s: Array = []
var _all_mov: Array = []
var lay := {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			_frames = maxi(60, int(a.substr(9)))
		elif a.begins_with("--windows="):
			_windows = maxi(1, int(a.substr(10)))
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	var now := Time.get_ticks_usec()
	var frame_us := now - _prev_us if _prev_us > 0 else 0
	_prev_us = now
	match _step:
		0:
			if _t > 3.0:
				s = main.sim
				root.gui_disable_input = true
				main.mouse_override = FAR_CURSOR
				main.set_hand("")
				Engine.max_fps = 0
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
				s.paused = true
				var t0 := Time.get_ticks_msec()
				var why := _build()
				if why != "":
					print("TBENCH FAIL " + why)
					quit(1)
					return true
				_run(WARM_TICKS)
				print("TBENCH BUILD done in %d ms at tick %d: %s" % [Time.get_ticks_msec() - t0, int(s.tick), _count_line()])
				main._set_zoom(ZOOM)
				s.paused = false
				_step = 1
				_k = 0
		1:
			_k += 1
			if _k > WARM_FRAMES:
				_win.append(frame_us)
				_moving.append(_moving_now())
			if _k >= WARM_FRAMES + _frames:
				_close_window()
				_k = WARM_FRAMES     # the next window starts at once
				if _meds.size() >= _windows:
					_result()
					quit(0)
					return true
	return false

# --- the world ---------------------------------------------------------------------------------------------------------

## Builds the port world; "" or why it could not.
func _build() -> String:
	_cheat("sandbox", ["on"])
	_cheat("instant", ["on"])
	for id in ["boatbuilding", "seafaring", "aviation"]:
		_cheat("unlock_tech", [id])
	_run(2)
	# harbours: a pair joined by a ship route, then a third on the same water
	var spots := _spots("harbour").slice(0, 400)
	if not _pick_pair(spots):
		return "no two harbours on one water joined by a ship route (%d spots)" % spots.size()
	for k in ["h1", "h2"]:
		if not _place_port("harbour", lay[k]):
			return "harbour %s did not become a port" % k
	for sp in spots:
		if Vessel.leg_len(sp[1], lay.h1b) < PAIR_MIN or Vessel.leg_len(sp[1], lay.h2b) < PAIR_MIN:
			continue
		if s.placement_error_for("harbour", sp[0].x, sp[0].y, 0) != "":
			continue
		var pts := _route(lay.h2b, sp[1], DT.V_SHIP)
		if pts.is_empty():
			continue
		lay["h3"] = sp[0]
		lay["h3b"] = sp[1]
		lay["ship2"] = pts
		break
	if lay.has("h3") and not _place_port("harbour", lay.h3):
		lay.erase("h3")
	# airports
	var home: Vector2i = s.colony.home
	var from := home
	for k in ["a1", "a2", "a3"]:
		var spot := _runway(from, 12 if k == "a1" else 30)
		if spot.x < 0:
			return "no airport spot for %s" % k
		if not _place_port("airport", spot):
			return "airport %s did not become a port" % k
		lay[k] = spot
		from = spot
	# a Storage beside every port, so each loads from and unloads into stock
	for p in s.transport.ports_of(0):
		_store_near(p.land)
	_run(2)
	# lines
	var hs := _ports(DT.P_HARBOUR)
	var as_ := _ports(DT.P_AIRPORT)
	_line(hs[0], hs[1], DT.V_SHIP, ["logs", "stone"], lay.ship, 2)   # 2 ships + 2 barges fill a harbour's 4 berths
	if hs.size() > 2:
		_line(hs[1], hs[2], DT.V_SHIP, ["planks", "food"], lay.ship2, 2)
	_barge_line(hs)
	_line(as_[0], as_[1], DT.V_CARGO_PLANE, ["bread", "wool"], [], 3)
	_line(as_[1], as_[2], DT.V_CARGO_PLANE, ["bread", "wool"], [], 3)
	_line(as_[2], as_[0], DT.V_CARGO_PLANE, ["bread", "wool"], [], 3)
	if s.transport.lines_of(0).size() < 4:
		return "only %d lines opened" % s.transport.lines_of(0).size()
	# freight and fuel, so the lines keep moving
	for g in [["logs", 300], ["stone", 200], ["planks", 150], ["food", 150], ["bread", 150], ["wool", 120],
			["fuel", 200]]:
		_cheat("give", g)
	_run(2)
	return ""

## A barge line between two harbours that a barge can sail between, else between two docks placed for it.
func _barge_line(hs: Array) -> void:
	for i in hs.size():
		for j in range(i + 1, hs.size()):
			var pts := _route(hs[i].berth, hs[j].berth, DT.V_BARGE)
			if not pts.is_empty():
				_line(hs[i], hs[j], DT.V_BARGE, ["logs", "stone"], pts, 2)
				return
	var spots := _spots("dock").slice(0, 300)
	var tries := 0
	for a in spots:
		for b in spots:
			if tries >= MAX_ROUTES:
				print("TBENCH LINE barge: none (no dock pair a barge can sail between)")
				return
			if int(b[2]) != int(a[2]) or Vessel.leg_len(a[1], b[1]) < PAIR_MIN:
				continue
			tries += 1
			var pts := _route(a[1], b[1], DT.V_BARGE)
			if pts.is_empty():
				continue
			if not _place_port("dock", a[0]) or s.placement_error_for("dock", b[0].x, b[0].y, 0) != "" \
					or not _place_port("dock", b[0]):
				print("TBENCH LINE barge: none (docks did not place)")
				return
			var ds := _ports(DT.P_DOCK)
			_store_near(ds[0].land)
			_store_near(ds[1].land)
			_run(2)
			_line(ds[0], ds[1], DT.V_BARGE, ["logs", "stone"], _route(ds[0].berth, ds[1].berth, DT.V_BARGE), 2)
			return
	print("TBENCH LINE barge: none (no dock pair a barge can sail between)")

## Opens a line of n vessels (their cost given first) and says whether it opened.
func _line(a: Dictionary, b: Dictionary, vk: int, res: Array, pts: Array, n: int) -> void:
	for c in DT.vdef(vk).get("cost", []):
		_cheat("give", [Defs.RES_NAMES[int(c[0])], int(c[1]) * n])
	_run(1)
	var ri: Array = []
	for r in res:
		ri.append(Defs.res_index(r))
	var before: int = s.transport.lines_of(0).size()
	_send(Commands.line(0, int(a.id), int(b.id), vk, ri, 2, _wire(pts), n), 0)
	_run(2)
	var ok: bool = s.transport.lines_of(0).size() > before
	print("TBENCH LINE %s %d->%d n=%d %s" % [DT.vdef(vk).get("name", "?"), int(a.id), int(b.id), n,
		"open" if ok else "refused (reason %d)" % int(s.transport.last_reason)])

func _place_port(kind: String, at: Vector2i) -> bool:
	var n: int = s.transport.ports_of(0).size() if s.transport != null else 0
	_send(Commands.place(0, kind, at.x, at.y), 0)
	_run(2)
	var ok: bool = s.transport != null and s.transport.ports_of(0).size() > n
	print("TBENCH BUILD %s at %s %s" % [kind, str(at), "ok" if ok else "FAILED"])
	return ok

func _store_near(land: Vector2i) -> void:
	for r in range(2, 12):
		for p in _ring(land, r):
			if s.placement_error_for("storage", p.x, p.y, 0) == "":
				_send(Commands.place(0, "storage", p.x, p.y), 0)
				_run(1)
				return

func _pick_pair(spots: Array) -> bool:
	var tries := 0
	for a in spots:
		var per := 0
		for b in spots:
			if tries >= MAX_ROUTES or per >= 6:
				break
			if int(b[2]) != int(a[2]) or Vessel.leg_len(a[1], b[1]) < PAIR_MIN:
				continue
			if absi(Defs.wrap_dx(b[0].x, a[0].x)) < 6 and absi(b[0].y - a[0].y) < 6:
				continue
			tries += 1
			per += 1
			var pts := _route(a[1], b[1], DT.V_SHIP)
			if pts.is_empty():
				continue
			lay["h1"] = a[0]
			lay["h1b"] = a[1]
			lay["h2"] = b[0]
			lay["h2b"] = b[1]
			lay["ship"] = pts
			return true
	return false

## A planned water route a -> b that the sim accepts for vessel kind vk, [] when none.
func _route(a: Vector2i, b: Vector2i, vk: int) -> Array:
	var vd := DT.vdef(vk)
	var p = WaterRoute.plan(s.world, a, b, bool(vd.get("deep", false)), int(vd.get("range", 400)))
	if not p.done or p.result.size() < 2:
		return []
	var water = s.transport.water if s.transport != null else WaterRoute   # no Transport before the first port
	if TLines.check_route(s.world, water, vk, p.result) != TLines.R_OK:
		return []
	return p.result

## Every spot for a port of `kind` within building reach of home: [[top-left, berth, water body], ...], spots on a
## big body (the sea) first, nearest first within each group.
func _spots(kind: String) -> Array:
	var c = s.colony
	var sz: Vector2i = Defs.bdef(kind).size
	var big: Array = []
	var small: Array = []
	for r in range(3, Defs.COLONY_RADIUS + 4):
		for p in _ring(c.home, r):
			if not _near_water(p, sz) or s.placement_error_for(kind, p.x, p.y, 0) != "":
				continue
			var ts: Dictionary = c.transport_site(kind, p.x, p.y)
			if String(ts.e) != "":
				continue
			var body: int = WaterRoute.component_of(s.world, ts.berth)
			if body == WaterRoute.BIG_BODY:
				big.append([p, ts.berth, body])
			else:
				small.append([p, ts.berth, body])
	return big + small

func _runway(center: Vector2i, rmin: int) -> Vector2i:
	for r in range(rmin, rmin + 120):
		for p in _ring(center, r):
			if s.placement_error_for("airport", p.x, p.y, 0) == "":
				return p
	return Vector2i(-1, -1)

func _ring(c: Vector2i, r: int) -> Array:
	var out: Array = []
	for dx in range(-r, r + 1):
		out.append(Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y - r))
		out.append(Vector2i(posmod(c.x + dx, Defs.WORLD_W), c.y + r))
	for dy in range(-r + 1, r):
		out.append(Vector2i(posmod(c.x - r, Defs.WORLD_W), c.y + dy))
		out.append(Vector2i(posmod(c.x + r, Defs.WORLD_W), c.y + dy))
	var keep: Array = []
	for p in out:
		if p.y >= 2 and p.y < Defs.WORLD_H - 16:
			keep.append(p)
	return keep

func _near_water(p: Vector2i, sz: Vector2i) -> bool:
	var w = s.world
	var W := Defs.Terrain.WATER
	return w.tile(p.x + sz.x / 2, p.y - 1) == W or w.tile(p.x + sz.x / 2, p.y + sz.y) == W \
		or w.tile(p.x - 1, p.y + sz.y / 2) == W or w.tile(p.x + sz.x, p.y + sz.y / 2) == W

func _ports(k: int) -> Array:
	var out: Array = []
	for p in s.transport.ports_of(0):
		if int(p.kind) == k:
			out.append(p)
	return out

# --- commands and stepping -------------------------------------------------------------------------------------------

func _cheat(name: String, args: Array) -> void:
	_send(Commands.cheat(0, name, args), -1)

func _send(cmd: Dictionary, by: int) -> void:
	cmd["tick"] = s.tick
	cmd["by"] = by
	s.enqueue_net(cmd)

func _run(n: int) -> void:
	for i in n:
		s.step()

func _wire(pts: Array) -> Array:
	var o: Array = []
	for q in pts:
		o.append([int(q.x), int(q.y)])
	return o

# --- timing ----------------------------------------------------------------------------------------------------------

func _moving_now() -> int:
	var n := 0
	if s.transport != null:
		for v in s.transport.vessels.values():
			n += 1 if int(v.st) == Vessel.ST_SAILING else 0
	return n

func _close_window() -> void:
	var w := _win.duplicate()
	w.sort()
	var med := int(w[w.size() / 2])
	var p95 := int(w[int(w.size() * 0.95)])
	var mov := _mean(_moving)
	_meds.append(med)
	_p95s.append(p95)
	_all_mov.append(mov)
	print("TBENCH window %d frames=%d med_us=%d p95_us=%d moving=%.1f" % [_meds.size(), w.size(), med, p95, mov])
	_win.clear()
	_moving.clear()

func _result() -> void:
	var m := _meds.duplicate()
	m.sort()
	var p := _p95s.duplicate()
	p.sort()
	var med := int(m[m.size() / 2])
	print("TBENCH result med_us=%d p95_us=%d fps=%.1f %s moving_mean=%.1f" % [med, int(p[p.size() / 2]),
		1000000.0 / maxf(1.0, float(med)), _count_line(), _mean(_all_mov)])

func _count_line() -> String:
	var by_kind := {}
	for v in s.transport.vessels.values():
		var nm := String(DT.vdef(int(v.kind)).get("name", "?")).to_lower().replace(" ", "_")
		by_kind[nm] = int(by_kind.get(nm, 0)) + 1
	var kinds: PackedStringArray = []
	for k in by_kind.keys():
		kinds.append("%s:%d" % [k, by_kind[k]])
	return "ports=%d lines=%d vessels=%d (%s)" % [s.transport.ports_of(0).size(), s.transport.lines_of(0).size(),
		s.transport.vessels.size(), ",".join(kinds)]

func _mean(a: Array) -> float:
	var t := 0.0
	for x in a:
		t += float(x)
	return t / maxf(1.0, float(a.size()))
