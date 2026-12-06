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
## `check_first` (simfix4): ask the component check before expanding anything (a caller that expects many asks to
## have no way: the grazer herd-spot check). Same answer; time only.
## `checks` false (simfix4-spikes): no component check at all, for a caller that already knows the goal is joined
## (Colony.place's crate -> site search right after placement_error's check). The check only ends a search that
## can't succeed early, so the answer is the same either way; only a failing search costs more without it.
static func find(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int = MAX_EXPAND,
		check_first: bool = false, checks: bool = true):
	var t0 := Time.get_ticks_usec()
	var out = _find(world, start, goals, aim, max_expand, check_first, checks)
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
## Rule (deterministic, a pure function of the world, whatever the cache holds): the search stays inside the 8x8
## blocks of the start and goals plus REGION_MARGIN blocks all round (`_region`): a detour that would leave them
## (24-31 tiles past the start and goals) counts as no way (seed 11: a 202-tile walk round a river to a tile 8
## tiles away), and the component check answers exactly that question.
const WIN := 320
const HALF := 160
const ORACLE_AT := 256
static var _gen := 0
static var _gs := PackedInt64Array()      # (_gen << 32) + g: reached this search with cost g (_par valid)
static var _closed := PackedInt32Array()   # == _gen: expanded
static var _pv := PackedInt32Array()       # 2 * _gen + 1 passable, 2 * _gen closed ground (this search's read)
static var _goal := PackedInt32Array()     # == _gen: a goal tile
static var _par := PackedInt32Array()
static var proved := 0                     # debug/bench: searches the component check ended early
static var oracle_usec := 0                # debug/bench: time in connected
static var orc_res := PackedInt32Array([0, 0, 0, 0, 0])   # debug/bench (simfix4): A*'s checks answered -1, 0, 1; short for
                                           # want of terrain (no chunk), short for want of labelling budget

static func _find(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int, check_first: bool = false,
		checks: bool = true):
	last_expanded = 0
	if goals.is_empty():
		return null
	if goals.has(Defs.tkey(start.x, start.y)):
		return []
	_warm(world, start)
	var out = _find_win(world, start, goals, aim, max_expand, check_first, checks)
	if out is bool:
		return _find_dict(world, start, goals, aim, max_expand)
	return out

