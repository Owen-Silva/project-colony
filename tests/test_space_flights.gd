extends RefCounted
## Lane space-wire: loading, launching, flying and landing through the orders players give (sim/space/flights.gd), with
## nobody and nothing lost or doubled on the way. Findings 6 and 7 of rev-1222-space have a test each.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const Rest = preload("res://sim/space/rest.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")
const Look = preload("res://sim/look.gd")
const MeView = preload("res://game/me_view.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Home with a full rocket on player 0's pad, and Sam (player 1) in a town of his own. -> [universe, pad id, planet]
static func _game() -> Array:
	var u = Universe.around(PadTest._town(0))
	u.home.add_player("Sam", "", 1)
	u.home.colony.stock[Defs.Res.BREAD] = 300
	return [u, _rocket(u), u.target()]

## The same with families, who have landed: only the public share of the goods may go along.
static func _family_game() -> Array:
	var was: bool = PadTest.Sim.citizens_new_worlds
	PadTest.Sim.citizens_new_worlds = true
	var g := _game()
	PadTest.Sim.citizens_new_worlds = was
	for i in 2:
		g[0].step()
	g[0].home.colony.cit.deposit(0, Defs.Res.BREAD, 300)      # _game's bread, which nobody had written down yet
	return g

static func _rocket(u) -> int:
	var b := PadTest._pad(u.home)
	b["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	return int(b.id)

static func _people(u, n: int) -> Array:
	var c = u.home.player(0).colony
	var out: Array = []
	for a in c.agents:
		if out.size() < n and Manifest._people_error(c, [int(a.id)], {}) == "" and Manifest.Families.can_work(a):
			out.append(int(a.id))
	return out

## One order with the clock standing still.
static func _do(u, cmd: Dictionary, by := 0, body := 0) -> void:
	cmd["by"] = by
	if body != 0:
		cmd["body"] = body
	u.enqueue_net(cmd)
	u.apply_due()

static func _count(u) -> Dictionary:
	var d := {}
	for id in u.ids:
		d = Census.add(d, Census.of_sim(u.bodies[id]))
	for r in u.fleet.rows:
		d = Census.add(d, Census.of_load(r.load))
	return d

static func _hash(u) -> String:
	return str([u.space_hash()] + u.ids.map(func(id): return u.bodies[id].state_hash()))

static func _here(u, pid: int) -> Array:
	return u.ids.filter(func(id): return u.bodies[id].player(pid) != null and u.bodies[id].players[pid].present)

## The ship is over its planet now.
static func _arrive(u, id: int) -> void:
	u.fleet.ship(id).t1 = u.tick
	Flights.fly(u)
	u._sync_afar()
	Rest.gather(u)

# --- The tests -------------------------------------------------------------------------------------------------------

## A new town has wage jobs if its founder's town at home has them, and its people keep the skills they learned.
func test_flights_a_new_town_keeps_jobs_and_skills(t) -> void:
	for on in [true, false]:
		var g := _family_game()
		var u = g[0]
		var to: int = g[2]
		var c = u.home.player(0).colony
		t.check(c.cit != null and c.agents.size() > 2, "setup: families at home")
		if on:
			c.cit_host.jobs_switch_on(true)
		t.check(c.cit.jobs_on == on, "setup: jobs at home")
		var ids := _people(u, 2)
		if on:
			for i in 2:
				c.cit.sk.xp[ids[i] * c.cit.sk.SK] = 4000 + 1000 * i
		var was := _count(u)
		_do(u, Commands.space_load(0, g[1], {"people": ids, "goods": [[Defs.Res.BREAD, 40]]}))
		var at: Vector2i = u.good_spots(to, 0)[0]
		_do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
		_arrive(u, 1)
		var there = u.bodies[to].player(0).colony
		t.check(there != null and there.agents.size() == 2, "a town of two")
		t.check(there.cit.jobs_on == on and there.cit_jobs == on, "jobs there as at home: %s" % on)
		if on and there.cit.sk != null:
			var xp: Array = there.agents.map(func(a): return int(there.cit.sk.xp[int(a.id) * there.cit.sk.SK]))
			xp.sort()
			t.check(xp == [4000, 5000], "their skills came along: %s" % [xp])
		t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])
		var v = Universe.new()
		t.check(SaveSystem.from_json(SaveSystem.to_json(u, 1), v) == "" and _hash(v) == _hash(u), "saved and loaded")
		for w in [u, v]:
			for i in 300:
				w.step()
		t.check(_hash(v) == _hash(u), "and both play on alike")

