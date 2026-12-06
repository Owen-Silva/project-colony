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
