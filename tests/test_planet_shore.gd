extends RefCounted
## Lane planet-shore: on another planet water never looks like the land beside it, in every landscape and every ground x
## water palette, by day and by night, on the ground and on the map, and by lightness alone too (for eyes that do not tell
## the colours apart). The home look (palette 0) is not touched: its pixels are what the recipe draws.

const Look = preload("res://tests/planet_shore_look.gd")
const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const MapView = preload("res://game/map_view.gd")
const T = Defs.Terrain

## The least water must stand off its shore and its open ground, as [OKLab lightness apart, OKLab distance].
const DAY := Vector2(0.10, 0.12)
const NIGHT := Vector2(0.05, 0.06)

func _pairs(what: String, seen: Dictionary, water: Color, land: Dictionary) -> void:
	for l: String in land:
		for sky in 4:
			for sun in 3:
				for night in [false, true]:
					var a := Look.apart(water, land[l], Look.MIDNIGHT if night else Look.NOON, sky, sun)
					var need: Vector2 = NIGHT if night else DAY
					var k := "%s %s" % ["night" if night else "day", l]
					var s: Array = seen.get_or_add(k, [9.0, "", 9.0, ""])
					if a.x < s[0]:
						s[0] = a.x
						s[1] = what
					if a.y < s[2]:
						s[2] = a.y
						s[3] = what
					if a.x < need.x or a.y < need.y:
						seen.get_or_add("low", {})[what] = "%s: lightness %.3f, colour %.3f" % [k, a.x, a.y]

func _report(t, name: String, seen: Dictionary) -> void:
	for k in seen:
		if k != "low":
			print("SHOREMIN %s %s: lightness %.3f (%s), colour %.3f (%s)" % ([name, k] + seen[k]))
	var low: Dictionary = seen.get("low", {})
	for w in low:
		print("SHORELOW %s %s %s" % [name, w, low[w]])
	t.check(low.is_empty(), "%s: water stands off the land beside it (%d pairs do not, e.g. %s)" % [name, low.size(),
		"" if low.is_empty() else "%s %s" % [low.keys()[0], low.values()[0]]])

func test_planet_shore_water_stands_off_the_land(t) -> void:
	var ground := {}
	var map := {}
	var quick := {}
	for ids: Array in Look.GROUPS:
		for g in 3:
			for w in 4:
				if g == 0 and w == 0:
					continue            # the home look: its own test below
				var p = Look.bake(ids, g, w)
				MapView.refresh_palette(60000000)
				for b: int in ids:
					var what := "%s g%d w%d" % [Biomes.key(b), g, w]
					_pairs(what, ground, Look.mean(p, b, T.WATER), {"shore": Look.mean(p, b, T.SAND), "open ground": Look.mean(p, b, T.GRASS)})
					var im := MapView._palette_img
					_pairs(what, map, im.get_pixel(T.WATER, b), {"shore": im.get_pixel(T.SAND, b), "open ground": im.get_pixel(T.GRASS, b)})
					var f := MapView.palette_row_fallback(b, Params.pal_pack(0, g, w))
					_pairs(what, quick, f[T.WATER], {"shore": f[T.SAND], "open ground": f[T.GRASS]})
	_report(t, "ground", ground)
	_report(t, "map", map)
	_report(t, "quick map", quick)
	Bake.reset()
	MapView.refresh_palette(60000000)

func test_planet_shore_home_look_is_the_recipes(t) -> void:
	for ids: Array in Look.GROUPS:
		var p = Look.bake(ids, 0, 0)
		var bad := []
		for b: int in ids:
			var rec = Bake.recipe_for(b)
			var part = ArtSet.new()
			rec.build_variant(part, Art.ART_SEED, b, 0)
			var row: Array = p.rows[p.mat(p.row_of[b], T.WATER)]
			var li: int = part.ground_layer(row[0])
			var here: Image = Art.get_set().ground_images[Art.get_set().ground_layer(row[0])]
			if li < 0 or (part.ground_images[li] as Image).get_data() != here.get_data():
				bad.append(Biomes.key(b))
		t.check(bad.is_empty(), "the home look's water is the recipe's own pixels (not: %s)" % ", ".join(bad))
	Bake.reset()
