extends RefCounted
## SPACE (W1): every live world of one game. A Sim is one body (a planet); home is body 0 and is always there. The turn
## loop, the clock and the saves drive this object, and with only home in it each call does just what home's own does:
## same steps, same hashes, same save text.
##
## One of each for the whole game, kept in home's own fields (home's save and hashes carry them already): pause, speed
## and the calendar. A tick steps every body once, so `day` and `day_time` are the same on every planet; a body made
## later starts on home's day. Each body has its own `tick`, random stream, ids and command queue: an id means nothing
## without its body, so whatever crosses planets carries (body, id).
##
## Commands: the optional key `body` says whose command it is. No key = home, and nothing ever writes the key for home.
## "pause" and "speed" are always home's. The key is taken off when the command reaches its body.
##
## NOT built yet: what a player has once, not once per planet. When a second colony can land (W3):
## - research: the away Colony.tech becomes the home colony's own Tech object. Bodies step in id order, so both add to it
##   in one fixed order. Only home's dictionary holds it; it is handed over again after every load.
## - relations: Sim.relations likewise (each Sim keeps its own _rel_key and army tables, which follow from it).
## - names, civs, colours, who is here: every Sim keeps its own Player list, in the same pid order, because commands name
##   their player by pid. The roster commands (player_join, player_online, player_offline, player_names) reach home only
##   today; an away body needs Sim.add_visitor / set_present / the names on the same turn.

const Sim = preload("res://sim/sim.gd")

const HOME := 0
const HOME_ONLY := ["pause", "speed"]
const MAX_ID := 1000000

var home                 # body 0's Sim; bodies[HOME] is the same object
var bodies := {}         # body id -> Sim
var ids: Array = [HOME]  # the body ids, rising: every walk over the bodies uses this order

func _init(p_home = null) -> void:
	home = p_home if p_home != null else Sim.new()
	bodies[HOME] = home

## The Universe of w: w itself, or a new one round a lone Sim (tests and tools hand over a Sim).
static func around(w):
	return w if w == null or w.has_method("add_body") else new(w)

## The home Sim of a Universe, or the lone Sim itself.
static func home_of(w):
	return w.home if w != null and w.has_method("add_body") else w

func has_away() -> bool:
	return ids.size() > 1

## The body this Sim is, -1 = none of them.
func id_of(sim) -> int:
	for id: int in ids:
		if bodies[id] == sim:
			return id
	return -1

## A planet joins the game on home's calendar. Add it before anyone lands on it: its day jumps to home's.
func add_body(id: int, sim) -> void:
	bodies[id] = sim
	ids = bodies.keys()
	ids.sort()
	sim.day = home.day
	sim.day_time = home.day_time
	_hook(id)
	_follow()

# --- Pause, speed, calendar ------------------------------------------------------------

var paused: bool:
	get: return home.paused
	set(v):
		home.paused = v
		_follow()
var speed: int:
	get: return home.speed
	set(v):
		home.speed = v
		_follow()
var tick: int:
	get: return home.tick
var day: int:
	get: return home.day
var day_time: int:
	get: return home.day_time

func _follow() -> void:
	for id: int in ids:
		if id != HOME:
			bodies[id].paused = home.paused
			bodies[id].speed = home.speed

# --- The step ----------------------------------------------------------------------------

## Every body is awake until W4 lets empty planets sleep (to be answered from hashed state only, at a turn's start).
func awake(_id: int) -> bool:
	return true

## One tick everywhere, in id order.
func step() -> void:
	home.step()
	if ids.size() == 1:
		return
	_follow()
	for id: int in ids:
		if id != HOME and awake(id):
			bodies[id].step()

## Commands that are due, with the tick standing still (paused, or a turn's start).
func apply_due() -> void:
	home.apply_due()
	if ids.size() == 1:
		return
	_follow()
	for id: int in ids:
		if id != HOME:
			bodies[id].apply_due()

# --- Commands ----------------------------------------------------------------------------

## The body a command goes to, -1 = no such body (the command does nothing, on every machine).
func body_of(cmd: Dictionary) -> int:
	if not cmd.has("body") or String(cmd.get("type", "")) in HOME_ONLY:
		return HOME
	var b = cmd["body"]
	if not (b is int or b is float) or not (b >= 0 and b < MAX_ID) or not bodies.has(int(b)):
		return -1
	return int(b)

## A command from a screen that shows body `id`: out through the session, or straight into that body's queue.
func send(id: int, cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) in HOME_ONLY:
		if id != HOME:
			cmd["tick"] = home.tick
	elif id != HOME:
		cmd["body"] = id
	if home.net_out != null:
		home.net_out.call(cmd)
		return
	var to := body_of(cmd)
	if to >= 0:
		bodies[to].enqueue_net(_bare(cmd))

## net/lockstep.gd: a command every machine agreed on. It lands on the next tick of the body it is for.
func enqueue_net(cmd: Dictionary) -> void:
	var to := body_of(cmd)
	if to < 0:
		return
	cmd = _bare(cmd)
	cmd["tick"] = bodies[to].tick
	bodies[to].enqueue_net(cmd)

static func _bare(cmd: Dictionary) -> Dictionary:
	if cmd.has("body"):
		cmd = cmd.duplicate()
		cmd.erase("body")
	return cmd

## The session's way out (null = single player). Home's Sim holds it as it always did; an away Sim's commands get their
## body first. (A method, never a lambda: a lambda would hold this object and leak every world.)
func set_net_out(out) -> void:
	home.net_out = out
	for id: int in ids:
		_hook(id)

func _hook(id: int) -> void:
	if id != HOME:
		bodies[id].net_out = _from_away.bind(id) if home.net_out != null else null

func _from_away(cmd: Dictionary, id: int) -> void:
	send(id, cmd)

# --- Saves ---------------------------------------------------------------------------------

## Home's own dictionary, plus "space" once there is an away planet: {"bodies": [[id, Sim.to_dict()], ...]} by id.
func to_dict() -> Dictionary:
	var d: Dictionary = home.to_dict()
	if ids.size() > 1:
		var away: Array = []
		for id: int in ids:
			if id != HOME:
				away.append([id, bodies[id].to_dict()])
		d["space"] = {"bodies": away}
	return d

## Fills home in place and makes the away planets new. SaveSystem.from_json has checked the shape (space_problem).
func from_dict(d: Dictionary) -> void:
	var out = home.net_out
	bodies = {HOME: home}
	ids = [HOME]
	home.from_dict(d)
	for e: Array in d.get("space", {}).get("bodies", []):
		var s = Sim.new()
		s.from_dict(e[1])
		bodies[int(e[0])] = s
	ids = bodies.keys()
	ids.sort()
	set_net_out(out)

## What is wrong with a save's "space" key, "" = nothing. (Each planet's own settings: SaveSystem.)
static func space_problem(sp) -> String:
	if typeof(sp) != TYPE_DICTIONARY or typeof(sp.get("bodies")) != TYPE_ARRAY or sp["bodies"].is_empty():
		return "bad planets in the save"
	var last := HOME
	for e in sp["bodies"]:
		if typeof(e) != TYPE_ARRAY or e.size() != 2 or typeof(e[1]) != TYPE_DICTIONARY or not (e[0] is int or e[0] is float) \
				or not (e[0] > last and e[0] < MAX_ID and e[0] == int(e[0])):
			return "bad planets in the save"
		last = int(e[0])
	return ""
