extends RefCounted
## Multiplayer stage 2 (lane MP-CORE, net/MP_CONTRACT.md section 1): one player's seat in the shared world.
## `sim.players[pid]`, index == pid, never reordered or reused. Shared world state (terrain, clock, weather,
## creatures, army, civs, RNG, the queue) stays on Sim. In single player there is exactly one Player (pid 0).
const Hero = preload("res://sim/hero.gd")
const Orders = preload("res://sim/orders.gd")
const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")   # BIO-LAND: gen 2 landing rules
const CD = preload("res://sim/civs/civ_defs.gd")
const Goals = preload("res://sim/goals.gd")   # lane goal-cards

const MAX := 6               # players per world
## Player colours (index = Player.color). The sim never reads them; views and the names page do.
const COLORS := [Color(0.90, 0.70, 0.25), Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25),
	Color(0.35, 0.75, 0.35), Color(0.65, 0.40, 0.85), Color(0.25, 0.80, 0.80)]
const FACTION_BASE := 16     # army faction of pid >= 1 = FACTION_BASE + pid - 1 (pid 0 keeps Faction.PLAYER = 0)
const CIV_BASE := 1000       # a player's virtual civ id = CIV_BASE + pid (plan 1.4)

var pid: int = 0
var name := ""               # username ("" in single player)
var civ := ""                # civilization name
var color: int = 0           # index into COLORS
var joined: int = 0          # tick the player landed (0 = the founder)
var present := true          # online: the hero is in the world
var defeated := false        # Hard: the colony is lost (was sim.game_over)
var hero = Hero.new()
var colony = null            # sim/colony.gd (colony.pid == pid)
var explore = null           # sim/explore.gd
var orders = Orders.new()    # sim/orders.gd (== colony.orders)
var trade = null             # sim/trade.gd or null
var families = null          # sim/families.gd or null (== colony.families)
var goals = Goals.new()      # sim/goals.gd: the chosen goal card, done cards (lane goal-cards; optional "goals" key)

func _init(p_pid: int = 0) -> void:
	pid = p_pid
	color = posmod(p_pid, COLORS.size())

func home() -> Vector2i:
	return colony.home if colony != null else Vector2i.ZERO

## Army faction of a player (ArmyDefs.Faction.PLAYER = 0 for pid 0).
static func faction_of(p: int) -> int:
	return 0 if p == 0 else FACTION_BASE + p - 1

static func civ_id_of(p: int) -> int:
	return CIV_BASE + p

## The pid behind a virtual civ id, or -1 (an AI civ).
static func pid_of_civ(id: int) -> int:
	return id - CIV_BASE if id >= CIV_BASE and id < CIV_BASE + MAX else -1

# --- Landing for a player who joins a running world (plan section 4, lane MP-CORE-L) ------------------
const LAND_RING_MIN := 300       # tiles (Chebyshev, wrapped) from the nearest other player's home ...
const LAND_RING_MAX := 600       # ... to this (40-80 s on foot: neighbours, not roommates)
const LAND_RING_WIDEN := 200     # nothing passes: the ring's outer edge moves out this far ...
const LAND_WIDEN_MAX := 4        # ... at most this many times
const LAND_PLAYER_GAP := 250     # hard floor: tiles from every other player's home
const LAND_RING_STEP := 100      # candidate rings at 300, 400, ... (a widening adds only its new rings)
const LAND_ANGLES := 24          # candidates per ring round each home, in fixed clockwise order
const LAND_CAP_BUCKET := 50      # capital-distance preference in buckets of this many tiles (then the ring's middle)
const LAND_SITE_R := 8           # a site test searches this square radius round the candidate (find_landing's tests)
const LAND_TESTS_FIRST := 4      # site tests (the expensive part: ~2-15 ms each, chunk generation included) on the
const LAND_TESTS_WIDEN := 2      # first ring, on each widening's new rings, and on the partial fallback: <= 15 per
const LAND_TESTS_PARTIAL := 3    # call (typical worlds pass on the first or second)
const LAND_TESTS_SCAN := 12      # OCEANS (gen 2): site tests over the shared landmass's nodes when the rings fail
const LAND_FLOODS_MAX := 4      # open-land floods per site test (each failed one rules out a whole pocket)
# BIO-WIDE random landing (gen 2; Owen 2026-12-10: "I just want it completely random"):
const LAND_RANDOM_TRIES := 12    # random points per join (each: one bounded site search round it)
const LAND_RANDOM_DRAWS := 64    # draws per point until one sits on the shared landmass (OCEANS reachability rule)
const LAND_RANDOM_R := 40        # a random point's site search: this square radius outward (find_landing's tests)
const LAND_POLAR_MARGIN := 64    # random points stay this far outside the polar ice band (Defs.POLAR_BAND)
static var last_land_mode := ""  # diagnostics for tools: "random", "rings" or "" (gen 1 / no other players)

