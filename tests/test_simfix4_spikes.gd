extends RefCounted
## Lane simfix4-spikes (12-05: worst sim tick under 4 ms on every Chill balance seed). Each cause fixed without
## changing outcomes: the tests pin the answers (same paths, same expansions, same herds) and, where a counter can
## show it, that the slow part is gone.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Ref = preload("res://tests/simfix4_spikes_ref.gd")

func _world(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	return s

## Labels every chunk within r chunks of the tile (terrain generated), so the A*'s component checks answer the
## same whichever search asks first (their labelling budget would otherwise make the second one luckier).
func _warm_labels(w, at: Vector2i, r: int) -> void:
	var n := Defs.CHUNK_SIZE
	Pathfind._sync(w)
	Pathfind._full = true
	Pathfind._lbudget = 1 << 30
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var cy := floori(float(at.y) / n) + dy
			if cy >= 0 and cy < Defs.WORLD_HEIGHT_CHUNKS:
				Pathfind._labels(w, posmod(at.x, Defs.WORLD_W) / n + dx, cy)
	Pathfind._full = false

static func _same(a, b) -> bool:
	if typeof(a) != typeof(b):
		return false
	return a == b

## The bucket-queue A* with inlined passability returns exactly what the old heap A* (world.passable per tile)
## returned: same path (or null / window fallback), same nodes expanded, on random asks of every kind round three
## worlds' landings: single tiles, 3x3 rings, the crate's ring, blocked starts, budgets from 40 to 6000 nodes,
## the component check first or not, goals near the window's edge.
func test_simfix4_spikes_window_astar_matches_the_old_one(t) -> void:
	var asks := 0
	var bad := 0
	var found := 0
	var nulls := 0
	var falses := 0
	var nodes := 0
	var us_old := 0
	var us_new := 0
	for sd in [3, 7, 11]:
		var s = _world(sd)
		var w = s.world
		var home: Vector2i = s.colony.home
		_warm_labels(w, home, 6)
		var rng := RandomNumberGenerator.new()
		rng.seed = 1000 + sd
		var crate: Dictionary = s.colony.buildings[0]
		for i in 160:
			var far := i % 20 == 19
			var r := 150 if far else 45
			var st := home + Vector2i(rng.randi_range(-r, r), rng.randi_range(-r, r))
			var g := home + Vector2i(rng.randi_range(-r, r), rng.randi_range(-r, r))
			var goals := {}
			match i % 4:
				0:
					goals[Defs.tkey(g.x, g.y)] = true
				1:
					for oy in range(-1, 2):
						for ox in range(-1, 2):
							if w.passable(g.x + ox, g.y + oy):
								goals[Defs.tkey(g.x + ox, g.y + oy)] = true
				2:
					goals = s.colony._ring_goals(crate)
					g = s.colony.center(crate)
				3:
					goals[Defs.tkey(g.x, g.y)] = true
					goals[Defs.tkey(g.x + 7, g.y - 3)] = true
			if goals.is_empty() or goals.has(Defs.tkey(st.x, st.y)):
				continue
			var budget: int = [40, 300, 1000, 6000][rng.randi_range(0, 3)]
			if far:
				budget = 6000
			var cf := rng.randi_range(0, 1) == 1
			Ref.last_expanded = 0           # (as Pathfind._find does: an early answer leaves it untouched)
			Pathfind.last_expanded = 0
			var u0 := Time.get_ticks_usec()
			var a = Ref.find_win(w, st, goals, g, budget, cf)
			var u1 := Time.get_ticks_usec()
			var ea: int = Ref.last_expanded
			var b = Pathfind._find_win(w, st, goals, g, budget, cf)
			var u2 := Time.get_ticks_usec()
			us_old += u1 - u0
			us_new += u2 - u1
			asks += 1
			nodes += ea
			found += int(a is Array)
			nulls += int(a == null)
			falses += int(a is bool)
			if not _same(a, b) or (not (a is bool) and ea != Pathfind.last_expanded):
				bad += 1
				if bad <= 3:
					t.check(false, "seed %d ask %d %s -> %s budget %d cf %s: old %s (%d nodes) new %s (%d nodes)" % [sd, i, st,
						g, budget, cf, a, ea, b, Pathfind.last_expanded])
	print("  simfix4-spikes A*: %d asks (%d found, %d null, %d window edge), %d nodes; old %d us, new %d us" % [asks,
		found, nulls, falses, nodes, us_old, us_new])
	t.check(bad == 0, "%d of %d asks differ" % [bad, asks])
	t.check(found > 100 and nulls > 20 and falses > 0, "the asks cover found / no way / window edge: %d %d %d" % [found,
		nulls, falses])

## The run-based chunk labelling gives exactly the old flood's labels, label blocks and joins: every chunk round
## three landings (with the crate's tiles), and 300 random chunks (random terrain mixes, random building tiles).
func test_simfix4_spikes_chunk_labels_match_the_old_flood(t) -> void:
	var n := Defs.CHUNK_SIZE
	var cases: Array = []
	for sd in [3, 7, 11]:
		var s = _world(sd)
		var w = s.world
		Pathfind._sync(w)
		var hc := posmod(s.colony.home.x, Defs.WORLD_W) / n
		var hr: int = s.colony.home.y / n
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var ck := Pathfind._ckey(hc + dx, hr + dy)
				cases.append([w.get_chunk(hc + dx, hr + dy), w.path_cache.blk.get(ck, PackedInt32Array())])
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for i in 300:
		var b := PackedByteArray()
		b.resize(n * n)
		var open_pct := rng.randi_range(20, 95)
		for k in n * n:
			b[k] = (rng.randi_range(0, 3) if rng.randi_range(0, 99) < open_pct else rng.randi_range(4, 6))
		var bl := PackedInt32Array()
		for k in rng.randi_range(0, 40):
			bl.append(rng.randi_range(0, n * n - 1))
		bl.sort()
		cases.append([b, bl])
	var bad := 0
	var blocked_tiles := 0
	for c in cases:
		var a: Array = Ref.labels_old(c[0], c[1])
		var b: Array = Pathfind._label_chunk(c[0], c[1])
		blocked_tiles += (c[1] as PackedInt32Array).size()
		if a[0] != b[0] or a[1] != b[1] or a[2] != b[2]:
			bad += 1
			if bad <= 2:
				t.check(false, "case %d: labels %s blocks %s joins %s" % [cases.find(c), a[0] == b[0], a[1] == b[1],
					a[2] == b[2]])
	t.check(bad == 0, "%d of %d chunks label differently" % [bad, cases.size()])
	t.check(blocked_tiles > 1000, "building tiles exercised: %d" % blocked_tiles)

## A search whose component check has said "joined" doesn't ask again: before, a long search asked at 256, 1024,
## 2048 and 4096 nodes, each a flood over the area (0.3-1.5 ms on the cloud runner) that could only say "joined"
## again. Counted with `border_calls` (one component flood's border reads): the search reads exactly as many as one
## check. Failed on the unpatched tree (two checks' worth).
func test_simfix4_spikes_one_component_check_per_joined_search(t) -> void:
	var s = _world(5)
	var w = s.world
	var c: Vector2i = s.colony.home + Vector2i(220, 0)
	for y in range(c.y - 45, c.y + 46):
		for x in range(c.x - 45, c.x + 46):
			w.set_tile(x, y, Defs.Terrain.GRASS)
	_warm_labels(w, c, 3)
	var start := c + Vector2i(-10, 0)
	var goals := {Defs.tkey(c.x + 10, c.y): true}
	var b0: int = Pathfind.border_calls
	t.check(Pathfind.connected(w, start, goals) == 1, "the goal is joined to the start")
	var one: int = Pathfind.border_calls - b0
	b0 = Pathfind.border_calls
	var path = Pathfind.find(w, start, goals, c + Vector2i(-40, 0))   # aimed away: a long search
	var used: int = Pathfind.border_calls - b0
	t.check(path is Array and not path.is_empty(), "found")
	t.check(Pathfind.last_expanded > 4 * Pathfind.ORACLE_AT, "long enough for a second check: %d nodes" %
		Pathfind.last_expanded)
	t.check(one > 0 and used == one, "one check's border reads: %d (one check %d)" % [used, one])