func test_flights_there_and_back(t) -> void:
	var g := _game()
	var u = g[0]
	var to: int = g[2]
	var was := _count(u)
	var ids := _people(u, 2)
	t.check(ids.size() == 2 and to > 0, "two people can go")
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": ids, "goods": [[Defs.Res.BREAD, 40]]}))
	t.check(u.fleet.rows.size() == 1 and _here(u, 0) == [] and u.where(0) == -1 and u.online(0), "all aboard, the hero stands nowhere")
	t.check(Census.diff(was, _count(u)).is_empty(), "loaded: %s" % [Census.diff(was, _count(u))])
	_do(u, Commands.space_unload(0, g[1]))
	t.check(u.fleet.rows.is_empty() and _here(u, 0) == [0] and u.where(0) == 0, "out again, the rocket stays")
	t.check(Census.diff(was, _count(u)).is_empty(), "unloaded: %s" % [Census.diff(was, _count(u))])
	ids = _people(u, 2)
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": ids, "goods": [[Defs.Res.BREAD, 40]]}))
	var spots: Array = u.good_spots(to, 0)
	t.check(not spots.is_empty() and u.landing(to, spots[0].x, spots[0].y) == "", "there is a good place to land")
	t.check(u.why_launch(0, g[1], to) == "", "it may go: %s" % u.why_launch(0, g[1], to))
	_do(u, Commands.space_launch(0, g[1], to, spots[0].x, spots[0].y))
	var r: Dictionary = u.ship(2)
	t.check(not r.is_empty() and r.phase_name == "on the way" and r.end - r.start == u.trip_ticks(0, to), "on its way")
	t.check(not PadTest._pad(u.home).has("rk") and not u.bodies.has(to), "the pad is empty, the planet still nobody's")
	_do(u, Commands.space_name(0, 2, "  Moon\nBird  "))
	t.check(u.ship(2).name == "Moon Bird", "the ship has a name")
	_arrive(u, 2)
	t.check(u.bodies.has(to) and _here(u, 0) == [to] and u.where(0) == to and u.population(0, to) == 2, "landed, a town of two")
	t.check(Census.diff(was, _count(u)).is_empty(), "landed: %s" % [Census.diff(was, _count(u))])
	for i in 40:
		u.step()
	was = _count(u)
	_do(u, Commands.space_load(0, -2, {"hero": true}), 0, to)
	_do(u, Commands.space_launch(0, -2, 0), 0, to)
	t.check(u.ship(2).get("phase_name") == "on the way" and _here(u, 0) == [], "the same ship flies home once")
	_arrive(u, 2)
	t.check(_here(u, 0) == [0] and u.where(0) == 0 and u.fleet.rows.is_empty(), "home, on his own pad")
	t.check(Pad.state(PadTest._pad(u.home)) == Pad.FILLING, "the rocket stands there with an empty tank")
	t.check(Census.diff(was, _count(u)).is_empty(), "back: %s" % [Census.diff(was, _count(u))])

func test_flights_badly_shaped_orders(t) -> void:
	var g := _game()
	var u = g[0]
	_do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 10]]}))
	var h := _hash(u)
	var n := 0
	for bad in [Vector2(1, 2), PackedInt32Array([1]), RefCounted.new(), "1", null, 1.5, [1], {}, true]:
		for cmd in [{"type": "space_load", "pad": g[1], "want": {"people": [bad]}}, {"type": "space_load", "pad": g[1], "want": {"goods": [[bad, 1]]}},
				{"type": "space_load", "pad": g[1], "want": {"goods": [[1, bad]]}}, {"type": "space_load", "pad": bad, "want": {"hero": true}},
				{"type": "space_unload", "pad": bad}, {"type": "space_launch", "pad": g[1], "to": bad}, {"type": "space_launch", "pad": bad, "to": g[2]},
				{"type": "space_launch", "pad": g[1], "to": g[2], "x": bad, "y": 3}, {"type": "space_land", "ship": bad, "x": 1, "y": 1},
				{"type": "space_land", "ship": 1, "x": 1, "y": bad}, {"type": "space_name", "ship": bad, "name": "A"}]:
			_do(u, cmd)
			n += 1
		if not bad is String:
			_do(u, {"type": "space_name", "ship": 1, "name": bad})
		if not bad is Dictionary:
			_do(u, {"type": "space_load", "pad": g[1], "want": bad})
	t.check(_hash(u) == h, "%d orders with something odd in them change nothing" % n)

