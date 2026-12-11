extends RefCounted
## Lane v021-biomeview: the map and the minimap show biomes. Each region image keeps its terrain ids on top
## (unchanged: the map / minimap tests read them) and the tile's biome id below; the palette has one row per
## biome (row 0 = TEMPERATE = the plain terrain colours). View only: nothing here touches the sim.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const MapView = preload("res://game/map_view.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")

## A sim on world generation `gen` with a 3x3-region block around the hero explored, and its map regions built.
func _built(seed_: int, gen: int) -> Array:
	var s = Sim.new()
	s.new_game(seed_, -1, -1, gen)
	s.step()
	var ht: Vector2i = s.hero_tile()
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var n := Defs.CHUNK_SIZE
	var r0 := maxi(0, ht.y - 384) / n
	var r1 := mini(Defs.WORLD_H - 1, ht.y + 384) / n
	for cy in range(r0, r1 + 1):
		for dx in range(-384 / n, 384 / n + 1):
			s.explored[cy * wc + posmod(ht.x / n + dx, wc)] = true
	var r = MapView.Regions.new()
	r.reset(s)
	for i in 400:
		r.update(ht.x, ht.y, 100000)
		if r.pending.is_empty():
			break
	return [s, r, ht]

func test_biomeview_palette_rows(t) -> void:
	var img: Image = MapView.palette_texture().get_image()
	t.check(img.get_width() == 256 and img.get_height() == MapView.PAL_ROWS and MapView.PAL_ROWS >= Biomes.COUNT,
		"palette = 256 ids x %d biome rows (got %dx%d)" % [MapView.PAL_ROWS, img.get_width(), img.get_height()])
	var same := true
	for i in MapView.MAP_COLORS.size():
		same = same and img.get_pixel(i, 0).is_equal_approx(MapView.MAP_COLORS[i])
	t.check(same, "row 0 (TEMPERATE, gen 1) = MAP_COLORS: the map looks as before on temperate land")
	var odd := 0
	for b in range(1, Biomes.COUNT):
		var row := MapView.palette_row_fallback(b)
		if not (row[Defs.Terrain.GRASS] as Color).is_equal_approx(MapView.MAP_COLORS[Defs.Terrain.GRASS]):
			odd += 1
		t.check(img.get_pixel(MapView.DEP_NONE, b).a == 0.0 and img.get_pixel(255, b).a == 0.0,
			"biome %d: DEP_NONE and 255 stay transparent" % b)
		t.check(img.get_pixel(MapView.DEP_ID, b).is_equal_approx(MapView.DEP_COLORS[0]), "biome %d: deposits keep their colour" % b)
		for e in [Defs.Terrain.DIRT, Defs.Terrain.FARMLAND]:
			t.check((row[e] as Color).is_equal_approx(MapView.MAP_COLORS[e]), "biome %d: edit kind %d keeps its colour" % [b, e])
	t.check(odd >= Biomes.COUNT - 3, "most biomes' open ground has its own colour (%d of %d)" % [odd, Biomes.COUNT - 1])

func test_biomeview_regions_carry_biomes(t) -> void:
	var a := _built(77, 2)
	var s = a[0]
	var r = a[1]
	var ht: Vector2i = a[2]
	t.check(s.world.gen_ver == 2, "gen 2 world")
	var checked := 0
	var bad_b := 0
	var bad_t := 0
	var seen := {}
	for y in range(maxi(0, ht.y - 380), mini(Defs.WORLD_H, ht.y + 380), 7):
		for x in range(ht.x - 380, ht.x + 380, 7):
			var wx := posmod(x, Defs.WORLD_W)
			var reg = r.regions.get(Vector2i(wx / MapView.REGION, y / MapView.REGION))
			if reg == null:
				continue
			var im: Image = reg[0]
			var tid := roundi(im.get_pixel(wx % MapView.REGION, y % MapView.REGION).r * 255.0)
			if tid == 255:
				continue
			var bid := roundi(im.get_pixel(wx % MapView.REGION, MapView.REGION + y % MapView.REGION).r * 255.0)
			checked += 1
			seen[bid] = true
			if bid != s.world.biome(wx, y):
				bad_b += 1
			if tid != s.world.tile(wx, y) and tid != MapView.OCEAN_DEEP:
				bad_t += 1
	t.check(checked > 1000, "sampled %d built tiles" % checked)
	t.check(bad_b == 0, "region biome half = world.biome at every sampled tile (%d bad)" % bad_b)
	t.check(bad_t == 0, "region terrain half = the world's tiles (%d bad)" % bad_t)
	t.check(seen.size() >= 1, "biomes on the map: %s" % [seen.keys()])

func test_biomeview_gen1_is_temperate(t) -> void:
	var a := _built(4242, 1)
	var r = a[1]
	var nonzero := 0
	for rk in r.regions:
		var im: Image = r.regions[rk][0]
		t.check(im.get_height() == 2 * MapView.REGION, "region image stacks terrain over biome")
		var lower := im.get_region(Rect2i(0, MapView.REGION, MapView.REGION, MapView.REGION)).get_data()
		nonzero += lower.size() - lower.count(0)
	t.check(nonzero == 0, "gen 1: every tile's biome row is TEMPERATE (row 0 = the old colours) (%d not)" % nonzero)
