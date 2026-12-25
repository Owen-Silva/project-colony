extends RefCounted
## Lane v022-tr-core (plan lane C): the Transport sim against fakes (a FakeSim with FakeColony stock and a FakeWorld of
## water / bridge-deck tiles), stepped through the letters-pattern gate (step only when tick >= next_due). Covers every
## plan 2.8 case (route blocked mid-leg: turn back with the cargo; port destroyed docked / underway / waiting; storage
## full: unload waits; no fuel: no take-off; hero lands on the nearest shore; save/load mid-route; hash state; x-wrap),
## the outpost model and reverse lines (stock_reserved honoured), the 50% / 1800-tick departure rules, ship letters and
## gift caps, the firms seam, haul_target, conservation, exact JSON save/load, determinism, a 1000-tick fuzz, dormancy
## and a 40-vessel / 20-port / 30000-tick stress run that prints one parseable cost line.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Cargo = preload("res://sim/transport/cargo.gd")
const AirRoute = preload("res://sim/transport/air_route.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Sim = preload("res://sim/sim.gd")

const A_BERTH := Vector2i(10, 100)
const A_LAND := Vector2i(10, 99)
const B_BERTH := Vector2i(110, 100)
const B_LAND := Vector2i(110, 99)
const RIVER := [[10, 100], [60, 100], [110, 100]]     # 100 tiles: a barge leg is 1400 ticks
const C_BERTH := Vector2i(1000, 500)                  # airports 400 tiles apart: fuel 10, 1200 ticks
const D_BERTH := Vector2i(1400, 500)
const FAR := Vessel.FAR

# ---------------------------------------------------------------------------------------------------- fakes

class FakeWorld:
	extends RefCounted
	var water := {}
	var decks := {}           # Defs.tkey -> true: a bridge deck reads as GRAVEL (not water)
	func terrain_peek(x: int, y: int) -> int:
		if y < 0 or y >= Defs.WORLD_H:
			return Defs.Terrain.ICE
		var wx := posmod(x, Defs.WORLD_W)
		if decks.has(Defs.tkey(wx, y)):
			return Defs.Terrain.GRAVEL
		if water.has(Vector2i(wx, y)):
			return Defs.Terrain.WATER
		return Defs.Terrain.GRASS
	func is_deck(x: int, y: int) -> bool:   # mirrors World.is_deck (the one deck predicate)
		return not decks.is_empty() and decks.has(Defs.tkey(posmod(x, Defs.WORLD_W), y))
	func river(y: int, x0: int, x1: int) -> void:
		for x in range(x0, x1 + 1):
			water[Vector2i(posmod(x, Defs.WORLD_W), y)] = true

class FakeColony:
	extends RefCounted
	var stock: Array = Defs.zeros()
	var stock_reserved: Array = Defs.zeros()
	var store_cap: int = 1 << 40
	var cit = null
	func total() -> int:
		var n := 0
		for x in stock:
			n += int(x)
		return n
	func room_for(_r: int) -> int:
		return maxi(0, store_cap - total())
	func deposit_goods(r: int, n: int) -> int:
		var got := mini(n, room_for(r))
		if got > 0:
			stock[r] = int(stock[r]) + got
		return got
	func withdraw(r: int, n: int) -> int:
		var got := mini(n, maxi(0, int(stock[r]) - int(stock_reserved[r])))
		if got > 0:
			stock[r] = int(stock[r]) - got
		return got
	func hand_out(r: int, n: int) -> int:
		return withdraw(r, n)
	func note_moved(_r: int, _n: int) -> void:
		pass

class FakePlayer:
	extends RefCounted
	var colony

class FakeSim:
	extends RefCounted
	var tick: int = 0
	var world
	var players: Array = []
	var ev: Array = []

class StubWater:
	extends RefCounted
	var code := 4
	func validate(_world, _pts: Array, _deep_ok: bool, _max_len: int) -> int:
		return code
	func length_of(_world, pts: Array) -> int:
		return Vessel.route_len(pts)

# ---------------------------------------------------------------------------------------------------- helpers

static func _mk(n: int) -> FakeSim:
	var s := FakeSim.new()
	s.world = FakeWorld.new()
	for i in n:
		var c := FakeColony.new()
		if i == 0:
			for r in [Defs.Res.PLANKS, Defs.Res.PARTS, Defs.Res.IRON, Defs.Res.CLOTH, Defs.Res.STEEL]:
				c.stock[r] = 10000
			c.stock[Defs.Res.ENGINE] = 1000
		var pl := FakePlayer.new()
		pl.colony = c
		s.players.append(pl)
	return s

static func _tr():
	var tr = Transport.new()
	tr.water = Lines.LegWater.new()
	return tr

static func _col(s: FakeSim, pid: int) -> FakeColony:
	return s.players[pid].colony

## The letters-pattern gate: step only when tick >= next_due; sim events collected, view events dropped.
static func _run_to(s: FakeSim, tr, upto: int) -> void:
	while s.tick < upto:
		s.tick += 1
		if s.tick >= int(tr.next_due):
			tr.step(s)
		s.ev.append_array(tr.take_sim_events())
		tr.take_view_events()

## All goods: colony stock + port buffers + holds + lost + fuel burned.
static func _total(s: FakeSim, tr) -> int:
	var n := 0
	for pl in s.players:
		for x in pl.colony.stock:
			n += int(x)
	for id in tr.ports:
		for x in tr.ports[id].buf:
			n += int(x)
	for id in tr.vessels:
		for x in tr.vessels[id].hold:
			n += int(x)
	for x in tr.lost:
		n += int(x)
	return n + int(tr.burned)

## River row 100 (x 0..200), dock A (outpost) and dock B (outpost unless b_stock).
static func _river(b_stock := false) -> Array:
	var s := _mk(2)
	s.world.river(100, 0, 200)
	var tr = _tr()
	var a: int = tr.add_port(s, 0, DT.P_DOCK, 501, A_BERTH, A_LAND, 0, false)
	var b: int = tr.add_port(s, 0, DT.P_DOCK, 502, B_BERTH, B_LAND, 0, b_stock)
	return [s, tr, a, b]

static func _barge_cmd(a: int, b: int, dir := 0, res: Array = [], n := 1) -> Dictionary:
	return {"a": a, "b": b, "v": DT.V_BARGE, "res": res, "dir": dir, "n": n, "pts": RIVER}

static func _js(tr) -> String:
	return JSON.stringify(tr.to_dict())

## A JSON round trip into a fresh Transport (what the save file does).
static func _reload(tr):
	var d: Dictionary = JSON.parse_string(_js(tr))
	var t2 = _tr()
	t2.from_dict(null, d)
	return t2

func _find(evs: Array, k: String) -> Dictionary:
	for e in evs:
		if str(e.get("k", "")) == k:
			return e
	return {}

# ---------------------------------------------------------------------------------------------------- the outpost line

func test_outpost_line_timings(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b)) == Lines.R_OK, "barge line A->B accepted")
	t.check(int(_col(s, 0).stock[Defs.Res.PLANKS]) == 10000 - 40, "a barge costs 40 planks")
	t.check(int(_col(s, 0).stock[Defs.Res.PARTS]) == 10000 - 5, "a barge costs 5 parts")
	t.check(tr.buffer_add(s, a, Defs.Res.LOGS, 120) == 120, "120 logs into the outpost buffer")
	t.check(_col(s, 0).stock[Defs.Res.LOGS] == 0, "outpost model: buffered goods are not in stock")
	var v: Dictionary = tr.vessels_of(0)[0]
	var vid := int(v.id)
	_run_to(s, tr, 1)
	t.check(int(v.st) == Vessel.ST_LOADING and int(v.hold[Defs.Res.LOGS]) == 120, "loads 120 at tick 1")
	t.check(int(v.t1) == 361, "6 load units x 60 ticks (t1 %d)" % int(v.t1))
	_run_to(s, tr, 360)
	t.check(int(v.at) == a, "still docked at 360")
	_run_to(s, tr, 361)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.to) == b and int(v.t1) == 1761, "departs at 361, due 1761")
	t.check(int(tr.chk_at) == 600, "a departure arms the 600-tick recheck (%d)" % int(tr.chk_at))
	_run_to(s, tr, 1760)
	t.check(int(v.st) == Vessel.ST_SAILING, "still sailing at 1760")
	_run_to(s, tr, 1761)
	t.check(int(v.st) == Vessel.ST_UNLOADING and int(v.at) == b and int(v.t1) == 2121, "arrives 1761, unloads to 2121")
	_run_to(s, tr, 2120)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 0, "nothing unloaded before 2121")
	_run_to(s, tr, 2121)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "B buffer 120 at 2121")
	t.check(tr.freight.size() == 1 and int(tr.freight[0].units) == 120 and int(tr.freight[0].tick) == 2121,
		"one freight entry, 120 units at 2121")
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.to) == a and int(v.t1) == 3521, "a one-way line goes home empty")
	_run_to(s, tr, 3521)
	t.check(int(v.at) == a and int(v.st) == Vessel.ST_SLEEPING and int(v.t1) == FAR, "home at 3521, asleep")
	_run_to(s, tr, 4000)
	t.check(int(tr.next_due) == FAR, "nothing to do: next_due FAR")
	t.check(tr.vessel(vid).size() > 0 and _total(s, tr) == _col(s, 0).total() + 120, "conserved")

