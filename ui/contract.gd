extends RefCounted
## The UI's view of the stage-2 sim contract: the hero's pack, the building catalog, cost text and
## the exact command dictionaries (same shapes as sim/commands.gd; kept here so screens build them
## in one place). Resource ids in commands are Defs.RES_IDS ("cut_stone").

const Defs = preload("res://sim/defs.gd")

const STORAGE_KINDS := ["storage", "warehouse", "crate"]
const CHEATS := ["time_set", "weather", "give", "tp", "spawn", "difficulty", "speed"]

## Every placeable building: Array of {id, name, category, cost: {res_id: n}, size, desc} (Defs.catalog()).
static func catalog() -> Array:
	return Defs.catalog()

static var _entries := {}   # id -> catalog_all() entry, built once (the catalog is static data); read-only

## Any build-menu entry by id (stage 1-2, stage 3 or the road; catalog_all()); {} if unknown.
## Shared dict: read it, never write it.
static func entry(id: String) -> Dictionary:
	if _entries.is_empty():
		for e in catalog_all():
			_entries[String(e.get("id", ""))] = e
	return _entries.get(id, {})

static func is_buildable(id: String) -> bool:
	return id != "" and (Defs.BUILD_ORDER.has(id) or Defs.BUILD_ORDER_S3.has(id) or id == ROAD)

# --- Stage 3 (lane s3b): stage 3 kinds + the road tool in the build menu ----------------------
const Tech = preload("res://sim/tech.gd")
const ROAD := "road"   # hotbar/catalog pseudo-item: lays road tiles (Commands.road), not a building

## Every entry the build menu can show: catalog() + Defs.catalog_s3() (with "tech" = unlocking node id,
## "" = always) + the road ({"road": true, "tech": node with rule "roads"}). Locked ones are listed too.
static func catalog_all() -> Array:
	var out := catalog()
	out.append_array(Defs.catalog_s3())
	out.append({"id": ROAD, "name": "Road", "category": "Industry", "cost": {"stone": Defs.ROAD_COST},
		"size": Vector2i(1, 1), "tech": _rule_node("roads"), "road": true,
		"desc": "Paved tiles: everyone walks faster on them. 1 stone a tile (cut stone when out), refunded when removed."})
	return out

## The tech node `id` still needs ("" = unlocked, or not a stage 3 item).
static func unlock_node(sim, id: String) -> String:
	var tech = sim.colony.tech if sim != null and sim.colony != null else null
	if id == ROAD:
		return "" if tech != null and tech.rule_unlocked("roads") else _rule_node("roads")
	if not Defs.is_s3_kind(id):
		return ""
	if tech != null and tech.kind_unlocked(id):
		return ""
	return String(Defs.bdef(id).get("tech", ""))

static func is_unlocked(sim, id: String) -> bool:
	return unlock_node(sim, id) == ""

## "Research Smelting first" for a locked item, else "".
static func locked_text(sim, id: String) -> String:
	var n := unlock_node(sim, id)
	if n == "":
		return ""
	for d in Tech.NODES:
		if d.id == n:
			return "Research %s first" % d.name
	return "Research %s first" % n

static func _rule_node(rule: String) -> String:
	for d in Tech.NODES:
		if d.rule == rule:
			return d.id
	return ""

## "15 logs, 4 stone" from a cost given as {res_id: n} (catalog) or a per-resource Array (Defs.BUILDINGS).
static func cost_text(cost) -> String:
	var parts: Array = []
	if cost is Dictionary:
		for k in cost:
			var r := Defs.res_index(k)
			if int(cost[k]) > 0:
				parts.append("%d %s" % [int(cost[k]), Defs.RES_NAMES[r] if r >= 0 else str(k)])
	elif cost is Array:
		for r in mini(cost.size(), Defs.RES_COUNT):
			if int(cost[r]) > 0:
				parts.append("%d %s" % [int(cost[r]), Defs.RES_NAMES[r]])
	return "free" if parts.is_empty() else ", ".join(parts)

# --- The hero's pack (Hero carrying; sim.pack is keyed by Defs.RES_IDS) --------------------

static func has_pack(sim) -> bool:
	return sim != null and "pack" in sim

static func pack(sim) -> Dictionary:
	return sim.pack if has_pack(sim) else {}

static func pack_total(sim) -> int:
	return int(sim.pack_total()) if has_pack(sim) else 0

static func pack_limit(sim) -> int:
	return int(sim.pack_limit()) if has_pack(sim) else 0

## Amount of a resource in the pack; res = id ("cut_stone"), display name or index.
static func pack_amount(sim, res) -> int:
	var r := Defs.res_index(res)
	if not has_pack(sim) or r < 0:
		return 0
	return int(sim.pack.get(Defs.RES_IDS[r], 0))

static func is_storage(sim, id: int) -> bool:
	if sim == null or id == 0:
		return false
	var b = sim.colony.building(id)
	return b != null and STORAGE_KINDS.has(String(b.kind)) and bool(b.get("done", true))

# --- Command dictionaries (exact shapes, as sim/commands.gd) --------------------------------

## res "" = everything in the pack (n ignored); n -1 = all of that resource. res = a Defs.RES_IDS id.
static func pack_deposit(tick: int, storage_id: int, res: String = "", n: int = -1) -> Dictionary:
	return {"type": "pack_deposit", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## n -1 = as much as fits.
static func pack_withdraw(tick: int, storage_id: int, res: String, n: int) -> Dictionary:
	return {"type": "pack_withdraw", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

static func deconstruct(tick: int, id: int) -> Dictionary:
	return {"type": "deconstruct", "tick": tick, "id": id}

static func cheat(tick: int, name: String, args: Array) -> Dictionary:
	return {"type": "cheat", "tick": tick, "name": name, "args": args}
