extends RefCounted
## navy-n14 (briefs/navy-n14.md). Pure sim tests, no nodes.
## a. Part craft rows (arms 28-34): present, tech-gated, priced; kit totals against the land vehicles; a family arms
##    shop (ArmsMarket) offers them only with the tech.
## b. ship_board {sq}: whole own squads within Ships.BOARD_R board a landing craft by places (foot 1, armored car / APC
##    4, light tank 6; heavy tank and SP gun never); refusals; an air transport never takes a vehicle; the Sim routes
##    it (another player's squad dropped, a refusal named); unload_at lands foot and vehicle riders on dry land.
## c. army_spawn of a plane kind parks it at the nearest own airport berth, or is refused.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const CA = preload("res://sim/army/commands_army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const ArmsMarket = preload("res://sim/army/arms_market.gd")
const Ships = preload("res://sim/army/ship.gd")
const TS = preload("res://tests/test_ships.gd")
const NC = preload("res://tests/test_navy_cmds.gd")
const TA = preload("res://tests/test_air.gd")
const TH = preload("res://tests/test_transport_hooks.gd")
const R = Defs.Res
const T = Defs.Terrain
const P := AD.Faction.PLAYER
const BX := 1200          # == TS.BX
const BY := 5200
const A = ArmsScr.Arms

class TechHost:
	var tech
	func am_has_tech(node: String) -> bool:
		return tech.unlocked(node)

# --- a. craft rows ----------------------------------------------------------------------------------------------------

## The navy/air part ids (28-34) in unit `kind`'s kit (ammo dropped).
static func _parts(kind: String) -> Array:
	return Array(AD.UNITS[AD.kind_index(kind)].kit).filter(func(k): return int(k) >= A.HULL_LIGHT)

## The craft row of `kind` making arms id `out` ({} = none).
static func _row(kind: String, out: int) -> Dictionary:
	for row in Defs.bdef(kind).get("crafts", []):
		if bool(row.get("arms", false)) and int(row.out) == out:
			return row
	return {}

## [STEEL, ENGINE, PARTS, ticks] summed over the rows making `items`.
static func _sum(items: Array) -> Array:
	var s := [0, 0, 0, 0]
	for it in items:
		var row := _row("vehicle_factory", int(it))
		if row.is_empty():
			row = _row("arms_factory", int(it))
		for pr in row.get("in", []):
			match int(pr[0]):
				R.STEEL: s[0] += int(pr[1])
				R.ENGINE: s[1] += int(pr[1])
				R.PARTS: s[2] += int(pr[1])
		s[3] += int(row.get("ticks", 0))
	return s

func test_n14_part_craft_rows(t) -> void:
	# [out, kind, tech, STEEL, ENGINE, PARTS, ticks]
	var want := [
		[A.HULL_LIGHT, "vehicle_factory", "naval_yards", 10, 0, 2, 2400],
		[A.ENGINE_MARINE, "vehicle_factory", "naval_yards", 2, 1, 2, 1200],
		[A.HULL_HEAVY, "vehicle_factory", "shipbuilding_heavy", 60, 1, 12, 9000],
		[A.NAVAL_GUN, "arms_factory", "shipbuilding_heavy", 15, 0, 6, 2700],
		[A.AIRFRAME, "vehicle_factory", "aviation", 18, 0, 4, 3000],
		[A.AERO_ENGINE, "vehicle_factory", "aviation", 6, 1, 4, 2400],
		[A.BOMB_RACK, "arms_factory", "radar_aa", 4, 0, 2, 900]]
	for w in want:
		var row := _row(String(w[1]), int(w[0]))
		t.check(not row.is_empty(), "%s crafts arms %d" % [w[1], int(w[0])])
		if row.is_empty():
			continue
		t.check(String(row.tech) == String(w[2]) and int(row.n) == 1, "arms %d gated on %s" % [int(w[0]), w[2]])
		t.check(not Tech.new().node(String(row.tech)).is_empty(), "arms %d: tech %s exists" % [int(w[0]), row.tech])
		var s := _sum([w[0]])
		t.check(s == [w[3], w[4], w[5], w[6]], "arms %d priced %s" % [int(w[0]), s])
	t.check(_row("arms_factory", A.HULL_LIGHT).is_empty() and _row("vehicle_factory", A.NAVAL_GUN).is_empty(),
		"each part has one shop")
	t.check(Defs.bdef("arms_factory").get("crafts", []).size() > 0, "arms factory crafts")
	# kit totals: a patrol boat == an armored car, a fighter == a light tank, a destroyer above a heavy tank
	var car := _sum([A.ARMORED_CAR])
	var lt := _sum([A.LIGHT_TANK])
	var ht := _sum([A.HEAVY_TANK])
	var boat := _sum(_parts("patrol_boat"))
	var ftr := _sum(_parts("fighter"))
	var dd := _sum(_parts("destroyer"))
	t.check(boat == car and boat == [12, 1, 4, 3600], "patrol boat kit %s == armored car %s" % [boat, car])
	t.check(ftr == lt and ftr == [24, 1, 8, 5400], "fighter kit %s == light tank %s" % [ftr, lt])
	t.check(dd[0] > ht[0] and dd[2] > ht[2] and dd[3] > ht[3], "destroyer kit %s above the heavy tank %s" % [dd, ht])
	# a family arms shop: the part rows only with the tech
	var h := TechHost.new()
	h.tech = Tech.new()
	var am = ArmsMarket.new(h)
	t.check(am._row_for("vehicle_factory", A.HULL_LIGHT).is_empty(), "no hull without Naval yards")
	h.tech.done["naval_yards"] = true
	t.check(not am._row_for("vehicle_factory", A.HULL_LIGHT).is_empty(), "a family vehicle factory crafts hulls with Naval yards")
	t.check(am._row_for("vehicle_factory", A.AIRFRAME).is_empty(), "but no airframe without Aviation")
	h.tech.done["aviation"] = true
	t.check(not am._row_for("vehicle_factory", A.AIRFRAME).is_empty(), "airframes with Aviation")
	t.check(am._row_for("arms_factory", A.BOMB_RACK).is_empty(), "no bomb rack without Radar and AA")

