extends RefCounted
## Lane army-colony-hooks: the colony-side army hooks on a real Sim colony. B5 (Colony.mil: pop, growth, save,
## hash), B7 (the barracks row), Colony.defences (runtime ref) and Colony.stock_take (raids loot / theft), then
## defences H9 (restock jobs), H10 (own gates) and H14 (Defs fall back to BUILDINGS_ARMY). Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const CA = preload("res://sim/colony_army.gd")
const B = preload("res://sim/army/barracks.gd")
const R = Defs.Res

const SEED := 424242

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.step()
	return s

## A ColonyArmy holding n soldiers (unit ids 1000.., trained), built from its save form.
static func _mil(n: int, bid: int = 0):
	var rows: Array = []
	for i in n:
		var a := {"id": 9000 + i, "x": 128, "y": 128, "b": 0, "task": {}, "path": []}
		rows.append([1000 + i, 0, bid, 0, -1, a])
	return CA.load_from({"s": rows, "sq": [-1, -1, -1]})

static func _sorted(keys: Array) -> PackedStringArray:
	var k := PackedStringArray(keys)
	k.sort()
	return k

## Top-left of a free spot for `kind` near home (with a passable ring), or (-1, -1).
static func _spot(c, kind: String) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for off: Vector2i in Colony._rings(20):
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not c.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

# --- B5: Colony.mil -----------------------------------------------------------------------------------------

func test_army_colony_hooks_mil_unused_is_invisible(t) -> void:
	var c = _sim().colony
	t.check(c.mil == null, "a new colony has no mil")
	t.check(c.defences == null or c.defences.is_empty(), "Colony.defences is null or the Sim's empty Defences ref")
	t.check(c.population() == c.agents.size(), "pop == agents without soldiers")
	var d: Dictionary = c.to_dict()
	t.check(not d.has("mil") and not d.has("defences"), "no mil / defences key in the save when unused")
	t.check(not c.canonical_keys().has("mil"), "no mil hash slice when unused")
	t.check(c.canonical_keys() == _sorted(d.keys()), "canonical_keys == the saved keys (peace)")
	t.check(c.canonical_part("mil") == "null", "mil part is null when unused")

func test_army_colony_hooks_mil_counts_saves_and_hashes(t) -> void:
	var s = _sim()
	var c = s.colony
	var n0: int = c.agents.size()
	var h0: String = c.canonical()
	c.mil = _mil(2)
	t.check(c.mil != null and c.mil.count() == 2, "fixture: two soldiers")
	t.check(c.population() == n0 + 2, "pop counts soldiers")
	t.check(c.agents.size() == n0 and c.idle_count() <= n0, "soldiers are not in agents / the labour pool")
	var d: Dictionary = c.to_dict()
	t.check(d.has("mil") and (d.mil.s as Array).size() == 2, "save carries mil when non-empty")
	t.check(c.canonical_keys().has("mil") and c.canonical_keys() == _sorted(d.keys()), "mil hash slice listed")
	t.check(c.canonical_part("mil") == JSON.stringify(d.mil, "", true), "mil part == its saved form")
	t.check(c.canonical() != h0, "the colony hash covers mil")
	# Round trip through JSON (floats) into a fresh colony of the same world.
	var back = JSON.parse_string(JSON.stringify(d))
	var c2 = _sim().colony
	c2.from_dict(back)
	t.check(c2.mil != null and c2.mil.count() == 2, "mil loads back")
	t.check(c2.population() == n0 + 2, "loaded pop counts soldiers")
	t.check(c2.canonical() == c.canonical(), "hash equal after the round trip")
	# Old save (no "mil" key) loads with mil null.
	d.erase("mil")
	c2.from_dict(JSON.parse_string(JSON.stringify(d)))
	t.check(c2.mil == null, "an old save loads with mil null")
	# Emptied mil = peace again.
	c.mil = CA.load_from({})
	t.check(c.mil == null and c.canonical() == h0, "empty mil: hash back to the peace hash")

func test_army_colony_hooks_growth_counts_soldiers(t) -> void:
	var c = _sim().colony
	var free: int = c.housing_capacity() - c.agents.size()
	c.mil = _mil(maxi(1, free))
	t.check(c.population() >= c.housing_capacity(), "fixture: soldiers fill the beds")
	t.check(c.growth_rate() == 0, "no growth when soldiers take the free beds")

# --- B7: the barracks row -----------------------------------------------------------------------------------