func test_outpost_wakes_on_cargo(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	t.check(tr.apply_line(s, 0, _barge_cmd(w[2], w[3])) == Lines.R_OK, "line")
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 50)
	t.check(int(v.st) == Vessel.ST_SLEEPING and int(v.t1) == FAR and int(tr.next_due) == FAR, "empty outpost: asleep")
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	t.check(int(v.t1) == 51 and int(tr.next_due) == 51, "buffer_add wakes it next tick")
	_run_to(s, tr, 411)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.t1) == 1811, "departs 411, due 1811")
	_run_to(s, tr, 2171)
	t.check(int(tr.buffer_of(w[3])[Defs.Res.LOGS]) == 120, "unloaded at 2171")

func test_depart_rules(t) -> void:
	# 20 of 120 (under 50%): waits DEPART_WAIT from the first goods aboard.
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	tr.apply_line(s, 0, _barge_cmd(w[2], w[3]))
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 20)
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 61)
	t.check(int(v.st) == Vessel.ST_SLEEPING and int(v.t1) == 1801, "20 units: sleeps to w0 + 1800 (%d)" % int(v.t1))
	_run_to(s, tr, 1800)
	t.check(int(v.at) == w[2], "still docked at 1800")
	_run_to(s, tr, 1801)
	t.check(int(v.st) == Vessel.ST_SAILING, "departs at 1801 with 20")
	# 60 of 120 = 50%: goes at once.
	w = _river()
	s = w[0]
	tr = w[1]
	tr.apply_line(s, 0, _barge_cmd(w[2], w[3]))
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 60)
	v = tr.vessels_of(0)[0]
	_run_to(s, tr, 180)
	t.check(int(v.st) == Vessel.ST_LOADING, "loading 60 to 181")
	_run_to(s, tr, 181)
	t.check(int(v.st) == Vessel.ST_SAILING, "60 = 50%: departs at 181")

func test_reverse_line_honours_reserved(t) -> void:
	var w: Array = _river(true)
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var c := _col(s, 0)
	c.stock[Defs.Res.STONE] = 100
	c.stock_reserved[Defs.Res.STONE] = 70
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b, 1, [Defs.Res.STONE])) == Lines.R_OK, "reverse line (home B)")
	var v: Dictionary = tr.vessels_of(0)[0]
	t.check(int(v.home) == b and int(v.at) == b, "based at B")
	_run_to(s, tr, 1)
	t.check(int(v.hold[Defs.Res.STONE]) == 30 and int(c.stock[Defs.Res.STONE]) == 70, "withdraws only the unreserved 30")
	_run_to(s, tr, 121)
	t.check(int(v.st) == Vessel.ST_SLEEPING and int(v.t1) == 1021, "stock-side: polls every 900 (t1 %d)" % int(v.t1))
	_run_to(s, tr, 1021)
	t.check(int(v.t1) == 1801, "then sleeps to the 1800 wait (t1 %d)" % int(v.t1))
	_run_to(s, tr, 1801)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.to) == a, "departs B->A at 1801")
	t.check(v.pts[0] == B_BERTH and v.pts[v.pts.size() - 1] == A_BERTH, "waypoints reversed")
	_run_to(s, tr, 3320)
	t.check(int(tr.buffer_of(a)[Defs.Res.STONE]) == 0, "not unloaded before 3321")
	_run_to(s, tr, 3321)
	t.check(int(tr.buffer_of(a)[Defs.Res.STONE]) == 30, "A buffer STONE 30 at 3321")
	t.check(int(c.stock_reserved[Defs.Res.STONE]) == 70 and int(c.stock[Defs.Res.STONE]) == 70, "reservation untouched")
	# An all-goods line at a stock-side port never withdraws.
	w = _river(true)
	s = w[0]
	tr = w[1]
	_col(s, 0).stock[Defs.Res.STONE] = 100
	tr.apply_line(s, 0, _barge_cmd(w[2], w[3], 1, []))
	_run_to(s, tr, 3000)
	t.check(int(_col(s, 0).stock[Defs.Res.STONE]) == 100 and int(tr.vessels_of(0)[0].at) == w[3],
		"empty filter at a stock-side port: nothing withdrawn, never leaves")

# ---------------------------------------------------------------------------------------------------- plan 2.8

func test_store_full_waits(t) -> void:
	var w: Array = _river(true)
	var s: FakeSim = w[0]
	var tr = w[1]
	var c := _col(s, 0)
	tr.apply_line(s, 0, _barge_cmd(w[2], w[3]))
	c.store_cap = c.total() + 50
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 2121)
	t.check(int(c.stock[Defs.Res.LOGS]) == 50 and int(v.hold[Defs.Res.LOGS]) == 70, "50 fit, 70 wait aboard")
	t.check(int(v.wait) == Lines.R_STORE_FULL and int(v.t1) == 2421, "waits R_STORE_FULL, retry 300")
	_run_to(s, tr, 2200)
	c.store_cap = 1 << 40
	_run_to(s, tr, 2421)
	t.check(int(c.stock[Defs.Res.LOGS]) == 120 and Vessel.hold_units(v) == 0, "the rest unloads at 2421")
	t.check(tr.freight_count() == 2 and int(tr.freight_last(int(v.line)).units) == 70 and tr.freight.size() == 1,
		"two freight deliveries (50 + 70); the log keeps the line's newest")
	t.check(int(v.wait) == 0 and int(v.st) == Vessel.ST_SAILING, "then goes home")

func test_dest_buffer_full_waits(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var b: int = w[3]
	tr.apply_line(s, 0, _barge_cmd(w[2], b))
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	t.check(tr.buffer_add(s, b, Defs.Res.STONE, 350) == 350, "B buffer 350 of 400")
	t.check(tr.buffer_add(s, b, Defs.Res.STONE, 100) == 50 and tr.buffer_add(s, b, Defs.Res.STONE, 1) == 0, "cap 400")
	t.check(int(tr.last_reason) == Lines.R_PORT_FULL, "full buffer: R_PORT_FULL")
	t.check(tr.port_take(b, Defs.Res.STONE, 50) == 50, "take 50 back")
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 2121)
	t.check(int(v.wait) == Lines.R_DEST_FULL and int(v.hold[Defs.Res.LOGS]) == 70, "waits R_DEST_FULL with 70")
	_run_to(s, tr, 2200)
	t.check(tr.port_take(b, Defs.Res.STONE, 350) == 350, "empty the stone")
	_run_to(s, tr, 2421)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "all 120 in B at 2421")

func test_plane_needs_fuel(t) -> void:
	var s := _mk(1)
	var tr = _tr()
	var c := _col(s, 0)
	var a: int = tr.add_port(s, 0, DT.P_AIRPORT, 601, C_BERTH, C_BERTH + Vector2i(0, 1), 0, false)
	var b: int = tr.add_port(s, 0, DT.P_AIRPORT, 602, D_BERTH, D_BERTH + Vector2i(0, 1), 0, false)
	t.check(tr.apply_line(s, 0, {"a": a, "b": b, "v": DT.V_CARGO_PLANE, "res": [], "dir": 0, "n": 1}) == Lines.R_OK,
		"plane line (no waypoints needed)")
	t.check(int(c.stock[Defs.Res.STEEL]) == 9960 and int(c.stock[Defs.Res.ENGINE]) == 998, "plane cost paid")
	var l: Dictionary = tr.lines_of(0)[0]
	t.check(int(l.len) == 400 and l.pts.size() == 2, "air route = the 2 berths, 400 tiles")
	tr.buffer_add(s, a, Defs.Res.CLOTH, 40)
	tr.buffer_add(s, a, Defs.Res.LOGS, 10)
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 121)
	t.check(int(v.hold[Defs.Res.CLOTH]) == 40 and int(v.hold[Defs.Res.LOGS]) == 0, "light goods only")
	t.check(int(v.wait) == Lines.R_NO_FUEL and int(v.t1) == 421 and int(v.at) == a, "no fuel: no take-off, retry 421")
	_run_to(s, tr, 200)
	c.stock[Defs.Res.FUEL] = 25
	_run_to(s, tr, 420)
	t.check(int(v.at) == a, "still grounded at 420")
	_run_to(s, tr, 421)
	t.check(int(v.st) == Vessel.ST_SAILING and int(v.t1) == 1621, "takes off at 421 (400 x 3 ticks)")
	t.check(int(c.stock[Defs.Res.FUEL]) == 15 and int(tr.burned) == 10, "burns 10 fuel")
	_run_to(s, tr, 1741)
	t.check(int(tr.buffer_of(b)[Defs.Res.CLOTH]) == 40, "40 cloth at B at 1741")
	t.check(int(c.stock[Defs.Res.FUEL]) == 5 and int(tr.burned) == 20, "the empty return burns 10 more")
	t.check(int(tr.buffer_of(a)[Defs.Res.LOGS]) == 10, "logs stay behind")

