extends RefCounted
## Builds the ShaderMaterial for game/art/terrain.gdshader from the ArtSet ground layers and the
## per-terrain look table below. Phase 2: the chunk renderer gives each chunk sprite an id map with a
## 1-tile apron (34x34) and sets map_tiles / origin_tiles per chunk (or per instance).

const Defs = preload("res://sim/defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const T = Defs.Terrain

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

static func make(s, zoom: float = 2.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://game/art/terrain.gdshader")
	var lk := look()
	var layer_of := PackedInt32Array()
	var prio := PackedFloat32Array()
	var spread := PackedFloat32Array()
	var wobble := PackedFloat32Array()
	var edge := PackedVector4Array()
	for id in Defs.TERRAIN_COUNT:
		var g := Art.ground_name(id)
		var e: Array = lk[g]
		layer_of.append(maxi(s.ground_layer(g), 0))
		prio.append(e[0]); spread.append(e[1]); wobble.append(e[2])
		edge.append(Vector4(e[3].r, e[3].g, e[3].b, 1.0))
	m.set_shader_parameter("ground", s.ground_tex)
	m.set_shader_parameter("layer_of", layer_of)
	m.set_shader_parameter("prio", prio)
	m.set_shader_parameter("spread", spread)
	m.set_shader_parameter("wobble", wobble)
	m.set_shader_parameter("edge_col", edge)
	m.set_shader_parameter("water_id", T.WATER)
	m.set_shader_parameter("mountain_id", T.MOUNTAIN)
	m.set_shader_parameter("cliff_layer", s.ground_layer("cliff"))
	var mirror := 0
	for g in ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "dirt", "gravel"]:
		if s.ground_layer(g) >= 0:
			mirror |= 1 << s.ground_layer(g)
	m.set_shader_parameter("mirror_mask", mirror)
	m.set_shader_parameter("zoom", zoom)
	m.set_shader_parameter("foam_col", P.FOAM)
	m.set_shader_parameter("shallow_col", P.WATER[3])
	m.set_shader_parameter("shadow_col", P.SHADOW)
	m.set_shader_parameter("cliff_top_col", P.MOUNTAIN[4])
	m.set_shader_parameter("ink", P.INK)
	return m

## R8 id map texture from a 2D array of terrain ids (rows of ints).
static func id_texture(rows: Array) -> ImageTexture:
	var h := rows.size()
	var w: int = rows[0].size()
	var im := Image.create_empty(w, h, false, Image.FORMAT_R8)
	for y in h:
		for x in w:
			im.set_pixel(x, y, Color8(rows[y][x], 0, 0))
	return ImageTexture.create_from_image(im)
