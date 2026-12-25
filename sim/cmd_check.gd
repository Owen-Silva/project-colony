extends RefCounted
## rel-fix-net 2: the fields of the commands that came with levels, pacts, tower districts and held towns, and (v030-last)
## the people of an order and the words of a cheat, checked before anything reads them. A joined client writes its own JSON, so a
## field can be missing, a text, 1.5, NaN, huge or a list; int() of a list stops the script half way and int(1.5) quietly
## means another building. The host's _build_bundle asks first and drops a bad one (net/lockstep.gd), Sim._run asks
## again, so every machine refuses the same command the same way.
## orders-hard S1 (v0.3.1): and the kind of every field of every other command (FIELDS).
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
# People in one order. The screen sends whoever is selected (game/selection_layer.gd ids()): at most everyone in the
# colony. That is Defs.POP_MAX = 200 without citizens, and the biggest town a start makes has about 2,100 people.
const IDS_MAX := 4096
const MAX_WORD := 32           # letters in a cheat's name and in each of its words
const CHEAT_ARGS := 2          # the longest cheats take two words: "give logs 50", "tp 10 20", "law levy 10"

# orders-hard S1: the kind of every field of every other command. The handlers turn a field into what they need with
# int(), String() or bool(), and those stop the script half way on a list or a null: a text where a number belongs would
# leave an order half done. Only the kind is judged here; what the number means stays with the handler and its own words.
# A field that is missing keeps its handler's default, a field nobody reads is left alone.
#   N number   I a whole number: which thing is meant (its id or its place in a list; 1.5 would quietly mean 1)
#   X a column or row   F yes / no (or a number)   W a short text   T a long text   A any of the four
#   L a list of such whole numbers   P a list of points [x, y]   D a dictionary (econ checks its insides itself)
# A new command type needs a row here: tests/test_v031_fuzz.gd fails without it.
const MAX_NUM := 1 << 53       # whole numbers a JSON double carries exactly
const MAX_IN_LIST := 1 << 31   # every id list becomes 32-bit numbers: a larger one would be cut to somebody else's id
const MAX_SHORT := 64          # letters: a name of a thing (a soldier class, a good, a research node)
const MAX_LONG := 8192         # letters: a letter's text, a waypoint's name, a courier's route (each cut by its handler)
const T_BROKEN := "Can't do that: the order is broken."
const FIELDS := {
	"move": "dx:N dy:N gait:W", "pause": "on:F", "speed": "value:N", "difficulty": "value:N", "pvp": "on:F",
	"army_spawn": "kind:W faction:I x:X y:X n:N squad:I",
	"place": "", "cancel": "id:I", "deconstruct": "id:I", "upgrade": "", "upgrade_cancel": "", "cheat": "", "pact": "",
	"deal": "", "diplo": "",     # Deals.read, Diplo.read
	"workers": "id:I n:N", "set_target": "id:I n:N", "set_restock": "id:I n:N", "set_priority": "id:I value:N",
	"auto_assign": "on:F", "gather": "x:X y:X dig:N", "attack": "on:F id:I",
	"pack_deposit": "storage_id:I res:W n:N", "pack_withdraw": "storage_id:I res:W n:N",
	"research_set": "node:W", "research_queue": "node:W op:W", "goal": "op:W goal:W",
	"road": "x:X y:X x2:X y2:X", "road_remove": "x:X y:X x2:X y2:X",
	"trap": "x:X y:X x2:X y2:X", "trap_remove": "x:X y:X x2:X y2:X", "mine": "x:X y:X",
	"wall": "x:X y:X x2:X y2:X kind:A", "wall_remove": "x:X y:X x2:X y2:X",
	"wall_upgrade": "x:X y:X to:A", "wall_upgrade_cancel": "x:X y:X", "gate_lock": "x:X y:X on:F",
	"bridge": "x:X y:X x2:X y2:X kind:W", "bridge_upgrade": "id:I to:W",
	"line": "a:I b:I v:I res:L dir:N pts:P n:N op:N", "line_del": "line:I", "vessel": "line:I", "vessel_del": "line:I", "board": "port:I to:I",
	"waypoint": "op:W id:I x:X y:X name:T color:N on:F hidden:F",
	"order": "op:W x:X y:X x2:X y2:X kind:A open:F prio:N area:I v:A",     # (ids: above)
	"letter": "to:I text:T res:W n:N route:T mode:A pts:P", "letter_read": "ids:L",
	"trade": "op:W res:I keep:N sell:F buy:F civ:I mode:I port:I pts:P force:F", "set_immigration_policy": "policy:W",
	"garrison": "x:X y:X ids:L", "ungarrison": "ids:L", "retrain": "ids:L cls:W",
	"recruit": "barracks:I cls:W n:N", "discharge": "ids:L squad:I",
	"arms_order": "op:W item:A n:N keep:N row:I to:I", "arms_offer": "id:I op:W", "arms_deal": "op:W id:I",
	"arms_request": "op:W item:A count:N due_day:N max_price:N auto:F id:I row:I on:F",
	"army_order": "squads:L op:W x:X y:X x2:X y2:X target:I q:F arg:N", "army_focus": "points:P",
	"squad_set": "sq:I key:W",     # (value: below)
	"ship_order": "sq:I pts:P", "unload_at": "sq:I x:X y:X pts:P", "ship_board": "sq:I", "return_to_base": "sq:I pts:P",
	"air_order": "sq:I op:W x:X y:X",
	"cit_law": "name:W value:A", "cit_crew": "slots:N pay:N", "cit_zone": "zone:W x0:X y0:X x1:X y1:X",
	"cit_petition": "hid:I answer:W", "cit_bounty": "op:W id:I res:A units:N reward:N", "cit_staff": "id:I n:N",
	"cit_post": "aid:I bid:I any:F", "cit_store": "id:I on:F",
	"econ_charter": "", "econ_set_tax": "which:W cls:I bp:N", "econ_set_rate": "bp:N", "econ_set_rate_auto": "on:F",
	"econ_set_benefit": "n:N", "econ_set_min_wage": "n:N", "econ_set_pub_wage": "cls:I n:N",
	"econ_set_jobs": "bldg:I n:N", "econ_zone_paint": "x:X y:X x2:X y2:X z:N", "econ_district_paint": "",
	"econ_approve_project": "pid:I yes:F", "econ_post_contract": "spec:D", "econ_award": "cid:I fid:I",
	"econ_auto_award": "on:F mode:W", "econ_cancel_contract": "cid:I", "econ_privatize": "bldg:I fid:I",
	"econ_nationalize": "fid:I", "econ_set_state_firm": "fid:I what:W n:N", "econ_buy_shares": "fid:I n:N",
	"econ_sell_shares": "fid:I n:N", "econ_set_directive": "fid:I d:D", "econ_set_reserve": "good:W n:N",
	"econ_set_subsidy": "good:W bp:N", "econ_hire_official": "role:W cand:I", "econ_fire_official": "role:W",
	"econ_investigate": "role:W", "econ_set_school": "name:W n:N", "econ_hand_back": "role:W key:W",
	"econ_gov_borrow": "n:N", "econ_gov_repay": "n:N", "econ_set_freight_cap": "n:N", "econ_freight_cover": "on:F",
	"econ_freight_nationalize": "co:I", "econ_freight_privatize": "line:I",
	"held_town": "",             # (its three fields: below)
	# SPACE: "body" (which planet an order is for) is read by Universe.body_of; what is aboard ("want") by Flights.clean, a route by Routes.clean.
	"space_rocket": "pad:I on:F kind:I", "space_load": "pad:I want:D", "space_unload": "pad:I want:D", "space_launch": "pad:I to:I x:X y:X",
	"space_land": "ship:I x:X y:X", "space_name": "ship:I name:T", "space_route": "ship:I pad:I route:D",
	"orbit_go": "ship:I pad:I to:I", "orbit_task": "ships:L task:I foe:I aim:I",   # (their shape: _orbit_ok)
	"orbit_drop": "ship:I x:X y:X", "orbit_fire": "ship:I x:X y:X", "orbit_lift": "ship:I x:X y:X",
}
static var _rows := {}         # type -> {field: its letter}, read out of FIELDS once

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
		"army_spawn":           # (the spawn reads the two without a default; the army judges the count and the rest)
			if not cmd.has("x") or not cmd.has("y"):
				return T_BROKEN
		"squad_set":
			if not squad_value(cmd):
				return T_BROKEN
		"cit_law":              # (int(null) stops the law half way; a wrong value keeps the law's own sentence)
			if cmd.get("value") == null:
				return T_BROKEN
		"econ_set_directive":   # (the exchange reads its two words with String() and int())
			var d = cmd.get("d")
			if d is Dictionary and not (text(d.get("kind", ""), MAX_SHORT) and num(d.get("arg", 0))):
				return "Bad directive."
		"space_route":          # ({} clears it; the ranges are the sim's own)
			var rt = cmd.get("route")
			if not (rt is Dictionary and rt.is_empty()) and load("res://sim/space/routes.gd").clean(rt) == null:
				return T_BROKEN
		"held_town":
			if not (cmd.get("op") is String):
				return "Can't do that: unknown choice."
			if not whole(cmd.get("sid"), 0, MAX_ID):
				return "Can't do that: no such town."
			if not whole(cmd.get("v", 0), -MAX_ID, MAX_ID):
				return "Can't do that: unknown tax."
		"orbit_go", "orbit_task", "orbit_drop", "orbit_fire", "orbit_lift":
			if _kinds_ok(cmd) and not _orbit_ok(cmd):   # (a fraction or a text is a broken order, as in every other one)
				return T_ORBIT
	return "" if _kinds_ok(cmd) else T_BROKEN

