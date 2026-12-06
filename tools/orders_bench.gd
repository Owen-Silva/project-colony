extends SceneTree
## Per-tick sim cost with and without direct orders (lane orders, 2026-12-05).
## Run: godot --headless --path . -s tools/orders_bench.gd
## Runs on trees with or without sim/orders.gd: the ordered scenarios run only when `"orders" in sim`.
## Every run is a fresh Sim (seed 77) grown to `pop` colonists with the busy-colony setup of
## tests/test_stage2.gd _pop_cost (chains built and staffed, houses, stock), warmed up WARM ticks, then
## TIMED ticks are timed one by one around sim.step(). Each scenario runs RUNS times; output lines:
##   ORDERS BENCH <scenario> pop=<N> avg_us=<x> worst_us=<y> run=<k>
##   ORDERS BENCH <scenario> pop=<N> avg_us=<x> worst_us=<y> median      (median of the runs' avg and worst)
## Scenarios: base (no orders), ordered_half (half the colonists get one "area" order over the forest/rock
## patch near home with the most gatherable tiles), ordered_sparse (the same over a ~35%-gatherable patch), idle_hold (everyone ordered to walk to a plain ground tile
## near home, then standing in hold), unreach_area (lane orders2: half the colonists get an "area" order over a 4 x 4
## forest patch ringed by water near home, so the only search fails: before the sliced search that was one
## ~64 ms tick). `-- --only=<scenario>[,<scenario>]` runs just those (base always available). Orders are enqueued once, right after warm-up. Per-run lines also give
## slow_ticks= (ticks over SLOW_US) and, for area orders, open_side= (patch tiles with a passable neighbour). Wall-clock numbers are
## only good for relative comparison on the same machine.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const R = Defs.Res
const T = Defs.Terrain

const SEED := 77
const WARM := 300
const TIMED := 3000
const RUNS := 3
const POPS := [12, 50]
const AREA_SIDE := 16
const SLOW_US := 5000         # ticks slower than this are counted (slow_ticks=)

func _initialize() -> void:
	var probe = Sim.new()
	var has_orders: bool = "orders" in probe
	print("ORDERS BENCH tree has_orders=%s" % str(has_orders))
	var scenarios := ["base"]
	if has_orders:
		scenarios += ["ordered_half", "ordered_sparse", "idle_hold", "unreach_area"]
		if probe.get("orders") != null and probe.orders.has_method("free_pick"):
			scenarios += ["three_areas"]    # lane integ3: three open 64 x 64 areas (chop, mine, clear) made in one tick
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			var keep: Array = []
			for sc in arg.substr(7).split(","):
				if scenarios.has(sc):
					keep.append(sc)
			scenarios = keep
	for pop in POPS:
		for sc in scenarios:
			var avgs: Array = []
			var worsts: Array = []
			for k in RUNS:
				var r := _run(sc, pop)
				avgs.append(r[0])
				worsts.append(r[1])
				print("ORDERS BENCH %s pop=%d avg_us=%.1f worst_us=%d run=%d%s" % [sc, r[2], r[0], r[1], k + 1, r[3]])
			avgs.sort()
			worsts.sort()
			print("ORDERS BENCH %s pop=%d avg_us=%.1f worst_us=%d median" % [sc, pop, avgs[RUNS / 2], worsts[RUNS / 2]])
	print("ORDERS BENCH done")
	quit(0)

