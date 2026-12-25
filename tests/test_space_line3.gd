extends RefCounted
## Five faults a reader found in the ships, the routes and the planets that sleep: each test was red before its repair.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Routes = preload("res://sim/space/routes.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Pad = preload("res://sim/space/pad.gd")
const RT = preload("res://tests/test_space_routes.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const TripsTest = preload("res://tests/test_space_trips.gd")
const F = preload("res://tests/test_space_flights.gd")
const LS = preload("res://net/lockstep.gd")

const R = Defs.Res

# --- Helpers ---------------------------------------------------------------------------------------------------------

## The town there is destroyed, the way the game does it away from home.
static func _gone(s, pid := 0) -> void:
	var was: int = s._acting
	s._town_gone(s.player(pid), s.player(pid).colony)
	s._enter_player(s.players[was])   # (as Sim._rel_restarts ends, in the same tick)

## A second ship with the hero, two people and bread stands on the launch pad of the town there, all out.
## -> [universe, home pad, planet, ship id, pad there]
static func _on_a_pad(t) -> Array:
	var g := RT._two()
	var u = g[0]
	var to: int = g[2]
	var s = u.bodies[to]
	TripsTest._build(s, 0, Pad.KIND)
	var far: Array = Pad.of(s, 0)
	t.check(far.size() == 1, "a pad there: %s" % [far])
	if far.size() != 1:
		return []
	s.player(0).colony.building(far[0]).erase("rk")
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[R.BREAD, 30]]}))
	F._do(u, Commands.space_launch(0, g[1], to))
	var id: int = u.fleet.rows[-1].id if not u.fleet.rows.is_empty() else 0
	if id > 0:
		F._arrive(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var ok: bool = not r.is_empty() and int(r.ph) == Ships.Ph.LOADING and int(r.from) == to and int(r.pad) == far[0] and int(r.get("fuel", 0)) == 1
	t.check(ok and u.where(0) == to, "it stands on the pad there: %s, %s" % [r, u.home.events.slice(-2)])
	return [u, g[1], to, id, far[0]] if ok else []

## Hero, two people and bread fly to `at`, the hero comes home again. -> whether there is a town now
static func _found(u, to: int, at: Vector2i) -> bool:
	var pad := F._rocket(u)
	F._do(u, Commands.space_load(0, pad, {"hero": true, "people": F._people(u, 2), "goods": [[R.BREAD, 60]]}))
	var id: int = u.fleet.rows[-1].id
	F._do(u, Commands.space_launch(0, pad, to, at.x, at.y))
	var r: Dictionary = u.fleet.ship(id)
	if int(r.ph) != Ships.Ph.WAY:
		return false
	r.t1 = u.tick + 2
	for i in 600:                            # a planet asleep has to wake first
		if int(r.ph) != Ships.Ph.WAY:
			break
		u.step()
	if u.population(0, to) < 0:
		return false
	F._do(u, Commands.space_load(0, -id, {"hero": true}), 0, to)
	F._do(u, Commands.space_launch(0, -id, 0), 0, to)
	F._arrive(u, id)
	return u.where(0) == 0

## The town is gone while a ship flies there with the hero and goods, or a child: no tile takes it. It says why, waits, and
## can be sent home, where the hero steps off.
func test_line3_nobody_aboard_can_build_a_town(t) -> void:
	for child in [false, true]:
		var g := RT._two()
		var u = g[0]
		var to: int = g[2]
		var c = u.home.colony
		var want := {"hero": true}
		if child:
			var a: Dictionary = c.agent(F._people(u, 1)[0])
			a["ls"] = Manifest.Families.CHILD
			t.check(not Manifest.Families.can_work(a), "setup: a child: %s" % [a])
			want["people"] = [int(a.id)]
		else:
			want["goods"] = [[R.BREAD, 20]]
		F._do(u, Commands.space_load(0, g[1], want))
		F._do(u, Commands.space_launch(0, g[1], to))
		var id: int = u.fleet.rows[-1].id if not u.fleet.rows.is_empty() else 0
		t.check(id > 0 and int(u.ship(id).phase) == Ships.Ph.WAY, "it flies: %s, %s" % [u.fleet.rows, u.home.events.slice(-2)])
		if id == 0:
			continue
		_gone(u.bodies[to])
		var was := F._count(u)
		F._arrive(u, id)
		var r: Dictionary = u.ship(id)
		t.check(r.phase_name == "waiting" and r.hero and r.get("no_town", false) and not r.full, "it waits, and no place will do: %s" % [r])
		var said: Array = u.home.events + u.bodies[to].events
		t.check(said.any(func(e): return e.contains("nobody on your ship can build")) and not said.any(func(e): return e.contains("Pick")), "he hears why: %s" % [said.slice(-3)])
		t.check(u.why_launch(0, -id, 0) == "", "it may go home: %s" % u.why_launch(0, -id, 0))
		F._do(u, Commands.space_launch(0, -id, 0, u.home.colony.home.x, u.home.colony.home.y))
		if int(u.ship(id).phase) != Ships.Ph.WAY:
			F._do(u, Commands.space_launch(0, -id, 0))
		F._arrive(u, id)
		t.check(u.where(0) == 0 and F._here(u, 0) == [0], "the hero is home: %d %s" % [u.where(0), u.home.events.slice(-2)])
		t.check(Census.diff(was, F._count(u)).is_empty(), "with all they had: %s" % [Census.diff(was, F._count(u))])

# --- 1: a fuelled ship outlives the town -----------------------------------------------------------------------------

func test_line3_the_crew_outlives_the_town(t) -> void:
	var g := _on_a_pad(t)
	if g.is_empty():
		return
	var u = g[0]
	var to: int = g[2]
	var id: int = g[3]
	var s = u.bodies[to]
	var c = s.player(0).colony
	var who: Array = []
	for a in c.agents:
		if who.is_empty() and Manifest._people_error(c, [int(a.id)], {}) == "":
			who.append(int(a.id))
	F._do(u, Commands.space_load(0, g[4], {"hero": true, "people": who, "goods": [[R.BREAD, 10]]}), 0, to)
	var r: Dictionary = u.fleet.ship(id)
	t.check(who.size() == 1 and r.load.has("hero") and r.load.has("people") and r.load.has("goods"), "all aboard: %s" % [r.load.keys()])
	var was: Dictionary = Census.of_load(r.load)
	_gone(s)
	Flights.fly(u)
	r = u.fleet.ship(id)
	t.check(not r.is_empty(), "the ship is still there")
	if r.is_empty():
		return
	t.check(int(r.pad) == -id and int(r.get("fuel", 0)) == 1 and int(r.ph) == Ships.Ph.LOADING, "in the open, with its fuel: %s" % [[r.pad, r.get("fuel"), r.ph]])
	t.check(Census.diff(was, Census.of_load(r.load)).is_empty() and u.where(0) == -id, "nobody lost: %s" % [Census.diff(was, Census.of_load(r.load))])
	t.check(RT._said(u, Flights.PAD_LOST) == 1, "and he is told")
	t.check(u.planets_of(0) == [0], "no town there any more: %s" % [u.planets_of(0)])
	var two := RestTest._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved like that (%s)" % two[0])
	RestTest._steps(u, Rest.LOOK + 10)
	RestTest._steps(two[1], Rest.LOOK + 10)
	t.check(F._hash(two[1]) == F._hash(u), "and the same afterwards")
	t.check(u.bodies.has(to) and int(u.fleet.ship(id).get("pad", 0)) == -id, "the planet stays awake for him")
	var people: int = u.home.player(0).colony.population()
	F._do(u, Commands.space_launch(0, -id, 0), 0, to)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0, "it flies home: %s" % [u.home.events.slice(-1)])
	F._arrive(u, id)
	t.check(u.where(0) == 0 and u.home.player(0).colony.population() == people + 1, "all home: %d of %d" % [u.home.player(0).colony.population(), people + 1])

