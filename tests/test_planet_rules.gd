extends RefCounted
## Lane planet-rules: what a planet's card says about its gravity, air, weather and plants is what happens there, and
## the home planet and every old world stay exactly as they are.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const World = preload("res://sim/world.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const Params = preload("res://sim/space/planet_params.gd")
const M = Biomes.Mod
const SUB := Defs.SUB

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _mods(gravity := 0, air := 0, weather := 0) -> int:
	return Biomes.mod_set(Biomes.mod_set(Biomes.mod_set(0, M.GRAVITY, gravity), M.AIR, air), M.WEATHER, weather)

## A made planet (gen 2, forest) with these mods and nobody on it.
static func _planet(mods: int, sd := 4242, more := {}) -> Sim:
	var p := Params.neutral(PackedByteArray([Biomes.B.TEMPERATE]))
	p.mods = mods
	var rules := {"difficulty": Defs.Difficulty.CHILL, "sandbox": false, "instant": false}
	rules.merge(more, true)
	var s = Sim.new()
	s.new_planet(sd, p, rules)
	return s

# --- One place that answers ------------------------------------------------------------------------------------------

func test_planet_rules_home_is_plain(t) -> void:
	for gen in [1, 2]:
		var s = Sim.new()
		s.new_game(4242, -1, -1, gen)
		t.check([s.pl_walk, s.pl_work, s.pl_air, s.pl_storm] == [100, 100, 0, 100], "gen %d home: plain on the sim" % gen)
		t.check([s.colony.pl_work, s.colony.pl_even, s.colony.pl_odd, s.colony.pl_diag]
			== [100, Defs.COLONIST_SPEED, Defs.COLONIST_SPEED, Defs.COLONIST_SPEED_DIAG], "gen %d home: plain in the colony" % gen)
		t.check(s.army.walk_pct == 100, "gen %d home: plain in the army" % gen)

func test_planet_rules_two_planets_never_mix(t) -> void:
	var low := _planet(_mods(PlanetRules.LOW, PlanetRules.TOXIC, PlanetRules.STORMY))
	var high := _planet(_mods(PlanetRules.HIGH, PlanetRules.THIN, PlanetRules.CALM))
	var home = Sim.new()
	home.new_game(4242)
	t.check([low.pl_walk, low.pl_work, low.pl_air, low.pl_storm, low.army.walk_pct] == [115, 85, 2, 200, 115], "low, toxic, stormy")
	t.check([high.pl_walk, high.pl_work, high.pl_air, high.pl_storm, high.army.walk_pct] == [85, 92, 1, 33, 85], "high, thin, calm")
	t.check([home.pl_walk, home.pl_work, home.pl_air, home.pl_storm, home.army.walk_pct] == [100, 100, 0, 100, 100], "home, made last, is plain")
	t.check(Colony.new(low.world, low.rng).pl_even == 27 and Colony.new(high.world, high.rng).pl_even == 20
		and Colony.new(home.world, home.rng).pl_even == 24, "each colony walks by its own planet")

# --- Gravity ---------------------------------------------------------------------------------------------------------

const AD = preload("res://sim/army/army_defs.gd")
const HeroPredict = preload("res://game/hero_predict.gd")

## A made planet with player 0 back on it, a town, and a flat dry field of 80 x 24 tiles. -> [sim, field's west tile]
static func _field(mods: int, more := {}) -> Array:
	var s := _planet(mods, 4242, more)
	var land := Vector2i(int(s.land_rules.x), int(s.land_rules.y))
	s.set_present(0, true)
	s._found_colony(s.players[0], land)
	s._enter_player(s.players[0])
	var w := Vector2i(posmod(land.x + 300, Defs.WORLD_W), land.y)
	for y in range(-12, 13):
		for x in range(-4, 81):
			s.world.set_tile(posmod(w.x + x, Defs.WORLD_W), w.y + y, Defs.Terrain.GRASS)
	_stand(s, w)
	s.hero_guard = 0
	s.hero_cold = 0
	s.storm_t = 0
	s.day_time = Defs.NIGHT_START / 2
	return [s, w]

