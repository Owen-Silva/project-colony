extends RefCounted
## SPACE routes: a ship that keeps flying the same cargo trip between home and his other town. The settings live on the
## ship's own row (sim/space/ship.gd), so they are saved, joined and hashed with it, and a world without routes has none.
## A route only decides WHEN: loading, lift off and landing are the ones a player's own orders use (flights.gd).
##
## r.route, whole numbers only:
##   a, b       the pad at home, the pad over there (0 = any free place: a free pad, else the ground by the town)
##   out, back  what it carries there and what it brings home: up to KINDS rows [good, amount, keep at least]
##   days       0 = it leaves when everything on its list is there; N = every N days with whatever is there
##   on         1 it flies, 0 the settings are kept and the ship is flown by hand
##   left       the tick it last left home, -1 = not yet
##   w          since when it is stuck, 0 = it is not; told: when its player last read about it
##   nx         a planet asleep is not woken for this ship again before this tick
##
## Goods are loaded and the ship leaves in the same tick, so goods in a ship that stands always want to get off.
## A PLANET ASLEEP: the ship wakes it (rest.gd) for the moment it lands, and the real town unloads. The books can't take
## the goods: they know no pads, no ground and no store limits, so that would be a second way to land.

const Defs = preload("res://sim/defs.gd")
const Ships = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Pad = preload("res://sim/space/pad.gd")
const Books = preload("res://sim/space/books.gd")

const KINDS := 6
const DAYS_MAX := 30
const KEEP_MAX := 99999
const STEP := 60                    # ticks between two looks of one ship (2 s), spread by ship id
const LEAD := 120                   # a planet asleep is awake this long before the ship is there
const CALL := 30                    # and this long after a ship that stands there calls it (rest.gd's own number)
const WAITS := [60, 300, 1800]      # ticks until a ship over a town without free ground looks again: after 1, 2, more times
const BARE := {"goods": []}         # where an empty ship may land: where one with goods may

enum { GO, CALM, STUCK }            # what state() says next to its line

const E_BAD := "That order makes no sense."
const E_NONE := "That ship has no route."
const E_PEOPLE := "Nobody may be aboard a ship that flies a route."
const E_BUSY := "This ship flies a route. Stop the route first."
const E_HOME_PAD := "Pick one of your launch pads at home."
const E_AWAY_PAD := "Pick one of your launch pads there."
const E_OTHER_PAD := "The ship stands on another pad."
const E_PAD_TAKEN := "%s flies its route from this pad. Pick another one."
const E_AWAY_TAKEN := "%s lands on that pad over there. Pick another one."
const E_NO_ROCKET := "There is no rocket on this pad."
const E_NO_TOWN := "You need a town on another planet first."
const E_ORBIT := "That ship is in orbit. Land it first."
const NEWS := "%s has been waiting for a day: %s."
const OVER := "%s is gone, so its route is over."

## flights.gd uses this file, so this file looks it up when it needs it.
static func _flights():
	return load("res://sim/space/flights.gd")

static func on(r: Dictionary) -> bool:
	return r.has("route") and int(r.route.on) != 0

static func ship_name(r: Dictionary) -> String:
	return String(r.get("name", "Ship %d" % int(r.id)))

# --- The order (command space_route) ------------------------------------------------------------------------------------

## A route as a player sends it, in whole numbers; null when it has any other shape.
static func clean(v):
	if not v is Dictionary or v.size() != 6 or not v.has_all(["a", "b", "out", "back", "days", "on"]):
		return null
	var F = _flights()
	var out := {}
	for k in ["a", "b", "days", "on"]:
		out[k] = F.whole(v[k])
		if int(out[k]) < 0:
			return null
	if int(out.days) > DAYS_MAX or int(out.on) > 1 or int(out.a) == 0:
		return null
	for k in ["out", "back"]:
		out[k] = _rows(F, v[k])
		if out[k] == null:
			return null
	return null if out.out.is_empty() and out.back.is_empty() else out

