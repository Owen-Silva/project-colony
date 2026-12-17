extends RefCounted
## navy-n5b (briefs/navy-n5b.md): warship sim fixes found in the N5 review. Pure sim tests, no nodes.
## 2. A ship squad home at an OUTPOST dock / harbour refuels from that outpost's store; a home port from the colony.
## 3. A ship squad in port (within NAVY_HOME_R of an own finished dock / harbour) is topped up on every supply pass.
## 4. A ship sunk within 2 tiles of dry land: crew and troops wade to the nearest dry tile; farther out they are lost
##    and counted dead the normal way. Nobody is left standing on the water.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Outposts = preload("res://sim/outposts.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const R = Defs.Res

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
