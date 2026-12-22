extends "res://tools/trailer/town_shot.gd"
## Shot 6: the harbour of the grown town. Real lines of the game's own transport: a ship line to a second harbour down
## the coast, and (--air=1) cargo planes between two airports. The sim runs until a ship is about to come in, then the
## camera rolls.

const Vessel = preload("res://sim/transport/vessel.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
var _at: Vector2
var _pan := Vector2.RIGHT

func _port(kind: String, at: Vector2i) -> int:
	var id := int(town.put({"kind": kind, "at": at}))
	return int(sim.transport.port_of_building(id)) if id != 0 else 0

func _way(a: Vector2i, b: Vector2i, vk: int) -> Array:
	var vd := DT.vdef(vk)
	var p = WaterRoute.plan(sim.world, a, b, bool(vd.get("deep", false)), int(vd.get("range", 400)))
	if not p.done or p.result.size() < 2 or Lines.check_route(sim.world, sim.transport.water, vk, p.result) != Lines.R_OK:
		return []
	return p.result

func _line(a: int, b: int, vk: int, res: Array, pts: Array, n: int) -> bool:
	var ri: Array = []
	for r in res:
		ri.append(Defs.res_index(r))
	var had: int = sim.transport.lines_of(0).size()
	main._enq(Commands.line(sim.tick, a, b, vk, ri, 2, pts.map(func(q): return [int(q.x), int(q.y)]), n))
	run(3)
	var ok: bool = sim.transport.lines_of(0).size() > had
	note("line %s %d->%d x%d %s" % [DT.vdef(vk).name, a, b, n, "open" if ok else "refused: %s" % Lines.reason_text(int(sim.transport.last_reason))])
	return ok

## The other end of the ship line: a second harbour the game accepts, a good way off by sea.
func _far_harbour(a: Dictionary) -> int:
	var spots: Array = []
	for y in range(home.y - 62, home.y + 63, 2):
		for x in range(home.x - 62, home.x + 63, 2):
			var d := Vector2(x - a.berth.x, y - a.berth.y).length()
			if d > 34.0 and wet(Vector2i(x, y)) != wet(Vector2i(x + 5, y + 2)) and col.placement_error("harbour", posmod(x, Defs.WORLD_W), y) == "":
				spots.append([d, Vector2i(x, y)])
	spots.sort_custom(func(p, q): return p[0] > q[0])
	var tried: Array = []
	for q in spots:
		if tried.size() >= 6:
			break
		if tried.any(func(t): return Vector2(t - q[1]).length() < 9.0):
			continue
		tried.append(q[1])
		var id := _port("harbour", q[1])
		if id != 0:
			var way := _way(a.berth, sim.transport.ports[id].berth, DT.V_SHIP)
			note("far harbour %s d=%.0f way=%d" % [q[1], q[0], way.size()])
			if not way.is_empty():
				_line(int(town.port_a), id, DT.V_SHIP, ["planks", "stone"], way, int(arg("ships", 4)))
				return id
	note("no far harbour, spots=%d" % spots.size())
	return 0

func setup() -> void:
	frames = int(arg("frames", 180))
	crew = 2
	grow()
	var tr = sim.transport
	town.port_a = tr.port_of_building(int(town.port_ids.get("harbour", 0)))
	var a: Dictionary = tr.ports[town.port_a]
	for e in [["logs", 900], ["stone", 900], ["planks", 900], ["cloth", 200], ["bread", 300], ["wool", 200], ["iron", 300],
			["parts", 200], ["steel", 300], ["fuel", 600], ["engine", 40]]:
		cheat("give", e)
	run(2)
	sim.events.clear()
	_far_harbour(a)
	var docks: Array = []                       # small boats between two docks of the same shore
	for e in [Vector2i(0, 9), Vector2i(0, -14)]:
		town.port_ids.erase("dock")
		var dp: Vector2i = town.port("dock", Vector2i(a.berth) + e, 14)
		if dp.x >= 0 and town.port_ids.has("dock"):
			docks.append(int(tr.port_of_building(int(town.port_ids.dock))))
	if docks.size() == 2:
		var bw := _way(tr.ports[docks[0]].berth, tr.ports[docks[1]].berth, DT.V_BARGE)
		note("docks %s way=%d" % [docks, bw.size()])
		if not bw.is_empty():
			_line(docks[0], docks[1], DT.V_BARGE, ["logs", "stone"], bw, int(arg("barges", 2)))
	if arg("air", "1") != "":
		var p1 := airport(Vector2i(int(a.berth.x) + int(arg("ax", -3)), home.y + int(arg("ay", -36))))
		var p2 := airport(Vector2i(int(a.berth.x) + int(arg("bx", -3)), home.y + int(arg("by", 36))))
		if p1 != 0 and p2 != 0 and p1 != p2:
			_line(tr.port_of_building(p1), tr.port_of_building(p2), DT.V_CARGO_PLANE, ["cloth", "bread"], [], 3)
	note("said %s" % str(sim.events).left(200))
	# Let the lines run until a ship is `left` ticks out, and (at best) a plane passes over during the shot.
	var left := int(arg("left", 160))
	var best := -1
	var t0: int = sim.tick
	var ship: Dictionary = {}
	while sim.tick - t0 < int(arg("limit", 40000)):
		for k in 10:
			sim.step()
		sim.events.clear()
		sim.storm_t = 0
		for v in tr.vessels.values():
			if int(v.kind) == DT.V_SHIP and int(v.st) == Vessel.ST_SAILING and int(v.to) == int(town.port_a) \
					and absi(int(v.t1) - sim.tick - left) <= 10:
				best = 1 if _plane_near(a.berth) else 0
				ship = v
		if best == 1 or (best == 0 and sim.tick - t0 > int(arg("limit", 40000)) * 2 / 3):
			break
		best = -1
	note("rolled %d ticks: %s; vessels %d" % [sim.tick - t0, ["no ship", "ship", "ship and plane"][best + 1], tr.vessels.size()])
	at_day(float(arg("day", 0.4)))
	calm()
	var from := Vector2(a.berth) + Vector2(12, 0)
	if not ship.is_empty():
		from = Vessel.pos_of(ship, float(sim.tick))
		note("ship at %s berth %s in %d ticks" % [from, a.berth, int(ship.t1) - sim.tick])
	reveal(Vector2i(from), 50)
	reveal(a.berth, 60)
	var side := (from - Vector2(a.berth)).normalized()
	_at = Vector2(a.berth) + side * float(arg("out", 3)) + Vector2(float(arg("dx", 0)), float(arg("dy", 0)))
	_pan = Vector2(signf(-side.x) if absf(side.x) > 0.3 else 1.0, 0)
	look(_at, float(arg("zoom", 2)))

## A plane in the air that comes within 9 tiles of `berth` while the shot runs.
func _plane_near(berth: Vector2i) -> bool:
	for v in sim.transport.vessels.values():
		if int(v.kind) == DT.V_CARGO_PLANE and int(v.st) == Vessel.ST_SAILING:
			for k in [60, 90, 120]:
				if sim.tick + k < int(v.t1) and (Vessel.pos_of(v, float(sim.tick + k)) - Vector2(berth)).length() < float(arg("near", 5)):
					return true
	return false

func frame(i: int) -> void:
	sim.events.clear()
	if i % 45 == 0 or i == frames - 1:
		var at: Array = []
		for v in sim.transport.vessels.values():
			if int(v.kind) != DT.V_CARGO_PLANE:
				var d: Vector2 = (Vessel.pos_of(v, float(sim.tick)) - _at) * Defs.TILE_PX * main.zoom
				if absf(d.x) < 1000.0 and absf(d.y) < 580.0:
					at.append("%s st%d %d,%d" % [DT.vdef(int(v.kind)).name, int(v.st), int(d.x) + 960, int(d.y) + 540])
		note("frame %d in the picture: %s" % [i, at])
	look(_at + _pan * float(i - frames / 2) * float(arg("pan", 0.5)) / (Defs.TILE_PX * main.zoom), main.zoom)
