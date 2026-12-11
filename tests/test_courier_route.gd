extends RefCounted
## Courier route tests (letters-route3): CourierRoute.plan / Job on real generated worlds (spots 250-300 and ~550
## tiles apart, one "ROUTE after" line each: cold / warm ms, step(2000) slices and worst slice, ratio_x100 against a
## plain full tile A*), every path rule (8-neighbour steps, passable tiles except the two endpoints, no corner
## cutting, keys[0] == from, last == to), the wrap seam, no-route cases, a building on the straight line, determinism
## (twice, cold vs warm caches, other chunk order, save/load copy, sliced step(1) / step(2000) == plan()), a long
## twisty maze route (~850 tiles), encode / decode / check, the host gate land_ok (reasons and GATE_US timing), and two
## real Sim colonies with blocked homes ~280 tiles apart.

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const CR = preload("res://sim/courier_route.gd")

const SEEDS := [1, 42, 777, 515151, 20261210]
const SY := 5120          # spots near the middle latitudes (where Sim.find_landing puts colonies)
const NEAR := [[275, 0], [0, 275], [-275, 0], [0, -275], [200, 190], [-200, 190], [200, -190], [-200, -190]]
const FAR := [[550, 0], [0, 550], [-550, 0], [0, -550], [390, 390], [-390, 390]]
const AX := 1200          # painted arena (grass) for the building / determinism / no-route tests
const AY := 4200
const MX := 2000          # painted maze for the long twisty route
const MY := 4400
const SLICE_US := 2000    # the UI's per-frame budget
const SLICE_GUARD_MS := 4.0   # hard regression guard (the target, 2.5 ms, is reported on TARGET lines)
const GATE_GUARD_US := 3000   # hard regression guard (the target, 1000 us, is reported on TARGET lines)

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

## Passable, or one of the two endpoints (they count as open even when blocked: a home tile holds a building).
static func open_at(w, x: int, y: int, from: Vector2i, to: Vector2i) -> bool:
	var wx := Defs.wrap_x(x)
	if (wx == from.x and y == from.y) or (wx == to.x and y == to.y):
		return true
	return w.passable(wx, y)

## Every path rule of the plan() contract; reports through t.check and returns whether all held.
static func valid(t, w, keys: PackedInt32Array, from: Vector2i, to: Vector2i, tag: String) -> bool:
	var ok := true
	if keys.is_empty():
		t.check(false, "%s: empty path" % tag)
		return false
	if keys[0] != Defs.tkey(from.x, from.y):
		t.check(false, "%s: keys[0] is not `from`" % tag)
		ok = false
	if keys[keys.size() - 1] != Defs.tkey(to.x, to.y):
		t.check(false, "%s: last key is not `to`" % tag)
		ok = false
	for i: int in keys.size():
		var p := Defs.key_tile(keys[i])
		if i > 0 and i < keys.size() - 1 and not w.passable(p.x, p.y):
			t.check(false, "%s: tile %d (%d,%d) not passable" % [tag, i, p.x, p.y])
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
			if not open_at(w, q.x + dx, q.y, from, to) or not open_at(w, q.x, q.y + dy, from, to):
				t.check(false, "%s: step %d cuts a corner" % [tag, i])
				return false
	return ok

static func paint(w, x0: int, y0: int, x1: int, y1: int, terr: int) -> void:
	for y: int in range(y0, y1 + 1):
		for x: int in range(x0, x1 + 1):
			w.set_tile(Defs.wrap_x(x), y, terr)

## Load (generate) every chunk on row y from x0 to x1: set_tile alone only edits chunks already cached, and
## land_ok checks terrain only in loaded chunks.
static func load_row(w, x0: int, x1: int, y: int) -> void:
	for x: int in range(x0, x1 + 1, 8):
		w.tile(x, y)
	w.tile(x1, y)

static func ms_since(t0: int) -> float:
	return float(Time.get_ticks_usec() - t0) / 1000.0

