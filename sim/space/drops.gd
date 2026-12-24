extends RefCounted
## Soldiers who came down from orbit onto one planet, kept with that planet's Sim (sim.drops) on its own tick: who sent
## them, against whom, where the ship can lift them, and each one's record so he goes home as he came.
## ROUND 0: every name the later lanes call, with the empty answer. No Sim holds one yet (lane O3). No rows = {}.

const MAX_PID := 6
const MAX_ROWS := 4096
const FAR := 30                                     # tiles from any building where soldiers may come down
const LIFT_NEAR := 8                                # tiles from the row's place where a ship picks them up
const E_LATER := "Soldiers can't drop from orbit yet."

var rows: Array = []                                # {pid, foe, x, y, men: unit id -> the soldier's record}, in landing order

func is_empty() -> bool:
	return rows.is_empty()

## Why player `pid` can't drop soldiers on tile (x, y) of planet `sim`, "" = he can. Only looks.
static func error(_sim, _pid: int, _x: int, _y: int) -> String:
	return E_LATER

## Player `pid`'s squads step out at tile `at` to fight player `foe`. "" or why not.
static func land(_sim, _pid: int, _foe: int, _squads: Array, _at: Vector2i) -> String:
	return E_LATER

## The soldiers of row `row` who stand near enough go back up: their records, taken off the planet.
static func lift(_sim, _pid: int, _row: int) -> Array:
	return []

## Takes the men who died off the rows and tells their families at home. After the planet's step.
func on_dead(_u) -> void:
	pass

# --- Save / hash -------------------------------------------------------------------------------------------------------

func to_dict() -> Dictionary:
	if is_empty():
		return {}
	var out := []
	for r: Dictionary in rows:
		var men := []
		for id: int in _ids(r.men):
			men.append([id, r.men[id].duplicate(true)])
		out.append({"pid": r.pid, "foe": r.foe, "x": r.x, "y": r.y, "men": men})
	return {"rows": out}

func from_dict(d: Dictionary) -> void:
	rows = []
	for e: Dictionary in d.get("rows", []):
		var men := {}
		for m: Array in e.men:
			men[int(m[0])] = (m[1] as Dictionary).duplicate(true)
		rows.append({"pid": int(e.pid), "foe": int(e.foe), "x": int(e.x), "y": int(e.y), "men": men})

func canonical() -> Array:
	return rows.map(func(r: Dictionary) -> Array: return [r.pid, r.foe, r.x, r.y, _ids(r.men)])

static func _ids(men: Dictionary) -> Array:
	var ids := men.keys()
	ids.sort()
	return ids

## What is wrong with the "drops" part of a planet's save, "" = fine.
static func problem(d) -> String:
	const BAD := "bad landed soldiers in the save"
	if typeof(d) != TYPE_DICTIONARY or typeof(d.get("rows", [])) != TYPE_ARRAY or d.get("rows", []).size() > MAX_ROWS:
		return BAD
	var seen := {}                                  # a soldier is in one row only
	for r in d.get("rows", []):
		if typeof(r) != TYPE_DICTIONARY or not ["pid", "foe", "x", "y"].all(func(k): return _whole(r.get(k))) \
				or r.pid < 0 or r.pid >= MAX_PID or r.foe < 0 or r.foe >= MAX_PID or int(r.pid) == int(r.foe) \
				or typeof(r.get("men")) != TYPE_ARRAY:
			return BAD
		var last := 0
		for m in r.men:
			if typeof(m) != TYPE_ARRAY or m.size() != 2 or not _whole(m[0]) or m[0] <= last or seen.has(int(m[0])) \
					or typeof(m[1]) != TYPE_DICTIONARY:
				return BAD
			last = int(m[0])
			seen[last] = true
	return ""

static func _whole(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and v == floor(v) and absf(v) < 9.0e15)
