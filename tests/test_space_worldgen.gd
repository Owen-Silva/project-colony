extends RefCounted
## Space, part 2: the world generator takes a planet's settings (sim/space/planet_params.gd). Neutral settings = the
## world without settings (the golden gen 2 digests stay in tests/test_biomes_gen.gd), six pinned planets (same on Linux
## and Windows), chunk / tile / biome paths agree, clones carry the settings, saves keep them, a gas giant is refused.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const Params = preload("res://sim/space/planet_params.gd")
const TG = preload("res://tests/test_biomes_gen.gd")
const T = Defs.Terrain
const B = Biomes.B
const Mod = Biomes.Mod

const SET := [B.TEMPERATE, B.TAIGA, B.DESERT, B.JUNGLE, B.SWAMP, B.TUNDRA]

## [name, seed, biomes, flora mix, density, warmth, moist, water, deposits, digest of terrain + biomes]
const PLANETS := [
	["warm dry", 11, [B.TEMPERATE, B.DESERT, B.SAVANNA, B.BADLANDS], 0, 1, 2, -1, -1, 0, "7f7d0bf1565763e2261b81a053b55042"],
	["cold wet", 22, [B.TEMPERATE, B.TAIGA, B.TUNDRA, B.SWAMP, B.HIGHLANDS], 1, 2, -2, 1, 1, 1, "0f48c4689f6fd69ee12795a6376e67c0"],
	["watery", 33, [B.CORAL, B.FUNGAL, B.JUNGLE], 2, 2, 1, 1, 1, 2, "664f8e2a5893e0aa92cfa1a80c6718fc"],
	["native", 44, [B.CRYSTAL, B.GLOAM, B.VOLCANIC, B.GEYSER, B.SALT, B.FLOATSTONE, B.AMBER], 1, 0, 0, 0, -1, 2, "ecdf9953dd1b75907ac9603ba7d1169f"],
	["one biome", 55, [B.DESERT], 2, 1, 1, -1, 0, 0, "7cbfe4f20470ea3dfaa5647894dda782"],
	["barren", 66, [B.BARREN], 0, 1, -1, -1, -1, 1, "8002261ec8fc8660b0c6cf3a682e9c70"],
]

static func make(biomes: Array, o: Dictionary = {}) -> Dictionary:
	var p := Params.neutral(PackedByteArray(biomes))
	for k in o:
		p[k] = o[k]
	return p

static func planet(row: Array) -> Dictionary:
	return make(row[2], {"flora": Params.flora_pack(row[3], row[4]), "warmth": row[5], "moist": row[6], "water": row[7],
		"mods": Biomes.mod_set(0, Mod.DEPOSITS, row[8])})

## The digest chunks of tests/test_biomes_gen.gd: middle, seam, poles, hotspots.
static func digest(g, salt: int) -> String:
	var c := HashingContext.new()
	c.start(HashingContext.HASH_MD5)
	for v in TG.digest_chunks(g, salt):
		var tb: Array = g.generate_chunk2(v.x, v.y)
		c.update(tb[0])
		c.update(tb[1])
	return c.finish().hex_encode()

## Terrain and biome tile counts over a coarse grid of the whole planet: [terrain counts, biome counts, samples].
static func census(g, step: int = 160) -> Array:
	var tc := PackedInt32Array()
	tc.resize(Defs.TERRAIN_COUNT)
	var bc := PackedInt32Array()
	bc.resize(Biomes.COUNT)
	var n := 0
	for y in range(step / 2, Defs.WORLD_H, step):
		for x in range(step / 2, Defs.WORLD_W, step):
			var v: int = g._tile2(x, y)
			tc[g.terrain_at(x, y)] += 1
			bc[v & 255] += 1
			n += 1
	return [tc, bc, n]

