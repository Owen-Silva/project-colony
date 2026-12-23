extends RefCounted
## Lane space-wire: a new planet is made by a worker while the first ship is on its way (Rest.tick, Universe.ground_ahead,
## Sim.planet_ground). The turn it lands on and everything after must be the same as when the turn itself makes the planet, on
## a machine that joined or loaded on the way and on one whose worker is far too slow.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Landing = preload("res://sim/space/landing.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")

const TRIP := 40                # ticks left of the flight in these tests

## A ship with the hero and two people is TRIP ticks from a planet nobody has set foot on. -> [the save, planet]
static func _under_way(pick := true) -> Array:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var at: Vector2i = u.good_spots(to, 0)[0] if pick else Vector2i(-1, -1)
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	u.fleet.rows[0].t1 = u.tick + TRIP
	return [SaveSystem.to_json(u, 1), to]

static func _load(text: String):
	var w = Universe.new()
	return w if SaveSystem.from_json(text, w) == "" else null

## `n` steps, the hash of the whole game after each. `ahead` = with the worker.
static func _play(u, n: int, ahead: bool) -> Array:
	var was: bool = Rest.ahead
	Rest.ahead = ahead
	var out: Array = []
	for i in n:
		u.step()
		out.append(F._hash(u))
	Rest.ahead = was
	return out

func test_ahead_the_same_with_and_without_the_worker(t) -> void:
	var g := _under_way()
	var to: int = g[1]
	var a = _load(g[0])
	var b = _load(g[0])
	Landing._water_known.clear()                 # (nobody has looked at that planet on this machine)
	var on := _play(a, 2, true)
	t.check(a._readers.has(to) and not a.bodies.has(to), "a worker makes the planet")
	on.append_array(_play(a, TRIP + 20, true))
	t.check(a.bodies.has(to) and a._readers.is_empty() and a.population(0, to) == 2, "landed on what it made: %d people" % a.population(0, to))
	var known := Landing._water_known.duplicate()
	Landing._water_known.clear()
	var off := _play(b, TRIP + 22, false)
	t.check(b.bodies.has(to) and b._readers.is_empty(), "landed without a worker")
	t.check(on == off, "the same game after each of %d steps (first difference: step %d)" % [off.size(), _differ(on, off)])
	Landing._water_known.clear()
	var wet := Landing.has_water(b.bodies[to].world.gen)
	t.check(known.values() == [wet], "the worker knows whether there is water: %s, the search says %s" % [known.values(), wet])

func test_ahead_joined_or_loaded_on_the_way(t) -> void:
	var g := _under_way()
	var to: int = g[1]
	var a = _load(g[0])
	var early := _play(a, TRIP / 2, true)
	t.check(early.size() == TRIP / 2 and a._readers.has(to), "setup: half way, a worker is at it")
	var half = _load(SaveSystem.to_json(a, 1))
	t.check(half._readers.is_empty(), "a loaded game has no worker yet")
	_play(a, TRIP / 2 - 2, true)
	var last = _load(SaveSystem.to_json(a, 1))   # its worker has two steps to make a planet: the landing waits for it
	var one := _play(a, 30, true)
	t.check(a.bodies.has(to), "setup: landed")
	_play(half, 1, true)
	t.check(half._readers.has(to), "it starts one in its first step")
	_play(half, TRIP / 2 - 3, true)
	var two := _play(half, 30, true)
	var three := _play(last, 30, true)
	t.check(one == two, "joined half way: the same (first difference: step %d)" % _differ(one, two))
	t.check(one == three, "joined two steps before: the same (first difference: step %d)" % _differ(one, three))

func test_ahead_a_ship_without_a_place_keeps_it(t) -> void:
	var g := _under_way(false)
	var to: int = g[1]
	var a = _load(g[0])
	var b = _load(g[0])
	_play(a, TRIP + 5, true)
	_play(b, TRIP + 5, false)
	t.check(not a.bodies.has(to) and a._readers.has(to), "it waits up there, the planet is ready")
	t.check(F._hash(a) == F._hash(b), "and is not in the game yet")

func test_ahead_a_loaded_game_forgets_the_old_worker(t) -> void:
	var g := _under_way()
	var a = _load(g[0])
	_play(a, 1, true)
	t.check(a._readers.has(g[1]), "setup: a worker is at it")
	var home = _load(SaveSystem.to_json(Universe.around(F._game()[0].home), 1))
	t.check(SaveSystem.from_json(SaveSystem.to_json(home, 1), a) == "" and a._readers.is_empty(), "another game: gone")

static func _differ(a: Array, b: Array) -> int:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return i
	return -1 if a.size() == b.size() else mini(a.size(), b.size())