func test_bridge_mid_route_turns_back(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	tr.apply_line(s, 0, _barge_cmd(a, b))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var l: Dictionary = tr.lines_of(0)[0]
	_run_to(s, tr, 500)
	s.world.decks[Defs.tkey(80, 100)] = true
	_run_to(s, tr, 599)
	var before := Vessel.pos_of(v, 600.0)
	_run_to(s, tr, 600)
	t.check(int(l.state) == Lines.ST_BLOCKED and int(l.reason) == Lines.R_BLOCKED, "recheck at 600 blocks the line")
	t.check(v.pts.size() == 3 and v.pts[0] == A_BERTH and v.pts[1] == Vector2i(60, 100) and v.pts[2] == A_BERTH,
		"turns back at the next waypoint: %s" % str(v.pts))
	t.check(int(v.to) == a and int(v.wait) == Lines.R_BLOCKED and int(v.t1) == 1761, "back to A by 1761")
	t.check(Vessel.pos_of(v, 600.0).is_equal_approx(before), "position continuous across the turn")
	_run_to(s, tr, 1761)
	t.check(int(v.at) == a and int(v.st) == Vessel.ST_SLEEPING and int(v.t1) == FAR, "home, asleep while blocked")
	t.check(int(v.hold[Defs.Res.LOGS]) == 120, "cargo kept")
	_run_to(s, tr, 2000)
	s.world.decks.clear()
	_run_to(s, tr, 2399)
	t.check(int(l.state) == Lines.ST_BLOCKED, "still blocked until the 2400 recheck")
	_run_to(s, tr, 2400)
	t.check(int(l.state) == Lines.ST_OK and int(v.t1) == 2401, "2400 recheck clears it and wakes the barge")
	_run_to(s, tr, 2401)
	t.check(int(v.st) == Vessel.ST_SAILING, "departs 2401")
	_run_to(s, tr, 4161)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "delivered at 4161")

func test_block_at_departure(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	s.world.decks[Defs.tkey(80, 100)] = true
	t.check(tr.apply_line(s, 0, _barge_cmd(a, w[3])) == Lines.R_BLOCKED, "a deck refuses a new line")
	s.world.decks.clear()
	t.check(tr.apply_line(s, 0, _barge_cmd(a, w[3])) == Lines.R_OK, "line")
	s.world.decks[Defs.tkey(80, 100)] = true
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	var l: Dictionary = tr.lines_of(0)[0]
	_run_to(s, tr, 361)
	t.check(int(v.at) == a and int(v.wait) == Lines.R_BLOCKED and int(v.t1) == FAR, "blocked at departure: stays")
	t.check(int(l.state) == Lines.ST_BLOCKED and int(tr.chk_at) == 600, "line blocked, recheck armed")
	_run_to(s, tr, 700)
	s.world.decks.clear()
	_run_to(s, tr, 1201)
	t.check(int(v.st) == Vessel.ST_SAILING, "1200 recheck clears, departs 1201")

func test_seam_water_validator(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var stub := StubWater.new()
	tr.water = stub
	t.check(tr.apply_line(s, 0, _barge_cmd(w[2], w[3])) == Lines.R_NODRAFT, "the validator seam decides (stub 4)")
	stub.code = 0
	t.check(tr.apply_line(s, 0, _barge_cmd(w[2], w[3])) == Lines.R_OK, "stub 0: accepted")
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	_run_to(s, tr, 500)
	stub.code = Lines.R_FAR
	_run_to(s, tr, 600)
	var l: Dictionary = tr.lines_of(0)[0]
	t.check(int(l.state) == Lines.ST_BLOCKED and int(l.reason) == Lines.R_FAR, "the recheck goes through the seam")

func test_port_destroyed_docked(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	tr.apply_line(s, 0, _barge_cmd(a, w[3], 0, [Defs.Res.LOGS]))
	tr.buffer_add(s, a, Defs.Res.LOGS, 30)
	tr.buffer_add(s, a, Defs.Res.STONE, 50)
	var before := _total(s, tr)
	_run_to(s, tr, 10)
	t.check(int(tr.vessels_of(0)[0].hold[Defs.Res.LOGS]) == 30, "30 logs aboard, stone left (filter)")
	tr.remove_port(s, 501)
	t.check(tr.vessels.is_empty() and tr.lines.is_empty() and tr.port(a).is_empty(), "port, line and vessel gone")
	t.check(int(_col(s, 0).stock[Defs.Res.LOGS]) == 30 and int(_col(s, 0).stock[Defs.Res.STONE]) == 50,
		"hold and buffer back to stock")
	t.check(_total(s, tr) == before, "conserved")
	tr.remove_port(s, 501)
	t.check(_total(s, tr) == before, "removing it again is a no-op")

func test_port_destroyed_underway_hero_lands(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	tr.apply_line(s, 0, _barge_cmd(a, b))
	_run_to(s, tr, 5)
	var v: Dictionary = tr.vessels_of(0)[0]
	t.check(int(v.st) == Vessel.ST_SLEEPING, "asleep, nothing to carry")
	t.check(tr.apply_board(s, 0, {"port": a, "to": b}, A_LAND) == Lines.R_OK, "hero boards")
	t.check(int(v.hero) == 1 and int(tr.hero_aboard(0)) == int(v.id) and int(v.t1) == 6, "aboard; wakes next tick")
	var evs: Array = tr.take_sim_events()
	t.check(not _find(evs, "hero_board").is_empty(), "hero_board event")
	_run_to(s, tr, 6)
	t.check(int(v.st) == Vessel.ST_SAILING, "a hero aboard: departs at once, empty")
	_run_to(s, tr, 700)
	var vt := Vessel.tile_of(v, 700)
	t.check(vt.y == 100, "mid-river")
	tr.remove_port(s, 502)
	evs = tr.take_sim_events()
	var e := _find(evs, "hero_land")
	t.check(not e.is_empty() and int(e.pid) == 0 and e.tile == Vector2i(vt.x - 1, 99),
		"hero lands on the nearest shore %s (barge at %s)" % [str(e.get("tile")), str(vt)])
	t.check(tr.vessels.is_empty() and int(tr.hero_aboard(0)) == 0, "vessel lost")

func test_port_destroyed_while_waiting(t) -> void:
	var w: Array = _river(true)
	var s: FakeSim = w[0]
	var tr = w[1]
	var c := _col(s, 0)
	tr.apply_line(s, 0, _barge_cmd(w[2], w[3]))
	c.store_cap = c.total() + 50
	tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
	var before := _total(s, tr)
	_run_to(s, tr, 2200)
	t.check(int(tr.vessels_of(0)[0].wait) == Lines.R_STORE_FULL, "waiting to unload at B")
	tr.remove_port(s, 501)
	t.check(tr.vessels.is_empty(), "the far end went: unloaded and removed")
	t.check(int(tr.lost[Defs.Res.LOGS]) == 70 and int(c.stock[Defs.Res.LOGS]) == 50, "storage full: 70 lost")
	t.check(_total(s, tr) == before, "conserved (lost counted)")

func test_hero_rules(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	tr.apply_line(s, 0, _barge_cmd(a, b))
	_run_to(s, tr, 5)
	t.check(tr.apply_board(s, 0, {"port": 999, "to": b}, A_LAND) == Lines.R_NO_PORT, "no port")
	t.check(tr.apply_board(s, 1, {"port": a, "to": b}, A_LAND) == Lines.R_NOT_YOURS, "not yours")
	t.check(tr.apply_board(s, 0, {"port": a, "to": b}, Vector2i(30, 99)) == Lines.R_HERO_FAR, "hero too far")
	t.check(tr.apply_board(s, 0, {"port": b, "to": a}, B_LAND) == Lines.R_NO_VESSEL, "no vessel at B")
	t.check(tr.apply_board(s, 0, {"port": a, "to": b}, A_BERTH + Vector2i(0, 4)) == Lines.R_OK, "within 4 of the berth")
	t.check(tr.apply_board(s, 0, {"port": a, "to": b}, A_LAND) == Lines.R_ABOARD, "already aboard")
	_run_to(s, tr, 1406)
	var e := _find(s.ev, "hero_land")
	t.check(not e.is_empty() and e.tile == B_LAND and int(e.pid) == 0, "lands at B's land tile at 1406")
	t.check(int(tr.hero_aboard(0)) == 0, "off the boat")

func test_line_del(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b, 0, [], 2)) == Lines.R_OK, "2 barges")
	tr.buffer_add(s, a, Defs.Res.LOGS, 140)
	var before := _total(s, tr)
	_run_to(s, tr, 500)
	var vs: Array = tr.vessels_of(0)
	t.check(vs.size() == 2 and int(vs[0].st) == Vessel.ST_SAILING and int(vs[1].hold[Defs.Res.LOGS]) == 20,
		"one sailing with 120, one waiting with 20")
	var lid := int(tr.lines_of(0)[0].id)
	t.check(tr.apply_line_del(s, 1, {"line": lid}) == Lines.R_NOT_YOURS, "not yours")
	t.check(tr.apply_line_del(s, 0, {"line": 999}) == Lines.R_NO_LINE, "no line")
	t.check(tr.apply_line_del(s, 0, {"line": lid}) == Lines.R_OK, "deleted")
	t.check(tr.vessels.size() == 1 and int(tr.buffer_of(a)[Defs.Res.LOGS]) == 20, "docked one unloads into A, removed")
	t.check(int(vs[0].line) == 0, "the sailing one finishes its leg")
	_run_to(s, tr, 2121)
	t.check(tr.vessels.is_empty() and int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "delivers, then goes")
	t.check(_total(s, tr) == before, "conserved")

## reach-3: turned back by a new bridge, then its line deleted: the goods aboard are unloaded where it lands.
func test_line_del_turned_back(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	tr.apply_line(s, 0, _barge_cmd(a, int(w[3])))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var before := _total(s, tr)
	_run_to(s, tr, 500)
	s.world.decks[Defs.tkey(80, 100)] = true
	_run_to(s, tr, 700)
	var v: Dictionary = tr.vessels_of(0)[0]
	t.check(int(v.to) == a and int(v.wait) != 0, "turned back with 120 logs")
	t.check(tr.apply_line_del(s, 0, {"line": int(v.line)}) == Lines.R_OK, "line deleted while it comes back")
	_run_to(s, tr, 4000)
	t.check(tr.vessels.is_empty(), "it is gone after landing")
	t.check(int(tr.buffer_of(a)[Defs.Res.LOGS]) == 120, "its 120 logs are at the dock it came back to (%d)" % int(tr.buffer_of(a)[Defs.Res.LOGS]))
	t.check(_total(s, tr) == before, "conserved (%d of %d)" % [_total(s, tr), before])

func test_migrants(t) -> void:
	var s := _mk(1)
	var tr = _tr()
	t.check(not tr.migrant_ship(s, 0, 5), "no harbour: no ship")
	var h: int = tr.add_port(s, 0, DT.P_HARBOUR, 701, Vector2i(300, 300), Vector2i(300, 299))
	t.check(not tr.migrant_ship(s, 0, 0), "nobody to bring")
	t.check(tr.migrant_ship(s, 0, 5), "a migrant ship")
	t.check(int(tr.next_due) == 600 and tr.has_state(), "due at 600")
	_run_to(s, tr, 599)
	t.check(_find(s.ev, "migrants").is_empty(), "not yet")
	_run_to(s, tr, 600)
	var e := _find(s.ev, "migrants")
	t.check(not e.is_empty() and int(e.n) == 5 and int(e.pid) == 0 and e.tile == Vector2i(300, 299),
		"5 arrive at the harbour land tile")
	t.check(tr.arrivals.is_empty() and int(tr.next_due) == FAR, "done")
	t.check(h > 0, "harbour id")

func test_haul_target_and_buffers(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	var near := Vector2i(20, 99)            # 10 tiles from A's land tile
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, -1) == 0, "no line: no target")
	tr.apply_line(s, 0, _barge_cmd(a, b, 0, [Defs.Res.LOGS]))
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, -1) == a, "outpost on a live line")
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, 30) == 0, "storage within 3x: haul to storage")
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, 31) == a, "storage beyond 3x: the port")
	t.check(tr.haul_target(s, 0, near, Defs.Res.STONE, -1) == 0, "the line does not carry stone")
	t.check(tr.haul_target(s, 1, near, Defs.Res.LOGS, -1) == 0, "another player's port")
	t.check(tr.haul_target(s, 0, Vector2i(75, 99), Defs.Res.LOGS, -1) == 0, "65 tiles: beyond HAUL_R")
	t.check(tr.haul_target(s, 0, B_LAND, Defs.Res.LOGS, -1) == 0, "a one-way line does not load at B")
	tr.lines_of(0)[0].state = Lines.ST_BLOCKED
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, -1) == 0, "blocked line")
	tr.lines_of(0)[0].state = Lines.ST_OK
	tr.set_port_stock_side(a, true)
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, -1) == 0, "stock-side port: haul to storage")
	tr.set_port_stock_side(a, false)
	t.check(tr.buffer_add(s, a, Defs.Res.LOGS, 500) == 400, "buffer cap 400")
	t.check(tr.haul_target(s, 0, near, Defs.Res.LOGS, -1) == 0, "full buffer")
	t.check(tr.buffer_add(s, 999, Defs.Res.LOGS, 5) == 0 and int(tr.last_reason) == Lines.R_NO_PORT, "missing port")
	t.check(tr.buffer_add(s, a, -1, 5) == 0 and tr.buffer_add(s, a, Defs.RES_COUNT, 5) == 0, "bad resource")
	t.check(tr.port_take(a, Defs.Res.LOGS, 1000) == 400 and tr.port_take(a, Defs.Res.LOGS, 1) == 0, "port_take")

