extends "res://tools/trailer/town_shot.gd"
## Shot 9, first half: the whole lit town at night, the camera pulls back through the game's own zoom steps.
## --zooms=2,1,0.5 --hold=50 (frames per step).

var _at: Vector2
var _z: PackedFloat64Array
var _hold := 50
var _tpf := 3

func setup() -> void:
	_z = arg("zooms", "2,1").split_floats(",")
	_hold = int(arg("hold", 75))
	_tpf = int(arg("tpf", 3))                # the night deepens while the camera pulls back
	era = 2
	frames = _hold * _z.size()
	fires = 14
	crew = 0
	grow(int(arg("spare", 100)))
	at_day(float(arg("day", 0.665)))
	run(int(arg("pre", 0)))
	calm()
	_at = Vector2(home) + Vector2(float(arg("dx", -4)), float(arg("dy", -1)))
	look(_at, _z[0])

func frame(i: int) -> void:
	for k in _tpf - 1:
		sim.step()
	sim.events.clear()
	var k := mini(i / _hold, _z.size() - 1)
	look(_at + Vector2.UP * float(i) / (Defs.TILE_PX * _z[k]), _z[k])
