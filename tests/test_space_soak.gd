extends RefCounted
## The checks of the long space test (tools/space_soak.gd) must be able to fail: a good world passes each of them, and
## the same world with one thing wrong does not.

const Soak = preload("res://tools/space_soak.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const F = preload("res://tests/test_space_flights.gd")
const Charter = preload("res://tests/test_citizens_charter.gd")
const Universe = preload("res://sim/space/universe.gd")

## A ship with the hero, one settler and 12 bread on its way.
static func _under_way() -> Array:
	var g := F._game()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 1), "goods": [[Defs.Res.BREAD, 12]]}))
	F._do(u, Commands.space_launch(0, g[1], g[2]))
	return [u, int(u.fleet.rows[0].id), g[2]]

func test_space_soak_goods_and_people(t) -> void:
	var g := _under_way()
	var u = g[0]
	var was := F._count(u)
	t.check(Soak.losses(was, F._count(u)).is_empty(), "nothing lost while nothing happens")
	u.fleet.rows[0].load.goods[0][1] = 11
	t.check(Soak.losses(was, F._count(u)) == ["good bread lost: %d, now %d" % [was["good bread"], was["good bread"] - 1]],
		"one bread less: %s" % [Soak.losses(was, F._count(u))])
	u.fleet.rows[0].load.goods[0][1] = 13
	t.check(str(Soak.losses(was, F._count(u))).contains("bread made"), "one bread more")
	u.fleet.rows[0].load.goods[0][1] = 12
	u.fleet.rows[0].load.people.clear()
	t.check(str(Soak.losses(was, F._count(u))).contains("people lost"), "one settler less")
	t.check(Soak.losses({"good steel": 1}, {"good steel": 49}, true).is_empty() and not Soak.losses({"good steel": 1}, {"good steel": 50}, true).is_empty(),
		"a rocket taken apart gives what it was built of and no more")

func test_space_soak_ships(t) -> void:
	var g := _under_way()
	var u = g[0]
	t.check(Soak.ships_bad(u) == "", "a ship on its way is fine: " + Soak.ships_bad(u))
	u.fleet.rows[0].t1 += 1
	t.check(Soak.ships_bad(u).contains("ticks for a trip of"), "a trip one tick too long")
	u.fleet.rows[0].t1 -= 1
	u.fleet.rows.append(u.fleet.rows[0].duplicate(true))
	t.check(Soak.ships_bad(u).contains("twice"), "one ship twice")
	u.fleet.rows.pop_back()

func test_space_soak_towns(t) -> void:
	var g := _under_way()
	var u = g[0]
	t.check(Soak.towns_bad(u) == "", "the towns are fine: " + Soak.towns_bad(u))
	var c = u.home.player(0).colony
	var n := int(c.stock[Defs.Res.LOGS])
	c.stock[Defs.Res.LOGS] = -1
	t.check(Soak.towns_bad(u).contains("stock below 0"), "stock below 0")
	c.stock[Defs.Res.LOGS] = n
	c.agents.append(c.agents[0])
	t.check(Soak.towns_bad(u).contains("person counted twice"), "a colonist twice")
	c.agents.pop_back()
	u.home.players[0].present = true
	t.check(Soak.towns_bad(u).contains("in 2 places"), "a hero at home and aboard")
	u.home.players[0].present = false
	u.fleet.rows[0].load.erase("hero")
	t.check(Soak.towns_bad(u).contains("nowhere"), "a hero who is nowhere")

func test_space_soak_two_worlds(t) -> void:
	var g := _under_way()
	var u = g[0]
	var w = F._copy(u)
	t.check(Soak.glance(u) == Soak.glance(w), "a world and its copy look the same")
	w.fleet.rows[0].load.goods[0][1] = 11
	t.check(Soak.glance(u) != Soak.glance(w) and Soak.what_differs(u, w).contains("the load of ship %d" % g[1]),
		"another load: " + Soak.what_differs(u, w))
	w.fleet.rows.clear()
	t.check(Soak.glance(u) != Soak.glance(w) and Soak.what_differs(u, w) == "ship %d is missing" % g[1], "a ship forgotten")
	w = F._copy(u)
	w.home.player(1).colony.stock[Defs.Res.STONE] += 1
	t.check(Soak.glance(u) != Soak.glance(w) and Soak.what_differs(u, w).contains("stock"), "a stone more: " + Soak.what_differs(u, w).left(120))

func test_space_soak_family_index(t) -> void:
	var u = Universe.around(Charter._town(7))
	t.check(Soak.family_index_bad(u).is_empty(), "every family index as its row: %s" % [Soak.family_index_bad(u).slice(0, 2)])
	var c = u.home.player(0).colony
	var id := 0
	for a in c.agents:
		if int(a.get("hh", 0)) > 0:
			id = int(a.id)
	t.check(id > 0, "somebody has a family")
	c.cit._hh_of[id] = 0
	t.check(str(Soak.family_index_bad(u)).contains("person %d " % id), "an index that forgot one: %s" % [Soak.family_index_bad(u)])
	var w = F._copy(u)
	t.check(str(Soak.not_carried(u, w)).contains("_hh_of"), "a load builds another index: named")
