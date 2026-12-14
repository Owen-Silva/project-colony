extends RefCounted
## Water route tests (v0.2.2 transport, lane v022-tr-water): sim/transport/water_route.gd on painted arenas (grass
## boxes with water painted inside, so generated water never joins): a winding river, a lake with an island, a coast
## with a peninsula, split lakes (R_NO_WATER), too long (R_FAR: straight and a U-bend the planner must prune), a
## 1-wide river and a 1-wide neck (ship R_NODRAFT, barge ok), deep ocean on a gen 2 world (barge R_NODRAFT, ship ok),
## the x-wrap seam, tampered waypoints, a bridge deck (R_BLOCKED + bridge text, then removed), the component cache
## after set_tile water -> land -> water (and a load), identical results for every slicing (units 1 / 7 / 64,
## unlimited, step(2000 us), cold or warm cache), the reason texts, and parity with the round 1 module
## (tests/ref/water_route_v1.gd: plan / validate / component_of / texts on random arenas, gen 1 and gen 2, across
## the x seam, with decks and too-long limits). "WATER ..." lines print route sizes and work.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

const GRASS := Defs.Terrain.GRASS
const WATER := Defs.Terrain.WATER
const GRAVEL := Defs.Terrain.GRAVEL
const BARGE := 400
const SHIP := 3000

# --- helpers ------------------------------------------------------------------------------------------

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.set_tile(Defs.wrap_x(x), y, terr)

## Runs a planner to the end with step_units(n); n = 0: plan() (unlimited).
static func run(w, a: Vector2i, b: Vector2i, deep: bool, mx: int, n: int = 0):
	if n == 0:
		return WaterRoute.plan(w, a, b, deep, mx)
	var p = WaterRoute.new(w, a, b, deep, mx)
	var guard := 0
	while not p.step_units(n):
		guard += 1
		if guard > 4000000:
			break
	return p

## The deck table the planner reads: world.decks when the bridges lane is in, else a world meta stand-in.
static func decks_of(w) -> Dictionary:
	var d = w.get("decks")
	if d is Dictionary:
		return d
	if not w.has_meta("decks"):
		w.set_meta("decks", {})
	return w.get_meta("decks")

## A found route keeps the seam: done, R_NONE, ends = from / to, validate passes, every leg tile water, length.
static func route_ok(t, w, p, a: Vector2i, b: Vector2i, deep: bool, mx: int, tag: String) -> bool:
	var ok := true
	if not p.done or p.reason != WaterRoute.R_NONE:
		t.check(false, "%s: done %s reason %d (want a route)" % [tag, p.done, p.reason])
		return false
	var r: Array = p.result
	if r.size() < 2:
		t.check(false, "%s: result size %d" % [tag, r.size()])
		return false
	if r[0] != a or r[r.size() - 1] != b:
		t.check(false, "%s: ends %s .. %s, want %s .. %s" % [tag, r[0], r[r.size() - 1], a, b])
		ok = false
	var v := WaterRoute.validate(w, r, deep, mx)
	if v != WaterRoute.R_NONE:
		t.check(false, "%s: validate %d at %s" % [tag, v, WaterRoute.last_bad])
		ok = false
	var peeks := WaterRoute.last_peeks
	for k: int in WaterRoute.tiles_of(r):
		if w.terrain_peek(k % Defs.WORLD_W, k / Defs.WORLD_W) != WATER:
			t.check(false, "%s: leg tile %s not water" % [tag, Defs.key_tile(k)])
			ok = false
			break
	var n := WaterRoute.length_of(w, r)
	if n <= 0 or n > mx:
		t.check(false, "%s: length %d (max %d)" % [tag, n, mx])
		ok = false
	print("WATER %s: pts %d, length %d, peeks %d, units %d, coarse %d, fine %d" % [tag, r.size(), n, peeks,
		p.units, p.cpops, p.fpops])
	return ok

static func want(t, p, code: int, tag: String) -> void:
	t.check(p.done and p.reason == code and p.result.is_empty(),
		"%s: done %s reason %d result %d pts (want reason %d, empty)" % [tag, p.done, p.reason, p.result.size(), code])

# --- arenas (gen 1 world; each test its own world) ------------------------------------------------------

## Winding 3-wide river (east, south, east), ~270 tiles.
static func river_world() -> Array:
	var w = World.new(7)
	paint(w, 1000, 4000, 1200, 4110, GRASS)
	paint(w, 1010, 4010, 1100, 4012, WATER)
	paint(w, 1098, 4010, 1100, 4100, WATER)
	paint(w, 1098, 4098, 1190, 4100, WATER)
	return [w, Vector2i(1012, 4011), Vector2i(1188, 4099)]

## Coast: open water with a ragged shore and a peninsula reaching almost to the south edge.
static func coast_world() -> Array:
	var w = World.new(11)
	paint(w, 1500, 3990, 1640, 4090, GRASS)
	paint(w, 1505, 4030, 1635, 4085, WATER)
	paint(w, 1520, 4030, 1530, 4034, GRASS)
	paint(w, 1600, 4030, 1604, 4036, GRASS)
	paint(w, 1560, 4030, 1575, 4078, GRASS)
	return [w, Vector2i(1510, 4032), Vector2i(1630, 4032)]

