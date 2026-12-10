extends RefCounted
## Courier route tests (letters v0.2.0, letters-route lane): CourierRoute.plan on real generated worlds (spots
## 250-300 and ~550 tiles apart, printing a ROUTE line each), every path rule (8-neighbour steps, passable tiles,
## no corner cutting, ends at the first tile within Chebyshev 2 of the target), the wrap seam (x = 0), no-route
## cases (closed rings, a blocked goal box, an impassable start, too far), a building on the straight line, and
## determinism: same answer twice, cold vs warm chunk caches, chunks generated in another order, a save/load copy.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const CR = preload("res://sim/courier_route.gd")

const SEEDS := [1, 42, 777, 515151, 20261210]
const SY := 5120          # spots near the middle latitudes (where Sim.find_landing puts colonies)
const NEAR := [[275, 0], [0, 275], [-275, 0], [0, -275], [200, 190], [-200, 190], [200, -190], [-200, -190]]
const FAR := [[550, 0], [0, 550], [-550, 0], [0, -550], [390, 390], [-390, 390]]
const AX := 1200          # painted arena (grass) for the building / determinism / no-route tests
const AY := 4200

var _hp := PackedInt64Array()   # reference A* heap (member: packed arrays are passed by value)

# --- helpers ------------------------------------------------------------------------------------------

## The first tile in growing square rings around (x, y) whose whole 3x3 is passable; (-1, -1) if none.
static func spot(w, x: int, y: int) -> Vector2i:
	for r: int in range(0, 48):
		for dy: int in range(-r, r + 1):
			for dx: int in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var px := Defs.wrap_x(x + dx)
				var py := y + dy
				var ok := true
				for oy: int in range(-1, 2):
					for oxx: int in range(-1, 2):
						if not w.passable(px + oxx, py + oy):
							ok = false
				if ok:
					return Vector2i(px, py)
	return Vector2i(-1, -1)

static func cheb(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(Defs.wrap_dx(a.x, b.x)), absi(a.y - b.y))

static func ticks_of(keys: PackedInt32Array) -> int:
	var s := 0
	for i: int in range(1, keys.size()):
		var a := Defs.key_tile(keys[i - 1])
		var b := Defs.key_tile(keys[i])
		s += CR.STEP_TD if (a.x != b.x and a.y != b.y) else CR.STEP_T
	return s

## Every path rule of the plan() contract; reports through t.check and returns whether all held.
static func valid(t, w, keys: PackedInt32Array, from: Vector2i, to: Vector2i, tag: String) -> bool:
	var ok := true
	if keys.is_empty():
		t.check(false, "%s: empty path" % tag)
		return false
	if keys[0] != Defs.tkey(from.x, from.y):
		t.check(false, "%s: keys[0] is not `from`" % tag)
		ok = false
	for i: int in keys.size():
		var p := Defs.key_tile(keys[i])
		if not w.passable(p.x, p.y):
			t.check(false, "%s: tile %d (%d,%d) not passable" % [tag, i, p.x, p.y])
			return false
		if i < keys.size() - 1 and cheb(p, to) <= CR.GOAL_R:
			t.check(false, "%s: tile %d already within %d of the target" % [tag, i, CR.GOAL_R])
			return false
		if i == 0:
			continue
		var q := Defs.key_tile(keys[i - 1])
		var dx := Defs.wrap_dx(p.x, q.x)
		var dy := p.y - q.y
		if absi(dx) > 1 or absi(dy) > 1 or (dx == 0 and dy == 0):
			t.check(false, "%s: step %d is not to an 8-neighbour" % [tag, i])
			return false
		if dx != 0 and dy != 0:
			if not w.passable(q.x + dx, q.y) or not w.passable(q.x, q.y + dy):
				t.check(false, "%s: step %d cuts a corner" % [tag, i])
				return false
	if cheb(Defs.key_tile(keys[keys.size() - 1]), to) > CR.GOAL_R:
		t.check(false, "%s: last tile not within %d of the target" % [tag, CR.GOAL_R])
		ok = false
	return ok

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.set_tile(Defs.wrap_x(x), y, terr)

static func ms_since(t0: int) -> float:
	return float(Time.get_ticks_usec() - t0) / 1000.0

static func stat_str() -> String:
	var s: PackedInt32Array = CR.stats
	return "expanded=%d coarse=%d blocks=%d route_blocks=%d chunks=%d" % [s[2], s[0], s[1], s[3], s[4]]

# --- reference: plain tile A* over world.passable (same costs and corner rule), for the length check --

func _push(v: int) -> void:
	var i := _hp.size()
	_hp.append(v)
	while i > 0:
		var up := (i - 1) >> 1
		if _hp[up] <= v:
			break
		_hp[i] = _hp[up]
		i = up
	_hp[i] = v

