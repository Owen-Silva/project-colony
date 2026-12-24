extends SceneTree
## Lane orbit-0: a game without ships in orbit must stay the game it was. Plays the same scripted games for --ticks steps and
## prints every hash and save on the way, so two trees (or two systems) can be compared line by line. It runs on older trees
## too: names nothing they lack. --write=<file> leaves a save with a ship in orbit, --read=<file> says what this build
## makes of one. Runner: tools/qa/cloud_orbit_same.sh
const SaveSystem = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const F = preload("res://tests/test_space_flights.gd")
const R = preload("res://tests/test_space_rest.gd")
const EVERY := 500

func _initialize() -> void:
	var ticks := 20000
	for a in OS.get_cmdline_user_args():
		var kv := String(a).trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"ticks": ticks = int(kv[1])
			"write":
				var g := R._away()
				var u = g[0]
				var r: Dictionary = u.fleet.ship(u.fleet.add(0, 0, 0, u.tick))
				r.to = g[1]
				r.ph = 5   # Ships.Ph.ORBIT
				var f := FileAccess.open(kv[1], FileAccess.WRITE)
				f.store_string(SaveSystem.to_json(u, 1))
				print("WROTE version %d" % SaveSystem.save_version_for(u))
				quit()
				return
			"read":
				print("READ '%s'" % SaveSystem.from_json(FileAccess.get_file_as_string(kv[1]), Universe.new()))
				quit()
				return
	_play("home", F._game()[0], ticks)        # nobody has flown
	_play("sleep", R._away()[0], ticks)       # a town on another planet, asleep
	_play("away", R._away(true)[0], ticks)    # a hero there: two planets awake
	print("ORBITSAME END")
	quit()

func _play(nm: String, u, ticks: int) -> void:
	for i in ticks + 1:
		if i % EVERY == 0:
			print("SAME %s %d v%d %s save=%d" % [nm, i, SaveSystem.save_version_for(u), F._hash(u), hash(JSON.stringify(u.to_dict()))])
		if i == ticks / 2:                    # and through a save half way
			var got := R._reload(u)
			u = got[1]
			print("SAME %s reloaded '%s' %s" % [nm, got[0], F._hash(u)])
		u.step()
