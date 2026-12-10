extends RefCounted
## Army command constructors and validators (stage 5, lane A1). Every army change goes through
## sim.enqueue(cmd) -> Sim._apply -> Army.apply_command, like every other command (lockstep-safe).
## Coordinates are TILES. Ints survive JSON as floats; apply_command casts every field with int().
## Lanes A2-A5 add their commands here (recruit, discharge, wall, gate_lock, set_wage, alert, set_make)
## through the lead, with a matching branch in Army.apply_command.

const AD = preload("res://sim/army/army_defs.gd")

const TYPES := ["army_order", "army_focus", "squad_set", "army_spawn"]
const ORDER_OPS := ["idle", "move", "engage", "hold", "attack", "retreat", "stop", "patrol", "guard"]
# army_order also takes "q" (bool: shift-queue) and "arg" (int: guard radius tiles / hold ticks); Army.apply_command
# hands army_order to orders_army.gd (OrdersArmy.validate + apply_order). Use Commands.army_order for q / arg.
const SQUAD_KEYS := ["formation", "stance", "rally"]

## Squads `squads` (ids) get order `op` at tile (x, y) (move/engage/retreat), or unit `target` (attack).
## x2, y2 are reserved for lane A2 (formation drag line, defend areas).
static func army_order(t: int, squads: Array, op: String, x: int = -1, y: int = -1, x2: int = -1, y2: int = -1, target: int = -1) -> Dictionary:
	return {"type": "army_order", "tick": t, "squads": squads.duplicate(), "op": op, "x": x, "y": y, "x2": x2, "y2": y2, "target": target}

## Camera / watched-fight focus for the level of detail: up to FOCUS_MAX tile points; [] clears.
## The view sends it when the camera settles over a different area (it is sim state: lockstep-safe).
static func army_focus(t: int, points: Array) -> Dictionary:
	return {"type": "army_focus", "tick": t, "points": points.duplicate(true)}

## Squad setting: "formation" (ArmyDefs.Form), "stance" (ArmyDefs.Stance), "rally" ([x, y] tile, [-1, -1] clears).
static func squad_set(t: int, sq: int, key: String, value) -> Dictionary:
	return {"type": "squad_set", "tick": t, "sq": sq, "key": key, "value": value}

## Dev/test spawn (lane A5 replaces it with recruit). squad -1 = none, -2 = a new squad.
static func army_spawn(t: int, kind: String, faction: int, x: int, y: int, count: int = 1, squad: int = -2) -> Dictionary:
	return {"type": "army_spawn", "tick": t, "kind": kind, "faction": faction, "x": x, "y": y, "n": count, "squad": squad}

## "" if the command is well formed, else the reason (shown as a refusal message).
static func validate(cmd: Dictionary) -> String:
	var ty := String(cmd.get("type", ""))
	match ty:
		"army_order":
			if not ORDER_OPS.has(String(cmd.get("op", ""))):
				return "unknown order"
			if typeof(cmd.get("squads")) != TYPE_ARRAY or (cmd.squads as Array).is_empty():
				return "no squads selected"
			var op := String(cmd.op)
			if (op == "move" or op == "engage" or op == "patrol" or op == "guard") and int(cmd.get("x", -1)) < 0:
				return "no destination"
			if cmd.has("q") and typeof(cmd.q) != TYPE_BOOL and typeof(cmd.q) != TYPE_INT and typeof(cmd.q) != TYPE_FLOAT:
				return "bad order field"
			if op == "attack" and int(cmd.get("target", -1)) < 0:
				return "no target"
		"army_focus":
			if typeof(cmd.get("points")) != TYPE_ARRAY:
				return "bad focus"
			for p in cmd.points:
				if typeof(p) != TYPE_ARRAY or (p as Array).size() < 2:
					return "bad focus"
		"squad_set":
			if not SQUAD_KEYS.has(String(cmd.get("key", ""))):
				return "unknown setting"
			if String(cmd.key) == "rally" and (typeof(cmd.get("value")) != TYPE_ARRAY or (cmd.value as Array).size() < 2):
				return "bad rally point"
		"army_spawn":
			if AD.kind_index(String(cmd.get("kind", ""))) < 0:
				return "unknown unit"
			if int(cmd.get("n", 1)) < 1 or int(cmd.get("n", 1)) > 64:
				return "bad count"
			var f := int(cmd.get("faction", -1))
			if f < 0 or f >= AD.FACTION_MAX:
				return "bad faction"
		_:
			return "not an army command"
	return ""