static func _rows(F, v):
	if not v is Array or v.size() > KINDS:
		return null
	var out: Array = []
	var seen := {}
	var sum := 0
	for e in v:
		if not e is Array or e.size() != 3:
			return null
		var g: int = F.whole(e[0])
		var n: int = F.whole(e[1])
		var keep: int = F.whole(e[2])
		if g < 0 or g >= Defs.RES_COUNT or seen.has(g) or n < 1 or n > Manifest.MAX_GOODS or keep < 0 or keep > KEEP_MAX:
			return null
		seen[g] = true
		sum += n
		out.append([g, n, keep])
	return out if sum <= Manifest.MAX_GOODS else null

## Is this what a save may hold for a ship's route?
static func sound(v) -> bool:
	if not v is Dictionary:
		return false
	var d: Dictionary = v.duplicate()
	var F = _flights()
	for k in ["left", "w", "told", "nx"]:
		if F.whole(d.get(k)) < -1:
			return false
		d.erase(k)
	return clean(d) != null

## The host banned `pid`: nobody could stop his routes any more, and each of them would wake a planet on every machine for
## good. His ships stay his: one on its way lands like any other, with all that is aboard.
static func stop_all(u, pid: int) -> void:
	if pid <= 0:
		return
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and on(r):
			_stop(u, r)

static func _stop(u, r: Dictionary) -> void:
	r.route.on = 0
	r.route.w = 0
	_loud(u, r)

## Its route is off: the pad it stands on says again when the rocket is ready (pad.gd). A pad on a planet asleep can't be
## reached, it stays quiet for this one rocket.
static func _loud(u, r: Dictionary) -> void:
	var s = u.bodies.get(int(r.from)) if int(r.ph) == Ships.Ph.LOADING else null
	var b = _pad(s, int(r.pid), int(r.get("pad", 0))) if s != null else null
	if b != null and b.has("rk"):
		b.rk.erase("q")

## Set, change, stop or clear ({}) the route of a ship: `ship` = its id, or 0 and `pad` = the pad a rocket stands on.
static func order(u, pid: int, cmd: Dictionary) -> String:
	var F = _flights()
	var want = cmd.get("route")
	var id: int = F.whole(cmd.get("ship", 0))
	var pad: int = F.whole(cmd.get("pad", 0))
	if not want is Dictionary or id < 0 or (id == 0 and pad <= 0):
		return E_BAD
	var body := -1
	var r: Dictionary = {}
	if id > 0:
		var no: String = Manifest.ship_error(u.fleet, id, pid, -1)
		if no != "":
			return no
		r = u.fleet.ship(id)
	else:
		body = u.body_of(cmd)
		r = F.standing(u, pid, body, pad)
	if want.is_empty():
		if not r.has("route"):
			return E_NONE
		_loud(u, r)
		r.erase("route")
		if int(r.ph) == Ships.Ph.LOADING:
			F._used_up(u, r)
		return ""
	var rt = clean(want)
	if rt == null:
		return E_BAD
	if r.is_empty():
		if body != u.HOME or _pad(u.home, pid, pad) == null:
			return F.E_NOT_HERE
		if not _pad(u.home, pid, pad).has("rk"):
			return E_NO_ROCKET
	elif _people(r.load):
		return E_PEOPLE
	match int(r.kind) if not r.is_empty() else Pad.kind_of(_pad(u.home, pid, pad)):
		Ships.Kind.PLATFORM:
			return F.E_PLATFORM
		Ships.Kind.FIGHTER:
			return F.E_FIGHTER
	if int(rt.on) != 0:
		if not r.is_empty() and (int(r.ph) == Ships.Ph.ORBIT or r.has("stay")):
			return F.E_RISING if r.has("stay") else E_ORBIT
		var no := _pads_error(u, pid, r, pad, rt)
		if no != "":
			return no
	if r.is_empty():
		r = u.fleet.ship(u.fleet.add(pid, 0, body, u.tick))
		r["pad"] = pad
		var at := Manifest.middle(_pad(u.home, pid, pad))
		r.at = [at.x, at.y]
	rt["left"] = int(r.route.left) if r.has("route") else -1
	rt["w"] = 0
	rt["told"] = 0
	rt["nx"] = 0
	r["route"] = rt
	r.erase("gnd")
	if int(rt.on) != 0 and int(r.ph) == Ships.Ph.WAY:
		r.at = []                        # a place picked by hand while the route was off: from now on the route decides
		r.erase("down")                  # and no way back up into orbit, where no route goes on
	if int(rt.on) == 0:
		_loud(u, r)
	return ""

