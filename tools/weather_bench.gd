extends SceneTree
## Lane sun-l3: headless per-tick sim cost with live weather, for relative numbers on ONE runner (no pass/fail; the
## lead compares on vs off). families_simbench's colony (seed 77: a storage pair, 4 farms, a forager, 10 houses, 55
## extra colonists, workers on), difficulty WXB_DIFF (default 2 = Hard, every weather row on). Scenarios (WXB_ONLY =
## a comma list, default all):
##   off      weather off (today's game)
##   on       live weather from tick 0 (Sim._wx_start), natural systems only
##   rain     on + a forced heavy rain (level 3) over home for the whole run
##   fogsnow  on + a forced snow (level 3) over home and a fog a forced radius east
##   mp8off   off, 8 players (7 more colonies via Sim.add_player, 20 extra colonists each)
##   mp8on    the same with live weather
## Lane sun-l7, only when named in WXB_ONLY: sun / mp8sun = the real sun on, weather off; both / mp8both = sun + weather on.
## Warm-up WXB_WARM ticks (default 3000), then COLONY_BENCH_TICKS (default 18000 = one game day, 2.5 epochs) measured.
## Weather.us_clock is set here (weather.gd itself reads no clock), so each refresh records its build / stamp cost.
## One line per scenario: "WXBENCH sc= avg_ms= worst_ms= systems= sys_max= refreshes= stamp_avg_us= stamp_max_us=
## builds= build_max_us= players= pop= weather=".
## WXB_EAGER=1: fill the whole table at every stamp (Weather.eager; same answers). The WXHOOK line adds cell_us (one
## home cell worked out) and fill_us (the whole table, what an army tick pays once per stamp).
## Cloud: tools/cloud_weather_bench.sh (runs it twice, then the army ladder with weather off / on).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Weather = preload("res://sim/weather.gd")
const WD = preload("res://sim/weather_defs.gd")

const BIG := 100000000   # a forced system's life in ticks: the whole run
const HOOK_TICKS := 600     # _hooks: extra ticks after the measured run (weather on only)
const HOOK_REPS := 10      # ... timed repeats of the per-tick weather calls after each

func _init() -> void:
	var n := _env_int("COLONY_BENCH_TICKS", 18000)
	var warm := _env_int("WXB_WARM", 3000)
	var diff := _env_int("WXB_DIFF", Defs.Difficulty.HARD)
	var only := OS.get_environment("WXB_ONLY")
	Weather.us_clock = func() -> int: return Time.get_ticks_usec()
	Weather.eager = _env_int("WXB_EAGER", 0) != 0   # 1: the whole table at every stamp (the pre-lazy cost)
	for sc in ["off", "sun", "on", "both", "rain", "fogsnow", "mp8off", "mp8sun", "mp8on", "mp8both"]:
		if (only != "" and not (sc in only.split(","))) or (only == "" and (sc.ends_with("sun") or sc.ends_with("both"))):
			continue
		_run(sc, n, warm, diff)
	quit(0)

func _env_int(k: String, d: int) -> int:
	var v := OS.get_environment(k)
	return int(v) if v != "" else d

func _run(sc: String, n: int, warm: int, diff: int) -> void:
	var sun: bool = sc.ends_with("sun") or sc.ends_with("both")
	Sim.sun_new_worlds = sun
	Sim.weather_new_worlds = false   # (wx below starts it; new worlds have it on since v0.3.3)
	var s = Sim.new()
	s.new_game(77, -1, -1, _env_int("WXB_GEN", 0))   # 0 = the frozen gen 1; 2 = the biome worlds players get
	if s.sun_on != sun:
		print("SCRIPT ERROR weather_bench: sun_on is %s in %s" % [s.sun_on, sc])
	s.difficulty = diff
	s.colony.difficulty = diff
	_town(s.colony, 55)
	if sc.begins_with("mp8"):
		for i in 7:
			var p = s.add_player("Bench%d" % i, "Free Folk", i + 1)
			if p != null and p.colony != null:
				p.colony.difficulty = diff
				_town(p.colony, 20)
	var wx: bool = not sc.ends_with("off") and not sc.ends_with("sun")
	if wx:
		s._wx_start(false)
	if s.weather_on != wx:
		print("SCRIPT ERROR weather_bench: weather_on is %s in %s" % [s.weather_on, sc])
	var h: Vector2i = s.colony.home
	if sc == "rain":
		Weather.force(s, Weather.RAIN, h.x, h.y, BIG, WD.STORM_LEVEL)
	elif sc == "fogsnow":
		Weather.force(s, Weather.FOG, h.x + WD.FORCE_RADIUS, h.y, BIG, WD.FORCE_LEVEL)
		Weather.force(s, Weather.SNOW, h.x, h.y, BIG, WD.STORM_LEVEL)
	for i in warm:
		s.step()
	var worst := 0
	var last_at := -2
	var last_ep := -2
	var refs := 0
	var stamp_sum := 0
	var stamp_max := 0
	var builds := 0
	var build_max := 0
	var sys_max := 0
	var step_us := 0   # step() alone: the view below (a render read) is not sim time
	for i in n:
		var u := Time.get_ticks_usec()
		s.step()
		var du := Time.get_ticks_usec() - u
		step_us += du
		worst = maxi(worst, du)
		var st = s.wxs
		if st != null and st.at != last_at:
			last_at = st.at
			var c: Vector2i = Weather.cost_us(s)
			refs += 1
			stamp_sum += c.y
			stamp_max = maxi(stamp_max, c.y)
			if st.epoch != last_ep:
				if last_ep != -2:          # the first one seen may be the warm-up's build
					builds += 1
					build_max = maxi(build_max, c.x)
				last_ep = st.epoch
			sys_max = maxi(sys_max, Weather.live(s).size() / Weather.V_N)
	var avg := step_us / 1000.0 / n
	var pop := 0
	for p in s.players:
		if p.colony != null:
			pop += p.colony.population()
	print("WXBENCH sc=%s avg_ms=%.4f worst_ms=%.2f systems=%d sys_max=%d refreshes=%d stamp_avg_us=%d stamp_max_us=%d builds=%d build_max_us=%d players=%d pop=%d weather=%s" % [
		sc, avg, worst / 1000.0, Weather.live(s).size() / Weather.V_N, sys_max, refs, stamp_sum / maxi(refs, 1),
		stamp_max, builds, build_max, s.players.size(), pop, s.weather_on])
	if s.weather_on:
		_hooks(s, sc, stamp_sum / maxi(refs, 1), build_max)

