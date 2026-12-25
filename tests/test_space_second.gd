extends RefCounted
## Lane space-join, what a second reader of the joined version found: the long absence of a player whose planet slept, a
## town destroyed on another planet, goods carried away and what a sleeping town uses, the number of a save with ships,
## host commands for a player with no town, stored days after a long sleep, and who came while you were away.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Relations = preload("res://sim/army/relations.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Cargo = preload("res://sim/transport/cargo.gd")
const Transport = preload("res://sim/transport/transport.gd")
const Deals = preload("res://sim/deals.gd")
const Sleep = preload("res://game/sleep.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const Apart = preload("res://tests/test_space_apart.gd")
const Trips = preload("res://tests/test_space_trips.gd")
const Empty = preload("res://tests/test_space_empty.gd")
const Held = preload("res://tests/test_held_towns.gd")
const A = preload("res://tests/test_away.gd")

const DAY := Defs.DAY_TICKS
const GRACE := Relations.OFFLINE_GRACE_TICKS
const PLANKS := Defs.Res.PLANKS

# --- 1: a long absence is not a new one when a planet wakes ----------------------------------------------------------------

## His planet town sleeps, he left `gone` ticks ago, and now the planet wakes. -> [universe, that planet's sim]
static func _woken_without_him(gone: int) -> Array:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	Rest.put_to_sleep(u, to)
	Empty._offline(u)
	u.home.relations.cols[Relations.K_OFF_SINCE] = u.home.tick - gone
	Rest.wake(u, to)
	return [u, u.bodies[to]]

func test_second_gone_for_long_is_sheltered_at_once(t) -> void:
	var g := _woken_without_him(GRACE + 5000)
	var u = g[0]
	var s = g[1]
	t.check(u.home.away(0), "setup: home shelters him")
	t.check(s.away(0) and s.relations.shielded(0, s.tick) and s.raids.colony_offline_reduced(0, s.tick),
		"the planet does too, at once: %s, raids %s" % [s.away(0), s.raids.colony_offline_reduced(0, s.tick)])
	var v = Apart._again(t, u, "woken without him")
	for w in [u, v]:
		Z._steps(w, 5)
	t.check(F._hash(v) == F._hash(u), "the same game after the load")

func test_second_gone_for_a_moment_waits_the_rest(t) -> void:
	var g := _woken_without_him(4000)
	var s = g[1]
	t.check(not g[0].home.away(0) and not s.away(0) and not s.raids.colony_offline_reduced(0, s.tick), "4000 ticks: no shelter yet")
	t.check(s.away_from(0) - s.tick == GRACE - 4000, "%d ticks to go, not %d" % [GRACE - 4000, s.away_from(0) - s.tick])

# --- 2: Hard, a town destroyed on another planet -------------------------------------------------------------------------------

## Players 0 and 1 have a town each on the planet, Hard, war is on; player 0's soldiers bring down the last of Sam's
## houses. -> [universe, planet, Sam's old colony]
static func _sam_falls(t) -> Array:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	Apart._sam_lands(t, u, to)
	Apart._hard(u)
	s.relations.pvp_setting = true
	s.relations.armed_at = 0
	s.relations.cols[Relations.K_N + Relations.K_PROT_UNTIL] = 0
	Trips._build(s, 1, "campfire")
	var c = s.players[1].colony
	c.stock.fill(0)
	c.stock[PLANKS] = 200
	for b in c.buildings.duplicate():
		if b.kind != "crate":
			s._rel_siege_fall(0, s.players[1], b)
	t.check(s.relations.eliminated(1) and s.relations.killer(1) == 0, "setup: Sam's town there has fallen")
	return [u, to, c]

func test_second_a_destroyed_planet_town_stays_gone(t) -> void:
	var g := _sam_falls(t)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var before: int = s.players[0].colony.stock_total()
	var homes: int = u.population(1, 0)
	s._rel_restarts()
	t.check(s.players[1].colony == null and u.population(1, to) == -1, "nobody founds it again for free: %d people" % u.population(1, to))
	t.check(s.players[0].colony.stock_total() > before, "the winner has his loot: %d, had %d" % [s.players[0].colony.stock_total(), before])
	t.check(A._said(s, "from the fallen colony of", 0) == 1 and A._said(s, "Your people make a fresh start", 1) == 0, "the news is true")
	t.check(A._said(s, "People from a ship can found a new one", 1) == 1, "and Sam reads what he can do")
	t.check(s.relations.cols[Relations.K_N + Relations.K_ON] == 0 and not s.players[1].defeated, "no town, no defeat that stays")
	t.check(u.population(1, 0) == homes and homes > 0, "home is not touched: %d" % u.population(1, 0))
	var v = Apart._again(t, u, "a town less")
	for w in [u, v]:
		Z._steps(w, 60)
		t.check(w.population(1, to) == -1, "still nobody: %d" % w.population(1, to))
	t.check(F._hash(v) == F._hash(u), "the same game after the load")
	Apart._sam_lands(t, u, to)
	t.check(s.players[1].colony != null and s.relations.protected(1, s.tick), "by ship he founds a new one, with its protection")
	Apart._again(t, u, "founded again")

func test_second_a_lost_planet_town_does_not_land_again(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	Apart._hard(u)
	Apart._all_dead(u.bodies[to])
	Apart._all_dead(u.home)
	for s in [u.bodies[to], u.home]:
		s.players[0].defeated = true
		s.players[0].lost_at = s.tick - DAY - 5
	var there = u.bodies[to].players[0].colony
	var here = u.home.players[0].colony
	u.bodies[to]._lost_pass()
	u.home._lost_pass()
	t.check(u.bodies[to].players[0].colony == there and u.population(0, to) == 0, "the planet: the dead town stays: %d people" % u.population(0, to))
	t.check(u.home.players[0].colony != here and u.population(0, 0) > 0, "home: his people landed again: %d" % u.population(0, 0))
	Z._steps(u, 60)
	t.check(not u.bodies[to].players[0].defeated, "home lives again, so he is not lost over there either")

# --- 3: goods carried away are not what a town uses -----------------------------------------------------------------------------

## Two sunrises with `what` between them. -> what the town of player 0 uses, brings in and grows by in a day, times K
static func _a_day(u, s, what: Callable) -> Dictionary:
	var d = Books.Diary.new()
	s.day_time = 0
	d.note(s)
	what.call()
	s.day += 1
	d.note(s)
	return Books._town_of(Books.open(s, d), 0)

func test_second_carried_goods_are_not_daily_use(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var s = u.bodies[g[1]]
	var c = s.players[0].colony
	c.stock[PLANKS] += 60
	if c.cit != null:
		c.cit.deposit(0, PLANKS, 60)
	var said := {}
	for e in [["a ship", func(): Manifest.lift(s, 0, {"goods": [[PLANKS, 10]]}, {})], ["thieves", func(): c.stock_take(PLANKS, 10)],
			["a sale", func(): c.hand_out(PLANKS, 10) if c.has_method("hand_out") else c.withdraw(PLANKS, 10)]]:
		var had: int = c.stock[PLANKS]
		var town := _a_day(u, s, e[1])
		said[e[0]] = town.use[PLANKS]
		t.check(c.stock[PLANKS] == had - 10 and int(town.use[PLANKS]) == 0, "%s took 10 (%d left): %d a day" % [e[0], c.stock[PLANKS], int(town.use[PLANKS]) / Books.K])
	var used := _a_day(u, s, func(): c.stock[PLANKS] -= 10)
	t.check(int(used.use[PLANKS]) == 10 * Books.K, "ten burnt at home are used: %d" % (int(used.use[PLANKS]) / Books.K))
	var both := _a_day(u, s, func(): c.stock[PLANKS] -= 10; c.deposit_goods(PLANKS, 10))
	t.check(int(both.use[PLANKS]) == 10 * Books.K, "and ten brought in do not hide them: %d" % (int(both.use[PLANKS]) / Books.K))

func test_second_people_by_ship_are_not_daily_growth(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var s = u.bodies[g[1]]
	var load_ := {}
	t.check(Manifest.lift(u.home, 0, {"people": Apart._crew(u, 0, 2)}, load_) == "" and load_.people.size() == 2, "setup: two aboard")
	var at: Vector2i = u.good_spots(g[1], 0)[0]
	var why := [""]
	var town := _a_day(u, s, func(): why[0] = Manifest.put(s, 0, load_, at))
	t.check(why[0] == "" and u.population(0, g[1]) == 4, "setup: they came down there (%s): %d" % [why[0], u.population(0, g[1])])
	t.check(int(town.grow) == 0, "two came by ship once, not two every day: %d" % (int(town.grow) / Books.K))

## A town of families, where only the public share of the goods may leave, on a world that is not the home planet. `sleeps` =
## it is written down and read back, which needs a world as it is made.
static func _family_town(sleeps := false):
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = was
	s.step()                                # its families land
	if not sleeps:
		s.world.gen.params = {"stand_in": 1}    # World.is_home() asks only whether there are any
	return s

static func _moved(c, r: int) -> int:
	var m = c.get("moved")
	return 0 if m == null else int(m.get(r, 0))

## What could not be paid was never carried away, however often a line tries.
func test_second_a_payment_that_fails_moves_nothing(t) -> void:
	var stone := Defs.Res.STONE
	var fuel := Defs.Res.FUEL
	var s = _family_town()
	var c = s.players[0].colony
	for r in [PLANKS, stone, fuel]:
		c.stock[r] += 5
		c.cit.deposit(0, r, 5)
	c.stock[stone] += 6
	c.cit.hh.add_claim(c.cit.household_ids()[0], stone, 6)
	var had: Array = c.stock.duplicate()
	var want: int = c.cit.public_stock(stone) + 3
	t.check(not s.world.is_home() and Cargo.stock_free(c, stone) >= want and c.cit.check_ledger() == "", "setup: %d stones, %d asked, %d public: '%s'" % [
		Cargo.stock_free(c, stone), want, c.cit.public_stock(stone), c.cit.check_ledger()])
	for i in 3:
		t.check(not Cargo.pay(s, 0, [[PLANKS, 2], [stone, want]], 1), "the families' stones do not leave")
	t.check(c.stock == had and c.cit.check_ledger() == "", "all is back in stock and public: '%s'" % c.cit.check_ledger())
	t.check(_moved(c, PLANKS) == 0 and _moved(c, stone) == 0, "nothing was carried away: %d planks, %d stones" % [_moved(c, PLANKS), _moved(c, stone)])
	if s.transport == null:
		s.transport = Transport.new()
	Deals.new()._go(s, 0, {"d": {"parties": [{"pid": 0}, {"pid": 0}]}, "legs": [{"fuel": 2}, {"fuel": 1000000}]})
	t.check(c.stock == had and s.transport.burned == 0 and c.cit.check_ledger() == "", "the plane that never leaves: its fuel is public again: '%s'" % c.cit.check_ledger())
	t.check(_moved(c, fuel) == 0, "and was not carried away: %d" % _moved(c, fuel))
	t.check(Cargo.pay(s, 0, [[PLANKS, 2]], 1) and _moved(c, PLANKS) == 2, "what is paid is: %d" % _moved(c, PLANKS))

## What was carried since the last sunrise is in the save, whoever looks first.
func test_second_carried_goods_are_saved(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	Z._steps(u, 3)
	s.players[0].colony.deposit_goods(PLANKS, 7)
	u.apply_due()                         # in the game goods only move in a tick or a turn's orders: both end in the diary's look
	var v = Apart._again(t, u, "goods came in since sunrise")
	t.check(not u.awake_rows[to].diary._out.is_empty() and v.awake_rows[to].diary._out == u.awake_rows[to].diary._out, "the goods are in the save")
	for w in [u, v]:
		w.bodies[to].players[0].colony.stock_take(PLANKS, 5)
		Z._steps(w, 3)
	t.check(F._hash(v) == F._hash(u), "the same game after the load")
	var d = Books.Diary.new()
	d.from_save({"day": 3, "rows": {"0": [[3, 2] + Defs.zeros() + Defs.zeros() + [0]]}})
	t.check(d.rows(0).size() == 1 and not d.to_save().has("out"), "a diary from before this rule is read as it was")

## His town on a planet is gone and he founds a new one: the days of the old town are not the new one's.
func test_second_the_diary_forgets_a_town_that_is_gone(t) -> void:
	var g := Z._away(true)
	var s = g[0].bodies[g[1]]
	var c = s.players[0].colony
	var d = Books.Diary.new()
	s.day_time = 0
	d.note(s)
	c.deposit_goods(PLANKS, 5)
	d.note(s)
	s.day += 1
	d.note(s)
	t.check(d.rows(0).size() == 2, "setup: two sunrises of the old town: %d" % d.rows(0).size())
	s.players[0].colony = null
	s.day += 1
	d.note(s)
	t.check(d.rows(0).is_empty() and not d.to_save().has("out"), "no town, no rows: %d" % d.rows(0).size())
	s.players[0].colony = c
	s.day += 1
	d.note(s)
	t.check(d.rows(0).size() == 1, "the next town starts its own: %d" % d.rows(0).size())

# --- 4: the number of a save ------------------------------------------------------------------------------------------------------

func _numbered(t, u, what: String) -> void:
	var sp: bool = u.to_dict().has("space")
	var v: int = SaveSystem.save_version_for(u)
	t.check((v == SaveSystem.SPACE_SAVE_VERSION) == sp, "%s: save version %d, space in it: %s" % [what, v, sp])

func test_second_every_save_with_space_says_so(t) -> void:
	var g := F._game()
	var u = g[0]
	var to: int = g[2]
	_numbered(t, u, "nobody has left")
	t.check(not u.to_dict().has("space"), "setup: an old save as ever")
	u.send(0, Commands.space_load(0, g[1], {"hero": true}))
	_numbered(t, u, "the first order waits")
	u = F._game()[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true, "people": F._people(u, 2), "goods": [[Defs.Res.BREAD, 60]]}))
	_numbered(t, u, "aboard")
	var at: Vector2i = u.good_spots(to, 0)[0]
	F._do(u, Commands.space_launch(0, g[1], to, at.x, at.y))
	t.check(not u.has_away() and u.to_dict().has("space"), "setup: the first ship is on its way")
	_numbered(t, u, "in flight")
	F._arrive(u, 1)
	_numbered(t, u, "landed")
	g = Z._away()
	Rest.put_to_sleep(g[0], g[1])
	t.check(not g[0].has_away() and g[0].to_dict().has("space"), "setup: the last planet sleeps")
	_numbered(t, g[0], "asleep")

# --- 5: commands of the host -------------------------------------------------------------------------------------------------------

## The world's own commands run as player 0, who may have no town here: every one of them must still do its work.
func test_second_host_commands_need_no_town(t) -> void:
	var missing: Array = Commands.SCOPE.keys().filter(func(ty): return Commands.SCOPE[ty] != Commands.PLAYER and not ty in Sim.NO_COLONY_OK)
	t.check(missing.is_empty(), "these do nothing when player 0 has no town: %s" % [missing])

func test_second_towns_go_home_without_a_town_of_the_host(t) -> void:
	var w := Held._fallen(t, 1)
	var s = w[0]
	if s == null:
		return
	Held._do(s, "keep", w[2])
	s.add_player("Bob", "", 1)
	s.held_towns.rows[w[2]].pid = 1
	s.players[1].present = false
	s._enter_player(s.players[1])
	s.players[0].colony = null
	s._apply({"type": "towns_home", "tick": 0, "pid": 1, "by": -1})
	t.check(not s.held_towns.has_state(), "Bob is banned: the town he held goes home")

# --- 6: stored days ------------------------------------------------------------------------------------------------------------------

## The days stored in a town follow the calendar, also when that was set back while the planet slept.
func test_second_no_pay_day_in_the_future(t) -> void:
	for back in [0, 3]:
		var u = F._game()[0]
		var to: int = u.target()
		u.add_body(to, _family_town(true))
		u.join_in(to)
		var cit = u.bodies[to].players[0].colony.cit
		t.check(cit != null and cit.gov != null, "setup: a town of citizens")
		u.home.day += 5
		u.bodies[to].day = u.home.day
		cit.gov.pay_day = u.home.day
		Rest.put_to_sleep(u, to)
		u.naps[to].since -= 3 * DAY              # three days went by, and the calendar was set back by `back` of them
		u.home.day += 3 - back
		var today: int = u.home.day
		Rest.wake(u, to)
		var s = u.bodies[to]
		t.check(s.day == today and s.players[0].colony.cit.gov.pay_day == today,
			"set back by %d: today is %d, the last pay day %d" % [back, s.day, s.players[0].colony.cit.gov.pay_day])

# --- 7, 8: while you were away ------------------------------------------------------------------------------------------------------

## The planet slept through the end of his absence, he went again, and it woke without him. The old story is not told.
func test_second_an_old_absence_is_not_told_again(t) -> void:
	var g := Empty._slept_through()
	var u = g[0]
	var to: int = g[1]
	Empty._offline(u)
	Z._steps(u, 5)
	Rest.wake(u, to)
	var p = u.bodies[to].players[0]
	t.check(p.away.has("t0") and not p.away.has("t1") and (p.away.died as Dictionary).is_empty(), "a new absence, with nothing in it yet: %s" % [p.away])
	Empty._online(u)
	t.check(p.away.is_empty(), "he was gone for a moment: nothing to tell, %s" % [p.away])

func test_second_settlers_from_a_ship_came(t) -> void:
	var g := Z._away()
	var u = g[0]
	var s = u.bodies[g[1]]
	var load_ := {}
	t.check(Manifest.lift(u.home, 0, {"people": Apart._crew(u, 0, 2)}, load_) == "", "setup: two aboard")
	var at: Vector2i = u.good_spots(g[1], 0)[0]
	Empty._offline(u)
	var why := Manifest.put(s, 0, load_, at)
	t.check(why == "" and u.population(0, g[1]) == 4, "setup: they came down (%s): %d" % [why, u.population(0, g[1])])
	t.check(int(s.players[0].away.get("came", 0)) == 2, "moved in while he was away: %s" % [s.players[0].away])

# --- 9: a visitor without a town at night ----------------------------------------------------------------------------------------------

func test_second_a_visitor_cannot_sleep(t) -> void:
	var g := Apart._solo()
	var u = g[0]
	F._do(u, Commands.space_load(0, g[1], {"hero": true}))
	var at: Vector2i = u.good_spots(g[2], 0)[0]
	F._do(u, Commands.space_launch(0, g[1], g[2], at.x, at.y))
	F._arrive(u, 1)
	var s = u.bodies[g[2]]
	s.day_time = Defs.NIGHT_START
	t.check(s.colony == null and s.players[0].present and s.is_night(), "setup: a visitor at night")
	t.check(Sleep.sleep_hint(s) == "You have no town on this planet, so you can't sleep here.", "why not: " + Sleep.sleep_hint(s))

# --- 10: who is where, every tick ------------------------------------------------------------------------------------------------------

## The rule of Universe._sync_afar, asked the long way: does a town of his live on another planet than `id`? Only Hard asks.
static func _kept_on(u, id: int) -> Dictionary:
	var out := {}
	if u.home.difficulty != Defs.Difficulty.HARD:
		return out
	for pid in u.home.players.size():
		var towns: Array = u.planets_of(pid).filter(func(i): return u.population(pid, i) > 0)
		if towns.any(func(i): return i != id):
			out[pid] = true
		elif id != 0 and u.home.players.size() > 1 and u.home.players[pid].colony != null:
			out[pid] = false
	return out

static func _dies_out(s, pid: int) -> void:
	for a in s.players[pid].colony.agents.duplicate():
		s.players[pid].colony._kill(a, "a test")

## Every awake planet knows it, and is told only when something changed.
func _knows(t, u, what: String) -> void:
	u._sync_afar()
	for id in u.ids:
		var want := _kept_on(u, id)
		t.check(u.bodies[id].kept == want, "%s: planet %d has %s, not %s" % [what, id, want, u.bodies[id].kept])
	var was: Array = u.ids.map(func(id): return [u.bodies[id].kept, u.bodies[id].afar])
	u._sync_afar()
	for i in u.ids.size():
		var s = u.bodies[u.ids[i]]
		t.check(is_same(s.kept, was[i][0]) and is_same(s.afar, was[i][1]), "%s: nothing changed, so planet %d is left alone" % [what, u.ids[i]])

func test_second_who_lives_where_on_hard(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	_knows(t, u, "not Hard")
	t.check(u.home.kept.is_empty() and u.bodies[to].kept.is_empty(), "not Hard: nobody asks")
	Apart._hard(u)
	_knows(t, u, "Hard, both towns live")
	t.check(u.home.kept == {0: true} and u.bodies[to].kept.get(0) == true and u.bodies[to].kept.get(1) == true, "setup: his two towns, Sam's one")
	_dies_out(u.home, 1)
	_knows(t, u, "Sam's town is empty")
	_dies_out(u.bodies[to], 0)
	_knows(t, u, "his town there is empty")
	t.check(u.home.kept.is_empty() and u.bodies[to].kept == {0: true, 1: false}, "home lives, Sam waits: %s, %s" % [u.home.kept, u.bodies[to].kept])
	_dies_out(u.home, 0)
	_knows(t, u, "both are empty")
	u.home.players[0].colony = null
	_knows(t, u, "and home's is gone")
	t.check(not u.bodies[to].kept.has(0), "nothing to wait for: %s" % [u.bodies[to].kept])
	g = Z._away()
	u = g[0]
	to = g[1]
	Apart._hard(u)
	Rest.put_to_sleep(u, to)
	_knows(t, u, "it sleeps")
	t.check(u.home.kept == {0: true}, "a town asleep lives: %s" % [u.home.kept])
	var v = Apart._again(t, u, "asleep, on Hard")
	_knows(t, v, "a machine that has just loaded it")
	u.naps[100] = u.naps[to].duplicate(true)
	u.naps[to].books.towns[0].pop = Books.K - 1
	_knows(t, u, "one of two asleep dies out")
	u.naps[100].books.towns[0].pop = 0
	_knows(t, u, "the other one too")
	t.check(u.home.kept.is_empty(), "nobody lives out there: %s" % [u.home.kept])
	u.naps.erase(100)
	u.naps[to].books.towns[0].pop = 2 * Books.K
	Rest.wake(u, to)
	_knows(t, u, "it wakes")
	Empty._offline(u)
	_knows(t, u, "he goes offline")
	Apart._hard(u)
	for id in u.ids:
		u.bodies[id].difficulty = Defs.Difficulty.CHILL
	_knows(t, u, "Hard is over")
	t.check(u.home.kept.is_empty(), "and nobody asks any more")

## Six players, five planets asleep. Printed for whoever reads the log (one call; a tick makes two); how long it takes is no check.
func test_second_who_is_where_costs(t) -> void:
	var g := Z._away()
	var u = g[0]
	for n in ["Ann", "Ben", "Cat", "Dan"]:
		u.home.add_player(n, "", 2)
	Z._steps(u, 2)
	Rest.put_to_sleep(u, g[1])
	for i in 4:
		u.naps[100 + i] = u.naps[g[1]].duplicate(true)
	for hard in [false, true]:
		if hard:
			Apart._hard(u)
		u._sync_afar()
		var t0 := Time.get_ticks_usec()
		for i in 5000:
			u._sync_afar()
		print("AFAR players=%d asleep=%d awake=%d hard=%s ns_per_call=%d" % [u.home.players.size(), u.naps.size(), u.ids.size(), hard, (Time.get_ticks_usec() - t0) / 5])
	t.check(u.home.players.size() == 6 and u.naps.size() == 5 and u.home.kept.get(0, false), "six players, five planets asleep, and he has a town there")

# --- The joined v0.3.1: offers, bans and an opened world on every planet ------------------------------------------------------

## Player `from` offers player `to` something here, and peace too; both wait for the answer. -> the deal
static func _offers(s, from: int, to: int) -> Dictionary:
	if s.deals == null:
		s.deals = Deals.new()
	var d := {"id": s.deals.next_id, "state": "waiting", "made": s.tick, "at": s.tick, "until": s.tick + 5000, "letter": 0,
		"prev": 0, "next": 0, "mode": 0, "route": "", "pts": [], "parties": []}
	for pid in [from, to]:
		d.parties.append({"pid": pid, "res": PLANKS, "n": 1, "map": false, "goods": "none", "letter": 0, "got": -1})
	s.deals.next_id += 1
	s.deals.deals.append(d)
	s.deals._reschedule()
	var h = s if s.relations.lead == null else s.relations.lead   # (peace is between two players: home keeps every pact)
	var r = h.relations
	if r.pacts.is_empty():
		r.pacts.resize(Relations.PAIRS * Relations.S_N)
		r.pacts.fill(0)
	r._offer_set(from, to, Relations.PACT_PEACE, h.tick + 5000)
	r._pact_derive()
	return d

## [is the deal open, does the offer of peace stand]
static func _stand(s, d: Dictionary, from: int, to: int) -> Array:
	return [Deals.is_open(s.deals.deal(int(d.id))), s.relations.offer_of(from, to) != 0]

## In the game, but his hero stands on another planet: the clock of an offer made to him runs on, also after a load.
func test_second_an_offer_from_afar_after_a_load(t) -> void:
	var g := Z._away()
	var u = g[0]
	Apart._sam_lands(t, u, g[1])
	var s = u.bodies[g[1]]
	var d := _offers(s, 1, 0)
	t.check(not s.players[0].present and u.online(0), "setup: he is in the game, his hero is at home")
	t.check(_stand(s, d, 1, 0) == [true, true], "setup: both offers wait %s" % [_stand(s, d, 1, 0)])
	var v = Apart._again(t, u, "offers from afar")
	var e: Dictionary = v.bodies[g[1]].deals.deal(int(d.id))
	t.check(int(e.until) == int(d.until) and not Deals.rests(e), "the same clock: until %d, not %d" % [int(d.until), int(e.until)])
	for w in [u, v]:
		Z._steps(w, 5)
	t.check(F._hash(v) == F._hash(u), "the same game after the load")
	# (offline, the clock stands still, as it did)
	Empty._offline(u)
	t.check(Deals.rests(s.deals.deal(int(d.id))) and s.relations.offer_rests(1, 0), "offline: both rest")
	v = Apart._again(t, u, "offers, offline")
	t.check(int(v.bodies[g[1]].deals.deal(int(d.id)).until) == int(s.deals.deal(int(d.id)).until), "and rest as long after a load")

## A ban ends the offers to and from him at home and on a planet that is awake.
func test_second_a_ban_ends_the_offers_everywhere(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	Apart._sam_lands(t, u, to)
	var at_home := _offers(u.home, 1, 0)
	var there := _offers(u.bodies[to], 0, 1)
	F._do(u, Commands.player_banned(0, 1), -1)
	t.check(_stand(u.home, at_home, 1, 0) == [false, false], "at home %s" % [_stand(u.home, at_home, 1, 0)])
	t.check(_stand(u.bodies[to], there, 0, 1) == [false, false], "on the other planet %s" % [_stand(u.bodies[to], there, 0, 1)])

## Only coming and going changes who is in the game: a ban does not say so by itself (his hero is on another planet).
func test_second_a_ban_is_no_going_offline(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var row: Array = u.away[0].duplicate()
	t.check(u.where(0) == g[1] and u.online(0), "setup: his hero stands on the other planet")
	F._do(u, Commands.player_banned(0, 0), -1)
	F._do(u, Commands.world_opened(0, 1), -1)
	t.check(u.away[0] == row and u.online(0), "still where he was, still in the game: %s" % [u.away[0]])

## [does he count as away, are raids on his town the small ones of somebody offline]
static func _shelter(s) -> Array:
	return [s.away(0), s.raids.colony_offline_reduced(0, s.tick)]

## A saved world is opened again: who is not there is sheltered at once, on every planet.
func test_second_an_opened_world_shelters_everywhere(t) -> void:
	var g := Z._away()
	var u = g[0]
	var s = u.bodies[g[1]]
	Empty._offline(u)
	t.check(_shelter(u.home) == [false, false] and _shelter(s) == [false, false], "setup: he left just now")
	F._do(u, Commands.world_opened(0, 1), -1)
	t.check(_shelter(u.home) == [true, true], "at home %s" % [_shelter(u.home)])
	t.check(_shelter(s) == [true, true], "on the other planet %s" % [_shelter(s)])
	var v = Apart._again(t, u, "opened")
	for w in [u, v]:
		Z._steps(w, 5)
	t.check(F._hash(v) == F._hash(u), "the same on both")

## The same with a planet that slept through it: it wakes with the shelter home has.
func test_second_an_opened_world_shelters_a_sleeping_planet(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	Rest.put_to_sleep(u, to)
	Empty._offline(u)
	F._do(u, Commands.world_opened(0, 1), -1)
	t.check(u.asleep(to) and u.home.away(0), "setup: asleep, home shelters him")
	Rest.wake(u, to)
	var s = u.bodies[to]
	t.check(_shelter(s) == [true, true], "so does the planet, at once: %s" % [_shelter(s)])
	var v = Apart._again(t, u, "woken after the opening")
	for w in [u, v]:
		Z._steps(w, 5)
	t.check(F._hash(v) == F._hash(u), "the same on both")

## On a planet that sleeps they end when it wakes.
func test_second_a_ban_reaches_a_sleeping_planet(t) -> void:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	Apart._sam_lands(t, u, to)
	var there := _offers(u.bodies[to], 0, 1)
	t.check(_stand(u.bodies[to], there, 0, 1) == [true, true], "setup: offers there")
	Rest.put_to_sleep(u, to)
	F._do(u, Commands.player_banned(0, 1), -1)
	F._do(u, Commands.towns_home(0, 1), -1)      # (the session sends both)
	t.check(u.asleep(to), "nobody wakes for it")
	var v = Apart._again(t, u, "banned while it slept")
	for w in [u, v]:
		Rest.wake(w, to)
		t.check(_stand(w.bodies[to], there, 0, 1) == [false, false], "when it wakes %s" % [_stand(w.bodies[to], there, 0, 1)])
		Z._steps(w, 5)
	t.check(F._hash(v) == F._hash(u), "the same on both")
