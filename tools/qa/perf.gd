extends SceneTree
## Q4 performance on the real GPU (windowed): frame times for the cases the bench does not cover, driven by the
## player's own input where it is the player's action (Ctrl+wheel zoom, V command mode + wheel, M map + wheel,
## = speed). Per case: the input that changes the view + a settle (default 2 s; their worst frame = `open_worst`, the
## change's own hitch), then a measured window:
## avg FPS (frames / time), mean / p50 / p99 / worst frame ms, 1%-low (= 1000 / mean of the worst 1% of frames, as
## game/bench.gd), frames >= 33 / 50 / 100 ms, render CPU / GPU ms (viewport measured times), draw calls / frame,
## and whether an autosave ran inside the window (main._autosave_t went back).
##
## Worlds (--world=):
##   s3       a new Chill world "QA perf S3" (seed 1) created through the title, then the tests/test_stage3_pacing.gd
##            S3Player plays it IN-PROCESS on main's own sim (as tools/qa/screens.gd) until a powered machine shop makes
##            parts (cap --s3real seconds; else the screens.gd DEBUG finish: pole + shop placed directly), then
##            DIRECT top-ups, logged: colonists up to --pop (default 16) and roads (Commands.road, the player's command;
##            the roads tech + stone are given by cheat commands only if missing), hero teleported onto the base.
##   sandbox  Create New World > World type Sandbox > Developed town, "QA perf Sandbox" (the largest base).
## Cases per world (both): play at 2x / 1x / 0.5x / 0.25x (Ctrl+wheel from 2x), at 3x game speed (= = twice);
## command mode (V, then wheel out to 0.25x) still and panning (D held); the map (M) at its default zoom, then
## wheeled out to the farthest zoom, still. --cases=play,cmd,map picks a subset.
##
## Run (windowed, the project renderer = gl_compatibility; through C:/Users/owens/testq only on Owen's laptop):
##   <godot> --path . --position 3200,0 -s tools/qa/perf.gd -- --world=s3 --out=<dir> [--secs=12] [--settle=2]
##       [--cap=1080] [--s3real=600] [--pop=16] [--cases=play,cmd,map]
## Output: one `PERF case=...` line per window, `PERF TOTAL ...` at the end, perf_<world>.json and one PNG per case
## (taken AFTER its window, so the screenshot hitch is never measured). Quits on its own (--cap real seconds).

const QaLib = preload("res://tools/qa/qa_lib.gd")
const TitleMore = preload("res://tools/qa/title_more.gd")   # v021-fixup: press "More options" first
const S3P = preload("res://tests/test_stage3_pacing.gd")
const TB = preload("res://tests/test_balance.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")
const SimScript = preload("res://sim/sim.gd")
const ColonyScript = preload("res://sim/colony.gd")

class Meter extends Node:
	var on := false
	var d := PackedFloat32Array()
	var gpu := 0.0
	var cpu := 0.0
	var draws := 0.0
	var vp: RID
	func reset() -> void:
		d = PackedFloat32Array()
		gpu = 0.0
		cpu = 0.0
		draws = 0.0
	func _process(delta: float) -> void:
		if not on:
			return
		d.append(delta * 1000.0)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
		draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)

