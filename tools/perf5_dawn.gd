extends SceneTree
## Lane perf5: the dawn burst (QA run 2, S2-1). The sandbox Developed town (Sandbox.setup_new "town", as
## tools/qa/soak.gd --sandbox=1), stepped --days game days with no player. Times every Sim.step; the ticks where the
## colony's shelter call drops (dawn, a storm's end: every sheltering colonist releases and thinks at once) print
## their usec, Colony.prof and, with the diagnosis wrappers applied (tools/p5prof.gd, PERF5_SUB=1), usec per sim
## function. The end: worst / p99 / mean tick, worst release tick, the state hash (equal base vs lane = same results).
## godot --headless --path . -s tools/perf5_dawn.gd [-- --seed=7 --days=3]

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Bench = preload("res://tools/perf5_bench.gd")

func _initialize() -> void:
	var sd := 7
	var days := 3
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			sd = int(a.split("=")[1])
		elif a.begins_with("--days="):
			days = int(a.split("=")[1])
	var tag := OS.get_environment("PERF5_TAG")
	var prof = null
	if OS.get_environment("PERF5_SUB") == "1" and ResourceLoader.exists("res://tools/p5prof.gd"):
		prof = load("res://tools/p5prof.gd")
		prof.on = true
		prof.add(0, 0)
	Colony.prof_on = true
	var s = Sim.new()
	s.new_game(sd & 0x7fffffff)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	var ticks := days * 30 * 600
	var us := PackedInt32Array()
	us.resize(ticks)
	var rel_worst := 0
	var t_start := Time.get_ticks_msec()
	for i in ticks:
		var call0: bool = s.colony.night_call
		var a0: PackedInt64Array = prof.acc.duplicate() if prof != null else PackedInt64Array()
		var u0 := Time.get_ticks_usec()
		s.step()
		var d := Time.get_ticks_usec() - u0
		us[i] = d
		if call0 and not s.colony.night_call or (i > 0 and d >= 8000):
			rel_worst = maxi(rel_worst, d) if call0 and not s.colony.night_call else rel_worst
			var sub := {}
			if prof != null:
				var a1: PackedInt64Array = prof.acc
				for k in a1.size():
					if a1[k] - a0[k] >= 100:
						sub[Bench.SUB_NAMES.get(k, str(k))] = a1[k] - a0[k]
			print("P5DAWN tag=%s tick=%d release=%s us=%d pop=%d col=%s sub=%s" % [tag, s.tick - 1,
				call0 and not s.colony.night_call, d, s.colony.population(), Array(Colony.prof), sub])
	var st: Dictionary = Bench._stats(us)
	print("P5DAWN end tag=%s seed=%d days=%d worst=%d t=%d p99=%d mean=%.2f release_worst=%d pop=%d hash=%d ms=%d" % [tag,
		sd, days, st.worst, st.worst_t, st.p99, st.mean, rel_worst, s.colony.population(), s.state_hash(),
		Time.get_ticks_msec() - t_start])
	quit(0)
