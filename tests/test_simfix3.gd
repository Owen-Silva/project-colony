extends RefCounted
## Lane simfix3 (12-05): sim step spikes from failed path searches, measured by the balance runs.
## QA-2 saw one 167 ms sim step on seed 11; the cause was a path search for a goal across a river: it expanded the
## full 6000-node budget (60-240 ms on the cloud runner) and colonists retried it every minute (an unreachable
## quarry on seeds 7 and 14, a field tile on seed 11). Pathfind now asks a cached chunk-component check after
## ORACLE_AT expansions and stops at once when no open ground joins start and goal.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T = Defs.Terrain

## A water wall WALL_HALF tiles long north and south of the crate, WALL_DX tiles east of it: the land on both sides
## stays large (thousands of tiles), as on seeds 7, 11 and 14.
const WALL_DX := 12
const WALL_HALF := 140
## Fixed limits (not derived from Pathfind's constants, so the tests fail if the check is switched off).
const MAX_NODES_NO_WAY := 300        # one no-way search
const MAX_NODES_STEP := 3000         # one sim step: 4 colonist searches (PATHS_PER_TICK) + slack for real paths

func _sim(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	return s

func _wall(s) -> void:
	var h: Vector2i = s.colony.home
	for oy in range(-WALL_HALF, WALL_HALF + 1):
		for ox in 2:
			s.world.set_tile(h.x + WALL_DX + ox, h.y + oy, T.WATER)

## A running game has the chunk labels warm (every search labels a little ahead); a fresh test world does not.
func _prime(s, start: Vector2i, goals: Dictionary) -> void:
	for i in 60:
		if Pathfind.connected(s.world, start, goals) != -1:
			return

## The open tiles around (x, y) (a building's or tile's ring, as the colony asks).
func _ring(s, p: Vector2i) -> Dictionary:
	var g := {}
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if (ox != 0 or oy != 0) and s.world.passable(p.x + ox, p.y + oy):
				g[Defs.tkey(p.x + ox, p.y + oy)] = true
	return g

## Across the wall: no way, and the search stops at the component check instead of expanding 6000 nodes.
func test_simfix3_no_way_across_a_river_is_cheap(t) -> void:
	var s = _sim(3)
	_wall(s)
	var h: Vector2i = s.colony.home
	var goal := Vector2i(h.x + WALL_DX + 8, h.y + 3)
	for i in 6:
		if s.world.passable(goal.x, goal.y):
			break
		goal.y += 1
	var start := Vector2i(h.x - 2, h.y + 2)
	_prime(s, start, _ring(s, goal))
	var t0 := Time.get_ticks_usec()
	var p = Pathfind.find(s.world, start, _ring(s, goal), goal)
	var us := Time.get_ticks_usec() - t0
	t.check(p == null, "a goal across a 281-tile water wall has no path")
	t.check(Pathfind.last_expanded <= MAX_NODES_NO_WAY,
		"search stopped after %d nodes (want <= %d; before simfix3: the full 6000)" % [Pathfind.last_expanded, MAX_NODES_NO_WAY])
	print("  simfix3 no-way search: %d nodes, %d us (incl. first chunk labels)" % [Pathfind.last_expanded, us])
	# Warm: the second identical search reuses the chunk labels.
	t0 = Time.get_ticks_usec()
	var o0 := Pathfind.oracle_usec
	var r0 := Pathfind.relabels
	p = Pathfind.find(s.world, start, _ring(s, goal), goal)
	print("  simfix3 no-way search, warm: %d us (check %d us, %d relabels)" % [Time.get_ticks_usec() - t0,
		Pathfind.oracle_usec - o0, Pathfind.relabels - r0])
	t0 = Time.get_ticks_usec()
	Pathfind._find_dict(s.world, start, _ring(s, goal), goal, 6000)
	var us_old := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	Pathfind._find_win(s.world, start, _ring(s, goal), Vector2i(goal.x, goal.y + 200), 6000)
	print("  simfix3 bench: old search to budget %d us; window search 256 nodes + check %d us" % [us_old, Time.get_ticks_usec() - t0])
	# A gap in the wall: the way exists again (labels follow the change).
	for oy in range(-2, 3):
		for ox in 2:
			s.world.set_tile(h.x + WALL_DX + ox, h.y + 8 + oy, T.GRASS)
	p = Pathfind.find(s.world, start, _ring(s, goal), goal)
	t.check(p != null, "after a gap opens in the wall the goal is reachable")
	# A building closing the gap blocks it again (building tiles count, not just terrain).
	s.world.blocked[Defs.tkey(h.x + WALL_DX, h.y + 6)] = 999
	for oy in range(-2, 3):
		for ox in 2:
			s.world.blocked[Defs.tkey(h.x + WALL_DX + ox, h.y + 8 + oy)] = 999
	p = Pathfind.find(s.world, start, _ring(s, goal), goal)
	t.check(p == null, "a building filling the gap blocks the way again")

## The windowed A* gives exactly the old dictionary A*'s answer (same paths, same nulls) on many random requests.
func test_simfix3_window_search_matches_old(t) -> void:
	var bad := 0
	var n := 0
	for sd in [3, 7, 11, 14]:
		var s = _sim(sd)
		if sd == 3:
			_wall(s)
		var h: Vector2i = s.colony.home
		var rng := RandomNumberGenerator.new()
		rng.seed = sd
		for i in 60:
			var a := Vector2i(h.x + rng.randi_range(-50, 50), h.y + rng.randi_range(-50, 50))
			var b := Vector2i(h.x + rng.randi_range(-50, 50), h.y + rng.randi_range(-50, 50))
			if not s.world.passable(a.x, a.y):
				continue
			var goals := _ring(s, b)
			if goals.is_empty():
				continue
			n += 1
			var budget: int = [6000, 1000, 300][i % 3]
			var p_new = Pathfind.find(s.world, a, goals, b, budget)
			var p_old = Pathfind._find_dict(s.world, a, goals, b, budget)
			if p_new != p_old:
				bad += 1
				if bad <= 3:
					print("  simfix3 mismatch seed %d %s -> %s budget %d: new %s old %s" % [sd, a, b, budget,
						"null" if p_new == null else str(p_new.size()), "null" if p_old == null else str(p_old.size())])
	t.check(n >= 100 and bad == 0, "%d of %d requests differ from the old search" % [bad, n])

## Placement refuses a site across the river (before simfix3 it was placed, flagged unreachable, and retried
## every minute with a full path search: the balance player's quarry on seeds 7 and 14).
func test_simfix3_placement_refuses_across_a_river(t) -> void:
	var s = _sim(3)
	var h: Vector2i = s.colony.home
	var spot := _free_spot(s, h)
	t.check(spot.x >= 0 and s.placement_error("storage", spot.x, spot.y) == "", "storage spot across (no wall yet) is fine")
	_wall(s)
	s.colony._reach_memo.clear()
	var err: String = s.placement_error("storage", spot.x, spot.y)
	t.check(err == "colonists can't reach it", "storage across the river: placement says '%s'" % err)

func _free_spot(s, h: Vector2i) -> Vector2i:
	for oy in range(-6, 7):
		for ox in range(WALL_DX + 5, WALL_DX + 12):
			if s.placement_error("storage", h.x + ox, h.y + oy) == "":
				return Vector2i(h.x + ox, h.y + oy)
	return Vector2i(-1, -1)

## The spike case end to end: a storage placed, then the river cuts it off (colonists retry it every minute),
## 4 game minutes. No sim step may run a search past the component check (before simfix3: 6001-node searches,
## 60-240 ms each on the cloud runner).
func test_simfix3_unreachable_site_no_spike(t) -> void:
	var s = _sim(3)
	var h: Vector2i = s.colony.home
	var spot := _free_spot(s, h)
	t.check(spot.x >= 0, "found a storage spot east of the crate")
	s.enqueue(Commands.place(0, "storage", spot.x, spot.y))
	s.step()
	_wall(s)
	_prime(s, s.colony._agent_tile(s.colony.agents[0]), s.colony._ring_goals(s.colony.buildings.back()))
	var worst_nodes := 0
	var worst_us := 0
	var fails0 := Pathfind.fails
	for i in 30 * 60 * 4:
		var e0 := Pathfind.expanded_total
		var u0 := Time.get_ticks_usec()
		s.step()
		worst_us = maxi(worst_us, Time.get_ticks_usec() - u0)
		worst_nodes = maxi(worst_nodes, Pathfind.expanded_total - e0)
		if i % 64 == 0:
			s.events.clear()
	var site = null
	for b in s.colony.buildings:
		if b.kind == "storage":
			site = b
	t.check(site != null and not site.done, "the storage across the wall is never built")
	t.check(Pathfind.fails > fails0, "colonists did try (and fail) to reach it")
	t.check(worst_nodes <= MAX_NODES_STEP,
		"worst sim step expanded %d path nodes (want <= %d)" % [worst_nodes, MAX_NODES_STEP])
	print("  simfix3 unreachable site: worst step %d path nodes, %.1f ms" % [worst_nodes, worst_us / 1000.0])

## Seed 11 (the QA-2 167 ms step): the crate sits on a river bank; the far bank 8 tiles east is joined only by a
## 202-tile walk round the river, past the A* budget. That counts as no way now: placement refuses the far bank
## (the balance player's storage there was placed, flagged and retried 13 times) and a search ends at the check.
func test_simfix3_seed11_far_bank(t) -> void:
	var s = _sim(11)
	var far := Vector2i(654, 5611)
	t.check(s.colony.home == Vector2i(648, 5605), "seed 11 landing moved (%s): update this test" % s.colony.home)
	var err: String = s.placement_error("storage", far.x, far.y)
	t.check(err == "colonists can't reach it", "storage on seed 11's far bank: placement says '%s'" % err)
	var goals := {}
	for oy in range(-1, 3):
		for ox in range(-1, 3):
			if s.world.passable(far.x + ox, far.y + oy):
				goals[Defs.tkey(far.x + ox, far.y + oy)] = true
	_prime(s, Vector2i(647, 5604), goals)
	var p = Pathfind.find(s.world, Vector2i(647, 5604), goals, far)
	t.check(p == null and Pathfind.last_expanded <= MAX_NODES_NO_WAY,
		"far bank search: %s after %d nodes (want none within %d)" % [p, Pathfind.last_expanded, MAX_NODES_NO_WAY])