var qa
var main
var meter: Meter
var out := "qa_out/perf"
var world := "s3"
var cap_s := 1080.0
var secs := 12.0
var settle := 2.0
var s3_real := 600.0
var pop_target := 16
var reopen := 3              # map re-opens after the first (M, settle, 2 s window, Esc): is the open hitch first-use only?
var cases := PackedStringArray(["play", "cmd", "map"])
var rows: Array = []
var info := {}
var _finished := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		if kv.size() < 2:
			continue
		match kv[0]:
			"out": out = kv[1]
			"world": world = kv[1]
			"cap": cap_s = kv[1].to_float()
			"secs": secs = kv[1].to_float()
			"settle": settle = kv[1].to_float()
			"s3real": s3_real = kv[1].to_float()
			"pop": pop_target = kv[1].to_int()
			"reopen": reopen = kv[1].to_int()
			"cases": cases = kv[1].split(",", false)
	if not out.begins_with("user://") and not out.begins_with("res://") and not out.is_absolute_path():
		out = ProjectSettings.globalize_path("res://").path_join(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	meter = Meter.new()
	meter.process_mode = Node.PROCESS_MODE_ALWAYS
	meter.vp = root.get_viewport_rid()
	root.add_child(meter)
	RenderingServer.viewport_set_measure_render_time(meter.vp, true)
	qa = QaLib.new(self, out)
	qa.main = main
	create_timer(cap_s, true, false, true).timeout.connect(func(): _finish("CAP: still running after %d s" % int(cap_s)))
	_run.call_deferred()

func _finish(why: String) -> void:
	if _finished:
		return
	_finished = true
	meter.on = false
	qa.release_all_keys()
	var worst_case := ""
	var worst := 0.0
	for r in rows:
		if float(r.worst_ms) > worst:
			worst = float(r.worst_ms)
			worst_case = "%s@%s" % [r.case, r.zoom]
	qa.say("PERF", "TOTAL world=%s windows=%d worst=%.1f ms (%s) why=%s real=%.0f s" % [world, rows.size(), worst, worst_case, why, qa.real_s()])
	qa.save_json("perf_%s.json" % world, {"world": world, "why": why, "info": info, "rows": rows,
		"renderer": RenderingServer.get_current_rendering_method(), "adapter": RenderingServer.get_video_adapter_name(),
		"window": DisplayServer.window_get_size(), "position": DisplayServer.window_get_position(), "real_s": qa.real_s()})
	quit(0 if why == "done" else 2)

# --- Measuring -----------------------------------------------------------------------------------------

## `action` (the player's input that changes the view: wheel, V, M) runs with the meter on, then the settle; the
## worst frame of action + settle = `open_worst` (the change's own hitch); then measure `secs`. `during` runs at the
## window start (e.g. hold a key) and `after` at its end.
func _measure(case_name: String, zoom_label: String, during := Callable(), after := Callable(), action := Callable()) -> Dictionary:
	meter.reset()
	meter.on = true
	if action.is_valid():
		await action.call()
	await qa.wait(settle)
	var open_worst := 0.0
	for x in meter.d:
		open_worst = maxf(open_worst, x)
	var open_frames := []
	for i in mini(8, meter.d.size()):
		open_frames.append(snappedf(meter.d[i], 0.1))
	meter.reset()
	var as0: float = main._autosave_t
	var autosaved := false
	if during.is_valid():
		await during.call()
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < int(secs * 1e6) and not _finished:
		await process_frame
		if main._autosave_t < as0:
			autosaved = true
		as0 = main._autosave_t
	meter.on = false
	var real_ms := (Time.get_ticks_usec() - t0) / 1000.0
	if after.is_valid():
		await after.call()
	var d := meter.d
	var n := d.size()
	if n == 0:
		return {}
	var s := d.duplicate()
	s.sort()
	var total := 0.0
	for x in s:
		total += x
	var k := maxi(1, n / 100)
	var ws := 0.0
	for i in range(n - k, n):
		ws += s[i]
	var c33 := 0
	var c50 := 0
	var c100 := 0
	for x in s:
		if x >= 33.0: c33 += 1
		if x >= 50.0: c50 += 1
		if x >= 100.0: c100 += 1
	var top := []
	for i in range(n - 1, maxi(-1, n - 6), -1):
		top.append(snappedf(s[i], 0.1))
	var sim = main.sim
	var r := {"case": case_name, "zoom": zoom_label, "frames": n, "real_ms": snappedf(real_ms, 1),
		"avg_fps": snappedf(n * 1000.0 / total, 0.1), "mean_ms": snappedf(total / n, 0.01),
		"p50_ms": snappedf(s[clampi(int(0.5 * n), 0, n - 1)], 0.01), "p99_ms": snappedf(s[clampi(int(0.99 * n), 0, n - 1)], 0.01),
		"worst_ms": snappedf(s[n - 1], 0.01), "low1_fps": snappedf(1000.0 / (ws / k), 0.1), "ge33": c33, "ge50": c50, "ge100": c100,
		"top5": top, "open_worst_ms": snappedf(open_worst, 0.1), "open_frames": open_frames, "cpu_ms": snappedf(meter.cpu / n, 0.01), "gpu_ms": snappedf(meter.gpu / n, 0.01),
		"draws": snappedf(meter.draws / n, 0.1), "autosave": autosaved, "main_zoom": main.zoom, "speed": sim.speed,
		"paused": sim.paused, "night": sim.is_night(), "pop": sim.colony.population(), "buildings": sim.colony.buildings.size(),
		"roads": sim.colony.roads.size(), "fps_engine": Engine.get_frames_per_second()}
	rows.append(r)
	qa.say("PERF", "case=%s zoom=%s avg_fps=%.1f mean_ms=%.2f p50=%.2f p99=%.2f worst=%.2f low1_fps=%.1f ge33=%d ge50=%d ge100=%d top5=%s open_worst=%.1f open_frames=%s cpu=%.2f gpu=%.2f draws=%.0f autosave=%s frames=%d speed=%s night=%s pop=%d bld=%d roads=%d" % [
		case_name, zoom_label, r.avg_fps, r.mean_ms, r.p50_ms, r.p99_ms, r.worst_ms, r.low1_fps, c33, c50, c100, str(top),
		r.open_worst_ms, str(open_frames), r.cpu_ms, r.gpu_ms, r.draws, autosaved, n, str(sim.speed), sim.is_night(), r.pop, r.buildings, r.roads])
	return r

## Screenshot after a window, then a meter-off cool-down so the PNG save's long frame never lands in the next one.
func _shot(name: String) -> void:
	await qa.shot(name)
	await qa.frames(3)
	await qa.wait(0.5)

func _center() -> Vector2:
	return root.get_visible_rect().size * 0.5

# --- Run -----------------------------------------------------------------------------------------------

func _run() -> void:
	await qa.wait(1.0)
	match world:
		"s3":
			await _create("QA perf S3", "1", false)
		"sandbox":
			await _create("QA perf Sandbox", "7", true)
		_:
			_finish("unknown --world=%s" % world)
			return
	if not main.playing:
		_finish("world did not start")
		return
	await qa.wait(2.0)
	if world == "s3":
		await _stage3()
	await _day()
	await qa.esc_clear()
	# 3x game speed, the player's = key (the bench's speed; the heaviest sim load per frame).
	for i in 2:
		await qa.tap(KEY_EQUAL)
	await qa.wait(0.3)
	info["speed"] = main.sim.speed
	info["viewport"] = root.get_visible_rect().size
	info["renderer"] = RenderingServer.get_current_rendering_method()
	info["adapter"] = RenderingServer.get_video_adapter_name()
	info["window_pos"] = DisplayServer.window_get_position()
	qa.say("PERF", "setup: world=%s speed=%s viewport=%s renderer=%s adapter=%s window_pos=%s pop=%d buildings=%d roads=%d" % [
		world, str(main.sim.speed), str(info.viewport), info.renderer, info.adapter, str(info.window_pos),
		main.sim.colony.population(), main.sim.colony.buildings.size(), main.sim.colony.roads.size()])
	if "play" in cases:
		await _play_zooms()
	if "cmd" in cases and not _finished:
		await _command()
	if "map" in cases and not _finished:
		await _map()
	_finish("done")

## Play view at 2x, 1x, 0.5x, 0.25x: Ctrl+wheel steps one preset (the player's zoom), from 2x down.
func _play_zooms() -> void:
	var c := _center()
	var guard := 0
	while main.zoom < 1.99 and guard < 6:
		await qa.wheel(c, true, 1, true)
		guard += 1
	while main.zoom > 2.01 and guard < 12:
		await qa.wheel(c, false, 1, true)
		guard += 1
	await qa.wait(1.0)
	for z in [2.0, 1.0, 0.5, 0.25]:
		if _finished:
			return
		var zoom_out := func() -> void:
			var g := 0
			while main.zoom > z + 0.01 and g < 6:
				await qa.wheel(c, false, 1, true)
				g += 1
		await _measure("play", "%sx" % str(z), Callable(), Callable(), zoom_out)
		await _shot("perf_%s_play_%s" % [world, str(z)])
	# back to the default zoom for the next cases
	guard = 0
	while main.zoom < 1.99 and guard < 6:
		await qa.wheel(c, true, 1, true)
		guard += 1

## Command mode: V (enters at 0.5x), wheel out once to 0.25x; still, then panning east (D held).
func _command() -> void:
	var enter := func() -> void:
		await qa.tap(KEY_V)
		if not await qa.until(func(): return qa.cmd_on(), 3.0):
			return
		await qa.wait(0.6)
		var guard := 0
		while main.zoom > 0.26 and guard < 4:
			await qa.wheel(_center(), false, 1)
			await qa.wait(0.4)
			guard += 1
	await _measure("cmd_still", "0.25x", Callable(), Callable(), enter)
	if not qa.cmd_on():
		qa.say("PERF", "MISSING cmd: V did not enter command mode (the cmd_still row is the play view)")
		return
	rows[-1]["zoom"] = "%sx" % str(snappedf(main.zoom, 0.01))
	await _shot("perf_%s_cmd_still" % world)
	await _measure("cmd_pan", "%sx" % str(snappedf(main.zoom, 0.01)),
		func(): qa.key(KEY_D, true),
		func(): qa.key(KEY_D, false))
	await _shot("perf_%s_cmd_pan" % world)
	await qa.tap(KEY_V)
	await qa.until(func(): return not qa.cmd_on(), 3.0)
	await qa.wait(1.5)

## Map: M opens it at its default zoom (still), then the wheel out to the farthest zoom (still), Esc closes.
func _map() -> void:
	var open_m := func() -> void:
		await qa.tap(KEY_M)
		await qa.until(func(): return main.map_view != null and main.map_view.visible, 3.0)
	await _measure("map", "default", Callable(), Callable(), open_m)
	if not (main.map_view != null and main.map_view.visible):
		qa.say("PERF", "MISSING map: M did not open the map (the map row is the play view)")
		return
	rows[-1]["zoom"] = "ppt%s" % str(main.map_view.ppt)
	await _shot("perf_%s_map_default" % world)
	var out_m := func() -> void:
		var guard := 0
		while main.map_view._zi > 0 and guard < 8:
			await qa.wheel(_center(), false, 1)
			await qa.wait(0.2)
			guard += 1
	await _measure("map_out", "ppt0.5", Callable(), Callable(), out_m)
	rows[-1]["zoom"] = "ppt%s" % str(main.map_view.ppt)
	await _shot("perf_%s_map_out" % world)
	await qa.tap(KEY_ESCAPE)
	await qa.wait(0.5)
	# Re-opens (the map keeps its zoom): is the open hitch first-use only, or every open?
	var keep := secs
	secs = 2.0
	for i in reopen:
		if _finished:
			break
		await qa.wait(3.0)
		await _measure("map_reopen%d" % (i + 1), "kept", Callable(), Callable(), open_m)
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.5)
	secs = keep

