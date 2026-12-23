extends RefCounted
## Stage 3 automation rules, per building (fields on the building dict, saved with it):
## `target` (workers stop while storage holds >= target of the output), `restock` (haulers keep
## this many of each input in the buffer, staffed or not), `prio` (0 low / 1 normal / 2 high:
## haulers and auto-assign serve high first, low last), plus the colony-wide `auto_assign`.
## Static helpers over the colony; the colony calls them from its thinking hooks.

const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")   # SPACE pad: the launch pad and the rocket on it
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B2: buffers and workers by level
const R = Defs.Res

const RULE_TECH := {"target": "work_orders", "prio": "work_orders", "restock": "logistics", "auto_assign": "logistics"}

static func prio(b: Dictionary) -> int:
	return int(b.get("prio", 1))

## The resource a building makes (what its target counts), -1 if none.
static func output_res(c, b: Dictionary) -> int:
	var d := Defs.bdef(b.kind)
	if d.has("gather"):
		return int(Defs.GATHER[d.gather[0]][0])
	if d.has("recipe"):
		return int(d.recipe.out)
	if d.has("craft"):
		var out = d.craft.out
		if typeof(out) == TYPE_INT:
			return int(out)
		if str(out) == "deposit":
			return int(b.get("ore", -1))
		return -1
	match b.kind:
		"farm":
			return R.WHEAT if c.grows_wheat() else R.FOOD
		"ranch":
			return R.WOOL
	return -1

## Inputs per work cycle: Array of [res, n].
static func inputs(b: Dictionary) -> Array:
	var d := Defs.bdef(b.kind)
	if d.has("recipe"):
		return [[int(d.recipe["in"]), int(d.recipe.in_n)]]
	if d.has("craft"):
		return d.craft.ins
	return []

static func input_list(_c, b: Dictionary) -> Array:
	return inputs(b)

static func target_reached(c, b: Dictionary) -> bool:
	var t := int(b.get("target", 0))
	if t <= 0:
		return c.cit != null and c.cit_host.pub_stocked(b)   # citizens (lane cit-idle2): a public building's default line
	var r := output_res(c, b)
	return r >= 0 and int(c.stock[r]) >= t

## Input buffer size haulers fill to: the restock rule (never less than one batch takes: rel-fix, a workshop that may
## not hold a batch never works again), else the recipe's cap.
static func in_cap(b: Dictionary) -> int:
	var n := int(b.get("restock", 0))
	return maxi(n, batch_need(b)) if n > 0 else auto_cap(b)

## The most of any one input a single batch takes at the building's level: the least a "Keep" rule can mean.
static func batch_need(b: Dictionary) -> int:
	var n := 0
	for e in inputs(b):
		n = maxi(n, int(e[1]))
	return n * Levels.batch_of(Levels.row(b))

## The same without a restock rule: the recipe's cap at the building's own level (the panel's "auto N").
static func auto_cap(b: Dictionary) -> int:
	var d := Levels.row(b)
	var rc: Dictionary = d.get("recipe", d.get("craft", {}))
	return int(rc.get("cap", Defs.SAWMILL_INPUT_CAP)) * load_of(b)   # LV-B2: x LOAD

## How many times the kind's buffers building b holds at its level.
static func load_of(b: Dictionary) -> int:
	return maxi(1, int(Levels.row(b).get("load", 1)))

## Command: set a rule on a building. "" = done, else why not.
static func set_rule(c, id: int, rule: String, v: int) -> String:
	var b = c.building(id)
	if b == null:
		return "no such building"
	if not c.tech.rule_unlocked(RULE_TECH[rule]):
		return "research %s first" % c.tech.name_of(RULE_TECH[rule])
	match rule:
		"target":
			if output_res(c, b) < 0:
				return "it makes nothing to count"
			v = clampi(v, 0, Defs.TARGET_MAX)
		"restock":
			if inputs(b).is_empty():
				return "it takes no inputs"
			v = clampi(v, 0, Defs.RESTOCK_MAX * load_of(b))   # LV-B2: x LOAD
		"prio":
			v = clampi(v, 0, 2)
	if (rule == "prio" and v == 1) or (rule != "prio" and v == 0):
		b.erase(rule)                   # default: keep the dict (and old saves) unchanged
	else:
		b[rule] = v
	return ""

