extends RefCounted
## Lane space-wire, review of 12-23 (space2r): a hero, a town and its shelter stay right when their player is somewhere
## else: on another planet, aboard, asleep or out of the game. One test per finding.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Universe = preload("res://sim/space/universe.gd")
const Flights = preload("res://sim/space/flights.gd")
const Rest = preload("res://sim/space/rest.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Raids = preload("res://sim/army/raids.gd")
const Pad = preload("res://sim/space/pad.gd")
const PadTest = preload("res://tests/test_space_pad.gd")
const F = preload("res://tests/test_space_flights.gd")
const T = preload("res://tests/test_space_town.gd")
const Z = preload("res://tests/test_space_rest.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## One player without a name (a game that was never shared) with a full rocket. -> [universe, pad id, planet]
static func _solo() -> Array:
	var u = Universe.around(PadTest._town(0))
	return [u, F._rocket(u), u.target()]

## Saved and loaded: the same game, or a FAIL. -> the loaded one
static func _again(t, u, what: String):
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "%s: the same after a load (%s)" % [what, two[0]])
	return two[1]

## `n` of this player's people at home who may leave.
static func _crew(u, pid: int, n: int) -> Array:
	var c = u.home.player(pid).colony
	var out: Array = []
	for a in c.agents:
		if out.size() < n and Manifest._people_error(c, [int(a.id)], {}) == "" and Manifest.Families.can_work(a):
			out.append(int(a.id))
	return out

## A ship of Sam's with two people comes down on planet `to` and founds his town there. `on_way` = what happens while it
## flies. -> its id
static func _sam_lands(t, u, to: int, on_way := Callable()) -> int:
	var id: int = u.fleet.add(1, 0, 0, u.tick)
	var why := Manifest.lift(u.home, 1, {"people": _crew(u, 1, 2)}, u.fleet.ship(id).load)
	u.fleet.launch(id, to, u.tick, 7200)
	if on_way.is_valid():
		on_way.call()
	var spots: Array = u.good_spots(to, 1)
	if spots.is_empty():
		t.check(false, "setup: no place on planet %d for Sam" % to)
		return id
	var at: Vector2i = spots[0]
	var no: String = u.landing(to, at.x, at.y, id)
	u.fleet.ship(id).at = [at.x, at.y]
	F._arrive(u, id)
	t.check(why == "" and no == "" and u.population(1, to) == 2, "setup: Sam's two have a town there (%s, %s, %d)" % [why, no, u.population(1, to)])
	return id

## The test world is Peaceful: from now on towns may fight, without the day of notice.
static func _fights(u) -> void:
	for id in u.ids:
		u.bodies[id].difficulty = Defs.Difficulty.CHILL
		u.bodies[id]._set_difficulty(Defs.Difficulty.CHILL)
		u.bodies[id].relations.armed_at = 0

## What the raids know of every town, but for its wealth and defence: those are read anew at each of their events.
static func _raid_rows(s) -> Array:
	var out: Array = Array(s.raids.cols)
	for i in out.size():
		if [Raids.K_WEALTH, Raids.K_DEF, Raids.K_WALLS].has(i % Raids.K_N):
			out[i] = 0
	return out

# --- The tests -------------------------------------------------------------------------------------------------------

func test_apart_a_solo_hero_is_in_one_place(t) -> void:
	var g := _solo()
	var u = g[0]
	var to: int = g[2]
	t.check(not u.home.mp_world() and not u.home.to_dict().has("absent"), "setup: nobody has a name, the save says nothing new")
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	var v = _again(t, u, "aboard")
	t.check(F._here(v, 0) == [] and v.where(0) == -1 and v.online(0), "still aboard: he stands on %s" % [F._here(v, 0)])
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	F._arrive(u, 1)
	v = _again(t, u, "on the other planet")
	t.check(F._here(v, 0) == [to] and F._here(u, 0) == [to], "he stands there only: %s" % [F._here(v, 0)])
	F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	F._do(u, Commands.space_launch(0, -1, 0), 0, to)
	F._arrive(u, 1)
	Z._steps(u, Rest.LOOK)
	t.check(u.asleep(to) and F._here(u, 0) == [0], "home again, the other planet sleeps")
	F._do(u, Z._order(to, true), 0, to)
	Z._steps(u, Rest.CALL + 2)
	t.check(u.awake(to) and F._here(u, 0) == [0], "it wakes without a second hero: %s" % [F._here(u, 0)])

func test_apart_the_places_shown_are_free(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var home: Vector2i = s.player(0).colony.home
	t.check(u.landing(to, home.x, home.y) != "", "setup: the first town's land is taken")
	var spots: Array = u.good_spots(to, 1)
	t.check(not spots.is_empty(), "a second player is shown places to land")
	for at: Vector2i in spots:
		t.check(u.landing(to, at.x, at.y) == "", "%s is free: '%s'" % [at, u.landing(to, at.x, at.y)])

func test_apart_a_late_town_keeps_its_protection(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	Z._steps(u, 50)
	_sam_lands(t, u, to)
	t.check(s.players[1].joined < s.tick, "setup: he was listed there before he had a town")
	Z._steps(u, 5)
	var left: int = s.relations.protected_left(1, s.tick)
	var v = _again(t, u, "a late town")
	var w = v.bodies[to]
	t.check(left > 0 and w.relations.protected_left(1, w.tick) == left, "protected for %d more ticks, after a load %d" % [left, w.relations.protected_left(1, w.tick)])
	t.check(_raid_rows(w) == _raid_rows(s), "raids count from the same tick: %s, %s" % [_raid_rows(s), _raid_rows(w)])
	var d: Dictionary = u.home.to_dict()
	t.check(not d.has("founded") and not d.players.any(func(e): return e.has("founded")), "a town that never came by ship saves nothing new")

func test_apart_a_town_founded_for_a_player_who_left(t) -> void:
	for on in [false, true]:
		var g := Z._away(true)
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		_fights(u)
		Z._steps(u, 5)
		if not on:
			T._says(u, false, 1)
		_sam_lands(t, u, to)
		var r = s.relations
		t.check(r.war(s.tick), "setup: towns fight on this planet")
		t.check(u.online(1) == on and r.shielded(1, s.tick) != on, "online %s: sheltered %s" % [on, r.shielded(1, s.tick)])
		t.check(r.pair_war(0, 1, s.tick) == on and r.pair_war(1, 0, s.tick) == on, "online %s: an attack goes through only then, both ways" % on)
		t.check(s.raids.colony_offline_reduced(1, s.tick) != on, "online %s: raids know it too" % on)
		var v = _again(t, u, "a town of a player who is online %s" % on)
		t.check(_raid_rows(v.bodies[to]) == _raid_rows(s) and v.bodies[to].relations.shielded(1, s.tick) != on, "the shelter is in the save")
		if not on:
			T._says(u, true, 1)
			var back: int = s.relations.RETURN_WINDOW_TICKS
			t.check(r.shield_state(1, s.tick) == 3 and not r.shielded(1, s.tick + back), "back in the game: %d ticks to get ready, then it is over" % back)

func test_apart_a_pad_keeps_the_way_home(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var at := PadTest._spot(s, 9, 9)
	var pad := int(PadTest._add(s, "launch_pad", at.x, at.y).id)
	for i in 2:
		F._do(u, Commands.space_load(0, F._rocket(u), {"hero": true}))
		F._do(u, Commands.space_launch(0, int(PadTest._pad(u.home).id), to))
		F._arrive(u, int(u.fleet.next_id) - 1)
		var b: Dictionary = s.player(0).colony.building(pad)
		t.check(F._here(u, 0) == [to] and b.has("rk") and Pad.ready(s, b) != "", "he landed on his pad there, its rocket is empty")
		if i == 1:                               # the second time the rocket is taken apart: no free way home is left
			b.erase("rk")
			Flights.fly(u)
			t.check(u.fleet.rows.is_empty() and F._here(u, 0) == [to], "no rocket, no fuel")
			break
		_again(t, u, "on the pad")
		F._do(u, Commands.space_load(0, pad, {"hero": true}), 0, to)
		t.check(F._here(u, 0) == [] and Flights.launch_error(u, 0, to, pad, 0) == "", "aboard, and it can fly home: '%s'" % Flights.launch_error(u, 0, to, pad, 0))
		F._do(u, Commands.space_launch(0, pad, 0), 0, to)
		F._arrive(u, int(u.fleet.next_id) - 1)
		t.check(F._here(u, 0) == [0] and u.fleet.rows.is_empty() and not s.player(0).colony.building(pad).has("rk"),
			"home on that fuel once: here %s, ships %d" % [F._here(u, 0), u.fleet.rows.size()])

func test_apart_a_war_is_not_lost_in_sleep(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	_fights(u)
	_sam_lands(t, u, to)
	var s = u.bodies[to]
	if u.population(1, to) < 1:
		return
	T._says(u, false, 1)
	s.relations.shelter(1, s.tick)
	T._says(u, false, 0)
	Rest._row(u, to).stay = 0
	for r in u.fleet.rows:                       # (Sam's ship landed a while ago)
		r.t0 = u.tick - Rest.SOON
	t.check(s.relations.war(s.tick) and s.relations.shielded(1, s.tick), "setup: a war, and Sam is sheltered for now")
	for i in 10:
		if not u.asleep(to):
			Z._steps(u, Rest.LOOK)
	t.check(u.asleep(to), "setup: nobody is in the game, it sleeps ('%s')" % (Rest.why_awake(u, to) if u.bodies.has(to) else ""))
	if not u.asleep(to):
		return
	t.check(u.naps[to].war == [0, 1], "the war is written down: %s" % [u.naps[to].war])
	T._says(u, true, 1)
	Z._steps(u, Rest.LOOK + Rest.CALL + 2)
	t.check(u.awake(to), "Sam is back: the planet wakes for the war")
	if u.awake(to):
		Rest._row(u, to).stay = 0
		Z._steps(u, 3 * Rest.LOOK)
		t.check(u.awake(to) and Rest.why_awake(u, to) == "a war", "and stays awake")

static func _hard(u) -> void:
	for id in u.ids:
		u.bodies[id].difficulty = Defs.Difficulty.HARD
		u.bodies[id]._set_difficulty(Defs.Difficulty.HARD)

static func _all_dead(s) -> void:
	for a in s.players[0].colony.agents.duplicate():
		s.players[0].colony._kill(a, "a test")

static func _knock_out(s) -> void:
	s.hero_guard = 0
	s.hurt_hero(1000, "a test", 0)

func test_apart_hard_a_dead_town_is_not_the_end(t) -> void:
	var bread: String = Defs.RES_IDS[Defs.Res.BREAD]
	for back in [false, true]:               # his town over there is dead and home lives, then the other way round
		var g := Z._away(not back)
		var u = g[0]
		var from: int = 0 if back else int(g[1])
		var to: int = int(g[1]) if back else 0
		_hard(u)
		if back:
			Z._steps(u, Rest.LOOK)
			t.check(u.asleep(to), "setup: the living town sleeps")
		var s = u.bodies[from]
		_all_dead(s)
		s.pack = {bread: 3}
		_knock_out(s)
		t.check(u.population(0, from) == 0 and u.population(0, to) > 0 and s.hero_down > 0 and F._here(u, 0) == [from], "setup: town %d is dead and he is down" % from)
		Z._steps(u, 20)
		t.check(not s.players[0].defeated and s.hero_down > 0, "from %d: down, not defeated" % from)
		var v = _again(t, u, "while he is down")
		for w in [u, v]:
			Z._steps(w, Defs.HERO_RESPAWN_TICKS + 2)
			t.check(F._here(w, 0) == [to] and w.where(0) == to and not w.bodies[from].players[0].defeated and w.awake(to),
				"he got up on %d: here %s, where %d" % [to, F._here(w, 0), w.where(0)])
			var h = w.bodies[to]
			if w.awake(to):
				t.check(h.hero_down == 0 and h.hero_hp == Defs.HERO_HP and int(h.pack.get(bread, 0)) == 3 and w.bodies[from].pack.is_empty(),
					"healthy, with his bag: %d, %s" % [h.hero_hp, h.pack])
		t.check(F._hash(v) == F._hash(u), "the same game after the load")

## Alone: the hero is down and no town of his lives anywhere.
func test_apart_hard_the_last_town_is_the_end(t) -> void:
	var g := _solo()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	F._do(u, Commands.space_launch(0, g[1], g[2], at.x, at.y))
	F._arrive(u, 1)
	var s = u.bodies[g[2]]
	t.check(u.home.players.size() == 1 and u.population(0, g[2]) == 2 and F._here(u, 0) == [g[2]], "setup: alone, with a town of two there")
	_hard(u)
	_all_dead(s)
	_knock_out(s)
	Z._steps(u, 20)
	t.check(not s.game_over and s.hero_down > 0, "home still lives")
	_all_dead(u.home)
	Z._steps(u, Defs.HERO_RESPAWN_TICKS + 2)
	t.check(s.game_over, "home died while he was down: that is the end")

## In a shared world home gets people again by itself (another planet does not), so he waits for them and gets up there.
func test_apart_hard_shared_waits_for_home(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	_hard(u)
	_all_dead(s)
	_all_dead(u.home)
	_knock_out(s)
	Z._steps(u, Defs.HERO_RESPAWN_TICKS + 40)
	t.check(not s.players[0].defeated and not u.home.players[0].defeated and s.hero_down > 0 and u.where(0) == to, "he is down and waits: %d" % s.hero_down)
	t.check(u.home.players[0].colony.relief > 0 and s.players[0].colony.relief == 0, "people are on their way to home, not here")
	u.home.players[0].colony.relief = u.home.tick + 60      # (a day of waiting, cut short)
	var v = _again(t, u, "while he waits")
	for w in [u, v]:
		Z._steps(w, 120)
		t.check(w.population(0, 0) > 0 and w.population(0, to) == 0, "home lives again: %d, there %d" % [w.population(0, 0), w.population(0, to)])
		t.check(F._here(w, 0) == [0] and w.where(0) == 0 and w.home.hero_down == 0 and not w.home.players[0].defeated, "he got up at home: %s" % [F._here(w, 0)])
	t.check(F._hash(v) == F._hash(u), "the same game after the load")

func test_apart_waiting_ships_are_put_in_order_once(t) -> void:
	var g := F._game()
	var u = g[0]
	var f = u.fleet
	t.check(f.canonical() == [], "no ship, nothing in the hash")
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 40]]}))
	t.check(is_same(f.canonical()[1], f.canonical()[1]), "nothing changed: the same rows again")
	var was: Array = [u.space_hash()]
	for change in [func(): f.rows[0].load.goods[0][1] += 1, func(): f.rows[0]["fuel"] = 1, func(): f.rows[0].load.hero.hp -= 1, func(): f.add(1, 0, 0, u.tick)]:
		change.call()
		t.check(f.canonical() == [f.next_id, f.sorted(f.rows)] and not was.has(u.space_hash()), "a change deep in a row is in the hash at once (%d)" % was.size())
		was.append(u.space_hash())
	_again(t, u, "ships")