# --- World creation (title, real clicks; as tools/qa/screens.gd) ----------------------------------------

func _create(wname: String, seed_text: String, sandbox: bool) -> void:
	await qa.until(func(): return main.title != null and main.title.visible, 15.0)
	var sp: Button = qa.button("Singleplayer")
	if sp != null:
		await qa.click(sp)
		await qa.until(func(): return main.title.current_page() == "worlds", 5.0)
	var cnw := qa.node("CreateNewWorld") as Control
	if cnw != null:
		await qa.click(cnw)
		await qa.until(func(): return main.title.current_page() == "create", 5.0)
	var wn := qa.node("WorldName") as LineEdit
	var sd := (await TitleMore.find(qa, "Seed")) as LineEdit
	var create := qa.node("Create") as Control
	if wn == null or sd == null or create == null:
		qa.say("NOTE", "title by real input failed (page %s): create_from_form (direct)" % main.title.current_page())
		main.title.create_from_form(wname, seed_text, 1, "", "sandbox" if sandbox else "survival", "town", true)
		await qa.until(func(): return bool(main.playing), 60.0)
		return
	await qa.fill(wn, wname)
	await qa.fill(sd, seed_text)
	if sandbox:
		var ty := await TitleMore.find(qa, "Type_Sandbox")
		if ty != null:
			await qa.click(ty)
			await qa.frames(3)
		var st := await TitleMore.find(qa, "Start_Developedtown")
		if st != null:
			await qa.click(st)
			await qa.frames(3)
		qa.say("NOTE", "sandbox rows: type button %s start button %s" % [ty != null, st != null])
	var chill := (await TitleMore.find(qa, "Diff_Chill")) as Button
	if chill != null:
		await qa.click(chill)
	await qa.click(create)
	var ok: bool = await qa.until(func(): return bool(main.playing), 90.0)
	qa.say("WORLD", "%s created by real clicks: playing %s seed %s sandbox %s pop %d buildings %d" % [wname, ok,
		str(main.sim.seed) if ok else "-", str(main.sim.colony.sandbox) if ok else "-",
		main.sim.colony.population() if ok else 0, main.sim.colony.buildings.size() if ok else 0])

