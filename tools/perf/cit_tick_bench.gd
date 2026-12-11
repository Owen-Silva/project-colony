extends SceneTree
## Citizens-on N=1 sim tick bench (lane cit-perf-0110, 2026-12-10). One fresh sim per process: seed 77, Chill,
## Sim.citizens_new_worlds = true (as a new world in the real game), warmed WARM ticks, then two timed windows:
##   early  EARLY ticks straight after the warm-up (the goal_bench window: a young colony)
##   mid    MID ticks after that (the same colony a few game minutes on)
## Each window prints avg ms per tick and its ratio to calibrate() (the perf gate's calibration loop, timed just before),
## plus a census (colonists, buildings, state hash at the end) so an A/B can tell a cost change from a workload change.
## Only uses Sim APIs that exist on main v0.1.9 too, so tools/cloud_cit_perf.sh copies it into other trees unchanged.
## Lines: "CITBENCH <window> avg_ms=<x> ratio=<r> cal_ms=<c>", "CITBENCH census colonists=<n> buildings=<b> hash=<h>".
## Usage: <godot> --headless --path . -s tools/perf/cit_tick_bench.gd [-- --warm=600 --early=3000 --mid=9000 --cit=on]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const CitHost = preload("res://sim/citizens/host_colony.gd")

var WARM := 600
var EARLY := 3000
var MID := 9000
var CIT := true
var PROF := false
var MODE := -1

static func calibrate() -> float:   # copy of tests/test_perf_gate.gd calibrate()
	var t0 := Time.get_ticks_usec()
	var d := {}
	var a: Array = []
	var acc := 0.0
	for i in 20000:
		var h := (i * 1597334677) ^ (i >> 3)
		h = (h ^ (h >> 13)) & 0xffff
		d[h & 1023] = h
		a.append(float(h) * 0.5)
		acc += sqrt(float(h)) * 0.01 + sin(float(i) * 0.001)
	for i in a.size():
		acc += a[i] * 0.0001 + float(d.get(i & 1023, 0))
	if acc < -1.0:
		print(acc)
	return (Time.get_ticks_usec() - t0) / 1000.0

func _cal() -> float:   # best of 3: one spike should not move the ratio
	var best := INF
	for i in 3:
		best = minf(best, calibrate())
	return best

func _window(s, name: String, n: int) -> void:
	var c := _cal()
	var t0 := Time.get_ticks_usec()
	for i in n:
		s.step()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / n
	print("CITBENCH %s avg_ms=%.5f ratio=%.5f cal_ms=%.2f" % [name, ms, ms / c, c])

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--warm="):
			WARM = a.substr(7).to_int()
		elif a.begins_with("--early="):
			EARLY = a.substr(8).to_int()
		elif a.begins_with("--mid="):
			MID = a.substr(6).to_int()
		elif a == "--prof":
			PROF = true
		elif a.begins_with("--cit="):
			CIT = a.substr(6) == "on"
		elif a.begins_with("--mode="):
			MODE = a.substr(7).to_int()
	Sim.citizens_new_worlds = CIT
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	if MODE >= 0 and s.colony.cit != null:
		s.colony.cit.set("idle_mode", MODE)   # lane cit-idle3: --mode=N ablation (a tree without the setting ignores it)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in WARM:
		s.step()
	if PROF:
		Sim.prof_on = true
		Colony.prof_on = true
		CitHost.prof_on = true
		CitHost.prof_clock = Time.get_ticks_usec
		_prof_window(s, "early", EARLY)
		_prof_window(s, "mid", MID)
	else:
		_window(s, "early", EARLY)
		_window(s, "mid", MID)
	var col = s.colony
	var nc = col.get("colonists")
	print("CITBENCH census cit=%s colonists=%d buildings=%d hash=%d" % ["on" if col.cit != null else "off",
		nc.size() if nc is Array else -1, col.buildings.size(), s.state_hash()])
	quit()

## --prof: the sim's own profiling hooks on (Sim, Colony, citizens host; all exist on main v0.1.9), summed per window and
## printed as avg usec per tick per slot. Attribution only: the hooks cost time themselves, so compare prof to prof.
## "CITPROF <window> sim=<7 slots> colony=<4 slots> cit=<first 5 slots> total_us=<x>"
func _prof_window(s, name: String, n: int) -> void:
	var ss := PackedInt64Array(); ss.resize(7)
	var cs := PackedInt64Array(); cs.resize(4)
	var hs := PackedInt64Array(); hs.resize(5)
	var tot := 0
	var hostobj = s.colony.get("cit_host")
	var cobj = hostobj.get("cit") if hostobj != null else null
	var cprof = cobj.get("prof") if cobj != null else null   # lane cit-perf-2: citizens.step parts (lane tree only)
	if cprof is PackedInt64Array:
		cprof.fill(0)
		cobj.set("prof", cprof)
	var pl = cobj.get("planner") if cobj != null else null
	var pprof = pl.get("prof") if pl != null else null   # lane cit-perf-3: planner.step states (lane tree only)
	var w0 := 0
	var f0 := 0
	if pprof is PackedInt64Array:
		pprof.fill(0)
		pl.set("prof", pprof)
		w0 = int(pl.get("warm_calls"))
		f0 = int(pl.get("full_calls"))
	for i in n:
		for k in CitHost.prof.size():
			CitHost.prof[k] = 0
		var t0 := Time.get_ticks_usec()
		s.step()
		tot += Time.get_ticks_usec() - t0
		for k in 7:
			ss[k] += Sim.prof[k]
		for k in 4:
			cs[k] += Colony.prof[k]
		for k in 5:
			hs[k] += CitHost.prof[k]
	var f := func(a: PackedInt64Array) -> String:
		var o: PackedStringArray = []
		for x in a:
			o.append("%.2f" % (float(x) / n))
		return ",".join(o)
	print("CITPROF %s sim=%s colony=%s cit=%s total_us=%.2f" % [name, f.call(ss), f.call(cs), f.call(hs), float(tot) / n])
	if cprof is PackedInt64Array:
		var cp: PackedInt64Array = cobj.get("prof")
		print("CITSTEP %s pay=%.2f review=%.2f event=%.2f planner=%.2f siting=%.2f land=%.2f market=%.2f reviews_run=%d staff=%.2f"
			% [name, cp[0] / float(n), cp[1] / float(n), cp[2] / float(n), cp[3] / float(n), cp[4] / float(n),
			cp[5] / float(n), cp[6] / float(n), cp[7], cp[8] / float(n)])
	if pprof is PackedInt64Array:
		var pp: PackedInt64Array = pl.get("prof")
		print("CITPLAN %s start=%.2f collect=%.2f patch=%.2f scan=%.2f warm=%.2f full=%.2f scanned=%d searches=%d warm_calls=%d full_calls=%d"
			% [name, pp[0] / float(n), pp[1] / float(n), pp[2] / float(n), pp[3] / float(n), pp[4] / float(n),
			pp[5] / float(n), pp[6], pp[7], int(pl.get("warm_calls")) - w0, int(pl.get("full_calls")) - f0])
