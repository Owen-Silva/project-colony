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
	# (tests/test_simfix4_spikes.gd checks it against the old search).
	# perf5-pf: the same search, cheaper per node (~4-5.5 us per node on the cloud runner before): the 8 neighbours
	# unrolled (constant offsets; all 8 read first, in the old order i = 0..7, then each relaxed in that order, as
	# before: relaxing reads nothing), each bucket a linked list in packed arrays (push i: node _qn[i], next push of
	# its bucket _qx[i]; _bkh[f] the next unread push, _bkt[f] the last) instead of an Array per bucket, the
	# statics read through locals (a packed array in a Variant is shared, so the writes land in the statics; written
	# back anyway where one grows), a table for terrain passability, and chunk bytes kept per search (re-fetched
	# through get_chunk whenever world.gen_count moved, i.e. a chunk was generated and the cache may have been cleared).
	if _bkg.size() < 1024:
		_bkg.resize(1024)
		_bkh.resize(1024)
		_bkt.resize(1024)
		_bkg.fill(0)
	if _passb.is_empty():
		for t: bool in Defs.PASSABLE:
			_passb.append(1 if t else 0)
	var qneed := maxi(8 * mini(max_expand, n2) + 16, 64)   # pushes: the start + at most 8 per expanded node
	if _qn.size() < qneed:
		_qn.resize(qneed)
		_qx.resize(qneed)
	var gs := _gs
	var closed := _closed
	var pv := _pv
	var goal := _goal
	var par := _par
	var bkg := _bkg
	var bkh := _bkh
	var bkt := _bkt
	var qn := _qn
	var qx := _qx
	var pb := _passb
	var bcap := bkg.size()
	var i0 := HALF * WIN + HALF
	var gb := gen << 32
	var g2 := gen * 2
	gs[i0] = gb
	var cur := _h(0, 0, ax, ay)
	if cur >= bcap:
		bcap = _bgrow(cur)
		bkg = _bkg
		bkh = _bkh
		bkt = _bkt
	qn[0] = i0
	qx[0] = -1
	bkg[cur] = gen
	bkh[cur] = 0
	bkt[cur] = 0
	var np := 1
	var live := 1
	var expanded := 0
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var wh := Defs.WORLD_H
	var wb: Dictionary = world.blocked
	var ckx := -1
	var cky := -1
	var cb := PackedByteArray()
	var cks := {}                       # this search's chunk bytes (ky * 65536 + kx), valid while world.gen_count == cgc
	var cgc: int = world.gen_count
	var oxm := posmod(sx - HALF, ww)     # window x 0 as a world column
	var oy0 := sy - HALF
	# Window tiles outside [bx0, bx1] x [by0, by1] read as closed ground: the check's area (when boxed) and the poles.
	var bx0 := rx0 if boxed else -WIN
	var bx1 := rx1 if boxed else 2 * WIN
	var by0 := maxi(ry0, -oy0) if boxed else -oy0
	var by1 := mini(ry1, wh - 1 - oy0) if boxed else wh - 1 - oy0
	var axw := ax + HALF                 # the aim in window coordinates
	var ayw := ay + HALF
	var ock := ORACLE_AT if boxed and not asked else -1   # the next component check (ORACLE_AT x 1, 4, 8, 16)
	while live > 0:
		var qi: int = bkh[cur]
		while qi < 0:
			cur += 1
			while bkg[cur] != gen:
				cur += 1
			qi = bkh[cur]
		var node: int = qn[qi]
		bkh[cur] = qx[qi]
		live -= 1
		if closed[node] == gen:
			continue
		closed[node] = gen
		if goal[node] == gen:
			last_expanded = expanded
			var path: Array = []
			var k := node
			while k != i0:
				path.append(Defs.tkey(sx + k % WIN - HALF, sy + k / WIN - HALF))
				k = par[k]
			return path
		expanded += 1
		if expanded > max_expand:
			last_expanded = expanded
			return null
		if expanded == ock:
			var t0 := Time.get_ticks_usec()
			var c := connected(world, start, goals)
			oracle_usec += Time.get_ticks_usec() - t0
			orc_res[c + 1] += 1
			if world.gen_count != cgc:    # (the check generates nothing today; if it ever does, fetch again)
				cks.clear()
				cgc = world.gen_count
				ckx = -1
			asked = c == 1
			if c == 0:
				last_expanded = expanded
				proved += 1
				return null
			if asked or ock >= 16 * ORACLE_AT:
				ock = -1
			else:
				ock = 4 * ORACLE_AT if ock == ORACLE_AT else 2 * ock
		var cx := node % WIN
		var cy := node / WIN
		if cx < 1 or cx >= WIN - 1 or cy < 1 or cy >= WIN - 1:
			return false                # the search reached the window's edge
		var gsn: int = gs[node]
		var gc := gsn - gb
		var ex := axw - cx                # neighbour (dx, dy) is |ex - dx|, |ey - dy| from the aim
		var ey := ayw - cy
		# The 8 neighbours' passability, read once per search, all 8 for every node (a diagonal's two corners are
		# this node's straight neighbours, p0..p3), in DIRS order.
		var p0: int = pv[node + 1]
		if p0 < g2:
			var wx := cx + 1
			var wy := cy
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p0 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p0 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + 1] = p0
		var p1: int = pv[node + -1]
		if p1 < g2:
			var wx := cx - 1
			var wy := cy
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p1 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p1 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + -1] = p1
		var p2: int = pv[node + WIN]
		if p2 < g2:
			var wx := cx
			var wy := cy + 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p2 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p2 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + WIN] = p2
		var p3: int = pv[node + -WIN]
		if p3 < g2:
			var wx := cx
			var wy := cy - 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p3 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p3 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + -WIN] = p3
		var p4: int = pv[node + WIN + 1]
		if p4 < g2:
			var wx := cx + 1
			var wy := cy + 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p4 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p4 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + WIN + 1] = p4
		var p5: int = pv[node + WIN - 1]
		if p5 < g2:
			var wx := cx - 1
			var wy := cy + 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p5 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p5 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + WIN - 1] = p5
		var p6: int = pv[node + -WIN + 1]
		if p6 < g2:
			var wx := cx + 1
			var wy := cy - 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p6 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p6 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + -WIN + 1] = p6
		var p7: int = pv[node + -WIN - 1]
		if p7 < g2:
			var wx := cx - 1
			var wy := cy - 1
			if wx < bx0 or wx > bx1 or wy < by0 or wy > by1:
				p7 = g2
			else:
				var x := oxm + wx
				if x >= ww:
					x -= ww
				var y := oy0 + wy
				var kx := x / n
				var ky := y / n
				if kx != ckx or ky != cky:
					var got = cks.get(ky * 65536 + kx)
					if got == null:
						got = _cbytes(world, kx, ky, cks)
					cb = got
					ckx = kx
					cky = ky
				p7 = g2 + 1 if pb[cb[(y % n) * n + x % n]] == 1 and not wb.has(y * ww + x) else g2
			pv[node + -WIN - 1] = p7
		if p0 != g2:
			var gn := gsn + 10
			var nn := node + 1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex - 1)
				var hy := absi(ey)
				var f := gc + 10 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p1 != g2:
			var gn := gsn + 10
			var nn := node + -1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex + 1)
				var hy := absi(ey)
				var f := gc + 10 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p2 != g2:
			var gn := gsn + 10
			var nn := node + WIN
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex)
				var hy := absi(ey - 1)
				var f := gc + 10 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p3 != g2:
			var gn := gsn + 10
			var nn := node + -WIN
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex)
				var hy := absi(ey + 1)
				var f := gc + 10 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p4 != g2 and p0 != g2 and p2 != g2:
			var gn := gsn + 14
			var nn := node + WIN + 1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex - 1)
				var hy := absi(ey - 1)
				var f := gc + 14 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p5 != g2 and p1 != g2 and p2 != g2:
			var gn := gsn + 14
			var nn := node + WIN - 1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex + 1)
				var hy := absi(ey - 1)
				var f := gc + 14 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p6 != g2 and p0 != g2 and p3 != g2:
			var gn := gsn + 14
			var nn := node + -WIN + 1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex - 1)
				var hy := absi(ey + 1)
				var f := gc + 14 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
		if p7 != g2 and p1 != g2 and p3 != g2:
			var gn := gsn + 14
			var nn := node + -WIN - 1
			var gv: int = gs[nn]
			if gv < gb or gv > gn:
				gs[nn] = gn
				par[nn] = node
				var hx := absi(ex + 1)
				var hy := absi(ey + 1)
				var f := gc + 14 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
				if f >= bcap:
					_bkg = bkg
					_bkh = bkh
					_bkt = bkt
					bcap = _bgrow(f)
					bkg = _bkg
					bkh = _bkh
					bkt = _bkt
				qn[np] = nn
				qx[np] = -1
				if bkg[f] == gen:
					qx[bkt[f]] = np
					if bkh[f] < 0:
						bkh[f] = np
				else:
					bkg[f] = gen
					bkh[f] = np
				bkt[f] = np
				np += 1
				live += 1
				if f < cur:                 # (never with this heuristic: f never drops along a path)
					cur = f
	last_expanded = expanded
	return null

