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

## simfix3: the same A* (same expansion order, same paths) on flat arrays over a WIN x WIN window around the start,
## with each tile's passability looked up once per search. A search still open after ORACLE_AT expansions asks
## `connected` (chunk components, cached) whether any goal is on the start's open ground at all; if not, it stops.
## Before, a search for a goal across a river or in a closed pocket always expanded the full 6000-node budget:
## 60-240 ms on the cloud runner (QA-2's 167 ms step on seed 11; a quarry across a river on seeds 7 and 14, retried
## every UNREACH_RETRY_TICKS). A search that reaches the window's edge first falls back to the dictionary version
## below (identical result).
## Rule (deterministic, a pure function of the world, whatever the cache holds): the search stays inside the chunks
## of the start and goals plus one chunk all round (`_region`): a detour that would leave them (32-63 tiles past
## the start and goals) counts as no way (seed 11: a 202-tile walk round a river to a tile 8 tiles away), and the
## component check answers exactly that question.
const WIN := 320
const HALF := 160
const ORACLE_AT := 256
static var _gen := 0
static var _seen := PackedInt32Array()     # == _gen: _g/_par valid this search
static var _closed := PackedInt32Array()   # == _gen: expanded
static var _pseen := PackedInt32Array()    # == _gen: _pval cached
static var _pval := PackedByteArray()      # 1 passable, 0 not
static var _goal := PackedInt32Array()     # == _gen: a goal tile
static var _g := PackedInt32Array()
static var _par := PackedInt32Array()
static var proved := 0                     # debug/bench: searches the component check ended early
static var oracle_usec := 0                # debug/bench: time in connected

static func _find(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int):
	last_expanded = 0
	if goals.is_empty():
		return null
	if goals.has(Defs.tkey(start.x, start.y)):
		return []
	_warm(world, start)
	var out = _find_win(world, start, goals, aim, max_expand)
	if out is bool:
		return _find_dict(world, start, goals, aim, max_expand)
	return out

static func _find_win(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int):
	var n2 := WIN * WIN
	if _seen.size() != n2 or _gen >= 1 << 30:
		# Packed arrays copy on assignment: resize each static by name.
		_seen.resize(n2)
		_seen.fill(0)
		_closed.resize(n2)
		_closed.fill(0)
		_pseen.resize(n2)
		_pseen.fill(0)
		_goal.resize(n2)
		_goal.fill(0)
		_g.resize(n2)
		_par.resize(n2)
		_pval.resize(n2)
		_gen = 0
	_gen += 1
	var gen := _gen
	var sx := start.x
	var sy := start.y
	# The check's area (`_region`) in window coordinates. The search stays inside it, so "no open ground joins them
	# in the area" and "no path" agree exactly, whatever the label cache holds. Too big or past the window: no area,
	# the plain search.
	var n := Defs.CHUNK_SIZE
	var sxm := posmod(sx, Defs.WORLD_W)
	var scy := floori(float(sy) / n)
	var reg := _region(start, goals)
	var rx0 := (sxm / n + reg.position.x) * n - sxm + HALF
	var rx1 := (sxm / n + reg.end.x) * n - 1 - sxm + HALF
	var ry0 := (scy + reg.position.y) * n - sy + HALF
	var ry1 := (scy + reg.end.y) * n - 1 - sy + HALF
	var boxed := reg.size.x > 0 and rx0 >= 1 and rx1 <= WIN - 2 and ry0 >= 1 and ry1 <= WIN - 2
	var any_open := false
	for k: int in goals:
		var gt := Defs.key_tile(k)
		var gx := Defs.wrap_dx(gt.x, sx) + HALF
		var gy := gt.y - sy + HALF
		if gx < 0 or gx >= WIN or gy < 0 or gy >= WIN:
			return false                # a goal outside the window: the dictionary search
		var gi := gy * WIN + gx
		_goal[gi] = gen
		any_open = any_open or world.passable(gt.x, gt.y)
	if not any_open:
		return null                     # every goal is closed ground: A* never steps on one
	var ax := Defs.wrap_dx(aim.x, sx)
	var ay := aim.y - sy
	var heap: Array = []
	var seq_node := PackedInt32Array()
	var i0 := HALF * WIN + HALF
	_seen[i0] = gen
	_g[i0] = 0
	seq_node.append(i0)
	_push(heap, (_h(0, 0, ax, ay) << 24) | 0)
	var expanded := 0
	while not heap.is_empty():
		var key: int = _pop(heap)
		var node: int = seq_node[key & 0xffffff]
		if _closed[node] == gen:
			continue
		_closed[node] = gen
		if _goal[node] == gen:
			last_expanded = expanded
			return _unwind_win(node, i0, start)
		expanded += 1
		if expanded > max_expand:
			last_expanded = expanded
			return null
		if expanded == ORACLE_AT and boxed:
			var t0 := Time.get_ticks_usec()
			var c := connected(world, start, goals)
			oracle_usec += Time.get_ticks_usec() - t0
			if c == 0:
				last_expanded = expanded
				proved += 1
				return null
		var cx := node % WIN
		var cy := node / WIN
		if cx < 1 or cx >= WIN - 1 or cy < 1 or cy >= WIN - 1:
			return false                # the search reached the window's edge
		var gc: int = _g[node]
		# Neighbours' passability, once per search per tile.
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var ni := node + oy * WIN + ox
				if _pseen[ni] != gen:
					_pseen[ni] = gen
					var wx := cx + ox
					var wy := cy + oy
					if boxed and (wx < rx0 or wx > rx1 or wy < ry0 or wy > ry1):
						_pval[ni] = 0
					else:
						_pval[ni] = 1 if world.passable(sx + wx - HALF, sy + wy - HALF) else 0
		for i in 8:
			var d: Vector2i = DIRS[i]
			var nn := node + d.y * WIN + d.x
			if _closed[nn] == gen or _pval[nn] == 0:
				continue
			if i >= 4 and (_pval[node + d.x] == 0 or _pval[node + d.y * WIN] == 0):
				continue
			var ng := gc + (14 if i >= 4 else 10)
			if _seen[nn] == gen and _g[nn] <= ng:
				continue
			_seen[nn] = gen
			_g[nn] = ng
			_par[nn] = node
			seq_node.append(nn)
			_push(heap, ((ng + _h(cx + d.x - HALF, cy + d.y - HALF, ax, ay)) << 24) | (seq_node.size() - 1))
	last_expanded = expanded
	return null