func test_space_gen_neutral(t) -> void:
	for sd in [1, 77]:
		var bs := Climate.roll_start_set_wide(sd)
		var plain := WorldGen.new(sd, 2, bs)
		var neutral := WorldGen.new(sd, 2, PackedByteArray(), Params.neutral(bs))
		t.check(neutral.params.is_empty() and neutral.refused == "", "neutral settings are no settings (seed %d)" % sd)
		t.check(digest(plain, 3) == digest(neutral, 3), "neutral settings give the world without settings (seed %d)" % sd)
		var same := true
		for k in 400:
			if plain.deposit_cell(k * 3, 40 + k % 90) != neutral.deposit_cell(k * 3, 40 + k % 90):
				same = false
		t.check(same, "... and its deposits (seed %d)" % sd)
	# looks alone (palette, sky, day, moons) never move a tile
	var looks := make(SET, {"sky": 2, "mods": Biomes.mod_set(Biomes.mod_set(0, Mod.DAY, 1), Mod.MOONS, 3)})
	looks.pal[1] = 1
	t.check(digest(WorldGen.new(5, 2, PackedByteArray(), looks), 1) == digest(WorldGen.new(5, 2, PackedByteArray(SET)), 1),
		"sky, palette, day and moons do not change the ground")

func test_space_gen_golden(t) -> void:
	for row in PLANETS:
		var p := planet(row)
		t.check(Params.problem(p) == "", "%s: valid settings (%s)" % [row[0], Params.problem(p)])
		var d := digest(WorldGen.new(row[1], 2, PackedByteArray(), p), row[1] % 13)
		print("SPACESTAT planet %s digest %s" % [row[0], d])
		t.check(d == row[9], "%s: digest %s, pinned %s" % [row[0], d, row[9]])

## Chunk, tile and biome-only paths, a clone, and the climate's own chunk path give the same planet.
func test_space_gen_paths_agree(t) -> void:
	var eq := PackedInt32Array()
	eq.resize(1024)
	for row in PLANETS:
		var g := WorldGen.new(row[1], 2, PackedByteArray(), planet(row))
		var c = g.clone()
		var tg := WorldGen.new(row[1], 2, PackedByteArray(), planet(row))
		t.check(c.params == g.params and c.water == g.water, "%s: a clone carries the settings" % row[0])
		var bad := [0, 0, 0, 0]
		var cl: Array = TG.digest_chunks(g, 5)
		for i in cl.size():
			var v: Vector2i = cl[i]
			var tb: Array = g.generate_chunk2(v.x, v.y, eq)
			var cb: Array = c.generate_chunk2(v.x, v.y)
			if cb[0] != tb[0] or cb[1] != tb[1]:
				bad[0] += 1
			if g.biome_chunk2(v.x, v.y) != tb[1]:
				bad[1] += 1
			if g.climate.biome_chunk(posmod(v.x, Defs.WORLD_WIDTH_CHUNKS), v.y, tb[0], eq) != tb[1]:
				bad[2] += 1
			for k in range(i % 5, 1024, 5):
				var x: int = posmod(v.x, Defs.WORLD_WIDTH_CHUNKS) * 32 + (k & 31)
				var y: int = v.y * 32 + (k >> 5)
				if tg.terrain_at(x, y) != tb[0][k] or tg.biome_at(x, y) != tb[1][k]:
					bad[3] += 1
		t.check(bad == [0, 0, 0, 0], "%s: clone / biome-only / climate / tile paths agree (mismatches %s)" % [row[0], bad])