## The bucket queue behind _find_win: per f, _bkg[f] == the search's _gen while it holds pushes this search;
## _bkh[f] its next unread push (-1: all read), _bkt[f] its last. Push i: window node _qn[i], next push _qx[i].
static var _bkg := PackedInt32Array()
static var _bkh := PackedInt32Array()
static var _bkt := PackedInt32Array()
static var _qn := PackedInt32Array()
static var _qx := PackedInt32Array()
static var _passb := PackedByteArray()   # Defs.PASSABLE as bytes

## Grows the bucket arrays past f (new buckets unused: _bkg 0). Returns the new size.
static func _bgrow(f: int) -> int:
	var was := _bkg.size()
	var m := maxi(was, 1024)
	while m <= f:
		m *= 2
	_bkg.resize(m)
	_bkh.resize(m)
	_bkt.resize(m)
	for i in range(was, m):
		_bkg[i] = 0
	return m

## A chunk's bytes for _find_win on a miss in its per-search table `cks`: world.get_chunk, which may generate the
## chunk (then the table is emptied: the world's cache may have been cleared). A hit is what get_chunk would return,
## the same cached bytes with nothing changed, as no chunk was generated since the table took them.
static func _cbytes(world, kx: int, ky: int, cks: Dictionary) -> PackedByteArray:
	var g0: int = world.gen_count
	var b: PackedByteArray = world.get_chunk(kx, ky)
	if world.gen_count != g0:
		cks.clear()
	cks[ky * 65536 + kx] = b
	return b

