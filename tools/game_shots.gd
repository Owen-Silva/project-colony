extends Node
## Screenshots of the REAL game for art reviews (not the art sample): run windowed with
##   <godot> --path . --seed=77 --game-shots=DIR
## main.gd adds this node. Builds the stage 2 bench colony (every building kind, staffed, a flock in
## the ranch), then saves DIR/<name>.png: day / night / storm at 2x, the colony at 1x, strategy views at
## 0.5x and 0.25x, the HUD with a building panel at 720p and 1080p, and the map view. Then quits.

const Defs = preload("res://sim/defs.gd")
const Bench = preload("res://game/bench.gd")
const Commands = preload("res://sim/commands.gd")

var main
var out_dir := ""

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	get_viewport().gui_disable_input = true      # no hover tooltips from wherever the OS cursor sits
	_run.call_deferred()

func _run() -> void:
	var sim = main.sim
	var ids: Dictionary = Bench.build_colony(sim, 12)
	var h: Vector2i = sim.colony.home
	sim.enqueue(Commands.cheat(sim.tick, "tp", [h.x + 1, h.y + 4]))
	sim.day_time = Defs.NIGHT_START / 2
	await _wait(5.0)
	await _shot("day_2x", 2.0)
	await _shot("colony_1x", 1.0)
	await _shot("strategy_05x", 0.5)
	await _shot("strategy_025x", 0.25)
	sim.debug_storm(30 * 60)
	await _wait(3.0)
	await _shot("storm_2x", 2.0)
	sim.enqueue(Commands.cheat(sim.tick, "weather", ["clear"]))
	sim.day_time = Defs.NIGHT_START + 30 * 40
	await _wait(2.5)
	await _shot("night_2x", 2.0)
	await _shot("night_1x", 1.0)
	sim.day_time = Defs.NIGHT_START - 30 * 20
	await _wait(1.0)
	await _shot("dusk_2x", 2.0)
	sim.day_time = Defs.NIGHT_START / 2
	if ids.has("mill"):
		main.select_building(ids["mill"])
	await _wait(1.0)
	await _shot("hud_720", 2.0)
	get_window().size = Vector2i(1920, 1080)
	await _wait(1.5)
	await _shot("hud_1080", 2.0)
	main.deselect()
	get_window().size = Vector2i(1280, 720)
	await _wait(1.0)
	main.open_map()
	await _wait(2.5)
	await _shot("map", 2.0)
	main.close_map()
	print("GAME SHOTS done: " + out_dir)
	get_tree().quit()

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout

func _shot(name: String, zoom: float) -> void:
	if main.zoom != zoom:
		main._set_zoom(zoom)
		await _wait(1.2)                 # let chunks stream in at the new zoom
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var p := out_dir.path_join(name + ".png")
	img.save_png(p)
	print("GAME SHOT " + p)
