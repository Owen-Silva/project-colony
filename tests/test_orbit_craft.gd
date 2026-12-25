extends RefCounted
## Lane orbit-2: the craft. A transport, a space fighter and a platform are built on a launch pad, go up into orbit, come
## down again and are mended on a pad.

const Defs = preload("res://sim/defs.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Ships = preload("res://sim/space/ship.gd")
const Flights = preload("res://sim/space/flights.gd")
const Pad = preload("res://sim/space/pad.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const PadPanel = preload("res://ui/pad_panel.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Orbit = preload("res://sim/space/orbit.gd")
const Rig = preload("res://tests/test_space_pad.gd")
const HERO := {"hero": true}

## Another player's ships stand in the way of everything.
class Shut extends "res://sim/space/orbit.gd":
	static func blocked(_u, _r: Dictionary, _seen = null) -> bool:
		return true

## Only home is blocked, by the rules of the real one: a ship that ran long enough is through.
class HomeShut extends "res://sim/space/orbit.gd":
	static func blocked(u, r: Dictionary, _seen = null) -> bool:
		return int(r.to) == 0 and int(r.ph) == Ships.Ph.WAY and int(r.t1) <= u.tick \
			and not (r.has("exit") and int(r.exit) <= u.tick)

# --- Helpers ---------------------------------------------------------------------------------------------------------

## A game with a full ship of this kind on player 0's pad: [u, pad id, the other planet].
static func _game(kind := 0) -> Array:
	var g := F._game()
	_full(g[0], kind)
	return g

static func _full(u, kind: int) -> void:
	F._rocket(u)
	if kind != 0:
		Rig._pad(u.home).rk["k"] = kind

static func _go(u, pad: int, to: int, body := 0) -> String:
	var cmd := Commands.orbit_up(0, pad, to)
	if body != 0:
		cmd["body"] = body
	return Flights.up(u, 0, cmd)

## The player's own order up, through the queue as it comes off the wire.
static func _order_up(u, pad: int, to: int) -> void:
	F._do(u, Commands.orbit_up(0, pad, to))

static func _over(u, kind: int, to: int, pid := 0) -> Dictionary:
	var r: Dictionary = u.fleet.ship(u.fleet.add(pid, kind, u.HOME, u.tick))
	r.to = to
	r["pad"] = 0
	r.ph = Ships.Ph.ORBIT
	return r

static func _home_spot(u) -> Vector2i:
	return u.good_spots(u.HOME, 0)[0]

# --- On the pad ------------------------------------------------------------------------------------------------------

## A build from before orbit reads a fighter on its pad as a rocket: it has to refuse the save, whatever else there is.
func test_craft_on_a_pad_is_a_save_of_its_own(t) -> void:
	for kind in [0, Ships.Kind.FIGHTER, Ships.Kind.PLATFORM]:
		var u = _game()[0]
		var old: int = SaveSystem.save_version_for(u)
		t.check(old < SaveSystem.SPACE_SAVE_VERSION and SaveSystem.save_version_for(u.home) == old, "a rocket on its pad, home alone: %d" % old)
		Rig._pad(u.home).rk = {"s": 0, "n": 0}
		if kind != 0:
			Rig._pad(u.home).rk["k"] = kind
		var want: int = SaveSystem.ORBIT_SAVE_VERSION if kind != 0 else old
		t.check(SaveSystem.save_version_for(u) == want and SaveSystem.save_version_for(u.home) == want, "kind %d has just been begun: %d, not %d" % [kind, want, SaveSystem.save_version_for(u)])
		t.check(not u.to_dict().has("space"), "nothing of space beside it")
		var two := R._reload(u)
		t.check(two[0] == "" and F._hash(two[1]) == F._hash(u) and Pad.kind_of(Rig._pad(two[1].home)) == kind, "kind %d: it comes back the same: '%s'" % [kind, two[0]])

## Loaded, on its way to land, and on the pad of a planet that falls asleep: the number stays 11 and it all loads.
func test_craft_of_its_own_wherever_it_is(t) -> void:
	var g := _game(Ships.Kind.FIGHTER)
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], HERO))
	t.check(u.fleet.rows.size() == 1 and int(u.fleet.rows[0].kind) == Ships.Kind.FIGHTER, "loaded: %s" % [u.fleet.rows])
	Rig._pad(u.home).erase("rk")
	t.check(SaveSystem.save_version_for(u) == SaveSystem.ORBIT_SAVE_VERSION, "a fighter in the list alone: 11")
	u.fleet.rows[0].kind = 0
	t.check(SaveSystem.save_version_for(u) == SaveSystem.SPACE_SAVE_VERSION, "a rocket there: 10")
	g = R._away()
	u = g[0]
	var s = u.bodies[g[1]]
	t.check(SaveSystem.save_version_for(u) == SaveSystem.SPACE_SAVE_VERSION, "a town on another planet: 10")
	var b: Dictionary = Rig._pad(u.home).duplicate(true)
	b.merge({"id": s.colony.next_id, "rk": {"s": 0, "n": 0, "k": Ships.Kind.PLATFORM}}, true)
	s.colony.next_id += 1
	s.colony.buildings.append(b)
	s.colony._by_id[int(b.id)] = b
	t.check(SaveSystem.save_version_for(u) == SaveSystem.ORBIT_SAVE_VERSION, "a platform is being built there: 11")
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
	t.check(SaveSystem.unpack(d)[0] == "", "and it is read: '%s'" % SaveSystem.unpack(d)[0])
	var n: Dictionary = Books.sleep(s)
	t.check(int(JSON.parse_string(n.text).version) == SaveSystem.ORBIT_SAVE_VERSION and String(Books.read(n.text).why) == "", "asleep: 11 in its own text, and it wakes: '%s'" % Books.read(n.text).why)

func test_craft_each_kind_is_built(t) -> void:
	for kind in 3:
		var s = Rig._town(4, true)
		var c = s.colony
		var b := Rig._pad(s)
		t.check(Pad.KINDS[kind].size() == Pad.STEPS.size(), "%s: as many steps as a transport" % Pad.NAMES[kind])
		var need := Pad.to_go(b, kind)
		for e in need:
			c.stock[int(e[0])] = int(e[1])
		t.check(Pad.command(c, int(b.id), true, kind) == "", "%s is ordered" % Pad.NAMES[kind])
		t.check(b.rk == ({"s": 0, "n": 0} if kind == 0 else {"s": 0, "n": 0, "k": kind}), "its row: %s" % [b.rk])
		t.check(Pad.to_go(b) == need, "what is still to do is what a new one takes")
		var n := Rig._run(s, 80000, func(): return Pad.state(b) == Pad.READY)
		t.check(n > 0 and Pad.kind_of(b) == kind, "%s is ready after %d ticks" % [Pad.NAMES[kind], n])
		for e in need:
			t.check(Rig._held(s, int(e[0])) == 0, "%s: all %s went in" % [Pad.NAMES[kind], Defs.RES_IDS[int(e[0])]])

