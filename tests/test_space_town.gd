extends RefCounted
## Lane space-wire: a town whose owner is elsewhere in the game, on another planet or aboard a ship (Sim.online). It can be
## attacked, with the usual warning, and its animals come. A town whose owner is offline is left alone, as ever: nobody
## sets out for it, and who is on the way turns back once his shield is up.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Raids = preload("res://sim/army/raids.gd")
const Universe = preload("res://sim/space/universe.gd")
const Lockstep = preload("res://net/lockstep.gd")
const W = preload("res://tests/test_civ_war.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const St = CivWar.St
const DAY := Defs.DAY_TICKS
const GRAZER := Defs.Creature.GRAZER
const STALKER := Defs.Creature.STALKER

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Player pid's hero is aboard a ship under way: in the game, on no planet.
static func _leave(u, pid: int) -> void:
	var id: int = u.fleet.add(pid, 0, 0, u.tick)
	u.fleet.launch(id, u.target(), u.tick, 7200)
	u.home.set_present(pid, false)
	u.away[pid] = [-id, 1]
	u._sync_afar()

## The host's word that a player has left the game, or is back in it.
static func _says(u, on: bool, pid: int) -> void:
	u.enqueue_net(Commands.player_online(0, pid) if on else Commands.player_offline(0, pid))
	u.apply_due()

## [universe, civ]: a civ is angry with player 0 and its soldiers are in state `st`. [] = no such world.
static func _angry(t, st := -1) -> Array:
	var w := W._world(t)
	if w[0] == null:
		return []
	var u = Universe.around(w[0])
	if st >= 0:
		W._anger(u.home, w[1])
		t.check(W._go(t, u.home, u.tick + 12 * DAY, w[1], st), "setup: state %d, wanted %d" % [W._state(u.home, w[1]), st])
	return [u, w[1]]

# --- Attacks ---------------------------------------------------------------------------------------------------------

func test_town_a_march_arrives_while_he_is_away(t) -> void:
	var g := _angry(t, St.MARCH)
	if g.is_empty():
		return
	var u = g[0]
	var s = u.home
	_leave(u, 0)
	t.check(not s.players[0].present and s.online(0) and u.online(0), "setup: his hero is in space, he is in the game")
	t.check(W._go(t, s, s.tick + 12 * DAY, g[1], St.HERE), "the soldiers arrive (state %d)" % W._state(s, g[1]))
	t.check(W._news(s, "have turned back") == 0, "nobody turned back because he flew away")

## He is far away before anybody is angry: he is warned, then they march and arrive, like on any other day.
func test_town_a_war_starts_while_he_is_away(t) -> void:
	var g := _angry(t)
	if g.is_empty():
		return
	var u = g[0]
	var s = u.home
	_leave(u, 0)
	W._anger(s, g[1])
	t.check(W._go(t, s, s.tick + 3 * DAY, g[1], St.MUSTER), "they arm (state %d)" % W._state(s, g[1]))
	t.check(W._news(s, "is arming") == 1, "he is warned")
	t.check(W._go(t, s, s.tick + 12 * DAY, g[1], St.HERE), "and they come (state %d)" % W._state(s, g[1]))

func test_town_a_march_turns_back_when_he_goes_offline(t) -> void:
	var g := _angry(t, St.MARCH)
	if g.is_empty():
		return
	var u = g[0]
	var s = u.home
	_leave(u, 0)
	var there := int(s.civ_war.rows[g[1]].arrive_tick)
	_says(u, false, 0)              # the offline word is what starts his shield clock: his hero left this planet before
	t.check(not s.online(0) and not u.online(0) and u.where(0) < 0, "setup: he left the game while in space")
	t.check(not s.raids.colony_shielded(0, s.tick) and s.raids.colony_shielded(0, there), "his shield is up before they arrive")
	var came := false
	var until: int = s.tick + 12 * DAY
	while s.tick < until and W._state(s, g[1]) in [St.MARCH, St.HERE]:
		W._go(t, s, s.tick + 1)
		came = came or W._state(s, g[1]) == St.HERE
	t.check(not came and W._state(s, g[1]) == St.HOME, "nobody reaches the town (state %d)" % W._state(s, g[1]))
	t.check(W._news(s, "have turned back") == 1, "and he can read that they turned back")

## Away 10 (v0.3.1), from space: pulling the plug just before they arrive ends no attack; the shield does, minutes later.
func test_town_a_quick_leave_in_space_stops_nothing(t) -> void:
	var g := _angry(t, St.MARCH)
	if g.is_empty():
		return
	var u = g[0]
	var s = u.home
	_leave(u, 0)
	var there := int(s.civ_war.rows[g[1]].arrive_tick)
	W._go(t, s, there - 1000)
	t.check(W._state(s, g[1]) == St.MARCH and s.tick < there, "setup: still on the way (state %d)" % W._state(s, g[1]))
	_says(u, false, 0)
	t.check(not s.online(0) and not s.raids.colony_shielded(0, there), "setup: offline, and no shield yet when they arrive")
	t.check(W._go(t, s, s.tick + DAY, g[1], St.HERE), "they arrive all the same (state %d)" % W._state(s, g[1]))
	W._go(t, s, s.tick + 31)
	t.check(W._state(s, g[1]) == St.HERE, "and stay (state %d)" % W._state(s, g[1]))
	s.raids.past_grace(0, s.tick)   # his five minutes are over
	W._go(t, s, s.tick + 31)
	t.check(W._state(s, g[1]) == St.LEAVE, "until his shield is up (state %d)" % W._state(s, g[1]))

func test_town_who_may_be_attacked(t) -> void:
	var g := _angry(t)
	if g.is_empty():
		return
	var u = g[0]
	var s = u.home
	W._anger(s, g[1])
	W._go(t, s, s.tick + 1)
	s.civ_war.rows.clear()
	t.check(s.civ_war._host_size(s, g[1], 0) > 0, "setup: they would march on him")
	_leave(u, 0)
	t.check(s.civ_war._host_size(s, g[1], 0) > 0, "in space: they still would")
	var o: int = Raids.K_PROT_FROM
	var was: int = s.raids.cols[o]
	s.raids.cols[o] = s.tick
	t.check(s.civ_war._host_size(s, g[1], 0) == 0, "a new colony is left alone")
	s.raids.cols[o] = was
	_says(u, false, 0)
	t.check(s.civ_war._host_size(s, g[1], 0) == 0, "offline: nobody marches")
	_says(u, true, 0)
	t.check(s.online(0) and not s.players[0].present and s.civ_war._host_size(s, g[1], 0) > 0, "back in the game, still in space: they would again")
	s.afar = {}
	t.check(not s.online(0) and not s.online(-1) and not s.online(99), "a world without space only knows present")
	s.set_present(0, true)
	t.check(s.online(0), "and a hero who is there is online")

# --- Animals ---------------------------------------------------------------------------------------------------------

## What came to player 0's home in ten looks, Sam offline. `how`: "here", "space" or "offline". -> [herds, stalkers, animals]
static func _night(how: String) -> Array:
	var u = F._game()[0]
	var s = u.home
	for d in range(Defs.STALKER_DMG.size() - 1, -1, -1):
		if int(Defs.STALKER_DMG[d]) > 0 and int(Defs.STALKER_PER_ZONE[d]) > 0:
			s.difficulty = d
			break
	s.raids.cols[Raids.K_PROT_FROM] = -10 * DAY    # (no shield of a new colony)
	_says(u, false, 1)
	if how != "here":
		_leave(u, 0)
	if how == "offline":
		_says(u, false, 0)
	s.day_time = Defs.NIGHT_START + 4000
	s.creatures.night_ticks = 4000
	s.creatures.list.clear()
	for i in 10 * Defs.CREATURE_SPAWN_EVERY:
		u.step()
	var h: Vector2i = s.colony.home
	var cr = s.creatures
	return [cr.count_near(GRAZER, h, Defs.CREATURE_ZONE), cr.count_near(STALKER, h, Defs.CREATURE_ZONE), cr.list.size()]

func test_town_its_animals_come_while_he_is_away(t) -> void:
	var here := _night("here")
	var space := _night("space")
	var off := _night("offline")
	print("  SPACEWIRE animals by the town: hero here %s, in space %s, offline %s" % [here, space, off])
	t.check(here[0] > 0, "setup: herds come to this town (%d)" % here[0])
	t.check(space[0] > 0, "his hunters find a herd while he is in space (%d)" % space[0])
	t.check((space[1] > 0) == (here[1] > 0), "and the night is no safer than with him there (%d, %d)" % [space[1], here[1]])
	t.check(off[2] == 0, "offline: none (%d)" % off[2])

## Animals run from a hero and hunt a hero only where he stands: one in space is nobody's.
func test_town_no_animal_meets_a_hero_who_is_away(t) -> void:
	var u = F._game()[0]
	var s = u.home
	var cr = s.creatures
	_says(u, false, 1)
	var h: Vector2i = s.colony.home
	s.day_time = Defs.NIGHT_START + 600
	cr.refresh(s)
	cr._scan_players(s)
	t.check(cr._pres.size() == 1 and cr._nearest_hero(s, 0, 0, false) == 0, "setup: he is there")
	_leave(u, 0)
	cr._scan_players(s)
	t.check(cr._pres.size() == 1 and cr._pres[0] == 0 and cr._hero_t[0] == h and cr._home_t[0] == h, "his town counts, his place is his home")
	t.check(cr._nearest_hero(s, 0, 0, false) == -1 and cr._nearest_hero(s, 0, 0, true) == -1 and cr._nearest_home(0, 0) == 0, "no hero, but a home")
	t.check(not cr._hero_ok(s, 0), "nobody to hunt")
	s.players[0].hero.x = 0
	s.players[0].hero.y = 0
	var g: Dictionary = cr.spawn(GRAZER, Vector2i(posmod(h.x + Defs.CREATURE_DESPAWN + 40, Defs.WORLD_W), h.y))
	t.check(cr._far(g), "and nothing is kept alive far from the town")

## Both towns of a player are his while he is in the game, wherever his hero is; the answer is the same after a load.
func test_town_both_towns_know_he_is_online(t) -> void:
	var g := R._away()
	var u = g[0]
	var to: int = g[1]
	t.check(u.home.players[0].present and not u.bodies[to].players[0].present and u.bodies[to].online(0), "his far town knows he is in the game")
	var r := R._reload(u)
	t.check(r[0] == "", "loads: %s" % r[0])
	if r[0] != "":
		return
	for i in 60:
		u.step()
		r[1].step()
	t.check(Lockstep.uni_pulse(u) == Lockstep.uni_pulse(r[1]) and F._hash(u) == F._hash(r[1]), "and plays on alike")
	_says(u, false, 0)
	t.check(u.ids.all(func(id): return not u.bodies[id].online(0)), "offline: no town of his says otherwise")
