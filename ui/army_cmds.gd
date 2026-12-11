extends RefCounted
## v0.2.1 L16: the command dicts the army UI sends (army screen Arms / Squads tabs, the wall inspector, the mine
## tool). UI-side only: L11 owns the sim's constructors + validate + apply in sim/army/commands_army.gd. Every
## type name and key here matches L11's shapes (reconciled: "mine", arms_order {row}, wall_upgrade `to` = kind name).

const T_ARMS_ORDER := "arms_order"
const T_RETRAIN := "retrain"
const T_WALL_UPGRADE := "wall_upgrade"
const T_WALL_UPGRADE_CANCEL := "wall_upgrade_cancel"
const CMD_MINE := "mine"              # landmine placement: L11's command name (sim/commands.gd mine)
const TOOL_MINE := "landmine"         # the landmine placement TOOL id (army screen Place, Defs.BUILDINGS_ARMY row); not the command name
const T_SQUAD_SET := "squad_set"
const LOADOUT_KEY := "loadout"        # squad_set key; value = Array of B.CLASSES id strings, slot order ([] clears)

## arms_order ops (key "op").
const OP_ADD := "add"                 # {item, n, keep}: append a row (n to make now, keep N in stock)
const OP_REMOVE := "remove"           # {row}: drop that row
const OP_REORDER := "reorder"         # {row, to}: move that row to index `to`
const OP_KEEP := "keep"               # {row, keep}: set that row's "keep N in stock"

static func arms_add(t: int, item: int, n: int, keep: int = 0) -> Dictionary:
	return {"type": T_ARMS_ORDER, "tick": t, "op": OP_ADD, "item": item, "n": n, "keep": keep}

static func arms_remove(t: int, i: int) -> Dictionary:
	return {"type": T_ARMS_ORDER, "tick": t, "op": OP_REMOVE, "row": i}

static func arms_reorder(t: int, i: int, to: int) -> Dictionary:
	return {"type": T_ARMS_ORDER, "tick": t, "op": OP_REORDER, "row": i, "to": to}

static func arms_keep(t: int, i: int, keep: int) -> Dictionary:
	return {"type": T_ARMS_ORDER, "tick": t, "op": OP_KEEP, "row": i, "keep": keep}

## ids = soldier (army unit) ids; cls = the new B.CLASSES id string.
static func retrain(t: int, ids: Array, cls: String) -> Dictionary:
	return {"type": T_RETRAIN, "tick": t, "ids": ids.duplicate(), "cls": cls}

## Squad loadout (an existing squad_set key): classes = B.CLASSES id strings in slot order.
static func loadout(t: int, sq: int, classes: Array) -> Dictionary:
	return {"type": T_SQUAD_SET, "tick": t, "sq": sq, "key": LOADOUT_KEY, "value": classes.duplicate()}

## Upgrade the wall piece on tile (x, y) to the Walls kind named `to` (Walls.kind_name, e.g. "bunker"; the same
## string Walls.upgrade_order takes).
static func wall_upgrade(t: int, x: int, y: int, to: String) -> Dictionary:
	return {"type": T_WALL_UPGRADE, "tick": t, "x": x, "y": y, "to": to}

static func wall_upgrade_cancel(t: int, x: int, y: int) -> Dictionary:
	return {"type": T_WALL_UPGRADE_CANCEL, "tick": t, "x": x, "y": y}

## Lay one landmine (taken from the armoury) on tile (x, y).
static func mine(t: int, x: int, y: int) -> Dictionary:
	return {"type": CMD_MINE, "tick": t, "x": x, "y": y}
