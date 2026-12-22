extends SceneTree
## Lane sun-l7, sunqa check 4: the old fixture save (before the sun and the weather) loaded and played for --ticks=N;
## prints "SUNOLD <tick> <hash>" every 50 ticks and the state of the flags. The same script runs on an older commit
## and the two lists are compared (tools/qa/cloud_sunqa.sh). <godot> --headless --path . -s tools/qa/sunqa_old.gd

const Sim = preload("res://sim/sim.gd")
const Save = preload("res://sim/save_system.gd")

func _initialize() -> void:
	var s = Sim.new()
	var err: String = Save.from_json(FileAccess.get_file_as_string("res://tests/fixtures/charter_pre_save_3fd5885.json"), s)
	print("SUNOLDINFO load '%s' sun %s weather %s" % [err, s.get("sun_on"), s.get("weather_on")])
	for i in 1201:
		if i % 50 == 0:
			print("SUNOLD %d %d pop %d" % [s.tick, s.state_hash(), s.colony.population()])
		s.step()
	quit()