func test_ship_letters(t) -> void:
	var s := _mk(2)
	s.world.river(300, 90, 210)
	var tr = _tr()
	var pts := [[100, 300], [200, 300]]
	var r: Dictionary = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_FOOT, "n": 5, "pts": pts})
	t.check(not bool(r.ok) and int(r.reason) == Lines.R_MODE, "on foot is not a vessel mode")
	r = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": 5, "pts": pts})
	t.check(int(r.reason) == Lines.R_NO_PORT, "sender has no harbour")
	var h0: int = tr.add_port(s, 0, DT.P_HARBOUR, 801, Vector2i(100, 300), Vector2i(100, 299))
	r = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": 5, "pts": pts})
	t.check(int(r.reason) == Lines.R_THEIR_PORT and int(tr.last_reason) == Lines.R_THEIR_PORT, "recipient has none")
	var h1: int = tr.add_port(s, 1, DT.P_HARBOUR, 802, Vector2i(200, 300), Vector2i(200, 299))
	r = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": 80, "pts": pts})
	t.check(bool(r.ok) and int(r.ticks) == 600 and int(r.cap) == 80, "ship: 100 tiles x 6 = 600, cap 80")
	t.check(int(r.from_port) == h0 and int(r.to_port) == h1, "ports named")
	t.check(int(tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": 81, "pts": pts}).reason) == Lines.R_GIFT,
		"81 by ship: too big")
	t.check(int(tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": -1, "pts": pts}).reason) == Lines.R_GIFT,
		"negative gift")
	r = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_BARGE, "n": 40, "pts": pts})
	t.check(bool(r.ok) and int(r.ticks) == 800, "barge via harbours: 100 x 8 = 800")
	t.check(int(tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_BARGE, "n": 41, "pts": pts}).reason) == Lines.R_GIFT,
		"41 by barge: too big")
	t.check(int(tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_SHIP, "n": 5, "pts": [[101, 300], [200, 300]]}).reason)
		== Lines.R_TAMPERED, "route must start at the sender's berth")
	var vp := [Vector2i(100, 300), Vector2i(200, 300)]
	t.check(tr.ship_letter_ok(s, 0, 1, DT.M_SHIP, 10, vp) == Lines.R_OK, "Vector2i waypoints accepted")
	s.world.decks[Defs.tkey(150, 300)] = true
	t.check(tr.ship_letter_ok(s, 0, 1, DT.M_SHIP, 10, vp) == Lines.R_BLOCKED, "a bridge blocks the letter route")
	tr.add_port(s, 0, DT.P_AIRPORT, 803, C_BERTH, C_BERTH + Vector2i(0, 1))
	tr.add_port(s, 1, DT.P_AIRPORT, 804, Vector2i(1300, 500), Vector2i(1300, 501))
	r = tr.apply_ship_letter(s, 0, {"to": 1, "mode": DT.M_PLANE, "n": 40, "pts": []})
	t.check(bool(r.ok) and int(r.ticks) == 600 and int(r.cap) == 40, "plane: 300 tiles x 2 = 600, cap 40")
	t.check(tr.vessels.is_empty() and tr.lines.is_empty(), "letters are stateless here")

