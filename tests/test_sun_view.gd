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
