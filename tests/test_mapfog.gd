extends RefCounted
## Lane mapfog: exploration memory (fog / live / last-seen) and waypoints. Pure sim tests (auto-discovered).
## sim.explore is reached dynamically (no preload of sim/explore.gd) so this file also loads on a tree without
## the feature, where every test fails on its own.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const T = Defs.Terrain
const SEED := 4242

## Commands reached at run time (not parse time) so the file loads on a tree without waypoint commands.
func _C():
	return load("res://sim/commands.gd")

func _sim(seed: int = SEED):
	var s = Sim.new()
	s.new_game(seed)
	return s

## Put the hero on tile (x, y) and run one tick (vision follows incrementally).
func _hero_to(s, x: int, y: int, ticks: int = 1) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	for i in ticks:
		s.step()

## Walk the hero tile by tile (several ticks per tile so every cell step is incremental).
func _walk(s, x0: int, y0: int, x1: int, y1: int, step_tiles: int = 1) -> void:
	var n := maxi(absi(x1 - x0), absi(y1 - y0)) / step_tiles
	for i in n + 1:
		var f := float(i) / float(maxi(n, 1))
		_hero_to(s, int(round(lerpf(x0, x1, f))), int(round(lerpf(y0, y1, f))))

## Live cells recomputed from scratch (a fresh explorer over the same sources) must equal the incremental ones.
func _live_matches_scratch(t, s, what: String) -> void:
	var e = s.explore
	e.reveal_now(s)      # colonists are checked round robin: bring the lagging ones to their cells first
	var fresh = load("res://sim/explore.gd").new()
	fresh.reveal_now(s)
	var ok: bool = fresh.counts.size() == e.counts.size()
	if ok:
		for k in fresh.counts:
			if int(e.counts.get(k, -1)) != int(fresh.counts[k]):
				ok = false
				break
	t.check(ok, "%s: incremental vision == recomputed (%d vs %d cells)" % [what, e.counts.size(), fresh.counts.size()])

func _far_x(s, d: int) -> int:
	return posmod(s.colony.home.x + d, Defs.WORLD_W)

## A tile of terrain `want` near (x, y), searching outward; Vector2i(-1, -1) if none.
func _find(s, x: int, y: int, want: int, r: int = 40) -> Vector2i:
	for rr in r:
		for oy in range(-rr, rr + 1):
			for ox in range(-rr, rr + 1):
				if maxi(absi(ox), absi(oy)) == rr and s.world.tile(x + ox, y + oy) == want:
					return Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
	return Vector2i(-1, -1)

# --- Exploration ----------------------------------------------------------------------

func test_mapfog_unexplored_stays_hidden(t) -> void:
	var s = _sim()
	var e = s.explore
	var h: Vector2i = s.hero_tile()
	t.check(e.tile_state(h.x, h.y) == 2, "hero tile is live")
	t.check(e.tile_state(h.x + 300, h.y) == 0, "300 tiles east is not explored")
	t.check(e.tile_state(h.x, h.y + 200) == 0, "200 tiles south is not explored")
	t.check(e.seen_tile(s.world, h.x + 300, h.y) == -1, "seen_tile of fog = -1")
	# A landing reveals a small area, never the world: < 40 chunks (the hero's disc + the colony).
	t.check(e.masks.size() > 0 and e.masks.size() < 40, "explored chunks after landing: %d" % e.masks.size())
	for i in 300:
		s.step()
	t.check(e.tile_state(h.x + 300, h.y) == 0, "standing still for 10 s reveals nothing far away")