func _pop() -> int:
	var top: int = _hp[0]
	var last := _hp.size() - 1
	var v: int = _hp[last]
	_hp.resize(last)
	if last > 0:
		var i := 0
		while true:
			var c := 2 * i + 1
			if c >= last:
				break
			if c + 1 < last and _hp[c + 1] < _hp[c]:
				c += 1
			if v <= _hp[c]:
				break
			_hp[i] = _hp[c]
			i = c
		_hp[i] = v
	return top

## Optimal ticks from `from` to the goal box (-1 = none within the cap). Local frame like the planner's.
func ref_ticks(w, from: Vector2i, to: Vector2i) -> int:
	var ox := from.x - 4096
	var sx := 4096
	var tx := sx + Defs.wrap_dx(to.x, from.x)
	var ty := to.y
	var g := {}
	var done := {}
	_hp.clear()
	var s0 := from.y * 8192 + sx
	g[s0] = 0
	_push(s0)
	var nexp := 0
	var dirs := [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [-1, 1], [1, -1], [-1, -1]]
	while not _hp.is_empty():
		var e := _pop()
		var n := e & 0x7FFFFFF
		if done.has(n):
			continue
		done[n] = true
		var x := n % 8192
		var y := n / 8192
		if absi(x - tx) <= 2 and absi(y - ty) <= 2:
			return g[n]
		nexp += 1
		if nexp > 400000:
			return -1
		for d: Array in dirs:
			var dx: int = d[0]
			var dy: int = d[1]
			var x2 := x + dx
			var y2 := y + dy
			if not w.passable(x2 + ox, y2):
				continue
			if dx != 0 and dy != 0 and (not w.passable(x + dx + ox, y) or not w.passable(x + ox, y + dy)):
				continue
			var n2 := y2 * 8192 + x2
			var g2: int = g[n] + (23 if dx != 0 and dy != 0 else 16)
			if done.has(n2) or (g.has(n2) and g[n2] <= g2):
				continue
			g[n2] = g2
			var ax := maxi(absi(x2 - tx) - 2, 0)
			var ay := maxi(absi(y2 - ty) - 2, 0)
			var h := 16 * maxi(ax, ay) + 7 * mini(ax, ay)
			_push(((g2 + h) << 27) | n2)
	return -1

# --- tests ----------------------------------------------------------------------------------------------

func test_courier_route_constants(t) -> void:
	# = Letters.STEP_T / STEP_TD (16 / 23); not preloaded here: sim/letters.gd does not parse yet on this base (no Defs preload)
	t.check(CR.STEP_T == 16 and CR.STEP_TD == 23, "step costs 16 / 23 (as Letters)")
	t.check(CR.BLOCK == 8, "label arrays assume 8x8 blocks")
	print("ROUTE caps: MAX_REACH=%d MAX_BLOCKS=%d MAX_COARSE=%d MAX_FINE=%d MARGIN_B=%d" % [CR.MAX_REACH,
		CR.MAX_BLOCKS, CR.MAX_COARSE, CR.MAX_FINE, CR.MARGIN_B])

## Real worlds: one route per seed with spots 250-300 apart (>= 3 of 5 seeds must find one), and one ~550
## apart. Each is planned on a fresh world (cold caches, timed), again on it (warm, timed) and on the world
## that found the spots: all three must be identical.
func test_courier_route_real_worlds(t) -> void:
	var near_found := 0
	var far_found := 0
	var ref_done := false
	for sd: int in SEEDS:
		var w = World.new(sd)
		var from := spot(w, 3000 + (sd % 997) * 7, SY)
		if from.x < 0:
			continue
		for band: int in 2:
			if band == 1 and far_found > 0:
				break
			var offs: Array = NEAR if band == 0 else FAR
			for o: Array in offs:
				var to := spot(w, from.x + int(o[0]), from.y + int(o[1]))
				if to.x < 0:
					continue
				var dist := cheb(from, to)
				var lo: int = 250 if band == 0 else 500
				var hi: int = 300 if band == 0 else 600
				if dist < lo or dist > hi:
					continue
				var wc = World.new(sd)
				var t0 := Time.get_ticks_usec()
				var p_cold := CR.plan(wc, from, to)
				var cold_ms := ms_since(t0)
				var st := stat_str()
				if p_cold.is_empty():
					print("ROUTE seed=%d dist=%d none (%s) ms=%.2f" % [sd, dist, st, cold_ms])
					continue
				t0 = Time.get_ticks_usec()
				var p_warm := CR.plan(wc, from, to)
				var warm_ms := ms_since(t0)
				var p_other := CR.plan(w, from, to)
				t.check(p_cold == p_warm, "seed %d: cold and warm plans equal" % sd)
				t.check(p_cold == p_other, "seed %d: plans equal across two worlds" % sd)
				var ok := valid(t, wc, p_cold, from, to, "seed %d" % sd)
				var tk := ticks_of(p_cold)
				print("ROUTE seed=%d dist=%d len=%d ticks=%d ms=%.2f warm_ms=%.2f %s cold_eq_warm=%s" % [sd, dist,
					p_cold.size(), tk, cold_ms, warm_ms, st, str(p_cold == p_warm)])
				if ok and not ref_done:
					ref_done = true
					var rt := ref_ticks(w, from, to)
					print("ROUTE reference seed=%d ticks=%d optimal=%d ratio_x100=%d" % [sd, tk, rt,
						(tk * 100 / rt) if rt > 0 else -1])
					t.check(rt > 0 and tk * 2 <= rt * 3, "seed %d: route within 1.5x of the optimal walk" % sd)
				if ok:
					if band == 0:
						near_found += 1
					else:
						far_found += 1
				break
	t.check(near_found >= 3, "routes 250-300 apart found on >= 3 of %d seeds (got %d)" % [SEEDS.size(), near_found])
	t.check(far_found >= 1, "one route ~550 apart found (got %d)" % far_found)

