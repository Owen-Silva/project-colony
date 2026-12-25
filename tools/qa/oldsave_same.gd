extends SceneTree
## What does loading an older build's save change in it? Loads it, writes it again at once and prints every place that differs.
##   godot --headless --path . -s tools/qa/oldsave_same.gd -- --file=/tmp/town.json
## Lines: SAMESAVE <place> <in the save> -> <now>; the last one: SAMESAVE end <how many places>. Run by cloud_oldsave_control.sh.

const Sim = preload("res://sim/sim.gd")
const Save = preload("res://sim/save_system.gd")
var n := 0

func _initialize() -> void:
	var file := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--file="):
			file = a.substr(7)
	var text := FileAccess.get_file_as_string(file)
	var s = Sim.new()
	var err: String = Save.from_json(text, s)
	if err != "":
		print("SAMESAVE end BAD load '%s'" % err)
		quit(1)
		return
	var was: Dictionary = JSON.parse_string(text)
	var now: Dictionary = JSON.parse_string(Save.to_json(s, 1))
	_walk("sim", was.sim, now.sim)
	print("SAMESAVE end %d places, hash=%d" % [n, s.state_hash()])
	quit()

func _walk(at: String, a, b) -> void:
	if typeof(a) == TYPE_DICTIONARY and typeof(b) == TYPE_DICTIONARY:
		var keys: Array = a.keys()
		for k in b:
			if not a.has(k):
				keys.append(k)
		keys.sort()
		for k in keys:
			if not a.has(k):
				_say(at + "." + str(k), "(not there)", b[k])
			elif not b.has(k):
				_say(at + "." + str(k), a[k], "(gone)")
			else:
				_walk(at + "." + str(k), a[k], b[k])
	elif typeof(a) == TYPE_ARRAY and typeof(b) == TYPE_ARRAY and a.size() == b.size():
		for i in a.size():
			_walk("%s[%d]" % [at, i], a[i], b[i])
	elif typeof(a) != typeof(b) or a != b:
		_say(at, a, b)

func _say(at: String, a, b) -> void:
	n += 1
	if n <= 60:
		print("SAMESAVE %s %s -> %s" % [at, str(a).left(90), str(b).left(90)])
