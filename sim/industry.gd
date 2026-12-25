extends RefCounted
## Stage 3 industry: crafting buildings (research hut, mine, smelter, machine shop, coal
## generator: the `craft` recipe in Defs.BUILDINGS_S3, task "craft"), mines on deposits, roads,
## the stage 3 placement rules, statuses and work speed. Static helpers over the colony, which
## owns all the state (see NOTES "Stage 3 contract").

const Defs = preload("res://sim/defs.gd")
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")
const Outposts = preload("res://sim/outposts.gd")   # v0.2.3: roads may run on an own outpost claim
const R = Defs.Res
const ArmsScr = preload("res://sim/army/arms.gd")
const Pad = preload("res://sim/space/pad.gd")   # SPACE pad: the launch pad and the rocket on it
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B2: a building's row at its level (speed, batch, power)

const IDLE_WAIT := 150        # v0.2.1 L12: an arms/multi-recipe workshop with no order or a short input re-checks this slowly
const NEED_ARMS := 1000       # b.need >= NEED_ARMS: waiting for armoury item (need - NEED_ARMS), e.g. SP artillery's gun
const NEED_ORDERS := -1       # b.need == NEED_ORDERS: staffed but no order to fill
const ARMS_NAMES := ["spears", "swords", "axes", "shields", "bows", "crossbows", "muskets", "rifles", "pistols",
	"grenades", "cannon", "mortars", "assault rifles", "machine guns", "sniper rifles", "rocket launchers",
	"artillery guns", "landmines", "arrows", "shot", "shells", "cartridges", "rockets", "armored cars", "APCs",
	"light tanks", "heavy tanks", "SP artillery", "light hulls", "heavy hulls", "naval guns", "marine engines", "airframes",
	"aero engines", "bomb racks"]   # navy-n14: 28-34 ship/plane parts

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
	var d := Levels.row(b)
	if uses_crafts(d):
		think_crafts(c, a, b, d)
		return
	if not d.has("craft"):   # lane site-queue / small-rules: a level that burns nothing (solar tower, fusion reactor): its operators stay
		a.wait = 60
		return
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
	var bt := Levels.batch_of(d)   # LV-B2: a level's batch takes bt x every input per cycle
	for e in rc.ins:
		var r: int = e[0]
		if b.inp[r] < int(e[1]) * bt:
			if b.inp_inc[r] > 0:
				waiting = true
			elif missing < 0 or b.inp[r] < b.inp[missing]:
				missing = r
	# simfix2: optional inputs ("opt", the research hut's cloth): fetched when storage has some,
	# never waited for; a cycle without them runs at the lower "out_n_plain" rate.
	if missing < 0 and not waiting:
		for e in rc.get("opt", []):
			var r: int = e[0]
			if b.inp[r] < int(e[1]) * bt and b.inp_inc[r] == 0 and c._haul_in(a, b, r):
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
	if t.has("rc"):
		arrive_crafts(c, a, b)
		return
	if b.kind == Pad.KIND:
		Pad.arrive(c, a, b)
		return
	var d := Levels.row(b)
	if not d.has("craft"):   # it reached that level while the worker walked
		c._end(a)
		return
	var rc: Dictionary = d.craft
	var bt := Levels.batch_of(d)
	for e in rc.ins:
		if b.inp[e[0]] < int(e[1]) * bt:
			c._end(a)
			return
	for e in rc.ins:
		b.inp[e[0]] -= int(e[1]) * bt
	var opt := true
	for e in rc.get("opt", []):
		opt = opt and b.inp[e[0]] >= int(e[1]) * bt
	if rc.has("opt"):
		t.opt = opt
		if opt:
			for e in rc.opt:
				b.inp[e[0]] -= int(e[1]) * bt
	t.w = true
	if bt > 1:
		t.bt = bt   # LV-B2: the batch this cycle took, so a finish or release after an upgrade matches what went in
	a.work = int(rc.ticks) * 10000 / Levels.speed_of(d)   # = ticks x 100 at speed 100 (every L1 and pre-levels row)

