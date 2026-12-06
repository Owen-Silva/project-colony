extends SceneTree
## Lane families: headless per-tick sim cost at a 60-person colony, runnable on main AND on the lane (no Families
## reference unless sim.families exists), for a relative before/after on the same runner. Seed 77, Chill: a storage, 4
## farms, a forager, 10 houses, 55 extra colonists (60 people), 4 workers on food; on the lane 10 of them are made
## children and 8 elders (so think_child / the elder hooks / the daily pass all run). Warm-up 3000 ticks, then
## COLONY_BENCH_TICKS (default 18000 = one game day) measured: "FSIM avg_ms= worst_ms= pop= kids= elders= families=".
## Cloud: tools/cloud_families_simbench.sh runs it on the lane and on main alternately.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")

func _init() -> void:
	var n := int(OS.get_environment("COLONY_BENCH_TICKS")) if OS.get_environment("COLONY_BENCH_TICKS") != "" else 18000
	var s = Sim.new()
	s.new_game(77)
	var c = s.colony
	for k in ["storage", "storage", "farm", "farm", "farm", "farm", "forager"]:
		_place(c, k)
	for i in 10:
		_place(c, "house")
	c.add_colonists(55)
	var has_f: bool = s.get("families") != null
	if has_f and OS.get_environment("COLONY_BENCH_PLAIN") == "1":   # the lane with families switched off (hooks fall back)
		s.families = null
		c.families = null
		has_f = false
	var kids := 0
	var elders := 0
	if has_f:
		for i in c.agents.size():
			var a: Dictionary = c.agents[i]
			if i % 6 == 1 and kids < int(OS.get_environment("COLONY_BENCH_KIDS") if OS.get_environment("COLONY_BENCH_KIDS") != "" else "10"):
				a.ls = 1
				a.born = s.tick - 8 * Defs.DAY_TICKS
				kids += 1
			elif i % 7 == 3 and elders < int(OS.get_environment("COLONY_BENCH_ELDERS") if OS.get_environment("COLONY_BENCH_ELDERS") != "" else "8"):
				a.ls = 2
				a.born = s.tick - 80 * Defs.DAY_TICKS
				elders += 1
	for b in c.buildings:
		if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
			c.set_workers(b.id, int(Defs.bdef(b.kind).cap))
	for i in 3000:
		s.step()
	var worst := 0
	var paths := 0
	var t0 := Time.get_ticks_usec()
	for i in n:
		var u := Time.get_ticks_usec()
		s.step()
		worst = maxi(worst, Time.get_ticks_usec() - u)
		paths += 4 - int(c._paths_left)
	var avg := (Time.get_ticks_usec() - t0) / 1000.0 / n
	print("FSIM avg_ms=%.4f worst_ms=%.2f pop=%d kids=%d elders=%d families=%s paths=%d" % [avg, worst / 1000.0, c.population(), kids, elders, has_f, paths])
	quit(0)

func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue                      # a 3-tile grid: 2x2 buildings keep 1-tile lanes (no walled-in pockets)
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
