extends RefCounted
## BIO-LAND (lead-approved): a gen 2 landing needs Defs.LANDING_TEMPERATE_PCT % TEMPERATE in the
## LANDING_FOREST_RADIUS box round it (Sim.find_landing and Player.pick_landing's _land_site); gen 1 is unchanged.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

## Gen 1 hero positions of seeds 1-8 before BIO-LAND (tools/biomes_gen1_digest.gd "GEN1 landing", main and lane).
const GEN1_HEROES := [[175488, 1379456], [2009216, 1583488], [885632, 1022848], [3028352, 1246848],
	[517760, 1094016], [531840, 1444224], [1160320, 1038720], [1828480, 1000576]]

func _sim(gen: int, sd: int):
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = gen
	var s = Sim.new()
	s.new_game(sd)
	Sim.gen_new_worlds = was
	return s

func test_biomes_land_gen2_share(t) -> void:
	for sd in [1, 10]:
		var s = _sim(2, sd)
		var x: int = s.hero_x / Defs.SUB
		var y: int = s.hero_y / Defs.SUB
		var n: int = s.landing_temperate(x, y)
		print("BIOLAND seed %d landing (%d, %d) temperate %d/961 = %d%%" % [sd, x, y, n, n * 100 / 961])
		t.check(s.world.gen_ver == 2 and s.world.biome(x, y) == Biomes.B.TEMPERATE, "seed %d lands on TEMPERATE" % sd)
		t.check(n * 100 >= Defs.LANDING_TEMPERATE_PCT * 961, "seed %d landing box >= %d%% temperate (%d/961)" % [
			sd, Defs.LANDING_TEMPERATE_PCT, n])
		# MP joiner's site test round the same spot keeps the same rules
		var got: Array = Player._land_site(s, x, y)
		var p: Vector2i = got[0]
		t.check(p.x >= 0 and s.world.biome(p.x, p.y) == Biomes.B.TEMPERATE
			and Sim.land_share_ok(s.landing_temperate(p.x, p.y)), "seed %d _land_site passes temperate + share (%s)" % [sd, p])

func test_biomes_land_share_math(t) -> void:
	t.check(Sim.LAND_BOX_AREA == 961, "landing box is 31 x 31")
	var lo: int = (Defs.LANDING_TEMPERATE_PCT * 961 + 99) / 100     # smallest count that passes
	t.check(Sim.land_share_ok(lo) and not Sim.land_share_ok(lo - 1), "threshold edge at %d/961" % lo)

func test_biomes_land_gen1_unchanged(t) -> void:
	var moved := []
	for i in GEN1_HEROES.size():
		var s = _sim(1, i + 1)
		if s.hero_x != GEN1_HEROES[i][0] or s.hero_y != GEN1_HEROES[i][1]:
			moved.append(i + 1)
	t.check(moved.is_empty(), "gen 1 landings of seeds 1-8 unchanged (moved: %s)" % [moved])
