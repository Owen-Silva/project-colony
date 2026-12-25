extends RefCounted
## SPACE wire: ships in the running game. The orders a player gives them (space_load, space_unload, space_launch,
## space_land, space_name) and what every ship does each tick. `u` is sim/space/universe.gd. Everything here is decided
## from what every machine has (planets, ships, who is where), in ship id order, whole numbers only, no dice.
##
## Extra keys of a ship's row (sim/space/ship.gd):
##   pad    the launch pad it stands on (the building's id); minus the ship's id when it stands in the open; 0 in flight
##   name   what its player called it
##   fuel   1 = it came down away from home and can fly back once, whatever the pad under it holds
##   stay   1 = on its way up to stay in orbit over `to`, it does not land there (see "Up into orbit" at the end)
##   apart  1 = its rocket is gone already (its parts were given back, or it was lost with its pad): never given twice
## While it stands, `at` is the tile it stands on and t0 the tick it was last loaded or unloaded.
## A rocket on a pad is the pad's own until somebody loads it: then there is a row too, and the rocket goes at launch.

const Defs = preload("res://sim/defs.gd")
const Player = preload("res://sim/player.gd")
const Ships = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const Routes = preload("res://sim/space/routes.gd")

const NOT := -0x7fffffff            # whole(): that was no whole number
const NAME_MAX := 24
const RETRY := 60                   # ticks between two looks for a place near town
const REMIND := 1800                # and between two reminders to pick a place (60 s)

const E_BAD := "That order makes no sense."
const E_NOBODY := "You have no town here."
const E_PAD_GONE := "That launch pad is gone."
const E_NOT_HERE := "That ship is not here."
const E_NOTHING := "There is nothing aboard."
const E_LOAD_FIRST := "Load the ship first."
const E_NO_FUEL := "That ship has no fuel left. Use a rocket on a launch pad."
const E_TOO_FAR := "This ship can't fly that far yet."
const E_OFF_MAP := "That place is not on the map."
const E_NAME := "Give the ship a name first."
const E_STORE := "Storage is full. The rest stays aboard. Build Storage, then unload."
const APART := "Your ship did not land on a launch pad, so it can't fly again. It was taken apart: %s."
const APART_IN := " All of it went to storage."
const APART_WAIT := " Storage has no room for %d of these. They wait in the ship: make room and unload it."
const ROCKET_LOST := "The %s is gone."       # with its pad, loaded: what became of those aboard
const LOST_OUT := " Everyone aboard got out."
const LOST_IN := " The goods aboard went to storage."
const LOST_WAIT := " Storage has no room for %d goods. They wait where it stood: make room, then unload them."
const PAD_LOST := "The launch pad is gone. Your ship still has fuel for the flight home."
const E_WORLD_CAP := "Too many planets are busy right now. Wait until everybody has left one of them."
const HERO_ONLY := "The others wait in your ship because the town is full."
const NO_TOWN := "Your town on %s is gone and nobody on your ship can build a new one. Send the ship back: open the map, then Space map."
const ALL_WAIT := "Your ship waits over %s because the town there is full. Open the map, then Space map."
const BACK_WAIT := 90                  # ticks (3 s) between his coming back and the line below
const E_LEFT := "You left before your ship could do that. Give the order again."
const E_FIGHTER := "A space fighter carries only its pilot."
const E_NO_CARGO := "A platform carries nothing."
const E_FIGHTER_TOWN := "A fighter can't start a town."
const E_PLATFORM := "A platform stays over one planet for good."
const E_FALLING := "Its soldiers are on their way down."
const E_RISING := "That ship is still on its way into orbit."
const E_NO_UP := "Only a ship on the ground or in orbit can do that."
const E_UP := "That ship is already in orbit there."
const E_OWN_CAP := "You can run one town away from home at a time. Fly home from %s first and let it rest."

# --- Reading an order --------------------------------------------------------------------------------------------------

## A whole number out of an order, NOT when it is anything else (text, a Vector2, a packed list, an object, 1.5).
static func whole(v) -> int:
	if typeof(v) == TYPE_FLOAT and v == int(v):   # off the wire: JSON hands whole numbers over like this
		return int(v)
	return v if typeof(v) == TYPE_INT else NOT

static func _wholes(v, most: int):
	if not v is Array or v.size() > most:
		return null
	var out: Array = []
	for e in v:
		var n := whole(e)
		if n < 0:
			return null
		out.append(n)
	return out