static func set_auto_assign(c, on: bool) -> String:
	if on and not c.tech.rule_unlocked(RULE_TECH.auto_assign):
		return "research %s first" % c.tech.name_of(RULE_TECH.auto_assign)
	c.auto_assign = on
	return ""

# --- Hauling (idle colonists) -------------------------------------------------------------

## Before the normal hauling steps: repairs (1 part to a worn machine), then high-priority
## buildings' outputs and inputs.
static func idle_first(c, a: Dictionary) -> bool:
	if c.stock[R.PARTS] - c.stock_reserved[R.PARTS] > 0:
		for b in c.buildings:
			if b.done and int(b.get("wear", 0)) >= Defs.WEAR_REPAIR_AT and b.inp[R.PARTS] + b.inp_inc[R.PARTS] == 0 \
					and not c._skip_unreachable(b):
				c.stock_reserved[R.PARTS] += 1
				b.inp_inc[R.PARTS] += 1
				a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": R.PARTS, "n": 1}
				return true
	return _serve(c, a, 2, c.buildings)

## After the normal steps: stage 3 buildings' inputs and restock rules (normal priority), then
## low-priority buildings.
static func idle_last(c, a: Dictionary) -> bool:
	# fs-perf-2: one walk over every building; the low-priority pass then walks only the finished priority-0 ones the
	# first walk noted, in building order (nothing in the normal pass changes done or prio). Same buildings, same order.
	var low: Array = []
	return _serve(c, a, 1, c.buildings, low) or (not low.is_empty() and _serve(c, a, 0, low))

## Serve buildings of one priority: empty outputs (>= 1; normal ones are emptied by the colony's
## own step at >= 3), then fill inputs (emptiest first).
## bs: the buildings to walk (c.buildings, or idle_last's priority-0 list); low (fs-perf-2): when given, gets the
## finished priority-0 buildings passed over.
static func _serve(c, a: Dictionary, p: int, bs: Array, low = null) -> bool:
	for b in bs:
		# lane fs-perf: prio(b) inline (no call per building); every test here only reads, so the order is free
		if not b.done:
			continue
		var bp := int(b.get("prio", 1))
		if bp != p:
			if bp == 0 and low != null:
				low.append(b)
			continue
		if c._skip_unreachable(b) or int(b.get("fire", 0)) > 0:
			continue
		if p == 1:
			var ki := _kind_inputs(b.kind)
			if ki == 0:
				continue          # lane perf-city2: _wants_inputs is false for a kind with no inputs (and p 1 never empties)
			if ki == 1 and int(b.get("restock", 0)) <= 0:
				# lane fs-perf: a normal-priority recipe building with no restock rule: _wants_inputs is false (the
				# colony's step 4 feeds it). Its only side effect is kept: target_reached's pub_stocked look (its
				# _site_need fills a per-tick memo), asked exactly when _wants_inputs asked it.
				if b.workers > 0 and int(b.get("target", 0)) <= 0 and c.cit != null:
					c.cit_host.pub_stocked(b)
				continue
		if p != 1 and int(Levels.row(b).cap) > 0 and c._haul_out(a, b, 1):
			return true
		if _wants_inputs(c, b, p) and _feed(c, a, b):
			return true
	return false

## Lane perf-city2: inputs(b) is not empty, per kind (it reads only the kind's def; defs never change at run time).
static var _has_in := {}

static func _kind_has_inputs(kind: String) -> bool:
	var v = _has_in.get(kind)
	if v == null:
		v = not inputs({"kind": kind}).is_empty()
		_has_in[kind] = v
	return v

## Lane fs-perf: per kind, 0 = no inputs, 1 = a recipe (inputs() and _wants_inputs test "recipe" first), 2 = other
## inputs (craft). Reads only the kind's def, like _has_in.
static var _kin := {}

