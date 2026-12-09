extends SceneTree
## Lane cit-ui: screenshots of the Government screen, the People screen and the build pickers in a citizens world
## (cloud: tools/cloud_cit_ui.sh).
##   godot --path . --resolution 1280x720 -s tools/cit_ui_shots.gd --no-title --seed=424242 -- --out=shots --tag=720
## Turns citizens on for the new world, lets it run ~4 game minutes (families site and build), places one public
## site, then shoots: Government crew tab with crew 0 (the hint), Laws, crew hired after volunteers came, Petitions,
## Stockpile, Priorities, People (two families), the full picker (E) and the Build mode dock. Prints
## "CITUI SHOT <png> <size>" per shot, "CITUI <facts>" lines (real state at the shot) and "CITUI SHOTS errors: N".

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("CITUI SHOTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var out := "shots"
var tag := "x"
var _t := 0.0
var _step := 0
var _ran := 0
var _errs := Errs.new()

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("citui_%s_%s.png" % [name, tag])
	img.save_png(p)
	print("CITUI SHOT %s %s" % [p, img.get_size()])

func _fast(ticks: int) -> void:
	for i in ticks:
		main.sim.step()

func _public_site() -> int:
	var s = main.sim
	var h: Vector2i = s.hero_tile()
	for dx in range(-10, 11):
		for dy in range(-10, 11):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.placement_error("storage", p.x, p.y) == "":
				return s.colony.place("storage", p.x, p.y)
	return 0

func _gov():
	return main.cit_ui.gov

func _process(d: float) -> bool:
	_t += d
	var s = main.sim
	if _step == 0 and _t > 3.0:
		if not UiApi.on(s):
			print("CITUI SHOTS errors: %d (citizens are off in this world)" % (_errs.count + 1))
			return true
		_fast(1200)                         # ~4 game minutes in 6 frames (no long frame)
		_ran += 1
		if _ran >= 6:
			var site := _public_site()
			print("CITUI public site %d; families %d, people %d, day %d" % [site, UiApi.family_ids(s).size(), UiApi.people(s), int(s.day)])
			main.cit_ui.sync()
			main.press_menu(main.menus.slot_of("economy"))
			_gov().show_tab("crew")
			_step = 1
			_t = 0.0
	elif _step == 1 and _t > 1.0:
		print("CITUI crew0 hint: '%s'" % _gov().crew_hint.text)
		_shot("1_gov_crew0")
		_gov().show_tab("laws")
		_step = 2
		_t = 0.0
	elif _step == 2 and _t > 0.8:
		_shot("2_gov_laws")
		_gov().show_tab("crew")
		(_gov().hire_button as Button).pressed.emit()
		_step = 3
		_t = 0.0
	elif _step == 3 and _t > 0.5:
		# Review rounds (each household reviews every 3600 ticks) until someone volunteers, at most 10 game minutes.
		_fast(1200)
		_ran += 1
		var cr := UiApi.crew(s)
		if int(cr.hired) > 0 or _ran >= 6 + 15:
			_gov().refresh()
			print("CITUI crew after hire: %d of %d places, pay %d, %d ticks after the hire" % [int(cr.hired),
				int(cr.slots), int(cr.pay), (_ran - 6) * 1200])
			_step = 4
			_t = 0.0
	elif _step == 4 and _t > 1.0:
		_shot("3_gov_crew_hired")
		_gov().show_tab("petitions")
		_step = 5
		_t = 0.0
	elif _step == 5 and _t > 0.8:
		print("CITUI petitions %d, approval %d" % [UiApi.petitions(s).size(), UiApi.approval(s)])
		_shot("4_gov_petitions")
		_gov().show_tab("stock")
		_step = 6
		_t = 0.0
	elif _step == 6 and _t > 0.8:
		_shot("5_gov_stock")
		_gov().show_tab("priorities")
		_step = 7
		_t = 0.0
	elif _step == 7 and _t > 0.8:
		_shot("6_gov_priorities")
		main.press_menu(main.menus.slot_of("people"))
		_step = 8
		_t = 0.0
	elif _step == 8 and _t > 1.0:
		_shot("7_people")
		var ids := UiApi.family_ids(s)
		if ids.size() > 2:
			main.cit_ui.people.select(ids[2])
		_step = 9
		_t = 0.0
	elif _step == 9 and _t > 0.8:
		_shot("8_people_family3")
		main.press_menu(main.menus.slot_of("people"))
		main.open_picker()
		_step = 10
		_t = 0.0
	elif _step == 10 and _t > 1.0:
		_shot("9_picker")
		main.inventory.close()
		main.press_menu(main.menus.slot_of("build"))
		_step = 11
		_t = 0.0
	elif _step == 11 and _t > 1.2:
		_shot("10_build_dock")
		print("CITUI SHOTS errors: %d" % _errs.count)
		return true
	return false