## space_load's want as Manifest.lift takes it, null when it has any other shape.
static func clean(w):
	if not w is Dictionary:
		return null
	var out := {}
	for k in w:
		if not (k is String or k is StringName):
			return null
		match String(k):
			"hero":
				if not w[k] is bool:
					return null
				out["hero"] = w[k]
			"people", "squads":
				var ids = _wholes(w[k], 64)
				if ids == null:
					return null
				out[String(k)] = ids
			"goods":
				if not w[k] is Array or w[k].size() > 2 * Defs.RES_COUNT:
					return null
				var rows: Array = []
				for g in w[k]:
					var row = _wholes(g, 2)
					if row == null or row.size() != 2:
						return null
					rows.append(row)
				out["goods"] = rows
			_:
				return null
	return out

## One order every machine agreed on. Refused = nothing changes and its player is told why.
static func order(u, cmd: Dictionary) -> void:
	var pid := 0
	if cmd.get("by") != null:
		pid = whole(cmd.by)
	if pid < 0 or pid >= u.home.players.size():
		return
	if not u.online(pid):
		u.left[pid] = 0                 # it waited for a planet to wake, and he is gone: he hears it when he is back
		return
	var ty := String(cmd.type)
	var body: int = u.body_of(cmd) if ty in ["space_load", "space_unload", "space_launch"] else -1
	var why := E_BAD
	if (body >= 0 and Routes.on(standing(u, pid, body, whole(cmd.get("pad"))))) \
			or (ty == "space_launch" and Routes.on(waiting(u, pid, whole(cmd.get("pad"))))):
		refuse(u, pid, body, Routes.E_BUSY)
		return
	match ty:
		"space_route":
			why = Routes.order(u, pid, cmd)
		"space_load":
			why = _load(u, pid, body, whole(cmd.get("pad")), clean(cmd.get("want")))
		"space_unload":
			why = _unload(u, pid, body, whole(cmd.get("pad")), cmd.get("want"))
		"space_launch":
			why = _launch(u, pid, body, whole(cmd.get("pad")), whole(cmd.get("to")), whole(cmd.get("x", -1)), whole(cmd.get("y", -1)))
		"space_land":
			why = _land(u, pid, whole(cmd.get("ship")), whole(cmd.get("x")), whole(cmd.get("y")))
		"space_name":
			why = _name(u, pid, whole(cmd.get("ship")), cmd.get("name"))
	if why != "":
		refuse(u, pid, body, why)

## Universe.left: players whose orders came to nothing while they were out of the game. Back in it each hears it once,
## BACK_WAIT ticks later: the world he gets as he joins holds no lines, so one said at once would be gone.
static func remind(u) -> void:
	var pids: Array = u.left.keys()
	pids.sort()
	for pid: int in pids:
		if not u.online(pid):
			u.left[pid] = 0
		elif int(u.left[pid]) == 0:
			u.left[pid] = u.tick + BACK_WAIT
		elif u.tick >= int(u.left[pid]):
			u.left.erase(pid)
			tell(u, pid, -1, E_LEFT)

## A line for one player: on planet `body` when it is awake, else where his hero is, else at home.
static func tell(u, pid: int, body: int, text: String) -> void:
	_teller(u, pid, body).event(text, pid)

## The same for the answer to an order that is refused (Sim.answer).
static func refuse(u, pid: int, body: int, text: String) -> void:
	_teller(u, pid, body).answer(text, pid)

static func _teller(u, pid: int, body: int):
	var s = u.bodies.get(body)
	return s if s != null else u.bodies.get(u.where(pid), u.home)

# --- A ship on the ground ----------------------------------------------------------------------------------------------

## The loaded ship on `pad` of planet `body` (pad < 0: ship -pad, in the open), {} = none.
static func standing(u, pid: int, body: int, pad: int) -> Dictionary:
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and int(r.ph) == Ships.Ph.LOADING and int(r.from) == body and int(r.get("pad", 0)) == pad and pad != 0:
			return r
	return {}

## His ship -pad when it is over a planet: it could not land yet, or it stays in orbit. {} = none.
static func waiting(u, pid: int, pad: int) -> Dictionary:
	var r: Dictionary = u.fleet.ship(-pad) if pad < 0 and pad != NOT else {}
	return r if not r.is_empty() and int(r.pid) == pid and u.fleet.phase(r, u.tick) in [Ships.Ph.WAITING, Ships.Ph.ORBIT] else {}

## Is there a ship of his on `pad` that can be loaded and can fly? "" or why not. Read only.
static func pad_error(u, pid: int, body: int, pad: int) -> String:
	var s = u.bodies.get(body)
	if s == null or pad == 0 or pad == NOT:
		return E_BAD
	if pad < 0:
		var r := standing(u, pid, body, pad)
		if r.is_empty():
			return E_NOT_HERE
		return "" if int(r.get("fuel", 0)) > 0 else E_NO_FUEL
	var p = s.player(pid)
	if p == null or p.colony == null:
		return E_NOBODY
	var b = p.colony.building(pad)
	if b == null:
		return E_PAD_GONE
	if b.has("rk") and int(standing(u, pid, body, pad).get("fuel", 0)) > 0:
		return ""
	return Pad.ready(s, b)

