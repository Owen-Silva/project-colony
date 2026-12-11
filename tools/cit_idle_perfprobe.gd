extends SceneTree
## Lane cit-idle perf probe: the perf gate's citizens-on world (seed 77 Chill, citizens on), warmed 600 ticks, then
## 1800 ticks in rounds of 300: per round the ms per tick, people by job and by task kind, the review / job-change
## counters and the gather searches. Headless; runs on any tree (fields it lacks print as -1).
##   godot --headless --path . -s tools/cit_idle_perfprobe.gd

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

func _init() -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in 600:
		s.step()
	var cit = s.colony.cit
	for round in 6:
		var st0: Dictionary = cit.stats().duplicate()
		var t0 := Time.get_ticks_usec()
		for i in 300:
			s.step()
		var ms := (Time.get_ticks_usec() - t0) / 1000.0 / 300.0
		var st: Dictionary = cit.stats()
		var jobs := {}
		var tasks := {}
		for a in s.colony.agents:
			var j := str(a.get("job", -1))
			jobs[j] = int(jobs.get(j, 0)) + 1
			var tk = a.get("task", {})
			var kn := "none"
			if tk is Dictionary and not tk.is_empty():
				kn = "%s/%s" % [str(tk.get("k", "?")), str(tk.get("s", ""))]
			tasks[kn] = int(tasks.get(kn, 0)) + 1
		var d := {}
		for k in ["reviews", "event_reviews", "job_changes"]:
			d[k] = int(st.get(k, 0)) - int(st0.get(k, 0))
		var dry := -1
		if "_dry" in cit:
			dry = cit._dry.size()
		print("PPROBE t=%d ms=%.4f pop=%d d=%s dry=%d jobs=%s tasks=%s" % [s.tick, ms, s.colony.agents.size(), d, dry,
			jobs, tasks])
	print("PPROBE end hash %d" % s.state_hash())
	quit()
