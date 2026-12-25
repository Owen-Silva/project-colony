extends RefCounted
## SPACE wire: which planets are awake. Home always is. Another planet falls asleep (sim/space/books.gd keeps its text and
## counts its days) when nobody needs it, and wakes before a ship lands, when its owner sends an order, or when a player
## whose hero is there comes back. `u` is sim/space/universe.gd. Everything is decided at the end of a tick from what every
## machine has, in planet id order; only the reading ahead on a worker differs between machines, and no step looks at it.
##
## A war keeps a planet awake too, declared or on, while a player with a town in it is in the game. But only inside the caps
## (universe.gd): when he uses another planet, or too many are awake, the one at war gives way. A sleeping planet's own tick
## stands still, so the war waits there as it was and nothing of it is lost; it goes on when there is room, or he is back.
##
##   u.naps   id -> {text, hash, books, sum, since, wake, held, war, home, new}: a planet asleep. since, wake: the game's ticks (wake
##            -1 = nobody called), held: orders waiting for it, sum: Books.books_hash of the books, made again when they
##            move, war: the players whose towns were in a war there when it fell asleep, in the game or not,
##            (and those with only soldiers from orbit there: drops.gd wake_for),
##            home: the players banned since then, whose held towns go home when it wakes (saved only if there are any),
##            new: the players whose town there was still new and safe. Also, only if there are any: pact: the pairs [a, b, ...]
##            who had a pact while it slept and would fight without (_kept_apart, pact_made)
##   u.awake_rows  id -> {stay, diary, last, sum}: beside a planet awake. stay: awake at least until this tick, diary: its
##            sunrises for the next books, last: its books from the sleep before

