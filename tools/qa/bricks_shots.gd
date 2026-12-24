extends SceneTree
## Lane bricks-031: the kiln, cement works and glassworks as the player sees them, in the real game (main.tscn) at one
## window size: both build menus in each state of the rule, the panel of a building that waits for bricks, the panel of
## the three works, and the three on the map at their first levels.
## Prints "BR ..." facts and ends with "BR DONE <WxH> shots=N". Run: tools/qa/cloud_bricks_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Colony = preload("res://sim/colony.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Contract = preload("res://ui/contract.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const T = preload("res://tests/test_bricks.gd")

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

func _shot(name: String) -> void:
	await qa.wait(0.5)
	await qa.shot("%s_%d" % [name, size.x])

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(size)
	await qa.wait(4.0)
	var s = main.sim
	var c = s.colony
	for i in 1200:
		s.step()
	if main.hud_survival.help.visible:
		main.hud_survival.help_close.pressed.emit()
	T._techs(c)
	s.paused = true
	await qa.wait(1.0)
	await _menus("a_before_charter")
	print("BR charter: '%s'" % Sandbox.charter(s))
	T._shut(s)
	var b: Dictionary = T._level_up(s)
	c.works_ask.clear()
	T._later(c, 0)
	await _menus("b_asked_today")
	await _panel("b_panel_waits", b)
	T._later(c, Defs.DAY_TICKS)
	await _menus("c_may_build")
	await _panel("c_panel_waits", b)
	await _works()
	print("BR DONE %dx%d shots=%d" % [size.x, size.y, qa.shots.size()])
	quit()

## The Build picker (key E) and Build mode's list, each scrolled to the kiln's row.
func _menus(name: String) -> void:
	var s = main.sim
	for kind: String in T.GOOD:
		print("BR %s %s: '%s'" % [name, kind, Contract.locked_text(s, kind)])
	main.inventory.open(s)
	await qa.wait(0.5)
	main.inventory.scroll.ensure_control_visible(main.inventory.tiles["kiln"])
	await _shot(name + "_picker")
	main.inventory.close()
	Contract._works_memo[0] = 0          # the clock stands still here: look again now
	main.build_mode.enter()
	await qa.wait(0.5)
	var dock = main.build_mode.dock
	dock.scroll.ensure_control_visible(dock.rows["kiln"])
	print("BR %s row %s in %s" % [name, dock.rows["kiln"].get_global_rect(), dock.scroll.get_global_rect()])
	await _shot(name + "_dock")
	main.build_mode.leave(true)
	await qa.wait(0.3)

func _panel(name: String, b: Dictionary) -> void:
	main.select_building(int(b.id))
	await qa.wait(0.5)
	print("BR %s:\n%s" % [name, "\n".join(T.ColonyHud.building_lines(main.sim, b))])
	await _shot(name)
	main.deselect()

## A free 2x2 lot near home with room around it (a sawmill's: the works' own answer depends on the rule).
func _lot() -> Vector2i:
	var c = main.sim.colony
	for off: Vector2i in Colony._rings(24):
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error("sawmill", p.x, p.y) == "" and c.placement_error("sawmill", posmod(p.x + 1, Defs.WORLD_W), p.y + 1) == "":
			return p
	return Vector2i(-1, -1)

## The three on the map at levels 1, 2 and 3, then the panel of each with nothing to work with.
func _works() -> void:
	var s = main.sim
	var c = s.colony
	var first := {}
	for kind: String in T.GOOD:
		for lv in [1, 2, 3]:
			var at := _lot()
			if at.x < 0:
				print("BR no lot for %s %d" % [kind, lv])
				continue
			var b: Dictionary = T._add(s, kind, at)
			if not first.has(kind):
				first[kind] = b
			c.set_lv(b, mini(lv, Levels.max_level(kind)))
			print("BR map %s level %d at %s" % [kind, Levels.lv(b), at])
	s.hero_x = c.home.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = (c.home.y + 4) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	await qa.wait(1.5)
	await _shot("d_map")
	for kind: String in first:
		await _panel("d_panel_" + kind, first[kind])
