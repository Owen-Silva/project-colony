extends RefCounted
## Lane space-wire: planets that sleep and wake (sim/space/rest.gd), decided the same on every machine, saved and hashed,
## with nobody and nothing lost on the way.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Census = preload("res://sim/space/census.gd")
const AD = preload("res://sim/army/army_defs.gd")
const F = preload("res://tests/test_space_flights.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Player 0 has a town of two on the other planet. Without `stay` his hero has flown home again. -> [universe, planet]
static func _away(stay := false) -> Array:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	F._arrive(u, 1)
	if not stay:
		F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
		F._do(u, Commands.space_launch(0, -1, 0), 0, to)
		F._arrive(u, 1)
	return [u, to]

static func _steps(u, n: int) -> void:
	for i in n:
		u.step()

static func _order(to: int, on: bool, by := 0) -> Dictionary:
	var c := Commands.auto_assign(0, on)
	c["by"] = by
	c["body"] = to
	return c

static func _reload(u) -> Array:
	var r = Universe.new()
	return [SaveSystem.from_json(SaveSystem.to_json(u, 1), r), r]

# --- The tests -------------------------------------------------------------------------------------------------------

func test_rest_sleeps_and_wakes_for_an_order(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	t.check(u.bodies.has(to) and u.population(0, to) == 2 and Rest.why_awake(u, to) == "", "nobody needs it: '%s'" % Rest.why_awake(u, to))
	_steps(u, Rest.LOOK)
	t.check(u.asleep(to) and not u.bodies.has(to) and not u.awake(to) and u.ids == [0], "so it sleeps")
	t.check(u.planets_of(0) == [0, to] and u.population(0, to) == 2 and u.population(1, to) == -1, "his town is still his")
	var two := _reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved asleep (%s)" % two[0])
	_steps(u, 70)
	_steps(v, 70)
	t.check(F._hash(v) == F._hash(u) and u.asleep(to), "both count its days alike")
	F._do(u, _order(to, true), 1)
	t.check((u.naps[to].held as Array).is_empty(), "Sam has no town there: nobody wakes")
	var mv := Commands.move(0, 1, 0)
	mv["by"] = 0
	mv["body"] = to
	F._do(u, mv, 0, to)
	t.check((u.naps[to].held as Array).is_empty(), "his hero is not there to walk")
	F._do(u, _order(to, true), 0, to)
	F._do(u, _order(to, false), 0, to)
	t.check((u.naps[to].held as Array).size() == 2 and u.asleep(to), "two orders wait")
	two = _reload(u)
	v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved while they wait (%s)" % two[0])
	_steps(u, Rest.CALL + 2)
	_steps(v, Rest.CALL + 2)
	t.check(u.bodies.has(to) and not u.asleep(to) and u.bodies[to].player(0).colony.auto_assign == false, "awake, both orders done in turn")
	t.check(u.bodies[to].tick > 0 and u.bodies[to].day == u.day and u.bodies[to].day_time == u.day_time, "on the same calendar")
	t.check(F._hash(v) == F._hash(u), "the same on the machine that had loaded")
	var n: Array = u.news(0)
	t.check(n.size() == 1 and n[0].body == to and n[0].days == 0 and u.news(1) == [], "one line of news, his")
	_steps(u, Rest.LOOK * 2)
	t.check(u.bodies.has(to) and Rest.why_awake(u, to) != "", "it stays awake for a while")
	two = _reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved awake (%s)" % two[0])

## Review of 12-22: the ship orders a planet hands over as it wakes run on the NEXT tick, so a save, a join or a resync on
## this one has to carry them. Once with the clock running, once in a pause.
func test_rest_an_order_is_kept_on_the_turn_it_wakes(t) -> void:
	for still in [false, true]:
		var g := _away()
		var u = g[0]
		var to: int = g[1]
		var at := "in a pause" if still else "running"
		var pad := F._rocket(u)
		F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1), "goods": [[Defs.Res.BREAD, 40]]}))
		F._do(u, Commands.space_launch(0, pad, to))
		var id: int = u.fleet.rows[0].id
		F._arrive(u, id)
		for i in 3 * Rest.SOON:
			if not u.asleep(to):
				u.step()
		t.check(u.asleep(to) and int(u.ship(id).get("from", -1)) == to, "asleep, his ship stands there (%s): '%s'" % [at, "" if u.asleep(to) else Rest.why_awake(u, to)])
		u.paused = still
		F._do(u, Commands.space_load(0, -id, {"goods": [[Defs.Res.BREAD, 7]]}), 0, to)
		for i in Rest.CALL + 2:
			if u.asleep(to):
				u.step()
		t.check(u.bodies.has(to) and u._orders.size() == 1 and u.ship(id).goods.is_empty(), "awake this very turn, the order comes next (%s)" % at)
		var two := _reload(u)
		var v = two[1]
		t.check(two[0] == "" and v._orders.size() == 1 and F._hash(v) == F._hash(u), "the save has it (%s) %s" % [at, two[0]])
		var other = _reload(u)[1]
		if not other._orders.is_empty():
			other._orders[0].want.goods[0][1] = 8
		t.check(other.space_hash() != u.space_hash(), "another order is another hash (%s)" % at)
		for w in [u, v]:
			w.apply_due()
			t.check(w._orders.is_empty() and w.ship(id).goods == [[Defs.Res.BREAD, 7]], "seven loaves aboard (%s): %s" % [at, w.ship(id).goods])
			w.paused = false
			_steps(w, 5)
		t.check(F._hash(v) == F._hash(u), "and both go on alike (%s)" % at)
		for bad in [{}, "x", [1], [{}], [{"type": 3}]]:
			var d: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
			d.sim.space["orders"] = bad
			t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s" % [bad])