## Stopped with a bundle in hand, waiting for a good, full, taken down: the pad counts with the goods of what stands on it.
func test_craft_the_pad_counts_by_kind(t) -> void:
	for kind in 3:
		var n: String = Pad.NAMES[kind]
		var s = Rig._town(4, true)
		var c = s.colony
		var b := Rig._pad(s)
		var guns: Dictionary = Pad.KINDS[kind][3]
		Pad.command(c, int(b.id), true, kind)
		b.rk.s = 3
		var empty := Defs.zeros()
		c.stock = empty.duplicate()
		c.stock[Defs.Res.ELECTRONICS] = 10
		t.check(Pad.missing(c, b) == (Defs.Res.STEEL if kind > 0 else -1), "%s: waits for steel only if it has guns: %d" % [n, Pad.missing(c, b)])
		for e in guns["in"]:
			c.stock[int(e[0])] = int(e[1]) * int(guns.n)
		var was: Dictionary = F.Census.of_sim(s)
		var hand := func(): return c.agents.any(func(a): return a.task.get("k", "") == "craft" and a.task.get("w", false) and int(a.task.b) == int(b.id))
		t.check(Rig._run(s, 6000, hand) >= 0, "%s: a bundle is being worked on" % n)
		var now: Dictionary = F.Census.of_sim(s)
		for e in guns["in"]:
			var good := "good " + String(Defs.RES_IDS[int(e[0])])
			t.check(int(now.get(good, 0)) == int(was.get(good, 0)), "%s: the bundle in hand is counted, %s: %d, now %d" % [n, good, int(was.get(good, 0)), int(now.get(good, 0))])
		t.check(Pad.command(c, int(b.id), false) == "" and Rig._said(s, "%s stopped." % n), "%s: stopped" % n)
		for e in guns["in"]:
			t.check(Rig._held(s, int(e[0])) == int(e[1]) * int(guns.n), "%s: all %s is back" % [n, Defs.RES_IDS[int(e[0])]])
		b["rk"] = {"s": 1, "n": 0, "k": kind}
		var all := 0
		for i in Pad.FUEL_STEP:
			all += int(Pad.KINDS[kind][i].n)
		t.check(Pad.built_pct(b) == int(Pad.KINDS[kind][0].n) * 100 / all, "%s: %d%% built" % [n, Pad.built_pct(b)])
		b.rk.s = 3
		b.rk.n = int(guns.n) - 1
		Pad.finish(c, b)
		t.check(Pad.state(b) == Pad.FILLING and Rig._said(s, "The %s is built." % n.to_lower()), "%s: said when it is built" % n)
		var fuel: Dictionary = Pad.KINDS[kind][Pad.FUEL_STEP]
		b.rk.n = int(fuel.n) - 1
		t.check(Pad.fuel_pct(b) == (int(fuel.n) - 1) * 100 / int(fuel.n), "%s: %d%% fuel" % [n, Pad.fuel_pct(b)])
		Pad.finish(c, b)
		t.check(Pad.state(b) == Pad.READY and Rig._said(s, "The %s is ready on the launch pad." % n.to_lower()), "%s: and when it is ready" % n)
		var back := Defs.zeros()
		Pad.add_salvage(c, b, back)
		t.check(int(back[Defs.Res.FUEL]) == int(fuel["in"][0][1]) * int(fuel.n), "%s: its fuel comes back: %d" % [n, int(back[Defs.Res.FUEL])])
		t.check(Rig._said(s, "The %s on the launch pad was scrapped" % n.to_lower()), "%s: said by its name" % n)

func test_craft_odd_kinds_are_refused(t) -> void:
	var s = Rig._town(0, true)
	var b := Rig._pad(s)
	for k in [-1, 3, 1.5, "1", null, [], {}, Vector2i.ONE]:
		t.check(Pad.command(s.colony, int(b.id), true, k) == Flights.E_BAD and not b.has("rk"), "kind %s" % [k])
	t.check(Pad.command(s.colony, int(b.id), true, 2.0) == "" and Pad.kind_of(b) == 2, "2.0 off the wire is 2")
	t.check(typeof(b.rk.k) == TYPE_INT, "and saved whole")

func test_craft_what_each_carries(t) -> void:
	var g := _game(Ships.Kind.FIGHTER)
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 1)}))
	t.check(u.fleet.rows.is_empty() and Rig._said(u.home, Flights.E_FIGHTER), "a fighter takes no colonist")
	F._do(u, Commands.space_load(0, g[1], HERO))
	t.check(u.fleet.rows.size() == 1 and int(u.fleet.rows[0].kind) == Ships.Kind.FIGHTER, "it takes its pilot")
	F._do(u, Commands.space_load(0, g[1], {"goods": [[Defs.Res.BREAD, 5]]}))
	t.check(not u.fleet.rows[0].load.has("goods"), "and no goods after him")
	g = _game(Ships.Kind.PLATFORM)
	u = g[0]
	F._do(u, Commands.space_load(0, g[1], HERO))
	t.check(u.fleet.rows.is_empty() and Rig._said(u.home, Flights.E_NO_CARGO), "a platform takes nobody")

# --- Up --------------------------------------------------------------------------------------------------------------

func test_craft_up_over_its_own_planet(t) -> void:
	for kind in 3:
		var g := _game(kind)
		var u = g[0]
		t.check(_go(u, g[1], u.HOME) == "", "%s goes up" % Pad.NAMES[kind])
		var r: Dictionary = u.fleet.ship(1)
		t.check(int(r.kind) == kind and int(r.ph) == Ships.Ph.WAY and int(r.t1) - u.tick == 300, "10 seconds: %s" % [r])
		t.check(not Rig._pad(u.home).has("rk"), "the pad is empty")
		R._steps(u, 299)
		t.check(int(r.ph) == Ships.Ph.WAY, "still on its way")
		R._steps(u, 3)
		t.check(int(r.ph) == Ships.Ph.ORBIT and not r.has("stay") and int(r.to) == u.HOME and r.at == [], "in orbit: %s" % [r])
		var back := R._reload(u)
		t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "a save keeps it '%s'" % back[0])

func test_craft_up_over_another_planet(t) -> void:
	var g := _game()
	var u = g[0]
	t.check(_go(u, g[1], 9999) == Flights.E_TOO_FAR, "no such planet")
	t.check(_go(u, g[1], g[2]) == "", "an empty transport may go: nobody lands")
	var r: Dictionary = u.fleet.ship(1)
	t.check(int(r.t1) - u.tick == Ships.trip_ticks(u.gal(), 0, g[2]), "the usual trip")
	F._arrive(u, 1)
	t.check(int(r.ph) == Ships.Ph.ORBIT and int(r.to) == g[2] and not u.bodies.has(g[2]), "in orbit, and no planet opened for it")
	t.check(Flights.up(u, 0, Commands.orbit_go(0, 1, g[2])) == Flights.E_UP, "it is there already")
	t.check(Flights.up(u, 0, Commands.orbit_go(0, 1, u.HOME)) == "" and int(r.from) == g[2] and r.has("stay"), "and back over home")
	t.check(Flights.up(u, 0, Commands.orbit_go(0, 1, g[2])) == Flights.E_NO_UP, "not while it flies")
	F._do(u, Commands.space_land(0, 1, 5, 5))
	t.check(Rig._said(u.home, Flights.E_RISING) and r.at == [], "nor down before it is up")