static func stat_str() -> String:
	var s: PackedInt32Array = CR.last_stats
	return "expanded=%d coarse=%d blocks=%d route_blocks=%d chunks=%d" % [s[2], s[0], s[1], s[3], s[4]]

## A Job run with step(budget) until done: {keys, slices, worst_us, total_us, gen_us}.
static func run_sliced(w, from: Vector2i, to: Vector2i, budget: int) -> Dictionary:
	var j = CR.Job.new(w, from, to)
	var worst := 0
	var total := 0
	var n := 0
	while true:
		var t0 := Time.get_ticks_usec()
		var fin: bool = j.step(budget)
		var dt := Time.get_ticks_usec() - t0
		worst = maxi(worst, dt)
		total += dt
		n += 1
		if fin:
			break
	var keys: PackedInt32Array = j.keys
	var gen: int = j.worst_gen_us
	return {"keys": keys, "slices": n, "worst_us": worst, "total_us": total, "gen_us": gen}

## Worst of `reps` timed land_ok calls (us), and the reason of the last one.
static func gate_time(w, start: Vector2i, route: String, reps: int) -> Array:
	var worst := 0
	var why := ""
	for r: int in reps:
		var t0 := Time.get_ticks_usec()
		why = CR.land_ok(w, start, route)
		worst = maxi(worst, Time.get_ticks_usec() - t0)
	return [worst, why]

# --- reference: plain full tile A* over world.passable (same costs, corner rule, endpoints open) ----------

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

## Optimal ticks from `from` to exactly `to` (-1 = none within the cap). Local frame like the planner's.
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
		if x == tx and y == ty:
			return g[n]
		nexp += 1
		if nexp > 600000:
			return -1
		for d: Array in dirs:
			var dx: int = d[0]
			var dy: int = d[1]
			var x2 := x + dx
			var y2 := y + dy
			if not open_at(w, x2 + ox, y2, from, to):
				continue
			if dx != 0 and dy != 0 and (not open_at(w, x + dx + ox, y, from, to) or not open_at(w, x + ox, y + dy, from, to)):
				continue
			var n2 := y2 * 8192 + x2
			var g2: int = g[n] + (23 if dx != 0 and dy != 0 else 16)
			if done.has(n2) or (g.has(n2) and g[n2] <= g2):
				continue
			g[n2] = g2
			var ax := absi(x2 - tx)
			var ay := absi(y2 - ty)
			var h := 16 * maxi(ax, ay) + 7 * mini(ax, ay)
			_push(((g2 + h) << 27) | n2)
	return -1

# --- tests ----------------------------------------------------------------------------------------------

func test_courier_route_constants(t) -> void:
	# = Letters.STEP_T / STEP_TD (16 / 23)
	t.check(CR.STEP_T == 16 and CR.STEP_TD == 23, "step costs 16 / 23 (as Letters)")
	t.check(CR.BLOCK == 8, "label arrays assume 8x8 blocks")
	t.check(1 << CR.CSH == Defs.CHUNK_SIZE, "land_ok chunk shift matches CHUNK_SIZE")
	print("ROUTE caps: MAX_REACH=%d MAX_BLOCKS=%d MAX_COARSE=%d MAX_STEPS=%d MARGIN_B=%d WAYPT_K=%d CHECK_EVERY=%d" % [
		CR.MAX_REACH, CR.MAX_BLOCKS, CR.MAX_COARSE, CR.MAX_STEPS, CR.MARGIN_B, CR.WAYPT_K, CR.CHECK_EVERY])

