extends RefCounted
## Builds the ShaderMaterial for game/art/terrain.gdshader from the ArtSet ground layers and the
## per-terrain look table below. Phase 2: the chunk renderer gives each chunk sprite an id map with a
## 1-tile apron (34x34) and sets map_tiles / origin_tiles per chunk (or per instance).

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const T = Defs.Terrain
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const MAT_COUNT := 64        # material ids: 0-15 = terrain ids (slot 0), 16 + 8 x (slot - 1) + kind (BIOMES_CONTRACT.md section 7)
const EDIT_KIND := 7         # shader kind of the edit terrains (dirt, gravel, farmland, crops): no kind, never water or high ground
## Biomes.Kind -> the slot 0 terrain whose look an unbaked biome slot copies for that kind (SPARE: grass).
const KIND_REP := [T.GRASS, T.FOREST, T.ROCK, T.SAND, T.WATER, T.MOUNTAIN, T.ICE, T.GRASS]

## Per ground material: [priority, spread px, edge wobble px, edge colour]. Higher priority spills
## over lower. Object terrains (bush, boulder, stump, crops) inherit their ground's entry.
static func look() -> Dictionary:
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

## The 64 material rows of a planet with no biome table: ids 0-15 = today's looks (`look()` by
## Art.ground_name), ids 16-63 = copies of slot 0's row for their kind, so an unbaked slot draws exactly
## like slot 0 (BIOMES_CONTRACT.md section 7). Row = [ground layer name, prio, spread, wobble, edge Color].
static func base_rows() -> Array:
	var lk := look()
	var rows: Array = []
	for id in MAT_COUNT:
		var t: int = id if id < Defs.TERRAIN_COUNT else KIND_REP[(id - Defs.TERRAIN_COUNT) % 8]
		var g := Art.ground_name(t)
		var e: Array = lk[g]
		rows.append([g, e[0], e[1], e[2], e[3]])
	return rows

## Material id -> the shader's kind code: Biomes.kind_of for the shared ids (edit kinds, which have no kind,
## get EDIT_KIND: never water or high ground), (id - 16) % 8 for the biome ids.
static func kinds() -> PackedInt32Array:
	var out := PackedInt32Array()
	for id in MAT_COUNT:
		if id < Defs.TERRAIN_COUNT:
			var k := Biomes.kind_of(id)
			out.append(k if k >= 0 else EDIT_KIND)
		else:
			out.append((id - Defs.TERRAIN_COUNT) % 8)
	return out

const BIO_SLOTS := 6          # planet biome slots 1-6 (the shader's bio_* arrays, index slot - 1)
const SHADER := "res://game/art/terrain.gdshader"

static var _variants := {}    # NO_SHEETS + 2 x NO_SLOTS -> Shader (main thread only, like make())

## terrain.gdshader with the biome code a material never uses compiled out: no_sheets drops the cliff-sheet
## branches (no slot has a sheet), no_slots makes every id draw slot 0's water / cliff looks (every slot's
## looks equal slot 0's). Same pixels as the full shader for such a material; the full one costs ~3% FPS on
## llvmpipe in a gen 1 world (lane bio-int-perf) for branches that never run.
static func shader_for(no_sheets: bool, no_slots: bool) -> Shader:
	var key := int(no_sheets) + 2 * int(no_slots)
	if _variants.has(key):
		return _variants[key]
	var sh: Shader = load(SHADER)
	if key != 0:
		var head := "shader_type canvas_item;"
		var code := sh.code
		if not code.begins_with(head):
			push_error("terrain.gdshader must start with '%s'; using the full shader" % head)
		else:
			sh = Shader.new()
			sh.code = head + ("\n#define NO_SHEETS" if no_sheets else "") + ("\n#define NO_SLOTS" if no_slots else "") \
				+ code.substr(head.length())
	_variants[key] = sh
	return sh

