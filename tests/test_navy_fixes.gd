extends RefCounted
## navy-n5b (briefs/navy-n5b.md): warship sim fixes found in the N5 review. Pure sim tests, no nodes.
## 2. A ship squad home at an OUTPOST dock / harbour refuels from that outpost's store; a home port from the colony.
## 3. A ship squad in port (within NAVY_HOME_R of an own finished dock / harbour) is topped up on every supply pass.
## 4. A ship sunk within 2 tiles of dry land: crew and troops wade to the nearest dry tile; farther out they are lost
##    and counted dead the normal way. Nobody is left standing on the water.
## 5. A ship's route ends when it arrives; an old save holding a finished route loads as it is and plays the same.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Outposts = preload("res://sim/outposts.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const R = Defs.Res
const Supply6 = preload("res://sim/army/supply.gd")

# --- 2. outpost refuel ------------------------------------------------------------------------------------------

func test_navy_fix_port_fuel_source(t) -> void:
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var ob: int = b[4]
	var u: int = b[5]
	var sq: int = b[6]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	var ida := -1
	for p in s.transport.ports_of(0):
		if int(p.get("ob", 0)) == 0 and ida < 0:
			ida = int(p.id)
	t.check(ida > 0, "the home dock A is a port (%d)" % ida)
	var bc: Vector2i = s.transport.port(int(b[3])).berth
	a.sim = s
	t.check(a._navy_port_ob(0, bc) == ob, "C's berth: the outpost's store (%d, ob %d)" % [a._navy_port_ob(0, bc), ob])
	if ida > 0:
		var ba: Vector2i = s.transport.port(ida).berth
		t.check(a._navy_port_ob(0, ba) == 0, "A's berth: a home port (%d)" % a._navy_port_ob(0, ba))
	t.check(a._navy_port_ob(0, Vector2i(bc.x, bc.y + 40)) == -1, "40 tiles off: no port")
	t.check(a._navy_port_ob(1, bc) == -1, "another player's view: not their port")
	# a part tank at C: the outpost's store pays, the colony's stays put
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var f0 := NC._fuel(c)
	var o0 := OP._store(c, ob, R.FUEL)
	if not a.supply.has_squad(sq):
		a.supply.add_squad(sq, s.tick)
	t.check(not a.supply.is_away(sq), "the boat's squad is home")
	a.fuel[u] = a.fuelmax[u] - 250
	a.supply.top_up_units(a, sq, s.tick, ob)
	t.check(a.fuel[u] == a.fuelmax[u], "tank full (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(OP._store(c, ob, R.FUEL) == o0 - 3, "3 FUEL out of the outpost's store (%d -> %d)" % [o0, OP._store(c, ob, R.FUEL)])
	t.check(NC._fuel(c) == f0, "the colony's stores untouched (%d -> %d)" % [f0, NC._fuel(c)])
	# an empty outpost store: no fuel, and the colony does not stand in
	Outposts.store_take(c, ob, R.FUEL, 1000)
	a.fuel[u] = 0
	a.supply.top_up_units(a, sq, s.tick, ob)
	t.check(a.fuel[u] == 0 and NC._fuel(c) == f0, "empty store: tank stays empty, colony untouched (%d, %d)" % [a.fuel[u], NC._fuel(c)])
	# ob 0 (a home port): the colony's stock, as before
	a.supply.top_up_units(a, sq, s.tick, 0)
	t.check(a.fuel[u] == a.fuelmax[u] and NC._fuel(c) < f0, "home port: the colony pays (%d -> %d)" % [f0, NC._fuel(c)])
	a.sim = null

# --- 3. refuel while in port ------------------------------------------------------------------------------------

## A ship squad that sits in port (no trip out and back) is topped up on the supply pass: at the outpost dock C from
## the outpost's store; once the store runs dry it waits, and fills when FUEL comes in.
func test_navy_fix_refuel_in_port(t) -> void:
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var ob: int = b[4]
	var u: int = b[5]
	var sq: int = b[6]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	TH.run(s, 2 * AD.MORALE_TICKS)
	t.check(a.supply.has_squad(sq) and not a.supply.is_away(sq), "the boat's squad is tracked and home")
	t.check(NC._home_fuel(c, 30) == 30, "30 FUEL at home")
	var f0 := NC._fuel(c)
	var o0 := OP._store(c, ob, R.FUEL)
	a.fuel[u] = a.fuelmax[u] - 250
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == a.fuelmax[u], "topped up in port (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(OP._store(c, ob, R.FUEL) == o0 - 3, "from the outpost's store (%d -> %d)" % [o0, OP._store(c, ob, R.FUEL)])
	t.check(NC._fuel(c) == f0, "the colony's stores untouched (%d -> %d)" % [f0, NC._fuel(c)])
	# a dry store: it waits in port, then fills when FUEL arrives
	Outposts.store_take(c, ob, R.FUEL, 1000)
	a.fuel[u] = 100
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == 100 and NC._fuel(c) == f0, "a dry store: no fuel, the colony does not stand in (%d)" % a.fuel[u])
	Outposts.store_add(c, ob, R.FUEL, 10)
	TH.run(s, AD.MORALE_TICKS + 1)
	t.check(a.fuel[u] == a.fuelmax[u], "FUEL came in: filled on the next pass (%d / %d)" % [a.fuel[u], a.fuelmax[u]])
	t.check(not a.supply.is_away(sq), "still home all along")

