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
