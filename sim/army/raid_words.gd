extends RefCounted
## What the raid news calls a bandit camp: where it lies seen from the raided town, in the compass words of the Army
## screen's Raids tab. Whole numbers only (it runs inside the sim's step). Texts are never saved or hashed.

const Defs = preload("res://sim/defs.gd")

## 8-point word for where `from` lies seen from `to` (tiles, x wraps).
static func way(from: Array, to: Array) -> String:
	var dx: int = Defs.wrap_dx(int(from[0]), int(to[0]))
	var dy := int(from[1]) - int(to[1])
	var ax := absi(dx)
	var ay := absi(dy)
	var ns := "" if ay * 100000 <= ax * 41421 and ax > 0 else ("south" if dy > 0 else "north")     # tan 22.5 degrees
	var ew := "" if ax * 100000 <= ay * 41421 else ("east" if dx > 0 else "west")
	return ns + ("-" if ns != "" and ew != "" else "") + ew if ax + ay > 0 else "north"

## "Bandits from the camp in the north-east carried off 40 goods."
static func carried(info: Dictionary, n: int, what: String) -> String:
	return "Bandits from the camp in the %s carried off %d %s." % [way(info["from"], info["target"]), n, what]

## They stood in a town under a shield (its player is away, or it is new): nothing was taken.
static func turned_back(info: Dictionary) -> String:
	return "Bandits from the camp in the %s turned back. They took nothing." % way(info["from"], info["target"])
