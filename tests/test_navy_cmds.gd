extends RefCounted
## Navy N5 commands (briefs/navy-n5.md step 5). Pure sim tests, no nodes.
## Recruit: warships at an own dock or harbour, home (first tanks from the colony's FUEL) or an outpost claim (from
## the outpost's store), and every refusal in recruit's order; every plane row refused at a dock (navy-n3: airports only).
## SHIP_ORDER: a water route is taken; refused over land, under a bridge deck, too narrow, too long, with no ship.
## UNLOAD_AT: only a landing craft, only onto a dry beach beside open water; straight in, the troops step ashore.
## RETURN_TO_BASE: back to the nearest own port and refuelled there (C is an outpost dock: its store's FUEL, navy-n5b). AIR_ORDER reserved (refused).
## The ids, scopes and PROTO 7; another player's squad dropped; two runs hash the same; save / load mid-voyage.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Ships = preload("res://sim/army/ship.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")
const Outposts = preload("res://sim/outposts.gd")
const Session = preload("res://net/session.gd")
const TS = preload("res://tests/test_ships.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const R = Defs.Res
const T = Defs.Terrain
const P := AD.Faction.PLAYER
const BX := 1200          # == TS.BX (the lake arena)
const BY := 5200          # == TS.BY

# --- helpers ------------------------------------------------------------------------------------------------------

## Player 0's commands, applied now (test_army_screen._apply_now); the events list holds only what they said.
static func _now(s, cmds: Array) -> void:
	s.events.clear()
	for cmd in cmds:
		cmd["tick"] = s.tick
		s.enqueue(cmd)
	s.apply_due()

## Ready to man warships: the naval techs (heavy: the harbour and destroyer ones too), 40 more colonists (crews
## clear the workers' floor), 20 of every arms item in the armoury.
static func _navy_ready(c, heavy: bool = false) -> void:
	c.tech.unlock("naval_yards")
	if heavy:
		c.tech.unlock("seafaring")
		c.tech.unlock("shipbuilding_heavy")
	c.add_colonists(40)
	_stock_arms(c)

static func _stock_arms(c) -> void:
	for item in ArmsScr.ARMS_COUNT:
		c.arms.add(item, 0, 20)

static func _fuel(c) -> int:
	return int(c.stock[R.FUEL])

## Puts n FUEL in the home stores (room made first); returns what went in.
static func _home_fuel(c, n: int) -> int:
	OP._room(c, R.FUEL, n)
	return int(c.deposit_goods(R.FUEL, n))

static func _rows(c) -> PackedInt32Array:
	return c.mil.ids() if c.mil != null else PackedInt32Array()

static func _tile(a, u: int) -> Vector2i:
	return Vector2i(a.x[u] >> 8, a.y[u] >> 8)

## Direct recruit (no command, army.sim unbound: the fallback port lookup) for player 0.
static func _rec(s, bid: int, cls: String, n: int = 1) -> String:
	return ColonyArmy.recruit(s.players[0].colony, s.army, 0, bid, cls, n, s.tick)

static func _ev(s, prefix: String, why: String) -> bool:
	return TH.has_event(s.events, "%s: %s." % [prefix, why])

# --- recruit ------------------------------------------------------------------------------------------------------

func test_navy_recruit_home_dock(t) -> void:
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var pa: int = d[3]
	var ida: int = d[5]
	if pa == 0:
		t.check(false, "home dock A built")
		return
	_navy_ready(c)
	var put := _home_fuel(c, 60)
	t.check(put >= 11, "FUEL for two tanks in the home stores (%d put in)" % put)
	var f0 := _fuel(c)
	_now(s, [Commands.recruit(0, ida, "patrol_boat", 1)])
	t.check(not TH.has_event(s.events, "Can't recruit"), "a patrol boat recruits at the home dock: %s" % [s.events])
	var rows := _rows(c)
	t.check(rows.size() == 1 and ColonyArmy.count_of(c) == 1, "one ship row (%d)" % rows.size())
	if rows.size() != 1:
		return
	var a = s.army
	var u: int = rows[0]
	var at := _tile(a, u)
	var berth: Vector2i = s.transport.port(pa).berth
	t.check(a.mover[u] == AD.Mover.SHIP and a.kind[u] == AD.kind_index("patrol_boat"), "the row is a patrol boat")
	t.check(Ships.sail_ok(a.los, at.x, at.y) and Defs.tile_dist(at, berth) <= 8,
		"launched on open water by the berth (at %s, berth %s)" % [at, berth])
	t.check(_fuel(c) == f0 - 6, "its first tank: 6 FUEL out of the home stores (%d -> %d)" % [f0, _fuel(c)])
	t.check(a.fuelmax[u] == 600 and a.fuel[u] == a.fuelmax[u], "tank full (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(int(c.mil.sol[u][1]) == ida, "the record names the dock")
	t.check(c.mil.sq.size() > B.G_SHIP and int(c.mil.sq[B.G_SHIP]) == a.squad[u], "the ship joins the warship auto squad")
	t.check(a.squads.faction[a.squad[u]] == AD.player_faction(0), "player 0's squad")
	# a second boat joins the same squad
	_now(s, [Commands.recruit(0, ida, "landing_craft", 1)])
	rows = _rows(c)
	t.check(rows.size() == 2 and not TH.has_event(s.events, "Can't recruit"), "a landing craft recruits at a dock too")
	if rows.size() == 2:
		t.check(a.squad[rows[1]] == a.squad[rows[0]], "same warship squad")
		t.check(_fuel(c) == f0 - 11, "5 more FUEL for the landing craft (%d)" % _fuel(c))

func test_navy_recruit_outpost_harbour(t) -> void:
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ob: int = d[7]
	if ob <= 0:
		t.check(false, "outpost built")
		return
	_navy_ready(c, true)
	var hb := OP._done(c, "harbour", h.x + 74, h.y + 5)
	t.check(hb > 0, "a harbour on the claim river (%s)" % [c.placement_error("harbour", h.x + 74, h.y + 5)])
	if hb <= 0:
		return
	var ph: int = s.transport.port_of_building(hb)
	t.check(ph != 0 and s.transport.outpost_of_port(ph) == ob, "the harbour is the outpost's port (port %d)" % ph)
	t.check(_home_fuel(c, 30) == 30, "home FUEL too (must stay untouched)")
	Outposts.store_add(c, ob, R.FUEL, 20)
	var f0 := _fuel(c)
	_now(s, [Commands.recruit(0, hb, "destroyer", 1)])
	t.check(not TH.has_event(s.events, "Can't recruit"), "a destroyer recruits at the outpost harbour: %s" % [s.events])
	t.check(OP._store(c, ob, R.FUEL) == 11, "its first tank: 9 FUEL from the outpost's store (%d left)" % OP._store(c, ob, R.FUEL))
	t.check(_fuel(c) == f0, "the home stores untouched (%d, was %d)" % [_fuel(c), f0])
	var rows := _rows(c)
	t.check(rows.size() == 1, "one destroyer row (%d)" % rows.size())
	if rows.size() != 1:
		return
	var a = s.army
	var u: int = rows[0]
	var at := _tile(a, u)
	var berth: Vector2i = s.transport.port(ph).berth
	t.check(a.kind[u] == AD.kind_index("destroyer") and a.fuel[u] == 900, "a destroyer, tank full (%d)" % a.fuel[u])
	t.check(Ships.sail_ok(a.los, at.x, at.y) and Defs.tile_dist(at, berth) <= 8,
		"launched on the harbour's water (at %s, berth %s)" % [at, berth])
	t.check(int(c.mil.sol[u][1]) == hb, "the record names the harbour")
	# the harbour also builds the small ships; the store pays again
	_now(s, [Commands.recruit(0, hb, "patrol_boat", 1)])
	t.check(not TH.has_event(s.events, "Can't recruit") and OP._store(c, ob, R.FUEL) == 5, "a patrol boat at the harbour: 6 more from the store (%d)" % OP._store(c, ob, R.FUEL))
	_now(s, [Commands.recruit(0, hb, "destroyer", 1)])
	t.check(_ev(s, "Can't recruit", B.E_FUEL % [9, 5]), "a second destroyer: the store is short: %s" % [s.events])
	t.check(_rows(c).size() == 2 and OP._store(c, ob, R.FUEL) == 5 and _fuel(c) == f0, "nothing taken by the refusal")

func test_navy_recruit_refusals(t) -> void:
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var pa: int = d[3]
	var ida: int = d[5]
	var idc: int = d[6]
	var ob: int = d[7]
	if pa == 0 or int(d[4]) == 0 or ob <= 0:
		t.check(false, "docks A, C and the outpost built")
		return
	var a = s.army
	var live0: int = a.live
	# 1 class, 2 air (every plane row), 3 count
	t.check(_rec(s, ida, "warship") == B.E_CLASS, "unknown class")
	var planes := 0
	for ci in B.CLASSES.size():
		if B.is_air_cls(ci):
			planes += 1
			var cls := String(B.CLASSES[ci].id)
			t.check(_rec(s, ida, cls) == B.E_PORT % "airport", "plane row %s refused at a dock: %s" % [cls, B.E_PORT % "airport"])
	t.check(planes >= 1 and B.AIR_RECRUIT, "plane rows exist and recruit at airports only (navy-n3) (%d)" % planes)
	t.check(_rec(s, ida, "patrol_boat", 0) == B.E_COUNT and _rec(s, ida, "patrol_boat", B.RECRUIT_MAX_PER_CMD + 1) == B.E_COUNT, "count")
	# 4 the port: not a port, the wrong port, not finished
	t.check(_rec(s, ob, "patrol_boat") == B.E_PORT % "dock or harbour", "the outpost is no port: '%s'" % _rec(s, ob, "patrol_boat"))
	t.check(_rec(s, 987654, "patrol_boat") == B.E_PORT % "dock or harbour", "no such building")
	t.check(_rec(s, ida, "destroyer") == B.E_PORT % "harbour", "a destroyer needs a harbour: '%s'" % _rec(s, ida, "destroyer"))
	var un: int = c.place("dock", h.x + 10, h.y + 6)
	t.check(un > 0, "an unfinished dock placed (%s)" % [c.placement_error("dock", h.x + 10, h.y + 6)])
	if un > 0:
		t.check(_rec(s, un, "patrol_boat") == B.E_PORT_BUILD % "dock", "not finished: '%s'" % _rec(s, un, "patrol_boat"))
	# 5 tech
	t.check(_rec(s, ida, "patrol_boat") == "needs the Naval yards tech", "tech: '%s'" % _rec(s, ida, "patrol_boat"))
	c.tech.unlock("naval_yards")
	# 6 the workers' floor
	var e6 := _rec(s, ida, "patrol_boat", 25)
	t.check(e6.begins_with("too few workers would be left"), "100 crew is too many: '%s'" % e6)
	c.add_colonists(20)
	# 7 kit (the armoury starts empty)
	var e7 := _rec(s, ida, "patrol_boat")
	t.check(e7.begins_with("needs 1 ") and e7.ends_with("in the armoury)"), "no hull in the armoury: '%s'" % e7)
	_stock_arms(c)
	var kit := B.kit_of_cls(B.cls_index("patrol_boat"))
	# 9 fuel at the port (commands: the port registry; the claim dock C is fed by the outpost's store)
	_now(s, [Commands.recruit(0, idc, "patrol_boat", 1)])
	t.check(_ev(s, "Can't recruit", B.E_FUEL % [6, 0]), "the claim dock's store is empty: %s" % [s.events])
	Outposts.store_add(c, ob, R.FUEL, 10)
	_now(s, [Commands.recruit(0, idc, "patrol_boat", 2)])
	t.check(_ev(s, "Can't recruit", B.E_FUEL % [12, 10]), "two boats need 12: %s" % [s.events])
	c.withdraw(R.FUEL, 1 << 20)
	var hf: int = ColonyArmy._port_fuel(c, 0)
	_now(s, [Commands.recruit(0, ida, "patrol_boat", 1)])
	t.check(hf < 6 and _ev(s, "Can't recruit", B.E_FUEL % [6, hf]), "the home dock: no FUEL at home: %s" % [s.events])
	# 8 open water at the port (before the fuel test): fill the home river round dock A
	TH.paint(s.world, h.x + 12, h.y - 14, h.x + 15, h.y + 14, T.GRASS)
	var berth: Vector2i = s.transport.port(pa).berth
	t.check(Ships.find_water(a.los, berth.x, berth.y, 8).x < 0, "no ship water left within 8 of dock A's berth")
	_now(s, [Commands.recruit(0, ida, "patrol_boat", 1)])
	t.check(_ev(s, "Can't recruit", B.E_PORT_WATER), "a dry port: %s" % [s.events])
	# nothing happened on any refusal
	t.check(ColonyArmy.count_of(c) == 0 and a.live == live0, "no soldier, no army row (%d -> %d)" % [live0, a.live])
	t.check(OP._store(c, ob, R.FUEL) == 10, "the store keeps its 10 FUEL")
	for item in kit:
		t.check(c.arms.total(int(item)) == 20, "kit item %d untouched" % int(item))

# --- SHIP_ORDER ---------------------------------------------------------------------------------------------------

func test_navy_ship_order(t) -> void:
	t.check(BX == TS.BX and BY == TS.BY, "the lake arena")
	var a = TS._arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 10, BY, sq)
	var end := Vector2i(BX + 10, BY - 3)
	var cmd := TS._json(CA.ship_order(0, sq, [Vector2i(BX - 10, BY), Vector2i(BX + 10, BY), end]))
	t.check(typeof(cmd.pts[0][0]) == TYPE_FLOAT, "JSON made the waypoints floats")
	t.check(CA.validate(cmd) == "", "a ship_order validates")
	t.check(a.apply_command(cmd) == "", "a water route is taken")
	t.check(a.ships.route.has(u), "the boat holds the route")
	var got := false
	for i in 1200:
		a.tick(null)
		if _tile(a, u) == end:
			got = true
			break
	t.check(got, "it sailed to the end (now %s)" % [_tile(a, u) - Vector2i(BX, BY)])
	for i in 60:      # into the end tile is not at its centre yet: let it finish the route
		a.tick(null)
	var at := _tile(a, u)
	# over land: the leg's tiles must all be water
	var land : String = a.apply_command(CA.ship_order(0, sq, [at, Vector2i(at.x, BY + 15)]))
	t.check(land == WaterRoute.reason_text(WaterRoute.R_BLOCKED, true, WaterRoute.SHIP_RANGE, false), "over land: '%s'" % land)
	# too narrow (the 1-wide inlet), too long
	var nar : String = a.apply_command(CA.ship_order(0, sq, [Vector2i(BX + 19, BY), Vector2i(BX + 25, BY)]))
	t.check(nar == WaterRoute.reason_text(WaterRoute.R_NODRAFT, true, WaterRoute.SHIP_RANGE), "too narrow: '%s'" % nar)
	var far : String = a.apply_command(CA.ship_order(0, sq, [at, Vector2i(at.x + WaterRoute.SHIP_RANGE + 1, at.y)]))
	t.check(far == WaterRoute.reason_text(WaterRoute.R_FAR, true, WaterRoute.SHIP_RANGE), "too long: '%s'" % far)
	var wp: int = a.vwp[u]
	for i in 30:
		a.tick(null)
	t.check(_tile(a, u) == at and a.vwp[u] == wp, "refused orders leave the boat where it was, on its old route")
	# malformed: no squad, no route, one point, off the map
	t.check(CA.validate({"type": "ship_order", "tick": 0, "pts": [[1, 2], [3, 4]]}) == CA.E_SQUAD, "no squad")
	t.check(CA.validate({"type": "ship_order", "tick": 0, "sq": -1, "pts": [[1, 2], [3, 4]]}) == CA.E_SQUAD, "squad -1")
	t.check(CA.validate({"type": "ship_order", "tick": 0, "sq": sq}) == CA.E_ROUTE, "no pts")
	t.check(CA.validate({"type": "ship_order", "tick": 0, "sq": sq, "pts": [[1, 2]]}) == CA.E_ROUTE, "one point")
	t.check(CA.validate({"type": "ship_order", "tick": 0, "sq": sq, "pts": [[1, 2], [3, -1]]}) == CA.E_ROUTE, "off the map")
	t.check(a.apply_command({"type": "ship_order", "tick": 0, "sq": sq, "pts": "x"}) == CA.E_ROUTE, "apply_command validates first")
	# a squad with no ship, a dead squad
	var isq: int = a.squads.create(P)
	TS._put(a, "rifleman", P, BX - 15, BY + 8, isq)
	t.check(a.apply_command(CA.ship_order(0, isq, [at, Vector2i(BX - 10, BY)])) == "no ship in the squad", "riflemen do not sail")
	t.check(a.apply_command(CA.ship_order(0, 4000, [at, Vector2i(BX - 10, BY)])) == "no such squad", "no such squad")

func test_navy_ship_order_bridge_deck(t) -> void:
	var a = TS._arena(TS._lake(true))
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 10, BY, sq)
	var e : String = a.apply_command(TS._json(CA.ship_order(0, sq, [Vector2i(BX - 10, BY), Vector2i(BX + 10, BY)])))
	t.check(e == WaterRoute.reason_text(WaterRoute.R_BLOCKED, true, WaterRoute.SHIP_RANGE, true) and e.contains("bridge"),
		"under a bridge deck: '%s'" % e)
	t.check(not a.ships.route.has(u), "no route held")
	t.check(a.apply_command(CA.ship_order(0, sq, [Vector2i(BX - 10, BY), Vector2i(BX - 4, BY)])) == "", "this side of the deck is fine")