func test_firms_seam(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	tr.apply_line(s, 0, _barge_cmd(a, b))
	var lid := int(tr.lines_of(0)[0].id)
	t.check(tr.freight_quote(lid, 120) == 0, "public ports, no rate: free")
	tr.set_line_rate(lid, 3)
	tr.set_port_owner(b, 7)
	tr.set_line_operator(lid, 5)
	t.check(tr.freight_quote(lid, 120) == 30, "3 x 6 + 2 x 6 at the private end = 30 (%d)" % tr.freight_quote(lid, 120))
	t.check(tr.freight_quote(lid, 1) == 5 and tr.freight_quote(lid, 0) == 0 and tr.freight_quote(999, 10) == 0,
		"rounding up, zero units, no line")
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	_run_to(s, tr, 2121)
	t.check(tr.freight.size() == 1, "one delivery")
	var f: Dictionary = tr.freight[0]
	t.check(int(f.fee) == 30 and int(f.op) == 5 and int(f.pid) == 0 and int(f.line) == lid and int(f.units) == 120,
		"freight entry %s" % str(f))
	tr.freight_trim(int(f.seq))
	t.check(tr.freight.is_empty() and int(tr.fseq) == int(f.seq) and tr.freight_count() == 0, "trimmed; seq keeps counting")
	tr.set_line_rate(lid, -4)
	t.check(int(tr.lines_of(0)[0].rate) == 0, "rate never negative")

func test_touches_deck(t) -> void:
	var w := FakeWorld.new()
	t.check(not Transport.touches_deck(w, Vector2i(10, 10), Vector2i(2, 2)), "no decks")
	t.check(not Transport.touches_deck(null, Vector2i(10, 10), Vector2i(2, 2)), "null world")
	t.check(not Transport.touches_deck(RefCounted.new(), Vector2i(10, 10), Vector2i(2, 2)), "a world without decks")
	w.decks[Defs.tkey(50, 50)] = true
	t.check(Transport.touches_deck(w, Vector2i(51, 50), Vector2i(2, 2)), "edge-adjacent")
	t.check(Transport.touches_deck(w, Vector2i(49, 49), Vector2i(2, 2)), "inside the footprint")
	t.check(not Transport.touches_deck(w, Vector2i(51, 51), Vector2i(2, 2)), "corner does not count")
	t.check(not Transport.touches_deck(w, Vector2i(53, 50), Vector2i(2, 2)), "two tiles away")
	w.decks.clear()
	w.decks[Defs.tkey(0, 50)] = true
	t.check(Transport.touches_deck(w, Vector2i(Defs.WORLD_W - 2, 50), Vector2i(2, 1)), "across the x-wrap")
	w.decks.clear()
	w.decks[Vector2i(5, 5)] = true   # World.is_deck keys by Defs.tkey only (bridges.gd marks footprint tile keys)
	t.check(not Transport.touches_deck(w, Vector2i(6, 5), Vector2i(1, 1)), "a Vector2i key is not a deck: World.is_deck is the one predicate")
	w.decks.clear()
	w.decks[Defs.tkey(5, 5)] = true
	t.check(Transport.touches_deck(w, Vector2i(6, 5), Vector2i(1, 1)), "the same tile by its tile key is")

func test_line_refusals(t) -> void:
	var w: Array = _river()
	var s: FakeSim = w[0]
	var tr = w[1]
	var a: int = w[2]
	var b: int = w[3]
	t.check(tr.apply_line(s, 0, _barge_cmd(a, 999)) == Lines.R_NO_PORT, "no port")
	t.check(tr.apply_line(s, 1, _barge_cmd(a, b)) == Lines.R_NOT_YOURS, "not yours")
	t.check(tr.apply_line(s, 0, _barge_cmd(a, a)) == Lines.R_SAME, "same port")
	var cmd := _barge_cmd(a, b)
	cmd.v = DT.V_SHIP
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_KIND, "ships need harbours")
	cmd.v = 99
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_KIND, "unknown vessel")
	cmd = _barge_cmd(a, b, 3)
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "dir 3")
	cmd = _barge_cmd(a, b)
	cmd.res = "x"
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "res not an array")
	cmd.res = [99]
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "res out of range")
	cmd.res = ["a"]
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "res not a number")
	cmd = _barge_cmd(a, b, 0, [], 0)
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_BERTHS, "n 0")
	cmd.n = 3
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_BERTHS, "3 barges on 2 berths")
	cmd = _barge_cmd(a, b)
	cmd.pts = [[11, 100], [110, 100]]
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "route not from A's berth")
	cmd.pts = [[10, 100]]
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_TAMPERED, "one waypoint")
	cmd.pts = [[10, 100], [200, 100], [10, 100], [200, 100], [110, 100]]
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_FAR, "660 tiles: beyond barge range 400")
	var c: int = tr.add_port(s, 0, DT.P_DOCK, 503, Vector2i(10, 101), Vector2i(10, 102), 0, false)
	cmd = {"a": a, "b": c, "v": DT.V_BARGE, "res": [], "dir": 0, "n": 1, "pts": [[10, 100], [10, 101]]}
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_NO_WATER, "a berth on land")
	var p1a: int = tr.add_port(s, 1, DT.P_DOCK, 504, Vector2i(150, 100), Vector2i(150, 99), 0, false)
	var p1b: int = tr.add_port(s, 1, DT.P_DOCK, 505, Vector2i(190, 100), Vector2i(190, 99), 0, false)
	cmd = {"a": p1a, "b": p1b, "v": DT.V_BARGE, "res": [], "dir": 0, "n": 1, "pts": [[150, 100], [190, 100]]}
	t.check(tr.apply_line(s, 1, cmd) == Lines.R_COST, "player 1 cannot pay")
	t.check(tr.lines.is_empty() and tr.vessels.is_empty() and int(_col(s, 0).stock[Defs.Res.PLANKS]) == 10000,
		"refusals change nothing")
	cmd = _barge_cmd(a, b, 0, [Defs.Res.STONE, Defs.Res.LOGS, Defs.Res.STONE], 2)
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_OK and tr.vessels.size() == 2, "2 barges")
	t.check(str(tr.lines_of(0)[0].res) == str([Defs.Res.LOGS, Defs.Res.STONE]), "filter deduplicated and sorted")
	t.check(int(_col(s, 0).stock[Defs.Res.PLANKS]) == 10000 - 80, "paid for 2")
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b)) == Lines.R_BERTHS, "A's berths are full")
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b, 1)) == Lines.R_OK, "a reverse line is based at B")
	var lid := int(tr.lines_of(0)[0].id)
	t.check(tr.apply_vessel(s, 0, {"line": lid}) == Lines.R_BERTHS, "no berth for a third")
	t.check(tr.apply_vessel(s, 0, {"line": 999}) == Lines.R_NO_LINE, "no line")
	t.check(tr.apply_vessel(s, 1, {"line": lid}) == Lines.R_NOT_YOURS, "not yours")
	var lid2 := int(tr.lines_of(0)[1].id)
	t.check(tr.apply_vessel(s, 0, {"line": lid2}) == Lines.R_OK and tr.vessels.size() == 4, "a second barge at B")
	_col(s, 0).stock[Defs.Res.PLANKS] = 0
	t.check(tr.apply_line(s, 0, _barge_cmd(a, c)) != Lines.R_OK, "still refused")
	for i in DT.MAX_LINES:
		tr.lines[9000 + i] = {"id": 9000 + i, "pid": 0, "a": 0, "b": 0, "state": Lines.ST_OK}
	t.check(tr.apply_line(s, 0, _barge_cmd(a, b)) == Lines.R_LINES, "32 lines max")
	# Planes: light goods only; range 1500.
	var s2 := _mk(1)
	var tr2 = _tr()
	var pa: int = tr2.add_port(s2, 0, DT.P_AIRPORT, 901, C_BERTH, C_BERTH + Vector2i(0, 1))
	var pb: int = tr2.add_port(s2, 0, DT.P_AIRPORT, 902, Vector2i(2600, 500), Vector2i(2600, 501))
	var pc: int = tr2.add_port(s2, 0, DT.P_AIRPORT, 903, D_BERTH, D_BERTH + Vector2i(0, 1))
	t.check(tr2.apply_line(s2, 0, {"a": pa, "b": pb, "v": DT.V_CARGO_PLANE, "res": []}) == Lines.R_AIR_FAR,
		"1600 tiles: beyond plane range")
	t.check(tr2.apply_line(s2, 0, {"a": pa, "b": pc, "v": DT.V_CARGO_PLANE, "res": [Defs.Res.LOGS]}) == Lines.R_LIGHT,
		"no logs by air")
	t.check(tr2.apply_line(s2, 0, {"a": pa, "b": pc, "v": DT.V_BARGE, "res": []}) == Lines.R_KIND,
		"no barges at airports")
	t.check(tr2.apply_line(s2, 0, {"a": pa, "b": pc, "v": DT.V_CARGO_PLANE, "res": [Defs.Res.CLOTH]}) == Lines.R_OK,
		"cloth by air")

