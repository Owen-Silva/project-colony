extends SceneTree
## Lane cit-warm3: what the citizens-step spikes and the landing step are made of. A citizens-on world per seed x
## difficulty (as tools/cit_warm_ab.gd), timed by HostColony's and Sim's own probes (prof_on + prof_clock: the sim never
## reads either; main has both), so the same script runs on base and lane (tools/cloud_cit_warm_probe.sh). Prints
##   CWPSTEP  the first --first steps and every step whose citizens part is over --spike usec: citizens usec (slots 0 + 3),
##            whole sim step, landing, cit.step, cit_place, full check, chunks generated and relabels in the whole sim step
##   CWPSIM   with each CWPSTEP: Sim.prof's parts of that step (usec) and its slowest command
##   CWPSUM   citizens steps over --spike (count, usec sum, worst), whole sim steps over --spike (count, worst), end hash,
##            chunks generated
##   godot --headless --path . -s tools/cit_warm_probe.gd -- [--seeds=1] [--diffs=1] [--minutes=30] [--spike=1500]
##     [--first=4] [--tag=x]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const TICKS_MIN := Defs.TICK_RATE * 60

func _init() -> void:
	var opt := {"seeds": "1", "diffs": "1", "minutes": 30, "spike": 1500, "first": 4, "tag": "x"}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--") and arg.contains("="):
			var k := arg.substr(2, arg.find("=") - 2)
			var v := arg.substr(arg.find("=") + 1)
			opt[k] = int(v) if v.is_valid_int() and k != "seeds" and k != "diffs" else v
	HostColony.prof_clock = func(): return Time.get_ticks_usec()
	for d in String(opt.diffs).split(","):
		for sd in _seeds(String(opt.seeds)):
			_run(sd, int(d), opt)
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

func _run(sd: int, diff: int, opt: Dictionary) -> void:
	var tag := "%s seed=%d diff=%d" % [opt.tag, sd, diff]
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(sd)
	Sim.citizens_new_worlds = was
	s.enqueue({"type": "difficulty", "tick": 0, "value": diff})
	var end: int = int(opt.minutes) * TICKS_MIN
	var spike: int = int(opt.spike)
	var w = s.colony.world
	var n_spike := 0
	var sum_spike := 0
	var worst := 0
	var worst_t := -1
	var n_wspike := 0
	var wworst := 0
	var wworst_t := -1
	HostColony.prof_on = true
	Sim.prof_on = true
	while s.tick < end:
		HostColony.prof.fill(0)
		var g0: int = w.gen_count
		var l0: int = Pathfind.relabels
		var t: int = s.tick
		var t0 := Time.get_ticks_usec()
		s.step()
		var step_us := Time.get_ticks_usec() - t0
		var us: int = int(HostColony.prof[0]) + int(HostColony.prof[3])
		if us > spike:
			n_spike += 1
			sum_spike += us
		if us > worst:
			worst = us
			worst_t = t
		if step_us > spike:
			n_wspike += 1
		if step_us > wworst:
			wworst = step_us
			wworst_t = t
		if us > spike or t < int(opt.first):
			print("CWPSTEP %s tick=%d usec=%d step=%d land=%d cit=%d place=%d full=%d gen=%d relab=%d" % [tag, t, us,
				step_us, HostColony.prof[3], HostColony.prof[0], HostColony.prof[2], HostColony.prof[8], int(w.gen_count) - g0,
				Pathfind.relabels - l0])
			print("CWPSIM %s tick=%d cmds=%d refresh=%d hero=%d clock=%d creatures=%d colony=%d rest=%d slowest_cmd=%s" % [
				tag, t, Sim.prof[0], Sim.prof[1], Sim.prof[2], Sim.prof[3], Sim.prof[4], Sim.prof[5], Sim.prof[6],
				Sim.prof_cmd.replace(" ", ":")])
	HostColony.prof_on = false
	Sim.prof_on = false
	print("CWPSUM %s spikes=%d spike_sum=%d worst=%d@%d step_spikes=%d step_worst=%d@%d end=%s chunks=%d" % [tag,
		n_spike, sum_spike, worst, worst_t, n_wspike, wworst, wworst_t, str(s.state_hash()), w.gen_count])
