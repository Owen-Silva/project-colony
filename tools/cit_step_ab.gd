extends SceneTree
## Lane cit-perf: per-tick cost of the real Sim (Chill landing, no input) using only what main also has (Sim.prof), so
## one runner can time main and this lane with the same file (tools/cloud_cit_step_ab.sh). Per seed: Sim.step and
## slot 5 (colony.step + citizens) mean / p99 / p999 / worst usec, the 5 worst slot-5 ticks, the end state hash.
##   godot --headless --path . -s tools/cit_step_ab.gd -- [--seeds=1-3] [--minutes=30] [--cit=1] [--jobs=0|1] [--tag=x]
const Defs = preload("res://sim/defs.gd")
const SimScript = preload("res://sim/sim.gd")

var opt := {"seeds": "1-3", "minutes": 30, "cit": 1, "jobs": 0, "tag": "x"}   # jobs=1: wage jobs on (v022-storage)

func _init() -> void:
	for s in OS.get_cmdline_user_args():
		var kv := s.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and opt.has(kv[0]):
			opt[kv[0]] = kv[1] if kv[0] in ["seeds", "tag"] else int(kv[1])
	var ab := String(opt.seeds).split("-")
	SimScript.prof_on = true
	# A tree without wage jobs (e.g. main before v0.2.2) has no jobs_new_worlds: setting it would error in _init, quit()
	# never runs and Godot idles until the job timeout. Check the source and run jobs off there (printed, not silent).
	var hc_path := "res://sim/citizens/host_colony.gd"
	var has_jobs := FileAccess.get_file_as_string(hc_path).contains("static var jobs_new_worlds")
	if int(opt.jobs) == 1 and not has_jobs:
		print("CSAB tag=%s NOTE: this tree has no jobs_new_worlds, running jobs OFF" % opt.tag)
	for sd in range(int(ab[0]), int(ab[ab.size() - 1]) + 1):
		SimScript.citizens_new_worlds = int(opt.cit) == 1
		var jobs_on := false
		if has_jobs:
			load(hc_path).set("jobs_new_worlds", int(opt.jobs) == 1)
			jobs_on = load(hc_path).get("jobs_new_worlds") == true   # read back: the CSAB line shows what really ran
		var s = SimScript.new()
		s.new_game(sd)
		SimScript.citizens_new_worlds = false
		if has_jobs:
			load(hc_path).set("jobs_new_worlds", false)
		s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
		var end: int = int(opt.minutes) * 60 * Defs.TICK_RATE
		var step := PackedInt64Array()
		var col := PackedInt64Array()
		step.resize(end)
		col.resize(end)
		for i in end:
			var t0 := Time.get_ticks_usec()
			s.step()
			step[i] = Time.get_ticks_usec() - t0
			col[i] = SimScript.prof[5]
		var worst: Array = []
		for i in end:
			worst.append([col[i], i])
		worst.sort_custom(func(a, b): return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
		var top := PackedStringArray()
		for q in 5:
			top.append("%d@%d" % [worst[q][0], worst[q][1]])
		var pop: int = s.colony.agents.size()
		print("CSAB tag=%s seed=%d cit=%d jobs=%d step %s col %s top_col %s hash=%s pop=%d" % [opt.tag, sd,
			int(opt.cit), int(jobs_on), _stats(step), _stats(col), " ".join(top), str(s.state_hash()), pop])
	quit(0)

func _stats(v: PackedInt64Array) -> String:
	var n := v.size()
	var sum := 0
	for x in v:
		sum += x
	var srt := v.duplicate()
	srt.sort()
	return "mean=%.1f p99=%d p999=%d worst=%d" % [float(sum) / maxi(1, n), srt[mini(n - 1, n * 99 / 100)],
		srt[mini(n - 1, n * 999 / 1000)], srt[n - 1]]