func test_world_wrap_route(t) -> void:
	var s := _mk(1)
	var W := Defs.WORLD_W
	s.world.river(100, W - 60, W + 60)
	var tr = _tr()
	var a: int = tr.add_port(s, 0, DT.P_DOCK, 511, Vector2i(W - 40, 100), Vector2i(W - 40, 99), 0, false)
	var b: int = tr.add_port(s, 0, DT.P_DOCK, 512, Vector2i(30, 100), Vector2i(30, 99), 0, false)
	var cmd := {"a": a, "b": b, "v": DT.V_BARGE, "res": [], "dir": 0, "n": 1, "pts": [[W - 40, 100], [30, 100]]}
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_OK, "a line across the seam")
	t.check(int(tr.lines_of(0)[0].len) == 70, "70 wrapped tiles (%d)" % int(tr.lines_of(0)[0].len))
	tr.buffer_add(s, a, Defs.Res.LOGS, 120)
	var v: Dictionary = tr.vessels_of(0)[0]
	_run_to(s, tr, 361)
	t.check(int(v.t1) == 361 + 70 * 14, "70 x 14 ticks")
	var jumps := 0
	var prev := Vessel.tile_of(v, 361)
	for k in range(362, 361 + 980, 7):
		var q := Vessel.tile_of(v, k)
		if absi(Defs.wrap_dx(q.x, prev.x)) > 1 or q.y != 100 or q.x < 0 or q.x >= W:
			jumps += 1
		prev = q
	t.check(jumps == 0, "no jumps across the seam (%d)" % jumps)
	_run_to(s, tr, 361 + 980 + 360)
	t.check(int(tr.buffer_of(b)[Defs.Res.LOGS]) == 120, "delivered across the seam")

# ---------------------------------------------------------------------------------------------------- scenarios

## A busy world: barges (two-way, outpost <-> stock-side), ships (stock-side, filter), planes (two-way, fuel), a hero,
## a migrant ship, a port destroyed at 3000 and more cargo at 4000.
static func _busy() -> Array:
	var s := _mk(2)
	s.world.river(100, 0, 200)
	s.world.river(300, 90, 210)
	var tr = _tr()
	var c := _col(s, 0)
	c.stock[Defs.Res.LOGS] = 500
	c.stock[Defs.Res.STONE] = 300
	c.stock[Defs.Res.FUEL] = 200
	var a: int = tr.add_port(s, 0, DT.P_DOCK, 501, A_BERTH, A_LAND, 0, false)
	var b: int = tr.add_port(s, 0, DT.P_DOCK, 502, B_BERTH, B_LAND, 0, true)
	var h1: int = tr.add_port(s, 0, DT.P_HARBOUR, 503, Vector2i(100, 300), Vector2i(100, 299), 0, true)
	var h2: int = tr.add_port(s, 0, DT.P_HARBOUR, 504, Vector2i(200, 300), Vector2i(200, 299), 0, false)
	var pc: int = tr.add_port(s, 0, DT.P_AIRPORT, 505, C_BERTH, C_BERTH + Vector2i(0, 1), 0, true)
	var pd: int = tr.add_port(s, 0, DT.P_AIRPORT, 506, D_BERTH, D_BERTH + Vector2i(0, 1), 0, false)
	tr.apply_line(s, 0, _barge_cmd(a, b, 2, [], 2))
	tr.apply_line(s, 0, {"a": h1, "b": h2, "v": DT.V_SHIP, "res": [Defs.Res.STONE, Defs.Res.LOGS], "dir": 0, "n": 2,
		"pts": [[100, 300], [200, 300]]})
	tr.apply_line(s, 0, {"a": pc, "b": pd, "v": DT.V_CARGO_PLANE, "res": [Defs.Res.CLOTH, Defs.Res.WOOL], "dir": 2,
		"n": 1})
	tr.buffer_add(s, a, Defs.Res.LOGS, 200)
	tr.buffer_add(s, pd, Defs.Res.WOOL, 30)
	return [s, tr]

const BUSY_ACTS := {2: "board", 100: "migrant", 3000: "rm", 4000: "more"}

static func _do(act: String, s: FakeSim, tr) -> void:
	match act:
		"board":
			tr.apply_board(s, 0, {"port": tr.port_of_building(501), "to": tr.port_of_building(502)}, A_LAND)
		"migrant":
			tr.migrant_ship(s, 0, 5)
		"rm":
			tr.remove_port(s, 506)
		"more":
			tr.buffer_add(s, tr.port_of_building(501), Defs.Res.LOGS, 150)
		"deck":
			s.world.decks[Defs.tkey(80, 100)] = true
		"undeck":
			s.world.decks.clear()

## Like _run_to, running acts[tick] (between step tick and step tick + 1).
static func _drive(s: FakeSim, tr, upto: int, acts: Dictionary) -> void:
	while s.tick < upto:
		if acts.has(s.tick):
			_do(str(acts[s.tick]), s, tr)
		s.tick += 1
		if s.tick >= int(tr.next_due):
			tr.step(s)
		s.ev.append_array(tr.take_sim_events())
		tr.take_view_events()

static func _stocks(s: FakeSim) -> String:
	var out := ""
	for pl in s.players:
		out += str(pl.colony.stock)
	return out

func test_conservation_busy(t) -> void:
	var w: Array = _busy()
	var s: FakeSim = w[0]
	var tr = w[1]
	var base := _total(s, tr)
	var bad := 0
	var first := ""
	while s.tick < 6000:
		var before := _total(s, tr)
		var added := 0
		if s.tick == 4000:
			added = tr.buffer_add(s, tr.port_of_building(501), Defs.Res.LOGS, 150)
		elif BUSY_ACTS.has(s.tick):
			_do(str(BUSY_ACTS[s.tick]), s, tr)
		_run_to(s, tr, s.tick + 1)
		var after := _total(s, tr)
		if after != before + added:
			bad += 1
			if first == "":
				first = "tick %d: %d -> %d (+%d)" % [s.tick, before, after, added]
		base += added
	t.check(bad == 0, "goods never created or lost: %s" % first)
	t.check(_total(s, tr) == base, "end total %d == %d" % [_total(s, tr), base])
	t.check(tr.freight_count() >= 4, "lots delivered (%d)" % tr.freight_count())
	t.check(int(tr.burned) >= 10, "planes flew (burned %d)" % int(tr.burned))
	t.check(tr.port_of_building(506) == 0, "airport D destroyed")
	t.check(not _find(s.ev, "migrants").is_empty() and not _find(s.ev, "hero_land").is_empty(), "migrants + hero")

func test_save_load_mid_route_busy(t) -> void:
	var w1: Array = _busy()
	var w2: Array = _busy()
	var s1: FakeSim = w1[0]
	var s2: FakeSim = w2[0]
	var t1 = w1[1]
	var t2 = w2[1]
	_drive(s1, t1, 900, BUSY_ACTS)
	_drive(s2, t2, 900, BUSY_ACTS)
	var sailing := 0
	for id in t2.vessels:
		if int(t2.vessels[id].st) == Vessel.ST_SAILING:
			sailing += 1
	t.check(sailing >= 2, "vessels mid-route at 900 (%d)" % sailing)
	var js := _js(t2)
	t2 = _reload(t2)
	t.check(_js(t2) == js, "JSON round trip is exact")
	t.check(str(t2.canonical()) == str(t1.canonical()), "canonical equal after load")
	for id in t1.vessels:
		var v1: Dictionary = t1.vessels[id]
		var v2: Dictionary = t2.vessels[id]
		t.check(Vessel.pos_of(v1, 900.5).is_equal_approx(Vessel.pos_of(v2, 900.5)), "same position, vessel %d" % id)
	_drive(s1, t1, 6000, BUSY_ACTS)
	_drive(s2, t2, 6000, BUSY_ACTS)
	t.check(_js(t1) == _js(t2), "same transport state at 6000")
	t.check(_stocks(s1) == _stocks(s2), "same stocks at 6000")
	t.check(str(s1.ev) == str(s2.ev), "same sim events")