static func _pads_error(u, pid: int, r: Dictionary, pad: int, rt: Dictionary) -> String:
	if _pad(u.home, pid, int(rt.a)) == null:
		return E_HOME_PAD
	if not r.is_empty():
		pad = int(r.get("pad", 0)) if int(r.ph) == Ships.Ph.LOADING and int(r.from) == u.HOME else 0
	if pad > 0 and pad != int(rt.a):
		return E_OTHER_PAD
	var there: int = u.target()
	if there < 0 or u.population(pid, there) < 0:
		return E_NO_TOWN
	if int(rt.b) > 0 and u.bodies.has(there) and _pad(u.bodies[there], pid, int(rt.b)) == null:
		return E_AWAY_PAD
	# The pad there the ship stands on now, whatever pad its own route names.
	var stands: int = int(r.get("pad", 0)) if not r.is_empty() and int(r.ph) == Ships.Ph.LOADING and int(r.from) == there else 0
	for o: Dictionary in u.fleet.rows:       # two ships on one pad wait for each other, in the worst case for good
		if int(o.pid) != pid or not on(o) or (not r.is_empty() and int(o.id) == int(r.id)):
			continue
		if int(o.route.a) == int(rt.a):
			return E_PAD_TAKEN % ship_name(o)
		if int(rt.b) > 0 and int(o.route.b) == int(rt.b):
			return E_AWAY_TAKEN % ship_name(o)
		if int(rt.b) > 0 and int(o.ph) == Ships.Ph.LOADING and int(o.from) == there and int(o.get("pad", 0)) == int(rt.b):
			return E_AWAY_TAKEN % ship_name(o)   # it chose any free place and waits there for its goods
		if stands > 0 and int(o.route.b) == stands:
			return E_AWAY_TAKEN % ship_name(o)   # the other way round: this one would wait on the pad that one has chosen
	return ""

## His finished launch pad `id` on this planet, or null.
static func _pad(s, pid: int, id: int):
	var p = s.player(pid)
	var b = p.colony.building(id) if p != null and p.colony != null else null
	return b if b != null and b.kind == Pad.KIND and b.done else null

static func _people(l: Dictionary) -> bool:
	return l.has("hero") or l.has("people") or l.has("squads")

## A rocket on a pad has a row only while it is loaded, or while it has a route. flights.gd asks before it drops an
## empty ship that can't fly by itself: off a pad it is taken apart (flights.gd), so its route is over.
static func keeps(u, r: Dictionary) -> bool:
	if not r.has("route"):
		return false
	if int(r.get("pad", 0)) > 0:
		return true
	r.erase("route")
	_flights().tell(u, int(r.pid), int(r.from), OVER % ship_name(r))
	return false

# --- What the ship does now --------------------------------------------------------------------------------------------

## [line for the player, GO / CALM / STUCK, goods to load]. Read only: the screen shows what the ship itself goes by.
## A fourth entry: stuck on a planet asleep, where only the real stores can end that, so it calls it (once a day).
static func state(u, r: Dictionary) -> Array:
	if not r.has("route"):
		return ["", CALM, []]
	if not on(r):
		return ["Stopped", CALM, []]
	return _up(u, r) if int(r.ph) == Ships.Ph.WAY else _down(u, r)