## The recipe of a cycle under way. A level without one (power, 6 and 7) ends a cycle begun before it as its kind does.
static func _begun_craft(b: Dictionary) -> Dictionary:
	var d := Levels.row(b)
	return d.craft if d.has("craft") else Defs.bdef(b.kind).craft

## A cycle finished.
static func finish_craft(c, a: Dictionary) -> void:
	var b = c.building(a.task.b)
	if b != null and a.task.has("rc"):
		finish_crafts(c, a, b)
	elif b != null and b.kind == Pad.KIND:
		Pad.finish(c, b)
	elif b != null:
		var rc := _begun_craft(b)
		var n := int(rc.out_n)
		if rc.has("opt") and not a.task.get("opt", false):
			n = int(rc.out_n_plain)
		n *= int(a.task.get("bt", 1))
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
						c.deposit_ended(r)
			"research":
				for id in c.tech.add_points(n):
					c._event("Research complete: %s." % c.tech.name_of(id))
			"fuel":
				b.fuel = mini(Defs.GEN_FUEL_MAX + n, int(b.get("fuel", 0)) + n)
			"crop":   # lane farm-levels: an indoor farm, one field's harvest a batch, wheat or food as out in the fields
				var wheat: bool = c.grows_wheat()
				var cr: int = Defs.Res.WHEAT if wheat else Defs.Res.FOOD
				var cn: int = (Defs.WHEAT_YIELD if wheat else Defs.CROP_YIELD) * int(a.task.get("bt", 1))
				b.out[cr] += cn
				c.produced[cr] += cn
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
	if b != null and t.has("rc"):
		release_crafts(c, t, b)
	elif b != null and b.kind == Pad.KIND:
		Pad.release(b)
	elif b != null:
		var rc := _begun_craft(b)
		var bt := int(t.get("bt", 1))
		for e in rc.ins:
			b.inp[e[0]] += int(e[1]) * bt
		if t.get("opt", false):
			for e in rc.opt:
				b.inp[e[0]] += int(e[1]) * bt

# --- v0.2.1 L12: workshops with a recipe menu ("crafts") ---------------------------------------
# Plan 7.1: a building whose def has "crafts" (and no single "craft", or more than one row) picks a
# row per cycle. Arms rows: a public workshop (own 0) fills the public order queue
# (Arms.next_public_job), output to the armoury (Arms.add + job_done); a family workshop fills its
# market deals (ArmsMarket.next_job), output ArmsMarket.made. Grade per finished cycle =
# Arms.grade_for(colony, bid). Res rows (powder mill, refinery): rotate between outputs, output to
# b.out like any recipe. Inputs come through the normal haul-in (public stockpile, or the owner's
# share when citizens are on). A short input sets b.need and re-checks every IDLE_WAIT ticks.
# Integer math, ascending row / queue order, no RNG. Tasks carry "rc" = the row index.

## True when this def runs on its "crafts" menu (single-row material works keep the old path).
static func uses_crafts(d: Dictionary) -> bool:
	if not d.has("crafts") or d.crafts.size() == 0:
		return false
	return d.crafts.size() > 1 or not d.has("craft")

static func _arms(c):
	return c.get("arms")         # colony.arms (L5)

static func _market(c):
	return c.get("arms_market")  # colony.arms_market (L5)

static func _tech_ok(c, row: Dictionary) -> bool:
	var tk := str(row.get("tech", ""))
	return tk == "" or c.tech.has(tk)

## How much of res r this building can still get: already in or on the way, plus what the
## stockpile can give it (the owner's share when citizens are on).
static func _can_get(c, b: Dictionary, r: int) -> int:
	var n: int = b.inp[r] + b.inp_inc[r]
	var avail: int = c.stock[r] - c.stock_reserved[r]
	if c.cit_host != null:
		avail = mini(avail, c.cit_host.avail_for(b, r))
	return n + maxi(0, avail)

