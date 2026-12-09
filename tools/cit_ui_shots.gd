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
		main.press_menu(main.menus.slot_of("build"))       # build mode off: the plain world + HUD
		_step = 12
		_t = 0.0
	elif _step == 12 and _t > 1.0:
		# lane cit-ui2: the resource bar's citizens line (public / families stock, approval)
		print("CITUI hud line: '%s'" % main.hud_colony.cit_label.text)
		_shot("11_hud")
		_win = 0
		_step = 13
		_t = 0.0
	elif _step == 13:
		# lane cit-ui2: a toast with each full-screen window open (it must sit in the strip under the window)
		var wins := _windows()
		if _win >= wins.size():
			print("CITUI SHOTS errors: %d" % _errs.count)
			return true
		if _t > 0.0 and not _opened:
			(wins[_win][1] as Callable).call()
			main.hud.toast("3 buildings finished")
			_opened = true
		elif _opened and _t > 0.8:
			var nm: String = wins[_win][0]
			var tb: Control = main.hud.toast_box
			print("CITUI toast %s: visible %s at %s, windows %s" % [nm, tb.visible, tb.get_global_rect(), main.hud.open_screen_rects()])
			_shot("12_toast_" + nm)
			wins[_win][2].close()
			_opened = false
			_win += 1
			_t = 0.0
	return false

var _win := 0
var _opened := false

func _windows() -> Array:
	var s = main.sim
	return [
		["gov", func(): main.cit_ui.gov.open(), main.cit_ui.gov],
		["people", func(): main.cit_ui.people.open(), main.cit_ui.people],
		["economy", func(): main.econ_screen.open(s), main.econ_screen],
		["trade", func(): main.trade_screen.open(s), main.trade_screen],
		["tech", func(): main.tech_screen.open(s), main.tech_screen],
		["build", func(): main.inventory.open(s), main.inventory],
		["overview", func(): main.overview.open(s), main.overview],
	]
