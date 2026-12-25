extends RefCounted
## Lane space-test (B2): a new base on another planet holds what the ship brought and nothing else. In a sandbox world the
## home town's "nothing ever runs out" was copied to every new base: 230 goods landed, and the store said 270,000.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Colony = preload("res://sim/colony.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")

const SECONDS := 4

## Home (a sandbox or not), and a base founded by a ship with two people, 60 bread and 40 planks. -> [universe, planet]
static func _base(sandbox: bool) -> Array:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var c = u.home.player(0).colony
	c.stock[Defs.Res.PLANKS] = maxi(int(c.stock[Defs.Res.PLANKS]), 100)
	if sandbox:
		u.home.colony = c
		Sandbox.enable(u.home, true)
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2),
		"goods": [[Defs.Res.BREAD, 60], [Defs.Res.PLANKS, 40]]}))
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	F._arrive(u, 1)
	return [u, to]

func test_new_base_holds_only_what_the_ship_brought(t) -> void:
	for sandbox in [false, true]:
		var w := "sandbox" if sandbox else "normal"
		var g := _base(sandbox)
		var u = g[0]
		var c = u.bodies[g[1]].player(0).colony
		t.check(c != null and int(c.population()) == 2, "%s: a base of two" % w)
		t.check(c.stock_total() == 100, "%s: landed with 100 goods, it holds %d" % [w, c.stock_total()])
		t.check(c.capacity() < Colony.SANDBOX_CAPACITY, "%s: a crate's room, not %d" % [w, c.capacity()])
		Z._steps(u, SECONDS * Defs.TICK_RATE)
		t.check(c.stock_total() <= 100 and int(c.stock[Defs.Res.PLANKS]) <= 40 and int(c.stock[Defs.Res.STEEL]) == 0,
			"%s: %d seconds later nothing came from nowhere (%d)" % [w, SECONDS, c.stock_total()])

## Home keeps its sandbox rules, and the base keeps the rest of them: all known, sites done at once.
func test_new_base_leaves_home_a_sandbox(t) -> void:
	var g := _base(true)
	var u = g[0]
	Z._steps(u, 2 * Defs.TICK_RATE)
	var h = u.home.player(0).colony
	t.check(int(h.stock[Defs.Res.STEEL]) == Sandbox.STOCK and h.capacity() == Colony.SANDBOX_CAPACITY, "home never runs out")
	var c = u.bodies[g[1]].player(0).colony
	t.check(c.sandbox and c.instant_build and c.tech.has("space_flight"), "the base knows it all and builds at once")

func test_new_base_is_the_same_after_a_load(t) -> void:
	var g := _base(true)
	var u = g[0]
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved and loaded (%s)" % two[0])
	Z._steps(u, 3 * Defs.TICK_RATE)
	Z._steps(two[1], 3 * Defs.TICK_RATE)
	t.check(F._hash(two[1]) == F._hash(u), "and it goes on alike")
	var c = two[1].bodies[g[1]].player(0).colony
	t.check(c.stock_total() <= 100, "still only what the ship brought (%d)" % c.stock_total())