## The terrain material. rows / kind (64 each, biome_bake.gd's planet table) default to base_rows() / kinds():
## a gen 1 world draws ids 0-15 exactly as before the biome ids existed. extras (biome_bake.gd Planet.extras,
## slot -> {} or the slot biome's proof panel looks: cliff, cells, foam, shallow, cliff_top, nomirror) set the
## shader's per-slot water and cliff looks; a slot without them draws slot 0's (the scalar uniforms).
static func make(s, zoom: float = 2.0, rows: Array = [], kind := PackedInt32Array(), extras: Array = []) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	if rows.is_empty():
		rows = base_rows()
	if kind.is_empty():
		kind = kinds()
	var layer_of := PackedInt32Array()
	var prio := PackedFloat32Array()
	var spread := PackedFloat32Array()
	var wobble := PackedFloat32Array()
	var edge := PackedVector4Array()
	for id in MAT_COUNT:
		var e: Array = rows[id]
		layer_of.append(maxi(s.ground_layer(e[0]), 0))
		prio.append(e[1]); spread.append(e[2]); wobble.append(e[3])
		var c: Color = e[4]
		edge.append(Vector4(c.r, c.g, c.b, 1.0))
	m.set_shader_parameter("ground", s.ground_tex)
	m.set_shader_parameter("layer_of", layer_of)
	m.set_shader_parameter("prio", prio)
	m.set_shader_parameter("spread", spread)
	m.set_shader_parameter("wobble", wobble)
	m.set_shader_parameter("edge_col", edge)
	set_kinds(m, kind)
	m.set_shader_parameter("cliff_layer", s.ground_layer("cliff"))
	var bx := bio_params(s, extras)
	m.shader = shader_for(not bx["sheets"], not bx["slots"])
	for k in bx:
		if k in ["nomirror", "sheets", "slots"]:
			continue
		m.set_shader_parameter(k, bx[k])
	var nomirror: Array = bx["nomirror"]
	var mirror := 0
	var mirror_hi := 0
	var lk := look()
	for g in ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "dirt", "gravel"]:
		if s.ground_layer(g) >= 0:
			mirror |= 1 << s.ground_layer(g)
	for id in range(Defs.TERRAIN_COUNT, MAT_COUNT):     # a planet biome's ground layers (kinds 0-6) tile like grass
		var L: int = s.ground_layer(rows[id][0])
		if kind[id] <= Biomes.Kind.ICE and L >= 0 and L < 64 and not lk.has(rows[id][0]) \
				and not (rows[id][0] in nomirror[(id - Defs.TERRAIN_COUNT) / 8]):
			if L < 32:
				mirror |= 1 << L
			else:
				mirror_hi |= 1 << (L - 32)
	m.set_shader_parameter("mirror_mask", mirror)
	m.set_shader_parameter("mirror_mask_hi", mirror_hi)
	m.set_shader_parameter("zoom", zoom)
	m.set_shader_parameter("foam_col", P.FOAM)
	m.set_shader_parameter("shallow_col", P.WATER[3])
	m.set_shader_parameter("deep_col", P.WATER[0].lerp(P.WATER[1], 0.35))   # OCEANS: deep ocean (gen 2)
	m.set_shader_parameter("shadow_col", P.SHADOW)
	m.set_shader_parameter("cliff_top_col", P.MOUNTAIN[4])
	m.set_shader_parameter("ink", P.INK)
	return m

## The shader's kind_of (material id -> kind) plus the same water / high-ground kinds as the bit masks its
## per-pixel tests read (water_lo / water_hi, high_lo / high_hi: bit id & 31, ids 0-31 / 32-63).
static func set_kinds(m: ShaderMaterial, kind: PackedInt32Array) -> void:
	m.set_shader_parameter("kind_of", kind)
	var kb := [0, 0, 0, 0]
	for id in mini(kind.size(), MAT_COUNT):
		if kind[id] == Biomes.Kind.WATER or kind[id] == Biomes.Kind.HIGH:
			kb[(2 if kind[id] == Biomes.Kind.HIGH else 0) + (id >> 5)] |= 1 << (id & 31)
	for i in 4:
		m.set_shader_parameter(["water_lo", "water_hi", "high_lo", "high_hi"][i], kb[i] - (1 << 32 if kb[i] >= 1 << 31 else 0))

## The shader's per-slot uniforms (bio_cliff_layer, bio_cliff_cells, bio_foam, bio_shallow, bio_cliff_top, index
## slot - 1) from Planet.extras, plus "nomirror" (index slot - 1 -> layer names; not a uniform). A slot with no
## extras, or a cliff layer missing from the set, keeps slot 0's look (the "cliff" layer, no sheet). "sheets" /
## "slots" (not uniforms): some slot has a cliff sheet / some slot's looks differ from slot 0's (shader_for).
static func bio_params(s, extras: Array) -> Dictionary:
	var cl := PackedInt32Array()
	var cells := PackedInt32Array()
	var foam := PackedColorArray()
	var shallow := PackedColorArray()
	var top := PackedColorArray()
	var nomirror: Array = []
	var base_cliff: int = s.ground_layer("cliff")
	for i in BIO_SLOTS:
		var x: Dictionary = extras[i + 1] if i + 1 < extras.size() and extras[i + 1] is Dictionary else {}
		var L: int = s.ground_layer(String(x.get("cliff", "cliff")))
		cl.append(L if L >= 0 else base_cliff)
		cells.append(int(x.get("cells", 0)) if L >= 0 else 0)
		foam.append(x.get("foam", P.FOAM))
		shallow.append(x.get("shallow", P.WATER[3]))
		top.append(x.get("cliff_top", P.MOUNTAIN[4]))
		nomirror.append(x.get("nomirror", []))
	var sheets := false
	var slots := false
	for i in BIO_SLOTS:
		sheets = sheets or cells[i] > 0
		slots = slots or cells[i] != 0 or cl[i] != base_cliff or foam[i] != P.FOAM or shallow[i] != P.WATER[3] or top[i] != P.MOUNTAIN[4]
	return {"bio_cliff_layer": cl, "bio_cliff_cells": cells, "bio_foam": foam, "bio_shallow": shallow,
		"bio_cliff_top": top, "nomirror": nomirror, "sheets": sheets, "slots": slots}

## R8 id map texture from a 2D array of terrain ids (rows of ints).
static func id_texture(rows: Array) -> ImageTexture:
	var h := rows.size()
	var w: int = rows[0].size()
	var im := Image.create_empty(w, h, false, Image.FORMAT_R8)
	for y in h:
		for x in w:
			im.set_pixel(x, y, Color8(rows[y][x], 0, 0))
	return ImageTexture.create_from_image(im)
