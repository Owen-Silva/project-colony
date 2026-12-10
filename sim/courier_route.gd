extends RefCounted
## Courier routes (letters, v0.2.0): a full land path between two colonies 250-600 tiles apart.
##
## plan(world, from, to) -> PackedInt32Array of Defs.tkey tile keys in walking order: keys[0] = from (when passable),
## every step to an 8-neighbour (wrap-aware), every tile passable, no corner cutting (a diagonal step needs both
## orthogonal neighbours passable), the last tile passable and within Chebyshev 2 of `to`. Empty = no land route.
## Deterministic (integers only, fixed tie-breaks) and computed in one call (no state kept between calls).
##
## How (letters-route lane): hierarchical, two searches.
## 1. Coarse: A* over open-ground components. The world is cut into BLOCK x BLOCK tile blocks (BLOCK = Pathfind.BLOCK,
##    so blocks never straddle a chunk); each block's open tiles (passable terrain, no building: world.passable) get
##    4-way component labels (= Pathfind's component rule: 8-way moves without corner cutting connect exactly the
##    4-way components). A node is (block, component); it joins the components of the 4 neighbouring blocks that
##    touch it across the shared edge. Cost 1 per block step, Manhattan heuristic to the goal's blocks. Its answer is
##    exact: a coarse route means a 4-way tile path inside its components, and no coarse route means no land route
##    inside the window.
## 2. Fine: tile A* (steps STEP_T / STEP_TD, octile heuristic to the Chebyshev-2 goal box) inside the corridor = the
##    route's blocks and their 8 neighbouring blocks (>= 24 tiles wide), so it always finds a path when the coarse
##    search did, and walks the shortest line the corridor allows.
## Tie-breaks (both levels): lower f, then nearer the straight from->to line (so open ground gives a Bresenham-like
## line, no zig-zag), then lower h, then lower node id. No floats; Dictionaries are only looked up, never iterated.
##
## Determinism / caches: the labels are computed per call from world.get_chunk bytes + world.blocked only (the same
## bytes cold or warm: a chunk is generated from the seed and the player diffs re-applied, also after a save/load).
## Pathfind's own component cache is NOT used: it is lazy and budgeted (_lbudget, has_chunk gate), so a route built
## on it could differ cold vs warm. Nothing here is kept between calls except the debug `stats`.
##
## Bounded work (hard caps; over any of them the answer is "no route", i.e. empty):
##   MAX_REACH  1536 tiles Chebyshev between from and to;
##   MAX_BLOCKS 2048 blocks labelled per call (coarse search + corridor) = 131072 tiles read at most;
##   MAX_COARSE 2048 coarse nodes expanded;
##   MAX_FINE   12000 tiles expanded by the corridor A*.
## The coarse window is the from/to block box plus MARGIN_B blocks (256 tiles) on every side.

const Defs = preload("res://sim/defs.gd")

const STEP_T := 16               # = Letters.STEP_T (ticks per straight step)
const STEP_TD := 23              # = Letters.STEP_TD (ticks per diagonal step)
const GOAL_R := 2                # the route ends at the first tile reached within Chebyshev GOAL_R of `to`
const BLOCK := 8                 # component block side (tiles); the label arrays below assume 8 (64 tiles + 1 flag)
const CS := Defs.CHUNK_SIZE
const FRAME := 4096              # local frame (tiles) centred on `from`'s chunk; the search never leaves it
const FRAME_BW := FRAME / BLOCK  # 512 blocks
const HB := Defs.WORLD_H / BLOCK
const MAX_REACH := 1536
const MARGIN_B := 32
const MAX_BLOCKS := 2048
const MAX_COARSE := 2048
const MAX_FINE := 12000
const CR_MAX := 1048575          # line-distance tie-break, clamped to 20 bits