static func _find_win(world, start: Vector2i, goals: Dictionary, aim: Vector2i, max_expand: int, check_first: bool = false,
		checks: bool = true):
	var n2 := WIN * WIN
	if _gs.size() != n2 or _gen >= 1 << 29:
		# Packed arrays copy on assignment: resize each static by name.
		_gs.resize(n2)
		_gs.fill(0)
		_closed.resize(n2)
		_closed.fill(0)
		_pv.resize(n2)
		_pv.fill(0)
		_goal.resize(n2)
		_goal.fill(0)
		_par.resize(n2)
		_bkg.fill(0)
		_gen = 0
	_gen += 1
	var gen := _gen
	var sx := start.x
	var sy := start.y
	# The check's area (`_region`) in window coordinates. The search stays inside it, so "no open ground joins them
	# in the area" and "no path" agree exactly, whatever the label cache holds. Too big or past the window: no area,
	# the plain search.
	var sxm := posmod(sx, Defs.WORLD_W)
	var sby := floori(float(sy) / BLOCK)
	var reg := _region(start, goals)
	var rx0 := (sxm / BLOCK + reg.position.x) * BLOCK - sxm + HALF
	var rx1 := (sxm / BLOCK + reg.end.x) * BLOCK - 1 - sxm + HALF
	var ry0 := (sby + reg.position.y) * BLOCK - sy + HALF
	var ry1 := (sby + reg.end.y) * BLOCK - 1 - sy + HALF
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
	var asked := not checks             # the component check said "joined": asking again can't end the search
	if boxed and check_first and checks:
		var t0 := Time.get_ticks_usec()
		var c0 := connected(world, start, goals)
		oracle_usec += Time.get_ticks_usec() - t0
		orc_res[c0 + 1] += 1
		asked = c0 == 1
		if c0 == 0:
			proved += 1
			return null
	var ax := Defs.wrap_dx(aim.x, sx)
	var ay := aim.y - sy
	# simfix4-spikes: the open list is a bucket queue (f -> window nodes in push order) instead of the binary heap:
	# the heap popped the least (f, push number), and a bucket read front to back gives the same node in the same
	# order (a bucket only gets later pushes appended). Passability is read from the chunk bytes and `blocked`
	# directly (world.passable's own reads, without its five calls per tile). Same expansions, same paths
	# (tests/test_simfix4_spikes.gd checks it against the old search); ~1.8x faster per node (laptop).
	if _bkg.size() < 1024:
		_bk.resize(1024)
		_bkg.resize(1024)
		_bkh.resize(1024)
		_bkg.fill(0)
	var i0 := HALF * WIN + HALF
	var gb := gen << 32
	var g2 := gen * 2
	_gs[i0] = gb
	var cur := _h(0, 0, ax, ay)
	_bpush(cur, i0, gen)
	var live := 1
	var expanded := 0
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var wh := Defs.WORLD_H
	var pa: Array = Defs.PASSABLE
	var wb: Dictionary = world.blocked
	var ckx := -1
	var cky := -1
	var cb := PackedByteArray()
	var ox0 := sx - HALF
	var oy0 := sy - HALF
	var qa: Array = _bk[cur]            # the bucket being read (f = cur) and its read position
	var qh := 0
	while live > 0:
		while qh >= qa.size():
			_bkh[cur] = qh
			cur += 1
			while _bkg[cur] != gen:
				cur += 1
			qa = _bk[cur]
			qh = _bkh[cur]
		var node: int = qa[qh]
		qh += 1
		live -= 1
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
		if boxed and not asked and (expanded == ORACLE_AT or expanded == 4 * ORACLE_AT or expanded == 8 * ORACLE_AT 				or expanded == 16 * ORACLE_AT):
			var t0 := Time.get_ticks_usec()
			var c := connected(world, start, goals)
			oracle_usec += Time.get_ticks_usec() - t0
			orc_res[c + 1] += 1
			ckx = -1                    # (the check may have read chunks: fetch again through get_chunk)
			asked = c == 1
			if c == 0:
				last_expanded = expanded
				proved += 1
				return null
		var cx := node % WIN
		var cy := node / WIN
		if cx < 1 or cx >= WIN - 1 or cy < 1 or cy >= WIN - 1:
			return false                # the search reached the window's edge
		var gc: int = _gs[node] - gb
		for i in 8:
			var nn: int = node + _NB8[i]
			# The neighbour's passability, read once per search (world.passable's reads, inline). All 8 are read
			# for every node (as the old 3x3 pass did): a diagonal's two corners are this node's straight
			# neighbours, read in i = 0..3.
			var pv: int = _pv[nn]
			if pv < g2:
				var wx: int = cx + _DX8[i]
				var wy: int = cy + _DY8[i]
				var y := oy0 + wy
				if boxed and (wx < rx0 or wx > rx1 or wy < ry0 or wy > ry1):
					pv = g2
				elif y < 0 or y >= wh:
					pv = g2                 # ice beyond the poles
				else:
					var x := posmod(ox0 + wx, ww)
					var kx := x / n
					var ky := y / n
					if kx != ckx or ky != cky:
						cb = world.get_chunk(kx, ky)
						ckx = kx
						cky = ky
					pv = g2 + 1 if pa[cb[(y % n) * n + x % n]] and not wb.has(y * ww + x) else g2
				_pv[nn] = pv
			if pv == g2:
				continue
			if i >= 4 and (_pv[node + _DX8[i]] == g2 or _pv[node + _DY8[i] * WIN] == g2):
				continue
			# A closed neighbour needs no test of its own: the heuristic is consistent, so its cost is already
			# the least and the cost test below skips it.
			var ng := gc + (14 if i >= 4 else 10)
			var gv: int = _gs[nn]
			if gv >= gb and gv <= gb + ng:
				continue
			_gs[nn] = gb + ng
			_par[nn] = node
			var hx := absi(ax - (cx + _DX8[i] - HALF))
			var hy := absi(ay - (cy + _DY8[i] - HALF))
			var f := ng + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
			if f < _bkg.size() and _bkg[f] == gen:
				(_bk[f] as Array).append(nn)
			else:
				_bpush(f, nn, gen)
			live += 1
			if f < cur:                     # (never with this heuristic: f never drops along a path)
				_bkh[cur] = qh
				cur = f
				qa = _bk[cur]
				qh = _bkh[cur]
	last_expanded = expanded
	return null

