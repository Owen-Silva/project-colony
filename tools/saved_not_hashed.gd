extends SceneTree
## Lane net-small: what a save (and a join) carries that the state hash does not see, and what a load changes.
## Two players split without anyone noticing only through such a field, so run this after adding a saved one.
##   godot --headless --path . -s tools/saved_not_hashed.gd      env: SNH_WORLDS (town,charter,duo) SNH_STEPS (900)
## Lines:
##   SNH <world> load   <path>  <host> / <joiner>    right after a load the saved state differs ("order" = the same
##                                                   entries in another order, which matters where code walks them)
##   SNH <world> later  <path>  ...                  the same after SNH_STEPS ticks on both
##   SNH <world> unhashed <path>                     one value changed in the save, loaded and kept, hash unchanged
##   SNH <world> done   paths= unhashed= hash_same= ms=

const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")

class Quiet:
	func check(ok: bool, msg := "") -> void:
		if not ok:
			print("SNH setup problem: ", msg)

func _init() -> void:
	var names := OS.get_environment("SNH_WORLDS")
	var steps := maxi(1, int(OS.get_environment("SNH_STEPS"))) if OS.get_environment("SNH_STEPS") != "" else 900
	for w in (names if names != "" else "town,charter,duo").split(","):
		var s = world(w)
		if s == null:
			print("SNH %s no world" % w)
			continue
		_run(w, s, steps)
	quit(0)

static func world(w: String):
	var s = null
	if w == "town":
		s = load("res://tests/test_lockstep_det.gd")._town(4242)
		for i in 1200:
			s.step()
	elif w == "charter":
		s = load("res://tests/test_crew_wage.gd")._town(43, true)
		for i in 1600:
			s.step()
	elif w == "duo":
		var was: bool = Sim.citizens_new_worlds
		Sim.citizens_new_worlds = true
		s = load("res://tests/test_letters.gd")._duo(Quiet.new(), 4242)
		Sim.citizens_new_worlds = was
		if s != null:
			for i in 1600:
				s.step()
	return s

static func copy(s):
	var q = Sim.new()
	return q if SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "" else null

## The differences between two saved states, order of dictionaries included, as {path: "a / b"} (array places and
## number keys shown as #, so a column of values is one line).
static func differ(a, b, path := "", out := {}) -> Dictionary:
	if typeof(a) != typeof(b):
		out[path] = "%s / %s" % [_s(a), _s(b)]
	elif typeof(a) == TYPE_DICTIONARY:
		if a.keys() != b.keys():
			var ka: Array = a.keys()
			var kb: Array = b.keys()
			ka.sort_custom(func(x, y): return str(x) < str(y))
			kb.sort_custom(func(x, y): return str(x) < str(y))
			out[path + (" order" if ka == kb else " keys")] = "%s / %s" % [_s(a.keys()), _s(b.keys())]
		for k in a:
			if b.has(k):
				differ(a[k], b[k], path + "." + _key(k), out)
	elif typeof(a) == TYPE_ARRAY:
		if a.size() != b.size():
			out[path + " size"] = "%s / %s" % [_s(a), _s(b)]
		else:
			for i in a.size():
				differ(a[i], b[i], path + (".%d" % i if a.size() <= 12 else ".#"), out)
	elif a != b:
		out[path] = "%s / %s" % [_s(a), _s(b)]
	return out

static func _key(k) -> String:
	return "#" if str(k).is_valid_int() else str(k)

static func _s(v) -> String:
	return str(v).left(90)

func _run(w: String, s, steps: int) -> void:
	var t0 := Time.get_ticks_msec()
	var q = copy(s)
	var d := differ(s.to_dict(), q.to_dict())
	for p in d:
		print("SNH %s load %s  %s" % [w, p, d[p]])
	var saved: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict(), "", true))
	for i in steps:
		s.step()
		q.step()
	var same: bool = s.state_hash() == q.state_hash()
	d = differ(s.to_dict(), q.to_dict())
	for p in d:
		print("SNH %s later %s  %s" % [w, p, d[p]])
	# One value at a time: change it in the save, load, compare the hash.
	var spots := {}                          # path pattern -> up to 3 real paths
	_leaves(saved, "", [], spots)
	var base := _hash_of(saved)
	var base_again: Dictionary = JSON.parse_string(JSON.stringify(_loaded(saved).to_dict(), "", true))
	var n := 0
	for pat in spots:
		var at: Array = spots[pat]
		var missed := 0
		var kept := 0
		for real: Array in at:
			var m: Dictionary = saved.duplicate(true)
			if not _poke(m, real):
				continue
			var x = _loaded(m)
			if x.state_hash() != base:
				continue
			missed += 1
			var back: Dictionary = JSON.parse_string(JSON.stringify(x.to_dict(), "", true))
			if back != base_again:
				kept += 1
		if kept > 0:
			n += 1
			print("SNH %s unhashed %s  (%d of %d)" % [w, pat, kept, at.size()])
	print("SNH %s done paths=%d unhashed=%d hash_same=%s ms=%d" % [w, spots.size(), n, same, Time.get_ticks_msec() - t0])

func _loaded(d: Dictionary):
	var q = Sim.new()
	q.from_dict(d.duplicate(true))
	return q

func _hash_of(d: Dictionary) -> int:
	return _loaded(d).state_hash()

func _leaves(v, pat: String, real: Array, out: Dictionary) -> void:
	if typeof(v) == TYPE_DICTIONARY:
		for k in v:
			_leaves(v[k], pat + "." + _key(k), real + [k], out)
	elif typeof(v) == TYPE_ARRAY:
		var rows: bool = v.size() > 12 or v.all(func(e): return typeof(e) == TYPE_ARRAY or typeof(e) == TYPE_DICTIONARY)
		for i in v.size():
			_leaves(v[i], pat + (".#" if rows else ".%d" % i), real + [i], out)
	elif v != null:
		if not out.has(pat):
			out[pat] = []
		if out[pat].size() < 3:
			out[pat].append(real)

func _poke(d: Dictionary, real: Array) -> bool:
	var at = d
	for i in real.size() - 1:
		at = at[real[i]]
	var k = real[real.size() - 1]
	var v = at[k]
	match typeof(v):
		TYPE_BOOL:
			at[k] = not v
		TYPE_INT, TYPE_FLOAT:
			at[k] = v + 1
		TYPE_STRING:
			if v.is_valid_int():
				at[k] = str(int(v) + 1)
			elif v.length() >= 8:
				var m: int = v.length() / 2
				at[k] = v.left(m) + ("B" if v[m] != "B" else "C") + v.substr(m + 1)
			else:
				at[k] = v + "x"
		_:
			return false
	return true
