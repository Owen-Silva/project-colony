extends RefCounted
## Lane way-cheap: Pathfind.find's answer to "is there a way", worked out ahead of the tick that asks, a slice a tick
## (Colony._warm_way, while a look for rock, coal or ore farther out waits). Held by the World (World.way_ahead).
## A CACHE, never saved and never hashed: `answer` says yes or no only where a whole search in that very tick would say
## the same, and "don't know" otherwise (then the caller runs that search). So a computer that joined or loaded in the
## middle of a wait, and has nothing here, gets the same answer in the same tick.
## Why it is the same: the search reads the ground only from its own copies of the chunks (terrain and building tiles,
## taken when it first gets to a chunk), and `answer` compares every copy with the ground as it is now. All equal = each
## tile it read is what a search now would read, and the loop is Pathfind._find_win's: same area, same neighbour order,
## same queue order, same count of nodes. One ground tile that differs = the search counts for nothing.
## It has its own arrays: Pathfind's belong to the searches of the running tick.
const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")

const NODES := 60            # nodes one slice opens
const NODES_MOST := 180      # and at most, when the time left is short (_piece)
const SPARE := 20            # ticks before it is asked a search should be over (_piece)
const PER_TILE := 50         # nodes a way takes for each tile it is long, about
const W := 512               # its window (Pathfind's is 320): a place farther out fits too, where that search uses dictionaries
const HALF := 256
const KEEP := 1500           # ticks after its due tick a question nobody asked is dropped
const JOBS_MAX := 64
const ASIDE_MOST := 2        # searches that may wait half done for one asked sooner (each keeps its arrays)
const REWARM := 32           # ticks after which the ground made ready is looked over again (the world drops chunks)
const LOOK_EVERY := 8        # ticks between two looks over the copies while towns build
const SHUT := 4              # a terrain nobody walks on (Defs.PASSABLE): stands for a building tile in the copies

const OPEN := 0              # Job.state: not searched to the end yet
const YES := 1
const NO := 2
const LOST := 3              # it left the window: only the whole search knows

class Job extends RefCounted:
	var start := Vector2i()
	var aim := Vector2i()
	var goals := PackedInt64Array()
	var nodes := 0
	var due := 0             # the tick it is asked, about (the order of work only)
	var state := OPEN
	var opened := 0          # nodes its search has opened
	var again := 0           # times it began again because the ground changed
	var ready := -1          # the tick its ground was found ready (Pathfind.warm_area), -1 = not yet
	var stamp := Vector3i(-1, -1, -1)   # of the ground then
	var raw := {}            # chunk key -> its terrain as the search read it
	var blk := {}            # chunk key -> its building tiles as the search read them

var jobs := {}               # question -> Job
var ops := {}                # Colony._ahead_mine: [town, good] -> [mine x, y, place tried next, the place found (-1 = none yet), refused,
                             # the place tried next passed the first half, ticks left, the Job's `again`];
                             # Colony._ahead_rock: [town, stone] -> [place x, y, step, the ground's _stamp then, the tick, ticks left, why refused (-1 = not)]
var stats := PackedInt64Array([0, 0, 0, 0, 0])   # debug/bench: [answered, finished in the asking tick, not known, begun, begun again]

var pieces := 0              # pieces of work done (debug/bench)
var warmed := -1             # the tick a chunk was last made ready in: no piece of work in that one
var _on: Job = null          # the search under way: the members from _g to _box are its
var _aside: Array = []       # half-done searches one asked sooner went before (_kept), at most ASIDE_MOST
var _spare: Array = []       # sets of arrays nobody uses now
var _seen := Vector3i(-1, -1, -1)  # _stamp when the copies were last looked over
var _seen_at := 0
var _g := PackedInt32Array()      # 0 = not reached, cost + 1, negative = opened
var _pas := PackedByteArray()     # 0 = not read, 1 = open, 2 = closed, 3 = open and a goal
var _bkh := PackedInt32Array()    # f -> its next unread push (0 = none)
var _bkt := PackedInt32Array()    # f -> its last push
var _qn := PackedInt32Array()     # push -> node
var _qx := PackedInt32Array()     # push -> the next one of its f
var _shut := {}                   # chunk key -> terrain with building tiles as SHUT
var _np := 1
var _live := 0
var _cur := 0
var _expanded := 0
var _oxm := 0
var _oy0 := 0
var _box := Rect2i()              # window tiles outside read as closed
var _gen := false                 # a chunk was generated in this slice: enough for a tick
static var _pb := PackedByteArray()

