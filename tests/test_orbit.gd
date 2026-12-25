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
const AD = preload("res://sim/army/army_defs.gd")
const NC = preload("res://tests/test_no_colony_player.gd")
const Landing = preload("res://sim/space/landing.gd")
const Player = preload("res://sim/player.gd")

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
	func set_army(_army) -> void:                   # the planet lets go of it at the end
		pass
	func set_walls(_walls) -> void:
		pass
	func set_hostility(_table) -> void:
		pass
	func sky_shots(_pid: int, now: int) -> int:
		return n if now % 300 == 0 else 0

## Stands in for the army of a planet: one soldier of player 1, who can see. It notes the shots from orbit.
class Ground extends RefCounted:
	var shells := []
	var meant := []           # whom each of them may hurt
	var ally_mask := PackedInt32Array()
	var n := 1
	var faction := [AD.player_faction(1)]
	var state := [AD.St.IDLE]
	var x := [40 * Defs.SUB]
	var y := [20 * Defs.SUB]
	func _era_ok(_faction: int, _foe: int, _flags: int) -> bool:
		return true
	func set_hostility(_hos, _hosm) -> void:
		pass
	func shell_from_above(fac: int, px: int, py: int, _land: int, _dm: int, foe: int = -1) -> void:
		shells.append([fac, px / Defs.SUB, py / Defs.SUB])
		meant.append(foe)

## The ground is a stand-in: an order goes straight to the fights, no planet's queue runs.
static func _direct(u, by: int, c: Dictionary) -> String:
	var no: String = u.orbit_why(by, c)
	c["by"] = by
	Orbit.order(u, c)
	return no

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
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].warn) == u.tick + Orbit.WARN, "a warning of 3 minutes: %s" % [u.orbit.rows])
	t.check(_said(u, "in %d minutes" % (Orbit.WARN / 1800)) >= 2, "both hear of it, with the same number")
	_ticks(u, Orbit.WARN)
	t.check(_hp(u, a) == 2400 and _hp(u, b) == 2400, "no shot in all that time")
	_ticks(u, Orbit.ROUND)
	t.check([_hp(u, a), _hp(u, b)] == [2371, 2371], "both shoot in the same round: %d, %d" % [_hp(u, a), _hp(u, b)])
	t.check(_task(u, 1, [a], STAND) == "" and int(a.task) == STAND, "he stops")
	_ticks(u, Orbit.LEAVE)
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].rest) == u.tick + Orbit.REST, "10 minutes of rest: %s" % [u.orbit.rows])
	t.check(_said(u, "No new attack for 10 minutes") >= 2, "both are told")
	t.check(_task(u, 1, [a], ATTACK, 0) == Orbit.E_REST, "no new attack in that time")
	var was := _hp(u, b)
	_ticks(u, Orbit.REST)
	t.check(_hp(u, b) == was and u.orbit.rows.is_empty(), "it is quiet, then forgotten")
	t.check(_task(u, 1, [a], ATTACK, 0) == "", "and he may again")
	t.check(_task(u, 1, [a], STAND) == "" and u.orbit.rows.is_empty(), "called off in the warning: no rest")

## The warning ends at a tick that is known from the start. Whenever the order comes, no shot falls sooner than 3 minutes
## after it, and none in the round that ends the warning.
func test_orbit_no_shot_before_the_deadline(t) -> void:
	t.check(Orbit.WARN == 5400, "3 minutes, as planned: %d ticks" % Orbit.WARN)
	for late in [0, 1, 17, 29]:
		var g := Away._war(true)
		var u = g[0]
		_even(u)
		u.home.tick += late
		var a := Away._ship(u, 1, g[1], FIGHTER)
		var b := Away._ship(u, 0, g[1], FIGHTER)
		_task(u, 1, [a], ATTACK, 0)
		var t0: int = u.tick
		var over := -1
		var first := -1
		for i in Orbit.WARN + 3 * Orbit.ROUND:
			_ticks(u, 1)
			if over < 0 and int(u.orbit.rows[0].warn) == 0:
				over = u.tick - t0
			if first < 0 and _hp(u, a) + _hp(u, b) < 4800:
				first = u.tick - t0
		t.check(over >= Orbit.WARN and first == over + Orbit.ROUND, "ordered %d ticks after a round: warned for %d, first shot after %d" % [late, over, first])

## Who leaves in the warning finds what was left of it, to the tick, and never less than half a minute.
func test_orbit_the_warning_waits_for_him(t) -> void:
	for pid in 2:
		for e in [[3000, 4000, 0], [Orbit.WARN - 300, 4000, 900], [3000, 9500, Orbit.WARN]]:
			var g := Away._war(true)
			var u = g[0]
			_even(u)
			var a := Away._ship(u, 1, g[1], FIGHTER)
			Away._ship(u, 0, g[1], FIGHTER)
			_task(u, 1, [a], ATTACK, 0)
			_ticks(u, e[0])
			Away._leave(u, pid)
			if pid == 1 and e[1] > Orbit.BACK_WITHIN:
				continue                            # that attack is over: test_orbit_away.gd
			_ticks(u, e[1])
			Away._back(u, pid)
			_ticks(u, Orbit.ROUND - u.tick % Orbit.ROUND)      # to the look that sees him
			var left: int = int(u.orbit.rows[0].warn) - u.tick
			var want: int = e[2] if e[2] > 0 else Orbit.WARN - e[0]
			t.check(left == want, "%d left after %d ticks for %d: %d ticks more, not %d" % [pid, e[0], e[1], left, want])
			t.check(int(u.orbit.rows[0].end) - int(u.orbit.rows[0].warn) == Orbit.ATTACK_MAX, "and the attack is as long as ever")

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
	var theirs := [0, 1, 2].map(func(_i): return Away._ship(u, 1, to, FIGHTER, ATTACK, 0))
	var b := Away._laden(Away._ship(u, 0, to, TRANSPORT))
	b["hp"] = 80
	u.orbit.falls.append({"ship": int(b.id), "body": to, "x": 5, "y": 5, "t": u.tick + 9000})
	Away._attack(u, to, 1, 0)
	_ticks(u, Orbit.ROUND)
	t.check(u.fleet.ship(int(b.id)).is_empty() and u.orbit.falls.is_empty(), "lost with the soldiers on their way down, in one tick")
	var s = u.bodies[to]
	var had := Drops._squads(s.army, 0).size()
	var at := NC._land(s, s.player(0).colony.home, 40)
	var last := Away._laden(Away._ship(u, 0, to, TRANSPORT, 0, 1))
	last["hp"] = 80
	u.orbit.falls.append({"ship": int(last.id), "body": to, "x": posmod(at.x, Defs.WORLD_W), "y": at.y, "t": u.tick + Orbit.ROUND})
	_ticks(u, Orbit.ROUND)
	var now := Drops._squads(s.army, 0).size()
	t.check(u.fleet.ship(int(last.id)).is_empty() and now == had + 1, "who is down in the very tick his ship is lost is down: %d and %d" % [had, now])
	t.check(_said(u, "lost a ship over") >= 1, "everybody hears of it")
	var c := Away._ship(u, 0, to, FIGHTER)
	c["hp"] = 1
	theirs[0]["hp"] = 1
	for w in u.bodies.values():
		w.events.clear()
		w.event_to.clear()
	_ticks(u, Orbit.ROUND)
	t.check(u.fleet.ship(int(c.id)).is_empty() and Away._up_there(u, 1)[0] == 2 and _hp(u, theirs[0]) == 0, "both shots count when two ships fall at once: %s" % [u.fleet.rows])
	t.check(u.where(0) != u.where(1), "the two are on different planets, so each planet has the list of one of them")
	for pid in 2:
		var told: Array = u.bodies[u.where(pid)].events.filter(func(e): return String(e).contains("lost a ship over"))
		var sams := told.map(func(e): return String(e).contains("%s lost a ship" % Orbit._name(u, 1)))
		t.check(sams == [true, false], "player %d is told in the order of the ships' numbers, Sam's first: %s" % [pid, told])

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
	t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].warn) == u.tick + Orbit.WARN and int(b.task) == ATTACK, "all his ships there, a new warning: %s" % [u.orbit.rows])
	var ends := int(u.orbit.rows[0].warn)
	_ticks(u, 900)
	var c := Away._ship(u, 1, g[1], TRANSPORT)
	t.check(_task(u, 1, [c], ATTACK, 0) == "" and int(u.orbit.rows[0].warn) == ends, "a transport joins, no longer warning")

