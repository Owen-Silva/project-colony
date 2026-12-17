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

static func rec(s, bid: int, cls: String, n: int = 1) -> String:
	return ColonyArmy.recruit(s.players[0].colony, s.army, 0, bid, cls, n, s.tick)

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
			before[w] = true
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
		if a.state[w] != AD.St.FREE and not before.has(w):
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
