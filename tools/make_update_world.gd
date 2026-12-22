extends SceneTree
## Makes the played world for tools/cloud_updater_world_win.sh. Runs from the source of the OLD release's tag (the
## script copies this file into that tree), so the save is written by that version's own code:
##   godot --headless --path <tree of the tag> -s tools/make_update_world.gd -- --name=<world name>
## Lands a new world as the game does, builds a colony (~20 finished buildings), plays into the morning of day 2, walks
## the hero away from where they stood and saves it in user://worlds/. Prints "MAKE WORLD OK id=<id> ..." or
## "MAKE WORLD BAD <why>" (exit 1).

const SEED := 424242

func _initialize() -> void:
	_run.call_deferred()   # after the autoloads are in the tree

func _run() -> void:
	var name := "Update World"
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("--name="):
			name = String(a).trim_prefix("--name=")
	var Main = load("res://game/main.gd")
	var Bench = load("res://game/bench.gd")
	var Commands = load("res://sim/commands.gd")
	var Settings = load("res://ui/settings.gd")
	var store = load("res://game/world_store.gd").new()
	var meta: Dictionary = store.create_world(name, SEED, 0, "")
	if meta.is_empty():
		return _bad("could not create the world")
	var sim = Main.new_sim(SEED, int(meta.difficulty), 1)
	sim.step()
	Bench.build_colony(sim, 12)
	while int(sim.day) < 2 or int(sim.day_time) < 3000:
		sim.step()
	var from := Vector2i(sim.hero_x, sim.hero_y)
	for d in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
		sim.enqueue(Commands.move(sim.tick, d.x, d.y))
		for _i in 150:
			sim.step()
	sim.enqueue(Commands.move(sim.tick, 1, 1))
	for _i in 200:
		sim.step()
	sim.enqueue(Commands.move(sim.tick, 0, 0))
	for _i in 5:
		sim.step()
	if sim.game_over:
		return _bad("the colony died before the save")
	if Vector2i(sim.hero_x, sim.hero_y) == from:
		return _bad("the hero did not move")
	var err: String = store.save_sim(String(meta.id), sim, Settings.VERSION)
	if err != "":
		return _bad("save: " + err)
	print("MAKE WORLD OK id=%s day=%d tick=%d buildings=%d" % [meta.id, sim.day, sim.tick, sim.colony.buildings.size()])
	quit(0)

func _bad(why: String) -> void:
	print("MAKE WORLD BAD " + why)
	quit(1)
