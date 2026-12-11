extends SceneTree
## Lane cit-idle r2 perf census: the perf gate's citizens-on world (seed 77 Chill, citizens on), warmed 600 ticks, then
## 1800 ticks; after every tick it counts what each colonist is doing (walking a path, waiting, about to think, working,
## going) so an A/B can tell "more work being done" from "the same work done slower". Headless; runs on any tree.
##   godot --headless --path . -s tools/cit_idle_census.gd [-- --mode=N]
## --mode=N (lane cit-idle3): citizens.idle_mode for an ablation (a tree without the setting ignores it).
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

func _init() -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			s.colony.cit.set("idle_mode", a.substr(7).to_int())
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in 600:
		s.step()
	var cit = s.colony.cit
	var st0: Dictionary = cit.stats().duplicate()
	var c := {"pop": 0, "walk": 0, "wait": 0, "think": 0, "work": 0, "go": 0, "carry": 0}
	var kinds := {}
	var n := 1800
	for i in n:
		s.step()
		for a in s.colony.agents:
			c.pop += 1
			if a.carry >= 0:
				c.carry += 1
			if not a.path.is_empty():
				c.walk += 1
			elif a.wait > 0:
				c.wait += 1
			elif a.task.is_empty():
				c.think += 1
			elif a.task.get("w", false):
				c.work += 1
			else:
				c.go += 1
			var k := str(a.task.get("k", "-"))
			kinds[k] = int(kinds.get(k, 0)) + 1
	var st: Dictionary = cit.stats()
	var d := {}
	for k in ["reviews", "event_reviews", "job_changes"]:
		d[k] = int(st.get(k, 0)) - int(st0.get(k, 0))
	var o: PackedStringArray = []
	for k in c:
		o.append("%s=%.2f" % [k, float(c[k]) / n])
	var ko: PackedStringArray = []
	for k in kinds:
		ko.append("%s=%.2f" % [k, float(kinds[k]) / n])
	print("CENSUS per_tick %s d=%s" % [" ".join(o), d])
	print("CENSUS kinds %s" % " ".join(ko))
	print("CENSUS hash %d" % s.state_hash())
	quit()