static func _stand(s, p: Vector2i) -> void:
	s.hero_x = posmod(p.x, Defs.WORLD_W) * SUB + SUB / 2
	s.hero_y = p.y * SUB + SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y

## Ticks a colonist needs for n tiles from w, straight or slanted.
static func _walk_ticks(s, w: Vector2i, n: int, slant: bool) -> int:
	var c = s.colony
	var a: Dictionary = c._new_agent(w)
	a.x = w.x * SUB + SUB / 2
	a.y = w.y * SUB + SUB / 2
	a.cold = 0
	a.task = {"k": "wander", "mv": true}
	var path := []
	for i in range(n, 0, -1):
		path.append(Defs.tkey(posmod(w.x + i, Defs.WORLD_W), w.y + (i if slant else 0)))
	a.path = path
	var ticks := 0
	while not a.path.is_empty() and ticks < 5000:
		c._move(a)
		ticks += 1
	return ticks

func test_planet_rules_gravity_walk(t) -> void:
	var hero := {}
	var straight := {}
	var slant := {}
	var foot := {}
	var other := {}
	for g in 3:
		var r := _field(_mods(g))
		var s = r[0]
		s.move_dx = 1
		s.move_dy = 0
		for gait: String in ["walk", "sprint", "sneak"]:
			s.gait = gait
			var x0: int = s.hero_x
			s._move_hero()
			hero["%s%d" % [gait, g]] = s.hero_x - x0
		straight[g] = _walk_ticks(s, r[1], 40, false)
		slant[g] = _walk_ticks(s, r[1], 10, true)
		for k in AD.UNITS.size():
			var row: Dictionary = AD.UNITS[k]
			var u: int = s.army.alloc(k, 1, 0, 0)
			var walks: bool = int(row.mover) == AD.Mover.FOOT and (int(row.flags) & (AD.F_FIXED | AD.F_VEHICLE | AD.F_WHEELS)) == 0
			(foot if walks else other)["%s %d" % [row.id, g]] = s.army.spd[u]
			s.army.free_row(u)
	print("PLANETRULES walk hero=%s straight=%s slanted=%s soldier=%s" % [hero, straight, slant,
		[foot["militia 0"], foot["militia 1"], foot["militia 2"]]])
	t.check([hero.walk0, hero.sprint0, hero.sneak0] == [64, 96, 25], "plain: the hero's own speeds")
	t.check([hero.walk1, hero.sprint1, hero.sneak1] == [74, 110, 29], "low: the hero is 15%% faster in every gait")
	t.check([hero.walk2, hero.sprint2, hero.sneak2] == [54, 82, 21], "high: the hero is 15%% slower in every gait")
	t.check(straight[0] == 440 and slant[0] == 160, "plain: 11 ticks a tile and 16 slanted (%d, %d)" % [straight[0], slant[0]])
	for d: Dictionary in [straight, slant]:
		t.check(absi(d[0] * 100 / d[1] - 115) <= 2, "low: a colonist is about 15%% faster (%d%%)" % (d[0] * 100 / d[1]))
		t.check(absi(d[0] * 100 / d[2] - 85) <= 2, "high: a colonist is about 15%% slower (%d%%)" % (d[0] * 100 / d[2]))
	var bad := []
	for k: String in foot:
		var plain: int = foot[k.get_slice(" ", 0) + " 0"]
		var pct := [100, 115, 85][int(k.get_slice(" ", 1))] as int
		if absi(foot[k] * 100 - plain * pct) > 50:
			bad.append(k)
	t.check(bad.is_empty() and foot.size() >= 30, "soldiers on foot walk by the same numbers (%s)" % [bad])
	bad = other.keys().filter(func(k): return other[k] != other[k.get_slice(" ", 0) + " 0"])
	t.check(bad.is_empty() and other.size() >= 30, "wheels, tracks, ships, planes and turrets do not change (%s)" % [bad])

