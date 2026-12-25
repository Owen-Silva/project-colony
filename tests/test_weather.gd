extends RefCounted
## Lane sun-l3: live weather (sim/weather.gd, balance in sim/weather_defs.gd), behind sim.weather_on (default off).
## Covers: determinism (two sims, warm incremental list == cold list across epochs), no floats / RNG / clock in
## weather.gd + weather_defs.gd, a fixed cross-platform digest of the systems and the env table, flag off bit-identical
## (no "wx" in the hash or the save, the old storm cheat), each difficulty row of the effects table, eta, the cheats
## ("/weather on" at the next epoch; forced systems), the army's env lookup, save v9 round trip + refusals.

const OldSky = preload("res://tests/old_sky.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")

const SEED := 424242
## The digests of test_weather_xplat_digest (Linux and Windows must both print them). 0 = not pinned yet (fails,
## prints). WX_DIGEST: the frozen gen 1 world (sim default); WX2_DIGEST: a gen 2 world (Sim.GEN_GAME, the climate kinds).
const WX_DIGEST := 901103106
const WX2_DIGEST := 2100641036

# --- setup ---------------------------------------------------------------------------------------------------------

## A fresh world with the shared clock and the old storms (tests/old_sky.gd).
func _off_world(gen: int = 0):
	return OldSky.start(Sim.new(), SEED, gen)

## A fresh world with live weather on from the start (as WEATHER_NEW_WORLDS would), at difficulty d.
func _wx_world(d: int, gen: int = 0):
	var s = _off_world(gen)
	s.difficulty = d
	s.colony.difficulty = d
	s.storm_next = s.tick + 1000000
	s._wx_start(false)
	return s

func _has_wx(s) -> bool:
	for e in s.state_array():
		if typeof(e) == TYPE_ARRAY and e.size() > 0 and typeof(e[0]) == TYPE_STRING and e[0] == "wx":
			return true
	return false

## Put the sim's clock at tick tk and refresh (the weather is a pure function of the tick, the seed and the switch).
func _at(s, tk: int) -> void:
	s.tick = tk
	Weather.refresh(s)

