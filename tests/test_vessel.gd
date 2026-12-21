extends RefCounted
## Lane v022-tr-core (plan lane B): vessel movement and the air route, pure functions only. pos_of / sub_of at every
## waypoint and across the x-wrap, leg timings against plan 2.2 (barge 14, ship 9, plane 3 ticks per tile), load
## times (60 ticks per 20 units), next_wp, headings, plane fuel and range, the fallback water validator, command
## waypoint parsing, line filters (planes: light goods only) and the reason texts.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Transport = preload("res://sim/transport/transport.gd")

class FakeWorld:
	extends RefCounted
	var water := {}
	func terrain_peek(x: int, y: int) -> int:
		return Defs.Terrain.WATER if water.has(Vector2i(posmod(x, Defs.WORLD_W), y)) else Defs.Terrain.GRASS

static func _sailing(kind: int, pts: Array, t0: int) -> Dictionary:
	var v := Vessel.make(1, 0, kind, 1, 1, pts[0], t0)
	v.pts = pts
	v.st = Vessel.ST_SAILING
	v.t0 = t0
	Vessel.forget(v)
	v.t1 = t0 + Vessel.leg_ticks(v)
	return v

func test_pos_at_every_waypoint(t) -> void:
	var pts := [Vector2i(100, 50), Vector2i(130, 50), Vector2i(130, 80), Vector2i(150, 100), Vector2i(151, 100)]
	for kind in [DT.V_BARGE, DT.V_SHIP, DT.V_CARGO_PLANE]:
		var v := _sailing(kind, pts, 1000)
		var c := Vessel.cum_of(v)
		var tpt := int(DT.vdef(kind).tpt)
		t.check(int(v.tpt) == tpt, "tpt from the table (%d)" % kind)
		for i in pts.size():
			var at := 1000 + c[i]
			var p := Vessel.pos_of(v, float(at))
			var q: Vector2i = pts[i]
			t.check(p.is_equal_approx(Vector2(q.x + 0.5, q.y + 0.5)), "pos_of at waypoint %d kind %d: %s" % [i, kind, p])
			var s := Vessel.sub_of(v, at)
			t.check(s == Vector2i(q.x * Defs.SUB + Defs.SUB / 2, q.y * Defs.SUB + Defs.SUB / 2), "sub_of at waypoint %d" % i)
			t.check(Vessel.tile_of(v, at) == q, "tile_of at waypoint %d" % i)
		t.check(c[c.size() - 1] == Vessel.route_len(pts) * tpt, "leg ticks = route length x tpt")
		# before departure and after arrival the vessel sits on its ends
		t.check(Vessel.tile_of(v, 0) == pts[0], "clamped before t0")
		t.check(Vessel.tile_of(v, 1 << 40) == pts[pts.size() - 1], "clamped after t1")
	# a docked vessel is drawn on its berth
	var d := Vessel.make(2, 0, DT.V_BARGE, 1, 1, Vector2i(7, 9), 0)
	t.check(Vessel.pos_of(d, 55.0) == Vector2(7.5, 9.5), "docked: berth centre")
	t.check(Vessel.heading_of(d, 55.0) == Vector2.ZERO, "docked: no heading")

func test_pos_across_wrap(t) -> void:
	var w := Defs.WORLD_W
	var pts := [Vector2i(w - 4, 200), Vector2i(3, 200), Vector2i(3, 210)]
	t.check(Vessel.leg_len(pts[0], pts[1]) == 7, "wrapped leg length 7 (got %d)" % Vessel.leg_len(pts[0], pts[1]))
	var v := _sailing(DT.V_SHIP, pts, 0)
	var tpt := int(v.tpt)
	var prev := Vessel.pos_of(v, 0.0)
	for k in 7 * tpt + 1:
		var p := Vessel.pos_of(v, float(k))
		t.check(p.x >= 0.0 and p.x < float(w), "x stays in [0, WORLD_W) at %d" % k)
		var step := absf(p.x - prev.x)
		step = minf(step, float(w) - step)
		t.check(step <= 1.0 / float(tpt) + 0.001, "never jumps across the map at %d" % k)
		var s := Vessel.sub_of(v, k)
		t.check(s.x >= 0 and s.x < Defs.WORLD_W_SUB, "sub x in range at %d" % k)
		prev = p
	# 4 tiles in, it is exactly on the seam: tile 0
	t.check(Vessel.tile_of(v, 4 * tpt) == Vector2i(0, 200), "on the seam after 4 tiles (got %s)" % Vessel.tile_of(v, 4 * tpt))
	t.check(Vessel.heading_of(v, 1.0).x > 0.99, "heading east across the seam")
	var last := Vessel.pos_of(v, float(3 * tpt))
	t.check(last.x > float(w) - 1.0, "one tile before the seam it is on the last column (%s)" % last)

