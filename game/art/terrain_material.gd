extends RefCounted
## Builds the ShaderMaterial for game/art/terrain.gdshader from the ArtSet ground layers and the
## per-terrain look table below. Phase 2: the chunk renderer gives each chunk sprite an id map with a
## 1-tile apron (34x34) and sets map_tiles / origin_tiles per chunk (or per instance).

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const T = Defs.Terrain
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const MAT_COUNT := 128       # material ids: 0-15 = terrain ids (row 0), 16 + 8 x (row - 1) + kind (BIOMES_CONTRACT.md section 7)
const EDIT_KIND := 7         # shader kind of the edit terrains (dirt, gravel, farmland, crops): no kind, never water or high ground
## Biomes.Kind -> the row 0 terrain whose look an unbaked biome row copies for that kind (SPARE: grass).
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

## The 128 material entries of a planet with no biome table: ids 0-15 = today's looks (`look()` by
## Art.ground_name), ids 16-127 = copies of row 0's entry for their kind, so an unbaked row draws exactly
## like row 0 (BIOMES_CONTRACT.md section 7). Entry = [ground layer name, prio, spread, wobble, edge Color].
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

const BIO_ROWS := 14          # material rows 1-14 (the shader's bio_* arrays, index row - 1)
const SHADER := "res://game/art/terrain.gdshader"

static var _variants := {}    # NO_SHEETS + 2 x NO_SLOTS -> Shader (main thread only, like make())

## terrain.gdshader with the biome code a material never uses compiled out: no_sheets drops the cliff-sheet
## branches (no row has a sheet), no_slots makes every id draw row 0's water / cliff looks (every row's
## looks equal row 0's). Same pixels as the full shader for such a material; the full one costs ~3% FPS on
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

## The graphics driver builds a shader when it is drawn for the first time, which holds that one frame up (the first
## landing on another planet). So the looks other planets need are drawn once at the start, a few pixels nobody sees.
## A driver may build it again for another kind of picture or another way to read the id map, so they are drawn the ways
## chunk_renderer.gd draws the ground: straight on the screen, into the buffer (zoomed in), into the far tiles.
const WARM_WAYS := [[false, CanvasItem.TEXTURE_FILTER_NEAREST], [true, CanvasItem.TEXTURE_FILTER_NEAREST],
	[true, CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS]]      # [see-through picture, filter]

static func warm(host: Node, base: ShaderMaterial) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var n: int = Defs.CHUNK_SIZE + 2                # an id map as chunk_renderer.gd makes it
	var tex := ImageTexture.create_from_image(Image.create(n, n, false, Image.FORMAT_R8))
	for way in WARM_WAYS:
		var vp := SubViewport.new()
		vp.size = Vector2i(8, 8)
		vp.disable_3d = true
		vp.transparent_bg = way[0]
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		for v in [[false, false], [true, false]]:    # a cliff sheet always comes with looks of its own: no fourth kind
			var sh := shader_for(v[0], v[1])
			if sh == base.shader:
				continue
			var spr := Sprite2D.new()
			spr.texture = tex
			spr.centered = false
			spr.region_enabled = true
			spr.region_rect = Rect2(1, 1, Defs.CHUNK_SIZE, Defs.CHUNK_SIZE)
			spr.texture_filter = way[1]
			spr.material = base.duplicate()
			(spr.material as ShaderMaterial).shader = sh
			vp.add_child(spr)
		host.add_child(vp)
		RenderingServer.frame_post_draw.connect(vp.queue_free, CONNECT_ONE_SHOT)