# --- b. ship_board ----------------------------------------------------------------------------------------------------

## A lake arena with a landing craft at (BX-15, BY+5) in squad csq. Returns [a, csq, c].
static func _lc() -> Array:
	var a = TS._arena()
	var csq: int = a.squads.create(P)
	var c: int = a.spawn_ship("landing_craft", P, BX - 15, BY + 5, csq)
	return [a, csq, c]

## A new squad of `n` x `kind` on the shore row BY+7 from x = BX-15+dx0 (one per tile).
static func _squad(a, kind: String, n: int, dx0: int = -1, fac: int = P) -> int:
	var sq: int = a.squads.create(fac)
	for i in n:
		TS._put(a, kind, fac, BX - 15 + dx0 + i, BY + 7, sq)
	return sq

func test_n14_ship_board_foot_and_vehicles(t) -> void:
	var L := _lc()
	var a = L[0]
	var csq: int = L[1]
	var c: int = L[2]
	var men := _squad(a, "rifleman", 3)
	var car := _squad(a, "armored_car", 1, 2)
	var tank := _squad(a, "light_tank", 1, -2)
	t.check(a.places(a.squads.members[car][0]) == 4 and a.places(a.squads.members[tank][0]) == 6
		and a.places(a.squads.members[men][0]) == 1 and a.places(c) == 0, "places: car 4, light tank 6, rifleman 1, a ship 0")
	var e: String = a.apply_command(TS._json(CA.ship_board(0, csq)))
	t.check(e == "", "ship_board taken: '%s'" % e)
	# ascending squad id: men (3) + car (4) = 7 of 12; the light tank (6) no longer fits whole
	var cargo: PackedInt32Array = a.ships.cargo.get(c, PackedInt32Array())
	t.check(cargo.size() == 4 and a.held_places(c) == 7, "3 men + the car aboard: %d rows, %d places" % [cargo.size(), a.held_places(c)])
	var tu: int = a.squads.members[tank][0]
	t.check(not a.ships.riding.has(tu) and a.state[tu] != AD.St.GARRISON, "the light tank stays ashore (6 > 5 free)")
	var e2: String = a.apply_command(CA.ship_board(0, csq))
	t.check(e2 == a.E_BOARD_FULL % [7, 12], "full: '%s'" % e2)
	# unload_at: foot and the car land on dry ground, back to soldiers
	t.check(a.apply_command(TS._json(CA.unload_at(0, csq, TS.BEACH.x, TS.BEACH.y))) == "", "unload_at taken")
	var landed := -1
	for i in 1200:
		a.tick(null)
		if not a.ships.cargo.has(c):
			landed = i
			break
	t.check(landed > 0, "beached and unloaded (tick %d)" % landed)
	for v in cargo:
		var vt := NC._tile(a, v)
		t.check(a.los.tile(vt.x, vt.y) != T.WATER and a.state[v] != AD.St.GARRISON and a.wet[v] == 0
			and absi(vt.x - TS.BEACH.x) <= 2 and absi(vt.y - TS.BEACH.y) <= 2,
			"rider %d (%s) ashore beside the beach (%s)" % [v, AD.UNITS[a.kind[v]].id, vt - Vector2i(BX, BY)])
	t.check(a.ships.riding.is_empty(), "nobody left aboard")
	var cu: int = a.squads.members[car][0]
	for i in 30:
		a.tick(null)
	t.check(a.is_live(cu) and a.state[cu] != AD.St.GARRISON, "the car is a vehicle on land again")

