extends RefCounted
## What goes on over the planets: warnings, fights, soldiers on their way down and marks. One per Universe (u.orbit), on
## the Universe's own tick. The ships themselves stay in the fleet (ship.gd): one that stands by has phase ORBIT.
## ROUND 0: every name the later lanes call, with the empty answer. Nothing here makes a row or moves a ship yet.
## Rows are plain whole numbers in a fixed order, no dice, and no cache may steer a step. Nothing going on = {}.

const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")

enum Task { STAND, ATTACK, BLOCK, RUN }             # RUN (run through) is an order only, never a ship's standing task

const WARN := 5400                                  # 3 minutes from the order to the first shot (30 ticks = 1 second)
const ATTACK_MAX := 18000                           # the longest attack: 10 minutes
const REST := 18000                                 # then nobody may attack the same player there for 10 minutes
const UP := 300                                     # from his own planet up into orbit
const LEAVE := 300
const RUN_THROUGH := 600
const BACK_WITHIN := 9000                           # a player who left the game and is back this soon finds the fight
const BACK_PAUSE := 900
const FALL := 150                                   # soldiers on their way down
const MARK := 90                                    # the mark on the ground before a shot from orbit lands
const ROUND := 30                                   # ships shoot once a second
const MOST_SHIPS := 8                               # one player's, over one planet
const MOST_PLATFORMS := 1

const MAX_PID := 6                                  # as in save_system.gd
const MAX_ROWS := 4096                              # far above what play can make: a save with more is broken
const E_LATER := "Ships can't do that yet."
const E_BLOCKED := "Another player's ships stand in the way."

var rows: Array = []                                # {body, by, foe, warn, end, off, rest}, by (body, by, foe)
var falls: Array = []                               # {ship, body, x, y, t}, by ship
var marks: Array = []                               # {body, by, x, y, t}, by (body, t, by, x, y)

const ROW := ["body", "by", "foe", "warn", "end", "off", "rest"]
const FALLS := ["ship", "body", "x", "y", "t"]
const MARKS := ["body", "by", "x", "y", "t"]

func is_empty() -> bool:
	return rows.is_empty() and falls.is_empty() and marks.is_empty()

# --- Every tick (lane O1) ----------------------------------------------------------------------------------------------

## After Flights.fly(u), once a tick.
static func tick(_u) -> void:
	pass

## True while planet `id` may not fall asleep: soldiers or shots are on their way down, or a warning or a fight runs and
## both players are in the game. Ships in orbit and a quiet blockade do not keep it awake.
static func needs(u, id: int) -> bool:
	for f: Dictionary in u.orbit.falls:
		if int(f.body) == id:
			return true
	for m: Dictionary in u.orbit.marks:
		if int(m.body) == id:
			return true
	for r: Dictionary in u.orbit.rows:
		if int(r.body) == id and (int(r.warn) > 0 or int(r.end) > u.tick) and u.online(int(r.by)) and u.online(int(r.foe)):
			return true
	return false

## Ship row `r` can't come down on the planet it flies to: somebody's ships stand in its way.
static func blocked(_u, _r: Dictionary) -> bool:
	return false

## May player `a` shoot at player `b` from orbit now?
static func may_fight(_u, _a: int, _b: int) -> bool:
	return false

# --- Orders (lanes O1, O3, O4) -----------------------------------------------------------------------------------------

## Why player `pid` can't give the order `cmd` now, "" = he can. Only looks: the screen shows the same sentence.
static func why(_u, _pid: int, _cmd: Dictionary) -> String:
	return E_LATER

## The whole answer to an order, its shape first: a broken one never reaches why().
static func refusal(u, pid: int, cmd: Dictionary) -> String:
	var bad := CmdCheck.refusal(cmd)
	return bad if bad != "" else why(u, pid, cmd)

## One order every machine agreed on, as Flights.order. Refused = nothing changes and its player is told why.
static func order(u, cmd: Dictionary) -> void:
	var pid := 0
	if cmd.get("by") != null:
		pid = Flights.whole(cmd.by)
	if pid < 0 or pid >= u.home.players.size():
		return
	if not u.online(pid):
		u.left[pid] = 0                 # it waited for a planet to wake, and he is gone
		return
	var no := refusal(u, pid, cmd)
	if no != "":
		Flights.tell(u, pid, u.body_of(cmd) if cmd.has("body") or cmd.has("pad") else -1, no)
		return
	# Round 1 does the orders here, one line each.

# --- Save / hash -------------------------------------------------------------------------------------------------------