## Empty, with its hero outside: he can still board and fly home; goods and people there are none.
func test_line3_the_empty_ship_outlives_the_town(t) -> void:
	var g := _on_a_pad(t)
	if g.is_empty():
		return
	var u = g[0]
	var to: int = g[2]
	var id: int = g[3]
	_gone(u.bodies[to])
	Flights.fly(u)
	var r: Dictionary = u.fleet.ship(id)
	t.check(not r.is_empty() and int(r.pad) == -id and int(r.get("fuel", 0)) == 1, "it stands in the open: %s" % [r])
	if r.is_empty():
		return
	F._do(u, Commands.space_load(0, -id, {"goods": [[R.BREAD, 5]]}), 0, to)
	t.check(r.load.is_empty(), "no stores to load from: %s" % [r.load])
	F._do(u, Commands.space_load(0, -id, {"hero": true}), 0, to)
	t.check(r.load.has("hero") and u.where(0) == -id, "the hero boards: %s" % [u.home.events.slice(-1)])
	F._do(u, Commands.space_launch(0, -id, 0), 0, to)
	F._arrive(u, id)
	t.check(u.where(0) == 0, "and is home")

## Without fuel of its own the rocket belongs to the pad: lost with the town, as before.
func test_line3_without_fuel_it_is_lost(t) -> void:
	var g := _on_a_pad(t)
	if g.is_empty():
		return
	var u = g[0]
	u.fleet.ship(g[3]).erase("fuel")
	_gone(u.bodies[g[2]])
	Flights.fly(u)
	t.check(u.fleet.ship(g[3]).is_empty(), "lost: %s" % [u.fleet.ship(g[3])])

