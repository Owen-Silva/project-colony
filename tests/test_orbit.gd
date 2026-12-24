extends RefCounted
## Lane orbit-1: the fights over the planets. Warnings, rounds, blockades, the five orders, soldiers and shots on their way
## down, and thousands of fights by chance that must come out the same on every machine. Who is away: test_orbit_away.gd.
## Most of it runs without the planets' own steps (_ticks): only the clock and Orbit.tick.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Drops = preload("res://sim/space/drops.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")
const Away = preload("res://tests/test_orbit_away.gd")

const FIGHTER := Ships.Kind.FIGHTER
const TRANSPORT := Ships.Kind.TRANSPORT
const PLATFORM := Ships.Kind.PLATFORM
const STAND := Orbit.Task.STAND
const ATTACK := Orbit.Task.ATTACK
const BLOCK := Orbit.Task.BLOCK
const RUN := Orbit.Task.RUN

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Stands in for the ground's defences until lane O4's sky launchers are in: `n` of them, one shot each in ten seconds.
class Guns extends RefCounted:
	var n := 0
	func sky_shots(_pid: int, now: int) -> int:
		return n if now % 300 == 0 else 0

## `n` ticks of the fights alone, `by` at a time.
static func _ticks(u, n: int, by := 1) -> void:
	for i in n / by:
		u.home.tick += by
		Orbit.tick(u)

## On to a tick where a round is shot, so that counting from here is easy.
static func _even(u) -> void:
	while u.tick % Orbit.ROUND != 0:
		u.home.tick += 1

static func _hp(u, r: Dictionary) -> int:
	var now: Dictionary = u.fleet.ship(int(r.id))
	return Orbit.health(now) if not now.is_empty() else 0

static func _clear(u) -> void:
	u.fleet.rows.clear()
	u.orbit.rows.clear()
	u.orbit.falls.clear()
	u.orbit.marks.clear()

static func _task(u, by: int, ships: Array, task: int, foe := -1, aim := 0) -> String:
	var c := Commands.orbit_task(0, ships.map(func(r): return int(r.id)), task, foe, aim)
	var no: String = u.orbit_why(by, c)
	F._do(u, c, by)
	return no

static func _said(u, text: String) -> int:
	var n := 0
	for s in u.bodies.values():
		n += s.events.filter(func(e): return String(e).contains(text)).size()
	return n

# --- Warning, fight, rest ----------------------------------------------------------------------------------------------

func test_orbit_warning_fight_and_rest(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var a := Away._ship(u, 1, to, FIGHTER)
	var b := Away._ship(u, 0, to, FIGHTER)
	t.check(_task(u, 1, [a], ATTACK, 0) == "", "the attack is ordered")
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].warn) == Orbit.WARN, "a warning of 3 minutes: %s" % [u.orbit.rows])
	t.check(_said(u, "in 3 minutes") >= 1, "the other one hears of it")
	_ticks(u, Orbit.WARN)
	t.check(_hp(u, a) == 2400 and _hp(u, b) == 2400, "no shot in all that time")
	_ticks(u, Orbit.ROUND)
	t.check([_hp(u, a), _hp(u, b)] == [2371, 2371], "both shoot in the same round: %d, %d" % [_hp(u, a), _hp(u, b)])
	t.check(_task(u, 1, [a], STAND) == "" and int(a.task) == STAND, "he stops")
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].rest) == u.tick + Orbit.REST, "10 minutes of rest: %s" % [u.orbit.rows])
	t.check(_task(u, 1, [a], ATTACK, 0) == Orbit.E_REST, "no new attack in that time")
	var was := _hp(u, b)
	_ticks(u, Orbit.REST)
	t.check(_hp(u, b) == was and u.orbit.rows.is_empty(), "it is quiet, then forgotten")
	t.check(_task(u, 1, [a], ATTACK, 0) == "", "and he may again")
	t.check(_task(u, 1, [a], STAND) == "" and u.orbit.rows.is_empty(), "called off in the warning: no rest")

