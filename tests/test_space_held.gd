extends RefCounted
## Lane join-6: a town a player took and keeps (sim/civs/held_towns.gd) on a planet that is not home: orders from afar,
## a ban, a planet that sleeps with a rising owed or a choice open, and a load while its owner is somewhere else.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Rest = preload("res://sim/space/rest.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const Held = preload("res://sim/civs/held_towns.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const Params = preload("res://sim/space/planet_params.gd")
const TownFight = preload("res://sim/civs/town_fight.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TW = preload("res://tests/test_civ_war.gd")

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Why planet `id` is awake ("" = it sleeps; Rest.why_awake asks only about planets that are awake).
static func _why(u, id: int) -> String:
	return Rest.why_awake(u, id) if u.awake(id) else ""

## A town of planet `id` belongs to player `pid` now, at peace with everybody: the second one of a civ, or where no civ
## has two (left) the seat of one that nobody took anything from. -> its id
static func _hold(t, u, id: int, pid: int) -> int:
	var s = u.bodies[id]
	if s.diplo == null:
		s.diplo = Diplo.new()
	s.diplo.opened |= 1
	for cid: int in s.civs.civ_ids():
		s.players[0].trade.meet(s, cid, "test")
		if s.civs.life.alive(cid) and s.civs.civs[cid].settlements.size() > 1:
			var sid: int = s.civs.civs[cid].settlements[1]
			s.held_towns._take(s, sid, pid, s.tick, 0)
			return sid
	for cid: int in s.civs.civ_ids():
		if s.civs.life.alive(cid) and not s.held_towns.rows.values().any(func(r): return int(r.civ) == cid):
			var seat: int = s.civs.civs[cid].capital
			s.held_towns._keep(s, {"sid": seat, "pid": pid, "civ": cid, "loot": 0, "broken": 0}, s.tick)
			return seat
	t.check(false, "setup: a town to take on planet %d" % id)
	return -1

## Steps until planet `id` is awake (or asleep). -> did it happen?
static func _until(u, id: int, awake: bool, most := 400) -> bool:
	for i in most:
		if u.awake(id) == awake:
			return true
		u.step()
	return u.awake(id) == awake

static func _ban(u, pid: int) -> void:
	F._do(u, Commands.towns_home(0, pid), -1)

static func _held_there(u, id: int, sid: int) -> bool:
	return u.bodies[id].held_towns.rows.has(sid)

## Player 0 has a colony on the other planet without the shield of a new one; his hero is at home. -> [universe, planet]
static func _setup() -> Array:
	var g := Z._away()
	g[0].bodies[g[1]].raids.reprotect(0, -10 * Defs.DAY_TICKS)
	return g

# --- The tests -------------------------------------------------------------------------------------------------------

## The town does what he says, wherever his hero is: now if its planet is awake, else once, when it has woken.
func test_held_orders_from_afar(t) -> void:
	var g := _setup()
	var u = g[0]
	var to: int = g[1]
	var sid := _hold(t, u, to, 0)
	if sid < 0:
		return
	t.check(not u.bodies[to].players[0].present and u.where(0) == 0, "setup: his hero is at home")
	F._do(u, Commands.held_town(0, "tax", sid, Held.Tax.FULL), 1, to)
	t.check(int(u.bodies[to].held_towns.rows[sid].tax) == Held.Tax.LIGHT, "not for somebody else")
	F._do(u, Commands.held_town(0, "tax", sid, Held.Tax.FULL), 0, to)
	t.check(int(u.bodies[to].held_towns.rows[sid].tax) == Held.Tax.FULL, "full tax, said from home")
	# (an order from afar keeps it awake for STAY)
	t.check(_until(u, to, false, Rest.STAY + 4 * Rest.LOOK), "it sleeps: '%s'" % _why(u, to))
	if u.awake(to):
		return
	F._do(u, Commands.held_town(0, "tax", sid, Held.Tax.NONE), 0, to)
	F._do(u, Commands.held_town(0, "back", sid), 0, to)
	t.check(u.asleep(to) and (u.naps[to].held as Array).size() == 2, "two orders wait")
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved with them (%s)" % two[0])
	for w in [u, two[1]]:
		t.check(_until(w, to, true), "they wake it")
		w.step()
		t.check(not _held_there(w, to, sid), "the town went home")
		Z._steps(w, Rest.LOOK)
		t.check(TW._news(w.bodies[to], "You gave ") == 1, "once")
	t.check(F._hash(two[1]) == F._hash(u), "the same on both")

## The host banned Sam: the towns he holds go home on every planet, awake or asleep, and nobody else's do.
func test_held_a_ban_reaches_every_planet(t) -> void:
	var g := _setup()
	var u = g[0]
	var to: int = g[1]
	var at_home := _hold(t, u, 0, 1)
	var there := _hold(t, u, to, 1)
	if at_home < 0 or there < 0:
		return
	_ban(u, 1)
	t.check(not _held_there(u, 0, at_home), "at home")
	t.check(not _held_there(u, to, there), "and on the other planet")
	# The same with that planet asleep, and a town of player 0 beside it.
	there = _hold(t, u, to, 1)
	var mine := _hold(t, u, to, 0)
	if there < 0 or mine < 0:
		return
	t.check(_until(u, to, false), "it sleeps: '%s'" % _why(u, to))
	if u.awake(to):
		return
	var h: int = u.space_hash()
	for pid in [0, -1, 7]:
		_ban(u, pid)
	t.check(u.space_hash() == h, "a ban of nobody changes nothing")
	_ban(u, 1)
	t.check(u.space_hash() != h and u.asleep(to), "it is in the hash, and nobody wakes for it")
	h = u.space_hash()
	_ban(u, 1)
	t.check(u.space_hash() == h, "twice is once")
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved asleep (%s)" % two[0])
	for w in [u, two[1]]:
		F._do(w, Z._order(to, true), 0, to)
		t.check(_until(w, to, true), "his own order wakes it")
		t.check(not _held_there(w, to, there) and _held_there(w, to, mine), "Sam's town went home, not the other one")
		Z._steps(w, Rest.LOOK)
	t.check(F._hash(two[1]) == F._hash(u), "the same on both")

func test_held_a_bad_ban_in_a_save_is_refused(t) -> void:
	var g := _setup()
	var u = g[0]
	t.check(_until(u, g[1], false), "it sleeps")
	if u.awake(g[1]):
		return
	t.check(not SaveSystem.to_json(u, 1).contains("\"home\":[]"), "nothing of it in a save without a ban")
	_ban(u, 1)
	var good := SaveSystem.to_json(u, 1)
	t.check(SaveSystem.from_json(good, Universe.new()) == "", "a sound one loads")
	for bad in [5, null, ["x"], [0.5], [64], [-1], [1, 1], [2, 1]]:
		var d: Dictionary = JSON.parse_string(good)
		d.sim.space.naps[0][1]["home"] = bad
		t.check(SaveSystem.from_json(JSON.stringify(d), Universe.new()) != "", "refused: %s" % [bad])

## Nothing is lost, doubled or happens while the planet sleeps: the row and the open choice are as they were.
func test_held_sleeping_moves_nothing(t) -> void:
	var g := _setup()
	var u = g[0]
	var to: int = g[1]
	var cid := Z._quarrel(u, to, true)
	var s = u.bodies[to]
	var sid := _hold(t, u, to, 0)
	if sid < 0:
		return
	s.held_towns.rows[sid].clock = Defs.DAY_TICKS - 60    # a tax day is almost due
	s.held_towns.on_fall(s, s.civs.civs[cid].settlements[0], cid, 0, false, 0)
	u.enqueue_net(Commands.player_offline(0, 0))
	u.step()
	var row := str(s.held_towns.rows[sid])
	t.check(_until(u, to, false), "he left the game: it sleeps: '%s'" % _why(u, to))
	if u.awake(to):
		return
	var asks: int = s.held_towns.asks.size()
	var left: int = int(s.held_towns.asks.values()[0].until) - s.tick if asks > 0 else 0
	t.check(asks == 1 and left > Defs.DAY_TICKS / 2, "the choice is open (%d ticks)" % left)
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved asleep (%s)" % two[0])
	for w in [u, two[1]]:
		Z._steps(w, 5 * Rest.LOOK)
		w.enqueue_net(Commands.player_online(0, 0))
		t.check(_until(w, to, true), "he is back and the war wakes it")
		if w.asleep(to):
			return
		var b = w.bodies[to]
		t.check(str(b.held_towns.rows[sid]) == row, "as it was: %s, not %s" % [b.held_towns.rows[sid], row])
		t.check(b.held_towns.asks.size() == 1 and int(b.held_towns.asks.values()[0].until) - b.tick == left, "the choice is open as long as before")
		Z._steps(w, 3 * Held.PASS_TICKS)
		t.check(int(b.held_towns.rows[sid].days) == 1, "and one day goes by, not more: %s" % b.held_towns.rows[sid])
	t.check(F._hash(two[1]) == F._hash(u), "the same on both")

## A rising with its owner on another planet: it goes on without his hero, is the same after a load, and waits for him
## when he leaves the game, also over a sleep.
func test_held_a_rising_while_he_is_elsewhere(t) -> void:
	var g := _setup()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	Z._steps(u, 5)                     # (its clock stood at 0 till now, and a rising that began at 0 is none)
	var sid := _hold(t, u, to, 0)
	if sid < 0:
		return
	var town: String = s.civs.sets[sid].name
	var mid := TownFight._plaza_mid(s.civs.layout(sid))
	TF._troops(s, 2, mid[0], mid[1])   # (two against nine: nobody puts it down, and he has not lost it for a minute yet)
	s.held_towns.rows[sid].ad = 60000
	s.held_towns._rise(s, s.held_towns.rows[sid], 2, s.tick)
	t.check(int(s.held_towns.rows[sid].rise) != 0 and s.town_fight.fighting(sid), "they rise")
	t.check(int(s.town_fight.rows.get(sid, {}).get("men", 0)) == 9, "nine of them: %s" % [s.town_fight.rows.get(sid)])
	t.check(not s.players[0].present and TW.CivWar._open(s, 0), "his hero is at home, and he is not away for that")
	var two := Z._reload(u)
	var v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "loaded in the middle (%s)%s" % [two[0], TF._unlike(s, v.bodies[to])])
	for n in [1, 29, 60]:
		Z._steps(u, n)
		Z._steps(v, n)
		t.check(F._hash(v) == F._hash(u), "it goes on the same after %d more%s" % [n, TF._unlike(s, v.bodies[to])])
	t.check(u.awake(to) and int(s.held_towns.rows[sid].rise) != 0, "it goes on while his hero is at home: '%s', %s" % [_why(u, to), s.held_towns.rows.get(sid)])
	if int(s.held_towns.rows[sid].rise) == 0:
		return
	u.enqueue_net(Commands.player_offline(0, 0))
	t.check(_until(u, to, false, 4 * Rest.LOOK + 5400), "he left the game: it sleeps: '%s'" % _why(u, to))
	if u.awake(to):
		return
	t.check(Held.owed(s.held_towns.rows[sid]), "the rising is owed: %s" % s.held_towns.rows[sid])
	two = Z._reload(u)
	v = two[1]
	t.check(two[0] == "" and F._hash(v) == F._hash(u), "saved asleep (%s)" % two[0])
	for w in [u, v]:
		w.enqueue_net(Commands.player_online(0, 0))
		w.step()
		F._do(w, Z._order(to, true), 0, to)
		t.check(_until(w, to, true), "his order wakes it")
		if w.asleep(to):
			return
		t.check(Held.owed(w.bodies[to].held_towns.rows[sid]), "still owed")
		Z._steps(w, 4 * Held.PASS_TICKS)
		t.check(TW._news(w.bodies[to], "The people of %s will rise again" % town) == 1, "he is told, once")
	t.check(F._hash(v) == F._hash(u), "the same on both")