## The rocket order on an EMPTY pad, where one that slipped through would start a rocket.
func test_flights_badly_shaped_rocket_orders(t) -> void:
	var u = _game()[0]
	var b := PadTest._pad(u.home)
	b.erase("rk")
	var h := _hash(u)
	for bad in [Vector2(1, 2), PackedInt32Array([1]), RefCounted.new(), "1", str(b.id), null, 1.5, [1], [b.id], {}]:
		_do(u, {"type": "space_rocket", "pad": bad, "on": true})
		_do(u, {"type": "space_rocket", "pad": int(b.id), "on": bad})
	_do(u, {"type": "space_rocket", "pad": true, "on": true})
	_do(u, {"type": "space_rocket", "pad": int(b.id), "on": 1})
	t.check(not b.has("rk") and _hash(u) == h, "a list, a text or half a number starts no rocket")
	_do(u, {"type": "space_rocket", "pad": float(b.id), "on": true})
	t.check(b.has("rk"), "the same order off the wire does")

## Finding 6: only the owner, only where the ship is.
func test_flights_only_the_owner(t) -> void:
	var g := _game()
	var u = g[0]
	_do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 10]]}), 1)
	t.check(u.fleet.rows.is_empty(), "Sam can't load another player's rocket")
	_do(u, Commands.space_load(0, g[1], {"hero": true}))
	var h := _hash(u)
	_do(u, Commands.space_load(0, g[1], {"hero": true}), 1)
	_do(u, Commands.space_unload(0, g[1]), 1)
	_do(u, Commands.space_launch(0, g[1], g[2]), 1)
	_do(u, Commands.space_name(0, 1, "Mine"), 1)
	_do(u, Commands.space_launch(0, g[1], g[2]), 7)
	t.check(_hash(u) == h, "nor fly, empty or name it")
	t.check(Manifest.load_ship(u.fleet, 1, u.home, {"hero": true}, 1, 0) == Manifest.E_NOT_YOURS, "the pieces ask whose it is")
	t.check(Manifest.load_ship(u.fleet, 1, u.home, {"goods": [[Defs.Res.BREAD, 1]]}, 0, g[2]) == Manifest.E_ELSEWHERE, "and where it is")
	_do(u, Commands.space_launch(0, g[1], g[2]))
	h = _hash(u)
	_do(u, Commands.space_land(0, 1, 100, 100), 1)
	t.check(_hash(u) == h and u.fleet.ship(1).at == [], "nor pick where it lands")
	u.fleet.ship(1).t1 = u.tick
	t.check(Manifest.land_ship(u.fleet, 1, u.home, u.tick, {}, 0) == Manifest.E_ELSEWHERE, "a ship lands only where it flew to")

## Finding 7: the hero of a player with no town anywhere comes back too.
func test_flights_lost_ship(t) -> void:
	var g := _game()
	var u = g[0]
	_do(u, Commands.space_load(0, g[1], {"hero": true, "goods": [[Defs.Res.BREAD, 10]]}))
	_do(u, Commands.space_launch(0, g[1], g[2]))
	t.check(Flights.lose(u, 1) == "" and _here(u, 0) == [0] and u.where(0) == 0 and u.fleet.rows.is_empty(), "back at his town, the bread is gone")
	var p = u.home.add_visitor("Kim", "", 2, u.home.colony.home)
	u.home.set_present(p.pid, false)
	var id: int = u.fleet.add(p.pid, 0, 0, u.tick)
	u.fleet.ship(id).load = {"hero": {"name": "Kim", "civ": "", "color": 2, "hp": 5, "cold": 0, "air": 0, "pack": []}}
	u.away[p.pid] = [-id, 1]
	u.fleet.launch(id, g[2], u.tick, 0)
	var why := Flights.lose(u, id)
	t.check(why == "" and _here(u, p.pid) == [0] and u.where(p.pid) == 0 and u.fleet.rows.is_empty(), "no town: back where a game starts (%s)" % why)

func test_flights_rocket_gone_under_the_crew(t) -> void:
	var g := _game()
	var u = g[0]
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": _people(u, 1), "goods": [[Defs.Res.BREAD, 10]]}))
	var was := _count(u)
	PadTest._pad(u.home).erase("rk")
	Flights.fly(u)
	t.check(_here(u, 0) == [0] and u.where(0) == 0 and u.fleet.rows.is_empty(), "everyone got out")
	t.check(Census.diff(was, _count(u)).is_empty(), "with all they had: %s" % [Census.diff(was, _count(u))])