## Real worlds: one route per seed with spots 250-300 apart (>= 3 of 5 seeds must find one), and one ~550 apart.
## Each: plan() on a fresh world (cold, timed), again (warm, timed), on the world that found the spots; a Job with
## step(2000) on another fresh world (cold slices) and again (warm slices); on the first 3 seeds also step(1); all
## equal. ratio_x100 against the full reference A* on every route; land_ok on every route (gate timing).
func test_courier_route_real_worlds(t) -> void:
	var near_found := 0
	var far_found := 0
	var atomic_seeds := 0
	var worst_slice_us := 0
	var worst_gate_us := 0
	var worst_ratio := 0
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
				var ph_cold := str(CR.last_phase_us)
				if p_cold.is_empty():
					print("ROUTE after seed=%d dist=%d none (%s) ms=%.2f" % [sd, dist, st, cold_ms])
					continue
				t0 = Time.get_ticks_usec()
				var p_warm := CR.plan(wc, from, to)
				var warm_ms := ms_since(t0)
				var ph_warm := str(CR.last_phase_us)
				var p_other := CR.plan(w, from, to)
				t.check(p_cold == p_warm, "seed %d: cold and warm plans equal" % sd)
				t.check(p_cold == p_other, "seed %d: plans equal across two worlds" % sd)
				var wd = World.new(sd)
				var sc := run_sliced(wd, from, to, SLICE_US)
				var sw := run_sliced(wd, from, to, SLICE_US)
				t.check(sc["keys"] == p_cold and sw["keys"] == p_cold, "seed %d: step(2000) cold and warm == plan()" % sd)
				var wslice: int = maxi(int(sc["worst_us"]), int(sw["worst_us"]))
				worst_slice_us = maxi(worst_slice_us, wslice)
				t.check(float(wslice) / 1000.0 <= SLICE_GUARD_MS, "seed %d: worst step(2000) slice %.2f ms <= %.1f" % [sd,
					float(wslice) / 1000.0, SLICE_GUARD_MS])
				if atomic_seeds < 3:
					var s1 := run_sliced(wd, from, to, 1)
					t.check(s1["keys"] == p_cold, "seed %d: sliced step(1) == step(2000) == plan()" % sd)
					atomic_seeds += 1
					print("ROUTE atomic seed=%d step1_slices=%d step2000_slices=%d equal=%s" % [sd, int(s1["slices"]),
						int(sc["slices"]), str(s1["keys"] == p_cold and sc["keys"] == p_cold)])
				var ok := valid(t, wc, p_cold, from, to, "seed %d" % sd)
				var tk := ticks_of(p_cold)
				var rt := ref_ticks(w, from, to)
				var ratio: int = (tk * 100 / rt) if rt > 0 else -1
				t.check(rt > 0 and tk * 100 <= rt * 115, "seed %d: route within 1.15x of the optimal walk (x100 %d)" % [sd,
					ratio])
				worst_ratio = maxi(worst_ratio, ratio)
				var route := CR.encode(p_cold)
				var gt := gate_time(wc, from, route, 5)
				t.check(String(gt[1]) == "", "seed %d: land_ok passes the planned route (%s)" % [sd, String(gt[1])])
				t.check(CR.check(from, route, to), "seed %d: check() passes the planned route" % sd)
				worst_gate_us = maxi(worst_gate_us, int(gt[0]))
				print(("ROUTE after seed=%d dist=%d len=%d ticks=%d optimal=%d ratio_x100=%d ms=%.2f warm_ms=%.2f "
					+ "slices=%d worst_step_ms=%.2f warm_slices=%d warm_worst_ms=%.2f sliced_total_ms=%.2f gen_us=%d "
					+ "gate_us=%d %s phase_us(init,coarse,cor,fine,blk,start,corb,size,trace) cold=%s warm=%s") % [sd, dist, p_cold.size(), tk, rt, ratio, cold_ms, warm_ms, int(sc["slices"]),
					float(int(sc["worst_us"])) / 1000.0, int(sw["slices"]), float(int(sw["worst_us"])) / 1000.0,
					float(int(sc["total_us"])) / 1000.0, int(sc["gen_us"]), int(gt[0]), st, ph_cold, ph_warm])
				if band == 1:
					print("TARGET warm_plan_550_ms=%.2f (<= 20)" % warm_ms)
				if ok:
					if band == 0:
						near_found += 1
					else:
						far_found += 1
				break
	print("TARGET real_worlds worst_step_ms=%.2f (<= 2.5) worst_ratio_x100=%d (<= 115) gate_us=%d (<= 1000)" % [
		float(worst_slice_us) / 1000.0, worst_ratio, worst_gate_us])
	t.check(near_found >= 3, "routes 250-300 apart found on >= 3 of %d seeds (got %d)" % [SEEDS.size(), near_found])
	t.check(far_found >= 1, "one route ~550 apart found (got %d)" % far_found)
	t.check(atomic_seeds >= 3, "sliced == atomic checked on 3 seeds (got %d)" % atomic_seeds)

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
		t.check(p.size() == 281, "wrap %d: straight road walk, ends on `to` (len %d)" % [dir, p.size()])
		var r := CR.encode(p)
		t.check(CR.decode(from, r) == p and CR.check(from, r, to) and CR.land_ok(w, from, r) == "",
			"wrap %d: encode / decode / check / land_ok across the seam" % dir)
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
		t.check(straight and p0.size() == 81, "open field: the straight line (len %d)" % p0.size())
		t.check(ticks_of(p0) == 80 * CR.STEP_T, "open field: 80 straight steps")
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
		t.check(CR.land_ok(w, from, CR.encode(p0)) == "building", "land_ok: the old straight line now hits the building")
		print("ROUTE building len=%d ticks=%d (open %d) %s" % [p1.size(), ticks_of(p1), ticks_of(p0), stat_str()])
	# blocked endpoints (the two homes): still a route, still passes the gate
	w.blocked[Defs.tkey(from.x, from.y)] = 1
	w.blocked[Defs.tkey(to.x, to.y)] = 2
	var p2 := CR.plan(w, from, to)
	if valid(t, w, p2, from, to, "blocked homes"):
		t.check(CR.land_ok(w, from, CR.encode(p2)) == "", "blocked homes: land_ok exempts the first and last tile")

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
	# cold copy (nothing cached), planned in step(1) slices
	var d = World.new(31337)
	d.diffs_from_array(w.diffs_to_array())
	d.blocked = w.blocked.duplicate()
	var s4 := run_sliced(d, from, to, 1)
	var p4: PackedInt32Array = s4["keys"]
	t.check(p1 == p4, "cold save/load copy, step(1) slices: same plan")
	print("ROUTE determinism len=%d ticks=%d same_twice=%s other_order=%s cold_copy_step1=%s slices=%d %s" % [
		p1.size(), ticks_of(p1), str(p1 == p2), str(p1 == p3), str(p1 == p4), int(s4["slices"]), stat_str()])