## Toxic air: a town he holds is as good as his own, from the turn he has it to the turn it is gone.
func test_held_a_town_gives_air(t) -> void:
	var g := _setup()
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var sid := _hold(t, u, to, 0)
	if sid < 0:
		return
	s._enter_player(s.players[0])
	s.pl_air = PlanetRules.TOXIC
	s.air_ships = {}
	s.colony = null                    # a visitor: none of the good air is his own town's
	# The last tile with good air west of the town: no house reaches further.
	var c: Dictionary = s.civs.sets[sid]
	var at := Vector2i(1 << 20, 0)
	var broken := {}
	for b in s.civs.layout(sid, s.tick).buildings:
		var sz: Vector2i = Held.CD.ROLE_SIZE[b[0]]
		var x: int = Defs.wrap_dx(int(b[1]) + sz.x / 2, int(c.x)) - maxi(sz.x, sz.y) / 2 - PlanetRules.AIR_SAFE_R
		if x < at.x:
			at = Vector2i(x, int(b[2]) + sz.y / 2)
		broken[Defs.tkey(int(b[1]), int(b[2]))] = [2, 1]
	t.check(not broken.is_empty(), "setup: the town has houses")
	if broken.is_empty():
		return
	at.x = posmod(at.x + int(c.x), Defs.WORLD_W)
	_stand(s, at)
	t.check(s.hero_air_safe(), "a town he holds gives him air")
	s.held_towns.rows[sid].pid = 1
	t.check(not s.hero_air_safe(), "one that Sam holds does not")
	s.held_towns.rows[sid].pid = 0
	s.hero_air = PlanetRules.TOXIC_REFILL
	s._tick_hero_toxic()
	t.check(s.hero_air == 0, "his breath comes back there (%d)" % s.hero_air)
	_stand(s, at + Vector2i(-1, 0))
	t.check(not s.hero_air_safe(), "one tile further off it does not")
	_stand(s, at)
	s.town_fight.solid.dmg[sid] = broken
	t.check(not s.hero_air_safe(), "broken houses give none")
	s.town_fight.solid.dmg.erase(sid)
	t.check(s.hero_air_safe(), "mended ones do")
	s.held_towns.give_back(s, sid)
	s._tick_hero_toxic()
	t.check(not s.hero_air_safe() and s.hero_air == PlanetRules.TOXIC_AIR, "given back: at once the air is bad (%d)" % s.hero_air)
	t.check(PlanetRules.TOXIC_MSG.contains("a town you hold") and String(Params.MOD_TEXT[4][PlanetRules.TOXIC]).contains("a town you hold"),
		"the warning and the space map say it")

