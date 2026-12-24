extends RefCounted
## Lane space-join: a town with nobody left. At home a landing party comes a day later (v0.3.1); on another planet people
## come only by ship: the town stays empty, costs nothing, sleeps, and can be settled again. And "While you were away"
## of a town whose planet slept is never longer than the player's own absence.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Rest = preload("res://sim/space/rest.gd")
const Books = preload("res://sim/space/books.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const AwayCard = preload("res://ui/away_card.gd")
const F = preload("res://tests/test_space_flights.gd")
const Z = preload("res://tests/test_space_rest.gd")
const Apart = preload("res://tests/test_space_apart.gd")
const Trips = preload("res://tests/test_space_trips.gd")
const A = preload("res://tests/test_away.gd")
const OrdersUi = preload("res://tests/test_space_orders_ui.gd")
const Rig = preload("res://tests/clicks_rig.gd")

const DAY := Defs.DAY_TICKS

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _town(u, id: int):
	return u.bodies[id].players[0].colony

## Everybody of player 0 on planet `id` is dead.
static func _empty(u, id: int) -> void:
	A._all_die(_town(u, id))

# --- Nobody lands on another planet by himself ---------------------------------------------------------------------------

func test_empty_only_home_gets_a_landing_party(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var s = u.bodies[to]
	var c = _town(u, to)
	var hc = _town(u, 0)
	t.check(u.home.world.is_home() and not s.world.is_home(), "a world knows if it is the home planet")
	_empty(u, to)
	_empty(u, 0)
	Z._steps(u, 31)
	t.check(c.relief == 0 and hc.relief > u.home.tick, "only home waits for its people: there %d, home %d" % [c.relief, hc.relief])
	hc.relief = u.home.tick + 60            # (a day of waiting, cut short)
	c.relief = s.tick + 60                  # a save from before this rule: it was counting already
	var v = Apart._again(t, u, "while home waits")
	for w in [u, v]:
		Z._steps(w, 120)
		t.check(_town(w, 0).agents.size() > 0 and A._said(w.home, A.LANDED, 0) == 1, "home has people again: %d" % _town(w, 0).agents.size())
		t.check(_town(w, to).agents.is_empty() and _town(w, to).relief == 0 and A._said(w.bodies[to], A.LANDED, 0) == 0,
			"nobody came to the planet: %d, wait %d" % [_town(w, to).agents.size(), _town(w, to).relief])
	t.check(F._hash(v) == F._hash(u), "the same game after the load")

func test_empty_town_on_a_planet_does_not_grow(t) -> void:
	var g := Z._away(true)
	var u = g[0]
	var to: int = g[1]
	var c = _town(u, to)
	Trips._build(u.bodies[to], 0, "shelter")
	c.hunger = 0
	t.check(c.housing_capacity() > c.population() and c.food_meals() > 0 and c.growth_rate() > 0, "setup: two people, beds and food: it grows (%d beds, rate %d)" % [c.housing_capacity(), c.growth_rate()])
	_empty(u, to)
	c.hunger = 0
	t.check(c.growth_rate() == 0, "nobody there: no settler walks in (rate %d)" % c.growth_rate())
	c.growth = c.growth_target() - 1        # the next one was nearly there
	Z._steps(u, 60)
	t.check(c.agents.is_empty(), "%d came by themselves" % c.agents.size())

func test_empty_town_sleeps_and_nothing_is_counted(t) -> void:
	for chartered in [false, true]:
		var what := "with a charter" if chartered else "without a charter"
		var g := Z._away()
		var u = g[0]
		var to: int = g[1]
		var s = u.bodies[to]
		if chartered:
			var why: String = Sandbox.charter(s)
			t.check(why == "" and Books.refusal(s) != "", "setup: signed (%s), and with people it stays awake" % why)
		_empty(u, to)
		t.check(Books.refusal(s) == "" and Rest.why_awake(u, to) == "", "%s: an empty town keeps nobody awake: '%s'" % [what, Rest.why_awake(u, to)])
		Z._steps(u, Rest.LOOK)
		t.check(u.asleep(to) and u.ids == [0], "%s: it sleeps, no tick is spent on it" % what)
		if not u.asleep(to):
			continue
		t.check(int(u.naps[to].books.towns[0].still) == 1, "%s: its totals stand still" % what)
		var had: Array = Array(_stock_asleep(u, to))
		u.naps[to].since -= 3 * DAY             # it has slept three days longer
		var v = Apart._again(t, u, what + ", asleep")
		for w in [u, v]:
			t.check(Rest.wake(w, to) == "", "%s: it wakes" % what)
			var c = _town(w, to)
			t.check(c.agents.is_empty() and Array(c.stock) == had, "%s: three days later the same goods and nobody there (%d)" % [what, c.agents.size()])
			t.check(w.news(0).is_empty() or (w.news(0)[0].goods.is_empty() and w.news(0)[0].came == 0 and w.news(0)[0].born == 0), "%s: nothing to tell: %s" % [what, w.news(0)])
			Z._steps(w, 31)
			t.check(c.agents.is_empty() and c.relief == 0, "%s: awake again: nobody comes" % what)
		t.check(F._hash(v) == F._hash(u), "%s: the same game after the load" % what)

## The goods of the sleeping town, read from its save.
static func _stock_asleep(u, to: int) -> PackedInt32Array:
	var got: Dictionary = Books.wake(u.naps[to].text, u.naps[to].books, 0)
	return PackedInt32Array(got.sim.players[0].colony.stock)

func test_empty_town_is_settled_again_by_ship(t) -> void:
	for asleep in [false, true]:
		var what := "asleep" if asleep else "awake"
		var g := Z._away()
		var u = g[0]
		var to: int = g[1]
		Trips._build(u.bodies[to], 0, "shelter")
		_empty(u, to)
		var blds: int = _town(u, to).buildings.size()
		if asleep:
			Z._steps(u, Rest.LOOK)
			t.check(u.asleep(to), "setup: the empty town sleeps")
		var pad := F._rocket(u)
		var crew: Array = F._people(u, 2)
		F._do(u, Commands.space_load(0, pad, {"people": crew, "goods": [[Defs.Res.BREAD, 20]]}))
		var at: Vector2i = u.good_spots(to, 0)[0]
		F._do(u, Commands.space_launch(0, pad, to, at.x, at.y))
		var id: int = int(u.fleet.rows.back().id)
		t.check(crew.size() == 2 and int(u.fleet.ship(id).to) == to, "%s: setup: a ship with %d people is on its way" % [what, crew.size()])
		if asleep:                              # the way is long: the planet wakes a minute before the ship is there
			u.fleet.ship(id).t1 = u.tick + Rest.SOON + 3
			Z._steps(u, 1)
			t.check(u.asleep(to), "setup: the ship is far away, the town sleeps on")
			Z._steps(u, 3)
			t.check(u.bodies.has(to) and u.population(0, to) == 0, "asleep: it wakes for the ship, still empty: %d" % u.population(0, to))
		F._arrive(u, id)
		t.check(u.bodies.has(to) and u.population(0, to) == 2, "%s: two people live there again: %d" % [what, u.population(0, to)])
		if not u.bodies.has(to):
			continue
		var c = _town(u, to)
		t.check(c.buildings.size() == blds, "%s: the same town: %d buildings of %d" % [what, c.buildings.size(), blds])
		Z._steps(u, 60)
		t.check(c.agents.size() == 2 and c.relief == 0 and A._said(u.bodies[to], A.LANDED, 0) == 0, "%s: nobody else came with them: %d" % [what, c.agents.size()])
		Apart._again(t, u, what + ", settled again")

# --- Words ---------------------------------------------------------------------------------------------------------------

func test_empty_words_are_true(t) -> void:
	t.check(SurvivalHud.ko_text(0) == "" and SurvivalHud.ko_text(60) == "Knocked out: back at base in 2 s", "a knock-out as before: " + SurvivalHud.ko_text(60))
	t.check(SurvivalHud.ko_text(1, true) == "Knocked out: waiting for new people at home", "nobody left anywhere: " + SurvivalHud.ko_text(1, true))
	var u = Z._away(true)[0]
	var s = u.bodies[u.target()]
	Apart._hard(u)
	Apart._all_dead(s)
	Apart._knock_out(s)
	Z._steps(u, 2)
	t.check(not SurvivalHud.ko_waits(s, 0), "home lives: he gets up there when the count is over")
	Apart._all_dead(u.home)
	Z._steps(u, 2)
	t.check(SurvivalHud.ko_waits(s, 0), "nobody at home either: he waits")

# --- While you were away -----------------------------------------------------------------------------------------------------

static func _days(b: Dictionary) -> int:
	return int(b.t1) - int(b.t0) if b.has("t1") else -1

static func _offline(u) -> void:
	F._do(u, Commands.player_offline(0, 0), -1)

static func _online(u) -> void:
	F._do(u, Commands.player_online(0, 0), -1)

## He was away for two days with his planet town awake, one settler died there, then the planet fell asleep. He came back
## after that, and nobody told the sleeping planet. -> [universe, planet]
static func _slept_through() -> Array:
	var g := Z._away()
	var u = g[0]
	var to: int = g[1]
	_offline(u)
	u.bodies[to].note_away(0, "died", 1, "hunger")
	for id in [0, to]:
		u.bodies[id].players[0].away.t0 -= 2 * DAY      # (two days, cut short)
	Rest.put_to_sleep(u, to)
	Z._steps(u, 5)
	_online(u)
	Z._steps(u, 5)
	return [u, to]

func test_empty_away_one_absence(t) -> void:
	var g := _slept_through()
	var u = g[0]
	t.check(Rest.wake(u, g[1]) == "", "it wakes")
	var h: Dictionary = u.home.players[0].away
	var b: Dictionary = u.bodies[g[1]].players[0].away
	t.check(_days(b) >= 2 * DAY and _days(b) <= _days(h) and b.died == {"hunger": 1}, "his absence is told on the planet too: %s, home %s" % [b, h])

func test_empty_away_two_absences_are_not_added_up(t) -> void:
	var g := _slept_through()
	var one = g[0]
	var to: int = g[1]
	_offline(one)                           # he leaves again; the planet wakes while he is out
	Z._steps(one, 5)
	var two = Apart._again(t, one, "out again")
	for u in [one, two]:
		t.check(Rest.wake(u, to) == "", "it wakes")
		Z._steps(u, 5)
		u.bodies[to].note_away(0, "born", 1, "")
		for id in [0, to]:
			u.bodies[id].players[0].away.t0 -= DAY     # (a day, cut short)
		_online(u)
		var h: Dictionary = u.home.players[0].away
		var b: Dictionary = u.bodies[to].players[0].away
		t.check(_days(h) >= DAY and _days(h) < 2 * DAY, "setup: home counts one day: %s" % h)
		t.check(_days(b) >= DAY and _days(b) <= _days(h), "the planet never counts more: %s, home %s" % [b, h])
		t.check(b.died == {} and int(b.born) == 1, "only what happened this time: %s" % b)
		t.check(AwayCard.text(u.bodies[to], 0).begins_with("1 day passed."), "the card: " + AwayCard.text(u.bodies[to], 0))
	t.check(str(one.bodies[to].players[0].away) == str(two.bodies[to].players[0].away) and F._hash(one) == F._hash(two), "the same after a load")

func test_empty_away_an_old_absence_is_not_told_as_the_last(t) -> void:
	var g := _slept_through()
	var u = g[0]
	var to: int = g[1]
	u.home.tick += DAY                      # (it has slept a day longer: not "since" back, no game starts before tick 0)
	_offline(u)
	u.home.players[0].away.t0 -= DAY * 3 / 4   # (three quarters of a day)
	_online(u)
	t.check(_days(u.home.players[0].away) < DAY and _days(u.home.players[0].away) > DAY / 2, "setup: the last absence: %s" % u.home.players[0].away)
	t.check(Rest.wake(u, to) == "", "it wakes while he is here")
	var b: Dictionary = u.bodies[to].players[0].away
	t.check(b.is_empty(), "the planet tells of an older, longer absence: %s" % b)

## Esc on the card of a planet that woke: the card goes, the pause menu stays shut.
func scene_test_empty_nap_card_esc(t) -> void:
	OrdersUi.new()._with_town(t, "nap_card/", _nap_esc)

func _nap_esc(t, m, _s, _pad: int) -> void:
	var card = m.space_ui.away
	card._show({"body": 0, "name": "Home", "tick": 1, "days": 2, "goods": [], "came": 0, "born": 0, "hungry_days": 0}, 0)
	t.check(card.is_open(), "the card is up")
	Rig.key(m, KEY_ESCAPE)
	t.check(not card.is_open() and not m.hud.menu_open(), "Esc: card %s, pause menu %s" % [card.is_open(), m.hud.menu_open()])

## Two cards say "While you were away": his own absence (the middle) and a planet that slept. Only one is up at a time.
func scene_test_empty_one_away_card_at_a_time(t) -> void:
	OrdersUi.new()._with_town(t, "one_card/", _one_card)

func _one_card(t, m, _s, _pad: int) -> void:
	var card = m.space_ui.away
	var own = m.hud_survival.away_card
	card._show({"body": 0, "name": "Home", "tick": 1, "days": 2, "goods": [], "came": 0, "born": 0, "hungry_days": 0}, 0)
	own.visible = true
	m.space_ui.refresh()
	t.check(own.visible and not card.is_open(), "both cards are up")
	own.visible = false
	m.space_ui.refresh()
	t.check(card.is_open() and card.line.text.contains("2 days"), "the planet's card does not come back after his own")
