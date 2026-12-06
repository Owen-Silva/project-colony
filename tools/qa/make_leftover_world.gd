extends SceneTree
## QA C2-1 repro helper: leaves a world behind the way a killed checklist run does (QA run 2: r1920 hung at F5 and
## was killed, so its "QA check s7" world kept only the creation save at tick 0). Creates a world named NAME (default
## "QA check s7") with seed SEED (default 7), Chill, and saves it at tick 0, exactly like main._on_new_world does.
##   <godot> --headless --path . -s tools/qa/make_leftover_world.gd -- [--name=QA check s7] [--seed=7]
## Prints "LEFTOVER <id> <name> tick 0" or "LEFTOVER fail: <reason>"; uses the real user://worlds/ folder.

const WorldStore = preload("res://game/world_store.gd")
const Sim = preload("res://sim/sim.gd")
const Settings = preload("res://ui/settings.gd")

func _initialize() -> void:
	var name := "QA check s7"
	var seed := 7
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--name="):
			name = a.substr(7)
		elif a.begins_with("--seed="):
			seed = a.substr(7).to_int()
	var store = WorldStore.new()
	var meta: Dictionary = store.create_world(name, seed, 1, "")
	if meta.is_empty():
		print("LEFTOVER fail: create_world returned nothing")
		quit(1)
		return
	var s = Sim.new()
	s.new_game(seed)
	var err: String = store.save_sim(String(meta.id), s, Settings.VERSION)
	if err != "":
		print("LEFTOVER fail: " + err)
		quit(1)
		return
	print("LEFTOVER %s %s tick %d" % [meta.id, meta.name, s.tick])
	quit(0)