# --- 4. a sunk ship's crew and cargo ----------------------------------------------------------------------------

const SH = preload("res://tests/test_ships.gd")
const Ships = preload("res://sim/army/ship.gd")
const WATER := Defs.Terrain.WATER

## No live unit of the arena stands on a water tile unless it is aboard (riding) or swimming on purpose (wet).
static func _dry_all(a) -> bool:
	for v in a.kind.size():
		if a.is_live(v) and a.mover[v] != AD.Mover.SHIP and not a.ships.riding.has(v) \
				and a.los.tile(a.x[v] >> 8, a.y[v] >> 8) == WATER:
			return false
	return true

func test_navy_fix_dry_near(t) -> void:
	var a = SH._arena()
	var bx: int = SH.BX
	var by: int = SH.BY
	var P: int = SH.P
	# the lake is y BY-6..BY+6, x BX-20..BX+20: the shore 2 rows south of BY+5 is in reach, the middle is not
	t.check(Ships.dry_near(a.los, bx - 15, by + 5, 2, P) == (by + 7) * Defs.WORLD_W + bx - 15, "2 south: straight ashore")
	t.check(Ships.dry_near(a.los, bx, by, 2, P) == -1, "the middle of the lake: no dry land within 2")
	t.check(Ships.dry_near(a.los, bx - 15, by + 7, 2, P) == (by + 7) * Defs.WORLD_W + bx - 15, "on land: its own tile")
	var k: int = Ships.dry_near(a.los, bx + 19, by + 5, 2, P)
	# ring 2 of (BX+19, BY+5): (BX+21, BY+5) and (BX+19, BY+7) are both 2 off; the tie goes to the earlier row
	t.check(k == (by + 5) * Defs.WORLD_W + bx + 21, "the lake's corner: tie in row order (%d, %d)" % [k % Defs.WORLD_W - bx, k / Defs.WORLD_W - by])
	t.check(Ships.dry_near(a.los, bx + 19, by + 5, 2, P) == k, "same answer every time")

