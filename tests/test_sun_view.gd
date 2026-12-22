extends RefCounted
## Lane sun-l5: the sun and the weather in the view. game/weather_view.gd (weather off = today's storm rain exactly;
## forced kinds reach their own uniforms), game/map_sun.gd (the map's day LUT and phase), game/night_overlay.gd
## (ports and ships each keep their own lamp budget inside MAX_LIGHTS - 1; the local-time curves the edges use).

const Defs = preload("res://sim/defs.gd")
const Sun = preload("res://sim/sun.gd")
const Night = preload("res://game/night_overlay.gd")
const WeatherView = preload("res://game/weather_view.gd")
const Weather = preload("res://sim/weather.gd")
const MapSun = preload("res://game/map_sun.gd")
const Sim = preload("res://sim/sim.gd")
const MapView = preload("res://game/map_view.gd")

class FakeSim:
	var storm_t := 0
	var colony = null
	var sun_on := false
	var day_time := 0
	func local_time_at(x: int) -> int:
		return Sun.local_time(day_time, x) if sun_on else day_time

class FakeView:
	var port_views := {}

class FakeMain extends Node2D:
	var colony_view
	var zoom := 1.0

func _run(wv, sim, s: float) -> void:
	for i in int(s * 30.0):
		wv.update(sim, null, 1.0 / 30.0)

func test_sun_view_weather_off_is_storm_rain(t) -> void:
	WeatherView.force = ""
	var sim := FakeSim.new()
	var wv = WeatherView.new()
	_run(wv, sim, 1.0)
	t.check(wv.rain == 0.0 and wv.snow == 0.0 and wv.fog == 0.0 and wv.edge_amt == 0.0,
		"weather off, no storm: nothing on screen (rain %.2f snow %.2f fog %.2f edge %.2f)" % [wv.rain, wv.snow, wv.fog, wv.edge_amt])
	t.check(is_equal_approx(wv.wind_tilt, WeatherView.TILT), "weather off: today's slant (%.3f)" % wv.wind_tilt)
	sim.storm_t = 500
	_run(wv, sim, 1.0)
	t.check(absf(wv.rain - 0.5) < 0.02, "weather off: a storm fades in at today's 0.5/s (%.3f after 1 s)" % wv.rain)
	_run(wv, sim, 2.0)
	t.check(wv.rain == 1.0 and wv.snow == 0.0 and wv.fog == 0.0, "weather off: a storm = full rain, no snow / fog (%.2f)" % wv.rain)
	t.check(WeatherView.here(sim, 5, 5) == Vector2i(Weather.RAIN, 3), "weather off: the ambience hears today's storm as heavy rain")
	sim.storm_t = 0
	t.check(WeatherView.here(sim, 5, 5) == Vector2i(Weather.CLEAR, 0), "weather off: clear after the storm")
	t.check(not WeatherView.weather_on(sim) and not WeatherView.weather_on(null), "weather_on: no colony / no sim = off")

func test_sun_view_forced_kinds(t) -> void:
	var sim := FakeSim.new()
	for k: String in ["rain", "snow", "fog", "gale"]:
		WeatherView.force = k
		var wv = WeatherView.new()
		_run(wv, sim, 3.0)
		var want := {"rain": wv.rain > 0.5 and wv.snow == 0.0 and wv.fog == 0.0,
			"snow": wv.snow > 0.5 and wv.rain == 0.0 and wv.fog == 0.0,
			"fog": wv.fog > 0.5 and wv.rain == 0.0 and wv.snow == 0.0,
			"gale": wv.rain > 0.5 and wv.wind_tilt > WeatherView.TILT}
		t.check(want[k], "forced %s reaches its own uniform (rain %.2f snow %.2f fog %.2f tilt %.2f)" % [k, wv.rain, wv.snow, wv.fog, wv.wind_tilt])
	WeatherView.force = ""

## A storm's own dimming is gone at full night (stacked, the ground was nearly black): the shader's fade ends exactly
## at the darkness night_overlay.gd feeds it at midnight. Change MAX_DARK and grade.gdshader's rain block together.
func test_sun_view_storm_dim_fades_at_night(t) -> void:
	var code: String = (load("res://game/art/grade.gdshader") as Shader).code
	var re := RegEx.create_from_string("0\\.18 \\* rain \\* max\\(0\\.0, 1\\.0 - dark / ([0-9.]+)\\)")
	var m := re.search(code)
	t.check(m != null, "grade.gdshader: the storm's dimming fades with the night")
	if m != null:
		t.check(is_equal_approx(m.get_string(1).to_float(), Night.MAX_DARK),
			"the fade ends at %s, full night is %s" % [m.get_string(1), Night.MAX_DARK])

