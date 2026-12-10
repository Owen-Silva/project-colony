extends SceneTree
## Lane cit-warm3 (from lanes cit-warm, cit-warm2): a citizens-on world per seed x difficulty for MINUTES game minutes (as tools/cit_harness.gd starts
## one: Sim.citizens_new_worlds on, the difficulty command at tick 0, no input), printing
##   CWAB tag=<t> seed=<s> diff=<d> q1=<hash> q2=<hash> q3=<hash> end=<hash> pop=<n> cit_worst=<usec>@<tick>
##   CWSPIKE tag=<t> seed=<s> diff=<d> tick=<n> usec=<n>      (every citizens step over --spike usec, default 1500)
## The citizens step = HostColony.prof slots 0 (cit.step + staff) + 3 (landing), timed by HostColony's own probe
## (prof_on + prof_clock: the sim never reads either; main has both). Hashes are Sim.state_hash at each quarter and
## the end, so base (origin/main) and lane can be compared line by line (tools/cloud_cit_warm_ab.sh).
##   godot --headless --path . -s tools/cit_warm_ab.gd -- [--seeds=1-3] [--diffs=0,1,2] [--minutes=30] [--tag=x]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const TICKS_MIN := Defs.TICK_RATE * 60

func _init() -> void:
	var opt := {"seeds": "1-3", "diffs": "0,1,2", "minutes": 30, "tag": "x", "spike": 1500}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="):
			var k := arg.substr(2, arg.find("=") - 2)
			var v := arg.substr(arg.find("=") + 1)
			opt[k] = int(v) if v.is_valid_int() and k != "seeds" and k != "diffs" else v
	HostColony.prof_clock = func(): return Time.get_ticks_usec()
	for d in String(opt.diffs).split(","):
		for seed in _seeds(String(opt.seeds)):
			_run(seed, int(d), int(opt.minutes), String(opt.tag), int(opt.spike))
	quit(0)

static func _seeds(spec: String) -> Array:
	var out: Array = []
	for part in spec.split(","):
		if part.contains("-"):
			for s in range(int(part.get_slice("-", 0)), int(part.get_slice("-", 1)) + 1):
				out.append(s)
		elif part != "":
			out.append(int(part))
	return out

func _run(seed: int, diff: int, minutes: int, tag: String, spike: int) -> void:
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(seed)
	Sim.citizens_new_worlds = was
	s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	var end: int = minutes * TICKS_MIN
	var qs := [end / 4, end / 2, end * 3 / 4]
	var hs := []
	var worst := 0
	var worst_t := -1
	HostColony.prof_on = true
	while s.tick < end:
		HostColony.prof.fill(0)
		var t: int = s.tick
		s.step()
		var us: int = int(HostColony.prof[0]) + int(HostColony.prof[3])
		if us > worst:
			worst = us
			worst_t = t
		if us > spike:
			print("CWSPIKE tag=%s seed=%d diff=%d tick=%d usec=%d" % [tag, seed, diff, t, us])
		if qs.has(s.tick):
			hs.append(str(s.state_hash()))
	HostColony.prof_on = false
	var pop: int = s.colony.agents.size()
	print("CWAB tag=%s seed=%d diff=%d q1=%s q2=%s q3=%s end=%s pop=%d cit_worst=%d@%d" % [tag, seed, diff,
		hs[0] if hs.size() > 0 else "-", hs[1] if hs.size() > 1 else "-", hs[2] if hs.size() > 2 else "-",
		str(s.state_hash()), pop, worst, worst_t])