## First input of the row this building can't get enough of: res id, NEED_ARMS + item, or -2 (none short).
static func _short(c, b: Dictionary, row: Dictionary) -> int:
	for e in row["in"]:
		if _can_get(c, b, int(e[0])) < int(e[1]):
			return int(e[0])
	for e in row.get("arms_in", []):
		var arms = _arms(c)
		if int(b.get("own", 0)) != 0 or arms == null or arms.total(int(e[0])) < int(e[1]):
			return NEED_ARMS + int(e[0])
	return -2

## Row index of an arms row making `item`, tech-unlocked, and (full) with every input gettable.
static func _row_for(c, b: Dictionary, d: Dictionary, item: int, full: bool) -> int:
	var rows: Array = d.crafts
	for i in rows.size():
		var row: Dictionary = rows[i]
		if not row.get("arms", false) or int(row.out) != item or not _tech_ok(c, row):
			continue
		if not full or _short(c, b, row) == -2:
			return i
	return -1

static func _set_need(b: Dictionary, v: int) -> void:
	if int(b.get("need", -2)) != v:
		b["need"] = v

static func _clear_need(b: Dictionary) -> void:
	if b.has("need"):
		b.erase("need")

## The row this cycle makes, or -1 (idle: no order, tech-locked, or an input short; b.need says which).
static func pick_row(c, b: Dictionary, d: Dictionary) -> int:
	var rows: Array = d.crafts
	if rows[0].get("arms", false):
		var item := -1
		if int(b.get("own", 0)) == 0:
			var arms = _arms(c)
			if arms == null:
				_set_need(b, NEED_ORDERS)
				return -1
			item = arms.next_public_job(func(it: int) -> bool: return _row_for(c, b, d, it, true) >= 0)
			if item >= 0:
				_clear_need(b)
				return _row_for(c, b, d, item, true)
			item = arms.next_public_job(func(it: int) -> bool: return _row_for(c, b, d, it, false) >= 0)
		else:
			var market = _market(c)
			item = market.next_job(int(b.id)) if market != null else -1
			if item >= 0:
				var i := _row_for(c, b, d, item, true)
				if i >= 0:
					_clear_need(b)
					return i
		var j := _row_for(c, b, d, item, false) if item >= 0 else -1
		_set_need(b, _short(c, b, rows[j]) if j >= 0 else NEED_ORDERS)
		return -1
	# Res rows: rotate after the last row made; a row whose output an earlier row also makes
	# yields to that earlier row when it can run (refinery: oil before coal).
	var n := rows.size()
	var start := int(b.get("rr", -1))
	var first_ok := -1
	for k in n:
		var i := (start + 1 + k) % n
		var row: Dictionary = rows[i]
		if not _tech_ok(c, row):
			continue
		if first_ok < 0:
			first_ok = i
		if _short(c, b, row) != -2:
			continue
		for j in i:
			if int(rows[j].out) == int(row.out) and _tech_ok(c, rows[j]) and _short(c, b, rows[j]) == -2:
				i = j
				break
		_clear_need(b)
		return i
	_set_need(b, _short(c, b, rows[first_ok]) if first_ok >= 0 else NEED_ORDERS)
	return -1

## Haul one short input in; like colony._haul_in, but the buffer holds at least one full cycle
## (vehicle rows need up to 45 steel; Automation.in_cap reads only the single "craft").
static func _haul_row(c, a: Dictionary, b: Dictionary, r: int, need: int) -> bool:
	var space: int = maxi(Automation.in_cap(b), need) - b.inp[r] - b.inp_inc[r]
	var avail: int = c.stock[r] - c.stock_reserved[r]
	if c.cit_host != null:
		avail = mini(avail, c.cit_host.avail_for(b, r))
	var n := mini(Levels.trip(b), mini(space, avail))
	# merge lv-port: levels' trip size (Levels.trip) + main's haul stall fix (5n+1 rows): a carry that finishes the
	# row's shortfall is never refused as too small
	if n <= 0 or (space < 2 and b.inp[r] > 0 and b.inp[r] + b.inp_inc[r] + n > need):
		return false
	c.stock_reserved[r] += n
	b.inp_inc[r] += n
	a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
	return true

