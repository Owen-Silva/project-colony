extends RefCounted
## Lane bio-view: the biome renderer (game/art/biome_bake.gd, terrain_material.gd, chunk_renderer.gd's gen 2 path).
## The material id + shader kind table; gen 1 rows / kinds identical to main 311bf7cd (its look() table, its
## water_id / mountain_id); the missing-recipe fallback (a biome with no recipe draws row 0's looks); the
## material row plan (each set biome its own row 1-14; old sets row == slot); the savanna rows;
## ArtSet.set_extras keeping the base regions and restoring the base set exactly; the async generator being a
## clone() of the world's (a fake gen); a gen 2 id map following each tile's biome across chunk seams; the gen 2
## border-chunk build within test_perf_gate.gd's BUILD_BUDGET. Prints the bake ms per biome and the landing
## re-bake ms. Every test that bakes ends with Bake.reset(): the other files see the base art set.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const P = preload("res://game/art/palette.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Ambient = preload("res://game/art/ambient.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const Gate = preload("res://tests/test_perf_gate.gd")
const BUILD_PASSES := 30           # timed passes of the chunk build budget test (about 0.3 s in all)
const T = Defs.Terrain
const B = Biomes.B
const K = Biomes.Kind
const TC := Defs.TERRAIN_COUNT
const N := Defs.CHUNK_SIZE
const MAP := Defs.CHUNK_SIZE + 2
const CPX := Defs.CHUNK_SIZE * Defs.TILE_PX
const SEED2 := 77
const DRY := "res://game/art/recipes/biomes_dry.gd"
## Biomes.kind_of per terrain id (GRASS..ICE = kinds 0-6, bush/boulder/stump/picked bush = OPEN, edits = -1).
const KIND_WANT := [K.OPEN, K.FOREST, K.ROCK, K.SHORE, K.WATER, K.HIGH, K.ICE, K.OPEN, K.OPEN, K.OPEN,
	-1, -1, -1, -1, -1, K.OPEN]

var _w2 = null           # the shared gen 2 world (seed SEED2): chunk generation is the slow part
var _mixed: Array = []   # its border chunks found so far

## main 311bf7cd's terrain_material.look(): what gen 1 drew before the biome ids existed.
static func _old_look() -> Dictionary:
	return {
		"water":    [0.0, 0.0, 0.0, P.WATER[0]],
		"sand":     [1.0, 4.0, 3.0, P.SAND[0]],
		"gravel":   [2.0, 3.0, 2.0, P.GRAVEL[0]],
		"rock":     [3.0, 4.0, 3.0, P.STONE[0]],
		"dirt":     [4.0, 3.0, 3.0, P.DIRT[0]],
		"farmland": [5.0, 2.0, 1.0, P.FARMLAND[0]],
		"grass":    [6.0, 6.0, 5.0, P.GRASS[0]],
		"forest":   [7.0, 5.0, 5.0, P.FOREST_FLOOR[0]],
		"ice":      [8.0, 5.0, 3.0, P.ICE[0]],
		"mountain": [9.0, 4.0, 2.0, P.INK],
	}

## A cold biome with no recipe yet (else any biome without one; -1 when every biome has a recipe).
static func _no_recipe() -> int:
	for b in [B.TAIGA, B.TUNDRA, B.STEPPE, B.HIGHLANDS]:
		if Bake.recipe_for(b) == null:
			return b
	for b in range(1, Biomes.COUNT):
		if Bake.recipe_for(b) == null:
			return b
	return -1

func _gen2():
	if _w2 == null:
		_w2 = World.new(SEED2, 2)
	return _w2

static func _uniform(w, cx: int, cy: int) -> bool:
	var b: PackedByteArray = w.biome_chunk(cx, cy)
	return b.count(b[0]) == b.size()

## At least `want` chunks of the gen 2 world that hold several biomes: chunk samples 8 apart along a few rows,
## then bisection between two samples whose first tiles differ (a border lies between them).
func _find_mixed(want: int) -> Array:
	var w = _gen2()
	var H := Defs.WORLD_HEIGHT_CHUNKS
	for cy in [H / 2, H / 3, 2 * H / 3, H / 4, 3 * H / 4]:
		if _mixed.size() >= want:
			break
		var prev := -1
		for i in Defs.WORLD_WIDTH_CHUNKS / 8 + 1:
			if _mixed.size() >= want:
				break
			var x: int = i * 8
			var b: int = w.biome_chunk(x, cy)[0]
			if i > 0 and b != prev:
				var lo := x - 8
				var hi := x
				while hi - lo > 1:
					var mid := (lo + hi) / 2
					if w.biome_chunk(mid, cy)[0] == prev:
						lo = mid
					else:
						hi = mid
				for c in [lo, hi]:
					var k := Vector2i(posmod(c, Defs.WORLD_WIDTH_CHUNKS), cy)
					if not _uniform(w, k.x, k.y) and not _mixed.has(k):
						_mixed.append(k)
						break
			prev = b
	return _mixed.slice(0, want) if _mixed.size() >= want else _mixed.duplicate()

## Generate a chunk's 3x3 block (terrain + biomes) so a build times the build only.
static func _block(w, k: Vector2i) -> void:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if k.y + dy >= 0 and k.y + dy < Defs.WORLD_HEIGHT_CHUNKS:
				w.get_chunk(k.x + dx, k.y + dy)
				w.biome_chunk(k.x + dx, k.y + dy)