## Nobody aboard gets out up there: they are no people on the way to that town. His one awake planet still counts.
func test_craft_what_the_town_below_counts(t) -> void:
	var g := _game()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2)}))
	t.check(_go(u, g[1], g[2]) == "" and Flights._on_the_way(u, 0, g[2]) == 0, "going up: %d on their way to the town" % Flights._on_the_way(u, 0, g[2]))
	u.fleet.ship(1).erase("stay")
	t.check(Flights._on_the_way(u, 0, g[2]) == 2, "going to land: two")
	g = _game()
	u = g[0]
	var b := R._other(u, g[2])
	u.open_body(b)
	u.home.set_present(0, false)
	u.away[0] = [b, 1]
	u._sync_afar()
	t.check(_go(u, g[1], g[2]) == Flights.E_OWN_CAP % u.body_name(b), "one planet away from home at a time")
	t.check(_go(u, g[1], 0) == "", "over home always")

func test_craft_up_error_only_looks(t) -> void:
	var g := _game()
	var u = g[0]
	var was := F._hash(u)
	t.check(Flights.up_error(u, 0, Commands.orbit_up(0, g[1], 0)) == "" and F._hash(u) == was and u.fleet.rows.is_empty(), "nothing changed")
	for cmd: Dictionary in [{}, {"to": 0}, {"to": "0", "pad": g[1]}, {"to": -1, "pad": g[1]}, {"to": 0, "ship": "1"},
			{"to": 0, "ship": 7}, {"to": 0, "pad": 0}, {"to": 0, "pad": -7}, {"to": 0, "pad": 99999}, {"to": 0, "pad": g[1], "body": 77}]:
		cmd["type"] = "orbit_go"
		t.check(Flights.up(u, 0, cmd) != "" and F._hash(u) == was, "refused: %s" % [cmd])
	t.check(Flights.up_error(u, 1, Commands.orbit_up(0, g[1], 0)) != "", "not another player's pad")
	Rig._to(u.home, Pad.FUEL_STEP, 3)
	t.check(_go(u, g[1], 0) != "" and u.fleet.rows.is_empty(), "not with a half full tank")

func test_craft_a_platform_stays(t) -> void:
	var g := _game(Ships.Kind.PLATFORM)
	var u = g[0]
	t.check(_go(u, g[1], g[2]) == Flights.E_PLATFORM, "only over its own planet")
	t.check(Flights.launch_error(u, 0, 0, g[1], g[2]) == Flights.E_PLATFORM, "no trip either")
	t.check(_go(u, g[1], 0) == "", "up")
	F._arrive(u, 1)
	t.check(Flights.up(u, 0, Commands.orbit_go(0, 1, g[2])) == Flights.E_PLATFORM, "never to another planet")
	t.check(Flights.up(u, 0, Commands.orbit_go(0, 1, 0)) == Flights.E_UP, "and over its own it is already")
	t.check(Flights.launch_error(u, 0, 0, -1, g[2]) == Flights.E_PLATFORM, "nor on a trip")
	var at := _home_spot(u)
	t.check(Flights._land(u, 0, 1, at.x, at.y) == Flights.E_PLATFORM, "nor down")
	t.check(int(u.fleet.ship(1).ph) == Ships.Ph.ORBIT, "it is still there")
	_full(u, Ships.Kind.PLATFORM)
	t.check(_go(u, g[1], 0) == Orbit.E_ONE, "one platform a planet")
	_full(u, 0)
	t.check(_go(u, g[1], 0) == "", "it takes no ship's place")

func test_craft_eight_ships_with_those_on_their_way(t) -> void:
	var g := _game()
	var u = g[0]
	for i in 7:
		_over(u, i % 2, u.HOME)
	_over(u, 0, u.HOME, 1)
	_over(u, 0, g[2])
	t.check(_go(u, g[1], 0) == "", "the eighth goes: another player's and another planet's don't count")
	_full(u, Ships.Kind.FIGHTER)
	t.check(int(u.fleet.rows.back().ph) == Ships.Ph.WAY and _go(u, g[1], 0) == Orbit.E_FULL, "the ninth waits, the eighth is still on its way")
	_full(u, Ships.Kind.PLATFORM)
	t.check(_go(u, g[1], 0) == "", "a platform is no ship")
	_full(u, Ships.Kind.PLATFORM)
	t.check(_go(u, g[1], 0) == Orbit.E_ONE, "but there is one on its way already")

func test_craft_the_way_is_shut(t) -> void:
	var g := _game()
	var u = g[0]
	_go(u, g[1], 0)
	var open = u.orbit
	u.orbit = Shut.new()
	F._arrive(u, 1)
	var r: Dictionary = u.fleet.ship(1)
	t.check(u.fleet.phase(r, u.tick) == Ships.Ph.WAITING and r.has("stay"), "it waits outside")
	u.orbit = open
	Flights.fly(u)
	t.check(int(r.ph) == Ships.Ph.ORBIT, "and goes in when the way is free")
	u.orbit = Shut.new()
	var at := _home_spot(u)
	t.check(Flights._land(u, 0, 1, at.x, at.y) == "", "down again")
	Flights.fly(u)
	t.check(int(r.ph) == Ships.Ph.WAY and r.at == [at.x, at.y], "a landing waits too")

func test_craft_a_start_from_a_blocked_planet(t) -> void:
	var g := _game()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2)}))
	u.orbit = HomeShut.new()
	F._do(u, Commands.space_launch(0, g[1], g[2]))
	var r: Dictionary = u.fleet.ship(1)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.get("exit", 0)) - int(r.t0) == 600, "20 seconds under fire: %s" % [r])
	t.check(int(r.t1) - int(r.t0) == Ships.trip_ticks(u.gal(), 0, g[2]), "the trip is as long as ever")
	var back := R._reload(u)
	t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "a save keeps it '%s'" % back[0])
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	F._do(u, Commands.space_land(0, 1, at.x, at.y))
	F._arrive(u, 1)
	t.check(int(r.ph) == Ships.Ph.LOADING and not r.has("exit"), "down: nothing of it is left: %s" % [r])

