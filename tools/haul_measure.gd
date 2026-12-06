extends SceneTree
## Lane hauling: one hour of play on the bench colony (game/bench.gd build_colony: every building kind, staffed,
## 24 colonists so the gatherers are staffed and some idle haulers remain; seed 77, Chill, 1x) run headless, no view. Prints the per-tick sim cost every 10 game minutes,
## what lies on the ground (when the hauling layer exists) and, at the end, the save size (SaveSystem.to_json).
## godot --headless --path . -s tools/haul_measure.gd [-- --minutes=60 --seed=77]
## Relative numbers only: compare before/after on the same machine type (tools/cloud_haul_measure.sh).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Bench = preload("res://game/bench.gd")

func _init() -> void:
	var minutes := 60
	var seed := 77
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--minutes="):
			minutes = int(a.split("=")[1])
		elif a.begins_with("--seed="):
			seed = int(a.split("=")[1])
	var s = Sim.new()
	s.new_game(seed)
	s.difficulty = Defs.Difficulty.CHILL
	Bench.build_colony(s, 24)
	var total := minutes * 60 * 30
	var win_us := 0
	var win_n := 0
	var worst_us := 0
	var all_us := 0
	for i in total:
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		win_us += dt
		win_n += 1
		all_us += dt
		worst_us = maxi(worst_us, dt)
		if (i + 1) % (30 * 600) == 0:
			var c = s.colony
			var g := ""
			var h = s.get("ground")
			if h != null:
				g = " ground piles %d units %d" % [h.pile_count(), h.unit_count()]
			print("HAUL t=%d min avg tick %.3f ms worst %.2f ms logs %d stone %d planks %d pop %d%s" % [
				(i + 1) / 1800, win_us / 1000.0 / win_n, worst_us / 1000.0, c.stock[Defs.Res.LOGS],
				c.stock[Defs.Res.STONE], c.stock[Defs.Res.PLANKS], c.population(), g])
			win_us = 0
			win_n = 0
	var text := SaveSystem.to_json(s, 1)
	print("HAUL end: %d min, avg tick %.3f ms, worst %.2f ms, save %d bytes, produced logs %d stone %d, hash %d" % [
		minutes, all_us / 1000.0 / total, worst_us / 1000.0, text.length(), s.colony.produced[Defs.Res.LOGS],
		s.colony.produced[Defs.Res.STONE], s.state_hash()])
	quit(0)