func test_flights_refused_with_a_reason(t) -> void:
	var g := _game()
	var u = g[0]
	t.check(u.why_launch(0, g[1], g[2]) == Flights.E_LOAD_FIRST, "an empty ship stays")
	_do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 10]]}))
	t.check(u.why_launch(0, g[1], g[2]) == Manifest.E_FOUND, "goods alone start no town")
	t.check(u.why_launch(0, g[1], 0) != "" and u.why_launch(0, g[1], g[2] + 1) == Flights.E_TOO_FAR, "only the one planet")
	t.check(u.why_launch(0, g[1] + 99999, g[2]) == Flights.E_PAD_GONE and u.why_launch(1, g[1], g[2]) != "", "his own pad")
	_do(u, Commands.space_load(0, g[1], {"people": _people(u, 1)}))
	t.check(u.why_launch(0, g[1], g[2]) == "", "with somebody who can work it may go")
	for i in u.AWAY_PER_WORLD:
		u.fleet.launch(u.fleet.add(1, 0, 0, 0), 5000 + i, 0, 0)
	t.check(u.why_launch(0, g[1], g[2]) == Flights.E_WORLD_CAP, "too many planets")
	u.fleet.rows = u.fleet.rows.slice(0, 1)
	u.fleet.launch(u.fleet.add(0, 0, 0, 0), 5000, 0, 0)
	t.check(u.why_launch(0, g[1], g[2]).begins_with("You can run one town"), "one town away from home each")

func test_flights_saved_on_the_way_and_offline(t) -> void:
	var g := _game()
	var u = g[0]
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": _people(u, 2)}))
	_do(u, Commands.space_launch(0, g[1], g[2], at.x, at.y))
	u.fleet.ship(1).t1 = u.tick + 20
	u.enqueue_net(Commands.player_offline(0, 0))
	for i in 10:
		u.step()
	var v = Universe.new()
	var why := SaveSystem.from_json(SaveSystem.to_json(u, 1), v)
	t.check(why == "" and _hash(v) == _hash(u), "saved on the way (%s)" % why)
	for i in 30:
		u.step()
		v.step()
	t.check(_hash(v) == _hash(u) and u.population(0, g[2]) == 2, "both landed it alike, also with the look copy of only one")
	t.check(_here(u, 0) == [] and u.where(0) == g[2] and not u.online(0), "its player is away: nobody sees him")
	u.enqueue_net(Commands.player_online(0, 0))
	u.step()
	t.check(_here(u, 0) == [g[2]], "he comes back on the planet he flew to")

## What another player's screen asks before it draws the first player's hero at home: not while he is aboard a ship or on
## another planet, in the game or out of it.
func test_flights_nobody_sees_a_hero_who_is_aboard(t) -> void:
	var g := _game()
	var u = g[0]
	t.check(MeView.present(u.home, 0) and MeView.present(u.home, 1), "setup: two heroes at home")
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": _people(u, 2)}))
	u.step()
	t.check(not MeView.present(u.home, 0), "aboard, in the game")
	_do(u, Commands.space_launch(0, g[1], g[2], at.x, at.y))
	u.enqueue_net(Commands.player_offline(0, 0))
	for i in 3:
		u.step()
	t.check(not u.online(0) and u.where(0) == -1, "setup: he left the game on his way")
	t.check(not MeView.present(u.home, 0), "aboard, out of the game")
	_arrive(u, 1)
	u.step()
	t.check(u.where(0) == g[2] and not MeView.present(u.home, 0) and not MeView.present(u.bodies[g[2]], 0), "landed, still out of the game: on neither planet")
	u.enqueue_net(Commands.player_online(0, 0))
	for i in 3:
		u.step()
	t.check(MeView.present(u.bodies[g[2]], 0) and not MeView.present(u.home, 0), "back: on the planet he flew to")
	t.check(MeView.present(u.home, 1), "and the other one stood at home all the time")

# --- A full town -----------------------------------------------------------------------------------------------------

## The hero and three of his people fly home from the other planet while home grows to `size`. -> [universe, planet away].
static func _over_home(size: int, hero := true) -> Array:
	var g := _game()
	var u = g[0]
	var to: int = g[2]
	ShipTest._grow(u.home, 0, 3)      # a new town has five people, and the last grown one may not leave
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": _people(u, 5), "goods": [[Defs.Res.BREAD, 40]]}))
	var spot: Vector2i = u.good_spots(to, 0)[0]
	_do(u, Commands.space_launch(0, g[1], to, spot.x, spot.y))
	_arrive(u, 1)
	var ids: Array = u.bodies[to].player(0).colony.agents.map(func(a): return int(a.id)).slice(0, 3)
	_do(u, Commands.space_load(0, -1, {"hero": hero, "people": ids, "goods": [[Defs.Res.BREAD, 5]]}), 0, to)
	_do(u, Commands.space_launch(0, -1, 0), 0, to)
	var c = u.home.colony
	ShipTest._grow(u.home, 0, size - c.agents.size())
	return [u, to]