static func _load(u, pid: int, body: int, pad: int, want) -> String:
	if want == null:
		return Manifest.E_BAD
	var why := pad_error(u, pid, body, pad)
	if why != "":
		return why
	var s = u.bodies[body]
	var r := standing(u, pid, body, pad)
	why = _kind_error(_kind_on(u, pid, body, pad, r), want)
	if why != "":
		return why
	if r.is_empty():
		var l := {}
		why = Manifest.lift(s, pid, want, l)
		if why != "":
			return why
		r = _on_pad(u, pid, body, pad)
		r.load = l
	else:
		why = Manifest.load_ship(u.fleet, int(r.id), s, want, pid, body)
		if why != "":
			return why
	_touched(u, r)
	if (r.load as Dictionary).has("hero") and u.where(pid) == body:
		u.away[pid] = [-int(r.id), 1]      # he was online to give the order
	return ""

static func _touched(u, r: Dictionary) -> void:
	r.t0 = u.tick
	r.t1 = u.tick

## `want` null = everyone and everything, else only its goods.
static func _unload(u, pid: int, body: int, pad: int, want = null) -> String:
	var r := standing(u, pid, body, pad)
	if r.is_empty() or (r.load as Dictionary).is_empty() or not u.bodies.has(body):
		return E_NOTHING
	return _put_back(u, r) if want == null else _goods_back(u, r, clean(want))

## Some of the goods go back to storage; what has no room there stays aboard.
static func _goods_back(u, r: Dictionary, want) -> String:
	if want == null or want.keys() != ["goods"]:
		return E_BAD
	var sim = u.bodies[int(r.from)]
	var p = sim.player(int(r.pid))
	if p == null or p.colony == null:
		return E_NOBODY
	var asked := {}
	for g in want.goods:
		asked[int(g[0])] = int(asked.get(int(g[0]), 0)) + int(g[1])
	var part: Array = []
	var stay: Array = []
	for g in r.load.get("goods", []):
		var n := mini(int(g[1]), int(asked.get(int(g[0]), 0)))
		if n > 0:
			part.append([int(g[0]), n])
		if n < int(g[1]):
			stay.append([int(g[0]), int(g[1]) - n])
	if part.is_empty():
		return E_NOTHING
	var back := {"goods": part}
	Manifest.unload(sim, int(r.pid), back)
	r.load.erase("goods")
	if not stay.is_empty():
		r.load["goods"] = stay
	for g in back.get("goods", []):
		Manifest._add_goods(r.load, int(g[0]), int(g[1]))
	_touched(u, r)
	_used_up(u, r)
	return E_STORE if back.has("goods") else ""

## Everyone and everything steps off where the ship stands. "" or what is left aboard and why.
static func _put_back(u, r: Dictionary) -> String:
	var body := int(r.from)
	var hero: bool = (r.load as Dictionary).has("hero")
	var why := Manifest.put(u.bodies[body], int(r.pid), r.load, u.fleet.spot(r), {}, Manifest.SURE | Manifest.ROOM | Manifest.QUIET)
	if hero and not (r.load as Dictionary).has("hero"):
		_stands(u, int(r.pid), body)
	_touched(u, r)
	if why == "" and not (r.load as Dictionary).is_empty():
		why = E_STORE
	_used_up(u, r)
	return why

## An empty ship that can't fly again by itself is no ship any more. On a pad the rocket stays, as the pad's own. In the
## open it is taken apart: what it was built of (not the fuel, that is burnt) goes to storage, and what has no room stays
## aboard until there is some.
static func _used_up(u, r: Dictionary) -> void:
	if not (r.load as Dictionary).is_empty() or int(r.get("fuel", 0)) != 0 or Routes.keeps(u, r):
		return
	if int(r.get("pad", 0)) < 0 and int(r.get("apart", 0)) == 0:
		r["apart"] = 1
		var parts := Pad.parts(int(r.kind))
		r.load = {"goods": parts}
		var names: Array = parts.map(func(g): return Defs.counted(int(g[1]), int(g[0])))
		Manifest.unload(u.bodies[int(r.from)], int(r.pid), r.load)
		var left := Manifest.goods_in(r.load)
		tell(u, int(r.pid), int(r.from), APART % ", ".join(names) + (APART_WAIT % left if left > 0 else APART_IN))
		if left > 0:
			return
	u.fleet.drop(int(r.id))

## His hero is on planet `body` again; an offline player's waits there unseen.
static func _stands(u, pid: int, body: int) -> void:
	var on: bool = u.online(pid)
	if body == u.HOME:
		u.away.erase(pid)
	else:
		u.away[pid] = [body, 1 if on else 0]
	if not on:
		u.bodies[body].set_present(pid, false)

