extends SceneTree
## Lane music: screenshots of the Options panel (Music slider + credits). Title screen by default; with
## --no-title (a world running) the pause menu's Options. Usage (window size via --resolution):
##   godot --path . --resolution 1280x720 -s tools/music_options_shots.gd -- --out=shots --tag=720
##   godot --path . --resolution 1280x720 -s tools/music_options_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "MUSIC SHOT <png> <size>" per shot and "MUSIC SHOTS errors: N" at the end.

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("MUSIC SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	match _step:
		0:
			if _t > 4.0:
				if main.playing:
					main.hud.open_menu()
					main.hud.open_options()
				else:
					main.title.design.emit_signal("options_pressed")
				_step = 1
				_t = 0.0
		1:
			if _t > 1.5:
				var img: Image = root.get_texture().get_image()
				var p := out.path_join("options_%s_%s.png" % ["pause" if main.playing else "title", tag])
				img.save_png(p)
				print("MUSIC SHOT %s %s" % [p, img.get_size()])
				print("MUSIC SHOTS errors: %d" % _errs.count)
				return true
	return false