## Is every field that is there of its kind (FIELDS)? Also the tick every command carries.
static func _kinds_ok(cmd: Dictionary) -> bool:
	if cmd.has("tick") and not num(cmd["tick"]):
		return false
	var row: Dictionary = fields(String(cmd.get("type", "")))
	for f in row:
		if cmd.has(f) and not is_kind(cmd[f], row[f]):
			return false
	return true

## The fields of a command type and their letters ({} = none, or a type FIELDS does not know).
static func fields(type: String) -> Dictionary:
	if _rows.is_empty():
		var all := {}
		for ty: String in FIELDS:
			var r := {}
			for part in String(FIELDS[ty]).split(" ", false):
				r[part.get_slice(":", 0)] = part.get_slice(":", 1)
			all[ty] = r
		_rows = all
	return _rows.get(type, {})

static func is_kind(v, k: String) -> bool:
	match k:
		"N":
			return num(v)
		"I":
			return whole(v, -MAX_NUM, MAX_NUM)
		"X":
			return num(v) and v >= -MAX_X and v <= MAX_X
		"F":
			return v is bool or num(v)
		"W":
			return text(v, MAX_SHORT)
		"T":
			return text(v, MAX_LONG)
		"A":
			return v is bool or num(v) or text(v, MAX_SHORT)
		"L":
			return num_list(v) and all_whole(v)
		"P":
			return points(v)
		"D":
			return dict(v)
	return false