## No land route: a closed water ring round the target, a ring of buildings round the start, a goal box of
## buildings (the goal tile itself open: still cut off), then one path into it; a water start (now fine: the
## endpoints count as open); out of reach; from == to; a target one tile away.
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
	var sr := run_sliced(w, from, to, SLICE_US)
	t.check((sr["keys"] as PackedInt32Array).is_empty(), "target ringed by water, sliced: no route")
	print("ROUTE CAP ring_target sliced slices=%d worst_step_ms=%.2f" % [int(sr["slices"]),
		float(int(sr["worst_us"])) / 1000.0])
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
	# the whole 5x5 goal box blocked (the goal tile counts as open, but every neighbour is a building)
	var g := Vector2i(AX + 20, AY + 10)
	for y: int in range(g.y - 2, g.y + 3):
		for x: int in range(g.x - 2, g.x + 3):
			w.blocked[Defs.tkey(x, y)] = 2
	t.check(CR.plan(w, from, g).is_empty(), "goal box all buildings: no route")
	# open a two-tile lane east into the goal (no corner cutting: straight in)
	w.blocked.erase(Defs.tkey(g.x + 2, g.y))
	w.blocked.erase(Defs.tkey(g.x + 1, g.y))
	var pg := CR.plan(w, from, g)
	if valid(t, w, pg, from, g, "lane into the goal"):
		t.check(pg[pg.size() - 2] == Defs.tkey(g.x + 1, g.y), "enters the goal through the lane")
	# a water start: the endpoint counts as open, the route leaves it onto land
	var ws := Vector2i(AX + 60, AY + 50)
	w.set_tile(ws.x, ws.y, Defs.Terrain.WATER)
	var pw := CR.plan(w, ws, from)
	valid(t, w, pw, ws, from, "water start")
	t.check(CR.plan(w, from, from + Vector2i(CR.MAX_REACH + 1, 0)).is_empty(), "beyond MAX_REACH: no route")
	t.check(CR.plan(w, from, from) == PackedInt32Array([Defs.tkey(from.x, from.y)]), "from == to: the start alone")
	var p1 := CR.plan(w, from, from + Vector2i(1, 0))
	t.check(p1.size() == 2 and p1[1] == Defs.tkey(from.x + 1, from.y), "target one tile east: one step onto it")

