extends SceneTree
## Lane coal-way: six towns that look for coal and for rock on the same ticks. The dearest tick must stay under 3 ms with
## the kept paths ("warm"); "cold" is the first look after a load. Lines: "CB <paths> <case> ticks=n max_ms= over_3ms=";
## the last is "CB DONE". Iron ore's look and the card's question (Colony.way_card, asked four times a second while a card is open) too.
## searches= is how many ways the looks of all towns asked the walk's search for (_site_way); "CB day" counts them in a game
## that really runs, per good and day.
## way-cheap: the looks farther out once more with one town and with eight; "CB ahead" is the way worked out in pieces for the
## places of "CB way": how many answers differ from the site rule's, the dearest piece and the dearest question after it.
## (The file runs on a tree without that lane too, for the numbers before.)
## Run: tools/qa/cloud_coal_bench.sh
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const R := Defs.Res

func _initialize() -> void:
	for n in [1, 8]:
		var g := _game(n)
		_dig(g.towns)
		_go(g.s, g.towns, "%d towns far" % n, false)
		_go(g.s, g.towns, "%d towns far and rock" % n, true)
		if n == 1:
			_scan(g.s, g.towns[0])
		_go(g.s, g.towns, "%d towns coal and iron ore far" % n, false, R.COAL, true)
	_six()
	print("CB DONE")
	quit()

func _game(n: int) -> Dictionary:
	var s = Sim.new()
	s.new_game(1)
	var h: Vector2i = s.colony.home
	for i in range(1, n):
		var at: Vector2i = s.find_landing(posmod(h.x + 400 * i, Defs.WORLD_W), h.y)
		s.add_player("Town %d" % i, "", i, at)
	for i in 60:
		s.step()
	var towns: Array = []
	for p in s.players:
		var c = p.colony
		p.explore.reveal_disc(s.world, c.home.x, c.home.y, c.OUT_R + 90)
		c.tech.done["mining"] = true
		towns.append(c)
	return {"s": s, "towns": towns}

## Nothing left at home: the look goes farther out.
func _dig(towns: Array) -> void:
	for c in towns:
		for d in c.world.deposits_in_rect(c.home.x - Defs.COLONY_RADIUS - 16, c.home.y - Defs.COLONY_RADIUS - 16,
				2 * Defs.COLONY_RADIUS + 33, 2 * Defs.COLONY_RADIUS + 33):
			c.mined[int(d.id)] = int(d.amount)

## The steps of the rock look over the land itself (no question asked, nothing ahead), cold: the dearest and its place
## in the order, and what the dearest one is made of.
func _scan(s, c) -> void:
	if not c.has_method("_out_next"):
		return
	var ex = s.player(c.pid).explore
	c.rock = {}
	var k := 0
	var i := 0
	var n := 0
	var top := 0
	var at := []
	while n < 3000 and k < c._out_blocks().size():
		var l := [c.LOOK_OUT, 0, k * 256 + i, 0]
		_cold(s, c)
		var t0 := Time.get_ticks_usec()
		var end: bool = c._out_next(l, k, i, ex)
		t0 = Time.get_ticks_usec() - t0
		n += 1
		if t0 > top:
			top = t0
			at = [k, i, int(l[2]) >> 8, int(l[2]) & 255, int(l[3])]
		if end:
			break
		k = int(l[2]) >> 8
		i = (int(l[2]) & 255) + int(int(l[3]) > 0)
	print("CB scan steps=%d max_ms=%.2f at %s" % [n, top / 1000.0, at])
	if at.is_empty():
		return
	var order: Array = Array(c._out_blocks())
	var b: int = c.LOOK_PLACE_B
	var nb: int = 2 * c.OUT_R / b
	var bi: int = order[mini(at[2], order.size() - 1)]
	var o := Vector2i(c.home.x / b * b - c.OUT_R + bi % nb * b, c.home.y / b * b - c.OUT_R + bi / nb * b)
	var q := int(c.def("quarry").radius)
	var w: int = b + 2 * q
	var best := [1 << 30, 1 << 30, 1 << 30, 1 << 30]
	for turn in 5:
		_cold(s, c)
		var t := [Time.get_ticks_usec()]
		var f: Array = c._rock_part(o.x + 1 - q, o.y + 1 - q, w, w, null, ex)
		t.append(Time.get_ticks_usec())
		c._sums(f[0], w)
		t.append(Time.get_ticks_usec())
		c._out_error(o + Vector2i(at[3] % b, at[3] / b))
		t.append(Time.get_ticks_usec())
		c._out_error(o + Vector2i(at[3] % b, at[3] / b))
		t.append(Time.get_ticks_usec())
		for j in 4:
			best[j] = mini(best[j], t[j + 1] - t[j])
	print("CB scan parts us: rock_part=%d sums=%d out_error=%d again=%d" % best)