func test_craft_who_else_is_under_fire(t) -> void:
	var g := _game()
	var u = g[0]
	var r := _over(u, 0, u.HOME)
	F._do(u, Commands.space_launch(0, -int(r.id), g[2]))
	t.check(int(r.ph) == Ships.Ph.WAY and not r.has("exit"), "nobody blocks: nobody shoots")
	u.orbit = HomeShut.new()
	r = _over(u, 0, u.HOME)
	F._do(u, Commands.space_launch(0, -int(r.id), g[2]))
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.get("exit", 0)) - int(r.t0) == 600, "one that leaves orbit is: %s" % [r])
	r = _over(u, 0, u.HOME)
	r.ph = Ships.Ph.WAY
	r.from = g[2]
	r.t1 = u.tick
	F._do(u, Commands.space_launch(0, -int(r.id), g[2]))
	t.check(int(r.to) == g[2] and not r.has("exit"), "one that waits outside turns back unhurt: %s" % [r])
	t.check(_go(u, g[1], 0) == "", "and up from the blocked ground")
	r = u.fleet.rows.back()
	t.check(int(r.get("exit", 0)) - u.tick == 600 and int(r.t1) - u.tick == 300, "the same 20 seconds: %s" % [r])
	R._steps(u, 598)
	t.check(int(r.ph) == Ships.Ph.WAY, "it is held up")
	R._steps(u, 4)
	t.check(int(r.ph) == Ships.Ph.ORBIT and not r.has("exit"), "then it is through: %s" % [r])

# --- The whole way, tick by tick, from the order to the real arrival ---------------------------------------------------

## Step u, save and load it half way, and step both on to `more` ticks after the ship's arrival. -> [error, the loaded one].
static func _whole_way(u, id: int, more: int, orbit = null) -> Array:
	var half: int = (int(u.fleet.ship(id).t1) - u.tick) / 2
	var left: int = int(u.fleet.ship(id).t1) - u.tick - half + more
	R._steps(u, half)
	var back := R._reload(u)
	if orbit != null:
		back[1].orbit = orbit
	R._steps(u, left)
	R._steps(back[1], left)
	return back

func test_craft_the_whole_way_up_and_no_further(t) -> void:
	for away in [false, true]:
		var g := _game()
		var u = g[0]
		var to: int = g[2] if away else u.HOME
		var n := "another planet" if away else "home"
		F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
		_order_up(u, g[1], to)
		var r: Dictionary = u.fleet.ship(1)
		t.check(int(r.ph) == Ships.Ph.WAY and r.has("stay"), "%s: on its way: %s" % [n, r])
		var back := _whole_way(u, 1, 900)
		for w in [u, back[1]]:
			r = w.fleet.ship(1)
			t.check(int(r.ph) == Ships.Ph.ORBIT and not r.has("stay") and int(r.to) == to and r.at == [], "%s: up there, 30 seconds later still: %s" % [n, r])
			t.check(r.load.has("hero") and (r.load.people as Array).size() == 2 and w.where(0) == -1, "%s: nobody got out" % n)
			t.check(not w.bodies.has(g[2]), "%s: no planet was opened" % n)
		t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "%s: the same after a save and load half way '%s'" % [n, back[0]])
		var at: Vector2i = u.good_spots(to, 0).back()
		for w in [u, back[1]]:
			F._do(w, Commands.space_land(0, 1, at.x, at.y))
			t.check(int(w.fleet.ship(1).ph) == Ships.Ph.WAY and int(w.fleet.ship(1).t1) == w.tick, "%s: down at once, by the Universe's clock" % n)
			R._steps(w, 3)
			t.check(w.where(0) == to and F._here(w, 0) == [to], "%s: he stands there" % n)
		t.check(F._hash(back[1]) == F._hash(u), "%s: both the same on the ground" % n)

func test_craft_a_shut_way_the_whole_way(t) -> void:
	for up in [false, true]:
		var g := _game()
		var u = g[0]
		var at: Vector2i = u.good_spots(g[2], 0)[0]
		F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
		if up:
			_order_up(u, g[1], g[2])
		else:
			F._do(u, Commands.space_launch(0, g[1], g[2], at.x, at.y))
		var n := "up" if up else "down"
		u.orbit = Shut.new()
		var back := _whole_way(u, 1, 300, Shut.new())
		t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "%s: the same after a save and load half way '%s'" % [n, back[0]])
		for w in [u, back[1]]:
			var r: Dictionary = w.fleet.ship(1)
			t.check(w.fleet.phase(r, w.tick) == Ships.Ph.WAITING and r.has("stay") == up, "%s: it waits outside: %s" % [n, r])
			t.check(r.load.has("hero") and (r.load.people as Array).size() == 2 and not w.bodies.has(g[2]), "%s: all aboard, nothing unloaded" % n)
			w.orbit = Orbit.new()
			R._steps(w, 2)
			t.check(int(r.ph) == (Ships.Ph.ORBIT if up else Ships.Ph.LOADING), "%s: in as soon as the way is free: %s" % [n, r])
			t.check(w.where(0) == (-1 if up else g[2]) and w.population(0, g[2]) == (-1 if up else 2), "%s: and only then they get out" % n)
		t.check(F._hash(back[1]) == F._hash(u), "%s: both the same at the end" % n)

## His town over there sleeps on while a ship goes up over it, and wakes when the ship comes down.
func test_craft_over_a_sleeping_town(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	R._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "it sleeps")
	_full(u, 0)
	var pad := int(Rig._pad(u.home).id)
	F._do(u, Commands.space_load(0, pad, HERO))
	t.check(_go(u, pad, to) == "", "up")
	var r: Dictionary = u.fleet.rows.back()
	var awake := 0
	for i in int(r.t1) - u.tick + 120:
		u.step()
		awake += 0 if u.asleep(to) else 1
	t.check(int(r.ph) == Ships.Ph.ORBIT and awake == 0, "the town was never woken for it: %d ticks awake" % awake)
	var at: Vector2i = u.good_spots(to, 0).back()
	F._do(u, Commands.space_land(0, int(r.id), at.x, at.y))
	t.check(int(r.t1) == u.tick, "down at once, by the Universe's clock")
	R._steps(u, 5)
	t.check(u.bodies.has(to) and u.where(0) == to and F._here(u, 0) == [to], "awake for the landing, and he stands there: %s" % [r])