## The weather's own per-tick cost, apart from what the weather makes the colonies do (shelter, slow, crops):
## HOOK_TICKS more ticks; after each (but the once-a-second ones), HOOK_REPS timed repeats of the sim's own per-tick
## weather code (the lines in step / _step_multi, copied), then per colony one apply_colony worked out anew (full_us) and one
## uncached eta scan. Overhead per tick = apply + colonies x (full + scan + home cell) / REFRESH + stamp / REFRESH + build / EPOCH. fill_us: the whole
## table (what a tick with an army pays once per stamp), not in the overhead.
func _hooks(s, sc: String, stamp_avg: int, build_max: int) -> void:
	var cols: Array = s._wx_cols()
	var many: bool = s.players.size() > 1
	var apply_us := 0
	var full_us := 0
	var timed := 0
	var scan_us := 0
	var miss_us := 0
	var fill_us := 0
	for i in HOOK_TICKS:
		s.step()
		if posmod(s.tick, WD.REFRESH) == 0 or s.day_time == 0:   # the counters' own ticks: a repeat would count twice
			continue
		timed += 1
		var t0 := Time.get_ticks_usec()
		for r in HOOK_REPS:
			if many:               # _step_multi
				s._tick_weather()
				for c in cols:
					s._wx_colony(c)
			else:                  # step
				if not s.weather_on or s.tick <= s.wx_at or s.tick >= s.wx_at + WD.REFRESH:
					s._tick_weather()
				if s.colony.wx_quiet != s.wx_gen or s.tick == s.wx_at or s.day_time == 0 or s.day != s.wx_day:
					s._wx_colony(s.colony)
		var ta := Time.get_ticks_usec()
		for c in cols:
			c.wx_ap_gen = -1
			Weather.apply_colony(s, c, c.night_call, c.cold_now)
		full_us += Time.get_ticks_usec() - ta
		var t1 := Time.get_ticks_usec()
		for c in cols:
			Weather._scan(s, s.wxs, posmod(int(c.home.x), Defs.WORLD_W), int(c.home.y), true)
		var t2 := Time.get_ticks_usec()
		for c in cols:
			Weather._cell(s, s.wxs, posmod(int(c.home.x), Defs.WORLD_W) >> WD.TAB_CELL_SHIFT,
				clampi(int(c.home.y) >> WD.TAB_CELL_SHIFT, 0, WD.TAB_H - 1))
		var t3 := Time.get_ticks_usec()
		var keep: int = s.wxs.tab_at
		Weather._fill(s, s.wxs)
		s.wxs.tab_at = keep           # back to the lazy cells (same answers either way)
		apply_us += ta - t0
		scan_us += t2 - t1
		miss_us += t3 - t2
		fill_us += Time.get_ticks_usec() - t3
	timed = maxi(timed, 1)
	var ap := float(apply_us) / timed / HOOK_REPS
	var nc := maxi(cols.size(), 1)
	var sc1 := float(scan_us) / timed / nc
	var ms1 := float(miss_us) / timed / nc
	var fl1 := float(full_us) / timed / nc
	var ov := ap + cols.size() * (sc1 + ms1 + fl1) / WD.REFRESH + float(stamp_avg) / WD.REFRESH + float(build_max) / WD.EPOCH
	print("WXHOOK sc=%s colonies=%d apply_us=%.2f full_us=%.1f scan_us=%.1f cell_us=%.1f fill_us=%d stamp_avg_us=%d build_us=%d overhead_us=%.2f eager=%s" % [
		sc, cols.size(), ap, fl1, sc1, ms1, fill_us / timed, stamp_avg, build_max, ov, Weather.eager])

func _town(c, extra: int) -> void:
	for k in ["storage", "storage", "farm", "farm", "farm", "farm", "forager"]:
		_place(c, k)
	for i in 10:
		_place(c, "house")
	c.add_colonists(extra)
	for b in c.buildings:
		if b.done and int(Defs.bdef(b.kind).get("cap", 0)) > 0:
			c.set_workers(b.id, int(Defs.bdef(b.kind).cap))

func _place(c, kind: String) -> int:
	for off: Vector2i in c._rings(20):
		if maxi(absi(off.x), absi(off.y)) < 3 or posmod(off.x, 3) != 0 or posmod(off.y, 3) != 0:
			continue
		var x: int = c.home.x + off.x
		var y: int = c.home.y + off.y
		if c.placement_error(kind, x, y) == "":
			var id: int = c.place(kind, x, y)
			if id > 0:
				c.debug_complete(id)
				return id
	return 0