func _mix(h: int, v: int) -> int:
	return ((h ^ (v & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF

func _digest_now(s, h: int) -> int:
	for b in Weather.table(s):
		h = _mix(h, b)
	for v in Weather.live(s):
		h = _mix(h, v)
	return h

## Force kind (level lv) over the home and step once: the colony's weather fields come from it.
func _force_home(s, kind: int, lv: int) -> void:
	s.wx_force = PackedInt32Array()
	Weather.force(s, kind, s.colony.home.x, s.colony.home.y, 30 * 600, lv)
	for i in Defs.TICK_RATE:   # a second: the colony pass sees it, and the wet-ground counter ticks
		s.step()

# --- weather.gd ----------------------------------------------------------------------------------------------------

func test_weather_season_at(t) -> void:
	var H := Defs.WORLD_H
	t.check(Weather.season_at(0, 10) == WD.SPRING and Weather.season_at(2, 10) == WD.SPRING, "days 0..2 north: spring")
	t.check(Weather.season_at(3, 10) == WD.SUMMER and Weather.season_at(6, 10) == WD.AUTUMN and Weather.season_at(9, 10) == WD.WINTER,
		"north seasons: %d %d %d" % [Weather.season_at(3, 10), Weather.season_at(6, 10), Weather.season_at(9, 10)])
	t.check(Weather.season_at(12, 10) == WD.SPRING, "the year is 12 days")
	t.check(Weather.season_at(0, H / 2 + 1) == WD.AUTUMN and Weather.season_at(3, H - 1) == WD.WINTER and Weather.season_at(0, H / 2) == WD.SPRING,
		"south is opposite (rows > H/2)")

## Two sims, same seed: the same systems and table at every probe; a sim stepped warm through the epochs (the
## incremental list) equals one built cold at the same tick.
func test_weather_determinism_warm_equals_cold(t) -> void:
	var a = _wx_world(Defs.Difficulty.HARD)
	var b = _wx_world(Defs.Difficulty.HARD)
	var bad := 0
	var empty := 0
	var probes := 0
	var tk := 0
	while tk <= 12 * WD.EPOCH:
		_at(a, tk)   # warm: one state carried epoch after epoch (the incremental rebuild)
		probes += 1
		b.wxs = null   # cold: a fresh state (as a load or a join)
		_at(b, tk)
		if Weather.table(a) != Weather.table(b) or Weather.live(a) != Weather.live(b):
			bad += 1
		if Weather.live(a).is_empty():
			empty += 1
		tk += 7 * WD.REFRESH
	t.check(bad == 0, "warm != cold at %d of %d probes" % [bad, probes])
	t.check(empty < probes / 4, "no systems at %d of %d probes (the spawn rate is off)" % [empty, probes])
	t.check(Weather.table(a).size() == WD.TAB_W * WD.TAB_H, "table size %d" % Weather.table(a).size())
	var n: int = Weather.live(a).size() / Weather.V_N
	t.check(n > 0 and n < 400, "%d systems alive (expect tens)" % n)
	var g1 := _kinds(a)   # gen 1 (the frozen sim default): one temperate biome, so rain / snow / fog only
	t.check(g1.has(Weather.RAIN) and g1.has(Weather.SNOW), "gen 1 kinds %s over a year (rain and snow expected)" % [g1.keys()])
	var g2 := _kinds(_wx_world(Defs.Difficulty.HARD, Sim.GEN_GAME))   # gen 2 (real new worlds): the climate biomes
	print("WXKINDS gen1=%s gen2=%s" % [g1.keys(), g2.keys()])
	t.check(g2.size() >= 4, "gen 2: only kinds %s over a year" % [g2.keys()])

## The kinds of the live systems over a year (12 days), sampled at each epoch.
func _kinds(s) -> Dictionary:
	var kinds := {}
	var tk := 0
	while tk < 12 * Defs.DAY_TICKS:
		_at(s, tk)
		var lv: PackedInt32Array = Weather.live(s)
		for o in range(0, lv.size(), Weather.V_N):
			kinds[lv[o + Weather.V_KIND]] = true
		tk += WD.EPOCH
	return kinds

## No floats, RNG or wall clock in weather.gd / weather_defs.gd (test_sun's scan). Strings and comments stripped.
func test_weather_no_float(t) -> void:
	var banned := RegEx.new()
	banned.compile("\\b(float|randf|randi|randf_range|randi_range|randomize|RandomNumberGenerator|Time|OS|sqrt|pow|exp|sin|cos|tan|atan2|lerp|lerpf|INF|NAN|PI|TAU|Vector2|Vector3|snapped|floor|ceil|round|fmod|fposmod)\\b")
	var flit := RegEx.new()
	flit.compile("(?<![\\w.])(\\d+\\.\\d*|\\.\\d+)(e[+-]?\\d+)?(?![\\w.])|\\b\\d+e[+-]?\\d+\\b")
	var strs := RegEx.new()
	strs.compile("\"(\\\\.|[^\"\\\\])*\"")
	var hits: Array = []
	var lines := 0
	for f in ["res://sim/weather.gd", "res://sim/weather_defs.gd"]:
		var src := FileAccess.get_file_as_string(f)
		t.check(src != "", "%s missing" % f)
		var ln := 0
		for line in src.split("\n"):
			ln += 1
			lines += 1
			var code := strs.sub(line, "\"\"", true)
			var hashp := code.find("#")
			if hashp >= 0:
				code = code.substr(0, hashp)
			var m := banned.search(code)
			if m != null:
				hits.append("%s:%d %s" % [f, ln, m.get_string()])
			var m2 := flit.search(code)
			if m2 != null:
				hits.append("%s:%d float literal %s" % [f, ln, m2.get_string()])
	t.check(lines > 200, "scanned %d lines" % lines)
	t.check(hits.is_empty(), "float/RNG/clock in weather.gd / weather_defs.gd: %s" % [hits])
	t.check(banned.search("var x: float = 1") != null and flit.search("var y := 0.5") != null, "the scan finds nothing")

## A fixed digest of the systems and the table at set ticks (integer FNV-1a). The same number on every OS.
func test_weather_xplat_digest(t) -> void:
	var s = _wx_world(Defs.Difficulty.CHILL)
	var h := 2166136261
	for tk in [0, WD.REFRESH, WD.EPOCH - WD.REFRESH, WD.EPOCH, 5 * WD.EPOCH + 90, 2 * Defs.DAY_TICKS, 9 * Defs.DAY_TICKS + 4500]:
		_at(s, tk)
		h = _digest_now(s, h)
	h = _mix(h, Weather.eta(s, s.colony.home.x, s.colony.home.y) + 1)
	print("WXDIGEST %d" % h)
	t.check(WX_DIGEST != 0, "WX_DIGEST not pinned: this run printed %d" % h)
	t.check(WX_DIGEST == 0 or h == WX_DIGEST, "weather digest %d != pinned %d (cross-platform drift or a weather change)" % [h, WX_DIGEST])
	var s2 = _wx_world(Defs.Difficulty.HARD, Sim.GEN_GAME)
	var h2 := 2166136261
	for tk in [0, WD.EPOCH, 3 * Defs.DAY_TICKS + 2 * WD.EPOCH, 7 * Defs.DAY_TICKS + 900]:
		_at(s2, tk)
		h2 = _digest_now(s2, h2)
	h2 = _mix(h2, Weather.eta(s2, s2.colony.home.x, s2.colony.home.y) + 1)
	print("WXDIGEST2 %d" % h2)
	t.check(WX2_DIGEST != 0, "WX2_DIGEST not pinned: this run printed %d" % h2)
	t.check(WX2_DIGEST == 0 or h2 == WX2_DIGEST, "gen 2 weather digest %d != pinned %d" % [h2, WX2_DIGEST])

# --- flag off ------------------------------------------------------------------------------------------------------

## Off: nothing in the hash or the save, the colony fields neutral, the army reads no weather, and the old storm cheat
## works as before ("rain" = "storm"; other kinds give the usage line).
func test_weather_flag_off_identity(t) -> void:
	var s = _off_world()
	t.check(not s.weather_on and not s.wx_pending and s.wxs == null and Weather.table(s).is_empty(), "a world with weather off has live weather")
	var b = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), b) == "", "weather off: the save does not load")
	var bad := 0
	for i in 200:
		s.step()
		b.step()
		if s.state_hash() != b.state_hash():
			bad += 1
	t.check(bad == 0, "weather off: twin drifts %d ticks" % bad)
	t.check(not _has_wx(s) and not s.to_dict().has("wx"), "weather off: a wx entry in the hash or the save")
	t.check(SaveSystem.save_version_for(s) == SaveSystem.SAVE_VERSION and SaveSystem.SAVE_VERSION == 7, "weather off: not a v7 save")
	var c = s.colony
	t.check(not c.wx_on and c.wx_cell == 0 and c.crop_pct == 100 and c.grace_pct == 100 and c.drought_days == 0 and c.rain_s == 0,
		"weather off: colony weather fields set")
	t.check(Weather.bolt_pct(c) == (100 if c.storm_now else 0) and Weather.spread_pct(c) == 100 and Weather.crop_pct(c) == 100,
		"weather off: lightning / spread / crop changed")
	t.check(s.army == null or not s.army.env_wx, "weather off: the army reads the weather")
	s.enqueue(Commands.cheat(s.tick, "weather", ["rain", 20]))
	s.step()
	t.check(s.storm_t > 0 and s.storm_t <= 20 * Defs.TICK_RATE and not s.weather_on, "weather off: /weather rain is not the old storm")
	s.enqueue(Commands.cheat(s.tick, "weather", ["clear"]))
	s.step()
	t.check(s.storm_t == 0 and s.storm_next > s.tick, "weather off: /weather clear")
	var st: int = s.storm_t
	s.enqueue(Commands.cheat(s.tick, "weather", ["snow"]))
	s.step()
	t.check(s.storm_t == st and s.wx_force.is_empty() and not s.wx_pending, "weather off: /weather snow did something")

# --- effects by difficulty -----------------------------------------------------------------------------------------