static func _unwind_win(node: int, i0: int, start: Vector2i) -> Array:
	var out: Array = []
	var n := node
	while n != i0:
		out.append(Defs.tkey(start.x + n % WIN - HALF, start.y + n / WIN - HALF))
		n = _par[n]
	return out

# --- Chunk components (simfix3): is there open ground from the start to a goal at all? -----------------------
## Each chunk's open tiles (passable terrain, no building) get 4-way component labels (= the 8-way moves without
## corner cutting), cached with the chunk bytes and building tiles they were made from: any change to either
## relabels that chunk (exact; caching only saves time). Components join across chunk borders.

const ORACLE_RC := 3                 # warm-up: chunks around the start's chunk kept labelled ahead of need
const REGION_MARGIN := 1             # the check's area: chunks of start and goals + this margin (see _region)
const REGION_MAX := 7                # ... at most this many chunks wide or tall, else no check
const WARM_PER_FIND := 1             # stale chunks near the start relabelled ahead of need per search (time only)
static var _ow := 0                  # world instance the caches belong to
static var _lab := {}                # chunk key -> PackedInt32Array labels (0 closed, 1..n components)
static var _snap := {}               # chunk key -> PackedByteArray the labels were made from
static var _sblk := {}               # chunk key -> PackedInt32Array building tiles (local index) they were made with
static var _ser := {}                # chunk key -> relabel serial
static var _serial := 0
static var _edges := {}              # chunk key * 2 + side (0 east, 1 south) -> [serial a, serial b, Array of [la, lb]]
static var _bsig := -1
static var _blk := {}                # chunk key -> PackedInt32Array building tiles (local index, sorted)
static var _warm_i := 0
static var _warm_calls := 0
const WARM_EVERY := 8           # one warm-up look per this many searches
static var relabels := 0             # debug/bench
const LAB_MAX := 1024                # labelled chunks kept (~5 KB each)
const _EMPTY_I := []

static func _sync(world) -> void:
	_sync_world(world)
	var bl: Dictionary = world.blocked
	var sig := bl.size()
	for k: int in bl:
		sig = (sig * 1000003 + k) & 0xffffffffffff
	if sig == _bsig:
		return
	_bsig = sig
	var by := {}
	for k: int in bl:
		var ck := World_chunk_of(k)
		if not by.has(ck):
			by[ck] = PackedInt32Array()
		var a: PackedInt32Array = by[ck]
		a.append(World_local(k))
		by[ck] = a
	for ck in by:
		var a: PackedInt32Array = by[ck]
		a.sort()
		by[ck] = a
	_blk = by

static func _sync_world(world) -> void:
	var id: int = world.get_instance_id()
	if id != _ow or _lab.size() >= LAB_MAX:   # (time only: a long game's far-flung chunks, herd checks by the hero)
		_ow = id
		_lab.clear()
		_snap.clear()
		_sblk.clear()
		_ser.clear()
		_edges.clear()
		_blk.clear()
		_bsig = -1