# --- Lift off ----------------------------------------------------------------------------------------------------------

## May the ship on `pad` leave for planet `to` now? "" or why not. Read only. A ship that waits over a planet (pad = minus
## its id, any `body`) may be sent on: it never landed, so it always has the fuel for another trip.
static func launch_error(u, pid: int, body: int, pad: int, to: int) -> String:
	var r := waiting(u, pid, pad)
	var up := not r.is_empty()
	if up:
		body = int(r.to)
		if int(r.kind) == Ships.Kind.PLATFORM:
			return E_PLATFORM
		if _falling(u, r):
			return E_FALLING
	else:
		var why := pad_error(u, pid, body, pad)
		if why != "":
			return why
		r = standing(u, pid, body, pad)
		if _kind_on(u, pid, body, pad, r) == Ships.Kind.PLATFORM:
			return E_PLATFORM
		if r.is_empty() or ((r.load as Dictionary).is_empty() and not Routes.on(r)):
			return E_LOAD_FIRST
	if to == body:
		return Ships.E_SAME
	if to != (u.target() if body == u.HOME else u.HOME) or to < 0:
		return E_TOO_FAR
	var l: Dictionary = r.load
	var people: Array = l.get("people", [])
	if l.has("people") or l.has("squads") or l.has("goods"):
		var pop: int = u.population(pid, to)
		if pop < 0:
			if Manifest.no_founder(l):
				return for_kind(int(r.kind), Manifest.E_FOUND)
		elif (not people.is_empty() or l.has("squads")) and pop + _on_the_way(u, pid, to) > Defs.POP_MAX:
			if not (up and l.has("hero")):   # a full town never keeps a hero in the air: he gets out alone there
				return Manifest.E_POP
	return cap_error(u, pid, to)

## His people already flying to planet `to`: a town's cap counts them before the next ship leaves.
static func _on_the_way(u, pid: int, to: int) -> int:
	var n := 0
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and int(r.ph) == Ships.Ph.WAY and int(r.to) == to and not r.has("stay"):
			n += (r.load.get("people", []) as Array).size() + Manifest.soldiers_in(r.load)
	return n

## Has this player a town on planet `id`, asleep or awake, or his hero?
static func has_part(u, pid: int, id: int) -> bool:
	return u.population(pid, id) >= 0 or u.where(pid) == id

## Would a ship to planet `to` keep too many planets awake? "" or why. The numbers are in universe.gd. A planet that is
## awake only for a war makes room (rest.gd puts it to sleep), except when `give` is false: another war asks.
static func cap_error(u, pid: int, to: int, give := true) -> String:
	if to == u.HOME:
		return ""
	var why := _caps(u, pid, to, false)
	return why if why == "" or not give else _caps(u, pid, to, true)

static func _caps(u, pid: int, to: int, give: bool) -> String:
	var all := {}                       # planets away from home that are awake or will be
	var own := {}                       # and those of them this player keeps awake
	var up: Array = u.ids + u.naps.keys().filter(func(id): return int(u.naps[id].wake) >= 0)
	for id: int in up:
		if id != u.HOME and not (give and id != to and u.yields(id)):
			all[id] = true
			if has_part(u, pid, id):
				own[id] = true
	for r: Dictionary in u.fleet.rows:
		if int(r.ph) == Ships.Ph.WAY and int(r.to) != u.HOME:
			all[int(r.to)] = true
			if int(r.pid) == pid:
				own[int(r.to)] = true
	if not own.has(to) and own.size() >= u.AWAY_PER_PLAYER:
		var names: Array = own.keys()
		names.sort()
		return E_OWN_CAP % u.body_name(int(names[0]))
	return "" if all.has(to) or all.size() < u.AWAY_PER_WORLD else E_WORLD_CAP

## May this load come down at (x, y) of an awake planet? "" or why not. Read only.
static func place_error(u, pid: int, to: int, load_: Dictionary, x: int, y: int) -> String:
	if x < 0 or x >= Defs.WORLD_W or y < 0 or y >= Defs.WORLD_H:
		return E_OFF_MAP
	var s = u.bodies.get(to)
	if s == null:
		return ""                       # asleep, or nobody there yet: it is looked at when the ship arrives
	return place_on(s, pid, load_, x, y)

static func place_on(s, pid: int, load_: Dictionary, x: int, y: int) -> String:
	var pad := Manifest.pad_under(s, pid, Vector2i(x, y))
	if load_.is_empty():                 # a ship on a route may fly empty, and one from orbit too
		load_ = Routes.BARE
	if pad > 0:
		return Pad.can_put(s, s.player(pid).colony.building(pad))
	return Manifest.put_error(s, pid, load_, Vector2i(x, y), Manifest.ROOM)