static func _copy(u):
	var v = Universe.new()
	var err = SaveSystem.from_json(SaveSystem.to_json(u, 1), v)
	if not err.is_empty():
		push_error(str(err))
	return v

func test_flights_full_town_lets_the_hero_down(t) -> void:
	var g := _over_home(Defs.POP_MAX + 1)
	var u = g[0]
	var to: int = g[1]
	var way: Dictionary = u.ship(1)
	t.check(way.phase_name == "on the way" and way.people == 3 and way.hero and not way.full, "on the way home: %s" % [way])
	t.check(u.home.colony.agents.size() == Defs.POP_MAX + 1, "home has %d" % u.home.colony.agents.size())
	t.check(u.why_launch(0, -1, to) == Flights.E_NOT_HERE, "a ship on its way can't be sent on: %s" % u.why_launch(0, -1, to))
	var was := _count(u)
	var v = _copy(u)
	for m in [u, v]:
		_arrive(m, 1)
		var r: Dictionary = m.ship(1)
		t.check(_here(m, 0) == [0] and m.where(0) == 0, "the hero is down: %s, %d" % [_here(m, 0), m.where(0)])
		t.check(r.get("phase_name") == "waiting" and r.people == 3 and not r.hero and r.goods == [[Defs.Res.BREAD, 5]] and r.full and r.fuel, "the others wait: %s" % [r])
		t.check(Census.diff(was, _count(m)).is_empty(), "hero down: %s" % [Census.diff(was, _count(m))])
		t.check(m.home.events.has(Flights.HERO_ONLY), "he is told why")
	t.check(_hash(u) == _hash(v), "the saved copy did the same")
	var w = _copy(u)
	t.check(_hash(w) == _hash(u), "a ship that waits is saved as it is")
	# Sent on, saved again on the way, and down at the other town.
	for m in [u, w]:
		t.check(m.why_launch(0, -1, 0) != "" and m.why_launch(0, -1, to) == "", "it may go back: %s" % m.why_launch(0, -1, to))
		_do(m, Commands.space_launch(0, -1, to))
		var r: Dictionary = m.ship(1)
		t.check(r.phase_name == "on the way" and r.from == 0 and r.to == to and r.end - r.start == m.trip_ticks(0, to), "sent on: %s" % [r])
	t.check(_hash(w) == _hash(u), "sent on alike")
	w = _copy(u)
	for m in [u, w]:
		if m.asleep(to):
			Rest.wake(m, to)
		_arrive(m, 1)
		t.check(m.bodies[to].player(0).colony.agents.size() == 5 and m.ship(1).get("people", 0) == 0, "landed with everybody: %s" % [m.ship(1)])
		t.check(m.where(0) == 0 and _here(m, 0) == [0], "the hero stayed at home")
		t.check(Census.diff(was, _count(m)).is_empty(), "sent on and landed: %s" % [Census.diff(was, _count(m))])
	t.check(_hash(w) == _hash(u), "landed alike")

func test_flights_full_town_and_no_hero(t) -> void:
	var g := _over_home(Defs.POP_MAX + 1, false)
	var u = g[0]
	var was := _count(u)
	_arrive(u, 1)
	t.check(u.ship(1).phase_name == "waiting" and u.ship(1).people == 3, "nobody gets out: %s" % [u.ship(1)])
	var c = u.home.colony
	# The places the game offers him. The last one is the ground near his town, not his own pad.
	var spots: Array = u.good_spots(0, 0)
	t.check(not spots.is_empty(), "a full town still has places to pick")
	if spots.is_empty():
		return
	var near: Vector2i = spots.back()
	t.check(Manifest.pad_under(u.home, 0, near) == 0, "a place near the town: %s" % [spots])
	t.check(Manifest.put_error(u.home, 0, u.fleet.ship(1).load, near) == Manifest.E_POP, "only the full town is in the way there")
	_do(u, Commands.space_land(0, 1, near.x, near.y))
	t.check(u.ship(1).phase_name == "waiting" and u.ship(1).at == near, "a place he picks stays picked: %s" % [u.ship(1)])
	t.check(Census.diff(was, _count(u)).is_empty(), "it waits: %s" % [Census.diff(was, _count(u))])
	c._kill(c.agents.back(), "a test")
	was = Census.add(_count(u), Census.of_load({"goods": Pad.parts()}))      # no pad under it: it is taken apart
	u.tick += 1
	Flights.fly(u)
	t.check(c.agents.size() == Defs.POP_MAX + 3 and u.ship(1).get("people", 0) == 0, "room again: it lands by itself, %d in town" % c.agents.size())
	t.check(Census.diff(was, _count(u)).is_empty(), "landed: %s" % [Census.diff(was, _count(u))])

