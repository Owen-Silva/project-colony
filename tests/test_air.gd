extends RefCounted
## Navy N3: the air force sim core (briefs/navy-n3.md). Pure sim tests, no nodes.
## 1 recruit: a plane trains at a finished own airport (parked on the runway's far end) and is refused at a dock, at
##   an unfinished airport, and at no building, with navy-n5's E_PORT texts.
## 2 the base column: set at recruit, hashed only on rows with one, saved; an old save loads 0.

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
