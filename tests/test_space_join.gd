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
const Rest = preload("res://sim/space/rest.gd")
const Universe = preload("res://sim/space/universe.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const W = preload("res://tests/test_space_wire.gd")
const FT = preload("res://tests/test_first_turn.gd")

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

## Lane join-hitch loads a joiner's game in parts, over several frames. A game with another planet, awake or asleep, comes
## out of the parts as it comes out of one go, and the host goes on with the very game it sent.
func test_join_in_parts_with_a_planet(t) -> void:
	for sleeps in [false, true]:
		var what := "asleep" if sleeps else "awake"
		var g := Z._away(not sleeps)
		var u = g[0]
		var to: int = g[1]
		if sleeps:
			Z._steps(u, Rest.LOOK)
		t.check(u.asleep(to) == sleeps and u.bodies.has(to) != sleeps, "setup: the planet is %s" % what)
		var text := SaveSystem.to_json(u, 1)
		var whole = Universe.new()
		t.check(SaveSystem.from_json(text, whole) == "", "%s: loads in one go" % what)
		var got: Array = SaveSystem.unpack(JSON.parse_string(text))
		t.check(got[0] == "", "%s: unpacks (%s)" % [what, got[0]])
		if got[0] != "":
			continue
		var parts = Universe.new()
		var n := 1
		while parts.load_step(got[1], n - 1):
			n += 1
		t.check(n >= (5 if sleeps else 9), "%s: in %d parts" % [what, n])
		t.check(parts.bodies.has(to) != sleeps and parts.asleep(to) == sleeps, "%s: the planet is there" % what)
		t.check(F._hash(parts) == F._hash(u) and F._hash(whole) == F._hash(u), "%s: the same game" % what)
		t.check(SaveSystem.to_json(parts, 1) == SaveSystem.to_json(whole, 1), "%s: the same text" % what)
		Z._steps(parts, 90)
		Z._steps(whole, 90)
		t.check(F._hash(parts) == F._hash(whole), "%s: the same 90 ticks on" % what)
		_host_in_parts(t, u, to, what)

## A host whose reload is spread over frames, as in a real game: Sam comes, his world is made while the turns hold.
func _host_in_parts(t, u, to: int, what: String) -> void:
	var host = Lockstep.new()
	host.spread = true
	host.adaptive = false
	host.turns_per_advance = 1
	var sent: Array = []
	host.snapshot_out.connect(func(_slots, _turn, text):
		sent.append([text, F._hash(host.uni), host.uni]))
	host.start_host(u, "Host")
	for q in range(1, u.home.players.size()):
		if u.online(q):
			host.host_sys(Commands.player_offline(0, q))
	host.host_add_player(1, "Sam", 1)
	var held := 0
	for i in 20000:
		if not sent.is_empty() or host.stopped != "":
			break
		if host.loading():
			held += 1
			OS.delay_usec(500)
		host.advance(Lockstep.TURN_DT)
	t.check(host.stopped == "" and sent.size() == 1 and held > 0, "%s: sent after %d frames of loading '%s'" % [what, held, host.stopped])
	if sent.size() == 1:
		var v = Universe.new()
		t.check(SaveSystem.from_json(sent[0][0], v) == "" and F._hash(v) == sent[0][1], "%s: Sam has the host's game" % what)
		t.check(sent[0][2] != u and (v.bodies.has(to) or v.asleep(to)), "%s: the host reloaded his own, planet and all" % what)
	host.stop()
	for sg in host.get_signal_list():
		for c in host.get_signal_connection_list(sg.name):
			host.disconnect(sg.name, c.callable)

## Lane first-turn, on another planet. Colony.tick is not saved, so a load sets it, for every town of every planet: an order
## on the very first turn reads it. Player 0 is on the planet's list with no town there, Sam (after him) has one.
func test_join_first_turn_on_another_planet(t) -> void:
	var g := W._game()
	var u = g[0]
	var to: int = g[1]
	Z._steps(u, 30)
	W._settle(u, to)
	Z._steps(u, 20)
	var s = u.bodies[to]
	t.check(s.players[0].colony == null and s.players[1].colony != null, "setup: only Sam has a town there")
	if s.players[1].colony == null:
		return
	s.players[1].colony.tech.unlock_all(true)
	t.check(s.players[1].colony.tick == s.tick - 1 and s.tick >= 20, "setup: its clock is one behind the planet's (%d, %d)" % [s.players[1].colony.tick, s.tick])
	_first_turn(t, u, to, 1, "awake")
	# he flies home, the planet sleeps, his order wakes it: made again from its save on every machine
	u.set_where(1, 0)
	s.set_present(1, false)
	u.home.set_present(1, true)
	u._sync_afar()
	u.fleet.next_id = maxi(u.fleet.next_id, 2)   # (a ship has flown: only then do planets sleep)
	Rest.put_to_sleep(u, to)
	Z._steps(u, 5)
	t.check(u.asleep(to), "setup: it sleeps")
	F._do(u, Z._order(to, true, 1), 1, to)
	Z._steps(u, Rest.CALL + 2)
	t.check(u.bodies.has(to), "setup: it woke")
	if u.bodies.has(to):
		_first_turn(t, u, to, 2, "woken")

## Save, load, and Sam asks for arms on the first turn: both machines write down the same day and hour of the asking.
func _first_turn(t, u, to: int, n: int, what: String) -> void:
	var two := Z._reload(u)
	var v = two[1]
	t.check(two[0] == "" and v.bodies.has(to), "%s: loads (%s)" % [what, two[0]])
	if not v.bodies.has(to):
		return
	for id in u.ids:
		for p in u.bodies[id].players:
			var q = v.bodies[id].players[p.pid]
			t.check((p.colony == null) == (q.colony == null), "%s: planet %d, player %d: a town on one machine only" % [what, id, p.pid])
			if p.colony != null and q.colony != null:
				t.check(p.colony.tick == q.colony.tick, "%s: planet %d, player %d: the town's clock is %d, loaded %d" % [what, id, p.pid, p.colony.tick, q.colony.tick])
	t.check(F._hash(v) == F._hash(u), "%s: equal before the order" % what)
	for x in [u, v]:
		var had: int = x.bodies[to].players[1].colony.arms_market.requests_n() if x.bodies[to].players[1].colony.arms_market != null else 0
		F._do(x, FT._ask(1, n), 1, to)
		var am = x.bodies[to].players[1].colony.arms_market
		t.check(am != null and am.requests_n() == had + 1, "%s: the order ran (%s)" % [what, "played on" if x == u else "loaded"])
	for i in 41:
		if i in [0, 1, 40]:
			var d: String = FT._apart(u.bodies[to], v.bodies[to])
			t.check(d == "" and F._hash(v) == F._hash(u), "%s: FIRST TURN, %d steps later: %s" % [what, i, d])
		Z._steps(u, 1)
		Z._steps(v, 1)