static func key(start: Vector2i, aim: Vector2i, nodes: int) -> Vector4i:
	return Vector4i(Defs.tkey(start.x, start.y), Defs.tkey(aim.x, aim.y), nodes, 0)

## What changes when a building or the ground does. Only a hint when to look (`answer` never trusts it).
static func _stamp(world) -> Vector3i:
	return Vector3i(world.blocked.size(), world.chg_base + world.chg.size(), world.pass_ver)

## The question a town will ask at tick `due`; made on the first call, the same Job after that.
func want(start: Vector2i, goals: Dictionary, aim: Vector2i, nodes: int, due: int, tick: int) -> Job:
	var k := key(start, aim, nodes)
	var gk := PackedInt64Array(goals.keys())
	var j: Job = jobs.get(k)
	if j == null or j.goals != gk:
		for o in jobs.keys():
			if jobs[o].due + KEEP < tick or jobs.size() >= JOBS_MAX:
				_drop(o)
		j = Job.new()
		j.start = start
		j.aim = aim
		j.goals = gk
		j.nodes = nodes
		jobs[k] = j
	j.due = due
	return j

func _drop(k) -> void:
	if jobs.has(k):
		_leave(jobs[k])
	jobs.erase(k)

## Nobody will ask for the way to aim.
func forget(aim: Vector2i) -> void:
	for k in jobs.keys():
		if jobs[k].aim == aim:
			_drop(k)

## The search of j is given up; its arrays are free.
func _leave(j: Job) -> void:
	if is_same(j, _on):
		_on = null
	var i := _aside_at(j)
	if i >= 0:
		var a: Array = _aside.pop_at(i)
		a[0] = null
		_spare.append(a)

func _aside_at(j: Job) -> int:
	for i in _aside.size():
		if is_same(_aside[i][0], j):
			return i
	return -1

## The search under way with all that is its own.
func _kept() -> Array:
	return [_on, _g, _pas, _bkh, _bkt, _qn, _qx, _shut, _np, _live, _cur, _expanded, _oxm, _oy0, _box]