## simfix4-spikes: the bucket queue behind _find_win. _bk[f] = window nodes pushed with that f this search (valid
## while _bkg[f] == the search's _gen), read from _bkh[f] on.
static var _bk: Array = []
static var _bkg := PackedInt32Array()
static var _bkh := PackedInt32Array()
const _NB8 := [1, -1, WIN, -WIN, WIN + 1, WIN - 1, 1 - WIN, -1 - WIN]   # DIRS as window offsets, same order
const _DX8 := [1, -1, 0, 0, 1, -1, 1, -1]
const _DY8 := [0, 0, 1, -1, 1, 1, -1, -1]

static func _bpush(f: int, node: int, gen: int) -> void:
	if f >= _bkg.size():
		var m := _bkg.size()
		while m <= f:
			m *= 2
		var was := _bkg.size()
		_bk.resize(m)
		_bkg.resize(m)
		_bkh.resize(m)
		for i in range(was, m):
			_bkg[i] = 0
	if _bkg[f] != gen:
		_bkg[f] = gen
		_bkh[f] = 0
		if _bk[f] == null:
			_bk[f] = []
		else:
			(_bk[f] as Array).clear()
	(_bk[f] as Array).append(node)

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
const BLOCK := 8                     # component blocks (tiles a side; CHUNK_SIZE is a multiple)
const REGION_MARGIN := 3             # the check's area: blocks of start and goals + this margin (24-31 tiles)
const REGION_MAX := 36               # ... at most this many blocks wide or tall, else no check
const WARM_PER_FIND := 1             # stale chunks near the start relabelled ahead of need per search (time only)
static var _ow := 0                  # world instance the caches belong to
static var _lab := {}                # chunk key -> PackedInt32Array labels (0 closed, 1..n components)
static var _lblk := {}               # chunk key -> PackedInt32Array label -> its block in the chunk
static var _adj := {}                # chunk key -> Array label -> PackedInt32Array labels joined inside the chunk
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
static var border_calls := 0         # debug/tests (simfix4): `_border` asks
static var reach_calls := 0          # debug/tests (simfix4): reach_area floods
## The check only speeds the search up (the area rule alone decides the answer): it labels at most ORACLE_LABELS
## chunks per call and never generates terrain; short of either it says "don't know" and A* goes on (it asks
## again at 4x, 8x and 16x ORACLE_AT nodes). Keeps a cold cache (a new game, a herd check far out) from costing
## more than the search it replaces.
const ORACLE_LABELS := 2
static var _lbudget := 0
static var _short := false
static var _full := false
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
		_lblk.clear()
		_adj.clear()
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
## Components are per BLOCK x BLOCK block (numbered 1..m across the chunk), so the check's area can be cut at block
## edges; `_lblk[ck][l]` is label l's block (0..15), `_adj[ck][l]` its neighbours inside the chunk.
static func _labels(world, cx: int, cy: int):
	if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
		return _EMPTY_I
	var ck := _ckey(cx, cy)
	if not _full and not world.has_chunk(cx, cy):
		_short = true                   # never generate terrain here: the search itself will if it gets there
		orc_res[3] += 1
		return _EMPTY_I
	var bytes: PackedByteArray = world.get_chunk(cx, cy)
	var bl: PackedInt32Array = _blk.get(ck, PackedInt32Array())
	if _lab.has(ck) and _sblk[ck] == bl:
		var old: PackedByteArray = _snap[ck]
		if old == bytes:
			return _lab[ck]
		if _same_pass(old, bytes):      # simfix4: tiles changed, passability didn't: same labels
			_snap[ck] = bytes.duplicate()
			return _lab[ck]
	if _lbudget <= 0:
		_short = true                   # out of labelling budget: the caller can't answer "no way" this time
		orc_res[4] += 1
		return _EMPTY_I
	_lbudget -= 1
	var made := _label_chunk(bytes, bl)
	var lab: PackedInt32Array = made[0]
	var lblk: PackedInt32Array = made[1]
	var adj: Array = made[2]
	_serial += 1
	_lab[ck] = lab
	_lblk[ck] = lblk
	_adj[ck] = adj
	_snap[ck] = bytes.duplicate()     # the world edits its chunk arrays in place: keep our own copy
	_sblk[ck] = bl
	_ser[ck] = _serial
	relabels += 1
	return lab

