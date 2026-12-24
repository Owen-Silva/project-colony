extends RefCounted
## rel-fix-net 2: the fields of the commands that came with levels, pacts and tower districts, and (v030-last) the people
## of an order and the words of a cheat, checked before anything reads them. A joined client writes its own JSON, so a
## field can be missing, a text, 1.5, NaN, huge or a list; int() of a list stops the script half way and int(1.5) quietly
## means another building. The host's _build_bundle asks first and drops a bad one (net/lockstep.gd), Sim._run asks
## again, so every machine refuses the same command the same way.
## Pure: reads only the command. Deals and diplomacy have their own readers (Deals.read, Diplo.read).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Rel = preload("res://sim/army/relations.gd")

const MAX_ID := 1 << 40        # = the econ commands' id limit (exact in a JSON double)
const MAX_KIND := 40           # letters in a building kind
const MAX_X := 1 << 20         # columns: x may run past the seam, but not by laps nobody walks
# People in one order. The screen sends whoever is selected (game/selection_layer.gd ids()): at most everyone in the
# colony. That is Defs.POP_MAX = 200 without citizens, and the biggest town a start makes has about 2,100 people.
const IDS_MAX := 4096
const MAX_WORD := 32           # letters in a cheat's name and in each of its words
const CHEAT_ARGS := 2          # the longest cheats take two words: "give logs 50", "tp 10 20", "law levy 10"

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
		"order":                # (`for` over a number counts up to it: one huge number here would stop every machine)
			if cmd.has("ids") and not id_list(cmd["ids"]):
				return "Can't order that: the list of people is broken."
		"cheat":
			if not word(cmd.get("name")) or String(cmd["name"]).is_empty() or not cheat_args(cmd.get("args", [])):
				return "Can't run that command: its words are wrong."
			if not whole(cmd.get("pid", 0), 0, MAX_ID):
				return "Can't run that command: no such player."
	return ""

## A text of at most MAX_WORD letters.
static func word(v) -> bool:
	return (v is String or v is StringName) and String(v).length() <= MAX_WORD

## At most CHEAT_ARGS words of a cheat: finite numbers, yes / no, short texts.
static func cheat_args(v) -> bool:
	if not (v is Array) or (v as Array).size() > CHEAT_ARGS:
		return false
	for e in v:
		if not (e is int or e is bool or (e is float and is_finite(e)) or word(e)):
			return false
	return true

## A list of at most IDS_MAX ids, all whole numbers.
static func id_list(v) -> bool:
	if not (v is Array) or (v as Array).size() > IDS_MAX:
		return false
	for e in v:
		if not whole(e, 0, MAX_ID):
			return false
	return true

## A whole number in lo..hi: an int, or the double JSON makes of one.
static func whole(v, lo: int, hi: int) -> bool:
	if v is float:
		return is_finite(v) and v == floorf(v) and v >= float(lo) and v <= float(hi)
	return v is int and v >= lo and v <= hi
