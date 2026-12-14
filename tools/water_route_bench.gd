extends SceneTree
## Water route bench (lane v022-tr-water): sim/transport/water_route.gd on a painted 3000-tile channel (6 wide,
## grass banks, gen 1 world, no chunk loaded: every read is terrain_peek / the diff, the sim's cold case).
##   validate: a ~3000-tile zig-zag route (16 waypoints), --reps times each as a barge and as a ship.
##   plan:     --plans ship routes along the channel (~1900-2980 tiles), sliced with step(2000 us) like the UI,
##             warm (cache kept) and cold (cache cleared before each plan).
##   <godot> --headless --path . -s tools/water_route_bench.gd [-- --reps=100 --plans=20 --impl=new|ref --diag]
## --impl=ref benches the frozen round-1 module (tests/ref/water_route_v1.gd) so before/after run in one job.
## --diag also prints the costliest single work units (step_units(1), timed) per phase change, warm and cold:
##   "WATER DIAG <warm|cold> unit: phase A->B us N"
## Prints (one line each, parseable):
##   "WATER BENCH validate <barge|ship>: tiles T, length L, pts N, ms_per X, peeks_per P, result R"
##   "WATER BENCH plan <warm|cold>: plans N, found F, ms_per X, frames_per Y, worst_slice_ms W, units_per U"
##   "WATER BENCH setup: paint_ms X"

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const WaterRouteNew = preload("res://sim/transport/water_route.gd")
const WaterRouteRef = preload("res://tests/ref/water_route_v1.gd")

var WaterRoute = WaterRouteNew

const X0 := 1000
const Y0 := 5000
const L := 3000

func _initialize() -> void:
	var reps := 100
	var plans := 20
	var diag := false
	for arg in OS.get_cmdline_user_args():
		if arg == "--impl=ref":
			WaterRoute = WaterRouteRef
		elif arg == "--diag":
			diag = true
		if arg.begins_with("--reps="):
			reps = int(arg.substr(7))
		elif arg.begins_with("--plans="):
			plans = int(arg.substr(8))
	var t0 := Time.get_ticks_usec()
	var w = World.new(4242)
	_paint(w, X0 - 4, Y0 - 3, X0 + L + 4, Y0 + 8, Defs.Terrain.GRASS)
	_paint(w, X0, Y0, X0 + L, Y0 + 5, Defs.Terrain.WATER)
	print("WATER BENCH setup: impl %s, paint_ms %.1f" % ["ref" if WaterRoute == WaterRouteRef else "new",
		(Time.get_ticks_usec() - t0) / 1000.0])
	# validate
	var pts: Array = []
	for i: int in 16:
		pts.append(Vector2i(X0 + mini(200 * i, L), Y0 + (1 if i % 2 == 0 else 4)))
	var tiles: int = WaterRoute.tiles_of(pts).size()
	var length: int = WaterRoute.length_of(w, pts)
	for deep: bool in [false, true]:
		var r: int = WaterRoute.validate(w, pts, deep, 4000)
		var peeks: int = WaterRoute.last_peeks
		var t1 := Time.get_ticks_usec()
		for k: int in reps:
			r = WaterRoute.validate(w, pts, deep, 4000)
		var ms := (Time.get_ticks_usec() - t1) / 1000.0 / maxi(1, reps)
		print("WATER BENCH validate %s: tiles %d, length %d, pts %d, ms_per %.3f, peeks_per %d, result %d" % [
			"ship" if deep else "barge", tiles, length, pts.size(), ms, peeks, r])
	# plan
	for cold: bool in [false, true]:
		var found := 0
		var frames := 0
		var worst := 0
		var units := 0
		var t2 := Time.get_ticks_usec()
		for i: int in plans:
			if cold:
				WaterRoute.clear_cache(w)
			var a := Vector2i(X0 + 10 + 37 * i, Y0 + 2)
			var b := Vector2i(X0 + L - 10 - 13 * i, Y0 + 3)
			var p = WaterRoute.new(w, a, b, true, 3000)
			while true:
				var s0 := Time.get_ticks_usec()
				var fin: bool = p.step(2000)
				worst = maxi(worst, Time.get_ticks_usec() - s0)
				frames += 1
				if fin:
					break
			units += p.units
			if p.reason == WaterRoute.R_NONE and WaterRoute.validate(w, p.result, true, 3000) == WaterRoute.R_NONE:
				found += 1
			elif i < 3:
				print("WATER BENCH plan miss: %s -> %s reason %d" % [a, b, p.reason])
		var n := maxi(1, plans)
		print("WATER BENCH plan %s: plans %d, found %d, ms_per %.2f, frames_per %.1f, worst_slice_ms %.2f, units_per %d" % [
			"cold" if cold else "warm", plans, found, (Time.get_ticks_usec() - t2) / 1000.0 / n, float(frames) / n,
			worst / 1000.0, units / n])
	if diag:
		_diag(w, mini(plans, 4))
		if WaterRoute == WaterRouteNew:
			_diag_slices(w, plans)
	quit(0)

