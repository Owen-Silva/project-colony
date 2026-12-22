extends RefCounted
## Space: the first landing on an away planet (sim/space/landing.gd) and Sim.landing_report. Five kinds of planet get a
## spot with every must-have, the home planet keeps its landing, and a second run or a loaded save gives the same spots.
## The 249-planet table: tools/space_worldgen_probe.gd fair.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Player = preload("res://sim/player.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Landing = preload("res://sim/space/landing.gd")
const Params = preload("res://sim/space/planet_params.gd")
const T = Defs.Terrain
const B = Biomes.B

## [name, seed, biomes, warmth, moist, water]
const PLANETS := [
	["mild", 101, [B.TEMPERATE, B.AUTUMN, B.BLOSSOM], 0, 0, 0],
	["dry", 102, [B.DESERT, B.SAVANNA, B.BADLANDS], 1, -1, -1],
	["harsh only", 103, [B.VOLCANIC, B.BADLANDS], 2, -1, 0],
	["cold", 104, [B.TUNDRA, B.TAIGA], -2, 0, 0],
	["watery", 105, [B.CORAL, B.JUNGLE], 1, 1, 1],
	["barren", 106, [B.BARREN], 0, -1, -1],
]

static func _world(row: Array):
	var p := Params.neutral(PackedByteArray(row[2]))
	p.warmth = row[3]
	p.moist = row[4]
	p.water = row[5]
	return World.new(row[1], 2, PackedByteArray(), p)

static func _find(w) -> Dictionary:
	var p: Vector2i = Player.land_point(w.gen.seed, 0, w.gen)
	return Landing.find(w, p.x, p.y)

func _sim(sd: int):
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var s = Sim.new()
	s.new_game(sd)
	Sim.gen_new_worlds = was
	return s

## Tiles reached on foot, up to `want` (a plain walk, not the rule's own).
static func _room(w, at: Vector2i, want: int) -> int:
	var seen := {at: true}
	var q := [at]
	var i := 0
	while i < q.size() and q.size() < want:
		for o: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = q[i] + o
			if not seen.has(n):
				seen[n] = true
				if w.passable(n.x, n.y):
					q.append(n)
		i += 1
	return q.size()

func test_space_landing_musts(t) -> void:
	for row: Array in PLANETS:
		var w = _world(row)
		var s = Sim.new()
		s.world = w
		var f := _find(w)
		var c: Vector2i = f.spot
		print("  space_landing: %s %s" % [row[0], f])
		t.check(Landing.is_away(w.gen), "%s: an away planet" % row[0])
		t.check(c.x >= 0, "%s: a spot" % row[0])
		var clear := true
		for k in 25:
			clear = clear and w.passable(c.x + k % 5 - 2, c.y + k / 5 - 2)
		t.check(clear, "%s: clear ground" % row[0])
		var lab: int = w.gen.land_label(c.x, c.y)
		t.check(lab >= 0 and s._land_ring_same(w.gen, c, lab), "%s: the crate stays on this land" % row[0])
		t.check(_room(w, c, Defs.LANDING_MIN_AREA) >= Defs.LANDING_MIN_AREA, "%s: room to build" % row[0])
		var again := _find(_world(row))
		t.check(again == f, "%s: a second run gives the same (%s)" % [row[0], again])
		t.check(_find(w) == f, "%s: ... and so does a world with its chunks made" % row[0])
		var p: Vector2i = Player.land_point(row[1], 0, w.gen)
		t.check(s._ocean_landing(p.x, p.y, false) == c and w.gen.home_land == lab, "%s: the game lands there" % row[0])
		var r: Dictionary = Landing.report(s, c.x, c.y, null)
		t.check(r.ok and r.room >= Defs.LANDING_MIN_AREA and r.water == f.water and r.wood == f.wood, "%s: its report is ok: %s" % [row[0], r])

## The home planet's rule as it was before away planets had their own.
static func _home_rule(s, sx: int, sy: int) -> Vector2i:
	var g = s.world.gen
	var fb := Vector2i(-1, -1)
	for st in g.coast_starts(sx, sy, 6, 900, 1280, 3):
		var c: Vector2i = s.find_landing(st.x, st.y)
		var lab: int = g.land_label(c.x, c.y)
		if lab < 0 or lab != g.land_label(st.x, st.y) or not s._land_ring_same(g, c, lab):
			continue
		if fb.x < 0:
			fb = c
		var cd: int = g.coast_dist(c.x, c.y, 7)
		if cd >= 0 and cd <= 400:
			return c
	return fb if fb.x >= 0 else s.find_landing(sx, sy)