static func think_crafts(c, a: Dictionary, b: Dictionary, d: Dictionary) -> void:
	if int(d.get("power_use", 0)) > 0 and int(b.get("pw", 0)) <= 0:
		a.wait = 60
		return
	var i := pick_row(c, b, d)
	if i < 0:
		a.wait = IDLE_WAIT
		return
	var row: Dictionary = d.crafts[i]
	var missing := -1
	var miss_n := 0
	var waiting := false
	for e in row["in"]:
		var r: int = e[0]
		if b.inp[r] < int(e[1]):
			if b.inp_inc[r] > 0:
				waiting = true
			elif missing < 0:
				missing = r
				miss_n = int(e[1])
	if missing < 0 and not waiting:
		b["rr"] = i
		a.task = {"k": "craft", "s": "go", "b": b.id, "rc": i}
	elif missing >= 0 and _haul_row(c, a, b, missing, miss_n):
		pass
	else:
		a.wait = 30 if waiting else 60

static func arrive_crafts(c, a: Dictionary, b: Dictionary) -> void:
	var t: Dictionary = a.task
	var d := Defs.bdef(b.kind)
	var i := int(t.rc)
	if not d.has("crafts") or i < 0 or i >= d.crafts.size():
		c._end(a)
		return
	var row: Dictionary = d.crafts[i]
	for e in row["in"]:
		if b.inp[int(e[0])] < int(e[1]):
			c._end(a)
			return
	var got: Array = []
	if row.has("arms_in"):
		var arms = _arms(c)
		for e in row.arms_in:
			if int(b.get("own", 0)) != 0 or arms == null or arms.total(int(e[0])) < int(e[1]):
				_give_back(arms, got)
				c._end(a)
				return
			for gn in arms.take_best(int(e[0]), int(e[1])):
				got.append([int(e[0]), int(gn[0]), int(gn[1])])
	for e in row["in"]:
		b.inp[int(e[0])] -= int(e[1])
	if got.size() > 0:
		t.ai = got
	t.w = true
	a.work = int(row.ticks) * 100

static func _give_back(arms, got: Array) -> void:
	if arms == null:
		return
	for g in got:
		arms.add(int(g[0]), int(g[1]), int(g[2]))

static func finish_crafts(c, a: Dictionary, b: Dictionary) -> void:
	var d := Defs.bdef(b.kind)
	var i := int(a.task.rc)
	if not d.has("crafts") or i < 0 or i >= d.crafts.size():
		return
	var row: Dictionary = d.crafts[i]
	var n := int(row.n)
	var out := int(row.out)
	if not row.get("arms", false):
		b.out[out] += n
		c.produced[out] += n
		return
	var g := ArmsScr.grade_for(c, int(b.id))
	if int(b.get("own", 0)) == 0:
		var arms = _arms(c)
		if arms != null:
			arms.add(out, g, n)
			arms.job_done(out)
	else:
		var market = _market(c)
		if market != null:
			market.made(int(b.id), out, g, n)

static func release_crafts(c, t: Dictionary, b: Dictionary) -> void:
	var d := Defs.bdef(b.kind)
	var i := int(t.rc)
	if not d.has("crafts") or i < 0 or i >= d.crafts.size():
		return
	for e in d.crafts[i]["in"]:
		b.inp[int(e[0])] += int(e[1])
	if t.has("ai"):
		_give_back(_arms(c), t.ai)

## What a menu workshop is waiting for: a Res id, NEED_ARMS + arms id, NEED_ORDERS, or -2 (nothing).
static func waiting_for(b: Dictionary) -> int:
	return int(b.get("need", -2))

