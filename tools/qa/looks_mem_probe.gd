extends SceneTree
## What the painted looks of ONE planet cost in memory (game/art/biome_bake.gd), as in a game that never leaves home:
## painted by the workers, put on, nothing else kept. Run it with the file of two commits and compare the LOOKSMEM lines.

const Sim = preload("res://sim/sim.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const World = preload("res://sim/world.gd")
const Art = preload("res://game/art/art.gd")
const Bake = preload("res://game/art/biome_bake.gd")

func _paint(w) -> void:
	Bake.finish(Bake.begin_for(w))
	Bake.wait_tasks()

func _init() -> void:
	Art.get_set()
	for from: int in [20261, 424242, 77, 9001]:
		var w = World.new(from, 2, Climate.roll_start_set_wide(from))
		_paint(w)                                  # first time: recipes and tables that stay loaded
		Bake.reset()
		var before := OS.get_static_memory_usage()
		_paint(w)
		var one := OS.get_static_memory_usage() - before
		Bake.reset()
		print("LOOKSMEM seed %d, %d landscapes: one painted planet %.2f MB, after letting go %.2f MB" % [from, w.biome_set().size(),
			one / 1e6, (OS.get_static_memory_usage() - before) / 1e6])
	print("LOOKSMEM DONE")
	quit()