## A long twisty route: a walled grass maze (2-tile water walls every 20 tiles, gaps alternating bottom / top),
## ~850 tiles. ratio_x100 against the full A*, step(2000) slices, step(1) == plan(), land_ok timing.
func test_courier_route_long_maze(t) -> void:
	var w = World.new(4321)
	var W := 240
	var H := 90
	paint(w, MX - 2, MY - 2, MX + W + 2, MY - 1, Defs.Terrain.WATER)
	paint(w, MX - 2, MY + H + 1, MX + W + 2, MY + H + 2, Defs.Terrain.WATER)
	paint(w, MX - 2, MY, MX - 1, MY + H, Defs.Terrain.WATER)
	paint(w, MX + W + 1, MY, MX + W + 2, MY + H, Defs.Terrain.WATER)
	paint(w, MX, MY, MX + W, MY + H, Defs.Terrain.GRASS)
	for k: int in range(1, 12):
		var x := MX + 20 * k
		if k % 2 == 1:
			paint(w, x, MY, x + 1, MY + H - 8, Defs.Terrain.WATER)      # gap at the bottom
		else:
			paint(w, x, MY + 8, x + 1, MY + H, Defs.Terrain.WATER)      # gap at the top
	var from := Vector2i(MX + 5, MY + H / 2)
	var to := Vector2i(MX + W - 5, MY + H / 2)
	var t0 := Time.get_ticks_usec()
	var p := CR.plan(w, from, to)
	var cold_ms := ms_since(t0)
	var st := stat_str()
	if not valid(t, w, p, from, to, "maze"):
		return
	t0 = Time.get_ticks_usec()
	var pw := CR.plan(w, from, to)
	var warm_ms := ms_since(t0)
	t.check(pw == p, "maze: warm plan == cold plan")
	t.check(p.size() >= 700 and p.size() <= 1100, "maze: a long twisty route (len %d)" % p.size())
	var sc := run_sliced(w, from, to, SLICE_US)
	var s1 := run_sliced(w, from, to, 1)
	t.check(sc["keys"] == p and s1["keys"] == p, "maze: step(2000) == step(1) == plan()")
	t.check(float(int(sc["worst_us"])) / 1000.0 <= SLICE_GUARD_MS, "maze: worst step(2000) slice %.2f ms" %
		(float(int(sc["worst_us"])) / 1000.0))
	var tk := ticks_of(p)
	var rt := ref_ticks(w, from, to)
	var ratio: int = (tk * 100 / rt) if rt > 0 else -1
	t.check(rt > 0 and tk * 100 <= rt * 115, "maze: within 1.15x of the optimal walk (x100 %d)" % ratio)
	var route := CR.encode(p)
	var gt := gate_time(w, from, route, 5)
	t.check(String(gt[1]) == "", "maze: land_ok passes (%s)" % String(gt[1]))
	t.check(int(gt[0]) <= GATE_GUARD_US, "maze: land_ok %d us" % int(gt[0]))
	print(("ROUTE maze len=%d ticks=%d optimal=%d ratio_x100=%d ms=%.2f warm_ms=%.2f slices=%d worst_step_ms=%.2f "
		+ "step1_slices=%d gate_us=%d %s") % [p.size(), tk, rt, ratio, cold_ms, warm_ms, int(sc["slices"]),
		float(int(sc["worst_us"])) / 1000.0, int(s1["slices"]), int(gt[0]), st])
	print("TARGET maze worst_step_ms=%.2f (<= 2.5) ratio_x100=%d (<= 115) GATE_US=%d (<= 1000)" % [
		float(int(sc["worst_us"])) / 1000.0, ratio, int(gt[0])])

