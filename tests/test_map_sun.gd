extends RefCounted
## lane draw-speed: the open map's sun and weather, done inside map.gdshader (game/map_sun.gd feeds it). Checked here
## without a screen: weather is only read when a pixel of it can be on screen, the straight line stands in for the LUT
## only where nobody could see it, and with both off (or on the minimap) the shader is told to do nothing.

const OldSky = preload("res://tests/old_sky.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Weather = preload("res://sim/weather.gd")
const MapSun = preload("res://game/map_sun.gd")
const W := MapSun.WX_W
const H := MapSun.WX_H
const CELL := float(Defs.WORLD_W) / MapSun.WX_W      # tiles

func _one(x: int, y: int) -> PackedByteArray:
	var a := PackedByteArray()
	a.resize(W * H)
	a[y * W + x] = 1
	return a

func _seen(wet: PackedByteArray, cx: float, cy: float, ppt: float, sz: Vector2) -> bool:
	return MapSun.any_wet(wet, MapSun.wx_cells(cx, cy, ppt, sz))

## What the screen would really show: the strongest wash over a grid of points of the view, edges included.
func _drawn(img: Image, cx: float, cy: float, ppt: float, sz: Vector2) -> float:
	var best := 0.0
	for j in 13:
		for i in 13:
			var tx := cx + (i / 12.0 - 0.5) * sz.x / ppt
			var ty := cy + (j / 12.0 - 0.5) * sz.y / ppt
			var u := tx / CELL - 0.5
			var v := clampf(ty / CELL, 0.5, H - 0.5) - 0.5
			var x0 := floori(u)
			var y0 := floori(v)
			for d: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
				var w := (u - x0 if d.x == 1 else 1.0 - u + x0) * (v - y0 if d.y == 1 else 1.0 - v + y0)
				best = maxf(best, w * img.get_pixel(posmod(x0 + d.x, W), clampi(y0 + d.y, 0, H - 1)).a)
	return best

func test_map_sun_weather_in_view(t) -> void:
	var sz := Vector2(1280, 720)
	var ppt := 4.0                                   # 320 x 180 tiles
	var cx := 40.5 * CELL
	var cy := 20.5 * CELL
	t.check(_seen(_one(40, 20), cx, cy, ppt, sz), "weather on the middle of the view is in view")
	# the wash of cell 42 starts at the middle of cell 41 (41.5): the filter reaches half a cell past the cell
	var edge := 41.5 * CELL - sz.x * 0.5 / ppt
	t.check(_seen(_one(42, 20), edge + 1.0, cy, ppt, sz), "a wash that just reaches the right edge is in view")
	t.check(not _seen(_one(42, 20), edge - 1.0, cy, ppt, sz), "a wash that stops just short of it is not")
	edge = 39.5 * CELL + sz.x * 0.5 / ppt
	t.check(_seen(_one(38, 20), edge - 1.0, cy, ppt, sz), "the same on the left edge: in view")
	t.check(not _seen(_one(38, 20), edge + 1.0, cy, ppt, sz), "the same on the left edge: not in view")
	edge = 21.5 * CELL - sz.y * 0.5 / ppt
	t.check(_seen(_one(40, 22), cx, edge + 1.0, ppt, sz) and not _seen(_one(40, 22), cx, edge - 1.0, ppt, sz), "the same on the bottom edge")
	# across the seam, the view centre given as the map does it: unwrapped, on either side
	for x: float in [2.0, 2.0 + Defs.WORLD_W, 2.0 - Defs.WORLD_W]:
		t.check(_seen(_one(W - 1, 20), x, cy, ppt, sz) and _seen(_one(0, 20), x, cy, ppt, sz), "both sides of the seam are in view at x %s" % x)
		t.check(not _seen(_one(W / 2, 20), x, cy, ppt, sz), "the far side of the world is not at x %s" % x)
	# the poles: the view runs past the world's end
	t.check(_seen(_one(40, 0), cx, 0.0, ppt, sz) and not _seen(_one(40, 2), cx, 0.0, ppt, sz), "at the north pole the first row is in view")
	t.check(_seen(_one(40, H - 1), cx, Defs.WORLD_H, ppt, sz) and not _seen(_one(40, H - 3), cx, Defs.WORLD_H, ppt, sz), "at the south pole the last row is in view")
	# a view wider than the world sees everything once
	var all := MapSun.wx_cells(cx, cy, 0.01, sz)
	t.check(all.size == Vector2i(W, H), "a view of the whole world has every cell once (%s)" % all)
	t.check(not MapSun.any_wet(PackedByteArray(), all), "no table: nothing in view")
	var dry := PackedByteArray()
	dry.resize(W * H)
	t.check(not MapSun.any_wet(dry, all), "clear skies: nothing in view")

## Random storms and views: whatever would show on screen must be found (else a wash pops in late).
func test_map_sun_never_misses_a_wash(t) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var missed := 0
	var shown := 0
	var skipped := 0
	for i in 400:
		var img := Image.create(W, H, false, Image.FORMAT_RGBA8)
		var wet := PackedByteArray()
		wet.resize(W * H)
		for k in 60:
			var c := Vector2i(rng.randi_range(0, W - 1), rng.randi_range(0, H - 1))
			img.set_pixelv(c, Color(1, 1, 1, 0.5))
			wet[c.y * W + c.x] = 1
		var ppt: float = [0.5, 1.0, 2.0, 3.0, 8.0][i % 5]
		var cx := rng.randf_range(-Defs.WORLD_W, 2.0 * Defs.WORLD_W)
		var cy := rng.randf_range(0.0, Defs.WORLD_H)
		var sz := Vector2(1280, 720) if i % 2 == 0 else Vector2(393, 852)
		var on := _seen(wet, cx, cy, ppt, sz)
		if _drawn(img, cx, cy, ppt, sz) > 0.0:
			shown += 1
			missed += int(not on)
		skipped += int(not on)
	t.check(missed == 0 and shown > 50 and skipped > 50, "400 views: %d show weather, %d of them missed, %d skipped" % [shown, missed, skipped])

func _mat() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://game/map.gdshader")
	return m

func test_map_sun_off_means_off(t) -> void:
	var src := FileAccess.get_file_as_string("res://game/map.gdshader")
	t.check(src.contains("uniform int env = 0;"), "a map material nobody feeds (minimap, world fog) must have no sun and no weather")
	t.check(src.count("textureLod(wx_tex") == 1 and src.count("textureLod(sun_lut") == 1, "one weather read and one sun read per pixel at most")
	var a := _mat()
	var b := _mat()
	var m = MapSun.new()
	m.setup([a, b])
	var s = Sim.new()
	OldSky.start(s, 424242)
	var h: Vector2i = s.colony.home
	var sz := Vector2(1280, 720)
	m.update(s, h.x, h.y, 3.0, sz, 0.03)
	t.check(m.env == 0 and a.get_shader_parameter("env") == 0 and b.get_shader_parameter("env") == 0, "sun and weather off: env %d" % m.env)
	s.sun_on = true
	m.update(s, h.x, h.y, 3.0, sz, 0.03)
	t.check(m.env in [MapSun.SUN_TEX, MapSun.SUN_LINE] and b.get_shader_parameter("env") == m.env, "sun on, no weather: env %d" % m.env)
	s.sun_on = false
	s._wx_start(false)
	s.step()
	Weather.force(s, Weather.SNOW, h.x, h.y, 9000, 3)
	m.update(s, h.x, h.y, 3.0, sz, 2.0)
	t.check(m.wx_in_view and m.env == MapSun.WX_ON and a.get_shader_parameter("wx_tex") == m._wx_tex, "snow over home shows on the map: env %d" % m.env)
	var wet: PackedByteArray = m._wx_wet
	var clear := -1
	for y in range(3, H - 3):                       # a place with clear skies all round
		for x in W:
			var c := Rect2i(x - 2, y - 2, 5, 5)
			if clear < 0 and not MapSun.any_wet(wet, c):
				clear = y * W + x
	t.check(clear >= 0, "no clear skies anywhere")
	if clear >= 0:
		m.update(s, (clear % W + 0.5) * CELL, (clear / W + 0.5) * CELL, 3.0, sz, 0.03)
		t.check(not m.wx_in_view and m.env == 0, "weather on but none in view: env %d" % m.env)
	m.update(s, h.x, h.y, 3.0, sz, 0.03)
	t.check(m.env == MapSun.WX_ON, "back over home without a new bake: env %d" % m.env)
	s.colony.wx_on = false
	m.update(s, h.x, h.y, 3.0, sz, 0.03)
	t.check(not m.wx_in_view and m.env == 0, "weather off again: env %d" % m.env)
	m.free()

## The tint the shader ends up with at every screen column against the LUT it stands for, all day long.
func test_map_sun_line_is_the_lut(t) -> void:
	var m = MapSun.new()
	var mat := _mat()
	m.setup([mat])
	var img: Image = MapSun.lut().get_image()
	var worst := 0.0
	var lines := 0
	var n := 0
	for ppt: float in [0.5, 1.0, 2.0, 3.0, 8.0]:
		for i in 300:
			var t0 := i / 300.0
			var span := 1280.0 / ppt / Defs.WORLD_W
			n += 1
			if m._sun(t0, span, 10.0, 1280.0) != MapSun.SUN_LINE:
				var sx: Vector2 = mat.get_shader_parameter("sun_x")
				worst = maxf(worst, absf(sx.x + sx.y * 10.0 - t0) + absf(sx.y * 1280.0 - span))
				continue
			lines += 1
			var c: Vector3 = mat.get_shader_parameter("sun_c")
			var d: Vector3 = mat.get_shader_parameter("sun_d")
			for k in 9:
				var u := (t0 + span * k / 8.0) * MapSun.LUT_N - 0.5
				var x := floori(u)
				var want := img.get_pixel(posmod(x, MapSun.LUT_N), 0).lerp(img.get_pixel(posmod(x + 1, MapSun.LUT_N), 0), u - x)
				var got := c + d * (10.0 + 160.0 * k)
				worst = maxf(worst, maxf(absf(got.x - want.r), maxf(absf(got.y - want.g), absf(got.z - want.b))))
	print("MAPSUN %d of %d views use the line, worst %.5f (one screen step = %.5f)" % [lines, n, worst, 1.0 / 255.0])
	t.check(worst <= MapSun.LINE_TOL + 0.0002, "the line is %.5f off the LUT" % worst)
	t.check(lines > n / 2, "the line is used in %d of %d views only" % [lines, n])
	m.free()
