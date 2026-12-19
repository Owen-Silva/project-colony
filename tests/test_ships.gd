extends RefCounted
## Navy N2 (sim/army/ship.gd + the "Navy N2: ships" section of army.gd): warships sail a planned WaterRoute polyline
## in lockstep. Route follow (on the legs, waypoint by waypoint, no path search), refusals (land, too narrow, a
## bridge deck, malformed points, a beach for a non-landing ship), a landing craft boarding, beaching and unloading,
## a sinking craft's riders in the water, fuel running out, a wreck at sea, two runs hashing the same, a save/load
## round trip mid-voyage with cargo, and old (ship-free) saves and hashes unchanged.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const Ships = preload("res://sim/army/ship.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const BX := 1200
const BY := 5200
const P := AD.Faction.PLAYER
const W := Defs.Terrain.WATER

static func _paint(w, ox: int, oy: int, rx: int, ry: int, t: int) -> void:
	for yy in range(-ry, ry + 1):
		for xx in range(-rx, rx + 1):
			w.set_tile(posmod(ox + xx, Defs.WORLD_W), oy + yy, t)

## Grass 61 x 61 round (BX, BY) with a lake x BX-20..BX+20, y BY-6..BY+6 and a 1-wide inlet y = BY, x BX+21..BX+26.
static func _lake(deck: bool = false):
	var w = World.new(77)
	_paint(w, BX, BY, 30, 30, Defs.Terrain.GRASS)
	_paint(w, BX, BY, 20, 6, W)
	for xx in range(21, 27):
		w.set_tile(BX + xx, BY, W)
	if deck:
		# a bridge deck across the lake at x = BX (bridges.gd: GRAVEL terrain plus world.decks)
		for yy in range(-6, 7):
			w.set_tile(BX, BY + yy, Defs.Terrain.GRAVEL)
			w.decks[Defs.tkey(BX, BY + yy)] = 1
	return w

static func _arena(w = null):
	if w == null:
		w = _lake()
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

static func _tx(a, u: int) -> int:
	return a.x[u] >> 8

static func _ty(a, u: int) -> int:
	return a.y[u] >> 8

## Is tile (tx, ty) on one of the axis-aligned legs of `pts`?
static func _on_legs(pts: Array, tx: int, ty: int) -> bool:
	for i in pts.size() - 1:
		var p: Vector2i = pts[i]
		var q: Vector2i = pts[i + 1]
		if p.x == q.x and tx == p.x and ty >= mini(p.y, q.y) and ty <= maxi(p.y, q.y):
			return true
		if p.y == q.y and ty == p.y and tx >= mini(p.x, q.x) and tx <= maxi(p.x, q.x):
			return true
	return false

# --- Spawn ------------------------------------------------------------------------------------------------

func test_ship_spawn(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 15, BY, sq)
	t.check(u >= 0 and _tx(a, u) == BX - 15 and _ty(a, u) == BY, "a patrol boat spawns on its open-water tile")
	t.check(a.mover[u] == AD.Mover.SHIP and a.fuel[u] == a.fuelmax[u] and a.fuelmax[u] > 0 and a.wet[u] == 0,
		"SHIP mover, full tank, never 'wet'")
	var v: int = a.spawn_ship("destroyer", P, BX - 15, BY + 9, sq)
	t.check(v >= 0 and Ships.sail_ok(a.los, _tx(a, v), _ty(a, v)), "spawn_ship asked on land finds open water near by")
	t.check(a.spawn_ship("rifleman", P, BX, BY) == -1, "spawn_ship refuses a row that is not a ship")
	var q: int = a.spawn_ship("patrol_boat", P, BX + 24, BY)
	t.check(q >= 0 and Ships.sail_ok(a.los, _tx(a, q), _ty(a, q)) and _tx(a, q) <= BX + 20,
		"asked in a 1-wide inlet, it spawns in the lake (the inlet is not open water)")
	t.check(Vehicles.owner_of(a, u) == ((sq << 2) | AD.Mover.SHIP), "path owner key for a ship is the old (squad << 2) | mover")
	var c: int = a.spawn_ship("landing_craft", P, BX, BY, sq)
	t.check(c >= 0 and (a.flags[c] & AD.F_LANDING) != 0 and int(AD.UNITS[a.kind[c]].get("carry", 0)) == 12,
		"landing craft: F_LANDING, carries 12")