## A chunk's component labels from its terrain bytes and building tiles: [labels (0 closed, 1..m), label -> block,
## label -> joined labels in neighbouring blocks]. simfix4-spikes: built from runs of open tiles (each row cut at
## block edges) joined to the overlapping runs above them in the same block, then numbered in order of each
## component's first tile, as the tile-by-tile flood numbered them: the same three arrays (tests/test_simfix4_spikes.gd
## checks them against the old flood), ~2.2x faster (laptop). A relabel was ~1 ms on the cloud runner: 3-4 on the
## landing tick, one or two each time a building is placed.
static func _label_chunk(bytes: PackedByteArray, bl: PackedInt32Array) -> Array:
	var n := Defs.CHUNK_SIZE
	var shut := PackedByteArray()
	shut.resize(n * n)
	shut.fill(0)                        # 1 = a building tile
	for i in bl:
		shut[i] = 1
	var pa: Array = Defs.PASSABLE
	var rs := PackedInt32Array()        # run r: first tile, last tile, union-find parent (a root is its least run)
	var re := PackedInt32Array()
	var rp := PackedInt32Array()
	var lo := 0                         # the row above's runs: lo .. hi - 1
	var hi := 0
	for y in n:
		var row0 := rs.size()
		var yn := y * n
		var top := y % BLOCK == 0
		var x := 0
		while x < n:
			if not pa[bytes[yn + x]] or shut[yn + x] == 1:
				x += 1
				continue
			var x0 := x
			var bend := x - x % BLOCK + BLOCK
			x += 1
			while x < bend and pa[bytes[yn + x]] and shut[yn + x] == 0:
				x += 1
			var r := rs.size()
			rs.append(yn + x0)
			re.append(yn + x - 1)
			rp.append(r)
			if top:
				continue
			for q in range(lo, hi):
				var qx0: int = rs[q] - yn + n
				if qx0 >= x:
					break
				if re[q] - yn + n < x0:
					continue
				var ra := r
				while rp[ra] != ra:
					ra = rp[ra]
				var rb := q
				while rp[rb] != rb:
					rb = rp[rb]
				if ra < rb:
					rp[rb] = ra
				elif rb < ra:
					rp[ra] = rb
		lo = row0
		hi = rs.size()
	var lab := PackedInt32Array()
	lab.resize(n * n)
	lab.fill(0)
	var lblk := PackedInt32Array([0])
	var rl := PackedInt32Array()
	rl.resize(rs.size())
	var m := 0
	for r in rs.size():
		var a := r
		while rp[a] != a:
			a = rp[a]
		var l := 0
		if a == r:
			m += 1
			l = m
			var f: int = rs[r]
			lblk.append(((f / n) / BLOCK) * (n / BLOCK) + (f % n) / BLOCK)
		else:
			l = rl[a]
		rl[r] = l
		for i in range(rs[r], re[r] + 1):
			lab[i] = l
	# Joins between blocks inside the chunk (same order as before: per seam column k, row j, east pair then south).
	var adj: Array = []
	adj.resize(m + 1)
	for l in m + 1:
		adj[l] = PackedInt32Array()
	var seen := {}
	for k in range(BLOCK - 1, n - 1, BLOCK):
		for j in n:
			var a: int = lab[j * n + k]
			var b: int = lab[j * n + k + 1]
			if a > 0 and b > 0 and not seen.has(a * 4096 + b):
				seen[a * 4096 + b] = true
				adj[a].append(b)
				adj[b].append(a)
			a = lab[k * n + j]
			b = lab[(k + 1) * n + j]
			if a > 0 and b > 0 and not seen.has(a * 4096 + b):
				seen[a * 4096 + b] = true
				adj[a].append(b)
				adj[b].append(a)
	return [lab, lblk, adj]