## The terrain material. rows / kind (biome_bake.gd's planet table, MAT_COUNT each) default to base_rows() /
## kinds(); a shorter table (the art tools pass 64) is padded with base_rows() / kinds(). A gen 1 world draws ids
## 0-15 exactly as before the biome ids existed. extras (biome_bake.gd Planet.extras, row -> {} or the row biome's
## proof panel looks: cliff, cells, foam, shallow, cliff_top, nomirror) set the shader's per-row water and cliff
## looks; a row without them draws row 0's (the scalar uniforms).
static func make(s, zoom: float = 2.0, rows: Array = [], kind := PackedInt32Array(), extras: Array = []) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	if rows.size() < MAT_COUNT:
		var br := base_rows()
		rows = rows + br.slice(rows.size())
	if kind.size() < MAT_COUNT:
		kind = kind + kinds().slice(kind.size())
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
	var mw := [0, 0, 0, 0]       # mirror bit per ground layer 0-127 (bit L & 31 of word L >> 5)
	var lk := look()
	for g in ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "dirt", "gravel"]:
		if s.ground_layer(g) >= 0:
			mw[0] |= 1 << s.ground_layer(g)
	for id in range(Defs.TERRAIN_COUNT, MAT_COUNT):     # a planet biome's ground layers (kinds 0-6) tile like grass
		var L: int = s.ground_layer(rows[id][0])
		if kind[id] <= Biomes.Kind.ICE and L >= 0 and L < 128 and not lk.has(rows[id][0]) \
				and not (rows[id][0] in nomirror[(id - Defs.TERRAIN_COUNT) / 8]):
			mw[L >> 5] |= 1 << (L & 31)
	for i in 4:
		m.set_shader_parameter(MIRROR_WORDS[i], _i32(mw[i]))
	m.set_shader_parameter("zoom", zoom)
	m.set_shader_parameter("foam_col", P.FOAM)
	m.set_shader_parameter("shallow_col", P.WATER[3])
	m.set_shader_parameter("deep_col", P.TEAL[0].lerp(P.TEAL[1], 0.5))   # OCEANS: deep ocean (gen 2), look-lk3 teal
	m.set_shader_parameter("shadow_col", P.SHADOW)
	m.set_shader_parameter("cliff_top_col", P.MOUNTAIN[4])
	m.set_shader_parameter("ink", P.INK)
	return m

## The shader's mirror words (bit L & 31 of word L >> 5: ground layer L's 64 px cells may be mirrored) and kind
## words (bit id & 31 of word id >> 5: material id has that kind; ids past kind.size() have neither).
const MIRROR_WORDS := ["mirror_mask", "mirror_mask_hi", "mirror_mask_2", "mirror_mask_3"]
const WATER_WORDS := ["water_lo", "water_hi", "water_lo2", "water_hi2"]
const HIGH_WORDS := ["high_lo", "high_hi", "high_lo2", "high_hi2"]

## 32 low bits -> the shader's signed int.
static func _i32(v: int) -> int:
	return v - (1 << 32 if v >= 1 << 31 else 0)

## The water / high-ground kinds (Biomes.Kind) as the bit masks the shader's is_water / is_high read
## (WATER_WORDS / HIGH_WORDS: bit id & 31 of word id >> 5, ids 0-127). Per-pixel kind tests are ALU, never a
## uniform-array read.
static func set_kinds(m: ShaderMaterial, kind: PackedInt32Array) -> void:
	var water := [0, 0, 0, 0]
	var high := [0, 0, 0, 0]
	for id in mini(kind.size(), MAT_COUNT):
		if kind[id] == Biomes.Kind.WATER:
			water[id >> 5] |= 1 << (id & 31)
		elif kind[id] == Biomes.Kind.HIGH:
			high[id >> 5] |= 1 << (id & 31)
	for i in 4:
		m.set_shader_parameter(WATER_WORDS[i], _i32(water[i]))
		m.set_shader_parameter(HIGH_WORDS[i], _i32(high[i]))

## The shader's per-row uniforms (bio_cliff_layer, bio_cliff_cells, bio_foam, bio_shallow, bio_cliff_top, index
## row - 1) from Planet.extras, plus "nomirror" (index row - 1 -> layer names; not a uniform). A row with no
## extras, or a cliff layer missing from the set, keeps row 0's look (the "cliff" layer, no sheet). "sheets" /
## "slots" (not uniforms): some row has a cliff sheet / some row's looks differ from row 0's (shader_for).
static func bio_params(s, extras: Array) -> Dictionary:
	var cl := PackedInt32Array()
	var cells := PackedInt32Array()
	var foam := PackedColorArray()
	var shallow := PackedColorArray()
	var top := PackedColorArray()
	var nomirror: Array = []
	var base_cliff: int = s.ground_layer("cliff")
	for i in BIO_ROWS:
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
	for i in BIO_ROWS:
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