# --- Chunk components (simfix3): is there open ground from the start to a goal at all? -----------------------
## Each chunk's open tiles (passable terrain, no building) get 4-way component labels (= the 8-way moves without
## corner cutting), cached with the chunk bytes and building tiles they were made from: any change to either
## relabels that chunk (exact; caching only saves time). Components join across chunk borders.

const ORACLE_RC := 3                 # warm-up: chunks around the start's chunk kept labelled ahead of need
const BLOCK := 8                     # component blocks (tiles a side; CHUNK_SIZE is a multiple)
const REGION_MARGIN := 3             # the check's area: blocks of start and goals + this margin (24-31 tiles)
const REGION_MAX := 36               # ... at most this many blocks wide or tall, else no check
const WARM_PER_FIND := 1             # stale chunks near the start relabelled ahead of need per search (time only)
## Lane space-w0: everything the check remembers about ONE world, held by that world itself (World.path_cache: made on
## first use, freed with the World). It was a set of statics that belonged to the last world asked about, so two live
## Sims emptied it at every switch. Time only: never saved, never hashed, and a cold one gives the same answers. It
## holds no reference to its world (that would be a cycle, and neither would ever be freed).
class Cache extends RefCounted:
	var lab := {}                # chunk key -> PackedInt32Array labels (0 closed, 1..n components)
	var lblk := {}               # chunk key -> PackedInt32Array label -> its block in the chunk
	var adj := {}                # chunk key -> Array label -> PackedInt32Array labels joined inside the chunk
	var snap := {}               # chunk key -> PackedByteArray the labels were made from
	var sblk := {}               # chunk key -> PackedInt32Array building tiles (local index) they were made with
	var ser := {}                # chunk key -> relabel serial
	var edges := {}              # chunk key * 2 + side (0 east, 1 south) -> [serial a, serial b, flat label pairs]
	var bsig := -1               # stamp of world.blocked that `blk` was made from
	var blk := {}                # chunk key -> PackedInt32Array building tiles (local index, sorted)
	var warm_i := 0              # the warm-up's place in its rotation, and its searches so far
	var warm_calls := 0
	var lm := {}                 # `_labm`'s memo for one check (chunk key -> labels), and the gen_count it is good for
	var lm_gc := -1

	func clear() -> void:        # (the warm-up's place stays, as it always did)
		lab.clear()
		lblk.clear()
		adj.clear()
		snap.clear()
		sblk.clear()
		ser.clear()
		edges.clear()
		blk.clear()
		bsig = -1

