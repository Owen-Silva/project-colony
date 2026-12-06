extends RefCounted
## Lane simfix4 (12-05: "you can progress properly on every world"). Unreachable resources: placement counts only
## tiles colonists can walk to, gatherers never try the others (no failed search per tile per minute), a gatherer
## whose tiles are cut off says so. Tick spikes: label checks no longer relabel a chunk whose passability didn't
## change, and the component flood answers as the windowed A* does. Each test was run once against the unpatched
## tree (main 7da3644) and failed there (see the lane report).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Colony = preload("res://sim/colony.gd")
const Commands = preload("res://sim/commands.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const T = Defs.Terrain

const SEED := 424242

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	s.step()
	return s

func _steps(s, n: int) -> void:
	for i in n:
		s.step()

func _events(s) -> String:
	return " | ".join(s.events) + " | " + " | ".join(s.colony.events)

## A test bed east of the crate: the quarry's range (centre c) cleared to grass, a 2-wide river at c.x+3..c.x+4 running
## 200 tiles north-south (no way round inside any search area), rock across it at c.x+6..c.x+8 (33 tiles) and, if
## `near_rock`, 12 rock tiles on the quarry's side at c.x-10..c.x-9 (farther than the far rock). `gap_y` >= 0 leaves a
## 1-tile ford through the river at that row. Returns the quarry's top-left.
func _bed(s, near_rock: bool, gap_y: int = -1) -> Vector2i:
	var h: Vector2i = s.colony.home
	var q := Vector2i(h.x + 9, h.y - 1)
	var c := Vector2i(q.x + 1, q.y + 1)
	var w = s.world
	for y in range(c.y - 16, c.y + 17):
		for x in range(c.x - 16, c.x + 17):
			if not w.blocked.has(Defs.tkey(x, y)):
				w.set_tile(x, y, T.GRASS)
	for y in range(c.y - 100, c.y + 101):
		for x in [c.x + 3, c.x + 4]:
			if y != gap_y:
				w.set_tile(x, y, T.WATER)
	for y in range(c.y - 5, c.y + 6):
		for x in range(c.x + 6, c.x + 9):
			w.set_tile(x, y, T.ROCK)
	if near_rock:
		for y in range(c.y - 2, c.y + 4):
			for x in [c.x - 10, c.x - 9]:
				w.set_tile(x, y, T.ROCK)
	return q

func _place(t, s, kind: String, p: Vector2i) -> int:
	var id: int = s.colony.next_id
	s.enqueue(Commands.place(s.tick, kind, p.x, p.y))
	s.step()
	var b = s.colony.building(id)
	t.check(b != null and b.kind == kind, "%s not placed at %s: '%s'" % [kind, p, s.placement_error(kind, p.x, p.y)])
	if b == null:
		return 0
	s.colony.debug_complete(id)
	return id

## Seed 11's quarry at (654, 5591): only rock across a river in range. Placement now refuses it with a clear reason
## (before: placed, then every worker searched for each far tile in turn).
func test_simfix4_quarry_with_only_unreachable_rock_is_refused(t) -> void:
	var s = _sim()
	var q := _bed(s, false)
	var why: String = s.placement_error("quarry", q.x, q.y)
	t.check(why == "colonists can't reach the rock in range", "quarry with rock only across a river: '%s'" % why)
	t.check(s.colony.gather_count("quarry", q.x, q.y, false) == 33, "33 rock tiles in range, all across the river")
	# A ford makes it reachable: allowed again (the memo follows the terrain).
	var s2 = _sim()
	var q2 := _bed(s2, false, q.y + 1 + 20)
	t.check(s2.placement_error("quarry", q2.x, q2.y) == "", "with a ford: '%s'" % s2.placement_error("quarry", q2.x, q2.y))

## A quarry with rock on both sides: its worker gathers the near rock and never runs a search for the far rock (before:
## each far tile was tried, failed and retried every SKIP_TICKS).
func test_simfix4_gatherer_never_searches_unreachable_tiles(t) -> void:
	var s = _sim()
	var c = s.colony
	c.add_colonists(2)
	var q := _bed(s, true)
	t.check(s.placement_error("quarry", q.x, q.y) == "", "quarry with 12 reachable rock: '%s'" % s.placement_error("quarry", q.x, q.y))
	t.check(c.gather_tiles("quarry", q.x, q.y) == 12, "12 reachable of 45: %d" % c.gather_tiles("quarry", q.x, q.y))
	var id := _place(t, s, "quarry", q)
	s.enqueue(Commands.set_workers(s.tick, id, 1))
	Pathfind.diag = true
	Pathfind.fail_log.clear()
	var far := 0
	var near := 0
	var ctr := Vector2i(q.x + 1, q.y + 1)
	for i in 30 * 150:                 # 2.5 game min: the old retry period (SKIP_TICKS) twice over
		s.step()
		for f in Pathfind.fail_log:
			var aim: Vector2i = f[1]
			if aim.x > ctr.x + 4 and absi(aim.y - ctr.y) <= 6:
				far += 1
		Pathfind.fail_log.clear()
		for a in c.agents:
			var tk = a.task.get("t") if a.task is Dictionary and a.task.get("k", "") == "gather" else null
			if tk != null:
				var p := Defs.key_tile(int(tk))
				if p.x > ctr.x + 4:
					far = maxi(far, 1)
				else:
					near += 1
	Pathfind.diag = false
	t.check(far == 0, "searches for (or tasks on) rock across the river: %d" % far)
	t.check(near > 0, "the worker gathered the near rock")
	var b = c.building(id)
	t.check(b.skip.is_empty(), "nothing in the skip list: %s" % [b.skip])

## A tile whose search failed anyway is skipped until the buildings change, not for a minute.
func test_simfix4_failed_tile_skipped_until_the_world_changes(t) -> void:
	var s = _sim()
	var c = s.colony
	var q := _bed(s, true)
	var id := _place(t, s, "quarry", q)
	var b = c.building(id)
	var d: Dictionary = Defs.bdef("quarry")
	var first: int = c._find_gather(b, d.gather, int(d.radius))
	t.check(first >= 0, "a near rock tile")
	b.skip.append([first, -c.world_mark()])
	_steps(s, 30 * 70)                 # past the old SKIP_TICKS
	t.check(c._find_gather(b, d.gather, int(d.radius)) != first, "still skipped after a minute")
	t.check(b.skip.size() == 1, "kept: %s" % [b.skip])
	var h: Vector2i = c.home
	_place(t, s, "campfire", Vector2i(h.x - 6, h.y + 6))       # the world changed
	t.check(c._find_gather(b, d.gather, int(d.radius)) == first, "tried again after a building change")
	t.check(b.skip.is_empty(), "dropped: %s" % [b.skip])

## A quarry whose rock is reached through a ford: a building placed in the ford cuts it off. The quarry then reports
## "unreachable" and its worker posts one event (before: "", and a failed search per tile per minute).
func test_simfix4_cut_off_gatherer_shows_the_flag(t) -> void:
	var s = _sim()
	var c = s.colony
	c.add_colonists(2)
	var gy: int = c.home.y - 1 + 1 + 20
	var q := _bed(s, false, gy)
	var id := _place(t, s, "quarry", q)
	var b = c.building(id)
	t.check(c.building_status(b) == "", "reachable through the ford: '%s'" % c.building_status(b))
	_place(t, s, "campfire", Vector2i(q.x + 1 + 3, gy))     # in the ford
	t.check(c.building_status(b) == "unreachable", "after the ford is built over: '%s'" % c.building_status(b))
	s.enqueue(Commands.set_workers(s.tick, id, 1))
	_steps(s, 300)
	t.check(int(b.get("dry", 0)) == 2, "flagged: dry=%s" % b.get("dry", 0))
	t.check(_events(s).contains("can't reach any more rock around the quarry"), "event: %s" % _events(s))

## Felling a tree or breaking rock changes a chunk's bytes but not its passability: the label cache keeps its labels
## (before: a relabel, 1-3 ms on the cloud runner, at the next check). A real passability change still relabels.
func test_simfix4_terrain_edit_without_passability_change_keeps_labels(t) -> void:
	var s = _sim()
	var w = s.world
	var h: Vector2i = s.colony.home
	var goal := {Defs.tkey(h.x + 30, h.y + 5): true}
	Pathfind.connected(w, h, goal, true)
	var r0 := Pathfind.relabels
	w.set_tile(h.x + 3, h.y + 3, T.STUMP)
	w.set_tile(h.x + 4, h.y + 3, T.GRAVEL)
	Pathfind.connected(w, h, goal, true)
	t.check(Pathfind.relabels == r0, "relabelled after open-to-open edits: %d" % (Pathfind.relabels - r0))
	w.set_tile(h.x + 4, h.y + 4, T.WATER)
	Pathfind.connected(w, h, goal, true)
	t.check(Pathfind.relabels == r0 + 1, "a passability change relabels its chunk: %d" % (Pathfind.relabels - r0))

## The component flood (`connected`, full) agrees with a plain 4-way tile flood of the same area (`_region`: the blocks
## of start and goal + REGION_MARGIN) over random asks round three seeds' landings (a guard for the flood's per-chunk
## neighbour lists; the windowed A* stays inside the same area).
func test_simfix4_component_flood_matches_tile_flood(t) -> void:
	var bad := 0
	var asked := 0
	for sd in [SEED, 11, 14]:
		var s = Sim.new()
		s.new_game(sd)
		var w = s.world
		var h: Vector2i = s.colony.home
		var rng := RandomNumberGenerator.new()
		rng.seed = sd
		for i in 60:
			var a := Vector2i(h.x + rng.randi_range(-40, 40), h.y + rng.randi_range(-40, 40))
			var b := Vector2i(h.x + rng.randi_range(-40, 40), h.y + rng.randi_range(-40, 40))
			if not w.passable(a.x, a.y) or not w.passable(b.x, b.y):
				continue
			var goals := {Defs.tkey(b.x, b.y): true}
			var reg: Rect2i = Pathfind._region(a, goals)
			if reg.size.x == 0:
				continue
			asked += 1
			var c := Pathfind.connected(w, a, goals, true)
			if (c == 1) != _tile_flood(w, a, b, reg):
				bad += 1
			if asked >= 25 * (1 + [SEED, 11, 14].find(sd)):
				break
	t.check(asked >= 60, "asked %d" % asked)
	t.check(bad == 0, "flood and tile flood disagree on %d of %d" % [bad, asked])

## Reference: 4-way flood from a to b over open ground inside the region's tiles (no wrap: tests stay off the seam).
func _tile_flood(w, a: Vector2i, b: Vector2i, reg: Rect2i) -> bool:
	var bs := Pathfind.BLOCK
	var x0: int = (floori(float(a.x) / bs) + reg.position.x) * bs
	var x1: int = (floori(float(a.x) / bs) + reg.end.x) * bs - 1
	var y0: int = (floori(float(a.y) / bs) + reg.position.y) * bs
	var y1: int = (floori(float(a.y) / bs) + reg.end.y) * bs - 1
	var seen := {Defs.tkey(a.x, a.y): true}
	var open: Array = [a]
	var i := 0
	while i < open.size():
		var q: Vector2i = open[i]
		i += 1
		if q == b:
			return true
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := q + d
			if n.x < x0 or n.x > x1 or n.y < y0 or n.y > y1:
				continue
			var k := Defs.tkey(n.x, n.y)
			if not seen.has(k) and w.passable(n.x, n.y):
				seen[k] = true
				open.append(n)
	return false

## The flood gathers each chunk's border neighbours once per ask (`_border` at most 4 times per chunk of the area), not
## 4 times per component reached: ~3-4 ms per warm ask on the laptop before, on every search past ORACLE_AT nodes.
func test_simfix4_flood_asks_each_border_once_per_chunk(t) -> void:
	var s = _sim()
	var q := _bed(s, false)
	var w = s.world
	var start := Vector2i(q.x - 2, q.y)
	var goals := {Defs.tkey(q.x + 1 + 7, q.y + 1): true}     # rock across the river: the flood covers the whole area
	t.check(Pathfind.connected(w, start, goals, true) == 0, "across the river")
	var reg: Rect2i = Pathfind._region(start, goals)
	var chunks: int = (reg.size.x / 4 + 2) * (reg.size.y / 4 + 2)
	var b0 := Pathfind.border_calls
	Pathfind.connected(w, start, goals, true)
	var used: int = Pathfind.border_calls - b0
	t.check(used <= 4 * chunks, "border asks %d for %d chunks" % [used, chunks])

## A gatherer's reach is flooded again only when a building lands in its area, not after every building anywhere
## (the first fix's recompute after each placement made 4-9 ms steps on the cloud runner).
func test_simfix4_reach_recomputed_only_for_nearby_buildings(t) -> void:
	var s = _sim()
	var c = s.colony
	var q := _bed(s, true)
	var id := _place(t, s, "quarry", q)
	var b = c.building(id)
	c.gather_tiles("quarry", b.x, b.y)
	var n0 := Pathfind.reach_calls
	var h: Vector2i = c.home
	var far := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(20):
		var p := Vector2i(h.x - 60 + off.x, h.y + off.y)
		if s.placement_error("campfire", p.x, p.y) == "":
			far = p
			break
	t.check(far.x != -1, "a campfire spot 60 west")
	_place(t, s, "campfire", far)
	t.check(c.gather_tiles("quarry", b.x, b.y) == 12, "still 12 reachable")
	t.check(Pathfind.reach_calls == n0, "re-flooded after a building 60 tiles away: %d" % (Pathfind.reach_calls - n0))
	_place(t, s, "campfire", Vector2i(q.x - 2, q.y))
	c.gather_tiles("quarry", b.x, b.y)
	# perf5-co: at most once (a building whose ring of 8-neighbours is open ground can't move the reach: kept, see
	# Colony._still; tests/test_perf5_co.gd checks every kept answer against a fresh one).
	t.check(Pathfind.reach_calls <= n0 + 1, "re-flooded at most once after a building beside it: %d" % (Pathfind.reach_calls - n0))
