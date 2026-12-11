extends RefCounted
## Lane bio-int-bake: every earth biome draws its accepted art in the game. For each of the 13 earth biomes
## in a planet slot: the bake uses that biome's recipe grounds (its own ground layers, not slot 0's temperate
## rows); the slot's water / cliff looks (biome_bake.gd Planet.extras) equal its proof panel's values
## (cliff, cliff_cells, shallow, foam, cliff_top, nomirror, rain) and reach the terrain material's per-slot
## uniforms; nomirror layers stay out of the mirror masks. A gen 1 (all temperate) planet gives exactly today's
## material params, and every bio_* uniform defaults to slot 0's look. Every test that bakes ends with
## Bake.reset(): the other files see the base art set.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Art = preload("res://game/art/art.gd")
const P = preload("res://game/art/palette.gd")
const TM = preload("res://game/art/terrain_material.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const B = Biomes.B
const TC := Defs.TERRAIN_COUNT
const LOOKS := ["cliff", "cells", "shallow", "foam", "cliff_top", "nomirror", "rain"]
## Planets covering the 13 earth biomes (slot 0 temperate; slots 1-6).
const SETS := [[0, 1, 2, 3, 4, 5, 6], [0, 7, 8, 9, 10, 11, 12], [0, 13]]
## Spot values read off the accepted proof panels (recipe panels()), so a wrong panel lookup cannot pass.
const SPOT := {
	"highlands": {"cliff": "highlands_cliff", "cells": 4},
	"desert": {"cliff": "desert_cliff", "cells": 0},
	"badlands": {"cliff": "badlands_cliff", "cells": 0},
	"volcanic": {"cliff": "volcanic_cliff", "cells": 0},
	"tundra": {"cliff": "cliff", "cells": 0},
	"jungle": {"rain": 0.3},
	"swamp": {"shallow": Color("#5f9c7e"), "foam": Color("#cfdca6")},
	"bamboo": {"shallow": Color("#5fa89a"), "foam": Color("#d6ecdc")},
	"steppe": {"cliff": "cliff", "cells": 0, "rain": 0.0},
}

## The proof panel of biome b (its recipe's panels() entry with id = Biomes.key(b)), or {}.
static func _panel(b: int) -> Dictionary:
	var rec = Bake.recipe_for(b)
	if rec == null:
		return {}
	for p: Dictionary in rec.panels():
		if String(p.get("id", "")) == Biomes.key(b):
			return p
	return {}

## The looks a slot of biome b must get at palette 0: the panel's keys, with biomes_sample.gd's Hub defaults.
static func _want(b: int) -> Dictionary:
	var p := _panel(b)
	if p.is_empty():
		return {}
	return {
		"cliff": String(p.get("cliff", "cliff")),
		"cells": int(p.get("cliff_cells", 0)),
		"shallow": p.get("shallow", P.WATER[3]),
		"foam": p.get("foam", P.FOAM),
		"cliff_top": p.get("cliff_top", P.MOUNTAIN[4]),
		"nomirror": p.get("nomirror", ["cliff", "farmland"]),
		"rain": float(p.get("rain", 0.0)),
	}

static func _same(a, b) -> bool:
	if a is Color and b is Color:
		return (a as Color).is_equal_approx(b)
	if a is float or b is float:
		return is_equal_approx(float(a), float(b))
	return a == b

func test_bb_every_earth_biome_has_recipe_and_panel(t) -> void:
	for b: int in Biomes.EARTH_POOL:
		if b == B.TEMPERATE:
			continue
		var k := Biomes.key(b)
		var rec = Bake.recipe_for(b)
		t.check(rec != null, "%s has a recipe" % k)
		if rec == null:
			continue
		var g: Dictionary = rec.grounds(b)
		t.check(not g.is_empty(), "%s recipe has grounds (%s)" % [k, rec.resource_path])
		t.check(Bake.methods_of(rec).has("build_variant") and Bake.methods_of(rec).has("panels"), "%s recipe has build_variant + panels" % k)
		t.check(not _panel(b).is_empty(), "%s has a proof panel with id %s" % [k, k])
		var w := _want(b)
		if w.is_empty():
			continue
		var got := Bake.slot_looks(b, 0)
		for key: String in LOOKS:
			t.check(got.has(key) and _same(got[key], w[key]), "%s looks %s = panel %s (got %s)" % [k, key, w.get(key), got.get(key)])
		var spot: Dictionary = SPOT.get(k, {})
		for key: String in spot:
			t.check(_same(got.get(key), spot[key]), "%s %s = %s (accepted panel; got %s)" % [k, key, spot[key], got.get(key)])

func test_bb_slots_bake_recipe_grounds_and_looks(t) -> void:
	Bake.reset()
	var s = Art.get_set()
	var base_names: PackedStringArray = s.ground_names.duplicate()
	var seen := {}
	for bs: Array in SETS:
		var p = Bake.planet(PackedByteArray(bs))
		t.check(not p.gen1 and p.extras.size() == bs.size(), "planet %s: gen 2, one extras entry per slot" % [bs])
		t.check(p.extras[0] is Dictionary and (p.extras[0] as Dictionary).is_empty(), "slot 0 keeps today's looks")
		var m := TM.make(s, 2.0, p.rows, p.kinds, p.extras)
		var cl: PackedInt32Array = m.get_shader_parameter("bio_cliff_layer")
		var cc: PackedInt32Array = m.get_shader_parameter("bio_cliff_cells")
		var fo: PackedColorArray = m.get_shader_parameter("bio_foam")
		var sh: PackedColorArray = m.get_shader_parameter("bio_shallow")
		var ct: PackedColorArray = m.get_shader_parameter("bio_cliff_top")
		var mw: Array = TM.MIRROR_WORDS.map(func(u): return int(m.get_shader_parameter(u)))
		var nr: int = TM.BIO_ROWS
		t.check(cl.size() == nr and cc.size() == nr and fo.size() == nr and sh.size() == nr and ct.size() == nr, "bio_* uniforms have %d rows" % nr)
		for sl in range(1, bs.size()):
			var b: int = bs[sl]
			var k := Biomes.key(b)
			seen[b] = true
			t.check(p.baked[sl] and p.keys[sl] == k, "%s slot %d baked" % [k, sl])
			# recipe grounds, not the temperate fallback
			var g: Dictionary = Bake.recipe_for(b).grounds(b)
			var own := 0
			for kd in 8:
				var row: Array = p.rows[TC + 8 * (sl - 1) + kd]
				var e = g.get(kd)
				if e is Array and e.size() >= 5 and not (String(e[0]) in base_names):
					t.check(s.ground_layer(e[0]) >= 0, "%s kind %d layer %s is baked" % [k, kd, e[0]])
					t.check(row[0] == e[0] and is_equal_approx(row[1], float(e[1]) + Bake.EDGE_STEP * sl) and is_equal_approx(row[2], float(e[2])) \
							and is_equal_approx(row[3], float(e[3])) and row[4] == e[4], "%s kind %d row %s = recipe grounds %s" % [k, kd, row, e])
					if row[0] != p.rows[TM.KIND_REP[kd]][0]:
						own += 1
				else:   # not restyled, or a base layer the slot part does not bake (finish keeps slot 0's row)
					t.check(row == p.rows[TM.KIND_REP[kd]], "%s kind %d (not restyled: %s) = slot 0's row" % [k, kd, e])
			t.check(own > 0, "%s draws its own ground layers (%d kinds), not the temperate rows" % [k, own])
			# the proof panel's looks
			var w := _want(b)
			var x: Dictionary = p.extras[sl]
			for key: String in LOOKS:
				t.check(x.has(key) and _same(x[key], w[key]), "%s slot %d extras %s = panel %s (got %s)" % [k, sl, key, w[key], x.get(key)])
			var L: int = s.ground_layer(w["cliff"])
			t.check(L >= 0, "%s cliff layer %s is in the set" % [k, w["cliff"]])
			t.check(cl[sl - 1] == L and cc[sl - 1] == int(w["cells"]), "%s bio_cliff_layer/cells %d/%d = %d/%d" % [k, cl[sl - 1], cc[sl - 1], L, w["cells"]])
			t.check(fo[sl - 1].is_equal_approx(w["foam"]) and sh[sl - 1].is_equal_approx(w["shallow"]) and ct[sl - 1].is_equal_approx(w["cliff_top"]),
					"%s bio_foam/shallow/cliff_top = the panel's" % k)
			for kd in 8:
				var ln: String = p.rows[TC + 8 * (sl - 1) + kd][0]
				if ln in w["nomirror"]:
					var NL: int = s.ground_layer(ln)
					var bit: int = (mw[NL >> 5] >> (NL & 31)) & 1 if NL >= 0 and NL < 128 else 0
					t.check(NL >= 0 and bit == 0, "%s nomirror layer %s (%d) is not mirrored" % [k, ln, NL])
		for sl in range(bs.size(), TM.BIO_ROWS + 1):
			t.check(cl[sl - 1] == s.ground_layer("cliff") and cc[sl - 1] == 0 and fo[sl - 1].is_equal_approx(P.FOAM),
					"unused row %d keeps row 0's cliff / water" % sl)
		Bake.reset()
	t.check(seen.size() == 13, "all 13 earth biomes baked in a slot (%d)" % seen.size())
	t.check(s.extra_names().is_empty(), "Bake.reset restores the base set")

func test_bb_palette_pick_recolours_looks_and_edges(t) -> void:
	var b: int = B.TAIGA
	var rec = Bake.recipe_for(b)
	var pal := 0
	for ch in ["water", "ground", "foliage"]:
		if int(rec.variants(b).get(ch, 0)) > 1:
			pal |= 1 << (2 * ["foliage", "ground", "water"].find(ch))
	t.check(pal != 0, "taiga has a palette variant")
	var map: Dictionary = rec.variant_map("taiga", rec.pal_dict(pal))
	t.check(not map.is_empty(), "taiga pal %d recolours" % pal)
	var raw := Bake.slot_looks(b, 0)
	var got := Bake.slot_looks(b, pal)
	for key in ["shallow", "foam", "cliff_top"]:
		var c: Color = raw[key]
		var k: int = rec.rgb24(c)
		var want: Color = Color(map[k].r, map[k].g, map[k].b, c.a) if map.has(k) else c
		t.check(got[key].is_equal_approx(want), "taiga pal %d %s %s -> %s (got %s)" % [pal, key, c, want, got[key]])
	Bake.reset()
	var p = Bake.planet(PackedByteArray([0, b]), PackedByteArray([0, pal]))
	var g: Dictionary = rec.grounds(b)
	var moved := 0
	for kd in 8:
		var e = g.get(kd)
		if not (e is Array and e.size() >= 5):
			continue
		var c: Color = e[4]
		var k: int = rec.rgb24(c)
		var want: Color = Color(map[k].r, map[k].g, map[k].b, c.a) if map.has(k) else c
		var row: Array = p.rows[TC + kd]
		t.check((row[4] as Color).is_equal_approx(want), "taiga pal %d kind %d edge %s -> %s (got %s)" % [pal, kd, c, want, row[4]])
		if not want.is_equal_approx(c):
			moved += 1
	t.check((p.extras[1] as Dictionary).get("shallow", Color()).is_equal_approx(got["shallow"]), "the planet slot gets the palette-picked looks")
	print("BIOINT palette pick taiga pal %d: %d edge colours recoloured" % [pal, moved])
	Bake.reset()

func test_bb_gen1_material_params_unchanged(t) -> void:
	Bake.reset()
	var s = Art.get_set()
	var p = Bake.planet(PackedByteArray([B.TEMPERATE]))
	t.check(p.gen1 and p.extras.size() == 1 and (p.extras[0] as Dictionary).is_empty(), "gen 1 planet: one empty extras slot")
	var m0 := TM.make(s, 2.0)
	var m1 := TM.make(s, 2.0, p.rows, p.kinds, p.extras)
	for u in ["layer_of", "prio", "spread", "wobble", "edge_col", "cliff_layer", "zoom", "foam_col", "shallow_col", "shadow_col",
			"cliff_top_col", "ink", "cliff_cells", "bio_cliff_layer", "bio_cliff_cells", "bio_foam", "bio_shallow", "bio_cliff_top"] \
			+ TM.MIRROR_WORDS + TM.WATER_WORDS + TM.HIGH_WORDS:
		t.check(m1.get_shader_parameter(u) == m0.get_shader_parameter(u), "gen 1 planet material %s = the default material's" % u)
	t.check(m0.get_shader_parameter("cliff_layer") == s.ground_layer("cliff"), "slot 0 cliff layer = cliff")
	t.check(m0.get_shader_parameter("cliff_cells") in [null, 0], "slot 0 cliff_cells stays unset / 0 (classic cliff)")
	t.check(m0.get_shader_parameter("foam_col") == P.FOAM and m0.get_shader_parameter("shallow_col") == P.WATER[3] \
			and m0.get_shader_parameter("cliff_top_col") == P.MOUNTAIN[4], "slot 0 water / lip colours unchanged")
	var mirror := 0
	for g in ["grass", "forest", "rock", "sand", "water", "mountain", "ice", "dirt", "gravel"]:
		if s.ground_layer(g) >= 0:
			mirror |= 1 << s.ground_layer(g)
	t.check(m0.get_shader_parameter("mirror_mask") == mirror and m0.get_shader_parameter("mirror_mask_hi") == 0 \
			and m0.get_shader_parameter("mirror_mask_2") == 0 and m0.get_shader_parameter("mirror_mask_3") == 0, "gen 1 mirror masks = main's")
	var cl: PackedInt32Array = m0.get_shader_parameter("bio_cliff_layer")
	var cc: PackedInt32Array = m0.get_shader_parameter("bio_cliff_cells")
	var fo: PackedColorArray = m0.get_shader_parameter("bio_foam")
	var sh: PackedColorArray = m0.get_shader_parameter("bio_shallow")
	var ct: PackedColorArray = m0.get_shader_parameter("bio_cliff_top")
	for i in TM.BIO_ROWS:
		t.check(cl[i] == s.ground_layer("cliff") and cc[i] == 0 and fo[i] == P.FOAM and sh[i] == P.WATER[3] and ct[i] == P.MOUNTAIN[4],
				"gen 1 bio slot %d = slot 0's looks" % (i + 1))
	Bake.reset()

func test_bb_shader_variant_compiles_out_unused_biome_code(t) -> void:
	Bake.reset()
	var s = Art.get_set()
	var full: Shader = load(TM.SHADER)
	t.check(TM.shader_for(false, false) == full, "full variant = the shader file itself")
	var m0 := TM.make(s, 2.0)
	var code: String = m0.shader.code
	t.check(code.contains("#define NO_SHEETS") and code.contains("#define NO_SLOTS"), "gen 1 material: sheet and slot code compiled out")
	t.check(code.replace("\n#define NO_SHEETS", "").replace("\n#define NO_SLOTS", "") == full.code, "lean = the shader file + two defines")
	t.check(TM.make(s, 2.0).shader == m0.shader, "one shared shader per variant")
	var p1 = Bake.planet(PackedByteArray([B.TEMPERATE]))
	t.check(TM.make(s, 2.0, p1.rows, p1.kinds, p1.extras).shader == m0.shader, "gen 1 planet material: the lean shader")
	var any_sheet := false
	var any_full := false
	for bs: Array in SETS:
		var p = Bake.planet(PackedByteArray(bs))
		var m := TM.make(s, 2.0, p.rows, p.kinds, p.extras)
		var cl: PackedInt32Array = m.get_shader_parameter("bio_cliff_layer")
		var cc: PackedInt32Array = m.get_shader_parameter("bio_cliff_cells")
		var fo: PackedColorArray = m.get_shader_parameter("bio_foam")
		var sh: PackedColorArray = m.get_shader_parameter("bio_shallow")
		var ct: PackedColorArray = m.get_shader_parameter("bio_cliff_top")
		var sheets := false
		var same := true
		for i in TM.BIO_ROWS:
			sheets = sheets or cc[i] > 0
			same = same and cc[i] == 0 and cl[i] == s.ground_layer("cliff") and fo[i] == P.FOAM and sh[i] == P.WATER[3] and ct[i] == P.MOUNTAIN[4]
		var c: String = m.shader.code
		t.check(c.contains("#define NO_SHEETS") != sheets, "planet %s: sheet code compiled in iff a slot has a sheet (%s)" % [bs, sheets])
		t.check(c.contains("#define NO_SLOTS") == same, "planet %s: slot looks compiled out iff every slot looks like slot 0 (%s)" % [bs, same])
		any_sheet = any_sheet or sheets
		any_full = any_full or m.shader == full
	t.check(any_sheet and any_full, "some earth set needs the full shader (a cliff sheet slot)")
	Bake.reset()