## perf-late: the freight log keeps the newest delivery of each line; the hash still counts every delivery, and an
## older save's full log loads into the same state (count, canonical, last shipment per line).
func test_freight_log_one_per_line_old_save(t) -> void:
	var w1: Array = _busy()
	var s1: FakeSim = w1[0]
	var t1 = w1[1]
	_drive(s1, t1, 6000, BUSY_ACTS)
	var n: int = t1.freight.size()
	t.check(int(t1.fseq) > n and n > 0, "more deliveries (%d) than log entries (%d)" % [int(t1.fseq), n])
	t.check(t1.freight_count() == int(t1.fseq), "count = every delivery")
	var lids := {}
	var newest: Dictionary = t1.freight[n - 1]
	for i in n:
		lids[int(t1.freight[i].line)] = true
		t.check(i == 0 or int(t1.freight[i].seq) > int(t1.freight[i - 1].seq), "log in seq order")
		t.check(int(newest.seq) >= int(t1.freight[i].seq), "newest last")
	t.check(lids.size() == n, "one entry per line")
	var d: Dictionary = JSON.parse_string(_js(t1))
	var keep := {}
	for f in d.freight:
		keep[int(f.seq)] = f
	for cut in [0, 2]:   # an old save: the full log (cut = deliveries freight_trim had dropped), no "ftrim" key
		var old: Array = []
		for q in range(cut + 1, int(t1.fseq) + 1):
			if keep.has(q):
				old.append(keep[q])
			else:
				var e: Dictionary = (keep[int(newest.seq)] as Dictionary).duplicate()
				e["seq"] = q
				e["units"] = q
				old.append(e)
		var od: Dictionary = d.duplicate(true)
		od.erase("ftrim")
		od["freight"] = old
		var t2 = _tr()
		t2.from_dict(null, od)
		t.check(t2.freight_count() == int(t1.fseq) - cut, "old save count %d (cut %d)" % [t2.freight_count(), cut])
		if cut == 0:
			t.check(str(t2.freight) == str(t1.freight), "old save log = one per line")
			t.check(str(t2.canonical()) == str(t1.canonical()), "old save canonical equal")
	var t3 = _reload(t1)
	t.check(str(t3.canonical()) == str(t1.canonical()) and _js(t3) == _js(t1), "new save round trip exact")
	for lid in lids:
		t.check(str(t3.freight_last(int(lid))) == str(t1.freight_last(int(lid))), "last shipment line %d" % int(lid))

func test_save_load_bridge_turnback(t) -> void:
	var acts := {500: "deck", 2000: "undeck"}
	var runs: Array = []
	for k in 2:
		var w: Array = _river()
		var s: FakeSim = w[0]
		var tr = w[1]
		tr.apply_line(s, 0, _barge_cmd(w[2], w[3]))
		tr.buffer_add(s, w[2], Defs.Res.LOGS, 120)
		_drive(s, tr, 1000, acts)
		if k == 1:
			var v: Dictionary = tr.vessels_of(0)[0]
			t.check(int(v.wait) == Lines.R_BLOCKED and v.pts.size() == 3, "mid turn-back at 1000")
			tr = _reload(tr)
		_drive(s, tr, 4500, acts)
		runs.append([_js(tr), _stocks(s), int(tr.buffer_of(w[3])[Defs.Res.LOGS])])
	t.check(str(runs[0]) == str(runs[1]), "loaded mid turn-back == never saved")
	t.check(int(runs[1][2]) == 120, "still delivers")

func test_determinism(t) -> void:
	var out: Array = []
	for k in 2:
		var w: Array = _busy()
		var s: FakeSim = w[0]
		_drive(s, w[1], 6000, BUSY_ACTS)
		out.append([str(w[1].canonical()), _stocks(s), str(s.ev), str(w[1].freight)])
	t.check(out[0][0] == out[1][0], "canonical equal over two runs")
	t.check(out[0][1] == out[1][1] and out[0][2] == out[1][2] and out[0][3] == out[1][3], "stocks/events/freight equal")

func test_hash_state(t) -> void:
	var tr = _tr()
	var empty := str(tr.canonical())
	t.check(not tr.has_state(), "a fresh Transport has no state")
	var s := _mk(1)
	tr.add_port(s, 0, DT.P_DOCK, 1, A_BERTH, A_LAND)
	t.check(tr.has_state() and str(tr.canonical()) != empty, "a port changes the hash")
	var h1 := str(tr.canonical())
	tr.buffer_add(s, 1, Defs.Res.LOGS, 1)
	t.check(str(tr.canonical()) != h1, "a buffer unit changes the hash")
	var t2 = _reload(tr)
	t.check(str(t2.canonical()) == str(tr.canonical()), "hash survives a save")

# ---------------------------------------------------------------------------------------------------- fuzz

static func _inv(tr) -> String:
	for id in tr.ports:
		var p: Dictionary = tr.ports[id]
		var tot := 0
		for x in p.buf:
			if int(x) < 0:
				return "negative buffer at port %d" % id
			tot += int(x)
		if tot > int(p.cap):
			return "buffer over cap at port %d" % id
	var based := {}
	for id in tr.vessels:
		var v: Dictionary = tr.vessels[id]
		var u := 0
		for x in v.hold:
			if int(x) < 0:
				return "negative hold, vessel %d" % id
			u += int(x)
		if u > Vessel.cap_of(v):
			return "hold over cap, vessel %d" % id
		if int(v.st) == Vessel.ST_SAILING:
			if not tr.ports.has(int(v.to)):
				return "vessel %d sails to a missing port" % id
		elif not tr.ports.has(int(v.at)):
			return "vessel %d docked at a missing port" % id
		if int(v.line) != 0 and not tr.lines.has(int(v.line)):
			return "vessel %d on a missing line" % id
		if int(v.line) != 0:
			based[int(v.home)] = int(based.get(int(v.home), 0)) + 1
	for h in based:
		if tr.ports.has(h) and int(based[h]) > int(tr.ports[h].berths):
			return "port %d over its berths" % h
	for id in tr.lines:
		var l: Dictionary = tr.lines[id]
		if not tr.ports.has(int(l.a)) or not tr.ports.has(int(l.b)):
			return "line %d to a missing port" % id
	return ""