func _cold(s, c) -> void:
	c._reach_memo.clear()
	s.world.path_cache = null
	if c.get("_sum_memo") != null:
		c._sum_memo.clear()

func _six() -> void:
	var g := _game(6)
	var s = g.s
	var towns: Array = g.towns
	print("CB towns=%d" % towns.size())
	_go(s, towns, "at home", false)
	_go(s, towns, "iron ore at home", false, R.IRON_ORE)
	for r in [R.COAL, R.IRON_ORE]:
		_cards(s, towns, r)
	_dig(towns)
	_go(s, towns, "far", false)
	_go(s, towns, "far and rock", true)
	_go(s, towns, "iron ore far", false, R.IRON_ORE)
	_go(s, towns, "coal and iron ore far", false, R.COAL, true)
	for c in towns:
		print("CB answer %s | %s" % [c.way_out(R.COAL), c.way_out(R.IRON_ORE)])
	if towns[0].has_method("_site_way"):
		_site_ways(towns)
		if towns[0].has_method("_ahead_way"):
			_ahead(s, towns)
	if towns[0].get("ways") != null:
		_days(s, towns, 2)

## The same places, each worked out in pieces first.
func _ahead(s, towns: Array) -> void:
	var z := Vector2i(2, 2)
	var OPEN: int = load("res://sim/way_ahead.gd").OPEN
	for d in range(24, 177, 19):
		var n := 0
		var other := 0
		var top := 0
		var top_ask := 0
		var top_ground := 0                  # a tick that made a chunk ready: as every look before
		var most := 0
		var known := 0
		for c in towns:
			for i in 24:
				var u := Vector2(d, 0).rotated(TAU * i / 24.0)
				var p := Vector2i(posmod(c.home.x + roundi(u.x), Defs.WORLD_W), c.home.y + roundi(u.y))
				if p.y < 4 or p.y > Defs.WORLD_H - 6 or not c.world.passable(p.x, p.y) or c._cut_off(p.x, p.y, z):
					continue
				n += 1
				c.world.way_ahead = null if i == 0 else c.world.way_ahead
				var k := 0
				while k < 5000:
					k += 1
					s.ahead_tick = -1
					c.tick += 1
					var t0 := Time.get_ticks_usec()
					var j = c._ahead_way(p, z, 240)
					c._ahead_work()
					t0 = Time.get_ticks_usec() - t0
					if c.world.way_ahead.get("warmed") == c.tick:
						top_ground = maxi(top_ground, t0)
					else:
						top = maxi(top, t0)
					if j == null or j.state != OPEN:
						break
				most = maxi(most, k)
				var was: int = c.world.way_ahead.stats[0]
				var t1 := Time.get_ticks_usec()
				var got: bool = c._site_way(p, z)
				top_ask = maxi(top_ask, Time.get_ticks_usec() - t1)
				known += c.world.way_ahead.stats[0] - was
				c.world.way_ahead.jobs.clear()
				other += int(got != c._site_way(p, z))
		print("CB ahead %d tiles off: asked=%d known=%d different=%d most_ticks=%d dearest_piece_ms=%.2f dearest_ground_ms=%.2f dearest_question_ms=%.2f" % [d, n, known, other, most, top / 1000.0, top_ground / 1000.0, top_ask / 1000.0])