static func _stand(s, p: Vector2i) -> void:
	s.hero_x = posmod(p.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = p.y * Defs.SUB + Defs.SUB / 2

# --- Ships and a planet that sleeps (rev-wire-2) ---------------------------------------------------------------------------

## A ship lands on his pad away from home, the crew starts to fill it, and it leaves on its own fuel: what they pumped
## goes back to storage, or waits on the pad when storage is full.
func test_held_pumped_fuel_comes_back(t) -> void:
	var fuel: int = Defs.Res.FUEL
	for full: bool in [false, true]:
		var how := "storage full" if full else "room in storage"
		var g := Z._away(true)
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		var c = s.player(0).colony
		var p: Vector2i = F.PadTest._spot(s, 5, 5)
		t.check(p.x >= 0 and s.colony == c, "setup: room for a pad")
		if p.x < 0:
			return
		var b: Dictionary = F.PadTest._add(s, "launch_pad", p.x, p.y)
		var q: Vector2i = F.PadTest._spot(s, 4, 4)
		if q.x >= 0:
			F.PadTest._add(s, "warehouse", q.x, q.y)
		var pad: int = F._rocket(u)
		F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1)}))
		F._do(u, Commands.space_launch(0, pad, to))
		var id: int = u.fleet.rows[-1].id
		F._arrive(u, id)
		var r: Dictionary = u.fleet.ship(id)
		t.check(int(r.get("pad", 0)) == int(b.id) and int(r.get("fuel", 0)) == 1 and F.Pad.state(b) == F.Pad.FILLING, "it stands on his pad there: %s" % [r])
		if F.Pad.state(b) != F.Pad.FILLING:
			return
		b.rk.n = 3
		t.check(int(c.deposit(fuel, 10)) == 10 and c.agents.size() >= 2, "setup: fuel and a crew")
		b.inp[fuel] = 5
		c.agents[0].task = {"k": "craft", "s": "go", "b": int(b.id)}
		F.Pad.arrive(c, c.agents[0], b)
		t.check(int(b.inp[fuel]) == 0 and F.Pad._fetch(c, c.agents[1], b, fuel, 5), "one pumps, one fetches")
		if full:
			c.deposit(Defs.Res.LOGS, 1000000)
		else:
			t.check(int(c.capacity()) - int(c.stock_total()) >= 20, "setup: room for 20 fuel")
		var before: int = F.PadTest._held(s, fuel) + F.PadTest._inside(b, fuel)
		t.check(before == 30, "30 fuel in all (%d)" % before)
		F._do(u, Commands.space_load(0, int(b.id), {"hero": true}), 0, to)
		F._do(u, Commands.space_launch(0, int(b.id), 0), 0, to)
		t.check(u.ship(id).get("phase_name") == "on the way" and not b.has("rk"), "it left (%s)" % how)
		t.check(F.PadTest._held(s, fuel) == before, "no fuel is lost, %s: %d of %d" % [how, F.PadTest._held(s, fuel), before])
		t.check(int(b.inp[fuel]) == (20 if full else 0), "on the pad, %s: %d" % [how, int(b.inp[fuel])])
		t.check(int(c.stock_reserved[fuel]) == 0 and int(b.inp_inc[fuel]) == 0, "nothing is promised any more (%s)" % how)
		t.check(not c.agents.any(func(a): return int(a.task.get("b", 0)) == int(b.id) or int(a.task.get("to", 0)) == int(b.id)), "the crew let go of it (%s)" % how)
		var two := Z._reload(u)
		t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "saved like that (%s) %s" % [how, two[0]])