func test_mapfog_walking_reveals_and_remembers(t) -> void:
	var s = _sim()
	var e = s.explore
	var h: Vector2i = s.hero_tile()
	var x1 := h.x + 260
	_walk(s, h.x, h.y, x1, h.y)
	t.check(e.tile_state(h.x + 130, h.y) == 1, "the middle of the walk is remembered (explored, out of vision)")
	t.check(e.tile_state(x1, h.y) == 2, "the walk's end is live")
	t.check(e.tile_state(x1, h.y + 30) == 2, "30 tiles beside the hero is live (vision %d)" % e.HERO_VISION)
	t.check(e.tile_state(x1, h.y + 60) == 0, "60 tiles beside the hero is not explored")
	t.check(e.tile_state(h.x + 130, h.y + e.HERO_VISION - 4) == 1, "the walk's swath is explored to the vision edge")
	_live_matches_scratch(t, s, "after a 260-tile walk")
	# Big jumps (teleport-like) take the non-incremental path and still agree.
	_hero_to(s, h.x + 1000, h.y + 40, 2)
	_hero_to(s, h.x + 1003, h.y + 41, 2)
	_live_matches_scratch(t, s, "after jumps")
	t.check(e.tile_state(x1, h.y) == 1, "the old end is remembered after jumping away")

func test_mapfog_chopped_forest_remembered_until_seen(t) -> void:
	var s = _sim()
	var e = s.explore
	var h: Vector2i = s.hero_tile()
	var f := _find(s, _far_x(s, 160), s.colony.home.y, T.FOREST, 60)
	t.check(f.x >= 0, "a forest tile ~160 tiles from the colony")
	if f.x < 0:
		return
	_hero_to(s, f.x, f.y, 2)
	t.check(e.tile_state(f.x, f.y) == 2, "forest tile live while the hero stands on it")
	_hero_to(s, f.x + 200, f.y, 2)
	t.check(e.tile_state(f.x, f.y) == 1, "forest tile remembered once the hero left")
	s.world.set_tile(f.x, f.y, T.STUMP)      # chopped out of sight (a fire, another civ, ...)
	s.step()
	t.check(s.world.tile(f.x, f.y) == T.STUMP, "the world has the stump")
	t.check(e.seen_tile(s.world, f.x, f.y) == T.FOREST, "the map still remembers forest")
	var ck: int = s.world.chunk_key(f.x / Defs.CHUNK_SIZE, f.y / Defs.CHUNK_SIZE)
	var patch: PackedInt32Array = e.seen_patch(s.world, ck)
	var li := (f.y % Defs.CHUNK_SIZE) * Defs.CHUNK_SIZE + f.x % Defs.CHUNK_SIZE
	var found := false
	for i in range(0, patch.size(), 2):
		if patch[i] == li and patch[i + 1] == T.FOREST:
			found = true
	t.check(found, "seen_patch lays forest over the stump (%d entries)" % (patch.size() / 2))
	_hero_to(s, f.x + 2, f.y, 2)             # look again
	t.check(e.seen_tile(s.world, f.x, f.y) == T.STUMP, "seen again: the map shows the stump")
	t.check(e.seen_patch(s.world, ck).size() == 0, "no patch while the chunk is live")
	_hero_to(s, f.x + 200, f.y, 2)
	t.check(e.seen_tile(s.world, f.x, f.y) == T.STUMP, "left again: the stump is what is remembered")
	s.world.set_tile(f.x, f.y, s.world.base_tile(f.x, f.y))   # regrows out of sight
	s.step()
	t.check(e.seen_tile(s.world, f.x, f.y) == T.STUMP, "regrown out of sight: still a stump on the map")