# --- routes found -------------------------------------------------------------------------------------

func test_water_route_river(t) -> void:
	var a: Array = river_world()
	var w = a[0]
	route_ok(t, w, run(w, a[1], a[2], false, BARGE), a[1], a[2], false, BARGE, "river barge")
	route_ok(t, w, run(w, a[1], a[2], true, SHIP), a[1], a[2], true, SHIP, "river ship")
	# the straight line cuts the bend: validate refuses it, the planner's route does not
	t.check(WaterRoute.validate(w, [a[1], a[2]], false, BARGE) == WaterRoute.R_BLOCKED, "straight across the bend")
	t.check(WaterRoute.component_of(w, a[1]) == WaterRoute.component_of(w, a[2]) and
		WaterRoute.component_of(w, a[1]) >= 0, "river: one body")
	t.check(WaterRoute.component_of(w, Vector2i(1050, 4050)) == -1, "land: component -1")

func test_water_route_lake_island(t) -> void:
	var w = World.new(9)
	paint(w, 1300, 3990, 1400, 4060, GRASS)
	paint(w, 1310, 4000, 1390, 4050, WATER)
	paint(w, 1340, 4010, 1360, 4040, GRASS)
	var a := Vector2i(1315, 4025)
	var b := Vector2i(1385, 4025)
	var p = run(w, a, b, false, BARGE)
	if route_ok(t, w, p, a, b, false, BARGE, "lake barge"):
		t.check(WaterRoute.length_of(w, p.result) >= 72, "lake: goes round the island (%d)" % WaterRoute.length_of(w, p.result))
	route_ok(t, w, run(w, a, b, true, SHIP), a, b, true, SHIP, "lake ship")

func test_water_route_coast(t) -> void:
	var c: Array = coast_world()
	var w = c[0]
	var p = run(w, c[1], c[2], false, BARGE)
	if route_ok(t, w, p, c[1], c[2], false, BARGE, "coast barge"):
		var deepest := 0
		for v in p.result:
			deepest = maxi(deepest, v.y)
		t.check(deepest >= 4079, "coast: rounds the peninsula tip (deepest y %d)" % deepest)
	route_ok(t, w, run(w, c[1], c[2], true, SHIP), c[1], c[2], true, SHIP, "coast ship")
	# the berth tiles in the bay corners next to the shore bumps
	var d := Vector2i(1532, 4031)
	route_ok(t, w, run(w, d, c[2], false, BARGE), d, c[2], false, BARGE, "coast bump barge")

# --- refusals -----------------------------------------------------------------------------------------

func test_water_route_split_lakes(t) -> void:
	var w = World.new(13)
	paint(w, 1700, 3990, 1800, 4030, GRASS)
	paint(w, 1705, 3995, 1745, 4025, WATER)
	paint(w, 1748, 3995, 1795, 4025, WATER)
	var a := Vector2i(1710, 4010)
	var b := Vector2i(1790, 4010)
	t.check(WaterRoute.component_of(w, a) != WaterRoute.component_of(w, b), "split: two bodies")
	want(t, run(w, a, b, false, BARGE), WaterRoute.R_NO_WATER, "split barge")
	want(t, run(w, a, b, true, SHIP), WaterRoute.R_NO_WATER, "split ship")
	t.check(WaterRoute.validate(w, [a, b], false, BARGE) == WaterRoute.R_BLOCKED, "split: straight leg blocked")
	t.check(WaterRoute.last_bad.x == 1746 or WaterRoute.last_bad.x == 1747, "split: first bad %s" % WaterRoute.last_bad)
	want(t, run(w, a, Vector2i(1746, 4010), false, BARGE), WaterRoute.R_NO_WATER, "berth on land")

func test_water_route_too_long(t) -> void:
	var w = World.new(17)
	# straight 600-tile river
	paint(w, 2000, 3990, 2610, 4000, GRASS)
	paint(w, 2003, 3994, 2605, 3996, WATER)
	var a := Vector2i(2004, 3995)
	var b := Vector2i(2604, 3995)
	want(t, run(w, a, b, false, BARGE), WaterRoute.R_FAR, "600 barge")
	var p = run(w, a, b, true, SHIP)
	if route_ok(t, w, p, a, b, true, SHIP, "600 ship"):
		t.check(WaterRoute.validate(w, p.result, false, BARGE) == WaterRoute.R_FAR, "600: validate R_FAR for a barge")
	# a U-bend: the ends are 20 tiles apart but the water runs ~500 tiles
	paint(w, 2000, 4100, 2300, 4140, GRASS)
	paint(w, 2003, 4105, 2253, 4107, WATER)
	paint(w, 2003, 4125, 2253, 4127, WATER)
	paint(w, 2251, 4105, 2253, 4127, WATER)
	var c := Vector2i(2004, 4106)
	var d := Vector2i(2004, 4126)
	var q = run(w, c, d, false, BARGE)
	want(t, q, WaterRoute.R_FAR, "U barge")
	print("WATER U barge refused: units %d, coarse %d, fine %d" % [q.units, q.cpops, q.fpops])
	route_ok(t, w, run(w, c, d, false, 600), c, d, false, 600, "U barge 600")
	route_ok(t, w, run(w, c, d, true, SHIP), c, d, true, SHIP, "U ship")

