extends SceneTree
## Lane build-smooth: every frame of the 1.5 s after Build is opened (key 1) and after it is closed, and of the wheel
## zoom inside Build. Runs on any version (it only uses what both trees have). Needs a real renderer:
##   <godot> --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/glide_probe.gd -- --no-title --seed=77 --out=DIR
## Views: small (a few houses), map (the world map is open when Build is pressed), town (60 houses). Every view is opened
## and closed CYCLES times with the sim paused (only the view costs time), then once more with it running.
##   GLIDE F <view> <cycle> <phase> t=<ms since the press> <total>(<process>|<draw>|<rest>) z=<zoom> ren=<far tiles drawn in it> ...
##   GLIDE R <view> <cycle> <phase> worst=<ms> over33=<n> frames=<n> before=<median> after=<median> ratio=<worst / after> ...
##   GLIDE PIX <view> <what> differ=<pixels> most=<channel difference>: the picture when the glide has ended against the
##           same moment with every far tile drawn afresh (time stands still for both)
##   GLIDE END errors=<n>
## The game's own warm-up runs first, as behind every loading picture; COLONY_PREWARM=0 leaves it out.

const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const CYCLES := 3
var span_ms := 1500.0            # env SPAN

class Cap extends Logger:
	var n := 0
	var first := ""
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			n += 1
			if first == "":
				first = "%s:%d: %s" % [file, line, why if why != "" else code]

var cap := Cap.new()
var main
var out := ""
var views := ["small", "map", "town"]
var rec: Array = []              # rows of the running phase
var on := false
var t_from := 0
var t_pre := 0
var t_post := 0
var t_press := 0
var ren0 := 0
var prof0 := {}

func _initialize() -> void:
	OS.add_logger(cap)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
	if OS.get_environment("VIEWS") != "":
		views = Array(OS.get_environment("VIEWS").split(" ", false))
	if OS.get_environment("SPAN") != "":
		span_ms = float(OS.get_environment("SPAN"))
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.frame_pre_draw.connect(func(): t_pre = Time.get_ticks_usec())
	RenderingServer.frame_post_draw.connect(func(): t_post = Time.get_ticks_usec())
	process_frame.connect(_frame)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _frame() -> void:
	var now := Time.get_ticks_usec()
	var from := t_from
	t_from = now
	if main == null or main.chunks == null:
		return
	var ren: int = main.chunks.far_renders
	var p: Dictionary = main.prof.duplicate()
	if on and from > 0:
		var r := {"t": (now - t_press) / 1000.0, "ms": (now - from) / 1000.0, "p": 0.0, "d": 0.0, "r": 0.0, "z": main.zoom, "ren": ren - ren0,
			"chunks": (p.get("chunks", 0) - prof0.get("chunks", 0)) / 1000.0, "sprites": (p.get("sprites", 0) - prof0.get("sprites", 0)) / 1000.0,
			"tiles": main.chunks._ftiles.size(), "pool": main.chunks._fpool.size(), "off": main.chunks.offscreen}
		if t_pre >= from and t_post >= t_pre:
			r.p = (t_pre - from) / 1000.0
			r.d = (t_post - t_pre) / 1000.0
			r.r = (now - t_post) / 1000.0
		rec.append(r)
	ren0 = ren
	prof0 = p

func _wait(s: float) -> void:
	await create_timer(s, true, false, true).timeout

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		Input.parse_input_event(e)
	Input.flush_buffered_events()