## simfix4: true if no tile's passability differs between two snapshots of a chunk. Labels depend on passability
## (and buildings) alone, and nearly every terrain edit keeps it (a tree felled, rock broken, a crop growing, a field
## tilled: every Colony set_tile turns open ground into open ground). Before, each such edit relabelled the chunk at
## its next check (1-3 ms on the cloud runner, ORACLE_LABELS of them per check: most of the 5-9 ms steps whose one
## search passed ORACLE_AT). Exact: a chunk whose passability did change is relabelled as before.
static func _same_pass(a: PackedByteArray, b: PackedByteArray) -> bool:
	var pa: Array = Defs.PASSABLE
	for i in a.size():
		if a[i] != b[i] and pa[a[i]] != pa[b[i]]:
			return false
	return true

## Component pairs joined across the east (side 0) or south (side 1) border of chunk (cx, cy).
static func _border(world, cx: int, cy: int, side: int) -> Array:
	border_calls += 1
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

## The check's area for a request, in BLOCK x BLOCK blocks relative to the start's block: the blocks holding the
## start and the goals plus REGION_MARGIN blocks all round. Empty if wider or taller than REGION_MAX blocks.
static func _region(start: Vector2i, goals: Dictionary) -> Rect2i:
	var sbx := posmod(start.x, Defs.WORLD_W) / BLOCK
	var sby := floori(float(start.y) / BLOCK)
	var x0 := 0
	var x1 := 0
	var y0 := 0
	var y1 := 0
	for k: int in goals:
		var t := Defs.key_tile(k)
		var dbx := _wrap_b(t.x / BLOCK - sbx)
		var dby: int = floori(float(t.y) / BLOCK) - sby
		x0 = mini(x0, dbx)
		x1 = maxi(x1, dbx)
		y0 = mini(y0, dby)
		y1 = maxi(y1, dby)
	x0 -= REGION_MARGIN
	y0 -= REGION_MARGIN
	x1 += REGION_MARGIN
	y1 += REGION_MARGIN
	if x1 - x0 + 1 > REGION_MAX or y1 - y0 + 1 > REGION_MAX:
		return Rect2i()
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)

## 1: some goal is on open ground joined to the start inside `_region`; 0: none is; -1: no region (too big).
## `full`: no labelling budget and terrain may be generated, so the answer is never -1 for a region (placement:
## its result must not depend on what the cache or the view happened to load).
static func connected(world, start: Vector2i, goals: Dictionary, full: bool = false) -> int:
	var reg := _region(start, goals)
	if reg.size.x == 0:
		return -1
	_sync(world)
	_short = false
	_full = full
	_lbudget = 1 << 30 if full else ORACLE_LABELS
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
		return -1 if _short else 0
	if _flood(world, [start], reg, want, {}) == 1:
		return 1
	return -1 if _short else 0

## The component flood behind `connected` and `reach_area`: from the open ground at and around each start tile (the
## first start sets the relative chunk/block frame) over chunk components inside `reg`. Returns 1 as soon as a node
## in `want` is reached, else 0 (check `_short`); `seen` gets every node reached (_cnode ints).
## simfix4: each chunk's cross-border neighbours per label are gathered once per flood (`_cross`), not once per node:
## the flood used to call `_border` (two `_labels` checks + a walk over the border's pairs) 4 times per node, ~3-4 ms
## warm for a 24-31 tile region on the laptop. Same nodes, same order.
static func _flood(world, starts: Array, reg: Rect2i, want: Dictionary, seen: Dictionary) -> int:
	var n := Defs.CHUNK_SIZE
	var per := n / BLOCK
	var s0: Vector2i = starts[0]
	var scx := posmod(s0.x, Defs.WORLD_W) / n
	var scy := floori(float(s0.y) / n)
	var sbx := (posmod(s0.x, Defs.WORLD_W) / BLOCK) % per        # the first start's block inside its chunk
	var sby := posmod(floori(float(s0.y) / BLOCK), per)
	var open: Array = []
	for st: Vector2i in starts:
		for d: Vector2i in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var x := posmod(st.x + d.x, Defs.WORLD_W)
			var y := st.y + d.y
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
	var cross := {}                    # chunk (dx, dy) -> `_cross` lists, this flood only
	var i := 0
	while i < open.size():
		var v: Vector3i = open[i]
		i += 1
		if want.has(_cnode(v.x, v.y, v.z)):
			return 1
		var ck := _ckey(scx + v.x, scy + v.y)
		# Inside the chunk: neighbouring blocks' components.
		var lblk: PackedInt32Array = _lblk[ck]
		for nl: int in _adj[ck][v.z]:
			var b: int = lblk[nl]
			if reg.has_point(Vector2i(v.x * per + b % per - sbx, v.y * per + b / per - sby)):
				var nk := _cnode(v.x, v.y, nl)
				if not seen.has(nk):
					seen[nk] = true
					open.append(Vector3i(v.x, v.y, nl))
		# Across the chunk's four borders.
		var ok := (v.x + 64) * 128 + v.y + 64
		var cr = cross.get(ok)
		if cr == null:
			cr = _cross(world, scx, scy, v.x, v.y, ck)
			cross[ok] = cr
		var lst: PackedInt32Array = cr[v.z]
		var j := 0
		while j < lst.size():
			var side: int = lst[j]
			var nl: int = lst[j + 1]
			j += 2
			var tx := v.x + (1 if side == 0 else (-1 if side == 2 else 0))
			var ty := v.y + (1 if side == 1 else (-1 if side == 3 else 0))
			var tblk: PackedInt32Array = _lblk[_ckey(scx + tx, scy + ty)]
			var b: int = tblk[nl]
			if not reg.has_point(Vector2i(tx * per + b % per - sbx, ty * per + b / per - sby)):
				continue
			var nk := _cnode(tx, ty, nl)
			if not seen.has(nk):
				seen[nk] = true
				open.append(Vector3i(tx, ty, nl))
	return 0

