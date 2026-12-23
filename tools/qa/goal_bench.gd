extends SceneTree
## Goal cards sim cost (lane goal-cards-shots), headless, N=1 single player. For citizens off and on, a fresh sim (seed
## 77, Chill) is warmed WARM ticks, then TICKS ticks are timed with each goal case, interleaved REPS times:
##   none    no active goal (the sim skips the check)
##   food    "Full bellies" active (3 steps: 2 building counts, 1 produced)
##   power   "Power up" active (4 steps: 3 building counts, 1 produced; never met on a young colony = every check runs)
## Then the per-call cost of the pieces: Goals.check (the sim's every-30-ticks pass), offer() and the checklist's
## per-refresh reads (the UI's 0.25 s refresh), on the real colony and on its buildings list inflated to INFLATE refs.
## Lines: "GOAL BENCH <cit> <case> rep=<r> avg_tick_ms=<x> worst_tick_ms=<y>", "GOAL BENCH <cit> <case> mean
## avg_tick_ms=<x>", "GOAL BENCH call <what> buildings=<n> usec=<x>", then "GOAL BENCH DONE".
## Usage: <godot> --headless --path . -s tools/qa/goal_bench.gd [-- --ticks=3000 --reps=3]

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Goals = preload("res://sim/goals.gd")

var WARM := 600
var TICKS := 3000
var REPS := 3
const INFLATE := 1000
const CASES := ["none", "food", "power"]

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ticks="):
			TICKS = a.substr(8).to_int()
		elif a.begins_with("--reps="):
			REPS = a.substr(7).to_int()
	for cit in ["off", "on"]:
		var sums := {}
		for r in REPS:
			for kase in CASES:
				var res := _run(cit == "on", kase)
				sums[kase] = float(sums.get(kase, 0.0)) + res[0]
				print("GOAL BENCH %s %s rep=%d avg_tick_ms=%.4f worst_tick_ms=%.3f" % [cit, kase, r, res[0], res[1]])
		for kase in CASES:
			print("GOAL BENCH %s %s mean avg_tick_ms=%.4f" % [cit, kase, float(sums[kase]) / REPS])
	_calls()
	print("GOAL BENCH DONE")
	quit()

func _new_sim(cit: bool):
	Sim.citizens_new_worlds = cit
	var s = Sim.new()
	s.new_game(77)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in WARM:
		s.step()
	return s

## [avg ms per tick, worst ms per tick] over TICKS ticks with goal case `kase` active (re-set if it ever finishes).
func _run(cit: bool, kase: String) -> Array:
	var s = _new_sim(cit)
	var g = s.players[0].goals
	var tot := 0
	var worst := 0
	for i in TICKS:
		if kase != "none" and g.active != kase:
			g.active = kase
			g.steps = 0
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		tot += dt
		worst = maxi(worst, dt)
	return [tot / 1000.0 / TICKS, worst / 1000.0]

## Per-call cost of the goal pieces, on the real colony and with its buildings list inflated (a bench-only edit).
func _calls() -> void:
	var s = _new_sim(true)
	var c = s.colony
	var g = s.players[0].goals
	var real: Array = c.buildings.duplicate()
	_time_calls(c, g, "real")
	if not real.is_empty():
		var big: Array = []
		while big.size() < INFLATE:
			big.append_array(real)
		c.buildings.assign(big.slice(0, INFLATE))
		c._bld_changed()
		_time_calls(c, g, "inflated")
		c.buildings.assign(real)
		c._bld_changed()
	else:
		print("GOAL BENCH call inflated SKIP no buildings")

func _time_calls(c, g, tag: String) -> void:
	var n := 200
	var nb: int = c.buildings.size()
	# the sim's pass: "power" never met here, so every step is checked each call
	var t0 := Time.get_ticks_usec()
	for i in n:
		g.active = "power"
		g.steps = 0
		g.check(c)
	print("GOAL BENCH call check(power) %s buildings=%d usec=%.1f" % [tag, nb, float(Time.get_ticks_usec() - t0) / n])
	# the strip's refresh: offer()
	g.active = ""
	g.steps = 0
	t0 = Time.get_ticks_usec()
	for i in n:
		g.offer(c, 0)
	print("GOAL BENCH call offer %s buildings=%d usec=%.1f" % [tag, nb, float(Time.get_ticks_usec() - t0) / n])
	# the checklist's refresh (ui/goal_cards.gd refresh's signature): g.checklist (one pass over the buildings,
	# lane goal-cards-2); before that, is_met + step_progress for each step
	g.active = "power"
	t0 = Time.get_ticks_usec()
	for i in n:
		g.checklist(c)
	print("GOAL BENCH call checklist_sig %s buildings=%d usec=%.1f" % [tag, nb, float(Time.get_ticks_usec() - t0) / n])
	g.active = ""
	g.steps = 0