# --- UNLOAD_AT ----------------------------------------------------------------------------------------------------

func test_navy_unload_at(t) -> void:
	var a = TS._arena()
	var L: Array = TS._landing(a)
	var csq: int = L[0]
	var c: int = L[1]
	var isq: int = L[2]
	var men: PackedInt32Array = L[3]
	var psq: int = a.squads.create(P)
	a.spawn_ship("patrol_boat", P, BX - 18, BY - 4, psq)
	t.check(a.apply_command(CA.unload_at(0, psq, TS.BEACH.x, TS.BEACH.y)) == "only a landing craft unloads", "a patrol boat does not unload")
	t.check(a.apply_command(CA.unload_at(0, 4000, TS.BEACH.x, TS.BEACH.y)) == "no such squad", "no such squad")
	t.check(a.apply_command(CA.unload_at(0, csq, BX, BY)) == "a landing craft beaches on dry land", "a beach on water")
	t.check(a.apply_command(CA.unload_at(0, csq, BX - 15, BY + 20)) == "that beach has no open water beside it", "an inland beach")
	t.check(CA.validate({"type": "unload_at", "tick": 0, "sq": csq, "pts": []}) == "no beach given", "no beach given")
	var off := {"type": "unload_at", "tick": 0, "sq": csq, "x": 1, "y": -5, "pts": []}
	t.check(CA.validate(off) == "" and a.apply_command(off) == "that is off the map", "off the map")
	t.check(a.board(c, isq) == 3, "three riflemen aboard")
	# straight in: pts [] = one leg from the craft to the beach's open-water side
	var e : String = a.apply_command(TS._json(CA.unload_at(0, csq, TS.BEACH.x, TS.BEACH.y)))
	t.check(e == "", "unload straight in at the beach: '%s'" % e)
	t.check(a.ships.route.has(c), "the craft holds the route")
	var landed := -1
	for i in 1200:
		a.tick(null)
		if not a.ships.cargo.has(c):
			landed = i
			break
	t.check(landed > 0, "beached and unloaded (tick %d)" % landed)
	t.check(_tile(a, c) == TS.BEACH, "the craft ran up onto the beach (%s)" % [_tile(a, c) - Vector2i(BX, BY)])
	for v in men:
		var vt := _tile(a, v)
		t.check(a.los.tile(vt.x, vt.y) != T.WATER and a.state[v] != AD.St.GARRISON, "rider %d ashore" % v)