# --- Route follow ------------------------------------------------------------------------------------------

func test_route_follow(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 15, BY, sq)
	var pts := [Vector2i(BX - 15, BY), Vector2i(BX - 15, BY - 4), Vector2i(BX + 15, BY - 4), Vector2i(BX + 15, BY + 3)]
	var msg: String = a.sail(sq, pts)
	t.check(msg == "", "a route across open water is taken (got '%s')" % msg)
	t.check(a.ships.route.has(u) and a.vwp[u] == 1, "the ship holds the route, heading for waypoint 1")
	var off := 0
	var wet := 0
	var queued := 0
	var corner := false
	var arrived := -1
	var f0: int = a.fuel[u]
	for i in 600:
		a.tick(null)
		var tx := _tx(a, u)
		var ty := _ty(a, u)
		if not _on_legs(pts, tx, ty):
			off += 1
		if a.wet[u] != 0:
			wet += 1
		if not a.veh.queue.is_empty():
			queued += 1
		if tx == BX + 15 and ty == BY - 4:
			corner = true
		if arrived < 0 and tx == BX + 15 and ty == BY + 3 and a.state[u] != AD.St.MOVE:
			arrived = i
	t.check(off == 0, "every tick on the route's legs (%d ticks off)" % off)
	t.check(corner, "it sailed the dog-leg through waypoint (BX+15, BY-4), not straight at the end")
	t.check(arrived > 0, "it arrives and stops at the route's end (tick %d)" % arrived)
	t.check(queued == 0 and a.veh.paths.is_empty(), "a planned route never queues an A* path search")
	t.check(wet == 0, "a ship is never 'wet'")
	var used: int = f0 - a.fuel[u]
	t.check(used >= 38 and used <= 44, "fuel: 1 per tile entered (41 tiles; burned %d)" % used)
	t.check(not a.ships.route.has(u) and a.vwp[u] == 0 and not a._sroute, "navy-n5b: arrived, the route is done")
	# the think re-issuing the move at the end costs nothing: no route left, at its slot, no search
	for i in 60:
		a.tick(null)
	t.check(_tx(a, u) == BX + 15 and _ty(a, u) == BY + 3 and a.veh.queue.is_empty(), "stays at the end, no search")
	# a new order ends the planned route
	a.set_order(sq, AD.Op.HOLD, BX + 15, BY + 3)
	t.check(not a.ships.route.has(u) and a.vwp[u] == 0 and a.ships.is_empty(), "a new order drops the route")

func test_route_from_mid_route(t) -> void:
	# a ship standing beside the route's middle joins at the nearest waypoint, not the first
	var a = _arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("destroyer", P, BX + 14, BY - 3, sq)
	var pts := [Vector2i(BX - 15, BY), Vector2i(BX - 15, BY - 4), Vector2i(BX + 15, BY - 4), Vector2i(BX + 15, BY + 3)]
	t.check(a.sail(sq, pts) == "", "route taken")
	t.check(a.vwp[u] == 3, "nearest waypoint is the third (got %d)" % a.vwp[u])
	var minx := _tx(a, u)
	for i in 300:
		a.tick(null)
		minx = mini(minx, _tx(a, u))
	t.check(_tx(a, u) == BX + 15 and _ty(a, u) == BY + 3, "it sailed on from there to the end")
	t.check(minx >= BX + 14, "it never went back toward the start (min x %d)" % (minx - BX))

# --- Refusals ----------------------------------------------------------------------------------------------