## A sprite's base-level pixels (the extras atlas regenerates mipmaps; compare level 0 only).
static func _px(img: Image, r: Rect2i) -> PackedByteArray:
	var im := img.get_region(r)
	im.clear_mipmaps()
	return im.get_data()

# ---- tables -------------------------------------------------------------------------------------------------

func test_bv_material_ids_and_kinds(t) -> void:
	for tt in TC:
		t.check(Biomes.kind_of(tt) == KIND_WANT[tt], "kind_of(%s) = %d, want %d" % [Defs.TERRAIN_NAMES[tt], Biomes.kind_of(tt), KIND_WANT[tt]])
	var kinds := TM.kinds()
	t.check(kinds.size() == TM.MAT_COUNT and TM.MAT_COUNT == 128 and Bake.ROWS == 15, "128 shader kinds, 15 rows (got %d)" % kinds.size())
	for tt in TC:
		var want: int = KIND_WANT[tt] if KIND_WANT[tt] >= 0 else TM.EDIT_KIND
		t.check(kinds[tt] == want, "shared id %d kind %d, want %d" % [tt, kinds[tt], want])
		t.check(Biomes.mat_id(0, tt) == tt, "slot 0 %s -> id %d (want its terrain id)" % [Defs.TERRAIN_NAMES[tt], Biomes.mat_id(0, tt)])
		# main's shader: water_id = WATER, mountain_id = MOUNTAIN; now the WATER / HIGH kind bits, the same ids
		t.check((kinds[tt] == K.WATER) == (tt == T.WATER), "only WATER draws as water among ids 0-15 (id %d)" % tt)
		t.check((kinds[tt] == K.HIGH) == (tt == T.MOUNTAIN), "only MOUNTAIN draws as high ground among ids 0-15 (id %d)" % tt)
	var used := {}
	for s in range(1, Bake.ROWS):     # material rows (Biomes.mat_id(row, t)), not sim slots
		for tt in TC:
			var id := Biomes.mat_id(s, tt)
			if KIND_WANT[tt] < 0:
				t.check(id == tt, "row %d edit terrain %s keeps its shared id (got %d)" % [s, Defs.TERRAIN_NAMES[tt], id])
				continue
			t.check(id == TC + 8 * (s - 1) + KIND_WANT[tt], "row %d %s -> id %d" % [s, Defs.TERRAIN_NAMES[tt], id])
			t.check(id < TM.MAT_COUNT and kinds[id] == KIND_WANT[tt], "id %d kind %d, want %d" % [id, kinds[mini(id, TM.MAT_COUNT - 1)], KIND_WANT[tt]])
			used[id] = true
	t.check(used.size() == 14 * 7, "14 rows x 7 kinds of biome ids (got %d)" % used.size())
	for id in range(TC, TM.MAT_COUNT):
		t.check(kinds[id] == (id - TC) % 8, "biome id %d kind %d" % [id, kinds[id]])
	var rows := TM.base_rows()
	for id in range(TC, TM.MAT_COUNT):
		t.check(rows[id] == rows[TM.KIND_REP[(id - TC) % 8]], "base entry %d = its kind's row 0 entry" % id)
	for k in 7:     # KIND_REP: the slot 0 terrain of each kind
		t.check(Biomes.kind_of(TM.KIND_REP[k]) == k, "KIND_REP[%d] = %s has kind %d" % [k, Defs.TERRAIN_NAMES[TM.KIND_REP[k]], Biomes.kind_of(TM.KIND_REP[k])])

func test_bv_gen1_rows_kinds_identical(t) -> void:
	Bake.reset()
	var s = Art.get_set()
	var p = Bake.planet(PackedByteArray([B.TEMPERATE]))
	t.check(p.gen1 and p.biomes == PackedByteArray([0]), "a one-biome set is a gen 1 planet")
	t.check(is_same(Bake.planet(PackedByteArray()), p) and is_same(Bake.current(), p), "the empty set is the same cached gen 1 planet")
	t.check(p.rows == TM.base_rows() and p.kinds == TM.kinds(), "gen 1 planet table = the base table")
	t.check(s.extra_names().is_empty(), "gen 1 adds no extras (%d)" % s.extra_names().size())
	for sl in Bake.ROWS:
		for tt in TC:
			if p.mat(sl, tt) != tt:
				t.check(false, "gen 1 lut row %d terrain %d -> %d (want %d)" % [sl, tt, p.mat(sl, tt), tt])
	var w = World.new(4242)
	t.check(w.biome_set() == PackedByteArray([0]) and w.biome(1234, 2345) == 0, "a gen 1 world has one biome")
	# the uniforms main's make() set for ids 0-15, from its own look() table
	var old := _old_look()
	var m := TM.make(s, 2.0)
	var lo: PackedInt32Array = m.get_shader_parameter("layer_of")
	var pr: PackedFloat32Array = m.get_shader_parameter("prio")
	var sp: PackedFloat32Array = m.get_shader_parameter("spread")
	var wo: PackedFloat32Array = m.get_shader_parameter("wobble")
	var ed: PackedVector4Array = m.get_shader_parameter("edge_col")
	var bad := 0
	for id in TC:
		var g := Art.ground_name(id)
		var e: Array = old[g]
		var c: Color = e[3]
		var ok: bool = lo[id] == maxi(s.ground_layer(g), 0) and is_equal_approx(pr[id], e[0]) and is_equal_approx(sp[id], e[1]) \
				and is_equal_approx(wo[id], e[2]) and ed[id].is_equal_approx(Vector4(c.r, c.g, c.b, 1.0))
		if not ok:
			bad += 1
			t.check(false, "gen 1 id %d (%s): layer %d prio %.2f spread %.2f wobble %.2f edge %s != main %s" % [id, g, lo[id], pr[id], sp[id], wo[id], ed[id], e])
	t.check(bad == 0, "%d of 16 gen 1 rows differ from main" % bad)
	var mirror := 0
	for g in ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "dirt", "gravel"]:
		if s.ground_layer(g) >= 0:
			mirror |= 1 << s.ground_layer(g)
	t.check(m.get_shader_parameter("mirror_mask") == mirror, "gen 1 mirror_mask %d = main's %d" % [m.get_shader_parameter("mirror_mask"), mirror])
	for u in ["mirror_mask_hi", "mirror_mask_2", "mirror_mask_3"]:
		t.check(m.get_shader_parameter(u) == 0, "gen 1 %s is 0" % u)
	t.check(m.get_shader_parameter("cliff_layer") == s.ground_layer("cliff"), "cliff layer unchanged")
	var m2 := TM.make(s, 2.0, p.rows, p.kinds)
	for u in ["layer_of", "prio", "spread", "wobble", "edge_col", "mirror_mask", "mirror_mask_hi", "mirror_mask_2", "mirror_mask_3"] \
			+ TM.WATER_WORDS + TM.HIGH_WORDS:
		t.check(m2.get_shader_parameter(u) == m.get_shader_parameter(u), "gen 1 planet table material %s = the default material's" % u)
	Bake.reset()

