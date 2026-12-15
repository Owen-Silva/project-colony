extends RefCounted
## Freight round 1 (lane v023-freight1): per-vessel freight data (slots, crew, per-trip fuel) and the trip manifest of
## booked slots. Nothing books in the game yet (round 2 wires money and booking); these check the record: capacity in
## 20-crate slots, light-only planes, refusal while sailing, cleared at the trip end, saved/hashed only when present
## (a vessel that never carried freight saves exactly as before), and that today's barge timings are unchanged.
## Reuses test_transport.gd's fakes and helpers. Auto-discovered by run_tests.gd.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const TT = preload("res://tests/test_transport.gd")

func test_transport_freight_vessel_data(t) -> void:
	t.check(DT.slot_cap(DT.V_BARGE) == 6 and DT.slot_cap(DT.V_SHIP) == 20 and DT.slot_cap(DT.V_CARGO_PLANE) == 2
		and DT.slot_cap(DT.V_PASSENGER_PLANE) == 0, "slots: barge 6, ship 20, cargo plane 2, passenger plane 0")
	t.check(DT.crew_of(DT.V_BARGE) == 1 and DT.crew_of(DT.V_SHIP) == 3 and DT.crew_of(DT.V_CARGO_PLANE) == 2,
		"crew: barge 1, ship 3, cargo plane 2")
	t.check(DT.trip_fuel(DT.V_BARGE, 60) == 1 and DT.trip_fuel(DT.V_BARGE, 61) == 2 and DT.trip_fuel(DT.V_SHIP, 61) == 3
		and DT.trip_fuel(DT.V_SHIP, 0) == 0, "boats: 1 fuel per fuel_tiles, rounded up")
	var same := true
	for tiles in range(1, 400, 7):
		if DT.trip_fuel(DT.V_CARGO_PLANE, tiles) != AirRoute.fuel_for(tiles):
			same = false
	t.check(same, "a cargo plane's trip fuel is what it burns today (AirRoute.fuel_for)")
	t.check(Vessel.slots_for(41) == 3 and Vessel.slots_for(20) == 1 and Vessel.slots_for(0) == 0, "crates round up to slots")

func test_transport_freight_manifest_booking(t) -> void:
	var b: Dictionary = Vessel.make(1, 0, DT.V_BARGE, 0, 1, Vector2i(0, 0), 0)
	t.check(not b.has("mf") and Vessel.manifest(b).is_empty() and Vessel.slots_free(b) == 6, "a new barge: no manifest, 6 free slots")
	t.check(Vessel.book(b, 1001, Defs.Res.LOGS, 41), "book 41 logs (3 slots)")
	t.check(Vessel.book(b, 1002, Defs.Res.STONE, 60), "book 60 stone (3 slots)")
	t.check(Vessel.manifest_slots(b) == 6 and Vessel.slots_free(b) == 0, "barge full at 6 slots")
	t.check(not Vessel.book(b, 1003, Defs.Res.LOGS, 1), "a full barge refuses one more crate")
	t.check(Vessel.manifest(b) == [1001, Defs.Res.LOGS, 41, -1, 1002, Defs.Res.STONE, 60, -1], "manifest = who, which good, how many, booking (none)")
	t.check(not Vessel.book(b, 1003, Defs.Res.LOGS, 0) and not Vessel.book(b, 1003, -1, 5)
		and not Vessel.book(b, 1003, Defs.RES_COUNT, 5), "bad bookings refused")
	var p: Dictionary = Vessel.make(2, 0, DT.V_CARGO_PLANE, 0, 1, Vector2i(0, 0), 0)
	t.check(not Vessel.book(p, 1001, Defs.Res.LOGS, 20), "a cargo plane refuses heavy goods")
	t.check(Vessel.book(p, 1001, Defs.Res.BREAD, 40) and not Vessel.book(p, 1001, Defs.Res.WOOL, 1), "a cargo plane holds 2 slots")
	var s: Dictionary = Vessel.make(3, 0, DT.V_SHIP, 0, 1, Vector2i(0, 0), 0)
	s.st = Vessel.ST_SAILING
	t.check(not Vessel.book(s, 1001, Defs.Res.LOGS, 20) and not s.has("mf"), "no booking on a vessel at sea")
	Vessel.manifest_clear(b)
	t.check(not b.has("mf") and Vessel.slots_free(b) == 6, "clearing empties it")

func test_transport_freight_manifest_trip_and_save(t) -> void:
	# Two identical barge lines; only the first has a booked manifest. Timings (outpost line: departs 361, arrives
	# 1761, unloads to 2121) must match exactly: the manifest changes nothing about how the boat runs.
	var w1: Array = TT._river()
	var w2: Array = TT._river()
	var runs := [w1, w2]
	var vs: Array = []
	for w in runs:
		var s = w[0]
		var tr = w[1]
		t.check(tr.apply_line(s, 0, TT._barge_cmd(w[2], w[3])) == Lines.R_OK, "barge line accepted")
		t.check(tr.buffer_add(s, w[2], Defs.Res.LOGS, 120) == 120, "120 logs buffered")
		vs.append(tr.vessels_of(0)[0])
	var plain_js: String = TT._js(w2[1])
	t.check(not plain_js.contains("\"mf\""), "no manifest key on a vessel without freight (old save shape)")
	t.check(Vessel.book(vs[0], 1001, Defs.Res.LOGS, 120), "book the whole load (6 slots) on barge 1")
	var js: String = TT._js(w1[1])
	t.check(js.contains("\"mf\""), "the manifest is saved")
	var re = TT._reload(w1[1])
	t.check(TT._js(re) == js and str(re.canonical()) == str(w1[1].canonical()), "manifest JSON round trip and hash exact")
	t.check(str(w1[1].canonical()) != str(w2[1].canonical()), "the manifest is in the state hash")
	var rv: Dictionary = re.vessels_of(0)[0]
	t.check(Vessel.manifest(rv) == [1001, Defs.Res.LOGS, 120, -1] and typeof(Vessel.manifest(rv)[0]) == TYPE_INT, "loaded manifest is ints")
	for tick in [361, 1761, 2120]:
		for w in runs:
			TT._run_to(w[0], w[1], tick)
		t.check(int(vs[0].st) == int(vs[1].st) and int(vs[0].t1) == int(vs[1].t1) and str(vs[0].hold) == str(vs[1].hold),
			"tick %d: same state with or without a manifest (st %d t1 %d)" % [tick, int(vs[0].st), int(vs[0].t1)])
	t.check(int(vs[0].st) == Vessel.ST_UNLOADING and Vessel.manifest_slots(vs[0]) == 6, "manifest kept through the trip")
	for w in runs:
		TT._run_to(w[0], w[1], 2121)
	t.check(not vs[0].has("mf") and int(vs[0].t1) == int(vs[1].t1) and int(vs[0].t1) == 3521, "trip over: manifest cleared, heads home on time")
	t.check(TT._js(w1[1]) == TT._js(w2[1]), "after the trip both worlds save identically")