## A ship that stands by his sleeping town, told to go up by its own number: the town wakes for it, as for its pad.
func test_craft_up_from_a_sleeping_town(t) -> void:
	for by_ship in [true, false]:
		var g := R._away()
		var u = g[0]
		var to: int = g[1]
		var n := "by its number" if by_ship else "by its pad"
		var pad := F._rocket(u)
		F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1), "goods": [[Defs.Res.BREAD, 40]]}))
		F._do(u, Commands.space_launch(0, pad, to))
		var id: int = u.fleet.rows[0].id
		F._arrive(u, id)
		for i in 3 * Rest.SOON:
			if not u.asleep(to):
				u.step()
		var r: Dictionary = u.fleet.ship(id)
		t.check(u.asleep(to) and int(r.ph) == Ships.Ph.LOADING and int(r.from) == to and int(r.fuel) > 0 and r.at.size() == 2, "%s: it stands there and the town sleeps: %s" % [n, r])
		var cmd := Commands.orbit_go(0, id, to) if by_ship else Commands.orbit_up(0, -id, to)
		F._do(u, cmd.duplicate(), 1, 0 if by_ship else to)
		t.check((u.naps[to].held as Array).is_empty() and int(u.naps[to].wake) < 0, "%s: another player wakes nobody" % n)
		if by_ship:
			var other := cmd.duplicate()
			other["by"] = 1
			t.check(u._needs(other) == Flights.NOT, "another player's order needs no planet for this ship")
		F._do(u, cmd.duplicate(), 0, 0 if by_ship else to)
		t.check((u.naps[to].held as Array).size() == 1 and int(u.naps[to].wake) >= 0, "%s: his order waits for the town" % n)
		var back := R._reload(u)
		t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "%s: the save has it '%s'" % [n, back[0]])
		for w in [u, back[1]]:
			R._steps(w, Rest.CALL + 2)
			t.check(w.bodies.has(to), "%s: awake" % n)
			r = w.fleet.ship(id)
			t.check(int(r.ph) == Ships.Ph.WAY and r.has("stay") and int(r.to) == to and r.at == [], "%s: up it goes, no place picked: %s" % [n, r])
		t.check(F._hash(back[1]) == F._hash(u), "%s: the same on the machine that had loaded" % n)

## One that is up already needs nobody on the ground.
func test_craft_no_town_wakes_for_one_that_is_up(t) -> void:
	var g := R._away()
	var u = g[0]
	R._steps(u, Rest.LOOK)
	t.check(u.asleep(g[1]), "it sleeps")
	var r := _over(u, 0, u.HOME)
	r.from = g[1]
	F._do(u, Commands.orbit_go(0, int(r.id), g[1]))
	t.check((u.naps[g[1]].held as Array).is_empty() and int(u.naps[g[1]].wake) < 0, "nobody was called")

# --- A place picked and taken back -----------------------------------------------------------------------------------

## The ship is up there with `aboard` (no hero in it: he is on the ground at home), `n` ticks on still: "" or what is wrong.
static func _still_up(u, id: int, to: int, n: int, aboard := HERO) -> String:
	R._steps(u, n)
	var r: Dictionary = u.fleet.ship(id)
	var hero: bool = aboard.has("hero")
	return "" if int(r.ph) == Ships.Ph.ORBIT and int(r.to) == to and r.at == [] and not r.has("down") and r.load.has("hero") == hero \
		and u.where(0) == (-1 if hero else u.HOME) else "%s, hero on %d" % [r, u.where(0)]

func test_craft_a_place_taken_back(t) -> void:
	for saved in [false, true]:
		for away in [false, true]:
			var g := _game()
			var u = g[0]
			var to: int = g[2] if away else u.HOME
			var n := "%s, %s" % ["another planet" if away else "home", "saved in between" if saved else "same turn"]
			F._do(u, Commands.space_load(0, g[1], HERO))
			_order_up(u, g[1], to)
			R._steps(u, int(u.fleet.ship(1).t1) - u.tick + 2)
			t.check(int(u.fleet.ship(1).ph) == Ships.Ph.ORBIT, "%s: up there" % n)
			var at: Vector2i = u.good_spots(to, 0).back()
			F._do(u, Commands.space_land(0, 1, at.x, at.y))
			t.check(int(u.fleet.ship(1).ph) == Ships.Ph.WAY and u.fleet.ship(1).at == [at.x, at.y], "%s: told to come down" % n)
			if saved:
				var back := R._reload(u)
				t.check(back[0] == "" and F._hash(back[1]) == F._hash(u), "%s: the save keeps it '%s'" % [n, back[0]])
				u = back[1]
			F._do(u, Commands.space_land(0, 1, -1, -1))
			t.check(_still_up(u, 1, to, 700) == "", "%s: it stays in orbit: %s" % [n, u.fleet.ship(1)])
			t.check(Ships.ORBIT_KEYS.all(func(k): return not u.fleet.ship(1).has(k)), "%s: nothing is left of it: %s" % [n, u.fleet.ship(1)])
			F._do(u, Commands.space_land(0, 1, at.x, at.y))
			R._steps(u, 3)
			t.check(u.where(0) == to and not u.fleet.ship(1).has("down"), "%s: down when he says so" % n)

## It can wait long over a shut planet with a place picked: taken back there, it does not come down when the way is free.
func test_craft_a_place_taken_back_while_it_waits(t) -> void:
	var g := _game()
	var u = g[0]
	_order_up(u, g[1], u.HOME)
	R._steps(u, int(u.fleet.ship(1).t1) - u.tick + 2)
	u.orbit = Shut.new()
	var at := _home_spot(u)
	F._do(u, Commands.space_land(0, 1, at.x, at.y))
	R._steps(u, 50)
	t.check(u.fleet.phase(u.fleet.ship(1), u.tick) == Ships.Ph.WAITING, "it waits for the way down")
	for i in 7:
		_over(u, 0, u.HOME)
	_full(u, 0)
	t.check(_go(u, Rig._pad(u.home).id, 0) == Orbit.E_FULL, "its place up there is kept for it")
	F._do(u, Commands.space_land(0, 1, -1, -1))
	u.orbit = Orbit.new()
	t.check(_still_up(u, 1, u.HOME, 200, {}) == "", "taken back: up there it stays: %s" % [u.fleet.ship(1)])

## An older game would land both of them: it must refuse the save.
func test_craft_the_save_of_one_on_its_way(t) -> void:
	var g := _game()
	var u = g[0]
	_order_up(u, g[1], g[2])
	var r: Dictionary = u.fleet.ship(1)
	t.check(int(r.ph) == Ships.Ph.WAY and SaveSystem.save_version_for(u) == SaveSystem.ORBIT_SAVE_VERSION, "on its way up")
	R._steps(u, int(r.t1) - u.tick + 2)
	var at: Vector2i = u.good_spots(g[2], 0).back()
	F._do(u, Commands.space_land(0, 1, at.x, at.y))
	t.check(int(r.ph) == Ships.Ph.WAY and SaveSystem.save_version_for(u) == SaveSystem.ORBIT_SAVE_VERSION, "on its way down")

func test_craft_a_place_that_is_gone(t) -> void:
	for aboard: Dictionary in [HERO, {}]:
		var g := _game()
		var u = g[0]
		if not aboard.is_empty():
			F._do(u, Commands.space_load(0, g[1], aboard))
		_order_up(u, g[1], u.HOME)
		R._steps(u, int(u.fleet.ship(1).t1) - u.tick + 2)
		var at := _home_spot(u)
		F._do(u, Commands.space_land(0, 1, at.x, at.y))
		u.fleet.ship(1).at = [0, 0]                # what was picked is no place any more
		t.check(Manifest.put_error(u.home, 0, HERO, Vector2i.ZERO) != "", "nobody can land in the corner")
		t.check(_still_up(u, 1, u.HOME, 200, aboard) == "", "%s: back in orbit, and it stays there: %s" % [aboard, u.fleet.ship(1)])

