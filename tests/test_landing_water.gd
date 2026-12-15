extends RefCounted
## v0.2.3 landing fix (outposts-design rule 11): gen 2 friends land on one sea. Player 0 starts by the largest
## sea (Player.land_point); a joiner lands on a sea some player already reaches (Player._land_water), else today's
## landing exactly (fallback). Gen 1 never changes. Same seed, same sites.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Climate = preload("res://sim/biomes/climate.gd")

const SEEDS := [1, 2, 3, 4]

func _sim(gen: int, sd: int):
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = gen
	var s = Sim.new()
	s.new_game(sd)
	Sim.gen_new_worlds = was
	return s

## Player 0's start: land_point either keeps today's first draw or returns a draw whose coast start (the one
## Sim._ocean_landing searches from first) has a node of the largest sea within LAND_WATER_FIRST_RINGS. The real
## home then reaches the largest sea on most seeds.
func test_landing_water_first_largest(t) -> void:
	var on_big := 0
	for sd: int in SEEDS:
		var first := Player.land_draw(Player.land_rng(sd, 0))
		var q := Player.land_point(sd, 0)
		var g = WorldGen.new(sd, 2, Climate.roll_start_set_wide(sd))
		var oc := Player._ocean_of(g)
		var big: int = oc[2]
		t.check(big >= 0, "seed %d: a largest sea exists" % sd)
		if q != first:
			var st: Array = g.coast_starts(q.x, q.y, 6, 900, 1280, 3)
			t.check(not st.is_empty() and Player._sea_near(oc, st[0].x, st[0].y, Player.LAND_WATER_FIRST_RINGS,
					{big: true}), "seed %d: a moved start is by the largest sea" % sd)
		var s = _sim(2, sd)
		var home: Vector2i = s.players[0].colony.home
		var b := Player._water_body(s, {}, home, Player.LAND_WATER_REACH)
		if b == big:
			on_big += 1
	print("  landing_water: player 0 home on the largest sea: %d/%d seeds" % [on_big, SEEDS.size()])
	t.check(on_big >= SEEDS.size() / 2, "player 0 lands by the largest sea on most seeds (%d/%d)" % [on_big, SEEDS.size()])

## A joiner lands on a sea player 0 reaches: when the water pass picks the site (mode "water"), the site's own sea
## is one an earlier home reaches, every older rule still holds, and it is the tile add_player lands on.
func test_landing_water_joiner_connected(t) -> void:
	var water := 0
	for sd: int in SEEDS:
		var s = _sim(2, sd)
		var h0: Vector2i = s.players[0].colony.home
		var b0 := Player._water_body(s, {}, h0, Player.LAND_WATER_REACH)
		var spot := Player.pick_landing(s, 1)
		var mode := Player.last_land_mode
		t.check(spot.x >= 0, "seed %d: the joiner lands" % sd)
		if mode != "water":
			t.check(Player.last_land_why != "" or b0 < 0, "seed %d: a fallback says why" % sd)
			continue
		water += 1
		var b1 := Player._water_body(s, {}, spot, Player.LAND_WATER_MAX_DIST)
		t.check(b1 >= 0 and (b1 == b0 or (b0 < 0 and b1 == int(Player._ocean_of(s.world.gen)[2]))),
				"seed %d: the joiner's sea (%d) is player 0's (%d)" % [sd, b1, b0])
		t.check(Player._land_near_v(spot.x, spot.y, [h0]) >= Player.LAND_PLAYER_GAP, "seed %d: the gap holds" % sd)
		t.check(s.world.gen.land_label(spot.x, spot.y) == s.world.gen.home_land, "seed %d: on home_land" % sd)
		var pl = s.add_player("P1", "Free Folk", 1)
		t.check(pl != null and pl.colony != null and Player._land_near_v(spot.x, spot.y, [pl.colony.home]) <= 6,
				"seed %d: add_player lands there" % sd)
	print("  landing_water: joiner by water pass on %d/%d seeds" % [water, SEEDS.size()])
	t.check(water >= 2, "the water pass places the joiner on most seeds (%d/%d)" % [water, SEEDS.size()])

## Fallback: a water pass that finds nothing (no tries) leaves today's landing exactly, says why, and still lands.
func test_landing_water_fallback(t) -> void:
	var s = _sim(2, SEEDS[0])
	Player.land_water_on = false
	var today := Player.pick_landing(s, 1)
	var today_mode := Player.last_land_mode
	Player.land_water_on = true
	Player.land_water_tries = 0
	var fb := Player.pick_landing(s, 1)
	var why := Player.last_land_why
	var mode := Player.last_land_mode
	Player.land_water_tries = Player.LAND_WATER_TRIES
	t.check(fb.x >= 0, "the fallback still lands")
	t.check(fb == today and mode == today_mode, "the fallback is today's landing (%s vs %s)" % [fb, today])
	t.check(why != "", "the fallback says why")

## Gen 1: no sea rule anywhere. The joiner's site and mode are the same with the water rule on or off.
func test_landing_water_gen1_unchanged(t) -> void:
	var s = _sim(1, SEEDS[1])
	Player.land_water_on = false
	var off := Player.pick_landing(s, 1)
	var off_mode := Player.last_land_mode
	Player.land_water_on = true
	var on := Player.pick_landing(s, 1)
	t.check(on == off and Player.last_land_mode == off_mode, "gen 1 joiner unchanged (%s vs %s)" % [on, off])
	t.check(Player.last_land_mode != "water", "gen 1 never runs the water pass")
	t.check(s.world.gen.gen_ver == 1, "gen 1 world")

## Determinism: two fresh worlds of one seed (sea cache cleared between) give the same start and joiner sites.
func test_landing_water_deterministic(t) -> void:
	var sd: int = SEEDS[2]
	var got: Array = []
	for r in 2:
		Player._ocean_cache.clear()
		Player._coast_cache.clear()
		var s = _sim(2, sd)
		var a := Player.pick_landing(s, 1)
		var pl = s.add_player("P1", "Free Folk", 1, a)
		var b := Player.pick_landing(s, 2)
		got.append([Player.land_point(sd, 0), s.players[0].colony.home, a, b, pl != null])
	t.check(got[0] == got[1], "same seed, same sites (%s vs %s)" % [got[0], got[1]])