func test_orbit_attack_ends_by_itself(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	_even(u)
	var a := Away._ship(u, 1, g[1], FIGHTER)
	_task(u, 1, [a], ATTACK, 0)
	_ticks(u, Orbit.WARN + Orbit.ATTACK_MAX - Orbit.ROUND)
	t.check(int(u.orbit.rows[0].rest) == 0, "it still runs")
	_ticks(u, 2 * Orbit.ROUND)
	t.check(int(u.orbit.rows[0].rest) > 0 and int(a.task) == STAND, "after 10 minutes it is over: %s" % [u.orbit.rows])

func test_orbit_lost_ship(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	for i in 3:
		Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var b := Away._laden(Away._ship(u, 0, to, TRANSPORT))
	b["hp"] = 80
	u.orbit.falls.append({"ship": int(b.id), "body": to, "x": 5, "y": 5, "t": u.tick + 9000})
	Away._attack(u, to, 1, 0)
	_ticks(u, Orbit.ROUND)
	t.check(u.fleet.ship(int(b.id)).is_empty() and u.orbit.falls.is_empty(), "lost with the soldiers on their way down, in one tick")
	t.check(_said(u, "lost a ship over") >= 1, "everybody hears of it")
	var c := Away._ship(u, 0, to, FIGHTER)
	c["hp"] = 1
	u.fleet.rows[0]["hp"] = 1
	_ticks(u, Orbit.ROUND)
	t.check(u.fleet.ship(int(c.id)).is_empty() and u.fleet.rows.size() == 2, "both shots count when two ships fall at once: %s" % [u.fleet.rows])

func test_orbit_who_is_shot_at(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	for aim in 2:
		_clear(u)
		_even(u)
		var a := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
		a["aim"] = aim
		var cargo := Away._ship(u, 0, to, TRANSPORT)
		var whole := Away._ship(u, 0, to, FIGHTER)
		var weak := Away._ship(u, 0, to, FIGHTER)
		weak["hp"] = 2000
		Away._attack(u, to, 1, 0)
		_ticks(u, Orbit.ROUND)
		var hit := [cargo, whole, weak].filter(func(r): return _hp(u, r) != [5000, 2400, 2000][[cargo, whole, weak].find(r)])
		t.check(hit.size() == 1 and hit[0] == (cargo if aim == 1 else weak), "aim %d: %s" % [aim, hit])
	_clear(u)
	Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var other := Away._ship(u, 0, u.HOME, FIGHTER)
	Away._attack(u, to, 1, 0)
	_ticks(u, 5 * Orbit.ROUND)
	t.check(_hp(u, other) == 2400, "nobody over another planet")

func test_orbit_launchers_shoot_at_attackers(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var sky := Guns.new()
	sky.n = 2
	u.bodies[to].defences = sky
	while u.tick % 300 != 0:
		u.home.tick += 1
	u.bodies[to].tick = u.tick
	var a := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var cargo := Away._ship(u, 1, to, TRANSPORT, ATTACK, 0)
	var idle := Away._ship(u, 1, to, TRANSPORT)
	Away._attack(u, to, 1, 0)
	for i in 300 / Orbit.ROUND:
		u.bodies[to].tick += Orbit.ROUND
		_ticks(u, Orbit.ROUND)
	t.check([_hp(u, a), _hp(u, cargo), _hp(u, idle)] == [2400, 5000 - 2 * Orbit.SKY_DMG, 5000], "two shots at the transport that attacks: %s" % [[_hp(u, a), _hp(u, cargo), _hp(u, idle)]])

func test_orbit_peace_and_shields_hold_the_fire(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	Away._duel(u, to)
	var was := Away._up_there(u, 0)
	u.bodies[to].relations.cols[Away.Relations.K_PROT_UNTIL] = u.tick + 100000
	_ticks(u, 5 * Orbit.ROUND)
	t.check(Away._up_there(u, 0) == was and u.orbit.rows.size() == 1, "his town there is new: no shot at him")
	t.check(_task(u, 1, [u.fleet.rows.filter(func(r): return int(r.pid) == 1)[0]], ATTACK, 0) == Orbit.E_NEW, "nor a new attack")
	Away._open(u.bodies[to])
	_ticks(u, 5 * Orbit.ROUND)
	t.check(Away._up_there(u, 0)[1] < was[1], "without it they fight")

# --- Blockade ----------------------------------------------------------------------------------------------------------

## A ship of player 0 has arrived over `to` and waits.
static func _waits(u, to: int) -> Dictionary:
	var r: Dictionary = u.fleet.ship(u.fleet.add(0, TRANSPORT, u.HOME, u.tick))
	r.merge({"to": to, "ph": Ships.Ph.WAY, "t1": u.tick}, true)
	return r

func test_orbit_blockade_and_run(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var a := Away._ship(u, 1, to, FIGHTER)
	var r := _waits(u, to)
	t.check(not Orbit.blocked(u, r) and _task(u, 0, [r], RUN) == Orbit.E_FREE, "nobody stops it yet")
	t.check(_task(u, 1, [a], BLOCK, 0) == "" and int(u.orbit.rows[0].end) == 0, "a blockade: %s" % [u.orbit.rows])
	t.check(not Orbit.blocked(u, r), "not in the warning")
	_ticks(u, Orbit.WARN)
	t.check(Orbit.blocked(u, r), "then it stops the ship")
	_ticks(u, 10 * Orbit.ROUND)
	t.check(_hp(u, r) == 5000, "a ship that waits is not shot at")
	var sam := r.duplicate(true)
	sam.pid = 1
	t.check(not Orbit.blocked(u, sam), "his own ships pass")
	t.check(_task(u, 0, [r], RUN) == "" and int(r.exit) == u.tick + Orbit.RUN_THROUGH and int(r.get("task", 0)) != RUN, "it runs: %s" % [r])
	t.check(_task(u, 0, [r], RUN) == Orbit.E_LEAVING, "once is enough")
	_ticks(u, Orbit.RUN_THROUGH - Orbit.ROUND)
	t.check(Orbit.blocked(u, r) and _hp(u, r) < 5000 and _hp(u, r) > 4000, "20 seconds under fire: %d" % _hp(u, r))
	u.home.tick += Orbit.ROUND
	t.check(not Orbit.blocked(u, r), "then it is through")
	Orbit.tick(u)
	t.check(int(r.exit) == u.tick, "and stays through until it has landed")
	_task(u, 1, [a], STAND)
	t.check(u.orbit.rows.is_empty() and not Orbit.blocked(u, _waits(u, to)), "no ship left: open again, no rest")

func test_orbit_blockade_becomes_an_attack(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	_even(u)
	var a := Away._ship(u, 1, g[1], FIGHTER)
	var b := Away._ship(u, 1, g[1], FIGHTER)
	_task(u, 1, [a, b], BLOCK, 0)
	_ticks(u, Orbit.WARN)
	t.check(_task(u, 1, [a], ATTACK, 0) == "", "allowed")
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].warn) == Orbit.WARN and int(b.task) == ATTACK, "all his ships there, a new warning: %s" % [u.orbit.rows])
	_ticks(u, 900)
	var c := Away._ship(u, 1, g[1], TRANSPORT)
	t.check(_task(u, 1, [c], ATTACK, 0) == "" and int(u.orbit.rows[0].warn) == Orbit.WARN - 900, "a transport joins, no longer warning")

# --- Orders ------------------------------------------------------------------------------------------------------------

func test_orbit_go(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var r := Away._ship(u, 0, to, FIGHTER)
	var p := Away._ship(u, 0, to, PLATFORM)
	t.check(u.orbit_why(0, Commands.orbit_go(0, int(p.id), 0)) == Orbit.E_STAYS, "a platform never leaves")
	t.check(u.orbit_why(0, Commands.orbit_go(0, int(r.id), to)) == Ships.E_SAME, "it is there already")
	t.check(u.orbit_why(0, Commands.orbit_go(0, int(r.id), 9999)) == Orbit.Flights.E_TOO_FAR, "too far")
	t.check(u.orbit_why(1, Commands.orbit_go(0, int(r.id), 0)) == Orbit.E_NOT_YOURS, "not his")
	for i in Orbit.MOST_SHIPS:
		Away._ship(u, 0, 0, FIGHTER)
	t.check(u.orbit_why(0, Commands.orbit_go(0, int(r.id), 0)) == Orbit.E_FULL, "8 there already")
	u.fleet.rows.pop_back()
	F._do(u, Commands.orbit_go(0, int(r.id), 0))
	t.check(int(r.get("exit", 0)) == u.tick + Orbit.LEAVE and int(r.ph) == Ships.Ph.ORBIT, "10 seconds more: %s" % [r])
	t.check(u.orbit_why(0, Commands.orbit_go(0, int(r.id), 0)) == Orbit.E_LEAVING, "said once")
	_ticks(u, Orbit.LEAVE)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0 and r.has("stay") and not r.has("exit") and not r.has("go"), "on its way, to stay up there: %s" % [r])

func test_orbit_task_refusals(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var a := Away._ship(u, 1, to, FIGHTER)
	var c := Away._ship(u, 1, to, TRANSPORT)
	var far := Away._ship(u, 1, 0, FIGHTER)
	var his := Away._ship(u, 0, to, FIGHTER)
	var was := F._hash(u)
	for e in [[[his], ATTACK, 0, Orbit.E_NOT_YOURS], [[a, far], ATTACK, 0, Orbit.E_APART], [[c], ATTACK, 0, Orbit.E_NO_FIGHTER], [[c], BLOCK, 0, Orbit.E_NO_FIGHTER],
			[[a], ATTACK, -1, Orbit.E_NO_FOE], [[a], ATTACK, 1, Orbit.E_NO_FOE], [[a], ATTACK, 5, Orbit.E_NO_FOE], [[a], RUN, -1, Orbit.E_FREE]]:
		t.check(_task(u, 1, e[0], e[1], e[2]) == e[3], "refused: %s" % e[3])
	t.check(F._hash(u) == was, "and nothing changed")
	u.home.relations.pvp_setting = false
	t.check(_task(u, 1, [a], ATTACK, 0) == Orbit.E_PEACE, "not without PvP")
	u.home.relations.pvp_setting = true
	Away._leave(u, 0)
	t.check(_task(u, 1, [a], ATTACK, 0) == Orbit.E_GONE and _task(u, 1, [a], BLOCK, 0) == Orbit.E_GONE, "not against somebody who is away")
	t.check(u.orbit.rows.is_empty(), "no row came of it")

## The lead's rule: a platform may help, and go on alone when the last fighter is lost, but it starts nothing.
func test_orbit_a_fighter_must_be_there(t) -> void:
	for task in [ATTACK, BLOCK]:
		var g := Away._war(true)
		var u = g[0]
		var to: int = g[1]
		_even(u)
		var p := Away._ship(u, 1, to, PLATFORM)
		var c := Away._ship(u, 1, to, TRANSPORT)
		t.check(_task(u, 1, [p], task, 0) == Orbit.E_NO_FIGHTER and _task(u, 1, [p, c], task, 0) == Orbit.E_NO_FIGHTER, "%d: not a platform alone, nor with a transport" % task)
		t.check(u.orbit.rows.is_empty() and int(p.get("task", 0)) == STAND, "nothing came of it")
		var a := Away._ship(u, 1, to, FIGHTER)
		t.check(_task(u, 1, [a, p], task, 0) == "" and int(p.task) == task, "with a fighter it may")
		_task(u, 1, [a], STAND)
		t.check(u.orbit.rows.is_empty() and int(p.task) == STAND, "the fighter called off in the warning: over, the platform does not go on: %s" % [u.orbit.rows])
		t.check(_task(u, 1, [a], task, 0) == "" and _task(u, 1, [p], task, 0) == "", "it may join a fighter")
		_ticks(u, Orbit.WARN)
		var foe := Away._ship(u, 0, to, FIGHTER)
		Orbit._take(u, a, 9999, to)
		_ticks(u, 2 * Orbit.ROUND)
		t.check(u.fleet.ship(int(a.id)).is_empty() and u.orbit.rows.size() == 1 and int(u.orbit.rows[0].rest) == 0 and int(p.task) == task, "the last fighter lost: the platform stays at it: %s" % [u.orbit.rows])
		t.check((_hp(u, foe) < 2400) == (task == ATTACK), "and shoots in an attack: %d" % _hp(u, foe))
		var b := Away._ship(u, 1, to, FIGHTER)
		t.check(_task(u, 1, [b], task, 0) == "" and int(u.orbit.rows[0].warn) == 0, "another fighter may join it")
		F._do(u, Commands.orbit_go(0, int(b.id), 0), 1)
		t.check(not u.orbit.rows.any(func(r): return int(r.rest) == 0) and int(p.task) == STAND, "he takes his last fighter out himself: over: %s" % [u.orbit.rows])

func test_orbit_a_lost_ship_leaves_no_fall(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var r := Away._laden(Away._ship(u, 1, to, TRANSPORT))
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 5, "y": 5, "t": u.tick + 9000})
	_ticks(u, 1)
	t.check(u.orbit.falls.size() == 1, "it runs")
	t.check(Orbit.Flights.lose(u, int(r.id)) == "", "the ship is lost some other way")
	_ticks(u, 1)
	t.check(u.orbit.falls.is_empty() and Frame._broken(u, func(_sp): pass) == "", "the fall goes in the same tick, and the save is good")

func test_orbit_soldiers_on_their_way_down(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var r := Away._laden(Away._ship(u, 1, to, TRANSPORT))
	var drop := Commands.orbit_drop(0, int(r.id), 40, 20)
	t.check(u.orbit_why(1, drop) == Orbit.E_NO_ATTACK, "not without an attack")
	Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	Away._attack(u, to, 1, 0)
	r.merge({"task": ATTACK, "foe": 0}, true)
	t.check(u.orbit_why(1, drop) == Drops.error(u.bodies[to], 1, 40, 20), "then the ground decides: '%s'" % u.orbit_why(1, drop))
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": u.tick + Orbit.FALL})
	t.check(u.orbit_why(1, drop) == Orbit.E_FALLING and u.orbit_why(1, Commands.orbit_go(0, int(r.id), 0)) == Orbit.E_FALLING, "one at a time, and the ship waits for them")
	t.check(_task(u, 1, [r], STAND) == Orbit.E_FALLING, "whatever it is told")
	_ticks(u, Orbit.FALL - 1)
	t.check(u.orbit.falls.size() == 1 and Manifest.soldiers_in(r.load) == 2, "aboard until they are down")
	_ticks(u, 1)
	if Drops.land(u.bodies[to], 1, 0, [], Vector2i(40, 20)) == Drops.E_LATER:
		t.check(u.orbit.falls.is_empty() and Manifest.soldiers_in(r.load) == 2, "no place to land (lane O3 is not in yet): aboard again")

func test_orbit_shots_at_the_ground(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var r := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	Away._ship(u, 0, to, PLATFORM)["hp"] = 8000
	var fire := Commands.orbit_fire(0, int(r.id), 41, 20)
	t.check(u.orbit_why(1, fire) == Orbit.E_NO_ATTACK, "not without an attack")
	Away._attack(u, to, 1, 0)
	t.check(u.orbit_why(1, fire) == Orbit.E_TOO_FAR, "nor without a soldier of his near it")
	r["sh"] = Ships.SHOTS[FIGHTER]
	t.check(u.orbit_why(1, fire) == Orbit.E_NO_SHOTS, "nor with none left")
	u.orbit.marks.append({"body": to, "by": 1, "x": 41, "y": 20, "t": u.tick + Orbit.MARK})
	_ticks(u, Orbit.MARK - 1)
	t.check(u.orbit.marks.size() == 1, "3 seconds to run")
	_ticks(u, 1)
	t.check(u.orbit.marks.is_empty(), "then it is down")

func test_orbit_lists_stay_in_order(t) -> void:
	var list: Array = []
	for e in [[2, 1], [0, 3], [2, 0], [1, 5], [0, 0]]:
		Orbit._add(list, {"a": e[0], "b": e[1]}, ["a", "b"])
	t.check(list.map(func(e): return [e.a, e.b]) == [[0, 0], [0, 3], [1, 5], [2, 0], [2, 1]], "sorted: %s" % [list])

# --- Many fights --------------------------------------------------------------------------------------------------------

## 2,000 fights by chance between three players, with orders in the middle of them. No ship may appear or vanish, none has
## health it can't have, and the number at the end is the same on every machine (it was printed by a Linux run).
const FIGHTS := 2000
const FIGHTS_HASH := 0

func test_orbit_many_fights(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	u.home.add_player("Mia", "", 2)
	for s in u.bodies.values():
		Away._open(s)
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var sum := 0
	var lost := 0
	var bad := 0
	for n in FIGHTS:
		_clear(u)
		_even(u)
		u.fleet.next_id = 1
		for pid in 3:
			for i in rng.randi_range(1, 6):
				var r := Away._ship(u, pid, to, rng.randi_range(0, 1))
				if rng.randi_range(0, 2) == 0:
					r["hp"] = rng.randi_range(1, Ships.HP_MAX[int(r.kind)])
			if rng.randi_range(0, 2) == 0:
				Away._ship(u, pid, to, PLATFORM)
		var before: int = u.fleet.rows.size()
		for i in 6:
			var by := rng.randi_range(0, 2)
			var ids: Array = u.fleet.rows.filter(func(r): return int(r.pid) == by and int(r.ph) == Ships.Ph.ORBIT).map(func(r): return int(r.id))
			var c: Dictionary
			if not ids.is_empty():
				if rng.randi_range(0, 9) == 0:
					c = Commands.orbit_go(0, ids[0], 0)
				else:
					c = Commands.orbit_task(0, ids.slice(0, rng.randi_range(1, 8)), rng.randi_range(0, 9) % 3 if i > 2 else ATTACK, rng.randi_range(0, 2), rng.randi_range(0, 1))
				c["by"] = by
				Orbit.order(u, c)
			for r: Dictionary in u.orbit.rows:      # not three minutes each time
				r.warn = mini(int(r.warn), 60)
			_ticks(u, 30 * rng.randi_range(1, 30), 30)
		var ids_now: Array = u.fleet.rows.map(func(r): return int(r.id))
		var gone: int = u.fleet.next_id - 1 - ids_now.size()
		lost += gone
		if before != ids_now.size() + gone or u.fleet.rows.any(func(r): return Orbit.health(r) < 1 or Orbit.health(r) > Ships.HP_MAX[int(r.kind)]):
			bad += 1
		if n % 100 == 0 and Frame._broken(u, func(_sp): pass) != "":
			bad += 1
		sum = ("%d %s %s" % [sum, u.fleet.rows.map(func(r): return [r.id, r.pid, r.ph, r.to, Orbit.health(r), r.get("task", 0), r.get("foe", -1)]),
			u.orbit.rows.map(func(r): return [r.by, r.foe, r.warn, int(r.rest) > 0])]).hash()
		for s in u.bodies.values():
			s.events.clear()
			s.event_to.clear()
	print("orbit fights: %d, ships lost %d, hash %d" % [FIGHTS, lost, sum])
	t.check(bad == 0, "ships in = ships out + ships lost, every save is good (%d are not)" % bad)
	t.check(lost > FIGHTS, "they were real fights: %d ships lost" % lost)
	t.check(FIGHTS_HASH == 0 or sum == FIGHTS_HASH, "the same on every machine: %d" % sum)

## Who wins: `n` fighters against `m` fighters, perhaps a platform, and sky launchers. [attackers left, defenders left, seconds]
static func _battle(u, to: int, n: int, m: int, platform: bool, launchers: int) -> Array:
	_clear(u)
	_even(u)
	var s = u.bodies[to]
	s.defences.n = launchers
	s.tick = u.tick
	for i in n:
		Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	for i in m:
		Away._ship(u, 0, to, FIGHTER)
	if platform:
		Away._ship(u, 0, to, PLATFORM)
	Away._attack(u, to, 1, 0)
	var t0: int = u.tick
	var left := [n, m + int(platform)]
	while left[0] > 0 and left[1] > 0 and u.tick - t0 < Orbit.ATTACK_MAX:
		s.tick += Orbit.ROUND
		_ticks(u, Orbit.ROUND, Orbit.ROUND)
		left = [Away._up_there(u, 1)[0], Away._up_there(u, 0)[0]]
	return left + [(u.tick - t0) / 30]

func test_orbit_who_wins(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	u.bodies[to].defences = Guns.new()
	print("orbit who wins: attackers left - defenders left (seconds)")
	for n in range(1, 9):
		var line := "%d fighters |" % n
		for m in [1, 2, 3, 4, 6, 8]:
			line += " %df %d-%d (%d)" % ([m] + _battle(u, to, n, m, false, 0))
		for sky in 4:
			line += " | platform+%d %d-%d (%d)" % ([sky] + _battle(u, to, n, 0, true, sky))
		print(line)
	var hold := _battle(u, to, 3, 0, true, 2)
	t.check(hold[0] == 0 and hold[1] == 1, "a platform and 2 launchers hold 3 fighters: %s" % [hold])
	t.check(_battle(u, to, 4, 2, false, 0)[0] > 0 and _battle(u, to, 2, 4, false, 0)[0] == 0, "more ships win")

## The dearest round there is: 6 players, 8 ships and a platform each, everybody attacks the next one.
func test_orbit_bench(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	for i in range(2, 6):
		u.home.add_player("P%d" % i, "", i)
	for s in u.bodies.values():
		Away._open(s)
	_clear(u)
	_even(u)
	var t0 := Time.get_ticks_usec()
	for i in 3000:
		Orbit.tick(u)
	var idle := (Time.get_ticks_usec() - t0) / 3000.0
	for pid in 6:
		for i in 9:
			Away._ship(u, pid, to, PLATFORM if i == 8 else (FIGHTER if i < 6 else TRANSPORT), ATTACK, (pid + 1) % 6)
		Away._attack(u, to, pid, (pid + 1) % 6)
	var spent := 0
	var hit := false
	for i in 300:
		u.home.tick += Orbit.ROUND
		t0 = Time.get_ticks_usec()
		Orbit.tick(u)
		spent += Time.get_ticks_usec() - t0
		hit = hit or u.fleet.rows.any(func(r): return r.has("hp"))
		for r: Dictionary in u.fleet.rows:
			r.erase("hp")
	print("orbit bench: no ship up %.2f us a tick; a round of 48 ships and 6 platforms %.1f us (goal 150)" % [idle, spent / 300.0])
	t.check(hit and u.fleet.rows.size() == 54, "they all fought, none was lost")
	t.check(spent / 300.0 < 1500.0, "nowhere near a frame: %.1f us" % (spent / 300.0))
