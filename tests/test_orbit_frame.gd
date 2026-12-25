extends RefCounted
## Lane orbit-0: ships in orbit, the frame alone. Nothing makes a row or moves a ship yet, so these tests put them there by
## hand: a game without orbit is the game it was, one with orbit survives a save, and a quiet ship lets its planet sleep.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Drops = preload("res://sim/space/drops.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const OrderTable = preload("res://sim/space/order_table.gd")
const Lockstep = preload("res://net/lockstep.gd")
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

## The save of `u` after `change(space part)`: why it is refused, "" = it is not.
static func _broken(u, change: Callable) -> String:
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
	change.call(d.sim.space)
	return SaveSystem.unpack(d)[0]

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
	for s in u.bodies.values():                     # the towns of these tests are Peaceful, but their relations were never told, as
		s.difficulty = s.relations.difficulty       # the real order does: only a load would find out, and end the blockade
		s.colony.difficulty = s.difficulty
	var to: int = g[1]
	var before := F._hash(u)
	var r := _up(u, 0, to, Ships.Kind.FIGHTER)
	r.merge({"hp": 1700, "sh": 2, "stay": u.tick, "task": Orbit.Task.BLOCK, "foe": 1, "aim": 1})
	t.check(F._hash(u) != before, "the hash sees the ship")
	before = F._hash(u)
	u.orbit.rows.append(_row(to, 0, 1, u.tick + 900))
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": 150})
	u.orbit.marks.append({"body": to, "by": 0, "foe": 1, "x": -3, "y": 21, "t": 60})
	t.check(F._hash(u) != before, "and what goes on over the planet")
	var two := R._reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "loaded the same (%s)" % two[0])
	t.check(v.fleet.ship(int(r.id)) == r and v.orbit.to_dict() == u.orbit.to_dict(), "every number: %s" % [v.fleet.ship(int(r.id))])
	R._steps(u, 90)
	R._steps(v, 90)
	t.check(F._hash(v) == F._hash(u), "both play on alike: %s, %s" % [u.canonical(), v.canonical()])
	t.check(int(v.fleet.ship(int(r.id)).ph) == Ships.Ph.ORBIT and v.orbit.rows.size() == 1, "the ship stays up, its warning runs on")

