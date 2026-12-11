extends RefCounted
## Lane v021-biomeview: map region build cost per update call against the minimap (1000 us) and M map (3000 us)
## budgets. Uses only the Regions API that the base (9a3574ec) and the lane share, so tools/cloud_biomeview.sh
## runs it on the base map files and on the lane's for a before/after on the same runner. Run under xvfb +
## opengl3 so the region texture uploads are real.
##   godot --path . -s tools/biomeview_budget_main.gd -- <tag>   (the -s entry loads this file at run time: an -s
##   script is parsed before the global class names are known, so it can't name Sim / Defs / MapView itself)

func run(tag: String) -> void:
	for seed_ in [1044246578, 77, 31337]:
		var s = Sim.new()
		s.new_game(seed_, -1, -1, 2)
		s.step()
		var ht: Vector2i = s.hero_tile()
		var wc := Defs.WORLD_WIDTH_CHUNKS
		var n := Defs.CHUNK_SIZE
		var r0 := maxi(0, ht.y - 384) / n
		var r1 := mini(Defs.WORLD_H - 1, ht.y + 384) / n
		for cy in range(r0, r1 + 1):
			for dx in range(-384 / n, 384 / n + 1):
				s.explored[cy * wc + posmod(ht.x / n + dx, wc)] = true
		var warm = MapView.Regions.new()   # generates every explored chunk first (in play they were generated when seen)
		warm.reset(s)
		for i in 4000:
			warm.update(ht.x, ht.y, 1000000)
			if warm.pending.is_empty():
				break
		for budget in [1000, 3000]:
			for rep in 2:
				var r = MapView.Regions.new()
				r.reset(s)
				var times := []
				var over := 0
				var t_all := Time.get_ticks_usec()
				for k in 4000:
					var a := Time.get_ticks_usec()
					r.update(ht.x, ht.y, budget)
					var d := Time.get_ticks_usec() - a
					times.append(d)
					if d > budget:
						over += 1
					if r.pending.is_empty():
						break
				var tot := Time.get_ticks_usec() - t_all
				times.sort()
				print("BUDGET %s seed %d budget %d rep %d: %d chunks, %d calls, p50 %d us, p90 %d us, worst %d us, over %d, %.1f us/chunk" % [
					tag, seed_, budget, rep, r.chunks_built, times.size(), times[times.size() / 2], times[times.size() * 9 / 10],
					times[-1], over, float(tot) / maxf(1.0, r.chunks_built)])