static func _fuzz(rseed: int, swap_at: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = rseed
	var s := _mk(2)
	s.world.river(100, 0, 200)
	_col(s, 0).stock[Defs.Res.FUEL] = 300
	_col(s, 0).stock[Defs.Res.LOGS] = 400
	_col(s, 0).stock[Defs.Res.CLOTH] = 400
	var tr = _tr()
	var bid := 700
	var xs := [10, 40, 70, 100, 130, 160]
	for i in xs.size():
		var x: int = xs[i]
		bid += 1
		tr.add_port(s, 1 if i == 5 else 0, DT.P_DOCK, bid, Vector2i(x, 100), Vector2i(x, 99), 0, i % 2 == 0)
	bid += 1
	tr.add_port(s, 0, DT.P_AIRPORT, bid, Vector2i(1000, 500), Vector2i(1000, 501), 0, true)
	bid += 1
	tr.add_port(s, 0, DT.P_AIRPORT, bid, Vector2i(1060, 500), Vector2i(1060, 501), 0, false)
	var bad: Array = []
	var ops := 0
	var lines_ok := 0
	var max_v := 0
	var swapped_ok := true
	while s.tick < 1000:
		var keys: Array = tr.ports.keys()
		keys.sort()
		var lkeys: Array = tr.lines.keys()
		lkeys.sort()
		var roll := rng.randi_range(0, 99)
		var pa: int = keys[rng.randi_range(0, keys.size() - 1)] if not keys.is_empty() else 0
		var pb: int = keys[rng.randi_range(0, keys.size() - 1)] if not keys.is_empty() else 0
		var before := _total(s, tr)
		var check_same := false
		if roll < 12:
			tr.buffer_add(s, pa, rng.randi_range(0, Defs.RES_COUNT - 1), rng.randi_range(1, 150))
		elif roll < 18 and pa != 0 and pb != 0:
			var res: Array = []
			for k in rng.randi_range(0, 2):
				res.append([Defs.Res.LOGS, Defs.Res.CLOTH, Defs.Res.STONE, Defs.Res.WOOL][rng.randi_range(0, 3)])
			var A: Dictionary = tr.ports[pa]
			var lp := rng.randi_range(0, 1)
			var vk := rng.randi_range(1, 4)
			if rng.randi_range(0, 3) > 0:
				# Mostly well-formed: player 0, a vessel that fits A, B another port of the same kind.
				var same: Array = []
				for k2 in keys:
					if k2 != pa and int(tr.ports[k2].kind) == int(A.kind) and int(tr.ports[k2].pid) == int(A.pid):
						same.append(k2)
				if not same.is_empty():
					pb = same[rng.randi_range(0, same.size() - 1)]
				lp = int(A.pid)
				vk = DT.V_BARGE if int(A.kind) != DT.P_AIRPORT else DT.V_CARGO_PLANE + rng.randi_range(0, 1)
				if vk != DT.V_BARGE:
					res = [Defs.Res.CLOTH, Defs.Res.WOOL].slice(0, rng.randi_range(0, 2))
			var B: Dictionary = tr.ports[pb]
			if tr.apply_line(s, lp, {"a": pa, "b": pb, "v": vk, "res": res,
				"dir": rng.randi_range(0, 2), "n": rng.randi_range(1, 2),
				"pts": [[A.berth.x, A.berth.y], [B.berth.x, B.berth.y]]}) == Lines.R_OK:
				lines_ok += 1
			ops += 1
		elif roll < 20 and not lkeys.is_empty():
			tr.apply_vessel(s, 0, {"line": lkeys[rng.randi_range(0, lkeys.size() - 1)]})
		elif roll < 21 and not lkeys.is_empty():
			tr.apply_line_del(s, rng.randi_range(0, 1), {"line": lkeys[rng.randi_range(0, lkeys.size() - 1)]})
			check_same = true
		elif roll < 25 and pa != 0:
			tr.port_take(pa, rng.randi_range(0, Defs.RES_COUNT - 1), rng.randi_range(1, 100))
		elif roll < 28 and pa != 0:
			tr.apply_board(s, rng.randi_range(0, 1), {"port": pa, "to": pb}, tr.ports[pa].land)
			check_same = true
		elif roll < 29:
			var dk := Defs.tkey([25, 85, 145][rng.randi_range(0, 2)], 100)   # at most 3 decks: some routes stay open
			if s.world.decks.has(dk):
				s.world.decks.erase(dk)
			else:
				s.world.decks[dk] = true
		elif roll < 33:
			var c := _col(s, 0)
			c.store_cap = c.total() + rng.randi_range(0, 200) if rng.randi_range(0, 1) == 0 else 1 << 40
		elif roll < 34 and pa != 0:
			var p: Dictionary = tr.ports[pa]
			var kind := int(p.kind)
			var berth: Vector2i = p.berth
			var owner_pid := int(p.pid)
			tr.remove_port(s, int(p.bid))
			check_same = true
			bid += 1
			tr.add_port(s, owner_pid, kind, bid, berth, berth + Vector2i(0, -1), 0, rng.randi_range(0, 1) == 0)
		elif roll < 35:
			_col(s, 0).stock_reserved[Defs.Res.LOGS] = rng.randi_range(0, 400)
		if check_same and _total(s, tr) != before and bad.size() < 5:
			bad.append("op at tick %d changed the total %d -> %d" % [s.tick, before, _total(s, tr)])
		before = _total(s, tr)
		s.tick += 1
		if s.tick >= int(tr.next_due):
			tr.step(s)
		s.ev.append_array(tr.take_sim_events())
		tr.take_view_events()
		var after := _total(s, tr)
		if after != before and bad.size() < 5:
			bad.append("step %d changed the total %d -> %d" % [s.tick, before, after])
		var e := _inv(tr)
		if e != "" and bad.size() < 5:
			bad.append("tick %d: %s" % [s.tick, e])
		max_v = maxi(max_v, tr.vessels.size())
		if s.tick == swap_at:
			var js := _js(tr)
			tr = _reload(tr)
			swapped_ok = _js(tr) == js
	return {"canon": str(tr.canonical()), "ev": str(s.ev), "stock": _stocks(s), "bad": bad, "ops": ops,
		"swap": swapped_ok, "vessels": tr.vessels.size(), "freight": int(tr.fseq), "lines_ok": lines_ok, "max_v": max_v}

func test_fuzz_1000(t) -> void:
	var r1 := _fuzz(20261213, 500)
	var r2 := _fuzz(20261213, 500)
	var r3 := _fuzz(20261213, -1)
	t.check((r1.bad as Array).is_empty(), "fuzz invariants + conservation: %s" % str(r1.bad))
	t.check(bool(r1.swap), "mid-run save/load exact")
	t.check(r1.canon == r2.canon and r1.ev == r2.ev and r1.stock == r2.stock, "fuzz deterministic over two runs")
	t.check(r1.canon == r3.canon and r1.ev == r3.ev and r1.stock == r3.stock, "save/load at 500 == never saved")
	t.check(int(r1.ops) > 20 and int(r1.lines_ok) >= 3, "fuzz tried lines (%d, %d accepted)" % [int(r1.ops),
		int(r1.lines_ok)])
	t.check(int(r1.freight) > 0 and int(r1.max_v) >= 3, "fuzz delivered (freight %d, max vessels %d)" % [
		int(r1.freight), int(r1.max_v)])
	print("TRANSPORT fuzz ops=%d lines_ok=%d max_vessels=%d vessels=%d freight=%d" % [int(r1.ops), int(r1.lines_ok),
		int(r1.max_v), int(r1.vessels), int(r1.freight)])

# ---------------------------------------------------------------------------------------------------- dormancy

func test_dormant(t) -> void:
	var tr = _tr()
	t.check(not tr.has_state() and int(tr.next_due) == FAR, "fresh: no state, never due")
	var s := _mk(1)
	var steps := 0
	while s.tick < 5000:
		s.tick += 1
		if s.tick >= int(tr.next_due):
			steps += 1
			tr.step(s)
	t.check(steps == 0, "an empty Transport never steps")
	tr.add_port(s, 0, DT.P_DOCK, 1, A_BERTH, A_LAND)
	t.check(int(tr.next_due) == FAR, "a port alone is never due")
	var t2 = _tr()
	t2.from_dict(null, {})
	t.check(not t2.has_state() and int(t2.next_due) == FAR, "an empty save loads dormant")
	# The real Colony through Cargo (pay and to_stock round trip; no fakes).
	var sim = Sim.new()
	sim.new_game(4242)
	var c = sim.players[0].colony
	t.check(Cargo.col(sim, 0) == c and Cargo.col(sim, 7) == null, "Cargo.col reads sim.players")
	var r := -1
	for k in Defs.RES_COUNT:
		if int(c.stock[k]) - int(c.stock_reserved[k]) >= 3:
			r = k
			break
	if r < 0:
		t.check(true, "the start colony has no stock to round-trip (skipped)")
		return
	var have := int(c.stock[r])
	t.check(Cargo.pay(sim, 0, [[r, 3]], 1) and int(c.stock[r]) == have - 3, "pay 3 from the real colony")
	t.check(not Cargo.pay(sim, 0, [[r, 1 << 40]], 1) and int(c.stock[r]) == have - 3, "can't pay: nothing taken")
	var goods := Defs.zeros()
	goods[r] = 3
	var lost := Defs.zeros()
	Cargo.to_stock(sim, 0, goods, lost)
	t.check(int(c.stock[r]) + int(lost[r]) == have and int(goods[r]) == 0, "back to stock (or lost), nothing made")

# ---------------------------------------------------------------------------------------------------- stress

func test_stress_40_vessels(t) -> void:
	var s := _mk(1)
	var c := _col(s, 0)
	c.stock[Defs.Res.LOGS] = 100000
	var tr = _tr()
	var bid := 1000
	for i in 10:
		var y := 200 + 10 * i
		s.world.river(y, 100, 400)
		var a: int = tr.add_port(s, 0, DT.P_HARBOUR, bid + 1, Vector2i(100, y), Vector2i(100, y - 1), 0, true)
		var bx := 300 + 11 * i   # rows differ in length so the 40 ships do not move in lockstep
		var b: int = tr.add_port(s, 0, DT.P_HARBOUR, bid + 2, Vector2i(bx, y), Vector2i(bx, y - 1), 0, true)
		bid += 2
		var rc: int = tr.apply_line(s, 0, {"a": a, "b": b, "v": DT.V_SHIP, "res": [Defs.Res.LOGS], "dir": 2, "n": 4,
			"pts": [[100, y], [(100 + bx) / 2, y], [bx, y]]})
		t.check(rc == Lines.R_OK, "stress line %d (%d)" % [i, rc])
	t.check(tr.vessels.size() == 40 and tr.ports.size() == 20, "40 ships, 20 harbours")
	var base := _total(s, tr)
	var steps := 0
	var t0 := Time.get_ticks_usec()
	while s.tick < 30000:
		s.tick += 1
		if s.tick >= int(tr.next_due):
			steps += 1
			tr.step(s)
		tr.take_sim_events()
		tr.take_view_events()
	var us := float(Time.get_ticks_usec() - t0) / 30000.0
	print("TRANSPORT stress vessels=%d ports=%d ticks=30000 steps=%d us_per_tick=%.3f" % [tr.vessels.size(),
		tr.ports.size(), steps, us])
	t.check(_total(s, tr) == base, "stress conserves goods")
	t.check(tr.fseq > 40, "stress delivered (%d)" % int(tr.fseq))
	t.check(us < 1000.0, "loose bound: under 1 ms per tick (%.3f us)" % us)