## A deal answered from a sleeping town: the host can't look up whose deal it is there, so a banned player's deal could be
## taken. It is refused with a word; saying no stays free.
func test_held_a_deal_is_not_taken_asleep(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	t.check(_until(u, to, false), "it sleeps: '%s'" % _why(u, to))
	var ls = F.ShipTest.Lockstep.new()
	ls.sim = u                            # (sets its `uni` too)
	ls.deal_bar = func(_p): return true
	var dropped: Array = []
	ls.letter_dropped.connect(func(p, w): dropped.append([p, w]))
	var yes := Commands.deal_accept(5, 1)
	yes["body"] = to
	t.check(ls._gate("deal", 0, yes, 100).is_empty() and dropped == [[0, "asleep"]], "not taken, and he is told: %s" % [dropped])
	var no := Commands.deal_decline(5, 1)
	no["body"] = to
	var ok: Dictionary = ls._gate("deal", 0, no, 100)
	t.check(ok.get("op") == "decline" and int(ok.get("body", -1)) == to and dropped.size() == 1, "a no goes through: %s" % [ok])

static func _said(u) -> int:
	return u.ids.reduce(func(k, id): return k + u.bodies[id].events.count(F.Flights.E_LEFT), 0)

## Ship orders wait for a sleeping planet and he leaves the game before it wakes: the ship stays as it is. Nobody reads a
## line said while he is gone, and the world he joins with holds none: he hears it once, a moment after he is back.
func test_held_an_order_of_one_who_left(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	var pad: int = F._rocket(u)
	F._do(u, Commands.space_load(0, pad, {"people": F._people(u, 1), "goods": [[Defs.Res.BREAD, 40]]}))
	F._do(u, Commands.space_launch(0, pad, to))
	var id: int = u.fleet.rows[0].id
	F._arrive(u, id)
	t.check(_until(u, to, false, 3 * Rest.SOON), "it sleeps: '%s'" % _why(u, to))
	var plain := F._hash(u)
	u.left[0] = 0
	t.check(F._hash(u) != plain, "the note is part of the hash")
	u.left = {}
	t.check(F._hash(u) == plain and not u.to_dict().space.has("left"), "and nothing without one")
	F._do(u, Commands.space_load(0, -id, {"goods": [[Defs.Res.BREAD, 7]]}), 0, to)
	F._do(u, Commands.space_load(0, -id, {"goods": [[Defs.Res.BREAD, 3]]}), 0, to)
	F._do(u, Commands.player_offline(0, 0), -1)
	t.check(not u.online(0), "he left")
	t.check(_until(u, to, true, Rest.CALL + 2), "it wakes for his orders")
	Z._steps(u, F.Flights.BACK_WAIT + 5)
	t.check(u._orders.is_empty() and u.ship(id).goods.is_empty(), "nothing aboard: %s" % [u.ship(id).goods])
	t.check(_said(u) == 0, "nothing is said to an empty chair (%d)" % _said(u))
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "the save knows it %s" % two[0])
	F._do(two[1], Commands.player_online(0, 0), -1)
	Z._steps(two[1], 3)                      # the turn he comes back in, at the fastest speed
	var three := Z._reload(two[1])           # as every machine does for one who joins, at the end of that turn
	t.check(three[0] == "" and F._hash(three[1]) == F._hash(two[1]) and _said(three[1]) == 0, "not said before he can read it %s" % three[0])
	Z._steps(three[1], F.Flights.BACK_WAIT + 5)
	t.check(_said(three[1]) == 1 and three[1].left.is_empty(), "back in the game he hears it once for both: %d" % _said(three[1]))
	Z._steps(two[1], F.Flights.BACK_WAIT + 5)
	t.check(F._hash(two[1]) == F._hash(three[1]), "every machine alike")
	F._do(three[1], Commands.player_offline(0, 0), -1)
	F._do(three[1], Commands.player_online(0, 0), -1)
	for b: int in three[1].ids:
		three[1].bodies[b].events.clear()
		three[1].bodies[b].event_to.clear()
	Z._steps(three[1], F.Flights.BACK_WAIT + 5)
	t.check(_said(three[1]) == 0, "and never again")
	var d: Dictionary = u.to_dict()
	for bad in [7, [[0]], [[0, -1]], [[1, 0], [0, 0]], [["x", 0]]]:
		d.space["left"] = bad
		t.check(Rest.problem(d.space, 1 << 40) != "", "refused in a save: %s" % [bad])

## Sam is banned while his ship is on its way: it flies on, nobody and nothing aboard is lost, also after a load.
func test_held_ban_while_a_ship_flies(t) -> void:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	var c = u.home.player(1).colony
	c.deposit(Defs.Res.BREAD, 20)
	var was := F._count(u)
	var who: Array = []
	for a in c.agents:
		if who.is_empty() and F.Manifest._people_error(c, [int(a.id)], {}) == "" and F.Manifest.Families.can_work(a):
			who.append(int(a.id))
	var load_ := {}
	var why: String = F.Manifest.lift(u.home, 1, {"people": who, "goods": [[Defs.Res.BREAD, 10]]}, load_)
	t.check(who.size() == 1 and why == "", "one of Sam's people and ten loaves aboard: '%s'" % why)
	var id: int = u.fleet.add(1, 0, 0, u.tick)
	u.fleet.ship(id).load = load_
	t.check(u.fleet.launch(id, to, u.tick, 6000) == "", "on its way")
	_ban(u, 1)
	F._do(u, Commands.player_offline(0, 1), -1)
	t.check(not u.online(1) and u.ship(id).get("phase_name") == "on the way", "banned, it flies on")
	var gone: Array = F.Census.diff(was, F._count(u))
	t.check(gone == ["hero hp: 200, now 100", "heroes: 2, now 1"], "all there in flight, only his hero left the map: %s" % [gone])
	was = F._count(u)
	var two := Z._reload(u)
	t.check(two[0] == "" and F._hash(two[1]) == F._hash(u), "the save has it %s" % two[0])
	for w in [u, two[1]]:
		F._arrive(w, id)
		t.check(w.population(1, to) == 1 or not w.fleet.ship(id).is_empty(), "it landed or waits over the planet")
		t.check(F.Census.diff(was, F._count(w)).is_empty(), "all there on arrival: %s" % [F.Census.diff(was, F._count(w))])
		Z._steps(w, 40)
	t.check(F._hash(two[1]) == F._hash(u), "and both go on alike")