func test_navy_fix_sunk_near_shore(t) -> void:
	var a = SH._arena()
	var L: Array = SH._landing(a)
	var c: int = L[1]
	var isq: int = L[2]
	var men: PackedInt32Array = L[3]
	t.check(a.board(c, isq) == 3, "three men aboard")
	var dk: int = (SH.BY + 7) * Defs.WORLD_W + SH.BX - 15
	var n0: int = a.fac_n[SH.P]
	a._die(c, -1, "sunk")
	t.check(a.ships.is_empty(), "no cargo, no riders left")
	for v in men:
		var vx: int = a.x[v] >> 8
		var vy: int = a.y[v] >> 8
		t.check(a.is_live(v) and a.wet[v] == 0 and a.los.tile(vx, vy) != WATER, "rider %d waded ashore (%d, %d)" % [v, vx - SH.BX, vy - SH.BY])
		t.check(absi(vx - dk % Defs.WORLD_W) <= 1 and absi(vy - dk / Defs.WORLD_W) <= 1, "rider %d on or beside the nearest dry tile" % v)
	t.check(a.fac_n[SH.P] == n0 - 1, "only the craft is gone (%d -> %d)" % [n0, a.fac_n[SH.P]])
	if a.veh.bail_n() > 0:
		var b: PackedInt32Array = a.veh.take_bailouts()
		t.check(b[4] >> 8 == SH.BX - 15 and b[5] >> 8 == SH.BY + 7 and b[6] > 0, "its crew come out on the dry tile (%d, %d) x%d" % [(b[4] >> 8) - SH.BX, (b[5] >> 8) - SH.BY, b[6]])
	t.check(_dry_all(a), "nobody stands on the water")

func test_navy_fix_sunk_far_out(t) -> void:
	var a = SH._arena()
	var L: Array = SH._landing(a)
	var csq: int = L[0]
	var c: int = L[1]
	var isq: int = L[2]
	var men: PackedInt32Array = L[3]
	a.board(c, isq)
	var far := [Vector2i(SH.BX - 15, SH.BY + 5), Vector2i(SH.BX - 15, SH.BY), Vector2i(SH.BX, SH.BY)]
	t.check(a.sail(csq, far) == "", "a route to the middle of the lake")
	for i in 1200:
		a.tick(null)
		if (a.x[c] >> 8) == SH.BX and (a.y[c] >> 8) == SH.BY:
			break
	t.check((a.x[c] >> 8) == SH.BX and (a.y[c] >> 8) == SH.BY and a.ships.cargo.has(c), "out in the middle with its men")
	var n0: int = a.fac_n[SH.P]
	var deaths := []
	a.on_dead = func(u: int, _by: int, cause: String) -> void: deaths.append([u, cause])
	a._die(c, -1, "sunk")
	t.check(a.ships.is_empty(), "no cargo, no riders left")
	for v in men:
		t.check(not a.is_live(v), "rider %d is lost with the craft" % v)
	var drowned := 0
	for d in deaths:
		if men.has(int(d[0])) and d[1] == "drowned":
			drowned += 1
	t.check(drowned == 3, "each counted dead the normal way, cause drowned (%d: %s)" % [drowned, deaths])
	t.check(a.fac_n[SH.P] == n0 - 4, "the craft and its three men are gone (%d -> %d)" % [n0, a.fac_n[SH.P]])
	if a.veh.bail_n() > 0:
		var b: PackedInt32Array = a.veh.take_bailouts()
		t.check(b[6] == 0, "nobody of its crew gets out (%d)" % b[6])
	t.check(_dry_all(a), "nobody stands on the water")

func test_navy_fix_sunk_removed_keeps_riders(t) -> void:
	# kill() (hand-offs, discharge) is no sinking: its riders are never lost
	var a = SH._arena()
	var L: Array = SH._landing(a)
	var c: int = L[1]
	var men: PackedInt32Array = L[3]
	a.board(c, L[2])
	a.kill(c)
	for v in men:
		t.check(a.is_live(v), "rider %d kept" % v)

func test_navy_fix_sunk_crew_sim(t) -> void:
	# a recruited patrol boat sunk at the claim dock: its crew wade ashore as troopers, nobody leaves the population
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var u: int = b[5]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C")
		return
	var a = s.army
	var crew: int = a.crew[u]
	var before := {}
	for v in a.kind.size():
		if a.is_live(v):
			before[v] = true
	before.erase(u)     # the boat's row is free again: a trooper may take it
	a._die(u, -1, "sunk")
	TH.run(s, 2)
	var out := 0
	var wet := 0
	for v in a.kind.size():
		if a.is_live(v) and not before.has(v) and AD.UNITS[a.kind[v]].id == "trooper":
			out += 1
			if a.los.tile(a.x[v] >> 8, a.y[v] >> 8) == WATER:
				wet += 1
	t.check(crew > 0 and out == crew, "the %d crew come out as troopers (%d)" % [crew, out])
	t.check(wet == 0, "none of them on the water (%d)" % wet)
	t.check(c.mil == null or c.mil.bail_wait.is_empty(), "nobody left waiting")

