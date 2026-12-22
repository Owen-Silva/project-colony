extends "res://tools/trailer/shot_base.gd"
## Shot 1: an untouched coast just after sunrise, nobody there yet. The camera drifts along the shore, 1 screen px per
## frame. --seed / --at=x,y / --pick=k (k-th best coast the scout found) choose the place.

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
	hero_to(Vector2(at) + Vector2(0, 90) if arg("hero") == "" else Vector2(at))
	reveal(at, 70)
	run(2)
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.012)))
	_at = Vector2(at)
	look(_at, float(arg("zoom", 2)))

var _at := Vector2.ZERO

func frame(i: int) -> void:
	look(_at + Vector2(float(i - frames / 2) / (Defs.TILE_PX * main.zoom), 0.0), main.zoom)