## Daylight: `/time set day` typed into the console (real keys) when it is night.
func _day() -> void:
	if not main.sim.is_night():
		return
	await qa.esc_clear()
	await qa.tap(KEY_T)
	if await qa.until(func(): return main.console.is_open(), 2.0):
		await qa.type_text("/time set day")
		await qa.tap(KEY_ENTER)
		await qa.wait(1.0)
	qa.say("NOTE", "night -> /time set day: night now %s" % main.sim.is_night())
	await qa.esc_clear()

# --- Stage 3 base (S3Player on main's sim, as tools/qa/screens.gd) ---------------------------------------

func _stage3() -> void:
	var t0 := Time.get_ticks_msec()
	var p = S3P.S3Player.new(1, Defs.Difficulty.CHILL)
	ColonyScript.prof_on = false
	SimScript.prof_on = false
	p.s = main.sim
	p._pop = main.sim.colony.population()
	p.path = null
	p.dir = Vector2i.ZERO
	p.gathering = false
	p.target = Vector2i(-1, -1)
	p.reach_tick = -(1 << 40)
	var s = main.sim
	var chunk: int = TB.THINK_TICKS * 3
	var cap_tick: int = s.tick + 150 * 1800
	var next_log := 0
	qa.say("S3", "fast-forward start: tick %d, chunk %d ticks a frame, cap %.0f real s" % [s.tick, chunk, s3_real])
	while not p.first.has("parts") and s.tick < cap_tick and (Time.get_ticks_msec() - t0) < s3_real * 1000.0 and not s.game_over and not _finished:
		p.run(chunk, "parts")
		await process_frame
		if s.tick >= next_log:
			next_log = s.tick + 1800 * 10
			qa.say("S3", "tick %d (%.1f game min) real %.0f s, pop %d, milestones %s" % [s.tick, s.tick / 1800.0,
				(Time.get_ticks_msec() - t0) / 1000.0, s.colony.population(), p.first.keys()])
	var got_parts: bool = p.first.has("parts")
	if got_parts:
		p.hands_off = true
		if s.colony.tech.rule_unlocked("logistics"):
			s.enqueue(Commands.auto_assign(s.tick, true))
		var end_tick: int = s.tick + 1800 * 2
		while s.tick < end_tick and not _finished:
			p.run(chunk, "")
			await process_frame
	else:
		await _s3_finish(p)
	s.enqueue(Commands.move(s.tick, 0, 0))
	s.enqueue(Commands.attack(s.tick, false))
	await qa.wait(1.0)
	var c = s.colony
	# DIRECT top-ups (logged): colonists, roads, hero onto the base.
	var added := 0
	if c.population() < pop_target:
		added = pop_target - c.population()
		c.add_colonists(added)
	var shop := _find_done(["machine_shop"])
	var hub := _find_done(["storage", "warehouse", "house", "shelter"])
	var smelter := _find_done(["smelter"])
	var road_direct: Array = []
	if not c.tech.rule_unlocked("roads"):
		s.enqueue(Commands.cheat(s.tick, "unlock_tech", ["roads"]))
		road_direct.append("unlock_tech roads")
	s.enqueue(Commands.cheat(s.tick, "give", ["stone", 400]))
	road_direct.append("give stone 400")
	await qa.frames(3)
	var r0: int = c.roads.size()
	var links := []
	if not shop.is_empty() and not hub.is_empty():
		links.append([hub, shop])
	if not shop.is_empty() and not smelter.is_empty():
		links.append([smelter, shop])
	for l in links:
		var a: Dictionary = l[0]
		var b: Dictionary = l[1]
		var ax := int(a.x) + int(a.w) / 2
		var ay := int(a.y) + int(a.h)
		var bx := int(b.x) + int(b.w) / 2
		var by := int(b.y) + int(b.h)
		s.enqueue(Commands.road(s.tick, ax, ay, bx, ay))
		s.enqueue(Commands.road(s.tick, bx, ay, bx, by))
	await qa.frames(3)
	var focus: Dictionary = shop if not shop.is_empty() else hub
	if not focus.is_empty():
		s.enqueue(Commands.cheat(s.tick, "tp", [int(focus.x) + int(focus.w) / 2, int(focus.y) + int(focus.h) + 1]))
	await qa.wait(4.0)
	var kinds := {}
	for b in c.buildings:
		if b.done:
			kinds[b.kind] = int(kinds.get(b.kind, 0)) + 1
	var powered := 0
	for b in c.buildings:
		if b.kind == "machine_shop" and int(b.get("pw", 0)) > 0:
			powered += 1
	info["s3"] = {"real_s": (Time.get_ticks_msec() - t0) / 1000.0, "game_min": s.tick / 1800.0, "parts": got_parts,
		"milestones": p.first.keys(), "produced_parts": int(c.produced[Defs.Res.PARTS]), "powered_shops": powered,
		"buildings": kinds, "pop": c.population(), "colonists_added_direct": added, "roads_before": r0,
		"roads": c.roads.size(), "road_direct": road_direct, "hero_tile": str(s.hero_tile())}
	qa.say("S3", "fast-forward end: %s" % JSON.stringify(info.s3))