# --- 5. finished routes -----------------------------------------------------------------------------------------

## One patrol boat sails a dog-leg across the lake and is run `ticks`.
static func _sailed(ticks: int) -> Array:
	var a = SH._arena()
	var sq: int = a.squads.create(SH.P)
	var u: int = a.spawn_ship("patrol_boat", SH.P, SH.BX - 15, SH.BY, sq)
	var pts := [Vector2i(SH.BX - 15, SH.BY), Vector2i(SH.BX - 15, SH.BY - 4), Vector2i(SH.BX + 5, SH.BY - 4)]
	a.sail(sq, pts)
	for i in ticks:
		a.tick(null)
	return [a, u, sq, pts]

func test_navy_fix_route_ends_on_arrival(t) -> void:
	var r := _sailed(40)
	var a = r[0]
	var u: int = r[1]
	t.check(a.ships.route.has(u) and a.canonical().find(-8000) >= 0, "under way: the route is held and hashed")
	for i in 600:
		a.tick(null)
		if not a.ships.route.has(u):
			break
	t.check(not a.ships.route.has(u) and a.vwp[u] == 0 and not a._sroute, "arrived: the route is gone")
	t.check(SH._tx(a, u) == SH.BX + 5 and SH._ty(a, u) == SH.BY - 4, "at the route's end (%d, %d)" % [SH._tx(a, u) - SH.BX, SH._ty(a, u) - SH.BY])
	t.check(a.canonical().find(-8000) < 0 and not a.to_dict().has("ships"), "no ships section saved or hashed")
	for i in 120:
		a.tick(null)
	t.check(SH._tx(a, u) == SH.BX + 5 and SH._ty(a, u) == SH.BY - 4 and a.veh.queue.is_empty(), "it holds there, no path search")
	# a beached landing craft's route ends with the landing too
	var b = SH._arena()
	var L: Array = SH._landing(b)
	b.board(L[1], L[2])
	b.sail(L[0], SH.LAND_PTS, SH.BEACH)
	for i in 900:
		b.tick(null)
		if not b.ships.cargo.has(L[1]):
			break
	for i in Ships.SHIP_K + 1:
		b.tick(null)
	t.check(not b.ships.cargo.has(L[1]) and b.ships.is_empty(), "landed: no cargo, no route left")

func test_navy_fix_old_save_stale_route(t) -> void:
	# an old save (before navy-n5b) kept the finished route: it loads as it is and plays as the new rule does
	var r := _sailed(700)
	var a = r[0]
	var u: int = r[1]
	var sq: int = r[2]
	t.check(a.ships.is_empty(), "the new rule: arrived, nothing held")
	var old = SH._arena()
	old.from_dict(SH._json(a.to_dict()))
	var pts: Array = r[3]
	old.ships.route[u] = Ships.make(pts, -1)
	old._sroute = true
	old.vwp[u] = pts.size() + 1          # past the end: as the old code left it
	var d: Dictionary = SH._json(old.to_dict())
	t.check(d.has("ships"), "the old save holds the stale route")
	var b = SH._arena()
	b.from_dict(d)
	t.check(b.canonical() == old.canonical() and b.ships.route.has(u), "it loads as it is (same hash, route kept)")
	for i in 300:
		a.tick(null)
		b.tick(null)
	var same := true
	for v in a.kind.size():
		if a.is_live(v) != b.is_live(v) or (a.is_live(v) and (a.x[v] != b.x[v] or a.y[v] != b.y[v] or a.state[v] != b.state[v] or a.fuel[v] != b.fuel[v])):
			same = false
	t.check(same, "300 ticks on, every row where the new rule has it")
	a.set_order(sq, AD.Op.HOLD, SH.BX + 5, SH.BY - 4)
	b.set_order(sq, AD.Op.HOLD, SH.BX + 5, SH.BY - 4)
	t.check(b.ships.is_empty() and b.canonical() == a.canonical(), "the next order drops it: the two hash the same again")