class FakeLine:
	var sim = null     # the home planet: not the one of the forecast
	var turn := 0
	func my_pending() -> Array:
		return []

## The hero drawn ahead of the lockstep turn walks exactly as the sim's hero will.
func test_planet_rules_gravity_forecast(t) -> void:
	for g in 3:
		var s = _field(_mods(g))[0]
		s.gait = "sprint"
		s.move_dx = 1
		s.move_dy = 1
		var f: Array = HeroPredict.new()._forecast(s, FakeLine.new(), 0, s.hero_x, s.hero_y, 1)
		var x0: int = s.hero_x
		var n := 0
		while s.hero_x != f[0] and n < 40:
			s._move_hero()
			n += 1
		t.check(n > 0 and n < 40 and s.hero_y == f[1], "gravity %d: the forecast lands on the sim's own step (%d ticks, %d SUB)" % [g, n, s.hero_x - x0])

# --- Air -------------------------------------------------------------------------------------------------------------

const Universe = preload("res://sim/space/universe.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Ships = preload("res://sim/space/ship.gd")
const Wire = preload("res://tests/test_space_wire.gd")
const FULL := Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS

## Work a colonist does in one tick of task k.
static func _work_of(s, k: String) -> int:
	var a: Dictionary = s.colony._new_agent(s.colony.home)
	a.task = {"k": k, "b": -1}
	a.work = 1000000
	s.colony._work(a)
	return 1000000 - int(a.work)

func test_planet_rules_air_work(t) -> void:
	var got := []
	var cut := []
	for air in 3:
		var r := _field(_mods(0, air))
		var s = r[0]
		var out := []
		for k: String in ["gather", "farm", "tend", "wupg", "haul"]:
			out.append(_work_of(s, k))
		got.append(out)
		s.world.set_tile(r[1].x + 1, r[1].y, Defs.Terrain.FOREST)
		cut.append([s.hero_work_need("cut", r[1] + Vector2i(1, 0)), s.hero_work_need("buck", r[1]), s.hero_work_need("take", r[1])])
	print("PLANETRULES work colonist=%s hero=%s" % [got, cut])
	for i in 4:
		t.check(got[0][i] > 0 and got[1][i] == got[0][i] * 92 / 100 and got[2][i] == got[0][i] * 85 / 100,
			"outdoor work is 8%% and 15%% slower (%d, %d, %d)" % [got[0][i], got[1][i], got[2][i]])
	t.check(got[0][4] == got[1][4] and got[0][4] == got[2][4], "other work is the same everywhere")
	for i in 3:
		t.check(cut[1][i] == cut[0][i] * 100 / 92 and cut[2][i] == cut[0][i] * 100 / 85, "the hero's own work too (%s)" % [cut])

## One tick of the acting hero's health, with the clock moving.
static func _breathe(s, n: int) -> void:
	for i in n:
		s.tick += 1
		s.hero_cold = 0
		s._tick_hero_health()

static func _said(s, what: String) -> int:
	return s.events.filter(func(e): return String(e).contains(what)).size()

func test_planet_rules_toxic_breath(t) -> void:
	var r := _field(_mods(0, PlanetRules.TOXIC))
	var s = r[0]
	t.check(s.hero_breath_pct() == -1, "a full breath shows no bar")
	var hp0: int = s.hero_hp
	_breathe(s, 210 * Defs.TICK_RATE - 8)
	t.check(_said(s, "toxic") == 0 and s.hero_breath_pct() in range(10, 16), "3.5 minutes: not told yet (%d%%)" % s.hero_breath_pct())
	_breathe(s, 16)
	t.check(_said(s, "30 seconds") == 1, "told when 30 seconds are left (%d)" % _said(s, "30 seconds"))
	_breathe(s, 28 * Defs.TICK_RATE)
	t.check(s.hero_air < FULL and s.hero_hp == hp0, "just before 4 minutes: nothing lost yet")
	_breathe(s, 3 * Defs.TICK_RATE)
	t.check(s.hero_air == FULL and s.hero_breath_pct() == 0, "4 minutes: no breath left (%d)" % s.hero_air)
	hp0 = s.hero_hp
	_breathe(s, PlanetRules.TOXIC_HURT_EVERY * 10)
	t.check(s.hero_hp == hp0 - 10 * PlanetRules.TOXIC_HURT, "then slow damage, no healing in between (%d to %d)" % [hp0, s.hero_hp])
	t.check(_said(s, "toxic") == 1, "one warning, not many")
	# home again
	_stand(s, s.colony.home)
	_breathe(s, 3 * Defs.TICK_RATE + 16)
	t.check(s.hero_air == 0, "near the crate the breath is back in about 3 seconds (%d)" % s.hero_air)
	# far too long: knocked out, said, and he starts again with a full breath
	_stand(s, r[1])
	s.hero_air = FULL
	s.hero_hp = 2
	_breathe(s, PlanetRules.TOXIC_HURT_EVERY + 1)
	t.check(s.hero_down > 0 and s.hero_air == 0 and _said(s, "knocked out by the toxic air") == 1, "knocked out by the toxic air")

func test_planet_rules_toxic_only_there(t) -> void:
	for air in [PlanetRules.GOOD, PlanetRules.THIN]:
		var s = _field(_mods(0, air))[0]
		_breathe(s, 600)
		t.check(s.hero_air == 0, "air %d: no breath used" % air)

## The breath is good within AIR_SAFE_R tiles of a finished building or of his own ship, not of someone else's.
func test_planet_rules_toxic_safe_places(t) -> void:
	var r := _field(_mods(0, PlanetRules.TOXIC))
	var s = r[0]
	var w: Vector2i = r[1]
	t.check(not s.hero_air_safe(), "the open field is not safe")
	s.air_ships = {1: [w]}
	t.check(not s.hero_air_safe(), "someone else's ship does not help")
	s.air_ships = {0: [w]}
	for d in [0, PlanetRules.AIR_SAFE_R, PlanetRules.AIR_SAFE_R + 1]:
		_stand(s, w + Vector2i(d, 0))
		t.check(s.hero_air_safe() == (d <= PlanetRules.AIR_SAFE_R), "%d tiles from his ship" % d)
	s.colony = null
	_stand(s, w)
	t.check(s.hero_air_safe(), "a visitor with no town has his ship")
	s.air_ships = {}
	t.check(not s.hero_air_safe(), "and nothing without it")

## Whole ticks of a toxic planet: the town's people are not hurt, and a hero who is not there is not touched.
func test_planet_rules_toxic_spares_the_rest(t) -> void:
	var out := []
	for air in [PlanetRules.GOOD, PlanetRules.TOXIC]:
		var s = _field(_mods(0, air))[0]
		s.hero_air = FULL if air == PlanetRules.TOXIC else 0
		s.set_present(0, false)
		var before := [s.players[0].hero.air, s.players[0].hero.hp]
		for i in 400:
			s.step()
		t.check([s.players[0].hero.air, s.players[0].hero.hp] == before, "air %d: an absent hero is left alone" % air)
		out.append(s.colony.agents.map(func(a): return a.get("hp", 0)))
	t.check(not out[0].is_empty() and out[0] == out[1], "colonists lose nothing to toxic air (%s, %s)" % out)

## A game with an open planet that the galaxy itself made toxic, and Sam living there. -> [universe, planet id]
static func _toxic_game() -> Array:
	var u = Wire._game()[0]
	for sys in 100:
		for id in u.gal().body_ids(sys):
			var b: Dictionary = u.gal().body(id)
			if id != 0 and bool(b.get("landable", false)) and Biomes.mod_get(b.params.mods, M.AIR) == PlanetRules.TOXIC:
				u.open_body(id)
				Wire._settle(u, id)
				return [u, id]
	return [u, -1]

## Two games are the same: every planet, and what is between them.
static func _alike(u, v) -> bool:
	return u.ids == v.ids and u.space_hash() == v.space_hash() \
		and u.ids.all(func(id): return u.bodies[id].state_hash() == v.bodies[id].state_hash())

func test_planet_rules_toxic_save_and_ship(t) -> void:
	var r := _toxic_game()
	var u = r[0]
	var id: int = r[1]
	t.check(id > 0, "the galaxy has a toxic planet to land on")
	if id < 0:
		return
	var s = u.bodies[id]
	t.check(s.pl_air == PlanetRules.TOXIC and u.home.pl_air == PlanetRules.GOOD, "toxic there, good at home")
	var far := Vector2i(posmod(s.players[1].colony.home.x + 60, Defs.WORLD_W), s.players[1].colony.home.y)
	for y in range(-9, 10):
		for x in range(-9, 10):
			s.world.set_tile(posmod(far.x + x, Defs.WORLD_W), far.y + y, Defs.Terrain.GRASS)
	s._enter_player(s.players[1])
	_stand(s, far)
	s._enter_player(s.players[0])
	for i in 120:
		u.step()
	var used: int = s.players[1].hero.air
	t.check(used == 120 / PlanetRules.TOXIC_EVERY * PlanetRules.TOXIC_AIR, "his breath goes down there (%d)" % used)
	var back: Array = Wire._reload(u)
	t.check(back[0] == "", "it loads (%s)" % [back[0]])
	var v = back[1]
	t.check(v.bodies[id].players[1].hero.air == used and v.bodies[id].pl_air == PlanetRules.TOXIC, "the used breath is in the save")
	t.check(_alike(u, v), "same hash after loading in toxic air")
	# his ship lands next to him, in both games: the air comes back, on the same tick
	for g in [u, v]:
		var ship: int = g.fleet.add(1, 0, id, g.home.tick)
		g.fleet.ship(ship).at = [far.x, far.y]
	for i in 40:
		u.step()
		v.step()
	t.check(u.bodies[id].players[1].hero.air == 0, "back to a full breath at his ship (%d)" % u.bodies[id].players[1].hero.air)
	t.check(_alike(u, v), "the loaded game plays on the same")
	print("PLANETRULES toxic digest=%d" % s.state_hash())

const GameTheme = preload("res://ui/game_theme.gd")

## The Breath bar (toxic air and swimming use the same one) never stands under the "Choose a goal" cards: beside Health,
## or just above it while the cards are on that spot.
func scene_test_planet_rules_breath_bar_clear_of_goal_cards(t) -> void:
	var ui = load("res://tests/test_ui_left.gd").new()
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in ui.SIZES:
		var m = ui._main_at(t, vp)
		m.hud_survival.close_help()
		m.get_node("Alerts").poll()
		var goals = m.get_node("GoalCards")
		var s = m.sim
		var k := float(GameTheme.scale_for(Vector2(vp)))
		var bar: Control = m.hud_survival.breath_bar
		for tile in [Defs.Terrain.GRASS, Defs.Terrain.WATER]:
			var what := "%s, %s" % [vp, "swimming" if tile == Defs.Terrain.WATER else "toxic air"]
			s.world.set_tile(s.hero_x >> 8, s.hero_y >> 8, tile)
			s.hero_air = FULL / 2
			ui._scaled(m)          # the window's scale, not the small test root's (every new panel guesses from the root)
			ui._settle(m, [goals.root])
			goals.refresh()
			ui._scaled(m)
			ui._settle(m, [goals.root])
			t.check(GameTheme.ui_scale == int(k), "%s: drawn at the window's scale (%d, wanted %d)" % [what, GameTheme.ui_scale, int(k)])
			var r := bar.get_global_rect()
			var health: Rect2 = m.hud_survival.hp_bar.get_global_rect()
			var pack: Rect2 = m.hud_colony.pack_box.get_global_rect()
			print("PLANETRULES breath %s: bar %s, goals %s %s, health %s, pack %s" % [what, r, goals.shown, goals.placed, health, pack])
			t.check(goals.shown == "strip" and goals.placed.has_area(), "%s: the goal cards are open (%s)" % [what, goals.shown])
			t.check(bar.is_visible_in_tree() and ui._inside(r, vp), "%s: the bar %s shows, on screen" % [what, r])
			t.check(not r.intersects(goals.placed), "%s: the bar %s is clear of the goal cards %s" % [what, r, goals.placed])
			t.check(not r.intersects(health) and not (m.hud_colony.pack_box.is_visible_in_tree() and r.intersects(pack)),
				"%s: the bar %s is clear of Health %s and the pack %s" % [what, r, health, pack])
			goals._show("")
			ui._scaled(m)
			ui._settle(m, [goals.root])
			r = bar.get_global_rect()
			t.check(r == Rect2(vp.x * 0.5 - 222 * k, health.position.y, 85 * k, health.size.y),
				"%s: without the cards it is back beside Health (%s, %s)" % [what, r, health])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- Weather ---------------------------------------------------------------------------------------------------------

const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")

## Every weather system born in 40 epochs, by its birth (epoch, cell): the numbers Weather keeps for it.
static func _storms(s) -> Dictionary:
	var out := {}
	for e in range(10, 50):
		for c in WD.GEN_COLS * WD.GEN_ROWS:
			var row := PackedInt32Array()
			Weather._spawn(s, s.seed, e, c, 0, row)
			if not row.is_empty():
				out[Vector2i(e, c)] = row
	return out

func test_planet_rules_weather(t) -> void:
	var plain := _storms(_planet(_mods(), 4242, {"weather": true}))
	var calm := _storms(_planet(_mods(0, 0, PlanetRules.CALM), 4242, {"weather": true}))
	var stormy := _storms(_planet(_mods(0, 0, PlanetRules.STORMY), 4242, {"weather": true}))
	print("PLANETRULES storms plain=%d calm=%d stormy=%d" % [plain.size(), calm.size(), stormy.size()])
	t.check(plain.size() > 300, "enough storms to count (%d)" % plain.size())
	t.check(absi(calm.size() * 100 / plain.size() - 33) <= 5, "calm: about a third of the storms (%d of %d)" % [calm.size(), plain.size()])
	t.check(absi(stormy.size() * 100 / plain.size() - 200) <= 15, "stormy: about double (%d of %d)" % [stormy.size(), plain.size()])
	var other := calm.keys().filter(func(k): return calm[k] != plain.get(k)) + plain.keys().filter(func(k): return plain[k] != stormy.get(k))
	t.check(other.is_empty(), "the same storm is as long, as big and as strong everywhere (%d differ)" % other.size())

## Off (every new world today): the weather setting changes nothing at all.
func test_planet_rules_weather_off(t) -> void:
	var h := []
	for w in 3:
		var s := _planet(_mods(0, 0, w))
		t.check(not s.weather_on, "weather is off for new worlds")
		s.set_present(0, true)
		for i in 300:
			s.step()
		h.append([s.storm_t, s.storm_next, s.rng.state if "state" in s.rng else 0])
	t.check(h[0] == h[1] and h[0] == h[2], "with weather off all three are the same (%s)" % [h])

# --- The card --------------------------------------------------------------------------------------------------------

static func _card(p: Dictionary, weather := false, sun := false) -> Dictionary:
	var out := {}
	for l in Params.lines(p, weather, sun):
		out[l[0]] = l[1]
	return out

## The words on the card say what the numbers do: a word for each setting that changes something, none where nothing does.
func test_planet_rules_card_words(t) -> void:
	var p := Params.neutral(PackedByteArray([Biomes.B.TEMPERATE]))
	var words := {"Gravity": {}, "Air": {}, "Weather": {}}
	for v in 3:
		p.mods = _mods(v, v, v)
		var c := _card(p, true)
		var r = PlanetRules.of_mods(p.mods)
		for k: String in words:
			words[k][v] = c[k]
		t.check(c.Gravity.contains("faster") == (r.walk_pct > 100) and c.Gravity.contains("slower") == (r.walk_pct < 100),
			"gravity %d: \"%s\" is %d%%" % [v, c.Gravity, r.walk_pct])
		t.check(c.Air.contains("slower") == (r.work_pct < 100 and r.air == PlanetRules.THIN)
			and c.Air.contains("near your buildings") == (r.air == PlanetRules.TOXIC), "air %d: \"%s\"" % [v, c.Air])
		t.check(c.Weather.contains("few") == (r.storm_pct < 100) and c.Weather.contains("lots") == (r.storm_pct > 100),
			"weather %d: \"%s\" is %d%%" % [v, c.Weather, r.storm_pct])
	print("PLANETRULES card %s" % [words])

## "Colours: Unusual" exactly where the art draws the ground, the plants or the water in other colours than usual.
func test_planet_rules_card_colours(t) -> void:
	var bake = load("res://game/art/biome_bake.gd")
	var bad := []
	var unusual := 0
	for b in Biomes.COUNT:
		var p := Params.neutral(PackedByteArray([b]))
		var rec = bake.recipe_for(b)
		var n: Dictionary = rec.variants(b) if rec != null else {}
		if _card(p).Colours != ("None" if b == Biomes.B.BARREN else "Usual"):
			bad.append([b, 0, _card(p).Colours])
		for ch in 3:
			for v in range(1, Params.PAL_COUNT[ch]):
				p.pal[0] = v << (2 * ch)
				var drawn: bool = v < int(n.get(["foliage", "ground", "water"][ch], 1))
				var want := "None" if b == Biomes.B.BARREN else "Unusual" if drawn else "Usual"
				unusual += int(drawn)
				if _card(p).Colours != want:
					bad.append([b, p.pal[0], _card(p).Colours, n])
	print("PLANETRULES colours %d looks are unusual" % unusual)
	t.check(bad.is_empty() and unusual > 50, "the card says Unusual where the art has another look (%s)" % [bad])
	var two := Params.neutral(PackedByteArray([Biomes.B.TEMPERATE, Biomes.B.DESERT]))
	two.pal[1] = 1
	t.check(_card(two).Colours == "Unusual", "any of its grounds counts, not only the first")

func test_planet_rules_card_only_true_lines(t) -> void:
	var p := Params.neutral(PackedByteArray([Biomes.B.TEMPERATE]))
	p.mods = 0
	for f in Biomes.MOD_SHIFT.size():
		p.mods = Biomes.mod_set(p.mods, f, 1)
	var c := _card(p)
	t.check(not (c.has("Day") or c.has("Spin") or c.has("Weather") or c.has("Sun") or c.has("In the sky")),
		"nothing that is not so in a new world (%s)" % [c.keys()])
	c = _card(p, true, true)
	t.check(c.has("Weather") and c.has("Sun") and c.has("In the sky") and not c.has("Day") and not c.has("Spin"),
		"weather and sky once they are on (%s)" % [c.keys()])
	t.check(_card(Params.neutral(PackedByteArray([Biomes.B.BARREN]))).Plants == "Hardly any", "a barren world has a few trees")
	c = _card(Params.neutral(PackedByteArray()))
	t.check(c.Plants == "None" and not c.has("Gravity") and not c.has("Air"), "no ground: nothing about standing on it")