func test_water_route_narrow(t) -> void:
	var w = World.new(19)
	paint(w, 2700, 3990, 2800, 4030, GRASS)
	paint(w, 2705, 4000, 2795, 4000, WATER)           # 1 wide all the way
	paint(w, 2705, 4020, 2795, 4022, WATER)           # 3 wide with a 1-wide neck
	paint(w, 2745, 4020, 2755, 4020, GRASS)
	paint(w, 2745, 4022, 2755, 4022, GRASS)
	var a := Vector2i(2706, 4000)
	var b := Vector2i(2794, 4000)
	var p = run(w, a, b, false, BARGE)
	route_ok(t, w, p, a, b, false, BARGE, "1-wide barge")
	want(t, run(w, a, b, true, SHIP), WaterRoute.R_NODRAFT, "1-wide ship")
	if p.reason == WaterRoute.R_NONE:
		t.check(WaterRoute.validate(w, p.result, true, SHIP) == WaterRoute.R_NODRAFT, "1-wide: validate ship R_NODRAFT")
	var c := Vector2i(2707, 4021)
	var d := Vector2i(2793, 4021)
	route_ok(t, w, run(w, c, d, false, BARGE), c, d, false, BARGE, "neck barge")
	want(t, run(w, c, d, true, SHIP), WaterRoute.R_NODRAFT, "neck ship")

## Deep water exists on gen 2 worlds only: paint a lake inside a 64-tile ocean cell whose 4 continent nodes are all
## deep (every tile there is deep), and one inside an all-land cell (shallow).
func test_water_route_deep(t) -> void:
	var w = World.new(20261213, 2)
	var deep := Vector2i(-1, -1)
	var land := Vector2i(-1, -1)
	for j: int in range(48, 112):
		for i: int in range(0, WorldGen.OC_NX, 3):
			var lo: int = mini(mini(w.gen._onode_m(i, j), w.gen._onode_m(i + 1, j)),
				mini(w.gen._onode_m(i, j + 1), w.gen._onode_m(i + 1, j + 1)))
			var hi: int = maxi(maxi(w.gen._onode_m(i, j), w.gen._onode_m(i + 1, j)),
				maxi(w.gen._onode_m(i, j + 1), w.gen._onode_m(i + 1, j + 1)))
			if deep.x < 0 and hi < WorldGen.OC_DEEP - 2000:
				deep = Vector2i(i * 64, j * 64)
			if land.x < 0 and lo > WorldGen.OC_SEA + 2000:
				land = Vector2i(i * 64, j * 64)
		if deep.x >= 0 and land.x >= 0:
			break
	t.check(deep.x >= 0 and land.x >= 0, "gen 2: found a deep cell %s and a land cell %s" % [deep, land])
	if deep.x < 0 or land.x < 0:
		return
	for o: Vector2i in [deep, land]:
		paint(w, o.x + 2, o.y + 2, o.x + 61, o.y + 61, GRASS)
		paint(w, o.x + 6, o.y + 20, o.x + 57, o.y + 40, WATER)
	var a := deep + Vector2i(8, 30)
	var b := deep + Vector2i(55, 30)
	t.check(WaterRoute.is_deep(w, a.x, a.y) and not WaterRoute.is_deep(w, land.x + 8, land.y + 30), "deep mask")
	want(t, run(w, a, b, false, BARGE), WaterRoute.R_NODRAFT, "deep barge")
	var p = run(w, a, b, true, SHIP)
	if route_ok(t, w, p, a, b, true, SHIP, "deep ship"):
		t.check(WaterRoute.validate(w, p.result, false, BARGE) == WaterRoute.R_NODRAFT, "deep: validate barge R_NODRAFT")
	var c := land + Vector2i(8, 30)
	var d := land + Vector2i(55, 30)
	route_ok(t, w, run(w, c, d, false, BARGE), c, d, false, BARGE, "gen2 shallow barge")
	# gen 1 has no deep water at all
	t.check(not WaterRoute.is_deep(World.new(7), a.x, a.y), "gen 1: never deep")

# --- wrap, tampering, decks, cache ----------------------------------------------------------------------

func test_water_route_wrap(t) -> void:
	var w = World.new(23)
	paint(w, -60, 4200, 60, 4210, GRASS)
	paint(w, -56, 4204, 56, 4206, WATER)
	var a := Vector2i(Defs.WORLD_W - 50, 4205)
	var b := Vector2i(50, 4205)
	var p = run(w, a, b, false, BARGE)
	if route_ok(t, w, p, a, b, false, BARGE, "wrap barge"):
		t.check(WaterRoute.length_of(w, p.result) <= 110, "wrap: the short way (%d)" % WaterRoute.length_of(w, p.result))
	var q = run(w, b, a, true, SHIP)
	route_ok(t, w, q, b, a, true, SHIP, "wrap ship back")
	t.check(WaterRoute.length_of(w, [Vector2i(Defs.WORLD_W - 5, 10), Vector2i(5, 10)]) == 10, "length_of wraps")
	t.check(WaterRoute.length_of(w, [Vector2i(0, 0), Vector2i(3, 4), Vector2i(3, 5)]) == 6, "length_of 3-4-5 + 1")
	t.check(WaterRoute.length_of(w, [Vector2i(0, 0), Vector2i(1, 1)]) == 2, "length_of rounds up")
	t.check(WaterRoute.component_of(w, a) == WaterRoute.component_of(w, b), "wrap: one body")