# --- navy-n6 step 2: the water way planner (pts [] orders whose straight leg land blocks) -------------------------

const CA6 = preload("res://sim/army/commands_army.gd")
const WR6 = preload("res://sim/transport/water_route.gd")
const P6 := AD.Faction.PLAYER

## Grass 61 x 61 round (cx, BY) with a U of water 7 wide: west arm x cx-20..cx-14, east arm x cx+14..cx+20 (y BY-15..
## BY+15), joined by a bottom arm y BY+10..BY+15. The land block between the arms blocks every straight leg across.
## A separate pond x cx-4..cx+4, y BY-12..BY-8 sits inside the block (no water way out of it).
static func _u_world(cx: int = SH.BX):
	var w = SH.World.new(77)
	SH._paint(w, cx, SH.BY, 30, 30, Defs.Terrain.GRASS)
	SH._paint(w, cx - 17, SH.BY, 3, 15, WATER)
	SH._paint(w, cx + 17, SH.BY, 3, 15, WATER)
	SH._paint(w, cx, SH.BY + 12, 20, 3, WATER)
	SH._paint(w, cx, SH.BY - 10, 4, 2, WATER)
	return w

static func _legs_ok(w, pts: Array) -> bool:
	for i in range(1, pts.size()):
		if WR6.validate(w, [pts[i - 1], pts[i]], true, WR6.SHIP_RANGE) != WR6.R_NONE:
			return false
	return WR6.validate(w, pts, true, WR6.SHIP_RANGE) == WR6.R_NONE

func test_navy_plan_round_land(t) -> void:
	for cx in [SH.BX, 5, Defs.WORLD_W - 3]:        # mid-map, and twice across the x seam (wrap-aware)
		var w = _u_world(cx)
		var from := Vector2i(posmod(cx - 17, Defs.WORLD_W), SH.BY - 12)
		var goal := Vector2i(posmod(cx + 14, Defs.WORLD_W), SH.BY - 12)
		t.check(WR6.validate(w, [from, goal], true, WR6.SHIP_RANGE) == WR6.R_BLOCKED, "cx %d: the straight leg crosses land" % cx)
		var r: Dictionary = Ships.plan(w, from, [goal])
		t.check(int(r.code) == Ships.P_OK, "cx %d: a way round (code %d)" % [cx, int(r.code)])
		if int(r.code) != Ships.P_OK:
			continue
		var pts: Array = r.pts
		t.check(pts[0] == from and pts.back() == goal, "cx %d: from the ship to the goal (%s)" % [cx, pts])
		t.check(pts.size() >= 3 and pts.size() <= Ships.PLAN_WP, "cx %d: a short polyline (%d points)" % [cx, pts.size()])
		t.check(_legs_ok(w, pts), "cx %d: every leg passes WaterRoute.validate (ship rule)" % cx)
		var deep := true
		for p in pts:
			deep = deep and p.y >= SH.BY - 15 and p.y <= SH.BY + 15
		t.check(deep, "cx %d: inside the U" % cx)
		t.check(Ships.plan(w, from, [goal]) == r, "cx %d: the same answer twice" % cx)
		t.check(Ships.plan(_u_world(cx), from, [goal]) == r, "cx %d: the same answer on a fresh world (another peer)" % cx)
	var w2 = _u_world()
	var pond := Vector2i(SH.BX, SH.BY - 10)
	t.check(int(Ships.plan(w2, pond, [Vector2i(SH.BX + 14, SH.BY - 12)]).code) == Ships.P_NONE, "the pond: no water way out")
	t.check(int(Ships.plan(w2, Vector2i(SH.BX - 17, SH.BY), [Vector2i(SH.BX + 300, SH.BY)]).code) == Ships.P_FAR,
		"more than PLAN_SPAN away: too far")

