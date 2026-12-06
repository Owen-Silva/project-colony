extends Node
## Dev tool for the landing_day design (not part of the menu). Run windowed:
##   <godot> --path . res://ui/home/designs/landing_day/_capture.tscn -- --out=DIR [--sizes=1280x720,1920x1080]
##       [--times=0.5,6.4,13.5] [--fps=10] [--seam]
## Prints CAPTURE lines: startup (engine start -> first frame with the design drawn), shot paths, FPS
## (vsync off, real window) and, with --seam, frames just before and after the loop point.

const DESIGN := "res://ui/home/designs/landing_day/design.tscn"

var _args := {}

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func _run() -> void:
	var out: String = _args.get("out", OS.get_user_data_dir() + "/landing_day_shots")
	DirAccess.make_dir_recursive_absolute(out)
	# 1. Startup: the design straight in the window, like the menu would show it.
	var t0 := Time.get_ticks_msec()
	if _args.has("profile"):
		var a := Time.get_ticks_usec()
		load("res://game/art/art.gd").get_set()
		var b := Time.get_ticks_usec()
		var LA = load("res://ui/home/designs/landing_day/lander_art.gd")
		var s = LA.build()
		var c := Time.get_ticks_usec()
		print("CAPTURE profile: game art %.0f ms, lander art %.0f ms" % [(b - a) / 1000.0, (c - b) / 1000.0])
		for k in s.ms:
			print("  ", k, " ", s.ms[k])
		var ui := Time.get_ticks_usec()
		load("res://ui/theme/game_theme.gd").get_theme(2)
		print("CAPTURE profile: theme(2) %.0f ms" % ((Time.get_ticks_usec() - ui) / 1000.0))
		t0 = Time.get_ticks_msec()
	var d: Control = load(DESIGN).instantiate()
	add_child(d)
	await RenderingServer.frame_post_draw
	print("CAPTURE startup: engine start -> first frame %d ms; design load+ready+first frame %d ms (ready %.0f ms)" % [
		Time.get_ticks_msec(), Time.get_ticks_msec() - t0, d.ready_ms])
	# 2. FPS in the real window, vsync off.
	var secs := float(_args.get("fps", "0"))
	if secs > 0.0:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		await _frames(30)
		var times: Array = []
		var start := Time.get_ticks_usec()
		var last := start
		while Time.get_ticks_usec() - start < int(secs * 1e6):
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			times.append((now - last) / 1000.0)
			last = now
		times.sort()
		var total := 0.0
		for x in times:
			total += x
		var n := times.size()
		var worst1 := 0.0
		var k := maxi(n / 100, 1)
		for i in k:
			worst1 += times[n - 1 - i]
		print("CAPTURE fps: window %s, %d frames in %.1f s, avg %.0f fps, 1%%-low %.0f fps, worst frame %.2f ms" % [
			str(get_viewport().get_visible_rect().size), n, total / 1000.0, n / (total / 1000.0), 1000.0 / (worst1 / k), times[n - 1]])
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	d.queue_free()
	# 3. Screenshots at exact sizes through a SubViewport.
	var sizes: Array = String(_args.get("sizes", "1280x720,1920x1080,1366x768")).split(",")
	var tlist: Array = String(_args.get("times", "0.5,5.8,7.3,10.9,14.2,17.6")).split(",")
	for sz: String in sizes:
		var wh := sz.split("x")
		var sv := SubViewport.new()
		sv.size = Vector2i(int(wh[0]), int(wh[1]))
		sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(sv)
		var dd: Control = load(DESIGN).instantiate()
		dd.paused_anim = true
		sv.add_child(dd)
		dd.size = Vector2(sv.size)
		await _frames(2)
		var seq: Array = tlist.duplicate()
		if _args.has("seam"):
			seq = ["18.95", "18.99", "0.0", "0.04"]
		for ts: String in seq:
			dd.set_time(float(ts))
			if ts == seq[0]:
				dd.buttons[0].grab_focus()
			await _frames(2)
			var path := "%s/landing_day_%s_t%s.png" % [out, sz, ts]
			sv.get_texture().get_image().save_png(path)
			print("CAPTURE shot: ", path)
		sv.queue_free()
		await _frames(1)
	get_tree().quit()