## BIO-WIDE: the local landing rng of player p (seed, p); never sim.rng, so a join never moves the sim's stream.
static func land_rng(world_seed: int, p: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = (int(world_seed) * 2654435761 + (p + 1) * 40503 + 0x2b1d41) & 0x7fffffffffff
	return rng

## BIO-WIDE: one random point anywhere on the world outside the polar ice (any x, any latitude in between).
static func land_draw(rng: RandomNumberGenerator) -> Vector2i:
	var x := rng.randi_range(0, Defs.WORLD_W - 1)
	var y := rng.randi_range(Defs.POLAR_BAND + LAND_POLAR_MARGIN, Defs.WORLD_H - Defs.POLAR_BAND - LAND_POLAR_MARGIN - 1)
	return Vector2i(x, y)

## BIO-WIDE: player p's first random landing point (Sim.new_game's gen 2 search start for player 0).
static func land_point(world_seed: int, p: int) -> Vector2i:
	return land_draw(land_rng(world_seed, p))

## A fair landing tile for player `p` joining a running world (plan section 4, MP_CONTRACT `pick_landing`).
## Candidates sit on square rings (Chebyshev distance) round every other player's home, clockwise from a start
## offset drawn from a local RNG seeded by (seed, p). Cheap filters first: latitude, nearest other home inside the
## ring, every AI territory and settlement at least LANDING_CLEAR + its radius away. Survivors are ranked by how
## close their nearest AI capital distance is to player 0's at landing (LAND_CAP_BUCKET buckets), then by distance
## to the ring's middle, then generation order; the best ones get find_landing's tests (clear 3x3, forest within
## reach, open land) in a small square round the candidate, and the first tile that passes and still keeps the
## hard rules wins. Nothing passes: the ring widens (LAND_WIDEN_MAX times), then the best partial site (AI
## clearance relaxed; then a clear 3x3 that failed only the forest or open-land test). (-1, -1) only if no
## tested site has even a clear 3x3 keeping the player rules (or there are no other players). Reads sim.players,
## world, civs and seed only; never sim.rng, never sim state (world chunks it reads get generated into the world's
## cache, as any read does). Calls Sim's own landing tests (_clear3, _forest_sat, _sat_count, _open_land).
## Fixed iteration order everywhere. Measured 8-46 ms cold on 7 seeds x 5 joins; worst case 15 site tests.
static func pick_landing(sim, p: int) -> Vector2i:
	var homes: Array = []          # Vector2i, every other player with a colony, pid order
	var roads: Array = []          # their colonies' road dictionaries (lookups only)
	for q in sim.players.size():
		var pl = sim.players[q]
		if q == p or pl == null or pl.colony == null:
			continue
		homes.append(pl.colony.home)
		roads.append(pl.colony.roads)
	if homes.is_empty():
		return Vector2i(-1, -1)
	var ai := PackedInt32Array()   # x, y, clearance triples: every AI territory and settlement site
	var caps := PackedInt32Array() # x, y pairs: every AI capital
	_land_ai(sim.civs, ai, caps)
	last_land_mode = ""
	if sim.world.gen_ver >= 2:
		var rnd := _land_random(sim, p, homes, roads, ai)
		if rnd.x >= 0:
			last_land_mode = "random"
			return rnd
		last_land_mode = "rings"   # no random point passed: the ring search below and its partial fallbacks
	var cap0 := -1                 # player 0's distance to the nearest AI capital at their landing
	if p != 0 and sim.players.size() > 0 and sim.players[0] != null and sim.players[0].colony != null:
		cap0 = _land_near(sim.players[0].colony.home.x, sim.players[0].colony.home.y, caps, 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = (int(sim.seed) * 2654435761 + (p + 1) * 40503 + 0x51ed27) & 0x7fffffffffff
	var off := rng.randi_range(0, 999)          # per-mille start offset along each ring
	var lat0: int = CD.LAT_MARGIN
	var lat1: int = Defs.WORLD_H - CD.LAT_MARGIN
	var partial: Array = []        # [shortfall, cap key, mid key, idx, x, y]: kept every player rule, not the AI one
	var clear_best := Vector2i(-1, -1)   # first clear 3x3 met (best order) that failed only forest / open land
	var share_best := Vector2i(-1, -1)   # BIO-LAND (gen 2): best site that failed only the temperate share
	var share_n := -1
	var idx := 0
	var r_from := LAND_RING_MIN
	for w in LAND_WIDEN_MAX + 1:
		var r_hi := LAND_RING_MAX + w * LAND_RING_WIDEN
		var mid := (LAND_RING_MIN + r_hi) / 2
		var cands: Array = []      # [cap key, mid key, idx, x, y]
		for hi in homes.size():
			var h: Vector2i = homes[hi]
			for r in range(r_from, r_hi + 1, LAND_RING_STEP):
				for i in LAND_ANGLES:
					var t := ((i * 1000 + off) * 8 * r) / (LAND_ANGLES * 1000)
					var d := _land_square(t, r)
					var x := posmod(h.x + d.x, Defs.WORLD_W)
					var y := h.y + d.y
					idx += 1
					if y < lat0 or y >= lat1:
						continue
					if not _land_same(sim, x, y):   # OCEANS (gen 2): only on the shared landmass
						continue
					var dn := _land_near_v(x, y, homes)
					if dn < LAND_RING_MIN or dn > r_hi:
						continue
					var ck := 0 if cap0 < 0 or caps.is_empty() else absi(_land_near(x, y, caps, 2) - cap0) / LAND_CAP_BUCKET
					var short := _land_short(x, y, ai)
					if short > 0:
						partial.append([short, ck, absi(dn - mid), idx, x, y])
						continue
					cands.append([ck, absi(dn - mid), idx, x, y])
		r_from = r_hi + LAND_RING_STEP
		cands.sort_custom(_land_before)
		var n := 0
		for c: Array in cands:
			if n >= (LAND_TESTS_FIRST if w == 0 else LAND_TESTS_WIDEN):
				break
			n += 1
			var got := _land_site(sim, int(c[3]), int(c[4]))
			var spot: Vector2i = got[0]
			if spot.x >= 0 and _land_short(spot.x, spot.y, ai) <= 0 and _land_players_ok(spot, homes, roads) \
					and _land_same(sim, spot.x, spot.y):
				return spot
			var sb: Vector2i = got[2]
			if int(got[3]) > share_n and sb.x >= 0 and _land_short(sb.x, sb.y, ai) <= 0 and _land_players_ok(sb, homes, roads) \
					and _land_same(sim, sb.x, sb.y):
				share_n = int(got[3])
				share_best = sb
			var cl: Vector2i = got[1]
			if clear_best.x < 0 and cl.x >= 0 and _land_players_ok(cl, homes, roads) and _land_same(sim, cl.x, cl.y):
				clear_best = cl
	# Best partial site: the AI clearance relaxed (smallest shortfall first), still every player rule and the tests.
	partial.sort_custom(_land_before)
	for k in mini(partial.size(), LAND_TESTS_PARTIAL):
		var c: Array = partial[k]
		var got := _land_site(sim, int(c[4]), int(c[5]))
		var spot: Vector2i = got[0]
		if spot.x >= 0 and _land_players_ok(spot, homes, roads) and _land_same(sim, spot.x, spot.y):
			return spot
		var sb: Vector2i = got[2]
		if int(got[3]) > share_n and sb.x >= 0 and _land_players_ok(sb, homes, roads) and _land_same(sim, sb.x, sb.y):
			share_n = int(got[3])
			share_best = sb
		var cl: Vector2i = got[1]
		if clear_best.x < 0 and cl.x >= 0 and _land_players_ok(cl, homes, roads) and _land_same(sim, cl.x, cl.y):
			clear_best = cl
	if share_best.x >= 0:
		return share_best             # BIO-LAND: every test but the temperate share passed; highest share wins
	if clear_best.x < 0 and sim.world.gen_ver >= 2 and sim.world.gen.home_land >= 0:
		return _land_scan(sim, homes, roads, ai)   # OCEANS: the rings found nothing on the shared landmass
	return clear_best

## BIO-WIDE (gen 2): LAND_RANDOM_TRIES random points from player p's local rng (each the first of up to
## LAND_RANDOM_DRAWS draws on the shared landmass); round each, a site search outward to LAND_RANDOM_R with
## find_landing's tests (mild biome, clear 3x3, forest within reach, mild share, open land). The first site that also
## keeps the safety rules wins: LAND_PLAYER_GAP from every other home and off their roads, clear of every AI
## territory and settlement, on the shared landmass. None: the best site that failed only the mild share (same
## safety rules), else (-1, -1) and pick_landing runs its ring search and partial fallbacks. Fixed order, bounded:
## at most LAND_RANDOM_TRIES site searches.
static func _land_random(sim, p: int, homes: Array, roads: Array, ai: PackedInt32Array) -> Vector2i:
	var rng := land_rng(sim.seed, p)
	var share_best := Vector2i(-1, -1)
	var share_n := -1
	for t in LAND_RANDOM_TRIES:
		var pt := Vector2i(-1, -1)
		for k in LAND_RANDOM_DRAWS:
			var q := land_draw(rng)
			if sim.world.gen.land_label(q.x, q.y) >= 0 and _land_same(sim, q.x, q.y):
				pt = q
				break
		if pt.x < 0:
			continue
		var got := _land_site(sim, pt.x, pt.y, LAND_RANDOM_R)
		var spot: Vector2i = got[0]
		if spot.x >= 0 and _land_short(spot.x, spot.y, ai) <= 0 and _land_players_ok(spot, homes, roads) \
				and _land_same(sim, spot.x, spot.y):
			return spot
		var sb: Vector2i = got[2]
		if int(got[3]) > share_n and sb.x >= 0 and _land_short(sb.x, sb.y, ai) <= 0 and _land_players_ok(sb, homes, roads) \
				and _land_same(sim, sb.x, sb.y):
			share_n = int(got[3])
			share_best = sb
	return share_best

## OCEANS (gen 2), only when the rings found nothing: the shared landmass is small or crowded (its TEMPERATE land
## taken by AI clearances or out of the rings). Every node of the landmass at least LAND_RING_MIN from every home,
## least AI shortfall first, then nearest the other homes, then node order; up to LAND_TESTS_SCAN site tests (pass,
## below-share and clear 3x3 kept as in the rings), then the same nodes with any biome (clear 3x3 + open land).
## (-1, -1) only when the whole landmass has no such tile.
static func _land_scan(sim, homes: Array, roads: Array, ai: PackedInt32Array) -> Vector2i:
	var g = sim.world.gen
	var nodes: PackedInt32Array = g.land_nodes(g.home_land)
	var cands: Array = []
	for i in range(0, nodes.size(), 2):
		var x: int = nodes[i]
		var y: int = nodes[i + 1]
		if y < CD.LAT_MARGIN or y >= Defs.WORLD_H - CD.LAT_MARGIN:
			continue
		var dn := _land_near_v(x, y, homes)
		if dn < LAND_RING_MIN:
			continue
		cands.append([maxi(_land_short(x, y, ai), 0), dn, i, x, y])
	cands.sort_custom(_land_before)
	var clear := Vector2i(-1, -1)
	for k in mini(cands.size(), LAND_TESTS_SCAN):
		var c: Array = cands[k]
		var got := _land_site(sim, int(c[3]), int(c[4]))
		for j in [0, 2, 1]:
			var v: Vector2i = got[j]
			if v.x >= 0 and _land_players_ok(v, homes, roads) and _land_same(sim, v.x, v.y):
				if j != 1:
					return v
				if clear.x < 0:
					clear = v
	if clear.x >= 0:
		return clear
	var tested := 0
	for c: Array in cands:
		if tested >= LAND_TESTS_SCAN:
			break
		tested += 1
		var bad := {}
		var cx := int(c[3])
		var cy := int(c[4])
		for r in LAND_SITE_R + 1:
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var x := posmod(cx + ox, Defs.WORLD_W)
					var y := cy + oy
					if bad.has(Defs.tkey(x, y)) or not sim._clear3(x, y):
						continue
					var v := Vector2i(x, y)
					if _land_players_ok(v, homes, roads) and _land_same(sim, x, y) and sim._open_land(x, y, bad):
						return v
	return Vector2i(-1, -1)

## OCEANS (gen 2): the tile is on the landmass every colony shares (WorldGen.home_land; -1 = no rule; gen 1: always).
## No boats before v0.2.1, and PvP is on from day 1: every landing must be reachable without crossing the sea.
static func _land_same(sim, x: int, y: int) -> bool:
	var g = sim.world.gen
	return g.gen_ver < 2 or g.home_land < 0 or g.land_label(x, y) == g.home_land

## Point t (0 .. 8r-1) along the square ring of Chebyshev radius r, clockwise from the east side's top
## (integer only: the same tile on every machine).
static func _land_square(t: int, r: int) -> Vector2i:
	var s := t / (2 * r)
	var u := t % (2 * r)
	match s:
		0: return Vector2i(r, -r + u)
		1: return Vector2i(r - u, r)
		2: return Vector2i(-r, r - u)
		_: return Vector2i(-r + u, -r)

## Lexicographic order on the leading int keys (the last unique key, idx, makes it a total order).
static func _land_before(a: Array, b: Array) -> bool:
	for k in a.size():
		if int(a[k]) != int(b[k]):
			return int(a[k]) < int(b[k])
	return false

## Every AI territory and settlement site with its clearance (LANDING_CLEAR + radius, as civ_gen.place keeps it
## from the first landing), and every capital. Civ id order, then each civ's settlement list (saved order).
static func _land_ai(cv, ai: PackedInt32Array, caps: PackedInt32Array) -> void:
	if cv == null:
		return
	for id in cv.civ_ids():
		var c: Dictionary = cv.civs[id]
		var tr: Array = c.territory
		ai.append_array([int(tr[0]), int(tr[1]), CD.LANDING_CLEAR + int(tr[2])])
		for sid in c.settlements:
			var s = cv.sets.get(int(sid))
			if s != null:
				ai.append_array([int(s.x), int(s.y), CD.LANDING_CLEAR + int(s.r)])
		var cap = cv.sets.get(int(c.capital))
		if cap != null:
			caps.append_array([int(cap.x), int(cap.y)])

## Chebyshev distance (wrapped) from (x, y) to the nearest point of a flat x, y[, ...] list with `stride`; -1 if empty.
static func _land_near(x: int, y: int, pts: PackedInt32Array, stride: int) -> int:
	var best := -1
	for i in range(0, pts.size(), stride):
		var d := maxi(absi(Defs.wrap_dx(x, pts[i])), absi(y - pts[i + 1]))
		if best < 0 or d < best:
			best = d
	return best

static func _land_near_v(x: int, y: int, homes: Array) -> int:
	var best := 1 << 30
	for h: Vector2i in homes:
		best = mini(best, maxi(absi(Defs.wrap_dx(x, h.x)), absi(y - h.y)))
	return best

## Tiles the AI clearance is short by at (x, y) (<= 0: clear of every territory and settlement).
static func _land_short(x: int, y: int, ai: PackedInt32Array) -> int:
	var short := -(1 << 30)
	for i in range(0, ai.size(), 3):
		var d := maxi(absi(Defs.wrap_dx(x, ai[i])), absi(y - ai[i + 1]))
		short = maxi(short, ai[i + 2] - d)
	return short

## LAND_PLAYER_GAP from every other player's home, and its 3x3 on none of their roads (buildings are
## impassable, so find_landing's clear 3x3 already keeps off them).
static func _land_players_ok(t: Vector2i, homes: Array, roads: Array) -> bool:
	if _land_near_v(t.x, t.y, homes) < LAND_PLAYER_GAP:
		return false
	for rd: Dictionary in roads:
		if rd.is_empty():
			continue
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				if rd.has(Defs.tkey(t.x + ox, t.y + oy)):
					return false
	return true

## find_landing's tests round (cx, cy), bounded to LAND_SITE_R: square rings outward, the same per-tile tests in
## the same order (clear 3x3, LANDING_FOREST_MIN forest within reach, open land; failed pockets skipped). The
## forest table is built only once a clear 3x3 turns up (water and mountains cost no table), and only as big as
## the counts need (same counts as find_landing's larger table). At most LAND_FLOODS_MAX floods.
## BIO-LAND (gen 2): tiles must be mild (BIO-WIDE: any biome but Biomes.LAND_HARSH), and a pass also needs
## Sim.land_share_ok on the mild count in the LANDING_TEMPERATE_RADIUS box (same rule as find_landing); a below-share
## tile that passed the rest is kept as a fallback. site_r: the search radius (LAND_SITE_R; random points LAND_RANDOM_R).
## Returns [the passing tile or (-1, -1), the first clear 3x3 seen or (-1, -1), the best below-share tile or (-1, -1),
## its temperate count (-1 if none)].
static func _land_site(sim, cx: int, cy: int, site_r: int = LAND_SITE_R) -> Array:
	var rad: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var box := site_r + rad
	var tbox := site_r + Defs.LANDING_TEMPERATE_RADIUS
	var mild := Biomes.land_mild_table()
	var g2: bool = sim.world.gen_ver >= 2
	var floods := 0
	var sat = null
	var tsat = null
	var bad := {}
	var first := Vector2i(-1, -1)
	var fb := Vector2i(-1, -1)     # BIO-LAND: best below-share tile that passed every other test, its temperate count
	var fb_n := -1
	for r in site_r + 1:
		for oy in range(-r, r + 1):
			var ox := -r
			while ox <= r:
				var x := posmod(cx + ox, Defs.WORLD_W)
				var y := cy + oy
				if not bad.has(Defs.tkey(x, y)) and (not g2 or mild[sim.world.biome(x, y)] == 1) \
						and sim._clear3(x, y):
					if first.x < 0:
						first = Vector2i(x, y)
					if sat == null:
						sat = sim._forest_sat(cx, cy, box)
					if sim._sat_count(sat, box, ox, oy, rad) >= Defs.LANDING_FOREST_MIN:
						var n := -1
						if g2:
							if tsat == null:
								tsat = sim._temperate_sat(cx, cy, tbox)
							n = sim._sat_count(tsat, tbox, ox, oy, Defs.LANDING_TEMPERATE_RADIUS)
						var low: bool = g2 and not sim.land_share_ok(n)
						if not low or n > fb_n:
							if floods >= LAND_FLOODS_MAX:
								return [Vector2i(-1, -1), first, fb, fb_n]
							floods += 1
							if sim._open_land(x, y, bad):
								if not low:
									return [Vector2i(x, y), first, fb, fb_n]
								fb_n = n
								fb = Vector2i(x, y)
				ox += 1 if r == 0 or absi(oy) == r else 2 * r
	return [Vector2i(-1, -1), first, fb, fb_n]