func test_water_route_tampered(t) -> void:
	var r: Array = river_world()
	var w = r[0]
	var a: Vector2i = r[1]
	var b: Vector2i = r[2]
	var p = run(w, a, b, false, BARGE)
	if not route_ok(t, w, p, a, b, false, BARGE, "tamper base"):
		return
	var good: Array = p.result
	var T := WaterRoute.R_TAMPERED
	t.check(WaterRoute.validate(w, [], false, BARGE) == T, "empty list")
	t.check(WaterRoute.validate(w, [a], false, BARGE) == T, "one point")
	t.check(WaterRoute.validate(w, [a, a, b], false, BARGE) == T, "repeated point")
	t.check(WaterRoute.validate(w, [a, "x"], false, BARGE) == T, "not a Vector2i")
	t.check(WaterRoute.validate(w, [a, Vector2(1012, 4012)], false, BARGE) == T, "a Vector2")
	t.check(WaterRoute.validate(w, [a, Vector2i(-1, 4011)], false, BARGE) == T, "x off the map")
	t.check(WaterRoute.validate(w, [a, Vector2i(Defs.WORLD_W, 4011)], false, BARGE) == T, "x = WORLD_W")
	t.check(WaterRoute.validate(w, [Vector2i(5, -1), a], false, BARGE) == T, "y off the map")
	var many: Array = []
	for i: int in WaterRoute.MAX_PTS + 1:
		many.append(Vector2i(1011 + (i & 1), 4011))
	t.check(WaterRoute.validate(w, many, false, 1 << 20) == T, "too many points")
	# a leg through land: an inner waypoint dragged onto the bank
	var bent := good.duplicate()
	bent.insert(1, Vector2i(1050, 4030))
	t.check(WaterRoute.validate(w, bent, false, BARGE) == WaterRoute.R_BLOCKED, "leg through land")
	t.check(not WaterRoute.last_deck, "land is not a deck")
	# a jump: a waypoint far away (over the limit before any tile is read)
	var jump := good.duplicate()
	jump.insert(1, Vector2i(1012, 4011 + 3000))
	t.check(WaterRoute.validate(w, jump, false, BARGE) == WaterRoute.R_FAR, "jump: R_FAR")
	t.check(WaterRoute.last_peeks == 0, "jump: refused before reading tiles (%d peeks)" % WaterRoute.last_peeks)
	# a short jump into other water (generated water outside the arena is not reachable without crossing land)
	var hop := good.duplicate()
	hop[hop.size() - 1] = Vector2i(1188, 4105)
	t.check(WaterRoute.validate(w, hop, false, BARGE) == WaterRoute.R_BLOCKED, "end moved onto land")
	# planner input refusals
	want(t, run(w, a, a, false, BARGE), WaterRoute.R_TAMPERED, "from == to")
	want(t, run(w, a, Vector2i(5, -3), false, BARGE), WaterRoute.R_TAMPERED, "to off the map")

func test_water_route_deck(t) -> void:
	var w = World.new(29)
	paint(w, 2900, 3990, 3000, 4010, GRASS)
	paint(w, 2903, 3998, 2997, 4000, WATER)
	var a := Vector2i(2905, 3999)
	var b := Vector2i(2995, 3999)
	var p = run(w, a, b, false, BARGE)
	if not route_ok(t, w, p, a, b, false, BARGE, "deck before"):
		return
	var old: Array = p.result
	var d := decks_of(w)
	for y: int in range(3998, 4001):
		w.set_tile(2950, y, GRAVEL)
		d[Defs.tkey(2950, y)] = 1
	var q = run(w, a, b, false, BARGE)
	want(t, q, WaterRoute.R_BLOCKED, "deck planner")
	t.check(q.deck, "deck planner: deck flag")
	var txt := WaterRoute.reason_text(q.reason, false, BARGE, q.deck)
	t.check(txt == "Route blocked (a bridge crosses the river here)", "deck text: " + txt)
	t.check(WaterRoute.validate(w, old, false, BARGE) == WaterRoute.R_BLOCKED, "deck: old route refused")
	t.check(WaterRoute.last_deck and WaterRoute.last_bad.x == 2950, "deck: last_deck at %s" % WaterRoute.last_bad)
	t.check(WaterRoute.component_of(w, a) != WaterRoute.component_of(w, b), "deck splits the river")
	# a plain land wall is no bridge
	w.set_tile(2930, 3998, GRASS)
	w.set_tile(2930, 3999, GRASS)
	w.set_tile(2930, 4000, GRASS)
	var g = run(w, a, Vector2i(2940, 3999), false, BARGE)
	want(t, g, WaterRoute.R_NO_WATER, "wall: no water")
	t.check(not g.deck, "wall: no deck flag")
	paint(w, 2930, 3998, 2930, 4000, WATER)
	# the deck destroyed: back to water, the route is open again
	for y: int in range(3998, 4001):
		w.set_tile(2950, y, WATER)
		d.erase(Defs.tkey(2950, y))
	route_ok(t, w, run(w, a, b, false, BARGE), a, b, false, BARGE, "deck removed")
	t.check(WaterRoute.validate(w, old, false, BARGE) == WaterRoute.R_NONE, "deck removed: old route valid")

