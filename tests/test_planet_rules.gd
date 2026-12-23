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
