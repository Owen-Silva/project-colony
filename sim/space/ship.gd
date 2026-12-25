extends RefCounted
## The ships on their way between two planets (lane space-ship): one row per ship. This object belongs to no planet:
## both planets' Sims stay as they are while a ship flies, and whatever it carries is only here (sim/space/manifest.gd).
##
## Row: {id, pid, kind, from, to, t0, t1, ph, at, load}. `from` / `to` are Galaxy body ids, t0 / t1 the ticks it left
## and arrives, `at` the chosen landing tile ([] = none yet), `load` the manifest ({} = empty).
## Every tick here is the UNIVERSE's tick (the caller's `now`), never a planet's own. Nothing runs per tick: a ship is
## over its planet as soon as now >= t1 (phase()). Integers only, no dice. No ships = to_dict() is {}.

const Galaxy = preload("res://sim/space/galaxy.gd")

enum Ph { LOADING, WAY, WAITING, LANDED, LOST, ORBIT }     # WAITING is worked out from the tick, never stored
const PH_NAME := ["loading", "on the way", "waiting", "landed", "lost", "in orbit"]

enum Kind { TRANSPORT, FIGHTER, PLATFORM }
const HP_MAX := [5000, 2400, 8000]                  # by kind; a row without "hp" is whole
const SHOTS := [0, 6, 0]                            # shots at the ground, by kind; "sh" counts the used ones
## What an ORBIT row (over planet `to`) may carry while it stays there: gone when it leaves or comes down.
## "down" (1) is on a WAY row that comes down out of orbit: it goes back up when its place is taken back or refused.
const ORBIT_KEYS := ["stay", "task", "foe", "aim", "exit", "go", "fled", "down"]

const TRIP_MIN := 2 * 60 * 30                       # 2 minutes at normal speed (Owen: trips take 2 to 4)
const TRIP_MAX := 4 * 60 * 30
const TRIP_STEP := 15 * 30                          # more for every orbit between the two

const E_NO_SHIP := "That ship is not there any more."
const E_NOT_LOADING := "That ship has already left."
const E_SAME := "The ship is already on that planet."
const E_FLYING := "The ship has not arrived yet."
const E_NOT_LEFT := "The ship has not left yet."
const E_OVER := "That trip is over."

var rows: Array = []                                # ascending id
var next_id := 1

func is_empty() -> bool:
	return rows.is_empty()

func ship(id: int) -> Dictionary:
	for r in rows:
		if int(r.id) == id:
			return r
	return {}

## A player's ships, ascending id.
func ships_of(pid: int) -> Array:
	return rows.filter(func(r): return int(r.pid) == pid)

## A new empty ship standing on body `from`. Returns its id.
func add(pid: int, kind: int, from: int, now: int) -> int:
	var id := next_id
	next_id += 1
	rows.append({"id": id, "pid": pid, "kind": kind, "from": from, "to": from, "t0": now, "t1": now,
		"ph": Ph.LOADING, "at": [], "load": {}})
	return id

func phase(r: Dictionary, now: int) -> int:
	var ph := int(r.ph)
	return Ph.WAITING if ph == Ph.WAY and now >= int(r.t1) else ph

## 0..1000 of the way there.
func progress(r: Dictionary, now: int) -> int:
	if int(r.ph) == Ph.LOADING:
		return 0
	var len_ := int(r.t1) - int(r.t0)
	return 1000 if len_ <= 0 else clampi((now - int(r.t0)) * 1000 / len_, 0, 1000)

## How long the trip takes, in ticks: 2 minutes to a neighbour, 15 seconds more for every orbit further, 4 minutes to
## another star.
static func trip_ticks(gal: Galaxy, from: int, to: int) -> int:
	if Galaxy.system_of(from) != Galaxy.system_of(to):
		return TRIP_MAX
	var far := absi(int(gal.body(from).get("orbit", 0)) - int(gal.body(to).get("orbit", 0)))
	return clampi(TRIP_MIN + maxi(0, far - 1) * TRIP_STEP, TRIP_MIN, TRIP_MAX)

## Off it goes, from the ground or from over a planet where it waits; the arrival tick is fixed now. "" or why not.
func launch(id: int, to: int, now: int, ticks: int) -> String:
	var r := ship(id)
	if r.is_empty():
		return E_NO_SHIP
	var up := phase(r, now) in [Ph.WAITING, Ph.ORBIT]
	if int(r.ph) != Ph.LOADING and not up:
		return E_NOT_LOADING
	var here := int(r.to if up else r.from)
	if to == here:
		return E_SAME
	r.from = here
	r.to = to
	r.t0 = now
	r.t1 = now + clampi(ticks, TRIP_MIN, TRIP_MAX)
	r.ph = Ph.WAY
	_leave_orbit(r)
	r.erase("gnd")
	return ""

