extends RefCounted
## SPACE routes (sim/space/routes.gd): a ship that flies the same cargo trip by itself. What it does and what it says it
## is waiting for, what reaches the towns, and that a wrong order or a lost ship, pad or town never breaks a world.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CmdCheck = preload("res://sim/cmd_check.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Routes = preload("res://sim/space/routes.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Rest = preload("res://sim/space/rest.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const RestTest = preload("res://tests/test_space_rest.gd")
const ShipTest = preload("res://tests/test_space_ship.gd")
const TripsTest = preload("res://tests/test_space_trips.gd")
const F = preload("res://tests/test_space_flights.gd")

const R = Defs.Res
## Of the 200 trips: the same on every machine (0 = not taken yet). It was 9644269555355483 until the merge of space-open;
## the ships do the same as then, the hashed world holds more: rk.own on a pad away from home, no rk.q on a pad whose route
## was stopped (Routes._loud), and universe.gd's `left` list (120e59f8d). Without these three it is the old number again,
## on Linux and on Windows (runs 20261224-043157-ef39b2 and 20261224-043236-3bda18).
## Then 4615698106215799 until 608067f25 (v0.3.1: a quick reconnect does not take the hero home out of a fight): player 1's
## hero stands elsewhere, nothing else in the world differs. Without it the old number again (20261224-114240-a3a13c, -114308-a5e3ae).
## Then 15767536179258164 (ea00be5e3, the rules of lane line2-fix) until the merge of line3-fix (f5b908e81): the same 200 trips
## in the same rounds and ticks, only the hashed world differs. On line3's own branch 3d8ef3437 (no route to a pad another
## ship on its route stands on) moves the number, no simulation commit after it does (run 20261224-225113-29c944).
## Linux and Windows agree on the new one (20261224-221140-ed993e, 20261224-221158-d177b0).
const DIGEST := 15767535470521677
const PLAYERS := 3
const TRIPS := 200

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _rt(a: int, out: Array, back := [], days := 0, on := 1, b := 0) -> Dictionary:
	return {"a": a, "b": b, "out": out, "back": back, "days": days, "on": on}

## Player 0 has a town on the other planet too, his hero is at home, a full rocket stands on his pad.
## -> [universe, pad, planet]
static func _two() -> Array:
	var g := RestTest._away()
	return [g[0], F._rocket(g[0]), g[1]]

static func _stock(u, id: int, pid := 0) -> Array:
	return u.bodies[id].player(pid).colony.stock

## The clock jumps, nobody works or eats: whatever a town has now, a ship brought or took.
static func _jump(u, n: int) -> void:
	for id: int in u.ids:
		u.bodies[id].tick += n
	Flights.fly(u)
	u._sync_afar()
	Rest.gather(u)

## On to the next tick this ship looks at its route (`k` such ticks).
static func _look(u, id: int, k := 1) -> void:
	for i in k:
		_jump(u, Routes.STEP - (u.tick + id) % Routes.STEP)

## On to the next tick any ship looks at its route.
static func _hop(u) -> int:
	return u.fleet.rows.reduce(func(n, r): return mini(n, Routes.STEP - (u.tick + int(r.id)) % Routes.STEP), Routes.STEP)

## Everything there is, with the clock taken out: people get a tick older every tick, so what is counted is when they
## were born.
static func _count(u) -> Dictionary:
	var d: Dictionary = F._count(u)
	d["people age"] = int(d.get("people age", 0)) - int(d.get("people", 0)) * u.tick
	return d

static func _land(u, id: int) -> void:
	_jump(u, maxi(1, int(u.fleet.ship(id).t1) - u.tick))
	_look(u, id)

static func _full(u, id: int, pid := 0) -> void:
	for p: int in Pad.of(u.bodies[id], pid):
		var b: Dictionary = u.bodies[id].player(pid).colony.building(p)
		if b.has("rk"):
			b.rk.s = Pad.STEPS.size()
			b.rk.n = 0

static func _line(u, id := -1) -> String:
	var r: Dictionary = u.fleet.rows[0] if id < 0 else u.fleet.ship(id)
	return String(Routes.state(u, r)[0]) if not r.is_empty() else "no ship"

static func _said(u, text: String) -> int:
	return u.bodies.values().reduce(func(n, s): return n + s.events.filter(func(e): return str(e).contains(text)).size(), 0)

# --- One trip --------------------------------------------------------------------------------------------------------

func test_routes_there_and_back(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 50
	_stock(u, 0)[R.IRON] = 230
	_stock(u, to)[R.STONE] = 9
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0], [R.IRON, 30, 200]], [[R.STONE, 9, 0]])))
	t.check(u.fleet.rows.size() == 1, "the rocket on the pad has a route: %s" % [u.fleet.rows])
	if u.fleet.rows.is_empty():
		return
	var id: int = u.fleet.rows[0].id
	var was := _count(u)
	t.check(_line(u) == "Loading", "all there: %s" % _line(u))
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == to and r.load.goods == [[R.LOGS, 40], [R.IRON, 30]], "off with its goods: %s" % [r])
	t.check(int(r.t1) - int(r.t0) == u.trip_ticks(0, to) and int(r.route.left) == u.tick, "a trip like any other")
	t.check(_stock(u, 0)[R.LOGS] == 10 and _stock(u, 0)[R.IRON] == 200, "out of the stores at home")
	t.check(_line(u) == "Flying to %s" % u.body_name(to), _line(u))
	var logs: int = _stock(u, to)[R.LOGS]
	_land(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == to, "down: %s" % [r])
	t.check(_stock(u, to)[R.LOGS] == logs + 40 and _stock(u, to)[R.IRON] == 30, "in the stores there")
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0 and r.load.goods == [[R.STONE, 9]], "home with the stone: %s" % [r])
	var stone: int = _stock(u, 0)[R.STONE]
	_land(u, id)
	t.check(int(r.from) == 0 and int(r.pad) == g[1] and _stock(u, 0)[R.STONE] == stone + 9, "on its own pad: %s" % [r])
	t.check(u.home.player(0).colony.building(g[1]).has("rk"), "the rocket stands there")
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])
	t.check(_said(u, "on its way") + _said(u, "landed") <= RestTest_news(u), "no news for a trip")
	_full(u, 0)
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u) == "Waiting: not enough logs", "it waits until all is there: %s" % _line(u))
	_stock(u, 0)[R.LOGS] = 40
	t.check(_line(u) == "Waiting: not enough iron, keeps 200", _line(u))
	_stock(u, 0)[R.IRON] = 229
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING, "one short is too little")
	_stock(u, 0)[R.IRON] = 230
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY, "off again")

## What the helper's own two trips by hand said.
static func RestTest_news(_u) -> int:
	var g := RestTest._away()
	return _said(g[0], "on its way") + _said(g[0], "landed")

## The real clock, the real crew: fuel goes in by hand, the ship goes round by itself.
func test_routes_with_the_clock_running(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.IRON, 20, 0]])))
	var id: int = u.fleet.rows[0].id
	var seen := {}
	var trips := 0
	var ph := Ships.Ph.LOADING
	u.home.player(0).colony.set_workers(g[1], 4)
	t.check(int(u.home.player(0).colony.building(g[1]).workers) > 0, "somebody works on the pad")
	for i in 26000:
		if i % 600 == 0:
			PadTest._give(u.home, 3)
			_stock(u, 0)[R.IRON] = maxi(_stock(u, 0)[R.IRON], 40)
			_stock(u, 0)[R.BREAD] = 300
		u.step()
		var r: Dictionary = u.fleet.ship(id)
		if r.is_empty():
			t.check(false, "the ship is gone at %d" % u.tick)
			break
		seen[String(Routes.state(u, r)[0]).split(":")[0]] = true
		if int(r.ph) != ph:
			ph = int(r.ph)
			trips += 1 if ph == Ships.Ph.LOADING else 0
		if trips >= 4:
			break
	t.check(trips >= 4, "%d trips; %s; %s" % [trips, _line(u, id), seen.keys()])
	t.check(seen.has("Filling up with fuel") and seen.has("Flying to %s" % u.body_name(to)) and seen.has("Flying to %s" % u.body_name(0)), "it said so: %s" % [seen.keys()])
	t.check(not seen.has("Stopped"), "never stopped by itself")

func test_routes_every_n_days(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 5
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0], [R.IRON, 10, 0]], [], 3)))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and r.load.goods == [[R.LOGS, 5]], "the first time at once, with what is there: %s" % [r])
	var off: int = u.tick
	_land(u, id)
	_look(u, id)
	t.check(int(r.to) == 0 and int(r.ph) == Ships.Ph.WAY and r.load.is_empty(), "nothing to bring back: it comes home empty: %s" % [r])
	_land(u, id)
	_full(u, 0)
	_stock(u, 0)[R.LOGS] = 70
	t.check(_line(u) == "Leaves in 3 days", _line(u))
	_jump(u, off + 2 * Defs.DAY_TICKS - u.tick + 1)
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u) == "Leaves in 1 day", _line(u))
	_jump(u, off + 3 * Defs.DAY_TICKS - u.tick)
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY and r.load.goods == [[R.LOGS, 40]] and int(r.to) == to, "three days later: %s" % [r])
	_stock(u, 0)[R.LOGS] = 0
	_land(u, id)
	_look(u, id)
	_land(u, id)
	_full(u, 0)
	_jump(u, 4 * Defs.DAY_TICKS)
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u) == "Waiting: not enough logs", "it does not leave with nothing at all: %s" % _line(u))

# --- Why it waits ----------------------------------------------------------------------------------------------------

func test_routes_says_why_it_waits(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	var c = u.home.player(0).colony
	var b: Dictionary = c.building(g[1])
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	b.rk = {"s": Pad.FUEL_STEP, "n": 0}
	b["pw"] = 1
	c.set_workers(g[1], 2)
	t.check(int(b.workers) > 0, "somebody works on the pad")
	for w in PadTest.WHOLE:
		c.stock[w[0]] = 0
		b.inp[w[0]] = 0
	_stock(u, 0)[R.LOGS] = 40
	t.check(_line(u) == "Waiting: no fuel", _line(u))
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING, "and stays")
	PadTest._give(u.home)
	t.check(_line(u).begins_with("Filling up with fuel: "), _line(u))
	b["pw"] = 0
	t.check(_line(u) == "Waiting: the pad has no power", _line(u))
	var crew: int = b.workers
	b.workers = 0
	t.check(_line(u) == "Waiting: nobody works on the pad", _line(u))
	b.workers = crew
	b["pw"] = 1
	b.rk = {"s": 0, "n": 0}
	t.check(_line(u) == "The rocket is being built", _line(u))
	_full(u, 0)
	_stock(u, 0)[R.LOGS] = 40
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY, "off: %s" % _line(u))
	# There: no room in the stores.
	var far = u.bodies[to].player(0).colony
	while far.deposit_goods(R.STONE, 50) > 0:
		pass
	_land(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and not r.load.is_empty(), "down, still loaded: %s" % [r])
	_look(u, id, 3)
	t.check(_line(u) == "Waiting: storage is full" and int(r.ph) == Ships.Ph.LOADING, _line(u))
	far.stock[R.STONE] = 0
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0, "unloaded and off home: %s" % [r])
	# Home: another rocket stands on its pad.
	b["rk"] = {"s": 0, "n": 0}
	_land(u, id)
	_look(u, id, 3)
	t.check(int(r.ph) == Ships.Ph.WAY and _line(u) == "Waiting: pad is taken", _line(u))
	b.erase("rk")
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.pad) == g[1], "down as soon as it is free: %s" % [r])

