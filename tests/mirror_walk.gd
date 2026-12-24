extends RefCounted
## Lane mirror-audit: walks two worlds side by side by reflection and lists every value that is not the same: every
## script variable of every object reached from the two Sims, down through arrays, dictionaries, packed arrays and
## nested objects (each pair of objects once). A machine that has just loaded the host's save must hold what the host
## holds; a value that differs and is read by the rules parts the two games (tests/test_first_turn.gd has the proofs).
##
## One row per VARIABLE, not per place: "colony.gd:buildings[*].unreach" with a count, one full path and both values.
## Script static variables are shared by the two worlds of one process, so this cannot see them: statics() lists them,
## and tools/mirror_audit.gd compares two processes.

const MAX_TEXT := 60

var rows := {}                 # key -> {n, at, host, load}
var skip := {}                 # keys (or key prefixes ending in "*") that are not walked at all
var _pairs := {}               # host object id -> loaded object id
var _back := {}                # loaded object id -> host object id
var _todo: Array = []

## Everything that differs between the two: {key: {n, at, host, load}}.
static func diff(host: Object, loaded: Object, skip_keys: Array = []) -> Dictionary:
	var w = load("res://tests/mirror_walk.gd").new()
	for k in skip_keys:
		w.skip[k] = true
	w._pair(host, loaded, "sim", "sim")
	while not w._todo.is_empty():
		var j: Array = w._todo.pop_back()
		w._object(j[0], j[1], j[2])
	return w.rows

## Sets the two clocks a load leaves at 0 the way the machine that plays on holds them between two steps: known faults,
## repaired in the game by lane first-turn-2. A no-op once a load seats them itself.
static func seat(s) -> void:
	for p in s.players:
		if p.colony != null and p.colony.tick == 0:
			p.colony.tick = maxi(0, s.tick - 1)
	if s.army.now == 0:
		s.army.now = maxi(0, s.army.clock - 1)

func _row(key: String, at: String, h, l) -> void:
	if skip.has(key):
		return
	if rows.has(key):
		rows[key]["n"] += 1
		return
	rows[key] = {"n": 1, "at": at, "host": text(h), "load": text(l)}

static func text(v) -> String:
	if v is Object:
		return class_of(v) if is_instance_valid(v) else "<freed>"
	var kind := ""
	if v is Array or v is Dictionary or typeof(v) >= TYPE_PACKED_BYTE_ARRAY:
		kind = "%s(%d) " % [type_string(typeof(v)), v.size()]
		if v.size() > 400:
			return kind + "hash %d" % hash(v)
	elif v is float:
		kind = "float "
	elif v is String:
		kind = "'"
	return (kind + str(v)).left(MAX_TEXT).replace("\n", " ")

static func class_of(o: Object) -> String:
	var s: Script = o.get_script()
	if s == null:
		return o.get_class()
	return s.resource_path.get_file() if s.resource_path != "" else "inner:" + String(s.get_global_name())

## Two objects seen for the first time are walked later (no deep recursion). One that is paired with ANOTHER object
## than before is a row of its own: the two worlds do not share the same things.
func _pair(h, l, key: String, at: String) -> void:
	var hn: bool = h == null or not is_instance_valid(h)
	var ln: bool = l == null or not is_instance_valid(l)
	if hn and ln:
		return
	if hn or ln:
		_row(key + " (one side)", at, h if not hn else null, l if not ln else null)
		return
	if class_of(h) != class_of(l):
		_row(key + " (class)", at, h, l)
		return
	var hi: int = h.get_instance_id()
	var li: int = l.get_instance_id()
	if h is Script or hi == li:
		return
	if _pairs.has(hi) or _back.has(li):
		if _pairs.get(hi) != li:
			_row(key + " (shared)", at, h, l)
		return
	_pairs[hi] = li
	_back[li] = hi
	_todo.append([h, l, at])

func _object(h: Object, l: Object, at: String) -> void:
	if h is WeakRef:
		_pair(h.get_ref(), l.get_ref(), "WeakRef", at)
		return
	if h is RandomNumberGenerator:
		if h.state != l.state:
			_row("rng.state", at, h.state, l.state)
		return
	var cls := class_of(h)
	for p in h.get_property_list():
		if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var n := String(p["name"])
		var key := cls + ":" + n
		if not skip.has(key):
			_value(h.get(n), l.get(n), key, at + "." + n)