## No powered machine shop within the cap: the screens.gd DEBUG finish (pole + shop placed directly, staffed).
func _s3_finish(p) -> void:
	var s = main.sim
	var c = s.colony
	var debug: Array = []
	var gen := _find_done(["coal_generator", "wind_turbine"])
	if gen.is_empty():
		qa.say("S3", "DEBUG finish impossible: no generator built")
		info["s3_debug"] = "none: no generator"
		return
	var gc := Vector2i(int(gen.x) + int(gen.w) / 2, int(gen.y) + int(gen.h) / 2)
	var pole := _find_done(["power_pole"])
	if pole.is_empty():
		pole = _place_near(c, "power_pole", gc, 2, 6)
		if not pole.is_empty():
			debug.append("power_pole #%d" % pole.id)
	var shop := _find_done(["machine_shop"])
	if shop.is_empty() and not pole.is_empty():
		shop = _place_near(c, "machine_shop", Vector2i(int(pole.x), int(pole.y)), 2, 6)
		if not shop.is_empty():
			debug.append("machine_shop #%d" % shop.id)
	if not shop.is_empty():
		s.enqueue(Commands.set_workers(s.tick, int(shop.id), int(Defs.bdef("machine_shop").get("workers", 2))))
	if c.get("power") != null and c.power.has_method("refresh"):
		c.power.refresh(c)
	var end_tick: int = s.tick + 1800 * 3
	while s.tick < end_tick and not _finished:
		p.run(TB.THINK_TICKS * 3, "")
		await process_frame
	info["s3_debug"] = debug
	qa.say("S3", "DEBUG finish: %s; parts produced %d" % [debug, int(c.produced[Defs.Res.PARTS])])

func _place_near(c, kind: String, at: Vector2i, r0: int, r1: int) -> Dictionary:
	for r in range(r0, r1 + 1):
		for dy in range(-r, r + 1):
			for dx in [-r, r]:
				for t in [Vector2i(at.x + dx, at.y + dy), Vector2i(at.x + dy, at.y + dx)]:
					if main.sim.placement_error(kind, t.x, t.y) == "":
						var id: int = c.place(kind, t.x, t.y)
						if id != 0:
							c.debug_complete(id)
							var nb = c.building(id)
							return nb if nb != null else {}
	return {}

func _find_done(kinds: Array) -> Dictionary:
	for k in kinds:
		for b in main.sim.colony.buildings:
			if b.kind == k and b.done:
				return b
	return {}