func test_aground_refused(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 15, BY, sq)
	var land: String = a.sail(sq, [Vector2i(BX - 15, BY), Vector2i(BX - 15, BY + 10)])
	t.check(land == WaterRoute.reason_text(WaterRoute.R_BLOCKED, true, WaterRoute.SHIP_RANGE, false),
		"a route over land is refused: '%s'" % land)
	var narrow: String = a.sail(sq, [Vector2i(BX + 15, BY), Vector2i(BX + 25, BY)])
	t.check(narrow == WaterRoute.reason_text(WaterRoute.R_NODRAFT, true, WaterRoute.SHIP_RANGE),
		"a 1-wide inlet is refused (ships need water 2 wide): '%s'" % narrow)
	var same: String = a.sail(sq, [Vector2i(BX - 15, BY), Vector2i(BX - 15, BY)])
	t.check(same == WaterRoute.reason_text(WaterRoute.R_TAMPERED, true, WaterRoute.SHIP_RANGE), "a repeated point is malformed")
	t.check(a.sail(sq, [Vector2i(BX - 15, BY), "east"]) == WaterRoute.reason_text(WaterRoute.R_TAMPERED, true, WaterRoute.SHIP_RANGE),
		"a point that is not a tile is malformed")
	t.check(a.sail(sq, [[BX - 15, BY], [BX - 10, BY]]) == "", "[x, y] int pairs are taken as tiles")
	t.check(a.sail(-1, [Vector2i(BX - 15, BY), Vector2i(BX - 10, BY)]) == "no such squad", "no squad")
	var foot: int = a.squads.create(P)
	_put(a, "rifleman", P, BX, BY + 9, foot)
	t.check(a.sail(foot, [Vector2i(BX - 15, BY), Vector2i(BX - 10, BY)]) == "no ship in the squad", "no ship to sail")
	t.check(a.sail(sq, [Vector2i(BX - 15, BY), Vector2i(BX - 15, BY + 6)], Vector2i(BX - 15, BY + 7)) == "only a landing craft beaches",
		"a patrol boat may not beach")
	# a plain move order at a land tile (no route): the ship never leaves open water
	a.set_order(sq, AD.Op.MOVE, BX - 15, BY + 12)
	var aground := 0
	for i in 300:
		a.tick(null)
		if not Ships.sail_ok(a.los, _tx(a, u), _ty(a, u)):
			aground += 1
	t.check(aground == 0, "ordered at land, it stays on open water (%d ticks aground)" % aground)
	t.check(_ty(a, u) >= BY + 3 and _ty(a, u) <= BY + 6, "it got as near as the water lets it (y %d)" % (_ty(a, u) - BY))

func test_bridge_deck_blocks(t) -> void:
	var a = _arena(_lake(true))
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 10, BY, sq)
	var msg: String = a.sail(sq, [Vector2i(BX - 10, BY), Vector2i(BX + 10, BY)])
	t.check(msg == WaterRoute.reason_text(WaterRoute.R_BLOCKED, true, WaterRoute.SHIP_RANGE, true),
		"a route under a bridge deck is refused: '%s'" % msg)
	t.check(msg.contains("bridge"), "the reason names the bridge")
	a.set_order(sq, AD.Op.MOVE, BX + 10, BY)
	var crossed := 0
	for i in 300:
		a.tick(null)
		if _tx(a, u) >= BX:
			crossed += 1
	t.check(crossed == 0, "a plain move never sails through the deck (%d ticks past it)" % crossed)
	# a landing craft may not beach on a deck tile either
	var lsq: int = a.squads.create(P)
	a.spawn_ship("landing_craft", P, BX - 2, BY, lsq)
	t.check(a.sail(lsq, [Vector2i(BX - 2, BY), Vector2i(BX - 1, BY)], Vector2i(BX, BY)) == "a landing craft can't beach there",
		"no beaching on a bridge deck")

# --- Landing craft -----------------------------------------------------------------------------------------