## The same reason in words that fit this ship: a fighter never takes the colonist who would start a town.
static func for_kind(kind: int, why: String) -> String:
	return E_FIGHTER_TOWN if kind == Ships.Kind.FIGHTER and why == Manifest.E_FOUND else why

static func _launch(u, pid: int, body: int, pad: int, to: int, x: int, y: int) -> String:
	if to == NOT or x == NOT or y == NOT:
		return E_BAD
	var why := launch_error(u, pid, body, pad, to)
	if why != "":
		return why
	var r := waiting(u, pid, pad)
	if r.is_empty():
		r = standing(u, pid, body, pad)
	else:
		body = int(r.to)
	if x != -1 or y != -1:
		why = for_kind(int(r.kind), place_error(u, pid, to, r.load, x, y))
		if why != "":
			return why
	var fire := _under_fire(u, r, body)
	_off_pad(u, r, body, pad)
	if int(r.ph) == Ships.Ph.ORBIT:
		u.orbit.leaves(u, r)
	var fled := int(r.get("fled", 0))
	u.fleet.launch(int(r.id), to, u.tick, Ships.trip_ticks(u.gal(), body, to))
	if fire:
		r["exit"] = u.tick + u.orbit.RUN_THROUGH   # after launch, which wipes it
	if fled / u.orbit.FLED > u.tick:
		r["fled"] = fled                 # flying off is no way out of an attack either
	r.at = [x, y] if x >= 0 else []
	r["pad"] = 0
	r.erase("fuel")
	if not Routes.on(r):                 # no news for every trip
		tell(u, pid, body, "Your ship is on its way to %s." % u.body_name(to))
	return ""

## Pick another place on the way or over the planet; (-1, -1) takes the choice back.
static func _land(u, pid: int, id: int, x: int, y: int) -> String:
	if id == NOT or x == NOT or y == NOT:
		return E_BAD
	var why := Manifest.ship_error(u.fleet, id, pid, -1)
	if why != "":
		return why
	var r: Dictionary = u.fleet.ship(id)
	if int(r.ph) == Ships.Ph.ORBIT and int(r.kind) != Ships.Kind.PLATFORM:
		if _falling(u, r):
			return E_FALLING
	elif int(r.kind) == Ships.Kind.PLATFORM and int(r.ph) != Ships.Ph.LOADING:
		return E_PLATFORM
	elif int(r.ph) != Ships.Ph.WAY:
		return Ships.E_NOT_LEFT
	elif r.has("stay"):
		return E_RISING
	if Routes.on(r):
		return Routes.E_BUSY
	if x != -1 or y != -1:
		why = for_kind(int(r.kind), place_error(u, pid, int(r.to), r.load, x, y))
		if why != "":
			return why
		if int(r.ph) == Ships.Ph.ORBIT:
			u.orbit.leaves(u, r)
	why = u.fleet.choose(id, Vector2i(x, y), u.tick)
	var left: int = u.orbit.held(u, r) if why == "" else 0
	if left > 0:
		tell(u, pid, -1, "Your ship comes down in %d seconds. Until then it can still be shot at." % ((left + 29) / 30))
	return why

static func _name(u, pid: int, id: int, text) -> String:
	if id == NOT or not text is String:
		return E_BAD
	var why := Manifest.ship_error(u.fleet, id, pid, -1)
	if why != "":
		return why
	var out := ""
	for ch: String in text.substr(0, 200):
		out += ch if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127 else " "
	out = out.strip_edges().substr(0, NAME_MAX).strip_edges()
	if out == "":
		return E_NAME
	u.fleet.ship(id)["name"] = out
	return ""

# --- Every tick --------------------------------------------------------------------------------------------------------

## After the planets have stepped. Ships that arrive land in id order.
static func fly(u) -> void:
	var tick: int = u.tick
	var seen := {}                       # who is kept from landing where, for this pass alone (orbit.gd blocked)
	for r: Dictionary in u.fleet.rows.duplicate():
		# A ship on a route is looked at every Routes.STEP ticks: until then nothing it does or its empty hold can change.
		# This test runs for every ship on every tick: typed variables, no calls (test_routes_cost).
		var id: int = r.id
		if (tick + id) % Routes.STEP != 0 and r.has("route"):
			var rt: Dictionary = r.route
			var on: int = rt.on
			if on != 0:
				var ph: int = r.ph
				if ph == Ships.Ph.LOADING:
					var hold: Dictionary = r.load
					if hold.is_empty():
						continue
				else:
					var at: Array = r.at
					if at.is_empty():
						continue
		if int(r.ph) == Ships.Ph.LOADING:
			if int(r.get("pad", 0)) > 0:
				_check_pad(u, r)
			if r.has("route"):
				Routes.step(u, r)
		elif int(r.ph) == Ships.Ph.WAY and u.tick >= int(r.t1) and not (r.has("route") and Routes.holds(u, r)):
			_arrive(u, r, seen)

