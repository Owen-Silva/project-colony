extends SceneTree
## Lane build-smooth: the Diplomacy desk is open when a storm warning starts. One picture before, one after.
##   <godot> --path . --resolution 393x852 --rendering-driver opengl3 -s tools/qa/desk_storm_shots.gd -- --no-title --seed=77 --out=DIR

const Defs = preload("res://sim/defs.gd")
const Weather = preload("res://sim/weather.gd")

func _initialize() -> void:
	_run.call_deferred()

func _shot(path: String) -> void:
	await create_timer(1.5, true, false, true).timeout
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)

func _run() -> void:
	var out := "."
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await create_timer(12.0, true, false, true).timeout
	main.mouse_override = Vector2(-4000, -4000)
	var s = main.sim
	s.paused = true
	s.day_time = Defs.NIGHT_START / 2
	for real: bool in [false, true]:
		if real:
			s._wx_start(false)
		else:
			s.weather_on = false
			s.storm_t = 0
			s.storm_next = s.tick + Defs.STORM_WARN * 4
		main.open_diplomacy()
		var name := "%dx%d_%s" % [root.size.x, root.size.y, "weather" if real else "clock"]
		await _shot(out.path_join("desk_%s_calm.png" % name))
		if real:
			var t: Vector2i = s.hero_tile()
			Weather.force(s, Weather.RAIN, t.x, t.y, 1500, 3)
			Weather.refresh(s)
		else:
			s.storm_next = s.tick + Defs.STORM_WARN / 2
		await _shot(out.path_join("desk_%s_storm.png" % name))
		print("DESK SHOT %s warning=%d weather_on=%s" % [name, s.storm_warning(), s.weather_on])
		main.civ_desk.close()
	quit(0)