## A landing craft at (BX-15, BY+5) with three riflemen boarded from the south shore.
static func _landing(a) -> Array:
	var csq: int = a.squads.create(P)
	var c: int = a.spawn_ship("landing_craft", P, BX - 15, BY + 5, csq)
	var isq: int = a.squads.create(P)
	var men := PackedInt32Array()
	for dx in [-1, 0, 1]:
		men.append(_put(a, "rifleman", P, BX - 15 + dx, BY + 7, isq))
	return [csq, c, isq, men]

const LAND_PTS := [Vector2i(BX - 15, BY + 5), Vector2i(BX - 15, BY - 2), Vector2i(BX + 15, BY - 2), Vector2i(BX + 15, BY + 6)]
const BEACH := Vector2i(BX + 15, BY + 7)

func test_landing_board_beach_unload(t) -> void:
	var a = _arena()
	var L: Array = _landing(a)
	var csq: int = L[0]
	var c: int = L[1]
	var isq: int = L[2]
	var men: PackedInt32Array = L[3]
	var far := _put(a, "rifleman", P, BX - 15, BY + 12, isq)
	t.check(a.board(c, isq) == 3, "the three men within 2 tiles board; the one 7 tiles off does not")
	t.check(a.ships.cargo.has(c) and a.ships.cargo[c].size() == 3 and a.ships.riding.size() == 3, "cargo and riding agree")
	for v in men:
		t.check(a.state[v] == AD.St.GARRISON and a.x[v] == a.x[c] and a.y[v] == a.y[c] and a.wet[v] == 0,
			"rider %d aboard: garrisoned at the craft's spot" % v)
	t.check(a.board(c, isq) == 0, "boarding twice adds nobody")
	t.check(a.board(men[0], isq) == 0, "a rifleman is no landing craft")
	a.kill(far)
	t.check(a.sail(csq, LAND_PTS, Vector2i(BX + 15, BY + 9)) == "the beach must be next to the route's end", "beach too far")
	t.check(a.sail(csq, LAND_PTS, Vector2i(BX + 14, BY + 6)) == "a landing craft can't beach there", "beach on water")
	t.check(a.sail(csq, LAND_PTS, BEACH) == "", "the landing route is taken")
	var moved_with := true
	var landed := -1
	for i in 900:
		a.tick(null)
		if a.ships.cargo.has(c):
			for v in men:
				if a.tk[v] != a.tk[c]:
					moved_with = false
		elif landed < 0:
			landed = i
			break
	t.check(moved_with, "riders ride along (same tile as the craft every tick)")
	t.check(landed > 0, "the craft beached and unloaded (tick %d)" % landed)
	t.check(_tx(a, c) == BEACH.x and _ty(a, c) == BEACH.y, "the craft ran up onto the beach tile")
	t.check(a.ships.riding.is_empty() and not a.ships.cargo.has(c), "nobody left aboard")
	for v in men:
		var tx := _tx(a, v)
		var ty := _ty(a, v)
		t.check(a.los.tile(tx, ty) != W and absi(tx - BEACH.x) <= 1 and absi(ty - BEACH.y) <= 1 and a.wet[v] == 0,
			"rider %d is ashore on or beside the beach (%d, %d)" % [v, tx - BX, ty - BY])
		t.check(a.state[v] != AD.St.GARRISON and a.state[v] != AD.St.DOWNED, "rider %d is a soldier again" % v)
	t.check(a.squads.op[isq] == AD.Op.ENGAGE, "the landed squad engages round the beach")
	for i in 60:
		a.tick(null)
	for v in men:
		t.check(a.is_live(v), "rider %d alive after landing" % v)
	# the landing craft never fires (dmg 0) and the patrol boat may still not beach
	t.check(int(AD.UNITS[a.kind[c]].get("dmg", -1)) == 0, "landing craft unarmed")