## The first ship order of a game, saved before it ran. A game with none has nothing new in its save.
func test_rest_the_first_order_of_all_is_saved_too(t) -> void:
	var g := F._game()
	var u = g[0]
	t.check(not u.to_dict().has("space"), "no space in the save yet")
	u.send(0, Commands.space_load(0, g[1], {"hero": true}))
	var two := _reload(u)
	for w in [u, two[1]]:
		w.step()
		t.check(w.fleet.rows.size() == 1 and w.where(0) == -1, "aboard %s" % two[0])
	t.check(F._hash(two[1]) == F._hash(u), "the same on both")

## Finding 6: Books asks only about a charter. A hero, a visitor, a raid, a fight or a ship keep a planet awake too.
func test_rest_who_keeps_it_awake(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	t.check(Rest.why_awake(u, to) == "", "nobody")
	s.players[1].present = true
	t.check(Rest.why_awake(u, to) != "", "a visitor")
	s.players[1].present = false
	u.away[1] = [to, 1]
	t.check(Rest.why_awake(u, to) != "", "a hero about to stand up there")
	u.away[1] = [to, 0]
	t.check(Rest.why_awake(u, to) == "", "not one whose player is away")
	u.away.erase(1)
	s.enqueue_net(_order(to, true))
	t.check(Rest.why_awake(u, to) != "", "an order")
	s.apply_due()
	s.raids.parties.append(1)
	t.check(Rest.why_awake(u, to) != "", "a raid")
	s.raids.parties.clear()
	s.civ_war.rows[3] = {}
	t.check(Rest.why_awake(u, to) != "", "a war")
	s.civ_war.rows.clear()
	var at: Vector2i = s.player(0).colony.home
	var mine: int = s.army.spawn("militia", AD.Faction.PLAYER, at.x * Defs.SUB, at.y * Defs.SUB)
	t.check(Rest.why_awake(u, to) == "", "not his own soldier at rest")
	s.army.state[mine] = AD.St.FIGHT
	t.check(Rest.why_awake(u, to) != "", "a soldier in a fight")
	s.army.state[mine] = AD.St.IDLE
	var foe: int = s.army.spawn("bandit_thug", AD.Faction.BANDIT, (at.x + Defs.WORLD_W / 2) * Defs.SUB, at.y * Defs.SUB)
	t.check(Rest.why_awake(u, to) == "", "not a bandit on the far side")
	s.army.x[foe] = posmod(at.x + 20, Defs.WORLD_W) * Defs.SUB
	t.check(Rest.why_awake(u, to) != "", "a bandit near town")
	s.army.state[foe] = AD.St.FREE
	var id: int = u.fleet.add(1, 0, 0, u.tick)
	u.fleet.launch(id, to, u.tick, Rest.SOON + 1)
	t.check(Rest.why_awake(u, to) == "", "not a ship still far off")
	u.fleet.ship(id).t1 = u.tick + Rest.SOON
	t.check(Rest.why_awake(u, to) != "", "a ship close by")
	u.away[1] = [-id, 0]
	t.check(Rest.why_awake(u, to) == "", "not one that waits for a player who is away")
	u.fleet.ship(id).at = [10, 10]
	t.check(Rest.why_awake(u, to) != "", "unless he picked a place")

## A player who left the game on a planet that fell asleep stands on it the moment he is back.
func test_rest_back_on_a_sleeping_planet(t) -> void:
	var g := _away(true)
	var u = g[0]
	var to: int = g[1]
	u.enqueue_net(Commands.player_offline(0, 0))
	_steps(u, Rest.LOOK)
	t.check(u.bodies.has(to), "his ship has just come down: still awake")
	u.fleet.ship(1).t0 = u.tick - Rest.SOON
	_steps(u, Rest.LOOK)
	t.check(u.asleep(to) and u.where(0) == to, "then it sleeps, with him on it")
	var v = _reload(u)[1]
	for w in [u, v]:
		w.enqueue_net(Commands.player_online(0, 0))
		t.check(w.bodies.has(to), "awake at once")
		_steps(w, 2)
		t.check(F._here(w, 0) == [to], "and he stands on it, only there")
	t.check(F._hash(u) == F._hash(v), "the same on both")
	F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	t.check(u.where(0) == -1, "his ship is where he left it")

func test_rest_a_ship_wakes_it(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	_steps(u, Rest.LOOK)
	t.check(u.asleep(to), "asleep")
	var pad := F._rocket(u)
	F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1), "goods": [[Defs.Res.BREAD, 40]]}))
	t.check(u.why_launch(0, pad, to) == "", "he may fly to his own sleeping town: %s" % u.why_launch(0, pad, to))
	F._do(u, Commands.space_launch(0, pad, to))
	var id: int = u.fleet.rows[0].id
	_steps(u, 1)
	t.check(u.asleep(to) and u._readers.has(to), "still asleep, a worker reads it ahead")
	u.fleet.ship(id).t1 = u.tick + Rest.SOON + 3
	var v = _reload(u)[1]
	_steps(u, 1)
	t.check(u.asleep(to), "not yet")
	_steps(u, 3)
	_steps(v, 4)
	t.check(u.bodies.has(to) and u._readers.is_empty(), "awake a minute before it lands")
	t.check(F._hash(u) == F._hash(v), "the same on a machine that loaded on the way")
	var was := F._count(u)
	F._arrive(u, id)
	t.check(u.population(0, to) == 3 and int(u.fleet.ship(id).get("ph", -1)) != 1, "landed by his town without a place picked")
	t.check(Census.diff(was, F._count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, F._count(u))])

