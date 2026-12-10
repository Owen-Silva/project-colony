extends RefCounted
## Stage 3 research tree (the colony holds one as `colony.tech`). Contract: sim/STAGE3_CONTRACT.md "Tech".
## Pure data + rules: no nodes, no RNG, no wall-clock. Saved through to_dict / from_dict (JSON-safe).

const Defs = preload("res://sim/defs.gd")
const Hauling = preload("res://sim/hauling.gd")

## Ordered so every node's prereqs come earlier. col = depth in the tree screen, row = lane.
const NODES := [
	{"id": "mining", "name": "Mining", "cost": 20, "req": [], "kinds": ["mine"], "rule": "", "effect": "",
		"desc": "Dig iron ore and coal from deposits with mines.", "col": 0, "row": 0},
	{"id": "fire_safety", "name": "Fire safety", "cost": 25, "req": [], "kinds": ["well"], "rule": "", "effect": "",
		"desc": "Firebreaks and lightning rods: a fire rarely spreads past the building it started in, and lightning strikes less often. Wells help colonists put out fires nearby.", "col": 0, "row": 5},
	{"id": "surveying", "name": "Surveying", "cost": 15, "req": [], "kinds": [], "rule": "", "effect": "",
		"desc": "Shows tile coordinates (yours and the cursor's) on the HUD and map; type X / Y into waypoints.", "col": 0, "row": 1},
	{"id": "work_orders", "name": "Work orders", "cost": 30, "req": [], "kinds": [], "rule": "work_orders", "effect": "",
		"desc": "Set production targets and priorities for buildings.", "col": 0, "row": 3},
	{"id": "carts", "name": "Hand carts", "cost": 20, "req": [], "kinds": [], "rule": "", "effect": "carts",
		"desc": "Haulers push hand carts: three times the load per trip off the ground, and it feels lighter.", "col": 0, "row": 4},
	{"id": "smelting", "name": "Smelting", "cost": 40, "req": ["mining"], "kinds": ["smelter"], "rule": "", "effect": "",
		"desc": "Smelt iron ore with coal into iron.", "col": 1, "row": 0},
	{"id": "better_tools", "name": "Better tools", "cost": 40, "req": ["mining"], "kinds": [], "rule": "", "effect": "tools",
		"desc": "Gathering is 25% faster.", "col": 1, "row": 1},
	{"id": "roads", "name": "Roads", "cost": 40, "req": ["mining"], "kinds": [], "rule": "roads", "effect": "",
		"desc": "Build roads that everyone walks faster on.", "col": 1, "row": 2},
	{"id": "power", "name": "Power", "cost": 60, "req": ["smelting"], "kinds": ["coal_generator", "power_pole"], "rule": "", "effect": "",
		"desc": "Burn coal for power and carry it with poles.", "col": 2, "row": 0},
	{"id": "logistics", "name": "Logistics", "cost": 50, "req": ["work_orders"], "kinds": [], "rule": "logistics", "effect": "",
		"desc": "Haulers restock buildings and idle workers are assigned automatically.", "col": 1, "row": 3},
	{"id": "civics", "name": "Civics", "cost": 100, "req": ["logistics"], "kinds": ["town_hall"], "rule": "", "effect": "",
		"desc": "Plan a Town Hall, where the camp can sign its town charter: money, taxes, wages and businesses.", "col": 2, "row": 4},
	{"id": "machining", "name": "Machining", "cost": 80, "req": ["power"], "kinds": ["machine_shop"], "rule": "", "effect": "",
		"desc": "Machine shops turn iron into parts.", "col": 3, "row": 0},
	{"id": "wind_power", "name": "Wind power", "cost": 70, "req": ["power"], "kinds": ["wind_turbine"], "rule": "", "effect": "",
		"desc": "Wind turbines make free power that follows the wind.", "col": 3, "row": 1},
	{"id": "deep_mining", "name": "Deep mining", "cost": 60, "req": ["better_tools", "smelting"], "kinds": [], "rule": "", "effect": "deep_mining",
		"desc": "Mines dig 25% faster.", "col": 2, "row": 1},
	{"id": "blast_furnace", "name": "Blast furnace", "cost": 70, "req": ["smelting"], "kinds": [], "rule": "", "effect": "blast_furnace",
		"desc": "Smelters work 25% faster.", "col": 2, "row": 2},
	{"id": "long_wires", "name": "Long wires", "cost": 50, "req": ["power"], "kinds": [], "rule": "", "effect": "long_wires",
		"desc": "Power poles reach 50% farther.", "col": 3, "row": 2},
	{"id": "maintenance", "name": "Maintenance", "cost": 60, "req": ["machining"], "kinds": [], "rule": "", "effect": "maintenance",
		"desc": "Machines wear out half as fast.", "col": 4, "row": 0},
	{"id": "big_storage", "name": "Big storage", "cost": 60, "req": ["logistics"], "kinds": [], "rule": "", "effect": "big_storage",
		"desc": "Warehouses hold 50% more.", "col": 2, "row": 3},
]

const EFFECT_PCT := {
	"tools": Defs.TOOLS_PCT, "deep_mining": Defs.DEEP_MINING_PCT, "blast_furnace": Defs.BLAST_FURNACE_PCT,
	"long_wires": Defs.LONG_WIRES_PCT, "big_storage": Defs.BIG_STORAGE_PCT,
	"maintenance": 200,   # wear builds at 100/200 = half speed
	"carts": Hauling.CART_PCT,   # lane hauling: carry per trip off the ground (sim/hauling.gd carry_cap)
}

