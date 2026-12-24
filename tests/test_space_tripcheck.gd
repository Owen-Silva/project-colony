extends RefCounted
## Lane space-wire: does the count of tests/test_space_trips.gd call the right things a fault? Short, so it can be run alone.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Rest = preload("res://sim/space/rest.gd")
const Flights = preload("res://sim/space/flights.gd")
const F = preload("res://tests/test_space_flights.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const Trips = preload("res://tests/test_space_trips.gd")

## An order that waited for a sleeping planet and is refused when it wakes: it is gone from the list, and that is all.
func test_tripcheck_a_refused_order_that_waited(p_t) -> void:
	var g := RestTest._away()
	var u = g[0]
	var to: int = g[1]
	u.home.add_player("Kim", "", 2)
	RestTest._steps(u, 2 * Rest.LOOK)
	p_t.check(u.asleep(to) and u.home.players.size() == Trips.PLAYERS, "setup: three players and a planet asleep")
	var me = Trips.new()
	me.t = p_t
	me.ms = [u]
	me._order("launch", Commands.space_launch(0, -99, u.HOME, -1, -1), 0, to)
	p_t.check(u.awake(to) and u._orders.is_empty(), "it woke the planet and has had its turn")
	p_t.check(me.bad == 0 and int(me.n.get("launch refused", 0)) == 1 and not me.n.has("launch"), "one refusal, nothing done: %s" % [me.n])
	p_t.check(me.whys == {"launch": {Flights.E_NOT_HERE: 1}}, "and why: %s" % [me.whys])
	me.t = Deaf.new()
	me._act("launch", func(m): m._orders.append({"type": "space_name"}))
	p_t.check(me.bad == 1, "an order that leaves another behind is still a fault")
	me._act("launch", func(m): m.awake_rows[to].stay += 1)
	p_t.check(me.bad == 2, "and so is one that moves the planet's bedtime")

## A town's order waits on the planet's own list, not on the ships': it is not lost, the town does it as the planet wakes.
func test_tripcheck_a_town_order_that_waited(p_t) -> void:
	var g := _asleep()
	var u = g[0]
	var to: int = g[1]
	p_t.check(u.asleep(to) and u.home.players.size() == Trips.PLAYERS, "setup: three players and a planet asleep")
	var me = Trips.new()
	me.t = p_t
	me.ms = [u]
	me._order("town order", RestTest._order(to, true), 0, to)
	p_t.check(u.awake(to) and Trips._auto(u, 0, to), "the town does what it was told")
	_sleep(me, u, to)
	me._order("town order", RestTest._order(to, false), 0, to)
	p_t.check(u.awake(to) and not Trips._auto(u, 0, to), "and stops when told")
	p_t.check(int(me.n.get("town order", 0)) == 2 and int(me.n.get("town obeyed", 0)) == 2, "both counted: %s" % [me.n])
	_sleep(me, u, to)
	me._order("town order", RestTest._order(to, false), 0, to)
	p_t.check(int(me.n.get("town order", 0)) == 2 and int(me.n.get("town order refused", 0)) == 1, "one that changes nothing is no change: %s" % [me.n])
	p_t.check(me.bad == 0, "no fault: %d" % me.bad)

## The same by the clock alone, as in a real game, and on a machine that loads the save made on the turn it woke.
func test_tripcheck_a_town_order_wakes_and_is_done(p_t) -> void:
	for on in [true, false]:
		var g := _asleep(not on)
		var u = g[0]
		var to: int = g[1]
		F._do(u, RestTest._order(to, on), 0, to)
		p_t.check(u.asleep(to), "it waits")
		for i in Rest.CALL + 2:
			if u.asleep(to):
				u.step()
		p_t.check(u.awake(to) and u.bodies[to].pending_count() == 1 and Trips._auto(u, 0, to) != on, "awake, its turn is the next one")
		var two := RestTest._reload(u)
		p_t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved on that turn (%s)" % two[0])
		for v in [u, two[1]]:
			v.step()
			p_t.check(v.bodies[to].pending_count() == 0 and Trips._auto(v, 0, to) == on, "the town was told: %s" % on)
		p_t.check(F._hash(two[1]) == F._hash(u), "the same on both")

## Who comes back to a hero on a sleeping planet wakes it in that step. What his town used up asleep is in the news: no fault.
## Anything more that is missing still is one.
func test_tripcheck_a_player_back_on_a_sleeping_planet(p_t) -> void:
	for lost in [0, 1]:
		var g := RestTest._away(true)
		var u = g[0]
		var to: int = g[1]
		u.home.add_player("Kim", "", 2)
		var me = Trips.new()
		me.ms = [u]
		me.t = p_t
		me._act("leaves", func(m): Trips._tell(m, Commands.player_offline(0, 0)))
		RestTest._steps(u, 2 * Rest.LOOK)
		_sleep(me, u, to)
		p_t.check(u.asleep(to) and u.where(0) == to and not u.online(0), "setup: his hero is on the sleeping planet")
		Rest.Books._town_of(u.naps[to].books, 0).use[Defs.Res.BREAD] = 7 * Rest.Books.K
		u.naps[to].since -= Defs.DAY_TICKS
		if lost == 1:
			me.t = Deaf.new()
		me._act("joins", func(m):
			Trips._tell(m, Commands.player_online(0, 0))
			m.bodies[to].player(0).colony.stock_take(Defs.Res.BREAD, lost))
		p_t.check(u.awake(to) and int(me.n.get("wakes in a step", 0)) == 1, "his planet woke with him")
		p_t.check(u.news(0).size() == 1 and [Defs.Res.BREAD, -7] in u.news(0)[0].goods, "the news: %s" % [u.news(0)])
		p_t.check(me.bad == lost, "%d taken: %d faults" % [lost, me.bad])

## Player 0's town on the other planet knows logistics and sleeps. -> [universe, planet]
static func _asleep(auto := false) -> Array:
	var g := RestTest._away()
	var u = g[0]
	u.home.add_player("Kim", "", 2)
	var c = u.bodies[g[1]].player(0).colony
	c.tech.unlock("logistics")
	c.auto_assign = auto
	RestTest._steps(u, 2 * Rest.LOOK)
	return g

static func _sleep(me, u, to: int) -> void:
	if u.awake(to):
		Rest._row(u, to).stay = u.tick
		Rest.put_to_sleep(u, to)
	me.known = {}

class Deaf:
	func check(_ok: bool, _why: String) -> void:
		pass