## A ship on a route that stands there says what is wrong, with goods aboard and without.
func test_line3_a_route_whose_ship_stands_there(t) -> void:
	var g := RT._two()
	var u = g[0]
	var to: int = g[2]
	var s = u.bodies[to]
	TripsTest._build(s, 0, Pad.KIND)
	for p: int in Pad.of(s, 0):
		s.player(0).colony.building(p).erase("rk")
	RT._stock(u, 0)[R.LOGS] = 40
	RT._stock(u, to)[R.STONE] = 0
	F._do(u, Commands.space_route(0, 0, g[1], RT._rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var id: int = u.fleet.rows[0].id
	RT._look(u, id)
	RT._land(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.from) == to and int(r.pad) > 0 and RT._line(u, id) == "Waiting: not enough stone", "on the pad there: %s, %s" % [RT._line(u, id), r])
	_gone(s)
	RT._look(u, id, 3)
	r = u.fleet.ship(id)
	t.check(not r.is_empty() and RT._line(u, id) == "Waiting: no town there", "empty: %s" % RT._line(u, id))
	if r.is_empty():
		return
	r.load = {"goods": [[R.LOGS, 40]]}
	RT._look(u, id, 3)
	t.check(RT._line(u, id) == "Waiting: no town there" and r.load.goods == [[R.LOGS, 40]], "with goods: %s, %s" % [RT._line(u, id), r.load])
	# Its goods wait for a storage: a planet asleep without a town of his has none, so the ship calls nobody there.
	Rest.put_to_sleep(u, to)
	RT._look(u, id, 3)
	t.check(u.asleep(to) and int(u.naps[to].wake) < 0 and RT._line(u, id) == "Waiting: no town there", "asleep: %s, wake %s" % [RT._line(u, id), u.naps[to].wake])

# --- 2: two routes and one pad ---------------------------------------------------------------------------------------

## Two home pads with a rocket, two pads there. The ship "Moose" is on a route to any free place and waits for stone on one
## of the pads there. -> [universe, home pads, planet, its row, the free pad there]
static func _waits(t) -> Array:
	var g := RT._two()
	var u = g[0]
	var to: int = g[2]
	TripsTest._build(u.home, 0, Pad.KIND)
	for i in 2:
		TripsTest._build(u.bodies[to], 0, Pad.KIND)
	TripsTest._fill(u, 0, 0)
	var pads: Array = Pad.of(u.home, 0)
	var far: Array = Pad.of(u.bodies[to], 0)
	t.check(pads.size() == 2 and far.size() == 2, "pads: %s, %s" % [pads, far])
	if pads.size() != 2 or far.size() != 2:
		return []
	for p: int in far:
		u.bodies[to].player(0).colony.building(p).erase("rk")
	RT._stock(u, 0)[R.IRON] = 0
	RT._stock(u, 0)[R.LOGS] = 40
	RT._stock(u, to)[R.STONE] = 0
	F._do(u, Commands.space_route(0, 0, pads[0], RT._rt(pads[0], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var one: Dictionary = u.fleet.rows[0]
	one["name"] = "Moose"
	RT._look(u, one.id)
	RT._land(u, one.id)
	t.check(int(one.from) == to and far.has(int(one.pad)), "it chose any place and waits on a pad: %s" % [one])
	return [u, pads, to, one, far[1 - far.find(int(one.pad))]] if far.has(int(one.pad)) else []

func test_line3_a_pad_another_ship_stands_on(t) -> void:
	var g := _waits(t)
	if g.is_empty():
		return
	var u = g[0]
	var pads: Array = g[1]
	var one: Dictionary = g[3]
	var free: int = g[4]
	var iron := [[R.IRON, 400, 0]]
	F._do(u, Commands.space_route(0, 0, pads[1], RT._rt(pads[1], iron, [], 0, 1, int(one.pad))))
	t.check(u.fleet.rows.size() == 1 and RT._said(u, Routes.E_AWAY_TAKEN % "Moose") == 1, "refused: %d ships, %s" % [u.fleet.rows.size(), u.home.events.slice(-1)])
	t.check(Routes._pads_error(u, 0, {}, pads[1], RT._rt(pads[1], iron, [], 0, 1, free)) == "", "the free pad is fine")
	t.check(Routes._pads_error(u, 0, {}, pads[1], RT._rt(pads[1], iron)) == "", "any place is fine")
	one.route.on = 0
	t.check(Routes._pads_error(u, 0, {}, pads[1], RT._rt(pads[1], iron, [], 0, 1, int(one.pad))) == "", "a stopped route counts for nothing, as before")
	one.route.on = 1
	t.check(Routes._pads_error(u, 0, one, 0, RT._rt(pads[0], iron, [], 0, 1, int(one.pad))) == "", "nor does the ship itself")

## The other way round: its route is off, another route chooses the pad it stands on, then it is switched on again.
func test_line3_switched_on_where_another_route_goes(t) -> void:
	var g := _waits(t)
	if g.is_empty():
		return
	var u = g[0]
	var pads: Array = g[1]
	var one: Dictionary = g[3]
	var stands := int(one.pad)
	var on_ := RT._rt(pads[0], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])
	var off := on_.duplicate(true)
	off.on = 0
	F._do(u, Commands.space_route(0, one.id, 0, off))
	F._do(u, Commands.space_route(0, one.id, 0, on_))
	t.check(int(one.route.on) == 1, "no other route: off and on again: %s" % [u.home.events.slice(-1)])
	F._do(u, Commands.space_route(0, one.id, 0, off))
	F._do(u, Commands.space_route(0, 0, pads[1], RT._rt(pads[1], [[R.IRON, 400, 0]], [], 0, 1, stands)))
	t.check(u.fleet.rows.size() == 2, "a route to the pad it stands on: %s" % [u.home.events.slice(-1)])
	if u.fleet.rows.size() != 2:
		return
	var two: Dictionary = u.fleet.rows[1]
	two["name"] = "Goose"
	F._do(u, Commands.space_route(0, one.id, 0, on_))
	t.check(int(one.route.on) == 0 and RT._said(u, Routes.E_AWAY_TAKEN % "Goose") == 1, "refused: on %s, %s" % [one.route.on, u.home.events.slice(-1)])
	# Its own route names the free pad: it stands on the other one all the same.
	var named := on_.duplicate(true)
	named.b = g[4]
	F._do(u, Commands.space_route(0, one.id, 0, named))
	t.check(int(one.route.on) == 0 and RT._said(u, Routes.E_AWAY_TAKEN % "Goose") == 2, "names another pad, refused: on %s, %s" % [one.route.on, u.home.events.slice(-1)])
	two.route.on = 0
	t.check(Routes._pads_error(u, 0, one, 0, named) == "", "names another pad, the other one is stopped: fine")
	two.route.on = 1
	two.route.b = g[4]
	t.check(Routes._pads_error(u, 0, one, 0, on_) == "", "the other one goes to the free pad: fine")
	two.route.b = stands
	two.route.on = 0
	t.check(Routes._pads_error(u, 0, one, 0, on_) == "", "the other one is stopped: fine")
	# At home its pad has a number too, of another planet: the same number there means nothing.
	two.route.on = 1
	two.route.b = pads[0]
	var home := one.duplicate(true)
	home.from = 0
	home.pad = pads[0]
	t.check(Routes._pads_error(u, 0, home, 0, on_) == "", "it stands at home: fine")

# --- 3: a new town starts its own books ------------------------------------------------------------------------------

static func _day_row(day: int, made: int) -> Array:
	var goods := Defs.zeros()
	goods[R.LOGS] = made
	return [day, 2] + Defs.zeros() + goods + [0] + Defs.zeros() + [0]

func test_line3_a_new_town_starts_its_own_books(t) -> void:
	for how in ["last sleep", "diary"]:
		var g := RestTest._away()
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		var at: Vector2i = u.good_spots(to, 0)[0]
		u.step()
		var w: Dictionary = Rest._row(u, to)
		if how == "diary":
			w.diary._day = int(s.day)
			w.diary._rows = {0: [_day_row(int(s.day) - 1, 0), _day_row(int(s.day), 50)]}
			w.sum = w.diary.canonical()
		else:
			var old: Dictionary = Books.sleep(s, null, {}).books
			Books._town_of(old, 0).make[R.LOGS] = 50 * Books.K
			w.last = old
		u.step()
		t.check(not _made(w, s, how), "%s: a town that lives keeps them" % how)
		_gone(s)
		# The ids of the next town go on from the old one's: with no town to carry that number, the planet does.
		var h := [s.state_hash(), LS.slice_hash(s, "w:clock")]
		s.world.next_id += 1
		t.check(s.state_hash() != h[0] and LS.slice_hash(s, "w:clock") != h[1], "%s: the next id is in both hashes" % how)
		s.world.next_id -= 1
		t.check([s.state_hash(), LS.slice_hash(s, "w:clock")] == h, "%s: and nothing else changed" % how)
		u.step()
		var two := RestTest._reload(u)
		t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "%s: saved without a town (%s)" % [how, two[0]])
		for v in [u, two[1]]:
			t.check(_found(v, to, at), "%s: a new town there: %s" % [how, v.home.events.slice(-1)])
			if v.population(0, to) < 0 or not v.bodies.has(to):
				return
			Rest.put_to_sleep(v, to)
			var b: Dictionary = Books._town_of(v.naps[to].books, 0)
			t.check(not b.is_empty() and int(b.make[R.LOGS]) == 0, "%s: the new town makes nothing yet: %s" % [how, b.get("make")])
		t.check(F._hash(two[1]) == F._hash(u), "%s: the same on the machine that had loaded" % how)

## Would this town sleep without making logs?
static func _made(w: Dictionary, s, _how: String) -> bool:
	return int(Books._town_of(Books.sleep(s, w.diary, w.last).books, 0).make[R.LOGS]) == 0

# --- 4: a ship that can't land keeps no planet awake -----------------------------------------------------------------

func test_line3_a_ship_that_cant_land_keeps_nobody_awake(t) -> void:
	var g := RT._two()
	var u = g[0]
	var to: int = g[2]
	var at: Vector2i = u.good_spots(to, 0)[0]
	RT._stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], RT._rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	RT._look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	_gone(u.bodies[to])
	RT._jump(u, int(r.t1) - u.tick)
	t.check(int(r.ph) == Ships.Ph.WAY and Rest.needs(u, r, to), "it has just come, the planet is awake for it: %s" % [r])
	RT._jump(u, Rest.SOON + 1)
	r.route.on = 0
	t.check(Rest.needs(u, r, to), "a ship he has to land by hand: as before, while he is online")
	r.route.on = 1
	t.check(not Rest.needs(u, r, to), "on its route it can't land without a town: no reason to stay awake")
	Rest._row(u, to).stay = 0
	RestTest._steps(u, Rest.LOOK + 2)
	t.check(u.asleep(to) and int(r.ph) == Ships.Ph.WAY, "it sleeps: '%s'" % (Rest.why_awake(u, to) if u.bodies.has(to) else ""))
	if not u.asleep(to):
		return
	RestTest._steps(u, Rest.LOOK * 3)
	t.check(u.asleep(to), "and nobody wakes it")
	var two := RestTest._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved like that (%s)" % two[0])
	t.check(_found(u, to, at), "a new town there: %s" % [u.home.events.slice(-1)])
	for i in Flights.RETRY + Routes.STEP * 4:
		if int(r.ph) != Ships.Ph.WAY:
			break
		u.step()
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == to, "and the ship lands: %s" % [r])

