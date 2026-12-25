extends RefCounted
## Lane space-join-7: the rules of v0.3.4 were written for one world. With a town on two planets each one asks its own
## ground, its own town and its own clock, and the player is in the game as long as he is online, wherever his hero is.
## Red one by one: tools/qa/cloud_planets_red.sh.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Colony = preload("res://sim/colony.gd")
const Universe = preload("res://sim/space/universe.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Rest = preload("res://sim/space/rest.gd")
const ShutIn = preload("res://sim/shut_in.gd")
const MeView = preload("res://game/me_view.gd")
const Ambient = preload("res://game/art/ambient.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const CW = preload("res://tests/test_coal_way.gd")
const SD = preload("res://tests/test_stone_dry.gd")
const WO = preload("res://tests/test_way_out.gd")
const CI = preload("res://tests/test_closed_in.gd")
const CO = preload("res://tests/test_closed_off.gd")
const Small9 = preload("res://tests/test_small9.gd")
const LF = preload("res://tests/test_light_first.gd")
const Town = preload("res://tests/test_space_orders_ui.gd")
const R := Defs.Res
const DAY := Defs.DAY_TICKS

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Two towns of player 0 as one game: `a` at home, `b` on the first planet, his hero there. [universe, planet]
static func _join(a, b) -> Array:
	for k in a.colony.tech.done:                # (they share what they know: neither learns anything on the first tick)
		b.colony.tech.done[k] = true
	for k in b.colony.tech.done:
		a.colony.tech.done[k] = true
	var u = Universe.around(a)
	var to: int = u.target()
	u.add_body(to, b)
	u.join_in(to)
	Manifest._lift_hero(a, a.players[0])
	u.set_where(0, to)
	u._sync_afar()
	return [u, to]

static func _quiet(s) -> void:
	s.events.clear()                            # lines for the screen: not in a save
	s.event_to.clear()

static func _offline(u) -> void:
	F._do(u, Commands.player_offline(0, 0), -1)

static func _online(u) -> void:
	F._do(u, Commands.player_online(0, 0), -1)

## True ages in ticks, also while the town rests ("born" is ahead then): id -> ticks.
static func _ages(s) -> Dictionary:
	var c = s.players[0].colony
	var out := {}
	for a in c.agents:
		out[int(a.id)] = int(s.tick) + int(c.families.rest_left) - int(a.born)
	return out

## Everybody is as old as `was` says, or up to a minute older; at least one of them is there. (A town that rests takes back
## a whole second each second, also of the one it began to rest in: up to 29 ticks less.)
static func _same_age(was: Dictionary, now: Dictionary) -> bool:
	var n := 0
	for id in was:
		if now.has(id):
			n += 1
			if int(now[id]) <= int(was[id]) - 30 or int(now[id]) > int(was[id]) + 60:
				return false
	return n > 0

## He goes offline and the grace is over: the towns on every awake planet rest.
static func _gone(t, u) -> void:
	_offline(u)
	for id in u.ids:
		var s = u.bodies[id]
		s.relations.past_grace(0, s.tick)
	for id in u.awake_rows:
		u.awake_rows[id].stay = u.tick + 100    # somebody just used it: it does not fall asleep in between
	Z._steps(u, 40)
	for id in u.ids:
		var s = u.bodies[id]
		t.check(s.away(0) and int(s.players[0].colony.families.rest_left) > DAY / 2, "setup: the town on %s rests: away %s, %d ticks left of the day" % [
			u.body_name(id), s.away(0), int(s.players[0].colony.families.rest_left)])

static func _awake_and_right(t, u, id: int, was: Dictionary, what: String) -> void:
	var s = u.bodies[id]
	var f = s.players[0].colony.families
	var now := _ages(s)
	t.check(int(f.rest_left) == 0 and _same_age(was, now), "%s: %d ticks still taken in advance, ages %s, before %s" % [what, int(f.rest_left), now, was])

# --- Ways worked out ahead (way-cheap), and what the panels say of rock and coal (way-words) ----------------------------

## Home looks for coal farther out while the planet looks for rock: each planet has its own work ahead, at most one piece
## in a tick, the game is the same without it, and each town is told of its own land.
func test_planets_ways_ahead_and_words(t) -> void:
	var w := CW._town(t, 500)
	CW._show(w.s, w.c.OUT_R)
	w.s.tick = (w.s.tick / DAY + 1) * DAY - 1
	var b = SD._dry_town(t, 0).s
	SD._far(t, b, true)
	var g := _join(w.s, b)
	var u = g[0]
	var to: int = g[1]
	var u2 = F._copy(u)
	var alone := {}                             # the same towns, each in a world of its own
	for id in [0, to]:
		_quiet(u.bodies[id])
		_quiet(u2.bodies[id])
		alone[id] = WO._loaded(u.bodies[id])
		alone[id].afar = u.bodies[id].afar.duplicate()
	t.check(F._hash(u) == F._hash(u2), "setup: the copy is the same game")
	var n := 0
	var most := {0: 0, to: 0}
	while n < 9000:
		var p0 := {}
		for id in [0, to]:
			u2.bodies[id].world.way_ahead = null
			var wa = u.bodies[id].world.way_ahead
			p0[id] = wa.pieces if wa != null else 0
			alone[id].step()
		u.step()
		u2.step()
		n += 1
		var same := n % 50 != 0 or F._hash(u) == F._hash(u2)
		for id in [0, to]:
			var s = u.bodies[id]
			same = same and s.events == u2.bodies[id].events
			if s.world.way_ahead != null:
				most[id] = maxi(most[id], s.world.way_ahead.pieces - p0[id])
		if not same:
			t.check(false, "another game after %d ticks: %s, without it %s" % [n, [u.home.events, b.events], [u2.home.events, u2.bodies[to].events]])
			return
		if n >= 370 and not _coal_looks(u.home) and not _rock_looks(b):
			break
	t.check(n < 9000, "both looks ended: %d ticks" % n)
	t.check(F._hash(u) == F._hash(u2), "the same hash at the end")
	for id in [0, to]:
		var s = u.bodies[id]
		var name: String = u.body_name(id)
		if s.world.way_ahead == null:
			t.check(false, name + ": nothing was worked out ahead")
			continue
		var st: PackedInt64Array = s.world.way_ahead.stats
		print("planets ways %s: ticks=%d known=%d ended_when_asked=%d not_known=%d begun=%d most=%d" % [name, n, st[0], st[1], st[2], st[3], most[id]])
		t.check(st[0] > 0 and st[1] == 0 and st[2] == 0, "%s: every way was worked out before it was asked: %s" % [name, st])
		t.check(most[id] == 1, "%s: %d pieces in one tick" % [name, most[id]])
		var c = s.colony
		var d = alone[id].colony
		t.check(str(c.ways) == str(d.ways) and str(c.rock) == str(d.rock), "%s: found what it finds alone: %s %s, alone %s %s" % [name, c.ways, c.rock, d.ways, d.rock])
		t.check(c.rock_way() == d.rock_way() and c.way_out(R.COAL) == d.way_out(R.COAL), "%s: '%s' '%s', alone '%s' '%s'" % [
			name, c.rock_way(), c.way_out(R.COAL), d.rock_way(), d.way_out(R.COAL)])
	t.check(int(CW._note(u.home.colony).get("out", -1)) == 1, "home knows a place with coal: %s" % [u.home.colony.ways])
	t.check(int(b.colony.rock.get("out", -1)) == 1, "the planet knows a place with rock: %s" % [b.colony.rock])
	t.check(u.home.colony.rock_way() != b.colony.rock_way(), "the two towns say different things: '%s'" % b.colony.rock_way())

static func _coal_looks(s) -> bool:
	return s.colony.ways.values().any(func(w): return w.has("look"))

static func _rock_looks(s) -> bool:
	return not s.colony.rock.has("out") or s.colony.rock.has("look")

# --- He can't build while he swims (small-9): there, not at the town he left ------------------------------------------

## A tile some way off the town's crate where the game lets player 0 put a house (that he swims is not asked here).
static func _site(s) -> Vector2i:
	var c = s.players[0].colony
	var why := {}
	for off: Vector2i in c._rings(24):
		if maxi(absi(off.x), absi(off.y)) < 7:  # (houses all round the crate would shut it in)
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		var e: String = s.placement_error_for("house", p.x, p.y, 0)
		if e == "":
			return p
		why[e] = int(why.get(e, 0)) + 1
	print("planets site: no place for a house, hero at %s, crate at %s: %s" % [s.hero_tile(), c.home, why])
	return Vector2i(-1, -1)

## Orders a house on planet id (at p, or where there is room): was it placed? What was said is in the planet's events.
static func _build(u, id: int, p := Vector2i(-1, -1)) -> bool:
	var s = u.bodies[id]
	if p.x < 0:
		p = _site(s)
	var n: int = s.colony.buildings.size()
	_quiet(s)
	F._do(u, Commands.place(0, "house", p.x, p.y), 0, id)
	return s.colony.buildings.size() > n

func test_planets_swimming(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var there = u.bodies[to]
	Small9._swim(u.home, false)
	Small9._swim(there, false)
	t.check(_site(u.home).x >= 0 and _site(there).x >= 0, "setup: room for a house in both towns: %s %s" % [_site(u.home), _site(there)])
	t.check(_build(u, 0) and _build(u, to), "setup: on dry land both towns take the order: %s %s" % [u.home.events, there.events])
	Small9._swim(u.home, true)                  # where he once stood at home is water now
	t.check(u.home.hero_swimming(), "setup: the tile he left is water")
	t.check(MeView.swim_why(u.home, 0) == "", "his hero is on the planet: home's outline is not red: '%s'" % MeView.swim_why(u.home, 0))
	t.check(_build(u, 0), "and home takes the order: %s" % [u.home.events])
	t.check(MeView.swim_why(there, 0) == "" and _build(u, to), "he stands on dry land there: %s" % [there.events])
	var at := _site(there)
	Small9._swim(there, true)
	t.check(MeView.swim_why(there, 0) == Small9.SWIM, "he swims there: the outline is red there: '%s'" % MeView.swim_why(there, 0))
	t.check(not _build(u, to, at) and there.events.has(Small9.SWIM), "and the order is refused with the same words: %s" % [there.events])
	t.check(_build(u, 0), "home still takes orders: %s" % [u.home.events])
	Small9._swim(there, false)
	F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	F._do(u, Commands.space_launch(0, -1, 0), 0, to)
	u._sync_afar()
	Small9._swim(there, true)
	t.check(u.where(0) < 0, "setup: he is aboard: %d" % u.where(0))
	for id in [0, to]:
		t.check(MeView.swim_why(u.bodies[id], 0) == "" and _build(u, id), "aboard a ship he swims nowhere, %s: '%s' %s" % [
			u.body_name(id), MeView.swim_why(u.bodies[id], 0), u.bodies[id].events])
	F._arrive(u, 1)
	t.check(u.where(0) == 0, "setup: he is home again")
	at = _site(u.home)
	t.check(at.x >= 0, "setup: room for one more at home")
	Small9._swim(u.home, true)
	t.check(MeView.swim_why(u.home, 0) == Small9.SWIM and not _build(u, 0, at) and u.home.events.has(Small9.SWIM), "home again: he swims here: %s" % [u.home.events])

# --- Light before the reserve (power-coal): each planet's station, coal and people are its own ------------------------

## What a town holds and who works where: [goods, public goods, buildings, people].
static func _books(s) -> String:
	var c = s.players[0].colony
	return str([Array(c.stock), Array(c.cit.pub), c.buildings.map(func(b): return [int(b.id), int(b.workers), int(b.get("fuel", 0)), Array(b.inp), int(b.get("pw", 0))]),
		c.agents.map(func(a): return [int(a.id), int(a.b), int(a.x), int(a.y)])])

static func _at(c, id: int) -> int:
	return c.agents.filter(func(a): return int(a.b) == id).size()

## The same town twice, the same ids and the same tick. The planet's company shop has a worker and no power, home's shop
## is empty: the planet's grid needs its coal station, home's does not, and in both the kiln waits for the coal.
func test_planets_light_first(t) -> void:
	var h := LF._makers(t)
	var p := LF._makers(t)
	h[0].set_workers(int(h[2].id), 0)
	var g := _join(WO._loaded(h[3]), p[3])
	var u = g[0]
	var there = u.bodies[g[1]]
	var gen: Dictionary = p[1]
	var id := int(gen.id)
	var need := int(p[5])
	t.check(id == int(h[1].id) and int(u.home.tick) == int(there.tick), "setup: station %d and %d, tick %d and %d" % [id, int(h[1].id), int(u.home.tick), int(there.tick)])
	for i in 2:                                 # home asks first, as in a step; then once more, from what is known this tick
		var a: int = u.home.colony.cit_host.avail_for(u.home.colony.building(id), R.COAL)
		var b: int = there.colony.cit_host.avail_for(gen, R.COAL)
		t.check(a <= 0, "asked %d: home's station leaves the coal for the kiln: %d" % [i + 1, a])
		t.check(b == need, "asked %d: the planet's may burn it: %d of %d" % [i + 1, b, need])
	_quiet(u.home)
	var alone = WO._loaded(u.home)              # home in a world of its own
	alone.afar = u.home.afar.duplicate()
	t.check(_books(alone) == _books(u.home), "setup: the copy is the same town")
	var most := 0
	var n := 0
	while n < 3000 and int(p[2].get("pw", 0)) <= 0:
		u.step()
		alone.step()
		n += 1
		most = maxi(most, _at(there.colony, id))
		if n % 50 == 0 and _books(alone) != _books(u.home):
			t.check(false, "home is another town than alone after %d ticks" % n)
			return
	var coal: int = there.colony.stock[R.COAL]
	print("planets light: %d ticks, coal %d of %d, fuel %d, at the station %d" % [n, coal, need, int(gen.get("fuel", 0)), most])
	t.check(int(p[2].get("pw", 0)) > 0, "the planet's shop has power after %d ticks" % n)
	t.check(coal < need and most == 1, "from its own coal and by one of its own people: %d of %d left, %d there" % [coal, need, most])
	t.check(_books(alone) == _books(u.home), "home is the same as alone after %d ticks" % n)

# --- People walled in, and buildings nobody can get into (closed-in, closed-off) --------------------------------------

## A field town on the planet, a town with a bed of grass at home: [universe, planet, CI, tile on the planet, tile at home].
static func _two_fields() -> Array:
	var ci = CI.new()
	var f: Array = ci._field()
	var h = CO._sim()
	var q: Vector2i = CO._bed(h)
	var g := _join(h, f[0])
	return [g[0], g[1], ci, f[2], q]

func test_planets_shut_in_people_walk_out(t) -> void:
	var g := _two_fields()
	var u = g[0]
	var ci = g[2]
	var rows := []                              # [colony, person]
	for i in 4:
		var c = u.bodies[g[1]].colony if i < 3 else u.home.colony
		var q: Vector2i = g[3] + Vector2i(6 * i, 0) if i < 3 else g[4]
		CI._poles(c, q, CI.N4.slice(0, 3), 3)
		var a = ci._stand(c, q, i % 3)
		CI._poles(c, q, CI.N4.slice(3), 1)
		t.check(a != null and CI._closed(c, a), "setup: person %d is shut in" % i)
		rows.append([c, a])
	var least := 1
	var out := {}
	for n in CI.HOUR * 3:
		u.step()
		for id in u.ids:
			least = mini(least, int(u.bodies[id].colony._out_left))
		for i in rows.size():
			if not out.has(i) and rows[i][1].path.is_empty() and CI._home_way(rows[i][0], rows[i][1]):
				out[i] = n + 1
		if out.size() == rows.size():
			break
	print("planets shut in: out after %s ticks" % [out])
	t.check(out.size() == rows.size(), "three on the planet and one at home walk out: %s" % [out])
	t.check(least == 0, "one look per town and tick: %d" % least)

func test_planets_shut_in_buildings_say_so(t) -> void:
	var g := _two_fields()
	var u = g[0]
	var there = u.bodies[g[1]]
	var q: Vector2i = CO._bed(there)
	there.colony._reach_memo.clear()
	var rows := [[u.home, CO._put(t, u.home.colony, "woodcutter", g[4])], [there, CO._put(t, there.colony, "woodcutter", q)]]
	var gaps: Array = rows.map(func(r): return CO._one_gap(t, r[0].colony, r[1]))
	var lines := func() -> Array: return rows.map(func(r): return ColonyHud.alert_line(r[0], r[1]))
	t.check(lines.call().count(CO.LINE) == 0, "one side open on both: %s" % [lines.call()])
	for i in [1, 0]:                            # the planet's is closed first, then home's
		var s = rows[i][0]
		var pole := CO._put(t, s.colony, "power_pole", gaps[i])
		Z._steps(u, 65)
		var got: Array = lines.call()
		t.check(got[i] == CO.LINE and got[1 - i] != CO.LINE, "%s is closed, only its card says so: %s" % [u.body_name(0 if i == 0 else g[1]), got])
		t.check(ShutIn.shut_in(s.colony, rows[i][1]) and not ShutIn.shut_in(rows[1 - i][0].colony, rows[1 - i][1]), "and only it is shut in")
		s.colony._remove_building(pole)
		Z._steps(u, 65)
		t.check(lines.call().count(CO.LINE) == 0, "open again: %s" % [lines.call()])

# --- The weather that is drawn (small-10) -------------------------------------------------------------------------------

func scene_test_planets_weather_of_the_world_i_see(t) -> void:
	Town.new()._with_town(t, "planets_weather/", _weather)
	Ambient.view_biome = 0

func _weather(t, m, s, pad: int) -> void:
	var u = m.uni
	var to: int = u.target()
	F._do(u, Commands.space_load(0, pad, {"hero": true, "people": F._people(u, 2)}))
	var id: int = u.fleet.next_id - 1
	var spot: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_launch(0, pad, to, spot.x, spot.y))
	F._arrive(u, id)
	var there = u.bodies[to]
	for on: bool in [true, false]:              # home's days have weather, the planet's have none, and the other way round
		s.weather_on = on
		there.weather_on = not on
		for body: int in [to, 0]:
			Ambient.view_biome = 99
			m.show_body(body)
			m._process(0.016)
			var a = m.colony_view.ambient
			t.check(m.sim == u.bodies[body] and a.live_weather == m.sim.weather_on, "%s, one frame on: real weather %s, drawn as %s" % [
				u.body_name(body), m.sim.weather_on, a.live_weather])
			t.check(m.chunks.world == m.sim.world and (Ambient.view_biome == 0 if body == 0 else Ambient.view_biome != 99),
				"%s: the biome under the camera, %d, is this planet's" % [u.body_name(body), Ambient.view_biome])

# --- Nobody grows older while the player is away (small-7), on every planet ------------------------------------------

func test_planets_rest_only_when_he_is_offline(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	Z._steps(u, 65)
	for id in u.ids:
		t.check(not u.bodies[id].away(0) and int(u.bodies[id].players[0].colony.families.rest_left) == 0, "he is online on the planet: nobody rests on %s" % u.body_name(id))
	for aboard: bool in [false, true]:
		if aboard:
			F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, g[1])
			F._do(u, Commands.space_launch(0, -1, 0), 0, g[1])
			u._sync_afar()
			t.check(u.where(0) < 0, "setup: he is aboard")
		var was := {}
		for id in u.ids:
			was[id] = _ages(u.bodies[id])
		_gone(t, u)
		t.check(u.ids.size() == 2, "setup: the planet is awake")
		_online(u)
		for id in u.ids:
			_awake_and_right(t, u, id, was[id], "back, his hero %s, %s" % ["aboard" if aboard else "on the planet", u.body_name(id)])

## His town fell asleep while it rested; he came back and nobody told it.
func test_planets_rest_ends_for_a_planet_that_slept(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	var was := _ages(u.bodies[to])
	_gone(t, u)
	Rest.put_to_sleep(u, to)
	Z._steps(u, 5)
	_online(u)
	Z._steps(u, 5)
	t.check(not u.bodies.has(to), "setup: it slept through his return")
	t.check(Rest.wake(u, to) == "", "it wakes")
	_awake_and_right(t, u, to, was, "awake again")
	t.check(not u.bodies[to].away(0), "and nobody rests there any more")

## A child that is born, somebody who leaves and somebody who lands in a town that rests: their age is their own.
func test_planets_ages_in_a_town_that_rests(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var there = u.bodies[to]
	var one: int = int(there.colony.agents[0].id)
	var age: int = _ages(there)[one]
	F._do(u, Commands.space_load(0, -1, {"people": [one]}), 0, to)
	F._do(u, Commands.space_launch(0, -1, 0), 0, to)
	var old: Array = u.home.players[0].colony.agents.map(func(a): return int(a.id))
	t.check(there.colony.agents.size() == 1, "setup: one of the two is aboard")
	_gone(t, u)
	F._arrive(u, 1)
	var home = u.home.players[0].colony
	var came: Array = home.agents.filter(func(a): return not old.has(int(a.id)))
	t.check(came.size() == 1, "setup: he landed at home, which rests: %d" % came.size())
	if came.size() == 1:
		var now: int = _ages(u.home)[int(came[0].id)]
		t.check(now >= age and now <= age + 120, "he is as old as he was: %d ticks, before %d" % [now, age])
	var a: Dictionary = home.agents[0]
	var row: Dictionary = Manifest._person(u.home, home, a)
	t.check(int(row.age) == int(_ages(u.home)[int(a.id)]), "and who leaves takes his own age along: %d of %d" % [int(row.age), int(_ages(u.home)[int(a.id)])])
	var n: int = home.agents.size()
	home.families._birth(home, [int(home.tick), int(a.home) if int(a.get("home", 0)) > 0 else int(home.buildings[0].id), int(a.id)])
	t.check(home.agents.size() == n + 1, "setup: a child is born")
	var kid := int(home.agents[-1].id)
	t.check(int(_ages(u.home)[kid]) in [0, 1], "it is new: %d ticks old" % int(_ages(u.home)[kid]))
	_online(u)
	t.check(absi(int(_ages(u.home)[kid])) < 30 and int(home.families.rest_left) == 0, "also when he is back: %d ticks old" % int(_ages(u.home)[kid]))