## Owen's table: Peaceful looks + slow only; Chill rain / snow slow, lightning (level-3 rain only, x2 in a drought),
## drought crops -20 %; Hard everything (seasons, shelter, snow cold, gale, sight / hit) and STORM_DMG as today.
func test_weather_difficulty_rows(t) -> void:
	for d in [Defs.Difficulty.PEACEFUL, Defs.Difficulty.CHILL, Defs.Difficulty.HARD]:
		var hard: bool = d == Defs.Difficulty.HARD
		var s = _wx_world(d)
		var c = s.colony
		# heavy rain over home
		_force_home(s, Weather.RAIN, 3)
		t.check(c.wx_on and (c.wx_cell & 7) == Weather.RAIN and ((c.wx_cell >> 3) & 3) == 3, "d%d: home cell %d, not heavy rain" % [d, c.wx_cell])
		t.check(c.move_pct == WD.SLOW_PCT[3] and c.storm_now, "d%d: heavy rain slow %d storm %s" % [d, c.move_pct, c.storm_now])
		t.check(Weather.bolt_pct(c) == (0 if d == Defs.Difficulty.PEACEFUL else 100), "d%d: lightning %d in heavy rain" % [d, Weather.bolt_pct(c)])
		c.drought_days = WD.DROUGHT_ONSET_DAYS
		t.check(Weather.bolt_pct(c) == (0 if d == Defs.Difficulty.PEACEFUL else WD.BOLT_DROUGHT_PCT), "d%d: drought lightning %d" % [d, Weather.bolt_pct(c)])
		t.check(c.night_call == (hard or s.shelter_call()), "d%d: shelter call %s in a storm at home (Hard only)" % [d, c.night_call])
		c.drought_days = 0
		# light rain: slow, no lightning, no storm
		_force_home(s, Weather.RAIN, 1)
		t.check(c.move_pct == WD.SLOW_PCT[1] and not c.storm_now and Weather.bolt_pct(c) == 0, "d%d: light rain %d %s %d" % [d, c.move_pct, c.storm_now, Weather.bolt_pct(c)])
		t.check(c.rain_s > WD.RAIN_WET_S - 2, "d%d: rain did not wet the ground (rain_s %d)" % [d, c.rain_s])
		# snow: Hard cold + shorter cold grace; elsewhere only the slow
		_force_home(s, Weather.SNOW, 3)
		var night: bool = s.is_night()
		t.check(c.move_pct == WD.SLOW_PCT[3], "d%d: snow slow %d" % [d, c.move_pct])
		t.check(c.cold_now == (night or hard), "d%d: snow cold %s (night %s; Hard only by day)" % [d, c.cold_now, night])
		t.check(c.grace_pct == (WD.GRACE_PCT[d] if hard else 100), "d%d: snow grace %d" % [d, c.grace_pct])
		# gale: Hard wind and downwind fire spread
		_force_home(s, Weather.GALE, 3)
		t.check(c.move_pct == 100, "d%d: a gale slows (%d)" % [d, c.move_pct])
		t.check(Weather.wind_pct(null, c) == (WD.GALE_WIND_PCT[3] if hard else 100), "d%d: gale wind %d" % [d, Weather.wind_pct(null, c)])
		t.check(Weather.spread_pct(c) == (WD.GALE_SPREAD_PCT if hard else 100), "d%d: gale spread %d" % [d, Weather.spread_pct(c)])
		var dir: int = (c.wx_cell >> 5) & 7
		var b0 := {"x": 100, "y": 100}
		var east := {"x": 100 + Weather.DIR_DX[dir] * 5, "y": 100 + Weather.DIR_DY[dir] * 5}
		var west := {"x": 100 - Weather.DIR_DX[dir] * 5, "y": 100 - Weather.DIR_DY[dir] * 5}
		t.check(Weather.downwind(c, b0, east) and not Weather.downwind(c, b0, west), "d%d: downwind dir %d" % [d, dir])
		# drought crops (Chill -20, Hard -40) and Hard seasons
		_force_home(s, Weather.HEAT, 1)
		c.drought_days = WD.DROUGHT_ONSET_DAYS
		c.wx_season = WD.SUMMER
		c.rain_s = 0
		var exp_crop: int = 100 + WD.DROUGHT_CROP_PCT[d] + (WD.SEASON_CROP_PCT[WD.SUMMER] if hard else 0)
		t.check(Weather.crop_pct(c) == exp_crop, "d%d: drought summer crop %d != %d" % [d, Weather.crop_pct(c), exp_crop])
		c.drought_days = 0
		c.wx_season = WD.WINTER
		t.check(Weather.crop_pct(c) == maxi(WD.CROP_PCT_MIN, 100 + (WD.SEASON_CROP_PCT[WD.WINTER] if hard else 0)), "d%d: winter crop %d" % [d, Weather.crop_pct(c)])
		t.check(Weather.grace_pct(c) == (WD.GRACE_PCT[d] if hard else 100), "d%d: winter grace %d" % [d, Weather.grace_pct(c)])
		c.wx_season = WD.SPRING
		c.rain_s = 10
		t.check(Weather.crop_pct(c) == 100 + ((WD.SEASON_CROP_PCT[WD.SPRING] + WD.SPRING_RAIN_CROP_PCT) if hard else 0), "d%d: spring rain crop %d" % [d, Weather.crop_pct(c)])
		# sight / hit (Hard only), as the army reads them
		for k in [Weather.FOG, Weather.SAND, Weather.RAIN]:
			var bb: int = k | (3 << 3)
			var es: int = 100
			var eh: int = 0
			if hard:
				es = WD.FOG_SIGHT_PCT if k == Weather.FOG else (WD.SAND_SIGHT_PCT if k == Weather.SAND else WD.RAIN_SIGHT_PCT[3])
				eh = WD.FOG_HIT_BP if k == Weather.FOG else (0 if k == Weather.SAND else WD.RAIN_HIT_BP[3])
			t.check(Weather.sight_pct_b(bb, d) == es and Weather.hit_bp_b(bb, d) == eh, "d%d kind %d: sight %d hit %d" % [d, k, Weather.sight_pct_b(bb, d), Weather.hit_bp_b(bb, d)])

## Drought days count at each planet-day boundary under a heat system at home, and reset outside one.
func test_weather_drought_days_count(t) -> void:
	var s = _wx_world(Defs.Difficulty.CHILL)
	var c = s.colony
	_force_home(s, Weather.HEAT, 1)
	s.day_time = Defs.DAY_TICKS - 3
	for i in 6:
		s.step()
	t.check(c.drought_days == 1, "a day under heat: drought_days %d" % c.drought_days)
	t.check(Weather.crop_pct(c) == 100 + WD.DROUGHT_CROP_PCT[Defs.Difficulty.CHILL], "Chill drought crop %d" % Weather.crop_pct(c))
	_force_home(s, Weather.CLEAR, 0)
	s.day_time = Defs.DAY_TICKS - 3
	for i in 6:
		s.step()
	t.check(c.drought_days == 0, "clear day: drought_days %d" % c.drought_days)