func test_routes_one_line_a_day_when_stuck(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 0
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	var line := Routes.NEWS % ["Ship %d" % id, "not enough logs"]
	_look(u, id, Defs.DAY_TICKS / Routes.STEP)
	t.check(_said(u, line) == 0, "not before a whole day")
	_look(u, id, 2)
	t.check(_said(u, line) == 1, "after a day: %d" % _said(u, line))
	_look(u, id, 2 * Defs.DAY_TICKS / Routes.STEP)
	t.check(_said(u, line) == 3, "one a day: %d" % _said(u, line))
	_stock(u, 0)[R.LOGS] = 40
	_look(u, id)
	t.check(int(u.fleet.ship(id).ph) == Ships.Ph.WAY and _said(u, line) == 3, "then it flies")

# --- Orders ----------------------------------------------------------------------------------------------------------

func test_routes_broken_orders(t) -> void:
	var g := _two()
	var u = g[0]
	var pad: int = g[1]
	_stock(u, 0)[R.LOGS] = 0
	var fine := _rt(pad, [[R.LOGS, 40, 0]])
	var was := F._hash(u)
	var wrong: Array = [null, 7, "x", [], {"a": pad}, fine.merged({"more": 1})]
	for k: String in fine:
		for v in [null, "x", -1, 0.5, {}, [[]], [1], 1 << 40, NAN, INF]:
			if not (k == "b" and v is int and v > 0):
				wrong.append(fine.merged({k: v}, true))
	for v in [[[R.LOGS, 40]], [[R.LOGS, 40, 0, 0]], [[R.LOGS, 0, 0]], [[R.LOGS, 401, 0]], [[-1, 5, 0]], [[Defs.RES_COUNT, 5, 0]],
			[[R.LOGS, 5, -1]], [[R.LOGS, 5, 100000]], [[R.LOGS, 5, 0], [R.LOGS, 5, 0]], [["logs", 5, 0]], [[R.LOGS, 300, 0], [R.STONE, 101, 0]],
			range(7).map(func(i): return [i, 1, 0])]:
		wrong.append(_rt(pad, v))
		wrong.append(_rt(pad, [[R.LOGS, 1, 0]], v))
	wrong.append(_rt(pad, [], []))
	wrong.append(_rt(pad, [[R.LOGS, 40, 0]], [], 31))
	wrong.append(_rt(pad, [[R.LOGS, 40, 0]], [], 0, 2))
	wrong.append(_rt(0, [[R.LOGS, 40, 0]]))
	wrong.append(_rt(99999, [[R.LOGS, 40, 0]]))
	wrong.append(_rt(pad, [[R.LOGS, 40, 0]], [], 0, 1, 99999))
	var cmds: Array = wrong.map(func(v): return {"type": "space_route", "ship": 0, "pad": pad, "route": v})
	for v in [null, "x", -3, 0.5, 1 << 40, [], {}, 99]:
		cmds.append({"type": "space_route", "ship": v, "pad": 0, "route": fine})
		cmds.append({"type": "space_route", "ship": 0, "pad": v, "route": fine})
	cmds.append({"type": "space_route"})
	cmds.append(Commands.space_route(0, 0, pad, {}))
	for cmd: Dictionary in cmds:                 # looked at one by one: an order that clears would hide the ones before it
		F._do(u, cmd)
		t.check(u.fleet.rows.is_empty(), "taken: %s" % [cmd])
		while not u.fleet.rows.is_empty():
			u.fleet.drop(int(u.fleet.rows[0].id))
	F._do(u, Commands.space_route(0, 0, pad, fine), 1)
	F._do(u, Commands.space_route(0, 0, pad, fine), 0, g[2])
	t.check(u.fleet.rows.is_empty(), "nor from Sam, nor for a pad over there: %s" % [u.fleet.rows])
	u.home.events.clear()
	F._do(u, {"type": "space_route", "ship": 0.0, "pad": float(pad), "route": {"a": float(pad), "b": 0.0, "out": [[0.0, 40.0, 0.0]], "back": [], "days": 0.0, "on": 1.0}})
	t.check(u.fleet.rows.size() == 1, "whole numbers off the wire are fine")
	if u.fleet.rows.is_empty():
		return
	var id: int = u.fleet.rows[0].id
	var set_ := F._hash(u)
	t.check(set_ != was, "the route is part of the world's hash")
	F._do(u, Commands.space_route(0, id, 0, {}), 1)
	F._do(u, Commands.space_route(0, id, 0, fine), 1)
	t.check(u.fleet.ship(id).route.a == pad and F._hash(u) == set_, "not Sam's to change")
	for cmd: Dictionary in [Commands.space_load(0, pad, {"goods": [[R.BREAD, 5]]}), Commands.space_launch(0, pad, g[2])]:
		F._do(u, cmd)
		t.check(F._hash(u) == set_ and _said(u, Routes.E_BUSY) > 0, "by hand only when the route is off")
	F._do(u, Commands.space_route(0, id, 0, fine.merged({"on": 0}, true)))
	F._do(u, Commands.space_load(0, pad, {"goods": [[R.BREAD, 5]]}))
	t.check(u.fleet.ship(id).load.get("goods") == [[R.BREAD, 5]], "off: he loads it himself")
	F._do(u, Commands.space_unload(0, pad))
	t.check(u.fleet.ship(id).has("route"), "its settings stay")
	F._do(u, Commands.space_route(0, id, 0, {}))
	t.check(u.fleet.rows.is_empty(), "cleared: just a rocket on a pad again")
	# People aboard.
	F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1)}))
	id = u.fleet.rows[0].id
	F._do(u, Commands.space_route(0, id, 0, fine))
	t.check(not u.fleet.ship(id).has("route"), "nobody may be aboard")

## Each refusal says its own reason: the screen shows these words, and one check hides behind the next.
func test_routes_a_refusal_says_why(t) -> void:
	var g := _two()
	var u = g[0]
	var pad: int = g[1]
	var c = u.home.player(0).colony
	var other: Dictionary = c.building(pad).duplicate(true)      # a second launch pad of his, without a rocket
	other.id = c.next_id
	other.erase("rk")
	c.next_id += 1
	c.buildings.append(other)
	c._by_id[other.id] = other
	var logs := [[R.LOGS, 40, 0]]
	for row: Array in [
			[pad, _rt(99999, logs), Routes.E_HOME_PAD],
			[pad, _rt(pad, logs, [], 0, 1, 99999), Routes.E_AWAY_PAD],
			[pad, _rt(int(other.id), logs), Routes.E_OTHER_PAD],
			[int(other.id), _rt(int(other.id), logs), Routes.E_NO_ROCKET],
			[pad, _rt(pad, logs, [], 31), Routes.E_BAD]]:
		u.home.events.clear()
		F._do(u, Commands.space_route(0, 0, row[0], row[1]))
		t.check(u.fleet.rows.is_empty() and _said(u, row[2]) == 1, "\"%s\": %s, %s" % [row[2], u.fleet.rows, u.home.events])

func test_routes_need_a_town_there(t) -> void:
	var g := F._game()
	F._do(g[0], Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	t.check(g[0].fleet.rows.is_empty() and _said(g[0], Routes.E_NO_TOWN) == 1, "no town there yet")

func test_routes_bad_saves(t) -> void:
	var g := _two()
	var u = g[0]
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var good: Dictionary = JSON.parse_string(JSON.stringify(u.fleet.rows[0].route))
	t.check(Routes.sound(good), "what a save holds is fine")
	for k: String in good:
		var d := good.duplicate(true)
		d.erase(k)
		t.check(not Routes.sound(d), "%s is missing" % k)
		d[k] = "x"
		t.check(not Routes.sound(d), "%s is text" % k)
	u.fleet.rows[0].route.days = 77
	t.check(RestTest._reload(u)[0] != "", "a save with a broken route is refused")

# --- Saves and joiners at every moment ----------------------------------------------------------------------------------

func test_routes_saved_at_every_moment(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 400
	_stock(u, to)[R.STONE] = 100
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var id: int = u.fleet.rows[0].id
	var trip: int = u.trip_ticks(0, to)
	var lines := {}
	for way in 2:
		for at in [0, 1, 59, 60, trip / 2, trip - 125, trip - 119, trip - 1, trip, trip + 30, trip + 60, trip + 90, trip + 130]:
			var from: int = u.tick
			var ms: Array = [u]
			var got := RestTest._reload(u)
			t.check(got[0] == "", "loads: %s" % got[0])
			ms.append(got[1])
			lines[_line(u, id)] = true
			for m in ms:
				for i in 70:
					m.step()
			t.check(F._hash(ms[0]) == F._hash(ms[1]), "way %d, %d ticks: the joiner sees the same (%s)" % [way, at, _line(u, id)])
			u = ms[1]                        # and the game goes on from the save
			var r: Dictionary = u.fleet.ship(id)
			if int(r.ph) == Ships.Ph.WAY and at >= 60:
				var left: int = trip - at - 70
				r.t1 = u.tick + maxi(1, left)
			_full(u, 0)
			t.check(u.tick == from + 70, "in step")
	t.check(lines.size() >= 3, "seen: %s" % [lines.keys()])

# --- Something is lost -------------------------------------------------------------------------------------------------

func test_routes_the_ship_is_lost(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 90
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var was := _count(u)
	Flights.lose(u, id)
	t.check(u.fleet.rows.is_empty(), "no ship, no route")
	t.check(Census.diff(was, Census.add(_count(u), Census.of_load({"goods": [[R.LOGS, 40]]}))).is_empty(), "its load and nothing else is gone: %s" % [Census.diff(was, _count(u))])
	_look(u, id, 5)
	t.check(u.fleet.rows.is_empty(), "nothing comes back")

func test_routes_the_pad_is_lost(t) -> void:
	for when in ["on it", "away"]:
		var g := _two()
		var u = g[0]
		var c = u.home.player(0).colony
		_stock(u, 0)[R.LOGS] = 40 if when == "away" else 0
		F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
		var id: int = u.fleet.rows[0].id
		_look(u, id)
		if when == "away":
			_land(u, id)
			_look(u, id)
		c._remove_building(c.building(g[1]))
		var was := _count(u)
		if when == "on it":
			_look(u, id)
			t.check(u.fleet.rows.is_empty() and _said(u, "so its route is over") == 1, "%s: over, and he is told: %s" % [when, u.fleet.rows])
			continue
		_land(u, id)
		_look(u, id, 3)
		t.check(_line(u, id) == "Waiting: the pad is gone", "%s: %s" % [when, _line(u, id)])
		# He stops the route and lands it where he likes.
		F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
		var at := Manifest.near_town(u.home, 0, Routes.BARE)
		_stock(u, 0)[R.LOGS] = 0
		_stock(u, 0)[R.STONE] = 0
		was = Census.add(_count(u), Census.of_load({"goods": Pad.parts()}))      # no pad under it: it is taken apart
		F._do(u, Commands.space_land(0, id, at.x, at.y))
		_jump(u, 1)
		t.check(u.fleet.ship(id).is_empty(), "down by hand: %s" % [u.fleet.ship(id)])
		t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])

## His route is stopped while the ship is on its way with nothing aboard, and he picks no place: with no pad free there it
## comes down near his town, not anywhere and not never. With the route still on it is the same place.
func test_routes_an_empty_ship_without_a_pad(t) -> void:
	for stopped in [true, false]:
		var g := _two()
		var u = g[0]
		var to: int = g[2]
		_stock(u, 0)[R.LOGS] = 0
		F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]], 3)))
		var id: int = u.fleet.rows[0].id
		_look(u, id)
		var r: Dictionary = u.fleet.ship(id)
		t.check(int(r.ph) == Ships.Ph.WAY and r.load.is_empty() and r.at.is_empty(), "it leaves empty, no place picked: %s" % [r])
		if stopped:
			F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]], 3, 0)))
			t.check(_line(u, id) == "Stopped", _line(u, id))
		var s = u.bodies[to]
		_stock(u, to)[R.STONE] = 0
		t.check(Manifest.pad_at(s, 0).x < 0, "no pad is free there")
		var near := Manifest.near_town(s, 0, Routes.BARE)
		t.check(near.x >= 0, "but there is room near the town")
		_jump(u, int(r.t1) - u.tick)
		if not stopped:
			_look(u, id)
		t.check(int(r.from) == to and int(r.ph) != Ships.Ph.WAY and int(r.fuel) == 1 and int(r.pad) == -id, "stopped %s: it is down: %s" % [stopped, r])
		var home: Vector2i = s.player(0).colony.home
		t.check(r.at == [near.x, near.y] and maxi(absi(Defs.wrap_dx(near.x, home.x)), absi(near.y - home.y)) <= Manifest.NEAR,
			"stopped %s: near the town: %s, %s" % [stopped, r.at, near])