## Goes on with j's search, or (then _on is null) has arrays for it to begin with. The one under way waits as it is.
func _turn_to(j: Job) -> void:
	(_spare if _on == null else _aside).append(_kept())
	var i := _aside_at(j)
	var a: Array = [null, PackedInt32Array(), PackedByteArray(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array(),
			PackedInt32Array(), {}, 1, 0, 0, 0, 0, 0, Rect2i()]
	if i >= 0:
		a = _aside.pop_at(i)
	elif not _spare.is_empty():
		a = _spare.pop_back()
	_on = a[0]
	_g = a[1]
	_pas = a[2]
	_bkh = a[3]
	_bkt = a[4]
	_qn = a[5]
	_qx = a[6]
	_shut = a[7]
	_np = a[8]
	_live = a[9]
	_cur = a[10]
	_expanded = a[11]
	_oxm = a[12]
	_oy0 = a[13]
	_box = a[14]

## The ground of j is made ready, a chunk a call (as before this lane); true = it is ready.
func ready(world, j: Job, goals: Dictionary, tick: int) -> bool:
	var now := _stamp(world)
	if j.ready >= 0 and j.stamp == now and tick - j.ready < REWARM:
		return true
	if warm(world, j.start, goals, tick):
		return false
	j.ready = tick
	j.stamp = now
	return true

## Makes one chunk ready of the ground between start and goals; false = all of it is.
func warm(world, start: Vector2i, goals: Dictionary, tick: int) -> bool:
	if not Pathfind.warm_area(world, start, goals):
		return false
	warmed = tick
	return true

## Is there a piece of work to do in this tick?
func busy(world, tick: int) -> bool:
	if warmed == tick:
		return false
	if _on != null or _stamp(world) != _seen and absi(tick - _seen_at) >= LOOK_EVERY:
		return true
	for k in jobs:
		if jobs[k].state == OPEN and jobs[k].ready >= 0:
			return true
	return false

## One piece of work: what the ground's changes undid, or a slice of the question asked soonest.
func work(world, tick: int) -> void:
	pieces += 1
	var now := _stamp(world)
	if now != _seen and absi(tick - _seen_at) >= LOOK_EVERY:
		_seen = now
		_seen_at = tick
		Pathfind._sync(world)
		for k in jobs:
			var j: Job = jobs[k]
			if not j.raw.is_empty() and not _same(world, j):
				_again(j)
		return
	var best: Job = _on                      # (of two asked in the same tick the one under way)
	for k in jobs:
		var j: Job = jobs[k]
		if j.state == OPEN and j.ready >= 0 and (best == null or j.due < best.due
				and (_on == null or _aside.size() < ASIDE_MOST or _aside_at(j) >= 0)):
			best = j
	if best == null:
		return
	if not is_same(best, _on):
		_turn_to(best)
	if _on == null:
		_begin(world, best)
	else:
		_run(world, _piece(tick))

## The nodes of this tick's slice: as many as let every open question be ready when it is asked, the soonest first.
func _piece(tick: int) -> int:
	var open := PackedInt64Array()
	for k in jobs:
		var j: Job = jobs[k]
		if j.state == OPEN:                  # (a search longer than guessed: as much again)
			open.append((maxi(1, j.due - tick - SPARE) << 32) + mini(maxi(_guess(j) - j.opened, j.opened), j.nodes))
	open.sort()
	var sum := 0
	var out := NODES
	for e in open:
		sum += e & 0xffffffff
		out = maxi(out, sum / (e >> 32))
	return mini(out, NODES_MOST)

## The nodes j's search will open, about.
static func _guess(j: Job) -> int:
	return PER_TILE * maxi(absi(Defs.wrap_dx(j.aim.x, j.start.x)), absi(j.aim.y - j.start.y))

func _again(j: Job) -> void:
	stats[4] += 1
	j.state = OPEN
	j.again += 1
	j.opened = 0
	j.raw = {}
	j.blk = {}
	_leave(j)

## 1 = there is a way, 0 = there is none, -1 = not known: the caller's own search must say it. The question is done with.
func answer(world, start: Vector2i, goals: Dictionary, aim: Vector2i, nodes: int) -> int:
	var k := key(start, aim, nodes)
	var j: Job = jobs.get(k)
	var out := -1
	if j != null and not j.raw.is_empty() and j.goals == PackedInt64Array(goals.keys()):
		Pathfind._sync(world)
		if _same(world, j):
			if j.state == OPEN and _aside_at(j) >= 0:
				_turn_to(j)
			if j.state == OPEN and is_same(j, _on):
				stats[1] += 1
				while _on != null:           # the rest of it: never more than the whole search
					_run(world, nodes + 1)
			if j.state == YES or j.state == NO:
				out = int(j.state == YES)
	stats[0 if out >= 0 else 2] += 1
	if j != null:
		_drop(k)
	return out

## Is every chunk the search has read the same now, for a walker? (After Pathfind._sync.)
func _same(world, j: Job) -> bool:
	var blk: Dictionary = world.path_cache.blk
	var none := PackedInt32Array()
	for ck: int in j.raw:
		if blk.get(ck, none) != j.blk[ck]:
			return false
		var now: PackedByteArray = world.get_chunk(ck % Defs.WORLD_WIDTH_CHUNKS, ck / Defs.WORLD_WIDTH_CHUNKS)
		if now != j.raw[ck] and not _same_walk(now, j.raw[ck]):
			return false
	return true

static func _same_walk(a: PackedByteArray, b: PackedByteArray) -> bool:
	for i in a.size():
		if a[i] != b[i] and Defs.PASSABLE[a[i]] != Defs.PASSABLE[b[i]]:
			return false
	return true

func _begin(world, j: Job) -> void:
	if _pb.is_empty():
		for t: bool in Defs.PASSABLE:
			_pb.append(1 if t else 0)
	stats[3] += 1
	if _g.size() != W * W:
		_g.resize(W * W)
		_pas.resize(W * W)
		_bkh.resize(8192)
		_bkt.resize(8192)
		_qn.resize(1 << 16)
		_qx.resize(1 << 16)
	_g.fill(0)
	_pas.fill(0)
	_bkh.fill(0)
	_on = j
	_shut = {}
	j.raw = {}
	j.blk = {}
	# The area the search stays in, in window coordinates: Pathfind._find_win's own rule, with ITS window.
	var sxm := posmod(j.start.x, Defs.WORLD_W)
	var sy := j.start.y
	var bk: int = Pathfind.BLOCK
	var goals := {}
	for k in j.goals:
		goals[k] = true
	var reg := Pathfind._region(j.start, goals)
	var sby := floori(float(sy) / bk)
	var x0: int = (sxm / bk + reg.position.x) * bk - sxm
	var x1: int = (sxm / bk + reg.end.x) * bk - 1 - sxm
	var y0: int = (sby + reg.position.y) * bk - sy
	var y1: int = (sby + reg.end.y) * bk - 1 - sy
	var lo: int = 1 - Pathfind.HALF
	var hi: int = Pathfind.WIN - 2 - Pathfind.HALF
	if reg.size.x == 0 or x0 < lo or x1 > hi or y0 < lo or y1 > hi:
		x0 = -W
		x1 = W
		y0 = -W
		y1 = W
	y0 = maxi(y0, -sy)
	y1 = mini(y1, Defs.WORLD_H - 1 - sy)
	_box = Rect2i(x0 + HALF, y0 + HALF, x1 - x0 + 1, y1 - y0 + 1)
	_oxm = posmod(sxm - HALF, Defs.WORLD_W)
	_oy0 = sy - HALF
	_np = 1
	_live = 0
	_expanded = 0
	j.opened = 0
	var i0 := HALF * W + HALF
	if goals.has(Defs.tkey(j.start.x, sy)):
		_end(YES)
		return
	for k in j.goals:
		var t := Defs.key_tile(k)
		var gx := Defs.wrap_dx(t.x, sxm) + HALF
		var gy := t.y - sy + HALF
		if gx < 1 or gx > W - 2 or gy < 1 or gy > W - 2:
			_end(LOST)
			return
		var gi := gy * W + gx
		if _read(world, gi) == 1:
			_pas[gi] = 3
	_cur = Pathfind._h(0, 0, Defs.wrap_dx(j.aim.x, j.start.x), j.aim.y - sy)
	_grow(_cur)
	_g[i0] = 1
	_qn[1] = i0
	_qx[1] = 0
	_bkh[_cur] = 1
	_bkt[_cur] = 1
	_np = 2
	_live = 1

func _end(state: int) -> void:
	_on.state = state
	_on = null

func _grow(f: int) -> void:
	var m := _bkh.size()
	while m <= f:
		m *= 2
	if m != _bkh.size():
		_bkh.resize(m)               # new places are 0
		_bkt.resize(m)

## Window tile nn as the search sees it (1 open, 2 closed), read once.
func _read(world, nn: int) -> int:
	var wx := nn % W
	var wy := nn / W
	var v := 2
	if wx >= _box.position.x and wx < _box.end.x and wy >= _box.position.y and wy < _box.end.y:
		var x := (_oxm + wx) % Defs.WORLD_W
		var y := _oy0 + wy
		var n := Defs.CHUNK_SIZE
		var ck := y / n * Defs.WORLD_WIDTH_CHUNKS + x / n
		var cb = _shut.get(ck)
		if cb == null:
			cb = _take(world, ck)
		if _pb[cb[y % n * n + x % n]] == 1:
			v = 1
	_pas[nn] = v
	return v

## The copy of chunk ck.
func _take(world, ck: int) -> PackedByteArray:
	var g0: int = world.gen_count
	var now: PackedByteArray = world.get_chunk(ck % Defs.WORLD_WIDTH_CHUNKS, ck / Defs.WORLD_WIDTH_CHUNKS)
	_gen = _gen or world.gen_count != g0
	if world.path_cache == null:
		Pathfind._sync(world)
	var bl: PackedInt32Array = world.path_cache.blk.get(ck, PackedInt32Array())
	_on.raw[ck] = now.duplicate()
	_on.blk[ck] = bl.duplicate()
	var out := now.duplicate()
	for l in bl:
		out[l] = SHUT
	_shut[ck] = out
	return out

## Up to `nodes` more nodes of the search under way.
func _run(world, nodes: int) -> void:
	var gs := _g                      # (a packed array is shared by its names, as in Pathfind._find_win; put back all the same)
	var pas := _pas
	var bkh := _bkh
	var bkt := _bkt
	var qn := _qn
	var qx := _qx
	var cur := _cur
	var np := _np
	var live := _live
	var expanded := _expanded
	var most := _on.nodes
	var stop := expanded + nodes
	var state := NO
	var ax := Defs.wrap_dx(_on.aim.x, _on.start.x) + HALF
	var ay := _on.aim.y - _on.start.y + HALF
	var nb := [1, -1, W, -W, W + 1, W - 1, 1 - W, -W - 1]      # Pathfind.DIRS' order
	var open := [false, false, false, false]
	_gen = false
	while live > 0:
		if expanded >= stop or _gen:
			state = OPEN
			break
		var qi: int = bkh[cur]
		while qi == 0:
			cur += 1
			qi = bkh[cur]
		var node: int = qn[qi]
		bkh[cur] = qx[qi]
		live -= 1
		var gn0: int = gs[node]
		if gn0 < 0:
			continue
		gs[node] = -gn0
		if pas[node] == 3:
			state = YES
			break
		expanded += 1
		if expanded > most:
			break
		var cx := node % W
		var cy := node / W
		if cx < 1 or cx >= W - 1 or cy < 1 or cy >= W - 1:
			state = LOST
			break
		if np + 8 > qn.size():
			_qn = qn
			_qx = qx
			_qn.resize(2 * np)
			_qx.resize(2 * np)
			qn = _qn
			qx = _qx
		for i in 8:
			var nn: int = node + nb[i]
			var gn := gn0 + 10
			if i >= 4:
				if not (open[i & 1] and open[2 + (i - 4 >> 1)]):
					continue
				gn = gn0 + 14
			var p: int = pas[nn]
			if p == 0:
				p = _read(world, nn)
			if i < 4:
				open[i] = p != 2
			if p == 2:
				continue
			var gv: int = gs[nn]
			if gv != 0 and gv <= gn:
				continue
			gs[nn] = gn
			var hx := absi(ax - nn % W)
			var hy := absi(ay - nn / W)
			var f := gn - 1 + (10 * hx + 4 * hy if hx >= hy else 10 * hy + 4 * hx)
			if f >= bkh.size():
				_bkh = bkh
				_bkt = bkt
				_grow(f)
				bkh = _bkh
				bkt = _bkt
			qn[np] = nn
			qx[np] = 0
			if bkh[f] == 0:
				bkh[f] = np
			else:
				qx[bkt[f]] = np
			bkt[f] = np
			np += 1
			live += 1
			if f < cur:
				cur = f
	_g = gs
	_pas = pas
	_bkh = bkh
	_bkt = bkt
	_qn = qn
	_qx = qx
	_cur = cur
	_np = np
	_live = live
	_expanded = expanded
	_on.opened = expanded
	if state != OPEN:
		_end(state)
