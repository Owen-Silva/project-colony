extends SceneTree
## Lane charter: screenshots of the Town Hall and its charter panel in the running game (cloud: tools/cloud_charter.sh).
##   godot --path . --resolution 1280x720 -s tools/charter_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Builds a finished Town Hall next to the hero (Civics researched), selects it, then shoots: the panel before the
## charter, the confirm step (small-town warning), the panel after signing (currency), and the Economy window open.
## Prints "CHARTER SHOT <png> <size>" per shot and "CHARTER SHOTS errors: N" at the end.

const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CHARTER SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _hall := 0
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

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("charter_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("CHARTER SHOT %s %s" % [p, img.get_size()])

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 4.0:
		var s = main.sim
		var c = s.colony
		c.tech.unlock("civics")
		var near: Vector2i = s.hero_tile() + Vector2i(2, -4)
		var p: Vector2i = Sandbox._spot(s, Charter.KIND, near)
		if p.x < 0:
			p = Sandbox._spot(s, Charter.KIND, c.home)
		_hall = c.place_checked(Charter.KIND, p.x, p.y) if p.x >= 0 else 0
		print("CHARTER hall id %d at %s (hero %s)" % [_hall, p, s.hero_tile()])
		if _hall == 0:
			print("CHARTER SHOTS errors: %d (no spot for the hall)" % (_errs.count + 1))
			return true
		c.debug_complete(_hall)
		main.select_building(_hall)
		_step = 1
		_t = 0.0
	elif _step == 1 and _t > 1.5:
		_shot("1_panel")
		main.hud_colony.charter.press_sign()
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 0.8:
		_shot("2_confirm")
		main.hud_colony.charter.press_confirm()
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 2.0:
		print("CHARTER chartered: %s, currency %s (%s)" % [Charter.chartered(main.sim.colony),
			Charter.currency_name(main.sim.colony), Charter.currency_symbol(main.sim.colony)])
		_shot("3_signed")
		main.deselect()
		main.press_menu(main.menus.slot_of("economy"))
		_step = 4
		_t = 0.0
	elif _step == 4 and _t > 1.5:
		_shot("4_economy")
		# lane charter2: the Home marker is now the Capital at the hall (map, then the world)
		var hw: Dictionary = main.sim.explore.home_wp()
		print("CHARTER home marker '%s' at %d,%d (hall %s)" % [hw.get("name", "?"), int(hw.get("x", -1)), int(hw.get("y", -1)),
			Charter.hall(main.sim.colony).x if Charter.hall(main.sim.colony) != null else -1])
		main.press_menu(main.menus.slot_of("map"))
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 1.5:
		_shot("5_capital_map")
		main.press_menu(main.menus.slot_of("map"))
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 1.0:
		_shot("6_capital_world")
		print("CHARTER SHOTS errors: %d" % _errs.count)
		return true
	return false