## A planet asleep whose file could not be read: it never wakes (universe.gd).
static func _lost(u, id: int) -> bool:
	return not u.bodies.has(id) and u.naps.has(id) and u.naps[id].has("bad")

static func _stuck(why: String) -> Array:
	return ["Waiting: " + why, STUCK, []]

static func _up(u, r: Dictionary) -> Array:
	var to := int(r.to)
	if u.tick < int(r.t1):
		return ["Flying to %s" % u.body_name(to), CALM, []]
	if not (r.at as Array).is_empty():
		return ["Landing", CALM, []]
	var pid := int(r.pid)
	if u.population(pid, to) < 0:
		return _stuck("no town there")
	if _lost(u, to):
		return _stuck("nothing can land there")
	if u.orbit.blocked(u, r):
		return _stuck("a blockade keeps it from landing")
	var pad := int(r.route.a if to == u.HOME else r.route.b)
	if u.bodies.has(to) and pad > 0:
		var b = _pad(u.bodies[to], pid, pad)
		if b == null:
			return _stuck("the pad is gone")
		if b.has("rk"):
			return _stuck(_who_stands(u, pid, to, pad))
	elif u.bodies.has(to) and u.tick - int(r.t1) > 2 * STEP:
		return _stuck("no free place to land. Stop the route to pick one")
	return ["Landing", CALM, []]

## Two ships can wait for each other: the one above names the one on its pad.
static func _who_stands(u, pid: int, body: int, pad: int) -> String:
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid and int(r.ph) == Ships.Ph.LOADING and int(r.from) == body and int(r.get("pad", 0)) == pad:
			return "%s stands on the pad" % ship_name(r)
	return "pad is taken"

static func _down(u, r: Dictionary) -> Array:
	var pid := int(r.pid)
	var here := int(r.from)
	var l: Dictionary = r.load
	if _people(l):
		return _stuck("people are aboard")
	if _lost(u, here):
		return _stuck("nothing can start there")
	var s = u.bodies.get(here)
	var rt: Dictionary = r.route
	if not l.is_empty() and u.population(pid, here) < 0:
		return _stuck("no town there")
	if not l.is_empty() and s == null:
		if _flights().cap_error(u, pid, here, false) != "":
			return _stuck("too many planets are busy")
		if u.tick < int(rt.nx) and int(u.naps[here].wake) < 0:      # it called (_call), and the real storage was full
			return _stuck("storage is full, it looks again in a day")
		# It calls the planet now, or has called it. How long it is stuck counts on: only the real storage can end that.
		return ["Unloading", CALM, []] if int(rt.w) == 0 else _stuck("it looks for room in the storage")
	if not l.is_empty():
		return _stuck("storage is full") if u.tick - int(r.t0) > 2 * STEP else ["Unloading", CALM, []]
	if s != null and int(r.get("fuel", 0)) == 0:
		var t := _tank(s, pid, int(r.get("pad", 0)))
		if not t.is_empty():
			return t
	var home: bool = here == u.HOME
	if home and int(rt.days) > 0 and int(rt.left) >= 0:
		var left: int = int(rt.left) + int(rt.days) * Defs.DAY_TICKS - u.tick
		if left > 0:
			var n := (left + Defs.DAY_TICKS - 1) / Defs.DAY_TICKS
			return ["Leaves in %d days" % n if n > 1 else "Leaves in 1 day", CALM, []]
	var there: int = u.target() if home else u.HOME
	if there < 0 or u.population(pid, there) < 0:
		return _stuck("no town there")
	if _lost(u, there):
		return _stuck("nothing can land there")
	var g := _goods(u, s, pid, here, rt.out if home else rt.back, int(rt.days) > 0, home and rt.back.is_empty())
	if g[0] != "":                       # books make nothing new: only a look at the real town can end this
		if u.population(pid, here) < 0:
			return _stuck("no town there")
		return _stuck(g[0]) + ([true] if s == null else [])
	if _flights().cap_error(u, pid, there if home else here, false) != "":
		return _stuck("too many planets are busy")
	if s == null:
		if int(rt.w) == 0:
			return ["Loading" if u.tick >= int(rt.nx) or int(u.naps[here].wake) >= 0 else "Looks again in a day", GO, []]
		# Enough by the books, but it is stuck: only the real stores can end that, so it calls its planet and counts on.
		if u.tick >= int(rt.nx) or int(u.naps[here].wake) >= 0:
			return _stuck("it looks at the goods there") + [true]
		return _stuck("%s, it looks again in a day" % ("not enough goods" if int(r.get("fuel", 0)) != 0 else "goods or fuel are missing")) + [true]
	return ["Loading", GO, g[1]]