## The landing tile, picked on the way or over the planet; again to change it. (-1, -1) takes it back.
## A ship in orbit comes down as soon as it has a tile, when the caller says what tick it is; without one it stays up.
func choose(id: int, at: Vector2i, now := -1) -> String:
	var r := ship(id)
	if r.is_empty():
		return E_NO_SHIP
	if int(r.ph) == Ph.ORBIT and now >= 0:
		if at.x < 0:
			return ""
		r.ph = Ph.WAY
		r.t1 = now
		_leave_orbit(r, true)
		r["down"] = 1
	if int(r.ph) != Ph.WAY:
		return E_OVER if int(r.ph) != Ph.LOADING else E_NOT_LEFT
	r.at = [at.x, at.y] if at.x >= 0 else []
	if at.x < 0 and r.has("down"):
		back_up(r)
	r.erase("gnd")                           # routes.gd: it looks for ground by itself at once again
	return ""

## It was on its way down out of orbit and has no place to land: up there it stays.
static func back_up(r: Dictionary) -> void:
	_leave_orbit(r, true)
	r.ph = Ph.ORBIT
	r.at = []

## `hunted`: whom it attacked a moment ago may still shoot at it (orbit.gd _pull).
static func _leave_orbit(r: Dictionary, hunted := false) -> void:
	for k: String in ORBIT_KEYS:
		if not (hunted and k == "fled"):
			r.erase(k)

func spot(r: Dictionary) -> Vector2i:
	return Vector2i(int(r.at[0]), int(r.at[1])) if (r.at as Array).size() == 2 else Vector2i(-1, -1)

## A landed ship is ready to be loaded for the next trip, on the planet it stands on.
func turn_round(id: int, now: int) -> String:
	var r := ship(id)
	if r.is_empty():
		return E_NO_SHIP
	if int(r.ph) != Ph.LANDED:
		return E_FLYING
	r.from = r.to
	r.t0 = now
	r.t1 = now
	r.at = []
	r.ph = Ph.LOADING
	r.erase("gnd")
	return ""

## Take an EMPTY ship off the list (landed for good, or lost and told). False while it still carries anything.
func drop(id: int) -> bool:
	for i in rows.size():
		if int(rows[i].id) == id:
			if not (rows[i].load as Dictionary).is_empty():
				return false
			rows.remove_at(i)
			return true
	return false

# --- Save / hash -----------------------------------------------------------------------------------------------------

## Keys sorted at every depth, so the text of a save never depends on the order things were loaded in.
static func sorted(v):
	if v is Dictionary:
		var ks: Array = v.keys()
		ks.sort()
		var out := {}
		for k in ks:
			out[k] = sorted(v[k])
		return out
	if v is Array:
		return v.map(func(e): return sorted(e))
	return v

## Every number in a row is a whole one: a save read back from JSON must hold ints again, or it hashes differently.
static func ints(v):
	if v == null or v is String or v is StringName or v is bool:
		return v
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = ints(v[k])
		return out
	if v is Array:
		return v.map(func(e): return ints(e))
	return int(v)

func to_dict() -> Dictionary:
	if rows.is_empty() and next_id == 1:
		return {}
	return {"next": next_id, "rows": sorted(rows)}

func from_dict(d: Dictionary) -> void:
	next_id = int(d.get("next", 1))
	rows = ints(sorted(d.get("rows", [])))
	rows.sort_custom(func(a, b): return int(a.id) < int(b.id))
	for r: Dictionary in rows:               # routes.gd ground(); anything else there is no wait
		var g = r.get("gnd", [])
		if r.has("gnd") and not (g is Array and g.size() == 2 and g[0] is int and g[1] is int and g[0] > 0):
			r.erase("gnd")
		var at = r.get("at")                     # no tile, or a broken one, in the file: none is picked yet
		if not (at is Array and at.size() == 2 and at[0] is int and at[1] is int):
			r["at"] = []

var _seen: Array = []     # the rows as canonical() last saw them, and what it made of them: never saved, never hashed
var _sorted: Array = []

## Asked for each turn: put in order again only when a row has changed. Read only for the caller.
func canonical() -> Array:
	if rows.is_empty():
		return [] if next_id == 1 else [next_id, []]
	if _seen != rows:
		_seen = rows.duplicate(true)
		_sorted = sorted(rows)
	return [next_id, _sorted]