func test_timings_plan_2_2(t) -> void:
	t.check(int(DT.vdef(DT.V_BARGE).tpt) == 14 and int(DT.vdef(DT.V_BARGE).cap) == 120 and int(DT.vdef(DT.V_BARGE).get("range")) == 400, "barge 14 / 120 / 400")
	t.check(int(DT.vdef(DT.V_SHIP).tpt) == 9 and int(DT.vdef(DT.V_SHIP).cap) == 400 and int(DT.vdef(DT.V_SHIP).get("range")) == 3000, "ship 9 / 400 / 3000")
	t.check(int(DT.vdef(DT.V_CARGO_PLANE).tpt) == 3 and int(DT.vdef(DT.V_CARGO_PLANE).cap) == 40 and int(DT.vdef(DT.V_CARGO_PLANE).get("range")) == 1500, "plane 3 / 40 / 1500")
	t.check(DT.LETTER_TPT[DT.M_BARGE] == 8 and DT.LETTER_TPT[DT.M_SHIP] == 6 and DT.LETTER_TPT[DT.M_PLANE] == 2, "courier 8 / 6 / 2")
	t.check(DT.GIFT_CAP[DT.M_BARGE] == 40 and DT.GIFT_CAP[DT.M_SHIP] == 80 and DT.GIFT_CAP[DT.M_PLANE] == 40, "gift caps 40 / 80 / 40")
	# plan example: a 500-tile letter takes 3000 ticks by ship, 1000 by plane
	var pts := [Vector2i(0, 10), Vector2i(500, 10)]
	t.check(Transport.letter_ticks(DT.M_SHIP, pts) == 3000, "ship letter over 500 tiles = 3000 ticks")
	t.check(Transport.letter_ticks(DT.M_PLANE, pts) == 1000, "plane letter over 500 tiles = 1000 ticks")
	t.check(AirRoute.flight_ticks(pts[0], pts[1], DT.V_CARGO_PLANE) == 1500, "cargo plane 500 tiles = 1500 ticks")
	var b := _sailing(DT.V_BARGE, [Vector2i(0, 10), Vector2i(100, 10)], 0)
	t.check(Vessel.leg_ticks(b) == 1400, "barge 100 tiles = 1400 ticks")
	t.check(Vessel.load_ticks(0) == 0 and Vessel.load_ticks(1) == 60 and Vessel.load_ticks(20) == 60 and Vessel.load_ticks(21) == 120 and Vessel.load_ticks(400) == 1200, "load 60 ticks per 20 units, rounded up")
	t.check(DT.DEPART_PCT == 50 and DT.DEPART_WAIT == 1800, "depart at 50% or after 1800 ticks")

func test_next_wp_and_heading(t) -> void:
	var pts := [Vector2i(0, 0), Vector2i(10, 0), Vector2i(10, 10)]
	var v := _sailing(DT.V_BARGE, pts, 0)
	t.check(Vessel.next_wp(v, 0) == 1, "at the start: next is 1")
	t.check(Vessel.next_wp(v, 14 * 5) == 1, "half way along leg 0: next is 1")
	t.check(Vessel.next_wp(v, 14 * 10) == 1, "exactly on waypoint 1: it counts as reached at 1")
	t.check(Vessel.next_wp(v, 14 * 11) == 2, "on leg 1: next is 2")
	t.check(Vessel.heading_of(v, 5.0).is_equal_approx(Vector2(1, 0)), "east on leg 0")
	t.check(Vessel.heading_of(v, 14.0 * 15).is_equal_approx(Vector2(0, 1)), "south on leg 1")

func test_air_route(t) -> void:
	t.check(AirRoute.fuel_for(1) == 1 and AirRoute.fuel_for(40) == 1 and AirRoute.fuel_for(41) == 2 and AirRoute.fuel_for(400) == 10, "1 fuel per 40 tiles, rounded up")
	var w := Defs.WORLD_W
	t.check(AirRoute.length(Vector2i(10, 0), Vector2i(w - 10, 0)) == 20, "planes fly the short way round")
	t.check(AirRoute.check(Vector2i(0, 0), Vector2i(1500, 0), DT.V_CARGO_PLANE) == AirRoute.R_OK, "1500 tiles in range")
	t.check(AirRoute.check(Vector2i(0, 0), Vector2i(1501, 0), DT.V_CARGO_PLANE) == Lines.R_AIR_FAR, "1501 tiles: too far")
	t.check(AirRoute.route(Vector2i(1, 2), Vector2i(3, 4)) == [Vector2i(1, 2), Vector2i(3, 4)], "straight route")

