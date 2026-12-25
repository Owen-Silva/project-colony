extends RefCounted
## Lane ships-1224: seven findings of the second reviewer, one test (or two) each, written before any repair.
## b1 a bridge behind a ship; b2 ships whose line is gone; b4 a paused save and an outpost port's first cargo; b5 what
## the check of a whole fleet costs; b6 a trading ship and a sea way that closed; b7 numbers above 32 bits;
## c2 water that changes while the lines window follows a long way.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Transport = preload("res://sim/transport/transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const LegMemo = preload("res://sim/transport/leg_memo.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const Outposts = preload("res://sim/outposts.gd")
const AD = preload("res://sim/army/army_defs.gd")
const TradeWay = preload("res://ui/transport/trade_way.gd")
const LinesPanel = preload("res://ui/transport/lines_panel.gd")
const TR = preload("res://tests/test_transport.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const Sea = preload("res://tests/test_trade_sea.gd")
const B2 = preload("res://tests/test_boats_2.gd")
const RV = preload("res://tests/test_reach3_vessel.gd")
const R3 = preload("res://tests/test_reach3.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const D2 = preload("res://tests/test_army_wire_defences2.gd")
const RC = preload("res://tests/test_army_rider_commands.gd")
const R = Defs.Res

# ------------------------------------------------------------------------------------------ b1. a bridge already passed

## The boat left at 361 and is past x = 30 at tick 700. The check at sea finds the block first, or the boat at the dock.
func test_b1_bridge_behind_the_ship(t) -> void:
	for more in [false, true]:
		var who := "found at the dock" if more else "found at sea"
		var w := B2._bridge(30, 700, more)
		TR._run_to(w[0], w[1], 1201)
		var v := B2._sailing(w[1])
		if v.is_empty():
			t.check(false, "%s: a boat at sea" % who)
			continue
		t.check(int(w[1].lines_of(0)[0].state) == Lines.ST_BLOCKED, "%s: the line is blocked" % who)
		t.check(int(v.wait) == 0 and int(v.to) == int(w[3]), "%s: it sails on (wait %d, to %d)" % [who, int(v.wait), int(v.to)])
		TR._run_to(w[0], w[1], 2121)
		t.check(int(w[1].buffer_of(w[3])[R.LOGS]) == 120, "%s: 120 delivered (%d)" % [who, int(w[1].buffer_of(w[3])[R.LOGS])])

# ------------------------------------------------------------------------------------------ b2. ships without a line

## A barge taken off its line sails home, the far dock comes down, a bridge closes the way home at x = 40. `reload`: the
## game is saved and loaded after the bridge. Returns [total before, total after, ticks at or past the bridge, still there].
static func _homeward(t, reload: bool, bridge: bool) -> Array:
	var w := RV._two(t, 120)
	var s = w[0]
	var tr = w[1]
	TR._run_to(s, tr, 500)
	tr.buffer_add(s, w[2], R.LOGS, 120)
	TR._run_to(s, tr, 2200)
	var home := 0
	for id in RV._ids(tr, w[4]):
		if int(tr.vessel(id).st) == Vessel.ST_SAILING and int(tr.vessel(id).to) == int(w[2]):
			home = id
	t.check(home != 0 and RV._del(w) == Lines.R_OK, "one barge on its last way home")
	tr.remove_port(s, 502)
	t.check(tr.lines.is_empty() and not tr.vessel(home).is_empty(), "the far dock and the line are gone, the barge is not")
	if bridge:
		s.world.decks[Defs.tkey(40, 100)] = true
	if reload:
		tr = TR._reload(tr)
	var before := TR._total(s, tr)
	var past := 0
	while s.tick < 3700:
		TR._run_to(s, tr, s.tick + 1)
		var v: Dictionary = tr.vessel(home)
		if not v.is_empty() and Vessel.tile_of(v, s.tick).x <= 40:
			past += 1
	return [before, TR._total(s, tr), past, tr.vessels.size()]

func test_b2_far_port_gone(t) -> void:
	var free := _homeward(t, false, false)
	t.check(free[2] > 0 and free[3] == 0 and free[0] == free[1], "an open way: it comes home and goes (%s)" % [free])
	for reload in [false, true]:
		var got := _homeward(t, reload, true)
		t.check(got[2] == 0, "never at or past the bridge (%d ticks there, loaded %s)" % [got[2], reload])
		t.check(got[3] == 0, "no barge is left over (%d)" % got[3])
		t.check(got[0] == got[1], "no goods made or lost (%d, %d)" % [got[0], got[1]])

## The line is deleted with a loaded barge at sea, both docks stand: it turns back to the dock it left and unloads there.
func test_b2_line_deleted(t) -> void:
	for reload in [false, true]:
		var w := RV._two(t, 120)
		var s = w[0]
		var tr = w[1]
		TR._run_to(s, tr, 500)
		t.check(tr.apply_line_del(s, 0, {"line": w[4]}) == Lines.R_OK and tr.vessels.size() == 1, "one barge without a line")
		s.world.decks[Defs.tkey(100, 100)] = true
		if reload:
			tr = TR._reload(tr)
		var before := TR._total(s, tr)
		TR._run_to(s, tr, 601)
		var v: Dictionary = B2._sailing(tr)
		t.check(not v.is_empty() and int(v.wait) == Lines.R_BLOCKED and int(v.to) == int(w[2]),
			"it turns back (wait %d, to %d)" % [int(v.get("wait", -1)), int(v.get("to", -1))])
		TR._run_to(s, tr, 6000)
		t.check(int(tr.buffer_of(w[2])[R.LOGS]) == 120 and int(tr.buffer_of(w[3])[R.LOGS]) == 0,
			"its logs are back at the first dock (%d, %d)" % [int(tr.buffer_of(w[2])[R.LOGS]), int(tr.buffer_of(w[3])[R.LOGS])])
		t.check(tr.vessels.is_empty() and TR._total(s, tr) == before, "it is gone, no goods made or lost")

## The bridge lies behind the barge without a line: it sails on and unloads.
func test_b2_bridge_behind(t) -> void:
	var w := RV._two(t, 120)
	TR._run_to(w[0], w[1], 700)
	w[1].apply_line_del(w[0], 0, {"line": w[4]})
	w[0].world.decks[Defs.tkey(20, 100)] = true
	TR._run_to(w[0], w[1], 2200)
	t.check(int(w[1].buffer_of(w[3])[R.LOGS]) == 120 and w[1].vessels.is_empty(), "delivered, then gone")

## Cargo ships without a line and a bridge across half of their ways: the same with and without look_ahead, which has
## their answers ready before the recheck.
func test_b2_look_ahead_same(t) -> void:
	var got := []
	for ahead in [false, true]:
		var w = World.new(20261213, 2)
		var rows := B2._rows(w)
		t.check(rows.size() == 6, "six long rows of deep water (%d)" % rows.size())
		if rows.size() < 6:
			return
		var s = TR._mk(1)
		s.world = w
		var tr = _forty(t, s, rows)
		TR._run_to(s, tr, 2401)
		for lid in tr.lines.keys():
			tr.apply_line_del(s, 0, {"line": lid})
		var n := 0
		for v in tr.vessels_of(0):
			n += 1 if tr._adrift(v) else 0
		t.check(n >= 12, "ships at sea without a line (%d)" % n)
		for i in 3:
			w.tile(rows[i][2] - 60, rows[i][0])
			w.set_tile(rows[i][2] - 60, rows[i][0], Defs.Terrain.GRAVEL)
		if ahead:
			B2._run_ahead(s, tr, 2999)
			var known := 0
			for v in tr.vessels_of(0):
				known += 1 if tr._way_known(s, v) else 0
			t.check(known > 0 and known < n, "the open ways are known before the recheck (%d of %d)" % [known, n])
		TR._run_to(s, tr, 3001)
		var back := 0
		for v in tr.vessels_of(0):
			back += 1 if int(v.wait) == Lines.R_BLOCKED else 0
		t.check(back > 0 and back < n, "some turn back, the others sail on (%d of %d)" % [back, n])
		got.append(tr.canonical())
	t.check(got[0] == got[1], "the same with and without look_ahead")

# ------------------------------------------------------------------------------------------ b4. a paused save

## An outpost's port made between two ticks (Instant build does it while paused) and a line on it: saved and loaded there,
## the same game as the one that played on. `at`: the tick; 0 and 120 are feed ticks, 50 is not.
func _paused_port(t, at: int) -> void:
	var d := OP.claim_docks()
	if not OP._ok(t, d, false):
		return
	var s = d[0]
	var c = d[1]
	s.transport.water = Lines.LegWater.new()
	while s.tick < at:
		s.step()
	var pc := int(d[4])
	if at > 0:
		var p: Dictionary = s.transport.port(pc).duplicate(true)
		s.transport.remove_port(s, int(d[6]))
		pc = s.transport.add_port(s, 0, DT.P_DOCK, int(d[6]), p.berth, p.land, 0, false)
	Outposts.store_add(c, int(d[7]), R.IRON_ORE, 60)
	s.enqueue(Commands.line(s.tick, pc, int(d[3]), DT.V_BARGE, [R.IRON_ORE], 0, OP.route(s, pc, int(d[3]))))
	s.apply_due()
	t.check(s.transport.lines.size() == 1 and s.transport.outpost_of_port(pc) == int(d[7]), "tick %d: a line on the outpost's port (reason %d)" % [
		s.tick, int(s.transport.last_reason)])
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	l.transport.water = Lines.LegWater.new()
	t.check(l.state_hash() == s.state_hash(), "tick %d: the same game after the load" % at)
	t.check(l.transport.feed_at == s.transport.feed_at, "tick %d: the same feed tick (%d, loaded %d)" % [at, s.transport.feed_at, l.transport.feed_at])
	var apart := -1
	for i in 1500:
		s.step()
		l.step()
		if apart < 0 and l.transport.buffer_of(pc) != s.transport.buffer_of(pc):
			apart = i
	t.check(apart < 0, "tick %d: the port's goods stay the same (apart after %d ticks)" % [at, apart])
	t.check(l.state_hash() == s.state_hash(), "tick %d: the same game 1500 ticks on" % at)
	t.check(int(s.transport.buffer_of(pc)[R.IRON_ORE]) + OP._held(s, R.IRON_ORE) > 0, "tick %d: ore was loaded" % at)

func test_b4_paused_save_at_0(t) -> void:
	_paused_port(t, 0)

func test_b4_paused_save_at_120(t) -> void:
	_paused_port(t, 120)

func test_b4_paused_save_at_50(t) -> void:
	_paused_port(t, 50)

# ------------------------------------------------------------------------------------------ b5. the cost of a check

## Two ship lines along each of `rows`, four ships each (a harbour has four berths), the second 50 tiles shorter.
static func _forty(t, s, rows: Array):
	for r in Defs.RES_COUNT:
		s.players[0].colony.stock[r] = 100000
	var tr = Transport.new()
	tr.water = WaterRoute
	var bid := 700
	for row in rows:
		for off in [0, 50]:
			var pts: Array = []
			for x in range(row[1] + off, row[2] + 1, 100):
				pts.append([x, row[0]])
			var a := Vector2i(int(pts[0][0]), row[0])
			var b := Vector2i(int(pts.back()[0]), row[0])
			var pa: int = tr.add_port(s, 0, DT.P_HARBOUR, bid, a, a, 0, false)
			var pb: int = tr.add_port(s, 0, DT.P_HARBOUR, bid + 1, b, b, 0, false)
			bid += 2
			var rc: int = tr.apply_line(s, 0, {"a": pa, "b": pb, "v": DT.V_SHIP, "res": [], "dir": 0, "n": 4, "pts": pts})
			t.check(rc == Lines.R_OK, "a ship line of %d tiles (%d)" % [b.x - a.x, rc])
			tr.buffer_add(s, pa, R.LOGS, 800)
	return tr

static func _forget(tr) -> void:
	tr._way_ok = {}
	tr._open = {}
	if "_legs" in tr:
		tr._legs = LegMemo.new()

## Remembered legs answer as a fresh reading does: 400 tiles on and beside three ways (flat, steep, slanting), turned to
## land and back one after the other. Ways whose edge tiles lie on a chunk's edge are among them.
func test_b5_same_answers(t) -> void:
	var w = World.new(20261213, 2)
	var rows := B2._rows(w)
	t.check(not rows.is_empty(), "deep water")
	if rows.is_empty():
		return
	var y: int = (rows[0][0] / 32) * 32
	var x: int = (rows[0][1] / 32) * 32 + 320
	for yy in range(y - 12, y + 80):     # a clean square of water, whatever the seed has there
		for xx in range(x - 12, x + 140):
			if w.tile(xx, yy) != Defs.Terrain.WATER:
				w.set_tile(xx, yy, Defs.Terrain.WATER)
	var ways := [
		[Vector2i(x, y), Vector2i(x + 60, y), Vector2i(x + 120, y)],
		[Vector2i(x + 64, y + 2), Vector2i(x + 64, y + 40), Vector2i(x + 63, y + 70)],
		[Vector2i(x, y + 5), Vector2i(x + 50, y + 37), Vector2i(x + 117, y + 64)],
		[Vector2i(x + 120, y), Vector2i(x + 60, y), Vector2i(x, y)]]
	var tiles: Array = []
	for p in ways:
		tiles.append(WaterRoute.tiles_of(p))
	var memo = LegMemo.new()
	var sd := 7
	var wrong := 0
	var codes := {}
	var land: Array = []
	for i in 400:
		sd = (sd * 1103515245 + 12345) & 0x7fffffff
		var r := sd >> 8
		if land.size() > 3 or (r % 3 == 0 and not land.is_empty()):
			var back: Vector2i = land.pop_front()
			w.set_tile(back.x, back.y, Defs.Terrain.WATER)
		else:
			var on: PackedInt32Array = tiles[r % 4]
			var k: int = on[(r / 4) % on.size()]
			var at := Vector2i(k % Defs.WORLD_W + (r / 1024) % 5 - 2, k / Defs.WORLD_W + (r / 8192) % 5 - 2)
			var put: Array = [at]
			if r % 5 < 2:                # land on both sides of the way: too narrow for a ship
				var d := Vector2i(1, 0) if r % 4 == 1 else Vector2i(0, 1)
				var mid := Vector2i(k % Defs.WORLD_W, k / Defs.WORLD_W)
				put = [mid - d, mid + d]
			for g: Vector2i in put:
				w.set_tile(g.x, g.y, Defs.Terrain.GRAVEL)
				land.append(g)
		for p in ways:
			var want := Lines.check_route(w, WaterRoute, DT.V_SHIP, p)
			codes[want] = int(codes.get(want, 0)) + 1
			if Lines.check_legs(w, WaterRoute, DT.V_SHIP, p, memo) != want:
				wrong += 1
	while not land.is_empty():
		var back: Vector2i = land.pop_back()
		w.set_tile(back.x, back.y, Defs.Terrain.WATER)
	# land on both sides of the flat way and of the steep one, the far side in the next chunk, turned last
	for pair in [[0, Vector2i(x + 40, y + 1), Vector2i(x + 40, y - 1)], [1, Vector2i(x + 65, y + 20), Vector2i(x + 63, y + 20)]]:
		for at: Vector2i in [pair[1], pair[2]]:
			w.set_tile(at.x, at.y, Defs.Terrain.GRAVEL)
			var p: Array = ways[pair[0]]
			var want := Lines.check_route(w, WaterRoute, DT.V_SHIP, p)
			if Lines.check_legs(w, WaterRoute, DT.V_SHIP, p, memo) != want:
				wrong += 1
			t.check(want == (Lines.R_OK if at == pair[1] else Lines.R_NODRAFT), "one side open, both sides too narrow (%d)" % want)
	print("SHIPS1224 answers=%s wrong=%d" % [codes, wrong])
	t.check(codes.has(0) and codes.has(Lines.R_BLOCKED) and codes.has(Lines.R_NODRAFT), "open, blocked and too narrow all came up (%s)" % codes)
	t.check(wrong == 0, "the same answers (%d wrong)" % wrong)

## 48 ships on twelve long lines. Prints what the check costs in usec: the first number is the one the game pays (the
## later ones find their answers remembered).
func test_b5_cost(t) -> void:
	var w = World.new(20261213, 2)
	var rows := B2._rows(w)
	t.check(rows.size() == 6, "six long rows of deep water (%d)" % rows.size())
	if rows.is_empty():
		return
	var s = TR._mk(1)
	s.world = w
	var tr = _forty(t, s, rows)
	while s.tick < 5000:
		TR._run_to(s, tr, s.tick + 100)
		for lid in tr.lines:
			tr.buffer_add(s, int(tr.lines[lid].a), R.LOGS, 400)
	var sea := 0
	for v in tr.vessels_of(0):
		sea += 1 if int(v.st) == Vessel.ST_SAILING else 0
	print("SHIPS1224 lines=%d ships=%d at_sea=%d" % [tr.lines.size(), tr.vessels.size(), sea])
	t.check(sea >= 30, "a fleet at sea (%d)" % sea)
	print("SHIPS1224 nothing-changed usec=%s" % [B2._cost(tr, s)])
	_forget(tr)
	var full: int = B2._cost(tr, s)[0]
	print("SHIPS1224 every-route-followed usec=%d" % full)
	var far := B2._pond(w, rows[0])
	TR._run_to(s, tr, 5401)
	w.set_tile(far.x, far.y, Defs.Terrain.GRAVEL)
	var worst := B2._run_ahead(s, tr, 5999)
	s.tick = 6000
	print("SHIPS1224 early-change look_ahead_worst=%d usec=%s" % [worst, B2._cost(tr, s)])
	s.tick = 5401
	tr.chk_at = 6000
	worst = B2._run_ahead(s, tr, 5999)
	w.set_tile(far.x, far.y, Defs.Terrain.WATER)
	s.tick = 6000
	var got := B2._cost(tr, s)
	print("SHIPS1224 last-tick-change look_ahead_worst=%d usec=%s" % [worst, got])
	t.check(int(got[0]) * 4 < full, "one tile changed on the last tick does not follow every route again (%d of %d usec)" % [got[0], full])
	# a block behind every ship: each one's own way is asked for
	s.tick = 5999
	for row in rows:
		w.tile(row[1] + 60, row[0])
		w.set_tile(row[1] + 60, row[0], Defs.Terrain.GRAVEL)
	s.tick = 6000
	got = B2._cost(tr, s)
	print("SHIPS1224 bridge-last-tick usec=%s" % [got])
	t.check(int(got[0]) * 2 < full, "six bridges on the last tick, over every line, neither (%d of %d usec)" % [got[0], full])
	TR._run_to(s, tr, 6001)
	w.set_tile(far.x, far.y, Defs.Terrain.GRAVEL)
	worst = B2._run_ahead(s, tr, 6599)
	s.tick = 6600
	print("SHIPS1224 blocked-early-change look_ahead_worst=%d usec=%s" % [worst, B2._cost(tr, s)])
	s.tick = 6600
	w.set_tile(far.x, far.y, Defs.Terrain.WATER)
	print("SHIPS1224 blocked-last-tick-change usec=%s" % [B2._cost(tr, s)])

# ------------------------------------------------------------------------------------------ b6. a trading ship

class WaterShut extends RefCounted:
	func validate(_world, _pts: Array, _deep_ok: bool, _max_len: int) -> int:
		return Lines.R_BLOCKED
	func length_of(pts: Array) -> int:
		return Vessel.route_len(pts)

## [sim, civ, its food and goods before] with a trading ship's goods on their way to their shore.
static func _to_the_shore(t) -> Array:
	var s = Sea._game()
	var tr = s.trade
	var cid := Sea._near(s)
	tr.meet(s, cid, "explored")
	Sea._prime(s, cid)
	Sea._route(s, cid, Sea._port(s), true)
	tr.far_ticks = 1
	var c = s.civs.life.civ[cid]
	var before := [int(c.food), int(c.goods)]
	var p: Dictionary = tr.plan(s, cid, s.tick)
	t.check(bool(p.ok) and int(p.get("mode", 0)) == DT.M_SHIP, "a trip by ship (%s)" % [p.get("why", "")])
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	return [s, cid, before]

func test_b6_closed_way(t) -> void:
	var a := _to_the_shore(t)
	t.check(Sea._until_leg(a[0], "sail", 400), "an open way: it sets sail")
	var b := _to_the_shore(t)
	var s = b[0]
	var tr = s.trade
	s.transport.water = WaterShut.new()
	var cv: Dictionary = tr.caravans[0]
	var cargo := Sea._sum(cv.load)
	var legs := {}
	for i in 400:
		if tr.caravans.is_empty() or not tr.caravans.has(cv):
			break
		legs[String(cv.leg)] = true
		s.tick = maxi(s.tick, tr.next_due)
		tr.step(s)
	t.check(cargo > 0 and not legs.has("sail"), "a closed way: it does not set sail (%s)" % [legs.keys()])
	t.check(legs.has("home") and not legs.has("in"), "it walks home")
	t.check(bool(cv.get("gone", false)), "and gets there")
	var c = s.civs.life.civ[b[1]]
	t.check([int(c.food), int(c.goods)] == b[2], "their goods are back (%s, before %s)" % [[int(c.food), int(c.goods)], b[2]])
	var told := false
	for n in tr.news:
		told = told or String(n.text).find("sea way") >= 0
	t.check(told, "the news say why")

## One whole trip whose way closes when leg `shut` begins ("" = never): [legs seen, all goods and money at the end, the
## tick they were home, what they took back, the news about it, was it said].
static func _trip(t, shut: String) -> Array:
	var a := _to_the_shore(t)
	var s = a[0]
	var tr = s.trade
	var cv: Dictionary = tr.caravans[0]
	var legs := {}
	var back := 0
	for i in 400:
		if bool(cv.get("gone", false)) or not tr.caravans.has(cv):
			break
		var leg := String(cv.leg)
		legs[leg] = true
		if leg == shut:
			s.transport.water = WaterShut.new()
		if leg == "back":
			back = Sea._sum(cv.back)
		s.tick = maxi(s.tick, tr.next_due)
		tr.step(s)
	var c = s.civs.life.civ[a[1]]
	var told := 0
	for n in tr.news:
		told += int(String(n.text).find("The sea way is closed") >= 0)
	t.check(bool(cv.get("gone", false)), "closed at '%s': the trip ends (%s)" % [shut, legs.keys()])
	return [legs, [int(c.food), int(c.goods), int(c.wealth), str(s.colony.stock)], int(s.tick), back, told,
		Sea._events_have(s, "The sea way is closed")]

## v034-join: the way closes while the ship lies at YOUR harbour: it must not sail home over the bridge.
func test_b6_closed_at_your_harbour(t) -> void:
	var open := _trip(t, "")
	t.check(open[0].has("sailb") and open[4] == 0 and not open[5], "an open way: it sails home, no news (%s)" % [open[0].keys()])
	t.check(open[3] > 0, "with your goods aboard (%d)" % open[3])
	for leg: String in ["in", "trade", "back"]:
		var r := _trip(t, leg)
		t.check(not r[0].has("sailb") and r[0].has("home"), "closed at '%s': it does not sail back (%s)" % [leg, r[0].keys()])
		t.check(r[1] == open[1], "closed at '%s': nothing lost or doubled (%s, open way %s)" % [leg, r[1], open[1]])
		t.check(r[2] == open[2], "closed at '%s': home no sooner than by sea (%d, %d)" % [leg, r[2], open[2]])
		t.check(r[4] == 1 and r[5], "closed at '%s': you are told once (%d, said %s)" % [leg, r[4], r[5]])

# ------------------------------------------------------------------------------------------ b7. numbers above 32 bits

func test_b7_ids_above_32_bits(t) -> void:
	var s = D2._solo(RC.SEED)
	var at: Vector2i = D2._free_block(s, s.colony, 4, 1)
	t.check(at.x >= 0, "a free place")
	D2._apply_now(s, [Commands.wall(0, at.x, at.y, at.x, at.y, "tower")])
	var a = s.army
	var fac: int = AD.player_faction(0)
	var man: int = RC._put(a, "archer", fac, at.x + 2, at.y, a.squads.create(fac))
	for big in [man + (1 << 32), man - (1 << 32), man + (1 << 40)]:
		D2._apply_now(s, [Commands.garrison(0, at.x, at.y, [big])])
		t.check(s.defences.garrison_tower(man) < 0, "%d is no soldier: nobody climbs up" % big)
		if s.defences.garrison_tower(man) >= 0:
			D2._apply_now(s, [Commands.ungarrison(0, [man])])
	D2._apply_now(s, [Commands.garrison(0, at.x, at.y, [man])])
	t.check(s.defences.garrison_tower(man) >= 0, "the right number climbs up ('%s')" % D2._last_event(s))
	D2._apply_now(s, [Commands.ungarrison(0, [man + (1 << 32)])])
	t.check(s.defences.garrison_tower(man) >= 0, "a number above 32 bits brings nobody down")
	for cmd in [Commands.garrison(0, at.x, at.y, [man + (1 << 32)]), Commands.ungarrison(0, [man + (1 << 32)]),
			Commands.retrain(0, [man + (1 << 32)], "archer")]:
		t.check(CmdCheck.refusal(cmd) != "", "%s: refused" % cmd.type)
		cmd.ids = [man]
		t.check(CmdCheck.refusal(cmd) == "", "%s: the right number is not" % cmd.type)
		cmd.ids = [(1 << 31) - 1]
		t.check(CmdCheck.refusal(cmd) == "", "%s: nor the last one of 32 bits" % cmd.type)

# ------------------------------------------------------------------------------------------ c2. the lines window

## The window with a long way planned and its check just begun: [sim, panel, the way]; [] = no way.
static func _long_way(t) -> Array:
	var s = Sim.new()
	s.new_game(4242, -1, -1, Sim.GEN_GAME)
	var tr = s.trade
	s.transport = Transport.new()
	s.transport.water = WaterRoute
	var a: int = s.transport.add_port(s, tr.pid, DT.P_HARBOUR, Sea.BID, R3._berth(s.world, s.colony.home), s.colony.home)
	var tw := TradeWay.new()
	var far := []
	var n := 0
	for id in s.civs.civ_ids():
		if n >= 6 or not s.civs.life.civ[id].alive:
			continue
		n += 1
		tr.meet(s, id, "explored")
		var w: Dictionary = tw.way(s, tr, id, DT.M_SHIP, a)
		while int(w.st) == TradeWay.FINDING:
			tw.step()
			w = tw.way(s, tr, id, DT.M_SHIP, a)
		if int(w.st) == TradeWay.OK and (far.is_empty() or WaterRoute.length_of(s.world, w.rec.pts) > WaterRoute.length_of(s.world, far)):
			far = w.rec.pts
	t.check(not far.is_empty(), "a way over the sea")
	if far.is_empty():
		return []
	s.transport.add_port(s, tr.pid, DT.P_HARBOUR, R3.BID2, far[0], far[0])
	for e in DT.vdef(DT.V_SHIP).cost:
		s.colony.stock[int(e[0])] = int(e[1]) + int(s.colony.stock_reserved[int(e[0])])
	var p = LinesPanel.new()
	t.root.add_child(p)
	p.open(s, a)
	p.v_pick.select(p.vkinds.find(DT.V_SHIP))
	p._vessel_changed()
	for i in 20000:
		if p._plan != null and p._plan.done and p._check != null and p._check_of == p._plan:
			break
		p._process(0.0)
	return [s, p, (p._plan.result as Array).duplicate()]

func scene_test_c2_land_behind_the_check(t) -> void:
	var g := _long_way(t)
	if g.is_empty():
		return
	var s = g[0]
	var p = g[1]
	var over: bool = p._check.step(0)       # one piece of it
	t.check(not over and p._check._i > 0 and p.code == -1, "the check is part way")
	var v := Defs.key_tile(WaterRoute.tiles_of(g[2])[6])
	s.world.set_tile(v.x, v.y, Defs.Terrain.GRASS)
	for i in 20000:
		if p.code != -1:
			break
		p._process(0.0)
	var sim_says: int = Lines.check_route(s.world, WaterRoute, DT.V_SHIP, g[2])
	t.check(sim_says == Lines.R_BLOCKED, "the game refuses this way (%d)" % sim_says)
	t.check(p.code == sim_says, "the window says the same (%d)" % p.code)
	t.check(p.send_btn.disabled, "the button is shut")
	p.free()

## Water that changes in every frame (a long bridge being built somewhere): the window still gets its answer.
func scene_test_c2_water_never_still(t) -> void:
	var g := _long_way(t)
	if g.is_empty():
		return
	var s = g[0]
	var p = g[1]
	var tiles := WaterRoute.tiles_of(g[2])
	var v := Defs.key_tile(tiles[tiles.size() / 2])
	var off := Vector2i(-1, -1)
	for dy in range(3, 60):
		if s.world.tile(v.x, v.y + dy) == Defs.Terrain.WATER and not tiles.has(Defs.tkey(v.x, v.y + dy)):
			off = Vector2i(v.x, v.y + dy)
			break
	t.check(off.x >= 0, "water off the way")
	var frames := 0
	while p.code == -1 and frames < 5000:
		s.world.set_tile(off.x, off.y, Defs.Terrain.GRAVEL if frames % 2 == 0 else Defs.Terrain.WATER)
		p._process(0.0)
		frames += 1
	print("SHIPS1224 water never still: %d frames, code %d" % [frames, p.code])
	t.check(p.code == Lines.R_OK and frames < 5000, "an answer all the same (%d after %d frames)" % [p.code, frames])
	p.free()
