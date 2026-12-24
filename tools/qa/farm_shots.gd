extends SceneTree
## Lane farm-levels: a farm of levels 1 to 5 with its fields, and its window with the next level's card, in the real game.
## Prints "FS ..." facts and ends with "FS DONE <WxH> shots=N". Run: tools/qa/cloud_farm_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const B = preload("res://tests/test_bricks.gd")
const TB = preload("res://tests/test_bridges.gd")
const TF = preload("res://tests/test_farm_levels.gd")
const T = Defs.Terrain

var main
var qa
var out := "shots"
var size := Vector2i(1280, 720)

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--size="):
			var p := a.substr(7).split("x")
			size = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(out)
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	_run.call_deferred()

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	Input.warp_mouse(Vector2(size) - Vector2(4, 4))   # no card about a passer-by over the farm's window
	await qa.wait(4.0)
	var s = main.sim
	var c = s.colony
	for i in 1200:
		s.step()
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	B._techs(c)
	s.paused = true
	var at := Vector2i(c.home.x + 16, c.home.y)
	TB.paint(s.world, at.x - 9, at.y - 8, at.x + 11, at.y + 10, T.GRASS)
	await qa.wait(1.0)
	var b: Dictionary = B._add(s, "farm", at)
	for lv in range(1, 6):
		TF._raise(c, b, lv)
		for i in b.field.size():
			var p := Defs.key_tile(int(b.field[i]))
			s.world.set_tile(p.x, p.y, [T.RIPE, T.CROP, T.FARMLAND][i % 3])
		print("FS level %d lot=%dx%d fields=%d" % [Levels.lv(b), b.w, b.h, b.field.size()])
		s.hero_x = (int(b.x) - 1) * Defs.SUB + Defs.SUB / 2   # beside it, so that every field is in the picture
		s.hero_y = (int(b.y) + 1) * Defs.SUB + Defs.SUB / 2
		s.prev_x = s.hero_x
		s.prev_y = s.hero_y
		main.deselect()
		main.hud_hidden = true
		await qa.wait(1.5)
		var off: Array = []
		for n in root.find_children("*", "CanvasLayer", true, false):   # the map alone
			if n.visible:
				off.append(n)
				n.visible = false
		await qa.shot("map_L%d_%d" % [lv, size.x])
		for n in off:
			n.visible = true
		main.hud_hidden = false
		main.select_building(int(b.id))
		await qa.wait(0.8)
		print("FS window L%d: %s" % [lv, " | ".join(ColonyHud.building_lines(s, b))])
		_no_tip()
		await qa.shot("window_L%d_%d" % [lv, size.x])
		var lp = main.hud_colony.levels
		if not lp.is_open("farm"):
			lp.press_badge()
		await qa.wait(0.8)
		print("FS card L%d: %s | %s" % [lv, lp.head.text, lp.info.text.replace("\n", " | ")])
		var sc: Node = lp.info
		while sc != null and not sc is ScrollContainer:
			sc = sc.get_parent()
		if sc != null:   # the level's lines at the top of the window
			sc.scroll_vertical += int(lp.head.get_global_rect().position.y - sc.get_global_rect().position.y)
		await qa.wait(0.4)
		_no_tip()
		await qa.shot("card_L%d_%d" % [lv, size.x])
		lp.press_badge()
	print("FS DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

## The card about a passer-by under the resting mouse: off, so that it never covers the farm's window.
func _no_tip() -> void:
	for n in root.find_children("*", "", true, false):
		var tip = n.get("tip_layer")
		if tip is CanvasLayer:
			tip.visible = false