func test_sun_view_map_lut(t) -> void:
	var noon := MapSun.lut_color(Defs.NIGHT_START / 2)
	var dusk := MapSun.lut_color(Defs.NIGHT_START - 450)
	var night := MapSun.lut_color(Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2)
	t.check(noon.r > 0.95 and noon.g > 0.93 and noon.b > 0.88, "map sun: noon leaves the map as it is (%s)" % noon)
	t.check(dusk.r > dusk.b + 0.1 and dusk.r < noon.r + 0.001, "map sun: dusk is warm (%s)" % dusk)
	t.check(night.b > night.r + 0.08 and night.r < 0.6 * noon.r and night.b > 0.4, "map sun: night is blue and darker but readable (%s)" % night)
	var lut: ImageTexture = MapSun.lut()
	t.check(lut != null and lut.get_width() == MapSun.LUT_N and lut.get_height() == 1 and MapSun.lut() == lut, "map sun: one 256x1 LUT, baked once")
	var sim := FakeSim.new()
	sim.sun_on = true
	sim.day_time = 1234
	var p0 := MapSun.phase_at(sim, 100.0)
	t.check(absf(p0 - float(sim.local_time_at(100)) / Defs.DAY_TICKS) < 1e-4, "map sun: the phase is the sim's local time (%.4f)" % p0)
	var pq := MapSun.phase_at(sim, 100.0 + Defs.WORLD_W / 4.0)
	t.check(absf(fposmod(pq - p0, 1.0) - 0.25) < 1e-3, "map sun: a quarter of the world east = a quarter day later (%.4f)" % fposmod(pq - p0, 1.0))
	var pw := MapSun.phase_at(sim, -50.0)
	t.check(absf(fposmod(MapSun.phase_at(sim, -50.0 + Defs.WORLD_W) - pw + 0.5, 1.0) - 0.5) < 1e-4, "map sun: the phase wraps with the world")
	t.check(MapSun.wx_color(0).a == 0.0 and MapSun.wx_color(Weather.RAIN | 3 << 3).a > MapSun.wx_color(Weather.RAIN).a,
		"map weather: clear is transparent, a severe storm shows stronger than a light one")

## What the overlay reads at the screen edges at a wide zoom: at local dusk the west edge is lighter than the
## centre, the east edge darker (east is later in the day); sun off = one value for the whole planet.
func test_sun_view_edges_at_dusk(t) -> void:
	var sim := FakeSim.new()
	sim.sun_on = true
	var cx := 3000
	sim.day_time = 0
	sim.day_time = posmod(Defs.NIGHT_START - 450 - sim.local_time_at(cx), Defs.DAY_TICKS)
	var half := 120     # tiles from the centre to a 1920 px edge at the widest zoom (0.25 x 32 px)
	var dl := Night.darkness_at(sim.local_time_at(cx - half))
	var dc := Night.darkness_at(sim.local_time_at(cx))
	var dr := Night.darkness_at(sim.local_time_at(posmod(cx + half, Defs.WORLD_W)))
	t.check(dl < dc and dc < dr and dr - dl > 0.05, "sun on at dusk: west edge %.3f < centre %.3f < east edge %.3f" % [dl, dc, dr])
	t.check(Night.tint_at(sim.local_time_at(cx - half)) != Night.tint_at(sim.local_time_at(cx + half)), "sun on at dusk: the edges' tints differ")
	sim.sun_on = false
	t.check(sim.local_time_at(cx - half) == sim.local_time_at(cx + half), "sun off: one time for the whole screen")