func test_rider_struck_and_craft_sunk(t) -> void:
	var a = _arena()
	var L: Array = _landing(a)
	var csq: int = L[0]
	var c: int = L[1]
	var isq: int = L[2]
	var men: PackedInt32Array = L[3]
	a.board(c, isq)
	t.check(a.sail(csq, LAND_PTS, BEACH) == "", "route taken")
	for i in 90:
		a.tick(null)
	t.check(a.ships.cargo.has(c) and a.los.tile(_tx(a, c), _ty(a, c)) == W, "at sea with cargo")
	a.kill(men[0])
	t.check(not a.ships.riding.has(men[0]) and a.ships.cargo[c].size() == 2, "a rider removed leaves the craft's list")
	# the craft sinks (navy-n5b): within 2 tiles of dry land the rest wade to the nearest dry tile, farther out
	# they drown with it; nobody is left on the water either way
	var at: int = a.tk[c]
	var dk: int = Ships.dry_near(a.los, at % Defs.WORLD_W, at / Defs.WORLD_W, Ships.SINK_WADE_R, P)
	a._die(c, -1, "test")
	t.check(a.ships.is_empty(), "no cargo, no riders, no route left")
	for j in [1, 2]:
		var v: int = men[j]
		if dk >= 0:
			t.check(a.is_live(v) and a.wet[v] == 0 and a.los.tile(_tx(a, v), _ty(a, v)) != W, "rider %d waded ashore" % v)
		else:
			t.check(not a.is_live(v), "rider %d went down with the craft" % v)
	t.check(a.veh.wreck_n() == 1 and a.los.tile(a.veh.wrecks[1], a.veh.wrecks[2]) == W, "a wreck at sea, on the water tile")

# --- Fuel and wrecks ---------------------------------------------------------------------------------------

