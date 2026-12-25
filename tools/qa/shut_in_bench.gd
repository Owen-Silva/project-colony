extends SceneTree
## Lane closed-off: what ShutIn.look costs in the Developed city (sim/dev_city.gd). "SHUT BENCH <what> n= mean= p99= max= ms",
## each building's best of 5: all buildings; the same with the town's mark up (it looks farther then); the dearest yard; and
## for a note on the build ghost: all neighbours of one spot with the ghost's tiles taken.
## Cloud machine, 2026-12-25, two runs, 265 buildings: all mean 0.19 max 0.39 ms; marked mean 0.19 max 0.94; ghost mean 0.40
## max 1.18; closed yard of 9x9 tiles 0.36; the largest one it walks (23x23, and only once the town has marked it) 1.72 and 1.76.
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Commands = preload("res://sim/commands.gd")
const ShutIn = preload("res://sim/shut_in.gd")

func _ms(c, bs: Array) -> float:
	var best := 1e9
	for i in 5:
		var t0 := Time.get_ticks_usec()
		for b in bs:
			ShutIn.look(c, b)
		best = minf(best, (Time.get_ticks_usec() - t0) / 1000.0)
	return best

func _row(what: String, v: Array, extra := "") -> void:
	v.sort()
	var sum := 0.0
	for x in v:
		sum += x
	print("SHUT BENCH %s n=%d mean=%.3f p99=%.3f max=%.3f ms, sum %.1f %s" % [what, v.size(), sum / maxi(1, v.size()), v[int((v.size() - 1) * 0.99)], v[-1], sum, extra])

func _initialize() -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	DevCity.setup_new(s, DevCity.FAMILIES, false)
	var c = s.colony
	if c.buildings.size() < 200:
		print("SHUT BENCH BAD: a town of %d buildings" % c.buildings.size())
		quit(1)
		return
	var kinds := {}
	for r in 3:
		var v: Array = []
		var got := [0, 0, 0]
		for b in c.buildings:
			var old = b.get("unreach", 0)
			if r == 1:
				b["unreach"] = s.tick + 100
			v.append(_ms(c, [b]))
			got[ShutIn.look(c, b)] += 1
			b["unreach"] = old
			if r == 0 and ShutIn.shut_in(c, b):
				kinds[b.kind] = int(kinds.get(b.kind, 0)) + 1
		if r < 2:
			_row("marked" if r == 1 else "all", v, "not known/open/shut %s of %d buildings, shut %s" % [got, c.buildings.size(), kinds])
	# the ghost: a 3x3 on free ground touching a building
	var g: Array = []
	var most := 0
	var shuts := 0
	for b in c.buildings:
		for p: Vector2i in [Vector2i(int(b.x) + int(b.w), int(b.y)), Vector2i(int(b.x), int(b.y) + int(b.h))]:
			var put: Array = []
			for y in 3:
				for x in 3:
					if c.world.passable(p.x + x, p.y + y):
						put.append(Defs.tkey(p.x + x, p.y + y))
			if put.size() < 9:
				continue
			var near: Array = []
			var ids := {}
			for y in range(-1, 4):
				for x in range(-1, 4):
					var id := int(c.world.blocked.get(Defs.tkey(p.x + x, p.y + y), 0))
					if id > 0 and not ids.has(id) and c.building(id) != null:
						ids[id] = true
						near.append(c.building(id))
			for k in put:
				c.world.blocked[k] = -1
			g.append(_ms(c, near))
			shuts += int(near.any(func(n): return ShutIn.shut_in(c, n)))
			most = maxi(most, near.size())
			for k in put:
				c.world.blocked.erase(k)
	_row("ghost", g, "most neighbours %d, spots that shut one %d" % [most, shuts])
	# the dearest: a closed yard as large as the look goes, on bare ground
	var q := Vector2i(c.home.x + 20, c.home.y - 12)
	for y in range(q.y - 16, q.y + 17):
		for x in range(q.x - 16, q.x + 17):
			c.world.blocked.erase(Defs.tkey(x, y))
			c.world.set_tile(x, y, Defs.Terrain.GRASS)
	var b: Dictionary = c._new_building("storage", q.x, q.y)
	b.done = true
	for y in int(b.h):
		for x in int(b.w):
			c.world.blocked[Defs.tkey(q.x + x, q.y + y)] = 999999
	for r in [4, 11]:
		for i in range(-r, r + 1):
			for p: Vector2i in [Vector2i(i, -r), Vector2i(i, r), Vector2i(-r, i), Vector2i(r, i)]:
				c.world.blocked[Defs.tkey(q.x + p.x, q.y + p.y)] = -1
		b["unreach"] = 1 if r == 11 else 0
		_row("yard %d" % r, [_ms(c, [b])], "answer %d" % ShutIn.look(c, b))
		for i in range(-r, r + 1):
			for p: Vector2i in [Vector2i(i, -r), Vector2i(i, r), Vector2i(-r, i), Vector2i(r, i)]:
				c.world.blocked.erase(Defs.tkey(q.x + p.x, q.y + p.y))
	print("SHUT BENCH DONE")
	quit()