# --- eta -----------------------------------------------------------------------------------------------------------

## A tile in a moving system's path: eta within WARN, about when the system's centre gets there, and the cell has
## weather by then; a tile with nothing in reach: -1; inside a system: 0.
func test_weather_eta(t) -> void:
	var s = _wx_world(Defs.Difficulty.HARD)
	var lead: int = WD.WARN - 2 * WD.ETA_STEP
	var tested := 0
	var ahead := 0
	var bad := 0
	var tk := 3 * WD.EPOCH
	while tested < 8 and tk < 30 * WD.EPOCH:
		_at(s, tk)
		var lv: PackedInt32Array = Weather.live(s)
		for o in range(0, lv.size(), Weather.V_N):
			if tested >= 8:
				break
			var vx: int = lv[o + Weather.V_VX]
			var vy: int = lv[o + Weather.V_VY]
			var ys: int = lv[o + Weather.V_Y] + vy * lead
			if (vx == 0 and vy == 0) or lv[o + Weather.V_DIE] < tk + lead + WD.REFRESH or ys < 0 or ys >= Defs.WORLD_H * Defs.SUB:
				continue
			var tx: int = posmod(lv[o + Weather.V_X] + vx * lead, Defs.WORLD_W_SUB) / Defs.SUB
			var ty: int = ys / Defs.SUB
			var e := Weather.eta(s, tx, ty)
			tested += 1
			if e < 0 or e > lead + WD.ETA_STEP:
				bad += 1
				t.check(false, "tick %d: eta %d to the tile its centre reaches in %d ticks (v %d,%d)" % [tk, e, lead, vx, vy])
				continue
			if e > 0:
				ahead += 1
			_at(s, tk + e)
			if Weather.kind_at(s, tx, ty) == Weather.CLEAR:
				bad += 1
				t.check(false, "tick %d: eta %d, but the cell is clear then" % [tk, e])
			_at(s, tk)
		tk += WD.EPOCH
	t.check(tested >= 6 and ahead >= 2, "eta: %d moving systems tested, %d still on their way" % [tested, ahead])
	t.check(bad == 0, "%d eta failures" % bad)
	# a cell nothing can reach within WARN: -1
	var found := 0
	tk = 5 * WD.EPOCH
	while found == 0 and tk < 30 * WD.EPOCH:
		_at(s, tk)
		var lv: PackedInt32Array = Weather.live(s)
		for cj in WD.TAB_H:
			for ci in WD.TAB_W:
				if found > 0:
					break
				var cx: int = ci * 256 + 128
				var cy: int = cj * 256 + 128
				var clear := true
				for o in range(0, lv.size(), Weather.V_N):
					var reach: int = lv[o + Weather.V_R] + (absi(lv[o + Weather.V_VX]) + absi(lv[o + Weather.V_VY])) * (WD.WARN + WD.ETA_STEP) / Defs.SUB + 160
					var dx: int = absi(posmod(cx - lv[o + Weather.V_X] / Defs.SUB + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)
					if dx < reach and absi(cy - lv[o + Weather.V_Y] / Defs.SUB) < reach:
						clear = false
						break
				if clear:
					found += 1
					t.check(Weather.eta(s, cx, cy) == -1, "tick %d: eta %d at a cell out of every system's reach" % [tk, Weather.eta(s, cx, cy)])
		tk += 2 * WD.EPOCH
	t.check(found > 0, "no cell out of reach found (the test's box is too wide for this seed)")
	# inside a forced system: 0; storm_eta ignores non-storms; storm_warning reads it
	Weather.force(s, Weather.SNOW, s.colony.home.x, s.colony.home.y, 3000, 3)
	t.check(Weather.eta(s, s.colony.home.x, s.colony.home.y) == 0 and Weather.storm_eta(s, s.colony.home.x, s.colony.home.y) == 0,
		"inside a forced snow storm: eta %d" % Weather.eta(s, s.colony.home.x, s.colony.home.y))
	t.check(s.storm_warning() == -1, "storm_warning while the storm is here: %d" % s.storm_warning())
	s.wx_force = PackedInt32Array()
	Weather.force(s, Weather.FOG, s.colony.home.x, s.colony.home.y, 3000, 3)
	var se := Weather.storm_eta(s, s.colony.home.x, s.colony.home.y)
	t.check(se != 0, "fog counted as a storm (storm_eta 0)")

# --- cheats --------------------------------------------------------------------------------------------------------

## "/weather on" arms the switch (hashed); live weather starts at the next epoch boundary; one way; then the kinds force
## a system over the hero ("/weather clear" holds a clear sky over it); bad args change nothing.
func test_weather_cheat_on_at_epoch(t) -> void:
	var s = _off_world()
	s.difficulty = Defs.Difficulty.HARD
	s.colony.difficulty = Defs.Difficulty.HARD
	s.storm_next = s.tick + 1000000
	s.tick = 2 * WD.EPOCH - 40
	s.enqueue(Commands.cheat(s.tick, "weather", ["on"]))
	s.step()
	t.check(s.wx_pending and not s.weather_on and _has_wx(s), "after /weather on: pending %s on %s" % [s.wx_pending, s.weather_on])
	t.check(SaveSystem.save_version_for(s) == SaveSystem.WEATHER_SAVE_VERSION, "a pending switch is not a v9 save")
	var on_tick := -1
	for i in 60:
		s.step()
		if s.weather_on and on_tick < 0:
			on_tick = s.wx_since
	t.check(on_tick == 2 * WD.EPOCH, "live weather came on at tick %d, not the epoch boundary %d" % [on_tick, 2 * WD.EPOCH])
	t.check(s.weather_on and not s.wx_pending and s.storm_t == 0 and s.storm_next == Sim.WX_NO_STORM, "the old storm not parked")
	t.check(s.colony.wx_on and Weather.table(s).size() == WD.TAB_W * WD.TAB_H, "no table / colony weather after the switch")
	for arg in ["on", "off"]:
		s.enqueue(Commands.cheat(s.tick, "weather", [arg]))
		s.step()
		t.check(s.weather_on and not s.wx_pending, "/weather %s changed a live-weather world" % arg)
	var hx: int = s.hero_x / Defs.SUB
	var hy: int = s.hero_y / Defs.SUB
	for kv in [["snow", Weather.SNOW, 3], ["fog", Weather.FOG, WD.FORCE_LEVEL], ["rain", Weather.RAIN, 2], ["storm", Weather.RAIN, 3], ["gale", Weather.GALE, 3]]:
		s.enqueue(Commands.cheat(s.tick, "weather", [kv[0], 30]))
		s.step()
		t.check(Weather.kind_at(s, hx, hy) == kv[1] and Weather.level_at(s, hx, hy) == kv[2],
			"/weather %s: cell %d/%d at the hero" % [kv[0], Weather.kind_at(s, hx, hy), Weather.level_at(s, hx, hy)])
	t.check(s.wx_force.size() == WD.FORCE_MAX * Weather.F_N, "forced list %d ints (max %d systems)" % [s.wx_force.size(), WD.FORCE_MAX])
	s.enqueue(Commands.cheat(s.tick, "weather", ["clear"]))
	s.step()
	t.check(s.wx_force.size() == Weather.F_N and Weather.kind_at(s, hx, hy) == Weather.CLEAR,
		"/weather clear: %d forced, cell %d" % [s.wx_force.size(), Weather.kind_at(s, hx, hy)])
	var h0: int = s.state_hash()
	var f0: PackedInt32Array = s.wx_force.duplicate()
	for bad in [["rain", -5], ["rain", "x"], ["hail"]]:
		s.enqueue(Commands.cheat(s.tick, "weather", bad))
	s.step()
	t.check(s.wx_force == f0, "bad /weather args changed the forced list")
	# a forced system ends: pruned at an aligned tick after its die tick
	s.enqueue(Commands.cheat(s.tick, "weather", ["snow", 1]))
	s.step()
	for i in 3 * Defs.TICK_RATE + WD.REFRESH:
		s.step()
	t.check(s.wx_force.size() <= Weather.F_N * 1, "forced systems not pruned (%d ints)" % s.wx_force.size())
	t.check(h0 != 0, "hash")

## New worlds start with the real sun and live weather (v0.3.3): on from tick 0, the old storm parked.
func test_weather_new_worlds_flag(t) -> void:
	t.check(Defs.SUN_NEW_WORLDS and WD.WEATHER_NEW_WORLDS, "new worlds must start with the sun and live weather")
	var was: bool = Sim.weather_new_worlds
	Sim.weather_new_worlds = true
	var s = Sim.new()
	s.new_game(SEED)
	Sim.weather_new_worlds = was
	t.check(s.weather_on and s.storm_next == Sim.WX_NO_STORM and Weather.table(s).size() == WD.TAB_W * WD.TAB_H, "new weather world not on")
	for i in 40:
		s.step()
	t.check(s.storm_t == 0 and s.colony.wx_on, "old storm ran or colony fields unset")

# --- army ----------------------------------------------------------------------------------------------------------

## The army's per-unit lookup (combat.gd wx_env / wx_sight / wx_hit) is exactly the env byte's sight / hit at the
## unit's cell, times the night (sun off: the shared clock's night, every column or none).
func test_weather_army_env_lookup(t) -> void:
	var s = _wx_world(Defs.Difficulty.HARD)
	Weather.force(s, Weather.FOG, s.colony.home.x, s.colony.home.y, 3000, 3)
	var a = Army.new()
	a.difficulty = Defs.Difficulty.HARD
	var bad := 0
	for night in [false, true]:
		a.wx_env(s, night)
		for i in 400:
			var tx: int = posmod(s.colony.home.x - 600 + i * 37, Defs.WORLD_W)
			var ty: int = clampi(s.colony.home.y - 300 + (i * 53) % 600, 0, Defs.WORLD_H - 1)
			var xs: int = tx * Defs.SUB + (i * 31) % Defs.SUB
			var ys: int = ty * Defs.SUB + (i * 17) % Defs.SUB
			var b: int = Weather.cell_at(s, tx, ty)
			var es: int = (AD.NIGHT_SIGHT_PCT if night else 100) * Weather.sight_pct_b(b, Defs.Difficulty.HARD) / 100
			var eh: int = (AD.NIGHT_HIT if night else 0) + Weather.hit_bp_b(b, Defs.Difficulty.HARD)
			if a.wx_sight(xs, ys) != es or a.wx_hit(xs, ys) != eh:
				bad += 1
	t.check(bad == 0, "army env lookup differs at %d unit cells" % bad)
	a.wx_env(s, false)
	var hxs: int = s.colony.home.x * Defs.SUB
	var hys: int = s.colony.home.y * Defs.SUB
	t.check(a.wx_sight(hxs, hys) == WD.FOG_SIGHT_PCT and a.wx_hit(hxs, hys) == WD.FOG_HIT_BP, "fog at home: sight %d hit %d" % [a.wx_sight(hxs, hys), a.wx_hit(hxs, hys)])

# --- save / load ---------------------------------------------------------------------------------------------------

## v9 round trip (the joiner's snapshot is the same JSON): flag, calendar, counters, forced systems and the table come
## back; the two sims stay in step across an epoch boundary. A v9 save without "wx" is refused; a pre-weather build
## (reads 1..7, and 8 only with "sun") refuses v9; a pending switch saves v9 too.
func test_weather_save_round_trip_and_refusal(t) -> void:
	var s = _wx_world(Defs.Difficulty.HARD)
	s.tick = 3 * WD.EPOCH - 200
	Weather.force(s, Weather.SNOW, s.colony.home.x + 40, s.colony.home.y, 30 * 400, 3)
	s.colony.drought_days = 2
	s.colony.rain_s = 77
	for i in 30:
		s.step()
	t.check(_has_wx(s), "weather on: no wx entry in the hash")
	var text: String = SaveSystem.to_json(s, 1)
	t.check(int(JSON.parse_string(text)["version"]) == SaveSystem.WEATHER_SAVE_VERSION and SaveSystem.WEATHER_SAVE_VERSION == 9,
		"a live-weather save is not v9")
	var b = Sim.new()
	var err: String = SaveSystem.from_json(text, b)
	t.check(err == "", "weather save refused: %s" % err)
	if err != "":
		return
	t.check(b.weather_on and not b.wx_pending and b.wx_since == s.wx_since and b.wx_cal == s.wx_cal and b.wx_force == s.wx_force,
		"loaded weather %s %s %d/%d %d/%d" % [b.weather_on, b.wx_pending, b.wx_since, s.wx_since, b.wx_cal, s.wx_cal])
	t.check(b.colony.drought_days == s.colony.drought_days and b.colony.rain_s == s.colony.rain_s, "colony counters lost")
	t.check(Weather.table(b) == Weather.table(s) and Weather.live(b) == Weather.live(s), "table / systems differ after load")
	t.check(b.colony.wx_cell == s.colony.wx_cell and b.colony.crop_pct == s.colony.crop_pct and b.colony.grace_pct == s.colony.grace_pct,
		"colony weather fields differ after load")
	t.check(b.state_hash() == s.state_hash(), "hash differs after the weather save round trip")
	var bad := 0
	for i in 400:   # crosses the epoch boundary at 3 * EPOCH
		s.step()
		b.step()
		if s.state_hash() != b.state_hash() or Weather.table(s) != Weather.table(b):
			bad += 1
	t.check(bad == 0, "loaded weather world drifts: %d ticks" % bad)
	# refusals
	var d: Dictionary = JSON.parse_string(text)
	d["sim"].erase("wx")
	t.check(SaveSystem.from_json(JSON.stringify(d), Sim.new()) != "", "a v9 save with no wx key loaded")
	t.check(not _pre_weather_reads(9, true) and _pre_weather_reads(8, true) and _pre_weather_reads(7, false),
		"a pre-weather build would read a v9 save")
	t.check(SaveSystem.WEATHER_SAVE_VERSION > SaveSystem.SUN_SAVE_VERSION and SaveSystem.SUN_SAVE_VERSION > SaveSystem.SAVE_VERSION, "versions")
	var p = _off_world()
	p.wx_pending = true
	var pt: String = SaveSystem.to_json(p, 1)
	var q = Sim.new()
	t.check(int(JSON.parse_string(pt)["version"]) == 9 and SaveSystem.from_json(pt, q) == "" and q.wx_pending and not q.weather_on,
		"a pending-switch save does not round trip as v9")
	# sun on + weather on: still v9 (both keys)
	p.sun_on = true
	t.check(SaveSystem.save_version_for(p) == 9 and p.to_dict().has("sun") and p.to_dict().has("wx"), "sun + weather: not v9 with both keys")

## The v8 build's rule (save_system.gd at 7a1c5a88): 1..7, or 8 with a "sun" key.
func _pre_weather_reads(v: int, has_sun: bool) -> bool:
	return (v >= 1 and v <= 7) or (v == 8 and has_sun)

# --- lazy table / row index / apply cache: same answers as the full table -----------------------------------------

## Every cell worked out on its own (cell_at before anything fills the table) == the whole table, gen 1 and gen 2,
## across epochs, with forced systems on top of the natural ones.
func test_weather_lazy_cells_equal_table(t) -> void:
	var bad := 0
	var probes := 0
	var seen := 0
	for gen in [0, Sim.GEN_GAME]:
		var s = _wx_world(Defs.Difficulty.HARD, gen)
		var tk := 2 * WD.EPOCH + 90
		for p in 10:
			_at(s, tk)
			if p == 4 or p == 7:   # forced systems over live natural ones (force restamps the same tick)
				var lv: PackedInt32Array = Weather.live(s)
				for o in range(0, mini(lv.size(), 3 * Weather.V_N), Weather.V_N):
					Weather.force(s, [Weather.FOG, Weather.SNOW, Weather.CLEAR][o / Weather.V_N % 3],
						lv[o + Weather.V_X] / Defs.SUB + 100, lv[o + Weather.V_Y] / Defs.SUB, 30 * 300, 2)
			t.check(s.wxs.tab_at != s.wxs.at, "gen %d probe %d: the table was filled before any read" % [gen, p])
			var lazy := PackedByteArray()
			lazy.resize(WD.TAB_W * WD.TAB_H)
			for j in WD.TAB_H:
				for i in WD.TAB_W:
					var b: int = Weather.cell_at(s, (i << WD.TAB_CELL_SHIFT) + (i * 37 + j * 11) % 256, (j << WD.TAB_CELL_SHIFT) + (j * 53) % 256)
					lazy[j * WD.TAB_W + i] = b
					if b != 0:
						seen += 1
			var full: PackedByteArray = Weather.table(s)
			probes += 1
			if lazy != full:
				bad += 1
				var n := 0
				for k in full.size():
					if lazy[k] != full[k]:
						n += 1
				t.check(false, "gen %d tick %d: %d lazy cells differ from the table" % [gen, tk, n])
			# the table read now serves cell_at
			t.check(Weather.cell_at(s, 300, 300) == full[1 * WD.TAB_W + 1], "cell_at after the fill")
			tk += 2311 * WD.REFRESH / 7
	t.check(bad == 0 and probes == 20, "lazy != table at %d of %d probes" % [bad, probes])
	t.check(seen > 100, "only %d weather cells seen (the probes see no weather)" % seen)

## The eta scan over the row index == the scan over the whole list (the pre-index algorithm, kept here).
func test_weather_scan_matches_reference(t) -> void:
	var bad := 0
	var hits := 0
	var n := 0
	for gen in [0, Sim.GEN_GAME]:
		var s = _wx_world(Defs.Difficulty.HARD, gen)
		var tk := 3 * WD.EPOCH + 30
		for p in 4:
			_at(s, tk)
			if p == 2:
				var lv: PackedInt32Array = Weather.live(s)
				if lv.size() >= Weather.V_N:
					Weather.force(s, Weather.RAIN, lv[Weather.V_X] / Defs.SUB + 300, lv[Weather.V_Y] / Defs.SUB, 30 * 300, 3)
			var rows := range(0, WD.TAB_H, 2)
			rows.append(WD.TAB_H - 1)
			for j in rows:
				for i in range(j % 4, WD.TAB_W, 4):
					var tx: int = (i << WD.TAB_CELL_SHIFT) + (i * 29 + j * 7) % 256
					var ty: int = (j << WD.TAB_CELL_SHIFT) + (i * 13) % 256
					for so in [false, true]:
						var got: Vector4i = Weather._scan(s, s.wxs, tx, ty, so)
						var want := _scan_ref(s, s.wxs, tx, ty, so)
						n += 1
						if got.x >= 0:
							hits += 1
						if got != want:
							bad += 1
							if bad <= 3:
								t.check(false, "gen %d tick %d tile %d,%d storm_only %s: %s != %s" % [gen, tk, tx, ty, so, got, want])
			tk += 5 * WD.EPOCH / 3 + 60
	t.check(bad == 0, "scan != reference at %d of %d" % [bad, n])
	t.check(hits > n / 20, "only %d of %d scans see weather coming" % [hits, n])

## The pre-index _scan: every natural system in list order, then the forced ones.
func _scan_ref(sim, st, tx: int, ty: int, storm_only: bool) -> Vector4i:
	var a: int = st.at
	var ci := tx >> WD.TAB_CELL_SHIFT
	var cj := ty >> WD.TAB_CELL_SHIFT
	var best := -1
	var bkey := -1
	var out := Vector4i(-1, 0, 0, 0)
	var s: PackedInt32Array = st.sys
	var f: PackedInt32Array = sim.wx_force
	var nat := s.size() / Weather.S_N
	for i in nat + f.size() / Weather.F_N:
		var x0: int
		var y0: int
		var vx := 0
		var vy := 0
		var born: int
		var die: int
		var r: int
		var b: int
		if i < nat:
			var o := i * Weather.S_N
			born = s[o + Weather.S_BORN]
			die = s[o + Weather.S_DIE]
			b = s[o + Weather.S_KIND] | (s[o + Weather.S_LEVEL] << 3) | (s[o + Weather.S_DIR] << 5)
			x0 = s[o + Weather.S_X]
			y0 = s[o + Weather.S_Y]
			vx = s[o + Weather.S_VX]
			vy = s[o + Weather.S_VY]
			r = s[o + Weather.S_R]
		else:
			var o := (i - nat) * Weather.F_N
			born = f[o + Weather.F_BORN]
			die = f[o + Weather.F_DIE]
			b = f[o + Weather.F_KIND] | (f[o + Weather.F_LEVEL] << 3)
			x0 = f[o + Weather.F_X] * Defs.SUB
			y0 = f[o + Weather.F_Y] * Defs.SUB
			r = WD.FORCE_RADIUS
		if die <= a or born > a + WD.WARN or (b & 7) == Weather.CLEAR or (storm_only and not Weather.stormy(b)):
			continue
		for k in WD.WARN / WD.ETA_STEP + 1:
			var tk := a + k * WD.ETA_STEP
			if tk >= die or (best >= 0 and k * WD.ETA_STEP > best):
				break
			if tk < born:
				continue
			var cx := posmod(x0 + vx * (tk - born), Defs.WORLD_W_SUB) >> 8
			var cy := clampi(y0 + vy * (tk - born), 0, Defs.WORLD_H_SUB - 1) >> 8
			if Weather._touches(cx, cy, r, ci, cj):
				var e := k * WD.ETA_STEP
				if best < 0 or e < best or (b & 31) > bkey:
					best = e
					bkey = b & 31
					out = Vector4i(e, b & 7, (b >> 3) & 3, (b >> 5) & 7)
				break
	return out

## Two Hard worlds, ticked side by side across an epoch with storms, snow and a difficulty switch at home: one the
## old way (the whole table at every stamp, apply_colony worked out every tick), one lazy with the apply cache. The
## colony's weather fields every tick and the state hash every 30 ticks match.
func test_weather_eager_equals_lazy(t) -> void:
	var a = _wx_world(Defs.Difficulty.HARD, Sim.GEN_GAME)
	var b = _wx_world(Defs.Difficulty.HARD, Sim.GEN_GAME)
	a.tick = 3 * WD.EPOCH - 600
	b.tick = a.tick
	var hx: int = a.colony.home.x
	var hy: int = a.colony.home.y
	var hash_bad := 0
	var field_bad := 0
	var storms := 0
	var cold := 0
	for i in 1500:
		for s in [a, b]:
			if i == 100:
				Weather.force(s, Weather.RAIN, hx, hy, 30 * 10, 3)
			elif i == 520:
				Weather.force(s, Weather.SNOW, hx + 200, hy, 30 * 12, 3)
			elif i == 700:
				s.colony.difficulty = Defs.Difficulty.CHILL
			elif i == 820:
				s.colony.difficulty = Defs.Difficulty.HARD
			elif i == 900:
				Weather.clear_force(s)
		a.colony.wx_ap_gen = -1   # the old way: apply_colony from scratch every tick
		Weather.eager = true
		a.step()
		Weather.eager = false
		b.step()
		var ca = a.colony
		var cb = b.colony
		if ca.wx_cell != cb.wx_cell or ca.move_pct != cb.move_pct or ca.storm_now != cb.storm_now or ca.night_call != cb.night_call \
				or ca.cold_now != cb.cold_now or ca.crop_pct != cb.crop_pct or ca.grace_pct != cb.grace_pct or ca.wx_season != cb.wx_season:
			field_bad += 1
			if field_bad <= 3:
				t.check(false, "tick %d: colony weather fields differ (cell %d/%d move %d/%d call %s/%s cold %s/%s)" % [a.tick,
					ca.wx_cell, cb.wx_cell, ca.move_pct, cb.move_pct, ca.night_call, cb.night_call, ca.cold_now, cb.cold_now])
		if cb.storm_now:
			storms += 1
		if cb.cold_now:
			cold += 1
		if i % 30 == 29 and a.state_hash() != b.state_hash():
			hash_bad += 1
	Weather.eager = false
	t.check(field_bad == 0, "colony weather fields differ at %d ticks" % field_bad)
	t.check(hash_bad == 0, "eager vs lazy state hash differs at %d of 50 checks" % hash_bad)
	t.check(storms > 100 and cold > 0, "the run saw %d storm ticks and %d cold ticks at home (the forced weather missed)" % [storms, cold])
	t.check(Weather.table(a) == Weather.table(b), "tables differ at the end")

## The first tick from `from` on (steps of 30) with a storm due at (hx, hy) in more than STORM_CALL + 60 ticks and at
## most STORM_CALL + 400: the Hard shelter call starts, and the storm arrives, soon after. -1 = none found.
func _storm_due_tick(s, hx: int, hy: int, from: int) -> int:
	for k in 6000:
		_at(s, from + k * 300)
		var e: int = Weather.storm_eta(s, hx, hy)
		if e > Defs.STORM_CALL + 60 and e <= Defs.STORM_CALL + 400:
			return s.tick
	return -1

func test_weather_walking_after_load(t) -> void:
	for live in [false, true]:
		var s = Sim.new()
		if live:
			s = _wx_world(Defs.Difficulty.HARD)
			# The forced snow ends at the next refresh, just as the save is loaded.
			Weather.force(s, Weather.SNOW, s.colony.home.x, s.colony.home.y, WD.REFRESH, 3)
		else:
			s = _off_world()
			s.sun_on = true
			s.day_time = posmod(Defs.NIGHT_START - Sim.Sun.offset(s.colony.home.x), Defs.DAY_TICKS)
			s.debug_storm(300)
		for i in WD.REFRESH - 1:
			s.step()
		var c = s.colony
		var old: Dictionary = s.to_dict()
		old.erase("colony_weather")
		var legacy = Sim.new()
		legacy.from_dict(old)
		t.check(_same_fields(c, legacy.colony), "older saves recover the current storm, live %s" % live)
		s.step()
		t.check(c.move_pct < 100 and c.storm_now and c.night_call and c.cold_now, "storm and cold at home, live %s" % live)
		s.move_dx = 1
		var x: int = s.hero_x
		var copy = Sim.new()
		var err: String = SaveSystem.from_json(SaveSystem.to_json(s, 1), copy)
		t.check(err == "", "walking save loads: %s" % err)
		if err != "":
			return
		t.check(_same_fields(c, copy.colony), "last step's colony fields restored, live %s" % live)
		for i in range(1, 61):
			s.step()
			copy.step()
			if i == 1:
				t.check(s.hero_x != x, "hero walks on the first step")
			if i in [1, 2, 60]:
				t.check(s.state_hash() == copy.state_hash(), "walking after load, live %s, step %d" % [live, i])

func _same_fields(a, b) -> bool:
	return a.night_call == b.night_call and a.cold_now == b.cold_now and a.storm_now == b.storm_now and a.move_pct == b.move_pct \
		and a.wx_cell == b.wx_cell and a.wx_season == b.wx_season and a.crop_pct == b.crop_pct and a.grace_pct == b.grace_pct \
		and a.rain_s == b.rain_s and a.drought_days == b.drought_days

## The fields held between stamps (colony.wx_hold, sim.wx_at / wx_gen) are derived: a world loaded from a save made in the
## middle of a stamp, and a late joiner loading it over a sim that was already playing another live-weather world, hold
## exactly what the host does, every tick, through a natural storm's shelter call, the storm itself and a day's start;
## and all three match the old way (every tick worked out anew).
func test_weather_hold_load_and_join(t) -> void:
	_hold_run(t, Defs.Difficulty.HARD)
	_hold_run(t, Defs.Difficulty.CHILL)

func _hold_run(t, d: int) -> void:
	var host = _wx_world(d, Sim.GEN_GAME)
	var hx: int = host.colony.home.x
	var hy: int = host.colony.home.y
	var tk := _storm_due_tick(host, hx, hy, 3 * WD.EPOCH)
	t.check(tk > 0, "no natural storm comes to the home in 100 days")
	if tk < 0:
		return
	var old = _wx_world(d, Sim.GEN_GAME)   # the old way
	var other = _wx_world(Defs.Difficulty.CHILL, Sim.GEN_GAME)   # the joiner's own world before it joins
	for s in [host, old]:
		s.tick = tk
		s.wxs = null
		s.day_time = Defs.DAY_TICKS / 8
	other.tick = tk - 11
	for i in 40:
		other.step()
	t.check(other.wx_gen >= 0 and other.colony.wx_ap_gen == other.wx_gen, "the joiner's own world holds nothing: the test proves nothing")
	var copies := []
	var held := 0
	var quiet := 0
	var called := -1
	var storm := -1
	var bad := 0
	var hash_bad := 0
	var joins := 0
	for i in 1300:
		if i == 700:   # the day turns 20 ticks later, in the middle of a stamp
			for s in [host, old] + copies:
				s.day_time = Defs.DAY_TICKS - 20
		Weather.eager = true
		old.step()
		Weather.eager = false
		host.step()
		for s in copies:
			s.step()
		if host.wx_gen >= 0 and host.colony.wx_ap_gen == host.wx_gen:
			held += 1
		if host.colony.wx_quiet == host.wx_gen:
			quiet += 1
		if called < 0 and host.colony.night_call:
			called = i
		if storm < 0 and host.colony.storm_now:
			storm = i
		for s in [old] + copies:
			if not _same_fields(host.colony, s.colony):
				bad += 1
				if bad <= 3:
					t.check(false, "difficulty %d tick %d (+%d): fields differ from the host's (call %s/%s storm %s/%s move %d/%d wet %d/%d)" % [d, host.tick, i,
						host.colony.night_call, s.colony.night_call, host.colony.storm_now, s.colony.storm_now, host.colony.move_pct, s.colony.move_pct,
						host.colony.rain_s, s.colony.rain_s])
		if i % 25 == 24:
			for s in [old] + copies:
				if s.state_hash() != host.state_hash():
					hash_bad += 1
		if i in [7, 101, 262, 403, 700, 713, 725]:   # none on a stamp's own tick: the copies start inside a held stretch
			t.check(posmod(host.tick, WD.REFRESH) != 0, "+%d is a stamp's own tick" % i)
			var text: String = SaveSystem.to_json(host, 1)
			copies = [Sim.new(), other if joins == 0 else copies[1]]   # a fresh load; the same joiner again and again
			for s in copies:
				var err: String = SaveSystem.from_json(text, s)
				t.check(err == "", "load at +%d: %s" % [i, err])
				t.check(s.state_hash() == host.state_hash(), "load at +%d: the hash differs" % i)
			joins += 1
	t.check(bad == 0 and hash_bad == 0, "fields differ %d times, hashes %d times" % [bad, hash_bad])
	t.check(joins == 7 and copies.size() == 2, "%d loads" % joins)
	t.check(held > 1200, "the answer was held at only %d of 1300 ticks" % held)
	t.check(quiet > 20, "the sim skipped the question at only %d ticks" % quiet)
	t.check(storm > 0 and (d != Defs.Difficulty.HARD or (called > 0 and storm > called)),
		"difficulty %d: no storm (+%d), or on Hard no shelter call (+%d) before it" % [d, storm, called])
