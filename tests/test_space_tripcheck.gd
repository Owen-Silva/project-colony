extends RefCounted
## Lane space-wire: does the count of tests/test_space_trips.gd call the right things a fault? Short, so it can be run alone.

const Commands = preload("res://sim/commands.gd")
const Rest = preload("res://sim/space/rest.gd")
const Flights = preload("res://sim/space/flights.gd")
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

class Deaf:
	func check(_ok: bool, _why: String) -> void:
		pass