## Per label of chunk (scx + dx, scy + dy) (key ck, labelled): its neighbours across the four borders as flat
## [side, label, side, label, ...] (side 0 east, 1 south, 2 west, 3 north), in `_border`'s pair order.
static func _cross(world, scx: int, scy: int, dx: int, dy: int, ck: int) -> Array:
	var m: int = (_adj[ck] as Array).size()
	var out: Array = []
	out.resize(m)
	for l in m:
		out[l] = PackedInt32Array()
	for side in 4:
		var ox := dx - (1 if side == 2 else 0)
		var oy := dy - (1 if side == 3 else 0)
		var s := 0 if side == 0 or side == 2 else 1
		var mine := 1 if side >= 2 else 0
		var pairs := _border(world, scx + ox, scy + oy, s)
		for p: Array in pairs:
			var a: PackedInt32Array = out[p[mine]]
			a.append(side)
			a.append(p[1 - mine])
			out[p[mine]] = a
	return out

## simfix4 (gatherers): for each tile of `rect` (row-major; x may cross the seam), 1 if a colonist can stand on one of
## its 8 neighbours on open ground joined to any of `starts` (a building's ring) inside the region of the starts and
## the rect (`_region`: their blocks + REGION_MARGIN), else 0. The tile itself doesn't count (gather goals are its
## neighbours, `Colony._tile_goals(p, false)`). Full labelling, so a pure function of the world (the cache only saves
## time). Empty starts or a region over REGION_MAX: all 1 (unknown counts as reachable, the old rule).
static func reach_area(world, starts: Array, rect: Rect2i) -> PackedByteArray:
	reach_calls += 1
	var w := rect.size.x
	var h := rect.size.y
	var out := PackedByteArray()
	out.resize(w * h)
	var reg := _area_region(starts, rect)
	if reg.size.x == 0:
		out.fill(1)
		return out
	var s0: Vector2i = starts[0]
	_sync(world)
	_short = false
	_full = true
	_lbudget = 1 << 30
	var seen := {}
	_flood(world, starts, reg, {}, seen)
	var n := Defs.CHUNK_SIZE
	var scx := posmod(s0.x, Defs.WORLD_W) / n
	var scy := floori(float(s0.y) / n)
	# Per chunk: its labels and a table label -> reached (packed lookups per tile, not dictionary ones).
	var w2 := w + 2
	var on := PackedByteArray()
	on.resize(w2 * (h + 2))
	var tabs := {}
	for yy in h + 2:
		var y := rect.position.y - 1 + yy
		if y < 0 or y >= Defs.WORLD_H:
			continue
		var dcy := y / n - scy
		var row := (y % n) * n
		var xx := 0
		while xx < w2:
			var x := posmod(rect.position.x - 1 + xx, Defs.WORLD_W)
			var dcx := _wrap_c(x / n - scx)
			var lk := (dcx + 64) * 128 + dcy + 64
			var tab = tabs.get(lk)
			if tab == null:
				tab = _reach_tab(world, scx, scy, dcx, dcy, seen)
				tabs[lk] = tab
			var lab: PackedInt32Array = tab[0]
			var hit: PackedByteArray = tab[1]
			var run := mini(n - x % n, w2 - xx)     # tiles of this row left in this chunk
			if not lab.is_empty():
				for k in run:
					on[yy * w2 + xx + k] = hit[lab[row + x % n + k]]
			xx += run
	for yy in h:
		for xx in w:
			var c := (yy + 1) * w2 + xx + 1
			if on[c - w2 - 1] + on[c - w2] + on[c - w2 + 1] + on[c - 1] + on[c + 1] + on[c + w2 - 1] + on[c + w2] 					+ on[c + w2 + 1] > 0:
				out[yy * w + xx] = 1
	return out