func test_navy_unload_at_routes(t) -> void:
	# explicit pts, as the map's route tool sends them
	var a = TS._arena()
	var L: Array = TS._landing(a)
	t.check(a.board(L[1], L[2]) == 3, "boarded")
	var e : String = a.apply_command(TS._json(CA.unload_at(0, L[0], TS.BEACH.x, TS.BEACH.y, TS.LAND_PTS)))
	t.check(e == "", "the landing route with its beach: '%s'" % e)
	var bad : String = a.apply_command(CA.unload_at(0, L[0], BX + 10, BY + 7, TS.LAND_PTS))
	t.check(bad == "the beach must be next to the route's end", "a beach off the route's end: '%s'" % bad)
	# no beaching on a bridge deck (dry, but a deck)
	var b = TS._arena(TS._lake(true))
	var lsq: int = b.squads.create(P)
	b.spawn_ship("landing_craft", P, BX - 4, BY + 3, lsq)
	var dk : String = b.apply_command(CA.unload_at(0, lsq, BX, BY + 3))
	t.check(dk == "a landing craft can't beach there", "not onto a bridge deck: '%s'" % dk)

# --- RETURN_TO_BASE -----------------------------------------------------------------------------------------------

## claim_docks with one patrol boat recruited at the claim dock C. [sim, colony, home, port C, outpost, row, squad,
## launch tile]; row -1 = the recruit failed.
static func _boat_at_c(seed_v: int = 727272) -> Array:
	var d := OP.claim_docks(seed_v)
	var s = d[0]
	var c = d[1]
	var ob: int = d[7]
	if int(d[4]) == 0 or ob <= 0:
		return [s, c, d[2], 0, ob, -1, -1, Vector2i(-1, -1)]
	_navy_ready(c)
	Outposts.store_add(c, ob, R.FUEL, 20)
	_now(s, [Commands.recruit(0, int(d[6]), "patrol_boat", 1)])
	var rows := _rows(c)
	if rows.size() != 1:
		return [s, c, d[2], int(d[4]), ob, -1, -1, Vector2i(-1, -1)]
	var u: int = rows[0]
	return [s, c, d[2], int(d[4]), ob, u, s.army.squad[u], _tile(s.army, u)]