func test_mapfog_buildings_keep_vision(t) -> void:
	var s = _sim()
	var e = s.explore
	var home: Vector2i = s.colony.home
	_hero_to(s, home.x + 400, home.y, 2)
	t.check(e.tile_state(home.x, home.y) == 2, "colony centre live with the hero 400 tiles away")
	t.check(e.tile_state(home.x + 6, home.y + 6) == 2, "next to the crate is live")
	# Colonists see too: one walked out of the colony's buildings' sight.
	var a: Dictionary = s.colony.agents[0]
	var ax := posmod(home.x - 90, Defs.WORLD_W)
	a.x = ax * Defs.SUB + Defs.SUB / 2; a.y = home.y * Defs.SUB + Defs.SUB / 2
	a.px = a.x; a.py = a.y; a.path = []
	for i in e.AGENT_STRIDE + 1:
		s.step()
	t.check(e.is_live(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB), "a colonist 90 tiles out sees its own spot")
	# A building placed out there (a far campfire) is a vision source within SWEEP_TICKS.
	var spot := Vector2i(-1, -1)
	var id := 0
	for dy in range(30, 60, 3):
		for dx in range(40, 80, 3):
			if id <= 0:
				spot = Vector2i(posmod(home.x + dx, Defs.WORLD_W), home.y + dy)
				id = s.colony.place("campfire", spot.x, spot.y)
	t.check(id > 0, "placed a campfire site out of the colony's sight")
	for i in e.SWEEP_TICKS + 1:
		s.step()
	if id > 0:
		t.check(e.src_b.has(id), "new building registered as a vision source")
		t.check(e.is_live(spot.x, spot.y), "around the new building is live")
	_live_matches_scratch(t, s, "colony sources")

func test_mapfog_seam_wraps(t) -> void:
	var s = _sim()
	var e = s.explore
	var y: int = s.hero_tile().y
	_hero_to(s, 3, y, 2)
	t.check(e.is_live(Defs.WORLD_W - 4, y), "4 tiles west of x=0 is live (across the seam)")
	t.check(e.is_live(-4, y), "x = -4 wraps to the same tile")
	_walk(s, 3, y, -60, y)           # walk west across the seam, tile by tile
	t.check(e.tile_state(Defs.WORLD_W - 60, y) == 2, "hero's tile after the crossing is live")
	t.check(e.tile_state(10, y) == 1, "the east side of the seam is remembered")
	t.check(e.tile_state(Defs.WORLD_W / 2, y) == 0, "the far side of the planet is not")
	_live_matches_scratch(t, s, "after crossing the seam")

# --- Waypoints ------------------------------------------------------------------------

func test_mapfog_waypoint_commands(t) -> void:
	var s = _sim()
	var e = s.explore
	s.enqueue(_C().waypoint_add(s.tick, 120, 340, "  Iron hill  ", 3))
	s.enqueue(_C().waypoint_add(s.tick, -5, 99999, "", 99))
	s.step()
	var mine: Array = e.waypoints.filter(func(w): return w.auto == "")   # lane qol-wp: the built-in Home is there too
	t.check(mine.size() == 2, "two waypoints: %d" % mine.size())
	var a: Dictionary = mine[0]
	var b: Dictionary = mine[1]
	t.check(a.name == "Iron hill" and a.color == 3 and a.x == 120 and a.y == 340 and not a.hidden, "added: %s" % [a])
	t.check(b.name == "Waypoint %d" % b.id and b.x == Defs.WORLD_W - 5 and b.y == Defs.WORLD_H - 1, "defaults/clamps: %s" % [b])
	t.check(b.color >= 0 and b.color < e.WP_COLORS.size(), "colour index wrapped into the palette")
	s.enqueue(_C().waypoint_edit(s.tick, a.id, "Iron", 5))
	s.enqueue(_C().waypoint_hide(s.tick, b.id, true))
	s.step()
	t.check(e.waypoint(a.id).name == "Iron" and e.waypoint(a.id).color == 5, "edited")
	t.check(e.waypoint(b.id).hidden, "hidden")
	s.enqueue(_C().waypoint_hide(s.tick, b.id, false))
	s.enqueue(_C().waypoint_delete(s.tick, a.id))
	s.enqueue(_C().waypoint_delete(s.tick, 777))        # unknown id: ignored
	s.step()
	t.check(e.waypoint(a.id).is_empty() and e.waypoints.size() == 2, "deleted (b + Home left)")
	t.check(not e.waypoint(b.id).hidden, "shown again")
	var long := "x".repeat(80)
	s.enqueue(_C().waypoint_add(s.tick, 1, 1, long, 0))
	s.step()
	t.check(String(e.waypoints[-1].name).length() == e.WP_NAME_MAX, "name capped at %d" % e.WP_NAME_MAX)