static func World_chunk_of(tk: int) -> int:
	var n := Defs.CHUNK_SIZE
	return ((tk / Defs.WORLD_W) / n) * Defs.WORLD_WIDTH_CHUNKS + (tk % Defs.WORLD_W) / n

static func World_local(tk: int) -> int:
	var n := Defs.CHUNK_SIZE
	return ((tk / Defs.WORLD_W) % n) * n + (tk % Defs.WORLD_W) % n

static func _ckey(cx: int, cy: int) -> int:
	return cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)

## Labels of chunk (cx, cy), relabelled if its tiles or buildings changed; [] above/below the world (closed).
static func _labels(world, cx: int, cy: int):
	if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
		return _EMPTY_I
	var ck := _ckey(cx, cy)
	var bytes: PackedByteArray = world.get_chunk(cx, cy)
	var bl: PackedInt32Array = _blk.get(ck, PackedInt32Array())
	if _lab.has(ck) and _snap[ck] == bytes and _sblk[ck] == bl:
		return _lab[ck]
	var n := Defs.CHUNK_SIZE
	var lab := PackedInt32Array()
	lab.resize(n * n)
	for i in n * n:
		lab[i] = -1 if Defs.PASSABLE[bytes[i]] else 0
	for i in bl:
		lab[i] = 0
	var m := 0
	var stack := PackedInt32Array()
	for i in n * n:
		if lab[i] != -1:
			continue
		m += 1
		lab[i] = m
		stack.append(i)
		while not stack.is_empty():
			var q: int = stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var qx := q % n
			if qx > 0 and lab[q - 1] == -1:
				lab[q - 1] = m
				stack.append(q - 1)
			if qx < n - 1 and lab[q + 1] == -1:
				lab[q + 1] = m
				stack.append(q + 1)
			if q >= n and lab[q - n] == -1:
				lab[q - n] = m
				stack.append(q - n)
			if q < n * n - n and lab[q + n] == -1:
				lab[q + n] = m
				stack.append(q + n)
	_serial += 1
	_lab[ck] = lab
	_snap[ck] = bytes.duplicate()     # the world edits its chunk arrays in place: keep our own copy
	_sblk[ck] = bl
	_ser[ck] = _serial
	relabels += 1
	return lab

## Component pairs joined across the east (side 0) or south (side 1) border of chunk (cx, cy).
static func _border(world, cx: int, cy: int, side: int) -> Array:
	var la = _labels(world, cx, cy)
	var lb = _labels(world, cx + 1, cy) if side == 0 else _labels(world, cx, cy + 1)
	if la.is_empty() or lb.is_empty():
		return _EMPTY_I
	var ka := _ckey(cx, cy)
	var kb := _ckey(cx + 1, cy) if side == 0 else _ckey(cx, cy + 1)
	var ek := ka * 2 + side
	var e = _edges.get(ek)
	if e != null and e[0] == _ser[ka] and e[1] == _ser[kb]:
		return e[2]
	var n := Defs.CHUNK_SIZE
	var seen := {}
	var pairs: Array = []
	for j in n:
		var a: int = la[j * n + n - 1] if side == 0 else la[(n - 1) * n + j]
		var b: int = lb[j * n] if side == 0 else lb[j]
		if a > 0 and b > 0 and not seen.has(a * 4096 + b):
			seen[a * 4096 + b] = true
			pairs.append([a, b])
	_edges[ek] = [_ser[ka], _ser[kb], pairs]
	return pairs

## 1: some goal is on open ground joined to the start inside the chunks around it; 0: none is; -1: a goal lies
## outside those chunks (no answer: the search goes on).
## The check's area for a request, in chunks relative to the start's chunk: the chunks holding the start and the
## goals, plus REGION_MARGIN chunks all round (32-63 tiles past them). Empty if wider or taller than REGION_MAX.
static func _region(start: Vector2i, goals: Dictionary) -> Rect2i:
	var n := Defs.CHUNK_SIZE
	var scx := posmod(start.x, Defs.WORLD_W) / n
	var scy := floori(float(start.y) / n)
	var x0 := 0
	var x1 := 0
	var y0 := 0
	var y1 := 0
	for k: int in goals:
		var t := Defs.key_tile(k)
		var dcx := _wrap_c(t.x / n - scx)
		var dcy: int = floori(float(t.y) / n) - scy
		x0 = mini(x0, dcx)
		x1 = maxi(x1, dcx)
		y0 = mini(y0, dcy)
		y1 = maxi(y1, dcy)
	x0 -= REGION_MARGIN
	y0 -= REGION_MARGIN
	x1 += REGION_MARGIN
	y1 += REGION_MARGIN
	if x1 - x0 + 1 > REGION_MAX or y1 - y0 + 1 > REGION_MAX:
		return Rect2i()
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)