## One fresh run. Returns [avg us, worst us, population, info string].
func _run(sc: String, pop: int) -> Array:
	var s = _setup(pop)
	var c = s.colony
	_steps(s, WARM)
	var info := ""
	if sc == "ordered_half" or sc == "ordered_sparse":
		var ids: Array = []
		for i in c.agents.size() / 2:
			ids.append(int(c.agents[i].id))
		var a := _patch(s, sc == "ordered_sparse")
		# _order: Commands.order does not exist on the base tree (a direct call would not parse there).
		s.enqueue(_order(s.tick, "area", ids, a.x, a.y, a.x + AREA_SIDE - 1, a.y + AREA_SIDE - 1))
		info = " ordered=%d area=%d,%d gatherable=%d open_side=%d reach=%s" % [ids.size(), a.x, a.y, a.z, _open_side(s, a), str(_reach(s, a))]
	elif sc == "unreach_area":
		var ids: Array = []
		for i in c.agents.size() / 2:
			ids.append(int(c.agents[i].id))
		var w := _moat(s)
		s.enqueue(_order(s.tick, "area", ids, w.x + 1, w.y + 1, w.x + 4, w.y + 4))
		info = " ordered=%d moat=%d,%d" % [ids.size(), w.x, w.y]
	elif sc == "three_areas":
		var h: Vector2i = c.home
		var kinds := ["chop", "mine", "clear"]
		var cs := Defs.CHUNK_SIZE
		for i in 3:
			var x0 := posmod(h.x - 96 + i * 64, Defs.WORLD_W)
			var y0 := clampi(h.y - 32, 0, Defs.WORLD_H - 64)
			var ex = s.get("explore")
			if ex != null:                    # all explored: the scan lists every fitting tile (worst case)
				for cy in range(y0 / cs, (y0 + 63) / cs + 1):
					for cx in range(x0 / cs, (x0 + 63) / cs + 1):
						ex.masks[cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)] = -1
			var cmd := _order(s.tick, "area", [], x0, y0, x0 + 63, y0 + 63)
			cmd["kind"] = kinds[i]
			cmd["open"] = 1
			cmd["prio"] = 1
			s.enqueue(cmd)
		info = " areas=3x64x64"
	elif sc == "idle_hold":
		var ids: Array = []
		for a in c.agents:
			ids.append(int(a.id))
		var g := _ground(s)
		s.enqueue(_order(s.tick, "target", ids, g.x, g.y))
		info = " ordered=%d ground=%d,%d" % [ids.size(), g.x, g.y]
	var worst := 0
	var slow := 0
	var first := -1
	var t0 := Time.get_ticks_usec()
	for i in TIMED:
		var t1 := Time.get_ticks_usec()
		s.step()
		var dt := Time.get_ticks_usec() - t1
		if first < 0:
			first = dt                        # the tick the enqueued orders apply in
		worst = maxi(worst, dt)
		if dt > SLOW_US:
			slow += 1
	var avg := float(Time.get_ticks_usec() - t0) / float(TIMED)
	info += " slow_ticks=%d first_tick_us=%d" % [slow, first]
	if sc == "three_areas":
		var listed := 0
		for id in s.orders.areas:
			listed += s.orders.areas[id].left.size()
		info += " areas_left=%d listed_now=%d" % [s.orders.areas.size(), listed]
	if sc != "base":
		var kinds := {}
		for id in s.orders.by_agent:
			var k := String(s.orders.by_agent[id].get("k", "?"))
			kinds[k] = int(kinds.get(k, 0)) + 1
		info += " end_orders=%s" % str(kinds)
	if sc == "unreach_area":
		var dropped := false
		for e in s.events:
			dropped = dropped or String(e).findn("can't be reached") >= 0
		info += " dropped=%s areas_left=%d" % [str(dropped), s.orders.areas.size()]
	return [avg, worst, c.population(), info]

# --- Setup (the busy colony of tests/test_stage2.gd _pop_cost) --------------------------------------

func _setup(pop: int):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	s.step()
	var c = s.colony
	c.add_colonists(pop - c.agents.size())
	for i in 2:
		_build(s, "warehouse")
	for k in ["storage", "woodcutter", "quarry", "forager", "farm", "ranch", "sawmill", "mill", "bakery", "weaver", "mason",
			"woodcutter", "quarry", "forager", "campfire", "campfire"]:
		var id := _build(s, k)
		if id != 0 and int(Defs.BUILDINGS[k].cap) > 0:
			s.enqueue(Commands.set_workers(s.tick, id, 2))
			s.step()
	while c.housing_capacity() < pop:
		if _build(s, "stone_house") == 0:
			break
	for r in [R.LOGS, R.STONE, R.WHEAT, R.FLOUR, R.WOOL, R.BREAD]:
		c.deposit(r, 80)
	s.creatures.spawn(Defs.Creature.GRAZER, Vector2i(c.home.x + 10, c.home.y + 10))
	return s

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

func _spot(s, kind: String, near: Vector2i) -> Vector2i:
	for o in [Vector2i.ZERO, Vector2i(24, 0), Vector2i(-24, 0), Vector2i(0, 24), Vector2i(0, -24)]:
		var p := _spot_at(s, kind, near + o)
		if p.x != -1:
			return p
	return Vector2i(-1, -1)