func test_orbit_quiet_ship_lets_the_planet_sleep(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	var r := _up(u, 0, to)
	t.check(Rest.why_awake(u, to) == "", "a ship that stands by wakes nobody: '%s'" % Rest.why_awake(u, to))
	u.orbit.rows.append(_row(to, 1, 0, 0, 0))
	t.check(Rest.why_awake(u, to) == "", "a quiet blockade neither")
	u.orbit.rows[0].warn = u.tick + 9000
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

func test_orbit_save_version(t) -> void:
	var u = F._game()[0]
	t.check(SaveSystem.save_version_for(u) < SaveSystem.SPACE_SAVE_VERSION, "nothing of space yet: an older version")
	var r := _up(u, 0, u.HOME)
	t.check(SaveSystem.save_version_for(u) == 11 and SaveSystem.ORBIT_SAVE_VERSION == 11, "a ship over home, no other planet: version 11")
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
	t.check(int(d.version) == 11 and SaveSystem.unpack(d)[0] == "", "written and read")
	d.sim.erase("space")
	t.check(SaveSystem.unpack(d)[0] != "", "version 11 with nothing of space in it is refused")
	r.ph = Ships.Ph.WAY
	r["stay"] = u.tick
	t.check(SaveSystem.save_version_for(u) == 11, "on its way up to stay there: only a game with orbit knows that")
	r.erase("stay")
	t.check(SaveSystem.save_version_for(u) == SaveSystem.SPACE_SAVE_VERSION, "a rocket on its way again, as before orbit: version 10")
	var g := R._away()
	u = g[0]
	for part in [[u.orbit.rows, _row(g[1])], [u.orbit.marks, {"body": g[1], "by": 0, "foe": 1, "x": 1, "y": 1, "t": 9}]]:
		part[0].append(part[1])
		t.check(SaveSystem.save_version_for(u) == 11, "something goes on over a planet: 11")
		part[0].clear()
		t.check(SaveSystem.save_version_for(u) == 10, "and when it is over: 10")

func test_orbit_broken_saves_are_refused(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var id := int(_up(u, 0, to, Ships.Kind.FIGHTER).id)
	u.orbit.rows.append(_row(to, 0, 1, 900))
	u.orbit.falls.append({"ship": id, "body": to, "x": 40, "y": 20, "t": 150})
	u.orbit.marks.append({"body": to, "by": 0, "foe": 1, "x": 3, "y": 21, "t": 60})
	t.check(_broken(u, func(_sp): pass) == "", "whole it loads: %s" % _broken(u, func(_sp): pass))
	for v in [6, -1, 1.5, "5", null]:
		t.check(_broken(u, func(sp): sp.fleet.rows[-1].ph = v) != "", "phase %s" % [v])
	for e in [["kind", 3], ["kind", -1], ["hp", 0], ["hp", 2401], ["hp", 1.5], ["sh", -1], ["stay", "x"], ["task", 3], ["task", -1], ["foe", 6],
			["foe", -2], ["aim", 2], ["exit", []], ["go", 0.5]]:
		t.check(_broken(u, func(sp): sp.fleet.rows[-1][e[0]] = e[1]) != "", "a ship with %s = %s" % e)
	for e in [["hp", 2400], ["hp", 1], ["sh", 6], ["task", 2], ["foe", -1], ["foe", 5], ["aim", 1], ["exit", 77], ["go", 5]]:
		t.check(_broken(u, func(sp): sp.fleet.rows[-1][e[0]] = e[1]) == "", "but %s = %s is fine" % e)
	for e in [["rows", "body", 999], ["rows", "by", 6], ["rows", "by", 1], ["rows", "warn", -1], ["rows", "end", 899], ["rows", "end", 900 + Orbit.ATTACK_MAX + 1], ["rows", "end", -1], ["rows", "off", 1.5],
			["falls", "ship", 999], ["falls", "body", 0], ["falls", "t", -1], ["falls", "x", "a"], ["marks", "body", -1], ["marks", "by", 9], ["marks", "foe", 6], ["marks", "foe", 0], ["marks", "t", null]]:
		t.check(_broken(u, func(sp): sp.orbit[e[0]][0][e[1]] = e[2]) != "", "%s with %s = %s" % e)
	t.check(_broken(u, func(sp): sp.orbit.rows[0].erase("rest")) != "" and _broken(u, func(sp): sp.orbit.rows[0]["more"] = 1) != "", "a key missing, a key more")
	t.check(_broken(u, func(sp): sp.orbit.rows.append(sp.orbit.rows[0])) != "", "the same row twice")
	for v in [[], "x", 3, null]:
		t.check(_broken(u, func(sp): sp["orbit"] = v) != "", "orbit = %s" % [v])
	t.check(_broken(u, func(sp): sp.orbit.rows = 5) != "", "rows = 5")

func test_orbit_save_holds_the_caps(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	for i in Orbit.MOST_SHIPS:
		_up(u, 0, to)
		_up(u, 1, to)
	_up(u, 0, to, Ships.Kind.PLATFORM)
	_up(u, 0, 0, Ships.Kind.PLATFORM)
	_up(u, 0, 0)
	t.check(Orbit.MOST_SHIPS == 8 and R._reload(u)[0] == "", "8 ships each and a platform: %s" % R._reload(u)[0])
	var r := _up(u, 0, to, Ships.Kind.FIGHTER)
	t.check(R._reload(u)[0] != "", "a ninth ship of his")
	r.to = 0
	t.check(R._reload(u)[0] == "", "over another planet it is fine")
	r.kind = Ships.Kind.PLATFORM
	t.check(R._reload(u)[0] != "", "a second platform there is not")

func test_orbit_landed_soldiers_are_checked(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var man := {"cls": 1, "t0": -100, "grad": -1, "kit": [0, 1], "who": {"age": 9000, "a": {"id": 4}}, "lo": [2, 1], "down": 60}
	var good := {"rows": [{"pid": 0, "foe": 1, "x": 5, "y": 6, "men": [[3, {}], [8, {}], [9, man]]}]}
	t.check(Drops.problem({}) == "" and Drops.problem(good) == "", "none, or three men")
	var d := Drops.new()
	d.from_dict(JSON.parse_string(JSON.stringify(good)))
	t.check(d.to_dict() == good and not d.is_empty() and Drops.new().to_dict().is_empty(), "read back the same")
	# The hash holds each man's whole record (his health and rounds are the army's, and in its hash).
	var none := [null, null, null, null, null, null, null]
	var whole := [9, 1, -100, -1, [0, 1], [["a", [["id", 4]]], ["age", 9000]], [2, 1], 60]
	var was := d.canonical()
	t.check(was == [[0, 1, 5, 6, [[3] + none, [8] + none, whole]]], "every man's whole row: %s" % [was])
	var other := {"cls": 2, "t0": -101, "grad": 5, "kit": [0, 2], "who": {"age": 9000, "a": {"id": 5}}, "lo": [2, 2], "down": 61}
	for k: String in man:
		d.rows[0].men[9][k] = other[k]
		t.check(d.canonical() != was, "another %s is another hash" % k)
		d.rows[0].men[9][k] = man[k]
	t.check(d.canonical() == was, "and back")
	for e in [["pid", 6], ["foe", 0], ["x", 1.5], ["men", {}], ["men", [[8, {}], [3, {}]]], ["men", [[3, 1]]], ["men", [[3, {}], [3, {}]]]]:
		var bad: Dictionary = good.duplicate(true)
		bad.rows[0][e[0]] = e[1]
		t.check(Drops.problem(bad) != "", "%s = %s" % e)
		t.check(_broken(u, func(sp): sp.bodies[0][1]["drops"] = bad) != "", "nor in the save of an away planet")
		var home: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
		home.sim["drops"] = bad
		t.check(SaveSystem.unpack(home)[0] != "", "nor of home")
	t.check(_broken(u, func(sp): sp.bodies[0][1]["drops"] = good) == "", "a good one passes")

func test_orbit_order_shapes(t) -> void:
	var good := [Commands.orbit_go(0, 1, 7), Commands.orbit_up(0, 4, 7), Commands.orbit_up(0, -4, 7), Commands.orbit_task(0, [1], 0),
		Commands.orbit_task(0, [1, 2, 3, 4, 5, 6, 7, 8], 3, 5, 1), Commands.orbit_drop(0, 1, -5, 20), Commands.orbit_fire(0, 1, 5, 0), Commands.orbit_lift(0, 1, -5, 0)]
	for c: Dictionary in good:
		t.check(CmdCheck.refusal(c) == "" and CmdCheck.refusal(JSON.parse_string(JSON.stringify(c))) == "", "fine, off the wire too: %s" % [c])
		t.check(Commands.SCOPE.get(c.type) == Commands.PLAYER and OrderTable.of(c.type) == OrderTable.TOWN, "%s is a town's order" % c.type)
		for k: String in c:
			if k in ["type", "tick"]:
				continue
			for v in [null, "1", 1.5, NAN, [[]], {}, true, 1 << 60, -(1 << 60)]:
				var bad := c.duplicate(true)
				bad[k] = v
				t.check(CmdCheck.refusal(bad) != "", "%s with %s = %s" % [c.type, k, v])
			var less := c.duplicate(true)
			less.erase(k)
			t.check(CmdCheck.refusal(less) != "", "%s without %s" % [c.type, k])
	for c: Dictionary in [{"type": "orbit_go", "ship": 1, "pad": 2, "to": 7}, Commands.orbit_up(0, 0, 7), Commands.orbit_go(0, 0, 7), Commands.orbit_go(0, 1, -1),
			Commands.orbit_task(0, [], 0), Commands.orbit_task(0, [1, 1], 0), Commands.orbit_task(0, [1, 2, 3, 4, 5, 6, 7, 8, 9], 0),
			Commands.orbit_task(0, [1], 4), Commands.orbit_task(0, [1], 0, 6), Commands.orbit_task(0, [1], 0, -2), Commands.orbit_task(0, [1], 0, 0, 2),
			Commands.orbit_drop(0, 1, 5, -1), Commands.orbit_fire(0, 1, 5, Defs.WORLD_H), Commands.orbit_lift(0, 1, 5, -1)]:
		t.check(CmdCheck.refusal(c) == Orbit.Flights.E_BAD, "refused: %s" % [c])

## Every order comes to orbit.gd; one that can't be done is refused there with one sentence, and changes nothing.
func test_orbit_orders_are_refused_with_one_line(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	var id := int(_up(u, 0, to).id)
	var was := F._hash(u)
	for e: Array in [[Commands.orbit_go(0, id, to), Ships.E_SAME], [Commands.orbit_up(0, 4, to), Orbit.Flights.E_PAD_GONE], [Commands.orbit_task(0, [id], 1, 1), Orbit.E_NO_FIGHTER],
			[Commands.orbit_drop(0, id, 5, 5), Orbit.E_NO_MEN], [Commands.orbit_fire(0, id, 5, 5), Orbit.E_WRONG], [Commands.orbit_lift(0, id, 0, 0), Orbit.E_NONE_DOWN]]:
		var c: Dictionary = e[0]
		t.check(u.orbit_why(0, c) == e[1], "the screen shows why: %s '%s'" % [c.type, u.orbit_why(0, c)])
		for s in u.bodies.values():
			s.events.clear()
			s.event_to.clear()
		F._do(u, c)
		var said := []
		for s in u.bodies.values():
			said.append_array(s.events)
		t.check(said == [e[1]] and F._hash(u) == was, "%s: told %s" % [c.type, said])

func test_orbit_what_the_screen_asks(t) -> void:
	var g := R._away(true)
	var u = g[0]
	var to: int = g[1]
	_up(u, 0, to, Ships.Kind.FIGHTER).merge({"hp": 1200, "sh": 2, "task": Orbit.Task.BLOCK})
	_up(u, 1, to, Ships.Kind.PLATFORM)
	_up(u, 1, 0)
	u.orbit.rows.append(_row(to, 1, 0, 900))
	u.orbit.marks.append({"body": to, "by": 1, "foe": 0, "x": 3, "y": 21, "t": 60})
	var v: Dictionary = u.orbit_view(0, to)
	t.check(v.ships.size() == 1 and v.foes.size() == 1 and v.rows.size() == 1 and v.ground.size() == 1 and v.why == "", "over that planet: %s" % [v])
	var a: Dictionary = v.ships[0]
	var b: Dictionary = v.foes[0]
	t.check([a.kind, a.hp, a.hp_max, a.task, a.shots] == [1, 1200, 2400, 2, 4], "his fighter: %s" % [a])
	t.check([b.kind, b.hp, b.hp_max, b.task, b.shots] == [2, 8000, 8000, 0, 0], "Sam's platform, whole: %s" % [b])
	t.check(u.orbit_alarms(0).size() == 1 and u.orbit_alarms(1).is_empty(), "only the attacked one has an alarm")
	v.rows[0].warn = 1
	t.check(int(u.orbit.rows[0].warn) == 900, "a look is a copy")
	t.check(Lockstep.new().part_name("w:space").contains("orbit"), "the desync line names it")