## Every setting moves the planet the way its name says.
func test_space_gen_settings_act(t) -> void:
	var c := {}
	for row in [["home", {}], ["warm", {"warmth": 2}], ["cold", {"warmth": -2}], ["dry", {"moist": -1}], ["wet", {"moist": 1}],
			["little", {"water": -1}], ["lots", {"water": 1}], ["sparse", {"flora": Params.flora_pack(0, 1)}],
			["dense", {"flora": Params.flora_pack(0, 2)}], ["mixed", {"flora": Params.flora_pack(1, 0)}]]:
		c[row[0]] = census(WorldGen.new(77, 2, PackedByteArray(), make(SET, row[1])))
	var cold := func(k): return c[k][1][B.TAIGA] + c[k][1][B.TUNDRA]
	var hot := func(k): return c[k][1][B.DESERT] + c[k][1][B.JUNGLE]
	var ter := func(k, x): return c[k][0][x]
	for k in c:
		print("SPACESTAT census %s: water %d forest %d bush %d | cold %d hot %d desert %d (of %d)" % [k, ter.call(k, T.WATER),
			ter.call(k, T.FOREST), ter.call(k, T.BUSH), cold.call(k), hot.call(k), c[k][1][B.DESERT], c[k][2]])
	t.check(hot.call("warm") > hot.call("home") and hot.call("home") > hot.call("cold"), "warmth: more hot biomes")
	t.check(cold.call("cold") > cold.call("home") and cold.call("home") > cold.call("warm"), "cold: more cold biomes")
	t.check(c["dry"][1][B.DESERT] > c["home"][1][B.DESERT] and c["home"][1][B.DESERT] > c["wet"][1][B.DESERT], "rain: less desert")
	t.check(ter.call("wet", T.FOREST) > ter.call("dry", T.FOREST), "rain: more forest")
	t.check(ter.call("lots", T.WATER) * 10 > ter.call("home", T.WATER) * 12
		and ter.call("home", T.WATER) * 10 > ter.call("little", T.WATER) * 12, "water: more sea, by a fifth or more a step")
	t.check(ter.call("dense", T.FOREST) > ter.call("home", T.FOREST) and ter.call("home", T.FOREST) > ter.call("sparse", T.FOREST),
		"density: more forest")
	# bushes: per mille of a grid is few, so count whole chunks
	var bushes := func(o):
		var g := WorldGen.new(77, 2, PackedByteArray(), make([B.TEMPERATE], o))
		var n := 0
		for v in TG._mid_chunks(60, 4):
			n += g.generate_chunk(v.x, v.y).count(T.BUSH)
		return n
	var bn: Array = [bushes.call({"flora": 3}), bushes.call({}), bushes.call({"flora": 6})]
	t.check(bn[0] < bn[1] and bn[1] < bn[2], "density: more bushes %s" % [bn])
	t.check(bushes.call({"flora": 1}) != bn[1] and bushes.call({"flora": 2}) != bn[1], "plant mix moves the bushes")
	var deps := func(v):
		var g := WorldGen.new(77, 2, PackedByteArray(), make([B.TEMPERATE], {"mods": Biomes.mod_set(0, Mod.DEPOSITS, v)}))
		var n := 0
		for k in 3000:
			if not g.deposit_cell(k % 60 + 200, 100 + k / 60).is_empty():
				n += 1
		return n
	var dn: Array = [deps.call(1), deps.call(0), deps.call(2)]
	print("SPACESTAT bushes %s deposits poor/normal/rich %s" % [bn, dn])
	t.check(dn[0] < dn[1] and dn[1] < dn[2], "deposits: poor < normal < rich %s" % [dn])

func test_space_gen_refuses(t) -> void:
	t.check(WorldGen.refusal(2, {}) == "" and WorldGen.refusal(1, {}) == "", "no settings are never refused")
	t.check(WorldGen.refusal(2, make(SET, {"warmth": 1})) == "", "good settings pass")
	t.check(WorldGen.refusal(2, make([])).contains("no surface"), "a gas giant has no surface: " + WorldGen.refusal(2, make([])))
	t.check(WorldGen.refusal(1, make(SET)) != "", "settings need generator 2")
	t.check(WorldGen.refusal(2, make(SET, {"warmth": 3})).contains("climate"), "a warmth of 3 is refused")
	t.check(WorldGen.refusal(2, {"warmth": 1}) != "", "half a dictionary is refused")