## Relabel serials: ONE counter for all worlds, never reset, so an `area_sig` stamp taken before a cache was emptied (or
## from another world) can never equal a newer one. Only ever compared for equality.
static var _serial := 0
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
	var c := _sync_world(world)
	var bl: Dictionary = world.blocked
	var sig := bl.size()
	for k: int in bl:
		sig = (sig * 1000003 + k) & 0xffffffffffff
	if sig == c.bsig:
		return
	c.bsig = sig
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
	c.blk = by

## The world's own cache, made on first use and emptied when it holds LAB_MAX chunks. Every entry point of the check
## comes through here first; the functions below it read world.path_cache.
static func _sync_world(world) -> Cache:
	var c: Cache = world.path_cache
	if c == null:
		c = Cache.new()
		world.path_cache = c
	elif c.lab.size() >= LAB_MAX:   # (time only: a long game's far-flung chunks, herd checks by the hero)
		c.clear()
	return c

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
## edges; `lblk[ck][l]` is label l's block (0..15), `adj[ck][l]` its neighbours inside the chunk.
static func _labels(world, cx: int, cy: int):
	if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
		return _EMPTY_I
	var ck := _ckey(cx, cy)
	if not _full and not world.has_chunk(cx, cy):
		_short = true                   # never generate terrain here: the search itself will if it gets there
		orc_res[3] += 1
		return _EMPTY_I
	var bytes: PackedByteArray = world.get_chunk(cx, cy)
	var c: Cache = world.path_cache
	var bl: PackedInt32Array = c.blk.get(ck, PackedInt32Array())
	if c.lab.has(ck) and c.sblk[ck] == bl:
		var old: PackedByteArray = c.snap[ck]
		if old == bytes:
			return c.lab[ck]
		if _same_pass(old, bytes):      # simfix4: tiles changed, passability didn't: same labels
			c.snap[ck] = bytes.duplicate()
			return c.lab[ck]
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
	c.lab[ck] = lab
	c.lblk[ck] = lblk
	c.adj[ck] = adj
	c.snap[ck] = bytes.duplicate()     # the world edits its chunk arrays in place: keep our own copy
	c.sblk[ck] = bl
	c.ser[ck] = _serial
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

## Component pairs joined across the east (side 0) or south (side 1) border of chunk (cx, cy), flat: [a, b, a, b, ...]
## (a this chunk's label, b the neighbour's), in border order. perf5-pf: flat ints (were [a, b] Arrays); the labels
## through `_labm` (one validation per chunk per check).
static func _border(world, cx: int, cy: int, side: int) -> PackedInt32Array:
	border_calls += 1
	var la = _labm(world, cx, cy)
	var lb = _labm(world, cx + 1, cy) if side == 0 else _labm(world, cx, cy + 1)
	if la.is_empty() or lb.is_empty():
		return _EMPTY_P
	var c: Cache = world.path_cache
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var ka := cy * wc + posmod(cx, wc)
	var kb := cy * wc + posmod(cx + 1, wc) if side == 0 else (cy + 1) * wc + posmod(cx, wc)
	var ek := ka * 2 + side
	var e = c.edges.get(ek)
	if e != null and e[0] == c.ser[ka] and e[1] == c.ser[kb]:
		return e[2]
	var n := Defs.CHUNK_SIZE
	var a0: PackedInt32Array = la
	var b0: PackedInt32Array = lb
	var seen := {}
	var pairs := PackedInt32Array()
	for j in n:
		var a: int = a0[j * n + n - 1] if side == 0 else a0[(n - 1) * n + j]
		var b: int = b0[j * n] if side == 0 else b0[j]
		if a > 0 and b > 0 and not seen.has(a * 4096 + b):
			seen[a * 4096 + b] = true
			pairs.append(a)
			pairs.append(b)
	c.edges[ek] = [c.ser[ka], c.ser[kb], pairs]
	return pairs