## The dearest single question "does one get there" of a look farther out, beside the search that judges a site there.
func _site_ways(towns: Array) -> void:
	var z := Vector2i(2, 2)
	for d in range(24, 177, 19):
		var n := 0
		var yes := 0
		var full := 0
		var top := 0
		var top_full := 0
		var nodes := 0
		for c in towns:
			for i in 24:
				var u := Vector2(d, 0).rotated(TAU * i / 24.0)
				var p := Vector2i(posmod(c.home.x + roundi(u.x), Defs.WORLD_W), c.home.y + roundi(u.y))
				if p.y < 4 or p.y > Defs.WORLD_H - 6 or not c.world.passable(p.x, p.y) or c._cut_off(p.x, p.y, z):
					continue
				n += 1
				var n0 := Pathfind.expanded_total
				var t0 := Time.get_ticks_usec()
				yes += int(c._site_way(p, z))
				var t1 := Time.get_ticks_usec()
				nodes = maxi(nodes, Pathfind.expanded_total - n0)
				var b := {"x": p.x, "y": p.y, "w": 2, "h": 2}
				var from := Defs.key_tile(c._ring_goals(c.buildings[0]).keys()[0])
				var t2 := Time.get_ticks_usec()
				full += int(Pathfind.find(c.world, from, c._ring_goals(b), c.center(b), Pathfind.MAX_EXPAND * c._far_weight(from, c.center(b)), false, false) != null)
				top_full = maxi(top_full, Time.get_ticks_usec() - t2)
				top = maxi(top, t1 - t0)
		print("CB way %d tiles off: asked=%d yes=%d site_rule_yes=%d max_ms=%.2f nodes=%d site_rule_max_ms=%.2f" % [d, n, yes, full, top / 1000.0, nodes, top_full / 1000.0])

## Game days as they are played, in towns without rock, coal or iron ore near home: how often a look asks for a whole way.
func _days(s, towns: Array, days: int) -> void:
	for c in towns:
		var r: int = Defs.COLONY_RADIUS + 16
		for y in range(maxi(c.home.y - r, 0), mini(c.home.y + r, Defs.WORLD_H - 1) + 1):
			for x in range(c.home.x - r, c.home.x + r + 1):
				if s.world.tile(x, y) in [Defs.Terrain.ROCK, Defs.Terrain.BOULDER]:
					s.world.set_tile(posmod(x, Defs.WORLD_W), y, Defs.Terrain.GRAVEL)
		c._reach_memo.clear()
		c.ways = {}
		c.rock = {"low": 1, "none": 1, "told": 1, "ops": 0}
	var asked := {}                                  # good -> ways asked for
	var most := {}                                   # good -> the most of one town
	var top := 0
	var top_else := 0
	for i in days * Defs.DAY_TICKS:
		var was: Array = []
		for c in towns:
			for e in _asking(c):
				was.append([c, e[0], e[1], e[1].duplicate()])
		var t0 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t0
		var n := 0
		for w in was:
			if w[2] != w[3] or not _asking(w[0]).any(func(e): return is_same(e[1], w[2])):
				n += 1
				asked[w[1]] = int(asked.get(w[1], 0)) + 1
				var k := "%s %d" % [w[1], w[0].pid]
				most[k] = int(most.get(k, 0)) + 1
		if n > 0:
			top = maxi(top, dt)
		else:
			top_else = maxi(top_else, dt)
	print("CB day days=%d towns=%d asked=%s by_town=%s dearest_step_with_ms=%.2f dearest_step_without_ms=%.2f" % [days, towns.size(), asked, most, top / 1000.0, top_else / 1000.0])

## The looks of a town whose next tick asks for a way: [good, look] of each.
func _asking(c) -> Array:
	var out: Array = []
	if c.rock.has("look") and int(c.rock.look[0]) == c.LOOK_OUT and int(c.rock.look[3]) == -1:
		out.append(["rock", c.rock.look])
	for k in c.ways:
		var l: Array = c.ways[k].get("look", [])
		if l.size() >= 6 and int(l[0]) == c.WAY_OUT and (int(l[2]) < 0 or (int(l[2]) == 1 and int(l[3]) == -1)):
			out.append([k, l])
	return out