func test_navy_plan_orders(t) -> void:
	var a = SH._arena(_u_world())
	var csq: int = a.squads.create(P6)
	var c: int = a.spawn_ship("landing_craft", P6, SH.BX - 19, SH.BY - 12, csq)
	t.check(c >= 0 and SH._tx(a, c) == SH.BX - 19, "a landing craft in the west arm")
	var isq: int = a.squads.create(P6)
	for dx in [-1, 0, 1]:
		SH._put(a, "rifleman", P6, SH.BX - 21, SH.BY - 12 + dx, isq)
	# a clear straight leg: exactly today's two points
	var near := Vector2i(SH.BX - 21, SH.BY - 5)
	var w0: Dictionary = a.unload_way(Vector2i(SH.BX - 19, SH.BY - 12), near)
	t.check(w0.get("pts", []) == [Vector2i(SH.BX - 19, SH.BY - 12), Vector2i(SH.BX - 20, SH.BY - 5)],
		"clear leg: [craft, beach water] as before (%s)" % [w0])
	# the east arm's west shore: land in the way, so the planned way round
	var beach := Vector2i(SH.BX + 13, SH.BY - 12)
	var w1: Dictionary = a.unload_way(Vector2i(SH.BX - 19, SH.BY - 12), beach)
	t.check(w1.has("pts") and (w1.pts as Array).size() >= 3 and _legs_ok(a.los.world, w1.pts), "blocked leg: planned (%s)" % [w1])
	t.check(a.board(c, isq) == 3, "three riflemen aboard")
	var e: String = a.apply_command(SH._json(CA6.unload_at(0, csq, beach.x, beach.y)))
	t.check(e == "", "unload with no clicks round the land: '%s'" % e)
	var rec = a.ships.route.get(c)
	t.check(rec != null and rec == Ships.make(w1.pts, beach.y * Defs.WORLD_W + beach.x), "the craft holds the planned route")
	var landed := -1
	for i in 6000:
		a.tick(null)
		if not a.ships.cargo.has(c):
			landed = i
			break
	t.check(landed > 0 and SH._tx(a, c) == beach.x and SH._ty(a, c) == beach.y,
		"beached on the far shore (tick %d, at %d,%d)" % [landed, SH._tx(a, c) - SH.BX, SH._ty(a, c) - SH.BY])
	# the pond's shore has no water way from the craft
	var b = SH._arena(_u_world())
	var bsq: int = b.squads.create(P6)
	b.spawn_ship("landing_craft", P6, SH.BX - 17, SH.BY - 12, bsq)
	var e2: String = b.apply_command(CA6.unload_at(0, bsq, SH.BX, SH.BY - 13))
	t.check(e2 == "no water way to that beach", "pond beach refused: '%s'" % e2)
	t.check(b.ships.route.is_empty(), "no route taken")
	# return_way: clear, blocked (planned), none
	t.check(b.return_way(Vector2i(SH.BX - 17, SH.BY), Vector2i(SH.BX - 17, SH.BY)).pts == [], "already there")
	t.check(b.return_way(Vector2i(SH.BX - 17, SH.BY), Vector2i(SH.BX - 17, SH.BY + 12)).pts.size() == 2, "clear leg home")
	var rw: Dictionary = b.return_way(Vector2i(SH.BX - 17, SH.BY - 12), Vector2i(SH.BX + 17, SH.BY - 12))
	t.check(rw.has("pts") and (rw.pts as Array).size() >= 3 and (rw.pts as Array).back() == Vector2i(SH.BX + 17, SH.BY - 12),
		"blocked leg home: planned (%s)" % [rw])
	t.check(b.return_way(Vector2i(SH.BX - 17, SH.BY - 12), Vector2i(SH.BX, SH.BY - 10)).get("err", "") \
		== "no water way back to your port", "port water in the pond: refused")

# --- navy-n6 step 4: a craft removed with riders aboard ---------------------------------------------------------

const CArmy6 = preload("res://sim/colony_army.gd")