func test_water_route_cache(t) -> void:
	var w = World.new(31)
	paint(w, 3100, 3990, 3200, 4030, GRASS)
	paint(w, 3105, 3995, 3195, 4025, WATER)
	var a := Vector2i(3110, 4010)
	var b := Vector2i(3190, 4010)
	var c = WaterRoute._cache_of(w)
	var ia := WaterRoute.component_of(w, a)
	t.check(ia >= 0 and ia == WaterRoute.component_of(w, b), "one lake")
	var v0: int = c.water_ver
	# an edit that is not water (same chunk as the lake): records kept
	w.set_tile(3120, 3992, Defs.Terrain.FOREST)
	t.check(WaterRoute.component_of(w, a) == ia and c.water_ver == v0, "forest edit: same id, water_ver %d -> %d" % [v0, c.water_ver])
	# water -> land: a wall splits the lake
	paint(w, 3150, 3995, 3150, 4025, GRASS)
	var ja := WaterRoute.component_of(w, a)
	var jb := WaterRoute.component_of(w, b)
	t.check(ja >= 0 and jb >= 0 and ja != jb, "wall: two bodies (%d, %d)" % [ja, jb])
	t.check(c.water_ver > v0, "wall: water_ver moved")
	want(t, run(w, a, b, false, BARGE), WaterRoute.R_NO_WATER, "wall planner")
	t.check(WaterRoute.component_of(w, Vector2i(3150, 4010)) == -1, "wall tile: -1")
	# land -> water: one lake again (same canonical id as before)
	paint(w, 3150, 3995, 3150, 4025, WATER)
	t.check(WaterRoute.component_of(w, b) == WaterRoute.component_of(w, a), "reopened: one body")
	t.check(WaterRoute.component_of(w, a) == ia, "reopened: the canonical id is back (%d vs %d)" % [WaterRoute.component_of(w, a), ia])
	route_ok(t, w, run(w, a, b, false, BARGE), a, b, false, BARGE, "reopened planner")
	# one tile gap in the wall is enough (and the cache sees a single-tile edit)
	paint(w, 3150, 3995, 3150, 4025, GRASS)
	t.check(WaterRoute.component_of(w, a) != WaterRoute.component_of(w, b), "rewalled")
	w.set_tile(3150, 4010, WATER)
	t.check(WaterRoute.component_of(w, a) == WaterRoute.component_of(w, b), "one-tile gap joins")
	route_ok(t, w, run(w, a, b, false, BARGE), a, b, false, BARGE, "gap barge")
	want(t, run(w, a, b, true, SHIP), WaterRoute.R_NODRAFT, "gap ship (1 wide)")
	# a load resets the cache
	var lv: int = w.load_ver
	w.load_ver = lv + 1
	t.check(WaterRoute.component_of(w, a) == WaterRoute.component_of(w, b), "after load: same answer")
	t.check(WaterRoute._cache_of(w).load_ver == lv + 1, "after load: cache reset")
	w.load_ver = lv
	# the cold answer matches the warm one
	var warm := WaterRoute.component_of(w, a)
	WaterRoute.clear_cache(w)
	t.check(WaterRoute.component_of(w, a) == warm, "cold == warm")

# --- determinism ----------------------------------------------------------------------------------------

func test_water_route_slicing(t) -> void:
	var cases: Array = []
	var c: Array = coast_world()
	cases.append([c[0], c[1], c[2], false, BARGE, "coast barge"])
	cases.append([c[0], c[2], c[1], true, SHIP, "coast ship back"])
	var r: Array = river_world()
	cases.append([r[0], r[1], r[2], true, SHIP, "river ship"])
	var u = World.new(37)
	paint(u, 2000, 4100, 2300, 4140, GRASS)
	paint(u, 2003, 4105, 2253, 4107, WATER)
	paint(u, 2003, 4125, 2253, 4127, WATER)
	paint(u, 2251, 4105, 2253, 4127, WATER)
	cases.append([u, Vector2i(2004, 4106), Vector2i(2004, 4126), false, BARGE, "U barge refused"])
	cases.append([u, Vector2i(2004, 4106), Vector2i(2004, 4126), true, SHIP, "U ship"])
	for cs: Array in cases:
		var w = cs[0]
		var tag: String = cs[5]
		WaterRoute.clear_cache(w)
		var ref = run(w, cs[1], cs[2], cs[3], cs[4])            # cold, unlimited
		for n: int in [1, 7, 64, 0]:
			var p = run(w, cs[1], cs[2], cs[3], cs[4], n)        # warm
			t.check(p.reason == ref.reason and p.result == ref.result and p.deck == ref.deck,
				"%s: units %d differs (reason %d vs %d, %d vs %d pts)" % [tag, n, p.reason, ref.reason,
				p.result.size(), ref.result.size()])
		WaterRoute.clear_cache(w)
		var q = WaterRoute.new(w, cs[1], cs[2], cs[3], cs[4])
		var frames := 0
		var worst := 0
		while true:
			var t0 := Time.get_ticks_usec()
			var fin: bool = q.step(2000)
			worst = maxi(worst, Time.get_ticks_usec() - t0)
			frames += 1
			if fin or frames > 100000:
				break
		t.check(q.reason == ref.reason and q.result == ref.result, "%s: step(2000) cold differs" % tag)
		print("WATER slice %s: reason %d, %d pts, %d units, %d frames of 2 ms, worst %.2f ms" % [tag, ref.reason,
			ref.result.size(), ref.units, frames, worst / 1000.0])
	# validate is pure: same answer twice, same answer cold
	var w0 = c[0]
	var p0 = run(w0, c[1], c[2], false, BARGE)
	var v1 := WaterRoute.validate(w0, p0.result, false, BARGE)
	WaterRoute.clear_cache(w0)
	t.check(v1 == WaterRoute.validate(w0, p0.result, false, BARGE) and v1 == WaterRoute.R_NONE, "validate pure")

