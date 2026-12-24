extends SceneTree
## Lane stone-dry: what Colony._tick_rock costs in the big late city (sim/dev_city.gd), for a town that is not low on
## rock, one that is low and one with none left (tools only). Cloud: tools/qa/cloud_rock_bench.sh.
##   "RB second state=S avg_us=A max_us=M old_walk_us=W": one call each on 200 seconds without a look
##   "RB look state=S field_ms=F place_ms=P home_ms=H": the three parts of a look, median of 9
##   "RB tick state=S max_ms=M": the dearest single call over one whole day, looks and lines included
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DevCity = preload("res://sim/dev_city.gd")
const T := Defs.Terrain

func _med(a: Array) -> int:
	a.sort()
	return int(a[a.size() / 2])

func _old_walk(c) -> int:                      # the walk before the kept list
	var n := 0
	var sec: int = c.tick / 30
	for b in c.buildings:
		if b.kind == "quarry" and (int(b.id) + sec) % 25 == 0 and b.done:
			n += 1
	return n

func _clear(s, r: int, keep: int) -> void:     # rock within r of home becomes gravel, but for `keep` tiles
	var h: Vector2i = s.colony.home
	for y in range(maxi(h.y - r, 0), mini(h.y + r, Defs.WORLD_H - 1) + 1):
		for x in range(h.x - r, h.x + r + 1):
			var tl: int = s.world.tile(x, y)
			if tl != T.ROCK and tl != T.BOULDER:
				continue
			if keep > 0:
				keep -= 1
				continue
			s.world.set_tile(posmod(x, Defs.WORLD_W), y, T.GRAVEL)

func _row(s, state: String) -> void:
	var c = s.colony
	var base: int = c.tick
	var fs := []
	var ps := []
	var hs := []
	for i in 9:
		var t0 := Time.get_ticks_usec()
		var f: Array = c._rock_field(c.home, Defs.COLONY_RADIUS)
		var t1 := Time.get_ticks_usec()
		var p: Vector2i = c.quarry_place(c.home, Defs.COLONY_RADIUS)
		var t2 := Time.get_ticks_usec()
		c._rock_home()
		var t3 := Time.get_ticks_usec()
		fs.append(t1 - t0)
		ps.append(t2 - t1)
		hs.append(t3 - t2)
		if i == 0:
			print("RB state=%s buildings=%d quarries=%d tiles=%d stone=%d place=%s rock=%s" % [state, c.buildings.size(),
				c._quarries().size(), int(f[1]), int(f[2]), p, c.rock])
	print("RB look state=%s field_ms=%.2f place_ms=%.2f home_ms=%.2f" % [state, _med(fs) / 1000.0, _med(ps) / 1000.0, _med(hs) / 1000.0])
	var sum := 0
	var mx := 0
	var walk := 0
	var n := 0
	var day := 0
	var day_at := 0
	for i in 600:                              # one whole day, a call a second
		c.tick = base + i * 30
		var sec: int = c.tick / 30
		var t0 := Time.get_ticks_usec()
		c._tick_rock()
		var dt := Time.get_ticks_usec() - t0
		if dt > day:
			day = dt
			day_at = i
		if sec % 25 != int(c.pid) % 25 and n < 200:
			var t1 := Time.get_ticks_usec()
			_old_walk(c)
			walk += Time.get_ticks_usec() - t1
			sum += dt
			mx = maxi(mx, dt)
			n += 1
	c.tick = base
	print("RB second state=%s avg_us=%.1f max_us=%d old_walk_us=%.1f" % [state, float(sum) / n, mx, float(walk) / n])
	print("RB tick state=%s max_ms=%.2f at_second=%d rock=%s" % [state, day / 1000.0, day_at, c.rock])

func _initialize() -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(7)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	DevCity.setup_new(s)
	var c = s.colony
	for i in 60:
		s.step()
	c.produced[Defs.Res.STONE] = maxi(1, int(c.produced[Defs.Res.STONE]))
	c.rock = {}
	_row(s, "enough")
	var r := Defs.COLONY_RADIUS + int(Defs.bdef("quarry").radius) + 2
	_clear(s, r, 60)
	c.rock = {}
	_row(s, "low")
	_clear(s, r, 0)
	c.rock = {}
	_row(s, "none")
	print("RB DONE")
	quit(0)
