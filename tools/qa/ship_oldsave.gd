extends SceneTree
## Lane space-test: a game with a ship on its way (the hero and two people, 40 ticks from a planet nobody has set foot on),
## saved by an older space build with that build's own test town, loaded and played on in this one. Run by cloud_ship_oldsave.sh.
##   -- --make=FILE            writes the save
##   -- --play=FILE [--days=2] it loads, the ship lands, and saved and loaded again on the way it ends in the same hash

const Save = preload("res://sim/save_system.gd")
const Universe = preload("res://sim/space/universe.gd")
const Ahead = preload("res://tests/test_space_ahead.gd")
const F = preload("res://tests/test_space_flights.gd")
const DAY := 18000

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _initialize() -> void:
	if _arg("make", "") != "":
		var g: Array = Ahead._under_way()
		var f := FileAccess.open(_arg("make", ""), FileAccess.WRITE)
		f.store_string(g[0])
		f.close()
		print("SHIPSAVE made %d bytes, to planet %d" % [String(g[0]).length(), int(g[1])])
		quit()
		return
	var text := FileAccess.get_file_as_string(_arg("play", ""))
	var a = Universe.new()
	var err: String = Save.from_json(text, a)
	if text == "" or err != "" or a.fleet.rows.is_empty():
		print("SHIPSAVE end BAD load '%s' (%d bytes)" % [err, text.length()])
		quit(1)
		return
	var to: int = a.target()
	var ticks := clampi(int(_arg("days", "2")), 1, 10) * DAY
	print("SHIPSAVE loaded ships=%d landed=%d hash=%s" % [a.fleet.rows.size(), int(a.bodies.has(to)), str(F._hash(a))])
	var b = Universe.new()
	Save.from_json(text, b)
	for i in ticks:
		a.step()
		if i == 20 or i == ticks / 2:            # still on its way, and long after the landing
			var again := Save.to_json(b, 1)
			b = Universe.new()
			err += Save.from_json(again, b)
		b.step()
		if i == 60 or (i + 1) % DAY == 0:
			print("SHIPSAVE step=%d landed=%d there=%d hash=%s" % [i + 1, int(a.bodies.has(to)),
				a.population(0, to) if a.bodies.has(to) else 0, str(F._hash(a))])
	var same: bool = F._hash(a) == F._hash(b)
	print("SHIPSAVE end %s landed=%d same_hash=%d '%s'" % ["OK" if err == "" and same and a.bodies.has(to) else "BAD",
		int(a.bodies.has(to)), int(same), err])
	quit()