# --- Down ------------------------------------------------------------------------------------------------------------

func test_craft_down_with_a_load(t) -> void:
	var g := _game()
	var u = g[0]
	var was := F._count(u)
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	t.check(_go(u, g[1], g[2]) == "", "loaded and up")
	F._arrive(u, 1)
	var r: Dictionary = u.fleet.ship(1)
	t.check(int(r.ph) == Ships.Ph.ORBIT and r.load.has("hero"), "all stay aboard up there")
	r["hp"] = 100
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	F._do(u, Commands.space_land(0, 1, at.x, at.y))
	F._arrive(u, 1)
	t.check(int(r.ph) == Ships.Ph.LOADING and int(r.from) == g[2] and u.population(0, g[2]) == 2, "a new town of two: %s" % [r])
	t.check(u.where(0) == g[2], "his hero is there")
	t.check(int(r.hp) == 100, "in the open the damage stays")
	t.check(F.Census.diff(was, F._count(u)).is_empty(), "nothing lost, nothing made")
	t.check(_go(u, -1, g[2], g[2]) == "" and int(r.t1) - u.tick == 300 and int(r.hp) == 100, "up again from the open, still damaged")
	t.check(not r.has("fuel") and int(r.pad) == 0, "its fuel is burnt, it stands on nothing: %s" % [r])

func test_craft_a_pad_mends_it(t) -> void:
	for kind in 2:
		var g := _game(kind)
		var u = g[0]
		_go(u, g[1], 0)
		F._arrive(u, 1)
		var r: Dictionary = u.fleet.ship(1)
		r["hp"] = 5
		r["sh"] = 2
		F._do(u, Commands.space_land(0, 1, -1, -1))
		t.check(int(r.ph) == Ships.Ph.ORBIT, "it needs a place to land")
		var mid := Flights.Manifest.middle(Rig._pad(u.home))
		t.check(Flights._land(u, 0, 1, mid.x, mid.y) == "", "an empty ship comes down on the pad")
		Flights.fly(u)
		var b := Rig._pad(u.home)
		t.check(b.has("rk") and Pad.kind_of(b) == kind and Pad.state(b) == Pad.FILLING, "%s stands there, its tank empty" % Pad.NAMES[kind])
		t.check(not r.has("hp") and not r.has("sh"), "whole again: %s" % [r])
		t.check(u.fleet.rows.is_empty(), "and is the pad's own")

func test_craft_an_empty_one_in_the_open_at_home(t) -> void:
	var g := _game(Ships.Kind.FIGHTER)
	var u = g[0]
	_go(u, g[1], 0)
	F._arrive(u, 1)
	var steel := int(u.home.colony.stock[Defs.Res.STEEL])
	var at: Vector2i = u.good_spots(u.HOME, 0).back()       # the first is the pad it left, and there it would stay whole
	t.check(Flights.Manifest.pad_under(u.home, 0, at) <= 0, "no pad under it")
	F._do(u, Commands.space_land(0, 1, at.x, at.y))
	Flights.fly(u)
	t.check(u.fleet.rows.is_empty() and not Rig._pad(u.home).has("rk"), "it is down, and nobody's rocket")
	var want := 0
	for e in Pad.parts(Ships.Kind.FIGHTER):
		if int(e[0]) == Defs.Res.STEEL:
			want = int(e[1])
	t.check(want > 0 and int(u.home.colony.stock[Defs.Res.STEEL]) - steel == want, "taken apart: a fighter's goods come back, not a transport's")

## What a ship is worth, in plain numbers: what comes back when it is taken apart.
func test_craft_what_each_kind_is_made_of(t) -> void:
	var want := [[48, 40, 8, 24], [54, 24, 8, 32], [114, 70, 8, 60]]
	for kind in 3:
		var got := {}
		for e in Pad.parts(kind):
			got[int(e[0])] = int(e[1])
		var w: Array = want[kind]
		t.check(got == {Defs.Res.STEEL: w[0], Defs.Res.ALLOY: w[1], Defs.Res.ENGINE: w[2], Defs.Res.ELECTRONICS: w[3]}, "%s: %s" % [Pad.NAMES[kind], got])

## Sent home empty with no place picked, and the pad is taken: it finds one near the town by itself, like a full one.
func test_craft_an_empty_one_finds_its_own_place(t) -> void:
	var g := _game()
	var u = g[0]
	var id := int(_over(u, Ships.Kind.TRANSPORT, g[2]).id)
	F._do(u, Commands.space_launch(0, -id, u.HOME))
	var r: Dictionary = u.fleet.ship(id)
	t.check(int(r.ph) == Ships.Ph.WAY and int(r.to) == u.HOME and r.at == [] and r.load.is_empty(), "on its way home, empty: %s" % [r])
	t.check(Manifest.pad_at(u.home, 0).x < 0, "no free pad")
	F._arrive(u, id)
	t.check(u.fleet.rows.is_empty(), "it is down: %s" % [u.fleet.rows])

## With nobody aboard and no town of his down there, an empty ship finds no ground. A fighter is not told to bring colonists.
func test_craft_a_fighter_starts_no_town(t) -> void:
	for kind in [Ships.Kind.FIGHTER, Ships.Kind.TRANSPORT]:
		var want: String = Flights.E_FIGHTER_TOWN if kind == Ships.Kind.FIGHTER else Manifest.E_FOUND
		var g := _game()
		var u = g[0]
		var to: int = g[2]
		var n: String = Pad.NAMES[kind]
		u.open_body(to)
		var at: Vector2i = u.good_spots(to, 0)[0]
		var r := _over(u, kind, to)
		var id := int(r.id)
		t.check(u.landing(to, at.x, at.y, id) == want, "%s: on the map '%s'" % [n, u.landing(to, at.x, at.y, id)])
		var no := Flights._land(u, 0, id, at.x, at.y)
		t.check(no == want and int(r.ph) == Ships.Ph.ORBIT, "%s: told to land '%s'" % [n, no])
		r.to = u.HOME
		no = Flights._launch(u, 0, 0, -id, to, at.x, at.y)
		t.check(no == want and int(r.ph) == Ships.Ph.ORBIT, "%s: sent there '%s'" % [n, no])
		r["load"] = {"goods": []}
		no = Flights.launch_error(u, 0, 0, -id, to)
		t.check(no == want, "%s: with an empty list of goods '%s'" % [n, no])
		r["load"] = {}
		r.to = to
		r.ph = Ships.Ph.WAY
		r.t0 = u.tick
		r.t1 = u.tick
		r.at = [at.x, at.y]
		Flights.fly(u)
		# His town fell while it was on its way. A fighter stays up there and is told. An empty cargo ship lands on free ground (the
		# space version's rule: test_space_line3 an_empty_ship_and_no_town). Neither starts a town.
		var lands: bool = kind == Ships.Kind.TRANSPORT
		t.check(int(r.ph) == (Ships.Ph.LOADING if lands else Ships.Ph.WAY) and Rig._said(u.home, want) != lands, "%s: when it gets there: %s" % [n, r])
		t.check(u.population(0, to) < 0, "%s: no town there" % n)
		t.check(kind == Ships.Kind.TRANSPORT or not Rig._said(u.home, Manifest.E_FOUND), "%s: and no word of colonists" % n)

