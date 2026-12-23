extends RefCounted
## TEMPORARY (war-l7): the ground on the line from the civ's town to the craft's start.
const SEA = preload("res://tests/test_civ_landing.gd")
const TW = preload("res://tests/test_civ_war.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Defs = preload("res://sim/defs.gd")
const Raids = preload("res://sim/army/raids.gd")

func test_legs(t) -> void:
	var w := SEA._angry(t, CivWar.St.MUSTER)
	var s = w[0]
	if s == null:
		return
	var g = s.world.gen
	var c = s.civs.life.civ[w[1]]
	var q: Dictionary = s.civ_war.sea.rows[w[1]]
	print("SAY home %s civ (%d, %d) labels %d %d row %s" % [SEA._home, c.x, c.y, g.land_label(SEA._home.x, SEA._home.y), g.land_label(c.x, c.y), q])
	var dx := Defs.wrap_dx(int(q.sx), c.x)
	var dy: int = int(q.sy) - c.y
	var n := maxi(1, maxi(absi(dx), absi(dy)))
	print("SAY dx %d dy %d n %d" % [dx, dy, n])
	for i in range(0, n + 1, 24):
		var x: int = posmod(c.x + dx * i / n, Defs.WORLD_W)
		var y: int = c.y + dy * i / n
		print("SAY i %d (%d, %d) ocean %s terrain %d label %d c %d" % [i, x, y, g.is_ocean(x, y), s.world.terrain_peek(x, y), g.land_label(x, y), g.cont_c(x, y)])
	print("SAY water is %d" % Defs.Terrain.WATER)
	t.check(TW._go(t, s, s.tick + 6 * 18000, w[1], CivWar.St.MARCH), "marches")
	print("SAY on the march %s" % s.civ_war.sea.rows[w[1]])
