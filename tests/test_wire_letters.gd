extends RefCounted
## Lane v023-wire: letters by vessel over the wire, and the plane letter's fuel (Owen 12-13).
## Covers the host's letter gate (Lockstep.letter_ok) on "mode" / "pts" (ship and plane letters pass, bad pts and modes
## are dropped, the gift cap follows the mode, a foot letter still needs its route and comes out byte for byte as
## before), Commands.letter (mode 0 = the old dict exactly; vessel pts as JSON-safe pairs, no pts key for a plane),
## the fuel rule (Letters.plane_fuel: 1 per DT.FUEL_TILES tiles, rounded up, at least 1; paid once at send from the
## sender's stock; short = refused with nothing changed and "Not enough fuel for the plane: needs N, have M."), a foot
## letter unchanged by any of it, and two lockstep peers fed the same commands through the gate and a JSON round trip
## (ship, plane and a refused plane letter): the same hash on both all the way.
## World helpers come from tests/test_letters_transport.gd (LT: two colonies, synthetic foot routes, ports with an
## open-water validator; its _ports stocks 20 fuel per airport owner).

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Letters = preload("res://sim/letters.gd")
const Lockstep = preload("res://net/lockstep.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const LT = preload("res://tests/test_letters_transport.gd")

const OLD_FOOT := {"type": "letter", "tick": 10, "to": 1, "text": "hi", "res": "logs", "n": 5, "route": "0123"}

static func _ship(pts, n := 0, res := "", mode := 2) -> Dictionary:   # mode 2 = DT.M_SHIP
	var d := Commands.letter(10, 1, "hi", res, n, "", mode)
	d["pts"] = pts
	return d

# ---------------------------------------------------------------------------------------------------- gate + builder

func test_wire_letters_gate_vessel_letters(t) -> void:
	t.check(Lockstep.LETTER_PTS == WaterRoute.MAX_PTS and Lockstep.LETTER_MODE_MAX == DT.M_PLANE,
		"pts cap %d = WaterRoute.MAX_PTS, modes up to the plane" % Lockstep.LETTER_PTS)
	var ship := Commands.letter(10, 1, "hi", "logs", 80, "", DT.M_SHIP, [Vector2i(5, 7), Vector2i(9, 7)])
	var ok := Lockstep.letter_ok(ship)
	t.check(ok == {"type": "letter", "tick": 10, "to": 1, "text": "hi", "res": "logs", "n": 80, "mode": DT.M_SHIP,
		"pts": [[5, 7], [9, 7]]}, "a ship letter passes (no foot route: no route key): %s" % [ok])
	var plane := Lockstep.letter_ok(Commands.letter(10, 1, "hi", "wool", 40, "", DT.M_PLANE))
	t.check(plane == {"type": "letter", "tick": 10, "to": 1, "text": "hi", "res": "wool", "n": 40, "mode": DT.M_PLANE},
		"a plane letter passes with no pts: %s" % [plane])
	var plane_rt := Lockstep.letter_ok(Commands.letter(10, 1, "hi", "", 0, "0123", DT.M_PLANE))
	t.check(String(plane_rt.get("route", "")) == "0123" and int(plane_rt.get("mode", 0)) == DT.M_PLANE,
		"a plane letter keeps its foot fallback route: %s" % [plane_rt])
	t.check(Lockstep.letter_ok(_ship([[5, 7], [9.0, 7.0]])).get("pts") == [[5, 7], [9, 7]],
		"whole floats (JSON) become ints")
	var big: Array = []
	for i in Lockstep.LETTER_PTS:
		big.append([i % 100, 7])
	t.check(not Lockstep.letter_ok(_ship(big)).is_empty(), "%d points pass" % Lockstep.LETTER_PTS)
	var bigger := big.duplicate()
	bigger.append([1, 7])
	var bad: Array = [
		[_ship("0123"), "pts not an Array"],
		[_ship([]), "pts empty"],
		[_ship([[5, 7]]), "1 point"],
		[_ship([[5, 7], [9]]), "a point that is not a pair"],
		[_ship([[5, 7], [9, 7, 1]]), "a point with 3 numbers"],
		[_ship([[5, 7], [9.5, 7]]), "a fractional coordinate"],
		[_ship([[5, 7], ["9", 7]]), "a coordinate as text"],
		[_ship([[5, 7], {"x": 9}]), "a point as a dict"],
		[_ship(bigger), "LETTER_PTS + 1 points"],
		[_ship([[5, 7], [9, 7]], 0, "", DT.M_FOOT), "pts on a foot letter"],
		[Commands.letter(10, 1, "hi", "", 0, "0", 4), "mode 4"],
		[Commands.letter(10, 1, "hi", "", 0, "0", -1), "mode -1"],
		[Commands.letter(10, 1, "hi", "", 0, "", 0), "foot letter, empty route"],
	]
	var m_text := Commands.letter(10, 1, "hi", "", 0, "0")
	m_text["mode"] = "2"
	bad.append([m_text, "mode as text"])
	var m_frac := Commands.letter(10, 1, "hi", "", 0, "0")
	m_frac["mode"] = 2.5
	bad.append([m_frac, "mode 2.5"])
	var no_route := Commands.letter(10, 1, "hi")
	no_route.erase("route")
	bad.append([no_route, "foot letter, no route key"])
	var bad_rt := Commands.letter(10, 1, "hi", "", 0, "9", DT.M_SHIP, [Vector2i(5, 7), Vector2i(9, 7)])
	bad.append([bad_rt, "vessel letter with a route of the wrong shape"])
	for b in bad:
		t.check(Lockstep.letter_ok(b[0]).is_empty(), "dropped: %s" % b[1])
	# The gift cap follows the mode: foot 20, barge 40, ship 80, plane 40.
	for e in [[DT.M_FOOT, Letters.GIFT_CAP], [DT.M_BARGE, 40], [DT.M_SHIP, 80], [DT.M_PLANE, 40]]:
		var md: int = e[0]
		var cap: int = e[1]
		t.check(Letters.gift_cap(md) == cap, "gift cap of mode %d = %d" % [md, cap])
		var at := Lockstep.letter_ok(Commands.letter(10, 1, "hi", "wool", cap, "0", md))
		var over := Lockstep.letter_ok(Commands.letter(10, 1, "hi", "wool", cap + 1, "0", md))
		t.check(int(at.get("n", -1)) == cap and over.is_empty(), "mode %d: %d passes, %d dropped" % [md, cap, cap + 1])

func test_wire_letters_foot_unchanged(t) -> void:
	var c := Commands.letter(10, 1, "hi", "logs", 5, "0123")
	t.check(c == OLD_FOOT and JSON.stringify(c) == JSON.stringify(OLD_FOOT),
		"Commands.letter on foot = the old dict, same JSON bytes: %s" % JSON.stringify(c))
	var c0 := Commands.letter(10, 1, "hi", "logs", 5, "0123", 0, [Vector2i(1, 1), Vector2i(2, 2)])
	t.check(JSON.stringify(c0) == JSON.stringify(OLD_FOOT), "mode 0 with pts given: still the old dict (pts ignored)")
	var ok := Lockstep.letter_ok(c)
	t.check(ok == OLD_FOOT and JSON.stringify(ok) == JSON.stringify(OLD_FOOT),
		"the gate gives the same foot dict back, same bytes: %s" % JSON.stringify(ok))
	var with_m0 := c.duplicate()
	with_m0["mode"] = 0
	t.check(JSON.stringify(Lockstep.letter_ok(with_m0)) == JSON.stringify(OLD_FOOT),
		"an explicit mode 0 is dropped from the forwarded dict")
	var ship := Commands.letter(10, 1, "hi", "", 0, "", DT.M_SHIP, [Vector2i(5, 7), Vector2i(9, 7)])
	t.check(ship.get("pts") == [[5, 7], [9, 7]] and typeof(ship.pts[0]) == TYPE_ARRAY,
		"vessel pts go out as [x, y] pairs (JSON-safe): %s" % [ship.get("pts")])
	t.check(not Commands.letter(10, 1, "hi", "", 0, "", DT.M_PLANE).has("pts"), "a plane letter has no pts key")
	# The sim: the same foot letter built both ways gives the same state, and nothing fuel-related moves.
	var hs: Array = []
	var fuel_ok := true
	for way in 2:
		var s = LT._duo(t, 6301)
		if s == null:
			return
		LT._ports(s, LT.ALL, LT.ALL)
		var f0: int = int(s.players[0].colony.stock[Defs.Res.FUEL])
		var rt: String = LT._route_for(s, 0, 1)
		var cmd: Dictionary = Commands.letter(s.tick, 1, "on foot", "", 0, rt, 0, []) if way == 0 \
			else {"type": "letter", "tick": s.tick, "to": 1, "text": "on foot", "res": "", "n": 0, "route": rt}
		cmd["by"] = 0
		s.enqueue_net(cmd)
		s.apply_due()
		fuel_ok = fuel_ok and int(s.players[0].colony.stock[Defs.Res.FUEL]) == f0 and s.letters.couriers.size() == 1 \
			and not s.letters.couriers[0].has("mode") and not s.letters.letters[0].has("mode")
		hs.append(s.state_hash())
	t.check(fuel_ok, "a foot letter: one courier, old shape (no mode), no fuel taken")
	t.check(hs.size() == 2 and hs[0] == hs[1], "the same state hash either way (%s)" % [hs])

# ---------------------------------------------------------------------------------------------------- fuel

func test_wire_letters_plane_fuel_rule(t) -> void:
	var o := Vector2i(100, 50)
	var cases: Array = [[0, 1], [1, 1], [39, 1], [40, 1], [41, 2], [80, 2], [81, 3], [120, 3], [400, 10]]
	for e in cases:
		var got := Letters.plane_fuel([o, o + Vector2i(int(e[0]), 0)])
		t.check(got == int(e[1]), "%d tiles: %d fuel (got %d)" % [e[0], e[1], got])
	t.check(Letters.plane_fuel([o, o + Vector2i(30, 41)]) == 2, "Chebyshev: 30 x 41 = 41 tiles = 2 fuel")
	t.check(Letters.plane_fuel([Vector2i(5, 50), Vector2i(Defs.WORLD_W - 35, 50)]) == 1,
		"across the seam: 40 tiles the short way = 1 fuel")
	t.check(Letters.plane_fuel([o, o + Vector2i(30, 0), o + Vector2i(60, 0)]) == 2,
		"summed over the legs: 60 tiles = 2 fuel")
	var pts: Array = [o, o + Vector2i(41, 0)]
	var copy := pts.duplicate()
	Letters.plane_fuel(pts)
	t.check(pts == copy, "pure: its input is untouched")
	t.check(DT.FUEL_TILES == 40, "DT.FUEL_TILES = 40")

## Owen's airport on his berth, Sam's `dist` tiles east of it; Owen's fuel set to `fuel`.
static func _air(t, seed: int, dist: int, fuel: int):
	var s = LT._duo(t, seed)
	if s == null:
		return null
	LT._ports(s, [DT.P_AIRPORT], [])
	var b0: Vector2i = LT._berth(s, 0)
	var b1 := Vector2i(posmod(b0.x + dist, Defs.WORLD_W), b0.y)
	s.transport.add_port(s, 1, DT.P_AIRPORT, 0, b1, b1)
	s.players[0].colony.stock[Defs.Res.FUEL] = fuel
	LT._give(s, 0, Defs.Res.WOOL, 50)
	return s

func test_wire_letters_plane_fuel_paid_once(t) -> void:
	for e in [[41, 2], [LT.GAP, 3]]:
		var dist: int = e[0]
		var want: int = e[1]
		var s = _air(t, 6302 + dist, dist, 5)
		if s == null:
			return
		var c0 = s.players[0].colony
		var wool0: int = int(c0.stock[Defs.Res.WOOL])
		LT._ev0(s)
		LT._send(s, 0, 1, DT.M_PLANE, "by plane", "wool", 10)
		t.check(s.letters.couriers.size() == 1 and int(s.letters.couriers[0].get("mode", 0)) == DT.M_PLANE,
			"%d tiles: the plane letter went (%s)" % [dist, LT._events_for(s, 0)])
		if s.letters.couriers.size() != 1:
			continue
		t.check(int(c0.stock[Defs.Res.FUEL]) == 5 - want and int(c0.stock[Defs.Res.WOOL]) == wool0 - 10,
			"%d tiles: %d fuel taken at send (5 -> %d), the 10 wool too" % [dist, want, int(c0.stock[Defs.Res.FUEL])])
		var f_after: int = int(c0.stock[Defs.Res.FUEL])
		var lid: int = int(s.letters.letters[0].id)
		LT._advance(s, s.tick + 4000)
		t.check(String(s.letters.letters[0].state) == "delivered" and LT._courier(s, lid).is_empty(),
			"%d tiles: delivered and the courier is home (%s)" % [dist, s.letters.letters[0].state])
		t.check(int(c0.stock[Defs.Res.FUEL]) == f_after, "%d tiles: the flight home is free (fuel %d)" % [dist,
			int(c0.stock[Defs.Res.FUEL])])

func test_wire_letters_plane_short_of_fuel(t) -> void:
	var s = _air(t, 6310, LT.GAP, 2)
	if s == null:
		return
	var c0 = s.players[0].colony
	LT._refused(t, s, LT._cmd(s, 0, 1, DT.M_PLANE, "by plane", "wool", 10),
		"Not enough fuel for the plane: needs 3, have 2.", "plane short of fuel")
	t.check(int(c0.stock[Defs.Res.FUEL]) == 2 and s.letters.letters.is_empty() and s.letters.couriers.is_empty(),
		"nothing taken, nothing sent (fuel %d)" % int(c0.stock[Defs.Res.FUEL]))
	# Reserved fuel is not free.
	c0.stock[Defs.Res.FUEL] = 5
	c0.stock_reserved[Defs.Res.FUEL] = 3
	LT._refused(t, s, LT._cmd(s, 0, 1, DT.M_PLANE, "by plane"), "needs 3, have 2", "plane with reserved fuel")
	c0.stock_reserved[Defs.Res.FUEL] = 0
	LT._ev0(s)
	LT._send(s, 0, 1, DT.M_PLANE, "now it flies")
	t.check(s.letters.couriers.size() == 1 and int(c0.stock[Defs.Res.FUEL]) == 2,
		"with 5 free it flies and 3 are taken (fuel %d, %s)" % [int(c0.stock[Defs.Res.FUEL]), LT._events_for(s, 0)])
	# Ship and barge letters never touch fuel.
	var w = LT._duo(t, 6311)
	if w == null:
		return
	LT._ports(w, [DT.P_HARBOUR, DT.P_DOCK], [DT.P_HARBOUR, DT.P_DOCK])
	w.players[0].colony.stock[Defs.Res.FUEL] = 0
	LT._send(w, 0, 1, DT.M_SHIP, "by ship")
	LT._send(w, 0, 1, DT.M_BARGE, "by barge")
	t.check(w.letters.couriers.size() == 2 and int(w.players[0].colony.stock[Defs.Res.FUEL]) == 0,
		"ship and barge letters go with no fuel at all (%s)" % [LT._events_for(w, 0)])

# ---------------------------------------------------------------------------------------------------- lockstep

## What a peer runs: the host's gate (letter_ok), a JSON round trip (the bundle), "by" stamped by the lockstep.
static func _wire_cmd(c: Dictionary, by: int) -> Dictionary:
	var ok := Lockstep.letter_ok(c)
	if ok.is_empty():
		return {}
	var back = JSON.parse_string(JSON.stringify(ok))
	if not (back is Dictionary):
		return {}
	back["by"] = by
	return back

func test_wire_letters_lockstep_two_peers(t) -> void:
	var a = LT._duo(t, 6320)
	var b = LT._duo(t, 6320)
	if a == null or b == null:
		return
	for s in [a, b]:
		LT._give(s, 0, Defs.Res.LOGS, 200)
		LT._give(s, 0, Defs.Res.WOOL, 50)
		LT._ports(s, [DT.P_HARBOUR, DT.P_AIRPORT], [DT.P_HARBOUR, DT.P_AIRPORT])
		s.players[1].colony.stock[Defs.Res.FUEL] = 1   # Sam can't afford a 3-fuel flight
	t.check(a.state_hash() == b.state_hash(), "same start")
	var b0: Vector2i = LT._berth(a, 0)
	var b1: Vector2i = LT._berth(a, 1)
	var mid := Vector2i(posmod(b0.x + LT.GAP / 2, Defs.WORLD_W), b0.y + 3)
	var raw: Array = [
		[Commands.letter(5, 1, "ship, logs", "logs", 60, "", DT.M_SHIP, [b0, mid, b1]), 0],
		[Commands.letter(9, 1, "plane, wool", "wool", 20, "", DT.M_PLANE), 0],
		[Commands.letter(14, 0, "plane, no fuel", "", 0, "", DT.M_PLANE), 1],
		[Commands.letter(20, 0, "ship back", "", 0, "", DT.M_SHIP, [b1, b0]), 1],
	]
	var cmds: Array = []
	for r in raw:
		var w := _wire_cmd(r[0], int(r[1]))
		t.check(not w.is_empty(), "the gate passes '%s'" % r[0].text)
		cmds.append(w)
	for c in cmds:
		a.enqueue_net(c.duplicate(true))
		b.enqueue_net(c.duplicate(true))
	var ok := true
	for i in 1800:
		a.step()
		b.step()
		if a.tick % 50 == 0 and a.state_hash() != b.state_hash():
			ok = false
			t.check(false, "peers diverged at tick %d" % a.tick)
			break
	t.check(ok and a.state_hash() == b.state_hash(), "same hash on both peers after %d ticks" % a.tick)
	t.check(JSON.stringify(a.letters.to_dict()) == JSON.stringify(b.letters.to_dict()), "same letters save on both")
	var n: int = a.letters.letters.size() if a.letters != null else -1
	t.check(n == 3, "three letters went, Sam's plane with 1 fuel did not (%d)" % n)
	if n != 3:
		return
	var modes: Array = []
	for l in a.letters.letters:
		modes.append(int(l.get("mode", 0)))
	t.check(modes == [DT.M_SHIP, DT.M_PLANE, DT.M_SHIP], "modes %s" % [modes])
	t.check(String(a.letters.letters[0].state) == "delivered" and String(a.letters.letters[1].state) == "delivered",
		"Owen's ship and plane letters delivered (%s / %s)" % [a.letters.letters[0].state, a.letters.letters[1].state])
	for s in [a, b]:
		t.check(int(s.players[0].colony.stock[Defs.Res.FUEL]) == 17 and int(s.players[1].colony.stock[Defs.Res.FUEL]) == 1,
			"fuel: Owen paid 3 once (20 -> %d), Sam kept his 1 (%d)" % [int(s.players[0].colony.stock[Defs.Res.FUEL]),
			int(s.players[1].colony.stock[Defs.Res.FUEL])])
	var arr: Array = LT._news(a, "arrived")
	var line_ok := false
	for e in arr:
		line_ok = line_ok or String(e.get("line", "")).begins_with("A ship from Owen")
	t.check(line_ok, "the ship's arrival news carries its line (%s)" % [arr])
