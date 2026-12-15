extends SceneTree
## v0.2.3 JOINSPREAD: per-step cost of the spread landing search (Player.spread_step) against the one-shot
## pick_landing on the same seeds, both on fresh worlds with cold caches (as a peer that just joined).
##   godot --headless --path . -s tools/spread_sweep.gd -- --seeds=130,1-10 --players=4 [--budget=N]
## Prints per joiner: SPREAD <seed> p<pid> one_ms= steps= worst_step_ms= worst_step_units= sum_ms= units= same=
## and SPREADSWEEP worst_one_ms= worst_step_ms= most_steps= differ= at the end.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")

static func _parse_seeds(txt: String) -> Array:
	var out: Array = []
	for part: String in txt.split(","):
		if part.contains("-"):
			var ab := part.split("-")
			for v in range(int(ab[0]), int(ab[1]) + 1):
				out.append(v)
		elif part != "":
			out.append(int(part))
	return out

func _fresh(sd: int):
	Player._ocean_cache.clear()
	Player._coast_cache.clear()
	var s = Sim.new()
	s.new_game(sd, -1, -1, 2)
	return s

func _initialize() -> void:
	var seeds: Array = _parse_seeds("1-10")
	var players := 4
	var budget := Player.SPREAD_BUDGET
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = _parse_seeds(a.substr(8))
		elif a.begins_with("--players="):
			players = clampi(int(a.substr(10)), 2, 8)
		elif a.begins_with("--budget="):
			budget = int(a.substr(9))
	var worst_one := 0.0
	var worst_step := 0.0
	var most := 0
	var differ := 0
	for sd: int in seeds:
		var one = _fresh(sd)
		var sp = _fresh(sd)
		for pid in range(1, players):
			# spread first on its own world (cold), then the one-shot on the other
			var ls := Player.spread_new(pid)
			var steps := 0
			var wstep := 0.0
			var wunits := 0
			var wi := 0
			var wd := ""
			var sum := 0.0
			var got := Player.SPREAD_WAIT
			while got == Player.SPREAD_WAIT and steps < 200000:
				var u0: int = ls["units"]
				var m0: int = ls["memo"].size()
				var w0: int = ls["wm"].size()
				var s0: int = ls["seen"].size()
				Player.prof_on = true
				Player.prof = {}
				var t0 := Time.get_ticks_usec()
				got = Player.spread_step(sp, ls, budget)
				var ms := (Time.get_ticks_usec() - t0) / 1000.0
				steps += 1
				sum += ms
				if ms > wstep:
					wstep = ms
					wunits = int(ls["units"]) - u0
					wi = steps
					var pp: Array = []
					for k in Player.prof:
						if int(Player.prof[k][0]) >= 2000:
							pp.append("%s=%.1fms/%d" % [k, Player.prof[k][0] / 1000.0, Player.prof[k][1]])
					wd = " ".join(pp) + " | "
					wd += "memo+%d wm+%d seen+%d cur=%s" % [ls["memo"].size() - m0, ls["wm"].size() - w0,
							ls["seen"].size() - s0, str(ls["cur"].keys())]
			Player.prof_on = false
			var t1 := Time.get_ticks_usec()
			var want := Player.pick_landing(one, pid)
			var one_ms := (Time.get_ticks_usec() - t1) / 1000.0
			var same := got == want
			if not same:
				differ += 1
			worst_one = maxf(worst_one, one_ms)
			worst_step = maxf(worst_step, wstep)
			most = maxi(most, steps)
			print("SPREAD %d p%d one_ms=%.1f steps=%d worst_step_ms=%.2f worst_step_units=%d worst_at=%d (%s) sum_ms=%.1f units=%d same=%d at=%d,%d mode=%s" % [
					sd, pid, one_ms, steps, wstep, wunits, wi, wd, sum, int(ls["units"]), int(same), want.x, want.y,
					Player.last_land_mode])
			if want.x < 0:
				break
			one.add_player("P%d" % pid, "Free Folk", pid % 8, want)
			sp.add_player("P%d" % pid, "Free Folk", pid % 8, want)
	print("SPREADSWEEP budget=%d worst_one_ms=%.1f worst_step_ms=%.2f most_steps=%d differ=%d" % [budget, worst_one,
			worst_step, most, differ])
	quit(0)