## Why the rocket on this pad can't fly yet, [] = it can.
static func _tank(s, pid: int, pad: int) -> Array:
	var b = _pad(s, pid, pad)
	if b == null or not b.has("rk"):
		return _stuck("the pad is gone")
	var st := Pad.state(b)
	if st == Pad.READY:
		return []
	if int(b.workers) <= 0:
		return _stuck("nobody works on the pad")
	if int(b.get("pw", 0)) <= 0:
		return _stuck("the pad has no power")
	var miss: int = Pad.missing(s.player(pid).colony, b)
	if miss >= 0:
		return _stuck("no fuel" if st == Pad.FILLING else "not enough " + _good(miss))
	return ["Filling up with fuel: %d%%" % Pad.fuel_pct(b) if st == Pad.FILLING else "The rocket is being built", CALM, []]

static func _good(g: int) -> String:
	return String(Defs.RES_NAMES[g]).to_lower()

## ["" or what is missing, the goods to load]. `some` = whatever is there will do; `must` = but not nothing at all.
static func _goods(u, s, pid: int, here: int, rows: Array, some: bool, must: bool) -> Array:
	var c = s.player(pid).colony if s != null else null
	var stock: Array = [] if s != null else Books._town_of(u.naps[here].books, pid).get("stock", [])
	var out: Array = []
	var short := ""
	for e: Array in rows:
		var g := int(e[0])
		var have: int = Manifest.free_goods(c, g) if c != null else (int(stock[g]) / Books.K if g < stock.size() else 0)
		var n := clampi(have - int(e[2]), 0, int(e[1]))
		if n < int(e[1]) and short == "":
			short = "not enough " + _good(g) + (", keeps %d" % int(e[2]) if int(e[2]) > 0 else "")
			if not some:
				return [short, []]
		if n > 0:
			out.append([g, n])
	if short == "" or not (must and out.is_empty()):
		return ["", out]
	return [short, []]

# --- Every tick (flights.gd) -------------------------------------------------------------------------------------------

static func _turn(u, r: Dictionary) -> bool:
	return (u.tick + int(r.id)) % STEP == 0

## A ship on the ground: off with what it brought, on with the next load, and away.
static func step(u, r: Dictionary) -> void:
	if not on(r) or not _turn(u, r) or u.fleet.ship(int(r.id)).is_empty():
		return
	var pid := int(r.pid)
	var here := int(r.from)
	var s = u.bodies.get(here)
	if s != null and r.load.has("goods") and not _people(r.load) and Manifest.unload(s, pid, r.load) > 0:
		_flights()._touched(u, r)
		_flights()._used_up(u, r)
		if u.fleet.ship(int(r.id)).is_empty() or not r.has("route"):
			return
	var st := state(u, r)
	_note(u, r, st)
	if s == null:
		if st[1] == GO or st.size() > 3 or not (r.load.is_empty() or u.population(pid, here) < 0):   # no town: no storage to call it for
			_call(u, r, here)
		return
	if st[1] != GO:
		return
	var F = _flights()
	var there: int = u.target() if here == u.HOME else u.HOME
	var why: String = "" if st[2].is_empty() else F._load(u, pid, here, int(r.pad), {"goods": st[2]})
	if why == "":
		why = F._launch(u, pid, here, int(r.pad), there, -1, -1)
	if why != "":                       # state() knows every reason; should it ever miss one, its player reads it
		_stop(u, r)
		F.tell(u, pid, here, "%s stopped its route. %s" % [ship_name(r), why])
	elif here == u.HOME:
		r.route.left = u.tick

