extends RefCounted
## Lane orbit-1: nobody is ever hurt while he is out of the game. The table of the plan (section 6), one row each: who is
## away, how long, and what he owned before and after. His ships' health, the goods and the soldiers aboard, and his towns,
## which must be exactly what they are in a twin game where nobody ever came to fight.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Relations = preload("res://sim/army/relations.gd")
const Ships = preload("res://sim/space/ship.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Drops = preload("res://sim/space/drops.gd")
const Rest = preload("res://sim/space/rest.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Frame = preload("res://tests/test_orbit_frame.gd")

const LONG := 20000                                 # ticks a player is away in the long rows: over 11 minutes

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Player 0 has towns at home and on the other planet, Sam (player 1) at home. War is on and no new town is sheltered.
static func _war(stay := false) -> Array:
	var g := R._away(stay)
	for s in g[0].bodies.values():
		_open(s)
	return g

static func _open(s) -> void:
	s.relations.armed_at = 0
	for pid in 6:
		s.relations.cols[pid * Relations.K_N + Relations.K_PROT_UNTIL] = 0
		s.relations.cols[pid * Relations.K_N + Relations.K_BACK_UNTIL] = 0

## A ship over planet `to` with a task.
static func _ship(u, pid: int, to: int, kind: int, task := 0, foe := -1) -> Dictionary:
	var r := Frame._up(u, pid, to, kind)
	r.merge({"stay": u.tick, "task": task, "foe": foe}, true)
	return r

## Two soldiers and some bread aboard.
static func _laden(r: Dictionary) -> Dictionary:
	r.load = {"goods": [[Defs.Res.BREAD, 40]], "squads": [_squad(2)]}
	return r

static var _real := {}                              # a full squad out of a small game of its own, made once

## A squad of n in a load. While nobody can land (lane O3 is not in yet) its men are only counted; then they are real ones.
static func _squad(n: int) -> Dictionary:
	if not Orbit._knows(Manifest, "squad_out"):
		return {"men": range(n).map(func(_i): return {}), "food": [], "lo": 0, "form": 0, "stance": 0}
	if _real.is_empty():
		var s = load("res://sim/sim.gd").new()
		s.new_game(4712)
		var h: Vector2i = s.colony.home
		var sq: int = Orbit._ask(load("res://tests/test_town_fight.gd"), "_troops", [s, Manifest.MAX_SOLDIERS, h.x + 8, h.y])[0]
		_real = Orbit._ask(Manifest, "squad_out", [s, sq, []])
		for u: int in s.army.squads.members[sq]:
			_real.men.append({"cls": 1, "ago": 100, "left": -1, "kit": [0, 1], "unit": Orbit._ask(Manifest, "unit_out", [s.army, u]), "who": {"a": {"id": 1}, "age": 9000}})
	var out := _real.duplicate(true)
	out.men = out.men.slice(0, n)
	return out

## Soldiers of player `pid` who came down from orbit on planet `to`.
static func _down(u, to: int, pid: int) -> int:
	if not u.bodies.has(to):
		return 0                                    # it fell asleep, and it would not with soldiers of a player in the game on it
	var drops = u.bodies[to].get("drops")
	var n := 0
	for row: Dictionary in (drops.rows if drops != null else []):
		n += row.men.size() if int(row.pid) == pid else 0
	return n

static func _attack(u, to: int, by: int, foe: int) -> void:
	u.orbit.rows.append(Frame._row(to, by, foe, 0, u.tick + Orbit.ATTACK_MAX))
	u.orbit.rows.sort_custom(func(a, b): return [a.body, a.by, a.foe] < [b.body, b.by, b.foe])

## Sam's three fighters attack player 0, who has a loaded transport and a fighter up there.
static func _duel(u, to: int) -> void:
	for i in 3:
		_ship(u, 1, to, Ships.Kind.FIGHTER, Orbit.Task.ATTACK, 0)
	_laden(_ship(u, 0, to, Ships.Kind.TRANSPORT))
	_ship(u, 0, to, Ships.Kind.FIGHTER)
	_attack(u, to, 1, 0)

## What player `pid` has in his ships: [ships, their health, soldiers, goods].
static func _up_there(u, pid: int) -> Array:
	var out := [0, 0, 0, 0]
	for r: Dictionary in u.fleet.rows:
		if int(r.pid) == pid:
			out[0] += 1
			out[1] += int(r.get("hp", Ships.HP_MAX[int(r.kind)]))
			out[2] += Manifest.soldiers_in(r.load)
			for g in r.load.get("goods", []):
				out[3] += int(g[1])
	return out

## His town on planet `id`, counted: people, soldiers with their health, goods.
static func _town(u, pid: int, id: int) -> Dictionary:
	var d := {}
	var p = u.bodies[id].player(pid)
	if p != null and p.colony != null:
		Census._town(d, u.bodies[id], p.colony, pid)
	return d

static func _leave(u, pid: int) -> void:
	F._do(u, Commands.player_offline(0, pid), -1)

static func _back(u, pid: int) -> void:
	F._do(u, Commands.player_online(0, pid), -1)

## Gone and back again before the ships shoot the next time: the quiet half minute comes all the same.
func test_orbit_away_and_back_between_two_shots(t) -> void:
	for pid in 2:
		for ticks in [0, 1, 5]:
			var g := _war()
			var u = g[0]
			_duel(u, g[1])
			R._steps(u, 60)
			while u.tick % Orbit.ROUND != 10:
				u.step()
			var was := [_up_there(u, 0), _up_there(u, 1)]
			var t0: int = u.tick
			_leave(u, pid)
			R._steps(u, ticks)
			_back(u, pid)
			while u.tick < t0 + Orbit.BACK_PAUSE:
				u.step()
			t.check([_up_there(u, 0), _up_there(u, 1)] == was, "%d gone for %d ticks: 30 quiet seconds" % [pid, ticks])
			R._steps(u, 4 * Orbit.ROUND)
			t.check(_up_there(u, 0)[1] < was[0][1], "then it goes on")

static func _steps(u, twin, n: int) -> void:
	R._steps(u, n)
	if twin != null:
		R._steps(twin, n)

# --- The table -------------------------------------------------------------------------------------------------------

## what    the row's name
## stage   what goes on over the planet, stage.call(u, planet)
## first   ticks before anybody leaves
## before  what must be so just before that, before.call(t, u, planet)
## gone    who leaves then, and for how many `ticks`
## safe    whose things must not change in that time (those who are gone, if it is not said)
## then    more to look at afterwards, then.call(t, u, planet)
static func _table() -> Array:
	return [
		{"what": "1 the attacker leaves for long", "stage": _duel, "first": 60, "gone": [1], "safe": [0, 1], "ticks": LONG, "then": _closed},
		{"what": "1 the attacker is back soon", "stage": _duel, "first": 60, "gone": [1], "safe": [0, 1], "ticks": 3000, "then": _goes_on.bind([1])},
		{"what": "2 the defender leaves for long", "stage": _duel, "first": 60, "gone": [0], "safe": [0, 1], "ticks": LONG, "then": _new_warning},
		{"what": "2 the defender is back soon", "stage": _duel, "first": 60, "gone": [0], "safe": [0, 1], "ticks": 3000, "then": _goes_on.bind([0])},
		{"what": "2 the defender leaves with a shot and soldiers in the air", "stage": _in_the_air, "first": 1, "gone": [0], "safe": [0],
			"ticks": 200, "then": _nothing_in_the_air},
		{"what": "2 the defender's stopped ship may land", "stage": _stopped, "first": 0, "gone": [0], "ticks": 0, "before": _is_stopped, "then": _not_stopped},
		{"what": "3 the defender is on another planet", "stage": _asleep_warning, "first": 0, "gone": [], "safe": [0, 1], "ticks": 870, "then": _woken},
		{"what": "4 the defender is aboard a ship on its way", "stage": _aboard, "first": 0, "gone": [], "ticks": 60, "then": _only_there},
		{"what": "5 both leave", "stage": _duel, "first": 60, "gone": [0, 1], "ticks": 3000, "then": _one_alone},
		{"what": "6 a blockade over a sleeping planet", "stage": _quiet, "first": 0, "gone": [], "safe": [0, 1], "ticks": 300, "then": _still_asleep},
		{"what": "7 the server starts again", "stage": _duel, "first": 60, "gone": [0, 1], "ticks": 1, "then": _loaded},
		{"what": "8 PvP is switched off", "stage": _peace, "first": 0, "gone": [], "safe": [0, 1], "ticks": 300, "then": _no_row},
		{"what": "9 somebody else's town and ships", "stage": _third, "first": 0, "gone": [], "safe": [2], "ticks": 300, "then": _duel_went_on},
	]

func test_orbit_away_nobody_is_hurt_while_he_is_gone(t) -> void:
	var done := 0
	for row: Dictionary in _table():
		done += _play(t, row)
	t.check(done == _table().size(), "every row of the table ran to its end: %d of %d" % [done, _table().size()])

static func _play(t, row: Dictionary) -> int:
	var g := _war()
	var u = g[0]
	var to: int = g[1]
	var twin = F._copy(u) if not row.gone.is_empty() else null
	row.stage.call(u, to)
	var whole := _up_there(u, 0)
	_steps(u, twin, row.first)
	if row.first >= 60:
		t.check(_up_there(u, 0)[1] < whole[1], "%s: the fight was real (%s, %s)" % [row.what, whole, _up_there(u, 0)])
	if row.has("before"):
		row.before.call(t, u, to)
	for pid: int in row.gone:
		_leave(u, pid)
		_leave(twin, pid)
	var safe: Array = row.get("safe", row.gone)
	var was := safe.map(func(pid): return _up_there(u, pid))
	_steps(u, twin, row.ticks)
	var now := safe.map(func(pid): return _up_there(u, pid))
	t.check(was == now, "%s: the ships of %s stay as they were, %s then %s" % [row.what, safe, was, now])
	for pid: int in row.gone:
		for id: int in u.ids:
			if twin.bodies.has(id):
				var d := Census.diff(_town(twin, pid, id), _town(u, pid, id))
				t.check(d.is_empty(), "%s: the town of %d on planet %d is what it is without a fight: %s" % [row.what, pid, id, d])
	row.then.call(t, u, to)
	return 1

# --- What goes on ----------------------------------------------------------------------------------------------------

static func _in_the_air(u, to: int) -> void:
	var r := _laden(_ship(u, 1, to, Ships.Kind.TRANSPORT, 0, 0))
	_attack(u, to, 1, 0)
	u.orbit.falls.append({"ship": int(r.id), "body": to, "x": 40, "y": 20, "t": u.tick + 100})
	u.orbit.marks.append({"body": to, "by": 1, "foe": 0, "x": 41, "y": 20, "t": u.tick + 80})

static func _stopped(u, to: int) -> void:
	_ship(u, 1, to, Ships.Kind.FIGHTER, Orbit.Task.BLOCK, 0)
	u.orbit.rows.append(Frame._row(to, 1, 0))
	_waiting(u, to)

## A transport of player 0 has just come to planet `to` and wants to land.
static func _waiting(u, to: int) -> Dictionary:
	var r: Dictionary = u.fleet.ship(u.fleet.add(0, Ships.Kind.TRANSPORT, u.HOME, u.tick))
	r.merge({"to": to, "ph": Ships.Ph.WAY, "t1": u.tick}, true)
	return r

static func _sleep(u, to: int) -> void:
	for i in 5 * Rest.LOOK:
		if not u.asleep(to):
			u.step()

static func _asleep_warning(u, to: int) -> void:
	_sleep(u, to)
	_duel(u, to)
	u.orbit.rows[0].warn = u.tick + 900
	u.orbit.rows[0].end += 900

static func _quiet(u, to: int) -> void:
	_sleep(u, to)
	_ship(u, 1, to, Ships.Kind.FIGHTER, Orbit.Task.BLOCK, 0)
	_ship(u, 0, to, Ships.Kind.TRANSPORT)
	u.orbit.rows.append(Frame._row(to, 1, 0))

## Player 0 flies with goods aboard, and one ship of his is over the planet where Sam attacks him.
static func _aboard(u, to: int) -> void:
	_duel(u, to)
	var r := _laden(_ship(u, 0, to, Ships.Kind.TRANSPORT))
	u.fleet.launch(int(r.id), u.HOME, u.tick, 3600)
	u.set_where(0, -int(r.id))

static func _peace(u, to: int) -> void:
	_duel(u, to)
	u.home.relations.pvp_setting = false

static func _third(u, to: int) -> void:
	u.home.add_player("Mia", "", 2)
	for s in u.bodies.values():
		_open(s)
	_duel(u, to)
	_laden(_ship(u, 2, to, Ships.Kind.TRANSPORT))
	_ship(u, 2, to, Ships.Kind.FIGHTER)

# --- What there is to see afterwards ---------------------------------------------------------------------------------

static func _only_rest(u) -> bool:
	return u.orbit.rows.size() == 1 and int(u.orbit.rows[0].rest) > 0

static func _closed(t, u, _to: int) -> void:
	t.check(_only_rest(u), "the attack is over, he has his rest: %s" % [u.orbit.rows])
	_back(u, 1)
	var was := _up_there(u, 0)
	R._steps(u, 300)
	t.check(_only_rest(u) and _up_there(u, 0) == was, "and does not start by itself when he is back")
	t.check(u.fleet.rows.all(func(r): return int(r.get("task", 0)) != Orbit.Task.ATTACK), "his ships only stand by")

## Back within 5 minutes: 30 quiet seconds, then the same fight.
static func _goes_on(t, u, _to: int, who: Array) -> void:
	for pid: int in who:
		_back(u, pid)
	var was := _up_there(u, 0)
	R._steps(u, Orbit.BACK_PAUSE - Orbit.ROUND)
	t.check(_up_there(u, 0) == was, "30 seconds to look around first")
	R._steps(u, 4 * Orbit.ROUND)
	t.check(_up_there(u, 0)[1] < was[1], "then the fight goes on: %s, %s" % [was, _up_there(u, 0)])

static func _new_warning(t, u, _to: int) -> void:
	_back(u, 0)
	var was := _up_there(u, 0)
	R._steps(u, Orbit.WARN - Orbit.ROUND)
	t.check(_up_there(u, 0) == was, "a whole new warning first: %s" % [u.orbit.rows])
	R._steps(u, 4 * Orbit.ROUND)
	t.check(_up_there(u, 0)[1] < was[1], "then the fight goes on: %s, %s" % [was, _up_there(u, 0)])

## Soldiers who have jumped do come down (nobody can hurt or be hurt there while he is away); the shot is gone.
static func _nothing_in_the_air(t, u, to: int) -> void:
	t.check(u.orbit.falls.is_empty() and u.orbit.marks.is_empty(), "nothing is in the air any more")
	var his := _up_there(u, 1)
	t.check([his[0], his[1], his[3]] == [1, Ships.HP_MAX[Ships.Kind.TRANSPORT], 40], "the attacker's ship is whole: %s" % [his])
	var lands: bool = Orbit._knows(Drops, "up_error")
	t.check([his[2], _down(u, to, 1)] == ([0, 2] if lands else [2, 0]), "his two soldiers are there once: %d aboard, %d down" % [his[2], _down(u, to, 1)])

static func _not_stopped(t, u, to: int) -> void:
	var r: Dictionary = u.fleet.rows[-1]
	t.check(not Orbit.blocked(u, r), "nobody stops the ship of a player who is away")
	_back(u, 0)
	t.check(not Orbit.blocked(u, r), "nor in the 30 quiet seconds after he is back")
	R._steps(u, Orbit.BACK_PAUSE + 2 * Orbit.ROUND)
	t.check(Orbit.blocked(u, _waiting(u, to)), "then his ships are stopped again: %s" % [u.orbit.rows])

static func _is_stopped(t, u, _to: int) -> void:
	t.check(Orbit.blocked(u, u.fleet.rows[-1]), "it is stopped before he leaves")

static func _woken(t, u, to: int) -> void:
	t.check(u.awake(to) and u.where(0) == u.HOME, "the warning woke the planet, he is at home")
	var was := _up_there(u, 0)
	R._steps(u, 4 * Orbit.ROUND)
	t.check(_up_there(u, 0)[1] < was[1], "after the warning the fight begins")

static func _only_there(t, u, _to: int) -> void:
	var r: Dictionary = u.fleet.rows[-1]
	t.check(not r.has("hp"), "the ship he flies in is whole")
	t.check(u.fleet.rows.any(func(o): return int(o.pid) == 0 and o.has("hp")), "his ship over the planet was hit")

static func _one_alone(t, u, _to: int) -> void:
	_back(u, 0)
	var was := [_up_there(u, 0), _up_there(u, 1)]
	R._steps(u, 1200)
	t.check([_up_there(u, 0), _up_there(u, 1)] == was and u.orbit.rows.size() == 1, "one alone changes nothing")
	_goes_on(t, u, 0, [1])

static func _still_asleep(t, u, to: int) -> void:
	t.check(u.asleep(to) and u.orbit.rows.size() == 1, "the planet sleeps on under it")
	var id := int(u.fleet.rows[-2].id)
	var ask := Commands.orbit_task(0, [id], Orbit.Task.ATTACK, 0)
	t.check(u.orbit_why(1, ask) == "", "an attack is allowed: '%s'" % u.orbit_why(1, ask))
	var v = F._copy(u)
	for i in u.AWAY_PER_WORLD:              # four other planets are busy or will be
		var r: Dictionary = v.fleet.ship(v.fleet.add(1, Ships.Kind.TRANSPORT, v.HOME, v.tick))
		r.merge({"to": 900 + i, "ph": Ships.Ph.WAY, "t1": v.tick + 3000}, true)
	t.check(v.orbit_why(1, ask) == Orbit.E_BUSY, "not with four awake: '%s'" % v.orbit_why(1, ask))
	F._do(u, ask, 1)
	R._steps(u, Orbit.ROUND)
	t.check(u.awake(to), "an attack wakes it")

static func _loaded(t, u, _to: int) -> void:
	for r: Dictionary in u.fleet.rows:      # the soldiers here are only numbers: a save wants real ones
		r.load.erase("squads")
	var two := R._reload(u)
	t.check(two[0] == "", "the save is good: '%s'" % two[0])
	_goes_on(t, two[1], 0, [0, 1])

static func _no_row(t, u, _to: int) -> void:
	t.check(_only_rest(u), "the attack is over, with a time of rest like any other: %s" % [u.orbit.rows])

static func _duel_went_on(t, u, _to: int) -> void:
	t.check(u.fleet.rows.any(func(r): return int(r.pid) == 0 and r.has("hp")), "the two others did fight")