# --- 5: an empty ship needs its ground, town or not ------------------------------------------------------------------

func test_line3_an_empty_ship_and_no_town(t) -> void:
	for built in [false, true]:
		var g := RT._two()
		var u = g[0]
		var to: int = g[2]
		RT._stock(u, 0)[R.LOGS] = 0
		var goods := [[[R.LOGS, 40, 0]], [[R.STONE, 9, 0]]]
		F._do(u, Commands.space_route(0, 0, g[1], RT._rt(g[1], goods[0], goods[1], 3)))
		var id: int = u.fleet.rows[0].id
		RT._look(u, id)
		var r: Dictionary = u.fleet.ship(id)
		F._do(u, Commands.space_route(0, id, 0, RT._rt(g[1], goods[0], goods[1], 3, 0)))
		var s = u.bodies[to]
		var at := Manifest.near_town(s, 0, Routes.BARE)
		F._do(u, Commands.space_land(0, id, at.x, at.y))
		t.check(int(r.ph) == Ships.Ph.WAY and r.load.is_empty() and r.at == [at.x, at.y], "empty, a place by hand: %s" % [r])
		_gone(s)
		if built:
			s.world.blocked[Defs.tkey(at.x, at.y)] = 1
		RT._jump(u, int(r.t1) - u.tick)
		if built:
			t.check(int(r.ph) == Ships.Ph.WAY and r.at.is_empty(), "it stays up there: %s" % [r])
			t.check(RT._said(u, "Pick another place for your ship") == 1, "and says so once: %s" % [u.home.events.slice(-2)])
		else:
			t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == to and r.at == [at.x, at.y], "free ground: it lands there: %s" % [r])