var done: Dictionary = {}       # id -> true (researched); read it through unlocked(id)
var current: String = ""        # "" = no project
var points: Dictionary = {}     # id -> int banked, kept when you switch away
var queue: Array = []           # ids, researched in order once their prereqs are met

var _idx: Dictionary = {}       # id -> index in NODES (not saved)

func _init() -> void:
	for i in NODES.size():
		_idx[NODES[i].id] = i

func node(id: String) -> Dictionary:
	return NODES[_idx[id]] if _idx.has(id) else {}

func cost(id: String) -> int:
	return int(node(id).get("cost", 0))

func name_of(id: String) -> String:
	return String(node(id).get("name", id))

func unlocked(id: String) -> bool:
	return done.has(id)

func available(id: String) -> bool:
	return _idx.has(id) and not done.has(id) and _missing_req(id) == ""

func progress(id: String) -> int:
	return int(points.get(id, 0))

func kind_unlocked(kind: String) -> bool:
	if not Defs.BUILDINGS_S3.has(kind):
		return true
	var tech_id: String = Defs.BUILDINGS_S3[kind].get("tech", "")
	if tech_id == "":
		return true
	for n in NODES:
		if n.kinds.has(kind):
			return done.has(n.id)
	return done.has(tech_id)

func rule_unlocked(rule: String) -> bool:
	for n in NODES:
		if n.rule == rule:
			return done.has(n.id)
	return false

func bonus_pct(effect: String) -> int:
	for n in NODES:
		if n.effect == effect and effect != "":
			return int(EFFECT_PCT.get(effect, 100)) if done.has(n.id) else 100
	return 100

## "" = ok, else the reason. id "" stops research (banked points stay).
func set_current(id: String) -> String:
	if id == "":
		current = ""
		return ""
	var why := _refuse(id)
	if why != "":
		return why
	var missing := _missing_req(id)
	if missing != "":
		return "needs %s" % name_of(missing)
	current = id
	queue.erase(id)
	return ""

## Queues id after any missing prereqs (deepest first). Starts research if nothing is current.
func queue_add(id: String) -> String:
	var why := _refuse(id)
	if why != "":
		return why
	_queue_with_prereqs(id)
	if current == "":
		current = _pop_queue()
	return ""

func queue_remove(id: String) -> void:
	queue.erase(id)

func queue_clear() -> void:
	queue.clear()

## Adds research points to the current project. Returns the ids finished (in order; can be several).
## Points with no current project, or overflow with nothing left to research, are lost.
func add_points(n: int) -> Array:
	var finished: Array = []
	if current == "" or n <= 0:
		return finished
	points[current] = progress(current) + n
	while current != "" and progress(current) >= cost(current):
		var over := progress(current) - cost(current)
		var id := current
		points.erase(id)
		done[id] = true
		finished.append(id)
		current = _pop_queue()
		if current != "" and over > 0:
			points[current] = progress(current) + over
	return finished

## Cheat: researched at once; the next queued project takes over if it was current.
func unlock(id: String) -> void:
	if not _idx.has(id):
		return
	done[id] = true
	points.erase(id)
	queue.erase(id)
	if current == id:
		current = _pop_queue()

func unlock_all() -> void:
	for n in NODES:
		done[n.id] = true
	current = ""
	points.clear()
	queue.clear()

func to_dict() -> Dictionary:
	var d_done: Array = []
	var d_points: Array = []
	for n in NODES:
		if done.has(n.id):
			d_done.append(n.id)
		if progress(n.id) > 0:
			d_points.append([n.id, progress(n.id)])
	return {"done": d_done, "current": current, "points": d_points, "queue": queue.duplicate()}

## Tolerates {} or missing keys (fresh tree) and drops unknown ids.
func from_dict(d: Dictionary) -> void:
	done = {}
	points = {}
	queue = []
	current = ""
	for id in d.get("done", []):
		if _idx.has(String(id)):
			done[String(id)] = true
	for pair in d.get("points", []):
		if pair is Array and pair.size() == 2 and _idx.has(String(pair[0])) and int(pair[1]) > 0:
			points[String(pair[0])] = int(pair[1])
	var cur: String = String(d.get("current", ""))
	if _idx.has(cur) and not done.has(cur):
		current = cur
	for id in d.get("queue", []):
		var s := String(id)
		if _idx.has(s) and not done.has(s) and s != current and not queue.has(s):
			queue.append(s)

# --- internals -------------------------------------------------------------------------------

func _refuse(id: String) -> String:
	if not _idx.has(id):
		return "unknown"
	if done.has(id):
		return "already researched"
	return ""

## First prereq of id that isn't researched ("" = none).
func _missing_req(id: String) -> String:
	for r in node(id).get("req", []):
		if not done.has(r):
			return r
	return ""

func _queue_with_prereqs(id: String) -> void:
	if done.has(id) or id == current or queue.has(id):
		return
	for r in node(id).req:
		_queue_with_prereqs(r)
	queue.append(id)

## Removes and returns the first queued id whose prereqs are met; blocked entries stay queued.
func _pop_queue() -> String:
	for i in queue.size():
		var id: String = queue[i]
		if available(id):
			queue.remove_at(i)
			return id
	return ""
