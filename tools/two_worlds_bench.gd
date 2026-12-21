extends SceneTree
## Lane space-w0: what do several live worlds in ONE process cost next to one? TW_SIMS separate Sims (same seed, same
## bot-style towns, so the ideal is exactly N x one) are stepped in turn, one tick each, as a machine with that many
## awake planets would. A cache that belongs to "the last world asked about" shows up here as far more than N x.
## Runs on any tree that has the multiplayer sim (base and head of an A/B: tools/cloud_two_worlds_bench.sh).
##   godot --headless --path . -s tools/two_worlds_bench.gd    env: TW_SIMS (1) TW_POP (100 people per Sim)
##     TW_PLAYERS (2 towns per Sim) TW_SEED (77) TW_WARM (900 unmeasured ticks) TW_TICKS (2400 measured ones)
##     TW_PROF=1 (Sim.prof parts per round; adds timing cost)
## Lines (judge by these; a round = one tick of every Sim):
##   TW setup sims= pop= setup_ms=
##   TW round sims= n= avg_us= p95_us= max_us=
##   TW path  sims= find_us= check_us= finds= relabels= borders= reaches=   (per round; check_us is inside find_us)
##   TW prof  sims= <phase>=us/round ...       (TW_PROF=1 only)
##   TW end   sims= tick= same=1 hash=         (same=1: every Sim ended in the same state; the hash must not depend on
##                                              TW_SIMS, nor differ between base and head)

const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Town = preload("res://tools/bigtown_bench.gd")

func _init() -> void:
	var ns := _env_int("TW_SIMS", 1)
	var pop := _env_int("TW_POP", 100)
	var np := _env_int("TW_PLAYERS", 2)
	var t0 := Time.get_ticks_msec()
	var sims: Array = []
	for i in ns:
		var s = Sim.new()
		s.new_game(_env_int("TW_SEED", 77))
		for p in np - 1:
			if s.add_player("P%d" % (p + 1), "Free Folk", (p + 1) % 6) == null:
				print("TW no landing for player %d" % (p + 1))
				quit(1)
				return
		for pid in np:
			Town._build_town(s.players[pid].colony, pop / np + (1 if pid < pop % np else 0))
		sims.append(s)
	var have := 0
	for p in sims[0].players:
		have += int(p.colony.population())
	print("TW setup sims=%d pop=%d setup_ms=%d" % [ns, have, Time.get_ticks_msec() - t0])
	for i in _env_int("TW_WARM", 900):
		for s in sims:
			s.step()
	var prof := OS.get_environment("TW_PROF") == "1"
	var acc := PackedInt64Array()
	acc.resize(Town.SIM_PARTS.size())
	if prof:
		Sim.prof_on = true
	var c0 := _counters()
	var a := PackedInt64Array()
	for i in _env_int("TW_TICKS", 2400):
		var sum := 0
		for s in sims:
			var u := Time.get_ticks_usec()
			s.step()
			sum += Time.get_ticks_usec() - u
			if prof:
				for j in acc.size():
					acc[j] += Sim.prof[j]
		a.append(sum)
	var c1 := _counters()
	var n := a.size()
	var tot := 0
	for v in a:
		tot += v
	var b := a.duplicate()
	b.sort()
	print("TW round sims=%d n=%d avg_us=%d p95_us=%d max_us=%d" % [ns, n, tot / n, b[int(n * 0.95)], b[n - 1]])
	print("TW path sims=%d find_us=%.1f check_us=%.1f finds=%.2f relabels=%.3f borders=%.2f reaches=%.3f" % ([ns]
		+ range(c0.size()).map(func(j): return float(c1[j] - c0[j]) / n)))
	if prof:
		var o := "TW prof sims=%d" % ns
		for j in acc.size():
			o += " %s=%.1f" % [Town.SIM_PARTS[j], float(acc[j]) / n]
		print(o)
	var h: int = sims[0].state_hash()
	var same := 1
	for s in sims:
		if s.state_hash() != h:
			same = 0
	print("TW end sims=%d tick=%d same=%d hash=%d" % [ns, sims[0].tick, same, h])
	quit(0)

func _counters() -> Array:
	return [Pathfind.usec_total, Pathfind.oracle_usec, Pathfind.calls, Pathfind.relabels, Pathfind.border_calls,
		Pathfind.reach_calls]

func _env_int(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d