static func connected(world, start: Vector2i, goals: Dictionary) -> int:
	var reg := _region(start, goals)
	if reg.size.x == 0:
		return -1
	_sync(world)
	var n := Defs.CHUNK_SIZE
	var scx := posmod(start.x, Defs.WORLD_W) / n
	var scy := floori(float(start.y) / n)
	var want := {}                     # node (chunk dx, chunk dy, label) as int -> true
	for k: int in goals:
		var t := Defs.key_tile(k)
		var dcx := _wrap_c(t.x / n - scx)
		var dcy: int = floori(float(t.y) / n) - scy
		var lab = _labels(world, scx + dcx, scy + dcy)
		if lab.is_empty():
			continue
		var l: int = lab[(t.y % n) * n + t.x % n]
		if l > 0:
			want[_cnode(dcx, dcy, l)] = true
	if want.is_empty():
		return 0
	var open: Array = []
	var seen := {}
	for d: Vector2i in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var x := posmod(start.x + d.x, Defs.WORLD_W)
		var y := start.y + d.y
		if y < 0 or y >= Defs.WORLD_H:
			continue
		var dcx := _wrap_c(x / n - scx)
		var dcy := y / n - scy
		var lab = _labels(world, scx + dcx, scy + dcy)
		if lab.is_empty():
			continue
		var l: int = lab[(y % n) * n + x % n]
		if l > 0 and not seen.has(_cnode(dcx, dcy, l)):
			seen[_cnode(dcx, dcy, l)] = true
			open.append(Vector3i(dcx, dcy, l))
	var i := 0
	while i < open.size():
		var v: Vector3i = open[i]
		i += 1
		if want.has(_cnode(v.x, v.y, v.z)):
			return 1
		# East/south borders of this chunk, and the west/south... borders seen from the neighbours.
		for side in 4:
			var ox := v.x
			var oy := v.y
			var s := 0
			var mine := 0                 # which end of the pair is this chunk
			match side:
				0: s = 0
				1: s = 1
				2:
					ox = v.x - 1
					s = 0
					mine = 1
				3:
					oy = v.y - 1
					s = 1
					mine = 1
			var tx := v.x + (1 if side == 0 else (-1 if side == 2 else 0))
			var ty := v.y + (1 if side == 1 else (-1 if side == 3 else 0))
			if not reg.has_point(Vector2i(tx, ty)):
				continue
			for p: Array in _border(world, scx + ox, scy + oy, s):
				if p[mine] != v.z:
					continue
				var nl: int = p[1 - mine]
				var nk := _cnode(tx, ty, nl)
				if not seen.has(nk):
					seen[nk] = true
					open.append(Vector3i(tx, ty, nl))
	return 0

static func _wrap_c(d: int) -> int:
	return wrapi(d + Defs.WORLD_WIDTH_CHUNKS / 2, 0, Defs.WORLD_WIDTH_CHUNKS) - Defs.WORLD_WIDTH_CHUNKS / 2

static func _cnode(dcx: int, dcy: int, l: int) -> int:
	return ((dcx + 64) * 128 + (dcy + 64)) * 4096 + l

## Time only: relabel up to WARM_PER_FIND stale chunks near the start ahead of need (a fixed rotation over the
## (2 * ORACLE_RC + 1)^2 chunks), so a later check rarely has to label many at once.
static func _warm(world, start: Vector2i) -> void:
	_warm_calls += 1
	if _warm_calls % WARM_EVERY != 0:
		return
	_sync_world(world)
	var n := Defs.CHUNK_SIZE
	var side := 2 * ORACLE_RC + 1
	var done := 0
	for tries in 3:
		_warm_i = (_warm_i + 1) % (side * side)
		var cx := posmod(start.x, Defs.WORLD_W) / n + _warm_i % side - ORACLE_RC
		var cy := floori(float(start.y) / n) + _warm_i / side - ORACLE_RC
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			continue
		var ck := _ckey(cx, cy)
		if _lab.has(ck) and _snap[ck] == world.get_chunk(cx, cy) and _sblk[ck] == _blk.get(ck, PackedInt32Array()):
			continue
		_labels(world, cx, cy)
		done += 1
		if done >= WARM_PER_FIND:
			return

## The original dictionary A* (no window): used when a search leaves _find_win's window.
static func _find_dict(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int):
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
