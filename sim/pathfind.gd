extends RefCounted
## Deterministic A* on the tile grid (8 directions, no corner cutting). Pure: reads the World,
## never writes it. Works in coordinates relative to the start tile, so the east-west seam is
## just another column: neighbours are looked up through World.tile(), which wraps x.
## Bounded by MAX_EXPAND nodes (colonies are local), so a bad request stays cheap.
## Ties break on insertion order, so the same world + request always gives the same path.

const Defs = preload("res://sim/defs.gd")

const MAX_EXPAND := 6000
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]
const OFF := 32768

static var last_expanded := 0   # debug/bench
static var calls := 0           # debug/bench (simfix3): searches run, failed, nodes expanded, total usec
static var fails := 0
static var expanded_total := 0
static var usec_total := 0

## Path from start to any tile in goals ({tile key: true}), aiming the heuristic at aim.
## Returns an Array of tile keys REVERSED (next step last, so callers pop_back), [] if start is
## already a goal, or null if no path within the budget. The start tile itself may be blocked.
static func find(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int = MAX_EXPAND):
	var t0 := Time.get_ticks_usec()
	var out = _find(world, start, goals, aim, max_expand)
	calls += 1
	fails += int(out == null)
	expanded_total += last_expanded
	usec_total += Time.get_ticks_usec() - t0
	if diag and out == null:
		var t1 := Time.get_ticks_usec()
		fail_log.append([start, aim, goals.size(), max_expand, _flood_size(world, goals.keys(), 6001),
			_flood_size(world, [Defs.tkey(start.x, start.y)], 6001)])
		diag_usec += Time.get_ticks_usec() - t1
	return out

static var diag := false        # tests: log each failed search [start, aim, goals, budget, goal-side area, start-side area]
static var fail_log: Array = []
static var diag_usec := 0

static func _flood_size(world, keys: Array, cap: int) -> int:
	var seen := {}
	var open: Array = []
	for k in keys:
		seen[k] = true
		open.append(Defs.key_tile(k))
	var i := 0
	while i < open.size() and seen.size() < cap:
		var q: Vector2i = open[i]
		i += 1
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var k := Defs.tkey(q.x + d.x, q.y + d.y)
			if not seen.has(k) and world.passable(q.x + d.x, q.y + d.y):
				seen[k] = true
				open.append(Defs.key_tile(k))
	return seen.size()

static func _find(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int):
	last_expanded = 0
	if goals.is_empty():
		return null
	if goals.has(Defs.tkey(start.x, start.y)):
		return []
	var ax := Defs.wrap_dx(aim.x, start.x)
	var ay := aim.y - start.y
	var g := {}
	var parent := {}
	var closed := {}
	var heap: Array = []
	var seq_node := PackedInt64Array()
	var n0 := _node(0, 0)
	g[n0] = 0
	seq_node.append(n0)
	_push(heap, (_h(0, 0, ax, ay) << 24) | 0)
	var expanded := 0
	while not heap.is_empty():
		var key: int = _pop(heap)
		var node: int = seq_node[key & 0xffffff]
		if closed.has(node):
			continue
		closed[node] = true
		var dx := (node >> 16) - OFF
		var dy := (node & 0xffff) - OFF
		if goals.has(Defs.tkey(start.x + dx, start.y + dy)):
			last_expanded = expanded
			return _unwind(parent, node, n0, start)
		expanded += 1
		if expanded > max_expand:
			last_expanded = expanded
			return null
		var gc: int = g[node]
		for i in 8:
			var d: Vector2i = DIRS[i]
			var nx := dx + d.x
			var ny := dy + d.y
			var nn := _node(nx, ny)
			if closed.has(nn):
				continue
			if not world.passable(start.x + nx, start.y + ny):
				continue
			if i >= 4 and (not world.passable(start.x + nx, start.y + dy) or not world.passable(start.x + dx, start.y + ny)):
				continue
			var ng := gc + (14 if i >= 4 else 10)
			if g.has(nn) and g[nn] <= ng:
				continue
			g[nn] = ng
			parent[nn] = node
			seq_node.append(nn)
			_push(heap, ((ng + _h(nx, ny, ax, ay)) << 24) | (seq_node.size() - 1))
	last_expanded = expanded
	return null

static func _node(dx: int, dy: int) -> int:
	return ((dx + OFF) << 16) | (dy + OFF)

static func _h(x: int, y: int, ax: int, ay: int) -> int:
	var dx := absi(ax - x)
	var dy := absi(ay - y)
	return 10 * maxi(dx, dy) + 4 * mini(dx, dy)

static func _unwind(parent: Dictionary, node: int, n0: int, start: Vector2i) -> Array:
	var out: Array = []
	var n := node
	while n != n0:
		out.append(Defs.tkey(start.x + (n >> 16) - OFF, start.y + (n & 0xffff) - OFF))
		n = parent[n]
	return out   # goal first ... first step last

static func _push(heap: Array, v: int) -> void:
	heap.append(v)
	var i := heap.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if heap[p] <= v:
			break
		heap[i] = heap[p]
		i = p
	heap[i] = v

static func _pop(heap: Array) -> int:
	var top: int = heap[0]
	var last: int = heap.pop_back()
	var n := heap.size()
	if n == 0:
		return top
	var i := 0
	while true:
		var l := 2 * i + 1
		if l >= n:
			break
		var c := l
		if l + 1 < n and heap[l + 1] < heap[l]:
			c = l + 1
		if heap[c] >= last:
			break
		heap[i] = heap[c]
		i = c
	heap[i] = last
	return top
