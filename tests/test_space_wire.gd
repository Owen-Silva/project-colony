extends RefCounted
## Lane space-wire: the Universe with a hero away. Who is where, one player list on every planet, planets made from the
## galaxy, orders from afar, shared research, and all of it in the save and the hash. The tests named after rev-1222-space
## findings 1 to 5 fail on the pieces as they were.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const OrderTable = preload("res://sim/space/order_table.gd")
const Landing = preload("res://sim/space/landing.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Det = preload("res://tests/test_lockstep_det.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Home with two players who each have a town there, and the planet to go to, open and empty. -> [universe, planet id]
static func _game(sd := 4242) -> Array:
	var u = Universe.around(Det._town(sd))
	u.home.add_player("Sam", "", 1)
	var to: int = u.target()
	u.open_body(to)
	return [u, to]

## Sam's hero goes from home to planet `to` and founds a town there (what a landing does).
static func _settle(u, to: int, pid := 1) -> void:
	var s = u.bodies[to]
	u.set_where(pid, to)                     # (first: he is online while he stands at home)
	u.home.set_present(pid, false)
	var from: Vector2i = Player.land_point(s.seed, 0, s.world.gen)
	s.set_present(pid, true)
	s._found_colony(s.players[pid], Landing.find(s.world, from.x, from.y).spot)

static func _here(u, pid: int) -> Array:
	return u.ids.filter(func(id): return u.bodies[id].player(pid) != null and u.bodies[id].players[pid].present)

static func _reload(u) -> Array:
	var r = Universe.new()
	return [SaveSystem.from_json(SaveSystem.to_json(u, 1), r), r]

# --- The tests -------------------------------------------------------------------------------------------------------

func test_spacewire_every_order_is_listed(t) -> void:
	var missing: Array = Commands.SCOPE.keys().filter(func(k): return Commands.SCOPE[k] == Commands.PLAYER and not OrderTable.TABLE.has(k))
	var extra: Array = OrderTable.TABLE.keys().filter(func(k): return Commands.SCOPE.get(k) != Commands.PLAYER)
	t.check(missing.is_empty() and extra.is_empty(), "every player command says town or hero (missing %s, not a player's %s)" % [missing, extra])
	t.check(OrderTable.of("move") == "hero" and OrderTable.of("place") == "town" and OrderTable.of("econ_award") == "town"
		and OrderTable.of("brand_new") == "", "an unknown one is refused, never guessed")
	t.check(SaveSystem.MAX_PID == Player.MAX, "the save check knows how many can play")

func test_spacewire_there_is_a_planet_to_go_to(t) -> void:
	var none := 0
	for sd in 200:
		var u = Universe.new()
		u.home.seed = 1000 + sd * 77
		none += 1 if u.target() < 0 else 0
	print("SPACEWIRE target: %d of 200 seeds have no planet to land on in the home system" % none)
	t.check(none == 0, "every home system has a planet to go to (%d of 200 have none)" % none)

func test_spacewire_without_space_nothing_is_added(t) -> void:
	var u = Universe.around(Det._town(4242))
	for i in 60:
		u.step()
	t.check(not u.has_space() and not u.to_dict().has("space") and u.home.afar.is_empty(), "home alone: no key, no list")
	t.check(Lockstep.uni_pulse(u) == Lockstep.pulse(u.home), "and the same pulse")

## Finding 4: a planet made for the game has nobody on it.
func test_spacewire_a_new_planet_is_empty_and_the_same_everywhere(t) -> void:
	var u = Universe.around(Det._town(4242))
	var to: int = u.target()
	var a = u.make_body(to)
	var was := [Sim.sun_new_worlds, Sim.weather_new_worlds, Sim.citizens_new_worlds, Sim.gen_new_worlds]
	Sim.sun_new_worlds = not was[0]
	Sim.weather_new_worlds = not was[1]
	Sim.citizens_new_worlds = not was[2]
	Sim.gen_new_worlds = 1
	var b = u.make_body(to)
	Sim.sun_new_worlds = was[0]
	Sim.weather_new_worlds = was[1]
	Sim.citizens_new_worlds = was[2]
	Sim.gen_new_worlds = was[3]
	t.check(a.state_hash() == b.state_hash(), "this machine's own switches do not reach it")
	t.check(Landing.is_away(a.world.gen) and a.seed == int(u.gal().body(to).seed) and a.sun_on == u.home.sun_on
		and a.day == u.home.day and a.day_time == u.home.day_time, "the galaxy's settings, home's day and rules")
	t.check(a.players.size() == 1 and not a.players[0].present and a.players[0].colony == null, "no hero, no town")
	t.check(a.rules_colony() == null and u.ids == [0], "and it is not in the game until it is opened")
	t.check(u.make_body(0) == null and u.make_body(999999) == null, "home and nowhere are refused")
	var c = Sim.new()
	var why := SaveSystem.from_json(SaveSystem.to_json(a, 1), c)
	t.check(why == "" and c.state_hash() == a.state_hash(), "it saves and loads with its hash (%s)" % why)

## Finding 3: every planet lists the same players under the same numbers.
func test_spacewire_one_player_list(t) -> void:
	var g := _game()
	var u = g[0]
	var s = u.bodies[g[1]]
	t.check(s.players.size() == 2 and s.players[1].name == "Sam" and _here(u, 0) == [0] and _here(u, 1) == [0], "a new planet lists both, both at home")
	u.home.add_player("Kim", "", 2)
	u.step()
	t.check(s.players.size() == 3 and s.players[2].name == "Kim" and not s.players[2].present, "a player who joins later too")
	u.enqueue_net(Commands.player_names(0, 1, "Samantha", "", 3))
	u.step()
	t.check(u.home.players[1].name == "Samantha" and s.players[1].name == "Samantha" and s.players[1].color == 3, "a new name reaches both")

## Finding 1: leaving and coming back never makes a second hero.
func test_spacewire_a_hero_is_in_one_place(t) -> void:
	var g := _game()
	var u = g[0]
	_settle(u, g[1])
	var bad := []
	for round in 3:
		u.enqueue_net(Commands.player_offline(0, 1))
		u.step()
		if _here(u, 1) != [] or u.online(1):
			bad.append("left: %s" % [_here(u, 1)])
		if round == 1:
			u = _reload(u)[1]
		u.enqueue_net(Commands.player_online(0, 1))
		u.step()
		if _here(u, 1) != [g[1]] or not u.online(1) or u.where(1) != g[1]:
			bad.append("back: %s" % [_here(u, 1)])
	t.check(bad.is_empty(), "he is on his planet and nowhere else (%s)" % [bad])
	u.bodies[g[1]].set_present(1, false)
	u.set_where(1, -7)
	u.enqueue_net(Commands.player_offline(0, 1))
	u.enqueue_net(Commands.player_online(0, 1))
	u.step()
	t.check(_here(u, 1) == [] and u.online(1) and u.where(1) == -7, "aboard a ship he stands on no planet")

## Finding 2: a town takes its owner's orders wherever his hero is; his hero's own orders need him there.
func test_spacewire_orders_from_afar(t) -> void:
	var g := _game()
	var u = g[0]
	_settle(u, g[1])
	var auto := func(on: bool, who: int) -> Dictionary:
		var c := Commands.auto_assign(0, on)
		c["by"] = who
		return c
	var c1 = u.home.players[1].colony
	var was: bool = c1.auto_assign
	u.enqueue_net(auto.call(not was, 1))
	u.step()
	t.check(c1.auto_assign == not was, "his home town does what he says from the other planet")
	var mv := Commands.move(0, 1, 0)
	mv["by"] = 1
	u.enqueue_net(mv)
	u.step()
	t.check(u.home.players[1].hero.move_dx == 0, "his hero is not there to walk")
	t.check(u.can_order(1, 0, "place") == "" and u.can_order(1, 0, "move") != "" and u.can_order(1, g[1], "move") == ""
		and u.can_order(0, g[1], "place") != "" and u.can_order(1, 0, "brand_new") != "", "can_order says the same")
	u.enqueue_net(Commands.player_offline(0, 1))
	u.step()
	u.enqueue_net(auto.call(was, 1))
	u.step()
	t.check(c1.auto_assign == not was, "an offline player gives no orders")

func test_spacewire_research_is_shared(t) -> void:
	var g := _game()
	var u = g[0]
	_settle(u, g[1])
	u.step()
	var h = u.home.players[1].colony.tech
	var a = u.bodies[g[1]].players[1].colony.tech
	var new := [h.NODES[-1].id, h.NODES[-2].id]
	for k in new:
		h.done.erase(k)
		a.done.erase(k)
	u.step()
	t.check(not h.done.has(new[0]) and not a.done.has(new[1]), "nobody knows the two yet")
	h.unlock(new[0])
	a.unlock(new[1])
	u.step()
	t.check(new.all(func(k): return h.done.has(k) and a.done.has(k)), "what one town learns the other knows (%s)" % [new])

## Finding 5: who is where and the ships are in the save and in the hash every machine compares.
func test_spacewire_saved_and_hashed(t) -> void:
	var g := _game()
	var u = g[0]
	_settle(u, g[1])
	u.fleet.add(1, 0, 0, u.tick)
	for i in 30:
		u.step()
	var r := _reload(u)
	t.check(r[0] == "" and r[1].canonical() == u.canonical() and r[1].where(1) == g[1] and r[1].fleet.rows.size() == 1, "it loads (%s)" % r[0])
	var r2 := _reload(r[1])
	for i in 120:
		r[1].step()
		r2[1].step()
	t.check(r[1].ids.all(func(id): return r[1].bodies[id].state_hash() == r2[1].bodies[id].state_hash()), "and plays on alike")
	var n: int = u.ids.reduce(func(k, id): return k + Lockstep.slice_count(u.bodies[id]), 0)
	t.check(Lockstep.uni_pick(u, n) == "w:space" and Lockstep.uni_pick(u, n + 1) == "w:clock", "one more part in the turn check")
	var before := Lockstep.uni_hash(u, "w:space")
	var pulse := Lockstep.uni_pulse(u)
	u.set_where(1, 0)
	t.check(Lockstep.uni_hash(u, "w:space") != before and Lockstep.uni_pulse(u) != pulse, "a hero in another place shows in both")
	var bad := []
	for sp in [{"away": 3}, {"away": [[1, 2]]}, {"away": [[9, 2, 1]]}, {"fleet": []}, {"fleet": {"rows": [{"id": 1}]}}]:
		var d: Dictionary = JSON.parse_string(SaveSystem.to_json(u, 1))
		d.sim.space.merge(sp, true)
		if SaveSystem.from_json(JSON.stringify(d, "", true, true), Universe.new()) == "":
			bad.append(sp)
	t.check(bad.is_empty(), "a broken list is refused, not loaded (%s)" % [bad])