## encode / decode round trip (all 8 directions, across the seam), check() true and its five false cases, and
## every land_ok reason; then GATE_US at MAX_STEPS on a fully loaded straight road (the gate's worst case).
func test_courier_route_encode_check_gate(t) -> void:
	var W := Defs.WORLD_W
	var start := Vector2i(W - 2, 100)
	var dirs := [0, 0, 1, 2, 3, 4, 5, 6, 7, 0]
	var keys := PackedInt32Array([Defs.tkey(start.x, start.y)])
	var x := start.x
	var y := start.y
	for d: int in dirs:
		x = Defs.wrap_x(x + int(CR.DIR_X[d]))
		y += int(CR.DIR_Y[d])
		keys.append(Defs.tkey(x, y))
	var r := CR.encode(keys)
	t.check(r == "0012345670", "encode: one char per step, all 8 directions (%s)" % r)
	t.check(CR.decode(start, r) == keys, "decode(encode(keys)) == keys, across the seam")
	var last := Defs.key_tile(keys[keys.size() - 1])
	t.check(CR.check(start, r, last), "check: ends on `to`")
	t.check(CR.check(start, r, last + Vector2i(CR.GOAL_R, -CR.GOAL_R)), "check: ends within GOAL_R of `to`")
	# the five false cases
	t.check(not CR.check(start, "", last), "check false: empty route")
	t.check(not CR.check(start, "00x", last), "check false: a bad char")
	t.check(not CR.check(start, "8", last), "check false: char '8'")
	t.check(not CR.check(start, "0".repeat(CR.MAX_STEPS + 1), last), "check false: longer than MAX_STEPS")
	t.check(not CR.check(Vector2i(10, 0), "6", Vector2i(10, 0)), "check false: steps off the map (north edge)")
	t.check(not CR.check(start, r, last + Vector2i(CR.GOAL_R + 1, 0)), "check false: ends beyond GOAL_R of `to`")
	t.check(CR.encode(PackedInt32Array([keys[0], keys[2]])) == "", "encode: a non-neighbour step gives \"\"")
	t.check(CR.encode(PackedInt32Array([keys[0]])) == "", "encode: a single tile gives \"\"")
	# land_ok reasons on a painted road
	var w = World.new(777)
	var ry := 4000
	var rx := 6000
	paint(w, rx - 2, ry - 2, rx + 60, ry + 2, Defs.Terrain.GRASS)
	load_row(w, rx - 2, rx + 60, ry)
	var a := Vector2i(rx, ry)
	t.check(CR.land_ok(w, a, "0".repeat(50)) == "", "land_ok: a grass road passes")
	w.set_tile(rx + 20, ry, Defs.Terrain.WATER)
	t.check(CR.land_ok(w, a, "0".repeat(50)) == "water", "land_ok: water on a loaded chunk")
	t.check(CR.land_ok(w, a, "0".repeat(20)) == "", "land_ok: water on the last tile is exempt")
	w.set_tile(rx + 20, ry, Defs.Terrain.GRASS)
	w.blocked[Defs.tkey(rx + 30, ry)] = 9
	t.check(CR.land_ok(w, a, "0".repeat(50)) == "building", "land_ok: a building on the way")
	w.blocked[Defs.tkey(rx, ry)] = 9
	w.blocked[Defs.tkey(rx + 10, ry)] = 9
	t.check(CR.land_ok(w, a, "0".repeat(10)) == "", "land_ok: buildings on both endpoints are exempt")
	t.check(CR.land_ok(w, a, "") == "length", "land_ok: empty -> length")
	t.check(CR.land_ok(w, a, "0".repeat(CR.MAX_STEPS + 1)) == "length", "land_ok: too long -> length")
	t.check(CR.land_ok(w, a, "00z") == "char", "land_ok: bad char -> char")
	t.check(CR.land_ok(w, Vector2i(10, 1), "66") == "edge", "land_ok: off the map -> edge")
	var nd := w.diff_count()
	var nc: int = w.cached_count()
	var far := Vector2i(rx, ry + 2000)
	t.check(CR.land_ok(w, far, "0".repeat(100)) == "" and w.cached_count() == nc and w.diff_count() == nd,
		"land_ok: unloaded chunks are trusted and never generated")
	# GATE_US worst case: MAX_STEPS straight steps, every chunk loaded, no early exit
	var gw = World.new(778)
	var gy := 3600
	paint(gw, 100, gy, 100 + CR.MAX_STEPS, gy, Defs.Terrain.GRASS)
	load_row(gw, 100, 100 + CR.MAX_STEPS, gy)
	var gcached: int = gw.cached_count()
	var gt := gate_time(gw, Vector2i(100, gy), "0".repeat(CR.MAX_STEPS), 5)
	t.check(String(gt[1]) == "", "gate worst case: the long road passes (%s)" % String(gt[1]))
	t.check(int(gt[0]) <= GATE_GUARD_US * 4, "gate worst case %d us" % int(gt[0]))
	var gt2 := gate_time(gw, Vector2i(100, gy), "0".repeat(900), 5)
	print("ROUTE GATE_US max_steps=%d steps=%d | 900 steps=%d us (chunks loaded %d)" % [int(gt[0]), CR.MAX_STEPS,
		int(gt2[0]), gcached])
	print("TARGET GATE_US at %d steps=%d, at 900 steps=%d (<= 1000)" % [CR.MAX_STEPS, int(gt[0]), int(gt2[0])])