# ---- the bake -----------------------------------------------------------------------------------------------

func test_bv_missing_recipe_is_slot0(t) -> void:
	var c := _no_recipe()
	if c < 0:
		print("BIOVIEW note: every biome has a recipe; the missing-recipe fallback has no live case")
		t.check(true, "")
		return
	Bake.reset()
	var s = Art.get_set()
	var gn0: int = s.ground_names.size()
	var b0 := Bake.bakes
	var p = Bake.planet(PackedByteArray([B.TEMPERATE, c]))
	t.check(not p.gen1 and p.baked.size() == 2 and not p.baked[1], "%s (no recipe) is not baked" % Biomes.key(c))
	t.check(Bake.bakes == b0 + 1, "a two-biome planet counts as a bake")
	t.check(s.extra_names().is_empty() and s.ground_names.size() == gn0, "no recipe: no extras, no new ground layers")
	for k in 8:
		t.check(p.rows[TC + k] == p.rows[TM.KIND_REP[k]], "%s kind %d row %s = slot 0's %s" % [Biomes.key(c), k, p.rows[TC + k], p.rows[TM.KIND_REP[k]]])
	t.check(p.species[1] == p.species[0], "%s draws slot 0's species" % Biomes.key(c))
	for tt in TC:
		t.check(p.mat(1, tt) == Biomes.mat_id(1, tt) and p.mat(2, tt) == tt, "lut: row 1 = mat_id, rows past the set = row 0 (terrain %d)" % tt)
	var m := TM.make(s, 2.0, p.rows, p.kinds)
	var lo: PackedInt32Array = m.get_shader_parameter("layer_of")
	var pr: PackedFloat32Array = m.get_shader_parameter("prio")
	for k in 8:
		var r := TM.KIND_REP[k] as int
		t.check(lo[TC + k] == lo[r] and pr[TC + k] == pr[r], "%s id %d draws slot 0's layer %d / prio (got %d)" % [Biomes.key(c), TC + k, lo[r], lo[TC + k]])
	t.check(m.get_shader_parameter("mirror_mask_hi") == 0, "no extra layers: mirror_mask_hi 0")
	Bake.reset()