static func num(v) -> bool:
	return (v is int or (v is float and is_finite(v))) and v >= -MAX_NUM and v <= MAX_NUM

static func text(v, most: int) -> bool:
	return (v is String or v is StringName) and String(v).length() <= most

static func num_list(v) -> bool:
	if v is PackedInt32Array or v is PackedInt64Array:
		return v.size() <= IDS_MAX
	if not (v is Array) or (v as Array).size() > IDS_MAX:
		return false
	for e in v:
		if not num(e):
			return false
	return true

static func all_whole(v) -> bool:
	for e in v:
		if not whole(e, -MAX_IN_LIST, MAX_IN_LIST - 1):
			return false
	return true

## A dictionary of at most MAX_SHORT entries whose numbers all fit (econ makes them ints before it judges them).
static func dict(v) -> bool:
	if not (v is Dictionary) or (v as Dictionary).size() > MAX_SHORT:
		return false
	for k in v:
		if (v[k] is int or v[k] is float) and not num(v[k]):
			return false
	return true

## Points as the screen makes them (Vector2i) or as JSON carries them ([x, y]).
static func points(v) -> bool:
	if not (v is Array) or (v as Array).size() > IDS_MAX:
		return false
	for e in v:
		if e is Vector2i:
			continue
		if not (e is Array) or (e as Array).size() < 2 or (e as Array).size() > 4 or not num_list(e):
			return false
	return true

## A squad's setting: which one (key) says what its value is. The rally point is [x, y] ([-1, -1] clears it), a loadout
## (which the army does not know yet and says so) a list of soldier classes.
static func squad_value(cmd: Dictionary) -> bool:
	if not is_kind(cmd.get("sq"), "I") or not text(cmd.get("key"), MAX_SHORT):
		return false
	var v = cmd.get("value")
	match String(cmd["key"]):
		"rally":
			return points([v]) and is_kind(v[0], "X") and num(v[1]) and v[1] >= -1 and v[1] < Defs.WORLD_H
		"loadout":
			if not (v is Array) or (v as Array).size() > MAX_SHORT:
				return false
			for e in v:
				if not text(e, MAX_SHORT):
					return false
			return true
	return is_kind(v, "A")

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
		"orbit_drop", "orbit_fire", "orbit_lift":
			return ship and whole(cmd.get("x"), -MAX_X, MAX_X) and whole(cmd.get("y"), 0, Defs.WORLD_H - 1)
	return false

## A whole number in lo..hi: an int, or the double JSON makes of one.
static func whole(v, lo: int, hi: int) -> bool:
	if v is float:
		return is_finite(v) and v == floorf(v) and v >= float(lo) and v <= float(hi)
	return v is int and v >= lo and v <= hi