func test_mapfog_waypoint_distance_wraps(t) -> void:
	var E = load("res://sim/explore.gd")
	var wp := {"x": Defs.WORLD_W - 10, "y": 500}
	var o: Vector2 = E.wp_offset(10.5, 500.5, wp)
	t.check(is_equal_approx(o.x, -20.0) and is_equal_approx(o.y, 0.0), "west across the seam: %s" % o)
	o = E.wp_offset(Defs.WORLD_W - 9.5, 500.5, {"x": 10, "y": 510})
	t.check(is_equal_approx(o.x, 20.0) and is_equal_approx(o.y, 10.0), "east across the seam: %s" % o)
	o = E.wp_offset(100.5, 0.5, {"x": 100 + Defs.WORLD_W / 2 - 1, "y": 0})
	t.check(o.x > 0.0 and absf(o.x) < Defs.WORLD_W / 2, "half a lap minus one goes east: %s" % o)

func test_mapfog_knockout_waypoint(t) -> void:
	var s = _sim()
	var e = s.explore
	var h: Vector2i = s.hero_tile()
	s.hero_guard = 0
	s.hurt_hero(10000, "a test")
	t.check(s.hero_down > 0, "hero knocked out")
	var ko: Array = e.waypoints.filter(func(w): return w.auto == "ko")
	t.check(ko.size() == 1, "one automatic waypoint")
	if ko.size() == 1:
		t.check(ko[0].name == e.WP_KO_NAME and ko[0].x == h.x and ko[0].y == h.y, "at the spot: %s" % [ko[0]])
	for i in Defs.HERO_RESPAWN_TICKS + 2:
		s.step()
	_hero_to(s, h.x + 50, h.y, 1)
	s.hero_guard = 0
	s.hurt_hero(10000, "a test")
	ko = e.waypoints.filter(func(w): return w.auto == "ko")
	t.check(ko.size() == 1 and ko[0].x == posmod(h.x + 50, Defs.WORLD_W), "moved, still one: %s" % [ko])

# --- Saves ----------------------------------------------------------------------------

func _played(t):
	var s = _sim()
	var h: Vector2i = s.hero_tile()
	_walk(s, h.x, h.y, h.x + 150, h.y + 20, 2)
	s.enqueue(_C().waypoint_add(s.tick, h.x + 10, h.y, "Camp", 2))
	s.step()
	var f := _find(s, h.x + 40, h.y, T.FOREST, 40)
	_hero_to(s, h.x + 300, h.y, 2)
	if f.x >= 0 and not s.explore.is_live(f.x, f.y):
		s.world.set_tile(f.x, f.y, T.STUMP)
		s.step()
	return [s, f]

func test_mapfog_save_roundtrip(t) -> void:
	var r: Array = _played(t)
	var s = r[0]
	var f: Vector2i = r[1]
	var text := JSON.stringify(s.to_dict(), "\t")
	var d = JSON.parse_string(text)
	t.check(d.has("explore"), "save has the explore key")
	var b = Sim.new()
	b.from_dict(d)
	t.check(JSON.stringify(b.explore.canonical()) == JSON.stringify(s.explore.canonical()), "explore state round-trips")
	var bw: Array = b.explore.waypoints.filter(func(w): return w.auto == "")   # lane qol-wp: + the built-in Home
	t.check(bw.size() == 1 and bw[0].name == "Camp" and not b.explore.home_wp().is_empty(), "waypoint round-trips")
	if f.x >= 0:
		t.check(b.explore.seen_tile(b.world, f.x, f.y) == s.explore.seen_tile(s.world, f.x, f.y), "last-seen tile round-trips")
	t.check(b.state_hash() == s.state_hash(), "state hash equal after load")
	for i in 200:
		s.step()
		b.step()
	t.check(b.state_hash() == s.state_hash(), "lockstep after 200 more ticks")