func test_leg_water(t) -> void:
	var w := FakeWorld.new()
	for x in range(0, 50):
		w.water[Vector2i(x, 5)] = true
	var lw := Lines.LegWater.new()
	t.check(lw.validate(w, [Vector2i(0, 5), Vector2i(49, 5)], false, 400) == Lines.R_OK, "a straight river is fine")
	t.check(lw.validate(w, [Vector2i(0, 5), Vector2i(49, 5)], false, 40) == Lines.R_FAR, "longer than max: far")
	w.water.erase(Vector2i(20, 5))
	t.check(lw.validate(w, [Vector2i(0, 5), Vector2i(49, 5)], false, 400) == Lines.R_BLOCKED, "a land tile mid-leg: blocked")
	t.check(lw.validate(w, [Vector2i(0, 6), Vector2i(10, 6)], false, 400) == Lines.R_NO_WATER, "an end on land: no water")
	t.check(lw.validate(w, [Vector2i(0, 5)], false, 400) == Lines.R_TAMPERED, "one point: tampered")
	t.check(lw.length_of(w, [Vector2i(0, 5), Vector2i(3, 9)]) == 4, "length_of = Chebyshev route length")
	# wrap: water across the seam
	var ww := Defs.WORLD_W
	for x in range(ww - 5, ww):
		w.water[Vector2i(x, 7)] = true
	for x in range(0, 5):
		w.water[Vector2i(x, 7)] = true
	t.check(lw.validate(w, [Vector2i(ww - 5, 7), Vector2i(4, 7)], false, 400) == Lines.R_OK, "a river across the seam")

func test_lines_parsing_and_filters(t) -> void:
	t.check(Lines.pts_from_cmd([[1, 2], [3, 4]]) == [Vector2i(1, 2), Vector2i(3, 4)], "points parse")
	t.check(Lines.pts_from_cmd([[1.0, 2.0], [Defs.WORLD_W + 3, 4]]) == [Vector2i(1, 2), Vector2i(3, 4)], "floats (JSON) and x wrap")
	t.check(Lines.pts_from_cmd([[1, 2]]).is_empty(), "one point: refused")
	t.check(Lines.pts_from_cmd([[1, 2], [3, -1]]).is_empty(), "y off the map: refused")
	t.check(Lines.pts_from_cmd([[1, 2], ["x", 1]]).is_empty(), "junk: refused")
	t.check(Lines.pts_from_cmd("nope").is_empty(), "not an array: refused")
	var pl := Lines.make(1, 0, 1, 2, DT.V_CARGO_PLANE, [], 0, [Vector2i.ZERO, Vector2i(5, 0)], 0)
	t.check(Lines.carries(pl, Defs.Res.CLOTH) and not Lines.carries(pl, Defs.Res.LOGS), "planes: light goods only")
	var bg := Lines.make(2, 0, 1, 2, DT.V_BARGE, [Defs.Res.LOGS], 0, [Vector2i.ZERO, Vector2i(5, 0)], 0)
	t.check(Lines.carries(bg, Defs.Res.LOGS) and not Lines.carries(bg, Defs.Res.STONE), "filter")
	t.check(int(pl.len) == 5, "line length")
	for code in [1, 2, 3, 4, 5, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33]:
		t.check(Lines.reason_text(code, DT.V_BARGE) != "", "reason text for %d" % code)
	t.check(Lines.reason_text(Lines.R_FAR, DT.V_BARGE).contains("400"), "barge far text names 400")
	t.check(Lines.reason_text(Lines.R_FAR, DT.V_SHIP).contains("3000"), "ship far text names 3000")
	t.check(Lines.reason_text(Lines.R_NO_FUEL) == "No fuel in the town store: a refinery makes it", "no fuel text")
	t.check(Lines.reason_text(Lines.R_PORT_FULL) == "Dock full", "dock full text")

func test_defs_rows(t) -> void:
	for b in DT.BUILDINGS_TRANSPORT:
		var row: Dictionary = DT.BUILDINGS_TRANSPORT[b]
		t.check((row.cost as Array).size() == Defs.RES_COUNT_V023, "%s cost row keeps the pre-levels 22 goods" % b)
		t.check((Defs.bdef(b).cost as Array).size() == Defs.RES_COUNT, "%s bdef cost is padded to RES_COUNT" % b)
		t.check(DT.PORT_OF_BUILDING.has(b), "%s is a port" % b)
	var ids := []
	for n in DT.TECH_TRANSPORT:
		ids.append(n.id)
	t.check(ids == ["boatbuilding", "seafaring", "aviation"], "tech rows")
	for k in DT.VESSELS:
		var vd: Dictionary = DT.VESSELS[k]
		t.check(not (vd.ports as Array).is_empty() and not (vd.cost as Array).is_empty(), "vessel %d has ports and a cost" % k)
