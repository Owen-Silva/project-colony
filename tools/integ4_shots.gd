extends SceneTree
## Lane integ4 screenshots of the REAL game (WINDOWED: needs a renderer; cloud: xvfb). Starts main.tscn
## straight into a game (--no-title), builds the bench colony, then saves OUT/<name>.png at 1280x720 and
## 1920x1080: the menu bar with a name flashing, the Build picker, the tech screen, the People screen
## (Families card), the map with the power overlay button + hero mark (near and far zoom). Then quits.
##   <godot> --path . -s tools/integ4_shots.gd -- --no-title --seed=11 --out=DIR
## The powered industry block comes from the bench: --bench-s3 --shot (bench_s3.png).

const Bench = preload("res://game/bench.gd")
const Commands = preload("res://sim/commands.gd")
const Defs = preload("res://sim/defs.gd")

var main
var out := "user://integ4_shots"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await _wait(2.0)
	var sim = main.sim
	Bench.build_colony(sim, 12)
	for id in ["mining", "smelting", "power", "roads", "carts"]:
		sim.enqueue(Commands.cheat(sim.tick, "unlock_tech", [id]))
	main.mouse_override = Vector2(-4000, -4000)
	root.gui_disable_input = true
	sim.day_time = Defs.NIGHT_START / 2
	await _wait(4.0)
	for v: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = v
		await _wait(1.5)
		var tag := "_%d" % v.y
		main.menu_bar.flash_name(main.menus.slot_of("people"))
		await _shot("bar" + tag)
		for id in ["build", "tech", "people"]:
			var i: int = main.menus.slot_of(id)
			main.press_menu(i)
			await _wait(0.6)
			await _shot(id + tag)
			main.press_menu(i)
			await _wait(0.4)
		var mi: int = main.menus.slot_of("map")
		main.press_menu(mi)
		await _wait(2.0)
		main.map_view.set_power_overlay(true)
		await _wait(0.8)
		await _shot("map_power" + tag)
		main.map_view.set_power_overlay(false)
		var c: Vector2 = Vector2(v) * 0.5
		for k in 6:
			main.map_view.zoom_at(c, -1)
		await _wait(1.5)
		await _shot("map_far" + tag)
		main.press_menu(mi)
		await _wait(0.5)
	print("INTEG4 SHOTS done: " + out)
	quit()

func _wait(s: float) -> void:
	await create_timer(s).timeout

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var p := out.path_join(name + ".png")
	img.save_png(p)
	print("INTEG4 SHOT %s %dx%d" % [p, img.get_width(), img.get_height()])