const Books = preload("res://sim/space/books.gd")
const Flights = preload("res://sim/space/flights.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const Routes = preload("res://sim/space/routes.gd")
const Relations = preload("res://sim/army/relations.gd")
const Ships = preload("res://sim/space/ship.gd")
const OrderTable = preload("res://sim/space/order_table.gd")
const CourierRoute = preload("res://sim/courier_route.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")

const SOON := 1800         # a planet is awake this long before a ship lands and after one landed or loaded (60 s)
const LOOK := 60           # ticks between two looks at who may sleep
const CALL := 30           # an order to a sleeping planet wakes it after this long (1 s: time to read it on a worker)...
const STAY := 5400         # ...and it stays awake this long after that (3 min)
const HELD_MAX := 64       # orders that wait for one planet
const ORDERS_MAX := 16 * HELD_MAX   # ship orders in a save that run on the next tick: more than planets waking together hand over
const NEAR := 2 * Defs.COLONY_RADIUS   # an enemy this near a town keeps the planet awake
const MARCH := 3 * Defs.DAY_TICKS      # soldiers under way keep it awake at most this long after `stay`
const MARCHING := [CivWar.St.MARCH, CivWar.St.HERE, CivWar.St.LEAVE, CivWar.St.HOME]   # a civ's soldiers are on the map

const E_NO_TOWN := "You have no town on %s."
const E_HERO := "Your hero has to be on %s for that."
const E_ROAD := "That road crosses water or a building."
const E_WAIT := "Too many orders at once. Wait until your town is awake."

static var ahead := true         # off (tests, tools) = a new planet is made in the turn a ship lands on it

## After the planets have stepped, before the ships move.
static func tick(u) -> void:
	for id: int in u.ids:
		if id != u.HOME:
			_note(u, id)
	var look: bool = u.tick % LOOK == 0
	var off: Array = range(u.home.players.size()).filter(func(pid): return u.home.away(pid)) if look and not u.naps.is_empty() else []
	for id: int in nap_ids(u):
		var n: Dictionary = u.naps[id]
		if look:
			_pacts_over(u, n)
			var had := int(n.books.ticks)
			Books.catch_up(n.books, u.tick - int(n.since), off)
			if int(n.books.ticks) != had:
				n.sum = Books.books_hash(n.books)
			if int(n.wake) < 0 and not n.has("bad") and n.war.any(func(pid): return u.online(pid) and Flights.cap_error(u, pid, id, false) == ""):
				n.wake = u.tick + CALL
		if (int(n.wake) >= 0 and u.tick >= int(n.wake)) or called(u, id):
			wake(u, id)
		elif not u._readers.has(id) and (int(n.wake) >= 0 or _coming(u, id)):
			var rd := Books.Reader.new()
			rd.start(n.text)
			u._readers[id] = rd
	if ahead:                        # asked every tick, of saved rows: a friend who joined or a save from mid-flight starts too
		for r: Dictionary in u.fleet.rows:
			if int(r.ph) == Ships.Ph.WAY and not u.bodies.has(int(r.to)):
				u.ground_ahead(int(r.to), u.fleet.spot(r))
	if look:
		for id: int in u.ids.duplicate():
			if id != u.HOME and why_awake(u, id) == "":
				put_to_sleep(u, id)
		var down: Array = u.ids.duplicate()
		down.reverse()
		for id: int in down:
			if yields(u, id) and _too_many(u, wanted_by(u, id)):
				put_to_sleep(u, id)

static func nap_ids(u) -> Array:
	var out: Array = u.naps.keys()
	out.sort()
	return out

static func _row(u, id: int) -> Dictionary:
	if not u.awake_rows.has(id):
		u.awake_rows[id] = {"stay": 0, "diary": Books.Diary.new(), "last": {}, "sum": 0}
	return u.awake_rows[id]

## The diary of a planet with ships: one compare a tick, a copy at each sunrise.
static func _note(u, id: int) -> void:
	if u.fleet.next_id <= 1:
		return
	var w := _row(u, id)
	_ended(w, u.bodies[id])
	var d: int = w.diary._day
	w.diary.note(u.bodies[id])
	if w.diary._day != d:
		w.sum = w.diary.canonical()

## A town that is gone takes its rows and its old books with it, or his next town there would work by them in its sleep.
## Every tick, after the planets have stepped and before a ship can land and found the next one.
static func _ended(w: Dictionary, s) -> void:
	for p in s.players:
		if p.colony != null:
			continue
		if w.diary.drop(int(p.pid)):
			w.sum = w.diary.canonical()
		if not Books._town_of(w.last, int(p.pid)).is_empty():
			w.last = w.last.merged({"towns": w.last.towns.filter(func(t): return int(t.pid) != int(p.pid))}, true)

## What was carried in and out of the towns belongs to the diaries. At the end of every tick and of every turn's orders
## (universe.gd), never in a hash or a save: those only read, or a computer that saves would play another game.
static func gather(u) -> void:
	for id: int in u.awake_rows:
		if u.bodies.has(id) and u.awake_rows[id].diary.gather(u.bodies[id]):
			u.awake_rows[id].sum = u.awake_rows[id].diary.canonical()

# --- Who needs a planet ------------------------------------------------------------------------------------------------

## Does this ship want planet `id` awake? One that waits for an offline player to pick a place does not, nor one in orbit or on its way there,
## nor one that other ships keep from landing.
static func needs(u, r: Dictionary, id: int, seen = null) -> bool:
	var pid := int(r.pid)
	if int(r.ph) == Ships.Ph.LOADING:
		return int(r.from) == id and (u.tick - int(r.t0) < SOON or (u.where(pid) == -int(r.id) and u.online(pid)))
	if int(r.ph) != Ships.Ph.WAY or int(r.to) != id or r.has("stay") or Orbit.blocked(u, r, seen):
		return false
	var left: int = int(r.t1) - u.tick
	if left > (Routes.LEAD if Routes.on(r) else SOON):
		return false
	if left <= -SOON and Routes.on(r) and u.population(pid, id) < 0:
		return false                     # no town there to land by, and nobody picks a place for a ship on its route
	return u.online(pid) or (left > -SOON and (not (r.at as Array).is_empty() or u.population(pid, id) >= 0))

static func called(u, id: int) -> bool:
	var seen := {}
	for r: Dictionary in u.fleet.rows:
		if needs(u, r, id, seen):
			return true
	return false

static func _coming(u, id: int) -> bool:
	for r: Dictionary in u.fleet.rows:
		if int(r.ph) == Ships.Ph.WAY and int(r.to) == id:
			return true
	return false

## Why planet `id` may not sleep now, "" = it may.
static func why_awake(u, id: int) -> String:
	var why := _must(u, id)
	return why if why != "" or wanted_by(u, id).is_empty() else "a war"

## Awake only for a war or a march: it gives way when a cap is full.
static func yields(u, id: int) -> bool:
	return id != u.HOME and u.bodies.has(id) and _must(u, id) == "" and not wanted_by(u, id).is_empty()

## The reasons no cap can overrule.
static func _must(u, id: int) -> String:
	if u.fleet.next_id <= 1:
		return "no ship has ever flown"
	if u.awake_rows.has(id) and u.tick < int(u.awake_rows[id].stay):
		return "somebody just used it"
	var s = u.bodies[id]
	if s.pending_count() > 0:
		return "orders are waiting"
	for p in s.players:
		if p.present:
			return "a hero is there"
	if _hero_there(u, id):
		return "a hero is there"
	if called(u, id):
		return "a ship"
	if Orbit.needs(u, id):
		return "a fight above it"
	if Drops.keep_awake(u, id):
		return "soldiers from orbit"
	var why := _fight(s)
	return why if why != "" else Books.refusal(s)

static func _hero_there(u, id: int) -> bool:
	for pid in u.home.players.size():
		if u.where(pid) == id and u.online(pid):
			return true
	return false

## The players in the game who want planet `id` awake: their towns there are in a war, or their soldiers are on the way
## somewhere or carry goods home. Read only: a look must not write.
static func wanted_by(u, id: int) -> Array:
	var s = u.bodies[id]
	var out := at_war(s)
	if s.army != null and u.tick < int(u.awake_rows.get(id, {}).get("stay", 0)) + MARCH:
		var un = s.army
		for i in un.n:
			var sq: int = un.squad[i]
			if un.state[i] != AD.St.MOVE or sq < 0 or un.squads.op[sq] == AD.Op.IDLE or un.squads.op[sq] == AD.Op.HOLD:
				continue
			var pid := AD.faction_pid(un.faction[i])
			if pid >= 0 and not out.has(pid) and _town(s, pid) != null:
				out.append(pid)
		for b in s.town_fight.bags:   # (what they took from a town: his when they are home)
			if not out.has(int(b.pid)) and _town(s, int(b.pid)) != null:
				out.append(int(b.pid))
		out.sort()
	return out.filter(func(pid): return u.online(pid))

static func _town(s, pid: int):
	var p = s.player(pid)
	return p.colony if p != null else null

## The players whose towns on this planet are in a war, in the game or not: warned by a civ, war declared (diplo.gd `decl`:
## the tick it starts), at war with one, or with each other.
static func at_war(s) -> Array:
	var seen := {}
	if s.diplo != null and s.civs != null and s.difficulty > Defs.Difficulty.PEACEFUL:
		var keys := {}
		for key in s.diplo.rows:
			if int(s.diplo.rows[key][Diplo.WAR]) == 1 or int(s.diplo.rows[key][Diplo.WARN]) > 0:
				keys[key] = true
		var decl = s.diplo.get("decl")
		if decl is Dictionary:
			for key in decl:
				keys[key] = true
		for key: int in keys:
			if s.civs.life.alive(key / 8) and _town(s, key % 8) != null:
				seen[key % 8] = true
	if s.relations != null:
		for a in s.players.size():
			for b in a:
				if _town(s, a) != null and _town(s, b) != null and s.relations.at_odds(a, b, s.tick):   # (a shield ends while it sleeps)
					seen[a] = true
					seen[b] = true
	var out: Array = seen.keys()
	out.sort()
	return out

## Is a cap full with this planet awake? One player who has no other planet awake is enough to keep it.
static func _too_many(u, pids: Array) -> bool:
	if u.ids.size() - 1 > u.AWAY_PER_WORLD:
		return true
	return pids.all(func(pid): return u.ids.filter(func(i): return i != u.HOME and Flights.has_part(u, pid, i)).size() > u.AWAY_PER_PLAYER)

## A town order for an awake planet: it stays awake as long after it as a sleeping one would.
static func used(u, id: int, cmd: Dictionary) -> void:
	if id == u.HOME or u.fleet.next_id <= 1 or OrderTable.of(String(cmd.get("type", ""))) != OrderTable.TOWN:
		return
	var pid := Flights.whole(cmd.by) if cmd.get("by") != null else 0
	if pid >= 0 and pid < u.home.players.size() and u.online(pid) and _town(u.bodies[id], pid) != null:
		var w := _row(u, id)
		w.stay = maxi(int(w.stay), u.tick + STAY)

## A raid on its way, a civ's soldiers on the map, a civ's town under attack, soldiers in a fight, or an enemy near a town.
## (Broken houses and a fallen town keep nothing awake: they wait as they are.)
static func _fight(s) -> String:
	if s.raids != null and (s.raids.raid_count() > 0 or not s.raids.parties.is_empty()):
		return "a raid"
	if s.civ_war != null and s.civ_war.rows.values().any(func(r): return int(r.get("state", -1)) in MARCHING):
		return "a war"
	if not s.town_fight.rows.is_empty():
		return "a fight in a town"
	var towns: Array = []
	for p in s.players:
		if p.colony != null:
			towns.append(p.colony)
	if s.army == null:
		return ""
	var un = s.army
	for i in un.n:
		var st: int = un.state[i]
		if st == AD.St.FREE:
			continue
		if st == AD.St.FIGHT or st == AD.St.ROUT:
			return "a fight"
		if AD.faction_pid(un.faction[i]) < 0:
			for c in towns:
				if absi(un.y[i] / Defs.SUB - c.home.y) <= NEAR and _across(un.x[i] / Defs.SUB, c.home.x) <= NEAR:
					return "an enemy near a town"
	return ""

static func _across(a: int, b: int) -> int:
	var d := posmod(a - b, Defs.WORLD_W)
	return mini(d, Defs.WORLD_W - d)

## The pairs [a, b, ...] who would fight here but for their pact: a planet that falls asleep in peace keeps them, for home
## goes on with the pact and may see it end.
static func _kept_apart(s) -> Array:
	var out: Array = []
	if s.relations == null or not s.relations.has_pacts():
		return out
	for a in s.players.size():
		for b in range(a + 1, s.players.size()):
			if s.relations.pact_of(a, b) != 0 and s.relations.feud(a, b, s.tick):
				out.append_array([a, b])
	return out

## The pact of such a pair is over: their war here goes on, and wakes the planet like any other. The pair stays written
## down: whoever had a pact while the planet slept has no attack left from before it (_calm).
static func _pacts_over(u, n: Dictionary) -> void:
	if not n.has("pact"):
		return
	for i in range(0, n.pact.size(), 2):
		var pair: Array = [n.pact[i], n.pact[i + 1]]
		if u.home.relations.pact_of(pair[0], pair[1]) != 0:
			continue
		if _nap_town(n, pair[0]) and _nap_town(n, pair[1]):   # (soldiers from orbit: only their player wakes it, and is in the list)
			for pid: int in pair:
				if not n.war.has(pid):
					n.war.append(pid)
			n.war.sort()

## A pact between a and b while this planet sleeps: the pair is written down, and their war wakes nobody any more. `old` =
## a save from before pairs were written down: they may have fallen asleep in peace, so the list of wars says nothing.
## One of the two may have only soldiers from orbit here (in the list of wars, and no town): they stop too, but the list
## keeps him, for the planet still wakes for his men.
static func pact_made(u, n: Dictionary, a: int, b: int, old := false) -> void:
	if n.has("bad"):
		return
	var ta := _nap_town(n, a)
	var tb := _nap_town(n, b)
	if not ((ta and tb and (old or (n.war.has(a) and n.war.has(b)))) or (ta and not tb and n.war.has(b)) or (tb and not ta and n.war.has(a))):
		return
	var pairs: Array = []
	var l: Array = n.get("pact", [])
	for i in range(0, l.size(), 2):
		pairs.append([l[i], l[i + 1]])
	var pair: Array = [mini(a, b), maxi(a, b)]
	if not pairs.has(pair):
		pairs.append(pair)
		pairs.sort()
	n["pact"] = []
	for p: Array in pairs:
		n.pact.append_array(p)
	for pid: int in pair:
		if n.war.has(pid) and _nap_town(n, pid) and not n.war.any(func(q): return q != pid and _nap_town(n, q) and u.home.relations.pact_of(pid, q) == 0) \
				and not _civ_war(n, pid):
			n.war.erase(pid)

static func _nap_town(n: Dictionary, pid: int) -> bool:
	return n.books.towns.any(func(t): return int(t.pid) == pid)

## Did this planet fall asleep with a civ at war with him, or about to be? (at_war, from its text.)
static func _civ_war(n: Dictionary, pid: int) -> bool:
	if not String(n.text).contains("\"diplo\""):
		return false
	var d = Books.read(n.text).get("sim")
	if not d is Dictionary or not d.get("diplo") is Dictionary:
		return false
	return d.diplo.get("decl", []).any(func(r): return int(r[0]) % 8 == pid) or d.diplo.get("rows", []).any(func(r):
		return int(r[0]) % 8 == pid and (int(r[1 + Diplo.WAR]) == 1 or int(r[1 + Diplo.WARN]) > 0))

## The pacts in the text of a planet that fell asleep with a table of its own: {rows, tick}, {} = none.
static func old_pacts(n: Dictionary) -> Dictionary:
	if n.has("bad") or not String(n.text).contains("pacts"):
		return {}
	var d = Books.read(n.text).get("sim")
	if not d is Dictionary or not d.get("relations") is Dictionary:
		return {}
	var rows = d.relations.get("pacts", [])
	return {"rows": rows, "tick": int(d.get("tick", 0))} if rows is Array and not rows.is_empty() else {}

# --- Asleep and awake --------------------------------------------------------------------------------------------------

static func put_to_sleep(u, id: int) -> void:
	var s = u.bodies[id]
	var w: Dictionary = _row(u, id)
	s.net_out = null
	var got: Dictionary = Books.sleep(s, w.diary, w.last)
	u.naps[id] = {"text": got.text, "hash": int(got.hash), "books": got.books, "sum": Books.books_hash(got.books),
		"since": u.tick, "wake": -1, "held": [], "war": Drops.wake_for(s, at_war(s)), "home": [], "new": _new_towns(u, s)}
	var kept := _kept_apart(s)
	if not kept.is_empty():
		u.naps[id]["pact"] = kept
	u.awake_rows.erase(id)
	u.take_body(id)

## The players whose town here is still new and safe (relations.gd). That time goes by the planet's own clock, so it stands
## still while the planet sleeps: who is in this list when it falls asleep stays safe until it is awake again.
static func _new_towns(u, s) -> Array:
	if s.relations == null:
		return []
	return range(u.home.players.size()).filter(func(pid: int) -> bool: return _town(s, pid) != null and s.relations.protected(pid, s.tick))

## Who shot over the planet while it slept is not in that list any more (orbit.gd _gives_up): awake, his town is new no longer.
static func _old_towns(u, s, fresh: Array) -> void:
	for pid: int in _new_towns(u, s):
		if not pid in fresh:
			s.relations.pvp_seen = true
			s.relations.cols[pid * Relations.K_N + Relations.K_PROT_UNTIL] = s.tick

## Planet `id` is back, `now - since` ticks older, with home's rules and players. "" or why it can't be read (its save was
## checked when it was loaded, so that never happens to a sound game).
static func wake(u, id: int) -> String:
	var n: Dictionary = u.naps[id]
	if n.has("bad"):
		return String(n.bad)
	var rd = u._readers.get(id)
	u._readers.erase(id)
	var got: Dictionary = Books.land(rd.take() if rd != null else Books.read(n.text), n.books, u.tick - int(n.since), int(u.home.day))
	if got.sim == null:
		n["bad"] = String(got.why)
		push_error("space: planet %d can't wake: %s" % [id, got.why])
		for pid in u.home.players.size():
			if u.population(pid, id) >= 0 or u.where(pid) == id:
				Flights.tell(u, pid, -1, "%s can't be opened: %s" % [u.body_name(id), got.why])
		return n.bad
	u.naps.erase(id)
	u.add_body(id, got.sim)
	u.join_in(id, int(n.since))
	_old_towns(u, got.sim, n["new"])
	_calm(got.sim, n.get("pact", []))
	Orbit.grounds(u, id)
	for pid: int in n.home:
		got.sim.held_towns.on_restart(got.sim, pid)
		if got.sim.relations != null:
			got.sim.relations.banned(got.sim, pid)
		if got.sim.deals != null:
			got.sim.deals.banned(got.sim, pid)
	var w := _row(u, id)
	w.last = n.books
	w.stay = u.tick + (STAY if not (n.held as Array).is_empty() else 0 if for_war(u, id, n) else SOON)   # a war gives way at once
	_news(u, id, got.news)
	for cmd: Dictionary in n.held:
		if _road_ok(u, got.sim, cmd):
			u.enqueue_net(cmd)
	return ""

## A pact made while the planet slept, over again or not (`had`: the pairs written down): the squads here that were at each
## other stop before the first tick.
static func _calm(s, had: Array = []) -> void:
	if s.relations == null or s.army == null:
		return
	for i in range(0, had.size(), 2):
		s.relations._stand_down(s, int(had[i]), int(had[i + 1]))
		s.relations._stand_down(s, int(had[i + 1]), int(had[i]))
	if not s.relations.has_pacts():
		return
	for a in s.players.size():
		for b in s.players.size():
			if s.relations.pact_of(a, b) != 0:
				s.relations._stand_down(s, a, b)

## The host banned `pid`: his held towns on the planets that sleep go home when those wake, and the offers to and from him
## there end. Nobody wakes for it.
static func towns_home(u, pid: int) -> void:
	if pid <= 0 or pid >= u.home.players.size():
		return
	for id: int in nap_ids(u):
		var l: Array = u.naps[id].home
		if not l.has(pid):
			l.append(pid)
			l.sort()

## Is nothing but a war waking this planet?
static func for_war(u, id: int, n: Dictionary) -> bool:
	return not (n.war as Array).is_empty() and (n.held as Array).is_empty() and not called(u, id) and not _hero_there(u, id)

## A letter or a deal sent while the planet slept: the host had no map to check its road on, so every machine does now.
static func _road_ok(u, s, cmd: Dictionary) -> bool:
	if not String(cmd.get("type", "")) in ["letter", "deal", "diplo"] or not cmd.get("route") is String or cmd.route == "":
		return true
	var pid := Flights.whole(cmd.by) if cmd.get("by") != null else 0
	var p = s.player(pid)
	if p == null or p.colony == null or CourierRoute.land_ok(s.world, p.colony.home, cmd.route) == "":
		return true
	Flights.refuse(u, pid, -1, E_ROAD)
	return false

## What each player's town there did meanwhile. The newest wake of a planet replaces the one before.
static func _news(u, id: int, news: Dictionary) -> void:
	for t: Dictionary in news.towns:
		var goods: Array = []
		var names: Array = t.goods.keys()
		names.sort()
		for r: int in names:
			if int(t.goods[r]) != 0:
				goods.append([r, int(t.goods[r])])
		if not u.told.has(int(t.pid)):
			u.told[int(t.pid)] = {}
		u.told[int(t.pid)][id] = {"tick": u.tick, "ticks": int(news.ticks), "goods": goods, "came": int(t.came),
			"born": int(t.born), "hungry": int(t.hungry_days)}

## The awake planets other than `but` where this player's town is in a raid, a march or a fight (game/sleep.gd wakes him). A
## war with nobody on the way does not.
static func trouble(u, pid: int, but: int) -> Array:
	var out: Array = []
	for id: int in u.ids:
		var p = u.bodies[id].player(pid)
		if id != but and p != null and p.colony != null and _fight(u.bodies[id]) != "":
			out.append(id)
	return out

## An order for a sleeping planet: it waits, and the planet wakes for it.
static func hold(u, id: int, cmd: Dictionary) -> void:
	var pid := 0
	if cmd.get("by") != null:
		pid = Flights.whole(cmd.by)
	if pid < 0 or pid >= u.home.players.size() or not u.online(pid):
		return
	var n: Dictionary = u.naps[id]
	var ty := String(cmd.get("type", ""))
	var why := ""
	if ty in u.SHIP_ORDERS:
		if u.population(pid, id) < 0 and not u.fleet.rows.any(func(r): return int(r.pid) == pid and int(r.ph) == Ships.Ph.LOADING and int(r.from) == id):
			why = E_NO_TOWN % u.body_name(id)
	elif OrderTable.of(ty) != OrderTable.TOWN:
		why = E_HERO % u.body_name(id)
	elif u.population(pid, id) < 0:
		why = E_NO_TOWN % u.body_name(id)
	if why == "" and n.has("bad"):
		why = String(n.bad)
	if why == "" and (n.held as Array).size() >= HELD_MAX:
		why = E_WAIT
	if why == "":
		why = Flights.cap_error(u, pid, id)
	if why != "":
		Flights.refuse(u, pid, -1, why)
		return
	n.held.append(cmd.duplicate())
	if int(n.wake) < 0:
		n.wake = u.tick + CALL

# --- Looks ------------------------------------------------------------------------------------------------------------

static func population(u, pid: int, id: int) -> int:
	var t: Dictionary = Books._town_of(u.naps[id].books, pid)
	return -1 if t.is_empty() else int(t.pop) / Books.K

## A sleeping planet as it was when it fell asleep, for this machine's landing map. null = it can't be read.
static func copy(u, id: int):
	var s = Books.land(Books.read(u.naps[id].text), u.naps[id].books.duplicate(true), 0).sim
	if s != null and s.relations != null:
		s.relations.follow(u.home)
	return s

# --- Saved and hashed --------------------------------------------------------------------------------------------------

static func canonical(u) -> Array:
	var out: Array = []
	for id: int in nap_ids(u):
		var n: Dictionary = u.naps[id]
		out.append([id, n.hash, n.sum, n.since, n.wake, texts(n.held), n.war] + ([n.home] if not n.home.is_empty() else []) \
				+ ([["new", n["new"]]] if not n["new"].is_empty() else []) \
			+ (["pact", n.pact] if n.has("pact") else []))
	var ids: Array = u.awake_rows.keys()
	ids.sort()
	for id: int in ids:
		var last: Dictionary = u.awake_rows[id].last       # its next sleep may work by them
		out.append([id, u.awake_rows[id].stay, u.awake_rows[id].sum] + ([] if last.is_empty() else [Books.books_hash(last)]))
	out.append_array(news_rows(u))
	return out

static func to_save(u, sp: Dictionary) -> void:
	if not u.naps.is_empty():
		sp["naps"] = nap_ids(u).map(func(id): return [id, {"text": u.naps[id].text, "hash": u.naps[id].hash,
			"books": u.naps[id].books.duplicate(true), "since": u.naps[id].since, "wake": u.naps[id].wake,
			"held": u.naps[id].held.duplicate(true), "war": u.naps[id].war.duplicate()}])
		for e: Array in sp["naps"]:
			if not u.naps[e[0]].home.is_empty():
				e[1]["home"] = u.naps[e[0]].home.duplicate()
			e[1]["new"] = u.naps[e[0]]["new"].duplicate()     # also when nobody is: without it from_save can't know
			if u.naps[e[0]].has("pact"):
				e[1]["pact"] = u.naps[e[0]].pact.duplicate()
			if u.naps[e[0]].has("led"):
				e[1]["led"] = 1
	if not u.awake_rows.is_empty():
		var ids: Array = u.awake_rows.keys()
		ids.sort()
		sp["beside"] = ids.map(func(id): return [id, {"stay": u.awake_rows[id].stay, "diary": u.awake_rows[id].diary.to_save(),
			"last": u.awake_rows[id].last.duplicate(true)}])
	if not u.told.is_empty():
		sp["news"] = news_rows(u)

static func news_rows(u) -> Array:
	var out: Array = []
	var pids: Array = u.told.keys()
	pids.sort()
	for pid: int in pids:
		var at: Array = u.told[pid].keys()
		at.sort()
		for id: int in at:
			var w: Dictionary = u.told[pid][id]
			out.append([pid, id, w.tick, w.ticks, w.goods.duplicate(true), w.came, w.born, w.hungry])
	return out

static func from_save(u, sp: Dictionary) -> void:
	for e: Array in sp.get("naps", []):
		var books: Dictionary = Books.from_save(e[1].books)
		u.naps[int(e[0])] = {"text": String(e[1].text), "hash": int(e[1].hash), "books": books, "sum": Books.books_hash(books),
			"since": int(e[1].since), "wake": int(e[1].wake), "held": _ints(e[1].held),
			"war": _ints(e[1].get("war", [])), "home": _ints(e[1].get("home", [])),
			"new": _ints(e[1].get("new", books.towns.map(func(t): return int(t.pid))))}    # an older save does not say: they all may be
		if e[1].has("pact"):
			u.naps[int(e[0])]["pact"] = _ints(e[1].pact)
		if e[1].has("led"):
			u.naps[int(e[0])]["led"] = true
	for e: Array in sp.get("beside", []):
		var w := _row(u, int(e[0]))
		w.stay = int(e[1].stay)
		w.diary.from_save(e[1].diary)
		w.last = Books.from_save(e[1].last) if not (e[1].last as Dictionary).is_empty() else {}
		w.sum = w.diary.canonical() if w.diary._day >= 0 else 0
	for e: Array in sp.get("news", []):
		if not u.told.has(int(e[0])):
			u.told[int(e[0])] = {}
		u.told[int(e[0])][int(e[1])] = {"tick": int(e[2]), "ticks": int(e[3]), "goods": e[4].map(func(g): return [int(g[0]), int(g[1])]),
			"came": int(e[5]), "born": int(e[6]), "hungry": int(e[7])}

## Waiting orders for the hash: the same text whatever order their keys came in, and before and after a save.
static func texts(orders: Array) -> Array:
	return orders.map(func(c): return JSON.stringify(_ints(c), "", true))

## Is this a list of at most `most` orders, each with its type in words?
static func _orders_ok(l, most: int) -> bool:
	return typeof(l) == TYPE_ARRAY and l.size() <= most \
			and l.all(func(c): return typeof(c) == TYPE_DICTIONARY and typeof(c.get("type")) == TYPE_STRING)

## An order's numbers are whole: a save hands them over as 3.0.
static func _ints(v):
	if v is Array:
		return v.map(_ints)
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _ints(v[k])
		return out
	return v if v is bool or v is String or Flights.whole(v) == Flights.NOT else Flights.whole(v)

## The shape of all that in a save, "" = fine. A sleeping planet is read here once, so a bad one is refused with the save
## and never on the turn its ship lands.
static func problem(sp: Dictionary, most: int) -> String:
	const BAD := "bad sleeping planets in the save"
	for key in ["naps", "beside", "news"]:
		if typeof(sp.get(key, [])) != TYPE_ARRAY:
			return BAD
	if not _orders_ok(sp.get("orders", []), ORDERS_MAX):
		return "bad ship orders in the save"
	var gone = sp.get("left", [])
	if typeof(gone) != TYPE_ARRAY or not gone.all(func(e): return _wholes(e) and e.size() == 2 and e[1] >= 0) \
			or not _pids_ok(gone.map(func(e): return e[0])):
		return "bad ship orders in the save"
	var last := 0
	var awake: Array = sp["bodies"].map(func(e): return int(e[0]))
	for e in sp.get("naps", []):
		if not _pair(e, last, most) or awake.has(int(e[0])):
			return BAD
		last = int(e[0])
		var n: Dictionary = e[1]
		if typeof(n.get("text")) != TYPE_STRING or not ["hash", "since", "wake"].all(func(k): return _whole(n.get(k))) \
				or not _orders_ok(n.get("held"), HELD_MAX) or not _books(n.get("books"), false) or not _pids_ok(n.get("war", [])) \
				or not _pids_ok(n.get("home", [])) or not _pids_ok(n.get("new", [])) or not _pairs_ok(n.get("pact", [])):
			return BAD
		var why := String(Books.read(n.text).why)
		if why != "":
			return why
	last = 0
	for e in sp.get("beside", []):
		if not _pair(e, last, most) or not awake.has(int(e[0])):
			return BAD
		last = int(e[0])
		var dy = e[1].get("diary")
		if not _whole(e[1].get("stay")) or not _books(e[1].get("last"), true) or typeof(dy) != TYPE_DICTIONARY \
				or not _whole(dy.get("day", -1)) or typeof(dy.get("rows", {})) != TYPE_DICTIONARY \
				or not dy.get("rows", {}).values().all(func(l): return typeof(l) == TYPE_ARRAY and l.all(_wholes)) \
				or typeof(dy.get("out", {})) != TYPE_DICTIONARY \
				or not dy.get("out", {}).values().all(func(l): return _wholes(l) and l.size() == Defs.RES_COUNT + 1):
			return BAD
	for e in sp.get("news", []):
		if typeof(e) != TYPE_ARRAY or e.size() != 8 or typeof(e[4]) != TYPE_ARRAY \
				or not [0, 1, 2, 3, 5, 6, 7].all(func(i): return _whole(e[i])) or not e[4].all(func(g): return _wholes(g) and g.size() == 2):
			return BAD
	return ""

## Player numbers, each once, rising.
static func _pairs_ok(l) -> bool:
	if not _wholes(l) or l.size() % 2 != 0:
		return false
	for i in range(0, l.size(), 2):
		if l[i] < 0 or l[i] >= l[i + 1] or l[i + 1] >= Flights.Player.MAX:
			return false
	return true

static func _pids_ok(l) -> bool:
	if not _wholes(l):
		return false
	var last := -1
	for v in l:
		if v <= last or v >= Flights.Player.MAX:
			return false
		last = int(v)
	return true

static func _pair(e, last: int, most: int) -> bool:
	return typeof(e) == TYPE_ARRAY and e.size() == 2 and _whole(e[0]) and e[0] > last and e[0] < most and typeof(e[1]) == TYPE_DICTIONARY

static func _whole(v) -> bool:
	return Flights.whole(v) != Flights.NOT

static func _wholes(v) -> bool:
	return typeof(v) == TYPE_ARRAY and v.all(_whole)

static func _books(b, empty_ok: bool) -> bool:
	if typeof(b) != TYPE_DICTIONARY:
		return false
	if b.is_empty():
		return empty_ok
	if not _whole(b.get("ticks")) or not _whole(b.get("v")) or typeof(b.get("towns")) != TYPE_ARRAY:
		return false
	for t in b.towns:
		if typeof(t) != TYPE_DICTIONARY or not ["pid", "still", "cap", "room", "beds", "pop", "pop0", "eat", "grow", "hungry", "cribs",
				"born", "kids"].all(func(k): return _whole(t.get(k))):
			return false
		for k in ["stock", "make", "use"]:
			if not _wholes(t.get(k)) or t[k].size() != Defs.RES_COUNT:
				return false
		if not _wholes(t.get("dep", [])) or t.get("dep", []).size() % 4 != 0:
			return false
	return true
