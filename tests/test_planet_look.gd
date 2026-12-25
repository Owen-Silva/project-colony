extends RefCounted
## Lane planet-look: another planet is drawn in its own colours. The bake, the two maps and the day / night tint follow
## the settings (PlanetParams pal, sky, mods) of the world on screen; the home planet (no settings) looks as it always did.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Params = preload("res://sim/space/planet_params.gd")
const Bake = preload("res://game/art/biome_bake.gd")
const Art = preload("res://game/art/art.gd")
const MapView = preload("res://game/map_view.gd")
const Night = preload("res://game/night_overlay.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const LookSim = preload("res://tests/planet_look_sim.gd")
const B = Biomes.B
const Mod = Biomes.Mod

static func planet(biomes: Array, pal: int, sky := 0, mods := 0) -> Dictionary:
	var p := Params.neutral(PackedByteArray(biomes))
	p.pal.fill(pal)
	p.sky = sky
	p.mods = mods
	return p

## The pixels of every ground layer and tree the planet's rows draw.
static func looks_hash(p) -> int:
	var set = Art.get_set()
	var h := 17
	for r in range(1, p.baked.size()):
		for k in 8:
			var row: Array = p.rows[p.mat(r, preload("res://game/art/terrain_material.gd").KIND_REP[k])] if k < 7 else []
			if row.is_empty():
				continue
			var li: int = set.ground_layer(row[0])
			h = hash([h, row, hash((set.ground_images[li] as Image).get_data()) if li >= 0 else 0])
		for nm in p.species[r].get("tree", []):
			var im = set.images.get(nm, set.images.get(String(nm) + "#0"))
			h = hash([h, nm, hash((im as Image).get_data()) if im is Image else 0])
	return h

func test_planet_look_bakes(t) -> void:
	var ids := PackedByteArray([B.TAIGA, B.SAVANNA, B.JUNGLE, B.AUTUMN])
	Bake.reset()
	var none = Bake.planet(ids)
	var h0 := looks_hash(none)
	t.check(is_same(Bake.planet(ids, PackedByteArray([0, 0, 0, 0])), none), "no palette and an all zero palette are one planet")
	var seen := {h0: 0}
	for pal in [Params.pal_pack(1, 1, 1), Params.pal_pack(2, 2, 2)]:
		var pv := PackedByteArray([pal, pal, pal, pal])
		var p = Bake.planet(ids, pv)
		t.check(not is_same(p, none) and p.pal == pv, "palette %d is a planet of its own" % pal)
		var h := looks_hash(p)
		t.check(not seen.has(h), "palette %d draws other pixels" % pal)
		seen[h] = pal
	t.check(looks_hash(Bake.planet(ids)) == h0, "back to the plain palette: the first planet's pixels again")
	# In the background: the same set in another palette must not be taken for the bake that is under way.
	Bake.reset()
	var a = Bake.begin(ids)
	var b = Bake.begin(ids, PackedByteArray([21, 21, 21, 21]))
	t.check(not is_same(a, b) and b.pal[0] == 21, "another palette while one bakes starts its own bake")
	t.check(is_same(Bake.begin(ids, PackedByteArray([21, 21, 21, 21])), b), "asking again waits for the same bake")
	Bake.wait_tasks()
	Bake.reset()

func scene_test_planet_look_chunks_follow_the_world(t) -> void:
	Bake.reset()
	var home = World.new(77, 2)
	var away = World.new(78, 2, PackedByteArray(), planet([B.TAIGA, B.STEPPE], 21))
	var same = World.new(79, 2, PackedByteArray(), planet([B.TAIGA, B.STEPPE], 0))
	t.check(away.gen.refused == "", "the planet has a surface")
	var r = ChunkRenderer.new()
	r.async_bake = false
	t.root.add_child(r)
	for w in [home, away, home, same, away, same]:
		r.setup(w)
		t.check(r.planet.biomes == w.biome_set() and r.planet.pal == w.planet_pal(), "the ground is baked for this world (seed %d)" % w.gen.seed)
		t.check(is_same(Bake.current(), r.planet), "and it is the one installed")
	# In the background, and back again before it is done. (Two planets keep their looks: two others let `away` go.)
	for w in [home, same]:
		r.setup(w)
	r.async_bake = true
	r.setup(away)
	t.check(r.bake_pending(), "the other palette bakes in the background")
	r.setup(same)
	t.check(not r.bake_pending() and r.planet.pal == same.planet_pal(), "back before it is done: nothing to wait for")
	r.queue_free()
	Bake.wait_tasks()
	Bake.reset()

## The flight and the turn to another planet paint its ground before it is on the screen (space_ui.gd, planet_view.gd). In
## other colours than the ground is drawn in, it would be painted a second time, behind the loading picture.
func scene_test_planet_look_painted_ahead_in_its_colours(t) -> void:
	Bake.reset()
	var away = World.new(78, 2, PackedByteArray(), planet([B.TAIGA, B.STEPPE], 21))
	var r = ChunkRenderer.new()
	r.async_bake = true
	t.root.add_child(r)
	r.setup(World.new(77, 2))
	r.drain_bake()
	var p = Bake.begin_for(away)
	t.check(p.pal == away.planet_pal() and p.pal[0] == 21, "painted ahead in its own colours")
	for i in 4000:
		if Bake.ready(p):
			break
		OS.delay_msec(5)
	t.check(Bake.ready(p), "it is painted")
	r.setup(away)
	t.check(not r.bake_pending() and is_same(r.planet, p), "and drawn at once: nothing is painted again")
	r.queue_free()
	Bake.wait_tasks()
	Bake.reset()
	for f in ["res://game/space_ui.gd", "res://game/planet_view.gd", "res://game/chunk_renderer.gd"]:
		var src := FileAccess.get_file_as_string(f)
		t.check(src.contains("Bake.begin_for(") and not src.contains("Bake.begin("), "%s asks for a world, colours and all" % f)

static func _settle() -> void:
	for i in 400:
		MapView.refresh_palette()
		if MapView._pal_todo.is_empty() and MapView._pal_work.is_empty():
			return

static func _rows() -> PackedByteArray:
	return MapView._palette_img.get_data()

static func _dist(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)

func test_planet_look_maps_agree_with_the_ground(t) -> void:
	for b in Biomes.COUNT:
		t.check(MapView.palette_row_fallback(b, 0) == MapView.palette_row_fallback(b), "biome %d plain" % b)
		t.check(Bake.map_colour(b) == Color.hex((Biomes.map_rgb(b) << 8) | 0xff), "biome %d: plain map colour" % b)
	var ids := PackedByteArray(range(1, 8))
	Bake.reset()
	Bake.planet(ids)
	_settle()
	var plain := _rows()
	var open := {}
	for b in ids:
		open[b] = MapView._palette_img.get_pixel(Defs.Terrain.GRASS, b)
	var better := 0
	var moved := 0
	for pal in [Params.pal_pack(1, 1, 1), Params.pal_pack(2, 2, 2), Params.pal_pack(3, 1, 3)]:
		var pv := PackedByteArray()
		pv.resize(ids.size())
		pv.fill(pal)
		var p = Bake.planet(ids, pv)
		MapView.refresh_palette()
		t.check(_rows() != plain, "palette %d: the map changes with the first frame" % pal)
		_settle()
		for b in ids:
			var row: int = p.row_of[b]
			var g: Color = MapView._layer_avg(p.rows[p.mat(row, Defs.Terrain.GRASS)][0])
			var m: Color = MapView._palette_img.get_pixel(Defs.Terrain.GRASS, b)
			t.check(_dist(g, m) < 0.02, "palette %d biome %d: the map's open ground is the world's (%s, %s)" % [pal, b, g, m])
			var want: Color = m - open[b]
			if absf(want.r) + absf(want.g) + absf(want.b) > 0.03:
				moved += 1
				var guess := Bake.shifted(open[b], Bake.map_tints(b, pal)[Biomes.Kind.OPEN])
				better += int(_dist(guess, m) < _dist(open[b], m))
	print("PLANETLOOK open ground moved in %d of 21 palettes, the quick shift points the right way in %d" % [moved, better])
	t.check(moved > 0 and better * 10 >= moved * 7, "the quick shift leans the way the bake does (%d of %d)" % [better, moved])
	# Trees keep their names in every palette: the map must not remember the last planet's.
	var tree := {}
	for pal in [0, 1, 2]:
		Bake.planet(PackedByteArray([B.TAIGA, B.JUNGLE]), PackedByteArray([pal, pal]))
		_settle()
		tree[pal] = [MapView._palette_img.get_pixel(Defs.Terrain.FOREST, B.TAIGA), MapView._palette_img.get_pixel(Defs.Terrain.FOREST, B.JUNGLE)]
	t.check(tree[0] != tree[1] and tree[1] != tree[2], "other foliage, other woods on the map (%s)" % tree)
	Bake.planet(ids)
	MapView.refresh_palette()
	t.check(MapView._palette_img.get_pixel(Defs.Terrain.FOREST, B.TAIGA) != tree[2][0], "home again: not the last planet's woods")
	_settle()
	t.check(_rows() == plain, "home again: the same map colours to the byte")
	var us := Time.get_ticks_usec()
	Bake._tints.clear()
	for b in ids:
		Bake.map_tints(b, 42)
	print("PLANETLOOK map_tints for 7 biomes: %.2f ms" % ((Time.get_ticks_usec() - us) / 1000.0))
	Bake.reset()

static func _luma(c: Color) -> float:
	return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b

func scene_test_planet_look_sky(t) -> void:
	var m = t._new_main()
	var n = m.night
	var home = m.sim
	var noon := Defs.NIGHT_START / 2
	var mid := Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2
	var at := func(s, tm: int) -> Array:
		s.day_time = tm
		n.update_frame(s, m, 0.016, true)
		return [n.mat.get_shader_parameter("tint"), n.mat.get_shader_parameter("darkness"), n.mat.get_shader_parameter("night_col")]
	var stock := Color(0.29, 0.35, 0.60)
	t.check(n.mat.shader.code.contains("uniform vec4 night_col : source_color = vec4(0.29, 0.35, 0.60, 1.0);"), "the shader's own night colour is still Clear's")
	for tm in [noon, Defs.NIGHT_START - 450, mid, 0]:
		t.check(at.call(home, tm) == [Night.tint_at(tm), Night.darkness_at(tm) * Night.MAX_DARK, stock], "home at %d: as it always was" % tm)
	var home_noon := _luma(Night.tint_at(noon))
	var mods := Biomes.mod_set(Biomes.mod_set(0, Mod.SUNS, 2), Mod.MOONS, 2)
	for sky in 4:
		var s = LookSim.land(300 + sky, planet([B.TAIGA, B.STEPPE], 21, sky, mods))
		t.check(s.world.planet_sky() == sky and s.world.planet_pal()[0] == 21, "landed on the planet")
		s.sun_on = false
		var d: Array = at.call(s, noon)
		var k: Array = at.call(s, mid)
		if sky == 0:
			t.check(d == [Night.tint_at(noon), 0.0, stock] and k == [Night.tint_at(mid), Night.MAX_DARK, stock], "a clear sky is home's, sun and moons off")
		else:
			t.check(d[0] != Night.tint_at(noon) and k[2] != stock, "sky %d has a tint and a night" % sky)
			t.check(_luma(d[0]) > 0.94 * home_noon, "sky %d: the day stays bright (%.3f of %.3f)" % [sky, _luma(d[0]), home_noon])
			t.check(_luma(k[2]) > 0.98 * _luma(stock), "sky %d: the night is no darker" % sky)
			t.check(k[1] == Night.MAX_DARK, "sky %d: moons change nothing with the sun off" % sky)
		s.sun_on = true
		n.update_frame(s, m, 0.016, true)
		t.check(is_equal_approx(n._max_dark, Night.MAX_DARK * 0.9) and not n._sky_plain, "sky %d, sun on: many moons and a red sun" % sky)
		var red: Color = n._tint(noon, 0.0)
		var own: Color = Night.SKY_TINT[sky]
		t.check(red.r / own.r > red.b / own.b * 1.15 and n._tint(mid, 1.0).is_equal_approx(Night.tint_at(mid) * Night.SKY_TINT[sky]), "sky %d: a red sun by day, not at night" % sky)
		t.check(at.call(home, noon) == [Night.tint_at(noon), 0.0, stock], "home again after sky %d" % sky)
	m.queue_free()
	Bake.wait_tasks()
	Bake.reset()