## Grass 61 x 61 round (BX, BY) with a sea 49 x 49 in it (x BX-24..BX+24, y BY-24..BY+24): its middle is 25 tiles
## from dry land, past Ships.REMOVE_ASHORE_R. A landing craft at (BX, BY+24) with three riflemen boarded from the
## south shore (BY+25), sailed out to (BX, BY + out_dy). [army, craft, men, craft squad].
static func _sea_craft(out_dy: int) -> Array:
	var w = SH.World.new(77)
	SH._paint(w, SH.BX, SH.BY, 30, 30, Defs.Terrain.GRASS)
	SH._paint(w, SH.BX, SH.BY, 24, 24, WATER)
	var a = SH._arena(w)
	var csq: int = a.squads.create(P6)
	var c: int = a.spawn_ship("landing_craft", P6, SH.BX, SH.BY + 24, csq)
	var isq: int = a.squads.create(P6)
	var men := PackedInt32Array()
	for dx in [-1, 0, 1]:
		men.append(SH._put(a, "rifleman", P6, SH.BX + dx, SH.BY + 25, isq))
	a.board(c, isq)
	var to := Vector2i(SH.BX, SH.BY + out_dy)
	if to != Vector2i(SH.BX, SH.BY + 24):
		a.sail(csq, [Vector2i(SH.BX, SH.BY + 24), to])
		for i in 4000:
			a.tick(null)
			if (a.x[c] >> 8) == to.x and (a.y[c] >> 8) == to.y:
				break
	return [a, c, men, csq]

func test_navy_removed_craft_riders_ashore(t) -> void:
	# 6 tiles out (past SINK_WADE_R 2, inside REMOVE_ASHORE_R 8): removed, its men are set ashore, never on the water
	var S: Array = _sea_craft(19)
	var a = S[0]
	var c: int = S[1]
	var men: PackedInt32Array = S[2]
	t.check((a.y[c] >> 8) == SH.BY + 19 and a.ships.cargo.has(c) and a.ships.cargo[c].size() == 3, "6 tiles out with 3 men aboard")
	var deaths := []
	a.on_dead = func(u: int, _by: int, cause: String) -> void: deaths.append([u, cause])
	a.kill(c)
	t.check(a.ships.is_empty(), "no cargo, no riders left")
	for v in men:
		var vx: int = a.x[v] >> 8
		var vy: int = a.y[v] >> 8
		t.check(a.is_live(v) and a.wet[v] == 0 and a.los.tile(vx, vy) != WATER and vy >= SH.BY + 25,
			"rider %d set ashore on the south shore (%d, %d)" % [v, vx - SH.BX, vy - SH.BY])
	t.check(deaths.size() == 1 and int(deaths[0][0]) == c, "only the craft went (%s)" % [deaths])
	t.check(_dry_all(a), "nobody stands on the water")

func test_navy_removed_craft_far_out_lost(t) -> void:
	# the middle of the sea, 25 tiles from land: removed, its men are lost and counted dead (never left swimming)
	var S: Array = _sea_craft(0)
	var a = S[0]
	var c: int = S[1]
	var men: PackedInt32Array = S[2]
	t.check((a.y[c] >> 8) == SH.BY and a.ships.cargo.has(c), "out in the middle with its men")
	var n0: int = a.fac_n[P6]
	var deaths := []
	a.on_dead = func(u: int, _by: int, cause: String) -> void: deaths.append([u, cause])
	a.kill(c)
	t.check(a.ships.is_empty(), "no cargo, no riders left")
	var lost := 0
	for d in deaths:
		if men.has(int(d[0])) and d[1] == "drowned":
			lost += 1
	for v in men:
		t.check(not a.is_live(v), "rider %d lost" % v)
	t.check(lost == 3, "each counted dead the normal way (%d: %s)" % [lost, deaths])
	t.check(a.fac_n[P6] == n0 - 4, "the craft and its three men are gone (%d -> %d)" % [n0, a.fac_n[P6]])
	t.check(_dry_all(a), "nobody stands on the water")

