extends SceneTree
## Dev tool for the storm_ridge home design (not used by the game).
##   <godot> --path . --resolution 1280x720 -s res://ui/home/designs/storm_ridge/shot.gd -- --out=DIR [--phases=0,0.33,0.66] [--bench=20] [--tag=720]
## Saves <tag>_p<phase>.png for each phase, then (with --bench) runs the loop unfrozen for N seconds
## with vsync off and prints FPS avg / 1%-low / worst frame, plus startup numbers.

var _args := {}
var _design: Control

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_run.call_deferred()

func _run() -> void:
	var t0 := Time.get_ticks_msec()
	var ps: PackedScene = load("res://ui/home/designs/storm_ridge/design.tscn")
	_design = ps.instantiate()
	root.add_child(_design)
	await process_frame
	await RenderingServer.frame_post_draw
	var first := Time.get_ticks_msec()
	print("STARTUP engine->first frame %d ms | scene instance->first frame %d ms | design _ready %.1f ms" % [first, first - t0, _design.build_ms])
	print("LAYOUT size %s scale %d canvas %s viewport %s shrink %d" % [_design.size, _design._scale, _design._canvas, _design._vp.size, _design._vpc.stretch_shrink])
	var out: String = _args.get("out", "")
	var tag: String = _args.get("tag", "%dx%d" % [root.size.x, root.size.y])
	if out != "":
		DirAccess.make_dir_recursive_absolute(out)
		_design.freeze = true
		for ph in String(_args.get("phases", "0,0.33,0.66")).split(","):
			_design.set_phase(float(ph))
			for i in 3:
				await process_frame
			await RenderingServer.frame_post_draw
			var path := "%s/%s_p%s.png" % [out, tag, ph]
			root.get_texture().get_image().save_png(path)
			print("SHOT ", path)
		_design.freeze = false
	if _args.has("bench"):
		# measuring aids: switch single passes off
		if _args.has("nosky"): _design._sky.visible = false
		if _args.has("norain"): _design._rain.visible = false
		if _args.has("nopost"): _design._vpc.material = null
		if _args.has("noscene"): _design._vpc.visible = false
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		var secs := float(_args["bench"])
		var times: Array = []
		var start := Time.get_ticks_usec()
		var last := start
		while Time.get_ticks_usec() - start < secs * 1e6:
			await process_frame
			var now := Time.get_ticks_usec()
			times.append((now - last) / 1000.0)
			last = now
		times.sort()
		var n := times.size()
		var total := 0.0
		for t in times:
			total += t
		var low := 0.0
		var k := maxi(1, n / 100)
		for i in k:
			low += times[n - 1 - i]
		print("BENCH frames %d avg %.0f fps | 1%%-low %.0f fps | worst %.2f ms" % [n, n / (total / 1000.0), 1000.0 / (low / k), times[n - 1]])
	quit()
