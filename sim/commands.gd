extends RefCounted
## Command constructors. A command is a plain Dictionary (JSON/network friendly):
##   { "type": String, "tick": int, ...payload }
## "tick" is the sim tick the command takes effect on. The input layer stamps it with the
## sim's current tick; a future network layer would stamp current + input delay. The sim
## applies each command at the start of that tick, so results never depend on frame timing.

static func move(tick: int, dx: int, dy: int) -> Dictionary:
	return {"type": "move", "tick": tick, "dx": dx, "dy": dy}

static func set_paused(tick: int, on: bool) -> Dictionary:
	return {"type": "pause", "tick": tick, "on": on}

static func set_speed(tick: int, value: int) -> Dictionary:
	return {"type": "speed", "tick": tick, "value": value}