## A ship over a planet: true = it stays up there this tick. Else `at` is where it comes down now.
static func holds(u, r: Dictionary) -> bool:
	if not on(r) or not (r.at as Array).is_empty():
		return false
	if not _turn(u, r):
		return true
	_note(u, r, state(u, r))
	if u.orbit.blocked(u, r):
		return true                      # it picks its place when it may come down
	var s = u.bodies.get(int(r.to))
	var at := _place(u, r, s) if s != null else Vector2i(-1, -1)
	if at.x < 0:
		return true
	r.at = [at.x, at.y]
	return false

static func _place(u, r: Dictionary, s) -> Vector2i:
	var pid := int(r.pid)
	var pad := int(r.route.a if int(r.to) == u.HOME else r.route.b)
	if pad > 0:
		var b = _pad(s, pid, pad)
		return Manifest.middle(b) if b != null and not b.has("rk") else Vector2i(-1, -1)
	var taken: Array = []                    # pads there that his other routes have chosen: passed by
	for o: Dictionary in u.fleet.rows:
		if int(o.pid) == pid and on(o) and int(o.route.b) > 0:
			taken.append(int(o.route.b))
	var at := Manifest.pad_at(s, pid, taken)
	return at if at.x >= 0 else ground(u, r, s, BARE)

## The free ground by his town where this load may land, (-1, -1) = none now. A search takes long just when it finds
## nothing, so after one in vain the ship asks again later and later (WAITS). r.gnd = [searches in vain, tick of
## the next one] is there only while it waits, saved and hashed with the ship.
static func ground(u, r: Dictionary, s, load_: Dictionary) -> Vector2i:
	var g: Array = r.get("gnd", [0, 0])
	if u.tick < int(g[1]):
		return Vector2i(-1, -1)
	var at := Manifest.near_town(s, int(r.pid), load_)
	if at.x >= 0:
		r.erase("gnd")
		return at
	var n := mini(int(g[0]) + 1, WAITS.size())
	r["gnd"] = [n, u.tick + int(WAITS[n - 1])]
	return at

## Wake planet `id` for the ship that stands there, once a day at most: its stores may hold less than its books said.
static func _call(u, r: Dictionary, id: int) -> void:
	var n: Dictionary = u.naps[id]
	if u.tick < int(r.route.nx) or int(n.wake) >= 0 or n.has("bad") or _flights().cap_error(u, int(r.pid), id, false) != "":
		return
	n.wake = u.tick + CALL
	r.route.nx = u.tick + Defs.DAY_TICKS

## One line a day at most for a ship that is stuck a whole day, for a player who is there to read it.
static func _note(u, r: Dictionary, st: Array) -> void:
	var rt: Dictionary = r.route
	if st[1] != STUCK:
		if int(rt.w) != 0:
			rt.w = 0
		return
	if int(rt.w) == 0:
		rt.w = u.tick
	elif u.tick - int(rt.w) >= Defs.DAY_TICKS and (int(rt.told) == 0 or u.tick - int(rt.told) >= Defs.DAY_TICKS) \
			and u.online(int(r.pid)):
		rt.told = u.tick
		_flights().tell(u, int(r.pid), -1, NEWS % [ship_name(r), String(st[0]).trim_prefix("Waiting: ")])