## perf5-pf: `_labels` memoised for one check (connected / reach_area / area_sig reset it): a chunk validated once
## per check, not up to 9 times (each validation fetched its bytes and compared them with the snapshot). Exact: within
## a check the world doesn't change, so a second `_labels` of a chunk validates and returns the same labels with no
## side effect, unless a chunk was generated since (full checks may: the world's chunk cache may then have been
## cleared, and `_labels` would fetch, i.e. regenerate, it again), so the memo is dropped whenever world.gen_count
## moves. Empty answers (closed rows, no chunk, no budget) are never memoised: they go through `_labels` each time.
static var _EMPTY_P := PackedInt32Array()   # (never written)

static func _labm(world, cx: int, cy: int):
	var ck := cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)
	var c: Cache = world.path_cache
	var g0: int = world.gen_count
	if g0 != c.lm_gc:
		c.lm.clear()
		c.lm_gc = g0
	else:
		var got = c.lm.get(ck)
		if got != null:
			return got
	var lab = _labels(world, cx, cy)
	if world.gen_count != g0:
		c.lm.clear()
		c.lm_gc = world.gen_count
	if not lab.is_empty():
		c.lm[ck] = lab
	return lab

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
	(world.path_cache as Cache).lm_gc = -1
	_short = false
	_full = full
	_lbudget = 1 << 30 if full else ORACLE_LABELS
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var scx := posmod(start.x, ww) / n
	var scy := floori(float(start.y) / n)
	var want := {}                     # node (chunk dx, chunk dy, label) as int (`_cnode`) -> true
	for k: int in goals:
		var tx := k % ww
		var ty := k / ww
		var dcx := wrapi(tx / n - scx + wc / 2, 0, wc) - wc / 2
		var dcy: int = floori(float(ty) / n) - scy
		var lab = _labm(world, scx + dcx, scy + dcy)
		if lab.is_empty():
			continue
		var l: int = lab[(ty % n) * n + tx % n]
		if l > 0:
			want[((dcx + 64) * 128 + (dcy + 64)) * 4096 + l] = true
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
## perf5-pf: same nodes in the same order, and the same `_labels` / `_border` calls in the same order, cheaper: nodes
## are `_cnode` ints in a packed queue (were Vector3i), per chunk (first node popped there) one record: its labels'
## blocks, joins, a mask of its blocks inside `reg` and its cross-border neighbours already cut to `reg` as node ints
## (`_cross`, in the old pair order), no per-node function calls.
static func _flood(world, starts: Array, reg: Rect2i, want: Dictionary, seen: Dictionary) -> int:
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var per := n / BLOCK
	var s0: Vector2i = starts[0]
	var scx := posmod(s0.x, ww) / n
	var scy := floori(float(s0.y) / n)
	var sbx := (posmod(s0.x, ww) / BLOCK) % per        # the first start's block inside its chunk
	var sby := posmod(floori(float(s0.y) / BLOCK), per)
	var c: Cache = world.path_cache
	var open := PackedInt32Array()
	for st: Vector2i in starts:
		for d: Vector2i in _FLOOD_D:
			var x := posmod(st.x + d.x, ww)
			var y := st.y + d.y
			if y < 0 or y >= Defs.WORLD_H:
				continue
			var dcx := wrapi(x / n - scx + wc / 2, 0, wc) - wc / 2
			var dcy := y / n - scy
			var lab = _labm(world, scx + dcx, scy + dcy)
			if lab.is_empty():
				continue
			var l: int = lab[(y % n) * n + x % n]
			if l > 0:
				var nk := ((dcx + 64) * 128 + (dcy + 64)) * 4096 + l
				if not seen.has(nk):
					seen[nk] = true
					open.append(nk)
	var rx0 := reg.position.x
	var ry0 := reg.position.y
	var rx1 := reg.end.x
	var ry1 := reg.end.y
	var wants := not want.is_empty()
	var recs := {}                     # chunk (nk >> 12) -> [label -> block, label -> joins, block mask in reg, label -> cross]
	var rk := -1                       # the record in hand
	var lblk := PackedInt32Array()
	var adj: Array = []
	var bm := 0
	var crl: Array = []
	var i := 0
	while i < open.size():
		var v: int = open[i]
		i += 1
		if wants and want.has(v):
			return 1
		var ok := v >> 12
		if ok != rk:
			var rec = recs.get(ok)
			if rec == null:
				var dx := (ok >> 7) - 64
				var dy := (ok & 127) - 64
				var ck := (scy + dy) * wc + posmod(scx + dx, wc)
				var m := 0                 # blocks of this chunk inside reg (bit b: block b)
				for b in per * per:
					var bx := dx * per + b % per - sbx
					var by := dy * per + b / per - sby
					if bx >= rx0 and bx < rx1 and by >= ry0 and by < ry1:
						m |= 1 << b
				rec = [c.lblk[ck], c.adj[ck], m, _cross(world, scx, scy, dx, dy, ck, reg, sbx, sby)]
				recs[ok] = rec
			rk = ok
			lblk = rec[0]
			adj = rec[1]
			bm = rec[2]
			crl = rec[3]
		var l := v & 4095
		var base := v - l
		# Inside the chunk: neighbouring blocks' components.
		for nl: int in adj[l]:
			if (bm >> lblk[nl]) & 1 == 1:
				var nk := base + nl
				if not seen.has(nk):
					seen[nk] = true
					open.append(nk)
		# Across the chunk's four borders.
		var lst = crl[l]
		if lst != null:
			for nk: int in lst:
				if not seen.has(nk):
					seen[nk] = true
					open.append(nk)
	return 0