func test_mapfog_old_save_fallback(t) -> void:
	var s = _played(t)[0]
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d.erase("explore")
	d.erase("explored")                 # a save from before exploration existed at all
	var b = Sim.new()
	b.from_dict(d)
	var e = b.explore
	var home: Vector2i = b.colony.home
	var h: Vector2i = b.hero_tile()
	t.check(e.is_explored(home.x + 40, home.y), "colony surroundings revealed (40 tiles)")
	t.check(e.tile_state(h.x, h.y) == 2, "hero's spot live")
	t.check(e.tile_state(home.x + 2000, home.y) == 0, "not the whole world")
	t.check(e.masks.size() < 80, "small reveal: %d chunks" % e.masks.size())
	# With the 1B..L1a chunk list ("explored", chunk keys) those chunks stay explored.
	var d2: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	d2.erase("explore")
	d2["explored"] = s.explored.keys()
	var c = Sim.new()
	c.from_dict(d2)
	var legacy_ok := true
	for k in d2["explored"]:
		if not c.explore.masks.has(int(k)):
			legacy_ok = false
	t.check(legacy_ok, "every legacy explored chunk is explored")

## Merge check: "explore" sits beside lane orders' "orders" and lane civs' "civs"; all three optional, no
## version bump; a save without any of them still loads (civs then placed outside the explored land).
func test_mapfog_save_keys_beside_orders_civs(t) -> void:
	var s = _played(t)[0]
	var h: Vector2i = s.hero_tile()
	var cid: int = int(s.colony.agents[0].id)
	s.enqueue(_C().order(s.tick, "target", [cid], h.x + 3, h.y))
	s.step()
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	t.check(d.has("explore") and d.has("orders") and d.has("civs"), "keys: %s" % [d.keys()])
	var b = Sim.new()
	b.from_dict(d)
	t.check(not s.orders.is_empty() and not b.orders.is_empty(), "orders round-trip beside explore")
	t.check(b.state_hash() == s.state_hash(), "state hash equal after load (explore + orders + civs)")
	for i in 120:
		s.step()
		b.step()
	t.check(b.state_hash() == s.state_hash(), "lockstep after 120 more ticks")
	var d2: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	for k in ["explore", "orders", "civs"]:
		d2.erase(k)
	var c = Sim.new()
	c.from_dict(d2)
	t.check(c.explore != null and c.orders != null and c.civs != null, "old save without the three keys loads")
	t.check(c.explored.size() > 0 and c.explored == c.explore.masks, "civs got the explore masks as the explored set")

# --- Cost -----------------------------------------------------------------------------

func test_mapfog_tick_cost(t) -> void:
	var s = _sim(77)
	s.colony.add_colonists(55)
	var h: Vector2i = s.hero_tile()
	var worst := 0
	var total := 0
	var n := 600
	for i in n:
		_place_hero(s, h.x + i / 2, h.y)
		var t0 := Time.get_ticks_usec()
		s.explore.step(s)
		var dt := Time.get_ticks_usec() - t0
		total += dt
		if i >= 30:
			worst = maxi(worst, dt)
		s.step()
	print("MAPFOG explore.step cost (pop %d, hero walking): avg %.3f ms, worst (after 30) %.3f ms over %d ticks; explored chunks %d, live cells %d" %
		[s.colony.population(), total / 1000.0 / n, worst / 1000.0, n, s.explore.masks.size(), s.explore.counts.size()])
	t.check(total / n < 2000, "explore.step avg under 2 ms")

func _place_hero(s, x: int, y: int) -> void:
	s.hero_x = posmod(x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
