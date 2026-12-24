extends RefCounted
## Lane boats-2: six faults of boats, planes and trading ships, and one measurement.
##  1. ids go on after the last harbour is gone, also in a loaded game (else two machines give the same harbour two ids)
##  2. a line deleted / a dock taken down while the game is paused: the hero is on land in the save too
##  3. a blocked line turns its boats back, also when a boat at the dock found the block first
##  4. traders of a fallen civ swap nothing (by land, by ship, by plane)
##  5. a two-way boat does not sail for goods that belong to families
##  6. Trade screen: a harbour picked while the first request is out, screen closed: the pick is still sent
##  7. a ship line's check is remembered, but only for the water it was made on; look_ahead changes no result
##  measure: the ticks of Transport._recheck with six long ship lines at sea in a real world (prints B2COST)
## The B2HASH lines are compared between Linux and Windows.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Cargo = preload("res://sim/transport/cargo.gd")
const Transport = preload("res://sim/transport/transport.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const Trade = preload("res://sim/trade.gd")
const World = preload("res://sim/world.gd")
const TR = preload("res://tests/test_transport.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const Sea = preload("res://tests/test_trade_sea.gd")
const R3 = preload("res://tests/test_reach3.gd")
const Pub = preload("res://tests/test_trade_public_share.gd")
const R = Defs.Res

## What a save file and a joiner's world do: through JSON text into a fresh Sim.
static func _load(s):
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	if s.transport != null and l.transport != null and s.transport.water is Lines.LegWater:
		l.transport.water = Lines.LegWater.new()
	return l

static func _hash(name: String, s) -> void:
	print("B2HASH %s tick=%d %s" % [name, int(s.tick), str(s.state_hash())])

# ------------------------------------------------------------------------------------------------ 1. ids

static func _dock_again(s) -> int:
	var c = s.players[0].colony
	var id: int = c.place("dock", c.home.x + 10, c.home.y - 1)
	if id > 0:
		c.debug_complete(id)
	return id

func test_ids_go_on_after_the_last_harbour(t) -> void:
	var d := TH.two_docks()
	var s = d[0]
	t.check(d[3] > 0 and d[4] > 0, "two docks stand")
	s.enqueue(Commands.deconstruct(s.tick, d[5]))
	s.enqueue(Commands.deconstruct(s.tick, d[6]))
	for i in 1200:
		s.step()
		if s.transport.ports.is_empty():
			break
	t.check(s.transport.ports.is_empty() and s.transport.freight.is_empty(), "both docks are gone, nothing was ever shipped")
	var l = _load(s)
	t.check(l.state_hash() == s.state_hash(), "the loaded game is the same world")
	for w in [s, l]:
		t.check(_dock_again(w) > 0, "a dock is built again")
		TH.run(w, 3)
	var ids: Array = s.transport.ports.keys() if s.transport != null else []
	var idl: Array = l.transport.ports.keys() if l.transport != null else []
	t.check(ids.size() == 1 and ids == idl, "same port id on both machines (%s / %s)" % [ids, idl])
	t.check(l.state_hash() == s.state_hash(), "same hash after the dock is built")
	TH.run(s, 50)
	TH.run(l, 50)
	t.check(l.state_hash() == s.state_hash(), "same hash 50 ticks on")
	_hash("ids", s)

func test_old_trade_route_gets_no_new_harbour(t) -> void:
	var s = Sea._game()
	var cid := Sea._near(s)
	s.trade.meet(s, cid, "explored")
	var old := Sea._port(s)
	Sea._route(s, cid, old, true)
	t.check(s.trade.routes.has(cid) and int(s.trade.routes[cid].port) == old, "a sea route to the harbour")
	s.transport.remove_port(s, Sea.BID)
	var l = _load(s)
	t.check(l.state_hash() == s.state_hash(), "the loaded game is the same world")
	var a := Sea._port(s)
	var b := Sea._port(l)
	t.check(a != old, "playing on: a new harbour has a new id (%d, was %d)" % [a, old])
	t.check(b == a, "after a load too (%d / %d)" % [b, a])
	if l.trade.routes.has(cid):
		t.check(int(l.trade.routes[cid].port) != b, "the old route does not take the new harbour over")

func test_no_port_ever_saves_nothing(t) -> void:
	var tr = Transport.new()
	t.check(not tr.has_state(), "a fresh registry has no state")
	var s = Sea._game()
	s.transport = null
	var h0 = s.state_hash()
	var j0 := JSON.stringify(s.to_dict())
	s.transport = Transport.new()
	t.check(s.state_hash() == h0 and JSON.stringify(s.to_dict()) == j0, "a world that never had a port: save and hash byte-equal")
	t.check(not s.to_dict().has("transport"), "no transport in the save")

# ------------------------------------------------------------------------------------------------ 2. paused orders

## The hero aboard a docked barge, the game paused: `what` is ordered, then saved and loaded. Live and loaded agree.
func _paused_order(t, what: String) -> void:
	var d := TH.hero_setup()
	var s = d[0]
	if d[3] == 0 or d[4] == 0 or s.transport == null or s.transport.lines.is_empty():
		t.check(false, "%s: docks and line built" % what)
		return
	s.enqueue(Commands.set_paused(s.tick, true))
	s.apply_due()
	s.enqueue(Commands.board(s.tick, d[3], d[4]))
	s.apply_due()
	t.check(s.paused and s.hero_riding(0), "%s: paused, the hero is aboard" % what)
	if what == "line":
		s.enqueue(Commands.line_del(s.tick, int(s.transport.lines.keys()[0])))
	elif what == "dock":
		s.enqueue(Commands.deconstruct(s.tick, d[5]))
	s.apply_due()
	if what == "board":
		t.check(s.hero_riding(0), "board: still aboard")
	else:
		t.check(s.transport.lines.is_empty(), "%s: the line is gone" % what)
		t.check(not s.hero_riding(0), "%s: nobody is aboard" % what)
		var ht: Vector2i = s.hero_tile()
		t.check(s.world.passable(ht.x, ht.y), "%s: the hero stands on land (%s)" % [what, ht])
	t.check(s.transport._sim_ev.is_empty(), "%s: nothing is left to do that the save does not hold (%s)" % [what, s.transport._sim_ev])
	var l = _load(s)
	t.check(l.state_hash() == s.state_hash(), "%s: loaded = live" % what)
	for w in [s, l]:
		w.enqueue(Commands.set_paused(w.tick, false))
		w.apply_due()
		w.step()
	t.check(l.state_hash() == s.state_hash(), "%s: loaded = live after the first tick" % what)
	if what != "board":
		var x0: int = l.hero_x
		for w in [s, l]:
			w.enqueue(Commands.move(w.tick, -1, 0))
			TH.run(w, 30)
		t.check(l.hero_x != x0, "%s: the hero can walk in the loaded game" % what)
	else:
		TH.run(s, 30)
		TH.run(l, 30)
	t.check(l.hero_x == s.hero_x and l.hero_y == s.hero_y, "%s: same place on both" % what)
	t.check(l.state_hash() == s.state_hash(), "%s: loaded = live 30 ticks on" % what)
	_hash("paused_" + what, s)

func test_line_deleted_while_paused(t) -> void:
	_paused_order(t, "line")

func test_dock_down_while_paused(t) -> void:
	_paused_order(t, "dock")

func test_board_while_paused(t) -> void:
	_paused_order(t, "board")

# ------------------------------------------------------------------------------------------------ 3. blocked lines

## Two barges, 140 logs: one sails at tick 361 with 120, one waits at dock A with 20. A bridge stands at x = `at` from
## tick `when`. `more`: the docked one is filled up, wants to sail and finds the block before the recheck does.
static func _bridge(at: int, when: int, more: bool) -> Array:
	var w: Array = TR._river()
	var s = w[0]
	var tr = w[1]
	tr.apply_line(s, 0, TR._barge_cmd(w[2], w[3], 0, [], 2))
	tr.buffer_add(s, w[2], R.LOGS, 140)
	TR._run_to(s, tr, when)
	s.world.decks[Defs.tkey(at, 100)] = true
	if more:
		tr.buffer_add(s, w[2], R.LOGS, 100)
	return w

static func _sailing(tr) -> Dictionary:
	for v in tr.vessels_of(0):
		if int(v.st) == Vessel.ST_SAILING:
			return v
	return {}

func test_docked_boat_does_not_hide_a_block(t) -> void:
	var a := _bridge(100, 601, false)
	var b := _bridge(100, 601, true)
	TR._run_to(b[0], b[1], 1100)
	var l: Dictionary = b[1].lines_of(0)[0]
	t.check(int(l.state) == Lines.ST_BLOCKED, "the boat at the dock has found the block")
	for w in [a, b]:
		TR._run_to(w[0], w[1], 1200)
	var va := _sailing(a[1])
	var vb := _sailing(b[1])
	if va.is_empty() or vb.is_empty():
		t.check(false, "one boat is at sea in both games")
		return
	t.check(int(va.wait) == Lines.R_BLOCKED and int(va.to) == int(a[2]), "alone: it turns back at the recheck")
	t.check(int(vb.wait) == Lines.R_BLOCKED and int(vb.to) == int(b[2]), "with a boat at the dock: it turns back too (wait %d, to %d)" % [int(vb.wait), int(vb.to)])
	t.check(int(va.t1) == int(vb.t1) and va.pts == vb.pts, "the same way and the same time")
	var total := TR._total(b[0], b[1])
	var pts: Array = vb.pts.duplicate()
	TR._run_to(b[0], b[1], 1800)
	t.check(vb.pts == pts, "it turns once only")
	TR._run_to(b[0], b[1], 6000)
	t.check(int(b[1].buffer_of(b[3])[R.LOGS]) == 0, "nothing got past the bridge")
	t.check(TR._total(b[0], b[1]) == total, "no goods made or lost")

func test_boat_past_the_block_sails_on(t) -> void:
	var b := _bridge(30, 700, true)
	TR._run_to(b[0], b[1], 1200)
	var l: Dictionary = b[1].lines_of(0)[0]
	var v := _sailing(b[1])
	t.check(int(l.state) == Lines.ST_BLOCKED and not v.is_empty(), "blocked behind a boat at sea")
	if v.is_empty():
		return
	t.check(int(v.wait) == 0 and int(v.to) == int(b[3]) and int(v.t1) == 1761, "the bridge lies behind it: it sails on")
	TR._run_to(b[0], b[1], 1761)
	t.check(int(v.at) == int(b[3]) and int(v.st) != Vessel.ST_SAILING, "and arrives")

## A slanting leg through a channel only as wide as the planned way: each tile ahead counts, no other tile does.
func test_way_left_is_the_planned_way(t) -> void:
	var s = TR._mk(1)
	var a := Vector2i(1000, 100)
	var b := Vector2i(1023, 109)
	var way := WaterRoute._raster(a.x, a.y, b.x, b.y)
	for k in way:
		s.world.water[Vector2i(k % Defs.WORLD_W, k / Defs.WORLD_W)] = true
	var tr = Transport.new()
	tr.water = Lines.LegWater.new()
	var l := {"v": DT.V_BARGE}
	var v := {"id": 1, "st": Vessel.ST_SAILING, "pts": [a, b], "tpt": 5, "t0": 0}
	var end := Vessel.leg_ticks(v)
	var bad := 0
	for now in end + 1:
		bad += 0 if tr._way_clear(s, v, l, now) else 1
	t.check(end > 100 and bad == 0, "open water ahead is never a block (%d of %d ticks wrong)" % [bad, end])
	var j := way.size() / 2
	s.world.decks[way[j]] = true
	for now in end + 1:
		var at := Vessel.tile_of(v, now)
		var ahead: bool = at.x - a.x + at.y - a.y <= j
		bad += 0 if tr._way_clear(s, v, l, now) != ahead else 1
	t.check(bad == 0, "a bridge counts until the boat is past it (%d wrong)" % bad)

## In a real world an open way is remembered until a tile turns to or from water.
func test_way_left_sees_a_new_bridge(t) -> void:
	var s = TR._mk(1)
	var w = World.new(20261213, 2)
	s.world = w
	var rows := _rows(w)
	if rows.is_empty():
		t.check(false, "a row of deep water")
		return
	var y: int = rows[0][0]
	var x: int = rows[0][1]
	var tr = Transport.new()
	tr.water = WaterRoute
	var l := {"v": DT.V_SHIP}
	var v := {"id": 1, "st": Vessel.ST_SAILING, "pts": [Vector2i(x, y), Vector2i(x + 200, y), Vector2i(x + 400, y)], "tpt": 5, "t0": 0}
	t.check(tr._way_clear(s, v, l, 50), "open")
	t.check(tr._way_clear(s, v, l, 100), "still open")
	w.set_tile(x + 300, y, Defs.Terrain.GRAVEL)
	t.check(not tr._way_clear(s, v, l, 150), "a bridge further on is seen")
	w.set_tile(x + 300, y, Defs.Terrain.WATER)
	t.check(tr._way_clear(s, v, l, 200), "gone again")
	w.set_tile(x + 100, y, Defs.Terrain.GRAVEL)
	t.check(not tr._way_clear(s, v, l, 250), "a bridge on this leg is seen")
	t.check(tr._way_clear(s, v, l, 550), "and is no block once it lies behind")

# ------------------------------------------------------------------------------------------------ 4. fallen civs

## A trader of the nearest civ just before the swap, by `mode`: [s, cid, caravan] or [].
func _at_the_gate(t, mode: int) -> Array:
	var s = Sea._game()
	var tr = s.trade
	var cid := Sea._near(s)
	tr.meet(s, cid, "explored")
	Sea._prime(s, cid)
	if mode == DT.M_SHIP:
		Sea._route(s, cid, Sea._port(s), true)
	elif mode == DT.M_PLANE:
		Sea._route(s, cid, Sea._port(s, DT.P_AIRPORT), true, DT.M_PLANE)
		# a plane carries light goods only (as test_reach3 test_trip_words): light things to sell, bread to buy
		s.civs.life.civ[cid].tech = maxi(3, int(s.civs.life.civ[cid].tech))
		s.colony.sandbox = true
		for r in Defs.RES_COUNT:
			var food: bool = s.colony.is_food(r)
			var light: bool = DT.is_light(r) and not food
			s.enqueue(Trade.cmd_policy(r, 3000 if food else 0, light, food))
			s.colony.stock[r] = 300 if light else 0
		s.apply_due()
	if mode != DT.M_FOOT and not tr.routes.has(cid):
		t.check(false, "mode %d: the route is taken (%d)" % [mode, tr.last_reason])
		return []
	tr.far_ticks = 1
	var p: Dictionary = tr.plan(s, cid, s.tick)
	if not bool(p.ok):
		t.check(false, "mode %d: a deal is planned (%s)" % [mode, p])
		return []
	tr._dispatch(s, cid, p, s.tick)
	tr._update_due()
	t.check(Sea._until_leg(s, "in"), "mode %d: it walks to your store" % mode)
	if tr.caravans.is_empty():
		return []
	return [s, cid, tr.caravans[0]]

func test_fallen_civ_swaps_nothing(t) -> void:
	for mode in [DT.M_FOOT, DT.M_SHIP, DT.M_PLANE]:
		for falls in [false, true]:
			var g := _at_the_gate(t, mode)
			if g.is_empty():
				continue
			var s = g[0]
			var cv: Dictionary = g[2]
			var load0: Dictionary = cv.load.duplicate()
			var stock0: Array = s.colony.stock.duplicate()
			if falls:
				s.civs.life.civ[g[1]].alive = false
			t.check(Sea._until_leg(s, "trade"), "mode %d: at your store" % mode)
			if falls:
				t.check(cv.load == load0 and cv.back.is_empty(), "mode %d, fallen: it leaves with what it brought (%s / %s, back %s)" % [mode, cv.load, load0, cv.back])
				t.check(s.colony.stock == stock0, "mode %d, fallen: your stores are unchanged" % mode)
				Sea._run_trade(s, s.tick + 400000)
				t.check(s.trade.caravans.is_empty(), "mode %d, fallen: it goes home and is gone" % mode)
				_hash("fallen_%d" % mode, s)
			else:
				t.check(cv.load != load0 or not cv.back.is_empty(), "mode %d, alive: goods are swapped" % mode)

# ------------------------------------------------------------------------------------------------ 5. families' goods

## A citizens world with two docks and a two-way barge line for iron ore; 500 ore lie in the stores, `pub` of them public.
static func _ore_line(pub: int) -> Array:
	Sim.citizens_new_worlds = true
	var d := TH.two_docks()
	Sim.citizens_new_worlds = false
	var s = d[0]
	var c = d[1]
	if c.cit == null or d[3] == 0 or d[4] == 0:
		return []
	c.cit.pub[R.PLANKS] = int(c.cit.pub[R.PLANKS]) + 200
	c.cit.pub[R.PARTS] = int(c.cit.pub[R.PARTS]) + 20
	Pub._hold(s, R.IRON_ORE, pub, int(c.cit.household_ids()[0]), 500 - pub)
	s.transport.water = Lines.LegWater.new()
	s.enqueue(Commands.line(s.tick, d[3], d[4], DT.V_BARGE, [R.IRON_ORE], 2, TH.leg(s, d[3], d[4])))
	s.apply_due()
	return d

func test_no_trip_for_families_goods(t) -> void:
	for pub in [0, 300]:
		var d := _ore_line(pub)
		if d.is_empty() or d[0].transport.lines.is_empty():
			t.check(false, "docks, citizens and a line (public %d)" % pub)
			continue
		var s = d[0]
		var c = d[1]
		var l: Dictionary = s.transport.lines.values()[0]
		var port: Dictionary = s.transport.port(d[3])
		t.check(int(port.side) == 1, "a dock at home loads from the stores")
		t.check(Cargo.stock_free(c, R.IRON_ORE) == 500, "500 ore in the stores")
		t.check(Cargo.avail(s, port, l) == (pub > 0), "public %d: something to load = %s" % [pub, pub > 0])
		var trips := 0
		var was := false
		for i in 400:
			s.step()
			for v in s.transport.vessels_of(0):
				var empty_run: bool = int(v.st) == Vessel.ST_SAILING and Vessel.hold_units(v) == 0
				if empty_run and not was:
					trips += 1
				was = empty_run
		if pub == 0:
			t.check(trips == 0, "no empty trip in 400 ticks (%d)" % trips)
			t.check(int(c.stock[R.IRON_ORE]) == 500, "the families keep their ore (%d)" % int(c.stock[R.IRON_ORE]))
		else:
			t.check(int(c.cit.public_stock(R.IRON_ORE)) < 300, "public ore is loaded")

# ------------------------------------------------------------------------------------------------ 6. Trade screen

func scene_test_pick_while_asking_then_closed(t) -> void:
	var g := R3._open(t, 2)
	R3._frames(g, 6)
	var s = g.s
	var o: OptionButton = R3._part(g).ports[DT.M_SHIP]
	if o.item_count < 2:
		t.check(false, "two harbours in the list")
		R3._close(t, g)
		return
	var other := o.get_item_id(1)
	R3._press(t, g, DT.M_SHIP)
	t.check(g.sent.size() == 1, "the first request is out")
	o.select(1)
	o.item_selected.emit(1)
	g.scr.close()
	s.apply_due()
	for i in 12:
		g.scr._process(0.016)
	t.check(g.sent.size() == 2, "closed: the second harbour is still asked for (%d sent)" % g.sent.size())
	s.apply_due()
	t.check(g.tr.routes.has(g.cid) and int(g.tr.routes[g.cid].port) == other, "and the traders use it")
	R3._close(t, g)

# ------------------------------------------------------------------------------------------------ the measurement

## Six straight deep-water rows of 1500+ tiles in a real world: [[y, x0, x1], ...].
static func _rows(w) -> Array:
	var out: Array = []
	for y in range(200, Defs.WORLD_H - 200, 40):
		var x0 := -1
		for x in range(0, Defs.WORLD_W - 50, 50):
			var ok := WaterRoute.validate(w, [Vector2i(x, y), Vector2i(x + 50, y)], true, 3000) == 0
			if ok and x0 < 0:
				x0 = x
			if x0 >= 0 and ok and x + 50 - x0 >= 1500:
				out.append([y, x0, x + 50])
				break
			if not ok:
				x0 = -1
		if out.size() == 6:
			break
	return out

## A water tile near row `r` that no line crosses.
static func _pond(w, r: Array) -> Vector2i:
	for dy in range(1, 40):
		if w.tile(r[1] + 900, r[0] + dy) == Defs.Terrain.WATER:
			return Vector2i(r[1] + 900, r[0] + dy)
	return Vector2i(-1, -1)

static func _cost(tr, s) -> Array:
	var all: Array = []
	for i in 7:
		var u := Time.get_ticks_usec()
		tr._recheck(s, s.tick)
		all.append(Time.get_ticks_usec() - u)
	return all

## Ship lines along `rows` in s.world, `n` ships each, goods for all of them.
static func _fleet(t, s, rows: Array, n: int):
	for r in Defs.RES_COUNT:
		s.players[0].colony.stock[r] = 100000
	var tr = Transport.new()
	tr.water = WaterRoute   # the script itself, as Transport loads it: validate is static
	var bid := 700
	for row in rows:
		var pts: Array = []
		for x in range(row[1], row[2] + 1, 100):
			pts.append([x, row[0]])
		var a := Vector2i(row[1], row[0])
		var b := Vector2i(int(pts.back()[0]), row[0])
		var pa: int = tr.add_port(s, 0, DT.P_HARBOUR, bid, a, a, 0, false)
		var pb: int = tr.add_port(s, 0, DT.P_HARBOUR, bid + 1, b, b, 0, false)
		bid += 2
		var rc: int = tr.apply_line(s, 0, {"a": pa, "b": pb, "v": DT.V_SHIP, "res": [], "dir": 0, "n": n, "pts": pts})
		t.check(rc == Lines.R_OK, "a ship line of %d tiles (%d)" % [b.x - a.x, rc])
		tr.buffer_add(s, pa, R.LOGS, 800)
	return tr

## TR._run_to as Sim does it: look_ahead after the step of every tick. Returns the longest look_ahead in usec.
static func _run_ahead(s, tr, upto: int) -> int:
	var worst := 0
	while s.tick < upto:
		TR._run_to(s, tr, s.tick + 1)
		if tr.has_method("look_ahead"):     # not in the old code this file is measured against
			var u := Time.get_ticks_usec()
			tr.look_ahead(s)
			worst = maxi(worst, Time.get_ticks_usec() - u)
	return worst

func test_recheck_cost(t) -> void:
	var w = World.new(20261213, 2)   # a gen 2 world: real oceans
	var rows := _rows(w)
	t.check(rows.size() == 6, "six long rows of deep water (%d)" % rows.size())
	if rows.is_empty():
		return
	var s = TR._mk(1)
	s.world = w
	var tr = _fleet(t, s, rows, 2)
	TR._run_to(s, tr, 5000)
	var sea := 0
	for v in tr.vessels_of(0):
		sea += 1 if int(v.st) == Vessel.ST_SAILING else 0
	t.check(sea >= rows.size(), "ships at sea on every line (%d)" % sea)
	print("B2COST clear lines=%d ships=%d usec=%s" % [rows.size(), sea, _cost(tr, s)])
	# any water anywhere: a pond far from every line
	var far := _pond(w, rows[0])
	t.check(far.x >= 0, "a pond off the lines")
	w.set_tile(far.x, far.y, Defs.Terrain.GRAVEL)
	print("B2COST clear-after-change usec=%s" % [_cost(tr, s)])
	TR._run_to(s, tr, 5401)           # past the recheck at 5400, so the next one is the first to need the new water
	w.set_tile(far.x, far.y, Defs.Terrain.WATER)
	var worst := _run_ahead(s, tr, 5999)
	s.tick = 6000
	print("B2COST clear-after-change-ahead look_ahead_worst_tick=%d usec=%s" % [worst, _cost(tr, s)])
	s.tick = 5999
	# the block lies behind the ships: every ship's own way is still clear
	for row in rows:
		w.tile(row[1] + 60, row[0])
		w.set_tile(row[1] + 60, row[0], Defs.Terrain.GRAVEL)
	for lid in tr.lines:
		tr.lines[lid].state = Lines.ST_BLOCKED
		tr.lines[lid].reason = Lines.R_BLOCKED
	print("B2COST blocked-behind lines=%d ships=%d usec=%s" % [rows.size(), sea, _cost(tr, s)])
	TR._run_to(s, tr, 6001)
	w.set_tile(far.x, far.y, Defs.Terrain.GRAVEL)
	worst = _run_ahead(s, tr, 6599)
	s.tick = 6600
	print("B2COST blocked-behind-after-change-ahead look_ahead_worst_tick=%d usec=%s" % [worst, _cost(tr, s)])

# ------------------------------------------------------------------------------------------------ 7. remembered checks

## A tile turned to land under a line is seen at the very next recheck, and so is its return to water. Three games: one
## without look_ahead, one with it, one with it that forgets all it remembers now and then (a peer that joined late).
func test_new_block_is_seen_at_the_next_check(t) -> void:
	var games: Array = []
	for k in 3:
		var w = World.new(20261213, 2)
		var rows := _rows(w)
		if rows.size() < 2:
			t.check(false, "rows of deep water")
			return
		var s = TR._mk(1)
		s.world = w
		games.append([s, _fleet(t, s, rows.slice(0, 2), 1), rows[0]])
	var y: int = games[0][2][0]
	var x: int = int(games[0][2][1]) + 900
	var far := Vector2i(-1, -1)
	for g in games:
		g[0].world.tile(x, y)
		far = _pond(g[0].world, g[2])
	t.check(far.x >= 0, "a pond off the lines")
	# [run to this tick, then this happens]: a far tile, the block, water again, the block during the look-ahead, ...
	var plan := [[650, 0], [1100, 1], [1700, 2], [2398, 1], [2399, 2], [2999, 1], [3599, 0], [4200, 2], [5400, 0]]
	for step in plan:
		var seen: Array = []
		for k in 3:
			var s = games[k][0]
			var tr = games[k][1]
			if k == 0:
				TR._run_to(s, tr, step[0])
			else:
				_run_ahead(s, tr, step[0])
			if k == 2 and "_way_ok" in tr:
				tr._way_ok = {}
				tr._open = {}
			seen.append(str(tr.canonical()))
			if step[1] == 0:
				s.world.set_tile(far.x, far.y, Defs.Terrain.GRAVEL if s.world.tile(far.x, far.y) == Defs.Terrain.WATER else Defs.Terrain.WATER)
			else:
				s.world.set_tile(x, y, Defs.Terrain.GRAVEL if step[1] == 1 else Defs.Terrain.WATER)
		t.check(seen[0] == seen[1] and seen[0] == seen[2], "tick %d: the same with, without and with half a look-ahead" % step[0])
		print("B2HASH ocean tick=%d %d" % [step[0], hash(seen[0])])
	# the block itself, tick by tick
	var w1 = World.new(20261213, 2)
	var s1 = TR._mk(1)
	s1.world = w1
	var tr1 = _fleet(t, s1, _rows(w1).slice(0, 1), 1)
	var l: Dictionary = tr1.lines_of(0)[0]
	while _sailing(tr1).is_empty() and s1.tick < 5000:   # loading 400 goods takes a while
		_run_ahead(s1, tr1, s1.tick + 1)
	var v := _sailing(tr1)
	t.check(not v.is_empty(), "a ship leaves (tick %d)" % s1.tick)
	if v.is_empty():
		return
	var at: int = (s1.tick / DT.RECHECK + 1) * DT.RECHECK     # its first recheck at sea; the block comes 100 ticks later
	_run_ahead(s1, tr1, at + 100)
	t.check(int(l.state) == Lines.ST_OK and int(v.st) == Vessel.ST_SAILING, "at sea on an open line, checked at %d" % at)
	w1.tile(x, y)
	w1.set_tile(x, y, Defs.Terrain.GRAVEL)
	_run_ahead(s1, tr1, at + DT.RECHECK - 1)
	t.check(int(l.state) == Lines.ST_OK, "not looked at before the recheck")
	_run_ahead(s1, tr1, at + DT.RECHECK)
	t.check(int(l.state) == Lines.ST_BLOCKED and int(l.reason) == Lines.R_BLOCKED, "the block is seen at the next check (state %d, reason %d)" % [int(l.state), int(l.reason)])
	t.check(int(v.wait) == Lines.R_BLOCKED, "and the ship turns back")
	w1.set_tile(x, y, Defs.Terrain.WATER)
	_run_ahead(s1, tr1, at + 2 * DT.RECHECK)
	t.check(int(l.state) == Lines.ST_OK, "open again at the check after that")

## An answer belongs to one world: the same line on another world is asked again.
func test_answer_belongs_to_its_world(t) -> void:
	var w = World.new(20261213, 2)
	var rows := _rows(w)
	if rows.is_empty():
		t.check(false, "a row of deep water")
		return
	var s = TR._mk(1)
	s.world = w
	var tr = _fleet(t, s, rows.slice(0, 1), 1)
	var lid: int = tr.lines.keys()[0]
	t.check(tr.line_check(s, lid) == Lines.R_OK, "open here")
	var w2 = World.new(20261213, 2)
	var far := _pond(w, rows[0])
	_pond(w2, rows[0])
	w2.tile(int(rows[0][1]) + 900, int(rows[0][0]))
	w2.set_tile(int(rows[0][1]) + 900, int(rows[0][0]), Defs.Terrain.GRAVEL)
	w.set_tile(far.x, far.y, Defs.Terrain.GRAVEL)
	t.check(w.water_ver == w2.water_ver and w.load_ver == w2.load_ver, "both worlds count the same")
	t.check(tr.line_check(s, lid) == Lines.R_OK, "still open here")
	s.world = w2
	t.check(tr.line_check(s, lid) == Lines.R_BLOCKED, "blocked there")
	var pa := int(tr.lines[lid].a)
	s.world = w
	tr.ports.erase(pa)
	t.check(tr.line_check(s, lid) == Lines.R_NO_PORT, "a harbour gone is seen without any change of water")

## The whole game steps look_ahead, and its hash is what it was without (B2HASH real_sea, compared with the old code).
func test_real_game_looks_ahead(t) -> void:
	var s = Sim.new()
	var rows: Array = []
	for i in 4:
		if rows.is_empty():
			s.new_game(20261213 + i, -1, -1, 2)
			rows = _rows(s.world)
	if rows.is_empty():
		t.check(false, "a row of deep water in a new game")
		return
	s.transport = Transport.new()
	var tr = s.transport
	var y: int = rows[0][0]
	var a := Vector2i(rows[0][1], y)
	var b := Vector2i(int(rows[0][1]) + 1500, y)
	var pa: int = tr.add_port(s, 0, DT.P_HARBOUR, 9001, a, a, 0, false)
	var pb: int = tr.add_port(s, 0, DT.P_HARBOUR, 9002, b, b, 0, false)
	var l := Lines.make(tr._new_id(), 0, pa, pb, DT.V_SHIP, [], 0, [a, Vector2i(a.x + 700, y), b], 0)
	l.state = Lines.ST_BLOCKED      # a blocked line is looked at in every recheck
	l.reason = Lines.R_BLOCKED
	l.erase("chk")
	tr.lines[int(l.id)] = l
	s.world.tile(a.x + 900, y)
	s.world.set_tile(a.x + 900, y, Defs.Terrain.GRAVEL)
	var at: int = (s.tick / DT.RECHECK + 1) * DT.RECHECK
	tr.chk_at = at
	tr.next_due = at
	while s.tick < at:                # the steps of the ticks before `at`
		s.step()
	if "_way_ok" in tr:
		t.check(tr._way_ok.size() == 1, "the route is followed before the recheck (%d)" % tr._way_ok.size())
	s.world.set_tile(a.x + 900, y, Defs.Terrain.WATER)
	s.step()
	t.check(int(l.state) == Lines.ST_OK, "the last change before the recheck counts")
	_hash("real_sea", s)