func test_water_route_texts(t) -> void:
	t.check(WaterRoute.reason_text(WaterRoute.R_NONE, false, BARGE) == "", "none: empty")
	t.check(WaterRoute.reason_text(WaterRoute.R_NO_WATER, false, BARGE) == "No water between these docks", "no water")
	t.check(WaterRoute.reason_text(WaterRoute.R_FAR, false, 400) ==
		"Water route too long for a barge (limit 400): try a harbour or a land route", "far barge")
	t.check(WaterRoute.reason_text(WaterRoute.R_FAR, true, 3000).contains("limit 3000"), "far ship")
	t.check(WaterRoute.reason_text(WaterRoute.R_BLOCKED, false, BARGE, true) ==
		"Route blocked (a bridge crosses the river here)", "bridge")
	t.check(WaterRoute.reason_text(WaterRoute.R_BLOCKED, false, BARGE) != WaterRoute.reason_text(WaterRoute.R_BLOCKED,
		false, BARGE, true), "land vs bridge")
	for code: int in [WaterRoute.R_NODRAFT, WaterRoute.R_TAMPERED, 99]:
		for deep: bool in [false, true]:
			t.check(WaterRoute.reason_text(code, deep, BARGE) != "", "text %d %s" % [code, deep])
	t.check(WaterRoute.R_NONE == 0 and WaterRoute.R_NO_WATER == 1 and WaterRoute.R_FAR == 2 and
		WaterRoute.R_BLOCKED == 3 and WaterRoute.R_NODRAFT == 4 and WaterRoute.R_TAMPERED == 5, "seam codes")
	t.check(WaterRoute.isqrt_ceil(0) == 0 and WaterRoute.isqrt_ceil(1) == 1 and WaterRoute.isqrt_ceil(2) == 2 and
		WaterRoute.isqrt_ceil(9000000) == 3000 and WaterRoute.isqrt_ceil(9000001) == 3001, "isqrt_ceil")
	# the leg raster: 4-connected, ends exact, wraps
	var ks := WaterRoute._raster(Defs.WORLD_W - 2, 10, 3, 13)
	t.check(ks.size() == 5 + 3 + 1 and ks[0] == Defs.tkey(Defs.WORLD_W - 2, 10) and ks[ks.size() - 1] == Defs.tkey(3, 13),
		"raster ends / size %d" % ks.size())
	var ok := true
	for i: int in range(1, ks.size()):
		var p := Defs.key_tile(ks[i - 1])
		var q := Defs.key_tile(ks[i])
		if absi(Defs.wrap_dx(q.x, p.x)) + absi(q.y - p.y) != 1:
			ok = false
	t.check(ok, "raster 4-connected")

# --- parity with the round 1 module (tests/ref/water_route_v1.gd) -----------------------------------------------

const WaterRouteRef = preload("res://tests/ref/water_route_v1.gd")
const PAR_VESSELS := [[false, BARGE], [true, SHIP], [false, 60], [true, 90]]

## A random arena: a grass box w x h at x0, y0 (x wrapped), water rivers (1..3 wide, bent once) and lakes, and a
## bridge deck (GRAVEL + deck table) across the first river. Returns the water tiles (Vector2i) inside.
static func par_arena(w, rng: RandomNumberGenerator, x0: int, y0: int, bw: int, bh: int) -> Array:
	paint(w, x0, y0, x0 + bw - 1, y0 + bh - 1, GRASS)
	var deck_done := false
	for i: int in 6:
		var wd := rng.randi_range(1, 3)
		var ax := x0 + rng.randi_range(3, bw - 20)
		var ay := y0 + rng.randi_range(3, bh - 20)
		var bx := mini(ax + rng.randi_range(10, bw - 10), x0 + bw - 4)
		var by := mini(ay + rng.randi_range(8, bh - 10), y0 + bh - 4)
		paint(w, ax, ay, bx, ay + wd - 1, WATER)
		paint(w, bx - wd + 1, ay, bx, by, WATER)
		if not deck_done and bx - ax > 12:
			deck_done = true
			var cx := ax + (bx - ax) / 2
			var d := decks_of(w)
			for y: int in range(ay, ay + wd):
				w.set_tile(Defs.wrap_x(cx), y, GRAVEL)
				d[Defs.tkey(Defs.wrap_x(cx), y)] = 1
	for i: int in 4:
		var lx := x0 + rng.randi_range(3, bw - 25)
		var ly := y0 + rng.randi_range(3, bh - 25)
		paint(w, lx, ly, lx + rng.randi_range(3, 20), ly + rng.randi_range(3, 20), WATER)
	var out: Array = []
	for y: int in range(y0, y0 + bh):
		for x: int in range(x0, x0 + bw):
			var wx := Defs.wrap_x(x)
			if w.terrain_peek(wx, y) == WATER:
				out.append(Vector2i(wx, y))
	return out