## "waiting for iron" / "waiting for artillery guns" / "no orders" / "" (for the UI, L16).
static func waiting_text(b: Dictionary) -> String:
	var v := waiting_for(b)
	if v == NEED_ORDERS:
		return "no orders"
	if v >= NEED_ARMS and v - NEED_ARMS < ARMS_NAMES.size():
		return "waiting for " + str(ARMS_NAMES[v - NEED_ARMS])
	if v >= 0 and v < Defs.RES_NAMES.size():
		return "waiting for " + str(Defs.RES_NAMES[v])
	return ""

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
			var d := Levels.row(b)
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
	var d := Levels.row(b)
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
	if b.workers > 0 and uses_crafts(d) and b.has("need"):
		return waiting_text(b)
	if Automation.target_reached(c, b):
		# Lane fs-fix-econ #4: a firm's building in a chartered town is not at a target: the economy's firm makes its
		# goods for the market (or rests for want of buyers or money). Say which, not "target reached".
		if c.cit != null and c.cit_host != null:
			var fw: String = c.cit_host.firm_why(b)
			if fw != "":
				return fw
			var rs: String = c.cit_host.rest_status(b)    # small-5: it waits for an input the town keeps, at 0 of its good
			if rs != "":
				return rs
		return "target reached"
	if int(d.get("power_use", 0)) > 0 and b.workers > 0 and int(b.get("pw", 0)) < 100:
		return "low power"
	if d.has("craft") and str(d.craft.out) == "fuel" and int(b.get("fuel", 0)) <= 0 and b.inp[R.COAL] == 0:
		return "no fuel"
	if int(b.get("wear", 0)) >= Defs.WEAR_REPAIR_AT:
		return "worn"
	if b.kind == Pad.KIND and b.workers > 0:
		var miss := Pad.missing(c, b)
		if miss >= 0:
			return "needs %s" % Defs.RES_NAMES[miss]
	return ""

## Extra capacity a finished storage building gets from tech (bigger warehouses). LV-B2 (doc 2.3): "Big storage" adds
## its % to every storage building at L2 and up (the warehouse is storage L2, so today's numbers are unchanged).
static func store_bonus(c, b: Dictionary) -> int:
	if Levels.family(String(b.kind)) != "storage" or Levels.lv(b) < 2:
		return 0
	return int(Levels.row(b).store) * (c.tech.bonus_pct("big_storage") - 100) / 100

# --- Roads ---------------------------------------------------------------------------------------

## True if a road can go on tile (x, y) as far as the ground goes (passable, nothing standing on it).
static func road_ground(world, x: int, y: int) -> bool:
	return world.passable(x, y) and not ROAD_COVER.has(world.tile(x, y))

## Tiles of an L-shaped run: along x from (x, y) to x2, then along y to y2 (wrap-safe, capped). A start row off the
## map gives no run; an end row off it (a drag past the map's edge) ends at the edge. A command's y2 sizes the loop below,
## so it is bounded first.
static func road_run(x: int, y: int, x2: int, y2: int) -> Array:
	var out: Array = []
	if y < 0 or y >= Defs.WORLD_H:
		return out
	y2 = clampi(y2, 0, Defs.WORLD_H - 1)
	var dx := Defs.wrap_dx(x2, x)
	var sx := signi(dx)
	for i in mini(absi(dx) + 1, ROAD_RUN_MAX):          # (never more than it keeps)
		out.append(Vector2i(posmod(x + sx * i, Defs.WORLD_W), y))
	var sy := signi(y2 - y)
	for i in range(1, mini(absi(y2 - y), ROAD_RUN_MAX - out.size()) + 1):
		out.append(Vector2i(posmod(x2, Defs.WORLD_W), y + sy * i))
	return out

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
		if not Outposts.in_land(c, p):   # home square or an own outpost claim
			why = Outposts.E_TOO_FAR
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