## LK7: ports keep PORT_LIGHTS, ships get SHIP_LIGHTS after them; both stop before the hero's slot.
func scene_test_sun_view_port_ship_budgets(t) -> void:
	var main := FakeMain.new()
	main.colony_view = FakeView.new()
	t.root.add_child(main)
	for i in 5:
		var host := Node2D.new()
		host.position = Vector2(100 + i * 150, 400)
		main.add_child(host)
		main.colony_view.port_views[i] = {"glows": [], "lamps": [[host, Vector2(0, -20), 2.6, 0.75], [host, Vector2(40, -20), 2.6, 0.75]]}
	var ships: Array = []
	for i in 10:
		var sh := Node2D.new()
		sh.position = Vector2(60 + i * 70, 600)
		main.add_child(sh)
		ships.append([sh, Vector2(0, -6), 1.4, 0.6])
	main.colony_view.port_views["army_ships"] = {"glows": [], "lamps": ships}
	var n = Night.new()
	n.darkness = 1.0
	var view := Rect2(Vector2(-1e6, -1e6), Vector2(2e6, 2e6))
	var xf: Transform2D = main.get_viewport().get_canvas_transform()
	var ship_y: float = (xf * Vector2(0, 594)).y
	var out: Array = []
	n._port_lights(main, out, view, Vector2(640, 360), 32.0)
	var nship := 0
	for l: Vector4 in out:
		if absf(l.y - ship_y) < 1.0:
			nship += 1
	t.check(out.size() == Night.PORT_LIGHTS + Night.SHIP_LIGHTS and nship == Night.SHIP_LIGHTS,
		"ports and ships: %d port + %d ship lamps (want %d + %d)" % [out.size() - nship, nship, Night.PORT_LIGHTS, Night.SHIP_LIGHTS])
	var full: Array = []
	for i in Night.MAX_LIGHTS - 3:
		full.append(Vector4.ZERO)
	n._port_lights(main, full, view, Vector2(640, 360), 32.0)
	t.check(full.size() == Night.MAX_LIGHTS - 1 and absf(full[full.size() - 1].y - ship_y) > 1.0,
		"ports and ships: a nearly full list gives its last slots to the ports, never the hero's (%d)" % full.size())
	n.free()
	main.queue_free()

