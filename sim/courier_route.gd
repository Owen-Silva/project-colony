extends RefCounted
## Courier land route planner (letters). Runs on the SENDER's client before the letter command is sent; the
## sim only checks the route's geometry (check()) and the host gates it against its map (land_ok()).
## Integers only, fixed tie-breaks, no time-dependent choices: the result is identical however a Job is
## sliced (step(1) repeated, step(2000) repeated, plan()), cold or warm chunk cache, any world instance.
##
## Search (hierarchical, all in a local FRAME centred on `from`'s chunk):
##   1. Coarse A* over (8x8 block, 4-way component) nodes inside the from/to block box + MARGIN_B blocks.
##      Unit cost per block step, weighted Manhattan h (f = 4g + 5h, w = 1.25: still complete inside the
##      window, so "no coarse route" = no land route in the window), ties by distance to the from->to line.
##      A chunk with no closed terrain and no buildings labels all 16 of its blocks open in one native count.
##   2. Fine tile A* (STEP_T straight / STEP_TD diagonal, no corner cutting) over the corridor = route blocks
##      plus their 8 neighbours. Guided by the coarse route: h = octile distance to the next waypoint (centre
##      of every WAYPT_K-th route block, last = `to`) + the octile length of the waypoint chain after it.
##      No fine cap: each corridor tile is expanded at most once, so the fine search is complete in the
##      corridor (and the corridor always holds a path, because the coarse route's components connect).
##
## Endpoints: the `from` and `to` tiles are treated as open even when blocked (a colony home tile is a building)
## or impassable. keys[0] == from and the last key == to; every tile in between is passable land, not in a
## building. Caps: MAX_REACH (Chebyshev from->to), MAX_COARSE nodes, MAX_BLOCKS labelled blocks, MAX_STEPS.
##
## Route string (encode/decode/check/land_ok): one char per step, keys[0] implicit, direction table
##   '0' E (+1, 0)   '1' SE (+1,+1)   '2' S (0,+1)   '3' SW (-1,+1)
##   '4' W (-1, 0)   '5' NW (-1,-1)   '6' N (0,-1)   '7' NE (+1,-1)       (x wraps east-west, y does not)
##
## Job is the inner class CourierRoute.Job (no separate file).

const Defs = preload("res://sim/defs.gd")

const STEP_T := 16               # = Letters.STEP_T (ticks per straight step)
const STEP_TD := 23              # = Letters.STEP_TD (ticks per diagonal step)
const GOAL_R := 2                # check(): the route's last tile must be within Chebyshev GOAL_R of `to`
const BLOCK := 8                 # component block side (tiles); label arrays assume 8 (64 tiles + 1 flag)
const CS := Defs.CHUNK_SIZE
const FRAME := 4096              # local frame (tiles) centred on `from`'s chunk; the search never leaves it
const FRAME_BW := FRAME / BLOCK  # 512 blocks
const HB := Defs.WORLD_H / BLOCK
const MAX_REACH := 1536
const MARGIN_B := 32
const MAX_BLOCKS := 2048
const MAX_COARSE := 2048
const MAX_STEPS := 4096
const WAYPT_K := 4               # fine guidance: one waypoint every WAYPT_K route blocks
const CHECK_EVERY := 32          # Job.step reads the clock every CHECK_EVERY work units
const CR_MAX := 1048575          # line-distance tie-break, clamped to 20 bits

const SIDE_X := [1, -1, 0, 0]    # east, west, south, north
const SIDE_Y := [0, 0, 1, -1]
const EDGE_A := [[7, 15, 23, 31, 39, 47, 55, 63], [0, 8, 16, 24, 32, 40, 48, 56],
	[56, 57, 58, 59, 60, 61, 62, 63], [0, 1, 2, 3, 4, 5, 6, 7]]
const EDGE_B := [[0, 8, 16, 24, 32, 40, 48, 56], [7, 15, 23, 31, 39, 47, 55, 63],
	[0, 1, 2, 3, 4, 5, 6, 7], [56, 57, 58, 59, 60, 61, 62, 63]]
const DIR_X := [1, 1, 0, -1, -1, -1, 0, 1]
const DIR_Y := [0, 1, 1, 1, 0, -1, -1, -1]
const D_OF := [5, 6, 7, 4, -1, 0, 3, 2, 1]   # index (dy+1)*3 + (dx+1) -> direction char value