## {} when nothing goes on, so a save without orbit reads as it always did.
func to_dict() -> Dictionary:
	if is_empty():
		return {}
	return {"rows": rows.duplicate(true), "falls": falls.duplicate(true), "marks": marks.duplicate(true)}

func from_dict(d: Dictionary) -> void:
	rows = _read(d.get("rows", []), ROW)
	falls = _read(d.get("falls", []), FALLS)
	marks = _read(d.get("marks", []), MARKS)

## JSON turns whole numbers into floats: back to ints, the keys in one order.
static func _read(list: Array, keys: Array) -> Array:
	var out := []
	for e: Dictionary in list:
		var r := {}
		for k: String in keys:
			r[k] = int(e[k])
		out.append(r)
	return out

func canonical() -> Array:
	return [_flat(rows, ROW), _flat(falls, FALLS), _flat(marks, MARKS)]

static func _flat(list: Array, keys: Array) -> Array:
	return list.map(func(r: Dictionary) -> Array: return keys.map(func(k: String) -> int: return int(r[k])))

## What is wrong with the orbit part of a save, "" = fine. `sp` is the whole "space" part, its planets and ships checked
## before: a row must name a planet the save has, and a fall a ship that is over that planet.
static func problem(sp: Dictionary) -> String:
	const BAD := "bad orbit in the save"
	const BAD_SHIP := "bad ships in the save"
	var d = sp.get("orbit", {})
	if typeof(d) != TYPE_DICTIONARY:
		return BAD
	var known := {0: true}
	for part: String in ["bodies", "naps"]:
		var list = sp.get(part, [])
		for e in (list if typeof(list) == TYPE_ARRAY else []):
			if typeof(e) == TYPE_ARRAY and not e.is_empty() and _whole(e[0]):
				known[int(e[0])] = true
	var over := {}                                  # ship id -> the planet it is over
	var many := {}                                  # [planet, player, is it a platform] -> how many there
	for r: Dictionary in sp.get("fleet", {}).get("rows", []):
		if not _ship_ok(r):
			return BAD_SHIP
		if int(r.ph) == Ships.Ph.ORBIT:
			over[int(r.id)] = int(r.to)
			var one := [int(r.to), int(r.pid), int(r.kind) == Ships.Kind.PLATFORM]
			many[one] = many.get(one, 0) + 1
			if many[one] > (MOST_PLATFORMS if one[2] else MOST_SHIPS):
				return "too many ships over one planet in the save"
	if not _rows_ok(d.get("rows", []), ROW, ["body", "by", "foe"], known) \
			or not _rows_ok(d.get("falls", []), FALLS, ["ship"], known) \
			or not _rows_ok(d.get("marks", []), MARKS, ["body", "t", "by", "x", "y"], known):
		return BAD
	for r: Dictionary in d.get("rows", []):
		if int(r.by) == int(r.foe) or r.warn > WARN:
			return BAD
	for f: Dictionary in d.get("falls", []):
		if over.get(int(f.ship), -1) != int(f.body):
			return BAD
	return ""

## The numbers a ship has only since there is orbit. Whole ones: save_system.gd looked before.
static func _ship_ok(r: Dictionary) -> bool:
	if int(r.ph) == Ships.Ph.ORBIT or r.has("hp") or r.has("sh"):
		if r.kind < 0 or r.kind >= Ships.HP_MAX.size() or r.get("hp", 1) < 1 or r.get("hp", 1) > Ships.HP_MAX[int(r.kind)] or r.get("sh", 0) < 0:
			return false
	return r.get("task", 0) >= 0 and r.get("task", 0) < Task.RUN and r.get("foe", -1) >= -1 and r.get("foe", -1) < MAX_PID \
			and r.get("aim", 0) >= 0 and r.get("aim", 0) <= 1

## A list of rows with exactly these keys, whole numbers from 0, real players and planets, rising by `by_keys`.
static func _rows_ok(list, keys: Array, by_keys: Array, known: Dictionary) -> bool:
	if typeof(list) != TYPE_ARRAY or list.size() > MAX_ROWS:
		return false
	var last := []
	for r in list:
		if typeof(r) != TYPE_DICTIONARY or r.size() != keys.size():
			return false
		for k: String in keys:
			if not _whole(r.get(k)) or r[k] < 0 and not k in ["x", "y"]:
				return false
			if k in ["by", "foe"] and r[k] >= MAX_PID:
				return false
		if not known.has(int(r.body)):
			return false
		var now := by_keys.map(func(k: String) -> int: return int(r[k]))
		if not last.is_empty() and not last < now:
			return false
		last = now
	return true

static func _whole(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and v == floor(v) and absf(v) < 9.0e15)