func test_space_landing_home_unchanged(t) -> void:
	for sd in range(1, 21):
		var s = Sim.new()
		s.world = World.new(sd, 2, Climate.roll_start_set_wide(sd))
		var p: Vector2i = Player.land_point(sd, 0, s.world.gen)
		t.check(not Landing.is_away(s.world.gen), "seed %d: the home planet" % sd)
		var want := _home_rule(s, p.x, p.y)
		var got: Vector2i = s._ocean_landing(p.x, p.y, false)
		t.check(got == want, "seed %d: the home landing is unchanged (%s, was %s)" % [sd, got, want])
	t.check(not Landing.is_away(World.new(5, 2).gen), "a save from before the wide roll is the home planet too")
	t.check(not Landing.is_away(World.new(5, 1).gen), "so is a first-generation world")
	var set_b := PackedByteArray([B.DESERT])
	t.check(Landing.is_away(World.new(5, 2, PackedByteArray(), Params.neutral(set_b)).gen), "a planet with neutral settings is away")

func test_space_landing_save(t) -> void:
	var s = _sim(5)
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	for row: Array in [PLANETS[1], PLANETS[5]]:
		var p: Dictionary = _world([row[0], s.seed] + row.slice(2)).planet_params()
		d["sim"]["biomes"] = p.biomes.hex_encode()
		d["sim"]["params"] = World.new(s.seed, 2, PackedByteArray(), p).gen.params_to_save()
		var a = Sim.new()
		var err := SaveSystem.from_json(JSON.stringify(d, "", true, true), a)
		var b = Sim.new()
		err += SaveSystem.from_json(SaveSystem.to_json(a, 1), b)
		t.check(err == "" and Landing.is_away(b.world.gen), "%s: it loads as an away planet (%s)" % [row[0], err])
		var f := _find(World.new(s.seed, 2, PackedByteArray(), p))
		t.check(_find(a.world) == f and _find(b.world) == f, "%s: a loaded save gives the same spot" % row[0])
		var h: int = a.state_hash()
		var ra: Dictionary = a.landing_report(f.spot.x, f.spot.y)
		t.check(ra == b.landing_report(f.spot.x, f.spot.y) and ra.why != "", "%s: ... and the same report %s" % [row[0], ra])
		t.check(a.state_hash() == h, "%s: a report changes nothing" % row[0])

func test_space_landing_report(t) -> void:
	var s = _sim(3)
	var home: Vector2i = s.players[0].colony.home
	var sea := home
	while s.world.tile(sea.x, sea.y) != T.WATER:
		sea.x = posmod(sea.x + 1, Defs.WORLD_W)
	var r: Dictionary = s.landing_report(sea.x, sea.y)
	t.check(not r.ok and r.why == "This is water: pick dry land.", "water: %s" % r)
	r = s.landing_report(home.x, 2)
	t.check(not r.ok and r.why == "This is the edge of the map.", "the pole: %s" % r)
	r = Landing.report(s, home.x, home.y, null)
	t.check(not r.ok and r.why.begins_with("That land belongs to") and r.why.ends_with("."), "someone else's land: %s" % r)
	r = s.landing_report(home.x, home.y)
	t.check(not r.why.contains("belongs"), "your own land is not refused as claimed: %s" % r)
	t.check(s.landing_report(home.x + Defs.WORLD_W, home.y, 0) == r, "x wraps")
	for k in ["ok", "why", "water", "wood", "room", "harsh"]:
		t.check(r.has(k), "the report has " + k)
	# a dry tile on a planet with water in reach elsewhere is refused, and says so
	var w = _world(PLANETS[0])
	s.world = w
	var dry := {}
	for k in 4000:
		var x := (k * 7919) % Defs.WORLD_W
		var y := 2000 + (k * 4241) % (Defs.WORLD_H - 4000)
		if Landing._one_land(w.gen, x, y) < 0 or not Landing._clear5(w, x, y):
			continue
		var m := Landing._walk(w, x, y, Defs.LANDING_MIN_AREA)
		if m.x >= Defs.LANDING_MIN_AREA and m.y < 0:
			dry = Landing.report(s, x, y, s.players[0])
			# the same tile, had the whole planet no water in reach
			for key in Landing._water_known:
				Landing._water_known[key] = false
			var none: Dictionary = Landing.report(s, x, y, s.players[0])
			Landing._water_known.clear()
			t.check(none.ok and none.why.ends_with("the first ship must bring it."), "a planet without water: %s" % none)
			break
	t.check(dry.is_empty() or (not dry.ok and dry.water == -1 and dry.why == "There is no water within a walk of 64 tiles."), "no water: %s" % dry)
	t.check(not dry.is_empty(), "the test found a dry tile")
