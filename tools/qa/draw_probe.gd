extends Node
## QA: what makes the first picture of another planet slow? The moment its ground shows, everything on the screen is
## hidden in the RenderingServer (the nodes themselves know nothing of it), then it comes back one group at a time and each
## group's first picture is timed. A group = the items drawn by one script with one shader and one texture filter.
## Prints "PROBE ..." lines: the time of an empty picture, then every group that took clearly longer than the one before.
## FLY_PROBE=1 for tools/qa/cloud_space_flight.sh.

const TM = preload("res://game/art/terrain_material.gd")

var main
var to := 0
var done := false
var _step := 0
var _items: Array = []                # [CanvasItem, depth]
var _shown := {}                      # RID -> true

func _init() -> void:
	process_priority = (1 << 30) + 1
	process_mode = Node.PROCESS_MODE_ALWAYS

func _process(_d: float) -> void:
	if done or (_step == 0 and (main.space_ui.here() != to or not main.world_root.visible)):
		return
	_items.clear()
	_collect(get_tree().root, 0)
	for e in _items:
		RenderingServer.canvas_item_set_visible(e[0].get_canvas_item(), false)
	_step += 1
	if _step == 3:                       # two pictures without them: what they draw is written down, nothing is drawn yet
		_reveal()
		done = true

func _collect(n: Node, depth: int) -> void:
	if n is CanvasItem and n.is_visible_in_tree():
		_items.append([n, depth])
	for c in n.get_children(true):
		_collect(c, depth + 1)

func _time() -> float:
	var t := Time.get_ticks_usec()
	RenderingServer.force_draw(false)
	return (Time.get_ticks_usec() - t) / 1000.0

func _script_of(n: Node) -> String:
	while n != null:
		var s = n.get_script()
		if s != null:
			return String(s.resource_path).get_file() if s.resource_path != "" else "inner " + _script_of(n.get_parent())
		n = n.get_parent()
	return "?"

func _shader_of(ci: CanvasItem) -> String:
	var n: Node = ci
	while n is CanvasItem and n.use_parent_material and n.get_parent() is CanvasItem:
		n = n.get_parent()
	var m = (n as CanvasItem).material if n is CanvasItem else null
	if not m is ShaderMaterial:
		return "none" if m == null else m.get_class()
	for k in TM._variants:
		if TM._variants[k] == m.shader:
			return "terrain variant %d" % k
	return String(m.shader.resource_path).get_file()

func _filter_of(ci: CanvasItem) -> int:
	var n: Node = ci
	while n is CanvasItem:
		if n.texture_filter != CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			return n.texture_filter
		n = n.get_parent()
	return 0

func _show(ci: CanvasItem) -> void:
	var n: Node = ci
	while n != null:                     # an item is only drawn when those above it are
		if n is CanvasItem and not _shown.has(n.get_canvas_item()):
			_shown[n.get_canvas_item()] = true
			RenderingServer.canvas_item_set_visible(n.get_canvas_item(), true)
		n = n.get_parent()

func _reveal() -> void:
	var groups := {}                     # key -> [items], in the order of the first one's depth
	_items.sort_custom(func(a, b): return a[1] < b[1])
	for e in _items:
		var ci: CanvasItem = e[0]
		var key := "%s, %s, shader %s, filter %d" % [_script_of(ci), ci.get_class(), _shader_of(ci), _filter_of(ci)]
		if not groups.has(key):
			groups[key] = []
		groups[key].append(ci)
	print("PROBE planet %d, zoom %s, %d items in %d groups, ground at home %s, here %s" % [to, main.zoom, _items.size(), groups.size(),
		TM._variants.keys(), _shader_of(main.chunks._live.values()[0]) if not main.chunks._live.is_empty() else "no square"])
	_time()
	var was := minf(_time(), _time())
	print("PROBE the empty picture: %.1f ms" % was)
	var sum := 0.0
	for key in groups:
		for ci in groups[key]:
			_show(ci)
		var first := _time()
		var again := _time()
		if first - again > 8.0:
			sum += first - again
			print("PROBE first %.1f ms, again %.1f ms: %s (%d items)" % [first, again, key, groups[key].size()])
	print("PROBE all of it: %.1f ms, the first times cost %.1f ms more" % [_time(), sum])