func test_n14_ship_board_light_tank_and_too_big(t) -> void:
	var L := _lc()
	var a = L[0]
	var csq: int = L[1]
	var c: int = L[2]
	_squad(a, "light_tank", 2, -1)          # 12 places: exactly full
	t.check(a.apply_command(CA.ship_board(0, csq)) == "", "two light tanks board")
	t.check(a.held_places(c) == 12 and a.ships.cargo[c].size() == 2, "12 of 12")
	var L2 := _lc()
	var b = L2[0]
	var bsq: int = L2[1]
	_squad(b, "heavy_tank", 1)
	_squad(b, "sp_artillery", 1, 1)
	var e: String = b.apply_command(CA.ship_board(0, bsq))
	t.check(e == b.E_BOARD_NONE % Ships.BOARD_R, "heavy tank and SP gun never board: '%s'" % e)
	t.check(not b.ships.cargo.has(L2[2]), "nothing aboard")
	# a squad partly out of reach does not board at all (whole squads only)
	var L3 := _lc()
	var d = L3[0]
	var dsq: int = L3[1]
	var split: int = _squad(d, "rifleman", 2)
	TS._put(d, "rifleman", P, BX - 15, BY + 14, split)
	t.check(d.apply_command(CA.ship_board(0, dsq)) == d.E_BOARD_NONE % Ships.BOARD_R, "a squad with a man 9 tiles off stays")

func test_n14_ship_board_refusals(t) -> void:
	var L := _lc()
	var a = L[0]
	var csq: int = L[1]
	t.check(a.apply_command(CA.ship_board(0, 4000)) == "no such squad", "no such squad")
	t.check(CA.validate({"type": "ship_board", "tick": 0}) != "", "no sq: refused by validate ('%s')" % CA.validate({"type": "ship_board", "tick": 0}))
	t.check(CA.validate(CA.ship_board(0, csq)) == "", "valid")
	var psq: int = a.squads.create(P)
	a.spawn_ship("patrol_boat", P, BX - 18, BY - 4, psq)
	t.check(a.apply_command(CA.ship_board(0, psq)) == a.E_BOARD_NO_LC, "a patrol boat takes nobody")
	t.check(a.apply_command(CA.ship_board(0, csq)) == a.E_BOARD_NONE % Ships.BOARD_R, "nobody near")
	_squad(a, "rifleman", 2, -1, AD.Faction.BANDIT)
	t.check(a.apply_command(CA.ship_board(0, csq)) == a.E_BOARD_NONE % Ships.BOARD_R, "another faction's men never board")
	var far: int = a.squads.create(P)
	for i in 2:
		TS._put(a, "rifleman", P, BX - 15 + i, BY + 17, far)
	t.check(a.apply_command(CA.ship_board(0, csq)) == a.E_BOARD_NONE % Ships.BOARD_R, "too far")
	# an air transport (no F_LANDING) never takes a vehicle; foot still boards it
	var tsq: int = a.squads.create(P)
	var pl: int = TS._put(a, "air_transport", P, BX + 5, BY + 12, tsq)
	var car: int = a.squads.create(P)
	TS._put(a, "armored_car", P, BX + 6, BY + 12, car)
	var foot: int = a.squads.create(P)
	TS._put(a, "rifleman", P, BX + 4, BY + 12, foot)
	t.check(a.board(pl, car) == 0, "an air transport takes no armored car")
	t.check(a.board(pl, foot) == 1, "but a rifleman")
	t.check(a.apply_command(CA.ship_board(0, tsq)) == a.E_BOARD_NO_LC, "ship_board on a plane squad: no landing craft")