## At home there is no way up again off a pad: it is taken apart. What storage has no room for waits in the ship, and its
## route is over, told once.
func test_routes_parts_that_have_no_room(t) -> void:
	var g := _two()
	var u = g[0]
	var c = u.home.player(0).colony
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	_land(u, id)
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0 and r.load.is_empty(), "on its way home, empty: %s" % [r])
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	c._remove_building(c.building(g[1]))
	while c.deposit_goods(R.STONE, 50) > 0:
		pass
	var was := Census.add(_count(u), Census.of_load({"goods": Pad.parts()}))
	_jump(u, int(r.t1) - u.tick)
	t.check(int(r.ph) == Ships.Ph.LOADING and not r.load.is_empty() and not r.has("route"), "it waits with its parts, without a route: %s" % [r])
	_look(u, id, 3)
	t.check(_said(u, "so its route is over") == 1, "told once: %d" % _said(u, "so its route is over"))
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])

## A landing that is refused: the map's button opens the route of a ship that flies one, so the words say to stop it.
func test_routes_a_refused_landing(t) -> void:
	for stopped in [false, true]:
		var g := _two()
		var u = g[0]
		_stock(u, 0)[R.LOGS] = 40
		F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
		var id: int = u.fleet.rows[0].id
		_look(u, id)
		if stopped:
			F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
		var r: Dictionary = u.fleet.ship(id)
		var home: Vector2i = u.bodies[g[2]].player(0).colony.home
		r.at = [posmod(home.x + Defs.WORLD_W / 2, Defs.WORLD_W), home.y]       # nothing of his is near there
		_jump(u, int(r.t1) - u.tick)
		t.check(int(r.ph) == Ships.Ph.WAY and r.at.is_empty() and r.load.goods == [[R.LOGS, 40]], "it stays up there: %s" % [r])
		t.check(_said(u, "Stop its route to pick a place.") == (0 if stopped else 1) and _said(u, "Pick another place for your ship: open the map") == (1 if stopped else 0),
			"stopped %s: %s" % [stopped, u.home.events.slice(-2)])

## Any place will do, and there is none: the line says how he gets to choose.
func test_routes_no_free_place(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var s = u.bodies[to]
	var home: Vector2i = s.player(0).colony.home
	for y in range(-Manifest.NEAR - 4, Manifest.NEAR + 5, 3):
		for x in range(-Manifest.NEAR - 4, Manifest.NEAR + 5, 3):
			s.world.blocked[Defs.tkey(home.x + x, home.y + y)] = true
	t.check(Manifest.near_town(s, 0, Routes.BARE).x < 0, "nowhere near the town")
	_land(u, id)
	_look(u, id, 3)
	t.check(int(r.ph) == Ships.Ph.WAY and _line(u, id) == "Waiting: no free place to land. Stop the route to pick one", _line(u, id))
	_look(u, id, Defs.DAY_TICKS / Routes.STEP + 2)
	t.check(_said(u, "Ship %d has been waiting for a day: no free place to land. Stop the route to pick one." % id) == 1, "and once a day in the news")

## By hand it lands only when its route is off, like every other order.
func test_routes_no_landing_by_hand(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var at := Manifest.near_town(u.bodies[g[2]], 0, r.load)
	var was := F._hash(u)
	for q: Vector2i in [at, Vector2i(-1, -1)]:
		F._do(u, Commands.space_land(0, id, q.x, q.y))
	t.check(F._hash(u) == was and r.at.is_empty() and _said(u, Routes.E_BUSY) == 2, "refused twice, nothing changed: %s, %s" % [r, u.home.events.slice(-2)])
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	F._do(u, Commands.space_land(0, id, at.x, at.y))
	t.check(r.at == [at.x, at.y], "stopped: he picks the place: %s" % [r])

## One that waits above a planet is not sent back by hand either while its route is on.
func test_routes_no_sending_back_by_hand(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var s = u.bodies[to]
	var home: Vector2i = s.player(0).colony.home
	for y in range(-Manifest.NEAR - 4, Manifest.NEAR + 5, 3):
		for x in range(-Manifest.NEAR - 4, Manifest.NEAR + 5, 3):
			s.world.blocked[Defs.tkey(home.x + x, home.y + y)] = true
	_land(u, id)
	t.check(u.fleet.phase(r, u.tick) == Ships.Ph.WAITING, "no place to land: it waits above: %s" % [r])
	var was := F._hash(u)
	for body: int in [0, to]:
		F._do(u, Commands.space_launch(0, -id, 0), 0, body)
	t.check(F._hash(u) == was and int(r.to) == to and _said(u, Routes.E_BUSY) == 2, "refused twice, nothing changed: %s, %s" % [r, u.home.events.slice(-2)])
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	F._do(u, Commands.space_launch(0, -id, 0), 0, to)
	t.check(int(r.to) == 0 and r.load.goods == [[R.LOGS, 40]], "stopped: he sends it back: %s" % [r])

## No news for each new rocket of a route; as soon as the route is off, its rocket is news again.
func test_routes_the_rocket_is_news_again(t) -> void:
	for how in ["on", "stopped", "cleared", "banned"]:
		var g := _two()
		var u = g[0]
		var c = u.home.player(0).colony
		_stock(u, 0)[R.LOGS] = 40
		F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
		var id: int = u.fleet.rows[0].id
		_look(u, id)
		_land(u, id)
		_look(u, id)
		_land(u, id)
		var r: Dictionary = u.fleet.ship(id)
		var b: Dictionary = c.building(g[1])
		t.check(int(r.pad) == g[1] and b.rk.has("q"), "%s: home on its pad, quiet: %s, %s" % [how, r, b.rk])
		match how:
			"stopped":
				F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
			"cleared":
				F._do(u, Commands.space_route(0, id, 0, {}))
			"banned":
				Routes._stop(u, r)
		b.rk.s = Pad.STEPS.size() - 1
		b.rk.n = int(Pad.STEPS[-1].n) - 1
		u.home.events.clear()
		Pad.finish(c, b)
		t.check(Pad.state(b) == Pad.READY and _said(u, "The rocket is ready on the launch pad.") == (0 if how == "on" else 1), "%s: %s" % [how, u.home.events])

func test_routes_the_town_is_lost(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 90
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var town = u.bodies[to].player(0).colony
	u.bodies[to].player(0).colony = null
	_land(u, id)
	_look(u, id, 3)
	var r: Dictionary = u.fleet.ship(id)
	t.check(_line(u, id) == "Waiting: no town there" and r.load.goods == [[R.LOGS, 40]], "%s, %s" % [_line(u, id), r])
	# He stops the route and sends it home by hand: the goods are still aboard.
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	F._do(u, Commands.space_launch(0, -id, 0), 0, to)
	t.check(int(r.to) == 0 and int(r.ph) == Ships.Ph.WAY, "sent home: %s" % [r])
	_land(u, id)
	t.check(_stock(u, 0)[R.LOGS] == 90, "the goods are back: %d" % _stock(u, 0)[R.LOGS])
	# No route to a town that is gone; and lost while the ship stands at home, the ship stays there.
	var on := Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]]))
	F._do(u, on.duplicate(true))
	t.check(not Routes.on(r) and _said(u, Routes.E_NO_TOWN) == 1, "not switched on: %s" % [r])
	u.bodies[to].player(0).colony = town
	F._do(u, on.duplicate(true))
	u.bodies[to].player(0).colony = null
	_full(u, 0)
	_look(u, id, 3)
	t.check(Routes.on(r) and _line(u, id) == "Waiting: no town there" and int(r.ph) == Ships.Ph.LOADING, "and it stays: %s" % _line(u, id))