func test_navy_discharge_loaded_craft_at_sea(t) -> void:
	var S: Array = _sea_craft(19)
	var a = S[0]
	var c: int = S[1]
	var men: PackedInt32Array = S[2]
	var why: String = a.discharge_block(c)
	t.check(why == "a landing craft with troops aboard can't be discharged at sea: land them first", "craft at sea: '%s'" % why)
	t.check(a.discharge_block(men[0]) == "that soldier is still aboard a landing craft: land the troops first", "a rider: '%s'" % a.discharge_block(men[0]))
	# colony_army.discharge asks first and changes nothing (a stub colony: only its soldier records are read)
	var col := {"mil": {"sol": {c: [], men[0]: []}}}
	var e: String = CArmy6.discharge(col, a, [c])
	t.check(e == why and a.is_live(c) and col.mil.sol.has(c) and a.ships.cargo.has(c), "discharge refused, nothing changed ('%s')" % e)
	t.check(CArmy6.discharge(col, a, [men[0]]) != "" and a.is_live(men[0]) and a.ships.riding.has(men[0]), "a rider is never discharged aboard")
	# beside the shore the same craft may go: its men step ashore
	var S2: Array = _sea_craft(24)
	t.check(S2[0].discharge_block(S2[1]) == "", "a loaded craft at the beach may be discharged")

# --- navy-n6 step 5: an outpost port rearms from that outpost's store ---------------------------------------------

## A patrol boat (kit: CARTRIDGES) built at the claim dock C (an outpost's dock) sails out, spends rounds and comes
## home to C: its rounds come out of C's outpost store, never the colony armoury. The store holds no cartridges at
## first (no rearm); once it does, the boat takes them on its next pass in port.
func test_navy_outpost_port_ammo(t) -> void:
	var b := NC._boat_at_c()
	var s = b[0]
	var c = b[1]
	var h: Vector2i = b[2]
	var ob: int = b[4]
	var u: int = b[5]
	var sq: int = b[6]
	var at: Vector2i = b[7]
	if u < 0:
		t.check(false, "a patrol boat recruited at the claim dock C: %s" % [s.events])
		return
	var a = s.army
	var out := Vector2i(at.x, h.y + 21)
	NC._now(s, [Commands.ship_order(0, sq, [at, out])])
	var away := false
	for i in 1500:
		s.step()
		if a.supply.is_away(sq) and NC._tile(a, u) == out:
			away = true
			break
	t.check(away, "out of port and away from home supply")
	if not away:
		return
	var cart := int(AD.Arm.CARTRIDGES)
	a.ammo[u] = 100
	a.fuel[u] = a.fuelmax[u]
	# stock the colony armoury here, so "untouched" is a real check whatever the recruit drew (no suite-order dependence)
	c.arms.add(cart, 0, 200)
	var arms0: int = c.arms.count(cart, 0)
	t.check(arms0 >= 200, "the colony armoury holds cartridges (%d)" % arms0)
	NC._now(s, [Commands.return_to_base(0, sq)])
	t.check(not TH.has_event(s.events, "Can't order"), "return to base: %s" % [s.events])
	var home := false
	for i in 1500:
		s.step()
		if not a.supply.is_away(sq):
			home = true
			break
	t.check(home, "back in port C")
	TH.run(s, 60)
	t.check(a.ammo[u] == 100, "no cartridges in C's store: no rearm there (%d rounds)" % a.ammo[u])
	t.check(c.arms.count(cart, 0) == arms0, "the colony armoury untouched (%d -> %d)" % [arms0, c.arms.count(cart, 0)])
	# stock C's store with 50 cartridges (the store key is the supply src: SRC_ARMS + arms id)
	var key: int = Supply6.SRC_ARMS + cart
	var bd: Dictionary = Outposts._op(c, ob)
	var st: Dictionary = bd.get("ostore", {})
	st[key] = 50
	bd["ostore"] = st
	TH.run(s, 60)
	t.check(a.ammo[u] == 150, "50 rounds from C's store on the next pass in port (%d)" % a.ammo[u])
	t.check(int(Outposts.store_of(c, ob).get(key, 0)) == 0, "C's store gave all 50 (%d left)" % int(Outposts.store_of(c, ob).get(key, 0)))
	t.check(c.arms.count(cart, 0) == arms0, "the colony armoury still untouched (%d)" % c.arms.count(cart, 0))
