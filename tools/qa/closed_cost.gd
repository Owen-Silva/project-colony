extends RefCounted
## Lane closed-in: what one colonist shut in costs a town of BT_POP people. Up to 30 times: four poles round a tile near
## the crate with a colonist on it. tools/bigtown_bench.gd runs this after its warm-up:
##   BT_CLOSED=1 BT_POP=200 BT_PLAYERS=1 godot --headless --path . -s tools/bigtown_bench.gd
## Lines (judge by these and "CLOSED COST done"):
##   CLOSED COST gap=<n> look_us= way_us= out=<ticks until he is on open ground> dearest_us=<of those ticks>
##   CLOSED COST sum gaps= out= way_mid_us= way_max_us= look_max_us= plain_mid_us= plain_max_us=  (plain: ticks with nobody shut in)
##   CLOSED COST twin mid_us= max_us= twin_mid_us= twin_max_us= more_mid_us= more_max_us= over300=<gaps>   (dearest tick until he
##     is out, against the same town loaded from its save with the same poles on the same tick and nobody shut in)
##   CLOSED COST ask people= mid_us= max_us=   (the question asked once a game hour, of everybody where he stands)
##   CLOSED COST none look_us= way_us=      (a gap in the middle of a 15 x 15 block: no way out, asked every 600 ticks)

const Defs = preload("res://sim/defs.gd")
const Colony = preload("res://sim/colony.gd")
const Sim = preload("res://sim/sim.gd")

func run(s) -> void:
	var c = s.players[0].colony
	var plain := PackedInt64Array()
	var ways := PackedInt64Array()
	var look_max := 0
	var gaps := 0
	var outs := 0
	var last := 0
	var s2 = Sim.new()                 # the twin
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	var c2 = s2.players[0].colony
	var tops := PackedInt64Array()
	var tops2 := PackedInt64Array()
	var more := PackedInt64Array()
	var over := 0
	for i in 600:
		s2.step()
		var u := Time.get_ticks_usec()
		s.step()
		plain.append(Time.get_ticks_usec() - u)
	var asks := PackedInt64Array()     # the hour's question (_in_pocket) of everybody where he stands
	for a in c.agents:
		asks.append(_time(func(): c._in_pocket(a)))
	asks.sort()
	print("CLOSED COST ask people=%d mid_us=%d max_us=%d" % [asks.size(), asks[asks.size() / 2], asks[-1]])
	for dy in range(-20, 21):
		for dx in range(-20, 21):
			if gaps >= 30:
				break
			var g := Vector2i(posmod(c.home.x + dx, Defs.WORLD_W), c.home.y + dy)
			if (dx + dy * 3) % 5 != 0 or not _free(c, g):
				continue
			var a = null
			for x in c.agents:
				if not x.down and int(x.id) > last:
					a = x
					break
			if a == null:
				last = 0
				continue
			last = int(a.id)
			for d: Vector2i in Colony.D4:
				for q in [c, c2]:
					q.debug_complete(q.place_checked("power_pole", posmod(g.x + d.x, Defs.WORLD_W), g.y + d.y))
			c._release(a)
			a.x = g.x * Defs.SUB + Defs.SUB / 2
			a.y = g.y * Defs.SUB + Defs.SUB / 2
			a.px = a.x
			a.py = a.y
			a.path = []
			a.task = {}
			a.wait = 0
			gaps += 1
			var look := _time(func(): c._in_pocket(a))
			var way := _time(func(): c._way_out(g))
			look_max = maxi(look_max, look)
			ways.append(way)
			var n := -1
			var top := 0
			var top2 := 0
			for i in 750:
				if i % 2 == 0:
					top = maxi(top, _time(s.step))
					top2 = maxi(top2, _time(s2.step))
				else:
					top2 = maxi(top2, _time(s2.step))
					top = maxi(top, _time(s.step))
				var p: Vector2i = c._agent_tile(a)
				if p != g and c.world.passable(p.x, p.y):
					n = i + 1
					break
			outs += 1 if n > 0 else 0
			tops.append(top)
			tops2.append(top2)
			more.append(top - top2)
			over += 1 if top - top2 > 300 else 0
			print("CLOSED COST gap=%d look_us=%d way_us=%d out=%d dearest_us=%d twin_us=%d" % [gaps, look, way, n, top, top2])
	for l: PackedInt64Array in [tops, tops2, more]:
		if l.is_empty():
			l.append(-1)
		l.sort()
	print("CLOSED COST twin mid_us=%d max_us=%d twin_mid_us=%d twin_max_us=%d more_mid_us=%d more_max_us=%d over300=%d of %d" % [
		tops[tops.size() / 2], tops[-1], tops2[tops2.size() / 2], tops2[-1], more[more.size() / 2], more[-1], over, gaps])
	ways.sort()
	plain.sort()
	print("CLOSED COST sum gaps=%d out=%d way_mid_us=%d way_max_us=%d look_max_us=%d plain_mid_us=%d plain_max_us=%d" % [gaps, outs,
		ways[ways.size() / 2] if gaps > 0 else -1, ways[-1] if gaps > 0 else -1, look_max, plain[plain.size() / 2], plain[-1]])
	var at := Vector2i(posmod(c.home.x + 60, Defs.WORLD_W), c.home.y)
	for y in range(-7, 8):
		for x in range(-7, 8):
			if x != 0 or y != 0:
				s.world.blocked[Defs.tkey(posmod(at.x + x, Defs.WORLD_W), at.y + y)] = int(c.buildings[0].id)
	s.world.tile(at.x, at.y)
	print("CLOSED COST none look_us=%d way_us=%d" % [_time(func(): c._shut_in({"x": at.x * Defs.SUB, "y": at.y * Defs.SUB})), _time(func(): c._way_out(at))])
	print("CLOSED COST done")

func _free(c, g: Vector2i) -> bool:
	for y in range(-1, 2):
		for x in range(-1, 2):
			var k := Defs.tkey(posmod(g.x + x, Defs.WORLD_W), g.y + y)
			if not c.world.passable(posmod(g.x + x, Defs.WORLD_W), g.y + y) or c.roads.has(k):
				return false
	return c.crate_reach(g, 20)

## The first call's time (what the game pays), not the best of many.
func _time(f: Callable) -> int:
	var u := Time.get_ticks_usec()
	f.call()
	return Time.get_ticks_usec() - u