func _value(h, l, key: String, at: String) -> void:
	var th := typeof(h)
	var tl := typeof(l)
	if th == TYPE_OBJECT or tl == TYPE_OBJECT:
		if (th == TYPE_OBJECT or th == TYPE_NIL) and (tl == TYPE_OBJECT or tl == TYPE_NIL):
			_pair(h, l, key, at)
		else:
			_row(key + " (type)", at, h, l)
		return
	if th != tl:
		_row(key + " (type)", at, h, l)
		return
	if th == TYPE_CALLABLE or th == TYPE_SIGNAL or th == TYPE_RID:
		return
	if hash(h) == hash(l):
		if th != TYPE_ARRAY and th != TYPE_DICTIONARY:
			return
		if not _holds_objects(h):
			return
	if th == TYPE_DICTIONARY:
		_dict(h, l, key, at)
	elif th == TYPE_ARRAY:
		if h.size() != l.size():
			_row(key + " (size)", at, h, l)
		for i in mini(h.size(), l.size()):
			_value(h[i], l[i], key + "[*]", "%s[%d]" % [at, i])
	elif th >= TYPE_PACKED_BYTE_ARRAY:
		if h.size() != l.size():
			_row(key + " (size)", at, h, l)
			return
		var few: bool = h.size() <= 64      # a row with fixed fields: the field number is the variable
		for i in h.size():
			if h[i] != l[i]:
				_row(key + ("[%d]" % i if few else "[*]"), "%s[%d]" % [at, i], h[i], l[i])
	else:
		_row(key, at, h, l)

func _dict(h: Dictionary, l: Dictionary, key: String, at: String) -> void:
	var before := rows.size()
	var same := true
	for k in h:
		var named: bool = (k is String or k is StringName) and String(k).is_valid_identifier()
		var kk := key + ("." + String(k) if named else "[*]")
		var ka := "%s.%s" % [at, k] if named else "%s[%s]" % [at, k]
		if not l.has(k):
			same = false
			_row(kk + " (host only)", ka, h[k], null)
		else:
			_value(h[k], l[k], kk, ka)
	for k in l:
		if not h.has(k):
			same = false
			var named: bool = (k is String or k is StringName) and String(k).is_valid_identifier()
			_row(key + ("." + String(k) if named else "[*]") + " (load only)",
				"%s.%s" % [at, k] if named else "%s[%s]" % [at, k], null, l[k])
	if same and rows.size() == before and h.keys() != l.keys():
		_row(key + " (order)", at, h.keys(), l.keys())   # the same things, asked in another order

## Does an array or dictionary hold an object anywhere (then an equal hash proves nothing: walk it)?
static func _holds_objects(v, deep := 0) -> bool:
	if deep > 4:
		return true
	if v is Dictionary:
		v = v.values()
	var plain := 0
	for x in v:
		if x is Object:
			return true
		if (x is Array or x is Dictionary) and not x.is_empty() and _holds_objects(x, deep + 1):
			return true
		plain += 1
		if plain >= 64:                   # one kind of thing per container: the first few tell
			return false
	return false

## Every static variable of every script under res://sim: {"file.gd:name": [hash, text]}. Shared inside one process, so
## only two processes can be told apart by it (tools/mirror_audit.gd).
static func statics() -> Dictionary:
	var out := {}
	var dirs := ["res://sim"]
	while not dirs.is_empty():
		var d: String = dirs.pop_back()
		for s in DirAccess.get_directories_at(d):
			dirs.append(d + "/" + s)
		for f in DirAccess.get_files_at(d):
			if not f.ends_with(".gd"):
				continue
			var scr: Script = load(d + "/" + f)
			if scr == null:
				continue
			for p in scr.get_property_list():
				if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
					continue
				var v = scr.get(p["name"])
				out[f + ":" + String(p["name"])] = [0 if v is Object else hash(v), text(v)]
	return out

static func keys_text(d: Dictionary) -> String:
	var ks := d.keys()
	ks.sort()
	return ", ".join(PackedStringArray(ks))