## Goods alone, told to land out of orbit, and his town there falls meanwhile: the ship goes back up into orbit and he is told
## once. (On its way from another planet it waits over the place instead: Flights.NO_TOWN.)
func test_craft_goods_alone_go_back_up(t) -> void:
	var g := _game()
	var u = g[0]
	var to: int = g[2]
	u.open_body(to)
	var at: Vector2i = u.good_spots(to, 0)[0]
	var r := _over(u, Ships.Kind.TRANSPORT, to)
	r["load"] = {"goods": [[Defs.Res.LOGS, 5]]}
	r.ph = Ships.Ph.WAY
	r.t0 = u.tick
	r.t1 = u.tick
	r.at = [at.x, at.y]
	r["down"] = 1
	Flights.fly(u)
	t.check(int(r.ph) == Ships.Ph.ORBIT and not r.has("down") and r.at == [], "back up in orbit: %s" % [r])
	t.check(r.load == {"goods": [[Defs.Res.LOGS, 5]]} and u.population(0, to) < 0, "with its goods, and no town there: %s" % [r.load])
	t.check(u.home.events.any(func(e): return String(e).begins_with(Manifest.E_FOUND)), "he is told why: %s" % [u.home.events.slice(-2)])

func test_craft_a_trip_out_of_orbit(t) -> void:
	var g := _game()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2)}))
	_go(u, g[1], 0)
	F._arrive(u, 1)
	var r: Dictionary = u.fleet.ship(1)
	u.orbit.falls = [{"ship": 1, "body": 0, "x": 5, "y": 5, "t": u.tick + 100}]
	var at := _home_spot(u)
	t.check(Flights.launch_error(u, 0, 0, -1, g[2]) == Flights.E_FALLING, "no trip while its soldiers fall")
	t.check(Flights._land(u, 0, 1, at.x, at.y) == Flights.E_FALLING, "no landing")
	t.check(Flights.up_error(u, 0, Commands.orbit_go(0, 1, g[2])) == Flights.E_FALLING, "and no other orbit")
	u.orbit.falls = []
	F._do(u, Commands.space_launch(0, -1, g[2]))
	t.check(int(r.ph) == Ships.Ph.WAY and not r.has("stay") and int(r.to) == g[2], "then it flies to land: %s" % [r])

func test_craft_a_lost_ship_frees_its_hero(t) -> void:
	var g := _game(Ships.Kind.FIGHTER)
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], HERO))
	_go(u, g[1], g[2])
	F._arrive(u, 1)
	t.check(int(u.fleet.ship(1).ph) == Ships.Ph.ORBIT and F._here(u, 0) == [], "the pilot is up there")
	t.check(Flights.lose(u, 1) == "" and u.fleet.rows.is_empty(), "the ship is gone")
	u._sync_afar()
	t.check(u.where(0) == u.HOME and F._here(u, 0) == [0], "he is home and well")

## His hero goes to the town he was over, not to the one he came from.
func test_craft_a_ship_lost_over_his_town(t) -> void:
	var g := R._away()
	var u = g[0]
	_full(u, Ships.Kind.FIGHTER)
	F._do(u, Commands.space_load(0, int(Rig._pad(u.home).id), HERO))
	t.check(_go(u, int(Rig._pad(u.home).id), g[1]) == "", "up over his other town")
	var r: Dictionary = u.fleet.rows.back()
	F._arrive(u, int(r.id))
	t.check(int(r.ph) == Ships.Ph.ORBIT and int(r.from) == u.HOME and u.bodies.has(g[1]), "over it, and it is awake: %s" % [r])
	t.check(Flights.lose(u, int(r.id)) == "", "lost")
	u._sync_afar()
	t.check(u.where(0) == g[1] and F._here(u, 0) == [g[1]], "he is in the town below: %d" % u.where(0))

## The same for one that comes down when it is lost, and for one that waits there for a place. One still on its way: where it left.
func test_craft_a_ship_lost_as_it_comes_down(t) -> void:
	for how in ["down", "waits", "on its way"]:
		var g := R._away()
		var u = g[0]
		_full(u, Ships.Kind.FIGHTER)
		F._do(u, Commands.space_load(0, int(Rig._pad(u.home).id), HERO))
		t.check(_go(u, int(Rig._pad(u.home).id), g[1]) == "", "%s: up over his other town" % how)
		var r: Dictionary = u.fleet.rows.back()
		if how == "down":
			F._arrive(u, int(r.id))
			t.check(int(r.ph) == Ships.Ph.ORBIT and u.fleet.choose(int(r.id), Vector2i(5, 5), u.tick) == "" and r.has("down"), "it comes down: %s" % [r])
		elif how == "waits":
			r.erase("stay")
			r.t1 = u.tick
		t.check(int(r.ph) == Ships.Ph.WAY and int(r.from) == u.HOME and int(r.to) == g[1] and u.bodies.has(g[1]), "%s: %s" % [how, r])
		t.check(Flights.lose(u, int(r.id)) == "", "%s: lost" % how)
		u._sync_afar()
		var there: int = u.HOME if how == "on its way" else g[1]
		t.check(u.where(0) == there and F._here(u, 0) == [there], "%s: he is in the town it was over: %d, not %d" % [how, there, u.where(0)])

## Eight full pads and everybody's ships up there, the most there can be. Only a line in the log: the runner decides the time.
func test_craft_what_going_up_costs(t) -> void:
	var g := _game()
	var u = g[0]
	var c = u.home.colony
	var pads := [g[1]]
	for i in 7:
		var b: Dictionary = Rig._pad(u.home).duplicate(true)
		b.id = c.next_id
		c.next_id += 1
		c.buildings.append(b)
		c._by_id[int(b.id)] = b
		pads.append(int(b.id))
	for pid in range(1, 6):
		for i in 8:
			_over(u, i % 2, u.HOME, pid)
		_over(u, Ships.Kind.PLATFORM, u.HOME, pid)
	var ok := 0
	var t0 := Time.get_ticks_usec()
	for i in 1000:
		ok += 1 if Flights.up_error(u, 0, Commands.orbit_up(0, pads[i % 8], 0)) == "" else 0
	var t1 := Time.get_ticks_usec()
	var up := 0
	for pad: int in pads:
		up += 1 if _go(u, pad, 0) == "" else 0
	var t2 := Time.get_ticks_usec()
	print("  [orbit2] up_error %.1f us, up %.1f us, 8 pads, %d ships" % [(t1 - t0) / 1000.0, (t2 - t1) / 8.0, u.fleet.rows.size()])
	t.check(ok == 1000 and up == 8 and u.fleet.rows.size() == 53, "all went: %d %d" % [ok, up])