func test_bv_savanna_rows(t) -> void:
	var D = load(DRY)
	var g: Dictionary = D.grounds(B.SAVANNA)
	t.check(not g.is_empty(), "biomes_dry.gd has SAVANNA_GROUNDS")
	t.check(Bake.recipe_for(B.SAVANNA) == D, "the savanna recipe is biomes_dry.gd")
	var c := _no_recipe()
	var bset := PackedByteArray([B.TEMPERATE, B.SAVANNA])
	if c >= 0:
		bset.append(c)
	Bake.reset()
	var s = Art.get_set()
	var gn0: int = s.ground_names.size()
	var b0 := Bake.bakes
	var p = Bake.planet(bset)
	t.check(Bake.bakes == b0 + 1 and is_same(Bake.planet(bset), p) and Bake.bakes == b0 + 1, "a planet bakes once (cached)")
	t.check(p.baked[1] and p.keys[1] == "savanna" and p.ms.has("savanna"), "savanna baked (%s, %s)" % [p.keys, p.ms])
	t.check(s.ground_names.size() > gn0, "savanna adds ground layers (%d -> %d)" % [gn0, s.ground_names.size()])
	var custom := 0
	for k in 8:
		var row: Array = p.rows[TC + k]
		var e = g.get(k)
		t.check(p.kinds[TC + k] == k, "id %d kind %d" % [TC + k, p.kinds[TC + k]])
		if e is Array and e.size() >= 5 and s.ground_layer(e[0]) >= gn0:
			custom += 1
			t.check(row[0] == e[0] and is_equal_approx(row[1], float(e[1]) + Bake.EDGE_STEP) and is_equal_approx(row[2], float(e[2])) \
					and is_equal_approx(row[3], float(e[3])) and row[4] == e[4], "savanna kind %d row %s != grounds %s (+%.2f prio)" % [k, row, e, Bake.EDGE_STEP])
		else:
			t.check(row == p.rows[TM.KIND_REP[k]] or (e is Array and row[0] == e[0]), "savanna kind %d row %s: neither slot 0's nor its grounds" % [k, row])
	t.check(custom > 0, "savanna restyles at least one kind with its own ground layer")
	var m := TM.make(s, 2.0, p.rows, p.kinds)
	var lo: PackedInt32Array = m.get_shader_parameter("layer_of")
	for k in 8:
		t.check(lo[TC + k] == maxi(s.ground_layer(p.rows[TC + k][0]), 0), "id %d layer_of %d = its row's layer" % [TC + k, lo[TC + k]])
	var own := 0
	for cls in p.species[1]:
		for n in p.species[1][cls]:
			if String(n).begins_with("bio/savanna/"):
				own += 1
	t.check(own > 0, "savanna slot species come from bio/savanna/ (%s)" % [p.species[1]])
	t.check(p.species[0] == Bake.base_species(s), "slot 0 species = today's lists")
	if c >= 0:
		t.check(not p.baked[2], "%s (slot 2) has no recipe" % Biomes.key(c))
		for k in 8:
			t.check(p.rows[TC + 8 + k] == p.rows[TM.KIND_REP[k]], "%s slot 2 kind %d = slot 0's row, not savanna's" % [Biomes.key(c), k])
		t.check(p.species[2] == p.species[0], "%s draws slot 0's species" % Biomes.key(c))
	print("BIOVIEW bake [temperate, savanna%s]: savanna %.1f ms, extras %.1f ms, total %.1f ms" % [
			", " + Biomes.key(c) if c >= 0 else "", p.ms.get("savanna", -1.0), p.ms.get("extras", -1.0), p.ms.get("total", -1.0)])
	Bake.reset()
	t.check(s.extra_names().is_empty() and s.ground_names.size() == gn0, "Bake.reset restores the base set")