const SIDE_X := [1, -1, 0, 0]    # east, west, south, north
const SIDE_Y := [0, 0, 1, -1]
const EDGE_A := [[7, 15, 23, 31, 39, 47, 55, 63], [0, 8, 16, 24, 32, 40, 48, 56],
	[56, 57, 58, 59, 60, 61, 62, 63], [0, 1, 2, 3, 4, 5, 6, 7]]
const EDGE_B := [[0, 8, 16, 24, 32, 40, 48, 56], [7, 15, 23, 31, 39, 47, 55, 63],
	[0, 1, 2, 3, 4, 5, 6, 7], [56, 57, 58, 59, 60, 61, 62, 63]]

## Debug/tests only (never read by the sim): [coarse nodes expanded, blocks labelled, fine tiles expanded,
## route blocks, chunks touched] of the last call.
static var stats := PackedInt32Array([0, 0, 0, 0, 0])

static func plan(world, from: Vector2i, to: Vector2i) -> PackedInt32Array:
	stats = PackedInt32Array([0, 0, 0, 0, 0])
	var fx := Defs.wrap_x(from.x)
	var fy := from.y
	var dxt := Defs.wrap_dx(to.x, fx)
	if fy < 0 or fy >= Defs.WORLD_H or maxi(absi(dxt), absi(to.y - fy)) > MAX_REACH:
		return PackedInt32Array()
	var run := Run.new(world, fx - fx % CS - FRAME / 2)
	var out := run.solve(fx, fy, dxt, to.y)
	stats = PackedInt32Array([run.cpops, run.nlab, run.fexp, run.rblocks, run.chunks.size()])
	return out