## The Sim routes ship_board: another player's squad dropped unheard, the sender's own refusal named in an event.
func test_n14_ship_board_sim_route(t) -> void:
	var s = TH.arena()[0]
	var army = s.army
	var mine: int = army.squads.create(AD.player_faction(0))
	var theirs: int = army.squads.create(AD.player_faction(1))
	var cm: Dictionary = Commands.ship_board(0, mine)
	var ct: Dictionary = Commands.ship_board(0, theirs)
	cm["by"] = 0
	ct["by"] = 0
	NC._now(s, [ct])
	t.check(s.events.is_empty(), "another player's squad: dropped: %s" % [s.events])
	NC._now(s, [cm])
	t.check(NC._ev(s, "Can't order that", army.E_BOARD_NO_LC), "own squad heard and refused: %s" % [s.events])
	t.check(Commands.SCOPE.get("ship_board", -1) == Commands.PLAYER, "PLAYER scope")
	t.check(CA.TYPES[CA.TYPES.size() - 1] == "ship_board", "appended last")

# --- c. plane army_spawn ----------------------------------------------------------------------------------------------

func test_n14_plane_spawn_parks_at_airport(t) -> void:
	var d: Array = TA.air_arena()
	if not TA.ok(t, d):
		return
	var s = d[0]
	var h: Vector2i = d[2]
	var ph: int = d[3]
	var pc: int = d[4]
	var f := AD.player_faction(0)
	NC._now(s, [CA.army_spawn(0, "fighter", f, h.x + 80, h.y - 20, 2)])
	var rows: Array = TA.rows_of(s, "fighter")
	t.check(rows.size() == 2, "two fighters spawned: %d (%s)" % [rows.size(), s.events])
	var tr = s.transport
	for u in rows:
		var bt: Vector2i = tr.ports[pc].berth
		t.check(int(s.army.base[u]) == pc and (s.army.flags[u] & AD.F_AIRBORNE) == 0 and s.army.vwp[u] == 0,
			"fighter %d based at the nearest airport (claim %d), parked" % [u, pc])
		t.check(NC._tile(s.army, u) == bt, "fighter %d on the berth tile" % u)
	NC._now(s, [CA.army_spawn(0, "bomber", f, h.x + 20, h.y - 30, 1)])
	var b: Array = TA.rows_of(s, "bomber")
	t.check(b.size() == 1 and int(s.army.base[b[0]]) == ph, "a bomber near home parks at the home airport %d" % ph)
	# the claim airport has 1 berth left: 2 scouts spawned beside it go to the nearest airport with 2 free (home)
	NC._now(s, [CA.army_spawn(0, "scout_plane", f, h.x + 80, h.y - 20, 2)])
	var sc: Array = TA.rows_of(s, "scout_plane")
	t.check(sc.size() == 2 and int(s.army.base[sc[0]]) == ph, "claim airport too full for 2: home takes them (%s)" % [s.events])
	# refusals: all berths gone, an NPC faction, a world without airports
	NC._now(s, [CA.army_spawn(0, "fighter", f, h.x, h.y, 2)])    # home 3 of 3, claim 2 of 3: no airport has 2 free
	t.check(NC._ev(s, "Can't order that", s.army.E_SPAWN_PLANE_PORT % 2), "no 2 free berths: refused (%s)" % [s.events])
	t.check(TA.rows_of(s, "fighter").size() == 2, "no fighter added")
	NC._now(s, [CA.army_spawn(0, "fighter", AD.Faction.BANDIT, h.x, h.y, 1)])
	t.check(NC._ev(s, "Can't order that", s.army.E_SPAWN_PLANE_NPC), "NPC faction refused (%s)" % [s.events])
	var s2 = TH.arena()[0]
	NC._now(s2, [CA.army_spawn(0, "fighter", f, 10, 10, 1)])
	t.check(NC._ev(s2, "Can't order that", s2.army.E_SPAWN_PLANE_PORT % 1), "no airport: refused (%s)" % [s2.events])
	t.check(TA.rows_of(s2, "fighter").is_empty(), "nothing spawned")
	# a land unit army_spawn is untouched by the plane path
	t.check(not CA.spawns_plane(CA.army_spawn(0, "rifleman", f, 1, 1)) and CA.spawns_plane(CA.army_spawn(0, "fighter", f, 1, 1)),
		"spawns_plane names only plane kinds")
