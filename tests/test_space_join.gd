extends RefCounted
## Lane join-6: what the war lanes brought, on another planet than home. A civ's town can be attacked there like at home,
## and a machine that loaded the planet sees the same fight as the one that made it.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Raids = preload("res://sim/army/raids.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const TT = preload("res://tests/test_town_fight.gd")
const TW = preload("res://tests/test_civ_war.gd")
const Town = preload("res://tests/test_space_town.gd")

## Player 0 on planet `to`, at war with a civ there, 24 soldiers of his `off` tiles outside its first town.
## -> [universe, planet, civ, settlement, squads]
static func _march(t, off: int) -> Array:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var cid := Z._quarrel(u, to, true)
	TW._rich(s, cid)
	s.raids.reprotect(0, -10 * Defs.DAY_TICKS)    # (no shield of a new colony; set this way it is saved too)
	var sid: int = s.civs.civs[cid].settlements[0]
	var c: Dictionary = s.civs.sets[sid]
	var squads := TT._troops(s, 24, int(c.x) + int(c.r) + off, int(c.y))
	t.check(squads.size() == 2 and TownFight._at_war(s, cid, 0) and s.civ_war._open(s, 0), "setup: two squads (%d), at war, no shield" % squads.size())
	t.check(s.town_fight.rows.is_empty(), "setup: no fight yet")
	return [u, to, cid, sid, squads]

func test_join_a_town_fight_on_a_new_planet(t) -> void:
	var w := _march(t, 12)
	var u = w[0]
	var to: int = w[1]
	var sid: int = w[3]
	var two := Z._reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved before the fight (%s)" % two[0])
	Z._steps(u, 60)
	Z._steps(v, 60)
	for x in [u, v]:
		var s = x.bodies[to]
		t.check(s.town_fight.fighting(sid), "the garrison comes out (%s)" % ("made here" if x == u else "loaded"))
	t.check(F._hash(v) == F._hash(u), "the same fight on both")
	var c: Dictionary = u.bodies[to].civs.sets[sid]
	for x in [u, v]:                       # the order asks town_fight where the squads may stand
		F._do(x, Commands.army_order(x.bodies[to].tick, w[4], "engage", int(c.x), int(c.y)), 0, to)
	var split := -1
	for i in 40:
		Z._steps(u, 60)
		Z._steps(v, 60)
		if split < 0 and F._hash(v) != F._hash(u):
			split = u.bodies[to].tick
	t.check(split < 0, "the same all the way (parted at tick %d)" % split)
	two = Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved in the middle of it (%s)" % two[0])

## His hero flies off while his soldiers are at the town: the fight goes on, the planet stays awake for it.
func test_join_a_town_fight_goes_on_without_the_hero(t) -> void:
	var w := _march(t, 12)
	var u = w[0]
	var to: int = w[1]
	Z._steps(u, 30)
	F._do(u, Commands.space_load(0, -1, {"hero": true}), 0, to)
	F._do(u, Commands.space_launch(0, -1, 0), 0, to)
	F._arrive(u, 1)
	var s = u.bodies[to]
	t.check(F._here(u, 0) == [0], "setup: he is home: %s" % [F._here(u, 0)])
	Z._steps(u, 60)
	t.check(s.town_fight.fighting(w[3]) and u.awake(to), "they fight on without him")

## What a player's own soldiers do in a town of a civ, and nothing that merely lies there from before, keeps it awake.
func test_join_what_a_town_fight_keeps_awake(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	t.check(Z.Rest.why_awake(u, to) == "", "nobody")
	s.town_fight.rows[3] = {"sid": 3}
	t.check(Z.Rest.why_awake(u, to) != "" and not u.yields(to), "a fight in a town, whatever the caps say")
	s.town_fight.rows.clear()
	s.town_fight.fallen[3] = s.tick
	s.town_fight.solid.dmg[3] = {1: 5}
	t.check(s.town_fight.has_state() and Z.Rest.why_awake(u, to) == "", "not broken houses or a town that fell: '%s'" % Z.Rest.why_awake(u, to))
	s.town_fight.fallen.clear()
	s.town_fight.solid.dmg.clear()
	s.town_fight.bags.append({"pid": 0})
	t.check(Z.Rest.why_awake(u, to) != "" and u.yields(to), "his soldiers with goods from a town")
	s.town_fight.bags[0].pid = 1
	t.check(Z.Rest.why_awake(u, to) == "", "not those of a player with no town there")
	s.town_fight.bags[0].pid = 0
	Z.Rest._row(u, to).stay = u.tick - Z.Rest.MARCH
	t.check(Z.Rest.why_awake(u, to) == "", "nor for ever: with a full storage they never put them down")
	s.town_fight.bags.clear()

## A hero who flies off in the 30 s after a knock-out takes that calm with him: the stalkers do not keep off his empty home.
func test_join_the_calm_goes_with_the_hero(t) -> void:
	var u = F._game()[0]
	var s = u.home
	var cr = s.creatures
	s.players[0].hero.guard = Defs.HERO_RESPAWN_CALM
	if s.acting == 0:
		s.hero_guard = Defs.HERO_RESPAWN_CALM
	var c: Dictionary = cr.spawn(Defs.Creature.STALKER, s.hero_tile() if s.acting == 0 else s.players[0].hero.tile())
	cr._scan_players(s)
	t.check(cr._leave_alone(s, c), "setup: he is there, it keeps off")
	Town._leave(u, 0)
	cr._scan_players(s)
	var i: int = cr._pres.find(0)
	var left: int = s.hero_guard if s.acting == 0 else int(s.players[0].hero.guard)
	t.check(i >= 0 and left > 0 and not s.players[0].present, "setup: in space, his town counts, %d ticks of calm left" % left)
	var at: Vector2i = cr._home_s[i]
	c.x = at.x
	c.y = at.y
	t.check(not cr._leave_alone(s, c), "nobody there to keep off from")