## Every question a screen asks leaves the game as it was.
func test_rest_a_look_changes_nothing(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	_steps(u, Rest.LOOK)
	var v = _reload(u)[1]
	var h := F._hash(u)
	var text := JSON.stringify(u.to_dict())      # (a save file has the clock on the wall in it)
	var spots: Array = u.good_spots(to, 0)
	t.check(not spots.is_empty() and u.landing(to, spots[0].x, spots[0].y) != "", "a place by the sleeping town, for him and no stranger")
	for x in range(0, Defs.WORLD_W, 97):
		u.landing(to, x, Defs.WORLD_H / 2)
	u.planets_of(0)
	u.population(0, to)
	u.news(0)
	u.ships()
	u.can_order(0, to, "place")
	u.why_launch(0, 1, to)
	u.trip_ticks(0, to)
	Rest.why_awake(u, 0)
	t.check(F._hash(u) == h and JSON.stringify(u.to_dict()) == text and u.asleep(to), "nothing changed, nobody woke")
	for w in [u, v]:
		F._do(w, _order(to, true), 0, to)
		_steps(w, 90)
	t.check(u.bodies.has(to) and F._hash(u) == F._hash(v), "nor later, against a machine that never looked")

## Finding 7: a town with no free ground left round its crate still gets everybody the books counted.
func test_rest_nobody_is_dropped_on_waking(t) -> void:
	var u = _away()[0]
	var c = u.home.colony
	var row: Dictionary = Books._open_town(c, [], {})
	row.pop = int(row.pop) + 400 * Books.K
	var was: int = c.agents.size()
	var got: Dictionary = Books._apply_town(c, row)
	t.check(int(got.came) == 400 and c.agents.size() == was + 400, "400 asked, %d came" % int(got.came))
	_steps(u, 3)
	t.check(c.agents.size() == was + 400, "and they live there")

func test_rest_bad_saves_are_refused(t) -> void:
	var g := _away()
	var u = g[0]
	_steps(u, Rest.LOOK)
	F._do(u, _order(g[1], true), 0, g[1])
	var good := SaveSystem.to_json(u, 1)
	t.check(SaveSystem.from_json(good, Universe.new()) == "", "a sound one loads")
	for bad: Array in [["text", "{}"], ["text", 5], ["hash", "x"], ["since", 1.5], ["wake", null], ["held", [1]], ["held", {}],
			["books", {}], ["books", {"v": 1, "ticks": 0, "towns": [{}]}], ["books", []]]:
		var d: Dictionary = JSON.parse_string(good)
		d.sim.space.naps[0][1][bad[0]] = bad[1]
		t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s = %s" % bad)
	for bad in [[], [[0, {}]], [[g[1]]], "x", [[-3, {}]]]:
		var d: Dictionary = JSON.parse_string(good)
		d.sim.space.naps = bad
		if not (bad is Array and bad.is_empty()):
			t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s" % [bad])

func test_rest_200_rounds_keep_the_memory_flat(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var mem := 0
	var objs := 0
	for i in 200:
		Rest.put_to_sleep(u, to)
		if i % 2 == 0:
			F._do(u, _order(to, i % 4 == 0), 0, to)
			u.naps[to].wake = u.tick + 2
			_steps(u, 2)
		else:
			_steps(u, 1)
			Rest.wake(u, to)
		if not u.bodies.has(to):
			t.check(false, "round %d: still asleep" % i)
			return
		if i == 19:
			mem = int(Performance.get_monitor(Performance.MEMORY_STATIC))
			objs = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var up := int(Performance.get_monitor(Performance.MEMORY_STATIC)) - mem
	t.check(up < 3000000, "180 more rounds: memory up by %d bytes" % up)
	t.check(int(Performance.get_monitor(Performance.OBJECT_COUNT)) - objs < 60, "and no objects left behind")
	t.check(u.population(0, to) >= 2 and u.told.size() == 1, "the town is still there")
