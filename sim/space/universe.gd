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

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Ships = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const OrderTable = preload("res://sim/space/order_table.gd")
const Flights = preload("res://sim/space/flights.gd")
const Landing = preload("res://sim/space/landing.gd")
const Drops = preload("res://sim/space/drops.gd")
const Rest = preload("res://sim/space/rest.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const Commands = preload("res://sim/commands.gd")
const Look = preload("res://sim/look.gd")
const AwayBook = preload("res://sim/away_book.gd")
const Relations = preload("res://sim/army/relations.gd")

const HOME := 0
const STARTS := 5           # round a planet: from each good_spots() looks for one place
const HOME_ONLY := ["pause", "speed", "pact"]   # (a pact is between two players: home's table, wherever they stand)
const EVERYWHERE := ["player_online", "player_offline", "player_names", "player_banned", "world_opened", "difficulty", "pvp",
	"towns_home"]          # each awake planet takes these
const PAD_ORDERS := ["space_load", "space_unload", "space_launch", "orbit_go"]   # those of them that need their planet awake
const SHIP_ORDERS := ["space_load", "space_unload", "space_launch", "space_land", "space_name", "space_route",   # not one planet's: flights.gd
	"orbit_go", "orbit_task", "orbit_drop", "orbit_fire", "orbit_lift"]                      # orbit.gd
const AWAY_PER_PLAYER := 1   # awake towns away from home one player may have
const AWAY_PER_WORLD := 4    # and the whole game
const NOWHERE := -1          # _living: no town of his has people...
const MANY := -2             # ...or towns on more than one planet have

var home                 # body 0's Sim; bodies[HOME] is the same object
var bodies := {}         # body id -> Sim
var ids: Array = [HOME]  # the body ids, rising: every walk over the bodies uses this order
var fleet = Ships.new()  # every ship of the game (sim/space/ship.gd); its ticks are this object's, never a planet's
var orbit := Orbit.new() # the fights over the planets, the soldiers and shots on their way down (sim/space/orbit.gd)
var away := {}           # pid -> [planet id, or minus the ship's id; online 1/0]: only players whose hero is not at home
var naps := {}           # planet id -> a planet asleep (sim/space/rest.gd): its text, its books, the orders waiting for it
var awake_rows := {}     # planet id -> beside a planet awake: how long it stays so, its last sunrises (rest.gd)
var told := {}           # pid -> {planet id: what his town there did in its last sleep}
var left := {}           # pid -> 0, or the tick he hears that an order of his came to nothing (Flights.remind)
var _readers := {}       # planet id -> a worker reading a sleeping planet, or making a new one (ground_ahead), ahead: this
                         # machine's, a step only ever waits for it
var _orders: Array = []  # ship orders waiting for the next step or apply_due. A planet that wakes at the end of a step hands
                         # over the ones it held, so between turns there can be some: saved and hashed, like Sim._queue
var _looks := {}         # planet id -> this machine's own copy for the landing map: a step never reads it
var _far := {}           # planet id -> the places a worker found on it as it was made, one per start (look_take)
var _afar_of := PackedInt64Array()   # what _sync_afar last went by, and _share_research: derived, never saved or hashed
var _known_of := PackedInt64Array()
var _known := {}         # pid -> what _share_research last saw: derived, never saved or hashed
var _part := {}          # a load on its way (load_step): {out, at: the row of space.bodies, -1 = home, sim, i: its next part}
var _gal = null          # the galaxy, made from home's seed when first asked for: derived, never saved or hashed
const NOT_YET := -2
var _goal := NOT_YET      # target() of that galaxy

func _init(p_home = null) -> void:
	home = p_home if p_home != null else Sim.new()
	bodies[HOME] = home
	_hook(HOME)

## The Universe of w: w itself, or a new one round a lone Sim (tests and tools hand over a Sim).
static func around(w):
	return w if not (w is Object) or w.has_method("add_body") else new(w)   # null, and a test's stand-in, stay as they are

## The home Sim of a Universe, or the lone Sim itself.
static func home_of(w):
	return w.home if w is Object and w.has_method("add_body") else w

func has_away() -> bool:
	return ids.size() > 1

## The same, with the planets that sleep: they are nobody's to draw, but there is a town to turn to.
func has_others() -> bool:
	return ids.size() > 1 or not naps.is_empty()

## Something of this game is not in any planet's own state: a hero away, a ship.
func has_state() -> bool:
	return not away.is_empty() or not fleet.rows.is_empty() or fleet.next_id > 1 or not naps.is_empty() or not orbit.is_empty()

func has_space() -> bool:
	return ids.size() > 1 or has_state()

## Whether to_dict() writes "space": the save then needs a game that knows it (sim/save_system.gd's number).
func saves_space() -> bool:
	return has_space() or not _orders.is_empty()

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
	_looks.erase(id)
	_hook(id)
	_follow()

## Planet id has just come to the others (new, or awake again): home's rules, players and who is where. `since` = the
## tick it fell asleep (-1 = it is new).
func join_in(id: int, since := -1) -> void:
	_catch_up_rules(bodies[id], since)
	_roster()
	_sync_afar()

## Planet id leaves the live ones: rest.gd keeps it.
func take_body(id: int) -> void:
	bodies.erase(id)
	_looks.erase(id)
	ids = bodies.keys()
	ids.sort()

## Planet id as the galaxy describes it, on home's day and rules, with nobody on it: no hero, no town, no ship. It is
## not in the game yet. The same id gives the same planet on every machine; null = nowhere to land.
## `made` = what a worker of ground_ahead(id) brought, {} = make it all now.
func make_body(id: int, made := {}):
	if not can_make(id):
		return null
	var b: Dictionary = gal().body(id)
	var c = home.rules_colony()
	var lr: Dictionary = home.land_rules
	var s = Sim.new()
	s.new_planet(int(b.seed), (b.params as Dictionary).duplicate(true), {"difficulty": home.difficulty, "sun": home.sun_on,
		"weather": home.weather_on, "day": home.day, "day_time": home.day_time,
		"cit": c.cit_host != null if c != null else bool(lr.get("cit", false)),
		"sandbox": c.sandbox if c != null else bool(lr.get("sandbox", false)),
		"instant": c.instant_build if c != null else bool(lr.get("instant", false))}, made)
	return s

func can_make(id: int) -> bool:
	return id != HOME and bool(gal().body(id).get("landable", false))

## A worker makes the ground of planet id while the ship is on its way; the turn it lands on takes it (open_body), or
## waits for it, so the planet is there on the same turn whatever the machine. `at` = where the ship will land (x < 0 not
## picked yet): the land around it is made too, and again when he picks another place on the way.
func ground_ahead(id: int, at := Vector2i(-1, -1)) -> void:
	if bodies.has(id) or naps.has(id):
		return
	var rd = _readers.get(id)
	if rd != null:
		if at.x >= 0 and not rd.spots.has(at) and rd.done():
			var made: Dictionary = rd.take()
			rd.spots[at] = true
			rd.make(func(): return Sim.ground_near(made, at))
		return
	if not can_make(id):
		return
	var b: Dictionary = gal().body(id)
	var from := int(b.seed)
	var params: Dictionary = (b.params as Dictionary).duplicate(true)
	Sim.warm_ground()
	rd = Rest.Books.Reader.new()
	if at.x >= 0:
		rd.spots[at] = true
	rd.make(func(): return Sim.ground_near(Sim.planet_ground(from, params), at))
	_readers[id] = rd

## make_body(id) joins the game (or the planet that is there already, woken if it sleeps). null = nowhere to land.
func open_body(id: int):
	if naps.has(id):
		Rest.wake(self, id)
		return bodies.get(id)
	if not bodies.has(id):
		var rd = _readers.get(id)
		_readers.erase(id)
		var s = make_body(id, rd.take() if rd != null else {})
		if s == null:
			return null
		add_body(id, s)
		join_in(id)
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
func _catch_up_rules(s, since := -1) -> void:
	for pid in mini(s.players.size(), home.players.size()):
		var q = home.players[pid]
		var p = s.players[pid]
		p.name = q.name
		p.civ = q.civ
		p.color = q.color
		if s.relations != null and s._keeps_clock(pid):          # (orbit-3: also one who only has soldiers from orbit there)
			s.relations.set_presence(pid, online(pid), s.tick)
		if p.colony != null:
			s.raids.set_presence(pid, online(pid), s.tick)
			if since >= 0 and not online(pid):
				_true_absence(s, pid)
			if s.deals != null:
				s.deals.presence(pid, online(pid), s.tick)
			# His own absence (v0.3.1) is counted on every planet his town is awake on. Nobody tells a sleeping planet that
			# he came back, so its book may still count an absence that is over: home, always awake, knows his last one.
			var h: Dictionary = q.away
			var old: bool = since >= 0 and (h.is_empty() or int(h.t0) > since)
			if old:
				p.away = {}                 # the card tells of his last absence, never of one before it
			elif online(pid):
				AwayBook.finish(p, s.tick)
			if online(pid) and p.colony.families != null:      # nor did anybody take the town's day of rest back (families.gd
				p.colony.families.wake(p.colony, s._on_the_road(p.colony))   # rest_left): now, before an order moves people
			if not online(pid):
				AwayBook.start(p, s.tick)
	if s.difficulty != home.difficulty:
		s.difficulty = home.difficulty
		s._set_difficulty(home.difficulty)
	if s.relations != null and home.relations != null and s.relations.pvp_setting != home.relations.pvp_setting:
		s.relations.set_pvp(home.relations.pvp_setting, 0, s.tick)
	if s.relations != null and home.relations != null:        # one day of notice for everybody: what is left of home's
		var left: int = home.relations.notice_left(home.tick)
		if s.relations.notice_left(s.tick) != left:
			s.relations.armed_at = s.tick + left

## How long he has really been away: this planet's clock stood still while it slept, home's never does. Without this his
## grace of OFFLINE_GRACE_TICKS would start again at every waking. Home may have let him off the grace (relations.gd
## past_grace: the world was shut, or nobody else was on when he left): then so does this planet.
func _true_absence(s, pid: int) -> void:
	var o: int = pid * Relations.K_N
	if home.relations.cols[o + Relations.K_ONLINE] != 0:
		return
	var gone: int = home.tick - int(home.relations.cols[o + Relations.K_OFF_SINCE])
	s.relations.shelter(pid, maxi(0, s.tick - gone + Relations.OFFLINE_GRACE_TICKS))
	s.raids.restore_presence(pid, false, s.relations.cols[o + Relations.K_OFF_SINCE], s.relations.cols[o + Relations.K_BACK_UNTIL], s.tick)
	if home.away(pid):
		s.relations.past_grace(pid, s.tick)
		s.raids.past_grace(pid, s.tick)

## Each planet knows which players are in the game but not on it: their towns there take orders (Sim.afar).
func _sync_afar() -> void:
	for id: int in ids:                     # lane planet-rules: a hero breathes near his own standing ship. Before the early
		if bodies[id].pl_air == PlanetRules.TOXIC:   # return below: ships land and leave with nobody changing planet
			bodies[id].air_ships = _standing(id)
	var hard: bool = home.difficulty == Defs.Difficulty.HARD and has_space()
	var now := PackedInt64Array([int(hard)])   # who is where, which planets there are and, on Hard, who lives where: the
	for pid in home.players.size():         # same as last time = nothing to do
		now.append(where(pid) * 2 + int(online(pid)))
	for id: int in ids:
		now.append(bodies[id].get_instance_id())
	var lives := PackedInt64Array()
	if hard:
		lives = _living()
		now.append_array(lives)
		for p in home.players:
			now.append(int(p.colony != null))
	if now == _afar_of:
		return
	_afar_of = now
	for id: int in ids:
		var m := {}
		for pid in home.players.size():
			if where(pid) != id and online(pid):
				m[pid] = true
		bodies[id].afar = m
		bodies[id].kept = {}
	if not hard:
		return
	# Hard: nobody is defeated while a town of his lives on another planet. With none left, home in a shared world still
	# gets people again (Sim._relief, _lost_pass): a hero down on a planet waits for them (false). Alone it is the end.
	for pid in home.players.size():
		for id: int in ids:
			if lives[pid] != NOWHERE and lives[pid] != id:
				bodies[id].kept[pid] = true
			elif id != HOME and home.players.size() > 1 and home.players[pid].colony != null:
				bodies[id].kept[pid] = false

## By player number: the planet with people of his, NOWHERE or MANY. population() for everyone in one walk, because this
## runs twice a tick. Read anew each time: a machine that has just joined must find the same as the others.
func _living() -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(home.players.size())
	out.fill(NOWHERE)
	for id: int in ids:
		var players: Array = bodies[id].players
		for pid in mini(players.size(), out.size()):
			var c = players[pid].colony
			if c != null and c.population() > 0:
				out[pid] = id if out[pid] == NOWHERE else MANY
	for id: int in naps:
		for town: Dictionary in naps[id].books.get("towns", []):
			var pid := int(town.pid)
			if int(town.pop) >= Rest.Books.K and pid < out.size():
				out[pid] = id if out[pid] == NOWHERE else MANY
	return out

## Hard: his town there is dead, the wait after his knock-out is over, and a town of his lives on another planet: that is
## where he gets up. Home first.
func _bring_back() -> void:
	if ids.all(func(id): return bodies[id].homeward.is_empty()):
		return
	var moved := false
	for id: int in ids.duplicate():
		var s = bodies[id]
		if s.homeward.is_empty():
			continue
		var who: Array = s.homeward
		s.homeward = []
		for pid: int in who:
			var towns: Array = planets_of(pid).filter(func(i): return i != id and population(pid, i) > 0)
			if towns.is_empty():
				continue
			var to: int = towns.min()       # (HOME is 0)
			var there = open_body(to)
			if there == null:
				continue
			set_where(pid, to)
			Manifest.get_up(s, there, pid)
			moved = true
	if moved:
		_sync_afar()

## pid -> the tiles of his ships that stand on planet `id`.
func _standing(id: int) -> Dictionary:
	var out := {}
	for r: Dictionary in fleet.rows:
		if int(r.ph) == Ships.Ph.LOADING and int(r.from) == id and fleet.spot(r).x >= 0:
			if not out.has(int(r.pid)):
				out[int(r.pid)] = []
			out[int(r.pid)].append(fleet.spot(r))
	return out

## What one of a player's awake towns has researched, all of them know, on the same tick.
func _share_research() -> void:
	var now := PackedInt64Array()
	for id: int in ids:
		for p in bodies[id].players:
			if p.colony != null:
				now.append(p.colony.tech.get_instance_id())
				now.append(p.colony.tech.done.size())
	if now == _known_of:
		return
	_known_of = now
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
	_lead()

## Pacts: every other planet asks home's table (relations.gd `lead`), and its soldiers and turrets know of a pact made or
## over at once, as they do after a load.
func _lead() -> void:
	if home.relations == null:
		return
	var bits: int = home.relations.pact_bits()
	for id: int in ids:
		var s = bodies[id]
		if id == HOME or s.relations == null:
			continue
		if s.relations.lead != home:
			s.relations.follow(home)
		if s.relations.told != bits:
			s.relations.told = bits
			if s.army != null:
				s._rel_sync()

## Home learns who has a town on another planet, awake or asleep, and whose soldiers from orbit are down there: he may deal,
## and his pacts live on without a town at home. Of him who has neither anywhere they end. Read anew each time, so a machine
## that has just joined knows the same.
func _know_towns(act := true) -> void:
	var r = home.relations
	if r == null:
		return
	var there := 0
	var pairs := 0                       # who is down against whom on the planets awake (Relations.came)
	var men := 0
	var foes := 0
	for id: int in ids:
		if id != HOME:
			var here := 0
			for p in bodies[id].players:
				if p.colony != null:
					here |= 1 << p.pid
			there |= here
			var o = bodies[id].relations
			if o != null:
				pairs |= o.came
				if o.came != 0 or here & (here - 1) != 0:       # two of them are there
					foes |= o.foes(bodies[id].tick)
	for id: int in naps:
		var here := 0
		for town: Dictionary in naps[id].books.get("towns", []):
			here |= 1 << int(town.pid)
		for pid: int in naps[id].war:       # in its list of wars and no town there: his soldiers are (Drops.wake_for)
			if (here >> pid) & 1 == 0:
				men |= 1 << pid
		there |= here
	r.towns_away = there
	r.came_away = pairs
	r.foes_away = foes
	r.men_away = men | r.came_pids(pairs)
	r.made.clear()
	r.away_off = 0
	for pid in home.players.size():
		if r._elsewhere(pid) and not r.live(pid) and not online(pid):
			r.away_off |= 1 << pid
	if not act or r.pacts.is_empty():
		return
	var bits: int = r.pact_bits()
	for pid in home.players.size():
		if not r.live(pid):
			if not r._elsewhere(pid) and not r.came_any(pid):
				r.clear_pacts(pid)
			else:
				r._rest_offers(pid, online(pid), home.tick)
	if r.pact_bits() != bits and home.army != null:
		home._rel_sync()

## A pact made at home just now: squads on the other planets stop attacking too.
func _stand_down() -> void:
	var r = home.relations
	if r == null or r.made.is_empty():
		return
	for e: Array in r.made:
		for id: int in ids:
			var s = bodies[id]
			if id != HOME and s.relations != null and s.army != null:
				s.relations._stand_down(s, e[0], e[1])
				s.relations._stand_down(s, e[1], e[0])
		for id: int in Rest.nap_ids(self):
			Rest.pact_made(self, naps[id], e[0], e[1])
	r.made.clear()

# --- The step ----------------------------------------------------------------------------

func awake(id: int) -> bool:
	return bodies.has(id)

## One tick everywhere, in id order: the planets, then who sleeps and who wakes, then the ships.
func step() -> void:
	var was := Look.on
	Look.on = Look.STEP                     # what is decided between the planets' own steps never uses a panel's answer
	_step()
	Look.on = was

func _step() -> void:
	if not _orders.is_empty():
		apply_due()
	if not has_space():
		home.step()
		return
	_sync_afar()
	_know_towns()
	home.step()
	_settle()
	for id: int in ids:
		if id != HOME:
			bodies[id].step()
	_bring_back()
	Rest.tick(self)
	Flights.fly(self)
	Orbit.tick(self)
	Drops.day(self)
	if not left.is_empty():
		Flights.remind(self)
	_share_research()
	Rest.gather(self)
	_know_towns()

## Commands that are due, with the tick standing still (paused, or a turn's start).
func apply_due() -> void:
	var was := Look.on
	Look.on = Look.STEP
	_apply_due()
	Look.on = was

func _apply_due() -> void:
	if not has_space():
		home.apply_due()
		_run_orders()
		return
	_sync_afar()
	_know_towns()
	home.apply_due()
	_settle()
	for id: int in ids:
		if id != HOME:
			bodies[id].apply_due()
	_run_orders()
	if home.paused:                         # no ticks pass: whoever was called wakes now
		for id: int in Rest.nap_ids(self):
			if int(naps[id].wake) >= 0:
				Rest.wake(self, id)
	Rest.gather(self)
	_know_towns()

## Ship orders come after the planets' own of the same turn, in the order they were given.
func _run_orders() -> void:
	if _orders.is_empty():
		return
	var due := _orders
	_orders = []
	for cmd: Dictionary in due:
		var at := _needs(cmd)
		if naps.has(at):
			Rest.hold(self, at, cmd)
			continue
		if String(cmd.type).begins_with("orbit_"):
			Orbit.order(self, cmd)
		else:
			Flights.order(self, cmd)
	_sync_afar()

## The planet that has to be awake for this ship order, NOT = none: a ship that is up already flies on without one.
## orbit_go may name his ship instead of a pad: then it is the planet that ship stands on.
func _needs(cmd: Dictionary) -> int:
	if naps.is_empty() or not String(cmd.type) in PAD_ORDERS:
		return Flights.NOT
	if String(cmd.type) == "orbit_go" and cmd.has("ship"):
		var r: Dictionary = fleet.ship(Flights.whole(cmd.ship))
		var by := Flights.whole(cmd.by) if cmd.get("by") != null else 0
		return int(r.from) if not r.is_empty() and int(r.pid) == by and int(r.ph) == Ships.Ph.LOADING else Flights.NOT
	return Flights.whole(cmd.get("body")) if String(cmd.type) != "orbit_go" or cmd.has("pad") else Flights.NOT

## Home has moved: the other planets take over its pause and speed, its new players and who is where.
func _settle() -> void:
	_follow()
	_stand_down()
	_roster()
	_sync_afar()

# --- Commands ----------------------------------------------------------------------------

## The body a command goes to, -1 = no such body (the command does nothing, on every machine).
func body_of(cmd: Dictionary) -> int:
	if not cmd.has("body") or String(cmd.get("type", "")) in HOME_ONLY:
		return HOME
	var b = cmd["body"]
	b = Flights.whole(b)
	return b if bodies.has(b) else -1

## A command for a sleeping planet waits there (rest.gd). false = it is not for one.
func _held(cmd: Dictionary) -> bool:
	var id := Flights.whole(cmd.get("body")) if not naps.is_empty() else Flights.NOT
	if not naps.has(id):
		return false
	Rest.hold(self, id, cmd)
	return true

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
	if not String(cmd.get("type", "")) in HOME_ONLY and _held(cmd):
		return
	var to := body_of(cmd)
	if to >= 0:
		Rest.used(self, to, cmd)
		cmd = _bare(cmd)
		if to != HOME:                 # a planet that slept counts fewer ticks than home: a screen's tick would lie ahead there
			cmd["tick"] = bodies[to].tick
		bodies[to].enqueue_net(cmd)

## net/lockstep.gd: a command every machine agreed on. It lands on the next tick of the body it is for.
func enqueue_net(cmd: Dictionary) -> void:
	if String(cmd.get("type", "")) in SHIP_ORDERS:
		_orders.append(cmd)
		return
	if String(cmd.get("type", "")) in EVERYWHERE and has_space():
		_tell_all(cmd)
		return
	if not String(cmd.get("type", "")) in HOME_ONLY and _held(cmd):
		return
	var to := body_of(cmd)
	if to < 0:
		return
	Rest.used(self, to, cmd)
	cmd = _bare(cmd)
	cmd["tick"] = bodies[to].tick
	bodies[to].enqueue_net(cmd)

## The host's word about a player or a rule goes to every awake planet. Coming online, a hero stands up on the one planet
## he is on ("hero" false on the others): never on two, and on none while he is aboard. If that planet sleeps it wakes now.
func _tell_all(cmd: Dictionary) -> void:
	var ty := String(cmd.type)
	var pid := int(cmd.get("pid", -1))
	if away.has(pid) and (ty == "player_online" or ty == "player_offline"):
		away[pid][1] = 1 if ty == "player_online" else 0
		if ty == "player_online" and naps.has(where(pid)):
			Rest.wake(self, where(pid))
	if ty == "player_offline":
		Orbit.left_game(self, pid)
	if ty == "towns_home":
		Rest.towns_home(self, pid)
		Orbit.removed(self, pid)
		Rest.Routes.stop_all(self, pid)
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

## What a planet holds of this object: the ships' fights over it, and its way out.
func _hook(id: int) -> void:
	bodies[id].set("sky", orbit)                    # (set: a test's stand-in has no such field)
	bodies[id].set("sky_id", id)
	if id != HOME:
		bodies[id].net_out = _from_away.bind(id) if home.net_out != null else null

func _from_away(cmd: Dictionary, id: int) -> void:
	send(id, cmd)

# --- Saves ---------------------------------------------------------------------------------

## Home's own dictionary, plus "space" once the game has left home:
##   bodies  [[id, Sim.to_dict()], ...] by id, the awake planets besides home
##   away    [[pid, planet or minus ship, online 1/0], ...] by pid, optional
##   fleet   Ships.to_dict(), optional
##   naps, beside, news   the planets asleep and what is kept beside those awake (rest.gd), optional
##   orders  ship orders that run on the next tick, optional (also before the game has left home: the first one of all)
##   left    [[pid, 0 or a tick], ...] by pid: who is told, back in the game, that his order came to nothing, optional
##   orbit   Orbit.to_dict(), optional
func to_dict(lend := false) -> Dictionary:
	var d: Dictionary = home.to_dict(lend)
	if not saves_space():
		return d
	var others: Array = []
	for id: int in ids:
		if id != HOME:
			others.append([id, bodies[id].to_dict(lend)])
	var sp := {"bodies": others}
	if not away.is_empty():
		sp["away"] = _away_rows()
	var f: Dictionary = fleet.to_dict()
	if not f.is_empty():
		sp["fleet"] = f
	Rest.to_save(self, sp)
	if not _orders.is_empty():
		sp["orders"] = _orders.duplicate(true)
	if not left.is_empty():
		sp["left"] = _left_rows()
	if not orbit.is_empty():
		sp["orbit"] = orbit.to_dict()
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
	var out := [_away_rows(), fleet.canonical(), Rest.texts(_orders), Rest.canonical(self)]
	if not left.is_empty():
		out.append(_left_rows())
	if not orbit.is_empty():
		out.append(["orbit", orbit.canonical()])   # by name: never the same list as _left_rows()
	return out

func _left_rows() -> Array:
	var pids: Array = left.keys()
	pids.sort()
	return pids.map(func(p): return [p, int(left[p])])

func space_hash() -> int:
	return hash(canonical())

## Fills home in place and makes the away planets new. SaveSystem.from_json has checked the shape first.
func from_dict(d: Dictionary) -> void:
	var i := 0
	while load_step(d, i):
		i += 1

## from_dict one part at a time, always in this order (as Sim.load_step, for a join that spreads them over frames): home
## part by part, then every planet awake part by part, then what needs them all. True = there is a part i + 1.
func load_step(d: Dictionary, i: int) -> bool:
	if i == 0:
		_load_reset()
	var sp: Dictionary = d.get("space", {})
	var rows: Array = sp.get("bodies", [])
	var at: int = _part.at
	if _part.sim.load_step(d if at < 0 else rows[at][1], _part.i):
		_part.i += 1
		return true
	if at >= 0:
		bodies[int(rows[at][0])] = _part.sim
	if at + 1 < rows.size():
		_part.merge({"at": at + 1, "sim": Sim.new(), "i": 0}, true)
		return true
	_load_space(sp)
	set_net_out(_part.out)
	_part = {}
	return false

func _load_reset() -> void:
	_part = {"out": home.net_out, "at": -1, "sim": home, "i": 0}
	bodies = {HOME: home}
	ids = [HOME]
	away = {}
	fleet = Ships.new()
	orbit = Orbit.new()
	_known = {}
	_known_of = PackedInt64Array()
	_afar_of = PackedInt64Array()
	_orders = []
	_looks = {}
	_far = {}
	naps = {}
	awake_rows = {}
	told = {}
	left = {}
	_readers = {}
	home.afar = {}

func _load_space(sp: Dictionary) -> void:
	for e: Array in sp.get("away", []):
		away[int(e[0])] = [int(e[1]), int(e[2])]
	fleet.from_dict(sp.get("fleet", {}))
	orbit.from_dict(sp.get("orbit", {}))
	Rest.from_save(self, sp)
	_orders = Rest._ints(sp.get("orders", []))
	for e: Array in sp.get("left", []):
		left[int(e[0])] = int(e[1])
	ids = bodies.keys()
	ids.sort()
	_one_table()
	_lead()
	_know_towns(false)

## A save from when every planet had pacts of its own: home's table takes them over, awake planets first (relations.gd
## take_over). A sleeping one still has them in its text, so it is marked and read once.
func _one_table() -> void:
	if home.relations == null:
		return
	var old := false
	for id: int in ids:
		var s = bodies[id]
		if id != HOME and s.relations != null and not s.relations.pacts.is_empty():
			home.relations.take_over(s.relations._pact_flat(), s.tick, home.tick)
			old = true
	for id: int in Rest.nap_ids(self):
		var n: Dictionary = naps[id]
		if not n.has("led"):
			var rel: Dictionary = Rest.old_pacts(n)
			if not rel.is_empty():
				home.relations.take_over(rel.rows, rel.tick, home.tick)
				n["led"] = true
				old = true
	if old:                          # that build wrote down nothing for the planets that sleep in such a peace
		for a in home.players.size():
			for b in range(a + 1, home.players.size()):
				if home.relations.pact_of(a, b) != 0:
					for id: int in Rest.nap_ids(self):
						Rest.pact_made(self, naps[id], a, b, true)

# --- What the screens ask (handoffs/space-wire-api.md, frozen) ----------------------------------------------------------
# Every call here is a look: it changes nothing a step reads.

func gal():
	if _gal == null or _gal.world_seed != home.seed:
		_gal = Galaxy.new(home.seed)
		_goal = NOT_YET
	return _gal

## The one planet a ship can go to in the first release: the first solid planet of the home system. -1 = none.
func target() -> int:
	var g = gal()
	if _goal == NOT_YET:               # every ship on a route asks, and it is the same as long as the galaxy is
		_goal = -1
		for id: int in g.body_ids(Galaxy.system_of(HOME)):
			if id != HOME and bool(g.body(id).get("landable", false)):
				_goal = id
				break
	return _goal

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
	var kind := clampi(int(r.kind), 0, Ships.HP_MAX.size() - 1)
	var over: bool = ph == Ships.Ph.WAITING
	var full: bool = over and bodies.has(int(r.to)) and Manifest.crowded(bodies[int(r.to)], int(r.pid), l)
	var no_town: bool = over and Manifest.no_founder(l) and population(int(r.pid), int(r.to)) < 0   # no place there can take it
	return {"id": int(r.id), "owner": int(r.pid), "from": int(r.from), "to": int(r.to), "start": int(r.t0), "end": int(r.t1),
		"phase": ph, "phase_name": Ships.PH_NAME[ph], "name": String(r.get("name", "Ship %d" % int(r.id))),
		"pad": int(r.get("pad", 0)), "fuel": over or int(r.get("pad", 0)) > 0 or int(r.get("fuel", 0)) > 0, "full": full,
		"no_town": no_town, "at": fleet.spot(r), "hero": l.has("hero"), "people": (l.get("people", []) as Array).size(),
		"soldiers": Manifest.soldiers_in(l), "goods": goods,
		"kind": kind, "hp": int(r.get("hp", Ships.HP_MAX[kind])), "hp_max": int(Ships.HP_MAX[kind]),
		"held": Orbit.held(self, r) if over else 0,
		"task": int(r.get("task", 0)) if ph == Ships.Ph.ORBIT else -1, "shots": int(Ships.SHOTS[kind]) - int(r.get("sh", 0)),
		"route": r.get("route", {}),
		"load_max": {"people": Manifest.MAX_PEOPLE, "soldiers": Manifest.MAX_SOLDIERS, "goods": Manifest.MAX_GOODS}}

func planets_of(pid: int) -> Array:
	var all: Array = ids + naps.keys()
	all.sort()
	return all.filter(func(id): return population(pid, id) >= 0)

func asleep(id: int) -> bool:
	return naps.has(id)

## Awake, or waking, only for a war: it falls asleep when somebody needs the room (rest.gd).
func yields(id: int) -> bool:
	return Rest.for_war(self, id, naps[id]) if naps.has(id) else Rest.yields(self, id)

func trip_ticks(from: int, to: int) -> int:
	return Ships.trip_ticks(gal(), from, to)

## May the ship on `pad` of planet `body` leave for planet `to`? "" = yes, else one plain sentence.
func why_launch(pid: int, pad: int, to: int, body := HOME) -> String:
	return Flights.launch_error(self, pid, body, pad, to)

## People in his town on planet id, asleep or awake, -1 = he has none there.
func population(pid: int, id: int) -> int:
	if naps.has(id):
		return Rest.population(self, pid, id)
	var s = bodies.get(id)
	var p = s.player(pid) if s != null else null
	return p.colony.population() if p != null and p.colony != null else -1

## The planet to look at before a landing: the real one while it is awake, else this machine's own copy, as it was when
## it fell asleep or, when nobody has set foot on it, as it was made.
func _look(id: int):
	if bodies.has(id):
		_looks.erase(id)
		return bodies[id]
	if not _looks.has(id):
		_looks[id] = Rest.copy(self, id) if naps.has(id) else make_body(id)
	return _looks[id]

## "" = a good place to land on planet `to`, else one plain sentence. With `ship`: for its owner and what is aboard.
## Without one: for player `pid`, whose own land is no reason against it; -1 = for a stranger.
func landing(to: int, x: int, y: int, ship := 0, pid := -1) -> String:
	if x < 0 or x >= Sim.Defs.WORLD_W or y < 0 or y >= Sim.Defs.WORLD_H:
		return Flights.E_OFF_MAP
	var s = _look(to)
	if s == null:
		return Flights.E_TOO_FAR
	var r: Dictionary = fleet.ship(ship)
	if not r.is_empty() and (bodies.has(to) or naps.has(to)):
		return Flights.for_kind(int(r.kind), Flights.place_on(s, int(r.pid), r.load, x, y))
	if pid >= 0 and population(pid, to) >= 0:
		return Flights.place_on(s, pid, {}, x, y)
	var rep: Dictionary = Landing.report(s, x, y, s.player(pid) if pid >= 0 else null)
	return "" if rep.ok else String(rep.why)

## Places to land on planet `to`, best first, at most 5: near his own town when he has one there. Each is one landing()
## says yes to: land of another player is left out.
func good_spots(to: int, pid: int) -> Array:
	var s = _look(to)
	if s == null:
		return []
	var p = s.player(pid)
	if p != null and p.colony != null:
		return near_spots(s, pid)
	var out: Array = []
	for i in STARTS:
		add_spot(s, p, far_spot(to, s.world, i), out)
	return out

func near_spots(s, pid: int) -> Array:
	var out: Array = []
	var pad := Manifest.pad_at(s, pid)
	if pad.x >= 0:
		out.append(pad)
	var near := Manifest.near_town(s, pid, {"goods": [[0, 1]]}, Manifest.ROOM)
	if near.x >= 0:
		out.append(near)
	return out

func add_spot(s, p, at: Vector2i, out: Array) -> void:
	if at.x >= 0 and not out.has(at) and Landing.report(s, at.x, at.y, p).ok:
		out.append(at)

## The place found from start i. Nobody builds on a planet no one has been to: what the worker found there stays true.
func far_spot(id: int, world, i: int) -> Vector2i:
	if _far.has(id) and not bodies.has(id) and not naps.has(id):
		return _far[id][i]
	return _find_from(world, i)

static func _find_from(world, i: int, stop = null) -> Vector2i:
	return Landing.find(world, Sim.Defs.WORLD_W * i / STARTS, Sim.Defs.WORLD_H / 2, stop).spot

## The slow half of _look(id) on a worker thread, for a window that must not wait (game/landing_search.gd); look_take()
## brings it in. null = nothing slow is left.
func look_ahead(id: int):
	if bodies.has(id) or _looks.has(id) or not (naps.has(id) or can_make(id)):
		return null
	var rd = Rest.Books.Reader.new()
	if naps.has(id):
		rd.start(naps[id].text)
		return rd
	var b: Dictionary = gal().body(id)
	var from := int(b.seed)
	var params: Dictionary = (b.params as Dictionary).duplicate(true)
	Sim.warm_ground()
	var stop = rd.stop                             # (not rd itself: it would hold its own job and never be let go)
	rd.make(func():
		var made: Dictionary = Sim.planet_ground(from, params, stop)
		if stop.on:                                # the world was left: nobody takes this
			return {}
		made["far"] = range(STARTS).map(func(i): return _find_from(made.world, i, stop))
		return made)
	return rd

## (A planet that woke or fell asleep meanwhile is not what the worker saw: _look() asks again.)
func look_take(id: int, rd) -> void:
	var made: Dictionary = rd.take()
	if bodies.has(id) or _looks.has(id) or naps.has(id) == made.has("far"):
		return
	if naps.has(id):
		_looks[id] = Rest.Books.land(made, naps[id].books.duplicate(true), 0).sim
	else:
		_far[id] = made.far
		_looks[id] = make_body(id, made)

## The ground of planet id when it is here already, else null.
func look_world(id: int):
	var s = bodies.get(id, _looks.get(id))
	return s.world if s != null else null

## What his towns did while their planets slept: the newest wake of each.
func news(pid: int) -> Array:
	var out: Array = []
	for r: Array in Rest.news_rows(self):
		if r[0] == pid:
			out.append({"body": r[1], "name": body_name(r[1]), "tick": r[2], "days": r[3] / Sim.Defs.DAY_TICKS, "goods": r[4],
				"came": r[5], "born": r[6], "hungry_days": r[7]})
	return out

## What player `pid` sees over planet `body`: his ships in orbit there, everybody else's, the warnings and fights he is part
## of, the soldiers and shots on their way down, and why no ship of his can come down there now ("" = it can).
func orbit_view(pid: int, body: int) -> Dictionary:
	var over := func(r: Dictionary) -> bool: return int(r.ph) == Ships.Ph.ORBIT and int(r.to) == body
	var mine: Array = fleet.rows.filter(func(r): return over.call(r) and int(r.pid) == pid)
	var foes: Array = fleet.rows.filter(func(r): return over.call(r) and int(r.pid) != pid)
	var here := func(r: Dictionary) -> bool: return int(r.body) == body
	return {"ships": mine.map(_ship_row), "foes": foes.map(_ship_row),
		"rows": orbit.rows.filter(func(r): return here.call(r) and pid in [int(r.by), int(r.foe)]).duplicate(true),
		"ground": orbit.falls.filter(here).duplicate(true) + orbit.marks.filter(here).duplicate(true),
		"why": Orbit.E_BLOCKED if not mine.is_empty() and Orbit.blocked(self, {"pid": pid, "to": body, "ph": Ships.Ph.WAY, "t1": tick}) else ""}

## Why he can't give the orbit order `cmd` now, "" = he can.
func orbit_why(pid: int, cmd: Dictionary) -> String:
	return Orbit.refusal(self, pid, cmd)

## The warnings and fights that are aimed at him, on every planet, by (planet, who).
func orbit_alarms(pid: int) -> Array:
	return orbit.rows.filter(func(r): return int(r.foe) == pid).duplicate(true)

## May he give this order to that planet now? "" = yes.
func can_order(pid: int, body: int, type: String) -> String:
	var kind := OrderTable.of(type)
	if kind == "":
		return "That is not an order you can give from another planet. Go there to do it." if where(pid) != body else ""
	var s = bodies.get(body)
	if s == null and not asleep(body):
		return "You have not been to %s yet." % body_name(body)
	if kind == OrderTable.HERO:
		if where(pid) < 0:
			return "Your hero is on a ship. You can do that again once it has landed."
		return "" if where(pid) == body else "Your hero has to be on %s for that." % body_name(body)
	if where(pid) != body and not planets_of(pid).has(body):
		return "You have no town on %s." % body_name(body)
	return ""