# --- Home off a pad --------------------------------------------------------------------------------------------------

## The hero flies home alone and lands on the ground near his town. -> [universe, the ship's id].
static func _home_off_a_pad(t) -> Array:
	var g := _game()
	var u = g[0]
	var to: int = g[2]
	_do(u, Commands.space_load(0, g[1], {"hero": true, "people": _people(u, 2)}))
	var spot: Vector2i = u.good_spots(to, 0)[0]
	_do(u, Commands.space_launch(0, g[1], to, spot.x, spot.y))
	_arrive(u, 1)
	_do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	var ground := Vector2i(-1, -1)
	for q: Vector2i in u.good_spots(0, 0):
		if Manifest.pad_under(u.home, 0, q) == 0:
			ground = q
	t.check(ground.x >= 0, "home has a place that is no pad")
	_do(u, Commands.space_launch(0, -1, 0, ground.x, ground.y), 0, to)
	t.check(u.ship(1).get("phase_name") == "on the way", "on the way home: %s" % [u.ship(1)])
	return [u, 1]

## The whole rocket used to be gone without a word.
func test_flights_a_ship_off_a_pad_is_taken_apart(t) -> void:
	var u = _home_off_a_pad(t)[0]
	var c = u.home.player(0).colony
	c.stock[Defs.Res.BREAD] = 0            # room for all of it
	t.check(c.storage_free() >= 120, "there is room: %d" % c.storage_free())
	var was := Census.add(_count(u), Census.of_load({"goods": [[Defs.Res.STEEL, 48], [Defs.Res.ALLOY, 40], [Defs.Res.ENGINE, 8], [Defs.Res.ELECTRONICS, 24]]}))
	u.home.events.clear()
	_arrive(u, 1)
	t.check(u.fleet.rows.is_empty() and _here(u, 0) == [0], "down, the hero is home: %s" % [u.fleet.rows])
	t.check(Census.diff(was, _count(u)).is_empty(), "all it was built of is in storage: %s" % [Census.diff(was, _count(u))])
	t.check(u.home.events.any(func(e): return e.begins_with(Flights.APART.get_slice("%", 0)) and e.ends_with(Flights.APART_IN)), "and he is told: %s" % [u.home.events])
	t.check(u.home.events.any(func(e): return e.contains("8 engines")), "engines are counted: %s" % [u.home.events])

func test_flights_parts_wait_for_room(t) -> void:
	var u = _home_off_a_pad(t)[0]
	var c = u.home.player(0).colony
	c.stock[Defs.Res.STONE] += c.storage_free() - 7
	var was := Census.add(_count(u), Census.of_load({"goods": Pad.parts()}))
	u.home.events.clear()
	_arrive(u, 1)
	t.check(Manifest.goods_in(u.fleet.ship(1).get("load", {})) == 113, "7 fit, 113 stay aboard: %s" % [u.ship(1)])
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])
	t.check(u.home.events.any(func(e): return e.ends_with(Flights.APART_WAIT % 113)), "and he is told: %s" % [u.home.events])
	var w = _copy(u)
	t.check(_hash(w) == _hash(u), "saved as it is")
	for m in [u, w]:
		var mc = m.home.player(0).colony
		mc.stock[Defs.Res.STONE] = 0
		var before := _count(m)
		_do(m, Commands.space_unload(0, -1))
		t.check(m.fleet.rows.is_empty(), "now all of it, and the ship is gone: %s" % [m.fleet.rows])
		t.check(Census.diff(before, _count(m)).is_empty(), "and not a second time: %s" % [Census.diff(before, _count(m))])
	t.check(_hash(w) == _hash(u), "alike after a load")

# --- A pad that is lost ----------------------------------------------------------------------------------------------