## The map draws a region's ore as a mesh of small quads (Regions._ore_mesh), not as a second full-region pass:
## every ore texel must lie in a quad that reads its own texel, and a changed tile must reach the map on a restamp.
func test_sun_view_map_ore_mesh(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.step()
	var ht: Vector2i = s.hero_tile()
	var deps: Array = s.world.deposits_in_rect(ht.x - 256, maxi(0, ht.y - 256), 512, 512)
	t.check(not deps.is_empty(), "a deposit within 256 tiles of the hero")
	if deps.is_empty():
		return
	var d: Dictionary = deps[0]
	s.hero_x = posmod(int(d.cx), Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2     # the hero stands on it: seen live
	s.hero_y = int(d.cy) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	for i in 2:
		s.step()
	for tl: Vector2i in d.tiles:
		s.explored[s.world.chunk_key(posmod(tl.x, Defs.WORLD_W) / Defs.CHUNK_SIZE, tl.y / Defs.CHUNK_SIZE)] = true
	var r = MapView.Regions.new()
	r.reset(s)
	_map_drain(r, d.cx, d.cy)
	var ore := 0
	var bad := 0
	var bare := 0
	var share := 0.0
	for reg: Array in r.regions.values():
		var quads: Array = _ore_quads(reg, t)
		var area := 0.0
		for q: Rect2 in quads:
			area += q.get_area()
		share = maxf(share, area / float(MapView.REGION * MapView.REGION))
		var here := 0
		for y in MapView.REGION:
			for x in MapView.REGION:
				if roundi((reg[2] as Image).get_pixel(x, y).r * 255.0) == MapView.DEP_NONE:
					continue
				here += 1
				var c := Vector2(x + 0.5, y + 0.5)
				var hit := false
				for q: Rect2 in quads:
					hit = hit or q.has_point(c)
				bad += 0 if hit else 1
		bare += 1 if here == 0 and reg[9] != null else 0
		ore += here
	t.check(ore >= d.tiles.size() and bad == 0, "ore mesh: %d of %d ore texels are outside the quads" % [bad, ore])
	t.check(bare == 0, "ore mesh: a region without ore draws no ore pass")
	t.check(share > 0.0 and share < 0.25, "ore mesh: covers %.1f%% of a region (was 100%%)" % (share * 100.0))

	# a changed tile (on the ore, so both layers are restamped) shows on the map
	var tl0: Vector2i = d.tiles[0]
	var rk := Vector2i(posmod(tl0.x, Defs.WORLD_W) / MapView.REGION, tl0.y / MapView.REGION)
	var was: int = r.terrain_texel(tl0.x, tl0.y)
	var now: int = Defs.Terrain.STUMP if was != Defs.Terrain.STUMP else Defs.Terrain.FOREST
	t.check(s.explore.tile_state(tl0.x, tl0.y) == 2, "the ore tile is in sight")
	s.world.set_tile(tl0.x, tl0.y, now)
	var built0: int = r.chunks_built
	_map_drain(r, d.cx, d.cy)
	t.check(r.chunks_built > built0 and r.terrain_texel(tl0.x, tl0.y) == now,
		"changed tile: %d -> %d, the map shows %d after the restamp" % [was, now, r.terrain_texel(tl0.x, tl0.y)])
	t.check(r.regions[rk][9] != null and _ore_quads(r.regions[rk], t).size() > 0, "changed tile: the ore mesh survives the restamp")

	# used-up ore turns dull: same quads, so the same mesh, but its texture must go up again
	var mesh0 = r.regions[rk][9]
	var up0: int = r.ore_updates
	s.colony.mined[int(d.id)] = int(d.amount)
	for i in MapView.SPENT_CHECK_FRAMES + 2:
		r.update(d.cx, d.cy, 100000)
	t.check(r.dep_texel(tl0.x, tl0.y) == MapView.dep_tile_id(int(d.kind), false) + 2, "used-up ore: the layer holds the dull colour")
	t.check(r.ore_updates > up0, "used-up ore: the ore texture was uploaded again")
	t.check(r.regions[rk][9] == mesh0, "used-up ore: the mesh is kept (its quads did not move)")

	# What is already drawn keeps only the mesh's RID until its next redraw: a restamp with other quads and a new game
	# must not free it (gles3: 'Parameter "mesh" is null' on every such draw). The RID stays, its quads change.
	var ids := {}
	for reg: Array in r.regions.values():
		if reg[9] != null:
			ids[reg[9].get_rid()] = weakref(reg[9])
	var rid0: RID = r.regions[rk][9].get_rid()
	var quads0: int = _ore_quads(r.regions[rk], t).size()
	mesh0 = null
	for key in r.regions[rk][8]:
		r.regions[rk][8][key] = []                    # as if this region's ore had been stamped otherwise before
	s.world.set_tile(tl0.x, tl0.y, was)               # restamps its chunk only
	_map_drain(r, d.cx, d.cy)
	t.check(r.regions[rk][9] != null and r.regions[rk][9].get_rid() == rid0, "a restamp with other quads keeps the mesh's RID")
	t.check(_ore_quads(r.regions[rk], t).size() > 0 and quads0 > 0, "and fills it again")
	r.reset(s)
	var dead := 0
	var full := 0
	for id in ids:
		var m = ids[id].get_ref()
		dead += 1 if m == null else 0
		full += 1 if m != null and m.get_surface_count() > 0 else 0
	t.check(not ids.is_empty() and dead == 0 and full == 0, "a new game: %d of %d drawn meshes freed, %d not emptied" % [dead, ids.size(), full])
	_map_drain(r, d.cx, d.cy)
	t.check(ids.has(r.regions[rk][9].get_rid()), "the new game's ore uses the kept meshes")

func _map_drain(r, x: int, y: int) -> void:
	for i in 400:
		r.update(x, y, 100000)
		if r.pending.is_empty():
			return

## The region's ore quads in tiles, read back from the mesh itself; each corner's UV must be its own tile / REGION.
func _ore_quads(reg: Array, t) -> Array:
	var out: Array = []
	if reg[9] == null:
		return out
	var a: Array = (reg[9] as ArrayMesh).surface_get_arrays(0)
	var v = a[Mesh.ARRAY_VERTEX]
	var uv = a[Mesh.ARRAY_TEX_UV]
	var off := 0
	for i in v.size():
		if absf(uv[i].x * MapView.REGION - v[i].x) > 0.02 or absf(uv[i].y * MapView.REGION - v[i].y) > 0.02:
			off += 1
	t.check(off == 0, "ore mesh: %d corners read the wrong texel" % off)
	for k in range(0, v.size(), 4):
		var p0 := Vector2(v[k].x, v[k].y)
		out.append(Rect2(p0, Vector2(v[k + 2].x, v[k + 2].y) - p0))
	return out