## The costliest single units (step_units(1)) by phase change, over a few plans, warm then cold.
func _diag(w, plans: int) -> void:
	for cold: bool in [false, true]:
		var top := {}            # "a->b" -> worst us
		var cnt := {}
		for i: int in plans:
			if cold:
				WaterRoute.clear_cache(w)
			var a := Vector2i(X0 + 10 + 37 * i, Y0 + 2)
			var b := Vector2i(X0 + L - 10 - 13 * i, Y0 + 3)
			var p = WaterRoute.new(w, a, b, true, 3000)
			while true:
				var ph0: int = p._phase
				var s0 := Time.get_ticks_usec()
				var fin: bool = p.step_units(1)
				var us := Time.get_ticks_usec() - s0
				var key := "%d->%d" % [ph0, -1 if fin else p._phase]
				top[key] = maxi(int(top.get(key, 0)), us)
				cnt[key] = int(cnt.get(key, 0)) + 1
				if fin:
					break
		var keys: Array = top.keys()
		keys.sort()
		for k: String in keys:
			print("WATER DIAG %s unit: phase %s us %d (units %d)" % ["cold" if cold else "warm", k, top[k], cnt[k]])

## step(2000) done by hand (the same loop) to see what ran past the budget: every slice over 2.2 ms with its last
## unit's time past the deadline and what that unit did (phase/_fs before -> after, ship windows, planner block
## snapshots and cache blocks it added), warm then cold; the 8 worst are printed.
func _diag_slices(w, plans: int) -> void:
	for cold: bool in [false, true]:
		var over: Array = []
		var slices := 0
		for i: int in plans:
			if cold:
				WaterRoute.clear_cache(w)
			var a := Vector2i(X0 + 10 + 37 * i, Y0 + 2)
			var b := Vector2i(X0 + L - 10 - 13 * i, Y0 + 3)
			var p = WaterRoute.new(w, a, b, true, 3000)
			while not p.done:
				var t0 := Time.get_ticks_usec()
				p._dl = t0 + 2000
				var last := ""
				var lu := 0
				while not p.done:
					var ph: int = p._phase
					var fs: int = p._fs
					var sl: int = p._sl.size()
					var ne: int = p._E.size()
					var nb: int = p._c.blk.size() if p._c != null else 0
					var u0 := Time.get_ticks_usec()
					p._unit()
					var u1 := Time.get_ticks_usec()
					var nb2: int = p._c.blk.size() if p._c != null else 0
					last = "%d/%d->%d/%d sl+%d E+%d blk+%d" % [ph, fs, p._phase, p._fs, p._sl.size() - sl,
						p._E.size() - ne, nb2 - nb]
					lu = u1 - maxi(u0, t0 + 2000)
					if u1 - t0 >= 2000:
						break
				p._dl = 0
				slices += 1
				var tot := Time.get_ticks_usec() - t0
				if tot > 2200:
					over.append([tot, lu, last])
		over.sort_custom(func(x, y): return x[0] > y[0])
		print("WATER DIAG %s slices: %d, over 2.2 ms: %d" % ["cold" if cold else "warm", slices, over.size()])
		for k: int in mini(8, over.size()):
			print("WATER DIAG %s slow slice: us %d, last unit past deadline us %d, %s" % ["cold" if cold else "warm",
				over[k][0], over[k][1], over[k][2]])

static func _paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.set_tile(Defs.wrap_x(x), y, terr)
