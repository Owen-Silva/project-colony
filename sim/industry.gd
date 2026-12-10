extends RefCounted
## Stage 3 industry: crafting buildings (research hut, mine, smelter, machine shop, coal
## generator: the `craft` recipe in Defs.BUILDINGS_S3, task "craft"), mines on deposits, roads,
## the stage 3 placement rules, statuses and work speed. Static helpers over the colony, which
## owns all the state (see NOTES "Stage 3 contract").

const Defs = preload("res://sim/defs.gd")
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")
const R = Defs.Res

const ROAD_RUN_MAX := 160
## Tiles a road refuses (the object layer draws them on top of the road): terrain -> what to clear first.
const ROAD_COVER := {Defs.Terrain.BUSH: "bush", Defs.Terrain.BUSH_PICKED: "bush", Defs.Terrain.BOULDER: "boulder",
	Defs.Terrain.FOREST: "tree", Defs.Terrain.STUMP: "stump", Defs.Terrain.CROP: "crop", Defs.Terrain.RIPE: "crop"}

# --- Placement -----------------------------------------------------------------------------

static func placement_error(c, kind: String, x: int, y: int) -> String:
	if not Defs.is_s3_kind(kind) and not Defs.is_modern_kind(kind):   # v0.2.1: modern rows get the same locks
		return ""
	var d := Defs.bdef(kind)
	if not c.tech.kind_unlocked(kind):
		return "locked: research %s first" % c.tech.name_of(String(d.tech))
	if d.get("unique", false):          # lane charter: one Town Hall per colony (a construction site counts)
		for b in c.buildings:
			if String(b.kind) == kind:
				return "the colony already has a %s" % String(d.name)
	if d.get("deposit", false):
		var dep := mine_deposit(c, x, y, d.size, dep_mask(d))
		var what := "%s deposit" % String(Defs.DEPOSIT_NAMES[int(d.dep_kind)]) if d.has("dep_kind") else "ore or coal deposit"
		if dep == -1:
			return ("must be placed on an " if "aeiou".contains(what[0]) else "must be placed on a ") + what
		if dep == -2:
			return "that deposit is used up: pick another " + what
	return ""

## The deposit kinds a deposit building can sit on, as a bit mask over Defs.Deposit: its "dep_kind" (v0.2.1
## saltpeter works, oil pump), else iron and coal (the mine; it never digs saltpeter or oil).
static func dep_mask(d: Dictionary) -> int:
	if d.has("dep_kind"):
		return 1 << int(d.dep_kind)
	return (1 << Defs.Deposit.IRON) | (1 << Defs.Deposit.COAL)

## The deposit a footprint at (x, y) would mine: the one with the most footprint tiles that still
## has ore (ties: lowest id), among the kinds in `mask` (bits over Defs.Deposit). -1 = none under it,
## -2 = only used-up ones.
static func mine_deposit(c, x: int, y: int, size: Vector2i, mask: int) -> int:
	var count := {}
	for oy in size.y:
		for ox in size.x:
			var id: int = c.world.deposit_id_at(x + ox, y + oy)
			if id >= 0 and (mask >> int(c.world.deposit(id).kind)) & 1 == 1:
				count[id] = int(count.get(id, 0)) + 1
	if count.is_empty():
		return -1
	var best := -2
	var best_n := 0
	var ids: Array = count.keys()
	ids.sort()
	for id in ids:
		if c.deposit_left(id) > 0 and count[id] > best_n:
			best = id
			best_n = count[id]
	return best

## A building was placed: stage 3 fields, and any road under the footprint is taken up (refunded).
static func on_place(c, b: Dictionary) -> void:
	var d := Defs.bdef(b.kind)
	if d.get("deposit", false):
		b.dep = mine_deposit(c, b.x, b.y, d.size, dep_mask(d))
		var dd: Dictionary = c.world.deposit(b.dep) if b.dep >= 0 else {}
		b.ore = int(Defs.DEPOSIT_RES[int(dd.kind)]) if not dd.is_empty() else -1
	if d.has("power_gen") and d.has("craft"):
		b.fuel = 0
	for oy in b.h:
		for ox in b.w:
			_unroad(c, b.x + ox, b.y + oy)

# --- Craft workers ---------------------------------------------------------------------------

