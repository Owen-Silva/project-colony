extends SceneTree
## Dev tool (windowed, real renderer): startup time, FPS, and screenshots of the design.
##   <godot> --path . -s res://ui/home/designs/from_orbit/dev/probe.gd -- --out=DIR [--size=1280x720] [--fps=10] [--shots=0,80,160]
## Prints PROBE lines. --shots = loop times (s) to capture; --fps = seconds to measure (vsync is off in project.godot).

const SCENE := "res://ui/home/designs/from_orbit/design.tscn"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var out := "user://from_orbit_shots"
	var sz := Vector2i(1280, 720)
	var fps_s := 0.0
	var shots: Array = []
	var tag := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			sz = Vector2i(int(p[0]), int(p[1]))
		elif a.begins_with("--fps="): fps_s = float(a.substr(6))
		elif a.begins_with("--shots="):
			for s in a.substr(8).split(","): shots.append(float(s))
		elif a.begins_with("--tag="): tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_size(sz)
	root.size = sz
	await process_frame
	var t0 := Time.get_ticks_usec()
	var d: Control = load(SCENE).instantiate()
	root.add_child(d)
	current_scene = d
	print("PROBE ready: %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	await process_frame
	await RenderingServer.frame_post_draw
	var first_ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("PROBE startup: engine start -> first design frame %d ms; instantiate -> first frame %.1f ms" % [Time.get_ticks_msec(), first_ms])
	while not d.map_ready:
		await process_frame
	print("PROBE map ready: %.1f ms after instantiate" % ((Time.get_ticks_usec() - t0) / 1000.0))
	await create_timer(1.0).timeout
	if fps_s > 0.0:
		var frames := 0
		var worst := 0.0
		var last := Time.get_ticks_usec()
		var start := last
		while Time.get_ticks_usec() - start < int(fps_s * 1e6):
			await process_frame
			var now := Time.get_ticks_usec()
			worst = maxf(worst, (now - last) / 1000.0)
			last = now
			frames += 1
		var secs := (Time.get_ticks_usec() - start) / 1e6
		print("PROBE fps %s %dx%d: avg %.0f over %.1f s, worst frame %.2f ms, adapter %s" % [tag, sz.x, sz.y, frames / secs, secs, worst, RenderingServer.get_video_adapter_name()])
	d.focus_first()
	for s in shots:
		d._t = float(s)
		d._apply_state(d._t)
		d.set_process(false)
		await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		var path := "%s/%s%dx%d_t%03d.png" % [out, tag, sz.x, sz.y, int(s)]
		img.save_png(path)
		print("PROBE shot %s" % path)
	quit()