class Run:
	extends RefCounted
	var world
	var ox := 0                  # world x of local x 0 (a multiple of CS: blocks never straddle chunks)
	var labs := {}               # block key -> PackedByteArray(65): [0..63] labels (0 closed), [64] 1 = all open
	var chunks := {}             # chunk key -> terrain bytes (world.get_chunk)
	var copen := {}              # chunk key -> true when no building tile lies in it
	var bchunks := {}            # chunk keys holding building tiles
	var closed_ids: Array = []   # impassable terrain ids
	var full := PackedByteArray()
	var nlab := 0
	var cpops := 0
	var fexp := 0
	var rblocks := 0
	# search frame (local tiles / blocks)
	var sx := 0
	var sy := 0
	var tx := 0
	var ty := 0
	var ldx := 0
	var ldy := 0
	var lnorm := 1
	var sbx := 0
	var sby := 0
	var gbx0 := 0
	var gbx1 := 0
	var gby0 := 0
	var gby1 := 0
	var hp := PackedInt64Array()  # binary heap: priorities
	var hn := PackedInt64Array()  # ... and their nodes (ties: lower node first)
	var cor := {}                # fine: corridor block key -> labels
	var fg := {}
	var fpar := {}
	var fdone := {}
	var _cpar := {}               # coarse: node -> parent node

	func _init(w, origin: int) -> void:
		world = w
		ox = origin
		full.resize(65)
		full.fill(1)
		var pa: Array = Defs.PASSABLE
		for t: int in pa.size():
			if not pa[t]:
				closed_ids.append(t)
		var bl: Dictionary = world.blocked
		for k: int in bl:
			var wx := k % Defs.WORLD_W
			bchunks[((k / Defs.WORLD_W) / CS) * Defs.WORLD_WIDTH_CHUNKS + wx / CS] = true

	## Labels of local block (bx, by) (bx in 0..FRAME_BW-1): 4-way components of its open tiles, numbered in
	## row-major order of their first tile; a fully open block is the shared `full` array (one component).
	func label(bx: int, by: int) -> PackedByteArray:
		var bk := by * FRAME_BW + bx
		var have = labs.get(bk)
		if have != null:
			return have
		nlab += 1
		var y0 := by * BLOCK
		if by < 0 or by >= HB:
			var shut := PackedByteArray()
			shut.resize(65)
			shut.fill(0)
			labs[bk] = shut
			return shut
		var wx0 := posmod(bx * BLOCK + ox, Defs.WORLD_W)
		var cx := wx0 / CS
		var cy := y0 / CS
		var ck := cy * Defs.WORLD_WIDTH_CHUNKS + cx
		var bytes = chunks.get(ck)
		if bytes == null:
			bytes = world.get_chunk(cx, cy)
			chunks[ck] = bytes
		var base := (y0 % CS) * CS + (wx0 % CS)
		var hasb := bchunks.has(ck)
		if not hasb:
			# fast path: no closed terrain id in any of the block's 8 rows (native counts) -> one component
			var allo := true
			for r: int in BLOCK:
				var row: PackedByteArray = bytes.slice(base + r * CS, base + r * CS + BLOCK)
				for t: int in closed_ids:
					if row.count(t) > 0:
						allo = false
						break
				if not allo:
					break
			if allo:
				labs[bk] = full
				return full
		var pa: Array = Defs.PASSABLE
		var blk: Dictionary = world.blocked
		var om := PackedByteArray()
		om.resize(64)
		var nopen := 0
		for i: int in 64:
			var r := i >> 3
			var c := i & 7
			var o := 0
			if pa[bytes[base + r * CS + c]]:
				if not hasb or not blk.has((y0 + r) * Defs.WORLD_W + wx0 + c):
					o = 1
					nopen += 1
			om[i] = o
		if nopen == 64:
			labs[bk] = full
			return full
		var lab := PackedByteArray()
		lab.resize(65)
		lab.fill(0)
		var m := 0
		var st := PackedInt32Array()
		for i: int in 64:
			if om[i] == 0 or lab[i] != 0:
				continue
			m += 1
			lab[i] = m
			st.append(i)
			while not st.is_empty():
				var j: int = st[st.size() - 1]
				st.resize(st.size() - 1)
				var c := j & 7
				if c > 0 and om[j - 1] == 1 and lab[j - 1] == 0:
					lab[j - 1] = m
					st.append(j - 1)
				if c < 7 and om[j + 1] == 1 and lab[j + 1] == 0:
					lab[j + 1] = m
					st.append(j + 1)
				if j >= 8 and om[j - 8] == 1 and lab[j - 8] == 0:
					lab[j - 8] = m
					st.append(j - 8)
				if j < 56 and om[j + 8] == 1 and lab[j + 8] == 0:
					lab[j + 8] = m
					st.append(j + 8)
		labs[bk] = lab
		return lab

	# --- heap (priority, then node) ---
	func push(p: int, n: int) -> void:
		var i := hp.size()
		hp.append(p)
		hn.append(n)
		while i > 0:
			var up := (i - 1) >> 1
			var pp: int = hp[up]
			if pp < p or (pp == p and hn[up] < n):
				break
			hp[i] = pp
			hn[i] = hn[up]
			i = up
		hp[i] = p
		hn[i] = n

	func pop() -> int:
		var top: int = hn[0]
		var last := hp.size() - 1
		var p: int = hp[last]
		var n: int = hn[last]
		hp.resize(last)
		hn.resize(last)
		if last > 0:
			var i := 0
			while true:
				var c := 2 * i + 1
				if c >= last:
					break
				var cp: int = hp[c]
				var cn: int = hn[c]
				if c + 1 < last:
					var rp: int = hp[c + 1]
					var rn: int = hn[c + 1]
					if rp < cp or (rp == cp and rn < cn):
						c += 1
						cp = rp
						cn = rn
				if p < cp or (p == cp and n < cn):
					break
				hp[i] = cp
				hn[i] = cn
				i = c
			hp[i] = p
			hn[i] = n
		return top

	func cprio(g: int, bx: int, by: int) -> int:
		var h := maxi(maxi(gbx0 - bx, bx - gbx1), 0) + maxi(maxi(gby0 - by, by - gby1), 0)
		var cr := absi((bx - sbx) * ldy - (by - sby) * ldx) * 8 / lnorm
		if cr > CR_MAX:
			cr = CR_MAX
		return ((g + h) << 40) | (cr << 20) | h

	func solve(fx: int, fy: int, dxt: int, toy: int) -> PackedInt32Array:
		var out := PackedInt32Array()
		sx = fx - ox
		sy = fy
		tx = sx + dxt
		ty = toy
		ldx = tx - sx
		ldy = ty - sy
		lnorm = absi(ldx) + absi(ldy) + 1
		sbx = sx / BLOCK
		sby = sy / BLOCK
		var sl: int = label(sbx, sby)[(sy % BLOCK) * BLOCK + sx % BLOCK]
		if sl == 0:
			return out
		# goal nodes: the components holding an open tile of the goal box
		var gy0 := maxi(ty - GOAL_R, 0)
		var gy1 := mini(ty + GOAL_R, Defs.WORLD_H - 1)
		if gy0 > gy1:
			return out
		var goals := {}
		for gy: int in range(gy0, gy1 + 1):
			for gx: int in range(tx - GOAL_R, tx + GOAL_R + 1):
				var l: int = label(gx / BLOCK, gy / BLOCK)[(gy % BLOCK) * BLOCK + gx % BLOCK]
				if l > 0:
					goals[((gy / BLOCK) * FRAME_BW + gx / BLOCK) * 64 + l] = true
		if goals.is_empty():
			return out
		gbx0 = (tx - GOAL_R) / BLOCK
		gbx1 = (tx + GOAL_R) / BLOCK
		gby0 = gy0 / BLOCK
		gby1 = gy1 / BLOCK
		var found := coarse(sl, goals)
		if found < 0:
			return out
		# corridor: the route's blocks and their 8 neighbours
		var n0 := (sby * FRAME_BW + sbx) * 64 + sl
		var node := found
		var cpar: Dictionary = _cpar
		while true:
			rblocks += 1
			var bk := node / 64
			var bx := bk % FRAME_BW
			var by := bk / FRAME_BW
			for oy: int in range(-1, 2):
				var cby := by + oy
				if cby < 0 or cby >= HB:
					continue
				for oxx: int in range(-1, 2):
					var cbx := bx + oxx
					var ck := cby * FRAME_BW + cbx
					if not cor.has(ck):
						cor[ck] = label(cbx, cby)
			if nlab > MAX_BLOCKS:
				return out
			if node == n0:
				break
			node = cpar[node]
		return fine()


	## Coarse A* from the start component to any goal component; the goal node reached, or -1.
	func coarse(sl: int, goals: Dictionary) -> int:
		var wx0 := maxi(mini(sbx, gbx0) - MARGIN_B, 0)
		var wx1 := mini(maxi(sbx, gbx1) + MARGIN_B, FRAME_BW - 1)
		var wy0 := maxi(mini(sby, gby0) - MARGIN_B, 0)
		var wy1 := mini(maxi(sby, gby1) + MARGIN_B, HB - 1)
		var g := {}
		var done := {}
		var n0 := (sby * FRAME_BW + sbx) * 64 + sl
		g[n0] = 0
		push(cprio(0, sbx, sby), n0)
		var succ := PackedInt32Array()
		while not hp.is_empty():
			var n := pop()
			if done.has(n):
				continue
			done[n] = true
			if goals.has(n):
				hp.clear()
				hn.clear()
				return n
			cpops += 1
			if cpops > MAX_COARSE:
				return -1
			var l := n % 64
			var bk := n / 64
			var bx := bk % FRAME_BW
			var by := bk / FRAME_BW
			var lab := label(bx, by)
			var g1: int = g[n] + 1
			for side: int in 4:
				var nbx: int = bx + SIDE_X[side]
				var nby: int = by + SIDE_Y[side]
				if nbx < wx0 or nbx > wx1 or nby < wy0 or nby > wy1:
					continue
				var nl := label(nbx, nby)
				if nlab > MAX_BLOCKS:
					return -1
				succ.resize(0)
				if lab[64] == 1 and nl[64] == 1:
					succ.append(1)
				else:
					var ea: Array = EDGE_A[side]
					var eb: Array = EDGE_B[side]
					for k: int in BLOCK:
						if lab[ea[k]] == l:
							var l2: int = nl[eb[k]]
							if l2 > 0 and not succ.has(l2):
								succ.append(l2)
				var nbk := nby * FRAME_BW + nbx
				for l2: int in succ:
					var n2 := nbk * 64 + l2
					if done.has(n2):
						continue
					var og = g.get(n2)
					if og != null and og <= g1:
						continue
					g[n2] = g1
					_cpar[n2] = n
					push(cprio(g1, nbx, nby), n2)
		return -1

	func op(x: int, y: int) -> bool:
		var lb = cor.get((y >> 3) * FRAME_BW + (x >> 3))
		return lb != null and lb[((y & 7) << 3) | (x & 7)] > 0

	func frelax(n2: int, x2: int, y2: int, g2: int, par: int) -> void:
		if fdone.has(n2):
			return
		var og = fg.get(n2)
		if og != null and og <= g2:
			return
		fg[n2] = g2
		fpar[n2] = par
		var ax := maxi(absi(x2 - tx) - GOAL_R, 0)
		var ay := maxi(absi(y2 - ty) - GOAL_R, 0)
		var h := STEP_T * maxi(ax, ay) + (STEP_TD - STEP_T) * mini(ax, ay)
		var cr := absi((x2 - sx) * ldy - (y2 - sy) * ldx) * 16 / lnorm
		if cr > CR_MAX:
			cr = CR_MAX
		push(((g2 + h) << 40) | (cr << 20) | h, n2)

	## Tile A* inside the corridor; the path as world tile keys, or empty over MAX_FINE.
	func fine() -> PackedInt32Array:
		var out := PackedInt32Array()
		hp.clear()
		hn.clear()
		var s0 := sy * FRAME + sx
		frelax(s0, sx, sy, 0, -1)
		var goal := -1
		while not hp.is_empty():
			var n := pop()
			if fdone.has(n):
				continue
			fdone[n] = true
			var x := n % FRAME
			var y := n / FRAME
			if absi(x - tx) <= GOAL_R and absi(y - ty) <= GOAL_R:
				goal = n
				break
			fexp += 1
			if fexp > MAX_FINE:
				return out
			var gn: int = fg[n]
			var ope := op(x + 1, y)
			var opw := op(x - 1, y)
			var ops := op(x, y + 1)
			var opn := op(x, y - 1)
			if ope:
				frelax(n + 1, x + 1, y, gn + STEP_T, n)
			if opw:
				frelax(n - 1, x - 1, y, gn + STEP_T, n)
			if ops:
				frelax(n + FRAME, x, y + 1, gn + STEP_T, n)
			if opn:
				frelax(n - FRAME, x, y - 1, gn + STEP_T, n)
			if ope and ops and op(x + 1, y + 1):
				frelax(n + FRAME + 1, x + 1, y + 1, gn + STEP_TD, n)
			if opw and ops and op(x - 1, y + 1):
				frelax(n + FRAME - 1, x - 1, y + 1, gn + STEP_TD, n)
			if ope and opn and op(x + 1, y - 1):
				frelax(n - FRAME + 1, x + 1, y - 1, gn + STEP_TD, n)
			if opw and opn and op(x - 1, y - 1):
				frelax(n - FRAME - 1, x - 1, y - 1, gn + STEP_TD, n)
		if goal < 0:
			return out
		var rev := PackedInt32Array()
		var cur := goal
		while cur >= 0:
			rev.append(Defs.tkey(cur % FRAME + ox, cur / FRAME))
			cur = fpar[cur]
		for i: int in range(rev.size() - 1, -1, -1):
			out.append(rev[i])
		return out