## A worker of a building with a `craft` recipe (after the colony's output-cap check). Always
## sets a task or a wait.
static func think_craft(c, a: Dictionary, b: Dictionary) -> void:
	var d := Defs.bdef(b.kind)
	var rc: Dictionary = d.craft
	var out := str(rc.out)
	if out == "research" and c.tech.current == "":
		a.wait = 90
		return
	if out == "fuel" and int(b.get("fuel", 0)) >= Defs.GEN_FUEL_MAX:
		a.wait = 60
		return
	if out == "deposit" and c.deposit_left(int(b.get("dep", -1))) <= 0:
		a.wait = 150
		return
	if int(d.get("power_use", 0)) > 0 and int(b.get("pw", 0)) <= 0:
		a.wait = 60
		return
	var missing := -1
	var waiting := false
	for e in rc.ins:
		var r: int = e[0]
		if b.inp[r] < int(e[1]):
			if b.inp_inc[r] > 0:
				waiting = true
			elif missing < 0 or b.inp[r] < b.inp[missing]:
				missing = r
	# simfix2: optional inputs ("opt", the research hut's cloth): fetched when storage has some,
	# never waited for; a cycle without them runs at the lower "out_n_plain" rate.
	if missing < 0 and not waiting:
		for e in rc.get("opt", []):
			var r: int = e[0]
			if b.inp[r] < int(e[1]) and b.inp_inc[r] == 0 and c._haul_in(a, b, r):
				return
	if missing < 0 and not waiting:
		a.task = {"k": "craft", "s": "go", "b": b.id}
	elif missing >= 0 and c._haul_in(a, b, missing):
		pass
	else:
		a.wait = 30 if waiting else 60

## Arrived at the building: take the inputs and start a cycle.
static func arrive_craft(c, a: Dictionary) -> void:
	var t: Dictionary = a.task
	var b = c.building(t.b)
	if b == null or not b.done or int(b.get("fire", 0)) > 0:
		c._end(a)
		return
	var rc: Dictionary = Defs.bdef(b.kind).craft
	for e in rc.ins:
		if b.inp[e[0]] < int(e[1]):
			c._end(a)
			return
	for e in rc.ins:
		b.inp[e[0]] -= int(e[1])
	var opt := true
	for e in rc.get("opt", []):
		opt = opt and b.inp[e[0]] >= int(e[1])
	if rc.has("opt"):
		t.opt = opt
		if opt:
			for e in rc.opt:
				b.inp[e[0]] -= int(e[1])
	t.w = true
	a.work = int(rc.ticks) * 100

## A cycle finished.
static func finish_craft(c, a: Dictionary) -> void:
	var b = c.building(a.task.b)
	if b != null:
		var rc: Dictionary = Defs.bdef(b.kind).craft
		var n := int(rc.out_n)
		if rc.has("opt") and not a.task.get("opt", false):
			n = int(rc.out_n_plain)
		match str(rc.out):
			"deposit":
				var dep := int(b.get("dep", -1))
				var take := mini(n, c.deposit_left(dep))
				var r := int(b.get("ore", -1))
				if take > 0 and r >= 0:
					c.mined[dep] = int(c.mined.get(dep, 0)) + take
					c.ground.drop(c, r, take, c.center(b), int(b.id))   # lane hauling: ore and coal land by the mine
					c.produced[r] += take
					if c.deposit_left(dep) == 0:
						c._event("A deposit is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund), then build on another deposit.")
			"research":
				for id in c.tech.add_points(n):
					c._event("Research complete: %s." % c.tech.name_of(id))
			"fuel":
				b.fuel = mini(Defs.GEN_FUEL_MAX + n, int(b.get("fuel", 0)) + n)
			_:
				var r: int = int(rc.out)
				b.out[r] += n
				c.produced[r] += n
	c._end(a)

## A craft task dropped mid-cycle gives its inputs back.
static func release_craft(c, a: Dictionary) -> void:
	var t: Dictionary = a.task
	if not t.get("w", false):
		return
	var b = c.building(t.b)
	if b != null:
		var rc: Dictionary = Defs.bdef(b.kind).craft
		for e in rc.ins:
			b.inp[e[0]] += int(e[1])
		if t.get("opt", false):
			for e in rc.opt:
				b.inp[e[0]] += int(e[1])

## Stage 3 checks for any worker before its normal job: fires come first; a building at its
## production target rests. True if it set a task or a wait.
static func worker_pre(c, a: Dictionary, b: Dictionary) -> bool:
	if Hazards.think_douse(c, a):
		return true
	if int(b.get("fire", 0)) > 0:
		a.wait = 30
		return true
	if Automation.target_reached(c, b):
		a.wait = 60
		return true
	return false

## Work speed multiplier (percent) for a task: better tools for gathering; mines, smelters by
## their tech; power brownout and wear for machines.
static func work_pct(c, t: Dictionary) -> int:
	match String(t.get("k", "")):
		"gather":
			return c.tech.bonus_pct("tools")
		"craft":
			var b = c.building(int(t.b))
			if b == null:
				return 100
			var d := Defs.bdef(b.kind)
			var pct := 100
			if b.kind == "mine":
				pct = c.tech.bonus_pct("deep_mining")
			elif b.kind == "smelter":
				pct = c.tech.bonus_pct("blast_furnace")
			if int(d.get("power_use", 0)) > 0:
				pct = pct * int(b.get("pw", 0)) / 100
			if d.get("wears", false):
				pct = pct * (100 - int(b.get("wear", 0)) * Defs.WEAR_SLOW_MAX / 100) / 100
			return pct
	return 100

