extends RefCounted
## Lane oceans (gen 2 only): the continent mask (sim/world_gen.gd OC_*), the coastal landing (Sim._ocean_landing),
## the landmass rule for MP landings, AI colonies and bandit camps (no boats before v0.2.1), nothing in the deep
## sea, and gen 1 untouched (its digests stay pinned in test_biomes_core.gd). Prints "OCEANS ..." lines.
## tools/oceans_sweep.gd runs the same checks over 24 seeds at full size (civ paths included).
## Path rule for "land-connected": the walk crosses any passable tile and any non-ocean water (rivers and lakes:
## the swim lane lets heroes and foot units cross them); ocean water and mountains / ice are walls (sea swims
## and boats only make it easier).

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Raids = preload("res://sim/army/raids.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const T = Defs.Terrain

const SHARE_SEEDS := 20
const SHARE_LO := 30.0        # land share band (% of tiles between the polar margins): room for 8 colonies and
const SHARE_HI := 65.0        # their rings on one continent, and real seas between continents
const BIG_NODES := 900        # a "big" landmass: 900 nodes of 64 x 64 tiles (about 3.7 M tiles)
const LANDING_SEEDS := 6
const MP_SEEDS := [3, 11]
const DX8 := [1, -1, 0, 0, 1, 1, -1, -1]
const DY8 := [0, 0, 1, -1, 1, -1, 1, -1]

## Land share (% of sampled tiles between the polar margins that are not ocean), landmass count (>= 64 nodes) and
## the biggest landmass (nodes) of a gen 2 world. Samples every `step` tiles.
static func share(g, step: int) -> Array:
	var land := 0
	var n := 0
	for y in range(CD.LAT_MARGIN, Defs.WORLD_H - CD.LAT_MARGIN, step):
		for x in range(0, Defs.WORLD_W, step):
			var e_q := int(g.elevation_at(x, y) * 65536.0)
			if g.cont_c(x, y) + (clampi(e_q, -WorldGen.OC_EB, WorldGen.OC_EB) >> 2) >= WorldGen.OC_SEA:
				land += 1
			n += 1
	var masses := 0
	var l := 0
	while g.land_size(l) > 0:
		if g.land_size(l) >= 64:
			masses += 1
		l += 1
	return [100.0 * land / maxi(n, 1), masses, g.land_size(g.land_biggest())]

## Path-walk tile rule (see the header).
static func walk_ok(w, x: int, y: int, memo: Dictionary) -> bool:
	if y < 0 or y >= Defs.WORLD_H:
		return false
	var t: int = w.tile(x, y)
	if Defs.is_passable(t):
		return true
	if t != T.WATER:
		return false
	var k := Defs.tkey(posmod(x, Defs.WORLD_W), y)
	var v = memo.get(k)
	if v == null:
		v = not w.gen.is_ocean(x, y)
		memo[k] = v
	return v

static func _wdx(a: int, b: int) -> int:
	return absi(posmod(a - b + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)

## Weighted A* (8 ways, f = g + 2h) from a to b under walk_ok; tiles within 2 of b count as there (goals can be
## buildings). Returns [found, expanded]. `budget` caps the expanded tiles (found = false past it).
static func reach(w, a: Vector2i, b: Vector2i, budget: int) -> Array:
	var memo := {}
	var heap := PackedInt64Array()
	var gs := {}
	var ka := Defs.tkey(posmod(a.x, Defs.WORLD_W), a.y)
	gs[ka] = 0
	_hpush(heap, (int(maxi(_wdx(a.x, b.x), absi(a.y - b.y)) * 20) << 28) | ka)
	var done := {}
	var exp := 0
	while heap.size() > 0:
		var top := _hpop(heap)
		var k := top & ((1 << 28) - 1)
		if done.has(k):
			continue
		done[k] = true
		exp += 1
		if exp > budget:
			return [false, exp]
		var x := k % Defs.WORLD_W
		var y := k / Defs.WORLD_W
		if _wdx(x, b.x) <= 2 and absi(y - b.y) <= 2:
			return [true, exp]
		var g0: int = gs[k]
		for d in 8:
			var dx: int = DX8[d]
			var dy: int = DY8[d]
			var nx := posmod(x + dx, Defs.WORLD_W)
			var ny := y + dy
			if not walk_ok(w, nx, ny, memo):
				continue
			if d >= 4 and (not walk_ok(w, x + dx, y, memo) or not walk_ok(w, x, y + dy, memo)):
				continue   # no corner cutting
			var nk := Defs.tkey(nx, ny)
			var ng := g0 + (14 if d >= 4 else 10)
			if done.has(nk) or ng >= int(gs.get(nk, 1 << 40)):
				continue
			gs[nk] = ng
			var hx := _wdx(nx, b.x)
			var hy := absi(ny - b.y)
			var h := 10 * maxi(hx, hy) + 4 * mini(hx, hy)
			_hpush(heap, (int(ng + 2 * h) << 28) | nk)
	return [false, exp]

static func _hpush(h: PackedInt64Array, v: int) -> void:
	h.append(v)
	var i := h.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if h[p] <= v:
			break
		h[i] = h[p]
		i = p
	h[i] = v

static func _hpop(h: PackedInt64Array) -> int:
	var top := h[0]
	var last := h[h.size() - 1]
	h.resize(h.size() - 1)
	var n := h.size()
	if n == 0:
		return top
	var i := 0
	while true:
		var c := 2 * i + 1
		if c >= n:
			break
		if c + 1 < n and h[c + 1] < h[c]:
			c += 1
		if h[c] >= last:
			break
		h[i] = h[c]
		i = c
	h[i] = last
	return top

## A gen 2 game at `sd` with Player.MAX players: [sim, problems (Array of String), counts {players, camps, civs,
## sets}, the largest A* expansion]. civ_paths: also walk from the landing to every AI settlement.
static func mp_world(sd: int, civ_paths: bool, budget: int) -> Array:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var s = Sim.new()
	s.new_game(sd)
	Sim.gen_new_worlds = was
	var bad: Array = []
	var w = s.world
	var g = w.gen
	var home: Vector2i = s.colony.home
	var lab0: int = g.home_land
	if lab0 < 0 or g.land_label(home.x, home.y) != lab0:
		bad.append("landing not on a landmass (label %d, home_land %d)" % [g.land_label(home.x, home.y), lab0])
	for i in range(1, Player.MAX):
		if s.add_player("P%d" % i, "Free Folk", i) == null:
			bad.append("player %d got no landing" % i)
	var worst := 0
	var homes: Array = []
	for p in s.players:
		var hp: Vector2i = p.colony.home
		homes.append(hp)
		if g.land_label(hp.x, hp.y) != lab0:
			bad.append("player %d home %s on landmass %d (home %d)" % [p.pid, hp, g.land_label(hp.x, hp.y), lab0])
		if g.is_ocean(hp.x, hp.y):
			bad.append("player %d home %s in the sea" % [p.pid, hp])
		if p.pid > 0:
			var r := reach(w, home, hp, budget)
			worst = maxi(worst, r[1])
			if not r[0]:
				bad.append("player %d home %s: no walk from the landing (%d tiles tried)" % [p.pid, hp, r[1]])
	# bandit camps: every colony's start camp and its next ones (the hashed schedule, generated terrain)
	for pid in s.players.size():
		for k in 2:
			s.raids._spawn_camp(pid, 0)
	var camps: PackedInt64Array = s.raids.camps
	for c in camps.size() / Raids.C_N:
		var cx := int(camps[c * Raids.C_N + Raids.C_X])
		var cy := int(camps[c * Raids.C_N + Raids.C_Y])
		var ch := int(camps[c * Raids.C_N + Raids.C_HOME])
		if g.land_label(cx, cy) != lab0 or g.is_ocean(cx, cy):
			bad.append("camp %d at (%d, %d): landmass %d, ocean %s" % [c, cx, cy, g.land_label(cx, cy), g.is_ocean(cx, cy)])
		var r := reach(w, Vector2i(cx, cy), homes[ch], budget)
		worst = maxi(worst, r[1])
		if not r[0]:
			bad.append("camp %d at (%d, %d): no walk to colony %d (%d tiles tried)" % [c, cx, cy, ch, r[1]])
	for sid in s.civs.sets:
		var st: Dictionary = s.civs.sets[sid]
		var sx: int = st.x
		var sy: int = st.y
		if g.land_label(sx, sy) != lab0 or g.is_ocean(sx, sy):
			bad.append("settlement %d at (%d, %d): landmass %d" % [sid, sx, sy, g.land_label(sx, sy)])
		if civ_paths:
			var r := reach(w, home, Vector2i(sx, sy), budget)
			worst = maxi(worst, r[1])
			if not r[0]:
				bad.append("settlement %d at (%d, %d): no walk from the landing (%d tiles tried)" % [sid, sx, sy, r[1]])
	var counts := {"players": s.players.size(), "camps": camps.size() / Raids.C_N, "civs": s.civs.civs.size(),
		"sets": s.civs.sets.size()}
	return [s, bad, counts, worst]

func test_oceans_land_share(t) -> void:
	var t0 := Time.get_ticks_msec()
	var lo := 100.0
	var hi := 0.0
	var small_big := 1 << 30
	for sd in range(1, SHARE_SEEDS + 1):
		var w = World.new(sd, 2)
		var r := share(w.gen, 256)
		print("OCEANS share seed %d land %.1f%% landmasses %d biggest %d nodes" % [sd, r[0], r[1], r[2]])
		lo = minf(lo, r[0])
		hi = maxf(hi, r[0])
		small_big = mini(small_big, r[2])
		t.check(r[0] >= SHARE_LO and r[0] <= SHARE_HI, "seed %d land share %.1f%% in [%d, %d]" % [sd, r[0], SHARE_LO, SHARE_HI])
		t.check(r[2] >= BIG_NODES, "seed %d biggest landmass %d nodes >= %d" % [sd, r[2], BIG_NODES])
	print("OCEANS share %d seeds: land %.1f-%.1f%%, smallest biggest landmass %d nodes, %d ms" % [SHARE_SEEDS, lo, hi,
		small_big, Time.get_ticks_msec() - t0])

func test_oceans_landing_coast(t) -> void:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var worst := 0
	for sd in range(1, LANDING_SEEDS + 1):
		var s = Sim.new()
		s.new_game(sd)
		var g = s.world.gen
		var h: Vector2i = s.colony.home
		var lab: int = g.land_label(h.x, h.y)
		var cd: int = g.coast_dist(h.x, h.y, 7)
		print("OCEANS landing seed %d at %s landmass %d (%d nodes, biggest %d) coast %d tiles" % [sd, h, lab,
			g.land_size(lab), g.land_size(g.land_biggest()), cd])
		worst = maxi(worst, cd)
		t.check(lab >= 0 and lab == g.home_land, "seed %d landing on a landmass (%d, home_land %d)" % [sd, lab, g.home_land])
		t.check(g.land_size(lab) >= BIG_NODES or lab == g.land_biggest(), "seed %d landing on a big landmass" % sd)
		t.check(cd >= 0 and cd <= Sim.OCEAN_COAST_MAX, "seed %d landing %d tiles from the sea (<= %d)" % [sd, cd, Sim.OCEAN_COAST_MAX])
		var tt: int = g.terrain_at(h.x, h.y)   # generated terrain (the hall now stands on the home tile)
		t.check(not g.is_ocean(h.x, h.y) and tt != Defs.Terrain.WATER and tt != Defs.Terrain.MOUNTAIN \
				and tt != Defs.Terrain.ICE, "seed %d landing tile is dry land (terrain %d)" % [sd, tt])
	Sim.gen_new_worlds = was
	print("OCEANS landing %d seeds: farthest from the sea %d tiles" % [LANDING_SEEDS, worst])

func test_oceans_mp_connected(t) -> void:
	for sd in MP_SEEDS:
		var t0 := Time.get_ticks_msec()
		var r := mp_world(sd, false, 300000)
		var bad: Array = r[1]
		print("OCEANS mp seed %d %s worst A* %d tiles, %d ms; problems %s" % [sd, r[2], r[3], Time.get_ticks_msec() - t0, bad])
		t.check(int(r[2].players) == Player.MAX, "seed %d: %d players landed" % [sd, Player.MAX])
		t.check(bad.is_empty(), "seed %d: every landing, camp and AI settlement on the landing's landmass and walkable" % sd)

func test_oceans_no_deep_spawns(t) -> void:
	var was: int = Sim.gen_new_worlds
	Sim.gen_new_worlds = 2
	var s = Sim.new()
	s.new_game(MP_SEEDS[0])
	Sim.gen_new_worlds = was
	var g = s.world.gen
	var h: Vector2i = s.colony.home
	for i in 600:   # 30 s of game time: the first grazer herds spawn round the hero and the colony
		s.step()
	var bad := []
	for c in s.creatures.list:
		var cx: int = int(c.x) / Defs.SUB
		var cy: int = int(c.y) / Defs.SUB
		if g.is_ocean(cx, cy):
			bad.append(Vector2i(cx, cy))
	t.check(bad.is_empty(), "no creature in the sea (%d creatures; in it: %s)" % [s.creatures.list.size(), bad])
	var sea := 0
	var walk := []
	var dep := []
	for y in range(h.y - 160, h.y + 161, 4):
		for x in range(h.x - 160, h.x + 161, 4):
			if g.is_ocean(x, y):
				sea += 1
				if s.world.passable(x, y):
					walk.append(Vector2i(x, y))
				if s.world.deposit_id_at(x, y) >= 0:
					dep.append(Vector2i(x, y))
	t.check(walk.is_empty(), "sea tiles are never walkable (%d sampled; walkable: %s)" % [sea, walk.slice(0, 5)])
	t.check(dep.is_empty(), "no ore deposit in the sea (%s)" % [dep.slice(0, 5)])
	print("OCEANS no-deep seed %d: %d creatures, %d sampled sea tiles round the landing" % [MP_SEEDS[0],
		s.creatures.list.size(), sea])

func test_oceans_gen1_untouched(t) -> void:
	var w = World.new(5, 1)
	var g = w.gen
	var any := false
	for i in 50:
		var x := (i * 7919) % Defs.WORLD_W
		var y := 800 + (i * 104729) % (Defs.WORLD_H - 1600)
		if g.is_ocean(x, y) or g.land_label(x, y) != 0:
			any = true
	t.check(not any, "gen 1: no ocean, every tile on landmass 0")
	var r: PackedByteArray = g.ocean_deep_rect(100, 3000, 34, 34)
	var deep := 0
	for v in r:
		deep += v
	t.check(deep == 0, "gen 1: no deep water")
	t.check(g.coast_dist(100, 3000, 7) == -1 and g.coast_starts(100, 3000, 6, 900, 1280, 3).is_empty(), "gen 1: no coast")
	t.check(g.home_land == -1, "gen 1 world: home_land unset")
