extends RefCounted
## Wave B: the real sun and the real weather joined with their views. The map and the edge haze show the sim's own
## answers, looking never changes the sim, and every past time a player reads is local time while the sun is on.

const OldSky = preload("res://tests/old_sky.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sun = preload("res://sim/sun.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Lockstep = preload("res://net/lockstep.gd")
const MapSun = preload("res://game/map_sun.gd")
const WeatherView = preload("res://game/weather_view.gd")
const CivMarks = preload("res://game/civ_marks.gd")
const Chip = preload("res://ui/weather_chip.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")

const SEED := 424242

func _wx_world(d: int):
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.difficulty = d
	s.colony.difficulty = d
	s._wx_start(false)
	s.step()
	return s

func _at(s, tk: int) -> void:
	s.tick = tk
	Weather.refresh(s)

func test_map_bake_is_the_sims_table(t) -> void:
	var s = _wx_world(Defs.Difficulty.CHILL)
	var m = MapSun.new()
	for tk in [WD.EPOCH * 3, WD.EPOCH * 3 + WD.REFRESH, WD.EPOCH * 9 + 900]:
		_at(s, tk)
		m.bake_wx(s)
		var bad := 0
		var wet := 0
		for cy in WD.TAB_H:
			for cx in WD.TAB_W:
				var b := Weather.cell_at(s, (cx << WD.TAB_CELL_SHIFT) + 128, (cy << WD.TAB_CELL_SHIFT) + 128)
				wet += int((b & 7) != Weather.CLEAR)
				var want: Color = MapSun.wx_color(b)
				var got: Color = m._wx_img.get_pixel(cx, cy)
				if absf(want.a - got.a) > 0.01 or (want.a > 0.0 and absf(want.r - got.r) + absf(want.b - got.b) > 0.02):
					bad += 1
		t.check(bad == 0 and wet > 0, "tick %d: the map's picture is cell_at everywhere (%d wrong, %d cells with weather)" % [tk, bad, wet])
	Weather.force(s, Weather.SNOW, 5000, 5000, 9000, 3)   # same table stamp, other bytes: must bake again
	m.bake_wx(s)
	t.check(m._wx_img.get_pixel(5000 >> 8, 5000 >> 8).a > 0.3, "forced weather shows without waiting for the next stamp")
	s.weather_on = false
	m.bake_wx(s)
	t.check(m._wx_img.get_pixel(5000 >> 8, 5000 >> 8).a == 0.0, "weather off: nothing on the map")
	m.free()

## The haze is on the side the sim's own next weather comes from, and never while weather is already here.
func test_edge_haze_is_the_sims_incoming(t) -> void:
	WeatherView.force = ""
	var s = _wx_world(Defs.Difficulty.CHILL)
	var n := 0
	var bad: Array = []
	for i in 30:
		_at(s, WD.EPOCH * (3 + i))
		for cy in range(1, WD.TAB_H, 5):
			for cx in range(0, WD.TAB_W, 5):
				var at := Vector2i((cx << WD.TAB_CELL_SHIFT) + 128, (cy << WD.TAB_CELL_SHIFT) + 128)
				var wv = WeatherView.new()
				wv.update(s, at, 0.01)
				var inc := Weather.incoming(s, at.x, at.y)
				if (Weather.cell_at(s, at.x, at.y) & 7) != Weather.CLEAR or inc.x < 0:
					if wv._edge_want != 0.0:
						bad.append([at, "haze", inc])
				elif inc.x > 0 and inc.y != Weather.HEAT:
					n += 1
					var mv := Vector2(Weather.DIR_DX[inc.w], Weather.DIR_DY[inc.w]).normalized()
					if wv._edge_want <= 0.0 or wv.edge_dir.dot(mv) > -0.99:
						bad.append([at, wv._edge_want, wv.edge_dir, inc])
		if n >= 40:
			break
	t.check(bad.is_empty() and n > 0, "edge haze against the sim's incoming at %d places: wrong %s" % [n, bad.slice(0, 3)])

## Two equal worlds through a weather epoch; one is looked at the whole time (map, haze, chip, every reader).
func test_looking_at_the_weather_changes_nothing(t) -> void:
	var a = _wx_world(Defs.Difficulty.HARD)
	var b = _wx_world(Defs.Difficulty.HARD)
	for s in [a, b]:
		s.sun_on = true
		_at(s, WD.EPOCH * 4 - 150)
	var m = MapSun.new()
	var wv = WeatherView.new()
	var diff := -1
	for i in 450:
		a.step()
		b.step()
		m.bake_wx(b)
		var h: Vector2i = b.hero_tile()
		wv._edge_t = 0.0
		wv.update(b, Vector2i(posmod(h.x + i * 37, Defs.WORLD_W), posmod(i * 91, Defs.WORLD_H)), 0.03)
		Chip.look(b, h.x + i, h.y)
		Weather.live(b)
		Weather.incoming(b, i * 41, i * 17, true)
		if i % 15 == 0 and diff < 0 and a.state_hash() != b.state_hash():
			diff = i
	m.free()
	t.check(diff < 0 and a.state_hash() == b.state_hash(), "watched and unwatched worlds stay equal (first difference at step %d)" % diff)
	t.check(Weather.table(a) == Weather.table(b) and Weather.live(a) == Weather.live(b), "and their weather is the same")

func test_clock_slice_covers_the_weather(t) -> void:
	var s = Sim.new()
	OldSky.start(s, SEED)
	var off: int = Lockstep.slice_hash(s, "w:clock")
	s.wx_cal = 99
	t.check(Lockstep.slice_hash(s, "w:clock") == off, "weather off: the clock slice does not read weather fields")
	s.wx_cal = 0
	s.wx_pending = true
	var pend: int = Lockstep.slice_hash(s, "w:clock")
	t.check(pend != off, "a pending switch shows in the clock slice")
	s._wx_start(false)
	var on: int = Lockstep.slice_hash(s, "w:clock")
	s.wx_cal += 1
	t.check(Lockstep.slice_hash(s, "w:clock") != on, "weather on: a different weather calendar shows in the clock slice")

func test_clock_ticks_is_clock_mins_backwards(t) -> void:
	var bad := 0
	for mins in 1440:
		var tk := DC.clock_ticks(mins)
		if DC.clock_mins(tk) != mins or (tk > 0 and DC.clock_mins(tk - 1) == mins):
			bad += 1
	t.check(bad == 0, "%d of 1440 minutes do not come back" % bad)

func test_past_times_are_local(t) -> void:
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.step()
	var hx: int = s.colony.home.x
	t.check(CivMarks.seen_text(s, s.tick) == SurvivalHud.clock_text(s.day, s.day_time), "sun off: a sighting has the shared stamp")
	var ev = WorldSnapshot.Events.new()
	s.event("probe one")
	ev.feed(s, 0)
	var last: Array = ev.items().back()
	t.check(int(last[0]) == int(s.day) and int(last[1]) == int(s.day_time), "sun off: the helper's messages have the shared stamp %s" % [last])
	s.sun_on = true
	for dt in [0, 4000, Defs.NIGHT_START + 50, Defs.DAY_TICKS - 1]:
		s.day_time = dt
		t.check(CivMarks.seen_text(s, s.tick) == SurvivalHud.clock_at(s, hx), "sun on: a sighting now = my home's clock (%s)" % CivMarks.seen_text(s, s.tick))
		ev.feed(s, 0)
		last = ev.items().back()
		var want := SurvivalHud.clock_at(s, s.hero_tile().x)
		t.check(SurvivalHud.clock_text(int(last[0]), int(last[1])) == want, "sun on: a message now = my clock (%s)" % want)
		# the town log: stamped by the sim on the planet clock, to the minute (a minute is at most 15 ticks)
		var tk := DC.clock_ticks(DC.clock_mins(dt))
		var got := PeopleScreen.local_line("Day %d %s The Reeds moved in at 10:30" % [s.day, DC.clock_text(dt)], hx)
		var exp := "Day %d %s The Reeds moved in at 10:30" % [Sun.local_day(s.day, tk, hx), DC.clock_text(Sun.local_time(tk, hx))]
		t.check(got == exp and absi(tk - dt) <= 15, "town log line: %s, want %s" % [got, exp])
	t.check(PeopleScreen.local_line("No stamp here", hx) == "No stamp here", "a line without a stamp stays as it is")
