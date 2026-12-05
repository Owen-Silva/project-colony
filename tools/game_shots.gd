extends Node
## Screenshots of the REAL game for art reviews (not the art sample): run windowed with
##   <godot> --path . --seed=11 --game-shots=DIR
## main.gd adds this node. Builds the stage 2 bench colony (every building kind, staffed, a flock in
## the ranch), then saves DIR/<name>.png: day / night / storm at 2x, the colony at 1x, strategy views at
## 0.5x and 0.25x, night at 0.5x, the HUD with a building panel at 720p and 1080p, the placement tip
## near the bottom edge at 720p / 768p / 1080p, the hero under a tree canopy (fade off, then on), mill
## sails (two frames) and the ranch flock close up at 3x, and the map view. Then quits.
## Every shot except tip_* is taken with an empty hand and the cursor parked off screen, so no placement
## ghost, cost tip or hover outline shows.

const Defs = preload("res://sim/defs.gd")
const Bench = preload("res://game/bench.gd")
const Commands = preload("res://sim/commands.gd")

const FAR_CURSOR := Vector2(-4000, -4000)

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
	main.mouse_override = FAR_CURSOR           # no hover outline wherever the OS cursor happens to sit
	_empty_hand()
	_tp(h + Vector2i(1, 4))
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
	await _shot("night_05x", 0.5)
	sim.day_time = Defs.NIGHT_START - 30 * 20
	await _wait(1.0)
	await _shot("dusk_2x", 2.0)
	sim.day_time = Defs.NIGHT_START / 2
	# Close-ups at 3x: mill sails (two frames apart) and the ranch flock.
	for k in ["mill", "ranch"]:
		if ids.has(k):
			var b = sim.colony.building(ids[k])
			_tp(Vector2i(b.x + b.w + 1, b.y + b.h) if k == "mill" else Vector2i(b.x + b.w + 1, b.y + 1))
			await _wait(1.0)
			await _shot(k + "_3x", 3.0)
			if k == "mill":
				await _wait(0.35)
				await _shot("mill_3x_b", 3.0)
	# The hero behind a tree canopy: fade off, then on.
	var tree := _tree_spot(h)
	if tree != Vector2i(-1, -1):
		_tp(tree)
		await _wait(1.0)
		main.objects.canopy_fade = false
		await _wait(0.3)
		await _shot("tree_nofade_2x", 2.0)
		main.objects.canopy_fade = true
		await _wait(0.3)
		await _shot("tree_fade_2x", 2.0)
	else:
		print("GAME SHOTS: no tree with free ground north of it near home")
	_tp(h + Vector2i(1, 4))
	if ids.has("mill"):
		main.select_building(ids["mill"])
	await _wait(1.5)
	await _shot("hud_720", 2.0)
	get_window().size = Vector2i(1920, 1080)
	await _wait(1.5)
	await _shot("hud_1080", 2.0)
	main.deselect()
	main.hud_survival.show_help()                 # the controls card (shown on a new game), at 1080p
	await _wait(0.5)
	await _shot("help_1080", 2.0)
	main.hud_survival.help.visible = false
	# Placement tip near the bottom edge (it must sit fully on screen, above the hotbar).
	for v: Array in [[Vector2i(1280, 720), 2.0], [Vector2i(1366, 768), 2.0], [Vector2i(1920, 1080), 3.0]]:
		get_window().size = v[0]
		await _wait(1.0)
		if main.zoom != v[1]:
			main._set_zoom(v[1])
			await _wait(1.0)
		main.select_slot(0)
		main.mouse_override = _free_bottom_point(Vector2(v[0]))
		await _wait(0.5)
		await _shot("tip_%d" % v[0].y, v[1])
		main.mouse_override = FAR_CURSOR
		_empty_hand()
	get_window().size = Vector2i(1280, 720)
	await _wait(1.0)
	main.open_map()
	await _wait(2.5)
	await _shot("map", 2.0)
	main.close_map()
	print("GAME SHOTS done: " + out_dir)
	get_tree().quit()

func _tp(t: Vector2i) -> void:
	main.sim.enqueue(Commands.cheat(main.sim.tick, "tp", [t.x, t.y]))

## Select an empty hotbar slot (clearing slot 9 if every slot holds a building).
func _empty_hand() -> void:
	var i: int = main.hotbar.find("")
	if i < 0:
		i = 8                            # slot 9
		main.set_slot_item(i, "")
	main.select_slot(i)

## A free tile right above (north of) a row of 3 trees near home: the hero stands behind their canopies.
func _tree_spot(h: Vector2i) -> Vector2i:
	var sim = main.sim
	for r in range(3, 30):
		for dy in range(-r, r + 1):
			for dx in [-r, r] if absi(dy) != r else range(-r, r + 1):
				var x := posmod(h.x + dx, Defs.WORLD_W)
				var y: int = h.y + dy
				var f := Defs.Terrain.FOREST
				if sim.world.tile(x, y) == f and sim.world.tile(x, y + 1) == f \
						and sim.world.tile(posmod(x - 1, Defs.WORLD_W), y) == f and sim.world.tile(posmod(x + 1, Defs.WORLD_W), y) == f \
						and sim.hero_free(x * Defs.SUB + Defs.SUB / 2, (y - 1) * Defs.SUB + Defs.SUB / 2) \
						and main.building_at(Vector2i(x, y - 1)) == 0:
					return Vector2i(x, y - 1)
	return Vector2i(-1, -1)

## A cursor point near the bottom edge, inside place reach, not over a building (so the tip shows).
func _free_bottom_point(view: Vector2) -> Vector2:
	for dx in [40.0, -160.0, 220.0, -320.0, 360.0, 0.0]:
		var p := Vector2(view.x / 2 + dx, view.y - 10)
		if main.building_at(main.screen_to_tile(p)) == 0:
			return p
	return Vector2(view.x / 2 + 40, view.y - 10)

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