func test_army_colony_hooks_barracks_row(t) -> void:
	t.check(Defs.has_kind(B.KIND), "barracks is a building kind")
	var d: Dictionary = Defs.bdef(B.KIND)
	t.check(d.size == Vector2i(3, 3), "barracks 3x3")
	t.check(d.cost.size() == Defs.RES_COUNT, "cost covers every resource")
	t.check(int(d.cost[R.LOGS]) == 20 and int(d.cost[R.STONE]) == 20 and int(d.cost[R.PLANKS]) == 10, "20 logs, 20 stone, 10 planks")
	var rest := 0
	for r in Defs.RES_COUNT:
		rest += int(d.cost[r])
	t.check(rest == 50, "nothing else in the cost")
	t.check(int(d.hp) == 500 and int(d.beds) == 12 and int(d.cap) == 0, "hp 500, 12 beds, no workers")
	t.check(Colony.is_housing_kind(B.KIND), "barracks is housing")
	t.check(String(d.tech) == "", "no tech until a drill tech exists")
	t.check(not Defs.BUILDINGS.has(B.KIND) and not Defs.BUILD_ORDER.has(B.KIND), "kept out of the stage 1-2 table (art tests)")
	t.check(not Defs.is_army_piece(B.KIND), "barracks is a colony building, not a wall piece")

func test_army_colony_hooks_barracks_beds_and_recruit_gate(t) -> void:
	var c = _sim().colony
	var p := _spot(c, B.KIND)
	t.check(p.x != -1, "a spot for the barracks")
	if p.x == -1:
		return
	t.check(c.placement_error(B.KIND, p.x, p.y) == "", "barracks placeable")
	var cap0: int = c.housing_capacity()
	var id: int = c.place(B.KIND, p.x, p.y)
	t.check(id > 0, "barracks placed")
	var b = c.building(id)
	t.check(not B.is_barracks(b), "an unfinished barracks recruits nobody")
	t.check(c.housing_capacity() == cap0, "unfinished beds don't count")
	c.complete(b)
	t.check(B.is_barracks(b), "a finished barracks is a barracks")
	t.check(c.housing_capacity() == cap0 + 12, "its 12 beds count in housing_capacity")
	t.check(CA.recruit(c, null, 0, 999999, "militia", 1, 0) == B.E_BARRACKS, "missing barracks still refused")

# --- stock_take ---------------------------------------------------------------------------------------------

func test_army_colony_hooks_stock_take(t) -> void:
	var c = _sim().colony
	c.cit = null
	c.stock[R.LOGS] = 10
	c.stock_reserved[R.LOGS] = 4
	t.check(c.stock_take(R.LOGS, 7) == 7 and c.stock[R.LOGS] == 3, "takes what it wants")
	t.check(c.stock_reserved[R.LOGS] == 4, "reservations are left for the hauler's pickup to unwind")
	t.check(c.stock_take(R.LOGS, 50) == 3 and c.stock[R.LOGS] == 0, "never below 0 (reserved goods go too)")
	t.check(c.stock_take(R.LOGS, 5) == 0 and c.stock[R.LOGS] == 0, "nothing left: 0")
	c.stock[R.STONE] = 5
	t.check(c.stock_take(R.STONE, 0) == 0 and c.stock_take(R.STONE, -3) == 0 and c.stock[R.STONE] == 5, "want <= 0 takes nothing")
	t.check(c.stock_take(-1, 5) == 0 and c.stock_take(Defs.RES_COUNT, 5) == 0, "bad resource: 0")

# --- defences H9: colonist restock jobs ---------------------------------------------------------------------

const Defences = preload("res://sim/army/defences.gd")

