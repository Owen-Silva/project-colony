extends RefCounted
## rel-fix-net 2: the fields of the commands that came with levels, pacts, tower districts and held towns, checked before anything
## reads them. A joined client writes its own JSON, so a field can be missing, a text, 1.5, NaN, huge or a list; int()
## of a list stops the script half way and int(1.5) quietly means another building. The host's _build_bundle asks first
## and drops a bad one (net/lockstep.gd), Sim._run asks again, so every machine refuses the same command the same way.
## Pure: reads only the command. Deals and diplomacy have their own readers (Deals.read, Diplo.read).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Rel = preload("res://sim/army/relations.gd")

const MAX_ID := 1 << 40        # = the econ commands' id limit (exact in a JSON double)
const MAX_KIND := 40           # letters in a building kind
const MAX_BODY := 999999       # = the highest planet id a save may have
const ORBIT_SHIPS := 8         # = Orbit.MOST_SHIPS
const T_ORBIT := "That order makes no sense."   # = Flights.E_BAD
const MAX_X := 1 << 20         # columns: x may run past the seam, but not by laps nobody walks

## Does every field `cmd` needs exist, with the right type and range? "" = yes (or not a command judged here), else the
## whole line its sender reads.
static func refusal(cmd: Dictionary) -> String:
	match String(cmd.get("type", "")):
		"upgrade":
			if not whole(cmd.get("id"), 1, MAX_ID):
				return "Can't upgrade that: no such building."
			if not whole(cmd.get("to"), 0, Levels.MAX_LV):
				return "Can't upgrade that: there is no such level."
		"upgrade_cancel":
			if not whole(cmd.get("id"), 1, MAX_ID):
				return "Can't cancel that upgrade: no such building."
		"place":
			var k = cmd.get("kind")
			if not (k is String or k is StringName) or String(k).is_empty() or String(k).length() > MAX_KIND:
				return "Can't build that: unknown building."
			if not whole(cmd.get("x"), -MAX_X, MAX_X) or not whole(cmd.get("y"), 0, Defs.WORLD_H - 1):
				return "Can't build that: it is outside the world."
			if cmd.has("lv") and not whole(cmd["lv"], 0, Levels.MAX_LV):
				return "Can't build that: there is no such level."
		"pact":
			if not whole(cmd.get("to"), 0, Rel.PLAYERS - 1):
				return "Can't do that: no such player."
			var op = cmd.get("op")
			var kd = cmd.get("kind")
			if not (op is String) or not Rel.PACT_OPS.has(op) or not (kd is String) or kd == "" or not Rel.PACT_KINDS.has(kd):
				return "Can't do that: unknown pact."
		"econ_district_paint":   # (econ's normalize would cut 1.5 down to 1 before its validator looks)
			for f in ["x", "y", "x2", "y2"]:
				if not whole(cmd.get(f), -MAX_X, MAX_X):
					return "Bad area."
			if not (cmd.get("on") is bool):
				return "Choose whether to paint or erase."
		"held_town":
			if not (cmd.get("op") is String):
				return "Can't do that: unknown choice."
			if not whole(cmd.get("sid"), 0, MAX_ID):
				return "Can't do that: no such town."
			if not whole(cmd.get("v", 0), -MAX_ID, MAX_ID):
				return "Can't do that: unknown tax."
		"orbit_go", "orbit_task", "orbit_drop", "orbit_fire", "orbit_lift":
			return "" if _orbit_ok(cmd) else T_ORBIT
	return ""

## The orders for ships in orbit (sim/space/orbit.gd): numbers only, `ships` 1 to 8 different ones.
static func _orbit_ok(cmd: Dictionary) -> bool:
	var ship := whole(cmd.get("ship"), 1, MAX_ID)
	match String(cmd.type):
		"orbit_go":                 # a ship that is up, or the one on a pad (or, below 0, standing in the open)
			return whole(cmd.get("to"), 0, MAX_BODY) and ((ship and not cmd.has("pad")) or \
				(not cmd.has("ship") and whole(cmd.get("pad"), -MAX_ID, MAX_ID) and cmd.pad != 0 and whole(cmd.get("body", 0), 0, MAX_BODY)))
		"orbit_task":
			var l = cmd.get("ships")
			if not l is Array or l.is_empty() or l.size() > ORBIT_SHIPS or not l.all(func(e): return whole(e, 1, MAX_ID)):
				return false
			var seen := {}
			for e in l:
				seen[int(e)] = true
			return seen.size() == l.size() and whole(cmd.get("task"), 0, 3) and whole(cmd.get("foe"), -1, Rel.PLAYERS - 1) and whole(cmd.get("aim"), 0, 1)
		"orbit_drop", "orbit_fire":
			return ship and whole(cmd.get("x"), -MAX_X, MAX_X) and whole(cmd.get("y"), 0, Defs.WORLD_H - 1)
		"orbit_lift":
			return ship and whole(cmd.get("row"), 0, MAX_ID)
	return false

## A whole number in lo..hi: an int, or the double JSON makes of one.
static func whole(v, lo: int, hi: int) -> bool:
	if v is float:
		return is_finite(v) and v == floorf(v) and v >= float(lo) and v <= float(hi)
	return v is int and v >= lo and v <= hi