## The rocket under a loaded crew was taken apart, burnt or lost with its pad: they get out. What storage has no room for
## stays by the crate until there is some.
## A ship that landed away from home has its own fuel: without its pad it stands in the open, with all aboard.
static func _check_pad(u, r: Dictionary) -> void:
	var s = u.bodies.get(int(r.from))
	if s == null:
		return
	var p = s.player(int(r.pid))
	var c = p.colony if p != null else null
	var b = c.building(int(r.pad)) if c != null else null
	if b != null and b.has("rk"):
		return
	if b == null and int(r.get("fuel", 0)) > 0:      # also when the whole town is gone
		r["pad"] = -int(r.id)
		tell(u, int(r.pid), int(r.from), PAD_LOST)
		return
	if c == null:
		lose(u, int(r.id))
		return
	r["pad"] = -int(r.id)
	r["apart"] = 1                       # nothing is left of it to take apart
	r.erase("fuel")                      # it was in that rocket
	if (r.load as Dictionary).is_empty():
		_used_up(u, r)
		return
	var who: bool = (r.load as Dictionary).has("hero") or Manifest.soldiers_in(r.load) > 0 or not (r.load.get("people", []) as Array).is_empty()
	_put_back(u, r)
	var left := Manifest.goods_in(r.load)
	tell(u, int(r.pid), int(r.from), ROCKET_LOST % Pad.NAMES[clampi(int(r.kind), 0, Pad.NAMES.size() - 1)].to_lower() + (LOST_OUT if who else "")
		+ (LOST_WAIT % left if left > 0 else "" if who else LOST_IN))

## Who lands, for a planet that has never seen him. A town he founds there has wage jobs if his town at home has them (if
## he has none left, as the first town there): the setting for new worlds is only right while a game is being made.
static func _who(u, q) -> Dictionary:
	var out := {"name": q.name, "civ": q.civ, "color": q.color}
	var c = q.colony if q.colony != null else u.home.rules_colony()
	if c != null and c.cit != null:
		out["jobs"] = bool(c.cit.jobs_on)
	return out

static func _arrive(u, r: Dictionary, seen := {}) -> void:
	if u.orbit.blocked(u, r, seen):
		return
	seen.clear()                         # what it does now may change who is kept from landing
	if r.has("down") and r.has("fled"):  # out of an attack that runs: landing is no way out of the fire
		if u.orbit.held(u, r) > 0:
			return
		u.orbit.let_down(u, r)
	var pid := int(r.pid)
	var to := int(r.to)
	if r.has("stay"):                    # up there it stays: no planet is opened or woken for it
		r.erase("stay")
		r.erase("exit")
		r.ph = Ships.Ph.ORBIT
		r.at = []
		if u.online(pid):
			tell(u, pid, -1, "Your ship is in orbit over %s." % u.body_name(to))
		return
	var late: int = u.tick - int(r.t1)
	if not Routes.on(r) and not r.has("down") and Manifest.no_founder(r.load) and u.population(pid, to) < 0:   # (out of orbit: back up, below)
		if late % REMIND == 0 and u.online(pid):   # no place there can take it: not "pick a place"
			tell(u, pid, -1, NO_TOWN % u.body_name(to))
		return
	var at: Vector2i = u.fleet.spot(r)
	var s = u.bodies.get(to)
	if s == null:
		if at.x < 0:
			_ask(u, r, late)
			return
		if u.asleep(to):
			return                       # rest.gd wakes it for a ship long before this: only one that can't be read is asleep
		s = u.open_body(to)
	var p = s.player(pid)
	var hero: bool = (r.load as Dictionary).has("hero")
	var full := Manifest.crowded(s, pid, r.load)
	if full and not hero:                # it lands by itself as soon as there is room
		if late % REMIND == 0:
			tell(u, pid, -1, ALL_WAIT % u.body_name(to))
		return
	var out: Dictionary = {"hero": r.load.hero} if full else r.load
	if at.x < 0:
		if late % RETRY != 0:
			return
		if p != null and p.colony != null:
			at = Manifest.pad_at(s, pid)
			if at.x < 0:
				at = Routes.ground(u, r, s, out if not out.is_empty() else Routes.BARE)
		if at.x < 0:
			_ask(u, r, late)
			return
	var pad := Manifest.pad_under(s, pid, at)
	if pad > 0 and Pad.can_put(s, p.colony.building(pad)) != "":
		pad = 0                          # somebody built a rocket there meanwhile: the ground decides
	var sure := Manifest.SURE if pad > 0 else 0
	var why := ""
	if full:
		why = Manifest.put(s, pid, out, at, {}, sure | Manifest.QUIET)
	elif out.is_empty():                 # empty: a ship on a route, or one that comes down out of orbit. It needs only its ground
		# No town (any more): put_error would ask for people to found one, but an empty cargo ship only needs its ground. A fighter
		# and a ship that comes down out of orbit stay up there and are told.
		if pad == 0 and (p == null or p.colony == null) and int(r.kind) == Ships.Kind.TRANSPORT and not r.has("down"):
			var rep: Dictionary = Manifest.Landing.report(s, at.x, at.y, p)
			why = "" if rep.ok else String(rep.why)
		else:
			r.at = [at.x, at.y]
			why = for_kind(int(r.kind), Manifest.put_error(s, pid, Routes.BARE, at, sure | Manifest.ROOM))
		if why == "":
			r.ph = Ships.Ph.LANDED
	else:
		var q = u.home.player(pid)
		r.at = [at.x, at.y]
		why = Manifest.land_ship(u.fleet, int(r.id), s, u.tick, _who(u, q), to,
			sure | (Manifest.QUIET if Routes.on(r) else 0))
	if why != "":
		r.at = []
		if r.has("down"):
			Ships.back_up(r)
		tell(u, pid, -1, why + (" Stop its route to pick a place." if Routes.on(r) else " Pick another place for your ship: open the map, then Space map."))
		return
	if full:                             # the hero is down; the ship stays up there, a place he picked stays picked
		r.load.erase("hero")
		_stands(u, pid, to)
		tell(u, pid, to, HERO_ONLY)
		return
	if hero:
		_stands(u, pid, to)
	u.fleet.turn_round(int(r.id), u.tick)
	r.erase("exit")                      # it is down: nobody shoots at it any more
	r.erase("down")
	r.erase("fled")
	r.at = [at.x, at.y]
	if pad > 0:
		var b = s.player(pid).colony.building(pad)
		Pad.put(s, b, int(r.kind))
		r.erase("hp")                    # a pad mends it and fills its guns; in the open the damage stays
		r.erase("sh")
		if to != u.HOME:
			b.rk["own"] = 1
		if Routes.on(r):
			b.rk["q"] = 1               # pad.gd: no news when it is full again
		r["pad"] = pad
	else:
		r["pad"] = -int(r.id)
	if to != u.HOME:
		r["fuel"] = 1
	_used_up(u, r)

