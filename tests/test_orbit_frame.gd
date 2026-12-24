extends RefCounted
## Lane orbit-0: ships in orbit, the frame alone. Nothing makes a row or moves a ship yet, so these tests put them there by
## hand: a game without orbit is the game it was, one with orbit survives a save, and a quiet ship lets its planet sleep.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Rest = preload("res://sim/space/rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## A ship of player `pid` stands by over planet `to`. Returns its row.
static func _up(u, pid: int, to: int, kind := Ships.Kind.TRANSPORT) -> Dictionary:
	var r: Dictionary = u.fleet.ship(u.fleet.add(pid, kind, u.HOME, u.tick))
	r.to = to
	r.ph = Ships.Ph.ORBIT
	return r

static func _row(to: int, by := 1, foe := 0, warn := 0, end := 0) -> Dictionary:
	return {"body": to, "by": by, "foe": foe, "warn": warn, "end": end, "off": 0, "rest": 0}

# --- The tests -------------------------------------------------------------------------------------------------------

func test_orbit_old_games_stay_as_they_were(t) -> void:
	var u = F._game()[0]
	t.check(not u.has_state() and not u.to_dict().has("space"), "home alone: nothing of space in the save")
	var v: int = SaveSystem.save_version_for(u)
	t.check(v == SaveSystem.save_version_for(u.home) and v < SaveSystem.SPACE_SAVE_VERSION, "and its old version: %d" % v)
	u = R._away()[0]
	var sp: Dictionary = u.to_dict()["space"]
	t.check(not sp.has("orbit") and sp.fleet.rows.all(func(r): return not r.has("hp") and not r.has("stay")), "a flown ship's row has no new keys")
	t.check(not str(u.canonical()).contains("orbit"), "nothing new goes into the hash")
	t.check(SaveSystem.save_version_for(u) == SaveSystem.SPACE_SAVE_VERSION, "still version 10")

func test_orbit_ship_survives_the_save(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var before := F._hash(u)
	var r := _up(u, 0, to, Ships.Kind.FIGHTER)
	r.merge({"hp": 1700, "sh": 2, "stay": u.tick, "task": Orbit.Task.BLOCK, "foe": 1, "aim": 1})
	t.check(F._hash(u) != before, "the hash sees the ship")
	before = F._hash(u)
	u.orbit.rows.append(_row(to, 0, 1, 900))
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": 150})
	u.orbit.marks.append({"body": to, "by": 0, "x": -3, "y": 21, "t": 60})
	t.check(F._hash(u) != before, "and what goes on over the planet")
	var two := R._reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "loaded the same (%s)" % two[0])
	t.check(v.fleet.ship(int(r.id)) == r and v.orbit.to_dict() == u.orbit.to_dict(), "every number: %s" % [v.fleet.ship(int(r.id))])
	R._steps(u, 90)
	R._steps(v, 90)
	t.check(F._hash(v) == F._hash(u) and int(v.fleet.ship(int(r.id)).ph) == Ships.Ph.ORBIT, "both play on alike, the ship stays up")

func test_orbit_quiet_ship_lets_the_planet_sleep(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	var r := _up(u, 0, to)
	t.check(Rest.why_awake(u, to) == "", "a ship that stands by wakes nobody: '%s'" % Rest.why_awake(u, to))
	u.orbit.rows.append(_row(to, 1, 0, 0, 0))
	t.check(Rest.why_awake(u, to) == "", "a quiet blockade neither")
	u.orbit.rows[0].warn = 900
	t.check(Rest.why_awake(u, to) == "a fight above it", "a warning does: '%s'" % Rest.why_awake(u, to))
	R._steps(u, Rest.LOOK)
	t.check(u.awake(to), "so it stays awake")
	u.orbit.rows[0].warn = 0
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": 150})
	t.check(Orbit.needs(u, to) and not Orbit.needs(u, 0), "soldiers on their way down do, over that planet only")
	u.orbit.falls.clear()
	R._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "all quiet: it sleeps")
	var two := R._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u) and int(two[1].fleet.ship(int(r.id)).ph) == Ships.Ph.ORBIT,
		"saved asleep with the ship over it (%s)" % two[0])
