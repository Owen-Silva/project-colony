extends SceneTree
## Lane server-prep: how long the server's dated backup holds everyone up (it runs on the main thread, between turns).
##   godot --headless --path . -s tools/qa/backup_bench.gd -- --families=430 [--old=res://<another server_backup.gd>]
## Builds the Developed city (sim/dev_city.gd; 430 families = the biggest one the benches use), saves it the way the
## server does, then times REPS of each. Cloud: tools/qa/cloud_backup_bench.sh.
##   BACKUPBENCH families= agents= world_kb= save_ms= parse_ms= make_ms= (median/worst; make_old_ms with --old)

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Backup = preload("res://game/server_backup.gd")
const WorldStore = preload("res://game/world_store.gd")
const REPS := 15

func _initialize() -> void:
	var families := 430
	var old = null
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--families="):
			families = a.substr(11).to_int()
		elif a.begins_with("--old="):
			old = load(a.substr(6))
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(7)
	Sim.citizens_new_worlds = false
	DevCity.setup_new(s, families, true)
	var store = WorldStore.new("user://test_tmp/%d/backup_bench/" % OS.get_process_id())
	var id := String(store.create_world("Bench", 7, Defs.Difficulty.CHILL, "").get("id", ""))
	var dir: String = store.world_dir(id)
	var f := FileAccess.open(dir + Backup.MP_FILE, FileAccess.WRITE)
	f.store_string("{\"code\":\"X\"}")
	f.close()
	var errs := []
	var save := _time(func(_i): errs.append(store.save_sim(id, s, 1)))
	var parse := _time(func(_i): Backup.good(dir + WorldStore.SAVE_FILE))
	var make := _time(func(i): errs.append(Backup.make(dir, 1800000000 + i * 1800).error))
	var line := "BACKUPBENCH families=%d agents=%d world_kb=%d save_ms=%s parse_ms=%s make_ms=%s" % [families,
		s.colony.agents.size(), FileAccess.get_file_as_bytes(dir + WorldStore.SAVE_FILE).size() / 1024, save, parse, make]
	if old != null:
		line += " make_old_ms=" + _time(func(i): errs.append(old.make(dir, 1900000000 + i * 1800).error))
	print("%s fails=%d" % [line, errs.filter(func(e): return e != "").size()])
	WorldStore._remove_tree(dir.trim_suffix("/"))
	quit(0)

## "median/worst" in ms.
func _time(what: Callable) -> String:
	var ms: Array = []
	for i in REPS:
		var t := Time.get_ticks_usec()
		what.call(i)
		ms.append((Time.get_ticks_usec() - t) / 1000.0)
	ms.sort()
	return "%.1f/%.1f" % [ms[REPS / 2], ms[-1]]
