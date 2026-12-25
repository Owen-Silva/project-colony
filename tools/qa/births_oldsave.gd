extends SceneTree
## Lane births: a chartered town saved by an older build (bricks_town.gd --save=FILE there) loaded in this one and played
## for --days=N. Then once more, saved and loaded again half way: both ways must end in the same HASH.
## godot --headless --path . -s tools/qa/births_oldsave.gd -- --file=/tmp/old.json [--days=4] [--least=1]     least = weddings wanted in those days

const Sim = preload("res://sim/sim.gd")
const Save = preload("res://sim/save_system.gd")
const Charter = preload("res://sim/charter.gd")
const DAY := 18000

func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.substr(name.length() + 3)
	return def

func _row(what: String, s) -> void:
	var st: Dictionary = s.colony.cit._stats
	print("OLDSAVE %s day=%.1f charter=%d people=%d weddings=%d moved=%d grown=%d hash=%d" % [what, float(s.tick) / DAY,
		int(Charter.chartered(s.colony)), s.colony.population(), int(st.get("weddings", 0)), int(st.get("moved_out", 0)),
		int(st.get("homes_grown", 0)), s.state_hash()])

func _initialize() -> void:
	var text := FileAccess.get_file_as_string(_arg("file", ""))
	var ticks := clampi(int(_arg("days", "4")), 1, 20) * DAY
	var a = Sim.new()
	var err: String = Save.from_json(text, a)
	if text == "" or err != "":
		print("OLDSAVE end BAD load '%s' (%d bytes)" % [err, text.length()])
		quit(1)
		return
	_row("loaded", a)
	var wed0 := int(a.colony.cit._stats.get("weddings", 0))
	var chartered: bool = Charter.chartered(a.colony)
	for i in ticks:
		a.step()
		if (i + 1) % DAY == 0:
			_row("straight", a)
	var b = Sim.new()
	Save.from_json(text, b)
	for i in ticks:
		if i == ticks / 2 + 777:
			var again := Save.to_json(b, 1)
			b = Sim.new()
			err = Save.from_json(again, b)
		b.step()
	_row("reloaded", b)
	var wed := int(a.colony.cit._stats.get("weddings", 0)) - wed0
	var ok: bool = err == "" and chartered and wed >= int(_arg("least", "1")) and a.state_hash() == b.state_hash()
	print("OLDSAVE end %s chartered=%d weddings_since=%d least=%s same_hash=%d '%s'" % ["OK" if ok else "BAD", int(chartered), wed, _arg("least", "1"),
		int(a.state_hash() == b.state_hash()), err])
	quit()