## Plans one pair with both modules (and, when sliced, the new one with step_units(7), step(150) cold and step(2000))
## and checks reason / result / deck match. Returns the round 1 planner.
static func par_plan(t, w, a: Vector2i, b: Vector2i, deep: bool, mx: int, sliced: bool, tag: String):
	var r = WaterRouteRef.plan(w, a, b, deep, mx)
	var ps: Array = [WaterRoute.plan(w, a, b, deep, mx)]
	if sliced:
		ps.append(run(w, a, b, deep, mx, 7))
		WaterRoute.clear_cache(w)
		var q = WaterRoute.new(w, a, b, deep, mx)
		var guard := 0
		while not q.step(150) and guard < 1000000:
			guard += 1
		ps.append(q)
		var q2 = WaterRoute.new(w, a, b, deep, mx)
		while not q2.step(2000):
			pass
		ps.append(q2)
	for i: int in ps.size():
		var p = ps[i]
		if not (p.done and p.reason == r.reason and p.result == r.result and p.deck == r.deck):
			t.check(false, "%s %s->%s deep %s max %d (run %d): reason %d/%d deck %s/%s pts %d/%d" % [tag, a, b, deep,
				mx, i, p.reason, r.reason, p.deck, r.deck, p.result.size(), r.result.size()])
			return r
	return r

## validate with both modules: code, last_bad, last_deck.
static func par_validate(t, w, pts: Array, deep: bool, mx: int, tag: String) -> void:
	var a := WaterRouteRef.validate(w, pts, deep, mx)
	var b := WaterRoute.validate(w, pts, deep, mx)
	if a != b or WaterRouteRef.last_bad != WaterRoute.last_bad or WaterRouteRef.last_deck != WaterRoute.last_deck:
		t.check(false, "%s validate %s deep %s max %d: %d/%d bad %s/%s deck %s/%s" % [tag, pts, deep, mx, a, b,
			WaterRouteRef.last_bad, WaterRoute.last_bad, WaterRouteRef.last_deck, WaterRoute.last_deck])

func test_water_route_parity(t) -> void:
	var worlds: Array = []          # [world, water tiles, tag, x0, y0, w, h]
	for sd: int in [41, 43, 47]:
		var w = World.new(sd)
		var rng := RandomNumberGenerator.new()
		rng.seed = sd
		var x0 := Defs.WORLD_W - 80 if sd == 43 else 1000 + sd * 37
		var y0 := 3000 + sd * 11
		worlds.append([w, par_arena(w, rng, x0, y0, 160, 100), "seed %d" % sd, x0, y0, 160, 100])
	# a gen 2 world: shapes painted over a deep ocean cell (deep water: barge R_NODRAFT, ship ok)
	var g2 = World.new(20261213, 2)
	var deep := Vector2i(-1, -1)
	for j: int in range(48, 112):
		for i: int in range(0, WorldGen.OC_NX, 3):
			var hi: int = maxi(maxi(g2.gen._onode_m(i, j), g2.gen._onode_m(i + 1, j)),
				maxi(g2.gen._onode_m(i, j + 1), g2.gen._onode_m(i + 1, j + 1)))
			if hi < WorldGen.OC_DEEP - 2000:
				deep = Vector2i(i * 64, j * 64)
				break
		if deep.x >= 0:
			break
	t.check(deep.x >= 0, "parity: gen 2 deep cell")
	if deep.x >= 0:
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = 53
		worlds.append([g2, par_arena(g2, rng2, deep.x + 2, deep.y + 2, 60, 60), "gen2", deep.x + 2, deep.y + 2, 60, 60])
	var plans := 0
	var found := 0
	var codes := {}
	for wd: Array in worlds:
		var w = wd[0]
		var water: Array = wd[1]
		var tag: String = wd[2]
		t.check(water.size() > 50, "parity %s: %d water tiles" % [tag, water.size()])
		if water.size() < 2:
			continue
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(tag)
		for pi: int in 7:
			var a: Vector2i = water[rng.randi_range(0, water.size() - 1)]
			var b: Vector2i = water[rng.randi_range(0, water.size() - 1)]
			if pi == 0:
				b = a                                     # same tile: R_TAMPERED
			for vi: int in PAR_VESSELS.size():
				var deep_ok: bool = PAR_VESSELS[vi][0]
				var mx: int = PAR_VESSELS[vi][1]
				var rp = par_plan(t, w, a, b, deep_ok, mx, pi % 3 == 1, tag)
				var res: Array = rp.result
				plans += 1
				var code: int = rp.reason
				codes[code] = int(codes.get(code, 0)) + 1
				if res.size() < 2:
					continue
				found += 1
				for vj: Array in PAR_VESSELS:
					par_validate(t, w, res, vj[0], vj[1], tag)
				# tampered: a waypoint moved (stays on the map), a waypoint repeated
				var bad: Array = res.duplicate()
				var mi := rng.randi_range(0, bad.size() - 1)
				bad[mi] = Vector2i(Defs.wrap_x(bad[mi].x + rng.randi_range(-6, 6)),
					clampi(bad[mi].y + rng.randi_range(-6, 6), 0, Defs.WORLD_H - 1))
				for vj: Array in PAR_VESSELS:
					par_validate(t, w, bad, vj[0], vj[1], tag + " moved")
				var dup: Array = res.duplicate()
				dup.insert(1, dup[1])
				par_validate(t, w, dup, deep_ok, mx, tag + " repeated")
		# random point lists (2..4 points anywhere in the arena)
		for k: int in 24:
			var pts: Array = []
			for j: int in rng.randi_range(2, 4):
				pts.append(Vector2i(Defs.wrap_x(wd[3] + rng.randi_range(0, wd[5] - 1)), wd[4] + rng.randi_range(0, wd[6] - 1)))
			for vj: Array in PAR_VESSELS:
				par_validate(t, w, pts, vj[0], vj[1], tag + " random")
	# component ids and reason texts
	for wd: Array in worlds:
		var water: Array = wd[1]
		for i: int in range(0, water.size(), maxi(1, water.size() / 12)):
			t.check(WaterRouteRef.component_of(wd[0], water[i]) == WaterRoute.component_of(wd[0], water[i]),
				"parity %s: component_of %s" % [wd[2], water[i]])
	for code: int in [0, 1, 2, 3, 4, 5, 99]:
		for d: bool in [false, true]:
			for dk: bool in [false, true]:
				for mx: int in [60, BARGE, SHIP]:
					t.check(WaterRouteRef.reason_text(code, d, mx, dk) == WaterRoute.reason_text(code, d, mx, dk),
						"parity text %d %s %d %s" % [code, d, mx, dk])
	print("WATER parity: %d plans, %d found, codes %s" % [plans, found, codes])
	t.check(found > 10 and codes.size() >= 4, "parity: mixed outcomes (%d found, codes %s)" % [found, codes])