func test_fuel_runs_out(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	var u: int = a.spawn_ship("patrol_boat", P, BX - 15, BY, sq)
	a.fuel[u] = 5
	t.check(a.sail(sq, [Vector2i(BX - 15, BY), Vector2i(BX + 15, BY)]) == "", "route taken")
	for i in 300:
		a.tick(null)
	t.check(a.fuel[u] == 0, "the tank ran dry")
	t.check(_tx(a, u) >= BX - 11 and _tx(a, u) <= BX - 9, "5 fuel = 5 tiles sailed (at %d)" % (_tx(a, u) - BX))
	var px: int = a.x[u]
	var py: int = a.y[u]
	for i in 120:
		a.tick(null)
	t.check(a.x[u] == px and a.y[u] == py, "an empty ship stays put")
	t.check(a.is_live(u) and a.ships.route.has(u), "it keeps its route (refuel lets it go on)")
	a.fuel[u] = a.fuelmax[u]
	for i in 600:
		a.tick(null)
	t.check(_tx(a, u) == BX + 15 and _ty(a, u) == BY, "refuelled, it finishes the route")

func test_wreck_at_sea(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(AD.Faction.BANDIT)
	var u: int = a.spawn_ship("destroyer", AD.Faction.BANDIT, BX + 5, BY + 2, sq)
	t.check(a.sail(sq, [Vector2i(BX + 5, BY + 2), Vector2i(BX + 5, BY - 4)]) == "", "route taken")
	for i in 20:
		a.tick(null)
	var tx := _tx(a, u)
	var ty := _ty(a, u)
	for i in 200:
		if not a.is_live(u):
			break
		a.damage(u, a.hpmax[u])
	t.check(not a.is_live(u), "an enemy destroyer shot to pieces is gone")
	t.check(a.veh.wreck_n() == 1, "it leaves a wreck")
	var wr: PackedInt32Array = a.veh.wrecks
	t.check(wr[1] == tx and wr[2] == ty and a.los.tile(wr[1], wr[2]) == W, "the wreck lies at sea where it went down")
	t.check(a.veh.bail_n() == 1 and a.veh.take_bailouts()[6] == 0, "navy-n5b: sunk 3+ tiles from land, none of its 8 crew get out")
	t.check(a.ships.is_empty() and not a._sroute, "its route is gone")

# --- Determinism, save/load, old saves --------------------------------------------------------------------

## Three warships (one squad, a diagonal leg) and a loaded landing craft, run `ticks`.
static func _scenario(ticks: int):
	var a = _arena()
	var sq: int = a.squads.create(P)
	a.spawn_ship("patrol_boat", P, BX - 18, BY - 4, sq)
	a.spawn_ship("destroyer", P, BX - 17, BY - 3, sq)
	a.spawn_ship("patrol_boat", P, BX - 18, BY - 2, sq)
	a.sail(sq, [Vector2i(BX - 18, BY - 4), Vector2i(BX - 5, BY + 3), Vector2i(BX + 12, BY - 5), Vector2i(BX + 18, BY + 4)])
	var L: Array = _landing(a)
	a.board(L[1], L[2])
	a.sail(L[0], LAND_PTS, BEACH)
	for i in ticks:
		a.tick(null)
	return a

func test_two_runs_same_hash(t) -> void:
	var a = _scenario(400)
	var b = _scenario(400)
	t.check(a.canonical() == b.canonical(), "two runs hash the same")
	t.check(a.to_dict().hash() == b.to_dict().hash(), "two runs save the same")
	var c = _scenario(200)
	var e = _scenario(200)
	t.check(c.canonical() == e.canonical() and c.canonical() != a.canonical(), "mid-voyage too; and the hash moves with the voyage")

func test_save_load_mid_voyage(t) -> void:
	var a = _scenario(70)
	t.check(not a.ships.route.is_empty() and not a.ships.cargo.is_empty(), "mid-voyage: routes and cargo held")
	var d: Dictionary = _json(a.to_dict())
	t.check(d.has("ships"), "ships section saved")
	var b = _arena()
	b.from_dict(d)
	t.check(b.canonical() == a.canonical(), "loaded army hashes the same")
	t.check(b.ships.riding.size() == a.ships.riding.size() and b.ships.riding.keys() == a.ships.riding.keys(), "riders rebuilt")
	for u in a.ships.riding:
		t.check(b.state[u] == AD.St.GARRISON and b.wet[u] == 0, "rider %d still aboard after load" % u)
	for i in 500:
		a.tick(null)
		b.tick(null)
	t.check(b.canonical() == a.canonical(), "and keeps hashing the same 500 ticks on")
	t.check(a.ships.cargo.is_empty() and b.ships.cargo.is_empty(), "both landed their men")
	t.check(_json(b.to_dict()).hash() == _json(a.to_dict()).hash(), "and save the same")

func test_no_ships_no_section(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	_put(a, "rifleman", P, BX, BY + 9, sq)
	_put(a, "light_tank", P, BX + 3, BY + 9, sq)
	a.set_order(sq, AD.Op.MOVE, BX + 6, BY + 14)
	for i in 60:
		a.tick(null)
	t.check(a.ships.is_empty() and not a._sroute and not a._ride, "no ships: nothing held")
	t.check(not a.to_dict().has("ships"), "no ships section saved")
	t.check(a.canonical().find(-8000) < 0, "no ships section hashed (old hashes unchanged)")
	var b = _arena()
	b.from_dict(_json(a.to_dict()))
	t.check(b.ships.is_empty() and b.canonical() == a.canonical(), "an old save loads with no ships")
	# a sailing fleet holds its record (hash section) until it arrives (navy-n5b) or the next order; then it is gone again
	var c = _arena()
	var s2: int = c.squads.create(P)
	c.spawn_ship("patrol_boat", P, BX - 15, BY, s2)
	c.sail(s2, [Vector2i(BX - 15, BY), Vector2i(BX - 10, BY)])
	t.check(c.canonical().find(-8000) >= 0, "a sailing fleet adds its section")
	c.set_order(s2, AD.Op.HOLD, BX - 10, BY)
	t.check(c.ships.is_empty() and c.canonical().find(-8000) < 0 and not c.to_dict().has("ships"), "dropped: section gone")