const _FLOOD_D := [Vector2i.ZERO, Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

## Per label of chunk (scx + dx, scy + dy) (key ck, labelled): its neighbours across the four borders (side 0 east,
## 1 south, 2 west, 3 north, each in `_border`'s pair order) that lie inside `reg`, as `_cnode` ints (null: none).
static func _cross(world, scx: int, scy: int, dx: int, dy: int, ck: int, reg: Rect2i, sbx: int, sby: int) -> Array:
	var c: Cache = world.path_cache
	var m: int = (c.adj[ck] as Array).size()
	var out: Array = []
	out.resize(m)
	var per := Defs.CHUNK_SIZE / BLOCK
	var wc := Defs.WORLD_WIDTH_CHUNKS
	for side in 4:
		var ox := dx - (1 if side == 2 else 0)
		var oy := dy - (1 if side == 3 else 0)
		var s := 0 if side == 0 or side == 2 else 1
		var mine := 1 if side >= 2 else 0
		var tx := dx + (1 if side == 0 else (-1 if side == 2 else 0))
		var ty := dy + (1 if side == 1 else (-1 if side == 3 else 0))
		var x0 := tx * per - sbx
		var y0 := ty * per - sby
		# Lane cit-warm2: a full flood (`_full`: never short, so the answer can't depend on this) skips a side whose
		# neighbour chunk has no block in `reg`: every pair below would be dropped, but `_border` would first generate
		# and label that chunk (seed 1 Normal tick 1411: 3 such chunks, a 6.3 ms citizens step on the cloud runner).
		if _full and not reg.intersects(Rect2i(x0, y0, per, per)):
			continue
		var pairs := _border(world, scx + ox, scy + oy, s)
		if pairs.is_empty():
			continue
		var tblk: PackedInt32Array = c.lblk[(scy + ty) * wc + posmod(scx + tx, wc)]
		var base := ((tx + 64) * 128 + (ty + 64)) * 4096
		var j := 0
		while j < pairs.size():
			var a: int = pairs[j + mine]
			var nl: int = pairs[j + 1 - mine]
			j += 2
			var b: int = tblk[nl]
			if reg.has_point(Vector2i(x0 + b % per, y0 + b / per)):
				var lst = out[a]
				if lst == null:
					lst = PackedInt32Array()
				lst.append(base + nl)
				out[a] = lst
	return out

## simfix4 (gatherers): for each tile of `rect` (row-major; x may cross the seam), 1 if a colonist can stand on one of
## its 8 neighbours on open ground joined to any of `starts` (a building's ring) inside the region of the starts and
## the rect (`_region`: their blocks + REGION_MARGIN), else 0. The tile itself doesn't count (gather goals are its
## neighbours, `Colony._tile_goals(p, false)`). Full labelling, so a pure function of the world (the cache only saves
## time). Empty starts or a region over REGION_MAX: all 1 (unknown counts as reachable, the old rule).
## perf5-pf: rows as bit masks (rect up to 61 wide; wider: tile by tile as before), the 8-neighbour test 3 shifts per
## row and 8 tiles written per store; same bytes.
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
	(world.path_cache as Cache).lm_gc = -1
	_short = false
	_full = true
	_lbudget = 1 << 30
	var seen := {}
	_flood(world, starts, reg, {}, seen)
	var n := Defs.CHUNK_SIZE
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var scx := posmod(s0.x, Defs.WORLD_W) / n
	var scy := floori(float(s0.y) / n)
	# Per chunk: its labels and a table label -> reached (packed lookups per tile, not dictionary ones).
	var w2 := w + 2
	var bits := w2 <= 63
	var on := PackedByteArray()
	var rows := PackedInt64Array()     # bits: row yy's on tiles, bit xx
	if bits:
		rows.resize(h + 2)
		rows.fill(0)
	else:
		on.resize(w2 * (h + 2))
	var tabs := {}
	for yy in h + 2:
		var y := rect.position.y - 1 + yy
		if y < 0 or y >= Defs.WORLD_H:
			continue
		var dcy := y / n - scy
		var row := (y % n) * n
		var xx := 0
		var mask := 0
		while xx < w2:
			var x := posmod(rect.position.x - 1 + xx, Defs.WORLD_W)
			var dcx := wrapi(x / n - scx + wc / 2, 0, wc) - wc / 2
			var lk := (dcx + 64) * 128 + dcy + 64
			var tab = tabs.get(lk)
			if tab == null:
				tab = _reach_tab(world, scx, scy, dcx, dcy, seen)
				tabs[lk] = tab
			var lab: PackedInt32Array = tab[0]
			var hit: PackedByteArray = tab[1]
			var run := mini(n - x % n, w2 - xx)     # tiles of this row left in this chunk
			if not lab.is_empty():
				var i0 := row + x % n
				if bits:
					for k in run:
						mask |= hit[lab[i0 + k]] << (xx + k)
				else:
					for k in run:
						on[yy * w2 + xx + k] = hit[lab[i0 + k]]
			xx += run
		if bits:
			rows[yy] = mask
	if not bits:
		for yy in h:
			for xx in w:
				var c := (yy + 1) * w2 + xx + 1
				if on[c - w2 - 1] + on[c - w2] + on[c - w2 + 1] + on[c - 1] + on[c + 1] + on[c + w2 - 1] + on[c + w2] \
						+ on[c + w2 + 1] > 0:
					out[yy * w + xx] = 1
		return out
	if _spread.is_empty():
		_spread.resize(256)
		for v in 256:
			var s := 0
			for b in 8:
				if (v >> b) & 1 == 1:
					s |= 1 << (8 * b)
			_spread[v] = s
	var sp := _spread
	var wmask := (1 << w) - 1
	for yy in h:
		# Output tile xx is centre (xx + 1, yy + 1) of the bordered grid: rows yy and yy + 2 at columns xx..xx + 2,
		# row yy + 1 at columns xx and xx + 2.
		var u: int = rows[yy] | rows[yy + 2]
		var c: int = rows[yy + 1]
		var r := (u | (u >> 1) | (u >> 2) | c | (c >> 2)) & wmask
		var o := yy * w
		var xx := 0
		if yy < h - 1 and w >= 8:       # 8 at a time (a write past the row's end is the next row's, written after)
			while xx < w:
				out.encode_s64(o + xx, sp[(r >> xx) & 255])
				xx += 8
		else:
			while xx < w:
				out[o + xx] = (r >> xx) & 1
				xx += 1
	return out

static var _spread := PackedInt64Array()   # byte v -> 8 bytes, byte b = bit b of v

## [labels, label -> 1 if its node was reached] for chunk (scx + dx, scy + dy).
static func _reach_tab(world, scx: int, scy: int, dx: int, dy: int, seen: Dictionary) -> Array:
	var hit := PackedByteArray()
	var lv = _labm(world, scx + dx, scy + dy)
	if lv.is_empty():
		return [PackedInt32Array(), hit]
	var lab: PackedInt32Array = lv
	var m: int = ((world.path_cache as Cache).adj[_ckey(scx + dx, scy + dy)] as Array).size()
	hit.resize(m)
	var base := ((dx + 64) * 128 + (dy + 64)) * 4096
	for l in range(1, m):
		if seen.has(base + l):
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
	var c: Cache = world.path_cache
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
			sig = (sig * 1000003 + int(c.ser.get(_ckey(cx, cy), -1)) + 7) & 0xffffffffffff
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
	var c := _sync_world(world)
	c.warm_calls += 1
	if c.warm_calls % WARM_EVERY != 0:
		return
	var n := Defs.CHUNK_SIZE
	var side := 2 * ORACLE_RC + 1
	var done := 0
	for tries in 3:
		c.warm_i = (c.warm_i + 1) % (side * side)
		var cx := posmod(start.x, Defs.WORLD_W) / n + c.warm_i % side - ORACLE_RC
		var cy := floori(float(start.y) / n) + c.warm_i / side - ORACLE_RC
		if cy < 0 or cy >= Defs.WORLD_HEIGHT_CHUNKS:
			continue
		var ck := _ckey(cx, cy)
		if not world.has_chunk(cx, cy) or (c.lab.has(ck) and c.snap[ck] == world.get_chunk(cx, cy) 				and c.sblk[ck] == c.blk.get(ck, PackedInt32Array())):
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

## lane tradeperf: ready ONE chunk of the component check's area for a search from `start` to `goals` ahead of need
## (the first chunk, row by row, of the area and one chunk round it, whose terrain is not generated yet or whose labels are stale): generate its terrain,
## or label it. Returns true if it did that work, false when the whole area is ready (or there is no area). Time
## only: the check's answer and every search's result are a pure function of the world, whatever the caches hold.
## Trade's caravans call it on a few spread ticks before their approach search (a cold area made the check answer
## "don't know", so a search for a storage out of reach used its whole 4000-node budget: ~16 ms on the cloud runner).
static func warm_area(world, start: Vector2i, goals: Dictionary) -> bool:
	if goals.is_empty():
		return false
	var reg := _region(start, goals)
	if reg.size.x == 0:
		return false
	var per := Defs.CHUNK_SIZE / BLOCK
	var sbx := posmod(start.x, Defs.WORLD_W) / BLOCK
	var sby := floori(float(start.y) / BLOCK)
	# The area's chunks plus one all round (the check reads the borders of every chunk it enters: `_cross`).
	var cx0 := floori(float(sbx + reg.position.x) / per) - 1
	var cx1 := floori(float(sbx + reg.end.x - 1) / per) + 1
	var cy0 := maxi(0, floori(float(sby + reg.position.y) / per) - 1)
	var cy1 := mini(Defs.WORLD_HEIGHT_CHUNKS - 1, floori(float(sby + reg.end.y - 1) / per) + 1)
	var c := _sync_world(world)
	var synced := false
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var wx := posmod(cx, Defs.WORLD_WIDTH_CHUNKS)
			if not world.has_chunk(wx, cy):
				world.get_chunk(wx, cy)
				return true
			if not synced:
				_sync(world)            # the building tiles the labels are checked against (as `connected` does)
				synced = true
			var ck := _ckey(wx, cy)
			if c.lab.has(ck) and c.snap[ck] == world.get_chunk(wx, cy) and c.sblk[ck] == c.blk.get(ck, PackedInt32Array()):
				continue
			_lbudget = 1
			_full = false
			_labels(world, wx, cy)
			return true
	return false

## lane creature-perf: true if the component check for a search from `start` to `goals` would need no new work: every
## chunk of its area and the ring round it (as `warm_area` readies them) has terrain and labels made from its current
## bytes and the building tiles last synced (no `_sync` here: that walks every blocked tile; a building placed since
## only makes this answer stale, never a search's result). Read-only (no terrain generated, nothing labelled); false
## when there is no area. Time only: callers use it to pick the cheaper of two orders that give the same answer.
static func area_ready(world, start: Vector2i, goals: Dictionary) -> bool:
	if goals.is_empty():
		return false
	var reg := _region(start, goals)
	if reg.size.x == 0:
		return false
	var per := Defs.CHUNK_SIZE / BLOCK
	var sbx := posmod(start.x, Defs.WORLD_W) / BLOCK
	var sby := floori(float(start.y) / BLOCK)
	var cx0 := floori(float(sbx + reg.position.x) / per) - 1
	var cx1 := floori(float(sbx + reg.end.x - 1) / per) + 1
	var cy0 := maxi(0, floori(float(sby + reg.position.y) / per) - 1)
	var cy1 := mini(Defs.WORLD_HEIGHT_CHUNKS - 1, floori(float(sby + reg.end.y - 1) / per) + 1)
	var c: Cache = world.path_cache
	if c == null:
		return false                    # nothing labelled in this world yet
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var wx := posmod(cx, Defs.WORLD_WIDTH_CHUNKS)
			if not world.has_chunk(wx, cy):
				return false
			var ck := _ckey(wx, cy)
			if not c.lab.has(ck) or c.snap[ck] != world.get_chunk(wx, cy) \
					or c.sblk[ck] != c.blk.get(ck, PackedInt32Array()):
				return false
	return true