## The row-mask labeller (Cache._label_rows / _lab_of) and the bit-row ship window (_ship_lab) give the round 1
## labels exactly: random masks of every density, random class mixes (both modes), and every block of two painted
## arenas (one across the x seam).
func test_water_route_labels(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261214
	var bad := 0
	for k: int in 4000:
		var ok := PackedByteArray()
		ok.resize(64)
		var okr := PackedInt32Array()
		okr.resize(8)
		var dens := rng.randi_range(0, 100)
		for i: int in 64:
			if rng.randi_range(0, 99) < dens:
				ok[i] = 1
				okr[i >> 3] |= 1 << (i & 7)
		var a: Array = WaterRouteRef.Cache._label(ok)
		var b: Array = WaterRoute.Cache._label_rows(okr)
		if a[1] != b[1] or a[0] != b[0]:
			bad += 1
			if bad <= 3:
				t.check(false, "label rows: mask %s: n %d vs %d" % [okr, b[1], a[1]])
	for k: int in 1500:
		var cls := PackedByteArray()
		cls.resize(64)
		var mix := rng.randi_range(0, 3)
		for i: int in 64:
			cls[i] = rng.randi_range(0, 2) if mix == 0 else (rng.randi_range(0, 1) * mix if mix < 3 else 2 * rng.randi_range(0, 1))
		for m: int in 2:
			var a: Array = WaterRouteRef.Cache._lab_of(cls, m)
			var b: Array = WaterRoute.Cache._lab_of(cls, m)
			if a[1] != b[1] or a[0] != b[0]:
				bad += 1
				if bad <= 3:
					t.check(false, "lab_of mode %d: %s: n %d vs %d" % [m, cls, b[1], a[1]])
	var blocks := 0
	for sd: int in [53, 59]:
		var w = World.new(sd)
		var r2 := RandomNumberGenerator.new()
		r2.seed = sd
		var x0 := Defs.WORLD_W - 80 if sd == 59 else 2000
		var y0 := 3600
		par_arena(w, r2, x0, y0, 160, 100)
		var p = WaterRoute.new(w, Vector2i(x0, y0), Vector2i(x0 + 1, y0), true, SHIP)
		var q = WaterRouteRef.new(w, Vector2i(x0, y0), Vector2i(x0 + 1, y0), true, SHIP)
		p._c = WaterRoute._cache_of(w)
		q._c = WaterRouteRef._cache_of(w)
		for by: int in range(y0 / 8 - 1, (y0 + 100) / 8 + 2):
			for bxo: int in range(-1, 160 / 8 + 2):
				var bk: int = by * WaterRoute.BW + posmod(x0 / 8 + bxo, WaterRoute.BW)
				var a: Array = q._ship_lab(bk)
				var b: Array = p._ship_lab(bk)
				blocks += 1
				if a[1] != b[1] or a[0] != b[0]:
					bad += 1
					if bad <= 3:
						t.check(false, "ship lab seed %d block %d: n %d vs %d" % [sd, bk, b[1], a[1]])
	print("WATER labels: 4000 masks, 3000 class mixes, %d ship windows, %d differ" % [blocks, bad])
	t.check(bad == 0, "labels: %d differ" % bad)
