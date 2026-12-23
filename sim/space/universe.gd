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
## What a player has once, not once per planet:
## - his name, number, colour, online or not, difficulty and PvP: home's Sim holds them and every awake planet has a copy
##   (the same numbers everywhere, because commands name their player by number). A sleeping planet gets them on waking.
## - his hero: on ONE planet, or aboard a ship, or (offline) nowhere. `away` says where; home is the rule, so it only
##   lists players who are not there.
## - research: what one of his towns knows, all know (_share_research). Points, stores and prices stay with each town.
## Orders from afar: his towns take the town's orders wherever his hero is; his hero's own need him there
## (sim/space/order_table.gd, Sim.afar).

const Sim = preload("res://sim/sim.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Ships = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const OrderTable = preload("res://sim/space/order_table.gd")
const Flights = preload("res://sim/space/flights.gd")
const Landing = preload("res://sim/space/landing.gd")
const Commands = preload("res://sim/commands.gd")

const HOME := 0
const HOME_ONLY := ["pause", "speed"]
const EVERYWHERE := ["player_online", "player_offline", "player_names", "difficulty", "pvp"]   # each awake planet takes these
const SHIP_ORDERS := ["space_load", "space_unload", "space_launch", "space_land", "space_name"]   # not one planet's: flights.gd
const AWAY_PER_PLAYER := 1   # awake towns away from home one player may have
const AWAY_PER_WORLD := 4    # and the whole game

var home                 # body 0's Sim; bodies[HOME] is the same object
var bodies := {}         # body id -> Sim
var ids: Array = [HOME]  # the body ids, rising: every walk over the bodies uses this order
var fleet = Ships.new()  # every ship of the game (sim/space/ship.gd); its ticks are this object's, never a planet's
var away := {}           # pid -> [planet id, or minus the ship's id; online 1/0]: only players whose hero is not at home
var _orders: Array = []  # ship orders waiting for the next step or apply_due; empty between turns, like Sim._queue
var _looks := {}         # planet id -> this machine's own copy for the landing map: a step never reads it
var _known := {}         # pid -> what _share_research last saw: derived, never saved or hashed
var _gal = null          # the galaxy, made from home's seed when first asked for: derived, never saved or hashed

func _init(p_home = null) -> void:
	home = p_home if p_home != null else Sim.new()
	bodies[HOME] = home

## The Universe of w: w itself, or a new one round a lone Sim (tests and tools hand over a Sim).
static func around(w):
	return w if not (w is Object) or w.has_method("add_body") else new(w)   # null, and a test's stand-in, stay as they are

## The home Sim of a Universe, or the lone Sim itself.
static func home_of(w):
	return w.home if w is Object and w.has_method("add_body") else w

func has_away() -> bool:
	return ids.size() > 1

## Something of this game is not in any planet's own state: a hero away, a ship.
func has_state() -> bool:
	return not away.is_empty() or not fleet.rows.is_empty() or fleet.next_id > 1

func has_space() -> bool:
	return ids.size() > 1 or has_state()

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

## Planet id as the galaxy describes it, on home's day and rules, with nobody on it: no hero, no town, no ship. It is
## not in the game yet. The same id gives the same planet on every machine; null = nowhere to land.
func make_body(id: int):
	var b: Dictionary = gal().body(id)
	if id == HOME or b.is_empty() or not bool(b.get("landable", false)):
		return null
	var c = home.rules_colony()
	var lr: Dictionary = home.land_rules
	var s = Sim.new()
	s.new_planet(int(b.seed), (b.params as Dictionary).duplicate(true), {"difficulty": home.difficulty, "sun": home.sun_on,
		"weather": home.weather_on, "day": home.day, "day_time": home.day_time,
		"cit": c.cit_host != null if c != null else bool(lr.get("cit", false)),
		"sandbox": c.sandbox if c != null else bool(lr.get("sandbox", false)),
		"instant": c.instant_build if c != null else bool(lr.get("instant", false))})
	return s

## make_body(id) joins the game (or the planet that is there already). null = nowhere to land.
func open_body(id: int):
	if not bodies.has(id):
		var s = make_body(id)
		if s == null:
			return null
		add_body(id, s)
		_catch_up_rules(s)
		_roster()
	return bodies[id]

# --- Who is where --------------------------------------------------------------------------

## The planet his hero is on, or minus the ship's id while he is aboard. An offline player's is where he comes back.
func where(pid: int) -> int:
	return int(away[pid][0]) if away.has(pid) else HOME

func online(pid: int) -> bool:
	if away.has(pid):
		return int(away[pid][1]) != 0
	var p = home.player(pid)
	return p != null and p.present

## His hero goes to `place` (a planet, or minus a ship's id). Taking him off one Sim and putting him on another is
## Manifest's job; this only writes down where he is.
func set_where(pid: int, place: int) -> void:
	var on := online(pid)
	if place == HOME:
		away.erase(pid)
	else:
		away[pid] = [place, 1 if on else 0]

## Every awake planet lists the same players under the same numbers. A planet that lacks one gets him: absent, his map
## black. Home is the list.
func _roster() -> void:
	for id: int in ids:
		var s = bodies[id]
		if id == HOME or s.players.size() >= home.players.size():
			continue
		while s.players.size() < home.players.size():
			var q = home.players[s.players.size()]
			if s.add_absent(q.name, q.civ, q.color) == null:
				break

## A planet that has just been made or has slept: names, difficulty and PvP as home has them, and who is online.
func _catch_up_rules(s) -> void:
	for pid in mini(s.players.size(), home.players.size()):
		var q = home.players[pid]
		var p = s.players[pid]
		p.name = q.name
		p.civ = q.civ
		p.color = q.color
		if p.colony != null:
			s.relations.set_presence(pid, online(pid), s.tick)
			s.raids.set_presence(pid, online(pid), s.tick)
	if s.difficulty != home.difficulty:
		s.difficulty = home.difficulty
		s._set_difficulty(home.difficulty)
	if s.relations != null and home.relations != null and s.relations.pvp_setting != home.relations.pvp_setting:
		s.relations.set_pvp(home.relations.pvp_setting, 0, s.tick)

## Each planet knows which players are in the game but not on it: their towns there take orders (Sim.afar).
func _sync_afar() -> void:
	for id: int in ids:
		var m := {}
		for pid in home.players.size():
			if where(pid) != id and online(pid):
				m[pid] = true
		bodies[id].afar = m

## What one of a player's awake towns has researched, all of them know, on the same tick.
func _share_research() -> void:
	for pid in home.players.size():
		var towns: Array = []
		var seen: Array = []
		for id: int in ids:
			var p = bodies[id].player(pid)
			if p != null and p.colony != null:
				towns.append(p.colony.tech)
				seen.append([p.colony.tech.get_instance_id(), p.colony.tech.done.size()])
		if towns.size() < 2:
			_known.erase(pid)
			continue
		if _known.get(pid) == seen:
			continue
		var all := {}
		for t in towns:
			for k: String in t.done:
				all[k] = true
		var names: Array = all.keys()
		names.sort()
		for t in towns:
			for k: String in names:
				if not t.done.has(k):
					t.unlock(k)
		_known[pid] = towns.map(func(t): return [t.get_instance_id(), t.done.size()])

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
	if not _orders.is_empty():
		apply_due()
	if not has_space():
		home.step()
		return
	_sync_afar()
	home.step()
	_settle()
	for id: int in ids:
		if id != HOME and awake(id):
			bodies[id].step()
	Flights.fly(self)
	_share_research()

## Commands that are due, with the tick standing still (paused, or a turn's start).
func apply_due() -> void:
	if not has_space():
		home.apply_due()
		_run_orders()
		return
	_sync_afar()
	home.apply_due()
	_settle()
	for id: int in ids:
		if id != HOME:
			bodies[id].apply_due()
	_run_orders()

## Ship orders come after the planets' own of the same turn, in the order they were given.
func _run_orders() -> void:
	if _orders.is_empty():
		return
	var due := _orders
	_orders = []
	for cmd: Dictionary in due:
		Flights.order(self, cmd)
	_sync_afar()

## Home has moved: the other planets take over its pause and speed, its new players and who is where.
func _settle() -> void:
	_follow()
	_roster()
	_sync_afar()

# --- Commands ----------------------------------------------------------------------------

## The body a command goes to, -1 = no such body (the command does nothing, on every machine).
func body_of(cmd: Dictionary) -> int:
	if not cmd.has("body") or String(cmd.get("type", "")) in HOME_ONLY:
		return HOME
	var b = cmd["body"]
	if typeof(b) == TYPE_FLOAT and b == int(b):   # off the wire: JSON hands whole numbers over like this
		b = int(b)
	return b if typeof(b) == TYPE_INT and bodies.has(b) else -1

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
	if String(cmd.get("type", "")) in SHIP_ORDERS:
		_orders.append(cmd)
		return
	if String(cmd.get("type", "")) in EVERYWHERE and has_space():
		_tell_all(cmd)
		return
	var to := body_of(cmd)
	if to >= 0:
		bodies[to].enqueue_net(_bare(cmd))

## net/lockstep.gd: a command every machine agreed on. It lands on the next tick of the body it is for.
func enqueue_net(cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) in SHIP_ORDERS:
		_orders.append(cmd)
		return
	if String(cmd.get("type", "")) in EVERYWHERE and has_space():
		_tell_all(cmd)
		return
	var to := body_of(cmd)
	if to < 0:
		return
	cmd = _bare(cmd)
	cmd["tick"] = bodies[to].tick
	bodies[to].enqueue_net(cmd)

## The host's word about a player or a rule goes to every awake planet. Coming online, a hero stands up on the one planet
## he is on ("hero" false on the others): never on two, and on none while he is aboard.
func _tell_all(cmd: Dictionary) -> void:
	var ty := String(cmd.type)
	var pid := int(cmd.get("pid", -1))
	if away.has(pid) and ty != "player_names" and ty.begins_with("player_"):
		away[pid][1] = 1 if ty == "player_online" else 0
	for id: int in ids:
		var c := _bare(cmd).duplicate()
		if ty == "player_online" and where(pid) != id:
			c["hero"] = false
		c["tick"] = bodies[id].tick
		bodies[id].enqueue_net(c)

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

## Home's own dictionary, plus "space" once the game has left home:
##   bodies  [[id, Sim.to_dict()], ...] by id, the awake planets besides home
##   away    [[pid, planet or minus ship, online 1/0], ...] by pid, optional
##   fleet   Ships.to_dict(), optional
func to_dict() -> Dictionary:
	var d: Dictionary = home.to_dict()
	if not has_space():
		return d
	var others: Array = []
	for id: int in ids:
		if id != HOME:
			others.append([id, bodies[id].to_dict()])
	var sp := {"bodies": others}
	if not away.is_empty():
		sp["away"] = _away_rows()
	var f: Dictionary = fleet.to_dict()
	if not f.is_empty():
		sp["fleet"] = f
	d["space"] = sp
	return d

func _away_rows() -> Array:
	var out: Array = []
	var pids: Array = away.keys()
	pids.sort()
	for pid: int in pids:
		out.append([pid, int(away[pid][0]), int(away[pid][1])])
	return out

## What no planet's own hash covers, for net/lockstep.gd (its slice "w:space", only while has_state()).
func canonical() -> Array:
	return [_away_rows(), fleet.canonical(), _orders.size()]

func space_hash() -> int:
	return hash(canonical())

## Fills home in place and makes the away planets new. SaveSystem.from_json has checked the shape first.
func from_dict(d: Dictionary) -> void:
	var out = home.net_out
	bodies = {HOME: home}
	ids = [HOME]
	away = {}
	fleet = Ships.new()
	_known = {}
	_orders = []
	_looks = {}
	home.afar = {}
	home.from_dict(d)
	var sp: Dictionary = d.get("space", {})
	for e: Array in sp.get("bodies", []):
		var s = Sim.new()
		s.from_dict(e[1])
		bodies[int(e[0])] = s
	for e: Array in sp.get("away", []):
		away[int(e[0])] = [int(e[1]), int(e[2])]
	fleet.from_dict(sp.get("fleet", {}))
	ids = bodies.keys()
	ids.sort()
	set_net_out(out)

# --- What the screens ask (handoffs/space-wire-api.md, frozen) ----------------------------------------------------------
# Every call here is a look: it changes nothing a step reads.

func gal():
	if _gal == null or _gal.world_seed != home.seed:
		_gal = Galaxy.new(home.seed)
	return _gal

## The one planet a ship can go to in the first release: the first solid planet of the home system. -1 = none.
func target() -> int:
	for id: int in gal().body_ids(Galaxy.system_of(HOME)):
		if id != HOME and bool(gal().body(id).get("landable", false)):
			return id
	return -1

func body_name(id: int) -> String:
	return gal().body_name(id)

func ships(pid := -1) -> Array:
	var out: Array = []
	for r: Dictionary in fleet.rows:
		if pid < 0 or int(r.pid) == pid:
			out.append(_ship_row(r))
	return out

func ship(id: int) -> Dictionary:
	var r: Dictionary = fleet.ship(id)
	return {} if r.is_empty() else _ship_row(r)

func _ship_row(r: Dictionary) -> Dictionary:
	var l: Dictionary = r.load
	var goods: Array = (l.get("goods", []) as Array).duplicate(true)
	var ph: int = fleet.phase(r, tick)
	return {"id": int(r.id), "owner": int(r.pid), "from": int(r.from), "to": int(r.to), "start": int(r.t0), "end": int(r.t1),
		"phase": ph, "phase_name": Ships.PH_NAME[ph], "name": String(r.get("name", "Ship %d" % int(r.id))),
		"pad": int(r.get("pad", 0)), "fuel": int(r.get("pad", 0)) > 0 or int(r.get("fuel", 0)) > 0, "at": fleet.spot(r), "hero": l.has("hero"), "people": (l.get("people", []) as Array).size(),
		"soldiers": Manifest.soldiers_in(l), "goods": goods, "load_max": {"people": Manifest.MAX_PEOPLE, "soldiers": Manifest.MAX_SOLDIERS, "goods": Manifest.MAX_GOODS}}

## Stub: awake planets only.
func planets_of(pid: int) -> Array:
	return ids.filter(func(id): return bodies[id].player(pid) != null and bodies[id].player(pid).colony != null)

## Stub.
func asleep(_id: int) -> bool:
	return false

func trip_ticks(from: int, to: int) -> int:
	return Ships.trip_ticks(gal(), from, to)

## May the ship on `pad` of planet `body` leave for planet `to`? "" = yes, else one plain sentence.
func why_launch(pid: int, pad: int, to: int, body := HOME) -> String:
	return Flights.launch_error(self, pid, body, pad, to)

## People in his town on planet id, -1 = he has none there.
func population(pid: int, id: int) -> int:
	var s = bodies.get(id)
	var p = s.player(pid) if s != null else null
	return p.colony.population() if p != null and p.colony != null else -1

## The planet to look at before a landing: the real one while it is awake, else this machine's own copy, as it was when
## nobody had set foot on it.
func _look(id: int):
	if bodies.has(id):
		_looks.erase(id)
		return bodies[id]
	if not _looks.has(id):
		_looks[id] = make_body(id)
	return _looks[id]

## "" = a good place to land on planet `to`, else one plain sentence. With `ship`: for its owner and what is aboard.
func landing(to: int, x: int, y: int, ship := 0) -> String:
	if x < 0 or x >= Sim.Defs.WORLD_W or y < 0 or y >= Sim.Defs.WORLD_H:
		return Flights.E_OFF_MAP
	var s = _look(to)
	if s == null:
		return Flights.E_TOO_FAR
	var r: Dictionary = fleet.ship(ship)
	if not r.is_empty() and bodies.has(to):
		return Flights.place_error(self, int(r.pid), to, r.load, x, y)
	var rep: Dictionary = Landing.report(s, x, y, null)
	return "" if rep.ok else String(rep.why)

## Places to land on planet `to`, best first, at most 5: near his own town when he has one there.
func good_spots(to: int, pid: int) -> Array:
	var s = _look(to)
	if s == null:
		return []
	var out: Array = []
	var p = s.player(pid)
	if p != null and p.colony != null:
		var pad := Manifest.pad_at(s, pid)
		if pad.x >= 0:
			out.append(pad)
		var near := Manifest.near_town(s, pid, {"goods": [[0, 1]]}, Manifest.ROOM)
		if near.x >= 0:
			out.append(near)
		return out
	for i in 5:                             # five starts round the planet
		var at: Vector2i = Landing.find(s.world, Sim.Defs.WORLD_W * i / 5, Sim.Defs.WORLD_H / 2).spot
		if at.x >= 0 and not out.has(at):
			out.append(at)
	return out

## Stub.
func news(_pid: int) -> Array:
	return []

## May he give this order to that planet now? "" = yes.
func can_order(pid: int, body: int, type: String) -> String:
	var kind := OrderTable.of(type)
	if kind == "":
		return "That is not an order you can give from another planet." if where(pid) != body else ""
	var s = bodies.get(body)
	if s == null and not asleep(body):
		return "You have not been to %s yet." % body_name(body)
	if kind == OrderTable.HERO:
		if where(pid) < 0:
			return "Your hero is on a ship."
		return "" if where(pid) == body else "Your hero has to be on %s for that." % body_name(body)
	if where(pid) != body and not planets_of(pid).has(body):
		return "You have no town on %s." % body_name(body)
	return ""
