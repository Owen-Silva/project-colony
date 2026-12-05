extends RefCounted
## Command constructors. A command is a plain Dictionary (JSON/network friendly):
##   { "type": String, "tick": int, ...payload }
## Types: move, pause, speed, place, cancel, workers, gather, difficulty.
## "tick" is the sim tick the command takes effect on. The input layer stamps it with the
## sim's current tick; a future network layer would stamp current + input delay. The sim
## applies each command at the start of that tick, so results never depend on frame timing.

static func move(tick: int, dx: int, dy: int) -> Dictionary:
	return {"type": "move", "tick": tick, "dx": dx, "dy": dy}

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