static func _ask(u, r: Dictionary, late: int) -> void:
	if late % REMIND == 0 and u.online(int(r.pid)):
		tell(u, int(r.pid), -1, "Your ship is over %s. Pick a place to land: open the map, then Space map." % u.body_name(int(r.to)))

# --- Lost --------------------------------------------------------------------------------------------------------------

## Ship id never arrives: the load is gone, its hero is back at his nearest town, or where his game began when he has no
## town at all. "" or why not. Nothing in the first release loses a ship in flight.
static func lose(u, id: int) -> String:
	var r: Dictionary = u.fleet.ship(id)
	if r.is_empty():
		return Ships.E_NO_SHIP
	var pid := int(r.pid)
	var hero: bool = (r.load as Dictionary).has("hero")
	var going: bool = int(r.ph) == Ships.Ph.WAY and int(r.t1) > int(u.tick)   # else it is over `to`: in orbit, coming down, waiting for a place
	var to := Manifest.nearest_home(u.gal(), u.bodies, pid, int(r.from if going else r.to))
	if to < 0:
		for body: int in u.planets_of(pid):
			if to < 0 and u.open_body(body) != null:   # his only town is on a planet asleep
				to = body
	if to < 0:
		to = u.HOME
	var why := Manifest.lose(u.bodies[to], pid, r.load)
	if why != "":
		return why
	if hero:
		_stands(u, pid, to)
	u.fleet.drop(id)
	return ""

# --- Up into orbit (orbit_go) --------------------------------------------------------------------------------------------

## What stands on this pad (Ships.Kind): `r` is its row, {} while nobody loaded it. The caller asked pad_error first.
static func _kind_on(u, pid: int, body: int, pad: int, r: Dictionary) -> int:
	return int(r.kind) if not r.is_empty() else Pad.kind_of(u.bodies[body].player(pid).colony.building(pad))

static func _kind_error(kind: int, want: Dictionary) -> String:
	if kind == Ships.Kind.PLATFORM:
		return E_NO_CARGO
	if kind == Ships.Kind.FIGHTER:
		for k in ["people", "squads", "goods"]:
			if not (want.get(k, []) as Array).is_empty():
				return E_FIGHTER
	return ""

## An empty row for the ship on `pad` that nobody loaded yet.
static func _on_pad(u, pid: int, body: int, pad: int) -> Dictionary:
	var b: Dictionary = u.bodies[body].player(pid).colony.building(pad)
	var r: Dictionary = u.fleet.ship(u.fleet.add(pid, Pad.kind_of(b), body, u.tick))
	r["pad"] = pad
	var at := Manifest.middle(b)
	r.at = [at.x, at.y]
	return r

