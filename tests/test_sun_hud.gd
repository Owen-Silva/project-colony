extends RefCounted
## Lane sun-l6: the clock, the weather chip, the drought line, the console and the helper read the real sun and the
## regional weather from the sim's own helpers; with both flags off every text is the one players had before.

const OldSky = preload("res://tests/old_sky.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sun = preload("res://sim/sun.gd")
const SurvivalHud = preload("res://ui/survival_hud.gd")
const Overview = preload("res://ui/overview.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const Console = preload("res://ui/console.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")
const TradeScreen = preload("res://ui/trade_screen.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const Chip = preload("res://ui/weather_chip.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")

const SEED := 424242

func _world(sun := false, wx := false):
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.sun_on = sun
	s.weather_on = wx
	s.step()
	return s

# --- 1. Clock ----------------------------------------------------------------------------------------------------------

func test_clock_off_is_the_shared_clock(t) -> void:
	var s = _world()
	for x in [0, 777, Defs.WORLD_W / 2, Defs.WORLD_W - 1]:
		t.check(SurvivalHud.clock_at(s, x) == "Day %d  %s" % [s.day, DC.clock_text(s.day_time)], "sun off, x %d: %s" % [x, SurvivalHud.clock_at(s, x)])
	t.check(TradeScreen.when_text(s, s.tick) == SurvivalHud.clock_text(s.day, s.day_time), "sun off: a deal now has the shared stamp")
	for cid in s.civs.civ_ids().slice(0, 3):
		t.check(TradeScreen.there_text(s, cid) == "", "sun off: no local time on civ cards")

func test_clock_on_is_the_sims_local_time(t) -> void:
	var s = _world(true)
	for d in [[1, 0], [3, 4000], [5, Defs.DAY_TICKS - 1]]:
		s.day = d[0]
		s.day_time = d[1]
		for i in 8:
			var x: int = Defs.WORLD_W * i / 8 + 3
			var want := "Day %d  %s" % [Sun.local_day(s.day, s.day_time, x), DC.clock_text(s.local_time_at(x))]
			t.check(SurvivalHud.clock_at(s, x) == want, "x %d: %s, want %s" % [x, SurvivalHud.clock_at(s, x), want])
			var lt: int = s.local_time_at(x)
			t.check((SurvivalHud.part_at(lt) == "Night") == s.is_night_at(x), "x %d: %s vs the sim's night %s" % [x, SurvivalHud.part_at(lt), s.is_night_at(x)])
	t.check(SurvivalHud.part_at(0) == "Dawn" and SurvivalHud.part_at(Defs.DUSK_CALL) == "Day"
		and SurvivalHud.part_at(Defs.NIGHT_START - 1) == "Dusk" and SurvivalHud.part_at(Defs.NIGHT_START) == "Night", "the four parts change where the sim says")
	var hx: int = s.colony.home.x
	t.check(TradeScreen.when_text(s, s.tick) == SurvivalHud.clock_at(s, hx), "a deal now = my home's clock: %s" % TradeScreen.when_text(s, s.tick))
	for cid in s.civs.civ_ids().slice(0, 3):
		var cx: int = s.civs.settlement(s.civs.civ(cid).capital).x
		t.check(TradeScreen.there_text(s, cid) == " There it is %s." % SurvivalHud.clock_at(s, cx), "civ %d: %s" % [cid, TradeScreen.there_text(s, cid)])

# --- 2. Weather chip ---------------------------------------------------------------------------------------------------

func _wx_world(d: int):
	var s = Sim.new()
	OldSky.start(s, SEED)
	s.difficulty = d
	s.colony.difficulty = d
	s._wx_start(false)
	return s

func _at(s, tk: int) -> void:
	s.tick = tk
	Weather.refresh(s)

## A tile and tick where the sky is clear with weather on its way: [x, y], or [] (the test then fails, never skips).
func _find_coming(s, storm_only := false) -> Array:
	for i in 60:
		_at(s, i * 1800)
		for cy in range(1, WD.TAB_H, 3):
			for cx in range(0, WD.TAB_W, 2):
				var x: int = (cx << WD.TAB_CELL_SHIFT) + 128
				var y: int = (cy << WD.TAB_CELL_SHIFT) + 128
				if (Weather.cell_at(s, x, y) & 7) == Weather.CLEAR and Weather.incoming(s, x, y, storm_only).x > 90:
					return [x, y]
	return []

func test_chip_nothing_while_the_weather_is_off(t) -> void:
	var s = _world()
	var h: Vector2i = s.colony.home
	t.check(int(Chip.look(s, h.x, h.y).mode) == Chip.NONE and Chip.line(Chip.look(s, h.x, h.y), 1) == "", "weather off: no chip")
	t.check(Chip.drought_line(s.colony) == "", "weather off: no drought line")

func test_chip_eta_and_direction_are_the_sims(t) -> void:
	var s = _wx_world(2)
	var seen := 0
	for i in 40:
		_at(s, i * 2400)
		for cy in range(1, WD.TAB_H, 5):
			for cx in range(0, WD.TAB_W, 7):
				var x: int = (cx << WD.TAB_CELL_SHIFT) + 128
				var y: int = (cy << WD.TAB_CELL_SHIFT) + 128
				var inc := Weather.incoming(s, x, y)
				if (Weather.cell_at(s, x, y) & 7) != Weather.CLEAR or inc.x <= 0:
					continue
				seen += 1
				var st := Chip.look(s, x, y)
				var back: String = Weather.DIR_NAMES[(inc.w + 4) % 8]
				var storm := Weather.stormy(inc.y | (inc.z << 3))
				var word := "Storm" if storm and inc.y == Weather.RAIN else String(WD.KIND_NAMES[inc.y]).capitalize()
				for sp in [1, 2, 3]:
					var want := "%s in %d s, from the %s" % [word, ceili(inc.x / (30.0 * sp)), back]
					if Chip.line(st, sp) != want:
						t.check(false, "tile %d,%d at %dx: '%s', want '%s'" % [x, y, sp, Chip.line(st, sp), want])
						return
	t.check(seen > 20, "compared %d forecasts at 1x, 2x and 3x" % seen)
	t.check(Chip.from_word(0) == "west" and Chip.from_word(2 << 5) == "north" and Chip.from_word(4 << 5) == "east",
		"moving east = from the west; south = from the north; west = from the east")

## "N s left" against the sim itself: step on to the end the chip names. The kind covers the tile right up to it.
func test_chip_left_is_when_the_sim_clears(t) -> void:
	var s = _wx_world(1)
	var done := 0
	var late := 0
	for i in 80:
		if done >= 25:
			break
		for cy in range(1, WD.TAB_H, 5):
			for cx in range(i % 7, WD.TAB_W, 7):
				if done >= 25:
					break
				_at(s, i * 2700)
				var x: int = (cx << WD.TAB_CELL_SHIFT) + 128
				var y: int = (cy << WD.TAB_CELL_SHIFT) + 128
				var k := Weather.kind_at(s, x, y)
				if k == Weather.CLEAR:
					continue
				var a: int = s.tick
				var end := Chip.ends_at(s, x, y, k)
				if end == Chip.LONG or end <= a:
					continue
				done += 1
				_at(s, end)
				if Weather.kind_at(s, x, y) == k:
					late += 1                # a system born since: allowed, it is unknown when the chip speaks
	t.check(done >= 25, "found %d endings inside the window" % done)
	t.check(late <= done / 5, "the weather was gone when the chip said in %d of %d" % [done - late, done])

func test_chip_forced_weather_counts_down(t) -> void:
	var s = _wx_world(1)
	var h: Vector2i = s.colony.home
	s.wx_force = PackedInt32Array()
	Weather.force(s, Weather.SNOW, h.x, h.y, 30 * 40, 2)
	var st := Chip.look(s, h.x, h.y)
	t.check(int(st.mode) == Chip.HERE and int(st.kind) == Weather.SNOW, "snow is here: %s" % [st])
	var left := Chip.ends_at(s, h.x, h.y, Weather.SNOW) - int(s.tick)
	t.check(absi(left - 30 * 40) <= WD.ETA_STEP, "40 s of snow: %d ticks left" % left)
	st.ticks = 750
	t.check(Chip.line(st, 1) == "Snow, 25 s left" and Chip.line(st, 3) == "Snow, 9 s left", "25 s: %s / %s" % [Chip.line(st, 1), Chip.line(st, 3)])

func test_chip_tip_reads_the_sims_effects(t) -> void:
	for d in 3:
		var s = _wx_world(d)
		var c = s.colony
		for k in range(1, WD.KIND_NAMES.size()):
			for lv in [1, 3]:
				s.wx_force = PackedInt32Array()
				Weather.force(s, k, c.home.x, c.home.y, 30 * 600, lv)
				for i in 30:
					s.step()
				var b := Weather.cell_at(s, c.home.x, c.home.y)
				if (b & 7) != k:
					t.check(false, "forced %s is not over the home" % WD.KIND_NAMES[k])
					continue
				var e := "|".join(Chip.effects(s, c, b))
				var w := "%s level %d on %s: %s" % [WD.KIND_NAMES[k], lv, Defs.DIFFICULTY_NAMES[d], e]
				# the forecast's answers = the colony's own once that weather is over it
				var u = Chip.under(s, c, b)
				t.check(Weather.bolt_pct(u) == Weather.bolt_pct(c) and Weather.wind_pct(s, u) == Weather.wind_pct(s, c)
					and Weather.spread_pct(u) == Weather.spread_pct(c) and Weather.crop_pct(u) == Weather.crop_pct(c), "the colony helpers agree: " + w)
				t.check(e.contains("walks at %d%%" % Weather.move_pct_b(b)) == (Weather.move_pct_b(b) != 100), "slow: " + w)
				t.check(e.contains("Lightning") == (Weather.bolt_pct(c) > 0), "lightning: " + w)
				t.check(e.contains("take shelter") == (Weather.stormy(b) and WD.SHELTER[d]), "shelter: " + w)
				t.check(e.contains("Hurts you") == (Weather.stormy(b) and Defs.STORM_DMG[d] > 0), "damage: " + w)
				var tip := Chip.tip(s, c, Chip.look(s, c.home.x, c.home.y), c.home.y)
				t.check(tip.contains("Season: " + String(WD.SEASON_NAMES[Weather.season(s, c.home.y)])) and tip.contains(Defs.DIFFICULTY_NAMES[d]), "tip: " + tip)
				if d == 0:
					t.check(not e.contains("Lightning") and not e.contains("shelter") and not e.contains("Soldiers"), "Peaceful only slows: " + w)

func _hud(t, s):
	var h = SurvivalHud.new()
	t.root.add_child(h)
	h.refresh(s)
	return h

func scene_test_chip_on_the_clock_card(t) -> void:
	var off = _world()
	var h = _hud(t, off)
	t.check(not h.weather_chip.visible and h._top.custom_minimum_size.x == 0.0, "weather off: no chip, no width kept for it")
	off.storm_t = 300
	h.refresh(off)
	t.check(h.weather_label.text.replace("\n", " ").begins_with("STORM (10 s): everyone slower"), "weather off: today's storm line (%s)" % h.weather_label.text)
	h.free()
	var s = _wx_world(2)
	var spot := _find_coming(s)
	t.check(not spot.is_empty(), "found weather on its way")
	if spot.is_empty():
		return
	s.hero_x = spot[0] * Defs.SUB
	s.hero_y = spot[1] * Defs.SUB
	h = _hud(t, s)
	var chip = h.weather_chip
	t.check(chip.icon.custom_minimum_size.y > chip.icon.custom_minimum_size.x, "space below the weather icon")
	var inc := Weather.incoming(s, spot[0], spot[1])
	t.check(chip.visible and chip.label.text.contains(" in %d s, from the " % ceili(inc.x / 30.0)), "chip: '%s' for %s" % [chip.label.text, inc])
	s.speed = 3
	h.refresh(s)
	t.check(chip.label.text.contains(" in %d s, from the " % ceili(inc.x / 90.0)), "at 3x: '%s'" % chip.label.text)
	t.check(chip.tooltip_text.contains("Season: "), "hover text: " + chip.tooltip_text)
	s.speed = 1
	var w0: float = h.card_rect().size.x
	var seen := {}
	for k in range(1, WD.KIND_NAMES.size()):
		for lv in [1, 3]:
			s.wx_force = PackedInt32Array()
			Weather.force(s, k, spot[0], spot[1], 30 * 50, lv)
			h.refresh(s)
			seen[chip.label.text] = true
			t.check(h.card_rect().size.x == w0, "'%s': card %d wide, was %d" % [chip.label.text, h.card_rect().size.x, w0])
	t.check(seen.size() >= 6, "kinds shown: %s" % [seen.keys()])
	t.check(not h.weather_label.text.to_lower().contains("storm"), "weather on: the old storm line is gone (%s)" % h.weather_label.text)
	h.free()

# --- 3. Drought --------------------------------------------------------------------------------------------------------

func test_drought_line_is_the_colonys_numbers(t) -> void:
	for d in 3:
		var s = _wx_world(d)
		var c = s.colony
		c.wx_on = true
		c.drought_days = WD.DROUGHT_ONSET_DAYS - 1
		t.check(Chip.drought_line(c) == "", "no drought yet: no line")
		c.drought_days = WD.DROUGHT_ONSET_DAYS + 1
		t.check(Chip.drought_line(c) == "Drought, day %d: crops at %d%%" % [c.drought_days, Weather.crop_pct(c)], Chip.drought_line(c))
		c.wx_on = false
		t.check(Chip.drought_line(c) == "", "weather off: no line")

func scene_test_drought_on_the_overview(t) -> void:
	var s = _wx_world(1)
	var o = Overview.new()
	t.root.add_child(o)
	o.refresh(s)
	var row: Control = o.values["Drought"].get_parent()
	t.check(not row.visible, "no drought: no row")
	s.colony.wx_on = true
	s.colony.drought_days = 2
	o.refresh(s)
	t.check(row.visible and o.values["Drought"].text == "day 2: crops at %d%%" % Weather.crop_pct(s.colony), "row: '%s'" % o.values["Drought"].text)
	var b: Dictionary = s.colony._new_building("farm", 0, 0)
	b.done = true
	t.check(ColonyHud.building_lines(s, b).has(Chip.drought_line(s.colony)), "the farm's panel says it too")
	s.colony.wx_on = false
	o.refresh(s)
	t.check(not row.visible, "weather off: no row")
	t.check(not "\n".join(ColonyHud.building_lines(s, b)).contains("rought"), "weather off: nothing on the farm")
	o.free()

# --- 4. Console --------------------------------------------------------------------------------------------------------

func test_console_off_says_what_it_said(t) -> void:
	var s = _world()
	for sim in [null, s]:
		for l in [["/time", "Usage: /time set day|night|<tick>"], ["/weather", "Usage: /weather clear|storm"],
				["/weather snow", "Usage: /weather clear|storm"], ["/weather storm 60", "Usage: /weather clear|storm"],
				["/weather storm", "Weather set to storm"], ["/weather clear", "Weather set to clear"]]:
			t.check(String(Console.parse(l[0], 7, 1, true, sim).reply) == l[1], "%s: %s" % [l[0], Console.parse(l[0], 7, 1, true, sim).reply])
		t.check(Console.help_text(sim) == Console.help_text() and Console.complete("/weather s", sim) == "/weather storm ", "/help and Tab as before")

func test_console_time_and_weather_when_on(t) -> void:
	var s = _wx_world(1)
	s.sun_on = true
	s.day_time = 4000
	var hx: int = s.hero_tile().x
	var r: Dictionary = Console.parse("/time", 7, 1, true, s)
	t.check(r.cmd == null and not r.error and String(r.reply) == "Local time here: %s, %s" % [SurvivalHud.clock_at(s, hx), SurvivalHud.part_at(s.local_time_at(hx))], "/time: %s" % r.reply)
	# the words = the sim's own, from its cheat's usage line
	s.events.clear()
	s._wx_cheat("no-such-kind", null)
	t.check(s.events.size() == 1 and String(Console.parse("/weather", 7, 1, true, s).reply) == String(s.events[0]),
		"/weather: '%s', the sim: %s" % [Console.parse("/weather", 7, 1, true, s).reply, s.events])
	for k in Console.WX_KINDS:
		var q: Dictionary = Console.parse("/weather %s 60" % k, s.tick, 1, true, s)
		t.check(q.cmd is Dictionary and not q.error, "/weather %s 60: %s" % [k, q.reply])
		s.enqueue(q.cmd)
		s.step()
		var got := Weather.kind_at(s, hx, s.hero_tile().y)
		t.check((got == Weather.CLEAR) == (k == "clear"), "/weather %s: the sky over me is %s" % [k, WD.KIND_NAMES[got]])
	for bad in ["/weather rain 0", "/weather rain abc", "/weather rain %d" % (Defs.CHEAT_STORM_MAX_S + 1), "/weather hail", "/weather rain 5 5"]:
		t.check(bool(Console.parse(bad, 7, 1, true, s).error), "%s is refused" % bad)
	for l in ["/time", "/time set day", "/weather", "/weather on", "/weather rain"]:
		var c: Dictionary = Console.parse(l, 7, 1, false, s)
		t.check(c.cmd == null and String(c.reply) == Console.HOST_ONLY, "a client's %s: %s" % [l, c.reply])

func test_console_weather_on_reaches_the_switch(t) -> void:
	var s = _world()
	s.enqueue(Console.parse("/weather on", s.tick, 1, true, s).cmd)
	for i in 3:
		s.step()
	t.check(s.wx_pending and not s.weather_on, "/weather on arms the switch (pending %s, on %s)" % [s.wx_pending, s.weather_on])

# --- 5. Helper snapshot ------------------------------------------------------------------------------------------------

func _head(s) -> String:
	return "\n".join(WorldSnapshot.new().header({"sim": s, "me": 0, "mode": "solo"}).lines)

func test_snapshot_header(t) -> void:
	var s = _world()
	t.check(_head(s).contains("\n%s (%s). " % [SurvivalHud.clock_text(s.day, s.day_time), "night" if s.is_night() else "day"]), "off: as before: " + _head(s))
	s = _wx_world(1)
	s.sun_on = true
	var h: Vector2i = s.hero_tile()
	s.day_time = posmod(Defs.NIGHT_START + 60 - Sun.offset(h.x), Defs.DAY_TICKS)
	t.check(s.is_night_at(h.x) and _head(s).contains("%s local time (night)" % SurvivalHud.clock_at(s, h.x)), "night where I stand: " + _head(s))
	Weather.force(s, Weather.SNOW, h.x, h.y, 30 * 60, 2)
	t.check(_head(s).contains(", heavy snow here"), "the weather where I stand: " + _head(s))
