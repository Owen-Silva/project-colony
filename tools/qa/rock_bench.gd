extends SceneTree
## Lane stone-dry: what Colony._tick_rock costs in the big late city (sim/dev_city.gd), for a town that is not low on
## rock, one that is low and one with none left (tools only). Cloud: tools/qa/cloud_rock_bench.sh.
##   "RB second state=S avg_us=A max_us=M old_walk_us=W": one call each on 200 seconds without a look
##   "RB look state=S count|place first|again ticks=N all_ms=A max_ms=M": a whole look, and its dearest tick
##   "RB out state=S first|again ticks=N all_ms=A max_ms=M at_tick=T out=1|0": the look farther out, everything explored
##   "RB place seed=S block=B dist=D chunks=C ok=1|0 why=W": the first place in each block of that look, from the north-west
##       (chunks = the ground its way check reads), "RB order seed=S ...": places tried until one is good, by order (block = the old one)
##   "RB six cold|kept place|out ticks=N max_ms=M": six towns of one world in the same look on the same ticks, all of them
##       together in one tick; "RB six bound max_ms=M": no tick can cost more: every block and six full checks for each town
##   "RB tick state=S max_ms=M": the dearest single call over one whole day, looks and lines included
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Outp = preload("res://sim/outposts.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T := Defs.Terrain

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
	print("RB state=%s buildings=%d quarries=%d" % [state, c.buildings.size(), c._quarries().size()])
	for what in ["count", "place"]:
		for turn in ["first", "again"]:            # first = nothing of the world kept yet
			if turn == "first":
				s.world.path_cache = null
			var at := 0
			var n := 0
			var all := 0
			var top := 0
			var stone := 0
			var p := Vector2i(-1, -1)
			while at >= 0 and p.x < 0 and stone < c.ROCK_LOW:
				var t0 := Time.get_ticks_usec()
				var part: Array = c._count_step(c.home, Defs.COLONY_RADIUS, null, at) if what == "count" \
					else c._place_step(c.home, Defs.COLONY_RADIUS, null, at)
				var dt := Time.get_ticks_usec() - t0
				at = part[0]
				if what == "count":
					stone += int(part[1])
				else:
					p = part[1]
				n += 1
				all += dt
				top = maxi(top, dt)
			print("RB look state=%s %s %s ticks=%d all_ms=%.2f max_ms=%.2f stone=%d at=%s" % [state, what, turn, n, all / 1000.0, top / 1000.0, stone, p])
	var sum := 0
	var mx := 0
	var walk := 0
	var n := 0
	var day := 0
	var day_at := 0
	var look_top := 0
	for i in 600:                              # one whole day, a call a second
		c.tick = base + i * 30
		var sec: int = c.tick / 30
		var t0 := Time.get_ticks_usec()
		c._tick_rock()
		var dt := Time.get_ticks_usec() - t0
		while c.rock.has("look"):
			c.tick += 1
			c.port_host.look_tick = -1             # (by hand: the game's clock stands still)
			if "ahead_tick" in c.port_host:
				c.port_host.ahead_tick = -1
			var t2 := Time.get_ticks_usec()
			c._tick_look()
			look_top = maxi(look_top, Time.get_ticks_usec() - t2)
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
	print("RB tick state=%s max_ms=%.2f at_second=%d look_max_ms=%.2f rock=%s" % [state, day / 1000.0, day_at, look_top / 1000.0, c.rock])

## The look farther out, whole: its dearest tick, with nothing of the world's ways kept yet and again.
func _out(s, state: String) -> void:
	var c = s.colony
	var base: int = c.tick
	for turn in ["first", "again"]:
		if turn == "first":
			s.world.path_cache = null
		c.rock = {"low": 1, "none": 1, "told": 1}
		if not c._out_due():
			print("RB out state=%s NOT DUE" % state)
			return
		c._out_start()
		var n := 0
		var all := 0
		var top := 0
		var top_at := 0
		while c.rock.has("look"):
			c.tick += 1
			s.look_tick = -1
			if "ahead_tick" in s:
				s.ahead_tick = -1
			var t0 := Time.get_ticks_usec()
			c._tick_look()
			var dt := Time.get_ticks_usec() - t0
			if dt > top:
				top = dt
				top_at = n
			n += 1
			all += dt
		print("RB out state=%s %s ticks=%d all_ms=%.2f max_ms=%.2f at_tick=%d out=%s" % [state, turn, n, all / 1000.0, top / 1000.0, top_at, c.rock.get("out")])
	c.tick = base

## Every place the look farther out would try (the first good spot of a block), and whether one gets there.
func _places(s, seed_n: int) -> void:
	var c = s.colony
	var ex = c._explore()
	var b: int = c.LOOK_PLACE_B
	var nb: int = 2 * c.OUT_R / b
	var o := Vector2i(c.home.x / b * b, c.home.y / b * b)
	var size: Vector2i = Defs.bdef("outpost").size
	var start := Vector2i(-1, -1)
	for g in c._ring_goals(c.buildings[0]):
		start = Defs.key_tile(g)
		break
	var rows: Array = []                       # [distance, block, ok]
	for bi in nb * nb:
		var at := bi << 8
		var p := Vector2i(-1, -1)
		while at >= 0 and at >> 8 == bi and p.x < 0:
			var part: Array = c._place_step(o, c.OUT_R, null, at, ex)
			at = part[0]
			p = part[1]
		if p.x < 0:
			continue
		var why: String = Outp.site_reach_error(c, "outpost", p.x, p.y, size)
		var reg: Rect2i = Pathfind._region(start, c._ring_goals({"x": p.x, "y": p.y, "w": size.x, "h": size.y}))
		rows.append([Defs.tile_dist(p, c.home), bi, why == ""])
		print("RB place seed=%d block=%d dist=%d region=%s ok=%d why=%s" % [seed_n, bi, rows[-1][0], reg.size, int(why == ""), why])
	for how in ["block", "near"]:
		if how == "near":
			rows.sort()
		var n := 0
		for r in rows:
			n += 1
			if r[2]:
				break
		print("RB order seed=%d by=%s places=%d tried=%d good=%d" % [seed_n, how, rows.size(), n, rows.filter(func(r): return r[2]).size()])

func _six() -> void:
	var s = Sim.new()
	s.new_game(1)
	var h: Vector2i = s.colony.home
	for i in range(1, 6):
		var at: Vector2i = s.find_landing(posmod(h.x + 400 * i, Defs.WORLD_W), h.y)
		s.add_player("Town %d" % i, "", i, at)
	for i in 60:
		s.step()
	var towns: Array = []
	for p in s.players:
		p.explore.reveal_disc(s.world, p.colony.home.x, p.colony.home.y, p.colony.OUT_R + 90)
		towns.append(p.colony)
	print("RB six towns=%d homes=%s" % [towns.size(), towns.map(func(c): return c.home)])
	for what in ["place", "out"]:
		for turn in ["cold", "kept"]:
			for c in towns:
				c.rock = {"low": 1, "none": 1, "told": 1, "ops": 0, "look": [c.LOOK_PLACE if what == "place" else c.LOOK_OUT, 0, 0, 0]}
				if turn == "cold":
					c._reach_memo.clear()
			if turn == "cold":
				s.world.path_cache = null
			var n := 0
			var top := 0
			var over := 0
			var dear := ""
			var steps := {}                     # the dearest call by what the look farther out did in it
			var going := true
			while going and n < 20000:
				going = false
				s.look_tick = -1             # a new tick
				if "ahead_tick" in s:
					s.ahead_tick = -1
				var was := towns.map(func(c): return str(c.rock.get("look", "")).left(40))
				var one := 0
				var most := 0
				var a = s.world.get("way_ahead")
				var before = [a.pieces, a._expanded, a.stats] if a != null else []
				var g0: int = s.world.gen_count
				var t0 := Time.get_ticks_usec()
				for c in towns:
					c.tick += 1
					if c.rock.has("look"):
						var at := int(c.rock.look[3])
						var step: String = "place" if what == "place" else "wait" if at > 1 else ["land", "beside", "way", "scan", "ask"][maxi(at, -3) + 3]
						var t1 := Time.get_ticks_usec()
						if what == "place" and int(c.rock.look[0]) == c.LOOK_OUT:
							c.rock.erase("look")
							continue
						c._tick_look()
						going = true
						t1 = Time.get_ticks_usec() - t1
						steps[step] = maxi(int(steps.get(step, 0)), t1)
						if t1 > one:
							one = t1
							most = towns.find(c)
				var dt := Time.get_ticks_usec() - t0
				if dt > top:
					top = dt
					a = s.world.get("way_ahead")
					dear = "tick %d town %d alone %.2f ms from %s to %s chunks made %d ahead %s -> %s" % [n, most, one / 1000.0, was[most], str(towns[most].rock.get("look", "")).left(40),
							s.world.gen_count - g0, before, [a.pieces, a._expanded, a.stats] if a != null else []]
				over += int(dt > 6000)
				n += 1
			print("RB six %s %s ticks=%d max_ms=%.2f over_6ms=%d" % [turn, what, n, top / 1000.0, over])
			print("RB dear %s %s: %s" % [turn, what, dear])
			print("RB steps %s %s: dearest call in us %s" % [turn, what, steps])
	var most := 0                              # the dearest step one town can ask for: a block with six full checks
	var past := 0
	for bi in 64:
		for c in towns:
			var t0 := Time.get_ticks_usec()
			c._place_step(c.home, Defs.COLONY_RADIUS, null, bi << 8)
			for j in 6:
				c.placement_error("quarry", posmod(c.home.x - 64 + bi % 8 * 16 + 2 * j, Defs.WORLD_W), c.home.y - 64 + bi / 8 * 16 + 2 * j)
			var dt := Time.get_ticks_usec() - t0
			most = maxi(most, dt)
			past += int(dt > 6000)
	print("RB six bound one_town max_ms=%.2f over_6ms=%d of %d" % [most / 1000.0, past, 64 * towns.size()])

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
	s.player(0).explore.reveal_disc(s.world, c.home.x, c.home.y, c.OUT_R + 90)
	_out(s, "seen")
	_places(s, 7)
	_clear(s, c.OUT_R + 40, 0)
	_out(s, "none_seen")
	c.rock = {}
	for n in [1, 2, 3, 4]:                     # new towns, the land round them seen
		var w = Sim.new()
		w.new_game(n)
		for i in 60:
			w.step()
		var k = w.colony
		w.player(0).explore.reveal_disc(w.world, k.home.x, k.home.y, k.OUT_R + 90)
		_out(w, "town%d" % n)
		_places(w, n)
	_six()
	print("RB DONE")
	quit(0)