## A ship on a pad away from home keeps its fuel when that pad is taken down or falls: he is not left there for good.
func test_flights_a_lost_pad_leaves_the_way_home(t) -> void:
	for down in [true, false]:
		var g := _game()
		var u = g[0]
		var to: int = g[2]
		_do(u, Commands.space_load(0, g[1], {"people": _people(u, 2)}))
		var spot: Vector2i = u.good_spots(to, 0)[0]
		_do(u, Commands.space_launch(0, g[1], to, spot.x, spot.y))
		_arrive(u, 1)
		var s = u.bodies[to]
		var at := PadTest._spot(s, 9, 9)
		var pad := int(PadTest._add(s, "launch_pad", at.x, at.y).id)
		_do(u, Commands.space_load(0, _rocket(u), {"hero": true}))
		_do(u, Commands.space_launch(0, g[1], to))
		var id: int = u.fleet.next_id - 1
		_arrive(u, id)
		t.check(int(u.fleet.ship(id).get("pad", 0)) == pad, "he landed on his pad there: %s" % [u.fleet.ship(id)])
		_do(u, Commands.space_load(0, pad, {"hero": true}), 0, to)
		var w = _copy(u)
		t.check(_hash(w) == _hash(u), "saved as it is")
		for m in [u, w]:
			var mc = m.bodies[to].player(0).colony
			m.bodies[to].events.clear()
			if down:
				mc.deconstruct(pad)
			else:
				mc._release_all_for(pad)
				mc._remove_building(mc.building(pad))
			Flights.fly(m)
			var r: Dictionary = m.fleet.ship(id)
			t.check(mc.building(pad) == null and int(r.get("fuel", 0)) == 1 and int(r.get("pad", 0)) == -id and m.where(0) == -id, "taken down %s: no pad, the fuel and the hero stay: %s" % [down, r])
			var told: Array = m.bodies[to].events
			t.check(told.has(Flights.PAD_LOST) and not told.any(func(e): return e.contains("scrapped")), "he is told, and nothing else: %s" % [told])
			Flights.fly(m)
			t.check(told.count(Flights.PAD_LOST) == 1, "once")
			t.check(Flights.launch_error(m, 0, to, -id, 0) == "", "it can go: %s" % Flights.launch_error(m, 0, to, -id, 0))
			_do(m, Commands.space_launch(0, -id, 0), 0, to)
			_arrive(m, id)
			t.check(_here(m, 0) == [0] and m.where(0) == 0, "home again: %s" % [_here(m, 0)])
		t.check(_hash(w) == _hash(u), "alike after a load")

## The rocket at home falls with its pad while it is loaded: who was aboard stands there, the goods are in storage or wait
## where it stood, and one line says which. Nothing is lost in silence.
func test_flights_a_lost_rocket_says_what_is_left(t) -> void:
	for full in [false, true]:
		for people in [false, true]:
			var g := _game()
			var u = g[0]
			var c = u.home.player(0).colony
			var load_ := {"goods": [[Defs.Res.BREAD, 40]]}
			if people:
				load_["hero"] = true
				load_["people"] = _people(u, 2)
			_do(u, Commands.space_load(0, g[1], load_))
			var id: int = u.fleet.next_id - 1
			var n := "full %s, people %s" % [full, people]
			t.check(not u.ship(id).is_empty() and int(u.fleet.ship(id).pad) == g[1], "%s: setup: loaded on the pad" % n)
			if full:
				c.stock[Defs.Res.STONE] += c.storage_free() - 7
			c._release_all_for(g[1])
			c._remove_building(c.building(g[1]))
			var was := _count(u)               # without what the pad itself was built of: that goes with it
			u.home.events.clear()
			Flights.fly(u)
			var want := "The rocket is gone."
			if people:
				want += " Everyone aboard got out."
			if full:
				want += " Storage has no room for 33 goods. They wait where it stood: make room, then unload them."
			elif not people:
				want += " The goods aboard went to storage."
			t.check(u.home.events == [want], "%s: '%s', not %s" % [n, want, u.home.events])
			t.check(u.where(0) == 0 and _here(u, 0) == [0] and Census.diff(was, _count(u)).is_empty(), "%s: nobody and nothing is lost: %s" % [n, Census.diff(was, _count(u))])
			t.check(u.ship(id).get("goods", []) == ([[Defs.Res.BREAD, 33]] if full else []), "%s: aboard: %s" % [n, u.ship(id)])
			if full:
				var bread: int = c.stock[Defs.Res.BREAD]
				c.stock[Defs.Res.STONE] = 0
				_do(u, Commands.space_unload(0, -id))
				t.check(u.fleet.rows.is_empty() and c.stock[Defs.Res.BREAD] == bread + 33, "%s: unloaded when there is room: %s" % [n, u.fleet.rows])
			Flights.fly(u)
			t.check(u.home.events.count(want) == 1, "%s: told once" % n)

# --- A full store ----------------------------------------------------------------------------------------------------

