extends RefCounted
## Navy N3: the air force sim core (briefs/navy-n3.md). Pure sim tests, no nodes.
## 1 recruit: a plane trains at a finished own airport (parked on the runway's far end) and is refused at a dock, at
##   an unfinished airport, and at no building, with navy-n5's E_PORT texts.
## 2 the base column: set at recruit, hashed only on rows with one, saved; an old save loads 0.
## 3 flight (air.gd): a straight leg over water, fuel burnt by flight time, the takeoff fuel check, bingo home with
##   a news line, landing parked on the berth (back in occ), refuel on the supply cadence, a divert when the home
##   airport goes, and a dry tank = a crash whose crew bail out on dry land.
## 4 AIR_ORDER by command: the shape (commands_army), the Sim's "Can't order that: ..." refusals, and a re-base flown
##   to the claim airport (parked there, it refuels from the outpost's store).
## 5 shot down (HP 0): a wreck where it falls; over water near land the crew swim to the nearest dry tile within
##   SINK_WADE_R, farther out they are lost; nobody ever stands on water.
## 6 navy-n10: planes hit soldiers and vehicles only (Owen: "Troops + vehicles only"): a bomb next to a wall piece and
##   a gun turret hurts the soldier and the armoured car, never the turret row or the wall; a fighter's blow on a
##   turret, a plane's blow on a wall piece and on a hero land nothing.
## 7 navy-n10: an airport bases at most its berths (DT.PORT_BERTHS) of planes: recruit and "base" refused past them.
## 8 navy-n10: a recruit with army.sim unbound (no port id) is refused; no plane row ever has base 0.
## 9 navy-n10: an auto squad per airport (the ship rule keyed by the home airport): an AIR_ORDER moves one airport's
##   planes; a soldier squad is never joined.
## 10 navy-n10: an army_order on a plane squad is refused with a text that points to the air orders (it used to be
##   accepted and ignored); a soldier squad's order still runs.
## 11 navy-n10: CommandsArmy.put moves a based plane in the air without touching the ground tile counts (occ); a
##   parked one moves its count.
## 12 navy-n10: fog vision per kind (AD.air_vision): a flying plane sees farther than ground units (scouts farthest,
##   then fighters, bombers, transports); parked it sees like a soldier (explore.ARMY_VISION); ground rows unchanged.
## 13 navy-n10: an aircrew's nerve (morale.gd _air_morale): hit hard in the air it breaks off for home with a news
##   line; grounded under WAVER it is refused a sortie (base / home still fly); mended, it flies again.
## 14 navy-n10: "patrol" (an air op now, == CommandsArmy.AIR_OPS): out to the point, back over the home field without
##   landing, out again; bingo fuel ends the beat and it lands.
## 15 navy-n10: an air_transport re-basing takes the own foot squads standing within PORT_R of its berth (carry 8,
##   whole squads only, lowest squad id first), flies them over (off the map, following it), sets them down on landing;
##   shot down / crashed over open sea they are lost (army._ssink_riders).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const Outposts = preload("res://sim/outposts.gd")
const OP = preload("res://tests/test_outposts_port.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const Air = preload("res://sim/army/air.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const OrdersArmy = preload("res://sim/army/orders_army.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Lines = preload("res://sim/transport/lines.gd")
const Ships = preload("res://sim/army/ship.gd")
const NC = preload("res://tests/test_navy_combat.gd")
const Walls = preload("res://sim/army/walls.gd")
const Explore = preload("res://sim/explore.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")
const R = Defs.Res
const T = Defs.Terrain

# --- helpers ------------------------------------------------------------------------------------------------------

## OP.claim_docks plus a finished home airport and a finished claim (outpost-side) airport, the air techs, 40 spare
## colonists, armoury kit and 200 FUEL at home:
## [sim, colony, home, home airport port id, claim airport port id, home airport bid, claim airport bid, outpost bid,
##  dock bid].
static func air_arena(seed_v: int = 727272) -> Array:
	var d := OP.claim_docks(seed_v)
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	c.tech.unlock("aviation")
	c.tech.unlock("power")
	c.tech.unlock("radar_aa")
	var idh := OP._done(c, "airport", h.x + 20, h.y - 30)
	var idc := OP._done(c, "airport", h.x + 84, h.y - 20)
	var ph: int = s.transport.port_of_building(idh) if idh > 0 else 0
	var pc: int = s.transport.port_of_building(idc) if idc > 0 else 0
	c.add_colonists(40)
	for item in ArmsScr.ARMS_COUNT:
		c.arms.add(item, 0, 20)
	c.stock[R.FUEL] += 200
	return [s, c, h, ph, pc, idh, idc, int(d[7]), int(d[5])]

static func ok(t, d: Array) -> bool:
	if int(d[3]) == 0 or int(d[4]) == 0:
		t.check(false, "both airports built (home %d, claim %d)" % [int(d[3]), int(d[4])])
		return false
	return true

## Recruit as the Sim's "recruit" command runs it: army.sim bound (the airport's port id comes from the transport
## registry; unbound there is no port id and colony_army refuses: navy-n10, a plane is never unbased).
static func rec(s, bid: int, cls: String, n: int = 1) -> String:
	s.army.sim = s
	var e: String = ColonyArmy.recruit(s.players[0].colony, s.army, 0, bid, cls, n, s.tick)
	s.army.sim = null
	return e

## The army rows recruited so far whose kind is `unit`, ascending.
static func rows_of(s, unit: String) -> Array:
	var out: Array = []
	var a = s.army
	var k := AD.kind_index(unit)
	for u in a.n:
		if a.state[u] != AD.St.FREE and a.kind[u] == k:
			out.append(u)
	return out

static func tile_of(a, u: int) -> Vector2i:
	return Vector2i(int(a.x[u]) / AD.SUB, int(a.y[u]) / AD.SUB)

# --- 1 recruit ----------------------------------------------------------------------------------------------------

func test_air_recruit_at_airport(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var h: Vector2i = d[2]
	var ph: int = d[3]
	t.check(B.AIR_RECRUIT, "the air switch is on")
	# refused: a dock, no building, an unfinished airport
	t.check(rec(s, int(d[8]), "fighter") == B.E_PORT % "airport", "a fighter at a dock: '%s'" % rec(s, int(d[8]), "fighter"))
	t.check(rec(s, 987654, "bomber") == B.E_PORT % "airport", "no such building")
	var un := 0
	for spot in [Vector2i(50, -36), Vector2i(56, -36), Vector2i(26, -30), Vector2i(60, 10)]:
		if c.placement_error("airport", h.x + spot.x, h.y + spot.y) == "":
			un = c.place("airport", h.x + spot.x, h.y + spot.y)
			break
	t.check(un > 0, "an unfinished airport placed")
	if un > 0:
		t.check(rec(s, un, "scout_plane") == B.E_PORT_BUILD % "airport", "not finished: '%s'" % rec(s, un, "scout_plane"))
	t.check(rows_of(s, "fighter").is_empty() and rows_of(s, "scout_plane").is_empty(), "nothing recruited by a refusal")
	# taken: a finished home airport; first tanks from the colony's FUEL
	var f0: int = int(c.stock[R.FUEL])
	var e := rec(s, int(d[5]), "fighter", 2)
	t.check(e == "", "two fighters at the home airport: '%s'" % e)
	var rows := rows_of(s, "fighter")
	t.check(rows.size() == 2, "two fighter rows (%d)" % rows.size())
	var berth: Vector2i = s.transport.port(ph).berth
	for u in rows:
		t.check(tile_of(s.army, u) == berth, "parked on the runway's far end %s (at %s)" % [berth, tile_of(s.army, u)])
		t.check(int(s.army.fuel[u]) == int(s.army.fuelmax[u]) and int(s.army.fuelmax[u]) > 0, "a full tank")
	var need: int = 2 * B.fuel_goods_of_cls(B.cls_index("fighter"), 100)
	t.check(f0 - int(c.stock[R.FUEL]) == need, "the first tanks came from home FUEL (%d of %d)" % [f0 - int(c.stock[R.FUEL]), need])
	# the claim airport: its outpost's store, refused while empty
	var ob: int = d[7]
	var e2 := rec(s, int(d[6]), "bomber")
	t.check(e2.begins_with("needs ") and e2.ends_with(" there)"), "claim airport with an empty store: '%s'" % e2)
	Outposts.store_add(c, ob, R.FUEL, 20)
	e2 = rec(s, int(d[6]), "bomber")
	t.check(e2 == "", "a bomber at the claim airport once its store holds FUEL: '%s'" % e2)
	t.check(rows_of(s, "bomber").size() == 1, "one bomber")

# --- 2 the base column --------------------------------------------------------------------------------------------

func test_air_base_column(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var a = s.army
	t.check(a.FIELDS[a.FIELDS.size() - 1] == "base" and a.FIELDS_NEW.has("base"), "base is the last, optional column")
	var h: Vector2i = d[2]
	var foot: int = a.spawn("rifleman", AD.player_faction(0), (h.x + 3) * AD.SUB, (h.y + 3) * AD.SUB, a.squads.create(AD.player_faction(0)))
	t.check(foot >= 0 and int(a.base[foot]) == 0, "a foot row's base is 0")
	t.check(not a.rows_canonical().has(-4010), "no base tail while no row has a base")
	t.check(rec(s, int(d[5]), "scout_plane") == "", "a scout plane at the home airport")
	var u: int = rows_of(s, "scout_plane")[0]
	t.check(int(a.base[u]) == int(d[3]), "its base = the home airport's port id (%d vs %d)" % [int(a.base[u]), int(d[3])])
	var cn2: PackedInt32Array = a.rows_canonical()
	var at := -1
	for i in cn2.size():
		if cn2[i] == -4010:
			at = i
	t.check(at >= 0 and cn2[at + 1] == 1 and cn2[at + 2] == u and cn2[at + 3] == int(d[3]), "the base tail holds the plane")
	# save / load: the column round-trips; an old save (no "base" column) loads as 0
	var dd: Dictionary = a.rows_to_dict()
	var b2 = load("res://sim/army/units.gd").new()
	b2.rows_from_dict(dd)
	t.check(int(b2.base[u]) == int(d[3]), "base saved and loaded")
	var old := dd.duplicate(true)
	var fi: int = (old.f as Array).find("base")
	old.f = (old.f as Array).slice(0, fi)
	for r in old.rows:
		(r as Array).remove_at(fi + 1)
	var b3 = load("res://sim/army/units.gd").new()
	b3.rows_from_dict(old)
	t.check(int(b3.base[u]) == 0 and int(b3.fuelmax[u]) == int(a.fuelmax[u]), "an old save loads base 0, the rest intact")

# --- 3 flight -----------------------------------------------------------------------------------------------------

## One parked fighter at the home airport: [sim, army, row, squad, home berth].
static func one_plane(t, d: Array, cls: String = "fighter") -> Array:
	var s = d[0]
	var e := rec(s, int(d[5]), cls)
	t.check(e == "", "a %s at the home airport: '%s'" % [cls, e])
	var rows := rows_of(s, cls)
	if rows.is_empty():
		return []
	var u: int = rows[rows.size() - 1]
	return [s, s.army, u, int(s.army.squad[u]), s.transport.port(int(d[3])).berth]

## Air.order with the army bound to its Sim, as Sim._run binds it for a command (unbound again after).
static func fly(s, sq: int, op: String, x: int, y: int) -> String:
	s.army.sim = s
	var e: String = Air.order(s.army, sq, op, x, y)
	s.army.sim = null
	return e

static func parked(s, sq: int) -> int:
	s.army.sim = s
	var ob: int = Air.parked_ob(s.army, sq)
	s.army.sim = null
	return ob

static func steps_until(s, k: int, cond: Callable) -> int:
	for i in k:
		if cond.call():
			return i
		s.step()
	return k if cond.call() else -1

## A water tile 12..40 tiles from tile b (scanning outward), else b + (30, 0).
static func water_near(a, b: Vector2i) -> Vector2i:
	for r in range(12, 41):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				var y := b.y + dy
				if y >= 0 and y < Defs.WORLD_H and a.los.tile(posmod(b.x + dx, Defs.WORLD_W), y) == T.WATER:
					return Vector2i(posmod(b.x + dx, Defs.WORLD_W), y)
	return Vector2i(posmod(b.x + 30, Defs.WORLD_W), b.y)

static func heard(s, needle: String) -> bool:
	for i in s.events.size():
		if String(s.events[i]).contains(needle) and (i >= s.event_to.size() or int(s.event_to[i]) == 0):
			return true
	return false

func test_air_fly_leg_and_land(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	t.check(Air.based(a, u) and (int(a.flags[u]) & AD.F_AIRBORNE) == 0, "a new plane is based and parked (not airborne)")
	t.check((int(a.occ.get(Defs.tkey(berth.x, berth.y), 0)) & 0xffff) >= 1, "a parked plane holds its tile")
	var pt := water_near(a, berth)
	var e := fly(p[0], p[3], "go", pt.x, pt.y)
	t.check(e == "", "go to %s: '%s'" % [pt, e])
	t.check((int(a.flags[u]) & AD.F_AIRBORNE) != 0 and int(a.vwp[u]) != 0, "it took off")
	t.check((int(a.occ.get(Defs.tkey(berth.x, berth.y), 0)) & 0xffff) == 0, "a flying plane holds no tile")
	var f0: int = a.fuel[u]
	var t0: int = s.tick
	var k := steps_until(s, 300, func(): return tile_of(a, u) == pt)
	t.check(k >= 0, "it reached the point %s (at %s)" % [pt, tile_of(a, u)])
	var leg := Vessel.leg_len(berth, pt)
	var ticks: int = s.tick - t0
	t.check(ticks <= leg * AD.SUB / int(a.spe[u]) + 3, "a straight leg: %d ticks for %d tiles" % [ticks, leg])
	var burnt: int = f0 - int(a.fuel[u])
	t.check(burnt >= leg - 2 and burnt <= leg + 2, "fuel burnt by flight time: %d for %d tiles" % [burnt, leg])
	t.check(int(a.wet[u]) == 0 and int(a.state[u]) != AD.St.FREE, "over water it neither swims nor drowns")
	s.step()
	t.check((int(a.vwp[u]) >> 4) == Air.PH_STATION, "it holds over the point (phase %d)" % (int(a.vwp[u]) >> 4))
	e = fly(p[0], p[3], "home", -1, -1)
	t.check(e == "", "home: '%s'" % e)
	k = steps_until(s, 300, func(): return int(a.vwp[u]) == 0)
	t.check(k >= 0 and tile_of(a, u) == berth, "it landed on its berth (%s, at %s)" % [k, tile_of(a, u)])
	t.check((int(a.flags[u]) & AD.F_AIRBORNE) == 0 and int(a.state[u]) == AD.St.IDLE, "parked again")
	t.check((int(a.occ.get(Defs.tkey(berth.x, berth.y), 0)) & 0xffff) >= 1, "back in occ once parked")
	var f1: int = a.fuel[u]
	steps_until(s, 30, func(): return false)
	t.check(int(a.fuel[u]) >= f1, "no fuel burnt while parked")

func test_air_takeoff_fuel(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	a.fuel[u] = 30
	var far := Vector2i(berth.x + 20, berth.y)
	var e := fly(p[0], p[3], "strike", far.x, far.y)
	t.check(e == Air.E_FUEL % "fighter", "20 tiles out and back on 30 fuel refused: '%s'" % e)
	t.check(int(a.vwp[u]) == 0 and (int(a.flags[u]) & AD.F_AIRBORNE) == 0, "a refused plane stays parked")
	e = fly(p[0], p[3], "scout", berth.x + 3, berth.y)
	t.check(e == "", "3 out, 3 back, %d reserve on 30 fuel: '%s'" % [Air.RESERVE, e])
	t.check(fly(p[0], p[3], "loop", 0, 0) != "" and fly(p[0], p[3], "go", 0, -5) == Air.E_POINT, "bad op / point refused")
	t.check(fly(p[0], p[3], "base", berth.x + 40, berth.y + 40) == Air.E_NOBASE, "re-base to no airport refused")

func test_air_bingo_home(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	var pt := Vector2i(berth.x + 16, berth.y + 4)
	t.check(fly(p[0], p[3], "go", pt.x, pt.y) == "", "go")
	t.check(steps_until(s, 200, func(): return (int(a.vwp[u]) >> 4) == Air.PH_STATION) >= 0, "on station")
	a.fuel[u] = (Vessel.leg_len(tile_of(a, u), berth) + Air.RESERVE) * 1 + 3
	var k := steps_until(s, Air.SCAN + 4, func(): return (int(a.vwp[u]) >> 4) == Air.PH_BACK)
	t.check(k >= 0, "at bingo fuel it turns for home on its own")
	t.check(heard(s, "is low on fuel and turns for home"), "its owner hears of it")
	k = steps_until(s, 200, func(): return int(a.vwp[u]) == 0)
	t.check(k >= 0 and tile_of(a, u) == berth and int(a.fuel[u]) > 0, "home with fuel to spare (%d)" % int(a.fuel[u]))

func test_air_refuel_parked(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var c = d[1]
	a.fuel[u] = 100
	var f0: int = int(c.stock[R.FUEL])
	steps_until(s, AD.MORALE_TICKS + 2, func(): return false)
	t.check(int(a.fuel[u]) == int(a.fuelmax[u]), "a parked plane refuels on the supply cadence (%d / %d)" % [int(a.fuel[u]), int(a.fuelmax[u])])
	t.check(int(c.stock[R.FUEL]) < f0, "from the colony's FUEL (%d -> %d)" % [f0, int(c.stock[R.FUEL])])
	t.check(parked(s, p[3]) == 0, "parked on a home airport (ob 0)")
	t.check(fly(p[0], p[3], "go", p[4].x + 10, p[4].y) == "", "go")
	t.check(parked(s, p[3]) == -1, "not parked once up")
	var f1: int = a.fuel[u]
	steps_until(s, AD.MORALE_TICKS + 2, func(): return false)
	t.check(int(a.fuel[u]) < f1, "no refuel in the air (%d -> %d)" % [f1, int(a.fuel[u])])

func test_air_divert(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	var cb: Vector2i = s.transport.port(int(d[4])).berth
	t.check(fly(p[0], p[3], "go", berth.x + 8, berth.y) == "", "go")
	steps_until(s, 5, func(): return false)
	s.transport.remove_port(s, int(d[5]))
	t.check(s.transport.port(int(d[3])).is_empty(), "the home airport's port is gone")
	var k := steps_until(s, 400, func(): return int(a.vwp[u]) == 0)
	t.check(int(a.base[u]) == int(d[4]), "it re-based on the claim airport (%d)" % int(a.base[u]))
	t.check(heard(s, "airport is gone; it diverts"), "its owner hears of the divert")
	t.check(k >= 0 and tile_of(a, u) == cb, "landed on the claim airport's berth %s (at %s)" % [cb, tile_of(a, u)])

func test_air_crash_dry_tank(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var berth: Vector2i = p[4]
	t.check(fly(p[0], p[3], "go", berth.x + 6, berth.y) == "", "go")
	s.step()
	s.transport.remove_port(s, int(d[5]))
	s.transport.remove_port(s, int(d[6]))
	a.fuel[u] = 40
	var kind: int = a.kind[u]
	var before := {}
	for w in a.n:
		if a.state[w] != AD.St.FREE:
			before[w] = int(a.kind[w])     # (a crewman may take the fallen plane's own freed row: compare kinds)
	var at := Vector2i(-1, -1)
	var k := -1
	for i in 120:
		if a.state[u] == AD.St.FREE or a.kind[u] != kind:
			k = i
			break
		at = tile_of(a, u)
		s.step()
	t.check(k >= 0, "with nowhere to land it flies until the tank is dry, then crashes")
	t.check(heard(s, "ran out of fuel and crashed"), "its owner hears of the crash")
	t.check(a.los.tile(at.x, at.y) != T.WATER, "it came down over land (%s)" % at)
	var crew := 0
	for w in a.n:
		if a.state[w] != AD.St.FREE and (not before.has(w) or int(a.kind[w]) != int(before[w])):
			crew += 1
			t.check(tile_of(a, w) == at, "a crewman bailed out on the crash tile %s (at %s)" % [at, tile_of(a, w)])
			t.check(a.los.tile(tile_of(a, w).x, tile_of(a, w).y) != T.WATER, "never on water")
	t.check(crew >= 1, "the crew bailed out (%d)" % crew)

# --- 4 AIR_ORDER by command ---------------------------------------------------------------------------------------

static func cmd_now(s, cmd: Dictionary) -> void:
	s.events.clear()
	cmd["tick"] = s.tick
	s.enqueue(cmd)
	s.apply_due()

func test_air_order_command(t) -> void:
	t.check(CA.validate(CA.air_order(0, 2, "go", 4, 4)) == "", "go: well formed")
	t.check(CA.validate(CA.air_order(0, 2, "orbit", 4, 4)) == CA.E_AIR_OP, "an unknown op")
	t.check(CA.validate(CA.air_order(0, 2, "scout")) == CA.E_AIR_POINT, "scout without a point")
	t.check(CA.validate(CA.air_order(0, -1, "home")) == CA.E_SQUAD, "no squad")
	t.check(CA.validate(CA.air_order(0, 2, "go", 4, Defs.WORLD_H)) == CA.E_AIR_POINT, "a point off the map")
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var berth: Vector2i = p[4]
	a.fuel[u] = 30
	var h0: int = s.state_hash()
	cmd_now(s, CA.air_order(0, sq, "strike", berth.x + 20, berth.y))
	t.check(TH.has_event(s.events, "Can't order that: %s." % (Air.E_FUEL % "fighter")), "short of fuel, refused: %s" % [s.events])
	t.check(s.state_hash() == h0, "and nothing changed")
	a.fuel[u] = a.fuelmax[u]
	# re-base: fly to the claim airport and park there
	var cb: Vector2i = s.transport.port(int(d[4])).berth
	cmd_now(s, CA.air_order(0, sq, "base", cb.x + 1, cb.y))
	t.check(s.events.is_empty(), "re-base taken: %s" % [s.events])
	t.check(int(a.base[u]) == int(d[4]) and (int(a.flags[u]) & AD.F_AIRBORNE) != 0, "it took off for its new home")
	var k := steps_until(s, 400, func(): return int(a.vwp[u]) == 0)
	t.check(k >= 0 and tile_of(a, u) == cb, "parked on the claim airport's berth %s (at %s)" % [cb, tile_of(a, u)])
	t.check(parked(s, sq) == int(d[7]), "parked at the outpost's airport (ob %d)" % parked(s, sq))
	# refuel there from the outpost's store
	var c = d[1]
	Outposts.store_add(c, int(d[7]), R.FUEL, 20)
	a.fuel[u] = 100
	steps_until(s, AD.MORALE_TICKS + 2, func(): return false)
	t.check(int(a.fuel[u]) > 100, "refuelled from the outpost's store (%d)" % int(a.fuel[u]))
	cmd_now(s, CA.air_order(0, sq, "home"))
	t.check(s.events.is_empty() and int(a.vwp[u]) == 0, "home while parked: nothing to do")

# --- 5 shot down --------------------------------------------------------------------------------------------------

## A water tile 6..60 tiles from b with dry land within SINK_WADE_R (near = true) or none (near = false); (-1, -1) none.
static func sea_tile(a, b: Vector2i, near: bool, fac: int) -> Vector2i:
	for r in range(6, 61):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var y := b.y + dy
				var x := posmod(b.x + dx, Defs.WORLD_W)
				if y < 0 or y >= Defs.WORLD_H or a.los.tile(x, y) != T.WATER:
					continue
				if (Ships.dry_near(a.los, x, y, Ships.SINK_WADE_R, fac) >= 0) == near:
					return Vector2i(x, y)
	return Vector2i(-1, -1)

## Fly plane p to tile pt, knock it out there; returns the crew rows that came out ([] none) or null if it never got there.
static func down_over(t, p: Array, pt: Vector2i):
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	t.check(fly(s, p[3], "go", pt.x, pt.y) == "", "go to %s" % pt)
	if steps_until(s, 400, func(): return tile_of(a, u) == pt) < 0:
		t.check(false, "it reached %s (at %s)" % [pt, tile_of(a, u)])
		return null
	var before := {}
	for w in a.n:
		if a.state[w] != AD.St.FREE:
			before[w] = int(a.kind[w])     # (a crewman may take the fallen plane's own freed row: compare kinds)
	var kind: int = a.kind[u]
	a.hp[u] = 0
	a._down(u, -1)
	t.check(int(a.state[u]) == AD.St.DOWNED, "knocked out")
	steps_until(s, 3, func(): return false)
	t.check(int(a.state[u]) == AD.St.FREE or int(a.kind[u]) != kind, "the plane fell (no row left)")
	var crew: Array = []
	for w in a.n:
		if a.state[w] != AD.St.FREE and (not before.has(w) or int(a.kind[w]) != int(before[w])):
			crew.append(w)
	return crew

func test_air_shot_down_over_water(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var a = p[1]
	var fac := AD.player_faction(0)
	var near := sea_tile(a, p[4], true, fac)
	var far := sea_tile(a, p[4], false, fac)
	t.check(near.x >= 0, "a water tile near the shore (%s)" % near)
	if near.x >= 0:
		var crew = down_over(t, p, near)
		if crew != null:
			t.check((crew as Array).size() >= 1, "near the shore the crew get out (%d)" % (crew as Array).size())
			for w in crew:
				var wt := tile_of(a, w)
				t.check(a.los.tile(wt.x, wt.y) != T.WATER, "a crewman on dry land (%s)" % wt)
				t.check(Vessel.leg_len(wt, near) <= Ships.SINK_WADE_R, "within %d tiles of the fall" % Ships.SINK_WADE_R)
	if far.x >= 0:
		var p2 := one_plane(t, d)
		if p2.is_empty():
			return
		var crew2 = down_over(t, p2, far)
		if crew2 != null:
			t.check((crew2 as Array).is_empty(), "far out the crew are lost (%d came out)" % (crew2 as Array).size())
	else:
		t.check(true, "no open sea within 60 tiles of this arena (the far case is covered by the navy sink tests)")
	for w in a.n:
		if a.state[w] != AD.St.FREE and a.mover[w] != AD.Mover.SHIP and a.mover[w] != AD.Mover.FLY:
			t.check(a.los.tile(int(a.x[w]) >> 8, int(a.y[w]) >> 8) != T.WATER or int(a.wet[w]) != 0, "no one stands on water")

# --- 6 troops + vehicles only (navy-n10) ----------------------------------------------------------------------------

func test_air_strike_troops_vehicles_only(t) -> void:
	var a = NC._arena()
	a.now = 5
	var bo := NC._put(a, "bomber", NC.PF, NC.BX, NC.BY)
	var sol := NC._put(a, "bandit_thug", NC.BF, NC.BX + 8, NC.BY)
	var car := NC._put(a, "armored_car", NC.BF, NC.BX + 8, NC.BY)
	var tur := NC._put(a, "gun_turret", NC.BF, NC.BX + 8, NC.BY)
	var w = Walls.new()
	w.place(NC.BX + 8, NC.BY, 0, NC.BF, 1)
	a.los.walls = w
	var wh: int = w.hp_at(NC.BX + 8, NC.BY)
	var hs := NC._hp(a, sol)
	var hc := NC._hp(a, car)
	var ht := NC._hp(a, tur)
	a.shell_push(bo, a.x[sol], a.y[sol], 6, 9000, 60000, 1000, 1)     # area fire: the case that also hits a wall piece
	a.now = 6
	a.shells_step()
	t.check(NC._hp(a, sol) < hs and NC._hp(a, car) < hc, "the bomb hurt the soldier and the armoured car")
	t.check(NC._hp(a, tur) == ht, "a bomb hurt a gun turret")
	t.check(w.hp_at(NC.BX + 8, NC.BY) == wh, "a bomb hurt a wall piece")
	var fig := NC._put(a, "fighter", NC.PF, NC.BX + 5, NC.BY - 1)
	t.check(not a.engage_ok(fig, tur, NC._d2(3)) and a.engage_ok(fig, sol, NC._d2(3)), "a fighter may engage a turret")
	a.strike(fig, tur, NC._d2(3), false)
	t.check(NC._hp(a, tur) == ht and a.fired[fig] == 6, "a fighter's blow landed on a turret")
	a.strike_wall(bo, NC.BX + 8, NC.BY)
	t.check(w.hp_at(NC.BX + 8, NC.BY) == wh and a.fired[bo] == 6, "a bomber hit a wall piece")
	a.sim = RefCounted.new()     # strike_hero reads nothing past the plane check
	a.ready[fig] = 0
	a.strike_hero(fig, 0)
	a.sim = null
	t.check(a.ready[fig] > 6, "a plane's blow on a hero did not just spend its cooldown")

# --- 7 berths (navy-n10 b) ----------------------------------------------------------------------------------------

func test_air_berths(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var a = s.army
	var cap: int = int(s.transport.ports[int(d[3])].berths)
	t.check(cap == int(DT.PORT_BERTHS[DT.P_AIRPORT]) and cap == 3, "an airport has 3 berths (%d)" % cap)
	t.check(rec(s, int(d[5]), "fighter", 2) == "", "two fighters fit")
	var e := rec(s, int(d[5]), "bomber", 2)
	t.check(e == B.E_PORT_FULL % ["airport", 2, 3], "two bombers for one free berth refused: '%s'" % e)
	t.check(rows_of(s, "bomber").is_empty(), "nothing recruited by the refusal")
	t.check(rec(s, int(d[5]), "bomber") == "", "one bomber fits")
	e = rec(s, int(d[5]), "scout_plane")
	t.check(e == B.E_PORT_FULL % ["airport", 3, 3], "a full airport refuses: '%s'" % e)
	# re-base: the home wing (fighters + bomber share one auto squad, step d) flies to the claim airport (3 free
	# berths); home fills again with scouts and the wing's way back is refused
	var fsq: int = int(a.squad[rows_of(s, "fighter")[0]])
	var nf := 0
	for u in rows_of(s, "fighter") + rows_of(s, "bomber"):
		nf += 1 if int(a.squad[u]) == fsq else 0
	t.check(nf == 3, "one home wing of three (%d)" % nf)
	var cb: Vector2i = s.transport.port(int(d[4])).berth
	e = fly(s, fsq, "base", cb.x, cb.y)
	t.check(e == "", "the home wing re-bases to the claim airport: '%s'" % e)
	t.check(Air.based_at(a, int(d[3])) == 3 - nf and Air.based_at(a, int(d[4])) == nf, "the berth count follows the base")
	t.check(rec(s, int(d[5]), "scout_plane", nf) == "", "scout planes take the freed berths")
	var hb: Vector2i = s.transport.port(int(d[3])).berth
	e = fly(s, fsq, "base", hb.x, hb.y)
	t.check(e == B.E_PORT_FULL % ["airport", 3, 3], "back to a full home airport refused: '%s'" % e)
	t.check(fly(s, fsq, "base", cb.x, cb.y) == "", "re-basing where they are already based needs no berth")

## navy-n11: an airport's berths hold freight planes and military planes together (transport.berths_taken), both ways:
## freight planes fill berths a recruit or a re-base then cannot take (B.E_PORT_FULL), and military planes fill berths a
## new freight plane cannot take (Lines.R_BERTHS). Docks and harbours count freight vessels only.
func test_air_berths_shared(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var c = d[1]
	var tr = s.transport
	var ph := int(d[3])
	var pc := int(d[4])
	c.stock[R.STEEL] += 400
	c.stock[R.PARTS] += 150
	c.stock[R.ENGINE] += 20
	var r: int = tr.apply_line(s, 0, {"a": ph, "b": pc, "v": DT.V_CARGO_PLANE, "res": [], "dir": 0, "n": 2})
	t.check(r == Lines.R_OK, "two cargo planes based at home: %d" % r)
	t.check(tr.berths_taken(s, ph) == 2 and Air.based_at(s.army, ph) == 0, "home: 2 of 3 berths taken by freight")
	var e := rec(s, int(d[5]), "fighter", 2)
	t.check(e == B.E_PORT_FULL % ["airport", 2, 3], "two fighters for the one berth freight left refused: '%s'" % e)
	t.check(rows_of(s, "fighter").is_empty(), "nothing recruited by the refusal")
	t.check(rec(s, int(d[5]), "fighter") == "", "one fighter takes the last berth")
	t.check(tr.berths_taken(s, ph) == 3, "home full: 2 freight + 1 fighter (%d)" % tr.berths_taken(s, ph))
	var lid := 0
	for id in tr.lines:
		lid = maxi(lid, int(id))
	t.check(tr.apply_vessel(s, 0, {"line": lid}) == Lines.R_BERTHS, "a third cargo plane: no berth (the fighter holds it)")
	r = tr.apply_line(s, 0, {"a": ph, "b": pc, "v": DT.V_PASSENGER_PLANE, "res": [], "dir": 0, "n": 1})
	t.check(r == Lines.R_BERTHS, "a new line based at the full home field refused: %d" % r)
	# the claim field fills with freight (a line based there), so the fighter's re-base is refused
	r = tr.apply_line(s, 0, {"a": pc, "b": ph, "v": DT.V_CARGO_PLANE, "res": [], "dir": 0, "n": 3})
	t.check(r == Lines.R_OK, "three cargo planes based at the claim field: %d" % r)
	var fsq: int = int(s.army.squad[rows_of(s, "fighter")[0]])
	var cb: Vector2i = tr.port(pc).berth
	e = fly(s, fsq, "base", cb.x, cb.y)
	t.check(e == B.E_PORT_FULL % ["airport", 3, 3], "re-base to a field full of freight planes refused: '%s'" % e)
	# docks: freight vessels only (no warship is ever based at a port)
	var dk: int = tr.port_of_building(int(d[8]))
	t.check(dk == 0 or tr.berths_taken(s, dk) == tr._based_at(dk), "a dock counts its freight vessels only")

# --- 8 never unbased (navy-n10 c) ---------------------------------------------------------------------------------

func test_air_unbound_recruit_refused(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var a = s.army
	a.sim = null
	var f0: int = int(s.players[0].colony.stock[R.FUEL])
	var e: String = ColonyArmy.recruit(s.players[0].colony, a, 0, int(d[5]), "fighter", 1, s.tick)
	t.check(e == B.E_PORT_OPEN % "airport", "army.sim unbound: refused, not an unbased plane: '%s'" % e)
	t.check(rows_of(s, "fighter").is_empty(), "no fighter row")
	t.check(int(s.players[0].colony.stock[R.FUEL]) == f0, "no fuel taken")
	t.check(rec(s, int(d[5]), "fighter", 2) == "" and rec(s, int(d[6]), "scout_plane") != "", "bound: recruited (the claim one wants fuel)")
	Outposts.store_add(s.players[0].colony, int(d[7]), R.FUEL, 20)
	t.check(rec(s, int(d[6]), "bomber") == "", "a bomber at the claim airport")
	var n := 0
	for u in a.n:
		if a.state[u] != AD.St.FREE and a.mover[u] == AD.Mover.FLY:
			n += 1
			t.check(int(a.base[u]) != 0, "plane row %d has a base (%d)" % [u, int(a.base[u])])
	t.check(n == 3, "three planes (%d)" % n)

# --- 9 an auto squad per airport (navy-n10 d) ---------------------------------------------------------------------

func test_air_squad_per_airport(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var s = d[0]
	var a = s.army
	var c = d[1]
	t.check(rec(s, int(d[5]), "fighter", 2) == "", "two fighters at home")
	Outposts.store_add(c, int(d[7]), R.FUEL, 20)
	t.check(rec(s, int(d[6]), "bomber") == "", "a bomber at the claim airport")
	t.check(rec(s, int(d[5]), "scout_plane") == "", "a scout plane at home")
	var f: Array = rows_of(s, "fighter")
	var bo: int = rows_of(s, "bomber")[0]
	var sc: int = rows_of(s, "scout_plane")[0]
	var hq: int = int(a.squad[f[0]])
	t.check(int(a.squad[f[1]]) == hq and int(a.squad[sc]) == hq, "the home airport's planes share one squad")
	t.check(int(a.squad[bo]) != hq and int(a.squad[bo]) >= 0, "the claim airport's bomber has its own (%d vs %d)" % [int(a.squad[bo]), hq])
	var h: Vector2i = d[2]
	t.check(fly(s, hq, "go", h.x + 30, h.y) == "", "the home squad flies")
	t.check(int(a.vwp[bo]) == 0 and (int(a.flags[bo]) & AD.F_AIRBORNE) == 0, "the claim bomber stays parked")

# --- 10 army_order on planes (navy-n10 e) -------------------------------------------------------------------------

func test_air_army_order_refused(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var h: Vector2i = d[2]
	cmd_now(s, CA.army_order(0, [p[3]], "move", h.x + 10, h.y))
	t.check(TH.has_event(s.events, "Can't order that: %s." % OrdersArmy.E_PLANES), "a move for planes refused: %s" % [s.events])
	t.check(int(a.vwp[u]) == 0 and (int(a.flags[u]) & AD.F_AIRBORNE) == 0, "the plane stays parked")
	cmd_now(s, CA.army_order(0, [p[3]], "stop"))
	t.check(TH.has_event(s.events, "Can't order that: %s." % OrdersArmy.E_PLANES), "stop too: %s" % [s.events])
	var fq: int = a.squads.create(AD.player_faction(0))
	var foot: int = a.spawn("rifleman", AD.player_faction(0), (h.x + 3) * AD.SUB, (h.y + 3) * AD.SUB, fq)
	cmd_now(s, CA.army_order(0, [fq], "move", h.x + 10, h.y))
	t.check(foot >= 0 and not TH.has_event(s.events, "Can't order"), "a soldier squad's move runs: %s" % [s.events])
	cmd_now(s, CA.army_order(0, [fq, p[3]], "move", h.x + 10, h.y))
	t.check(TH.has_event(s.events, "Can't order that: %s." % OrdersArmy.E_PLANES), "soldiers and planes together: refused, all or nothing")
	for op in Air.OPS:     # navy-n11: the refusal names every air order (patrol included)
		t.check(OrdersArmy.E_PLANES.contains(String(op)), "E_PLANES names the air order '%s'" % op)

# --- 11 put and occ (navy-n10 f) ----------------------------------------------------------------------------------

func test_air_put_keeps_occ(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var h: Vector2i = d[2]
	var k0: int = a.tk[u]
	var t0: Vector2i = Air._tile(a, u)
	var o0: int = int(a.occ.get(k0, 0))
	t.check((o0 & 0xffff) >= 1, "parked: it counts on its tile (%d)" % o0)
	var to := Vector2i(h.x + 40, h.y + 5)
	var nk: int = to.y * Defs.WORLD_W + to.x
	var on0: int = int(a.occ.get(nk, 0))
	CA.put(a, u, to.x, to.y)
	t.check(int(a.occ.get(k0, 0)) == o0 - 1 or ((o0 & 0xffff) == 1 and not a.occ.has(k0)), "parked put: off the old tile")
	t.check((int(a.occ.get(nk, 0)) & 0xffff) == (on0 & 0xffff) + 1, "parked put: on the new tile")
	CA.put(a, u, t0.x, t0.y)     # back on its berth
	t.check(a.tk[u] == k0, "parked put: back on the berth")
	t.check(fly(s, p[3], "go", h.x + 30, h.y + 30) == "", "it takes off")
	t.check(a._aloft(u), "in the air")
	var k1: int = a.tk[u]
	var occ0: Dictionary = a.occ.duplicate()
	CA.put(a, u, to.x, to.y)
	t.check(a.tk[u] == nk and k1 != nk, "airborne put: moved (%d -> %d)" % [k1, int(a.tk[u])])
	t.check(a.occ == occ0, "airborne put: no ground tile count changed")

# --- 12 vision per kind (navy-n10 g) ------------------------------------------------------------------------------

func test_air_vision_per_kind(t) -> void:
	var sc := AD.air_vision(AD.kind_index("scout_plane"))
	var fi := AD.air_vision(AD.kind_index("fighter"))
	var bo := AD.air_vision(AD.kind_index("bomber"))
	var tr := AD.air_vision(AD.kind_index("air_transport"))
	t.check(sc > fi and fi > bo and bo > tr and tr > Explore.ARMY_VISION, "scout %d > fighter %d > bomber %d > transport %d > ground %d" % [sc, fi, bo, tr, Explore.ARMY_VISION])
	t.check(sc < Explore.AKEY_R, "fits the army source key (%d < %d)" % [sc, Explore.AKEY_R])
	var ground := 0
	for k in AD.KIND_COUNT:
		if int(AD.UNITS[k].cls) != AD.Cls.PLANE:
			ground += 1 if AD.air_vision(k) == 0 else 0
		else:
			t.check(AD.air_vision(k) > Explore.ARMY_VISION, "%s has its own vision" % AD.UNITS[k].id)
	t.check(ground == AD.KIND_COUNT - 4, "no ground kind has a vision of its own (%d)" % ground)
	var s = Sim.new()
	s.new_game(727272)
	var ex = s.explore
	var h: Vector2i = s.hero_tile()
	var far := Vector2i(posmod(h.x + 700, Defs.WORLD_W), h.y)
	var gnd := Vector2i(posmod(h.x + 1100, Defs.WORLD_W), h.y)
	var fac := AD.player_faction(0)
	var u: int = s.army.alloc(AD.kind_index("scout_plane"), fac, far.x * Defs.SUB + Defs.SUB / 2, far.y * Defs.SUB + Defs.SUB / 2)
	var g: int = s.army.alloc(AD.kind_index("rifleman"), fac, gnd.x * Defs.SUB + Defs.SUB / 2, gnd.y * Defs.SUB + Defs.SUB / 2)
	t.check((int(s.army.flags[u]) & AD.F_AIRBORNE) != 0, "the scout row is airborne")
	ex.reveal_now(s)
	t.check(ex.src_c.has(u) and int(ex.src_c[u].z) == sc, "a flying scout's source has its kind's radius (%s)" % [ex.src_c.get(u)])
	t.check(ex.src_c.has(g) and int(ex.src_c[g].z) == Explore.ARMY_VISION, "a ground row keeps ARMY_VISION (%s)" % [ex.src_c.get(g)])
	var reach := Vector2i(posmod(far.x + sc - 6, Defs.WORLD_W), far.y)
	t.check(ex.is_explored(reach.x, reach.y), "the scout sees %d tiles out" % (sc - 6))
	var gout := Vector2i(posmod(gnd.x + Explore.ARMY_VISION + 12, Defs.WORLD_W), gnd.y)
	t.check(not ex.is_explored(gout.x, gout.y), "the soldier does not see past ARMY_VISION")
	var past := Vector2i(posmod(far.x + sc + 12, Defs.WORLD_W), far.y)
	t.check(not ex.is_explored(past.x, past.y), "nor the scout past its own")
	# parked (flag cleared, same cell): it sees like a soldier; the cell is re-stamped, the land stays explored
	s.army.flags[u] = int(s.army.flags[u]) & ~AD.F_AIRBORNE
	ex.reveal_now(s)
	t.check(int(ex.src_c[u].z) == Explore.ARMY_VISION, "parked: ARMY_VISION (%s)" % [ex.src_c.get(u)])
	t.check(ex.is_explored(reach.x, reach.y) and not ex.is_live(reach.x, reach.y), "its far land stays explored, no longer live")
	t.check(ex.is_live(far.x, far.y), "its own tile stays live")
	# save round trip: the same sources and hash part
	var ex2 = Explore.new()
	ex2.load_dict(s, {"explore": ex.to_dict()})
	t.check(str(ex2.canonical()) == str(ex.canonical()), "a save keeps the hash part")

# --- 13 plane morale (navy-n10 h) ---------------------------------------------------------------------------------

## navy-n11 step 3: a parked plane skips its tick off its scan phase, but its nerve still moves once every SCAN ticks
## and a knocked-out parked plane still falls on the very next tick (DOWNED is never skipped).
func test_air_parked_scan(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	t.check(int(a.vwp[u]) == 0 and int(a.morale[u]) == AD.MORALE_MAX, "parked, full nerve")
	a.hp[u] = int(a.hpmax[u]) * 30 / 100     # shot up on the ground
	var moves := 0
	var last := int(a.morale[u])
	for i in 2 * Air.SCAN:
		s.step()
		if int(a.morale[u]) != last:
			moves += 1
			last = int(a.morale[u])
	t.check(moves == 2 and last < AD.MORALE_MAX, "its nerve moved once per SCAN ticks while parked (%d moves, %d)" % [moves, last])
	a.state[u] = AD.St.DOWNED
	s.step()
	t.check(a.state[u] != AD.St.DOWNED, "a knocked-out parked plane falls on the next tick (state %d)" % int(a.state[u]))

func test_air_morale_breaks_off(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var h: Vector2i = d[2]
	t.check(int(a.morale[u]) == AD.MORALE_MAX, "a fresh crew: full nerve (%d)" % int(a.morale[u]))
	t.check(fly(s, sq, "go", h.x + 60, h.y + 20) == "", "it takes off")
	for i in 3 * AD.TPS:
		s.step()
	t.check(int(a.morale[u]) == AD.MORALE_MAX and (int(a.vwp[u]) & 15) == Air.OP_GO, "unhurt it presses on (%d)" % int(a.morale[u]))
	a.hp[u] = int(a.hpmax[u]) * 30 / 100     # shot up to 30%
	var k := steps_until(s, 30 * AD.TPS, func(): return (int(a.vwp[u]) & 15) == Air.OP_HOME)
	t.check(k >= 0, "at 30%% hp it breaks off for home (%d ticks)" % k)
	t.check(int(a.morale[u]) < AD.WAVER, "its nerve is under WAVER (%d)" % int(a.morale[u]))
	t.check(heard(s, "breaks off for home"), "a news line says so")
	t.check(a.state[u] != AD.St.ROUT, "a plane never routs")
	steps_until(s, 60 * AD.TPS, func(): return int(a.vwp[u]) == 0)
	t.check(int(a.vwp[u]) == 0 and not a._aloft(u), "landed")
	var e := fly(s, sq, "go", h.x + 60, h.y + 20)
	t.check(e == Air.E_SHAKEN % "fighter", "grounded: a sortie refused: '%s'" % e)
	t.check(e.contains("Refuelling won't fix it") and e.contains("engineer next to it"), "how to repair the plane: '%s'" % e)
	t.check(fly(s, sq, "home", 0, 0) == "", "home is never refused")
	a.hp[u] = a.hpmax[u]                      # mended
	a.fuel[u] = a.fuelmax[u]                  # and refuelled (the supply cadence's job; not under test here)
	steps_until(s, 120 * AD.TPS, func(): return int(a.morale[u]) >= AD.WAVER)
	t.check(int(a.morale[u]) >= AD.WAVER, "mended, its nerve comes back (%d)" % int(a.morale[u]))
	t.check(fly(s, sq, "go", h.x + 60, h.y + 20) == "", "and it flies again")

func test_air_patrol(t) -> void:
	var ka: Array = Air.OPS.keys()
	ka.sort()
	var kc: Array = CA.AIR_OPS.duplicate()
	kc.sort()
	t.check(ka == kc and ka.has("patrol"), "air ops agree, patrol among them: %s vs %s" % [ka, kc])
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d)
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var berth: Vector2i = p[4]
	var h: Vector2i = d[2]
	var pt := Vector2i(h.x + 40, h.y + 10)
	t.check(fly(s, sq, "patrol", pt.x, pt.y) == "", "a patrol order flies")
	t.check(int(a.vwp[u]) == (Air.OP_PATROL | (Air.PH_OUT << 4)) and a._aloft(u), "it takes off, outbound")
	t.check(int(a.squads.ox[sq]) == pt.x * AD.SUB + AD.SUB / 2 and int(a.squads.oy[sq]) == pt.y * AD.SUB + AD.SUB / 2, "the beat's point is kept on the squad")
	var k := steps_until(s, 60 * AD.TPS, func(): return (int(a.vwp[u]) >> 4) == Air.PH_LEG)
	t.check(k >= 0 and Air._tile(a, u) == pt, "at the point it turns for its home field (%d ticks, at %s)" % [k, Air._tile(a, u)])
	k = steps_until(s, 60 * AD.TPS, func(): return (int(a.vwp[u]) >> 4) == Air.PH_OUT)
	t.check(k >= 0 and Air._tile(a, u) == berth, "over the field it heads out again (%d ticks, at %s)" % [k, Air._tile(a, u)])
	t.check(a._aloft(u) and (int(a.vwp[u]) & 15) == Air.OP_PATROL, "without landing")
	k = steps_until(s, 60 * AD.TPS, func(): return (int(a.vwp[u]) >> 4) == Air.PH_LEG)
	t.check(k >= 0 and Air._tile(a, u) == pt, "and round again (%d ticks)" % k)
	a.fuel[u] = (Vessel.leg_len(pt, berth) + Air.RESERVE + 4) * Vehicles.BURN_AIR     # low on fuel
	k = steps_until(s, 120 * AD.TPS, func(): return int(a.vwp[u]) == 0)
	t.check(k >= 0 and not a._aloft(u) and a.state[u] != AD.St.FREE, "bingo ends the beat: it lands (%d ticks)" % k)
	t.check(Air._tile(a, u) == berth, "on its berth")

## Own foot squad of n riflemen at tile b + off (spread over the 3x3 round it). Returns [sq, rows].
static func men_at(a, fac: int, b: Vector2i, n: int) -> Array:
	var sq: int = a.squads.create(fac)
	var rows := PackedInt32Array()
	for i in n:
		var tx := b.x + (i % 3) - 1
		var ty := b.y + (i / 3) % 3 - 1
		rows.append(a.spawn("rifleman", fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq))
	return [sq, rows]

static func all_riding(a, rows: PackedInt32Array, c: int) -> bool:
	for v in rows:
		if int(a.ships.riding.get(v, -1)) != c:
			return false
	return true

static func none_riding(a, rows: PackedInt32Array) -> bool:
	for v in rows:
		if a.ships.riding.has(v):
			return false
	return true

func test_air_carry(t) -> void:
	var d := air_arena()
	if not ok(t, d):
		return
	var p := one_plane(t, d, "air_transport")
	if p.is_empty():
		return
	var s = p[0]
	var a = p[1]
	var u: int = p[2]
	var sq: int = p[3]
	var berth: Vector2i = p[4]
	var fac: int = a.faction[u]
	var far: Vector2i = s.transport.port(int(d[4])).berth
	t.check(int(AD.UNITS[a.kind[u]].get("carry", 0)) == 8, "an air transport carries 8")
	var A := men_at(a, fac, berth, 3)                              # fits: 3
	var Bg := men_at(a, fac, berth + Vector2i(1, 0), 6)            # 3 + 6 > 8: left behind whole
	var C := men_at(a, fac, berth + Vector2i(0, 1), 2)             # fits: 5
	var D := men_at(a, fac, berth + Vector2i(10, 0), 1)            # beyond PORT_R
	var E := men_at(a, fac, berth, 1)                              # E: one near, one far: not whole
	var e2: int = a.spawn("rifleman", fac, (berth.x + 12) * AD.SUB + AD.SUB / 2, berth.y * AD.SUB + AD.SUB / 2, int(E[0]))
	s.step()
	t.check(fly(s, sq, "base", far.x, far.y) == "", "the transport re-bases to the claim airport")
	t.check(all_riding(a, A[1], u) and all_riding(a, C[1], u), "squads A and C aboard (lowest id first, whole)")
	t.check(none_riding(a, Bg[1]) and none_riding(a, D[1]) and none_riding(a, E[1]) and not a.ships.riding.has(e2), "B (too big), D (too far), E (not whole) stay")
	t.check((a.ships.cargo.get(u, PackedInt32Array()) as PackedInt32Array).size() == 5, "5 aboard")
	for i in 3 * AD.TPS:
		s.step()
	var v0: int = A[1][0]
	t.check(int(a.tk[v0]) == int(a.tk[u]) and a.tk[u] != Defs.tkey(berth.x, berth.y), "riders go where it goes")
	var k := steps_until(s, 90 * AD.TPS, func(): return int(a.vwp[u]) == 0)
	t.check(k >= 0 and Air._tile(a, u) == far, "landed at the claim airport (%d ticks)" % k)
	t.check(none_riding(a, A[1]) and none_riding(a, C[1]) and not a.ships.cargo.has(u), "unloaded on landing")
	var near := true
	var both: PackedInt32Array = A[1]
	both = both.duplicate()
	both.append_array(C[1])
	for v in both:
		var tv := Vector2i(int(a.x[v]) >> 8, int(a.y[v]) >> 8)
		near = near and a.is_live(v) and absi(Defs.wrap_dx(tv.x, far.x)) <= 1 and absi(tv.y - far.y) <= 1 and a.state[v] != AD.St.GARRISON
	t.check(near, "set down on the berth and round it, on the map")
	# crash over open sea: fly them home again, put it over water far from land, tank dry
	a.fuel[u] = a.fuelmax[u]
	t.check(fly(s, sq, "base", berth.x, berth.y) == "", "back home with them")
	var aboard: PackedInt32Array = a.ships.cargo.get(u, PackedInt32Array())
	t.check(aboard.size() == 5, "the same 5 board again (%d)" % aboard.size())
	var sea := sea_tile(a, berth, false, fac)
	if sea.x < 0:
		# this arena has no open sea in reach: dig a patch of it (water out past SINK_WADE_R) 40 tiles east
		sea = Vector2i(posmod(berth.x + 40, Defs.WORLD_W), berth.y)
		var rr: int = Ships.SINK_WADE_R + 2
		for dy in range(-rr, rr + 1):
			for dx in range(-rr, rr + 1):
				a.los.world.tile(sea.x + dx, sea.y + dy)     # (load the chunk so set_tile edits the cached one)
				a.los.world.set_tile(sea.x + dx, sea.y + dy, T.WATER)
		a.los.begin_tick()
	t.check(a.los.tile(sea.x, sea.y) == T.WATER and Ships.dry_near(a.los, sea.x, sea.y, Ships.SINK_WADE_R, fac) < 0, "open sea at %s" % sea)
	var sx: int = sea.x * AD.SUB + AD.SUB / 2
	var sy: int = sea.y * AD.SUB + AD.SUB / 2
	a.x[u] = sx
	a.y[u] = sy
	a.gx[u] = sx
	a.gy[u] = sy
	a.spatial.move(u, sx, sy)
	a.tk[u] = Defs.tkey(sea.x, sea.y)
	a.cargo_follow(u)
	a.fuel[u] = 1
	k = steps_until(s, 10 * AD.TPS, func(): return not a.is_live(u))
	t.check(k >= 0, "it crashes (%d ticks)" % k)
	var lost := true
	for v in aboard:
		lost = lost and not a.is_live(v) and not a.ships.riding.has(v)
	t.check(lost and not a.ships.cargo.has(u), "over open sea its riders are lost")
