extends RefCounted
## Lane simfix4-spikes: the windowed A* and the chunk labelling exactly as they were before the bucket queue and the inlined passability
## (Pathfind._find_win at 09725b1, binary heap, world.passable per tile). tests/test_simfix4_spikes.gd checks the
## new one returns the same paths and expansion counts. Not a test file itself (the runner loads test_*.gd only).

const Defs = preload("res://sim/defs.gd")
const P = preload("res://sim/pathfind.gd")
const WIN := 320
const HALF := 160
static var last_expanded := 0
static var _gen := 0
static var _seen := PackedInt32Array()
static var _closed := PackedInt32Array()
static var _pseen := PackedInt32Array()
static var _pval := PackedByteArray()
static var _goal := PackedInt32Array()
static var _g := PackedInt32Array()
static var _par := PackedInt32Array()

static func find_win(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int, check_first: bool = false):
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
	var sxm := posmod(sx, Defs.WORLD_W)
	var sby := floori(float(sy) / P.BLOCK)
	var reg := P._region(start, goals)
	var rx0 := (sxm / P.BLOCK + reg.position.x) * P.BLOCK - sxm + HALF
	var rx1 := (sxm / P.BLOCK + reg.end.x) * P.BLOCK - 1 - sxm + HALF
	var ry0 := (sby + reg.position.y) * P.BLOCK - sy + HALF
	var ry1 := (sby + reg.end.y) * P.BLOCK - 1 - sy + HALF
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
	if boxed and check_first:
		var t0 := Time.get_ticks_usec()
		var c0 := P.connected(world, start, goals)
		pass
		if c0 == 0:
			pass
			return null
	var ax := Defs.wrap_dx(aim.x, sx)
	var ay := aim.y - sy
	var heap: Array = []
	var seq_node := PackedInt32Array()
	var i0 := HALF * WIN + HALF
	_seen[i0] = gen
	_g[i0] = 0
	seq_node.append(i0)
	P._push(heap, (P._h(0, 0, ax, ay) << 24) | 0)
	var expanded := 0
	while not heap.is_empty():
		var key: int = P._pop(heap)
		var node: int = seq_node[key & 0xffffff]
		if _closed[node] == gen:
			continue
		_closed[node] = gen
		if _goal[node] == gen:
			last_expanded = expanded
			return unwind_win(node, i0, start)
		expanded += 1
		if expanded > max_expand:
			last_expanded = expanded
			return null
		if boxed and (expanded == P.ORACLE_AT or expanded == 4 * P.ORACLE_AT or expanded == 8 * P.ORACLE_AT or expanded == 16 * P.ORACLE_AT):
			var t0 := Time.get_ticks_usec()
			var c := P.connected(world, start, goals)
			pass
			if c == 0:
				last_expanded = expanded
				pass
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
			var d: Vector2i = P.DIRS[i]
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
			P._push(heap, ((ng + P._h(cx + d.x - HALF, cy + d.y - HALF, ax, ay)) << 24) | (seq_node.size() - 1))
	last_expanded = expanded
	return null

static func unwind_win(node: int, i0: int, start: Vector2i) -> Array:
	var out: Array = []
	var n := node
	while n != i0:
		out.append(Defs.tkey(start.x + n % WIN - HALF, start.y + n / WIN - HALF))
		n = _par[n]
	return out

## Pathfind._labels' labelling exactly as it was (tile-by-tile flood), as a pure function: [labels, blocks, joins].
static func labels_old(bytes: PackedByteArray, bl: PackedInt32Array) -> Array:
	var n := Defs.CHUNK_SIZE
	var lab := PackedInt32Array()
	lab.resize(n * n)
	for i in n * n:
		lab[i] = -1 if Defs.PASSABLE[bytes[i]] else 0
	for i in bl:
		lab[i] = 0
	var m := 0
	var lblk := PackedInt32Array([0])
	var stack := PackedInt32Array()
	for i in n * n:
		if lab[i] != -1:
			continue
		m += 1
		lab[i] = m
		lblk.append(((i / n) / P.BLOCK) * (n / P.BLOCK) + (i % n) / P.BLOCK)
		stack.append(i)
		while not stack.is_empty():
			var q: int = stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var qx := q % n
			var qy := q / n
			if qx % P.BLOCK != 0 and lab[q - 1] == -1:
				lab[q - 1] = m
				stack.append(q - 1)
			if qx % P.BLOCK != P.BLOCK - 1 and lab[q + 1] == -1:
				lab[q + 1] = m
				stack.append(q + 1)
			if qy % P.BLOCK != 0 and lab[q - n] == -1:
				lab[q - n] = m
				stack.append(q - n)
			if qy % P.BLOCK != P.BLOCK - 1 and lab[q + n] == -1:
				lab[q + n] = m
				stack.append(q + n)
	# Joins between blocks inside the chunk.
	var adj: Array = []
	adj.resize(m + 1)
	for l in m + 1:
		adj[l] = PackedInt32Array()
	var seen := {}
	for k in range(P.BLOCK - 1, n - 1, P.BLOCK):
		for j in n:
			for pr in [[lab[j * n + k], lab[j * n + k + 1]], [lab[k * n + j], lab[(k + 1) * n + j]]]:
				var a: int = pr[0]
				var b: int = pr[1]
				if a > 0 and b > 0 and not seen.has(a * 4096 + b):
					seen[a * 4096 + b] = true
					adj[a].append(b)
					adj[b].append(a)
	return [lab, lblk, adj]