## No order makes two routes on one pad any more, but a world saved before that rule may hold them: both fly on.
func test_routes_two_ships_for_one_pad(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 200
	var b: Dictionary = u.home.player(0).colony.building(g[1])
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var one: int = u.fleet.rows[0].id
	_look(u, one)
	b["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	t.check(u.fleet.rows.size() == 2, "two routes from one pad")
	u.fleet.rows[-1].route.on = 1
	var two: int = u.fleet.rows[1].id
	var was := _count(u)
	_look(u, two)
	var landed := {one: 0, two: 0}
	var ph := {}
	for i in 1200:
		_jump(u, _hop(u))
		_full(u, 0)
		for id: int in landed:
			var r: Dictionary = u.fleet.ship(id)
			if int(r.ph) == Ships.Ph.LOADING and ph.get(id) == Ships.Ph.WAY:
				landed[id] += 1
			ph[id] = int(r.ph)
		var here: Array = u.fleet.rows.filter(func(r): return int(r.get("pad", 0)) == g[1])
		if here.size() > 1:
			t.check(false, "two ships on one pad")
			return
	t.check(landed[one] >= 3 and landed[two] >= 3, "both keep flying: %s" % [landed])
	t.check(Census.diff(was, _count(u)).is_empty(), "nothing lost: %s" % [Census.diff(was, _count(u))])

## Two routes can wait for each other for good, so the one above says which ship stands on its pad.
func test_routes_the_ship_on_the_pad_has_a_name(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 40
	var b: Dictionary = u.home.player(0).colony.building(g[1])
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var one: int = u.fleet.rows[0].id
	_look(u, one)
	b["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.IRON, 400, 0]], [], 0, 0)))
	var two: int = u.fleet.rows[1].id
	u.fleet.rows[1].route.on = 1
	_stock(u, 0)[R.IRON] = 0
	_land(u, one)
	_look(u, one)
	_land(u, one)
	t.check(int(u.fleet.ship(one).ph) == Ships.Ph.WAY and _line(u, one) == "Waiting: Ship %d stands on the pad" % two, _line(u, one))
	u.fleet.ship(two)["pid"] = 1
	t.check(_line(u, one) == "Waiting: pad is taken", "somebody else's ship is not on his pad: %s" % _line(u, one))
	u.fleet.ship(two)["pid"] = 0
	F._do(u, Commands.space_route(0, two, 0, {}))
	t.check(u.fleet.ship(two).is_empty() and _line(u, one) == "Waiting: pad is taken", "a rocket without a ship's name: %s" % _line(u, one))

## The same knot with the route of the ship on the pad switched off, as a player ties it: he flies that ship away by hand,
## and the one above comes down.
func test_routes_flying_the_ship_away_frees_the_pad(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 40
	var b: Dictionary = u.home.player(0).colony.building(g[1])
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var one: int = u.fleet.rows[0].id
	_look(u, one)
	b["rk"] = {"s": Pad.STEPS.size(), "n": 0}
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 0)))
	var two: int = u.fleet.rows[-1].id
	_land(u, one)
	_look(u, one)
	_land(u, one)
	_look(u, one, 5)
	t.check(two != one and _line(u, two) == "Stopped" and _line(u, one) == "Waiting: Ship %d stands on the pad" % two, "the knot: %s, %s" % [_line(u, one), _line(u, two)])
	F._do(u, Commands.space_route(0, two, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	t.check(_line(u, two) == "Stopped", "its route can't be switched on: the other one has the pad")
	_stock(u, 0)[R.LOGS] = 10
	F._do(u, Commands.space_load(0, g[1], {"goods": [[R.LOGS, 10]]}))
	F._do(u, Commands.space_launch(0, g[1], g[2]))
	t.check(int(u.fleet.ship(two).ph) == Ships.Ph.WAY and not b.has("rk"), "it flies, the pad is free: %s" % u.fleet.ship(two))
	_look(u, one, 2)
	var r: Dictionary = u.fleet.ship(one)
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.get("pad", 0)) == g[1] and Routes.on(r), "the one above is down on its pad: %s" % r)

func test_routes_changed_in_flight(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 90
	_stock(u, to)[R.STONE] = 50
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var left: int = r.route.left
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 10, 0]], [[R.STONE, 20, 0]])))
	t.check(r.load.goods == [[R.LOGS, 40]] and int(r.route.left) == left, "what flies stays aboard: %s" % [r])
	_land(u, id)
	_look(u, id)
	t.check(r.load.get("goods") == [[R.STONE, 20]], "the way back is the new one: %s" % [r])
	# Cleared in flight: an ordinary ship, it lands like one.
	F._do(u, Commands.space_route(0, id, 0, {}))
	t.check(not r.has("route") and int(r.ph) == Ships.Ph.WAY, "it flies on")
	var stone: int = _stock(u, 0)[R.STONE]
	F._arrive(u, id)
	t.check(_stock(u, 0)[R.STONE] == stone + 20 and u.fleet.rows.is_empty(), "and lands like any other: %s" % [u.fleet.rows])

func test_routes_its_player_leaves(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	TripsTest._tell(u, Commands.player_offline(0, 0))
	t.check(not u.online(0), "gone")
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY, "his ship leaves without him: %s" % _line(u, id))
	_land(u, id)
	t.check(int(r.from) == to and int(r.ph) == Ships.Ph.LOADING and _stock(u, to)[R.LOGS] == 40, "and lands")
	_look(u, id)
	_land(u, id)
	_full(u, 0)
	_stock(u, 0)[R.LOGS] = 0
	_look(u, id, 2 * Defs.DAY_TICKS / Routes.STEP)
	t.check(int(r.route.told) == 0, "no news for somebody who is not there")

## A ban stops his routes and nobody else's: the ship in the air lands with all it has, the ship on its pad stays there.
func test_routes_its_player_is_banned(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	var sam: Dictionary = u.fleet.ship(u.fleet.add(1, 0, to, u.tick))        # Sam's, on its way with bread and no town there
	sam.merge({"ph": Ships.Ph.WAY, "from": 0, "to": to, "t0": int(r.t0), "t1": int(r.t1), "at": [], "load": {"goods": [[R.BREAD, 10]]}}, true)
	sam["route"] = r.route.duplicate(true)
	var on_pad: Dictionary = u.fleet.ship(u.fleet.add(1, 0, 0, u.tick))
	on_pad["pad"] = 99999
	on_pad["route"] = r.route.duplicate(true)
	var was := F._hash(u)
	for pid in [-1, 0, 2, 99]:
		Routes.stop_all(u, pid)
	t.check(F._hash(u) == was, "a ban of nobody stops nothing")
	F._do(u, Commands.towns_home(0, 1), -1)
	F._do(u, Commands.player_offline(0, 1), -1)
	t.check(int(sam.route.on) == 0 and int(on_pad.route.on) == 0 and int(r.route.on) == 1, "his two are stopped, not mine: %s" % [u.fleet.rows])
	t.check(sam.route.out == r.route.out and int(sam.ph) == Ships.Ph.WAY and sam.load == {"goods": [[R.BREAD, 10]]}, "it flies on, with its bread: %s" % [sam])
	was = F._hash(u)
	F._do(u, Commands.towns_home(0, 1), -1)
	t.check(F._hash(u) == was, "twice is once")
	var got := RestTest._reload(u)
	t.check(got[0] == "" and F._hash(got[1]) == F._hash(u), "saved like that: %s" % got[0])
	# Mine, by the same road: it lands by itself with everything, and no route starts it again.
	r["pid"] = 1
	_stop_and_land(t, u, to, id)

static func _stop_and_land(t, u, to: int, id: int) -> void:
	var r: Dictionary = u.fleet.ship(id)
	Routes.stop_all(u, 1)
	r["pid"] = 0
	var logs: int = _stock(u, to)[R.LOGS]
	_jump(u, int(r.t1) - u.tick)
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == to and _stock(u, to)[R.LOGS] + Manifest.goods_in(r.load) == logs + 40, "down with all of it: %s" % [r])
	_look(u, id, 5)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u, id) == "Stopped", "and it stays: %s" % [r])

# --- A planet asleep -----------------------------------------------------------------------------------------------------

func test_routes_a_planet_asleep(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	_stock(u, to)[R.STONE] = 0
	RestTest._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "nobody is there: it sleeps")
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var id: int = u.fleet.rows[0].id
	RestTest._steps(u, Routes.STEP)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and u.asleep(to), "off, and the planet sleeps on: %s" % _line(u, id))
	r.t1 = u.tick + Routes.LEAD + 5
	RestTest._steps(u, 4)
	t.check(u.asleep(to), "still asleep")
	RestTest._steps(u, 3)
	t.check(u.bodies.has(to), "awake just before it lands")
	var logs: int = _stock(u, to)[R.LOGS]
	RestTest._steps(u, Routes.LEAD - 3)
	var was := _count(u)
	for i in Routes.STEP + 2:
		if int(r.ph) == Ships.Ph.WAY:
			was = _count(u)
			_jump(u, 1)
	t.check(int(r.ph) == Ships.Ph.LOADING and _stock(u, to)[R.LOGS] >= logs + 40, "the real town unloads: %s" % [r])
	t.check(Census.diff(was, _count(u)).is_empty(), "to the unit: %s" % [Census.diff(was, _count(u))])
	# It waits for stone there. The planet goes to sleep under it, and what the books find brings it back.
	_stock(u, to)[R.STONE] = 0
	var steps := 0
	while not u.asleep(to) and steps < Rest.SOON + Rest.STAY + 600:
		_stock(u, to)[R.STONE] = 0
		u.step()
		steps += 1
	t.check(u.asleep(to) and int(r.ph) == Ships.Ph.LOADING, "asleep with the ship on it: %s" % Rest.why_awake(u, to) if u.bodies.has(to) else "")
	if not u.asleep(to):
		return
	t.check(_line(u, id) == "Waiting: not enough stone", _line(u, id))
	var got := RestTest._reload(u)
	t.check(got[0] == "" and F._hash(got[1]) == F._hash(u), "saved like that")
	for m in [u, got[1]]:
		m.naps[to].books = m.naps[to].books.duplicate(true)
		Routes.Books._town_of(m.naps[to].books, 0).stock[R.STONE] = 20 * Routes.Books.K
		RestTest._steps(m, Routes.STEP + Routes.CALL + 2)
	t.check(u.bodies.has(to), "enough by the books: it calls the planet")
	RestTest._steps(u, 1)
	RestTest._steps(got[1], 1)
	t.check(F._hash(got[1]) == F._hash(u), "the same on a machine that joined")