## The seam: a painted grass road across x = 0, planned both ways; the path must step between x = W-1 and 0.
func test_courier_route_wrap(t) -> void:
	var w = World.new(424242)
	var wy := 3000
	var W := Defs.WORLD_W
	paint(w, W - 160, wy - 3, W + 160, wy + 3, Defs.Terrain.GRASS)
	var a := Vector2i(W - 140, wy)
	var b := Vector2i(140, wy)
	for dir: int in 2:
		var from: Vector2i = a if dir == 0 else b
		var to: Vector2i = b if dir == 0 else a
		var p := CR.plan(w, from, to)
		if not valid(t, w, p, from, to, "wrap %d" % dir):
			continue
		var crossed := false
		for i: int in range(1, p.size()):
			var x0 := Defs.key_tile(p[i - 1]).x
			var x1 := Defs.key_tile(p[i]).x
			if (x0 == W - 1 and x1 == 0) or (x0 == 0 and x1 == W - 1):
				crossed = true
		t.check(crossed, "wrap %d: the path crosses x = 0" % dir)
		t.check(p.size() == 279, "wrap %d: straight road walk (len %d)" % [dir, p.size()])
		print("ROUTE wrap dir=%d len=%d ticks=%d %s" % [dir, p.size(), ticks_of(p), stat_str()])

## A building (blocked tiles) on the straight line is walked around; the plan never edits the world.
func test_courier_route_building(t) -> void:
	var w = World.new(99)
	paint(w, AX, AY, AX + 100, AY + 30, Defs.Terrain.GRASS)
	var from := Vector2i(AX + 10, AY + 15)
	var to := Vector2i(AX + 90, AY + 15)
	var p0 := CR.plan(w, from, to)
	if valid(t, w, p0, from, to, "open field"):
		var straight := true
		for k: int in p0:
			if Defs.key_tile(k).y != AY + 15:
				straight = false
		t.check(straight and p0.size() == 79, "open field: the straight line (len %d)" % p0.size())
		t.check(ticks_of(p0) == 78 * CR.STEP_T, "open field: 78 straight steps")
	for y: int in range(AY + 13, AY + 18):
		for x: int in range(AX + 48, AX + 51):
			w.blocked[Defs.tkey(x, y)] = 77
	var nd := w.diff_count()
	var nb: int = w.blocked.size()
	var p1 := CR.plan(w, from, to)
	t.check(w.diff_count() == nd and w.blocked.size() == nb, "plan leaves diffs and buildings alone")
	if valid(t, w, p1, from, to, "building"):
		var hits := 0
		for k: int in p1:
			if w.blocked.has(k):
				hits += 1
		t.check(hits == 0, "building: no path tile on the building")
		t.check(p1 != p0 and ticks_of(p1) > ticks_of(p0), "building: a detour (ticks %d > %d)" % [ticks_of(p1),
			ticks_of(p0)])
		print("ROUTE building len=%d ticks=%d (open %d) %s" % [p1.size(), ticks_of(p1), ticks_of(p0), stat_str()])

