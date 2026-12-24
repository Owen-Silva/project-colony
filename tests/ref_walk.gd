extends RefCounted
## Lane net-left: what outlives a dropped session or world (not a test file). A RefCounted that points at itself in a
## circle is never freed: it is lost memory for as long as the game runs, and its scripts are "still in use at exit".
##   var seen := Walk.all(root)   every script object reachable from root by its variables: [[path, WeakRef], ...]
##   ... drop root ...
##   Walk.alive(seen)             the ones still there, as "path (script) refs=n <- who among them points at it"

const CAP := 40000   # elements looked at per array / dictionary

static func _name(o: Object) -> String:
	var s = o.get_script()
	if s == null:
		return o.get_class()
	return String(s.resource_path).get_file() if String(s.resource_path) != "" else "inner class of " + o.get_class()

## [[label, object], ...] that o's variables point at (weak ones and resources are left out).
static func _out(o: Object) -> Array:
	var got: Array = []
	for d in o.get_property_list():
		if int(d.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			_put(o.get(d.name), String(d.name), got, 0)
	return got

static func _put(v, label: String, got: Array, deep: int) -> void:
	if v is Object:
		if is_instance_valid(v) and not v is Resource and not v is WeakRef and v.get_script() != null:
			got.append([label, v])
	elif v is Array and deep < 4:
		for i in mini(v.size(), CAP):
			if typeof(v[i]) >= TYPE_OBJECT and typeof(v[i]) <= TYPE_ARRAY:
				_put(v[i], "%s[%d]" % [label, i], got, deep + 1)
	elif v is Dictionary and deep < 4:
		var n := 0
		for k in v:
			n += 1
			if n > CAP:
				break
			if typeof(v[k]) >= TYPE_OBJECT and typeof(v[k]) <= TYPE_ARRAY:
				_put(v[k], "%s{%s}" % [label, str(k).left(20)], got, deep + 1)

static func all(root: Object, name := "root") -> Array:
	var out: Array = []
	var done := {}
	var todo: Array = [[name, root]]
	while not todo.is_empty():
		var e: Array = todo.pop_front()
		var o: Object = e[1]
		if done.has(o.get_instance_id()):
			continue
		done[o.get_instance_id()] = true
		out.append([String(e[0]), weakref(o)])
		for x in _out(o):
			if not done.has(x[1].get_instance_id()):
				todo.append(["%s.%s" % [e[0], x[0]], x[1]])
	return out

static func alive(seen: Array) -> Array:
	var left := {}   # instance id -> path
	for e in seen:
		var o = e[1].get_ref()
		if o != null:
			left[o.get_instance_id()] = String(e[0])
	var into := {}
	for id in left:
		for x in _out(instance_from_id(id)):
			var to: int = x[1].get_instance_id()
			if left.has(to):
				into[to] = into.get(to, []) + ["%s.%s" % [_name(instance_from_id(id)), x[0]]]
	var out: Array = []
	for id in left:
		var o: Object = instance_from_id(id)
		out.append("%s (%s) refs=%d <- %s" % [left[id], _name(o), o.get_reference_count() if o is RefCounted else -1,
			", ".join(into.get(id, []).slice(0, 6))])
	return out
