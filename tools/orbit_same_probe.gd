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
## What a planet asleep remembers since there are ships in orbit (whose town is still new and safe, who has a pact): kept and
## hashed on purpose (04477f386, d3ab644ad), so it is left out here and said in the KEPT lines. All else must be the same.
const SINCE := ["new", "pact"]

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
			var kept := _hide(u)
			var d: Dictionary = u.to_dict()
			for e: Array in d.get("space", {}).get("naps", []):
				for k: String in SINCE:
					e[1].erase(k)
			print("SAME %s %d v%d %s save=%d" % [nm, i, SaveSystem.save_version_for(u), F._hash(u), hash(JSON.stringify(d))])
			_show(u, kept)
		if i == ticks / 2:                    # and through a save half way
			var got := R._reload(u)
			u = got[1]
			var kept := _hide(u)
			print("SAME %s reloaded '%s' %s" % [nm, got[0], F._hash(u)])
			_show(u, kept)
		u.step()

## Empties what older trees do not know in every planet asleep, and hands it back for _show().
func _hide(u) -> Array:
	var kept: Array = []
	for id: int in u.naps:
		for k: String in SINCE:
			if u.naps[id].has(k):
				kept.append([id, k, u.naps[id][k]])
				u.naps[id][k] = []
	return kept

func _show(u, kept: Array) -> void:
	for e: Array in kept:
		u.naps[e[0]][e[1]] = e[2]
		if not e[2].is_empty() and not _said.has(str(e)):
			_said[str(e)] = true
			print("KEPT planet %d asleep: %s %s" % e)

var _said := {}