## Consumers with a colonist working a cycle right now (power fuel burn and wear).
static func running(c) -> Dictionary:
	var out := {}
	for a in c.agents:
		var t: Dictionary = a.task
		if t.get("k", "") == "craft" and t.get("w", false):
			out[int(t.b)] = true
	return out

# --- Status, storage --------------------------------------------------------------------------

static func status(c, b: Dictionary) -> String:
	if int(b.get("fire", 0)) > 0:
		return "on fire"
	var d := Defs.bdef(b.kind)
	if int(d.get("power_use", 0)) > 0 and b.workers > 0:
		if int(b.get("pw", 0)) <= 0:
			return "no power"
	if d.get("deposit", false):
		if int(b.get("dep", -1)) < 0:
			return "no deposit"
		if c.deposit_left(int(b.dep)) <= 0:
			return "deposit used up"
	if d.has("craft") and str(d.craft.out) == "research" and c.tech.current == "":
		return "no research set"
	if Automation.target_reached(c, b):
		return "target reached"
	if int(d.get("power_use", 0)) > 0 and b.workers > 0 and int(b.get("pw", 0)) < 100:
		return "low power"
	if d.has("craft") and str(d.craft.out) == "fuel" and int(b.get("fuel", 0)) <= 0 and b.inp[R.COAL] == 0:
		return "no fuel"
	if int(b.get("wear", 0)) >= Defs.WEAR_REPAIR_AT:
		return "worn"
	return ""

## Extra capacity a finished storage building gets from tech (bigger warehouses).
static func store_bonus(c, b: Dictionary) -> int:
	if b.kind != "warehouse":
		return 0
	return int(Defs.bdef(b.kind).store) * (c.tech.bonus_pct("big_storage") - 100) / 100

# --- Roads ---------------------------------------------------------------------------------------

## True if a road can go on tile (x, y) as far as the ground goes (passable, nothing standing on it).
static func road_ground(world, x: int, y: int) -> bool:
	return world.passable(x, y) and not ROAD_COVER.has(world.tile(x, y))

## Tiles of an L-shaped run: along x from (x, y) to x2, then along y to y2 (wrap-safe, capped).
static func road_run(x: int, y: int, x2: int, y2: int) -> Array:
	var out: Array = []
	var dx := Defs.wrap_dx(x2, x)
	var sx := signi(dx)
	for i in absi(dx) + 1:
		out.append(Vector2i(posmod(x + sx * i, Defs.WORLD_W), y))
	var sy := signi(y2 - y)
	for i in range(1, absi(y2 - y) + 1):
		out.append(Vector2i(posmod(x2, Defs.WORLD_W), y + sy * i))
	return out.slice(0, ROAD_RUN_MAX)

## Command: lay road on a run. "" = all laid (or nothing new), else why it stopped.
static func road(c, x: int, y: int, x2: int, y2: int) -> String:
	if not c.tech.rule_unlocked("roads"):
		return "research %s first" % c.tech.name_of("roads")
	var laid := 0
	var why := ""
	for p: Vector2i in road_run(x, y, x2, y2):
		var k := Defs.tkey(p.x, p.y)
		if c.roads.has(k):
			continue
		if Defs.tile_dist(p, c.home) > Defs.COLONY_RADIUS:
			why = "too far from the colony"
			continue
		if not Defs.is_passable(c.world.tile(p.x, p.y)) or c.world.blocked.has(k):
			why = "blocked"
			continue
		var cover: String = ROAD_COVER.get(c.world.tile(p.x, p.y), "")
		if cover != "":
			why = "clear the %s first" % cover   # a bush, rock, tree or crop would draw over the road
			continue
		if c.withdraw(R.STONE, Defs.ROAD_COST) < Defs.ROAD_COST and c.withdraw(R.CUT_STONE, Defs.ROAD_COST) < Defs.ROAD_COST:
			return "out of stone for roads"
		c.roads[k] = 1
		_dirty(c, p)
		laid += 1
	return why if laid == 0 else ""

static func road_remove(c, x: int, y: int, x2: int, y2: int) -> void:
	for p: Vector2i in road_run(x, y, x2, y2):
		_unroad(c, p.x, p.y)

static func _unroad(c, x: int, y: int) -> void:
	var k := Defs.tkey(x, y)
	if c.roads.has(k):
		c.roads.erase(k)
		c.deposit(R.STONE, Defs.ROAD_COST)
		_dirty(c, Vector2i(posmod(x, Defs.WORLD_W), y))

static func _dirty(c, p: Vector2i) -> void:
	var ck: int = c.world.chunk_key(p.x / Defs.CHUNK_SIZE, p.y / Defs.CHUNK_SIZE)
	c.world.dirty_chunks[ck] = true
	c.world.map_dirty[ck] = true
