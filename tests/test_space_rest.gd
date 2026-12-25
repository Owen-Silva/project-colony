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
const Diplo = preload("res://sim/civs/diplo.gd")
const Relations = preload("res://sim/army/relations.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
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

## The rates of the sleep before serve the next one: two computers that differ in them must not look the same.
func test_rest_the_last_sleep_is_in_the_hash(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	_steps(u, Rest.LOOK)
	F._do(u, _order(to, true), 0, to)
	_steps(u, Rest.CALL + 2)
	t.check(u.bodies.has(to) and not u.awake_rows[to].last.is_empty(), "setup: awake again, with the books of its sleep")
	var two := _reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved and loaded: the same (%s)" % two[0])
	v.awake_rows[to].last.towns[0].pop += Books.K
	t.check(F._hash(v) != F._hash(u), "other books, another hash")

## The screens stamp an order with HOME's tick. A planet that slept is behind that by all its naps: the order has to run on
## its own next tick all the same, and may not keep the town awake as "waiting".
func test_rest_an_order_with_homes_tick_runs_at_once(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	_steps(u, Rest.LOOK * 6)
	u.send(to, _order(to, true))
	_steps(u, Rest.CALL + 2)
	t.check(u.bodies.has(to) and u.bodies[to].tick < u.tick, "awake again, its ticks are behind home's")
	var c := _order(to, false)
	c["tick"] = u.tick
	u.send(to, c)
	u.step()
	t.check(u.bodies[to].pending_count() == 0 and u.bodies[to].player(0).colony.auto_assign == false, "done on the next tick (%d wait)" % u.bodies[to].pending_count())
	u.awake_rows[to].stay = 0
	_steps(u, Rest.LOOK + 1)
	t.check(u.asleep(to), "and it sleeps again: '%s'" % (Rest.why_awake(u, to) if u.bodies.has(to) else ""))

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
	s.civ_war.rows[3] = {"state": CivWar.St.MARCH}
	t.check(Rest.why_awake(u, to) != "", "a civ's soldiers on their way")
	s.civ_war.rows[3] = {"state": CivWar.St.REST}
	t.check(Rest.why_awake(u, to) == "", "not soldiers who are home again")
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
			["war", 5], ["war", ["x"]], ["war", [0.5]], ["war", [6]], ["war", [-1]], ["war", [0, 0]],
			["books", {}], ["books", {"v": 1, "ticks": 0, "towns": [{}]}], ["books", []]]:
		var d: Dictionary = JSON.parse_string(good)
		d.sim.space.naps[0][1][bad[0]] = bad[1]
		t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s = %s" % bad)
	var older: Dictionary = JSON.parse_string(good)
	older.sim.space.naps[0][1].erase("war")
	t.check(SaveSystem.from_json(JSON.stringify(older), Universe.new()) == "", "one from before wars were kept loads")
	for bad in [[], [[0, {}]], [[g[1]]], "x", [[-3, {}]]]:
		var d: Dictionary = JSON.parse_string(good)
		d.sim.space.naps = bad
		if not (bad is Array and bad.is_empty()):
			t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s" % [bad])

# --- Wars ------------------------------------------------------------------------------------------------------------

## Player 0's town on planet `to` is in a quarrel with a civ: at war, or in the day before one. -> the civ
static func _quarrel(u, to: int, live: bool) -> int:
	for w in [u.home, u.bodies[to]]:
		w.difficulty = Defs.Difficulty.CHILL
		w._set_difficulty(Defs.Difficulty.CHILL)
	var s = u.bodies[to]
	var cid := -1
	for c: int in s.civs.civ_ids():
		if s.civs.life.alive(c) and (cid < 0 or Diplo.phase(c) < Diplo.phase(cid)):
			cid = c
	s.players[0].trade.meet(s, cid, "test")
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1
	var row: Array = s.diplo._row(s, cid, 0)
	row[Diplo.ST] = -80
	row[Diplo.GRUDGE] = 100
	if live:
		row[Diplo.WAR] = 1
	elif s.diplo.has_method("_declare"):
		s.diplo._declare(s, cid, 0, s.tick)
	else:
		row[Diplo.WARN] = maxi(1, s.tick)
	s.diplo._after(s, s.tick)
	return cid

## [the war's row, the day it is declared for]: what must not move while the planet sleeps.
static func _notice(s, cid: int) -> Array:
	var decl = s.diplo.get("decl")
	return [s.diplo.rows[cid * 8].duplicate(), int(decl.get(cid * 8, 0)) if decl is Dictionary else 0]

static func _war_news(s) -> int:
	return s.players[0].trade.news.filter(func(e): return String(e.text).contains("war")).size()

## Another planet a ship could go to, once there are more than one.
static func _other(u, but: int) -> int:
	for sys in range(1, 60):
		for id: int in u.gal().body_ids(sys):
			if id != but and bool(u.gal().body(id).get("landable", false)):
				return id
	return -1

## He declares a war there and flies home: the day of notice runs out and the war starts, like with him beside it.
func test_rest_a_declared_war_starts_while_he_is_away(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var cid := _quarrel(u, to, false)
	t.check(Rest.why_awake(u, to) == "a war" and u.yields(to), "a war to come: '%s'" % Rest.why_awake(u, to))
	var h := F._hash(u)
	var text := JSON.stringify(u.to_dict())
	Rest.wanted_by(u, to)
	Rest.trouble(u, 0, 0)
	Flights.cap_error(u, 0, 5000)
	t.check(F._hash(u) == h and JSON.stringify(u.to_dict()) == text, "asking changes nothing")
	var v = _reload(u)[1]
	_steps(u, 2 * Rest.LOOK)
	_steps(v, 2 * Rest.LOOK)
	t.check(u.awake(to) and F._hash(u) == F._hash(v), "still awake, the same after a load")
	var s = u.bodies[to]
	var n := 0
	while n < 2 * Defs.DAY_TICKS + 100 and u.awake(to) and int(s.diplo.rows[cid * 8][Diplo.WAR]) == 0:
		u.step()
		n += 1
	t.check(u.awake(to), "awake all the time (%d ticks)" % n)
	t.check(int(s.diplo.rows[cid * 8][Diplo.WAR]) == 1 and n > Defs.DAY_TICKS / 2, "the war starts after its notice (%d ticks)" % n)
	_steps(u, 2 * Rest.LOOK)
	t.check(u.awake(to) and u.bodies[to] == s, "and the war that is on keeps it awake")

## His war sleeps with him: out of the game he is sheltered, and it goes on when he is back.
func test_rest_a_war_waits_for_its_owner(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var cid := _quarrel(u, to, true)
	t.check(Rest.why_awake(u, to) == "a war", "a war: '%s'" % Rest.why_awake(u, to))
	_steps(u, 2 * Rest.LOOK)
	t.check(u.awake(to), "he is at home: it goes on")
	u.enqueue_net(Commands.player_offline(0, 0))
	_steps(u, 2 * Rest.LOOK)
	t.check(u.asleep(to), "he has left the game: it sleeps")
	if not u.asleep(to):
		return
	t.check(u.naps[to].war == [0], "it knows whose war it is: %s" % [u.naps[to].war])
	var two := _reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved asleep (%s)" % two[0])
	for w in [u, v]:
		_steps(w, 3 * Rest.LOOK)
		t.check(w.asleep(to), "nobody wakes it without him")
		w.enqueue_net(Commands.player_online(0, 0))
		_steps(w, Rest.LOOK + Rest.CALL + 3)
		t.check(w.awake(to), "he is back: awake")
		_steps(w, 2 * Rest.LOOK)
		t.check(w.awake(to) and int(w.bodies[to].diplo.rows[cid * 8][Diplo.WAR]) == 1, "and it stays so, still at war")
	t.check(F._hash(u) == F._hash(v), "the same on both")

## v0.3.2: while a town's player is out of the game nobody is born there. The same in a town that sleeps.
func test_rest_nobody_is_born_while_he_is_away(t) -> void:
	for off: bool in [false, true]:
		var g := _away()
		var u = g[0]
		var to: int = g[1]
		_steps(u, Rest.LOOK)
		t.check(u.asleep(to), "it sleeps")
		if not u.asleep(to):
			return
		if off:
			u.enqueue_net(Commands.player_offline(0, 0))
			_steps(u, 2)
			var col: int = Relations.K_OFF_SINCE           # he left long ago: his shelter is up
			u.home.relations.cols[col] -= Relations.OFFLINE_GRACE_TICKS + 1
		t.check(u.home.away(0) == off, "away: %s" % off)
		var town: Dictionary = Books._town_of(u.naps[to].books, 0)
		town.merge({"stock": Books._zeros(), "cap": 2000 * Books.K, "beds": 10 * Books.K, "cribs": 2 * Books.K, "born": Books.K}, true)
		town.stock[Defs.Res.BREAD] = 900 * Books.K
		u.naps[to].since -= Defs.DAY_TICKS                 # a day goes by
		_steps(u, Rest.LOOK)
		t.check(int(u.naps[to].books.ticks) == Defs.DAY_TICKS, "the day is counted")
		t.check(int(town.kids) == (0 if off else Books.K), "away %s: %d thousandths of a child" % [off, int(town.kids)])

## One awake planet a player: at another one his war at the first waits, with the same time left, and nobody hears twice.
func test_rest_a_war_gives_way_to_a_cap(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var cid := _quarrel(u, to, false)
	var b := _other(u, to)
	t.check(b > 0, "setup: another planet")
	t.check(Flights.cap_error(u, 0, b) == "" and Flights.cap_error(u, 0, b, false) != "", "he may fly on, but another war may not push it out")
	u.open_body(b)
	u.home.set_present(0, false)
	u.away[0] = [b, 1]
	u._sync_afar()
	var s = u.bodies[to]
	var was := _notice(s, cid)
	var news := _war_news(s)
	var at: int = s.tick
	_steps(u, Rest.LOOK)
	t.check(u.asleep(to) and u.awake(b), "his other planet sleeps: awake %s" % [u.ids])
	if not u.asleep(to):
		return
	var v = _reload(u)[1]
	_steps(u, 5 * Rest.LOOK)
	_steps(v, 5 * Rest.LOOK)
	t.check(u.asleep(to) and u.awake(b) and F._hash(u) == F._hash(v), "and stays asleep while he is there")
	u.away.erase(0)
	u.home.set_present(0, true)
	u._sync_afar()
	_steps(u, 3 * Rest.LOOK)
	t.check(u.awake(to) and u.asleep(b), "he has left the other one: awake %s" % [u.ids])
	if not u.awake(to):
		return
	s = u.bodies[to]
	t.check(s.tick - at <= 4 * Rest.LOOK, "its clock stood still: %d ticks" % (s.tick - at))
	t.check(_notice(s, cid) == was and _war_news(s) == news, "the same notice, told once: %s, %s" % [_notice(s, cid), was])

## Soldiers he sent somewhere walk on when he flies off, for a few days at most.
func test_rest_soldiers_on_the_march_keep_it_awake(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var at: Vector2i = s.player(0).colony.home
	var sq: int = s.army.squads.create(AD.Faction.PLAYER)
	var one: int = s.army.spawn("militia", AD.Faction.PLAYER, at.x * Defs.SUB, at.y * Defs.SUB, sq)
	t.check(Rest.why_awake(u, to) == "", "not a squad at rest: '%s'" % Rest.why_awake(u, to))
	s.army.squads.op[sq] = AD.Op.MOVE
	s.army.state[one] = AD.St.MOVE
	t.check(Rest.why_awake(u, to) != "" and u.yields(to), "a squad on its way")
	s.army.squads.op[sq] = AD.Op.HOLD
	t.check(Rest.why_awake(u, to) == "", "not one that shuffles about its post")
	s.army.squads.op[sq] = AD.Op.MOVE
	Rest._row(u, to).stay = u.tick - Rest.MARCH
	t.check(Rest.why_awake(u, to) == "", "nor one that never gets there")

## An order to an awake planet keeps it awake as long as one that woke it.
func test_rest_an_order_to_an_awake_planet_counts(t) -> void:
	var g := _away()
	var u = g[0]
	var to: int = g[1]
	F._do(u, _order(to, true, 1), 1, to)
	t.check(Rest.why_awake(u, to) == "", "Sam has no town there: '%s'" % Rest.why_awake(u, to))
	F._do(u, _order(to, true), 0, to)
	_steps(u, 2 * Rest.LOOK)
	t.check(u.awake(to) and int(u.awake_rows[to].stay) > u.tick + Rest.STAY - 3 * Rest.LOOK, "his own order counts")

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