## [labels, label -> 1 if its node was reached] for chunk (scx + dx, scy + dy).
static func _reach_tab(world, scx: int, scy: int, dx: int, dy: int, seen: Dictionary) -> Array:
	var hit := PackedByteArray()
	var lv = _labels(world, scx + dx, scy + dy)
	if lv.is_empty():
		return [PackedInt32Array(), hit]
	var lab: PackedInt32Array = lv
	var m: int = (_adj[_ckey(scx + dx, scy + dy)] as Array).size()
	hit.resize(m)
	for l in range(1, m):
		if seen.has(_cnode(dx, dy, l)):
			hit[l] = 1
	return [lab, hit]

## The region `reach_area` floods: the blocks of the starts and the rect (grown by 1) + REGION_MARGIN, relative to the
## first start's block. Empty (size 0) for no starts or a region over REGION_MAX.
static func _area_region(starts: Array, rect: Rect2i) -> Rect2i:
	if starts.is_empty():
		return Rect2i()
	var box := {Defs.tkey(rect.position.x - 1, rect.position.y - 1): true, Defs.tkey(rect.end.x, rect.end.y): true,
		Defs.tkey(rect.position.x - 1, rect.end.y): true, Defs.tkey(rect.end.x, rect.position.y - 1): true}
	for st: Vector2i in starts:
		box[Defs.tkey(st.x, st.y)] = true
	return _region(starts[0], box)

## simfix4: a stamp of what `reach_area(world, starts, rect)` depends on: the relabel serials of every chunk its region
## touches (each checked and relabelled if its passability or buildings changed). Equal stamps, equal answers, so a
## gatherer's reach is recomputed only when a building lands near it, not after every building anywhere (2-9 ms
## steps on the cloud runner when it was).
static func area_sig(world, starts: Array, rect: Rect2i) -> int:
	var reg := _area_region(starts, rect)
	if reg.size.x == 0:
		return -1
	_sync(world)
	_short = false
	_full = true
	_lbudget = 1 << 30
	var s0: Vector2i = starts[0]
	var n := Defs.CHUNK_SIZE
	var bx := posmod(s0.x, Defs.WORLD_W) / BLOCK
	var by := floori(float(s0.y) / BLOCK)
	var cx0 := floori(float((bx + reg.position.x) * BLOCK) / n)
	var cx1 := floori(float((bx + reg.end.x) * BLOCK - 1) / n)
	var cy0 := floori(float((by + reg.position.y) * BLOCK) / n)
	var cy1 := floori(float((by + reg.end.y) * BLOCK - 1) / n)
	var sig := (cx0 * 7919 + cy0) & 0xffffffffffff
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			_labels(world, cx, cy)
			sig = (sig * 1000003 + int(_ser.get(_ckey(cx, cy), -1)) + 7) & 0xffffffffffff
	return sig

static func _wrap_c(d: int) -> int:
	return wrapi(d + Defs.WORLD_WIDTH_CHUNKS / 2, 0, Defs.WORLD_WIDTH_CHUNKS) - Defs.WORLD_WIDTH_CHUNKS / 2

static func _wrap_b(d: int) -> int:
	var nb := Defs.WORLD_W / BLOCK
	return wrapi(d + nb / 2, 0, nb) - nb / 2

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
		if not world.has_chunk(cx, cy) or (_lab.has(ck) and _snap[ck] == world.get_chunk(cx, cy) 				and _sblk[ck] == _blk.get(ck, PackedInt32Array())):
			continue
		_lbudget = 1
		_full = false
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
