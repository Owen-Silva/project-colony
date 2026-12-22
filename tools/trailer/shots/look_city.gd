extends "res://tools/trailer/shot_base.gd"
## Look test: the game's own Developed city (420 people). --zoom, --day (share of the day), --dx/--dy tiles from the hall.

func setup() -> void:
	frames = 60
	land(int(arg("seed", 4242)), {"dev_start": "city"})
	var h: Vector2i = col.home
	for b in col.buildings:
		if String(b.kind) == "town_hall":
			h = Vector2i(int(b.x) + 1, int(b.y) + 1)
	hero_to(Vector2(h) + Vector2(0, 40))
	reveal(h, 90)
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.3)))
	run(int(arg("run", 300)))
	_at = Vector2(h) + Vector2(float(arg("dx", 0)), float(arg("dy", 0)))
	look(_at, float(arg("zoom", 1)))

var _at := Vector2.ZERO

func frame(i: int) -> void:
	look(_at + Vector2(float(i) / (Defs.TILE_PX * main.zoom), 0.0), main.zoom)