## Two real Sim colonies (crate homes are blocked tiles) ~280 tiles apart: a non-empty route both ways, ending
## on the other home, passing check() and the host gate.
func test_courier_route_real_colonies(t) -> void:
	var s = Sim.new()
	s.new_game(424242)
	s.step()
	var h0: Vector2i = s.players[0].colony.home
	var at: Vector2i = s.find_landing(Defs.wrap_x(h0.x + 280), h0.y)
	var p = s.add_player("Courier B", "Free Folk", 1, at)
	if p == null or p.colony == null:
		t.check(false, "second colony founded near (%d,%d)" % [at.x, at.y])
		return
	var h1: Vector2i = p.colony.home
	var w = s.world
	t.check(w.blocked.has(Defs.tkey(h0.x, h0.y)) and w.blocked.has(Defs.tkey(h1.x, h1.y)),
		"both homes are blocked tiles (crates)")
	var d := cheb(h0, h1)
	t.check(d >= 200 and d <= 400, "colonies ~280 apart (got %d)" % d)
	for dir: int in 2:
		var a: Vector2i = h0 if dir == 0 else h1
		var b: Vector2i = h1 if dir == 0 else h0
		var t0 := Time.get_ticks_usec()
		var keys := CR.plan(w, a, b)
		var ms := ms_since(t0)
		t.check(not keys.is_empty(), "colonies dir %d: a route" % dir)
		if not valid(t, w, keys, a, b, "colonies dir %d" % dir):
			continue
		var r := CR.encode(keys)
		var gt := gate_time(w, a, r, 3)
		t.check(CR.check(a, r, b), "colonies dir %d: check() passes" % dir)
		t.check(String(gt[1]) == "", "colonies dir %d: land_ok passes (%s)" % [dir, String(gt[1])])
		print("ROUTE colonies dir=%d dist=%d len=%d ticks=%d ms=%.2f gate_us=%d %s" % [dir, d, keys.size(),
			ticks_of(keys), ms, int(gt[0]), stat_str()])
