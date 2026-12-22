extends "res://tools/trailer/shot_base.gd"
## Shot 4: street level in the grown town. --part=day: people about their work, the camera follows the main street.
## --part=dusk: the same street as evening falls and the windows light up (--tpf sim ticks per film frame).

const Town = preload("res://tools/trailer/town.gd")
var town
var tpf := 1
var _at: Vector2
var _dir := Vector2.RIGHT

func setup() -> void:
	var dusk := arg("part", "day") == "dusk"
	frames = int(arg("frames", 120))
	tpf = int(arg("tpf", 8 if dusk else 1))
	main.prefs.citizens = false
	land(int(arg("seed", 4242)), {"world_type": "sandbox", "sandbox_start": "empty", "instant_build": true})
	town = Town.new(sim, col.home, int(arg("plan", 7)))
	note("harbour at %s" % town.port("harbour", col.home, 40))
	town.plan()
	town.build(int(arg("people", 110)))
	note("town sites=%d missed=%d streets=%d" % [town.sites.size(), town.missed, town.runs.size()])
	reveal(col.home, 60)
	hero_to(Vector2(col.home) + Vector2(0, 40))
	sim.day_time = int(Defs.DAY_TICKS * 0.1)
	for k in 6:                                      # let the town spread out and get to work
		run(400)
		town.staff()
	sim.storm_t = 0
	sim.day_time = int(Defs.DAY_TICKS * float(arg("day", 0.655 if dusk else 0.3)))
	_at = Vector2(col.home) + Vector2(float(arg("dx", 0)), float(arg("dy", 1)))
	look(_at, float(arg("zoom", 2)))

func frame(i: int) -> void:
	for k in tpf - 1:
		sim.step()
	if tpf > 1:
		sim.events.clear()
	look(_at + _dir * float(i - frames / 2) / (Defs.TILE_PX * main.zoom), main.zoom)
