extends SceneTree
## Tower district: a city that never paints one is saved, loaded and hashed as before. This file uses only APIs that
## exist at v0.2.10, so tools/cloud_district_carry.sh copies it into older trees and runs it in each.
##   godot --headless --path . -s tools/district_carry.gd -- --mode=make --out=<file>
##       a chartered citizens town, played for two days, saved to <file>
##   ... --mode=carry --in=<file> --out=<file> [--ticks=9000]
##       loads the save, writes the loaded world to <out>.0, plays on and writes it to <out>.1
##   ... --mode=duo --in=<file>
##       (this tree only) two clients load the save and paint in the same order; a third joins from a later save

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Charter = preload("res://sim/charter.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")

func _initialize() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			o[kv[0]] = kv[1]
	match String(o.get("mode", "")):
		"make":
			_make(String(o.out))
		"carry":
			_carry(String(o["in"]), String(o.out), int(o.get("ticks", "9000")))
		"duo":
			_duo(String(o["in"]))
	quit(0)

func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _load(path: String):
	var s = Sim.new()
	var why: String = SaveSystem.from_json(FileAccess.get_file_as_string(path), s)
	if why != "":
		print("CARRY FAIL load %s: %s" % [path, why])
		return null
	return s

func _line(s) -> String:
	return "tick=%d sim=%d econ=%d firms=%d pop=%d" % [s.tick, s.state_hash(), s.colony.econ.state_hash(),
		s.colony.econ.firms.n, s.colony.agents.size()]

func _make(path: String) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new()
	s.new_game(424242)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	var c = s.colony
	if not Charter.hall_done(c):
		c.tech.unlock("civics")
		var hp: Vector2i = Sandbox._spot(s, Charter.KIND, c.home)
		var hid: int = c.place_checked(Charter.KIND, hp.x, hp.y)
		if hid != 0:
			c.debug_complete(hid)
	while s.tick < Defs.DAY_TICKS / 2 or s.tick % 750 != 5:
		s.step()
	var why: String = Sandbox.charter(s)
	for i in 2 * Defs.DAY_TICKS:
		s.step()
	_write(path, SaveSystem.to_json(s, 1))
	print("CARRY make charter='%s' chartered=%s %s" % [why, Charter.chartered(c), _line(s)])

func _carry(from: String, path: String, ticks: int) -> void:
	var s = _load(from)
	if s == null:
		return
	_write(path + ".0", JSON.stringify(s.to_dict()))
	print("CARRY loaded %s" % _line(s))
	for i in ticks:
		s.step()
	_write(path + ".1", JSON.stringify(s.to_dict()))
	print("CARRY played %s" % _line(s))

func _duo(from: String) -> void:
	var a = _load(from)
	var b = _load(from)
	if a == null or b == null:
		return
	for s in [a, b]:
		s.colony.tech.unlock_all(true)
		s.colony.tech.unlock("skyscrapers")
	var h: Vector2i = a.colony.home
	var bad := 0
	var same := 0
	var third = null
	for i in 3000:
		if i % 300 == 10:
			var k := i / 300
			for s in [a, b, third]:
				if s != null:
					s.enqueue({"type": "econ_district_paint", "tick": s.tick, "x": h.x - 12 + k, "y": h.y - 9,
						"x2": h.x + 9, "y2": h.y + 12 - k, "on": k % 3 != 2})
		a.step()
		b.step()
		if third != null:
			third.step()
		if i == 1500:
			third = Sim.new()
			SaveSystem.from_json(SaveSystem.to_json(a, 1), third)
		if i % 50 == 0:
			if a.state_hash() == b.state_hash() and a.colony.econ.state_hash() == b.colony.econ.state_hash() and (
					third == null or a.colony.econ.state_hash() == third.colony.econ.state_hash()):
				same += 1
			else:
				bad += 1
	var tiles: int = a.colony.econ.zoning._district.size()
	print("CARRY duo %s same=%d different=%d tiles=%d %s" % ["ok" if bad == 0 and tiles > 0 else "FAIL", same, bad, tiles, _line(a)])