## Goods the town has no room for stay in the ship, and come out when there is room.
func test_flights_goods_wait_for_room(t) -> void:
	var g := _game()
	var u = g[0]
	var to: int = g[2]
	var spot: Vector2i = u.good_spots(to, 0)[0]
	_do(u, Commands.space_load(0, g[1], {"people": _people(u, 2), "goods": [[Defs.Res.BREAD, 5]]}))
	_do(u, Commands.space_launch(0, g[1], to, spot.x, spot.y))
	_arrive(u, 1)
	var c = u.bodies[to].player(0).colony
	PadTest._pad(u.home)["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	_do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 40]]}))
	spot = u.good_spots(to, 0)[0]
	_do(u, Commands.space_launch(0, g[1], to, spot.x, spot.y))
	c.stock[Defs.Res.STONE] += c.storage_free() - 7
	var was := _count(u)
	var id: int = u.fleet.next_id - 1
	_arrive(u, id)
	t.check(c.stock[Defs.Res.BREAD] == 12 and u.ship(id).get("goods") == [[Defs.Res.BREAD, 33]], "7 fit, 33 stay aboard: %d in store, %s" % [c.stock[Defs.Res.BREAD], u.ship(id)])
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])
	var h := _hash(u)
	var w = _copy(u)
	t.check(_hash(w) == h, "saved as it is")
	for m in [u, w]:
		_do(m, Commands.space_unload(0, -id), 0, to)
		t.check(m.ship(id).get("goods") == [[Defs.Res.BREAD, 33]], "still no room")
		m.bodies[to].player(0).colony.stock[Defs.Res.STONE] = 0
		_do(m, Commands.space_unload(0, -id), 0, to)
		t.check(m.bodies[to].player(0).colony.stock[Defs.Res.BREAD] == 45 and m.ship(id).get("goods", []) == [], "now all of it: %s" % [m.ship(id)])
	t.check(_hash(w) == _hash(u), "alike after a load")

## Beds are counted once a tick (Colony._slots_used). In a pause the count is stale when somebody boards: his bed has to be
## free at once, as it is in a copy that was just loaded.
func test_flights_a_bed_is_free_at_once(t) -> void:
	var g := _game()
	var u = g[0]
	var c = u.home.player(0).colony
	var ids := _people(u, 1)
	var bed: int = g[1]                     # (the count goes by a building's id, whichever building it is)
	c.agent(ids[0]).sh = bed
	c._beds_tick = -1
	t.check(_beds(c, bed) == [1, 1], "he sleeps there: %s" % [_beds(c, bed)])
	_do(u, Commands.space_load(0, g[1], {"people": ids}))
	t.check(c.agent(ids[0]) == null and _beds(c, bed) == [0, 0], "aboard, his bed is free: %s" % [_beds(c, bed)])

## What a step and a panel are told now.
static func _beds(c, id: int) -> Array:
	var out: Array = []
	for on in [Look.STEP, Look.LOOK]:
		Look.on = on
		out.append(int(c._slots_used(id)))
	Look.on = Look.LOOK
	return out

## Writes down which answers count (sim/look.gd) in the middle of the universe's own work.
class Spy extends "res://sim/space/universe.gd":
	static var seen: Array = []
	func _sync_afar() -> void:
		seen.append(Look.on)
		super()
	func _share_research() -> void:
		seen.append(Look.on)
		super()
	func _run_orders() -> void:
		seen.append(Look.on)
		super()

## Ships load, fly and land between the planets' own steps: they read a step's answers, never one a panel left behind.
func test_flights_never_use_a_panels_answer(t) -> void:
	var u = Spy.new(PadTest._town(0))
	u.home.add_player("Sam", "", 1)
	u.home.colony.stock[Defs.Res.BREAD] = 300
	var pad := _rocket(u)
	t.check(Look.on == Look.LOOK, "setup: outside a step a panel reads")
	Spy.seen.clear()
	_do(u, Commands.space_load(0, pad, {"goods": [[Defs.Res.BREAD, 10]]}))
	_do(u, Commands.space_launch(0, pad, u.target()))
	t.check(Spy.seen.size() >= 2 and not Spy.seen.has(Look.LOOK) and u.fleet.rows.size() == 1, "two orders: %s" % [Spy.seen])
	t.check(Look.on == Look.LOOK, "panels read their own again")
	Spy.seen.clear()
	u.step()
	t.check(Spy.seen.size() >= 2 and not Spy.seen.has(Look.LOOK), "a step: %s" % [Spy.seen])
	t.check(Look.on == Look.LOOK, "and again")