## Ship `r` leaves its pad, if it stands on one.
static func _off_pad(u, r: Dictionary, body: int, pad: int) -> void:
	if pad <= 0:
		return
	var c = u.bodies[body].player(int(r.pid)).colony
	if int(r.get("fuel", 0)) > 0:
		Pad.leave(c, c.building(pad))    # on its own fuel, however far the pad is with filling it up
	else:
		Pad.take(u.bodies[body], c.building(pad))

## Are soldiers of ship `r` between it and the ground? They are in its load until they land.
static func _falling(u, r: Dictionary) -> bool:
	for f: Dictionary in u.orbit.falls:
		if int(f.ship) == int(r.id):
			return true
	return false

## Does ship `r` start from a blocked planet? Then it is shot at for a while (`exit`), like one that runs through. One that
## only waits over the planet and turns back is let go.
static func _under_fire(u, r: Dictionary, body: int) -> bool:
	return int(r.ph) != Ships.Ph.WAY and u.orbit.blocked(u,
		{"id": int(r.id), "pid": int(r.pid), "kind": int(r.kind), "to": body, "ph": Ships.Ph.WAY, "t1": u.tick})

## The ship an orbit_go order means: {"why": "" or why it can't, "r": its row ({} = on the pad, not loaded yet), "body",
## "pad" (0 = in orbit), "kind"}. Read only.
static func _going(u, pid: int, cmd: Dictionary) -> Dictionary:
	var body: int
	var pad: int
	var r := {}
	if cmd.has("ship"):
		var id := whole(cmd.ship)
		if id == NOT:
			return {"why": E_BAD}
		var why := Manifest.ship_error(u.fleet, id, pid, -1)
		if why != "":
			return {"why": why}
		r = u.fleet.ship(id)
		if int(r.ph) == Ships.Ph.ORBIT:
			return {"why": "", "r": r, "body": int(r.to), "pad": 0, "kind": int(r.kind)}
		if int(r.ph) != Ships.Ph.LOADING:
			return {"why": E_NO_UP}
		body = int(r.from)
		pad = int(r.get("pad", 0))
	else:
		body = u.body_of(cmd)
		pad = whole(cmd.get("pad"))
	if not u.bodies.has(body):
		return {"why": E_NOT_HERE}
	var no := pad_error(u, pid, body, pad)
	if no != "":
		return {"why": no}
	r = standing(u, pid, body, pad)
	return {"why": "", "r": r, "body": body, "pad": pad, "kind": _kind_on(u, pid, body, pad, r)}

## May this ship go up into orbit over planet `to` now (from the ground, or from over another planet)? "" or why not. Read
## only. The landing rules of launch_error don't count here: nobody gets out.
static func up_error(u, pid: int, cmd: Dictionary) -> String:
	var to := whole(cmd.get("to"))
	if to < 0:
		return E_BAD
	var g := _going(u, pid, cmd)
	if g.why != "":
		return g.why
	if Routes.on(g.r):
		return Routes.E_BUSY             # up there no route goes on
	var platform: bool = g.kind == Ships.Kind.PLATFORM
	if int(g.pad) == 0:
		if _falling(u, g.r):
			return E_FALLING
		if to == int(g.body):
			return E_UP
	if to != int(g.body):
		if platform:
			return E_PLATFORM
		if to != (u.target() if int(g.body) == u.HOME else u.HOME):
			return E_TOO_FAR
		var why := cap_error(u, pid, to)
		if why != "":
			return why
	return u.orbit.room_error(u, pid, to, int(g.kind))

## orbit_go: up it goes. "" or why not, and then nothing changed.
static func up(u, pid: int, cmd: Dictionary) -> String:
	var why := up_error(u, pid, cmd)
	if why != "":
		return why
	var to := whole(cmd.to)
	var g := _going(u, pid, cmd)
	var body := int(g.body)
	var pad := int(g.pad)
	var r: Dictionary = g.r if not g.r.is_empty() else _on_pad(u, pid, body, pad)
	var fire := _under_fire(u, r, body)
	_off_pad(u, r, body, pad)
	if to != body:
		u.fleet.launch(int(r.id), to, u.tick, Ships.trip_ticks(u.gal(), body, to))
	else:                                # Ships.launch knows no flight to where it stands
		r.t0 = u.tick
		r.t1 = u.tick + u.orbit.UP
		r.ph = Ships.Ph.WAY
	r.at = []                            # where it stood: up there no place is picked
	r["pad"] = 0
	r.erase("fuel")
	r["stay"] = 1                        # after launch, which wipes what a ship in orbit carries along
	if fire:
		r["exit"] = u.tick + u.orbit.RUN_THROUGH
	tell(u, pid, body, "Your ship is on its way into orbit over %s." % u.body_name(to))
	return ""