func test_space_gen_accessors(t) -> void:
	var p := make(SET, {"sky": 3, "warmth": 1, "mods": Biomes.mod_set(0, Mod.GRAVITY, 2)})
	p.pal[2] = Params.pal_pack(1, 2, 3)
	var w := World.new(9, 2, PackedByteArray(), p)
	t.check(w.planet_pal() == p.pal and w.planet_sky() == 3 and Biomes.mod_get(w.planet_mods(), Mod.GRAVITY) == 2, "pal, sky and mods come back")
	t.check(w.biome_set() == PackedByteArray(SET), "the biome set is the planet's")
	p.warmth = -2
	t.check(w.planet_params().warmth == 1 and w.planet_params().is_read_only(), "the world keeps its own read-only copy")
	var h := World.new(9, 2, PackedByteArray(SET))
	t.check(h.planet_params().is_empty() and h.planet_sky() == 0 and h.planet_mods() == 0 and h.planet_pal().size() == SET.size()
		and h.planet_pal().count(0) == SET.size(), "the home planet reads as neutral")

## The settings are part of a save; the home planet's save has no such field; two loaded copies stay in step.
## The save text without its wall-clock second ("saved_at", the one field that is not the game's): two saves of the same
## game made on both sides of a second's end differ in it alone. Everything else stays compared byte for byte.
static func _no_stamp(txt: String) -> String:
	return RegEx.create_from_string("\"saved_at\":\\d+").sub(txt, "\"saved_at\":0")

func test_space_gen_save(t) -> void:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var s = Sim.new()
	s.new_game(5)
	Sim.gen_new_worlds = was
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	t.check(not d["sim"].has("params"), "a home save has no settings field")
	var home = Sim.new()
	t.check(SaveSystem.from_json(JSON.stringify(d, "", true, true), home) == "" and home.world.planet_params().is_empty(), "it loads as the home planet")
	var p := make(SET, {"warmth": 1, "moist": -1, "water": 1, "sky": 2, "flora": 7, "mods": Biomes.mod_set(0, Mod.DEPOSITS, 2)})
	p.pal[1] = 17
	var ref := WorldGen.new(s.seed, 2, PackedByteArray(), p)
	d["sim"]["biomes"] = p.biomes.hex_encode()
	d["sim"]["params"] = ref.params_to_save()
	var a = Sim.new()
	var err := SaveSystem.from_json(JSON.stringify(d, "", true, true), a)
	t.check(err == "" and a.world.planet_params() == p, "the settings load (%s)" % err)
	t.check(digest(a.world.gen, 2) == digest(ref, 2), "... and make the same planet")
	var txt := SaveSystem.to_json(a, 1)
	var b = Sim.new()
	err = SaveSystem.from_json(txt, b)
	t.check(err == "" and b.world.planet_params() == p, "the saved copy loads with its settings (%s)" % err)
	t.check(_no_stamp(SaveSystem.to_json(b, 1)) == _no_stamp(txt), "save, load, save gives the same bytes")
	for k in 200:
		a.step()
		b.step()
	t.check(a.state_hash() == b.state_hash(), "two copies stay in step on a planet with settings")
	# a damaged or surfaceless save says why, and leaves the running game alone
	var before: int = home.state_hash()
	d["sim"]["biomes"] = ""
	d["sim"]["params"]["pal"] = ""
	err = SaveSystem.from_json(JSON.stringify(d, "", true, true), home)
	t.check(err.contains("no surface") and home.state_hash() == before, "a gas giant save is refused: " + err)
	d["sim"]["params"] = 7
	t.check(SaveSystem.from_json(JSON.stringify(d, "", true, true), home) != "", "a damaged settings field is refused")

## The landing caches (static, by seed) tell a planet with more water from the home planet of the same seed.
func test_space_gen_sea_cache(t) -> void:
	var Player = load("res://sim/player.gd")
	var sizes := []
	for w in [0, 1, -1, 0]:
		var g := WorldGen.new(77, 2, PackedByteArray(), make(SET, {"water": w}))
		var land := 0
		for v in Player._ocean_of(g)[0]:
			land += 1 if v < 0 else 0
		sizes.append(land)
	t.check(sizes[1] < sizes[0] and sizes[0] < sizes[2] and sizes[3] == sizes[0], "sea maps per water setting (land nodes %s)" % [sizes])
