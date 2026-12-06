extends SceneTree
## Lane civs2 soak: every civ's macro life for N game years on a few seeds, headless.
## `<console exe> --headless --path . -s tools/civ_soak.gd -- [--years=5] [--seeds=77,4242,9001] [--families=1]`
## Per seed: per-civ population at each year end (children/adults/elders at the end), totals (born, died,
## starved, emigrated, immigrated), events by kind with a few cause lines, trades, migrant groups (to civs,
## to the player), falls. --families=1 gives the colony a stub families object (--pull=90: a colony doing
## well; takes everyone);
## 0 = none (main before lane families). Ends with "SOAK ok" or "SOAK BAD: <why>" (explosion: a civ over
## 5x its start, or mass extinction: half the civs fallen).

const Sim = preload("res://sim/sim.gd")
const LC = preload("res://sim/civs/life_constants.gd")

class Fam extends RefCounted:
	var got := 0
	var groups := 0
	var pull := 90
	func pull_score() -> int:
		return pull
	func accept_migrants(g: Dictionary) -> int:
		groups += 1
		var n: int = int(g.adults) + int(g.children) + int(g.elders)
		got += n
		return n

class Colony extends RefCounted:
	var home := Vector2i.ZERO
	var families = null

func _init() -> void:
	var years := 5
	var seeds: Array = [77, 4242, 9001]
	var fam_on := true
	var pull := 90
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--years="):
			years = a.substr(8).to_int()
		elif a.begins_with("--seeds="):
			seeds = Array(a.substr(8).split(",")).map(func(v): return int(v))
		elif a.begins_with("--families="):
			fam_on = a.substr(11) != "0"
		elif a.begins_with("--pull="):
			pull = a.substr(7).to_int()
	var bad: Array = []
	for seed in seeds:
		var t0 := Time.get_ticks_usec()
		var s = Sim.new()
		s.new_game(seed)
		var col := Colony.new()
		col.home = s.colony.home
		var fam := Fam.new()
		fam.pull = pull
		if fam_on:
			col.families = fam
		var life = s.civs.life
		var ids: Array = s.civs.civ_ids()
		var curves := {}
		var start := {}
		for id in ids:
			start[id] = life.pop_of(id)
			curves[id] = [life.pop_of(id)]
		var usec := 0
		for y in years:
			var a := Time.get_ticks_usec()
			s.civs.advance_to((y + 1) * LC.YEAR_TICKS, col)
			usec += Time.get_ticks_usec() - a
			for id in ids:
				curves[id].append(life.pop_of(id))
		print("SOAK seed %d: %d civs, %d game years, %d civ-days in %.1f ms (%.1f us a civ-day), setup+run %.0f ms" % [
			seed, ids.size(), years, life.steps, usec / 1000.0, float(usec) / maxi(1, life.steps), (Time.get_ticks_usec() - t0) / 1000.0])
		var fallen := 0
		for id in ids:
			var sm: Dictionary = s.civs.summary(id)
			var c = life.civ[id]
			if not sm.alive:
				fallen += 1
			print("  civ %d %-14s tech %d land %d/%d room %4d pop by year %s | now %d ch %d ad %d el %d | born %d died %d starved %d emig %d immig %d | %s" % [
				id, sm.name, sm.tech, c.fert, c.mat, sm.room, curves[id], sm.pop, sm.children, sm.adults, sm.elders,
				sm.born, sm.died, sm.starved, sm.emigrated, sm.immigrated, sm.cause])
			if int(sm.pop) > 5 * maxi(10, int(start[id])):
				bad.append("seed %d civ %d exploded (%d -> %d)" % [seed, id, start[id], sm.pop])
		var examples := {}
		for id in ids:
			for e in life.civ[id].events:
				examples[e[1]] = e[2]
		for e in life.news:
			examples[e[2]] = e[3]
		print("  events %s" % [life.event_counts])
		for k in examples:
			print("    %-10s e.g. %s" % [k, examples[k]])
		print("  trades %d, migrant groups %d, player families took %d people in %d groups, on the road now %d, fallen %d" % [
			life.trades, life._gid, fam.got, fam.groups, life.groups.size(), fallen])
		if fallen * 2 >= ids.size():
			bad.append("seed %d: mass extinction (%d of %d fallen)" % [seed, fallen, ids.size()])
	print("SOAK ok" if bad.is_empty() else "SOAK BAD: %s" % "; ".join(bad))
	quit(0 if bad.is_empty() else 1)
