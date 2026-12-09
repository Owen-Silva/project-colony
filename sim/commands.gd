extends RefCounted
## Command constructors. A command is a plain Dictionary (JSON/network friendly):
##   { "type": String, "tick": int, ...payload }
## Types: move, pause, speed, place, cancel, workers, gather, difficulty, attack,
## deconstruct, pack_deposit, pack_withdraw, cheat (stage 2).
## "tick" is the sim tick the command takes effect on. The input layer stamps it with the
## sim's current tick; a future network layer would stamp current + input delay. The sim
## applies each command at the start of that tick, so results never depend on frame timing.

## gait: "walk", "sprint" (150 %) or "sneak" (40 %).
static func move(tick: int, dx: int, dy: int, gait: String = "walk") -> Dictionary:
	return {"type": "move", "tick": tick, "dx": dx, "dy": dy, "gait": gait}

static func set_paused(tick: int, on: bool) -> Dictionary:
	return {"type": "pause", "tick": tick, "on": on}

static func set_speed(tick: int, value: int) -> Dictionary:
	return {"type": "speed", "tick": tick, "value": value}

## Place a building with its top-left tile at (x, y). Ignored if the spot is invalid on that tick.
static func place(tick: int, kind: String, x: int, y: int) -> Dictionary:
	return {"type": "place", "tick": tick, "kind": kind, "x": x, "y": y}

## Cancel a construction site (refunds everything delivered or on its way).
static func cancel(tick: int, id: int) -> Dictionary:
	return {"type": "cancel", "tick": tick, "id": id}

## Set how many workers a finished building has (clamped to its cap and to idle colonists).
static func set_workers(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "workers", "tick": tick, "id": id, "n": n}

## Hero gathers the tile at (x, y) by hand; x = -1 stops.
static func gather(tick: int, x: int, y: int) -> Dictionary:
	return {"type": "gather", "tick": tick, "x": x, "y": y}

static func set_difficulty(tick: int, value: int) -> Dictionary:
	return {"type": "difficulty", "tick": tick, "value": value}

## Hero melee: while on, the hero swings whenever ready at the creature `id` if it is in reach,
## else the nearest creature in reach (id 0 = nearest). Held like the move intent.
static func attack(tick: int, on: bool, id: int = 0) -> Dictionary:
	return {"type": "attack", "tick": tick, "on": on, "id": id}

# --- Stage 2 (contract with the controls UI: exact shapes) -------------------------------------

## Remove a finished building (or cancel a site); its build cost comes back into storage
## (what fits). The supply crate can't be removed. The UI's hold-to-break sends this once.
static func deconstruct(tick: int, id: int) -> Dictionary:
	return {"type": "deconstruct", "tick": tick, "id": id}

## Hero pack -> storage. res "" = everything in the pack; n -1 = all of that resource.
## res is a resource id ("cut_stone"; Defs.RES_IDS). The hero must be within HERO_USE_REACH of
## storage building `storage_id` (crate, storage, warehouse); capped by free storage space.
static func pack_deposit(tick: int, storage_id: int, res: String = "", n: int = -1) -> Dictionary:
	return {"type": "pack_deposit", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## Storage -> hero pack. n -1 = as much as fits. Capped by the pack limit and unreserved stock.
static func pack_withdraw(tick: int, storage_id: int, res: String, n: int) -> Dictionary:
	return {"type": "pack_withdraw", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## Console cheats (deterministic, replayable). name / args:
##   time_set ["day"|"noon"|"night"|"midnight"|ticks]   weather ["clear"|"storm", seconds?]
##   give [res, n] (into storage, what fits; n < 0 removes)   tp [x, y] (tiles)
##   spawn [kind ("grazer"|"stalker"), n = 1] (near the hero)   difficulty [name or 0..2]
##   speed [1..3]
static func cheat(tick: int, name: String, args: Array = []) -> Dictionary:
	return {"type": "cheat", "tick": tick, "name": name, "args": args}

# --- Stage 3 (NOTES "Stage 3 contract") ---------------------------------------------------

## Research project ("" = stop). The id goes in "node" (saved commands cast "id" to int).
static func research_set(tick: int, node: String) -> Dictionary:
	return {"type": "research_set", "tick": tick, "node": node}

## op "add" (also queues missing prereqs first), "remove" or "clear".
static func research_queue(tick: int, node: String, op: String = "add") -> Dictionary:
	return {"type": "research_queue", "tick": tick, "node": node, "op": op}

## Production target: workers stop while storage holds >= n of the output (0 = off).
static func set_target(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "set_target", "tick": tick, "id": id, "n": n}

## Auto-restock: haulers keep n of each input in the building (0 = the default 8).
static func set_restock(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "set_restock", "tick": tick, "id": id, "n": n}

## Priority for haulers and auto-assign: 0 low, 1 normal, 2 high.
static func set_priority(tick: int, id: int, value: int) -> Dictionary:
	return {"type": "set_priority", "tick": tick, "id": id, "value": value}

static func auto_assign(tick: int, on: bool) -> Dictionary:
	return {"type": "auto_assign", "tick": tick, "on": on}

## Road on an L-shaped run (along x first, then y); one tile when x2/y2 are left out.
static func road(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "road", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

static func road_remove(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "road_remove", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## Waypoints (lane mapfog; applied by sim/explore.gd). color = index into Explore.WP_COLORS.
static func waypoint_add(tick: int, x: int, y: int, name: String, color: int) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "add", "x": x, "y": y, "name": name, "color": color}

## lane qol-wp: with `at` (a tile; Surveying's X / Y boxes) the edit also moves it (x wraps, y clamps; not Home).
static func waypoint_edit(tick: int, id: int, name: String, color: int, at = null) -> Dictionary:
	var c := {"type": "waypoint", "tick": tick, "op": "edit", "id": id, "name": name, "color": color}
	if at is Vector2i:
		c["x"] = at.x
		c["y"] = at.y
	return c

## lane qol-wp: death waypoints on / off (Options "Death waypoint"); off also removes the current one.
static func waypoint_ko_auto(tick: int, on: bool) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "ko_auto", "on": on}

static func waypoint_hide(tick: int, id: int, on: bool) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "hide", "id": id, "on": on}

static func waypoint_delete(tick: int, id: int) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "delete", "id": id}

## Orders (lane orders; sim/orders.gd): the player's selected colonists `ids`. op "target" = right-click on
## tile (x, y) (the sim decides chop / mine / pick / harvest / build / work / walk from what is there);
## "area" = a work area from (x, y) to (x2, y2), corners inclusive; "stop" = back to normal work.
static func order(tick: int, op: String, ids: Array, x: int = 0, y: int = 0, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "order", "tick": tick, "op": op, "ids": ids.duplicate(), "x": x, "y": y,
		"x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}
