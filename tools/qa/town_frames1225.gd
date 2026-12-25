extends SceneTree
## Lane play-1225: the longest frame a player gets in a grown town (--world=FILE, a save of the OLD version) when he zooms
## out fast with the mouse wheel and when he opens and closes Build with key 1. The game's warm-up runs first, as behind the
## loading picture. Real key and wheel events; software GL, so compare only inside one job.
##   "F25 R <round> <phase> worst=<ms> over50=<n> frames=<n> usual=<median before>"  "F25 SUM <phase> first= rest=[..]"

const QaLib = preload("res://tools/qa/qa_lib.gd")
const Sim = preload("res://sim/sim.gd")
const ROUNDS := 5

var main
var qa
var s
var world := ""
var out := "shots"
var on := false
var rec: Array[float] = []
var last := 0
var sums := {}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--world="):
			world = a.substr(8)
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	process_frame.connect(_frame)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func _frame() -> void:
	var now := Time.get_ticks_usec()
	if on and last > 0:
		rec.append((now - last) / 1000.0)
	last = now

func _sleep(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout

func _median(a: Array[float]) -> float:
	var b := a.duplicate()
	b.sort()
	return b[b.size() / 2] if not b.is_empty() else 0.0

func _phase(round_no: int, name: String, act: Callable, ms := 2000) -> void:
	rec = []
	on = true
	await _sleep(0.7)
	var usual := _median(rec)
	rec = []
	var t0 := Time.get_ticks_msec()
	await act.call()
	while Time.get_ticks_msec() - t0 < ms:
		await process_frame
	on = false
	var worst := 0.0
	var over := 0
	for x in rec:
		worst = maxf(worst, x)
		over += int(x > 50.0)
	print("F25 R %d %s worst=%.0f over50=%d frames=%d usual=%.0f zoom=%.2f build=%s" % [round_no, name, worst, over, rec.size(), usual, main.zoom,
		main.menus.is_open(main.menus.slot_of("build"))])
	if not sums.has(name):
		sums[name] = []
	sums[name].append(int(worst))

## Ctrl + wheel, a notch a frame, as the game zooms (the wheel alone changes what is in the hand). A zoom that does not
## arrive makes the run void: "F25 BAD".
func _zoom_to(z: float) -> void:
	for i in 12:
		if is_equal_approx(main.zoom, z):
			return
		await qa.wheel(Vector2(640, 300), main.zoom < z, 1, true)
	print("F25 BAD zoom is %.2f, wanted %.2f" % [main.zoom, z])

func _run() -> void:
	await qa.frames(20)
	s = Sim.new()
	var err: String = load("res://sim/save_system.gd").load_file(world, s)
	print("F25 LOAD err='%s' day=%d people=%d buildings=%d" % [err, s.tick / 18000, s.colony.population(), s.colony.buildings.size()])
	if err != "":
		quit(1)
		return
	main.prefs.path = "user://town1225_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	if main.has_method("prewarm"):
		main.prewarm()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 90000:
		var busy: bool = main.chunks.cover != null or main.chunks.bake_pending()
		for c in main.get_children():
			busy = busy or (c.get_script() != null and c.get_script().resource_path.ends_with("prewarm.gd") and not c.is_queued_for_deletion())
		if not busy:
			break
		await _sleep(0.25)
	print("F25 READY after %d ms playing=%s" % [Time.get_ticks_msec() - t0, main.playing])
	await _zoom_to(2.0)
	await _sleep(4.0)
	await qa.shot("start")
	for r in ROUNDS:
		await _phase(r + 1, "zoomout", func(): await _zoom_to(main.ZOOM_MIN))
		if r == 0:
			await qa.shot("far")
		await _phase(r + 1, "zoomin", func(): await _zoom_to(2.0))
		await _phase(r + 1, "build", func(): await qa.tap(KEY_1))
		if r == 0:
			await qa.shot("build")
		await _phase(r + 1, "close", func(): await qa.tap(KEY_1))
	for k in sums:
		print("F25 SUM %s first=%d rest=%s" % [k, sums[k][0], str(sums[k].slice(1))])
	print("F25 DONE")
	quit(0)
