extends "res://tools/trailer/town_shot.gd"
## Shot 6: the harbour of the grown town: a cargo ship comes in and ties up, others lie at the quay, a plane crosses.
## The vessels are the transport system's own; they stand on straight all-water legs into the berth.

const Vessel = preload("res://sim/transport/vessel.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
var _at: Vector2

func _vessel(kind: int) -> Dictionary:
	var tr = sim.transport
	var v: Dictionary = Vessel.make(tr._new_id(), 0, kind, 0, 0, Vector2i.ZERO, 0)
	tr.vessels[int(v.id)] = v
	return v

func dock(kind: int, port: int, berth: Vector2i) -> void:
	var v := _vessel(kind)
	v.pts = [berth]
	v.st = Vessel.ST_LOADING
	v.at = port
	v.to = 0
	v.t0 = sim.tick
	v.t1 = Vessel.FAR
	Vessel.forget(v)

## On its leg a -> b, arriving `left` ticks from now.
func sail(kind: int, a: Vector2i, b: Vector2i, port: int, left: int) -> void:
	var v := _vessel(kind)
	v.pts = [a, b]
	v.st = Vessel.ST_SAILING
	v.at = 0
	v.to = port
	Vessel.forget(v)
	var lt: int = Vessel.leg_ticks(v)
	v.t1 = sim.tick + left
	v.t0 = v.t1 - lt
	note("vessel kind %d leg %d ticks, in %d" % [kind, lt, left])

func setup() -> void:
	frames = int(arg("frames", 180))
	grow()
	var tr = sim.transport
	var pid: int = tr.port_of_building(int(town.port_ids.get("harbour", 0)))
	var berth: Vector2i = tr.ports[pid].berth if tr.ports.has(pid) else home
	var far := sea_lane(berth)
	note("berth %s lane to %s ports=%d" % [berth, far, tr.ports.size()])
	reveal(far, 60)
	run(30)
	at_day(float(arg("day", 0.62)))
	calm()
	sail(DT.V_SHIP, far, berth, pid, int(arg("left", 130)))
	var side := Vector2(far - berth).normalized()
	var off := Vector2i((side.orthogonal() * 5.0).round())
	for s in [1, -1]:
		var a: Vector2i = berth + Vector2i((side * 9.0).round()) + off * s
		if wet(a):
			sail(DT.V_BARGE, a, w(a + Vector2i((side * 34.0).round())), pid, 1500)
	var pl := Vector2(berth) + Vector2(-46, 18)
	sail(DT.V_CARGO_PLANE, Vector2i(pl), Vector2i(Vector2(berth) + Vector2(60, -26)), pid, int(arg("plane", 900)))
	_at = Vector2(berth) + side * float(arg("out", 6)) + Vector2(float(arg("dx", 0)), float(arg("dy", 0)))
	look(_at, float(arg("zoom", 2)))

func frame(i: int) -> void:
	look(_at + Vector2.RIGHT * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