## Debug/tests only (never read by the sim): [coarse nodes expanded, blocks labelled, fine tiles expanded,
## route blocks, chunks touched] of the last plan() call.
static var last_stats := PackedInt32Array([0, 0, 0, 0, 0])

static func plan(world, from: Vector2i, to: Vector2i) -> PackedInt32Array:
	var j := Job.new(world, from, to)
	while not j.step(1 << 40):
		pass
	last_stats = PackedInt32Array([j.cpops, j.nlab, j.fexp, j.rblocks, j.chunks.size()])
	return j.keys

static func encode(keys: PackedInt32Array) -> String:
	var n := keys.size()
	if n < 2:
		return ""
	var b := PackedByteArray()
	b.resize(n - 1)
	for i: int in range(1, n):
		var a := keys[i - 1]
		var c := keys[i]
		var dx := Defs.wrap_dx(c % Defs.WORLD_W, a % Defs.WORLD_W)
		var dy := c / Defs.WORLD_W - a / Defs.WORLD_W
		if absi(dx) > 1 or absi(dy) > 1 or (dx == 0 and dy == 0):
			return ""
		var d: int = D_OF[(dy + 1) * 3 + dx + 1]
		b[i - 1] = 48 + d
	return b.get_string_from_ascii()

## Keys including the start; empty on an empty route, > MAX_STEPS, a bad char, or a tile off the map (y).
static func decode(start: Vector2i, route: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	var b := route.to_ascii_buffer()
	var n := b.size()
	if n < 1 or n > MAX_STEPS or route.length() != n or start.y < 0 or start.y >= Defs.WORLD_H:
		return out
	var x := Defs.wrap_x(start.x)
	var y := start.y
	out.resize(n + 1)
	out[0] = y * Defs.WORLD_W + x
	for k: int in n:
		var d := b[k] - 48
		if d < 0 or d > 7:
			return PackedInt32Array()
		var ddx: int = DIR_X[d]
		var ddy: int = DIR_Y[d]
		x += ddx
		if x < 0:
			x += Defs.WORLD_W
		elif x >= Defs.WORLD_W:
			x -= Defs.WORLD_W
		y += ddy
		if y < 0 or y >= Defs.WORLD_H:
			return PackedInt32Array()
		out[k + 1] = y * Defs.WORLD_W + x
	return out

## GEOMETRY ONLY: 1..MAX_STEPS valid chars, every tile on the map, last tile within GOAL_R of `to`.
static func check(start: Vector2i, route: String, to: Vector2i) -> bool:
	var keys := decode(start, route)
	if keys.is_empty():
		return false
	var last := keys[keys.size() - 1]
	var dx := Defs.wrap_dx(to.x, last % Defs.WORLD_W)
	return maxi(absi(dx), absi(to.y - last / Defs.WORLD_W)) <= GOAL_R

## Host gate, read-only: "" when every step tile except the first and last (the two homes) is passable
## land and not inside a building, else the reason. Buildings are checked on every tile; terrain only in
## chunks the host already has loaded (world.has_chunk): it never generates a chunk, so it cannot change
## sim state or diff counts. Terrain in chunks the host has not loaded is trusted (same generator, same seed).
static func land_ok(world, start: Vector2i, route: String) -> String:
	var b := route.to_ascii_buffer()
	var n := b.size()
	if n < 1 or n > MAX_STEPS or route.length() != n:
		return "length"
	var y := start.y
	if y < 0 or y >= Defs.WORLD_H:
		return "start"
	var x := Defs.wrap_x(start.x)
	var blk: Dictionary = world.blocked
	var pa: Array = Defs.PASSABLE
	var ccx := -1
	var ccy := -1
	var bytes := PackedByteArray()
	var have := false
	for k: int in n:
		var d := b[k] - 48
		if d < 0 or d > 7:
			return "char"
		var ddx: int = DIR_X[d]
		var ddy: int = DIR_Y[d]
		x += ddx
		if x < 0:
			x += Defs.WORLD_W
		elif x >= Defs.WORLD_W:
			x -= Defs.WORLD_W
		y += ddy
		if y < 0 or y >= Defs.WORLD_H:
			return "edge"
		if k == n - 1:
			break
		if blk.has(y * Defs.WORLD_W + x):
			return "building"
		var cx := x / CS
		var cy := y / CS
		if cx != ccx or cy != ccy:
			ccx = cx
			ccy = cy
			have = world.has_chunk(cx, cy)
			if have:
				bytes = world.get_chunk(cx, cy)
		if have and not pa[bytes[(y % CS) * CS + x % CS]]:
			return "water"
	return ""


## Resumable, time-sliced route search. step(budget_usec) does work until the budget is spent (the clock is
## read every CHECK_EVERY work units, so pauses fall only between units) and returns true when finished.
class Job:
	extends RefCounted
	const PH_INIT := 0
	const PH_COARSE := 1
	const PH_COR := 2
	const PH_FINE := 3

	var done := false
	var keys := PackedInt32Array()     # empty = no land route
	var stats := {}                    # debug only
	var world
	var phase := PH_INIT
	var fromv := Vector2i.ZERO
	var tov := Vector2i.ZERO
	var ox := 0                        # world x of local x 0 (a multiple of CS: blocks never straddle chunks)
	var labs := {}                     # block key -> PackedByteArray(65): [0..63] labels (0 closed), [64] 1 = all open
	var chunks := {}                   # chunk key -> terrain bytes
	var copen := {}                    # chunk key -> true when the whole chunk is open
	var bchunks := {}                  # chunk keys holding building tiles
	var closed_ids: Array = []
	var full := PackedByteArray()
	var shut := PackedByteArray()
	var nlab := 0
	var cpops := 0
	var fexp := 0
	var rblocks := 0
	var nsteps := 0
	var _wk := 0
	# frame (local tiles / blocks)
	var sx := 0
	var sy := 0
	var tx := 0
	var ty := 0
	var ldx := 0
	var ldy := 0
	var lnorm := 1
	var sbk := -1
	var tbk := -1
	var si := 0
	var ti := 0
	var tbx := 0
	var tby := 0
	var wbx0 := 0
	var wbx1 := 0
	var wby0 := 0
	var wby1 := 0
	var hp := PackedInt64Array()       # binary heap: priorities
	var hn := PackedInt64Array()       # ... and nodes (ties: lower node first)
	# coarse
	var cg := {}
	var cpar := {}
	var cclosed := {}
	var cgoal := -1
	# corridor / fine (dense: slot = corridor block, node = slot * 64 + tile index)
	var ckeys := PackedInt32Array()
	var cidx := {}
	var cpos := 0
	var gx0 := 0
	var gy0 := 0
	var gw := 0
	var gh := 0
	var gslot := PackedInt32Array()
	var sbxa := PackedInt32Array()
	var sbya := PackedInt32Array()
	var snv := PackedInt32Array()
	var fopen := PackedByteArray()
	var fcl := PackedByteArray()
	var fg := PackedInt32Array()
	var fpar := PackedInt32Array()
	var rbx := PackedInt32Array()
	var rby := PackedInt32Array()
	var vxa := PackedInt32Array()
	var vya := PackedInt32Array()
	var vrem := PackedInt32Array()
	var snid := -1
	var tnid := -1
	var _nb := PackedInt32Array([-1, -1, -1, -1, -1, -1, -1, -1])

	func _init(w, from: Vector2i, to: Vector2i) -> void:
		world = w
		fromv = from
		tov = to

	func step(budget_usec: int) -> bool:
		if done:
			return true
		nsteps += 1
		var t0 := Time.get_ticks_usec()
		while not done:
			match phase:
				PH_INIT:
					_init_unit()
				PH_COARSE:
					_coarse_unit()
				PH_COR:
					_cor_unit()
				_:
					_fine_unit()
			_wk += 1
			if _wk >= CHECK_EVERY:
				_wk = 0
				if Time.get_ticks_usec() - t0 >= budget_usec:
					break
		return done

	func _finish(out: PackedInt32Array) -> void:
		keys = out
		done = true
		stats = {"coarse": cpops, "blocks": nlab, "fine": fexp, "route_blocks": rblocks,
			"chunks": chunks.size(), "slots": sbxa.size(), "steps": nsteps}
		hp = PackedInt64Array()
		hn = PackedInt64Array()

	func _init_unit() -> void:
		var fx := Defs.wrap_x(fromv.x)
		var fy := fromv.y
		var dxt := Defs.wrap_dx(tov.x, fx)
		if fy < 0 or fy >= Defs.WORLD_H or tov.y < 0 or tov.y >= Defs.WORLD_H \
				or maxi(absi(dxt), absi(tov.y - fy)) > MAX_REACH:
			_finish(PackedInt32Array())
			return
		if dxt == 0 and tov.y == fy:
			_finish(PackedInt32Array([fy * Defs.WORLD_W + fx]))
			return
		ox = fx - fx % CS - FRAME / 2
		full.resize(65)
		full.fill(1)
		shut.resize(65)
		shut.fill(0)
		var pa: Array = Defs.PASSABLE
		for t: int in pa.size():
			if not pa[t]:
				closed_ids.append(t)
		var bl: Dictionary = world.blocked
		for k: int in bl:
			bchunks[((k / Defs.WORLD_W) / CS) * Defs.WORLD_WIDTH_CHUNKS + (k % Defs.WORLD_W) / CS] = true
		sx = fx - ox
		sy = fy
		tx = sx + dxt
		ty = tov.y
		ldx = tx - sx
		ldy = ty - sy
		lnorm = maxi(1, maxi(absi(ldx), absi(ldy)))
		var sbx := sx >> 3
		var sby := sy >> 3
		tbx = tx >> 3
		tby = ty >> 3
		sbk = sby * FRAME_BW + sbx
		tbk = tby * FRAME_BW + tbx
		si = ((sy & 7) << 3) | (sx & 7)
		ti = ((ty & 7) << 3) | (tx & 7)
		wbx0 = maxi(0, mini(sbx, tbx) - MARGIN_B)
		wbx1 = mini(FRAME_BW - 1, maxi(sbx, tbx) + MARGIN_B)
		wby0 = maxi(0, mini(sby, tby) - MARGIN_B)
		wby1 = mini(HB - 1, maxi(sby, tby) + MARGIN_B)
		var ls := label(sbx, sby)
		var lt := label(tbx, tby)
		var snode := (sbk << 6) | ls[si]
		cgoal = (tbk << 6) | lt[ti]
		cg[snode] = 0
		_push(_cprio(sbx, sby, 0), snode)
		phase = PH_COARSE

	## Labels of local block (bx, by): 4-way components of its open tiles, numbered in row-major order of
	## their first tile; a fully open block is the shared `full` array. The from/to tiles count as open.
	func label(bx: int, by: int) -> PackedByteArray:
		var bk := by * FRAME_BW + bx
		var have = labs.get(bk)
		if have != null:
			return have
		nlab += 1
		_wk += 2
		if by < 0 or by >= HB:
			labs[bk] = shut
			return shut
		var y0 := by * BLOCK
		var wx0 := posmod(bx * BLOCK + ox, Defs.WORLD_W)
		var cx := wx0 / CS
		var cy := y0 / CS
		var ck := cy * Defs.WORLD_WIDTH_CHUNKS + cx
		var hasb := bchunks.has(ck)
		var bytes = chunks.get(ck)
		if bytes == null:
			bytes = world.get_chunk(cx, cy)
			chunks[ck] = bytes
			_wk += CHECK_EVERY
			var op := not hasb
			if op:
				for t: int in closed_ids:
					if bytes.count(t) > 0:
						op = false
						break
			copen[ck] = op
		if copen[ck]:
			labs[bk] = full
			return full
		var base := (y0 % CS) * CS + (wx0 % CS)
		if not hasb:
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
		for i: int in 64:
			var r := i >> 3
			var c := i & 7
			var o := 0
			if pa[bytes[base + r * CS + c]]:
				if not hasb or not blk.has((y0 + r) * Defs.WORLD_W + wx0 + c):
					o = 1
			om[i] = o
		if bk == sbk:
			om[si] = 1
		if bk == tbk:
			om[ti] = 1
		if om.count(1) == 64:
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
				var j := st[st.size() - 1]
				st.resize(st.size() - 1)
				var c := j & 7
				if c < 7 and om[j + 1] == 1 and lab[j + 1] == 0:
					lab[j + 1] = m
					st.append(j + 1)
				if c > 0 and om[j - 1] == 1 and lab[j - 1] == 0:
					lab[j - 1] = m
					st.append(j - 1)
				if j < 56 and om[j + 8] == 1 and lab[j + 8] == 0:
					lab[j + 8] = m
					st.append(j + 8)
				if j >= 8 and om[j - 8] == 1 and lab[j - 8] == 0:
					lab[j - 8] = m
					st.append(j - 8)
		labs[bk] = lab
		return lab

	func _push(p: int, n: int) -> void:
		var i := hp.size()
		hp.append(p)
		hn.append(n)
		while i > 0:
			var up := (i - 1) >> 1
			var pp := hp[up]
			if pp < p or (pp == p and hn[up] <= n):
				break
			hp[i] = pp
			hn[i] = hn[up]
			i = up
		hp[i] = p
		hn[i] = n

	func _pop() -> int:
		var top := hn[0]
		var last := hp.size() - 1
		var p := hp[last]
		var n := hn[last]
		hp.resize(last)
		hn.resize(last)
		if last > 0:
			var i := 0
			while true:
				var c := 2 * i + 1
				if c >= last:
					break
				if c + 1 < last and (hp[c + 1] < hp[c] or (hp[c + 1] == hp[c] and hn[c + 1] < hn[c])):
					c += 1
				if hp[c] > p or (hp[c] == p and hn[c] >= n):
					break
				hp[i] = hp[c]
				hn[i] = hn[c]
				i = c
			hp[i] = p
			hn[i] = n
		return top

	func _cprio(bx: int, by: int, g: int) -> int:
		var h := absi(bx - tbx) + absi(by - tby)
		var cx := bx * BLOCK + 4 - sx
		var cy := by * BLOCK + 4 - sy
		var cr := mini(absi(cx * ldy - cy * ldx) / lnorm, CR_MAX)
		return ((g * 4 + h * 5) << 40) | (cr << 20) | mini(h, CR_MAX)

	func _coarse_unit() -> void:
		if hp.is_empty():
			_finish(PackedInt32Array())
			return
		var node := _pop()
		if cclosed.has(node):
			return
		cclosed[node] = true
		cpops += 1
		if cpops > MAX_COARSE or nlab > MAX_BLOCKS:
			_finish(PackedInt32Array())
			return
		if node == cgoal:
			_route(node)
			return
		var c := node & 63
		var bk := node >> 6
		var bx := bk % FRAME_BW
		var by := bk / FRAME_BW
		var la := label(bx, by)
		var g: int = cg[node]
		for s: int in 4:
			var nx: int = bx + SIDE_X[s]
			var ny: int = by + SIDE_Y[s]
			if nx < wbx0 or nx > wbx1 or ny < wby0 or ny > wby1:
				continue
			var lb := label(nx, ny)
			var ea: Array = EDGE_A[s]
			var eb: Array = EDGE_B[s]
			var seen := 0
			for j: int in 8:
				if la[ea[j]] != c:
					continue
				var b: int = lb[eb[j]]
				if b == 0 or (seen & (1 << b)) != 0:
					continue
				seen |= 1 << b
				var m := ((ny * FRAME_BW + nx) << 6) | b
				if cclosed.has(m):
					continue
				var og = cg.get(m)
				if og != null and og <= g + 1:
					continue
				cg[m] = g + 1
				cpar[m] = node
				_push(_cprio(nx, ny, g + 1), m)

	## Coarse route found: list its blocks, build the corridor (route blocks + 8 neighbours, each tagged with
	## the highest route index it touches) and size the dense fine arrays.
	func _route(goal: int) -> void:
		var chain := PackedInt32Array()
		var n = goal
		while n != null:
			chain.append(n >> 6)
			n = cpar.get(n)
		chain.reverse()
		rblocks = chain.size()
		rbx.resize(rblocks)
		rby.resize(rblocks)
		for i: int in rblocks:
			rbx[i] = chain[i] % FRAME_BW
			rby[i] = chain[i] / FRAME_BW
		var bx0 := FRAME_BW
		var bx1 := -1
		var by0 := HB
		var by1 := -1
		for i: int in rblocks:
			for dy: int in range(-1, 2):
				var by := rby[i] + dy
				if by < 0 or by >= HB:
					continue
				for dx: int in range(-1, 2):
					var bx := rbx[i] + dx
					if bx < 0 or bx >= FRAME_BW:
						continue
					var k := by * FRAME_BW + bx
					if not cidx.has(k):
						ckeys.append(k)
					cidx[k] = i
					bx0 = mini(bx0, bx)
					bx1 = maxi(bx1, bx)
					by0 = mini(by0, by)
					by1 = maxi(by1, by)
		gx0 = bx0
		gy0 = by0
		gw = bx1 - bx0 + 1
		gh = by1 - by0 + 1
		gslot.resize(gw * gh)
		gslot.fill(-1)
		var ns := ckeys.size()
		sbxa.resize(ns)
		sbya.resize(ns)
		snv.resize(ns)
		for s: int in ns:
			var k := ckeys[s]
			sbxa[s] = k % FRAME_BW
			sbya[s] = k / FRAME_BW
			gslot[(sbya[s] - gy0) * gw + sbxa[s] - gx0] = s
		fopen.resize(ns * 64)
		fopen.fill(0)
		fcl.resize(ns * 64)
		fcl.fill(0)
		fg.resize(ns * 64)
		fg.fill(0x7fffffff)
		fpar.resize(ns * 64)
		fpar.fill(-1)
		hp = PackedInt64Array()
		hn = PackedInt64Array()
		cpos = 0
		phase = PH_COR

	func _cor_unit() -> void:
		var k := ckeys[cpos]
		var lab := label(k % FRAME_BW, k / FRAME_BW)
		var base := cpos << 6
		if lab[64] == 1:
			for i: int in 64:
				fopen[base + i] = 1
		else:
			for i: int in 64:
				if lab[i] != 0:
					fopen[base + i] = 1
		cpos += 1
		if cpos < ckeys.size():
			return
		# waypoints: centre of every WAYPT_K-th route block, then `to`; vrem = chain length after each
		var j := WAYPT_K
		while j < rblocks - 1:
			vxa.append(rbx[j] * BLOCK + 4)
			vya.append(rby[j] * BLOCK + 4)
			j += WAYPT_K
		vxa.append(tx)
		vya.append(ty)
		var nv := vxa.size()
		vrem.resize(nv)
		vrem[nv - 1] = 0
		for q: int in range(nv - 2, -1, -1):
			var ax := absi(vxa[q] - vxa[q + 1])
			var ay := absi(vya[q] - vya[q + 1])
			vrem[q] = STEP_T * maxi(ax, ay) + (STEP_TD - STEP_T) * mini(ax, ay) + vrem[q + 1]
		for s: int in ckeys.size():
			var ci: int = cidx[ckeys[s]]
			snv[s] = mini(ci / WAYPT_K, nv - 1)
		snid = _tid(sx, sy)
		tnid = _tid(tx, ty)
		if snid < 0 or tnid < 0:
			_finish(PackedInt32Array())
			return
		fg[snid] = 0
		_push(0, snid)
		phase = PH_FINE

	func _tid(nx: int, ny: int) -> int:
		var gx := (nx >> 3) - gx0
		var gy := (ny >> 3) - gy0
		if gx < 0 or gy < 0 or gx >= gw or gy >= gh:
			return -1
		var s := gslot[gy * gw + gx]
		if s < 0:
			return -1
		var id := (s << 6) | ((ny & 7) << 3) | (nx & 7)
		if fopen[id] == 0:
			return -1
		return id

	func _fine_unit() -> void:
		if hp.is_empty():
			_finish(PackedInt32Array())
			return
		var nid := _pop()
		if fcl[nid] == 1:
			return
		fcl[nid] = 1
		fexp += 1
		if nid == tnid:
			_trace()
			return
		var s := nid >> 6
		var x := sbxa[s] * BLOCK + (nid & 7)
		var y := sbya[s] * BLOCK + ((nid >> 3) & 7)
		var g := fg[nid]
		for d: int in 8:
			_nb[d] = _tid(x + DIR_X[d], y + DIR_Y[d])
		for d: int in 8:
			var m := _nb[d]
			if m < 0 or fcl[m] == 1:
				continue
			var cost := STEP_T
			if d & 1:
				if _nb[d - 1] < 0 or _nb[(d + 1) & 7] < 0:
					continue
				cost = STEP_TD
			var ng := g + cost
			if ng >= fg[m]:
				continue
			fg[m] = ng
			fpar[m] = nid
			var mx: int = x + DIR_X[d]
			var my: int = y + DIR_Y[d]
			var v := snv[m >> 6]
			var ax := absi(mx - vxa[v])
			var ay := absi(my - vya[v])
			var h := STEP_T * maxi(ax, ay) + (STEP_TD - STEP_T) * mini(ax, ay) + vrem[v]
			var cr := mini(absi((mx - sx) * ldy - (my - sy) * ldx) / lnorm, CR_MAX)
			_push(((ng + h) << 40) | (cr << 20) | mini(h, CR_MAX), m)

	func _trace() -> void:
		var out := PackedInt32Array()
		var n := tnid
		while n >= 0:
			var s := n >> 6
			out.append(Defs.tkey(sbxa[s] * BLOCK + (n & 7) + ox, sbya[s] * BLOCK + ((n >> 3) & 7)))
			n = fpar[n]
		out.reverse()
		if out.size() - 1 > MAX_STEPS:
			out = PackedInt32Array()
		_finish(out)
