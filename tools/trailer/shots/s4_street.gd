extends "res://tools/trailer/town_shot.gd"
## Shot 4: street level in the grown town. --part=day: people about their work, the camera follows the main street.
## --part=dusk: the same street as evening falls and the windows light up (--tpf sim ticks per film frame).

var tpf := 1
var _at: Vector2
var _dir := Vector2.RIGHT

func setup() -> void:
	var dusk := arg("part", "day") == "dusk"
	frames = int(arg("frames", 120))
	tpf = int(arg("tpf", 8 if dusk else 1))
	fires = 10 if dusk else 4
	crew = 0 if dusk else 2
	focus = Vector2(float(arg("dx", 0 if dusk else -11)), float(arg("dy", 1 if dusk else 5)))
	grow()
	at_day(float(arg("day", 0.655 if dusk else 0.3)))
	_at = Vector2(home) + Vector2(float(arg("dx", 0 if dusk else -11)), float(arg("dy", 1 if dusk else 5)))
	look(_at, float(arg("zoom", 2)))

func frame(i: int) -> void:
	for k in tpf - 1:
		sim.step()
	if tpf > 1:
		sim.events.clear()
	look(_at + _dir * float(i - frames / 2) / (Defs.TILE_PX * main.zoom), main.zoom)