func _median(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	return b[b.size() / 2]

## Records `ms` milliseconds of frames.
func _record(ms: float) -> Array:
	rec = []
	t_press = Time.get_ticks_usec()
	on = true
	while Time.get_ticks_usec() - t_press < ms * 1000.0:
		await process_frame
	on = false
	return rec

func _phase(view: String, cyc: String, ph: String, act: Callable) -> void:
	var before := _median((await _record(500.0)).map(func(r): return r.ms))
	act.call()
	var rows: Array = await _record(span_ms)
	var after := _median((await _record(500.0)).map(func(r): return r.ms))
	var worst := {}
	var over := 0
	var ren := 0
	var tiles := 0
	for r in rows:
		over += int(r.ms > 33.0)
		ren += r.ren
		tiles = maxi(tiles, r.tiles + r.pool)
		if worst.is_empty() or r.ms > worst.ms:
			worst = r
	for i in mini(rows.size(), 24):
		var r: Dictionary = rows[i]
		if i < 14 or r.ms > 1.6 * after:
			print("GLIDE F %s %s %s t=%d %.1f(%.1f|%.1f|%.1f) z=%.3f ren=%d chunks=%.1f sprites=%.1f tiles=%d+%d off=%s" % [view, cyc, ph, r.t, r.ms, r.p, r.d, r.r,
				r.z, r.ren, r.chunks, r.sprites, r.tiles, r.pool, r.off])
	print("GLIDE R %s %s %s worst=%.1f over33=%d frames=%d before=%.1f after=%.1f ratio=%.2f renders=%d tilesmax=%d z=%.3f build=%s vram=%.1f" % [view, cyc, ph,
		worst.ms, over, rows.size(), before, after, worst.ms / maxf(0.1, maxf(before, after)), ren, tiles, main.zoom, main.menus.is_open(main.menus.slot_of("build")),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0])

func _wheel(zoom_in: bool) -> void:
	var fc = main._free_cam()
	if fc != null:
		fc._wheel(zoom_in, main.screen_center())

func _view(view: String) -> void:
	var s = main.sim
	s.day_time = Defs.NIGHT_START / 2
	for c in CYCLES + 1:
		var cyc := str(c + 1) if c < CYCLES else "run"
		s.paused = c < CYCLES
		if view == "map" and not main.map_view.visible:
			main.open_map()
			await _wait(0.8)
		await _phase(view, cyc, "open", _key.bind(KEY_1))
		if c == 0:
			await _pix(view, "open")
		if c == 1 and view != "map":
			await _phase(view, cyc, "wheelout", _wheel.bind(false))
			await _pix(view, "wheelout")
			await _phase(view, cyc, "wheelin", _wheel.bind(true))
			await _pix(view, "wheelin")
		await _phase(view, cyc, "close", _key.bind(KEY_1))
		if c == 0:
			await _pix(view, "close")
	s.paused = true

## The pictures at the end of every glide once more, in another light (the last view's town).
func _look(what: String, set_up: Callable) -> void:
	main.sim.paused = true
	set_up.call()
	await _wait(4.0)
	for step: Array in [["open", _key.bind(KEY_1)], ["wheelout", _wheel.bind(false)], ["wheelin", _wheel.bind(true)], ["close", _key.bind(KEY_1)]]:
		step[1].call()
		await _wait(1.5)
		await _pix(what, step[0])

func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

## Time stands still, every moving tile is drawn each frame: the picture now, then the same with all far tiles made anew.
func _pix(view: String, what: String) -> void:
	var was: bool = main.sim.paused
	main.sim.paused = true
	var ch = main.chunks
	var late := 0                    # frames the earlier tiles still stand in for (a version that has them)
	var t0 := Time.get_ticks_msec()
	while "_fback" in ch and not ch._fback.is_empty() and late < 200:
		late += 1
		await process_frame
	if late > 0:
		print("GLIDE LATE %s %s frames=%d ms=%d left=%d" % [view, what, late, Time.get_ticks_msec() - t0, ch._fback.size()])
	Engine.time_scale = 0.0
	ch.far_period_fixed = 1
	await _frames(6)
	var a: Image = await _grab()
	var a2: Image = await _grab()
	ch._far_drop()
	await _frames(6)
	var b: Image = await _grab()
	ch.far_period_fixed = 0
	Engine.time_scale = 1.0
	main.sim.paused = was
	var d := _diff(a, b)
	var f := _diff(a, a2)
	print("GLIDE PIX %s %s differ=%d most=%d | two frames of the same: differ=%d most=%d | far=%s z=%.3f" % [view, what, d[0], d[1], f[0], f[1], ch.far, main.zoom])
	if out != "":
		a.save_png(out.path_join("pix_%s_%s.png" % [view, what]))
		if d[0] > 0:
			b.save_png(out.path_join("pix_%s_%s_fresh.png" % [view, what]))

static func _diff(a: Image, b: Image) -> Array:
	var x := a.duplicate() as Image
	var y := b.duplicate() as Image
	x.convert(Image.FORMAT_RGB8)
	y.convert(Image.FORMAT_RGB8)
	var p := x.get_data()
	var q := y.get_data()
	if p == q:
		return [0, 0]
	var n := 0
	var most := 0
	for i in range(0, mini(p.size(), q.size()) - 2, 3):
		var m := maxi(absi(p[i] - q[i]), maxi(absi(p[i + 1] - q[i + 1]), absi(p[i + 2] - q[i + 2])))
		n += int(m > 0)
		most = maxi(most, m)
	return [n, most]

func _run() -> void:
	await _wait(1.0)
	main.prewarm()      # a player's world runs it behind its loading picture; --no-title never does (COLONY_PREWARM=0: left out)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		var busy: bool = main.sim == null or main.chunks.cover != null or main.chunks.bake_pending()
		for c in main.get_children():
			busy = busy or (c.get_script() != null and c.get_script().resource_path.ends_with("prewarm.gd") and not c.is_queued_for_deletion())
		if not busy:
			break
		await _wait(0.25)
	main.mouse_override = Vector2(-4000, -4000)
	var s = main.sim
	print("GLIDE START warmed=%s waited=%d ms size=%s zoom=%.2f build_slot=%d" % [OS.get_environment("COLONY_PREWARM") != "0", Time.get_ticks_msec() - t0, root.size, main.zoom, main.menus.slot_of("build")])
	if not main.playing:
		print("GLIDE NOT PLAYING")
	s.enqueue(Commands.set_speed(s.tick, 1))
	for v: String in views:
		var B = load("res://tools/look_bench.gd").new()
		if v == "small":
			B._build_town(s.colony, 18)
		elif v == "town":
			B._build_town(s.colony, 354)
		B.free()
		var houses := 0
		for b in s.colony.buildings:
			houses += int(b.kind == "house")
		main.set_hand("")
		await _wait(3.0)
		print("GLIDE VIEW %s houses=%d buildings=%d people=%d" % [v, houses, s.colony.buildings.size(), s.colony.population()])
		await _view(v)
	if not views.is_empty():
		await _look("night", func(): s.day_time = Defs.NIGHT_START + 900)
		await _look("rain", func():
			s.day_time = Defs.NIGHT_START / 2
			s.storm_t = 1000000
			load("res://game/weather_view.gd").set("force", "rain"))
	print("GLIDE END errors=%d %s" % [cap.n, cap.first])
	quit(0)
