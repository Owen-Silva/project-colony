extends SceneTree
## Lane qol: screenshots of the 12-06 evening requests' UI in a running world. Usage (window size via --resolution):
##   godot --path . --resolution 1280x720 -s tools/qol_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Prints "QOL SHOT <png> <size>" per shot and "QOL SHOTS errors: N" at the end.

const Defs = preload("res://sim/defs.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("QOL SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _i := 0
var _errs := Errs.new()
var _steps: Array = []     # [setup callable, wait seconds, shot name ("" = no shot)]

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
	_steps = [
		[func(): pass, 4.0, ""],
		[_offhand, 0.8, "offhand"],
		[_sleep_offer, 0.8, "sleep_offer"],
		[_sleeping, 1.0, "sleeping"],
		[_map_mid, 0.12, "map_slide_mid"],
		[func(): pass, 0.8, "map_slide_done"],
		[_extra_shots, 0.8, ""],
	]

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("qol_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("QOL SHOT %s %s" % [p, img.get_size()])

func _process(d: float) -> bool:
	if _i >= _steps.size():
		print("QOL SHOTS errors: %d" % _errs.count)
		return true
	if _t == 0.0:
		_steps[_i][0].call()
	_t += d
	if _steps[_i][0] == _sleep_offer:
		_keep_sheltered()                   # colonists would walk about between frames: hold them in for the shot
	if _t >= float(_steps[_i][1]):
		if String(_steps[_i][2]) != "":
			_shot(String(_steps[_i][2]))
		_i += 1
		_t = 0.0
	return false

func _offhand() -> void:
	main.set_hand("storage")
	main.set_hand("shelter")

func _shelter_by_hero() -> void:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for r in range(2, 9):
		for dx in range(-r, r + 1):
			for dy in [-r, r]:
				if s.hero_near_shelter():
					return
				var id: int = s.colony.place("shelter", posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
				if id != 0:
					s.colony.debug_complete(id)

func _keep_sheltered() -> void:
	for a in main.sim.colony.agents:
		a.inside = true

func _sleep_offer() -> void:
	main.set_hand("")
	main.sim.day_time = Defs.NIGHT_START + 60
	_shelter_by_hero()
	_keep_sheltered()
	main.sleep._check_t = 0.0

func _sleeping() -> void:
	main.sim.paused = true                  # hold the night still for the shot (the dim + card are the point)
	main.sleep.sleeping = true
	main.sleep._sync()

func _map_mid() -> void:
	main.sleep.sleeping = false
	main.sleep._sync()
	main.sim.paused = false
	main.sim.day_time = Defs.NIGHT_START / 2
	main._set_zoom(main.ZOOM_MIN)
	main.zoom_out_to_map()

## Sub-lane UI (alerts / zones / waypoints) once merged: filled in at merge time.
func _extra_shots() -> void:
	main.close_map()
