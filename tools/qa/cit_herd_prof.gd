extends SceneTree
## Lane cit-idle-perf (2026-12-10): where the "sim tick cit" perf gate's time goes. Same world as
## tests/test_perf_gate.gd test_perf_gate_sim_tick_citizens: seed 77, Chill, citizens on, warmed WARM ticks, then WINS
## windows of WIN ticks (the gate times 3 rounds of 600 back to back and keeps the best).
##   --mode=plain  per window: avg usec per tick and its ratio to calibrate() (no hooks on)
##   --mode=prof   per window: the sim's prof slots (Sim, Colony, citizens host / step / planner) and, when the tree's
##                 sim files were wrapped by tools/qa/prof_wrap.py, the top functions by inclusive usec per tick
## Every window ends with a census (households, plans by kind and state, agent tasks, buildings, state hash) so an A/B
## can tell a cost change from a workload change.
## Lines: "HPLAIN w<k> us=<x> ratio=<r>", "HPROF w<k> ...", "HFN w<k> <us/tick> <calls> <name>", "HCENSUS w<k> ...".
## Usage: <godot> --headless --path . -s tools/qa/cit_herd_prof.gd -- --mode=plain|prof [--warm=600 --win=600 --wins=3 --top=45]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const CitHost = preload("res://sim/citizens/host_colony.gd")

var WARM := 600
var WIN := 600
var WINS := 3
var TOP := 45
var MODE := "plain"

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

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--warm="):
			WARM = a.substr(7).to_int()
		elif a.begins_with("--win="):
			WIN = a.substr(6).to_int()
		elif a.begins_with("--wins="):
			WINS = a.substr(7).to_int()
		elif a.begins_with("--top="):
			TOP = a.substr(6).to_int()
		elif a.begins_with("--mode="):
			MODE = a.substr(7)
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in WARM:
		s.step()
	_census(s, "warm")
	var pd = load("res://tools/qa/profd.gd") if ResourceLoader.exists("res://tools/qa/profd.gd") else null
	for w in WINS:
		var tag := "w%d" % w
		if MODE == "plain":
			var c := calibrate()
			var t0 := Time.get_ticks_usec()
			for i in WIN:
				s.step()
			var us := float(Time.get_ticks_usec() - t0) / WIN
			print("HPLAIN %s us=%.3f ratio=%.5f cal_ms=%.2f" % [tag, us, us / 1000.0 / c, c])
		else:
			_prof_window(s, tag, pd)
		_census(s, tag)
	quit()

func _prof_window(s, tag: String, pd) -> void:
	var ss := PackedInt64Array(); ss.resize(7)
	var cs := PackedInt64Array(); cs.resize(4)
	var hs := PackedInt64Array(); hs.resize(5)
	var hostobj = s.colony.get("cit_host")
	var cobj = hostobj.get("cit") if hostobj != null else null
	var cprof = cobj.get("prof") if cobj != null else null
	if cprof is PackedInt64Array:
		cprof.fill(0)
		cobj.set("prof", cprof)
	var pl = cobj.get("planner") if cobj != null else null
	var pprof = pl.get("prof") if pl != null else null
	if pprof is PackedInt64Array:
		pprof.fill(0)
		pl.set("prof", pprof)
	if pd != null:
		pd.reset()
	Sim.prof_on = true
	Colony.prof_on = true
	CitHost.prof_on = true
	CitHost.prof_clock = Time.get_ticks_usec
	var tot := 0
	for i in WIN:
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
	Sim.prof_on = false
	Colony.prof_on = false
	CitHost.prof_on = false
	var n := float(WIN)
	var f := func(a: PackedInt64Array) -> String:
		var o: PackedStringArray = []
		for x in a:
			o.append("%.2f" % (float(x) / n))
		return ",".join(o)
	print("HPROF %s total_us=%.2f sim=%s colony=%s host=%s" % [tag, float(tot) / n, f.call(ss), f.call(cs), f.call(hs)])
	if cprof is PackedInt64Array:
		var cp: PackedInt64Array = cobj.get("prof")
		print("HSTEP %s pay=%.2f review=%.2f event=%.2f planner=%.2f siting=%.2f land=%.2f market=%.2f reviews_run=%d staff=%.2f"
			% [tag, cp[0] / n, cp[1] / n, cp[2] / n, cp[3] / n, cp[4] / n, cp[5] / n, cp[6] / n, cp[7], cp[8] / n])
	if pprof is PackedInt64Array:
		var pp: PackedInt64Array = pl.get("prof")
		print("HPLAN %s start=%.2f collect=%.2f patch=%.2f scan=%.2f warm=%.2f full=%.2f scanned=%d searches=%d"
			% [tag, pp[0] / n, pp[1] / n, pp[2] / n, pp[3] / n, pp[4] / n, pp[5] / n, pp[6], pp[7]])
	if pd != null:
		var keys: Array = pd.us.keys()
		keys.sort_custom(func(a, b): return int(pd.us[a]) > int(pd.us[b]))
		for i in mini(TOP, keys.size()):
			var k = keys[i]
			print("HFN %s %9.3f %7d %s" % [tag, float(pd.us[k]) / n, int(pd.calls[k]), str(k)])

func _census(s, tag: String) -> void:
	var col = s.colony
	var tasks := {}
	for a in col.agents:
		var t: Dictionary = a.task
		var k := "%s:%s" % [str(t.get("k", "")), str(t.get("s", ""))]
		tasks[k] = int(tasks.get(k, 0)) + 1
	var plans := {}
	var nhh := 0
	var hostobj = col.get("cit_host")
	var cobj = hostobj.get("cit") if hostobj != null else null
	if cobj != null:
		var hh = cobj.hh
		for h in hh.ids():
			nhh += 1
			if int(hh.plan_state[h]) != 0:
				var pk := "%s/%d" % [str(hh.plan_kind[h]), int(hh.plan_state[h])]
				plans[pk] = int(plans.get(pk, 0)) + 1
	var tk: Array = tasks.keys()
	tk.sort()
	var to: PackedStringArray = []
	for k in tk:
		to.append("%s=%d" % [k, tasks[k]])
	var pk2: Array = plans.keys()
	pk2.sort()
	var po: PackedStringArray = []
	for k in pk2:
		po.append("%s=%d" % [k, plans[k]])
	print("HCENSUS %s tick=%d agents=%d hh=%d buildings=%d hash=%d plans=[%s] tasks=[%s]" % [tag, s.tick, col.agents.size(),
		nhh, col.buildings.size(), s.state_hash(), " ".join(po), " ".join(to)])
