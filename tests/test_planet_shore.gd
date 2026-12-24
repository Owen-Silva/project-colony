extends RefCounted
## Lane planet-shore: on another planet water never looks like the land beside it, in every landscape and every ground x
## water palette, by day and by night, on the ground and on the map, and by lightness alone too (for eyes that do not tell
## the colours apart). The home look (palette 0) is not touched: its pixels are what the recipe draws. Lava stays lava, and
## what became water has no fire at its edge.

const Look = preload("res://tests/planet_shore_look.gd")
const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Art = preload("res://game/art/art.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const MapView = preload("res://game/map_view.gd")
const PlanetWater = preload("res://game/art/planet_water.gd")
const T = Defs.Terrain

## The least water must stand off its shore and its open ground, as [OKLab lightness apart, OKLab distance].
## Set by eye on the sheets of tools/planet_shore_sheet.gd: under these a lake is lost in its land. The night screen is
## about a quarter of the day's contrast (home's own lake: 0.02 to 0.12 there), so its numbers are smaller.
const DAY := Vector2(0.09, 0.12)
const NIGHT := Vector2(0.025, 0.038)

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
	var lava := {}                 # look -> what it came out as, where the recipe's lake is molten
	var cold := []                 # lava that is not warm any more
	var rims := []                 # moved lakes with a warm edge on a water that is not warm, or a foam lost in it
	for ids: Array in Look.GROUPS:
		for g in 3:
			for w in 4:
				var fo := (g + w) % 4          # the grass colours turn with the leaves in some landscapes: all four come up
				if g == 0 and w == 0:
					fo = 1                 # home's ground and water under other leaves (0 0 0 is home: its own test below)
				var p = Look.bake(ids, g, w, fo)
				MapView.refresh_palette(60000000)
				for b: int in ids:
					var what := "%s f%d g%d w%d" % [Biomes.key(b), fo, g, w]
					_pairs(what, ground, Look.mean(p, b, T.WATER), {"shore": Look.mean(p, b, T.SAND), "open ground": Look.mean(p, b, T.GRASS)})
					var im := MapView._palette_img
					_pairs(what, map, im.get_pixel(T.WATER, b), {"shore": im.get_pixel(T.SAND, b), "open ground": im.get_pixel(T.GRASS, b)})
					var f := MapView.palette_row_fallback(b, Params.pal_pack(fo, g, w))
					_pairs(what, quick, f[T.WATER], {"shore": f[T.SAND], "open ground": f[T.GRASS]})
					var pal := Params.pal_pack(fo, g, w)
					var water := PlanetWater.lab(Look.mean(p, b, T.WATER))
					var looks := Bake.slot_looks(b, pal)
					if not Bake.lava(b, pal).is_empty():
						lava[what] = Look.mean(p, b, T.WATER).to_html(false)
						for c: Color in [Look.mean(p, b, T.WATER), im.get_pixel(T.WATER, b), f[T.WATER], looks["shallow"], looks["foam"]]:
							var v := PlanetWater.lab(c)
							if v.y < 0.0 or v.z < 0.05:
								cold.append("%s %s" % [what, c.to_html(false)])
						if water.x > PlanetWater.lab(looks["shallow"]).x - 0.05:      # lighter than its own fire: a flat yellow sheet
							cold.append("%s is no darker than its glow" % what)
					elif Bake._moved_looks.has(b | pal << 8):
						var sh := PlanetWater.lab(looks["shallow"])
						var fm := PlanetWater.lab(looks["foam"])
						if not PlanetWater.warm(water) and (PlanetWater.warm(sh) or PlanetWater.warm(fm)) or fm.x < sh.x + 0.08:
							rims.append("%s water %s shallow %s foam %s" % [what, water, sh, fm])
	_report(t, "ground", ground)
	_report(t, "map", map)
	_report(t, "quick map", quick)
	print("SHORELAVA %s" % lava)
	t.check(lava.size() == 3, "volcanic's red pool is lava on each of its 3 grounds, no other lake is: %s" % [lava.keys()])
	t.check(cold.is_empty(), "lava stays lava, on the ground and on both maps (not: %s)" % ", ".join(cold))
	t.check(rims.is_empty(), "a moved lake's shallows and foam are its own water's (%d are not, e.g. %s)" % [rims.size(), "" if rims.is_empty() else rims[0]])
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

## The rule itself, on plain colours: nothing moves that stands apart, everything else ends up apart, one way for every
## colour of the ramp (its steps keep their order), and the foam stays the lightest line.
func test_planet_shore_the_move(t) -> void:
	var sand := Color("#a98f6a")
	var grass := Color("#7f8a4a")
	t.check(PlanetWater.shift(Color("#1c2e35"), sand, grass) == Vector3.ZERO, "a dark lake in a light land stays as it is")
	var bad := []
	var off := []
	for r in range(1, 10, 2):
		for g in range(1, 10, 2):
			for b in range(1, 10, 2):
				var c := Color(r * 0.1, g * 0.1, b * 0.1)
				var by := PlanetWater.shift(c, sand, grass)
				var w := PlanetWater.lab(PlanetWater.moved(c, by))
				for land in [sand, grass]:
					var dark := Look.apart(PlanetWater.moved(c, by), land, Look.MIDNIGHT)
					if absf(w.x - PlanetWater.lab(land).x) < PlanetWater.GAP_L - 0.02 or dark.x < NIGHT.x or dark.y < NIGHT.y:
						bad.append("%s %s, at night %s" % [c.to_html(false), w, dark])
				if PlanetWater.night(c).distance_to(Look.lab(Look.on_screen(c, Look.MIDNIGHT, 2))) > 0.005 \
						or PlanetWater.haze(c).distance_to(Look.lab(Look.on_screen(c, Look.MIDNIGHT, 3))) > 0.005 \
						or PlanetWater.day(c).distance_to(Look.lab(Look.on_screen(c, Look.NOON, 1, 2))) > 0.005:
					off.append(c.to_html(false))
	t.check(bad.is_empty(), "every water ends up off its land (%d do not, e.g. %s)" % [bad.size(), "" if bad.is_empty() else bad[0]])
	t.check(off.is_empty(), "the rule's day and night are the screen's (grade.gdshader; not for %d colours: %s)" % [off.size(), ", ".join(off.slice(0, 5))])
	for earth: Color in [Color("#466240"), Color("#5f3200"), Color("#8f8f92")]:       # olive, brown and grey, each in its own land
		var to := PlanetWater.lab(PlanetWater.moved(earth, PlanetWater.shift(earth, earth, grass)))
		t.check(to.z < 0.0 and Vector2(to.y, to.z).length() > 0.025, "a lake in the colour of its land comes out blue or teal, not %s" % to)
	var by := PlanetWater.shift(sand, sand, grass)
	var ramp := ["#382a2e", "#553a3a", "#744f45", "#946b56"]
	var last := -1.0
	for h: String in ramp:
		var l := PlanetWater.lab(PlanetWater.moved(Color(h), by)).x
		t.check(l > last, "the ramp keeps its order at %s" % h)
		last = l
	var shallow := PlanetWater.moved(Color("#946b56"), by)
	var foam := PlanetWater.lab(PlanetWater.foam(sand, by, sand, shallow, PlanetWater.moved(sand, by))).x
	t.check(foam > PlanetWater.lab(sand).x + 0.08 and foam > PlanetWater.lab(shallow).x + 0.08, "the foam is lighter than the shore and the shallows")
	var fire := Color("#f2862e")
	var pool := Color("#743a20")
	var rock := Color("#322d3b")
	var ash := Color("#8f8687")
	var hot := PlanetWater.lab(PlanetWater.moved(pool, PlanetWater.shift(pool, rock, ash, fire)))
	t.check(hot.x > PlanetWater.lab(pool).x and hot.y > 0.05 and hot.z > 0.05, "lava too near its rock glows brighter: %s" % hot)
	for land: Array in [[rock, ash], [Color("#41262a"), Color("#9d8071")], [Color("#4c4747"), Color("#afa997")]]:      # volcanic's three grounds
		var c := PlanetWater.moved(pool, PlanetWater.shift(pool, land[0], land[1], fire))
		var least := 9.0
		for l: Color in land:
			for sky in 4:
				least = minf(least, Look.apart(c, l, Look.MIDNIGHT, sky).x)
		t.check(least >= NIGHT.x and PlanetWater.lab(c).x < PlanetWater.lab(fire).x - 0.05, "lava stands off rock and ash under every night sky and stays redder than its fire: %s, %.3f" % [c.to_html(false), least])
	t.check(PlanetWater.lab(PlanetWater.moved(pool, PlanetWater.shift(pool, rock, ash))).z < 0.0, "the same red without a fire is a lake: water")
	t.check(PlanetWater.shift(pool, Color("#e0d8c8"), Color("#141018"), fire) == Vector3.ZERO, "lava far from its land stays as it is")
	t.check(not PlanetWater.molten(Color("#225b5d"), fire) and not PlanetWater.molten(Color("#4c6b20"), fire), "a teal or a green spring with a fiery rim is no lava")
	var spring := PlanetWater.moved(Color("#4c869f"), Vector3(-0.2, 0, 0))
	t.check(not PlanetWater.warm(PlanetWater.lab(PlanetWater.shallows(fire, Vector3(-0.2, 0, 0), spring)))
		and not PlanetWater.warm(PlanetWater.lab(PlanetWater.foam(Color("#ffc94a"), Vector3(-0.2, 0, 0), rock, spring, spring))), "a moved blue spring loses its fiery rim")
	t.check(PlanetWater.moved(sand, Vector3.ZERO) == sand, "no move: the very same colour")
	var im := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	im.fill(sand)
	im.set_pixel(3, 3, Color(0.2, 0.3, 0.4, 0.0))
	var out := PlanetWater.move_image(im, by)
	t.check(out.get_pixel(0, 0).is_equal_approx(Color8(PlanetWater.moved(sand, by).r8, PlanetWater.moved(sand, by).g8, PlanetWater.moved(sand, by).b8)) and out.get_pixel(3, 3).a == 0.0, "an image moves as its colours do, alpha kept")
