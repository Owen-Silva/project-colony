extends "res://tools/trailer/shot_base.gd"
## Shot 1: an untouched coast just after sunrise, nobody there yet. The camera drifts along the shore, 1 screen px per
## frame, and the hero, the only soul, comes walking up the beach. --walk=x,y;x,y;... are his turns (tiles from the place). --seed / --at=x,y / --pick=k (k-th best coast the scout found) choose the place.

func setup() -> void:
	frames = 150
	land(int(arg("seed", 4242)))
	var at: Vector2i
	if arg("at") != "":
		var p := arg("at").split(",")
		at = Vector2i(int(p[0]), int(p[1]))
	else:
		var got := scout(col.home, 420, 14, Vector2i(56, 32), func(m, c):
			var sea: float = m[T.WATER]
			var bad: float = m[T.MOUNTAIN] + m[T.ICE] + m[T.ROCK]
			if sea < 0.28 or sea > 0.6 or bad > 0.06 or m[T.SAND] > 0.2 or m[T.FOREST] < 0.1 or m[T.GRASS] < 0.08:
				return 0.0
			if calm_air(c, 32) < 0.95:
				return 0.0
			return 1.0 + minf(m[T.FOREST], 0.2) * 4.0 - maxf(m[T.FOREST] - 0.3, 0.0) * 5.0 + minf(m[T.GRASS], 0.25) * 4.0 + m[T.BUSH] * 3.0 - absf(sea - 0.42) * 2.0 - absf(m[T.SAND] - 0.08) * 3.0 - bad * 4.0)
		for e in got:
			note("coast %.2f at %s" % [e[0], e[1]])
		at = got[mini(int(arg("pick", 0)), got.size() - 1)][1] if not got.is_empty() else col.home
	note("place %s calm=%.2f" % [at, calm_air(at, 32)])
	hero_to(Vector2(at) + Vector2(0, float(arg("away", 24))) if arg("hero") == "" else Vector2(at))
	reveal(at, 70)
	for q in arg("walk", "-17,0.7;-8.3,0.7;-4.3,-3.5;-2.9,-5;3,-5;5.6,-4.2;8.6,-1.6;9.4,4").split(";", false):
		_walk.append(Vector2(at) + Vector2(q.split_floats(",")[0], q.split_floats(",")[1]))
	if not _walk.is_empty():
		hero_to(_walk.pop_front())
	_herd(at + Vector2i(int(arg("hx", 4)), int(arg("hy", 0))), int(arg("herd", 6)))
	run(int(arg("pre", 90)))
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.012)))
	_at = Vector2(at)
	look(_at, float(arg("zoom", 2)))

## The game keeps a few wild grazers round the hero; here a herd of them stands on the grass near `p` and wanders.
func _herd(p: Vector2i, n: int) -> void:
	var spots: Array = []
	for y in range(-7, 8):
		for x in range(-9, 10):
			if terrain(p.x + x, p.y + y) == T.GRASS and (x + y * 3) % 4 == 0:
				spots.append(Vector2i(x, y))
	spots.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	for k in mini(n, spots.size()):
		sim.creatures.spawn(Defs.Creature.GRAZER, Vector2i(posmod(p.x + spots[k].x, Defs.WORLD_W), p.y + spots[k].y))
	note("herd of %d near %s" % [mini(n, spots.size()), p])

var _at := Vector2.ZERO
var _walk: Array = []

## The game's own walking keys (main.move_override), turn by turn.
func _step() -> void:
	var here := Vector2(sim.hero_x, sim.hero_y) / Defs.SUB
	while not _walk.is_empty() and here.distance_to(_walk[0]) < 0.35:
		_walk.pop_front()
	var m := Vector2i.ZERO
	if not _walk.is_empty():
		var d: Vector2 = _walk[0] - here
		m = Vector2i(int(signf(d.x)) if absf(d.x) > 0.2 else 0, int(signf(d.y)) if absf(d.y) > 0.2 else 0)
	main.move_override = m

func frame(i: int) -> void:
	_step()
	if i % 30 == 0:
		note("frame %d hero at %s" % [i, Vector2(sim.hero_x, sim.hero_y) / Defs.SUB - _at])
	look(_at + Vector2(float(i - frames / 2) * float(arg("pan", 1)) / (Defs.TILE_PX * main.zoom), 0.0), main.zoom)