static func _kind_inputs(kind: String) -> int:
	var v = _kin.get(kind)
	if v == null:
		v = 0 if not _kind_has_inputs(kind) else (1 if Defs.bdef(kind).has("recipe") else 2)
		_kin[kind] = v
	return v

static func _wants_inputs(c, b: Dictionary, p: int) -> bool:
	var d := Defs.bdef(b.kind)
	if inputs(b).is_empty():
		return false
	if int(b.get("restock", 0)) > 0:
		return true
	if b.workers <= 0 or target_reached(c, b):
		return false
	if d.has("recipe"):
		return p != 1                     # normal-priority recipe buildings: the colony's step 4
	if d.has("craft") and str(d.craft.out) == "research" and c.tech.current == "":
		return false
	return true

static func _feed(c, a: Dictionary, b: Dictionary) -> bool:
	var best := -1
	var best_have := 1 << 30
	for e in inputs(b):
		var r: int = e[0]
		var have: int = b.inp[r] + b.inp_inc[r]
		if have < in_cap(b) and c.stock[r] - c.stock_reserved[r] > 0 and have < best_have:
			best = r
			best_have = have
	return best >= 0 and c._haul_in(a, b, best)

# --- Auto-assign ----------------------------------------------------------------------------

## Every AUTO_ASSIGN_TICKS while on: free the workers of buildings at their target, then fill
## open jobs from idle colonists by priority (fewest workers first, then id), keeping some idle
## for hauling; a high-priority opening may take a worker from a low-priority building.
static func tick(c) -> void:
	var cit_on: bool = c.cit != null and c.cit_host != null
	for b in c.buildings:
		if b.done and b.workers > 0 and target_reached(c, b):
			# Lane fs-fix-econ #5: a firm's building in a chartered town (firm_rests) keeps the head count the economy's
			# firm employs (host _firm_sync); zeroing it here every AUTO_ASSIGN_TICKS only had the sync take them back.
			if cit_on and c.cit_host.firm_rests(b):
				continue
			c.set_workers(b.id, 0)
	var keep := maxi(1, c.agents.size() / Defs.AUTO_IDLE_PER)
	var open: Array = []
	for b in c.buildings:
		if b.done and b.workers < Levels.crew_max(b) and _can_work(c, b):
			open.append(b)
	var guard := 0
	while not open.is_empty() and guard < 64:
		guard += 1
		var pick = null
		for b in open:
			if pick == null or prio(b) > prio(pick) or (prio(b) == prio(pick) and b.workers < pick.workers):
				pick = b
		var idle: int = c.idle_count()
		if idle <= keep:
			if prio(pick) == 2:
				_steal_for(c, pick)
			return
		var before: int = pick.workers
		c.set_workers(pick.id, before + 1)
		if pick.workers == before or pick.workers >= Levels.crew_max(pick):
			open.erase(pick)

static func _steal_for(c, b: Dictionary) -> void:
	for i in range(c.buildings.size() - 1, -1, -1):
		var o: Dictionary = c.buildings[i]
		if o.done and o.workers > 0 and prio(o) == 0 and not o.has("eo"):
			c.set_workers(o.id, o.workers - 1)
			c.set_workers(b.id, b.workers + 1)
			return

static func _can_work(c, b: Dictionary) -> bool:
	if target_reached(c, b) or int(b.get("fire", 0)) > 0 or c._skip_unreachable(b):
		return false
	if c.cit != null and int(b.get("own", 0)) != 0:
		return false             # citizens (lane cit1): auto-fill fills public jobs only; families staff their own
	if b.has("eo"):
		return false             # lane fix-1222: a company staffs its own (Colony.set_workers refuses it)
	var d := Defs.bdef(b.kind)
	if d.has("gather") and c.gather_tiles(b.kind, b.x, b.y) == 0:
		return false
	if d.get("deposit", false) and c.deposit_left(int(b.get("dep", -1))) <= 0:
		return false
	if b.kind == Pad.KIND and not Pad.busy(b):
		return false             # SPACE pad: no rocket to build or fill
	if d.has("craft") and str(d.craft.out) == "research" and c.tech.current == "":
		return false
	return true
