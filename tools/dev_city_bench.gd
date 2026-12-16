extends SceneTree
## Lane exchange-start: feasibility + frame bench for the Developed city start (sim/dev_city.gd) against the sandbox
## Developed town (sim/sandbox.gd, 36 colonists). Cloud: tools/cloud_dev_city_bench.sh.
##   headless:  godot --headless --path . -s tools/dev_city_bench.gd -- --case=town|city|big [--families=N] [--seed=7]
##   windowed:  godot --path . --resolution 1280x720 -s tools/dev_city_bench.gd -- --case=.. --fps [--secs=20]
##              [--night] [--modern]   (v023-art-civ: hold the hour at night instead of mid-morning; unlock the modern
##              tree after the build so the town draws its modern looks and the modern industry lights)
## Headless prints the build times ("DCB BUILD"), the exchange's open progress every econ quarter ("DCB Q"), then the
## cost of Sim.step over TICK_N ticks after TICK_WARM ("DCB TICK ... avg_us p99_us max_us"). Windowed: the world on
## main (the real game loop steps it), camera on the city at 2x, a slow pan for secs/2, command mode for secs/2;
## "DCB FPS ... avg_ms p99_ms" (vsync off, max_fps 0). Cases: town = sandbox Developed town (not chartered),
## city = DevCity.FAMILIES families, big = BIG_FAMILIES (~1,500 colonists; its econ is run too).
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevCity = preload("res://sim/dev_city.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const BIG_FAMILIES := 430
const TICK_WARM := 300
const TICK_N := 1800
const PAN_TPS := 1.5

var main
var s
var kase := "city"
var families := -1
var wseed := 7
var fps := false
var secs := 20.0
var days := DevCity.OPEN_MAX_DAYS
var build_only := false
var _elig_max := 0
var _pop_min := 1 << 40
var _t := 0.0
var _boot := true
var _phase := 0
var _last := 0
var _frames: PackedFloat64Array = []
var _x0 := 0.0
var night := false
var modern := false
var hide: PackedStringArray = []   # fs-perf-3 (measuring only): --hide=a,b main members to hide + stop (or "sim": paused)
var _proc: PackedFloat64Array = []   # ... per frame: Performance TIME_PROCESS (ms), viewport render CPU / GPU (ms), ticks
var _rcpu: PackedFloat64Array = []
var _rgpu: PackedFloat64Array = []
var _tk: PackedInt64Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--case="):
			kase = a.substr(7)
		elif a.begins_with("--families="):
			families = a.substr(11).to_int()
		elif a.begins_with("--seed="):
			wseed = a.substr(7).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
		elif a.begins_with("--days="):
			days = a.substr(7).to_int()
		elif a == "--build-only":
			build_only = true
		elif a == "--fps":
			fps = true
		elif a == "--night":
			night = true
		elif a == "--modern":
			modern = true
		elif a.begins_with("--hide="):
			hide = a.substr(7).split(",", false)
	if families < 0:
		families = BIG_FAMILIES if kase == "big" else DevCity.FAMILIES
	if not fps:
		_build()
		if not build_only:
			_ticks()
		quit(0)
		return
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _q(e, day: int) -> void:
	_pop_min = mini(_pop_min, e.households.pop_total())
	_elig_max = maxi(_elig_max, int(e.exchange.n_elig))
	if day % DE.QUARTER_DAYS != 0 and not e.exchange.is_open:
		return
	var sp: Dictionary = e.exchange.snapshot_part()
	var pr: Dictionary = sp.get("progress", {})
	print("DCB Q case=%s day=%d open=%s listed=%d pop=%d firms=%d elig=%d loans=%d gdp=%d gdp_need=%d" % [kase, day,
		e.exchange.is_open, int(sp.get("listed", 0)), int(pr.get("pop", e.households.pop_total())),
		int(pr.get("firms", -1)), int(pr.get("eligible", -1)), int(pr.get("loans", e.bank.loans_firm())),
		int(pr.get("gdp", 0)), int(pr.get("gdp_need", 0))])

func _build() -> void:
	var t0 := Time.get_ticks_msec()
	Sim.citizens_new_worlds = true
	s = Sim.new()
	s.new_game(wseed)
	Sim.citizens_new_worlds = false
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	var t_new := Time.get_ticks_msec() - t0
	if kase == "town":
		var t1 := Time.get_ticks_msec()
		Sandbox.setup_new(s, Sandbox.START_TOWN)
		print("DCB BUILD case=town new_game_ms=%d build_ms=%d agents=%d buildings=%d" % [t_new,
			Time.get_ticks_msec() - t1, s.colony.agents.size(), s.colony.buildings.size()])
		return
	var r: Dictionary = DevCity.setup_new(s, families, false)
	var t2 := Time.get_ticks_msec()
	var o: Dictionary = DevCity.run_to_open(s, _q, days) if String(r.get("charter", "x")) == "" else {"open_day": -1, "days": 0}
	if r.has("want"):
		DevCity._restock(s, r.want)      # as setup_new does after its own econ run
	var econ_ms := Time.get_ticks_msec() - t2
	var c = s.colony
	print("DCB BUILD case=%s families=%d new_game_ms=%d place_ms=%d people_ms=%d charter_ms=%d econ_ms=%d total_ms=%d"
		% [kase, families, t_new, int(r.ms.get("place", -1)), int(r.ms.get("people", -1)), int(r.ms.get("charter", -1)),
		econ_ms, Time.get_ticks_msec() - t0])
	print("DCB CITY case=%s agents=%d buildings=%d placed=%d missed=%s beds=%d crew=%d charter='%s' open_day=%d econ_days=%d pop=%d"
		% [kase, c.agents.size(), c.buildings.size(), int(r.get("placed", 0)), str(r.get("missed", [])),
		c.housing_capacity(), int(r.get("crew", 0)), String(r.get("charter", "")), int(o.open_day), int(o.days),
		c.econ.households.pop_total() if c.econ != null else -1])
	print("DCB SWEEP seed=%d families=%d agents=%d open_day=%d econ_days=%d pop_end=%d pop_min=%d elig_max=%d total_ms=%d"
		% [wseed, families, c.agents.size(), int(o.open_day), int(o.days),
		c.econ.households.pop_total() if c.econ != null else -1, _pop_min, _elig_max, Time.get_ticks_msec() - t0])
	var kinds := {}
	for b in c.buildings:
		kinds[String(b.kind)] = int(kinds.get(String(b.kind), 0)) + 1
	var all: Array = Defs.BUILD_ORDER + Defs.BUILD_ORDER_S3 + ["barracks"]
	var none: Array = []
	for k in all:
		if not kinds.has(k):
			none.append(k)
	print("DCB KINDS case=%s distinct=%d absent=%s walls=%d stock_food=%d logs=%d stone=%d planks=%d total=%d cap=%d" % [kase,
		kinds.size(), str(none), c.walls.size(), int(c.stock[Defs.Res.FOOD]), int(c.stock[Defs.Res.LOGS]),
		int(c.stock[Defs.Res.STONE]), int(c.stock[Defs.Res.PLANKS]), c.stock_total(), c.capacity()])

func _ticks() -> void:
	for i in TICK_WARM:
		s.step()
	var us: PackedInt64Array = []
	us.resize(TICK_N)
	for i in TICK_N:
		var u0 := Time.get_ticks_usec()
		s.step()
		us[i] = Time.get_ticks_usec() - u0
	var sum := 0
	for v in us:
		sum += v
	var sorted := us.duplicate()
	sorted.sort()
	print("DCB TICK case=%s agents=%d ticks=%d avg_us=%d p99_us=%d max_us=%d hash=%d food_after=%d logs_after=%d" % [kase,
		s.colony.agents.size(), TICK_N, sum / TICK_N, sorted[int(TICK_N * 0.99)], sorted[TICK_N - 1], s.state_hash(),
		int(s.colony.stock[Defs.Res.FOOD]), int(s.colony.stock[Defs.Res.LOGS])])

func _goto_home() -> void:
	var h: Vector2i = s.colony.home
	s.hero_x = posmod(h.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (h.y + 2) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main._reset_view()
	_x0 = s.hero_x

func _process(d: float) -> bool:
	if not fps:
		return true
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		if modern:
			s.colony.tech.unlock_all(true)
		main._attach(s)
		main.set_hand("")
		main.mouse_override = Vector2(-4000, -4000)
		_goto_home()
		RenderingServer.viewport_set_measure_render_time(get_root().get_viewport_rid(), true)
		for h in hide:
			if h == "sim":
				s.paused = true
				continue
			var n = main.get(h)
			if n is CanvasItem or n is CanvasLayer:
				n.visible = false
			if n is Node:
				n.process_mode = Node.PROCESS_MODE_DISABLED
			else:
				print("DCB HIDE missing=%s" % h)
		_t = 0.0
		return false
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.NIGHT_START + 30 * 45 if night else Defs.DAY_TICKS * 3 / 10
	var now := Time.get_ticks_usec()
	if _phase > 0 and _last > 0:
		_frames.append((now - _last) / 1000.0)
		_proc.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		var vr := get_root().get_viewport_rid()
		_rcpu.append(RenderingServer.viewport_get_measured_render_time_cpu(vr))
		_rgpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vr))
		_tk.append(s.tick)
	_last = now
	if _phase == 0:
		if _t > 2.0:
			_phase = 1
			_t = 0.0
		return false
	if _phase == 1:
		s.hero_x = int(_x0 + _t * PAN_TPS * Defs.SUB)
		s.prev_x = s.hero_x
		if _t >= secs * 0.5:
			_phase = 2
			_t = 0.0
			main.command.enter()
		return false
	main.command._cx -= PAN_TPS * 4.0 * Defs.TILE_PX * d
	if _t >= secs * 0.5:
		var f := _frames.duplicate()
		f.sort()
		var sum := 0.0
		for v in f:
			sum += v
		var n := f.size()
		print("DCB FPS case=%s agents=%d frames=%d avg_ms=%.2f p99_ms=%.2f tick=%d night=%d modern=%d" % [kase,
			s.colony.agents.size(), n, sum / maxf(1.0, n), f[mini(n - 1, int(n * 0.99))] if n > 0 else 0.0, s.tick,
			int(night), int(modern)])
		var ticks := float(_tk[_tk.size() - 1] - _tk[0]) / maxf(1.0, _tk.size() - 1) if _tk.size() > 1 else 0.0
		print("DCB FRAME case=%s hide=%s frames=%d frame_ms=%.2f proc_ms=%.2f proc_p99_ms=%.2f rcpu_ms=%.2f rgpu_ms=%.2f ticks_per_frame=%.2f frame_med_ms=%.2f proc_med_ms=%.2f rcpu_med_ms=%.2f" % [
			kase, ",".join(hide) if not hide.is_empty() else "none", n, sum / maxf(1.0, n), _avg(_proc),
			_p99(_proc), _avg(_rcpu), _avg(_rgpu), ticks, _pct(_frames, 0.5), _pct(_proc, 0.5), _pct(_rcpu, 0.5)])
		return true
	return false

func _avg(a: PackedFloat64Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t / maxf(1.0, a.size())

func _p99(a: PackedFloat64Array) -> float:
	return _pct(a, 0.99)

func _pct(a: PackedFloat64Array, q: float) -> float:
	if a.is_empty():
		return 0.0
	var f := a.duplicate()
	f.sort()
	return f[mini(f.size() - 1, int(f.size() * q))]