## Goods aboard and the planet asleep under it: "full" is said only after its call found it full, and then it calls once a day.
func test_routes_full_storage_on_a_planet_asleep(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	_look(u, id)
	_fill(u, to)
	_land(u, id)
	_look(u, id, 3)
	t.check(int(r.from) == to and _line(u, id) == "Waiting: storage is full", _line(u, id))
	_sleep(u, to)
	t.check(u.asleep(to) and not r.load.is_empty(), "asleep, still loaded: %s" % [r])
	if not u.asleep(to):
		return
	t.check(_line(u, id) == "Waiting: it looks for room in the storage", "it calls at once, not in a day: %s" % _line(u, id))
	# The route is set anew: nobody has tried since.
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], [[R.LOGS, 40, 0]])))
	t.check(_line(u, id) == "Unloading", "not tried yet: %s" % _line(u, id))
	u.naps[to].books = u.naps[to].books.duplicate(true)
	for i in Routes.STEP + 1:
		if u.asleep(to) and int(r.route.nx) == 0:
			u.step()
	t.check(u.asleep(to) and u.tick < int(r.route.nx) and _line(u, id) == "Unloading", "it has called, nothing is known yet: %s" % _line(u, id))
	RestTest._steps(u, Routes.CALL + 2)
	t.check(u.bodies.has(to), "it calls the planet")
	if not u.bodies.has(to):
		return
	for i in 2 * Routes.STEP:
		_fill(u, to)
		u.step()
	t.check(_line(u, id) == "Waiting: storage is full", "tried, and full: %s" % _line(u, id))
	_sleep(u, to)
	t.check(u.asleep(to) and _line(u, id) == "Waiting: storage is full, it looks again in a day", "and it says when it looks again: %s" % _line(u, id))
	t.check(r.load.goods.size() == 1, "its goods wait aboard: %s" % [r.load])
	if not u.asleep(to):
		return
	# One call a day: the planet sleeps on until then.
	RestTest._steps(u, Routes.STEP + Routes.CALL + 2)
	t.check(u.asleep(to) and int(u.naps[to].wake) < 0 and u.tick < int(r.route.nx), "it is not called again the same day")
	r.route.nx = u.tick
	RestTest._steps(u, Routes.STEP + Routes.CALL + 2)
	t.check(u.bodies.has(to), "a day later it is: %s" % _line(u, id))

## The books of a planet asleep count goods that are spoken for: they never end the time a ship is stuck, so its player hears
## of it after a day, and it still looks at the real stores once a day.
func test_routes_goods_short_on_a_planet_asleep(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	_look(u, id)
	_spoken_for(u, to)
	_land(u, id)
	_look(u, id)
	var since: int = r.route.w
	t.check(int(r.from) == to and r.load.is_empty() and since > 0 and _line(u, id) == "Waiting: not enough stone", "9 there, none free: %s, %s" % [_line(u, id), r])
	var calls := []
	var told := []
	var lines := {}
	for i in 2 * Defs.DAY_TICKS:
		if int(r.ph) != Ships.Ph.LOADING or (calls.size() == 2 and u.bodies.has(to)):
			break
		_spoken_for(u, to)
		var was := [int(r.route.nx), int(r.route.told)]
		u.step()
		if int(r.route.nx) != was[0]:
			calls.append(u.tick)
		if int(r.route.told) != was[1]:
			told.append(u.tick)
			t.check(_said(u, "Ship %d has been waiting for a day: not enough goods, it looks again in a day" % id) == 1, "in the news: %s" % _line(u, id))
		var line := _line(u, id)
		if not lines.has(line) and line.contains("again"):
			var fuel = r.fuel
			r.fuel = 0
			t.check(_line(u, id) == "Waiting: goods or fuel are missing, it looks again in a day", "without fuel of its own: %s" % _line(u, id))
			r.fuel = fuel
		lines[line] = true
	t.check(calls.size() == 2 and calls[1] - calls[0] >= Defs.DAY_TICKS and calls[1] - calls[0] <= Defs.DAY_TICKS + Routes.STEP, "it calls its planet once a day: %s" % [calls])
	t.check(told.size() == 1 and told[0] - since >= Defs.DAY_TICKS and told[0] - since <= Defs.DAY_TICKS + Routes.STEP, "one line, after a day: stuck since %d, told %s" % [since, told])
	t.check(int(r.route.w) == since, "stuck all that time: %s" % [r.route])
	var said := lines.keys()
	said.sort()
	t.check(said == ["Waiting: it looks at the goods there", "Waiting: not enough goods, it looks again in a day", "Waiting: not enough stone"], "never as if all were well: %s" % [said])
	if not u.bodies.has(to):
		return
	# Now they are really free.
	_spoken_for(u, to)
	u.bodies[to].player(0).colony.stock_reserved[R.STONE] = 0
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY and r.load.goods == [[R.STONE, 9]] and int(r.route.w) == 0, "off with them: %s, %s" % [_line(u, id), r])

## Planet `id` has the 9 stone the route wants, and every one of them is spoken for.
static func _spoken_for(u, id: int) -> void:
	if u.bodies.has(id):
		var c = u.bodies[id].player(0).colony
		c.stock[R.STONE] = 9
		c.stock_reserved[R.STONE] = 9

static func _fill(u, id: int) -> void:
	while u.bodies[id].player(0).colony.deposit_goods(R.STONE, 50) > 0:
		pass

## The real clock until planet `id` sleeps, its storage full all the time.
static func _sleep(u, id: int) -> void:
	for i in Rest.SOON + Rest.STAY + 600:
		if u.asleep(id):
			return
		_fill(u, id)
		u.step()

## A planet that can't be read never wakes: no ship leaves for it, one that is on its way waits above and says so.
func test_routes_a_planet_that_never_wakes(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	RestTest._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "it sleeps")
	if not u.asleep(to):
		return
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	u.naps[to]["bad"] = "broken"
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u, id) == "Waiting: nothing can land there", "it stays at home: %s" % _line(u, id))
	u.naps[to].erase("bad")
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY, "off: %s" % _line(u, id))
	u.naps[to]["bad"] = "broken"
	r.t1 = u.tick
	_look(u, id, 4)
	t.check(int(r.ph) == Ships.Ph.WAY and _line(u, id) == "Waiting: nothing can land there", "it waits above: %s" % _line(u, id))
	t.check(r.load.goods == [[R.LOGS, 40]], "with its goods: %s" % [r.load])

## Only so many planets may be awake at once: a ship that would wake one more stays where it is and says so.
func test_routes_too_many_planets(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	RestTest._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "it sleeps")
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	for i in u.AWAY_PER_WORLD:
		u.fleet.launch(u.fleet.add(1, 0, 0, u.tick), 5000 + i, u.tick, u.tick + 100 * Defs.DAY_TICKS)
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.LOADING and _line(u, id) == "Waiting: too many planets are busy", "it stays at home: %s" % _line(u, id))
	# The same for one that stands there with goods aboard.
	var home := [r.from, r.pad, r.load]
	r.from = to
	r.pad = -id
	r.load = {"goods": [[R.LOGS, 40]]}
	t.check(_line(u, id) == "Waiting: too many planets are busy", "it can't unload: %s" % _line(u, id))
	u.fleet.rows = [r]
	t.check(_line(u, id) == "Waiting: it looks for room in the storage", "it can now, and nobody saw a full storage: %s" % _line(u, id))
	r.route.w = 0
	t.check(_line(u, id) == "Unloading", "the same for one that never waited: %s" % _line(u, id))
	r.from = home[0]
	r.pad = home[1]
	r.load = home[2]
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY, "off: %s" % _line(u, id))

# --- A save changes nothing ----------------------------------------------------------------------------------------------

## What a ship brought into a town goes into the diary of its planet with the tick that brought it. When only a save or a
## hash took it over, a town that fell before the next one was counted on the computer that saved and nowhere else.
func test_routes_a_town_falls_after_a_save(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	RestTest._steps(u, 2)
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_load(0, g[1], {"goods": [[R.LOGS, 40]]}))
	F._do(u, Commands.space_launch(0, g[1], to))
	t.check(u.fleet.rows.size() == 1 and int(u.fleet.rows[0].ph) == Ships.Ph.WAY and u.bodies.has(to), "off by hand: %s" % [u.fleet.rows])
	if u.fleet.rows.is_empty():
		return
	u.fleet.rows[0].t1 = u.tick + 1
	var logs: int = _stock(u, to)[R.LOGS]
	var got := RestTest._reload(u)
	var v = got[1]
	t.check(got[0] == "" and F._hash(v) == F._hash(u), "two computers, one world (%s)" % got[0])
	for i in 3:
		u.step()
		v.step()
		F._hash(u)
		SaveSystem.to_json(u, 1)                 # this one saves, the other does not
	t.check(_stock(u, to)[R.LOGS] == logs + 40 and _stock(v, to)[R.LOGS] == logs + 40, "the logs are in both towns")
	# (looked at before the town falls: its rows go with it, Rest._ended, and the hashes at the end are the same either way)
	var books: Dictionary = u.awake_rows[to].diary.to_save()
	t.check(books.has("out") and str(books) == str(v.awake_rows[to].diary.to_save()), "one diary: %s" % [books.get("out")])
	for w in [u, v]:
		var p = w.bodies[to].player(0)
		w.bodies[to]._town_gone(p, p.colony)
		RestTest._steps(w, 5)
	t.check(F._hash(u) == F._hash(v), "the town fell, still one world")

## Routes, a town at war and a ship in every phase: hashes and saves only read, and a world that is saved all the time goes
## the same way as one that never is.
func test_routes_a_save_changes_nothing(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	for i in 3:
		TripsTest._build(u.home, 0, Pad.KIND)
	TripsTest._fill(u, 0, 0)
	var pads: Array = Pad.of(u.home, 0)
	t.check(pads.size() == 4, "four pads at home: %s" % [pads])
	if pads.size() != 4:
		return
	_stock(u, 0)[R.LOGS] = 80
	_stock(u, 0)[R.IRON] = 0
	_stock(u, to)[R.STONE] = 0
	F._do(u, Commands.space_route(0, 0, pads[0], _rt(pads[0], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var one: int = u.fleet.rows[0].id
	_look(u, one)
	_land(u, one)                              # stands there and waits for stone
	F._do(u, Commands.space_route(0, 0, pads[1], _rt(pads[1], [[R.IRON, 400, 0]])))      # waits at home
	TripsTest._build(u.bodies[to], 0, Pad.KIND)
	TripsTest._fill(u, to, 0)
	var far: Array = Pad.of(u.bodies[to], 0)
	t.check(far.size() == 1, "a pad there, with a rocket on it: %s" % [far])
	if far.is_empty():
		return
	F._do(u, Commands.space_route(0, 0, pads[2], _rt(pads[2], [[R.LOGS, 40, 0]], [], 0, 1, far[0])))   # waits over that pad
	var three: int = u.fleet.rows[-1].id
	_look(u, three)
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_load(0, pads[3], {"goods": [[R.LOGS, 20]]}))                 # by hand, on its way
	F._do(u, Commands.space_launch(0, pads[3], to))
	RestTest._quarrel(u, to, true)
	t.check(u.fleet.rows.size() == 4, "four ships: %s" % [u.fleet.rows])
	if u.fleet.rows.size() != 4:
		return
	u.fleet.rows[2].t1 = u.tick + 1
	u.fleet.rows[3].t1 = u.tick + 900
	RestTest._steps(u, 3)
	var ph: Array = u.fleet.rows.map(func(r): return [u.fleet.phase(r, u.tick), int(r.from)])
	t.check(ph == [[Ships.Ph.LOADING, to], [Ships.Ph.LOADING, 0], [Ships.Ph.WAITING, 0], [Ships.Ph.WAY, 0]], "a ship in every phase: %s" % [ph])
	t.check(u.bodies.has(to) and Rest.why_awake(u, to) != "", "the town at war is awake")
	var was := F._hash(u)
	var text := JSON.stringify(u.to_dict())
	for i in 3:
		t.check(F._hash(u) == was and JSON.stringify(u.to_dict()) == text, "hash and save %d change nothing" % i)
	var got := RestTest._reload(u)
	var v = got[1]
	t.check(got[0] == "" and F._hash(v) == was, "a joiner has the same world (%s)" % got[0])
	for i in 2000:
		u.step()
		v.step()
		if i % 50 == 0:
			F._hash(u)
			SaveSystem.to_json(u, 1)
		if i == 1000:                             # the pad is free: the one above it comes down
			for w in [u, v]:
				w.bodies[to].player(0).colony.building(far[0]).erase("rk")
	t.check(u.fleet.rows.all(func(r): return u.fleet.phase(r, u.tick) != Ships.Ph.WAITING), "none waits up there any more: %s" % [u.fleet.rows])
	t.check(F._hash(u) == F._hash(v), "2000 ticks later, saved 40 times or never: one world")

# --- What a second reader found ------------------------------------------------------------------------------------------

## Stopped on its way home, a place on the ground picked by hand, and switched on again: it lands on its pad, where it can
## leave from. On the ground at home it would be taken apart and its route be over.
func test_routes_on_again_forgets_the_place(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 40
	var logs := [[R.LOGS, 40, 0]]
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], logs)))
	var id: int = u.fleet.rows[0].id
	_look(u, id)
	_land(u, id)
	_look(u, id)
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0 and r.load.is_empty(), "on its way home, empty: %s" % [r])
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], logs, [], 0, 0)))
	var at := Manifest.near_town(u.home, 0, Routes.BARE)
	F._do(u, Commands.space_land(0, id, at.x, at.y))
	t.check(at.x >= 0 and r.at == [at.x, at.y], "a place by hand: %s" % [r.at])
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], logs, [], 0, 0)))
	t.check(r.at == [at.x, at.y], "still by hand: the place stays")
	F._do(u, Commands.space_route(0, id, 0, _rt(g[1], logs)))
	t.check(r.at.is_empty(), "on again: the place is gone")
	_land(u, id)
	r = u.fleet.ship(id)
	t.check(int(r.get("pad", 0)) == g[1] and Routes.on(r) and u.home.player(0).colony.building(g[1]).has("rk"), "it stands on its pad, its route goes on: %s" % [r])
	t.check(_said(u, "so its route is over") == 0, "and nothing was taken apart")