# --- The sky launcher's row, and the panel ------------------------------------------------------------------------------

func test_craft_sky_launcher_row(t) -> void:
	var s = Rig._town(0, true)
	var tc = s.colony.tech
	t.check(tc.kind_unlocked("sky_launcher"), "Rocketry opens it")
	t.check(tc.node("rocketry").kinds.has("sky_launcher"), "and its card in the tree says so")
	tc.done.erase("rocketry")
	t.check(not tc.kind_unlocked("sky_launcher"), "nothing else does")
	t.check(Defs.is_army_piece("sky_launcher") and String(Defs.BUILDINGS_ARMY.sky_launcher.tech) == "rocketry", "a piece for the wall tool")

func scene_test_craft_panel(t) -> void:
	var s = Rig._town(4, true)
	var b := Rig._pad(s)
	var p = PadPanel.new()
	t.root.add_child(p)
	var sent: Array = []
	p.command.connect(func(cmd: Dictionary): sent.append(cmd))
	p.show_building(s, int(b.id))
	t.check(p.kind_row.visible and p.kind_row.get_child_count() == 3 and p.build_btn.text == "Build a rocket", "three to choose from")
	for k in 3:
		var btn: Button = p.kind_row.get_child(k)
		btn.pressed.emit()
		t.check(btn.button_pressed and p.kind_for.visible and p.kind_for.text == PadPanel.KINDS[k][2], "what it is for: %s" % p.kind_for.text)
		for e in Pad.to_go(b, k):
			t.check(p.needs.text.contains(PadPanel.C.amount(int(e[1]), int(e[0]))), "%s in '%s'" % [e, p.needs.text])
		p.build_btn.pressed.emit()
		t.check(sent.size() == k + 1 and int(sent[k].get("kind", 0)) == k and sent[k].has("kind") == (k > 0), "the order: %s" % [sent[k]])
	t.check(Pad.command(s.colony, int(b.id), true, sent[2].kind) == "", "the platform is ordered")
	p.show_building(s, int(b.id))
	t.check(not p.kind_row.visible and not p.kind_for.visible and p.info.text == "Platform: 0% built. Now: frame.", p.info.text)
	b.rk.s = Pad.STEPS.size()
	p.show_building(s, int(b.id))
	t.check(p.info.text == "Ready to go up.", p.info.text)
	p.queue_free()

# --- What each kind takes aboard, by the real buttons ------------------------------------------------------------------

const Orders = preload("res://tests/test_space_orders_ui.gd")
const SpaceUi = preload("res://game/space_ui.gd")

## A transport's screen has everything on it, before and after a fighter's.
func _all_there(t, ls, on: bool) -> void:
	for name in ["CrewLine", "CrewMinus", "CrewPlus", "PackBase", "RoomLine", "LoadScroll"]:
		t.check(ls.root.find_child(name, true, false).is_visible_in_tree() == on, "%s shown: %s" % [name, on])
	t.check(ls.root.find_child("HeroGoes", true, false).is_visible_in_tree(), "the hero's button is always there")

func scene_test_craft_load_for_each_kind(t) -> void:
	Orders.new()._with_town(t, "orbit_load/", _load_kinds)

func _load_kinds(t, m, s, pad: int) -> void:
	var ls = m.space_ui.load_screen
	var row = m.hud_colony.pad_row
	var b: Dictionary = s.colony.building(pad)
	var orders := Orders.new()
	row.show_building(s, pad)
	t.check(row.flight.visible and row.load_btn.visible and row.where_btn.visible and row.launch_btn.visible, "a transport: Load, Where to, Launch")
	row.load_btn.pressed.emit()
	t.check(ls.is_open(), "Load opens the screen")
	_all_there(t, ls, true)
	ls.close()

	b.rk["k"] = Ships.Kind.PLATFORM
	row.show_building(s, pad)
	t.check(row.visible and not row.load_btn.visible and not row.where_btn.visible and not row.launch_btn.visible, "a platform has none of the three")
	t.check(row.flight_info.text == Flights.E_NO_CARGO and row.flight_why.text == Flights.E_PLATFORM, "it says why: '%s' '%s'" % [row.flight_info.text, row.flight_why.text])
	m.space_ui._flight("load", pad)
	t.check(not ls.is_open(), "nothing opens for a platform")
	t.check(m.space_ui.why_not(pad, {}, {}) == Flights.E_PLATFORM, "and it never asks for a load")

	b.rk["k"] = Ships.Kind.FIGHTER
	row.show_building(s, pad)
	t.check(row.load_btn.visible and row.where_btn.visible and row.launch_btn.visible, "a fighter has all three")
	t.check(row.flight_info.text == Flights.E_FIGHTER and row.launch_btn.disabled, "only the pilot: '%s'" % row.flight_info.text)
	t.check(m.space_ui.goal() >= 0 and row.flight_why.text == SpaceUi.NO_PILOT, "it asks for the pilot: '%s'" % row.flight_why.text)
	row.load_btn.pressed.emit()
	t.check(ls.is_open(), "Load opens for a fighter")
	_all_there(t, ls, false)
	t.check(not ls.base_line.visible and ls.crew_note.text == Flights.E_FIGHTER, "the words: '%s'" % ls.crew_note.text)
	t.check(ls.load_btn.disabled and ls.note.text == ls.NO_PILOT, "nobody picked: '%s'" % ls.note.text)
	s.colony.stock[Defs.Res.LOGS] = 10   # a pack for a base would say what is short
	ls.pack_base()                       # not even by the ways behind the hidden buttons
	t.check(not ls.short_lbl.visible, "no word on a base pack: '%s'" % ls.short_lbl.text)
	ls._crew(1)
	ls._good(Defs.Res.LOGS, 10)
	t.check(int(ls.plan.people) == 0 and ls.plan.goods.is_empty() and not ls.short_lbl.visible, "nobody else and no goods: %s" % [ls.plan])
	if ls.plan.hero:
		orders._press(t, m, "HeroGoes")
	t.check(not ls.plan.hero, "he stays")
	if not orders._press(t, m, "HeroGoes") or not orders._press(t, m, "LoadShip"):
		return
	m.uni.step()
	var ships: Array = m.uni.ships(m.me)
	t.check(ships.size() == 1 and bool(ships[0].hero) and int(ships[0].people) == 0 and ships[0].goods.is_empty() and int(ships[0].kind) == Ships.Kind.FIGHTER, "the sim took him: %s" % [ships])
	row.show_building(s, pad)
	t.check(row.flight_info.text == "On the ship: your hero." and row.flight_why.text == SpaceUi.PICK_FIRST, "now a place: '%s' '%s'" % [row.flight_info.text, row.flight_why.text])