## A real colony with a sprung trap of its own on a free tile near home, the Defences attached, citizens off.
func _trap_colony() -> Array:
	var s = _sim()
	var c = s.colony
	c.cit = null
	var d = Defences.new()
	var at := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(12):
		var x: int = posmod(c.home.x + off.x + 4, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.world.passable(x, y) and c.world.passable(x + 1, y) and c.world.passable(x - 1, y):
			at = Vector2i(x, y)
			break
	d.add_trap(at.x, at.y, c.pid, c.tick)
	d.r_armed[0] = 0                       # sprung: wants TRAP_REARM_IRON iron
	c.defences = d
	return [s, c, d, at]

func _arm_agent(c):
	for a in c.agents:
		if a.task.get("k", "") == "arm":
			return a
	return null

func test_army_colony_hooks_restock_rearms_a_trap(t) -> void:
	var r := _trap_colony()
	var s = r[0]
	var c = r[1]
	var d = r[2]
	var at: Vector2i = r[3]
	t.check(d.job_find(c.pid) == Defences.tkey(at.x, at.y), "the sprung trap is an open job")
	c.stock[R.IRON] = 5
	c.stock_reserved[R.IRON] = 0
	var a = null
	for i in 600:
		s.step()
		a = _arm_agent(c)
		if a != null:
			break
	t.check(a != null, "an idle colonist takes the restock job")
	if a == null:
		return
	t.check(int(a.task.j) == Defences.tkey(at.x, at.y) and int(a.task.r) == R.IRON, "job = that trap's key, carrying iron")
	t.check(d.r_claim[0] == int(a.id), "the job is claimed by that colonist")
	if a.task.s == "src":
		t.check(c.stock_reserved[R.IRON] == Defences.TRAP_REARM_IRON, "the iron is reserved in storage")
	else:                                  # already next to storage: picked up in the same step
		t.check(a.carry == R.IRON and a.amt == Defences.TRAP_REARM_IRON and c.stock[R.IRON] == 4, "the iron is in hand")
	t.check(d.job_find(c.pid) == -1, "a claimed job is not offered twice")
	for i in 6000:
		s.step()
		if d.trap_armed(at.x, at.y):
			break
	t.check(d.trap_armed(at.x, at.y), "the colonist carries the iron out and re-arms the trap")
	t.check(c.stock[R.IRON] + (a.amt if a.carry == R.IRON else 0) == 5 - Defences.TRAP_REARM_IRON, "exactly the rearm iron was spent")
	t.check(c.stock_reserved[R.IRON] == 0 and d.r_claim[0] == -1, "no reservation or claim left behind")

func test_army_colony_hooks_restock_needs_stock(t) -> void:
	var r := _trap_colony()
	var s = r[0]
	var c = r[1]
	var d = r[2]
	c.stock[R.IRON] = 0
	c.stock_reserved[R.IRON] = 0
	for i in 300:
		s.step()
	t.check(_arm_agent(c) == null and d.r_claim[0] == -1, "no iron in storage: nobody claims the job")
	t.check(c.stock_reserved[R.IRON] == 0, "nothing reserved")

func test_army_colony_hooks_restock_release_unclaims(t) -> void:
	var r := _trap_colony()
	var s = r[0]
	var c = r[1]
	var d = r[2]
	c.stock[R.IRON] = 5
	c.stock_reserved[R.IRON] = 0
	var a = null
	for i in 600:
		s.step()
		a = _arm_agent(c)
		if a != null:
			break
	t.check(a != null, "a colonist took the job")
	if a == null:
		return
	c._release(a)                          # death, recruit and a dropped job all come through _release
	t.check(d.r_claim[0] == -1, "released: the claim is gone")
	t.check(c.stock_reserved[R.IRON] == 0, "released: no reservation left")
	var held: int = a.amt if a.carry == R.IRON else 0
	t.check(c.stock[R.IRON] + held == 5, "nothing lost: in storage or still in hand (taken back by _think_carrying)")
	t.check(d.job_find(c.pid) >= 0, "the job is open again")

func test_army_colony_hooks_restock_unreachable_skips(t) -> void:
	var r := _trap_colony()
	var c = r[1]
	var d = r[2]
	var at: Vector2i = r[3]
	c.stock[R.IRON] = 5
	c.stock_reserved[R.IRON] = 0
	var a: Dictionary = c.agents[0]
	a.task = {}
	a["ask"] = [Defences.tkey(at.x, at.y), c.tick + 100]
	t.check(not c._think_arm(a), "a piece this colonist could not reach is skipped until the retry tick")
	t.check(d.r_claim[0] == -1 and c.stock_reserved[R.IRON] == 0, "skipping claims and reserves nothing")
	a["ask"] = [Defences.tkey(at.x, at.y), c.tick]
	t.check(c._think_arm(a) and a.task.k == "arm", "after the retry tick it is offered again")
	c._release(a)
	t.check(d.r_claim[0] == -1 and c.stock_reserved[R.IRON] == 0, "release undoes it")

# --- defences H10: own gates ---------------------------------------------------------------------------------

const Walls = preload("res://sim/army/walls.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")

## A free tile 3+ tiles from home (passable, with a passable west neighbour to walk from), or (-1, -1).
static func _gate_spot(c) -> Vector2i:
	for off: Vector2i in Colony._rings(14):
		if absi(off.x) + absi(off.y) < 3:
			continue
		var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.world.passable(x, y) and c.world.passable(x - 1, y) and c.walls.can_place(x, y, Walls.GATE) == "":
			return Vector2i(x, y)
	return Vector2i(-1, -1)

func test_army_colony_hooks_own_gates(t) -> void:
	var c = _sim().colony
	var fac: int = AD.player_faction(c.pid)
	var g := _gate_spot(c)
	t.check(g.x >= 0, "found a gate spot")
	if g.x < 0:
		return
	t.check(not c.gate_lock(g.x, g.y, true), "no gate there: gate_lock is a no-op")
	t.check(c.walls.place(g.x, g.y, Walls.GATE, fac, c.pid) == "", "gate placed")
	var from := Vector2i(g.x - 1, g.y)
	var goal := {Defs.tkey(g.x, g.y): true}
	t.check(c.world.passable(g.x, g.y) and c.colonist_passes_wall(g.x, g.y), "own colonists walk through their own gate")
	t.check(Pathfind.find(c.world, from, goal, g) != null, "a colonist path reaches the open gate")
	t.check(not c.walls.passable(g.x, g.y, AD.player_faction(c.pid + 1)), "enemies: a gate still shuts out other factions")
	t.check(c.gate_lock(g.x, g.y, true) and c.walls.is_locked(g.x, g.y), "locked")
	t.check(not c.world.passable(g.x, g.y) and not c.colonist_passes_wall(g.x, g.y), "a locked gate shuts its own colonists out")
	t.check(Pathfind.find(c.world, from, goal, g) == null, "no colonist path onto a locked gate")
	t.check(not c.walls.passable(g.x, g.y, fac), "locked: closed to the owner's units too")
	# save / load keeps it shut (the Sim re-adds only the non-gate pieces)
	var d: Dictionary = JSON.parse_string(JSON.stringify(c.to_dict()))
	c.world.blocked.erase(Defs.tkey(g.x, g.y))
	c.from_dict(d)
	t.check(c.walls.is_locked(g.x, g.y) and not c.world.passable(g.x, g.y), "a loaded locked gate is still shut")
	t.check(c.gate_lock(g.x, g.y, false) and c.world.passable(g.x, g.y), "unlocked: open to its colonists again")
	t.check(Pathfind.find(c.world, from, goal, g) != null, "the path is back")
	# walls never pass
	var w := Vector2i(g.x, g.y + 1)
	if c.world.passable(w.x, w.y) and c.walls.place(w.x, w.y, "stone_wall", fac, c.pid) == "":
		c.wall_block(w.x, w.y, true)
		t.check(not c.world.passable(w.x, w.y) and not c.colonist_passes_wall(w.x, w.y), "a wall is never walkable")
		t.check(not c.gate_lock(w.x, w.y, false), "gate_lock ignores walls")

# --- defences H14: Defs reads BUILDINGS_ARMY -------------------------------------------------------------------

func test_army_colony_hooks_defs_army_fallback(t) -> void:
	for kind in Defs.CATALOG_ORDER_ARMY:
		t.check(Defs.has_kind(kind), "has_kind knows %s" % kind)
		t.check(Defs.bdef(kind) == Defs.BUILDINGS_ARMY[kind], "bdef falls back to BUILDINGS_ARMY for %s" % kind)
	t.check(not Defs.has_kind("no_such_kind"), "unknown kinds stay unknown")
	t.check(Defs.bdef("house") == Defs.BUILDINGS["house"], "stage 1-2 rows win")
	t.check(Defs.CATALOG_ORDER_ARMY.slice(0, Defs.BUILD_ORDER_ARMY.size()) == Defs.BUILD_ORDER_ARMY, "menu order = BUILD_ORDER_ARMY first")
	var ids: Array = []
	for e in Defs.catalog_army():
		ids.append(e.id)
		var d: Dictionary = Defs.BUILDINGS_ARMY[e.id]
		t.check(e.name == d.name and e.size == d.size and e.category == d.cat and e.tech == d.get("tech", ""), "catalog row mirrors %s" % e.id)
		t.check(e.has("piece") == d.has("piece"), "piece key only on wall/defence pieces (%s)" % e.id)
		for rid in e.cost:
			t.check(int(e.cost[rid]) == int(d.cost[Defs.RES_IDS.find(rid)]) and int(e.cost[rid]) > 0, "cost %s of %s" % [rid, e.id])
	t.check(ids == Defs.CATALOG_ORDER_ARMY, "catalog_army lists CATALOG_ORDER_ARMY in order")
	t.check(not e_has(Defs.catalog(), "barracks") and not e_has(Defs.catalog(), "palisade"), "the stage 1-2 catalog is unchanged")
	t.check(not Defs.BUILDINGS.has("barracks") and not Defs.BUILDINGS_S3.has("barracks"), "art / tech tables untouched")

static func e_has(cat: Array, id: String) -> bool:
	for e in cat:
		if e.id == id:
			return true
	return false
