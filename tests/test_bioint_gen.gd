extends RefCounted
## Lane bio-int (biomes into v0.2.0): which world gen a world gets.
## - The game's Create New World (game/main.gd new_sim: single player, New World to Host, the dedicated server) lands
##   gen 2 (Sim.GEN_GAME); the sim's own new_game default (tools, tests, fixtures, the bench) stays the frozen gen 1.
## - An old save keeps its world: tests/fixtures/charter_pre_save_3fd5885.json (a SAVE_VERSION 5 save written by main
##   3fd5885, seed 4242, no "gen" field) loads as gen 1 with the gen 1 terrain under its own edits, even while new
##   worlds are gen 2, and saves back as v6 with "gen": 1.
## - Multiplayer: a joiner builds the host's world from the host's save text (Lockstep join round trip), so it gets the
##   host's gen whatever its own default is. No PROTO change: the gen rides in the save ("gen", v6).

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Main = preload("res://game/main.gd")
const LockstepTests = preload("res://tests/test_lockstep.gd")
const Bot = preload("res://tests/lockstep_bot.gd")

const OLD_SAVE := "res://tests/fixtures/charter_pre_save_3fd5885.json"   # v5, seed 4242, written by main 3fd5885

func _hero(s) -> Vector2i:
	return Vector2i(s.hero_x / Defs.SUB, s.hero_y / Defs.SUB)

## Tiles and biomes of two worlds in a (2r+1)^2 box round c, every step tiles: the count that differ.
func _diff_count(a, b, c: Vector2i, r: int, step: int) -> int:
	var n := 0
	for oy in range(-r, r + 1, step):
		for ox in range(-r, r + 1, step):
			var x := c.x + ox
			var y := c.y + oy
			if a.tile(x, y) != b.tile(x, y) or a.biome(x, y) != b.biome(x, y):
				n += 1
	return n

func test_bioint_create_new_world_is_gen2(t) -> void:
	t.check(Sim.GEN_GAME == 2 and Sim.gen_new_worlds == 1, "GEN_GAME %d, sim default %d" % [Sim.GEN_GAME, Sim.gen_new_worlds])
	var s = Main.new_sim(5, Defs.Difficulty.CHILL, 0)
	t.check(s.world.gen_ver == 2, "Create New World (main.new_sim) lands gen 2 (got %d)" % s.world.gen_ver)
	var bs: PackedByteArray = s.world.biome_set()
	t.check(bs.size() >= 8 and (not bs.has(0) or bs[0] == 0), "a biome planet (BIO-WIDE 8-14), temperate in slot 0 when rolled: %s" % [
		Array(bs)])
	var h := _hero(s)
	t.check(bs.has(s.world.biome(h.x, h.y)) and not [2, 6, 8, 9].has(s.world.biome(h.x, h.y)),
		"the landing is a mild rolled biome (not desert, tundra, volcanic or badlands): %d" % s.world.biome(h.x, h.y))
	var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
	t.check(int(d["sim"].get("gen", 0)) == 2, "its save records gen 2")
	var s1 = Main.new_sim(5, Defs.Difficulty.CHILL, 0, 1)
	t.check(s1.world.gen_ver == 1, "a tool can still ask main.new_sim for gen 1")
	var s0 = Sim.new()
	s0.new_game(5)
	t.check(s0.world.gen_ver == 1, "Sim.new_game with no gen stays gen 1 (tools, tests, bench)")