## Its planet sleeps and by the books the goods are not there: it looks at the real town once a day, as when they are, and
## leaves with what it finds. Before, nothing ever woke that town and the ship stood there for good.
func test_routes_short_by_the_books(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	_stock(u, 0)[R.LOGS] = 40
	F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], [[R.LOGS, 40, 0]], [[R.STONE, 9, 0]])))
	var id: int = u.fleet.rows[0].id
	var r: Dictionary = u.fleet.ship(id)
	_look(u, id)
	_stock(u, to)[R.STONE] = 0
	_land(u, id)
	_look(u, id)
	_sleep_bare(u, to)
	t.check(u.asleep(to) and int(r.from) == to and r.load.is_empty() and _line(u, id) == "Waiting: not enough stone", "asleep, no stone: %s, %s" % [_line(u, id), r])
	if not u.asleep(to):
		return
	var from: int = u.tick
	for i in Routes.STEP + Routes.CALL + 2:
		if not u.bodies.has(to):
			u.step()
	t.check(u.bodies.has(to), "it calls the planet: %s" % [r.route])
	if not u.bodies.has(to):
		return
	var nx: int = r.route.nx
	t.check(nx > from + Defs.DAY_TICKS and nx <= u.tick + Defs.DAY_TICKS, "the next time in a day: %d" % (nx - u.tick))
	_sleep_bare(u, to)
	t.check(u.asleep(to) and _line(u, id) == "Waiting: not enough stone", "nothing there: it sleeps again: %s" % _line(u, id))
	if not u.asleep(to):
		return
	for i in 600:
		u.step()
		if u.bodies.has(to):
			break
	t.check(u.asleep(to) and int(r.route.nx) == nx, "and is left alone until then: %s" % [r.route])
	r.route.nx = u.tick
	for i in Routes.STEP + Routes.CALL + 2:
		if not u.bodies.has(to):
			u.step()
	t.check(u.bodies.has(to), "a day later it is called again")
	if not u.bodies.has(to):
		return
	_stock(u, to)[R.STONE] = 9
	_look(u, id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == 0 and r.load.get("goods", []) == [[R.STONE, 9]], "the real town has it: off home: %s" % [r])

## The real clock until planet `id` sleeps, never any stone there.
static func _sleep_bare(u, id: int) -> void:
	for i in Rest.SOON + Rest.STAY + 600:
		if u.asleep(id):
			return
		_stock(u, id)[R.STONE] = 0
		u.step()

## A plan no screen can send is stopped at the gate already, by the same rules the ship goes by.
func test_routes_plans_at_the_gate(t) -> void:
	var good := _rt(7, [[R.LOGS, 40, 10]], [[R.STONE, 9, 0]], 30, 1, 3)
	for rt in [good, {}, _rt(7, [], [[R.STONE, 1, 0]], 0, 0), JSON.parse_string(JSON.stringify(good))]:
		t.check(CmdCheck.refusal(Commands.space_route(0, 0, 7, rt)) == "", "a sound plan: %s" % [rt])
	var most := Manifest.MAX_GOODS
	for rt in [good.merged({"days": 31}, true), good.merged({"days": -1}, true), good.merged({"days": 1.5}, true), good.merged({"on": 2}, true),
			good.merged({"a": 0}, true), good.merged({"b": "3"}, true), good.merged({"more": 1}), {"a": 7}, _rt(7, []), _rt(7, [[R.LOGS, 2.5, 0]]),
			_rt(7, [[R.LOGS, 0, 0]]), _rt(7, [[R.LOGS, most + 1, 0]]), _rt(7, [[R.LOGS, most, 0], [R.STONE, 1, 0]]), _rt(7, [[R.LOGS, 1, -1]]),
			_rt(7, [[R.LOGS, 1, Routes.KEEP_MAX + 1]]), _rt(7, [[Defs.RES_COUNT, 1, 0]]), _rt(7, [[R.LOGS, 1, 0], [R.LOGS, 1, 0]])]:
		t.check(CmdCheck.refusal(Commands.space_route(0, 0, 7, rt)) == CmdCheck.T_BROKEN, "no such plan: %s" % [rt])

## An empty ship on its way to a place picked by hand, and somebody built there meanwhile: it stays up and says so, as one
## with goods does. Before, it came down on top of the building.
func test_routes_an_empty_ship_on_a_built_place(t) -> void:
	for built in [false, true]:
		var g := _two()
		var u = g[0]
		var to: int = g[2]
		_stock(u, 0)[R.LOGS] = 0
		var plan := [[[R.LOGS, 40, 0]], [[R.STONE, 9, 0]], 3]
		F._do(u, Commands.space_route(0, 0, g[1], _rt(g[1], plan[0], plan[1], plan[2])))
		var id: int = u.fleet.rows[0].id
		_look(u, id)
		var r: Dictionary = u.fleet.ship(id)
		F._do(u, Commands.space_route(0, id, 0, _rt(g[1], plan[0], plan[1], plan[2], 0)))
		var s = u.bodies[to]
		var at := Manifest.near_town(s, 0, Routes.BARE)
		F._do(u, Commands.space_land(0, id, at.x, at.y))
		t.check(int(r.ph) == Ships.Ph.WAY and r.load.is_empty() and r.at == [at.x, at.y], "empty, a place by hand: %s" % [r])
		if built:
			s.world.blocked[Defs.tkey(at.x, at.y)] = 1
		_jump(u, int(r.t1) - u.tick)
		if built:
			t.check(int(r.ph) == Ships.Ph.WAY and r.at.is_empty(), "it stays up there: %s" % [r])
			t.check(_said(u, "Pick another place for your ship") == 1, "and says so once: %s" % [u.home.events.slice(-2)])
			_jump(u, Flights.RETRY)
			t.check(int(r.ph) != Ships.Ph.WAY and r.at != [at.x, at.y], "then it finds a free place itself: %s" % [r])
		else:
			t.check(int(r.ph) != Ships.Ph.WAY and r.at == [at.x, at.y], "nothing built: it lands there: %s" % [r])