## The two halves together, once lane O2 is in: an order up from the pad, stopped by a blockade when it arrives, and through
## it under fire. Real orders and the whole game's steps, nothing set by hand but the fighter and the row that stop it.
func test_orbit_join_up_stopped_and_through(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var pad := F._rocket(u)
	var up := Commands.orbit_up(0, pad, to)
	Away._ship(u, 1, to, FIGHTER, BLOCK, 0)
	u.orbit.rows.append(Frame._row(to, 1, 0))
	var n: int = u.fleet.rows.size()
	t.check(u.orbit_why(0, up) == "", "it may go up: '%s'" % u.orbit_why(0, up))
	F._do(u, up)
	t.check(u.fleet.rows.size() == n + 1, "it is on its way")
	var r: Dictionary = u.fleet.rows[-1]
	while int(r.t1) > u.tick:
		u.step()
	R._steps(u, 3 * Orbit.ROUND)
	t.check(u.fleet.phase(r, u.tick) == Ships.Ph.WAITING and r.has("stay") and not r.has("hp"), "it waits before the blockade, whole: %s" % [r])
	F._do(u, Commands.orbit_task(0, [int(r.id)], RUN))
	R._steps(u, Orbit.RUN_THROUGH + 2)
	t.check(int(r.ph) == Ships.Ph.ORBIT and int(r.to) == to and not r.has("stay") and not r.has("exit"), "through, and up there: %s" % [r])
	t.check(int(r.get("hp", 5000)) < 5000, "it was shot at on the way: %s" % [r])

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

## The war rules are those of the home world, but it knows only the towns that stand on it. Kim has none there: with a town on
## another planet he may attack and be attacked like anybody else, with none at all neither.
static func _with_kim(town: bool) -> Array:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	u.home.add_visitor("Kim", "", 2, u.home.colony.home)
	u._roster()
	if town:
		_town_for_kim(u, to)
	_even(u)
	return [u, to, Away._ship(u, 2, to, FIGHTER), Away._ship(u, 1, to, FIGHTER)]

static func _town_for_kim(u, to: int) -> void:
	var s = u.bodies[to]
	var from: Vector2i = Player.land_point(s.seed, 2, s.world.gen)
	Manifest._found(s, s.players[2], Landing.find(s.world, from.x, from.y).spot)

func test_orbit_a_town_on_any_planet_will_do(t) -> void:
	for who in [2, 1]:                              # Kim attacks Sam, then Sam attacks Kim
		var g := _with_kim(false)
		var u = g[0]
		var to: int = g[1]
		var foe: int = 3 - who
		var mine: Dictionary = g[2] if who == 2 else g[3]
		var his: Dictionary = g[3] if who == 2 else g[2]
		var was := F._hash(u)
		for task in [ATTACK, BLOCK]:
			var no := _task(u, who, [mine], task, foe)
			t.check(no == (Orbit.E_NO_TOWN if who == 2 else Orbit.E_HOMELESS), "%d, no town at all: '%s'" % [who, no])
		t.check(F._hash(u) == was and not Orbit.may_fight(u, who, foe), "%d: and nothing came of it" % who)
		_town_for_kim(u, to)
		t.check(u.home.players[2].colony == null and u.planets_of(2) == [to], "his only town is over there")
		if who == 1:
			t.check(_task(u, 1, [mine], ATTACK, 2) == Orbit.E_NEW, "it is still new")
		Away._open(u.bodies[to])
		var ok := _task(u, who, [mine], ATTACK, foe)
		t.check(ok == "" and u.orbit.rows.size() == 1, "%d attacks: '%s'" % [who, ok])
		_ticks(u, Orbit.WARN)
		var v = F._copy(u)
		for w in [u, v]:
			_ticks(w, Orbit.ROUND)
			t.check([_hp(w, mine), _hp(w, his)] == [2371, 2371], "%d: both shoot: %d, %d" % [who, _hp(w, mine), _hp(w, his)])
		t.check(F._hash(v) == F._hash(u), "%d: loaded, it goes on the same" % who)
		_clear(u)
		mine = Away._ship(u, who, to, FIGHTER)
		ok = _task(u, who, [mine], BLOCK, foe)
		_ticks(u, Orbit.WARN + Orbit.ROUND)
		t.check(ok == "" and Orbit.blocked(u, Away._ship(u, foe, to, TRANSPORT).merged({"ph": Ships.Ph.WAY, "t1": u.tick}, true)), "%d closes the planet: '%s'" % [who, ok])

## Everything else that keeps the peace holds for him too.
func test_orbit_no_home_town_same_rules(t) -> void:
	var g := _with_kim(true)
	var u = g[0]
	var rel = u.home.relations
	var K: int = 2 * Away.Relations.K_N
	Away._open(u.bodies[g[1]])
	var both := func() -> Array: return [Orbit.may_fight(u, 2, 1), Orbit.may_fight(u, 1, 2)]
	t.check(both.call() == [true, true], "they may: %s" % [both.call()])
	rel.pvp_setting = false
	t.check(both.call() == [false, false] and _task(u, 2, [g[2]], ATTACK, 1) == Orbit.E_PEACE, "not without PvP")
	rel.pvp_setting = true
	rel.armed_at = u.tick + 1
	t.check(both.call() == [false, false], "not before the notice is over")
	rel.armed_at = 0
	rel.pacts.resize(Away.Relations.PAIRS * Away.Relations.S_N)
	rel._pact_make(1, 2, Away.Relations.PACT_PEACE)
	t.check(both.call() == [false, false] and _task(u, 1, [g[3]], ATTACK, 2) == Orbit.E_PEACE, "not with a pact")
	rel.clear_pacts(2)
	rel.cols[K + Away.Relations.K_BACK_UNTIL] = u.tick + 100
	t.check(both.call() == [false, false], "not while he is sheltered")
	rel.cols[K + Away.Relations.K_BACK_UNTIL] = 0
	rel.cols[K + Away.Relations.K_ONLINE] = 0       # a clock that nobody keeps: it stopped while he was away
	rel.cols[K + Away.Relations.K_OFF_SINCE] = u.tick - 10 * Orbit.BACK_WITHIN
	t.check(rel.shielded(2, u.tick) and both.call() == [true, true], "an old clock shelters nobody: %s" % [both.call()])
	Away._leave(u, 2)
	t.check(both.call() == [false, false] and _task(u, 1, [g[3]], ATTACK, 2) == Orbit.E_GONE, "not while he is out of the game")

## Sam's town at home is new. Kim can't attack him, and he can attack Kim, but with his first shot that is over.
func test_orbit_who_shoots_first_is_safe_no_more(t) -> void:
	var g := _with_kim(true)
	var u = g[0]
	var rel = u.home.relations
	Away._open(u.bodies[g[1]])
	rel.cols[Away.Relations.K_N + Away.Relations.K_PROT_UNTIL] = u.tick + 1000000
	t.check(_task(u, 2, [g[2]], ATTACK, 1) == Orbit.E_NEW, "Kim can't")
	t.check(_task(u, 1, [g[3]], ATTACK, 2) == "", "Sam can")
	_ticks(u, Orbit.WARN)
	t.check(rel.protected(1, u.tick), "a warning is no shot")
	_ticks(u, Orbit.ROUND)
	t.check(_hp(u, g[2]) < 2400 and _hp(u, g[3]) == 2400 and not rel.protected(1, u.tick), "one round: Kim %d, Sam %d" % [_hp(u, g[2]), _hp(u, g[3])])
	var v = F._copy(u)
	t.check(F._hash(v) == F._hash(u) and not v.home.relations.protected(1, v.tick), "the save knows it")
	_ticks(u, Orbit.ROUND)
	t.check(_hp(u, g[3]) < 2400, "and Kim shoots back")

## The same with his town on the planet they fight over, by that planet's clock: his ships, a shot from orbit, or his soldiers
## who land there. A warning alone changes nothing.
func test_orbit_who_shoots_first_loses_the_new_town(t) -> void:
	for how in ["ships", "a shot", "a landing"]:
		var g := _with_kim(true)
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		Away._open(u.home)
		Away._open(s)
		s.relations.cols[2 * Away.Relations.K_N + Away.Relations.K_PROT_UNTIL] = s.tick + 1000000
		var r := {"load": {}}
		t.check(_task(u, 1, [g[3]], ATTACK, 2) == Orbit.E_NEW, "%s: Kim's town there is new, nobody may attack Kim" % how)
		if how == "ships":
			t.check(_task(u, 2, [g[2]], ATTACK, 1) == "", "%s: Kim may attack" % how)
			_ticks(u, Orbit.WARN)
		else:
			u.fleet.rows.erase(g[3])                # nobody is up there to be shot at
			g[2].merge({"task": ATTACK, "foe": 1}, true)
			Away._attack(u, to, 2, 1)
			_ticks(u, Orbit.ROUND)
			var at := NC._land(s, u.home.colony.home, 60)
			if how == "a shot":
				u.orbit.marks.append({"body": to, "by": 2, "foe": 1, "x": posmod(at.x, Defs.WORLD_W), "y": at.y, "t": u.tick + Orbit.MARK})
				_ticks(u, Orbit.MARK - 1)
			else:
				r = Away._laden(Away._ship(u, 2, to, TRANSPORT, ATTACK, 1))
				u.orbit.falls.append({"ship": int(r.id), "body": to, "x": posmod(at.x, Defs.WORLD_W), "y": at.y, "t": u.tick + Orbit.FALL})
				_ticks(u, Orbit.FALL - 1)
			t.check(r.load.has("squads") == (how == "a landing"), "%s: aboard until then" % how)
		t.check(s.relations.protected(2, s.tick) and Orbit._new_there(u, to, 2), "%s: until then it is safe" % how)
		_ticks(u, Orbit.ROUND if how == "ships" else 1)
		if how == "ships":
			t.check(_hp(u, g[3]) < 2400 and _hp(u, g[2]) == 2400, "one round: Sam %d, Kim %d" % [_hp(u, g[3]), _hp(u, g[2])])
		else:
			t.check(u.orbit.marks.is_empty() and u.orbit.falls.is_empty() and not r.load.has("squads"), "%s: it is down" % how)
		t.check(not s.relations.protected(2, s.tick) and Orbit.may_hurt(u, to, 1, 2), "%s: Kim's town there is safe no more" % how)
		var v = F._copy(u)
		t.check(F._hash(v) == F._hash(u) and not v.bodies[to].relations.protected(2, v.bodies[to].tick), "%s: the save knows it" % how)
		if how == "ships":
			_ticks(u, Orbit.ROUND)
			t.check(_hp(u, g[2]) < 2400, "and Sam shoots back: %d" % _hp(u, g[2]))

## A blockade shoots over a planet that sleeps: nobody wakes it, its row says that the town there is new no longer, and so it
## is when it wakes. The same from a save in between.
func test_orbit_a_blockade_over_a_sleeping_new_town(t) -> void:
	var g := Away._war(false)
	var u = g[0]
	var to: int = g[1]
	u.bodies[to].relations.cols[Away.Relations.K_PROT_UNTIL] = u.bodies[to].tick + 1000000
	Away._sleep(u, to)
	_even(u)
	t.check(u.asleep(to) and Orbit._new_there(u, to, 0), "it sleeps, and my town there is new")
	Away._ship(u, 0, to, FIGHTER, BLOCK, 1)
	u.orbit.rows.append(Frame._row(to, 0, 1))
	var r := _waits(u, to)
	r.pid = 1
	_ticks(u, 2 * Orbit.ROUND)
	t.check(Orbit._new_there(u, to, 0), "who only stands in the way stays safe")
	# The order to run through wakes the planet. It can fall asleep again on the way, when others need its room more (rest.gd).
	r["exit"] = u.tick + Orbit.RUN_THROUGH
	_ticks(u, 2 * Orbit.ROUND)
	t.check(_hp(u, r) < 5000 and u.asleep(to) and not Orbit._new_there(u, to, 0), "shot at: %d, and my town is safe no more" % _hp(u, r))
	var v = F._copy(u)
	t.check(v.space_hash() == u.space_hash(), "the save knows it")
	for w in [u, v]:
		var s = w.open_body(to)
		t.check(s != null and not s.relations.protected(0, s.tick) and Orbit.may_hurt(w, to, 1, 0), "awake it is the same")
	t.check(F._hash(v) == F._hash(u), "and both are the same game")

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
		t.check(int(p.task) == STAND, "the platform stops with it")
		_ticks(u, Orbit.LEAVE)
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
	t.check(u.orbit_why(1, drop) == Drops.error(u.bodies[to], 1, 40, 20, 0), "then the ground decides: '%s'" % u.orbit_why(1, drop))
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": u.tick + Orbit.FALL})
	t.check(u.orbit_why(1, drop) == Orbit.E_FALLING and u.orbit_why(1, Commands.orbit_go(0, int(r.id), 0)) == Orbit.E_FALLING, "one at a time, and the ship waits for them")
	t.check(_task(u, 1, [r], STAND) == Orbit.E_FALLING, "whatever it is told")
	_ticks(u, Orbit.FALL - 1)
	t.check(u.orbit.falls.size() == 1 and Manifest.soldiers_in(r.load) == 2, "aboard until they are down")
	_ticks(u, 1)
	var there := [Manifest.soldiers_in(r.load), Away._down(u, to, 1)]
	t.check(u.orbit.falls.is_empty() and there == [0, 2], "all down: %s" % [there])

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
	var ground := Ground.new()
	ground.x = [90 * Defs.SUB]
	u.bodies[to].army = ground
	t.check(u.orbit_why(1, fire) == Orbit.E_TOO_FAR, "nor without a soldier of his near it")
	r["sh"] = Ships.SHOTS[FIGHTER]
	t.check(u.orbit_why(1, fire) == Orbit.E_NO_SHOTS, "nor with none left")
	u.orbit.marks.append({"body": to, "by": 1, "foe": 0, "x": 41, "y": 20, "t": u.tick + Orbit.MARK})
	_ticks(u, Orbit.MARK - 1)
	t.check(u.orbit.marks.size() == 1, "3 seconds to run")
	_ticks(u, 1)
	t.check(u.orbit.marks.is_empty(), "then it is down")

## An order to fire that is refused costs nothing: no round, no goods, no waiting time, and no mark on the ground.
func test_orbit_no_shot_is_wasted(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var r := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var ground := Ground.new()
	u.bodies[to].army = ground
	var fire := func(x: int) -> String: return _direct(u, 1, Commands.orbit_fire(0, int(r.id), x, 20))
	var look := func() -> String:
		return str([u.fleet.rows, u.orbit.rows, u.orbit.marks, u.orbit.falls,
				u.home.players.map(func(p): return Array(p.colony.stock) if p.colony != null else [])])
	var was: String = look.call()
	t.check(fire.call(41) == Orbit.E_NO_ATTACK and look.call() == was, "no attack: nothing is gone: %s" % [r])
	Away._attack(u, to, 1, 0)
	ground.x = [90 * Defs.SUB]
	was = look.call()
	t.check(fire.call(41) == Orbit.E_TOO_FAR and look.call() == was, "nobody of his near it: nothing is gone: %s" % [r])
	ground.x = [40 * Defs.SUB]
	t.check(fire.call(41) == "" and int(r.get("sh", 0)) == 1, "the first good order fires at once, the first round: %s" % [r])
	t.check(u.orbit.marks.size() == 1 and int(u.orbit.marks[0].t) == u.tick + Orbit.MARK, "one mark: %s" % [u.orbit.marks])
	was = look.call()
	t.check(fire.call(41) == Orbit.E_TWICE and look.call() == was, "the same place again: nothing is gone: %s" % [r])
	t.check(fire.call(42) == "" and int(r.sh) == 2 and u.orbit.marks.size() == 2, "the place beside it: the second round: %s" % [r])
	r["sh"] = Ships.SHOTS[FIGHTER]
	was = look.call()
	t.check(fire.call(43) == Orbit.E_NO_SHOTS and look.call() == was, "none left: nothing is gone: %s" % [r])

## A shot belongs to the fight it was fired in: it lands only while that very fight goes on.
func test_orbit_a_shot_belongs_to_its_fight(t) -> void:
	for ends in [false, true]:
		var g := Away._war(true)
		var u = g[0]
		var to: int = g[1]
		u.home.add_player("Mia", "", 2)
		for s in u.bodies.values():
			Away._open(s)
		_even(u)
		var r := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
		Away._ship(u, 1, to, FIGHTER, ATTACK, 2)
		Away._attack(u, to, 1, 0)
		Away._attack(u, to, 1, 2)
		var ground := Ground.new()
		u.bodies[to].army = ground
		t.check(_direct(u, 1, Commands.orbit_fire(0, int(r.id), 41, 20)) == "" and int(r.get("sh", 0)) == 1, "he shoots")
		t.check(u.orbit.marks.size() == 1 and int(u.orbit.marks[0].get("foe", -1)) == 0, "the mark knows at whom: %s" % [u.orbit.marks])
		if ends:
			_direct(u, 1, Commands.orbit_task(0, [int(r.id)], STAND))
		_ticks(u, Orbit.MARK + 1)
		t.check(u.orbit.marks.is_empty() and u.orbit.rows.any(func(o): return int(o.foe) == 2 and int(o.end) > 0), "it is gone, his other fight runs")
		t.check(ground.shells == ([] if ends else [[AD.player_faction(1), 41, 20]]), "his fight is %s: %s" % ["over" if ends else "on", ground.shells])
		t.check(ground.meant == ([] if ends else [0]), "it may hurt the one he shot at, no other he is at war with: %s" % [ground.meant])

# --- Pulled out ----------------------------------------------------------------------------------------------------------

## Sam's fighters `a` (the weakest: it is shot at first) and `b` attack player 0, who has a platform there. Mia is in the game.
## [u, planet, a, b, platform, what the platform takes from `a` in a round]
static func _pulled(both := true, over := -1) -> Array:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1] if over < 0 else over
	u.home.add_player("Mia", "", 2)
	for s in u.bodies.values():
		Away._open(s)
	_even(u)
	var a := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	a["hp"] = 2000
	var b := Away._ship(u, 1, to, FIGHTER, ATTACK, 0) if both else {}
	var c := Away._ship(u, 0, to, PLATFORM)
	Away._attack(u, to, 1, 0)
	_ticks(u, Orbit.ROUND)
	return [u, to, a, b, c, 2000 - _hp(u, a)]

## The plan: a ship you send away can be shot at while it leaves. The same for every order that takes it out of an attack.
func test_orbit_pulled_out_is_still_a_target(t) -> void:
	for how in ["home", "stand by", "block somebody else", "attack somebody else"]:
		for both in [true, false]:
			var g := _pulled(both)
			var u = g[0]
			var a: Dictionary = g[2]
			var c: Dictionary = g[4]
			var d: int = g[5]
			var idle := Away._ship(u, 1, g[1], TRANSPORT)
			idle["hp"] = 1
			var what := "%s, %s" % [how, "another goes on" if both else "the last one"]
			var was := [_hp(u, a), _hp(u, c)]
			t.check(d > 0, "it was hit before: %d" % d)
			match how:
				"home":
					F._do(u, Commands.orbit_go(0, int(a.id), 0), 1)
				"stand by":
					_task(u, 1, [a], STAND)
				"block somebody else":
					_task(u, 1, [a], BLOCK, 2)
				"attack somebody else":
					_task(u, 1, [a], ATTACK, 2)
			t.check(a.has("exit") if how == "home" else int(a.task) == [STAND, BLOCK, ATTACK][["stand by", "block somebody else", "attack somebody else"].find(how)], "%s: he does as he is told" % what)
			_ticks(u, Orbit.ROUND)
			t.check(_hp(u, a) == was[0] - d, "%s: hit in the next round: %d after %d" % [what, _hp(u, a), was[0]])
			var one: int = Orbit._one[1][PLATFORM] / Orbit.FAIR
			t.check(absi(was[1] - _hp(u, c) - (one if both else 0)) <= 1, "%s: and does not shoot itself: %d less" % [what, was[1] - _hp(u, c)])
			_ticks(u, Orbit.LEAVE - 2 * Orbit.ROUND)
			t.check(_hp(u, a) == was[0] - 9 * d, "%s: in every round of its 10 seconds: %d after %d" % [what, _hp(u, a), was[0]])
			var row := Orbit._find(u, g[1], 1, 0)
			t.check(int(row.rest) == 0, "%s: the attack still counts as one" % what)
			_ticks(u, Orbit.ROUND)
			t.check(int(row.rest) == (0 if both else u.tick + Orbit.REST), "%s: %s: %s" % [what, "the other one goes on" if both else "now the rest begins", row])
			_ticks(u, 5 * Orbit.ROUND)
			t.check(_hp(u, a) == was[0] - 9 * d and _hp(u, idle) == 1, "%s: then it is safe, and who never attacked always was: %d, %d" % [what, _hp(u, a), _hp(u, idle)])
			t.check(not a.has("fled"), "%s: nothing of it is left on the ship: %s" % [what, a])

## `n` ticks of the fights and of the flights, in the order of universe.gd.
static func _flown(u, n: int) -> void:
	for i in n:
		u.home.tick += 1
		Orbit.Flights.fly(u)
		Orbit.tick(u)

## Sam's ship is told to come down there; (-1, -1) = to stay up after all.
static func _down(u, r: Dictionary, at: Vector2i) -> void:
	F._do(u, Commands.space_land(0, int(r.id), at.x, at.y), 1)

## An order to land, or to fly off in the same moment, takes it out of the attack as every other order does: it is shot at for
## its 10 seconds, wherever it was sent, unless it has really landed. Over home: an empty ship lands only where he has a town.
func test_orbit_landing_is_no_way_out(t) -> void:
	for how in ["taken back at once", "no place there any more", "held up", "held up and taken back", "flown off", "flown off on its way down"]:
		for both in [true, false]:
			var g := _pulled(both, 0)
			var u = g[0]
			var a: Dictionary = g[2]
			var d: int = g[5]
			var was := _hp(u, a)
			var what := "%s, %s" % [how, "another goes on" if both else "the last one"]
			if how.begins_with("held up"):              # Mia lets nobody of his through
				Away._ship(u, 2, g[1], FIGHTER, BLOCK, 1)
				u.orbit.rows.append(Frame._row(g[1], 2, 1))
			if how != "flown off":
				_down(u, a, u.good_spots(g[1], 1).back())
				t.check(int(a.ph) == Ships.Ph.WAY and a.has("down"), "%s: told to come down: %s" % [what, a])
			match how:
				"taken back at once":
					_down(u, a, Vector2i(-1, -1))
				"no place there any more":
					a.at = [5, 0]
				"flown off", "flown off on its way down":
					F._do(u, Commands.space_launch(0, -int(a.id), u.target()), 1)
			for late in 2:                              # at once, and just before its time is over
				t.check(int(a.ph) == (Ships.Ph.ORBIT if how == "taken back at once" else Ships.Ph.WAY) \
					and a.has("down") == (how.begins_with("held up") or how.begins_with("no place")), "%s: where it is now: %s" % [what, a])
				if late == 0:
					_flown(u, Orbit.LEAVE - Orbit.ROUND)
			t.check(_hp(u, a) == was - 9 * d, "%s: hit in every round of its 10 seconds: %d after %d, %d each" % [what, _hp(u, a), was, d])
			var row := Orbit._find(u, g[1], 1, 0)
			t.check(int(row.rest) == 0, "%s: the attack still counts as one" % what)
			_flown(u, Orbit.ROUND)
			t.check(int(row.rest) == (0 if both else u.tick + Orbit.REST), "%s: %s: %s" % [what, "the other one goes on" if both else "now the rest begins", row])
			if how.begins_with("no place"):
				t.check(int(a.ph) == Ships.Ph.ORBIT and not a.has("down"), "%s: its time is over, no ground there: up again: %s" % [what, a])
			if how == "held up and taken back":
				_down(u, a, Vector2i(-1, -1))
				t.check(int(a.ph) == Ships.Ph.ORBIT, "%s: up there again: %s" % [what, a])
			_flown(u, 5 * Orbit.ROUND)
			t.check(_hp(u, a) == was - 9 * d and not a.has("fled"), "%s: then it is safe: %s" % [what, a])

## Out of a running attack it comes down only when its 10 seconds are over: shot at in every round until then, and he reads why.
## Out of no attack, or when nobody may shoot any more, it lands at once.
func test_orbit_down_out_of_the_fire(t) -> void:
	for how in ["under fire", "stopped before", "the attack is off", "the attack's time is up", "no attack"]:
		var g := _pulled(false, 0)
		var u = g[0]
		var a: Dictionary = g[2]
		var was := _hp(u, a)
		var wait: int = Orbit.LEAVE
		if how == "no attack":
			_clear(u)
			a = Away._ship(u, 1, 0, FIGHTER)
		elif how == "stopped before":               # the time counts from the order that took it out
			_task(u, 1, [a], STAND)
			_flown(u, 3 * Orbit.ROUND)
			wait -= 3 * Orbit.ROUND
		_down(u, a, u.good_spots(0, 1).back())
		if how == "no attack":
			t.check(int(u.ship(int(a.id)).held) == 0 and _said(u, "comes down in") == 0, "%s: nothing to wait for" % how)
			_flown(u, 1)
			t.check(int(a.ph) == Ships.Ph.LOADING, "%s: it lands at once: %s" % [how, a])
			continue
		t.check(int(u.ship(int(a.id)).held) == wait, "%s: it waits %d ticks: %s" % [how, wait, u.ship(int(a.id)).held])
		t.check(_said(u, "comes down in %d seconds. Until then it can still be shot at." % (wait / 30)) == 1, "%s: he reads why" % how)
		if how.begins_with("the attack"):
			if how == "the attack's time is up":
				u.orbit.rows[0].end = u.tick + Orbit.ROUND
			_flown(u, Orbit.ROUND)
			if how == "the attack is off":
				Away._leave(u, 0)
			_flown(u, 1)
			t.check(int(a.ph) == Ships.Ph.LOADING, "%s: nobody shoots any more, it lands: %s" % [how, a])
			continue
		_flown(u, wait - 1)
		t.check(int(a.ph) == Ships.Ph.WAY and _hp(u, a) == was - 9 * int(g[5]), "%s: up there and hit in every round: %d after %d, %s" % [how, _hp(u, a), was, a])
		_flown(u, 1)
		t.check(int(a.ph) == Ships.Ph.LOADING and int(a.from) == 0 and not a.has("fled") and not a.has("down"), "%s: down when its time is over: %s" % [how, a])

## The same in the real game over a planet that slept: the attack woke it, and a save in between changes nothing.
func test_orbit_down_out_of_the_fire_in_real_steps(t) -> void:
	var g := Away._war(false)
	var u = g[0]
	var to: int = g[1]
	Away._sleep(u, to)
	t.check(u.asleep(to), "it sleeps")
	while u.tick % Orbit.ROUND != 0:
		u.step()
	var a := Away._ship(u, 0, to, FIGHTER, ATTACK, 1)
	Away._ship(u, 1, to, PLATFORM)
	Away._attack(u, to, 0, 1)
	for i in Orbit.ROUND + 5:
		u.step()
	t.check(_hp(u, a) < 2400 and not u.asleep(to), "the fight wakes it: %d" % _hp(u, a))
	var at: Vector2i = u.good_spots(to, 0).back()
	F._do(u, Commands.space_land(0, int(a.id), at.x, at.y), 0)
	t.check(int(a.ph) == Ships.Ph.WAY and a.has("fled"), "told to come down: %s" % [a])
	var until: int = int(a.get("fled", 0)) / Orbit.FLED
	while u.tick < until - 100:
		u.step()
	var v = F._copy(u)
	t.check(v.space_hash() == u.space_hash() and F._hash(v) == F._hash(u), "the save keeps it")
	for w in [u, v]:
		var r: Dictionary = w.fleet.ship(int(a.id))
		while w.tick < until - 1:
			w.step()
		t.check(int(r.ph) == Ships.Ph.WAY and _hp(w, r) < 2400, "still up there: %s" % [r])
		for i in 2:
			w.step()
		t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == to and not w.asleep(to), "down when its time is over: %s" % [r])
	t.check(v.space_hash() == u.space_hash() and F._hash(v) == F._hash(u), "and both are the same game")