func test_bioint_old_v5_save_keeps_gen1_terrain(t) -> void:
	var f := FileAccess.open(OLD_SAVE, FileAccess.READ)
	t.check(f != null, "fixture %s opens" % OLD_SAVE)
	if f == null:
		return
	var text := f.get_as_text()
	f.close()
	var raw: Dictionary = JSON.parse_string(text)
	t.check(int(raw["version"]) == 5 and not raw["sim"].has("gen"), "the fixture is a v5 save with no gen field")
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2                       # even while new worlds would be gen 2, a load keeps the save's world
	var s = Sim.new()
	var err := SaveSystem.from_json(text, s)
	Sim.gen_new_worlds = was
	t.check(err == "", "the old save loads (%s)" % err)
	if err != "":
		return
	t.check(s.world.gen_ver == 1 and Array(s.world.biome_set()) == [0], "it loads as gen 1 (gen %d, set %s)" % [
		s.world.gen_ver, Array(s.world.biome_set())])
	# Terrain: the generator part is exactly gen 1's, and every tile is gen 1's unless the save edited it.
	var g1 := World.new(s.seed, 1)
	var g2 := World.new(s.seed, 2)
	var h := _hero(s)
	var base_bad := 0
	var edited := 0
	for oy in range(-160, 161):
		for ox in range(-160, 161):
			var x := h.x + ox
			var y := h.y + oy
			var b1: int = g1.tile(x, y)
			if s.world.base_tile(x, y) != b1:
				base_bad += 1
			if s.world.tile(x, y) != b1:
				edited += 1
	var diffs: int = s.world.diff_count()
	print("BIOINT old save seed %d hero (%d, %d): base != gen 1: %d, tiles edited by the save: %d (diffs %d)" % [
		s.seed, h.x, h.y, base_bad, edited, diffs])
	t.check(base_bad == 0, "the loaded world's generated terrain is gen 1's (321 x 321 round the hero: %d differ)" % base_bad)
	t.check(edited <= diffs, "only the save's own edits differ from gen 1 (%d tiles vs %d diffs)" % [edited, diffs])
	# The check has teeth: the same seed in gen 2 is a different world round here.
	var g2_off := _diff_count(g1, g2, h, 300, 10)
	t.check(g2_off > 0, "gen 2 differs from gen 1 at this seed (%d of %d samples)" % [g2_off, 61 * 61])
	# Saved again: v6 with gen 1, and that loads as gen 1 too.
	var txt2 := SaveSystem.to_json(s, 1)
	var d2: Dictionary = JSON.parse_string(txt2)
	t.check(int(d2["version"]) == SaveSystem.SAVE_VERSION and int(d2["sim"].get("gen", 0)) == 1, "re-saved as v%d with gen 1" % int(d2["version"]))
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(txt2, s2) == "" and s2.world.gen_ver == 1 and _diff_count(s.world, s2.world, h, 160, 4) == 0,
		"the re-saved world loads back identical")

func test_bioint_mp_joiner_gets_the_hosts_gen(t) -> void:
	for gen in [2, 1]:
		var was: int = Sim.gen_new_worlds
		Sim.gen_new_worlds = gen                    # the host's world (Loop builds it with Sim.new_game)
		var L = LockstepTests.Loop.new(5)
		Sim.gen_new_worlds = 3 - gen                # the joiner's own default is the other gen
		var hb := Bot.new(0)
		L.run(60, hb)
		t.check(L.join() == 1, "gen %d: the guest gets colony 1" % gen)
		L.run(3, hb)
		Sim.gen_new_worlds = was
		var ok: bool = L.cl.sim != null and L.cl.sim != L.host.sim
		t.check(ok, "gen %d: the guest joined" % gen)
		if not ok:
			L.dispose()
			continue
		var hw = L.host.sim.world
		var cw = L.cl.sim.world
		t.check(hw.gen_ver == gen and cw.gen_ver == gen, "gen %d host -> joiner gen %d" % [hw.gen_ver, cw.gen_ver])
		t.check(Array(cw.biome_set()) == Array(hw.biome_set()), "gen %d: same biome set %s" % [gen, Array(cw.biome_set())])
		var off := _diff_count(hw, cw, _hero(L.host.sim), 200, 8)
		t.check(off == 0, "gen %d: the joiner's tiles and biomes equal the host's (%d differ)" % [gen, off])
		L.run(120, hb, Bot.new(1))
		t.check(L.desyncs.is_empty(), "gen %d: no desync after the join: %s" % [gen, L.desyncs])
		L.dispose()