## One pad, one route: the second is refused and told which ship has the pad. Stopped, or somebody else's, it counts for
## nothing; and changing a route does not run into itself.
func test_routes_one_pad_one_route(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	for i in 2:
		TripsTest._build(u.home, 0, Pad.KIND)
		TripsTest._build(u.bodies[to], 0, Pad.KIND)
	TripsTest._fill(u, 0, 0)
	var pads: Array = Pad.of(u.home, 0)
	var far: Array = Pad.of(u.bodies[to], 0)
	t.check(pads.size() == 3 and far.size() == 2, "pads: %s, %s" % [pads, far])
	if pads.size() != 3 or far.size() != 2:
		return
	for p: int in far:                       # free to land on
		u.bodies[to].player(0).colony.building(p).erase("rk")
	_stock(u, 0)[R.IRON] = 0
	var goods := [[R.IRON, 400, 0]]
	F._do(u, Commands.space_route(0, 0, pads[0], _rt(pads[0], goods, [], 0, 1, far[0])))
	var one: Dictionary = u.fleet.rows[0]
	one["name"] = "Moose"
	F._do(u, Commands.space_route(0, one.id, 0, _rt(pads[0], goods, [], 1, 1, far[0])))
	t.check(int(one.route.days) == 1, "its own route can be changed: %s" % [one.route])
	# The same pad there.
	F._do(u, Commands.space_route(0, 0, pads[1], _rt(pads[1], goods, [], 0, 1, far[0])))
	t.check(u.fleet.rows.size() == 1 and _said(u, "Moose lands on that pad over there. Pick another one.") == 1, "refused: %s" % [u.home.events.slice(-2)])
	F._do(u, Commands.space_route(0, 0, pads[1], _rt(pads[1], goods, [], 0, 1, far[1])))
	t.check(u.fleet.rows.size() == 2, "the other pad there is free")
	# The same pad at home: a ship on its way wants the pad the first one starts from.
	var two: Dictionary = u.fleet.rows[-1]
	two.merge({"ph": Ships.Ph.WAY, "to": to, "t1": u.tick + 900, "pad": 0}, true)
	F._do(u, Commands.space_route(0, two.id, 0, _rt(pads[0], goods, [], 0, 1, 0)))
	t.check(int(two.ph) == Ships.Ph.WAY and int(two.route.a) == pads[1] and _said(u, "Moose flies its route from this pad. Pick another one.") == 1, "refused: %s, %s" % [two, u.home.events.slice(-2)])
	F._do(u, Commands.space_route(0, two.id, 0, _rt(pads[0], goods, [], 0, 0, 0)))
	t.check(int(two.route.a) == pads[0] and int(two.route.on) == 0, "settings only: %s" % [two.route])
	F._do(u, Commands.space_route(0, two.id, 0, _rt(pads[0], goods, [], 0, 1, 0)))
	t.check(int(two.route.on) == 0 and _said(u, "Moose flies its route from this pad. Pick another one.") == 2, "not switched on: %s" % [two.route])
	one.pid = 1
	t.check(Routes._pads_error(u, 0, two, 0, _rt(pads[0], goods, [], 0, 1, far[0])) == "", "another player's route is not in the way")
	one.pid = 0

## A route that lands anywhere passes by a pad another route of his has chosen; by hand every pad is free to take.
func test_routes_passes_by_a_chosen_pad(t) -> void:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	var s = u.bodies[to]
	for i in 2:
		TripsTest._build(s, 0, Pad.KIND)
	var far: Array = Pad.of(s, 0)
	t.check(far.size() == 2, "two pads there: %s" % [far])
	if far.size() != 2:
		return
	var c = s.player(0).colony
	for p: int in far:
		c.building(p).erase("rk")
	var rows: Array = []
	for b: int in [far[0], 0]:
		var r: Dictionary = u.fleet.ship(u.fleet.add(0, 0, 0, u.tick))
		r["route"] = _rt(g[1], [[R.LOGS, 40, 0]], [], 0, 1, b).merged({"left": -1, "w": 0, "told": 0, "nx": 0})
		r.to = to
		r.ph = Ships.Ph.WAY
		r.t1 = u.tick
		rows.append(r)
	t.check(Manifest.pad_at(s, 0) == Manifest.middle(c.building(far[0])), "by hand: the first pad")
	t.check(Routes._place(u, rows[0], s) == Manifest.middle(c.building(far[0])), "the one that chose it lands on it")
	t.check(Routes._place(u, rows[1], s) == Manifest.middle(c.building(far[1])), "the other one on the second pad")
	c.building(far[1])["rk"] = {"s": 0, "n": 0}
	var at: Vector2i = Routes._place(u, rows[1], s)
	t.check(at.x >= 0 and Manifest.pad_under(s, 0, at) == 0, "or on the ground: %s" % at)
	rows[0].route.on = 0
	t.check(Routes._place(u, rows[1], s) == Manifest.middle(c.building(far[0])), "stopped: the pad is free")

## No ground free near the town: the ship looks again after 2 seconds, then 10, then a minute, the same on a machine that
## joins meanwhile. A pad that gets free takes it at once.
func test_routes_waits_for_ground(t) -> void:
	for by_hand in [false, true]:
		var g := _over_no_ground(1, by_hand)
		var u = g[0]
		var s = u.bodies[g[1]]
		var r: Dictionary = u.fleet.rows[0]
		t.check(not JSON.stringify(u.canonical()).contains("gnd"), "nothing of it before it waits")
		_look(u, r.id)
		var looks: Array = []
		for i in 45:
			var was: Array = r.get("gnd", [0, 0])
			_jump(u, 60)
			if r.get("gnd", [0, 0]) != was:
				looks.append(int(r.gnd[1]) - u.tick)
		t.check(int(r.ph) == Ships.Ph.WAY and looks == [300, 1800, 1800], "by hand %s: it looks less and less: %s, %s" % [by_hand, looks, r])
		var got := RestTest._reload(u)
		t.check(got[0] == "" and F._hash(got[1]) == F._hash(u) and got[1].fleet.rows[0].get("gnd", []) == r.gnd, "the same after a save: %s" % [got[0]])
		for p: int in Pad.of(s, 0):
			s.player(0).colony.building(p).erase("rk")
		t.check(Pad.of(s, 0).size() == 1 and u.tick + 120 < int(r.gnd[1]), "a pad, and a long wait left: %s" % [r])
		_jump(u, 60)
		t.check(int(r.ph) != Ships.Ph.WAY and not r.has("gnd"), "by hand %s: it lands on the pad at once: %s" % [by_hand, r])

## Ground gets free: found at the next look, and nothing is left of the wait. An order starts the waiting anew.
func test_routes_finds_ground_again(t) -> void:
	var g := _over_no_ground(1, false)
	var u = g[0]
	var r: Dictionary = u.fleet.rows[0]
	_look(u, r.id)
	_look(u, r.id)
	t.check(r.has("gnd") and int(r.gnd[0]) == 2, "it waits: %s" % [r])
	var plan := _rt(int(r.route.a), [[R.LOGS, 40, 0]])
	F._do(u, Commands.space_route(0, r.id, 0, plan))
	t.check(not r.has("gnd"), "an order: it looks at once")
	_look(u, r.id)
	t.check(int(r.get("gnd", [0, 0])[0]) == 1, "and waits anew: %s" % [r])
	for k: int in g[2]:
		u.bodies[g[1]].world.blocked.erase(k)
	u.bodies[g[1]].world.pass_ver += 1
	_jump(u, 60)
	t.check(int(r.ph) != Ships.Ph.WAY and not r.has("gnd"), "down, and nothing left of the wait: %s" % [r])
	var d: Dictionary = u.fleet.to_dict()
	for bad in [7, "x", [1], [0, 5], ["a", 5], [1, 2, 3]]:
		d.rows[0]["gnd"] = bad
		var f = Ships.new()
		f.from_dict(d)
		t.check(not f.rows[0].has("gnd"), "no such wait in a save: %s" % [bad])

## `n` ships over his town on another planet, its one pad taken and no free ground. -> [universe, planet, the tiles blocked]
## cut = the ground is free, but no way leads from it to the town: the longest search there is.
static func _over_no_ground(n: int, by_hand: bool, cut := false) -> Array:
	var g := _two()
	var u = g[0]
	var to: int = g[2]
	var s = u.bodies[to]
	TripsTest._build(s, 0, Pad.KIND)
	TripsTest._fill(u, to, 0)
	var home: Vector2i = s.player(0).colony.home
	var keys: Array = []
	var far: int = Manifest.NEAR + 4
	for y in range(-far, far + 1):
		for x in range(-far, far + 1):
			var out := maxi(absi(x), absi(y))
			var k: int = Defs.tkey(home.x + x, home.y + y)
			if (out == 10 or (out < 10 and posmod(x, 3) == 0 and posmod(y, 3) == 0) if cut else posmod(x + far, 3) == 0 and posmod(y + far, 3) == 0) \
					and not s.world.blocked.has(k):
				s.world.blocked[k] = true
				keys.append(k)
	s.world.pass_ver += 1
	for i in n:
		var r: Dictionary = u.fleet.ship(u.fleet.add(0, 0, 0, u.tick))
		r.merge({"ph": Ships.Ph.WAY, "to": to, "t1": u.tick + (Routes.STEP - (u.tick + int(r.id)) % Routes.STEP if by_hand else 1), "pad": 0, "load": {"goods": [[R.LOGS, 5]]}}, true)
		if not by_hand:
			r["route"] = _rt(g[1], [[R.LOGS, 40, 0]]).merged({"left": -1, "w": 0, "told": 0, "nx": 0})
	return [u, to, keys]

## What 40 ships over a town without room cost: with a search every 60 ticks, as it was, and with the growing wait.
func test_routes_crowd_cost(t) -> void:
	for cut in [false, true]:
		var g := _over_no_ground(40, false, cut)
		var u = g[0]
		var s = u.bodies[g[1]]
		t.check(Manifest.near_town(s, 0, Routes.BARE).x < 0, "no ground (cut off %s)" % cut)
		var from := Time.get_ticks_usec()
		for i in 5:
			Manifest.near_town(s, 0, Routes.BARE)
		var one := (Time.get_ticks_usec() - from) / 5000.0
		t.check(one < 1000.0, "one search in vain takes %.0f ms (cut off %s)" % [one, cut])
		if one >= 1000.0:
			return                               # 40 ships would take many minutes
		var got: Array = []
		for old in [true, false]:
			for r: Dictionary in u.fleet.rows:
				r.erase("gnd")
			var sum := 0
			var most := 0
			var n := 120 if old else 3600
			for i in n:
				if old:
					for r: Dictionary in u.fleet.rows:
						r.erase("gnd")
				for id: int in u.bodies:
					u.bodies[id].tick += 1
				var a := Time.get_ticks_usec()
				Flights.fly(u)
				a = Time.get_ticks_usec() - a
				sum += a
				most = maxi(most, a)
			got.append_array([sum / float(n), most / 1000.0])
		print("SPACEROUTES crowd: 40 ships, %s: one search %.2f ms; every 60 ticks %.1f us a tick, worst %.2f ms; with the wait %.1f us a tick, worst %.2f ms"
			% ["cut off" if cut else "no ground", one, got[0], got[1], got[2], got[3]])
		t.check(u.fleet.rows.all(func(r): return int(r.ph) == Ships.Ph.WAY), "all of them wait")
		t.check(got[2] < got[0], "the wait saves time: %s" % [got])

# --- Two hundred trips ---------------------------------------------------------------------------------------------------

## The pad a player takes who does what a refusal says. A ship that stands on a pad: that one ("The ship stands on
## another pad"). Else his `pad`, or the first one no other route of his has chosen ("Pick another one"). All of them
## chosen: `pad`, and he is refused.
static func _free_pad(u, pid: int, id: int, pads: Array, pad: int) -> int:
	var r: Dictionary = u.fleet.ship(id) if id > 0 else {}
	if not r.is_empty() and int(r.ph) == Ships.Ph.LOADING and int(r.from) == 0 and int(r.get("pad", 0)) in pads:
		return int(r.pad)
	if id == 0 and u.home.player(pid).colony.building(pad).has("rk"):
		return pad
	var hers: Array = u.fleet.rows.filter(func(r): return int(r.pid) == pid and int(r.id) != id and Routes.on(r)).map(func(r): return int(r.route.a))
	if pad in hers:
		for p: int in pads:
			if not p in hers:
				return p
	return pad

## "Ship 29 flies its route from this pad", and the ship of this order stands on it, so it has no other: the order that
## stops ship 29's route, {} = nothing is in the way.
static func _stop_other(u, pid: int, id: int, cmd: Dictionary) -> Dictionary:
	var rt = Routes.clean(cmd.route) if cmd.route is Dictionary and not cmd.route.is_empty() else null
	if rt == null or int(rt.on) == 0 or not u.home.player(pid).colony.building(int(cmd.pad)).has("rk"):
		return {}
	var r: Dictionary = u.fleet.ship(id) if id > 0 else Flights.standing(u, pid, 0, int(cmd.pad))
	if id > 0 and (int(r.ph) != Ships.Ph.LOADING or int(r.from) != 0):
		return {}
	var no: String = Routes._pads_error(u, pid, r, int(cmd.pad), rt)
	for o: Dictionary in u.fleet.rows:
		if int(o.pid) == pid and Routes.on(o) and no == Routes.E_PAD_TAKEN % Routes.ship_name(o):
			var was: Dictionary = o.route
			return Commands.space_route(0, int(o.id), int(cmd.pad), _rt(int(was.a), was.out.duplicate(true), was.back.duplicate(true), int(was.days), 0, int(was.b)))
	return {}

func test_routes_two_hundred_trips_with_three_players(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261223
	var u = Universe.around(PadTest._town(0))
	u.home.add_player("Sam", "Free Folk", 1)
	u.home.add_player("Kim", "", 2)
	var to: int = u.target()
	for pid in PLAYERS:
		if Pad.of(u.home, pid).is_empty():
			TripsTest._build(u.home, pid, "warehouse")
			TripsTest._build(u.home, pid, Pad.KIND)
		TripsTest._build(u.home, pid, Pad.KIND)
		TripsTest._fill(u, 0, pid)
		ShipTest._grow(u.home, pid, 6)
		u.home.player(pid).colony.deposit_goods(R.BREAD, 60)
		var c = u.home.player(pid).colony
		var crew: Array = []
		for a in c.agents:
			if crew.size() < 2 and Manifest._people_error(c, [int(a.id)], {}) == "" and Manifest.Families.can_work(a):
				crew.append(int(a.id))
		var pad: int = Pad.of(u.home, pid)[0]
		var at: Vector2i = u.good_spots(to, pid)[0]
		F._do(u, Commands.space_load(0, pad, {"people": crew, "goods": [[R.BREAD, 20]]}), pid)
		F._do(u, Commands.space_launch(0, pad, to, at.x, at.y), pid)
		F._arrive(u, int(u.fleet.rows[-1].id))
		t.check(u.population(pid, to) == 2, "player %d has a town there: %d" % [pid, u.population(pid, to)])
		if pid > 0:
			TripsTest._build(u.bodies[to], pid, "warehouse")
			TripsTest._build(u.bodies[to], pid, Pad.KIND)
		while not u.fleet.rows.is_empty():       # the ship that brought them is not part of this
			u.fleet.drop(int(u.fleet.rows[0].id))
	var ms: Array = [u]
	var goods: Array = [R.LOGS, R.STONE, R.PLANKS, R.IRON, R.STEEL, R.COAL, R.CLOTH]
	var trips := 0
	var ph := {}
	var n := {}
	var dig := 1
	var bad := 0
	var rounds := 0
	var at_round: Array = []                 # the round of every 20th trip
	while trips < TRIPS and rounds < 60000 and bad < 5:
		rounds += 1
		var h = ms[0]
		# What the players do.
		var pid := rng.randi_range(0, PLAYERS - 1)
		var what := rng.randi_range(0, 99)
		var edit := Callable()
		var cmd := {}
		var first := {}                      # an order he gives before that one
		if what < 6:
			var g: int = goods[rng.randi_range(0, goods.size() - 1)]
			var many := rng.randi_range(5, 60)
			var there: int = [0, 0, to][rng.randi_range(0, 2)]
			edit = func(m): m.bodies[there].player(pid).colony.deposit_goods(g, many)
		elif what < 10:
			var g: int = goods[rng.randi_range(0, goods.size() - 1)]
			var there: int = [0, to][rng.randi_range(0, 1)]
			edit = func(m): m.bodies[there].player(pid).colony.stock[g] = 0
		elif what < 30:
			edit = func(m): _full(m, 0, pid)
		elif what < 31:
			var pads: Array = Pad.of(h.home, pid)
			var pad: int = pads[rng.randi_range(0, pads.size() - 1)]
			var b: Dictionary = h.home.player(pid).colony.building(pad)
			if not b.has("rk") and h.fleet.rows.filter(func(r): return int(r.pid) == pid).size() < 3:
				edit = func(m): m.home.player(pid).colony.building(pad)["rk"] = {"s": Pad.STEPS.size(), "n": 0}
		elif what < 36 or h.fleet.rows.is_empty():
			var pads: Array = Pad.of(h.home, pid)
			var far: Array = Pad.of(h.bodies[to], pid)
			var pad: int = pads[rng.randi_range(0, pads.size() - 1)]
			var mine: Array = h.fleet.rows.filter(func(r): return int(r.pid) == pid)
			var id: int = 0 if mine.is_empty() or rng.randi_range(0, 1) == 0 else int(mine[rng.randi_range(0, mine.size() - 1)].id)
			pad = _free_pad(h, pid, id, pads, pad)
			var rows := []
			for w in 2:
				var some: Array = []
				for g: int in goods.slice(rng.randi_range(0, 3), rng.randi_range(4, 6)):
					if rng.randi_range(0, 2) == 0:
						some.append([g, rng.randi_range(1, 60), [0, 0, 10, 30][rng.randi_range(0, 3)]])
				rows.append(some)
			cmd = Commands.space_route(0, id, pad, _rt(pad, rows[0], rows[1], [0, 0, 1, 2][rng.randi_range(0, 3)],
				0 if rng.randi_range(0, 9) == 0 else 1, far[0] if not far.is_empty() and rng.randi_range(0, 2) == 0 else 0))
			if rng.randi_range(0, 19) == 0:
				cmd.route = {}
			if rng.randi_range(0, 19) == 0:
				cmd.route = [{"a": 1}, 7, null, {"a": pad, "b": "x", "out": 3, "back": {}, "days": 1, "on": 1}][rng.randi_range(0, 3)]
			first = _stop_other(h, pid, id, cmd)
		elif what < 37:
			cmd = Commands.player_offline(0, pid) if h.online(pid) else Commands.player_online(0, pid)
			edit = func(m): TripsTest._tell(m, cmd.duplicate())
		elif what < 38 and rng.randi_range(0, 3) == 0:
			var got := RestTest._reload(h)               # somebody joins; half the time the host leaves and he carries on
			if got[0] != "" or F._hash(got[1]) != F._hash(h):
				bad += 1
				t.check(false, "round %d: the joiner has another world: %s" % [rounds, got[0]])
			ms = [got[1]] if rng.randi_range(0, 1) == 0 else [h, got[1]]
			n["joins"] = int(n.get("joins", 0)) + 1
		if edit.is_valid():
			for m in ms:
				edit.call(m)
		var was := _count(ms[0])
		if not cmd.is_empty() and not edit.is_valid():
			for m in ms:
				if not first.is_empty():
					F._do(m, first.duplicate(true), pid)
				F._do(m, cmd.duplicate(true), pid)
			n["others stopped"] = int(n.get("others stopped", 0)) + (0 if first.is_empty() else 1)
		# On to the next tick a ship looks at its route.
		h = ms[0]
		var whole: Array = h.fleet.rows.filter(func(r): return not r.has("apart"))
		var hop := _hop(h)
		for m in ms:
			_jump(m, hop)
		for r: Dictionary in whole:
			if r.has("apart"):                  # its route was stopped and it came down off a pad: its parts are goods now
				was = Census.add(was, Census.of_load({"goods": Pad.parts()}))
				n["apart"] = int(n.get("apart", 0)) + 1
		var d := Census.diff(was, _count(h))
		if not d.is_empty():
			bad += 1
			t.check(false, "round %d, tick %d: %s; ships %s" % [rounds, h.tick, d.slice(0, 6), h.fleet.rows])
		for r: Dictionary in h.fleet.rows:
			if int(r.ph) == Ships.Ph.LOADING and ph.get(int(r.id)) == Ships.Ph.WAY:
				trips += 1
				dig = ShipTest._mix(dig, F._hash(h).hash())
				n["home" if int(r.from) == 0 else "there"] = int(n.get("home" if int(r.from) == 0 else "there", 0)) + 1
				if trips % 20 == 0:
					at_round.append(rounds)
			ph[int(r.id)] = int(r.ph)
			if r.has("route"):
				var s := String(Routes.state(h, r)[0])
				n[s.split(",")[0].split(" to ")[0].rstrip("0123456789%")] = 1 + int(n.get(s.split(",")[0].split(" to ")[0].rstrip("0123456789%"), 0))
		if ms.size() > 1 and rounds % 20 == 0 and F._hash(ms[0]) != F._hash(ms[1]):
			bad += 1
			t.check(false, "round %d: two machines have two worlds" % rounds)
	print("SPACEROUTES trips=%d rounds=%d tick=%d digest=%d" % [trips, rounds, ms[0].tick, dig])
	print("SPACEROUTES seen: %s; every 20th trip in round %s" % [n, at_round])
	if trips < TRIPS:
		for r: Dictionary in ms[0].fleet.rows:
			print("SPACEROUTES stands: %s | %s" % [Routes.state(ms[0], r) if r.has("route") else "no route", r])
		for pid in PLAYERS:
			print("SPACEROUTES pads of %d: %s, there %s" % [pid, Pad.of(ms[0].home, pid).map(func(p): return [p, ms[0].home.player(pid).colony.building(p).get("rk")]),
				Pad.of(ms[0].bodies[to], pid).map(func(p): return [p, ms[0].bodies[to].player(pid).colony.building(p).get("rk")]) if ms[0].bodies.has(to) else "asleep"])
	t.check(trips >= TRIPS, "%d trips" % trips)
	t.check(int(n.get("home", 0)) > 40 and int(n.get("there", 0)) > 40 and int(n.get("joins", 0)) > 0, "both ways, with joiners")
	t.check(_said(ms[0], "stopped its route") == 0, "no order of a route was ever refused")
	t.check(DIGEST == 0 or dig == DIGEST, "the same everywhere: %d, not %d" % [dig, DIGEST])

# --- Cost ----------------------------------------------------------------------------------------------------------------

func test_routes_cost(t) -> void:
	var g := _two()
	var u = g[0]
	_stock(u, 0)[R.LOGS] = 0
	t.check(not JSON.stringify(u.canonical()).contains("route"), "a world without routes has nothing of them")
	var none := _time(u)
	for i in 20:
		var r: Dictionary = u.fleet.ship(u.fleet.add(0, 0, 0, u.tick))
		r["pad"] = g[1]
		r.at = [0, 0]
		r["route"] = _rt(g[1], [[R.LOGS, 40, 0], [R.IRON, 5, 0]], [[R.STONE, 9, 0]]).merged({"left": -1, "w": 0, "told": 0, "nx": 0})
	var twenty := _time(u)
	print("SPACEROUTES cost: %.2f us a tick without, %.2f with 20 routes" % [none, twenty])
	var most := 40.0 if OS.get_name() == "Windows" else 20.0       # the cloud's Windows machines are slower
	t.check(twenty - none <= most, "20 routes: %.2f us a tick, at most %d" % [twenty - none, most])

## Microseconds a tick, the best of nine.
static func _time(u) -> float:
	var best := INF
	for k in 9:
		var from := Time.get_ticks_usec()
		for i in 600:
			u.home.tick += 1
			Flights.fly(u)
		best = minf(best, (Time.get_ticks_usec() - from) / 600.0)
	return best