## One open card's question in the town where it is dearest: right after a building went up ("cold") and then again and again.
func _cards(s, towns: Array, r: int) -> void:
	for paths in ["cold", "warm"]:
		var top := 0
		var over := 0
		var n := 0
		for c in towns:
			c.ways = {}
			for i in (1 if paths == "cold" else 50):
				if paths == "cold":
					s.world.path_cache = null
					c._reach_memo.clear()
				var t0 := Time.get_ticks_usec()
				c.way_card(r)
				var dt := Time.get_ticks_usec() - t0
				top = maxi(top, dt)
				over += int(dt > 3000)
				n += 1
		print("CB %s card %s ticks=%d max_ms=%.2f over_3ms=%d '%s'" % [paths, Defs.RES_NAMES[r], n, top / 1000.0, over, towns[0].way_card(r)])

## What the looks stand at, and what was worked out ahead: said of the dearest tick.
func _what(s, towns: Array) -> String:
	var a = s.world.get("way_ahead")
	return "%s ahead=%s" % [towns.map(func(c): return str(c.rock.get("look", c.ways.values().map(func(w): return w.get("look", 0)))).left(40)), [a.pieces, a._expanded, a.stats, _open(a, towns[0].tick)] if a != null else []]

## The questions under way: [ticks left, state, ground ready, tiles off, is it the search under way].
func _open(a, tick: int) -> Array:
	return a.jobs.values().map(func(j): return [j.due - tick, j.state, int(j.ready >= 0), maxi(absi(Defs.wrap_dx(j.aim.x, j.start.x)), absi(j.aim.y - j.start.y)), int(is_same(j, a._on))])

func _go(s, towns: Array, name: String, rock: bool, r := R.COAL, both := false) -> void:
	for paths in ["cold", "warm"]:
		if paths == "cold":
			s.world.path_cache = null
			if "way_ahead" in s.world:
				s.world.way_ahead = null
		for c in towns:
			if paths == "cold":
				c._reach_memo.clear()
			c.ways = {}
			c._way_start(r, {"say": 1})
			if both:
				c._way_start(R.IRON_ORE, {"say": 1})
			c.rock = {"low": 1, "none": 1, "told": 1, "ops": 0, "look": [c.LOOK_OUT, 0, 0, 0]} if rock else {}
		var n := 0
		var top := 0
		var top_way := 0
		var over := 0
		var sum := 0
		var dear := ""
		var calls: int = Pathfind.calls
		while n < 20000 and towns.any(func(c): return c.rock.has("look") or c.ways.values().any(func(w): return w.has("look"))):
			s.look_tick = -1                         # a new tick
			if "ahead_tick" in s:
				s.ahead_tick = -1
			var all := 0
			var one := 0
			var most := 0
			var was := _what(s, towns)
			for c in towns:
				c.tick += 1
				var t0 := Time.get_ticks_usec()
				var way: bool = not c.rock.has("look")
				if not way:                           # as Colony.step does
					c._tick_look()
				elif not c.ways.is_empty():
					c._tick_way()
				var dt := Time.get_ticks_usec() - t0
				if dt > one:
					one = dt
					most = c.pid
				all += dt
				if way:
					top_way = maxi(top_way, dt)
			if all > top:
				top = all
				dear = "tick %d of town %s with %s -> %s" % [n, most, was, _what(s, towns)]
			sum += all
			over += int(all > 3000)
			n += 1
		print("CB %s %s ticks=%d max_ms=%.2f look_alone_ms=%.2f over_3ms=%d searches=%d sum_ms=%.0f ahead=%s" % [paths, name, n, top / 1000.0, top_way / 1000.0, over, Pathfind.calls - calls, sum / 1000.0,
				s.world.way_ahead.stats if "way_ahead" in s.world and s.world.way_ahead != null else []])
		print("CB dear %s %s: %.2f ms %s" % [paths, name, top / 1000.0, dear])