func test_navy_return_to_base_refuels(t) -> void:
	var b := _boat_at_c()
	var s = b[0]
	var c = b[1]
	var h: Vector2i = b[2]
	var u: int = b[5]
	var sq: int = b[6]
	var at: Vector2i = b[7]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	# navy_base reads the port registry through army.sim (bound by the Sim while a command runs)
	a.sim = s
	var base: Dictionary = a.navy_base(sq)
	a.sim = null
	t.check(not base.is_empty() and int(base.port) == int(b[3]) and base.at == at, "the nearest port is C, launch water = where it was built (%s)" % [base])
	t.check(_home_fuel(c, 40) == 40, "40 FUEL at home")
	var out := Vector2i(at.x, h.y + 21)
	_now(s, [Commands.ship_order(0, sq, [at, out])])
	t.check(not TH.has_event(s.events, "Can't order"), "sail out of port: %s" % [s.events])
	var away := false
	for i in 1500:
		s.step()
		if a.supply.is_away(sq) and _tile(a, u) == out:
			away = true
			break
	t.check(away, "out of port and away from home supply (at %s)" % [_tile(a, u) - h])
	if not away:
		return
	a.fuel[u] = 100
	var f0 := _fuel(c)
	var o0 := OP._store(c, int(b[4]), R.FUEL)
	# a route that ends elsewhere is refused; already-wrong squads too
	_now(s, [Commands.return_to_base(0, sq, [out, Vector2i(out.x, out.y - 3)])])
	t.check(_ev(s, "Can't order that", "that route does not end at your nearest port"), "a route not ending at the port: %s" % [s.events])
	_now(s, [Commands.return_to_base(0, sq)])
	t.check(not TH.has_event(s.events, "Can't order"), "return to base, straight back: %s" % [s.events])
	t.check(a.ships.route.has(u), "the boat holds the route home")
	var home := false
	for i in 1500:
		s.step()
		if not a.supply.is_away(sq):
			home = true
			break
	t.check(home, "back in port: home supply again (at %s)" % [_tile(a, u) - h])
	t.check(a.fuel[u] == a.fuelmax[u], "refuelled to the brim (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	# navy-n5b: C is the outpost's dock, so the FUEL comes out of the outpost's store; the colony's stays put
	t.check(OP._store(c, int(b[4]), R.FUEL) < o0, "the FUEL came out of the outpost's store (%d -> %d)" % [o0, OP._store(c, int(b[4]), R.FUEL)])
	t.check(_fuel(c) == f0, "the colony's stores untouched (%d -> %d)" % [f0, _fuel(c)])
	# already in port: a straight return is a no-op, not an error
	TH.run(s, 200)
	_now(s, [Commands.return_to_base(0, sq)])
	t.check(not TH.has_event(s.events, "Can't order"), "already in port: no refusal: %s" % [s.events])

func test_navy_return_to_base_refusals(t) -> void:
	var a = TS._arena()
	var sq: int = a.squads.create(P)
	a.spawn_ship("patrol_boat", P, BX - 10, BY, sq)
	t.check(a.apply_command(CA.return_to_base(0, sq)) == "no finished dock or harbour of yours to go back to", "no port at all")
	t.check(a.apply_command(CA.return_to_base(0, 4000)) == "no such squad", "no such squad")
	var isq: int = a.squads.create(P)
	TS._put(a, "rifleman", P, BX - 15, BY + 8, isq)
	t.check(a.apply_command(CA.return_to_base(0, isq)) == "no ship in the squad", "riflemen have no port to return to")
	t.check(CA.validate({"type": "return_to_base", "tick": 0, "sq": sq, "pts": [[1, 2]]}) == CA.E_ROUTE, "a one-point route")
	t.check(CA.validate({"type": "return_to_base", "tick": 0, "sq": sq, "pts": []}) == "", "pts [] = straight back")

# --- AIR_ORDER, ids, scopes, PROTO, ownership --------------------------------------------------------------------

func test_navy_air_and_protocol(t) -> void:
	t.check(Session.PROTO >= 7, "PROTO 7+ (a PROTO 6 peer is refused at hello; 8 since sun-l2)")
	t.check(CA.TYPES.slice(4) == CA.NAVY_TYPES and CA.TYPES.size() == 9, "the navy ids appended at 4..8 (navy-n14 ship_board last): %s" % [CA.TYPES])
	t.check(CA.TYPES.slice(0, 4) == ["army_order", "army_focus", "squad_set", "army_spawn"], "the old ids keep their places")
	for ty in CA.NAVY_TYPES:
		t.check(Commands.scope_of(String(ty)) == Commands.PLAYER, "%s is a PLAYER command" % ty)
	t.check(CA.validate(CA.air_order(0, 1, "loiter", 5, 5)) == CA.E_AIR_OP, "air_order: an unknown op refused (navy-n3)")
	t.check(CA.validate(CA.air_order(0, 1, "patrol", 5, 5)) == "", "air_order: patrol is a real op (navy-n10)")
	t.check(CA.validate(TS._json(CA.air_order(0, 1, "strike"))) == CA.E_AIR_POINT, "over the wire: a strike needs a point")
	t.check(CA.validate(TS._json(CA.air_order(0, 1, "home"))) == "", "home needs none")
	var d := OP.claim_docks()
	var s = d[0]
	var c = d[1]
	var a = s.army
	var sq: int = a.squads.create(AD.player_faction(0))
	var h0: int = s.state_hash()
	_now(s, [CA.air_order(0, sq, "go", 1, 1)])
	t.check(_ev(s, "Can't order that", load("res://sim/army/air.gd").E_NONE), "the Sim refuses an air order to a squad with no planes: %s" % [s.events])
	t.check(s.state_hash() == h0, "and nothing changed")
	_navy_ready(c)
	_now(s, [Commands.recruit(0, int(d[5]), "fighter", 1)])
	t.check(_ev(s, "Can't recruit", B.E_PORT % "airport"), "a fighter recruit by command at a dock: %s" % [s.events])
	t.check(ColonyArmy.count_of(c) == 0, "no pilot drafted")

func test_navy_other_players_squad_dropped(t) -> void:
	var s = OP.claim_docks()[0]
	var army = s.army
	var mine: int = army.squads.create(AD.player_faction(0))
	var theirs: int = army.squads.create(AD.player_faction(1))
	var cmd_m := CA.ship_order(0, mine, [Vector2i(1, 1), Vector2i(1, 4)])
	var cmd_t := CA.ship_order(0, theirs, [Vector2i(1, 1), Vector2i(1, 4)])
	cmd_m["by"] = 0
	cmd_t["by"] = 0
	_now(s, [cmd_t])
	t.check(s.events.is_empty(), "another player's squad: the command is dropped unheard: %s" % [s.events])
	_now(s, [cmd_m])
	# heard: refused (an empty squad on a dry route: sail names the route before the missing ship)
	t.check(s.events.size() == 1 and TH.has_event(s.events, "Can't order that: "), "the sender's own squad is heard (and refused): %s" % [s.events])

# --- determinism, save / load ---------------------------------------------------------------------------------------

## A patrol boat recruited at C sails down the claim river and west along the channel; `ticks` steps on.
static func _voyage(ticks: int, seed_v: int = 727272) -> Array:
	var b := _boat_at_c(seed_v)
	var s = b[0]
	var h: Vector2i = b[2]
	var u: int = b[5]
	if u < 0:
		return b
	var at: Vector2i = b[7]
	_now(s, [Commands.ship_order(0, int(b[6]), [at, Vector2i(at.x, h.y + 21), Vector2i(h.x + 40, h.y + 21)])])
	TH.run(s, ticks)
	return b

func test_navy_two_runs_same_hash(t) -> void:
	var x := _voyage(240)
	var y := _voyage(240)
	if int(x[5]) < 0 or int(y[5]) < 0:
		t.check(false, "the boat was recruited")
		return
	var sx = x[0]
	var sy = y[0]
	t.check(sx.state_hash() == sy.state_hash(), "two runs hash the same")
	t.check(_tile(sx.army, int(x[5])) != (x[7] as Vector2i), "the boat moved (now %s)" % [_tile(sx.army, int(x[5])) - (x[2] as Vector2i)])
	var hx: Vector2i = x[2]
	t.check(sx.army.ships.route.has(int(x[5])) or _tile(sx.army, int(x[5])) == Vector2i(hx.x + 40, hx.y + 21),
		"still under way, or arrived with its route ended (navy-n5b)")

func test_navy_save_load_ordered_ship(t) -> void:
	var b := _voyage(150)
	var u: int = b[5]
	if u < 0:
		t.check(false, "the boat was recruited")
		return
	var s = b[0]
	t.check(s.army.ships.route.has(u), "mid-voyage")
	var l = Sim.new()
	l.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	t.check(l.state_hash() == s.state_hash(), "same hash after load")
	t.check(l.army.ships.route.has(u) and _tile(l.army, u) == _tile(s.army, u), "the loaded boat keeps its route and place")
	t.check(int(l.players[0].colony.mil.sq[B.G_SHIP]) == int(b[6]), "the warship squad is saved")
	for i in 400:
		s.step()
		l.step()
	t.check(l.state_hash() == s.state_hash(), "same hash 400 ticks on")
	t.check(_tile(l.army, u) == _tile(s.army, u), "both boats at %s" % [_tile(s.army, u) - (b[2] as Vector2i)])
	# a return order after load behaves the same on both
	_now(s, [Commands.return_to_base(0, int(b[6]))])
	_now(l, [Commands.return_to_base(0, int(b[6]))])
	TH.run(s, 300)
	TH.run(l, 300)
	t.check(l.state_hash() == s.state_hash(), "a RETURN_TO_BASE after load: same hash 300 ticks on")