## Same answer twice, with chunks generated in another order first, and on a save/load copy of a world with
## a terrain diff and a building on the way.
func test_courier_route_determinism(t) -> void:
	var w = World.new(31337)
	paint(w, AX, AY, AX + 300, AY + 40, Defs.Terrain.GRASS)
	paint(w, AX + 120, AY + 5, AX + 122, AY + 35, Defs.Terrain.WATER)   # a wall with gaps top and bottom
	for y: int in range(AY + 18, AY + 23):
		for x: int in range(AX + 200, AX + 204):
			w.blocked[Defs.tkey(x, y)] = 5
	var from := Vector2i(AX + 10, AY + 20)
	var to := Vector2i(AX + 290, AY + 20)
	var p1 := CR.plan(w, from, to)
	var p2 := CR.plan(w, from, to)
	valid(t, w, p1, from, to, "determinism")
	t.check(p1 == p2, "same world: same plan twice")
	# save/load copy, chunks generated right to left before planning
	var c = World.new(31337)
	c.diffs_from_array(w.diffs_to_array())
	c.blocked = w.blocked.duplicate()
	for cy: int in range((AY - 64) / 32, (AY + 104) / 32 + 1):
		for cx: int in range((AX + 400) / 32, (AX - 64) / 32 - 1, -1):
			c.get_chunk(Defs.wrap_x(cx * 32) / 32, cy)
	var p3 := CR.plan(c, from, to)
	t.check(p1 == p3, "save/load copy (other chunk order): same plan")
	# cold copy (nothing cached)
	var d = World.new(31337)
	d.diffs_from_array(w.diffs_to_array())
	d.blocked = w.blocked.duplicate()
	var p4 := CR.plan(d, from, to)
	t.check(p1 == p4, "cold save/load copy: same plan")
	print("ROUTE determinism len=%d ticks=%d same_twice=%s other_order=%s cold_copy=%s %s" % [p1.size(),
		ticks_of(p1), str(p1 == p2), str(p1 == p3), str(p1 == p4), stat_str()])

## No land route: a closed water ring round the target (hits a cap: timed), a ring of buildings round the start
## (fast), a fully blocked goal box, a water start, out of reach.
func test_courier_route_no_route(t) -> void:
	var w = World.new(2024)
	paint(w, AX, AY, AX + 120, AY + 60, Defs.Terrain.GRASS)
	var from := Vector2i(AX + 10, AY + 30)
	var to := Vector2i(AX + 100, AY + 30)
	t.check(not CR.plan(w, from, to).is_empty(), "open arena: a route")
	# water ring (Chebyshev 6) round the target
	paint(w, to.x - 6, to.y - 6, to.x + 6, to.y - 6, Defs.Terrain.WATER)
	paint(w, to.x - 6, to.y + 6, to.x + 6, to.y + 6, Defs.Terrain.WATER)
	paint(w, to.x - 6, to.y - 6, to.x - 6, to.y + 6, Defs.Terrain.WATER)
	paint(w, to.x + 6, to.y - 6, to.x + 6, to.y + 6, Defs.Terrain.WATER)
	var t0 := Time.get_ticks_usec()
	var p := CR.plan(w, from, to)
	var ring_ms := ms_since(t0)
	t.check(p.is_empty(), "target ringed by water: no route")
	print("ROUTE CAP ring_target ms=%.2f %s" % [ring_ms, stat_str()])
	t.check(not CR.plan(w, to, to + Vector2i(3, 0)).is_empty(), "inside the ring: a short route")
	# buildings ring (Chebyshev 4) round a start in open ground
	var f2 := Vector2i(AX + 40, AY + 30)
	for i: int in range(-4, 5):
		w.blocked[Defs.tkey(f2.x + i, f2.y - 4)] = 1
		w.blocked[Defs.tkey(f2.x + i, f2.y + 4)] = 1
		w.blocked[Defs.tkey(f2.x - 4, f2.y + i)] = 1
		w.blocked[Defs.tkey(f2.x + 4, f2.y + i)] = 1
	t0 = Time.get_ticks_usec()
	p = CR.plan(w, f2, Vector2i(AX + 10, AY + 50))
	t.check(p.is_empty(), "start ringed by buildings: no route")
	print("ROUTE CAP ring_start ms=%.2f %s" % [ms_since(t0), stat_str()])
	# the whole 5x5 goal box blocked
	var g := Vector2i(AX + 20, AY + 10)
	for y: int in range(g.y - 2, g.y + 3):
		for x: int in range(g.x - 2, g.x + 3):
			w.blocked[Defs.tkey(x, y)] = 2
	t.check(CR.plan(w, from, g).is_empty(), "goal box all buildings: no route")
	w.blocked.erase(Defs.tkey(g.x + 2, g.y + 2))
	var pg := CR.plan(w, from, g)
	if valid(t, w, pg, from, g, "one goal tile open"):
		t.check(pg[pg.size() - 1] == Defs.tkey(g.x + 2, g.y + 2), "ends on the one open goal tile")
	# a water start, and a target out of reach
	w.set_tile(AX + 60, AY + 50, Defs.Terrain.WATER)
	t.check(CR.plan(w, Vector2i(AX + 60, AY + 50), from).is_empty(), "start on water: no route")
	t.check(CR.plan(w, from, from + Vector2i(CR.MAX_REACH + 1, 0)).is_empty(), "beyond MAX_REACH: no route")
	t.check(CR.plan(w, from, from + Vector2i(1, 0)).size() == 1, "target within 2: the start alone")