## Told to land before the first shot = never in a fight, and with his only fighter the attack is called off.
func test_orbit_landing_in_the_warning(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	_even(u)
	var a := Away._ship(u, 1, 0, FIGHTER)
	Away._ship(u, 0, 0, PLATFORM)
	t.check(_task(u, 1, [a], ATTACK, 0) == "", "he attacks")
	_ticks(u, Orbit.WARN - 2 * Orbit.ROUND)
	_down(u, a, u.good_spots(0, 1).back())
	t.check(int(a.ph) == Ships.Ph.WAY and not a.has("fled") and u.orbit.rows.is_empty(), "nothing is left of it: %s, %s" % [a, u.orbit.rows])

## Standing by for a moment is no way out of the fire: the attack runs on without a new warning, so the others shoot on as well.
func test_orbit_stand_by_and_attack_again(t) -> void:
	var g := _pulled(false)
	var u = g[0]
	var a: Dictionary = g[2]
	var was := [_hp(u, a), _hp(u, g[4])]
	for i in 3:
		t.check(_task(u, 1, [a], STAND) == "", "stand by")
		_ticks(u, Orbit.ROUND)
		t.check(_task(u, 1, [a], ATTACK, 0) == "" and int(u.orbit.rows[0].warn) == 0, "and attack again, no new warning")
		_ticks(u, Orbit.ROUND)
	t.check(_hp(u, a) == was[0] - 6 * g[5], "hit in all 6 rounds: %d after %d" % [_hp(u, a), was[0]])
	t.check(_hp(u, g[4]) < was[1], "and it shoots in those in which it attacks")

## His last fighter goes: the ships that only helped stop too, and are targets just as long.
func test_orbit_the_helpers_are_targets_too(t) -> void:
	for how in ["home", "a blockade instead"]:
		var g := _pulled(false)
		var u = g[0]
		var p := Away._ship(u, 1, g[1], PLATFORM, ATTACK, 0)
		p["hp"] = 1000
		if how == "home":
			F._do(u, Commands.orbit_go(0, int(g[2].id), 0), 1)
		else:
			_task(u, 1, [g[2]], BLOCK, 0)
		t.check(int(p.task) == STAND and int(g[2].task) == STAND, "%s: both stop" % how)
		var c := _hp(u, g[4])
		_ticks(u, Orbit.LEAVE)
		t.check(_hp(u, p) < 1000 and _hp(u, g[4]) == c, "%s: the platform is hit and hits nobody: %d" % [how, _hp(u, p)])
		t.check(int(u.orbit.rows[0].rest) == u.tick + Orbit.REST, "%s: then the rest: %s" % [how, u.orbit.rows])

## Sky launchers shoot at them as well.
func test_orbit_launchers_shoot_at_who_leaves(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var sky := Guns.new()
	sky.n = 2
	u.bodies[to].defences = sky
	while u.tick % 300 != 0:
		u.home.tick += 1
	u.bodies[to].tick = u.tick + Orbit.ROUND        # they have just shot
	Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var cargo := Away._ship(u, 1, to, TRANSPORT, ATTACK, 0)
	Away._attack(u, to, 1, 0)
	_ticks(u, Orbit.ROUND)
	F._do(u, Commands.orbit_go(0, int(cargo.id), 0), 1)
	for i in 9:
		u.bodies[to].tick += Orbit.ROUND
		_ticks(u, Orbit.ROUND)
	t.check(int(cargo.task) == STAND and _hp(u, cargo) == 5000 - 2 * Orbit.SKY_DMG, "both shots at the transport that leaves: %d" % _hp(u, cargo))

## Stood by for a moment and at it again, it is one target and not two: a launcher does not waste its shot on a ship that is lost.
func test_orbit_back_at_it_is_one_target(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	var sky := Guns.new()
	sky.n = 2
	u.bodies[to].defences = sky
	while u.tick % 300 != 0:
		u.home.tick += 1
	u.bodies[to].tick = u.tick + Orbit.ROUND        # they have just shot
	Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var weak := Away._ship(u, 1, to, TRANSPORT, ATTACK, 0)
	weak["hp"] = Orbit.SKY_DMG - 1
	var other := Away._ship(u, 1, to, TRANSPORT, ATTACK, 0)
	Away._attack(u, to, 1, 0)
	_ticks(u, Orbit.ROUND)
	t.check(_task(u, 1, [weak], STAND) == "" and _task(u, 1, [weak], ATTACK, 0) == "" and weak.has("fled"), "stand by, and attack again: %s" % [weak])
	for i in 9:
		u.bodies[to].tick += Orbit.ROUND
		_ticks(u, Orbit.ROUND)
	t.check(u.fleet.ship(int(weak.id)).is_empty(), "the first shot is the end of the weak one")
	t.check(_hp(u, other) == 5000 - Orbit.SKY_DMG, "the second hits the other one: %d" % _hp(u, other))

## Called off before the first shot = never in a fight, also when the others start a moment later.
func test_orbit_pulled_out_in_the_warning_is_safe(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	_even(u)
	var a := Away._ship(u, 1, g[1], FIGHTER)
	var b := Away._ship(u, 1, g[1], FIGHTER)
	Away._ship(u, 0, g[1], PLATFORM)
	a["hp"] = 2000
	_task(u, 1, [a, b], ATTACK, 0)
	_ticks(u, Orbit.WARN - 2 * Orbit.ROUND)
	_task(u, 1, [a], STAND)
	_ticks(u, 5 * Orbit.ROUND)
	t.check(_hp(u, a) == 2000 and _hp(u, b) < 2400, "only the one that attacks is hit: %d, %d" % [_hp(u, a), _hp(u, b)])

## Out of one attack into another and out of that: both may shoot at it.
func test_orbit_pulled_out_of_two_attacks(t) -> void:
	var g := _pulled(false)
	var u = g[0]
	Away._ship(u, 1, g[1], FIGHTER, ATTACK, 2)
	Away._ship(u, 2, g[1], PLATFORM)
	Away._attack(u, g[1], 1, 2)
	var was := _hp(u, g[2])
	_task(u, 1, [g[2]], ATTACK, 2)
	_task(u, 1, [g[2]], STAND)
	_ticks(u, Orbit.ROUND)
	t.check(absi(was - 2 * g[5] - _hp(u, g[2])) <= 1, "two platforms hit it: %d after %d" % [_hp(u, g[2]), was])

## It ends at once when the ship comes down, is lost, or one of the two leaves the game.
func test_orbit_pulled_out_then_gone(t) -> void:
	for how in ["down", "lost", "attacker leaves", "defender leaves"]:
		var g := _pulled(false, 0 if how == "down" else -1)   # (an empty ship comes down only where he has a town: over home)
		var u = g[0]
		var a: Dictionary = g[2]
		_task(u, 1, [a], STAND)
		_ticks(u, Orbit.ROUND)
		var pid := 1 if how == "attacker leaves" else 0
		match how:
			"down":
				_down(u, a, u.good_spots(g[1], 1).back())
				_ticks(u, Orbit.LEAVE - Orbit.ROUND - 1)
				u.home.tick += 1                            # its time is over: it lands before the ships shoot again
				Orbit.Flights.fly(u)
				t.check(int(a.ph) == Ships.Ph.LOADING and int(a.from) == g[1], "it stands on the ground: %s" % [a])
			"lost":
				a["hp"] = 1
			_:
				Away._leave(u, pid)
				t.check(int(u.orbit.rows[0].rest) == u.tick + Orbit.REST, "%s: no ship is left in it, the rest begins: %s" % [how, u.orbit.rows])
		t.check(how == "lost" or not a.has("fled"), "%s: no target any more: %s" % [how, a])
		var was := _hp(u, a)
		_ticks(u, 2 * Orbit.ROUND)
		if pid == 1 or how == "defender leaves":
			Away._back(u, pid)
		_ticks(u, 2 * Orbit.ROUND)
		t.check(_hp(u, a) == (0 if how == "lost" else was), "%s: not hit again: %d" % [how, _hp(u, a)])
		t.check(u.orbit.rows.size() == 1 and int(u.orbit.rows[0].rest) > 0, "%s: the rest runs: %s" % [how, u.orbit.rows])
	for pid in 2:                                   # and when another ship is still at it
		var g := _pulled()
		var u = g[0]
		_task(u, 1, [g[2]], STAND)
		Away._leave(u, pid)
		t.check(not g[2].has("fled") and int(u.orbit.rows[0].off) > 0, "%d leaves: the attack waits for him, the ship is out of it" % pid)

## Saved while it leaves: the loaded game goes on just the same.
func test_orbit_pulled_out_and_saved(t) -> void:
	var g := _pulled(false)
	var u = g[0]
	_task(u, 1, [g[2]], STAND)
	_ticks(u, 2 * Orbit.ROUND)
	var v = F._copy(u)
	t.check(v.space_hash() == u.space_hash(), "the save keeps it")
	var was := _hp(v, g[2])
	for w in [u, v]:
		_ticks(w, Orbit.ROUND)
	t.check(_hp(v, g[2]) == was - g[5] and v.space_hash() == u.space_hash(), "hit in the loaded game too: %d after %d" % [_hp(v, g[2]), was])
	for w in [u, v]:
		_ticks(w, Orbit.LEAVE)
	t.check(v.space_hash() == u.space_hash() and int(v.orbit.rows[0].rest) > 0, "and over at the same time")
	for wrong in [5, -64, 640]:
		t.check(Frame._broken(u, func(sp): sp.fleet.rows[0]["fled"] = wrong) != "", "a save with %d there is refused" % wrong)

# --- Three players ------------------------------------------------------------------------------------------------------

## Sam and Mia both attack player 0, and Sam blocks Mia. [u, planet, Sam's fighter, Mia's fighter, player 0's platform]
static func _three() -> Array:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	u.home.add_player("Mia", "", 2)
	for s in u.bodies.values():
		Away._open(s)
	_even(u)
	var a := Away._ship(u, 1, to, FIGHTER, ATTACK, 0)
	var b := Away._ship(u, 2, to, FIGHTER, ATTACK, 0)
	var c := Away._ship(u, 0, to, PLATFORM)
	Away._attack(u, to, 1, 0)
	Away._attack(u, to, 2, 0)
	return [u, to, a, b, c]

## The time of rest stops new attacks and blockades, whoever wants them. A fight of somebody else that runs goes on.
func test_orbit_rest_stops_only_what_is_new(t) -> void:
	var g := _three()
	var u = g[0]
	var to: int = g[1]
	_task(u, 1, [g[2]], STAND)
	_ticks(u, Orbit.LEAVE)
	t.check(u.orbit.rows.map(func(r): return int(r.rest) > 0) == [true, false], "Sam's attack is over, Mia's is not: %s" % [u.orbit.rows])
	var was := _hp(u, g[4])
	_ticks(u, 2 * Orbit.ROUND)
	t.check(_hp(u, g[4]) < was, "hers goes on")
	var more := Away._ship(u, 2, to, FIGHTER)
	t.check(_task(u, 2, [more], ATTACK, 0) == "" and int(more.task) == ATTACK, "and one more ship of hers may join")
	t.check(_task(u, 1, [g[2]], ATTACK, 0) == Orbit.E_REST and _task(u, 1, [g[2]], BLOCK, 0) == Orbit.E_REST, "Sam may start nothing")
	t.check(_task(u, 2, [more], BLOCK, 0) == Orbit.E_REST, "nor she anything new")
	_task(u, 2, [g[3], more], STAND)
	_ticks(u, Orbit.LEAVE)
	t.check(_task(u, 2, [more], ATTACK, 0) == Orbit.E_REST, "and once hers is over, not again")
	t.check(Orbit.E_REST.contains("No new attack for 10 minutes"), "the words: %s" % Orbit.E_REST)

## Somebody is removed from the game for good: nothing of what goes on may name him any more. Only the rest he left behind stays.
func test_orbit_a_removed_player_leaves_nothing(t) -> void:
	var g := _three()
	var u = g[0]
	var to: int = g[1]
	var hers := Away._ship(u, 2, to, FIGHTER, BLOCK, 1)
	u.orbit.rows.append(Frame._row(to, 2, 1, u.tick + 5000))
	var men := Away._laden(Away._ship(u, 1, to, TRANSPORT, ATTACK, 0))
	u.orbit.falls.append({"ship": int(men.id), "body": to, "x": 5, "y": 5, "t": u.tick + 100})
	u.orbit.marks.append({"body": to, "by": 1, "foe": 0, "x": 41, "y": 20, "t": u.tick + 80})
	u.orbit.marks.append({"body": to, "by": 2, "foe": 0, "x": 42, "y": 20, "t": u.tick + 80})
	F._do(u, Commands.towns_home(0, 1), -1)
	t.check(u.orbit.rows.map(func(r): return [r.by, r.foe, int(r.rest) > 0]) == [[1, 0, true], [2, 0, false]], "Mia's attack on player 0 is left, and his rest after Sam's: %s" % [u.orbit.rows])
	t.check(u.orbit.falls.is_empty() and Manifest.soldiers_in(men.load) == 2, "his soldiers are aboard again")
	t.check(u.orbit.marks.map(func(m): return int(m.by)) == [2], "his shot is gone, hers is not: %s" % [u.orbit.marks])
	for r: Dictionary in [g[2], men, hers]:
		t.check(int(r.task) == STAND and int(r.foe) == -1, "ship %d of %d stands by" % [r.id, r.pid])
	t.check(int(g[3].task) == ATTACK and int(g[3].foe) == 0, "Mia's own attack is as it was")

## Whatever ends an attack that has begun, the defender has his 10 minutes, from anybody. Called off in its first warning, none.
func test_orbit_every_end_gives_rest(t) -> void:
	for how in ["a blockade instead", "the attacker is removed", "removed while it rests", "pulled out after he was back", "PvP is off", "gone for long",
			"called off in the warning", "a blockade instead, in the warning"]:
		var g := Away._war(true)
		var u = g[0]
		var to: int = g[1]
		u.home.add_player("Mia", "", 2)
		for s in u.bodies.values():
			Away._open(s)
		_even(u)
		var a := Away._ship(u, 1, to, FIGHTER)
		var b := Away._ship(u, 1, to, FIGHTER)
		Away._ship(u, 0, to, PLATFORM)
		var hers := Away._ship(u, 2, to, FIGHTER)
		_task(u, 1, [a, b], ATTACK, 0)
		var early: bool = how.contains("warning")
		_ticks(u, 300 if early else Orbit.WARN + Orbit.ROUND)
		var t0: int = u.tick
		match how:
			"a blockade instead", "a blockade instead, in the warning":
				_task(u, 1, [a], BLOCK, 0)
				if not early:
					_ticks(u, Orbit.LEAVE)
					t0 = u.tick
			"the attacker is removed":
				F._do(u, Commands.towns_home(0, 1), -1)
			"removed while it rests":
				_task(u, 1, [a, b], STAND)
				_ticks(u, Orbit.LEAVE)
				t0 = u.tick
				F._do(u, Commands.towns_home(0, 1), -1)
			"pulled out after he was back":
				Away._leave(u, 1)
				_ticks(u, 60)
				Away._back(u, 1)
				_ticks(u, 60)
				t.check(int(u.orbit.rows[0].warn) > 0, "the quiet time runs")
				t0 = u.tick
				_task(u, 1, [a, b], STAND)
			"PvP is off":
				u.home.relations.pvp_setting = false
				_ticks(u, Orbit.ROUND)
				u.home.relations.pvp_setting = true
			"gone for long":
				Away._leave(u, 1)
				_ticks(u, Orbit.BACK_WITHIN + 2 * Orbit.ROUND, Orbit.ROUND)
				t0 = u.tick - 2 * Orbit.ROUND
			"called off in the warning":
				_task(u, 1, [a, b], STAND)
		var rows: Array = u.orbit.rows
		if early:
			t.check(not rows.any(func(r): return int(r.rest) > 0), "%s: no rest: %s" % [how, rows])
			t.check(rows.is_empty() or (rows.size() == 1 and int(rows[0].warn) == t0 + Orbit.WARN and int(b.task) == BLOCK), "%s: a new warning or nothing: %s" % [how, rows])
			continue
		t.check(rows.size() == 1 and int(rows[0].rest) >= t0 + Orbit.REST and int(rows[0].rest) <= t0 + Orbit.REST + 3 * Orbit.ROUND, "%s: 10 minutes of rest: %s" % [how, rows])
		t.check(int(a.task) == STAND and int(b.task) == STAND, "%s: his ships stand by" % how)
		t.check(_task(u, 2, [hers], ATTACK, 0) == Orbit.E_REST and _task(u, 2, [hers], BLOCK, 0) == Orbit.E_REST, "%s: nobody else starts now" % how)
		t.check(Frame._broken(u, func(_sp): pass) == "", "%s: the save is good" % how)

## Going twice, the second time while it is quiet, does not give the attack its full 10 minutes back.
func test_orbit_leaving_twice_keeps_the_time(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	for s in u.bodies.values():
		Away._open(s)
	_even(u)
	var a := Away._ship(u, 1, to, FIGHTER)
	Away._ship(u, 0, to, PLATFORM)
	_task(u, 1, [a], ATTACK, 0)
	_ticks(u, Orbit.WARN + 2 * Orbit.ROUND)
	var left := []
	for i in 2:
		Away._leave(u, 1)
		_ticks(u, 60)
		Away._back(u, 1)
		_ticks(u, 60)
		left.append(int(u.orbit.rows[0].end) - int(u.orbit.rows[0].warn))
	t.check(int(u.orbit.rows[0].warn) > 0 and left[0] < Orbit.ATTACK_MAX and left[1] == left[0], "time left after the first and the second time: %s" % [left])

## A new town is safe from a blockade as from an attack, and also while its planet sleeps. Nobody wakes the planet to ask.
func test_orbit_a_new_town_is_not_closed_in(t) -> void:
	for asleep in [false, true]:
		for fresh in [false, true]:
			var g := Away._war(not asleep)
			var u = g[0]
			var to: int = g[1]
			var what := "%s town, planet %s" % ["new" if fresh else "old", "asleep" if asleep else "awake"]
			if fresh:
				u.bodies[to].relations.cols[Away.Relations.K_PROT_UNTIL] = u.bodies[to].tick + 100000
			if asleep:
				Away._sleep(u, to)
			t.check(u.asleep(to) == asleep, what)
			var a := Away._ship(u, 1, to, FIGHTER)
			for task in [BLOCK, ATTACK]:
				var no: String = u.orbit_why(1, Commands.orbit_task(0, [int(a.id)], task, 0))
				t.check(no == (Orbit.E_NEW if fresh else ""), "%s: order %d: '%s'" % [what, task, no])
			a.merge({"task": BLOCK, "foe": 0}, true)
			u.orbit.rows.append(Frame._row(to, 1, 0))
			if asleep:
				R._steps(u, 5 * Orbit.ROUND)
				t.check(u.asleep(to) and u.orbit.rows.size() == 1, "%s: it sleeps on" % what)
				var v = F._copy(u)
				t.check(v.space_hash() == u.space_hash(), "%s: the save keeps it" % what)
				t.check(Orbit.blocked(v, _waits(v, to)) == not fresh, "%s: loaded, the ship is %s" % [what, "free" if fresh else "stopped"])
			t.check(Orbit.blocked(u, _waits(u, to)) == not fresh, "%s: the ship is %s" % [what, "free" if fresh else "stopped"])

## A save from before a sleeping planet's row said who is new there can't tell: everybody with a town there counts as new
## until the planet has woken once. A save that says "nobody" is believed.
func test_orbit_an_older_save_does_not_know_who_is_new(t) -> void:
	var g := Away._war(false)
	var u = g[0]
	var to: int = g[1]
	Away._sleep(u, to)
	var a := Away._ship(u, 1, to, FIGHTER)
	var fire := Commands.orbit_task(0, [int(a.id)], ATTACK, 0)
	t.check(u.asleep(to) and u.orbit_why(1, fire) == "", "setup: an old town on a planet that sleeps: '%s'" % u.orbit_why(1, fire))
	for older in [false, true]:
		var d: Dictionary = JSON.parse_string(Frame.SaveSystem.to_json(u, 1))
		var row: Dictionary = d.sim.space.naps[0][1]
		t.check(row.has("new") and (row["new"] as Array).is_empty(), "the save says that nobody is new there")
		if older:
			row.erase("new")
		var v = u.get_script().new()
		var err: String = Frame.SaveSystem.from_json(JSON.stringify(d), v)
		t.check(err == "" and v.asleep(to), "%s save loads, and it still sleeps: '%s'" % ["older" if older else "new", err])
		if err != "":
			continue
		var no: String = v.orbit_why(1, fire)
		t.check(no == (Orbit.E_NEW if older else ""), "%s save: '%s'" % ["older" if older else "new", no])
		var w = F._copy(v)
		t.check(w.space_hash() == v.space_hash() and w.orbit_why(1, fire) == no, "and the next save keeps that")
		t.check(v.open_body(to) != null, "it wakes")
		t.check(v.orbit_why(1, fire) == "", "awake it knows: '%s'" % v.orbit_why(1, fire))

## Counts how often somebody looks for one ship through the whole fleet.
class Asked extends "res://sim/space/ship.gd":
	var asked := 0
	func ship(id: int) -> Dictionary:
		asked += 1
		return super(id)

func test_orbit_falls_do_not_search_the_fleet(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var fleet := Asked.new()
	fleet.rows = u.fleet.rows
	fleet.next_id = u.fleet.next_id
	u.fleet = fleet
	var men := [0, 1, 2].map(func(_i): return Away._laden(Away._ship(u, 1, to, TRANSPORT)))
	for r: Dictionary in men:
		u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 5, "y": 5, "t": u.tick + 40})
	fleet.asked = 0
	_ticks(u, 20)
	t.check(fleet.asked == 0 and u.orbit.falls.size() == 3, "20 ticks with 3 falls: %d looks through the fleet" % fleet.asked)
	u.fleet.rows.erase(men[1])
	_ticks(u, 1)
	t.check(u.orbit.falls.map(func(f): return int(f.ship)) == [int(men[0].id), int(men[2].id)], "a lost ship's fall goes in the same tick")
	_ticks(u, 20)
	t.check(u.orbit.falls.is_empty(), "the others are down")

## An order up may name the ship that stands on the ground, not its pad (lane O2 wakes the planet for it).
func test_orbit_join_up_by_its_number(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	F._rocket(u)
	var id: int = u.fleet.add(0, TRANSPORT, u.HOME, u.tick)
	var up := Commands.orbit_go(0, id, to)
	t.check(u.orbit_why(0, up) == Orbit.Flights.up_error(u, 0, up), "flights.gd decides: '%s'" % u.orbit_why(0, up))
	t.check(u.orbit_why(1, up) == Orbit.E_NOT_YOURS, "not with somebody else's ship")

## The same for a ship that landed on ANOTHER player's planet: Sam's stands in the open there, on its own fuel, and he has no town.
func test_orbit_join_up_from_somebody_elses_planet(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var p = u.bodies[to].player(1)
	t.check(p == null or p.colony == null, "Sam has no town there")
	var id: int = u.fleet.add(1, TRANSPORT, to, u.tick)
	var r: Dictionary = u.fleet.ship(id)
	r.merge({"pad": -id, "fuel": 1}, true)
	var up := Commands.orbit_go(0, id, to)
	t.check(u.orbit_why(0, up) == Orbit.E_NOT_YOURS, "the one who lives there can't order it: '%s'" % u.orbit_why(0, up))
	var no := _direct(u, 1, up.duplicate())
	t.check(no == "" and int(r.ph) == Ships.Ph.WAY and int(r.to) == to and r.has("stay"), "up it goes, over that planet: '%s' %s" % [no, r])

## The two halves together: Sam's two soldiers stand on the ground, and his ship has room for one. Exactly
## one comes aboard, the other stays; nobody is lost and nobody is there twice.
func test_orbit_join_pickup(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var ship := Away._ship(u, 1, to, TRANSPORT)
	var spot := NC._land(s, u.home.colony.home, 60)
	var lift := Commands.orbit_lift(0, int(ship.id), spot.x, spot.y)
	t.check(u.orbit_why(1, lift) == Orbit.E_NONE_DOWN, "nobody is down yet")
	var no := Drops.land(s, 1, 0, [Away._squad(2)], spot, {"name": "Sam", "civ": "", "color": 1})
	t.check(no == "" and s.drops.rows.size() == 1 and s.drops.rows[0].men.size() == 2, "two are down: '%s'" % no)
	ship.load = {"squads": [Away._squad(Manifest.MAX_SOLDIERS)]}
	t.check(_direct(u, 1, lift.duplicate()) != "" and Manifest.soldiers_in(ship.load) == Manifest.MAX_SOLDIERS and s.drops.rows[0].men.size() == 2, "a full ship takes nobody")
	t.check(_direct(u, 0, lift.duplicate()) == Orbit.E_NOT_YOURS, "not with somebody else's ship")
	ship.load = {"squads": [Away._squad(Manifest.MAX_SOLDIERS - 1)]}
	no = _direct(u, 1, lift.duplicate())
	t.check(no == "" and Manifest.soldiers_in(ship.load) == Manifest.MAX_SOLDIERS and s.drops.rows[0].men.size() == 1, "room for one: one comes, one stays: '%s', %d aboard" % [no, Manifest.soldiers_in(ship.load)])
	var next := Away._ship(u, 1, to, TRANSPORT)
	no = _direct(u, 1, Commands.orbit_lift(0, int(next.id), spot.x, spot.y))
	t.check(no == "" and Manifest.soldiers_in(next.load) == 1 and s.drops.is_empty(), "the next ship takes the other: '%s'" % no)
	t.check(_direct(u, 1, Commands.orbit_lift(0, int(next.id), spot.x, spot.y)) == Orbit.E_NONE_DOWN, "then nobody is down there")

## The last man of his first landing falls in the turn his order is on its way. The men of his second landing stay where they
## are: he did not send for them.
func test_orbit_picks_up_whom_he_named(t) -> void:
	for falls in [false, true]:
		var g := Away._war(true)
		var u = g[0]
		var s = u.bodies[g[1]]
		var ship := Away._ship(u, 1, g[1], TRANSPORT)
		var spots := [NC._land(s, u.home.colony.home, 60)]
		for dx in range(80, 400, 20):               # far enough away that no man of the second stands by the first
			var far := NC._land(s, u.home.colony.home, dx)
			if spots.size() == 1 and far.x >= 0 and Defs.tile_dist(spots[0], far) > 3 * Drops.LIFT_NEAR:
				spots.append(far)
				break
		t.check(spots.size() == 2, "two places to land: %s" % [spots])
		for at: Vector2i in spots:
			t.check(Drops.land(s, 1, 0, [Away._squad(1)], at, {"name": "Sam", "civ": "", "color": 1}) == "", "one is down at %s" % at)
		var lift := Commands.orbit_lift(0, int(ship.id), spots[0].x, spots[0].y)
		t.check(s.drops.rows.size() == 2 and u.orbit_why(1, lift) == "", "he may call the first one: '%s'" % u.orbit_why(1, lift))
		if falls:
			s.army.kill(s.drops.rows[0].men.keys()[0])
			for i in 90:
				if s.drops.rows.size() == 2:
					s.step()
			t.check(s.drops.rows.size() == 1, "the first landing is gone: %s" % [s.drops.rows])
		var no := _direct(u, 1, lift.duplicate())
		t.check(no == (Orbit.E_NONE_DOWN if falls else "") and Manifest.soldiers_in(ship.load) == int(not falls), "%s: '%s', %d aboard" % [falls, no, Manifest.soldiers_in(ship.load)])
		t.check(s.drops.rows.size() == 1 and int(s.drops.rows[0].x) == posmod(spots[1].x, Defs.WORLD_W) and s.drops.rows[0].men.size() == 1, "the second one's man stays: %s" % [s.drops.rows])

func test_orbit_lists_stay_in_order(t) -> void:
	var list: Array = []
	for e in [[2, 1], [0, 3], [2, 0], [1, 5], [0, 0]]:
		Orbit._add(list, {"a": e[0], "b": e[1]}, ["a", "b"])
	t.check(list.map(func(e): return [e.a, e.b]) == [[0, 0], [0, 3], [1, 5], [2, 0], [2, 1]], "sorted: %s" % [list])

# --- Many fights --------------------------------------------------------------------------------------------------------

## 2,000 fights by chance between three players, with orders in the middle of them. No ship may appear or vanish, none has
## health it can't have: each one there at the start is alive or was told to be lost, once. The number at the end is the same on every machine (it was printed by a Linux run).
const FIGHTS := 2000
const FIGHTS_HASH := 1287915102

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
		var start: Array = u.fleet.rows.map(func(r): return int(r.id))
		var alive := start.duplicate()
		var gone: Array = []
		var told := 0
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
			for r: Dictionary in u.orbit.rows:      # not ten minutes each time
				var less := maxi(0, int(r.warn) - u.tick - 60)
				r.warn = int(r.warn) - less
				r.end = int(r.end) - (less if int(r.end) > 0 else 0)
			for round in rng.randi_range(1, 30):
				_ticks(u, 30, 30)
				var now: Array = u.fleet.rows.map(func(r): return int(r.id))
				gone.append_array(alive.filter(func(id): return not id in now))
				alive = now
				told += _said(u, "lost a ship over")
				for s in u.bodies.values():
					s.events.clear()
					s.event_to.clear()
		lost += gone.size()
		var all := alive + gone
		all.sort()
		if all != start or told != gone.size() * 3 or u.fleet.rows.any(func(r): return Orbit.health(r) < 1 or Orbit.health(r) > Ships.HP_MAX[int(r.kind)]):
			bad += 1
		if n % 100 == 0 and Frame._broken(u, func(_sp): pass) != "":
			bad += 1
		sum = ("%d %s %s" % [sum, u.fleet.rows.map(func(r): return [r.id, r.pid, r.ph, r.to, Orbit.health(r), r.get("task", 0), r.get("foe", -1)]),
			u.orbit.rows.map(func(r): return [r.by, r.foe, int(r.warn) > 0, int(r.rest) > 0])]).hash()
	print("orbit fights: %d, ships lost %d, hash %d" % [FIGHTS, lost, sum])
	t.check(bad == 0, "every ship is alive or was told to be lost, every save is good (%d are not)" % bad)
	t.check(lost > FIGHTS, "they were real fights: %d ships lost" % lost)
	t.check(sum == FIGHTS_HASH, "the same on every machine: %d" % sum)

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
		for m in range(1, 5):
			line += " | platform and %df %d-%d (%d)" % ([m] + _battle(u, to, n, m, true, 0))
		print(line)
	var hold := _battle(u, to, 3, 0, true, 2)
	t.check(hold[0] == 0 and hold[1] == 1, "a platform and 2 launchers hold 3 fighters: %s" % [hold])
	t.check(_battle(u, to, 4, 2, false, 0)[0] > 0 and _battle(u, to, 2, 4, false, 0)[0] == 0, "more ships win")

## The dearest round there is: 6 players, 8 ships and a platform each, everybody attacks the next one.
## 6 players, 8 ships each over one planet, 6 blockades, and 40 ships that wait to come down: what "who stops me" costs a tick.
## One pass asks once for each planet and player (blocked, `seen`), but never keeps an answer that a ship of the same pass changed:
## Sam's ship comes into orbit between two of mine and closes the way for the second one.
func test_orbit_closed_in_the_middle_of_a_pass(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	_even(u)
	u.orbit.rows.append(Frame._row(to, 1, 0))
	var ships := []
	for pid in [0, 1, 0, 1]:
		var r := _waits(u, to)
		r.pid = pid
		ships.append(r)
	ships[1].merge({"kind": FIGHTER, "task": BLOCK, "foe": 0, "stay": 1}, true)
	ships[2]["stay"] = 1
	ships[3]["stay"] = 1
	t.check(not Orbit.blocked(u, ships[0]), "the way is free")
	Orbit.Flights.fly(u)
	t.check(ships.map(func(r): return int(r.ph) == Ships.Ph.ORBIT) == [false, true, false, true], "Sam's two are up, my second one is stopped: %s" % [ships])
	var seen := {}
	for r: Dictionary in ships:
		t.check(Orbit.blocked(u, r, seen) == Orbit.blocked(u, r), "the same answer: %s" % [r])
	t.check(seen.size() == 1, "asked once for my two: %s" % [seen])

func test_orbit_bench_waiting(t) -> void:
	var g := Away._war(true)
	var u = g[0]
	var to: int = g[1]
	for i in range(2, 6):
		u.home.add_player("P%d" % i, "", i)
	for s in u.bodies.values():
		Away._open(s)
	_clear(u)
	_even(u)
	for i in 8:
		for pid in 6:
			Away._ship(u, pid, to, PLATFORM if i == 7 else FIGHTER, BLOCK, (pid + 1) % 6)
	for pid in 6:
		u.orbit.rows.append(Frame._row(to, pid, (pid + 1) % 6))
	var waits := []
	for i in 40:
		var r := _waits(u, to)
		r.pid = i % 6
		waits.append(r)
	var n := 0
	var t0 := Time.get_ticks_usec()
	for i in 300:
		for r: Dictionary in waits:
			n += int(Orbit.blocked(u, r))
	var asked := (Time.get_ticks_usec() - t0) / 300.0
	t0 = Time.get_ticks_usec()
	for i in 300:
		Orbit.Flights.fly(u)
	var all := (Time.get_ticks_usec() - t0) / 300.0
	t0 = Time.get_ticks_usec()
	for i in 300:
		Away.Rest.called(u, to)
	var rest := (Time.get_ticks_usec() - t0) / 300.0
	print("orbit bench: 40 ships wait at 6 blockades: who stops them %.1f us, the flights %.1f us, is the planet needed %.1f us a tick" % [asked, all, rest])
	t.check(n == 300 * 40 and waits.all(func(r): return int(r.ph) == Ships.Ph.WAY), "all of them are held up: %d" % n)
	t.check(all * 2 < asked and rest * 2 < asked, "a pass looks once for each player, not for each ship: %.1f and %.1f of %.1f us" % [all, rest, asked])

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
	t0 = Time.get_ticks_usec()
	for i in 300:
		Orbit._index(u)
	print("orbit bench: of a round, looking through the fleet %.1f us" % ((Time.get_ticks_usec() - t0) / 300.0))
	t0 = Time.get_ticks_usec()
	for i in 3000:
		u.home.tick += 1
		if u.tick % Orbit.ROUND != 0:
			Orbit.tick(u)
	var quiet := (Time.get_ticks_usec() - t0) / 3000.0
	print("orbit bench: no ship up %.2f us a tick; a round of 48 ships and 6 platforms %.1f us; with the 29 ticks between two rounds %.1f us a tick" % [idle, spent / 300.0, quiet + spent / 300.0 / Orbit.ROUND])
	t.check(hit and u.fleet.rows.size() == 54, "they all fought, none was lost")
	t.check(spent / 300.0 < 1500.0, "nowhere near a frame: %.1f us" % (spent / 300.0))