## Material rows (lane biome-render): every non-temperate biome of a set gets its own row 1-14 (slot order, so a set
## with temperate in slot 0 keeps row == slot: old saves and gen 1 draw as before); temperate, unknown ids and biomes
## past the cap draw row 0. Planning only (no bake): old sets, a set without temperate, random 8-14 Earth sets, the cap.
func test_bv_rows_plan(t) -> void:
	var old := PackedByteArray([B.TEMPERATE, B.SAVANNA, B.DESERT, B.JUNGLE, B.SWAMP, B.TAIGA, B.TUNDRA])
	var p = Bake._plan(old, _pv(old.size()))
	for s in old.size():
		t.check(p.row_of[old[s]] == s, "old set: %s row %d = slot %d" % [Biomes.key(old[s]), p.row_of[old[s]], s])
	for r in Bake.ROWS:
		for tt in TC:
			var want := Biomes.mat_id(r if r < old.size() else 0, tt)
			t.check(p.mat(r, tt) == want, "old set lut row %d terrain %d = %d (got %d)" % [r, tt, want, p.mat(r, tt)])
	var g1 = Bake._plan(PackedByteArray([B.TEMPERATE]), _pv(1))
	t.check(g1.gen1 and g1.row_biome.size() == 1, "gen 1: one row, nothing baked")
	for i in Bake.ROWS * 16:
		t.check(g1.lut[i] == (i % 16), "gen 1 lut %d = terrain id" % i)
	var nt := PackedByteArray([B.BAMBOO, B.TAIGA, B.TUNDRA, B.SAVANNA])
	var pv := PackedByteArray([5, 9, 13, 17])
	var q = Bake._plan(nt, pv)
	t.check(not q.gen1 and q.row_biome.size() == 5 and q.row_biome[0] == B.TEMPERATE and q.row_of[B.TEMPERATE] == 0, "no temperate: row 0 is the temperate base (%s)" % [q.row_biome])
	for s in nt.size():
		var r: int = q.row_of[nt[s]]
		t.check(r == s + 1 and q.row_biome[r] == nt[s] and q.row_pal[r] == pv[s] and q.keys[r] == Biomes.key(nt[s]),
				"no temperate: %s (slot %d) row %d, pal %d" % [Biomes.key(nt[s]), s, r, q.row_pal[r]])
		for tt in TC:
			var id: int = q.mat(r, tt)
			t.check(id == Biomes.mat_id(r, tt) and (id < TC or (id - TC) / 8 == r - 1), "no temperate: %s terrain %d id %d in row %d" % [Biomes.key(nt[s]), tt, id, r])
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var max_id := 0
	for n in 40:
		var pool: Array = Biomes.EARTH_POOL.duplicate()
		for i in range(pool.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var x = pool[i]
			pool[i] = pool[j]
			pool[j] = x
		var size := 14 if n < 8 else rng.randi_range(8, 14)
		var bs := PackedByteArray(pool.slice(0, size))
		var e = Bake._plan(bs, _pv(size))
		var seen := {}
		for s in size:
			var b: int = bs[s]
			var r: int = e.row_of[b]
			if b == B.TEMPERATE:
				t.check(r == 0, "set %s: temperate draws row 0" % [bs])
				continue
			t.check(r >= 1 and r <= TM.BIO_ROWS and not seen.has(r) and e.row_biome[r] == b, "set %s: %s row %d (distinct, non-base)" % [bs, Biomes.key(b), r])
			seen[r] = true
			for tt in TC:
				max_id = maxi(max_id, e.mat(r, tt))
		var others := size - (1 if bs.has(B.TEMPERATE) else 0)
		t.check(seen.size() == others and e.row_biome.size() == others + 1, "set %s: %d biomes, %d rows" % [bs, others, e.row_biome.size()])
	t.check(max_id < TM.MAT_COUNT, "14-biome sets fit: max material id %d < %d" % [max_id, TM.MAT_COUNT])
	var cap := PackedByteArray()
	for b in range(1, mini(Biomes.COUNT, Bake.ROWS + 2)):
		cap.append(b)
	var c = Bake._plan(cap, _pv(cap.size()))
	t.check(c.row_biome.size() == Bake.ROWS, "cap: %d rows for %d biomes" % [c.row_biome.size(), cap.size()])
	for s in cap.size():
		var want := s + 1 if s + 1 < Bake.ROWS else 0
		t.check(c.row_of[cap[s]] == want, "cap: biome %d row %d (want %d)" % [cap[s], c.row_of[cap[s]], want])
	t.check(c.mat(Bake.ROWS - 1, T.ICE) < TM.MAT_COUNT, "cap: last row's ids < %d" % TM.MAT_COUNT)

static func _pv(n: int) -> PackedByteArray:
	var pv := PackedByteArray()
	pv.resize(n)
	return pv

## Bakes every recipe in ONE planet: a 14-biome set with no temperate in slot 0 (bamboo first, temperate mid-set). Every
## biome bakes into its own row with its own ground layers; prints the bake ms per biome.
func test_bv_bake_ms_per_biome(t) -> void:
	var have: Array = []
	for b in range(1, Biomes.COUNT):
		if Bake.recipe_for(b) != null:
			have.append(b)
	t.check(have.has(B.SAVANNA), "recipes found: %s" % [have.map(func(b): return Biomes.key(b))])
	var bset := PackedByteArray([B.BAMBOO, B.TAIGA, B.TUNDRA, B.SAVANNA, B.BLOSSOM, B.DESERT, B.TEMPERATE, B.JUNGLE,
			B.SWAMP, B.HIGHLANDS, B.VOLCANIC, B.BADLANDS, B.STEPPE, B.AUTUMN])
	for b in have:
		if not bset.has(b) and bset.size() < Bake.ROWS:
			bset.append(b)
	Bake.reset()
	var s = Art.get_set()
	var gn0: int = s.ground_names.size()
	var p = Bake.planet(bset)
	t.check(p.row_of[B.TEMPERATE] == 0 and p.row_of[B.BAMBOO] == 1 and p.keys[1] == "bamboo", "bamboo (slot 0) draws row 1, not temperate's")
	var m := TM.make(s, 2.0, p.rows, p.kinds)
	var lo: PackedInt32Array = m.get_shader_parameter("layer_of")
	var own_rows := {}
	for sl in bset.size():
		var b: int = bset[sl]
		if b == B.TEMPERATE:
			continue
		var r: int = p.row_of[b]
		var has_rec: bool = Bake.recipe_for(b) != null
		t.check(r >= 1 and p.keys[r] == Biomes.key(b) and p.baked[r] == has_rec, "%s (slot %d) row %d baked %s" % [Biomes.key(b), sl, r, p.baked[r] if r < p.baked.size() else null])
		if not p.baked[r]:
			continue
		print("BIOVIEW bake %s %.1f ms" % [p.keys[r], p.ms.get(p.keys[r], -1.0)])
		var custom := 0
		var layers := []
		for k in 8:
			var id: int = TC + 8 * (r - 1) + k
			var row: Array = p.rows[id]
			layers.append(lo[id])
			t.check(id < TM.MAT_COUNT and p.kinds[id] == k and lo[id] == maxi(s.ground_layer(row[0]), 0), "%s id %d kind %d layer_of %d = its row's layer" % [p.keys[r], id, k, lo[id]])
			if s.ground_layer(row[0]) >= gn0:
				custom += 1
		if custom == 0:
			print("BIOVIEW note: %s bakes no ground layer of its own (kinds draw the temperate base)" % p.keys[r])
		else:
			for o in own_rows:
				t.check(own_rows[o] != layers, "%s and %s draw the same ground layers %s" % [p.keys[r], p.keys[o], layers])
			own_rows[r] = layers
		var sp := 0
		for cls in p.species[r]:
			if cls == "wood":                    # a strange wood's classes: lists of names already counted under "tree"
				continue
			for nm in p.species[r][cls]:
				if String(nm).begins_with("bio/%s/" % p.keys[r]):
					sp += 1
		print("BIOVIEW row %d %s: %d own ground kinds, %d own species" % [r, p.keys[r], custom, sp])
		t.check(sp > 0, "row %d %s draws some of its own trees / rocks / plants (not only the temperate lists)" % [r, p.keys[r]])
	t.check(own_rows.size() > 0, "some rows draw their own ground layers")
	print("BIOVIEW bake set %s: extras %.1f ms (atlas pack on the workers %.1f ms), work %.1f ms, finish %.1f ms, total %.1f ms, %d extra sprites, %d ground layers" % [
			p.keys, p.ms.get("extras", -1.0), p.ms.get("pack", -1.0), p.ms.get("work", -1.0), p.ms.get("finish", -1.0),
			p.ms.get("total", -1.0), s.extra_names().size(), s.ground_names.size()])
	var rest := PackedByteArray([B.TEMPERATE])        # recipes past the first planet (other-world biomes)
	for b in have:
		if not bset.has(b) and rest.size() < Bake.ROWS:
			rest.append(b)
	if rest.size() > 1:
		Bake.reset()
		var q = Bake.planet(rest)
		for r in range(1, rest.size()):
			t.check(q.baked[r], "%s has a recipe but did not bake" % q.keys[r])
			print("BIOVIEW bake %s %.1f ms" % [q.keys[r], q.ms.get(q.keys[r], -1.0)])
	Bake.reset()

func test_bv_set_extras_keeps_and_restores(t) -> void:
	Bake.reset()
	var s = Art.get_set()
	s.set_extras([])                 # start from the base set whatever ran before
	var part = ArtSet.new()
	load(DRY).build_variant(part, Art.ART_SEED, B.SAVANNA, 0)
	t.check(part.images.size() > 0 and part.ground_names.size() > 0, "the savanna part has sprites and grounds")
	var regions0: Dictionary = s.regions.duplicate()
	var images0: int = s.images.size()
	var anims0: int = s.anims.size()
	var atlas0 = s.atlas
	var img0: Image = s.atlas_image
	var size0 := img0.get_size()
	var gtex0 = s.ground_tex
	var gn0: int = s.ground_names.size()
	var names: Array = regions0.keys()
	names.sort()
	var probe := {}
	for i in range(0, names.size(), maxi(names.size() / 32, 1)):
		probe[names[i]] = _px(img0, regions0[names[i]])
	s.set_extras([part])
	var moved := 0
	for n in regions0:
		if s.regions.get(n) != regions0[n]:
			moved += 1
	t.check(moved == 0, "%d base regions moved under extras" % moved)
	t.check(is_same(s.atlas, atlas0), "extras reuse the same atlas ImageTexture (handed-out AtlasTextures stay valid)")
	var changed := 0
	for n in probe:
		if _px(s.atlas_image, regions0[n]) != probe[n]:
			changed += 1
	t.check(changed == 0, "%d of %d probed base sprites changed pixels under extras" % [changed, probe.size()])
	var ex: Array = s.extra_names()
	t.check(ex.size() > 0, "extras added")
	var high := 0
	for n in ex:
		if not s.regions.has(n) or (s.regions[n] as Rect2i).position.y < size0.y:
			high += 1
	t.check(high == 0, "%d extras not packed below the base atlas" % high)
	t.check(s.ground_names.size() > gn0, "extra ground layers appended")
	for gname in part.ground_names:
		t.check(s.ground_layer(gname) >= 0, "extra ground %s is a layer" % gname)
	s.set_extras([])
	t.check(s.regions == regions0, "set_extras([]) restores the regions exactly (%d vs %d)" % [s.regions.size(), regions0.size()])
	t.check(s.images.size() == images0 and s.anims.size() == anims0, "set_extras([]) drops every extra sprite and anim")
	t.check(is_same(s.atlas_image, img0) and s.atlas_image.get_size() == size0, "the base atlas image is back")
	t.check(is_same(s.ground_tex, gtex0) and s.ground_names.size() == gn0 and s.ground_images.size() == gn0, "the base ground array is back")
	t.check(is_same(s.atlas, atlas0) and s.extra_names().is_empty(), "same atlas texture, no extras")
	for n in probe:
		t.check(_px(s.atlas_image, regions0[n]) == probe[n], "base sprite %s pixels after restore" % n)
		break

# ---- the renderer -------------------------------------------------------------------------------------------

## A WorldGen stand-in: records which object generated what (the renderer must generate on its clone()).
class FakeGen extends RefCounted:
	var real
	var gen_ver := 1
	var civ_sites := {}
	var climate = null
	var is_clone := false
	var clones := 0
	var calls: Array = []

	func _init(r, c: bool = false) -> void:
		real = r
		gen_ver = r.gen_ver
		civ_sites = r.civ_sites
		climate = r.climate
		is_clone = c

	func clone():
		clones += 1
		return get_script().new(real.clone(), true)

	func generate_chunk2(cx: int, cy: int, eq_out: PackedInt32Array = PackedInt32Array()) -> Array:
		calls.append(Vector2i(cx, cy))
		return real.generate_chunk2(cx, cy, eq_out)

	func generate_chunk(cx: int, cy: int) -> PackedByteArray:
		calls.append(Vector2i(cx, cy))
		return real.generate_chunk(cx, cy)

func scene_test_bv_async_generates_on_a_clone(t) -> void:
	for ver in [2, 1]:
		var w = World.new(31, ver)
		var r = ChunkRenderer.new()
		r.async_gen = true
		t.root.add_child(r)
		r.setup(w)
		var fake := FakeGen.new(w.gen)
		w.gen = fake
		var c := Vector2((150 + 0.5) * CPX, (Defs.WORLD_HEIGHT_CHUNKS / 2 + 0.5) * CPX)
		r._pump_async(c.x, c.y, Vector2(1280, 720))
		var a = r._agen
		t.check(a != null and a is FakeGen and a.is_clone and not is_same(a, fake) and fake.clones == 1, "gen %d: the worker generator is world.gen.clone()" % ver)
		r.drain_async()
		t.check(a.calls.size() == 1 and fake.calls.is_empty(), "gen %d: the worker generated on the clone (%d) never the world's gen (%d)" % [ver, a.calls.size(), fake.calls.size()])
		if a.calls.size() == 1:
			var k: Vector2i = a.calls[0]
			var ref = World.new(31, ver)
			t.check(w.has_chunk(k.x, k.y) and w.get_chunk(k.x, k.y) == ref.get_chunk(k.x, k.y), "gen %d: adopted bytes = a sync world's" % ver)
			if ver >= 2:
				t.check(w.biome_chunk(k.x, k.y) == ref.biome_chunk(k.x, k.y), "gen 2: adopted biome bytes = a sync world's")
		r._pump_async(c.x, c.y, Vector2(1280, 720))
		r.drain_async()
		t.check(is_same(r._agen, a) and fake.clones == 1 and fake.calls.is_empty() and a.calls.size() == 2, "gen %d: one clone per world, reused" % ver)
		w.gen = fake.real
		r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0

func scene_test_bv_gen2_idmap_follows_biome(t) -> void:
	var w = _gen2()
	var ks := _find_mixed(3)
	t.check(ks.size() >= 1, "border chunks found on seed %d gen 2: %s" % [SEED2, ks])
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	r.setup(w)
	r.drain_bake()                                 # the landing bake runs on the workers; install it now
	var p = r.planet
	t.check(p != null and not p.gen1 and p.biomes == w.biome_set(), "the renderer's planet is the world's set")
	var keys: Array = []
	for k: Vector2i in ks:
		for d in [Vector2i.ZERO, Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			if not keys.has(k + d):
				keys.append(k + d)
	var bad := 0
	var first := ""
	var slots := {}
	for k: Vector2i in keys:
		_block(w, k)
		var ids: PackedByteArray = r.id_map(k)
		for j in MAP:
			for i in MAP:
				var wx := k.x * N - 1 + i
				var wy := k.y * N - 1 + j
				var tt: int = w.tile(wx, wy)
				var sl := 0 if wy < 0 or wy >= Defs.WORLD_H else int(p.row_of[w.biome(wx, wy)])
				slots[sl] = true
				var want: int = p.lut[sl * 16 + tt]
				if ids[j * MAP + i] != want:
					bad += 1
					if first == "":
						first = "chunk %s px (%d, %d): id %d, want %d (terrain %d, row %d)" % [k, i, j, ids[j * MAP + i], want, tt, sl]
	t.check(bad == 0, "%d id map tiles off their biome's material id; first %s" % [bad, first])
	t.check(slots.size() >= 2, "the border chunks span %d material rows" % slots.size())
	print("BIOVIEW id map: %d chunks (%d border) checked tile by tile, rows %s" % [keys.size(), ks.size(), slots.keys()])
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0

func scene_test_bv_landing_rebake(t) -> void:
	var w1 = World.new(SEED2)
	var w2 = _gen2()
	var ks := _find_mixed(1)
	var k0: Vector2i = ks[0] if ks.size() > 0 else Vector2i(150, Defs.WORLD_HEIGHT_CHUNKS / 2)
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	Bake.reset()
	r.setup(w1)
	var c := Vector2((k0.x + 0.5) * CPX, (k0.y + 0.5) * CPX)
	r.set_origin(snappedf(c.x, CPX), snappedf(c.y, CPX))
	var view := Vector2(1920, 1080) / 0.5
	for i in 400:
		r.update_view(c.x, c.y, view)
	var live: int = r.loaded_count()
	t.check(live > 0 and r.planet.gen1, "gen 1 view loaded (%d chunks)" % live)
	for k: Vector2i in r._live.keys():
		_block(w2, k)
	var b0 := Bake.bakes
	var mat0: ShaderMaterial = r._base
	var t_land := Time.get_ticks_usec()
	r.setup(w2)
	var call_ms := (Time.get_ticks_usec() - t_land) / 1000.0
	var kept := 0
	for spr: Sprite2D in r._live.values():
		if (spr.material as ShaderMaterial).get_shader_parameter("layer_of") == mat0.get_shader_parameter("layer_of"):
			kept += 1
	t.check(r.bake_pending() and r.planet.gen1 and is_same(r._base, mat0) and kept == live,
			"landing: the bake runs on the workers; the view keeps drawing the gen 1 material (%d of %d chunks)" % [kept, live])
	# Keep "drawing" until the workers are done: the swap happens inside update_view, in one call.
	var frames := 0
	var worst := 0.0
	var swap_call := 0.0
	while r.bake_pending() and Time.get_ticks_usec() - t_land < 30000000:
		var f0 := Time.get_ticks_usec()
		r.update_view(c.x, c.y, view)
		var f_ms := (Time.get_ticks_usec() - f0) / 1000.0
		if r.bake_pending():
			worst = maxf(worst, f_ms)
			frames += 1
			OS.delay_msec(5)
		else:
			swap_call = f_ms
	var p = r.planet
	t.check(not r.bake_pending() and not p.gen1 and Bake.bakes == b0 + 1 and r.loaded_count() == live,
			"landing bakes the planet once (swapped after %d frames) and keeps the %d live chunks" % [frames, live])
	var same := 0
	for spr: Sprite2D in r._live.values():
		var lo_now: PackedInt32Array = (spr.material as ShaderMaterial).get_shader_parameter("layer_of")
		if lo_now != mat0.get_shader_parameter("layer_of") and lo_now.size() == TM.MAT_COUNT:
			same += 1
	t.check(same == live, "every live chunk switched to the planet's material (%d of %d)" % [same, live])
	var lay := 0
	for spr: Sprite2D in r._live.values():
		if (spr.material as ShaderMaterial).get_shader_parameter("layer_of") == r._base.get_shader_parameter("layer_of"):
			lay += 1
	t.check(lay == live, "all %d live chunks swapped in the same call (%d on the new table)" % [live, lay])
	var baked: Array = []
	for sl in p.keys.size():
		if p.baked[sl]:
			baked.append("%s %.1f ms" % [p.keys[sl], p.ms.get(p.keys[sl], -1.0)])
	var async_ms: float = r.landing_bake_ms
	print("BIOVIEW landing re-bake: %.1f ms on the main thread (setup %.1f ms + swap call %.1f ms, swap itself %.1f ms; %d live chunks refilled; set %s; baked %s; extras %.1f ms, atlas pack on the workers %.1f ms); workers %.1f ms wall, swap %.1f ms after landing; worst update_view while baking %.2f ms over %d calls; bake total %.1f ms" % [
			async_ms, call_ms, swap_call, r.landing_swap_ms, live, p.keys, baked, p.ms.get("extras", -1.0),
			p.ms.get("pack", -1.0), p.ms.get("work", -1.0), r.landing_wait_ms, worst, frames, p.ms.get("total", -1.0)])
	for i in 4:
		r.update_view(c.x, c.y, view)
	t.check(Ambient.view_biome == w2.biome(floori(c.x / Defs.TILE_PX), floori(c.y / Defs.TILE_PX)), "the weather follows the biome under the camera")
	r.setup(w1)
	t.check(r.planet.gen1 and Art.get_set().extra_names().is_empty(), "back on a gen 1 world: the base set and today's material")
	t.check(r._base.get_shader_parameter("mirror_mask_hi") == 0, "gen 1 material again")
	r.update_view(c.x, c.y, view)
	t.check(Ambient.view_biome == 0, "gen 1 weather biome 0")
	# Before/after: the same landing with the bake on the main thread (async_bake off: this lane's old path).
	Bake.reset()
	r.async_bake = false
	r.setup(w2)
	var sync_ms: float = r.landing_bake_ms
	t.check(not r.bake_pending() and not r.planet.gen1 and r.planet.biomes == w2.biome_set(), "sync landing installs inside setup")
	print("BIOVIEW landing main-thread freeze: sync %.1f ms -> async %.1f ms (%.1f%%)" % [sync_ms, async_ms, 100.0 * async_ms / maxf(sync_ms, 0.001)])
	t.check(async_ms < 0.25 * sync_ms, "the landing freeze is gone: async %.1f ms vs sync %.1f ms on the main thread" % [async_ms, sync_ms])
	r.async_bake = true
	r.setup(w1)
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0

func scene_test_bv_gen2_chunk_build_budget(t) -> void:
	var w = _gen2()
	var ks := _find_mixed(2 * Gate.ROUNDS)
	t.check(ks.size() >= 1, "border chunks to time (%d)" % ks.size())
	if ks.is_empty():
		return
	for k: Vector2i in ks:
		_block(w, k)
	var r = ChunkRenderer.new()
	r.async_gen = false
	t.root.add_child(r)
	r.setup(w)
	r.drain_bake()
	# Lane test-tools: 2 chunks x 3 rounds was a ~2 ms sample, so one slow moment on a cloud runner read as over budget.
	# Now every pass times the calibration and then the same chunks, and each keeps its fastest pass: a short stall
	# can't reach the result, a build that really got slower is slower in every pass.
	# COLONY_BUILD_SLOWDOWN=<n> builds each chunk n times (tests only: proof that this gate still catches a slower build).
	var reps := maxi(1, OS.get_environment("COLONY_BUILD_SLOWDOWN").to_int())
	var cal := INF
	var ms: Array = []
	for k in ks:
		ms.append(INF)
	for pass_i in BUILD_PASSES + 1:
		var c := Gate.calibrate()
		if pass_i > 0:                                # pass 0 only warms up
			cal = minf(cal, c)
		for i in ks.size():
			var t0 := Time.get_ticks_usec()
			for rep in reps:
				r._slot_cache.clear()                    # a fresh border chunk: the slow, mixed path
				var spr := Sprite2D.new()
				spr.material = r._base.duplicate()
				r._fill(ks[i], spr)
				spr.free()
			if pass_i > 0:
				ms[i] = minf(ms[i], (Time.get_ticks_usec() - t0) / 1000.0)
	var best_ms := 0.0
	for x: float in ms:
		best_ms += x / ks.size()
	var best := best_ms / cal
	print("PERF ratio chunk build gen 2 border: %.3f (%.2f ms per chunk, calibration %.2f ms, %d chunks x %d passes; budget %.2f)" % [
		best, best_ms, cal, ks.size(), BUILD_PASSES, Gate.BUILD_BUDGET])
	t.check(best <= Gate.BUILD_BUDGET, "gen 2 border chunk build %.2f ms = %.3f x calibration > budget %.2f" % [best_ms, best, Gate.BUILD_BUDGET])
	r.queue_free()
	Bake.reset()
	Ambient.view_biome = 0