func _spot_at(s, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.BUILDINGS[kind].size
	for off: Vector2i in Colony._rings(20):
		var x: int = near.x + off.x
		var y: int = near.y + off.y
		if s.placement_error(kind, x, y) != "":
			continue
		var ok := true
		for oy in range(-1, sz.y + 1):
			for ox in range(-1, sz.x + 1):
				if not s.world.passable(x + ox, y + oy):
					ok = false
		if ok:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return Vector2i(-1, -1)

## Place through a command and finish at once. Returns the id (0 if it failed).
func _build(s, kind: String) -> int:
	var p := _spot(s, kind, s.colony.home)
	if p.x == -1:
		push_warning("orders_bench: no spot for %s" % kind)
		return 0
	var id: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	var b = s.colony.building(id)
	if b == null or b.kind != kind:
		push_warning("orders_bench: %s not placed" % kind)
		return 0
	s.colony.debug_complete(id)
	return id

# --- Order targets (deterministic scans) -------------------------------------------------------------

## Top-left of an AREA_SIDE x AREA_SIDE window near home: the one with the most forest / rock / boulder /
## bush tiles (a dense patch: most of its tiles have no open side), or with `sparse` the one whose gatherable
## count is closest to 35% of the window (most tiles border open ground). Returns Vector3i(x, y, count).
func _patch(s, sparse: bool = false) -> Vector3i:
	var h: Vector2i = s.colony.home
	var best := Vector3i(h.x, h.y, -1)
	var want := AREA_SIDE * AREA_SIDE * 35 / 100
	var best_err := 1 << 30
	for dy in range(-48, 33, 4):
		for dx in range(-48, 33, 4):
			var x0: int = h.x + dx
			var y0: int = h.y + dy
			var n := 0
			for y in range(y0, y0 + AREA_SIDE):
				for x in range(x0, x0 + AREA_SIDE):
					if Defs.GATHER.has(s.world.tile(x, y)) and not s.world.blocked.has(Defs.tkey(x, y)):
						n += 1
			if sparse:
				if absi(n - want) < best_err:
					best_err = absi(n - want)
					best = Vector3i(posmod(x0, Defs.WORLD_W), y0, n)
			elif n > best.z:
				best = Vector3i(posmod(x0, Defs.WORLD_W), y0, n)
	return best

## Can someone at home walk to any gatherable tile of the window (one path search, default budget)?
func _reach(s, a: Vector3i) -> bool:
	var goals := {}
	for y in range(a.y, a.y + AREA_SIDE):
		for x in range(a.x, a.x + AREA_SIDE):
			if Defs.GATHER.has(s.world.tile(x, y)) and s.world.passable(x, y):
				goals[Defs.tkey(x, y)] = true
	var aim := Vector2i(a.x + AREA_SIDE / 2, a.y + AREA_SIDE / 2)
	return Pathfind.find(s.world, s.colony.home, goals, aim) != null

## Gatherable tiles in the window with at least one passable 4-neighbour (reachable from outside the patch).
func _open_side(s, a: Vector3i) -> int:
	var n := 0
	for y in range(a.y, a.y + AREA_SIDE):
		for x in range(a.x, a.x + AREA_SIDE):
			if not Defs.GATHER.has(s.world.tile(x, y)):
				continue
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if s.world.passable(x + d.x, y + d.y):
					n += 1
					break
	return n

## A plain walkable tile (nothing to gather, no building) 8+ tiles from home.
func _ground(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	for off: Vector2i in Colony._rings(30):
		if absi(off.x) + absi(off.y) < 8:
			continue
		var x: int = h.x + off.x
		var y: int = h.y + off.y
		var cur: int = s.world.tile(x, y)
		if s.world.passable(x, y) and not Defs.GATHER.has(cur) and cur != T.RIPE:
			return Vector2i(posmod(x, Defs.WORLD_W), y)
	return h

## A 6 x 6 window 10+ tiles from home with no building and nobody in it, made into a water ring round a 4 x 4
## forest patch (nobody can reach it). Returns the window's top-left.
func _moat(s) -> Vector2i:
	var h: Vector2i = s.colony.home
	var at := {}
	for a in s.colony.agents:
		at[Defs.tkey(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)] = true
	for off: Vector2i in Colony._rings(40):
		if maxi(absi(off.x), absi(off.y)) < 10:
			continue
		var ok := true
		for y in range(h.y + off.y - 1, h.y + off.y + 7):
			for x in range(h.x + off.x - 1, h.x + off.x + 7):
				var k := Defs.tkey(x, y)
				if s.world.blocked.has(k) or at.has(k):
					ok = false
		if not ok:
			continue
		var x0: int = h.x + off.x
		var y0: int = h.y + off.y
		for y in range(y0, y0 + 6):
			for x in range(x0, x0 + 6):
				var inner := x > x0 and x < x0 + 5 and y > y0 and y < y0 + 5
				s.world.set_tile(x, y, Defs.Terrain.FOREST if inner else Defs.Terrain.WATER)
		return Vector2i(posmod(x0, Defs.WORLD_W), y0)
	return h

## Commands.order through an untyped reference, so this file still parses on a tree without orders.
func _order(tick: int, op: String, ids: Array, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	var cmds = load("res://sim/commands.gd")   # Resource, not the preloaded class: no parse-time lookup
	return cmds.call("order", tick, op, ids, x, y, x2, y2)
