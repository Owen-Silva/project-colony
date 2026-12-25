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
const WorldGen = preload("res://sim/world_gen.gd")   # v0.2.3 landing: the sea labels (node grid)
const Climate = preload("res://sim/biomes/climate.gd")   # v0.2.3 landing: player 0's throwaway WorldGen
const Outp = preload("res://sim/outposts.gd")   # v0.2.3: landings keep off outpost claims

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
var founded := -1            # SPACE: the tick a ship founded this town, long after its player was listed here; -1 = `joined`
var present := true          # online: the hero is in the world
var defeated := false        # Hard: the colony is lost (was sim.game_over)
var lost_at := 0             # shared world: the tick it was lost (0 = not lost); one day later he lands again
var away := {}              # sim/away_book.gd: what happened in his town while he was offline ({} = nothing to tell)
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
const LAND_HOME_HALF := Defs.COLONY_RADIUS + 6   # home square half-size round a site: COLONY_RADIUS + Sim.LAND_HOME_SLACK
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

# v0.2.3 landing fix (outposts-design rule 11; gen 2 only, gen 1 never reads these): friends land on one sea.
# A "sea" is a 4-connected group of sure-ocean nodes of WorldGen's 64-tile node grid (node value + OC_EK < OC_SEA:
# every tile on a node edge between two of them is ocean water, whatever the elevation), labelled once per seed.
# A tile's sea: a capped priority flood (lowest continent value first, so it runs downhill to open water) over
# every tile within `reach` of it plus ocean water beyond, until a sure-ocean tile links to a labelled node.
const LAND_WATER_REQUIRE := true   # gen 2: player 0 starts by the largest sea; joiners land on a sea a player reaches
const LAND_WATER_MIN := 16         # nodes (64 x 64 tiles each) a sea needs to count (smaller ones count as no sea)
const LAND_WATER_MAX_DIST := 128   # a joiner's site: its sea within this many tiles (Chebyshev; a harbour in reach)
const LAND_WATER_REACH := 160      # an existing home's sea: the one within this many tiles (outpost port reach)
const LAND_WATER_FLOODS_MAX := 24  # sea floods per landing call (homes + candidate sites; each memoised)
const LAND_WATER_FLOOD_CAP := 4096 # tiles one flood pops at most (none proven by then: no sea)
const LAND_WATER_OFFSHORE := 192   # a flood runs only with a labelled sea node within reach + this (node pre-check)
const LAND_WATER_NODE_R := 4       # coast nodes: a target sea node within this many node rings (256 tiles)
const LAND_WATER_NEAR := 1500      # first LAND_WATER_TRIES_NEAR tries: coast nodes this close (Chebyshev) to a home
const LAND_WATER_TRIES := 24       # site searches in the water pass (then today's random pass, unchanged)
const LAND_WATER_TRIES_NEAR := 8   # ... the first this many also need LAND_WATER_NEAR (ships: SHIP_RANGE 3000)
const LAND_WATER_FIRST_DRAWS := 64 # land_point(seed, 0): draws until one starts by the largest sea
const LAND_WATER_FIRST_RINGS := 3  # ... its coast start has a node of that sea within this many node rings
const LAND_OCEAN_ROW_MARGIN := 3   # sea nodes stay this many node rows (192 tiles) clear of the poles (ice)

## Tools and tests only ("before" sweeps): false = today's landing exactly. The sim never writes it.
static var land_water_on := true
## Tests only (the fallback path): site searches the water pass may run. The sim never writes it.
static var land_water_tries := LAND_WATER_TRIES
static var last_land_why := ""     # diagnostics: why the water pass fell back ("" = it did not run or it passed)
static var last_land_floods := 0   # diagnostics: sea floods in the last landing call
static var last_land_pops := 0     # diagnostics: flood tiles popped in the last landing call
static var _coast_cache := {}      # _land_coast_nodes: key -> PackedInt32Array
static var _coast_part := {}       # JOINSPREAD: _land_coast_nodes passes built on earlier steps: key -> [tb, h]
static var _ocean_cache := {}      # seed * 8 + gen_ver -> [labels PackedInt32Array, sizes PackedInt32Array, largest]
static var _ocean_lock := Mutex.new()   # SPACE: a worker making a planet asks too (Sim.planet_ground)
static var prof_on := false        # tools/landing_sweep.gd: per-part timings (diagnostics only; never read by the sim)
static var prof := {}              # part -> [usec, calls] (diagnostics only)
static var last_land_mode := ""  # diagnostics for tools: "random", "rings" or "" (gen 1 / no other players)

## Diagnostics (prof_on): which landing step asked _mild_chunk / World.get_chunk (part name suffix only).
static var _prof_who := "at"

## Diagnostics only: World.get_chunk, timed as part t_gen_<who> when prof_on and the chunk was not cached yet.
static func _gchunk(world, cx: int, cy: int, who: String) -> PackedByteArray:
	if _ls != null:
		_ls_touch(cy * Defs.WORLD_WIDTH_CHUNKS + cx, SPREAD_W_TERRAIN)
	if not prof_on or world.has_chunk(cx, cy):
		return world.get_chunk(cx, cy)
	var t0 := Time.get_ticks_usec()
	var c: PackedByteArray = world.get_chunk(cx, cy)
	_prof("t_gen_" + who, t0)
	return c

## Diagnostics (prof_on): add the time since t0 to part `part` of `prof`.
static func _prof(part: String, t0: int) -> void:
	var e = prof.get(part)
	if e == null:
		e = [0, 0]
		prof[part] = e
	e[0] += Time.get_ticks_usec() - t0
	e[1] += 1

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
## v0.2.3 (LAND_WATER_REQUIRE, player 0): the first of up to LAND_WATER_FIRST_DRAWS draws whose coast start
## (WorldGen.coast_starts with Sim._ocean_landing's arguments) has a node of the largest sea within
## LAND_WATER_FIRST_RINGS node rings (Sim._ocean_landing then lands by that start); none: the first draw (today's
## point). Reads the node grid of `gen` (Sim.new_game passes its new world's) or of a throwaway WorldGen of the seed.
## `stop` (Books.Stop, on a worker): looked at once per draw; on = nobody reads the answer, it just ends.
static func land_point(world_seed: int, p: int, gen = null, stop = null) -> Vector2i:
	var rng := land_rng(world_seed, p)
	var first := land_draw(rng)
	if p != 0 or not land_water_on or not LAND_WATER_REQUIRE:
		return first
	# gen: the new world's own gen 2 generator when the caller has one (same seed and wide set: same answer, no
	# throwaway build); else a throwaway WorldGen
	var t0 := Time.get_ticks_usec() if prof_on else 0
	var g = gen if gen != null and int(gen.gen_ver) == 2 and int(gen.seed) == world_seed \
			else WorldGen.new(world_seed, 2, Climate.roll_start_set_wide(world_seed))
	if prof_on:
		_prof("lp_gen", t0)
		t0 = Time.get_ticks_usec()
	var oc := _ocean_of(g)
	if prof_on:
		_prof("lp_ocean", t0)
	var big: int = oc[2]
	if big < 0:
		return first
	var q := first
	for k in LAND_WATER_FIRST_DRAWS:
		if stop != null and stop.on:
			return first
		if k > 0:
			q = land_draw(rng)
		if prof_on:
			t0 = Time.get_ticks_usec()
		var st: Array = g.coast_starts(q.x, q.y, 6, 900, 1280, 3)
		if prof_on:
			_prof("lp_coast_starts", t0)
		if st.is_empty():
			continue
		var s0: Vector2i = st[0]
		if _sea_near(oc, s0.x, s0.y, LAND_WATER_FIRST_RINGS, {big: true}):
			return q
	return first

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
## v0.2.3 JOINSITE: one _lctx (speed-only caches) for the whole pick: nothing it reads changes inside the call.
static func pick_landing(sim, p: int) -> Vector2i:
	var outer := _lctx.is_empty()
	if outer:
		_lctx = _land_ctx_new()
	var got := _pick_landing_in(sim, p)
	if outer:
		_lctx = {}
	return got

static func _pick_landing_in(sim, p: int) -> Vector2i:
	var homes: Array = []          # Vector2i, every other player with a colony, pid order
	var roads: Array = []          # their colonies' road dictionaries (lookups only)
	for q in sim.players.size():
		var pl = sim.players[q]
		if q == p or pl == null or pl.colony == null:
			continue
		homes.append(pl.colony.home)
		roads.append(pl.colony.roads)
	if homes.is_empty():
		if not sim.land_rules.is_empty():   # SPACE: the first to land in a world begun without a colony: the site it was made round
			return Vector2i(int(sim.land_rules.x), int(sim.land_rules.y))
		return Vector2i(-1, -1)
	var ai := PackedInt32Array()   # x, y, clearance triples: every AI territory and settlement site
	var caps := PackedInt32Array() # x, y pairs: every AI capital
	_land_ai(sim.civs, ai, caps)
	last_land_mode = ""
	last_land_why = ""
	last_land_floods = 0
	last_land_pops = 0
	if sim.world.gen_ver >= 2 and land_water_on and LAND_WATER_REQUIRE:
		var wat := _land_water(sim, p, homes, roads, ai)
		if _ls_abort:
			return SPREAD_WAIT
		if wat.x >= 0:
			last_land_mode = "water"
			return wat
		if _ls == null or not _ls.has("w"):   # JOINSPREAD: once per search, not once per step
			if _ls != null:
				_ls["w"] = true
			push_warning("landing: player %d: no site on a players' sea (%s); today's landing" % [p, last_land_why])
	if sim.world.gen_ver >= 2:
		var rnd := _land_random(sim, p, homes, roads, ai)
		if _ls_abort:
			return SPREAD_WAIT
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
			if _ls_abort:
				return SPREAD_WAIT
			var spot: Vector2i = got[0]
			if spot.x >= 0 and _land_short(spot.x, spot.y, ai) <= 0 and _land_players_ok(sim, spot, homes, roads) \
					and _land_home(sim, spot.x, spot.y):
				return spot
			var sb: Vector2i = got[2]
			if int(got[3]) > share_n and sb.x >= 0 and _land_short(sb.x, sb.y, ai) <= 0 and _land_players_ok(sim, sb, homes, roads) \
					and _land_home(sim, sb.x, sb.y):
				share_n = int(got[3])
				share_best = sb
			var cl: Vector2i = got[1]
			if clear_best.x < 0 and cl.x >= 0 and _land_players_ok(sim, cl, homes, roads) and _land_home(sim, cl.x, cl.y):
				clear_best = cl
	# Best partial site: the AI clearance relaxed (smallest shortfall first), still every player rule and the tests.
	partial.sort_custom(_land_before)
	for k in mini(partial.size(), LAND_TESTS_PARTIAL):
		var c: Array = partial[k]
		var got := _land_site(sim, int(c[4]), int(c[5]))
		if _ls_abort:
			return SPREAD_WAIT
		var spot: Vector2i = got[0]
		if spot.x >= 0 and _land_players_ok(sim, spot, homes, roads) and _land_home(sim, spot.x, spot.y):
			return spot
		var sb: Vector2i = got[2]
		if int(got[3]) > share_n and sb.x >= 0 and _land_players_ok(sim, sb, homes, roads) and _land_home(sim, sb.x, sb.y):
			share_n = int(got[3])
			share_best = sb
		var cl: Vector2i = got[1]
		if clear_best.x < 0 and cl.x >= 0 and _land_players_ok(sim, cl, homes, roads) and _land_home(sim, cl.x, cl.y):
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
		if pt.x < 0 or _land_doomed(pt.x, pt.y, LAND_RANDOM_R, homes, ai) >= 0:   # JOINPERF: doomed: skip the search
			continue
		var t0 := Time.get_ticks_usec() if prof_on else 0
		var got := _land_site(sim, pt.x, pt.y, LAND_RANDOM_R)
		if prof_on:
			_prof("rnd_site", t0)
		if _ls_abort:
			return Vector2i(-1, -1)
		var spot: Vector2i = got[0]
		if spot.x >= 0 and _land_short(spot.x, spot.y, ai) <= 0 and _land_players_ok(sim, spot, homes, roads) \
				and _land_home(sim, spot.x, spot.y):
			return spot
		var sb: Vector2i = got[2]
		if int(got[3]) > share_n and sb.x >= 0 and _land_short(sb.x, sb.y, ai) <= 0 and _land_players_ok(sim, sb, homes, roads) \
				and _land_home(sim, sb.x, sb.y):
			share_n = int(got[3])
			share_best = sb
	return share_best

## v0.2.3 (LAND_WATER_REQUIRE, gen 2): a joiner's site on a sea some player already reaches. Targets: the seas of
## the other homes (each within LAND_WATER_REACH), or the largest sea when no home reaches one. Candidates: coast
## nodes of home_land (a target sea node within LAND_WATER_NODE_R rings; _land_coast_nodes), in the first
## LAND_WATER_TRIES_NEAR tries only those within LAND_WATER_NEAR of a home that reaches a sea (ships: SHIP_RANGE).
## Each try picks one with land_rng(seed, p), walks from it toward its nearest target sea node to the last tile
## still on home_land (_land_coast_point), and runs _land_random's site test there with every rule of _land_random;
## the site's own sea (within LAND_WATER_MAX_DIST) must be a target. Like _land_random, the best below-share tile
## (on a target sea) is taken when no tile passes. (-1, -1) with last_land_why set when none passes; pick_landing
## then runs today's landing unchanged.
static func _land_water(sim, p: int, homes: Array, roads: Array, ai: PackedInt32Array) -> Vector2i:
	var g = sim.world.gen
	var t0 := Time.get_ticks_usec() if prof_on else 0
	var oc := _ocean_of(g)
	if prof_on:
		_prof("w_ocean", t0)
	var big: int = oc[2]
	if big < 0:
		last_land_why = "no sea of %d+ nodes" % LAND_WATER_MIN
		return Vector2i(-1, -1)
	var memo: Dictionary = {} if _ls == null else _ls["wm"]   # JOINSPREAD: the search's floods last across its steps
	var targets := {}
	var near: Array = []           # homes that reach a sea
	for h: Vector2i in homes:
		if prof_on:
			t0 = Time.get_ticks_usec()
		var b := _water_body(sim, memo, h, LAND_WATER_REACH)
		if prof_on:
			_prof("w_home_floods", t0)
		if b >= 0:
			targets[b] = true
			near.append(h)
	if _ls_abort:
		return Vector2i(-1, -1)
	var why := ""
	if targets.is_empty():
		targets[big] = true
		why = "no home reaches a sea, aimed at the largest; "
	if prof_on:
		t0 = Time.get_ticks_usec()
	if _ls != null:   # JOINSPREAD: each of the coast-node table's three passes is one step of its own
		for ph: int in [1, 2]:
			if not _ls_heavy(_LS_COAST + ph):
				return Vector2i(-1, -1)
			_land_coast_nodes(g, oc, targets, ph)
		if not _ls_heavy(_LS_COAST):
			return Vector2i(-1, -1)
	var all := _land_coast_nodes(g, oc, targets)
	if prof_on:
		_prof("w_coast_nodes", t0)
	var close := PackedInt32Array()
	for k: int in all:
		if _land_near_v((k % WorldGen.OC_NX) * WorldGen.OC_G, (k / WorldGen.OC_NX) * WorldGen.OC_G, near) \
				<= LAND_WATER_NEAR:
			close.append(k)
	var rng := land_rng(sim.seed, p)
	var sites := 0
	var dry := 0
	var fails := [0, 0, 0, 0]      # no clear site, AI clearance, players' gap or roads, off home_land
	var share_best := Vector2i(-1, -1)
	var share_n := -1
	var pool_c := close.duplicate()
	var pool_a := all.duplicate()
	var used_c := 0
	var used_a := 0
	var seen := {}
	for t in land_water_tries:
		var k := -1
		if t < LAND_WATER_TRIES_NEAR and used_c < pool_c.size():
			var j := rng.randi_range(used_c, pool_c.size() - 1)   # partial Fisher-Yates: distinct draws
			k = pool_c[j]
			pool_c[j] = pool_c[used_c]
			pool_c[used_c] = k
			used_c += 1
		else:
			while used_a < pool_a.size() and k < 0:
				var j := rng.randi_range(used_a, pool_a.size() - 1)
				k = pool_a[j]
				pool_a[j] = pool_a[used_a]
				pool_a[used_a] = k
				used_a += 1
				if seen.has(k):
					k = -1
		if k < 0:
			break
		seen[k] = true
		if prof_on:
			t0 = Time.get_ticks_usec()
		var q := _land_coast_point(g, oc, targets, k)
		if prof_on:
			_prof("w_coast_point", t0)
		if q.x < 0 or not _land_same(sim, q.x, q.y):
			dry += 1
			continue
		var doom := _land_doomed(q.x, q.y, LAND_RANDOM_R, homes, ai)   # JOINPERF: no tile can pass: skip the search
		if doom >= 0:
			fails[doom] += 1
			continue
		if prof_on:
			t0 = Time.get_ticks_usec()
		var got := _land_site(sim, q.x, q.y, LAND_RANDOM_R)
		if prof_on:
			_prof("w_site", t0)
		if _ls_abort:
			return Vector2i(-1, -1)
		var spot: Vector2i = got[0]
		var f := _land_fail(sim, spot, homes, roads, ai)
		if f < 0:
			sites += 1
			if prof_on:
				t0 = Time.get_ticks_usec()
			var wb := _water_body(sim, memo, spot, LAND_WATER_MAX_DIST)
			if prof_on:
				_prof("w_site_floods", t0)
			if targets.has(wb):
				return spot
			continue
		# _land_random's below-share fallback, kept only on a target sea (coasts count water against the share)
		var sb: Vector2i = got[2]
		var fb := _land_fail(sim, sb, homes, roads, ai)
		if fb < 0:
			sites += 1
			if int(got[3]) > share_n and targets.has(_water_body(sim, memo, sb, LAND_WATER_MAX_DIST)):
				share_n = int(got[3])
				share_best = sb
		elif spot.x < 0 and sb.x >= 0:
			fails[fb] += 1
		else:
			fails[f] += 1
	if share_best.x >= 0:
		return share_best
	last_land_why = why + ("%d coast nodes (%d near), %d tries off land, %d sites off the players' seas (%d floods); "
			+ "fails: %d no site, %d AI, %d gap, %d off land") % [all.size(), close.size(), dry, sites, last_land_floods,
			fails[0], fails[1], fails[2], fails[3]]
	return Vector2i(-1, -1)

## v0.2.3: why tile t fails _land_random's per-site rules: -1 passes, 0 none (-1, -1), 1 AI clearance, 2 the
## players' gap or roads, 3 off home_land.
static func _land_fail(sim, t: Vector2i, homes: Array, roads: Array, ai: PackedInt32Array) -> int:
	if t.x < 0:
		return 0
	if _land_short(t.x, t.y, ai) > 0:
		return 1
	if not _land_players_ok(sim, t, homes, roads):
		return 2
	if not _land_home(sim, t.x, t.y):
		return 3
	return -1

## v0.2.3: home_land's coast nodes on the seas `targets`: every node of landmass home_land (any landmass when it is
## -1) with a node of a target sea within LAND_WATER_NODE_R node rings (x wraps), in node order. Sliding window
## counts (rows, then columns): O(nodes). Cached per seed, gen, home_land and target set (a pure function of them).
## JOINSPREAD: upto 1 / 2 builds only the first / first two of its three passes (kept in _coast_part, a speed
## cache) and returns nothing, so a spread search spends one step on each pass.
static func _land_coast_nodes(g, oc: Array, targets: Dictionary, upto: int = 3) -> PackedInt32Array:
	var keys: Array = targets.keys()
	keys.sort()
	var ck := "%d:%d:%d:%s" % [int(g.seed), int(g.gen_ver), int(g.home_land), str(keys)] + ("" if g.water == 0 else ":w%d" % g.water)   # SPACE: water moves the seas
	var hit = _coast_cache.get(ck)
	if hit != null:
		return hit
	var lab: PackedInt32Array = oc[0]
	var land: PackedInt32Array = g._lm_lab
	var nx := WorldGen.OC_NX
	var ny := WorldGen.OC_NY
	var r := LAND_WATER_NODE_R
	var part: Array = _coast_part.get(ck, [])
	if part.is_empty():
		var tb0 := PackedByteArray()
		tb0.resize(nx * ny)
		for k in tb0.size():
			tb0[k] = 1 if lab[k] >= 0 and targets.has(lab[k]) else 0
		part = [tb0]
	if upto <= 1:
		_coast_keep(ck, part)
		return PackedInt32Array()
	var tb: PackedByteArray = part[0]
	if part.size() < 2:
		var h0 := PackedInt32Array()    # per node: target sea nodes in its row within r columns
		h0.resize(nx * ny)
		for j in ny:
			var base := j * nx
			var c := 0
			for di in range(-r, r + 1):
				c += tb[base + posmod(di, nx)]
			for i in nx:
				h0[base + i] = c
				c += tb[base + posmod(i + r + 1, nx)] - tb[base + posmod(i - r, nx)]
		part = [tb, h0]
	if upto <= 2:
		_coast_keep(ck, part)
		return PackedInt32Array()
	_coast_part.erase(ck)
	var h: PackedInt32Array = part[1]
	var out := PackedInt32Array()
	var hl: int = g.home_land
	for i in nx:
		var c := 0
		for j in range(0, mini(r, ny - 1) + 1):
			c += h[j * nx + i]
		for j in ny:
			var k := j * nx + i
			if c > 0 and land[k] >= 0 and (hl < 0 or land[k] == hl):
				out.append(k)
			if j + r + 1 < ny:
				c += h[(j + r + 1) * nx + i]
			if j - r >= 0:
				c -= h[(j - r) * nx + i]
	out.sort()
	if _coast_cache.size() >= 16:
		_coast_cache.clear()
	_coast_cache[ck] = out
	return out

static func _coast_keep(ck: String, part: Array) -> void:
	if not _coast_part.has(ck) and _coast_part.size() >= 4:
		_coast_part.clear()
	_coast_part[ck] = part

## v0.2.3: from coast node k (a home_land node) toward its nearest target sea node (ring order, then row, then
## column), in steps of 8 tiles: the last tile still on k's landmass before the first one off it. (-1, -1): none.
static func _land_coast_point(g, oc: Array, targets: Dictionary, k: int) -> Vector2i:
	var lab: PackedInt32Array = oc[0]
	var nx := WorldGen.OC_NX
	var ai := k % nx
	var aj := k / nx
	var bi := -1
	var bj := -1
	for rr in range(1, LAND_WATER_NODE_R + 1):
		for nj in range(maxi(aj - rr, 0), mini(aj + rr, WorldGen.OC_NY - 1) + 1):
			var step := 1 if absi(nj - aj) == rr else 2 * rr
			for di in range(-rr, rr + 1, step):
				var l: int = lab[nj * nx + posmod(ai + di, nx)]
				if l >= 0 and targets.has(l):
					bi = ai + di
					bj = nj
					break
			if bj >= 0:
				break
		if bj >= 0:
			break
	if bj < 0:
		return Vector2i(-1, -1)
	var want: int = g._lm_lab[k]
	var ax := ai * WorldGen.OC_G
	var ay := aj * WorldGen.OC_G
	var dx := (bi - ai) * WorldGen.OC_G
	var dy := (bj - aj) * WorldGen.OC_G
	var n := maxi(absi(dx), absi(dy)) / 8
	var best := Vector2i(-1, -1)
	for s in n + 1:
		var x := ax + dx * s / n
		var y := ay + dy * s / n
		if g.land_label(x, y) != want:
			break
		best = Vector2i(posmod(x, Defs.WORLD_W), y)
	return best

## v0.2.3: the seas of WorldGen g: [node -> sea label (-1: none) PackedInt32Array, sizes PackedInt32Array, largest].
## A sea: a 4-connected group (x wraps) of sure-ocean nodes (value + OC_EK < OC_SEA) at least LAND_OCEAN_ROW_MARGIN
## rows from either pole, with at least LAND_WATER_MIN nodes (smaller groups: -1). Along a node edge between two
## such nodes c is linear, so every tile on it is ocean water: one label = one connected sea. Labels in node order;
## the largest ties to the lowest label. Node values only (a pure function of the seed); cached per seed and gen.
static func _ocean_of(g) -> Array:
	if g._lm_lab.is_empty():
		g._lm_build()
	var key: int = int(g.seed) * 8 + int(g.gen_ver) + 2 * (int(g.water) & 3)   # SPACE: gen 1-2, water 0 / 1 / 3
	_ocean_lock.lock()
	var hit = _ocean_cache.get(key)
	_ocean_lock.unlock()
	if hit != null:
		return hit
	var nx := WorldGen.OC_NX
	var node: PackedInt32Array = g._lm_node
	var lim := WorldGen.OC_SEA - WorldGen.OC_EK
	var j0 := LAND_OCEAN_ROW_MARGIN
	var j1 := WorldGen.OC_NY - 1 - LAND_OCEAN_ROW_MARGIN
	var lab := PackedInt32Array()
	lab.resize(nx * WorldGen.OC_NY)
	lab.fill(-1)
	var sizes := PackedInt32Array()
	var stack := PackedInt32Array()
	for k in range(j0 * nx, (j1 + 1) * nx):
		if lab[k] >= 0 or node[k] >= lim:
			continue
		var l := sizes.size()
		var cnt := 0
		lab[k] = l
		stack.append(k)
		while not stack.is_empty():
			var q: int = stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			cnt += 1
			var qi := q % nx
			var qj := q / nx
			for d in 4:
				var ni := qi + (1 if d == 0 else (-1 if d == 1 else 0))
				var nj := qj + (1 if d == 2 else (-1 if d == 3 else 0))
				if nj < j0 or nj > j1:
					continue
				var nk := nj * nx + posmod(ni, nx)
				if lab[nk] < 0 and node[nk] < lim:
					lab[nk] = l
					stack.append(nk)
		sizes.append(cnt)
	var big := -1
	for l in sizes.size():
		if sizes[l] >= LAND_WATER_MIN and (big < 0 or sizes[l] > sizes[big]):
			big = l
	for k in lab.size():
		if lab[k] >= 0 and sizes[lab[k]] < LAND_WATER_MIN:
			lab[k] = -1
	var out := [lab, sizes, big]
	_ocean_lock.lock()
	if _ocean_cache.size() >= 8:
		_ocean_cache.clear()
	_ocean_cache[key] = out
	_ocean_lock.unlock()
	return out

## True when a node of a sea in `seas` (label -> true) lies within `rings` node rings of (x, y)'s nearest node.
static func _sea_near(oc: Array, x: int, y: int, rings: int, seas: Dictionary) -> bool:
	var lab: PackedInt32Array = oc[0]
	var nx := WorldGen.OC_NX
	var ci := (posmod(x, Defs.WORLD_W) + 32) >> 6
	var cj := (y + 32) >> 6
	for nj in range(maxi(cj - rings, 0), mini(cj + rings, WorldGen.OC_NY - 1) + 1):
		for di in range(-rings, rings + 1):
			var l: int = lab[nj * nx + posmod(ci + di, nx)]
			if l >= 0 and seas.has(l):
				return true
	return false

const _WB_OFF := 1 << 20           # c offset in a flood heap key (|c| < 2^20)
const _WB_MASK := (1 << 28) - 1    # tile key bits (WORLD_W * WORLD_H < 2^28)

## v0.2.3: the sea (label of _ocean_of, -1: none proven) that tile o reaches: a priority flood, lowest continent
## value c first (x wraps; ties by tile key), from o over every tile within `reach` of it (Chebyshev) and, beyond
## that box, ocean water only (sure ocean on c alone; c >= OC_CORE never; else world.terrain_peek == WATER: the
## same on every peer, no chunk generated). It ends at the first sure-ocean tile that a straight row-then-column
## path of sure-ocean tiles links to a sea node, or after LAND_WATER_FLOOD_CAP pops (-1; lakes end there too).
## Skipped (-1) with no sea node within reach + LAND_WATER_OFFSHORE, and once LAND_WATER_FLOODS_MAX floods ran
## on this `memo` (memo[-1] counts them). Memoised per landing call in `memo` (keys Vector3i(x, y, reach)).
## Integer only, fixed order: the same answer on every machine.
static func _water_body(sim, memo: Dictionary, o: Vector2i, reach: int) -> int:
	var W := Defs.WORLD_W
	var ox := posmod(o.x, W)
	var mk := Vector3i(ox, o.y, reach)
	var got = memo.get(mk)
	if got != null:
		return got
	var g = sim.world.gen
	var oc := _ocean_of(g)
	var lab: PackedInt32Array = oc[0]
	var any := {}
	for l in (oc[1] as PackedInt32Array).size():
		any[l] = true
	if not _sea_near(oc, ox, o.y, (reach + LAND_WATER_OFFSHORE + 63) >> 6, any):
		memo[mk] = -1
		return -1
	# JOINSPREAD: a spread search's flood stops between pops (SPREAD_W_POP each) and resumes from ls.fw: the
	# same heap and seen set pop in the same order, so it answers as the one-shot flood does.
	var fw = null
	if _ls != null:
		if _ls_abort or _ls_left <= 0:
			_ls_abort = true
			return -1
		fw = _ls.get("fw")
		if fw != null and fw["k"] != mk:
			fw = null
	var heap := PackedInt64Array()
	var seen := {}
	var pops := 0
	if fw != null:   # this flood was counted against LAND_WATER_FLOODS_MAX when it started
		heap = fw["heap"]
		seen = fw["seen"]
		pops = int(fw["pops"])
		_ls.erase("fw")
	else:
		var floods: int = memo.get(-1, 0)
		if floods >= LAND_WATER_FLOODS_MAX:
			return -1
		memo[-1] = floods + 1
		last_land_floods += 1
		var k0 := o.y * W + ox
		seen[k0] = true
		heap.append((int(g.cont_c(ox, o.y) + _WB_OFF) << 28) | k0)
	var node: PackedInt32Array = g._lm_node
	var lim := WorldGen.OC_SEA - WorldGen.OC_EK
	var core := WorldGen.OC_CORE
	var H := Defs.WORLD_H
	var spread := _ls != null
	var res := -1
	while heap.size() > 0 and pops < LAND_WATER_FLOOD_CAP:
		if spread:
			if _ls_left <= 0:
				_ls["fw"] = {"k": mk, "heap": heap, "seen": seen, "pops": pops}
				_ls_abort = true
				return -1
			_ls_left -= SPREAD_W_POP
		# pop the smallest key (binary min-heap)
		var top: int = heap[0]
		var last: int = heap[heap.size() - 1]
		heap.resize(heap.size() - 1)
		var n := heap.size()
		if n > 0:
			var i := 0
			while true:
				var a := 2 * i + 1
				if a >= n:
					break
				if a + 1 < n and heap[a + 1] < heap[a]:
					a += 1
				if heap[a] >= last:
					break
				heap[i] = heap[a]
				i = a
			heap[i] = last
		pops += 1
		var tk: int = top & _WB_MASK
		var c: int = (top >> 28) - _WB_OFF
		var x := tk % W
		var y := tk / W
		if c < lim:
			res = _sea_link(lab, node, x, y, lim)
			if res >= 0:
				break
		for d in 4:
			var nxx := posmod(x + (1 if d == 0 else (-1 if d == 1 else 0)), W)
			var nyy := y + (1 if d == 2 else (-1 if d == 3 else 0))
			if nyy < 0 or nyy >= H:
				continue
			var nk := nyy * W + nxx
			if seen.has(nk):
				continue
			seen[nk] = true
			var nc: int = g.cont_c(nxx, nyy)
			if absi(Defs.wrap_dx(nxx, ox)) > reach or absi(nyy - o.y) > reach:
				if nc >= core:
					continue
				if nc >= lim and sim.world.terrain_peek(nxx, nyy) != Defs.Terrain.WATER:
					continue
			# push (sift up)
			var key: int = (int(nc + _WB_OFF) << 28) | nk
			var j := heap.size()
			heap.append(key)
			while j > 0:
				var pj := (j - 1) >> 1
				if heap[pj] <= key:
					break
				heap[j] = heap[pj]
				j = pj
			heap[j] = key
	last_land_pops += pops
	memo[mk] = res
	return res

## Sea label linked to sure-ocean tile (x, y) (c < lim) by a straight path: along its row to a corner column of its
## cell, then along that column to the corner node (c is linear on both legs, so both ends below lim proves every
## tile). Nearest corner first; -1 when no corner of a sea links.
static func _sea_link(lab: PackedInt32Array, node: PackedInt32Array, x: int, y: int, lim: int) -> int:
	var nx := WorldGen.OC_NX
	var i := x >> 6
	var j := y >> 6
	var fx := x & 63
	var fy := y & 63
	if j + 1 >= WorldGen.OC_NY:
		return -1
	var near_i := 1 if fx >= 32 else 0
	var near_j := 1 if fy >= 32 else 0
	for q in 4:
		var ci := (i + (near_i ^ (q & 1))) % nx
		var cj := j + (near_j ^ (q >> 1))
		var l: int = lab[cj * nx + ci]
		if l < 0:
			continue
		var cp := (node[j * nx + ci] * (64 - fy) + node[(j + 1) * nx + ci] * fy) >> 6
		if cp < lim:
			return l
	return -1

## OCEANS (gen 2), only when the rings found nothing: the shared landmass is small or crowded (its TEMPERATE land
## taken by AI clearances or out of the rings). Every node of the landmass at least LAND_RING_MIN from every home,
## least AI shortfall first, then nearest the other homes, then node order; up to LAND_TESTS_SCAN site tests (pass,
## below-share and clear 3x3 kept as in the rings), then the same nodes with any biome (clear 3x3 + open land).
## (-1, -1) only when the whole landmass has no such tile.
static func _land_scan(sim, homes: Array, roads: Array, ai: PackedInt32Array) -> Vector2i:
	var cands := _land_scan_cands(sim, homes, ai)
	var clear := Vector2i(-1, -1)
	for k in mini(cands.size(), LAND_TESTS_SCAN):
		var c: Array = cands[k]
		var got := _land_site(sim, int(c[3]), int(c[4]))
		if _ls_abort:
			return SPREAD_WAIT
		for j in [0, 2, 1]:
			var v: Vector2i = got[j]
			if v.x >= 0 and _land_players_ok(sim, v, homes, roads) and _land_home(sim, v.x, v.y):
				if j != 1:
					return v
				if clear.x < 0:
					clear = v
	if clear.x >= 0:
		return clear
	return _land_scan_any(sim, cands, homes, roads)

## _land_scan's candidates: the shared landmass's nodes inside the latitude margins and LAND_RING_MIN from every
## home, sorted by _land_before (entries: [short, near, node index, x, y]).
static func _land_scan_cands(sim, homes: Array, ai: PackedInt32Array) -> Array:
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
	return cands

## _land_scan's last resort: the first LAND_TESTS_SCAN candidates' squares (LAND_SITE_R), ring by ring, row by row,
## any biome: a clear 3x3 the players' rules allow, on the shared landmass, opening onto open land (sim._open_land;
## its closed pockets are skipped for the rest of that candidate). fix13 (rc-review-player #4): in a spread search
## it is counted and stops between tiles like a site search (SPREAD_W_TILE a tile after its terrain chunks,
## SPREAD_W_CLEAR a clear 3x3, SPREAD_W_FLOOD a flood after its near chunks), carrying on next step from its cursor
## (ls.sc: candidate, ring position, closed pockets; saved), so it never runs whole inside one step. Same tiles, same
## order, same answer as one call.
static func _land_scan_any(sim, cands: Array, homes: Array, roads: Array) -> Vector2i:
	var spread: bool = _ls != null
	var world = sim.world
	var rad: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var n := mini(cands.size(), LAND_TESTS_SCAN)
	var k := 0
	var r := 0
	var oy := 0
	var ox := 0
	var bad := {}
	if spread:
		var sc: Dictionary = _ls.get("sc", {})
		if not sc.is_empty():
			var sk: int = sc["k"]
			if sk < n and int(cands[sk][3]) == int(sc["x"]) and int(cands[sk][4]) == int(sc["y"]):
				k = sk
				r = sc["r"]
				oy = sc["oy"]
				ox = sc["ox"]
				bad = sc["bad"]
	while k < n:
		var cx := int(cands[k][3])
		var cy := int(cands[k][4])
		while r <= LAND_SITE_R:
			while oy <= r:
				while ox <= r:
					var x := posmod(cx + ox, Defs.WORLD_W)
					var y := cy + oy
					if spread:
						if _ls_left <= 0 or not _ls_chunks(world, x, y, 1):
							return _sc_keep(k, cx, cy, r, oy, ox, bad)
						_ls_left -= SPREAD_W_TILE
					if not bad.has(Defs.tkey(x, y)) and sim._clear3(x, y):
						if spread:
							_ls_left -= SPREAD_W_CLEAR
						var v := Vector2i(x, y)
						if _land_players_ok(sim, v, homes, roads) and _land_home(sim, x, y):
							if spread:
								if not _ls_chunks(world, x, y, rad):   # the flood's near terrain, a chunk at a time
									return _sc_keep(k, cx, cy, r, oy, ox, bad)
								_ls_left -= SPREAD_W_FLOOD
							if sim._open_land(x, y, bad):
								if spread:
									_ls.erase("sc")
								return v
					ox += 1 if r == 0 or absi(oy) == r else 2 * r
				oy += 1
				ox = -r
			r += 1
			oy = -r
			ox = -r
		k += 1
		r = 0
		oy = 0
		ox = 0
		bad = {}
	if spread:
		_ls.erase("sc")
	return Vector2i(-1, -1)

## _land_scan_any out of work before tile (cx + ox, cy + oy) of candidate k: keep the cursor, unwind the step.
static func _sc_keep(k: int, cx: int, cy: int, r: int, oy: int, ox: int, bad: Dictionary) -> Vector2i:
	_ls["sc"] = {"k": k, "x": cx, "y": cy, "r": r, "oy": oy, "ox": ox, "bad": bad}
	_ls_abort = true
	return SPREAD_WAIT

## OCEANS (gen 2): the tile is on the landmass every colony shares (WorldGen.home_land; -1 = no rule; gen 1: always).
## No boats before v0.2.1, and PvP is on from day 1: every landing must be reachable without crossing the sea.
static func _land_same(sim, x: int, y: int) -> bool:
	var g = sim.world.gen
	return g.gen_ver < 2 or g.home_land < 0 or g.land_label(x, y) == g.home_land

## v0.2.3: a joiner's landing site: _land_same at the tile and at the corners of the box Colony.land puts the crate
## (the home) in, so a coast site never leaves the home on an unlabelled tile (Sim._land_ring_same, player 0's rule).
static func _land_home(sim, x: int, y: int) -> bool:
	if not _land_same(sim, x, y):
		return false
	var g = sim.world.gen
	return g.gen_ver < 2 or g.home_land < 0 or sim._land_ring_same(g, Vector2i(x, y), g.home_land)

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

## JOINPERF: a site search round (x, y) to radius r can't return a tile that keeps the safety rules when one home
## alone or one AI cell alone rules out its whole square (Chebyshev with x wrapped is a metric: every tile there is
## within d + r of it). 2: a home's LAND_PLAYER_GAP covers it, 1: an AI clearance covers it, -1: not doomed.
## _land_fail would fail every tile of it (AI or gap), so skipping the search changes no pick, only diagnostics.
static func _land_doomed(x: int, y: int, r: int, homes: Array, ai: PackedInt32Array) -> int:
	for h: Vector2i in homes:
		if maxi(absi(Defs.wrap_dx(x, h.x)), absi(y - h.y)) + r < LAND_PLAYER_GAP:
			return 2
	for i in range(0, ai.size(), 3):
		if maxi(absi(Defs.wrap_dx(x, ai[i])), absi(y - ai[i + 1])) + r < ai[i + 2]:
			return 1
	return -1

## Tiles the AI clearance is short by at (x, y) (<= 0: clear of every territory and settlement).
static func _land_short(x: int, y: int, ai: PackedInt32Array) -> int:
	var short := -(1 << 30)
	for i in range(0, ai.size(), 3):
		var d := maxi(absi(Defs.wrap_dx(x, ai[i])), absi(y - ai[i + 1]))
		short = maxi(short, ai[i + 2] - d)
	return short

## LAND_PLAYER_GAP from every other player's home, and its 3x3 on none of their roads (buildings are
## impassable, so find_landing's clear 3x3 already keeps off them), and its home square meets no outpost claim (v0.2.3).
static func _land_players_ok(sim, t: Vector2i, homes: Array, roads: Array) -> bool:
	if _land_near_v(t.x, t.y, homes) < LAND_PLAYER_GAP:
		return false
	for rd: Dictionary in roads:
		if rd.is_empty():
			continue
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				if rd.has(Defs.tkey(t.x + ox, t.y + oy)):
					return false
	# v0.2.3 outposts: the new home square (COLONY_RADIUS round a crate up to LAND_HOME_SLACK from t) meets no
	# player's outpost claim (blueprints too): the reverse of Outposts' E_OVERLAP_OTHER, so a claim never ends up
	# inside another colony's land. This also covers t's own 3x3.
	var w := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	for p in sim.players:
		if p.colony == null:
			continue
		var a := Outp._cache(p.colony)
		var i := 0
		while i < a.size():
			if Outp._circle_square(Vector2i(a[i], a[i + 1]), a[i + 2], w, LAND_HOME_HALF):
				return false
			i += Outp.STRIDE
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
	var ls = _ls
	var mk := Vector3i(cx, cy, site_r)
	var cur = null
	if ls != null:   # JOINSPREAD: a site searched on an earlier step answers from the memo; out of work: stop here
		var m = ls["memo"].get(mk)
		if m != null:
			return m
		if _ls_abort or _ls_left <= 0:
			_ls_abort = true
			return [Vector2i(-1, -1), Vector2i(-1, -1), Vector2i(-1, -1), -1]
		cur = ls["cur"]
		if cur.is_empty() or cur.get("k") != mk:
			cur = {"k": mk}
	# JOINBIOME: chunks this near the centre likely need their terrain too (_clear3, forest counts): there a mixed
	# chunk's mild table comes from the full generation; farther out (mild counts only) from the biome-only path.
	_mild_near = Vector3i(cx, cy, site_r + Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK + 1)
	var own := _lctx.is_empty()   # JOINSITE: called outside pick_landing (tests, tools): caches for this call only
	if own:
		_lctx = _land_ctx_new()
	_mild_lazy = true
	var got := _land_site_in(sim, cx, cy, site_r, _lctx, cur)
	_mild_lazy = false
	if own:
		_lctx = {}
	_mild_near = Vector3i(0, 0, -1)
	if ls != null:
		if got.is_empty():   # stopped mid-search: the cursor carries on next step
			ls["cur"] = cur
			_ls_abort = true
			return [Vector2i(-1, -1), Vector2i(-1, -1), Vector2i(-1, -1), -1]
		ls["memo"][mk] = got
		ls["cur"] = {}
	return got

static func _land_site_in(sim, cx: int, cy: int, site_r: int, ctx: Dictionary, cur = null) -> Array:
	var world = sim.world
	var rad: int = Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
	var mild := Biomes.land_mild_table()
	var g2: bool = world.gen_ver >= 2
	var floods := 0
	if g2:
		_mild_bind(world)
	var tch: Dictionary = ctx["t"]   # JOINSITE: chunk key -> terrain bytes (World.get_chunk), this pick only
	var fch: Dictionary = ctx["f"]   # JOINPERF: chunk key -> forest table of its terrain (this pick only)
	var ww := Defs.WORLD_W
	var bad := {}
	var first := Vector2i(-1, -1)
	var fb := Vector2i(-1, -1)     # BIO-LAND: best below-share tile that passed every other test, its temperate count
	var fb_n := -1
	# JOINSPREAD: the rings as explicit loops so a spread search (cur != null) stops between tiles once its step's
	# work is spent and carries on from the same tile next step (same tiles, same order as one call).
	var spread: bool = cur != null
	var r := 0
	var oy := 0
	var ox := 0
	if spread and cur.has("r"):
		r = cur["r"]
		oy = cur["oy"]
		ox = cur["ox"]
		bad = cur["bad"]
		first = cur["first"]
		fb = cur["fb"]
		fb_n = cur["fb_n"]
		floods = cur["fl"]
	while r <= site_r:
		while oy <= r:
			while ox <= r:
				var x := posmod(cx + ox, ww)
				var y := cy + oy
				if spread:
					# JOINSPREAD: the terrain round the tile is generated first, a chunk at a time (stops between chunks)
					if _ls_left <= 0 or not _ls_chunks(world, x, y, 1):
						_cur_keep(cur, r, oy, ox, bad, first, fb, fb_n, floods)
						return []
					_ls_left -= SPREAD_W_TILE
				if not bad.has(y * ww + x) and (not g2 or _mild_at(world, x, y, mild)) \
						and _clear3t(world, tch, x, y):
					if first.x < 0:
						first = Vector2i(x, y)
					var t1 := Time.get_ticks_usec() if prof_on else 0
					if spread:
						_ls_left -= SPREAD_W_CLEAR
						if not _ls_chunks(world, x, y, rad):   # the forest box's terrain, as above (keeps `first`)
							_cur_keep(cur, r, oy, ox, bad, first, fb, fb_n, floods)
							return []
					var fc := _forest_count(world, fch, x, y, rad)   # JOINPERF: == _forest_sat's count; only chunks round this tile
					if prof_on:
						_prof("site_forest", t1)
					if fc >= Defs.LANDING_FOREST_MIN:
						var n := -1
						var low := false
						var skip := false   # the share test settled below share with n <= fb_n: no flood, as the exact count gives
						var exact := true   # JOINSITE: n is the exact count (or not needed)
						if g2:
							var t0 := Time.get_ticks_usec() if prof_on else 0
							# JOINSITE: bounds narrowed a chunk at a time until they settle what the exact count would
							if spread and not _ls_box(world, x, y, Defs.LANDING_TEMPERATE_RADIUS):
								# JOINSPREAD: out of work tabling the box: this tile again next step (nothing kept but `first`)
								cur["r"] = r
								cur["oy"] = oy
								cur["ox"] = ox
								cur["bad"] = bad
								cur["first"] = first
								cur["fb"] = fb
								cur["fb_n"] = fb_n
								cur["fl"] = floods
								return []
							var nb := _mild_settle(sim, world, x, y, fb_n)
							if sim.land_share_ok(nb.x):
								n = nb.x   # share met whatever the rest holds (n is used only below share)
							elif nb.y <= fb_n:
								skip = true
							else:
								low = true
								n = nb.x   # > fb_n here (or exact); the exact count only if this tile becomes the fallback
								exact = nb.x == nb.y
							if prof_on:
								_prof("site_temperate", t0)
						if not skip and (not low or n > fb_n):
							if floods >= LAND_FLOODS_MAX:
								return [Vector2i(-1, -1), first, fb, fb_n]
							floods += 1
							if spread:
								_ls_left -= SPREAD_W_FLOOD
							var t0 := Time.get_ticks_usec() if prof_on else 0
							var open := _open_ctx(world, ctx, x, y, bad)   # JOINSITE: == sim._open_land(x, y, bad)
							if prof_on:
								_prof("site_open_land", t0)
							if open:
								if not low:
									return [Vector2i(x, y), first, fb, fb_n]
								if not exact:
									var t2 := Time.get_ticks_usec() if prof_on else 0
									_prof_who = "count"
									n = _mild_count(world, x, y, Defs.LANDING_TEMPERATE_RADIUS)
									_prof_who = "at"
									if prof_on:
										_prof("site_temperate", t2)
								fb_n = n
								fb = Vector2i(x, y)
				ox += 1 if r == 0 or absi(oy) == r else 2 * r
			oy += 1
			ox = -r
		r += 1
		oy = -r
		ox = -r
	return [Vector2i(-1, -1), first, fb, fb_n]

# --- v0.2.3 JOINSPREAD: a join's landing pick spread over ticks ---------------------------------------------------
## A friend joining a running world: Sim keeps a search (spread_new) and calls spread_step once a tick until it
## answers. Each step reruns _pick_landing_in from the top with the same fixed order, but every site search finished on
## an earlier step answers from the search's memo, the water floods from its flood memo, and the site search in
## progress carries on from its cursor (the next tile). A step stops (SPREAD_WAIT) once its SPREAD_BUDGET work units
## are spent, only between tiles, before a site search or before a sea flood, so the last step runs exactly the
## one-shot pick's code on the same answers: the same site as pick_landing. Work units are counted, never timed:
## a tile tested (SPREAD_W_TILE), a clear 3x3 (SPREAD_W_CLEAR), an open-land flood (SPREAD_W_FLOOD), and the first time the search touches a terrain chunk (SPREAD_W_TERRAIN, a generation at most) or
## a chunk's mildness table (SPREAD_W_MILD). "First time" is the search's own `seen` set (saved), never World's or
## Player's caches (those differ between machines), so every machine stops at the same tile on the same tick.
## A sea flood stops between pops (SPREAD_W_POP each; resumes from ls.fw, saved). The coast-node table's three
## passes (~26 ms together on CI) are indivisible: each runs alone as the first new work of a step and spends the
## rest of it (_ls_heavy; one it stopped is owed to the next step, ls.hv).
## The speed caches (_lctx) are fresh each step: terrain and World.blocked are read live that tick on every machine,
## and a save made mid-search (spread_to_save: memo, flood memo, cursor, seen) loads and finishes the same.
## Budget: SPREAD_BUDGET units a step (a tick). Measured on CI runners (tools/spread_sweep.gd, 48 joiners: seeds
## 1-10, 106, 130, 195 x p1-3): the worst step 20.3 ms on the slowest runner (where 130 p1's one-shot pick took 989 ms),
## a step overshoots the budget by at most one tile's work (<= ~3800 units); 130 p1 lands in 139 steps (~4.6 s).
const SPREAD_BUDGET := 2000
const SPREAD_W_TILE := 1
const SPREAD_W_CLEAR := 4
const SPREAD_W_FLOOD := 150
const SPREAD_W_POP := 8           # one sea-flood pop (a whole flood is up to LAND_WATER_FLOOD_CAP of them)
const SPREAD_W_TERRAIN := 900
const SPREAD_W_MILD := 10         # a uniform chunk's mildness (no table)
const SPREAD_W_MILD_FULL := 600   # a mixed chunk's mildness table, read for one tile
const SPREAD_W_MILD_BOX := 300    # a mixed chunk in a share count's box (the count tables some of them)
const SPREAD_WAIT := Vector2i(-2, -2)   # spread_step: not answered yet
const _LS_MILD := 1 << 24               # seen key offset for mildness tables (terrain chunk keys are below it)
static var _ls = null                   # the search spread_step is running (Dictionary), else null
static var _ls_left := 0                # work units left in this step
static var _ls_abort := false           # this step ran out: unwind (nothing it returns is kept)
static var spread_budget := SPREAD_BUDGET   # tests and tools may shrink it (sim reads this)
static var _ls_b0 := 0                  # this step's budget (a heavy piece starts only while _ls_left == _ls_b0)
const _LS_COAST := 3 << 24              # seen key: this search's coast-node table is built

## A new search for player p's landing (Sim keeps it until spread_step answers).
static func spread_new(p: int) -> Dictionary:
	return {"pid": p, "memo": {}, "wm": {}, "cur": {}, "seen": {}, "steps": 0, "units": 0}

## One step of search `ls` with `budget` work units: the site (as pick_landing: (-1, -1) = none) or SPREAD_WAIT.
static func spread_step(sim, ls: Dictionary, budget: int = -1) -> Vector2i:
	var was_ctx := _lctx
	_lctx = _land_ctx_new()
	_ls = ls
	_ls_left = spread_budget if budget < 0 else budget
	var b0 := _ls_left
	_ls_b0 = b0
	_ls_abort = false
	var got := _pick_landing_in(sim, int(ls["pid"]))
	var ab := _ls_abort
	ls["steps"] = int(ls["steps"]) + 1
	ls["units"] = int(ls["units"]) + b0 - _ls_left
	_ls = null
	_ls_abort = false
	_lctx = was_ctx
	return SPREAD_WAIT if ab else got

## A heavy, indivisible piece (a sea flood, the coast-node table: up to ~25 ms each) runs only as the first work
## of a step and ends that step's work: anything else counted before it, it stops the step (it starts the next
## one). seen_key >= 0: done once per search (marked in `seen`). False = stop (the caller unwinds).
## A piece it stopped is owed (ls.hv, saved): the next step's first heavy piece runs whatever came before it
## (that replay is saved progress plus at most the tile it stopped on), so every search moves on.
static func _ls_heavy(seen_key: int) -> bool:
	if _ls_abort:
		return false
	if seen_key >= 0 and _ls["seen"].has(seen_key):
		return true   # done on an earlier step (its cache answers; cold after a load: rebuilt uncounted, the same)
	if _ls_left < _ls_b0 and not _ls.get("hv", false):
		_ls_abort = true
		_ls["hv"] = true
		return false
	_ls.erase("hv")
	if seen_key >= 0:
		_ls["seen"][seen_key] = true
	_ls_left = 0
	return true

## Count a chunk the first time this search touches it (key: terrain chunk key, or + _LS_MILD for mildness).
## Generate the terrain chunks in the square of radius rad round (x, y) (rows clamped), one at a time, each counted
## the first time this search touches it (_gchunk): result-neutral (World's own chunks), it only moves the
## generation before the tile so a step stops between chunks. False = out of work (the caller redoes the tile).
static func _ls_chunks(world, x: int, y: int, rad: int) -> bool:
	var n := Defs.CHUNK_SIZE
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var seen: Dictionary = _ls["seen"]
	var ya := maxi(y - rad, 0)
	var yb := mini(y + rad, Defs.WORLD_H - 1)
	if ya > yb:
		return true
	for ccy in range(ya / n, yb / n + 1):
		for ccx in range(floori((x - rad) / float(n)), floori((x + rad) / float(n)) + 1):
			var wcx := posmod(ccx, wc)
			if seen.has(ccy * wc + wcx):
				continue
			if _ls_left <= 0:
				return false
			_gchunk(world, wcx, ccy, "pre")
	return true

## A site search's tile cursor, kept for the next step (see _land_site_in).
static func _cur_keep(cur: Dictionary, r: int, oy: int, ox: int, bad: Dictionary, first: Vector2i, fb: Vector2i,
		fb_n: int, floods: int) -> void:
	cur["r"] = r
	cur["oy"] = oy
	cur["ox"] = ox
	cur["bad"] = bad
	cur["first"] = first
	cur["fb"] = fb
	cur["fb_n"] = fb_n
	cur["fl"] = floods

static func _ls_touch(k: int, w: int) -> void:
	var seen: Dictionary = _ls["seen"]
	if not seen.has(k):
		seen[k] = true
		_ls_left -= w

## Table the mildness of the chunks in the square of radius rad round (x, y) (rows clamped to the map), one chunk
## at a time, counting each the first time this search touches it: what _mild_settle / _mild_count may table there,
## whichever chunks this machine has tabled already (uniform or mixed is the world's, not the cache's). Tabling them
## here (result-neutral caches) splits a tile's heaviest work over steps. False = out of work before the box is
## done: the caller stops before this tile and does it again next step (the chunks tabled so far stay seen).
static func _ls_box(world, x: int, y: int, rad: int) -> bool:
	var n := Defs.CHUNK_SIZE
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var seen: Dictionary = _ls["seen"]
	var ya: int = clampi(y - rad, 0, Defs.WORLD_H - 1) / n
	var yb: int = clampi(y + rad, 0, Defs.WORLD_H - 1) / n
	for ccy in range(ya, yb + 1):
		for ccx in range((x - rad) >> 5, ((x + rad) >> 5) + 1):
			var cx := posmod(ccx, wc)
			var k := ccy * wc + cx
			if seen.has(k + _LS_MILD):
				continue
			if _ls_left <= 0:
				return false
			seen[k + _LS_MILD] = true
			var v = _mild_chunk(world, cx, ccy)
			_ls_left -= SPREAD_W_MILD if v is int else SPREAD_W_MILD_BOX
	return true

## fix13: a search's hashed counters (Sim._joining_state): ints only, the same on every machine on the same tick
## (work is counted from the search's own saved state, never a cache), and after a save / load.
static func spread_canonical(ls: Dictionary) -> Array:
	var cu: Dictionary = ls["cur"]
	var at: Array = []
	if cu.has("k"):
		var ck: Vector3i = cu["k"]
		at = [ck.x, ck.y, ck.z]
		if cu.has("r"):
			at += [int(cu["r"]), int(cu["oy"]), int(cu["ox"]), (cu["bad"] as Dictionary).size()]
	var fw = ls.get("fw")
	var sc: Array = []
	if ls.has("sc"):
		var c: Dictionary = ls["sc"]
		sc = [int(c["k"]), int(c["x"]), int(c["y"]), int(c["r"]), int(c["oy"]), int(c["ox"]), (c["bad"] as Dictionary).size()]
	return [int(ls["steps"]), int(ls["units"]), (ls["memo"] as Dictionary).size(), (ls["wm"] as Dictionary).size(),
			(ls["seen"] as Dictionary).size(), bool(ls.get("hv", false)), at,
			int(fw["pops"]) if fw is Dictionary else -1, sc]

## What a search has found and still has to look at, for the live check (net/lockstep.gd "w:rules"): the values themselves,
## where spread_canonical() has only their number. Sorted, so the order they were found in says nothing; the flood's open
## list is a heap and stays in its own order (that order decides what comes next).
static func spread_contents(ls: Dictionary) -> Array:
	var d := spread_to_save(ls)
	(d["memo"] as Array).sort()
	(d["wm"] as Array).sort()
	return [d["pid"], d["memo"], d["wm"], d["wf"], d["cur"].get("k", []), d["cur"].get("at", []), _sorted_ints(d["cur"].get("bad", [])),
			_sorted_ints(d["seen"]), d["fw"].get("k", []), d["fw"].get("heap", []), _sorted_ints(d["fw"].get("seen", [])),
			d["sc"].get("at", []), _sorted_ints(d["sc"].get("bad", []))]

static func _sorted_ints(a: Array) -> PackedInt64Array:
	var out := PackedInt64Array(a)
	out.sort()
	return out

## Search state as JSON-safe ints (the save's optional "joining" entries).
static func spread_to_save(ls: Dictionary) -> Dictionary:
	var memo: Array = []
	for mk: Vector3i in ls["memo"]:
		var g: Array = ls["memo"][mk]
		var a: Vector2i = g[0]
		var c: Vector2i = g[1]
		var f: Vector2i = g[2]
		memo.append([mk.x, mk.y, mk.z, a.x, a.y, c.x, c.y, f.x, f.y, int(g[3])])
	var wm: Array = []
	for k in ls["wm"]:
		if k is Vector3i:
			wm.append([k.x, k.y, k.z, int(ls["wm"][k])])
	var cur := {}
	var cu: Dictionary = ls["cur"]
	if not cu.is_empty():
		var ck: Vector3i = cu["k"]
		cur["k"] = [ck.x, ck.y, ck.z]
		if cu.has("r"):
			var fi: Vector2i = cu["first"]
			var fb: Vector2i = cu["fb"]
			cur["at"] = [int(cu["r"]), int(cu["oy"]), int(cu["ox"]), fi.x, fi.y, fb.x, fb.y, int(cu["fb_n"]), int(cu["fl"])]
			cur["bad"] = (cu["bad"] as Dictionary).keys()
	return {"pid": int(ls["pid"]), "memo": memo, "wm": wm, "wf": int(ls["wm"].get(-1, 0)), "cur": cur,
			"seen": (ls["seen"] as Dictionary).keys(), "steps": int(ls["steps"]), "units": int(ls["units"]),
			"hv": bool(ls.get("hv", false)), "fw": _fw_to_save(ls.get("fw")), "sc": _sc_to_save(ls.get("sc"))}

## fix13: the last-resort scan's cursor (ls.sc) as JSON-safe ints ({} = none; an optional key in older saves).
static func _sc_to_save(sc) -> Dictionary:
	if sc == null:
		return {}
	return {"at": [int(sc["k"]), int(sc["x"]), int(sc["y"]), int(sc["r"]), int(sc["oy"]), int(sc["ox"])],
			"bad": (sc["bad"] as Dictionary).keys()}

## A sea flood stopped mid-way (ls.fw) as JSON-safe arrays ({} = none).
static func _fw_to_save(fw) -> Dictionary:
	if fw == null:
		return {}
	var k: Vector3i = fw["k"]
	var heap: Array = []
	for v: int in (fw["heap"] as PackedInt64Array):
		heap.append(v)
	return {"k": [k.x, k.y, k.z], "heap": heap, "seen": (fw["seen"] as Dictionary).keys(), "pops": int(fw["pops"])}

static func spread_from_save(d: Dictionary) -> Dictionary:
	var ls := spread_new(int(d.get("pid", 0)))
	for e: Array in d.get("memo", []):
		ls["memo"][Vector3i(int(e[0]), int(e[1]), int(e[2]))] = [Vector2i(int(e[3]), int(e[4])),
				Vector2i(int(e[5]), int(e[6])), Vector2i(int(e[7]), int(e[8])), int(e[9])]
	for e: Array in d.get("wm", []):
		ls["wm"][Vector3i(int(e[0]), int(e[1]), int(e[2]))] = int(e[3])
	if int(d.get("wf", 0)) > 0:
		ls["wm"][-1] = int(d["wf"])
	var cu: Dictionary = d.get("cur", {})
	if cu.has("k"):
		var k: Array = cu["k"]
		var cur := {"k": Vector3i(int(k[0]), int(k[1]), int(k[2]))}
		if cu.has("at"):
			var a: Array = cu["at"]
			cur["r"] = int(a[0])
			cur["oy"] = int(a[1])
			cur["ox"] = int(a[2])
			cur["first"] = Vector2i(int(a[3]), int(a[4]))
			cur["fb"] = Vector2i(int(a[5]), int(a[6]))
			cur["fb_n"] = int(a[7])
			cur["fl"] = int(a[8])
			var bad := {}
			for t in cu.get("bad", []):
				bad[int(t)] = true
			cur["bad"] = bad
		ls["cur"] = cur
	for t in d.get("seen", []):
		ls["seen"][int(t)] = true
	ls["steps"] = int(d.get("steps", 0))
	ls["units"] = int(d.get("units", 0))
	if bool(d.get("hv", false)):
		ls["hv"] = true
	var fw: Dictionary = d.get("fw", {})
	if fw.has("k"):
		var k: Array = fw["k"]
		var heap := PackedInt64Array()
		for v in fw.get("heap", []):
			heap.append(int(v))
		var fs := {}
		for t in fw.get("seen", []):
			fs[int(t)] = true
		ls["fw"] = {"k": Vector3i(int(k[0]), int(k[1]), int(k[2])), "heap": heap, "seen": fs, "pops": int(fw.get("pops", 0))}
	var sc: Dictionary = d.get("sc", {})
	if sc.has("at"):
		var a: Array = sc["at"]
		var sbad := {}
		for t in sc.get("bad", []):
			sbad[int(t)] = true
		ls["sc"] = {"k": int(a[0]), "x": int(a[1]), "y": int(a[2]), "r": int(a[3]), "oy": int(a[4]), "ox": int(a[5]),
				"bad": sbad}
	return ls

# --- v0.2.3 JOINSITE: per-pick caches and exact fast forms of Sim's landing tests ------------------------------
## The landing pick's speed-only caches: "t" chunk key -> World.get_chunk bytes, "f" chunk key -> forest table,
## "g" / "b" flood components found open / closed (seen dictionaries). Valid for one pick_landing call (or one
## _land_site call outside it): the pick reads terrain and World.blocked and never changes them.
static var _lctx := {}
static var _pass_lut := PackedByteArray()

static func _land_ctx_new() -> Dictionary:
	return {"t": {}, "f": {}, "g": [], "b": []}

## Defs.PASSABLE as bytes (1 = passable).
static func _pass_table() -> PackedByteArray:
	if _pass_lut.is_empty():
		_pass_lut.resize(256)
		for t in Defs.PASSABLE.size():
			_pass_lut[t] = 1 if Defs.PASSABLE[t] else 0
	return _pass_lut

## == sim._clear3(x, y) (every tile of the 3x3 World.passable; rows off the map are ice), reading terrain through `tch`.
static func _clear3t(world, tch: Dictionary, x: int, y: int) -> bool:
	if y < 1 or y > Defs.WORLD_H - 2:
		return false
	var n := Defs.CHUNK_SIZE
	var ww := Defs.WORLD_W
	var cwn := Defs.WORLD_WIDTH_CHUNKS
	var pl := _pass_table()
	var blk: Dictionary = world.blocked
	var nb := not blk.is_empty()
	for oy in range(-1, 2):
		var yy := y + oy
		var cy := yy / n
		var row := (yy % n) * n
		for ox in range(-1, 2):
			var xx := posmod(x + ox, ww)
			var k := cy * cwn + xx / n
			var c = tch.get(k)
			if c == null:
				c = _gchunk(world, xx / n, cy, "clear3")
				tch[k] = c
			if pl[c[row + xx % n]] == 0:
				return false
			if nb and blk.has(yy * ww + xx):
				return false
	return true

## == sim._open_land(x, y, bad), bad included: its answer and a closed pocket's tiles depend only on the 4-way
## component of (x, y) (open: it reaches LANDING_FLOOD_MAX tiles, or LANDING_MIN_AREA with a forest tile), so a
## component met before in this pick answers again without a flood. Terrain read through ctx's chunk bytes.
static func _open_ctx(world, ctx: Dictionary, x: int, y: int, bad: Dictionary) -> bool:
	var ww := Defs.WORLD_W
	var k0 := y * ww + posmod(x, ww)
	for g: Dictionary in ctx["g"]:
		if g.has(k0):
			return true
	for b: Dictionary in ctx["b"]:
		if b.has(k0):
			bad.merge(b)
			return false
	var tch: Dictionary = ctx["t"]
	var n := Defs.CHUNK_SIZE
	var hh := Defs.WORLD_H
	var cwn := Defs.WORLD_WIDTH_CHUNKS
	var pl := _pass_table()
	var blk: Dictionary = world.blocked
	var nb := not blk.is_empty()
	var fo: int = Defs.Terrain.FOREST
	var fmax := Defs.LANDING_FLOOD_MAX
	var fmin := Defs.LANDING_MIN_AREA
	var seen := {k0: true}
	var q := PackedInt32Array([k0])
	var forest: bool = world.tile(x, y) == fo
	var cnt := 1
	var i := 0
	var open := false
	while i < q.size() and cnt < fmax:
		if forest and cnt >= fmin:
			open = true
			break
		var k := q[i]
		i += 1
		var qy := k / ww
		var qx := k - qy * ww
		for d in 4:
			var nx := qx
			var ny := qy
			if d == 0:
				nx = qx + 1 if qx + 1 < ww else 0
			elif d == 1:
				nx = qx - 1 if qx > 0 else ww - 1
			elif d == 2:
				ny = qy + 1
			else:
				ny = qy - 1
			if ny < 0 or ny >= hh:
				continue   # ice
			var nk := ny * ww + nx
			if seen.has(nk):
				continue
			var ck := (ny / n) * cwn + nx / n
			var c = tch.get(ck)
			if c == null:
				c = _gchunk(world, nx / n, ny / n, "open")
				tch[ck] = c
			var t: int = c[(ny % n) * n + nx % n]
			if pl[t] == 0 or (nb and blk.has(nk)):
				continue
			seen[nk] = true
			cnt += 1
			if t == fo:
				forest = true
			q.append(nk)
	if not open:
		open = cnt >= fmax or (forest and cnt >= fmin)
	if open:
		ctx["g"].append(seen)
		return true
	ctx["b"].append(seen)
	bad.merge(seen)
	return false

## JOINSITE: _mild_bounds round (x, y) (LANDING_TEMPERATE_RADIUS), tabling one mixed chunk at a time (the one with
## the most tiles in the box) until they settle what the exact count decides in _land_site: the share is met (lo),
## or it is missed with hi <= fb_n (no flood) or lo > fb_n (flood; the exact count only if the land is open), or
## lo == hi. The decision is the exact count's whichever chunks a peer had tabled before.
static func _mild_settle(sim, world, x: int, y: int, fb_n: int) -> Vector2i:
	var b := Vector2i.ZERO
	while true:
		_mild_pick = Vector3i(0, 0, -1)
		b = _mild_bounds(world, x, y, Defs.LANDING_TEMPERATE_RADIUS)
		if b.x == b.y or sim.land_share_ok(b.x):
			break
		if not sim.land_share_ok(b.y) and (b.y <= fb_n or b.x > fb_n):
			break
		if _mild_pick.z < 0:
			break   # cannot happen (lo < hi means an untabled mixed chunk); never loop
		_prof_who = "settle"
		_mild_chunk(world, _mild_pick.x, _mild_pick.y)
		_prof_who = "at"
	return b

# --- v0.2.3 JOINPERF: exact mild-tile counts without generating uniform chunks --------------------------------
## Mildness per chunk (cx wrapped, cy in the map) for `world`'s WorldGen: int 0/1 when every biome that chunk can
## hold has one mildness (from the climate cells and the hotspot disc alone, the only biome sources in
## WorldGen.generate_chunk2: luts[c], luts[24 + c], luts[48 + c] per cell c, and the disc's biome when the disc
## box meets the chunk), else a 33 x 33 summed-area table of its generated biome bytes. The biome layer is
## generation-only (edits never change it), so this is a pure function of the WorldGen: every peer agrees.
static var _mild_gen: WeakRef = null
static var _mild_chunks := {}
## JOINBIOME (speed only, never a result): tile (x, y) and radius r of the square whose chunks _mild_chunk makes with
## the full generation (World.biome_chunk); every other mixed chunk from World.biome_chunk_only. r < 0: all full.
static var _mild_near := Vector3i(0, 0, -1)
## JOINSITE (speed only): inside _land_site no mixed chunk is generated whole for its mild table (biome-only path,
## or the cached biome bytes); its terrain is made only where a test reads terrain (clear 3x3, forest, flood).
static var _mild_lazy := false
const MILD_CACHE_MAX := 16384
## JOINSITE: chunk keys _mild_kind found mixed (2), so _mild_rect_bounds asks it once per chunk (cleared with _mild_chunks).
static var _mild_mixed := {}
## JOINSITE: _mild_rect_bounds' pick of the untabled mixed chunk to table next: (cx, cy, score); z < 0 = none.
static var _mild_pick := Vector3i(0, 0, -1)

static func _mild_chunk(world, cx: int, cy: int):
	var k: int = cy * Defs.WORLD_WIDTH_CHUNKS + cx
	var v = _mild_chunks.get(k)
	if v != null:
		return v
	var n := Defs.CHUNK_SIZE
	var mild := Biomes.land_mild_table()
	var m := 2 if _mild_mixed.has(k) else _mild_kind(world, cx, cy)
	if m == 0 or m == 1:
		v = m
	else:
		var b: PackedByteArray   # JOINBIOME: far chunks: mildness per tile already, from the biome-only path
		var km := mild
		var t0 := Time.get_ticks_usec() if prof_on else 0
		if _mild_full(cx, cy):
			var hit: bool = prof_on and world._bcache.has(k)
			b = world.biome_chunk(cx, cy)
			if prof_on:
				_prof("m_full", t0)
				_prof("m_full_" + _prof_who + ("_hit" if hit else ""), t0)
		else:
			b = world.mapped_chunk_only(cx, cy, mild)
			km = _id_table()
			if prof_on:
				_prof("m_bio", t0)
				_prof("m_bio_" + _prof_who, t0)
		var w := n + 1
		var sat := PackedInt32Array()
		sat.resize(w * w)
		for j in range(1, w):
			var row := 0
			var base := (j - 1) * n
			for i in range(1, w):
				row += km[b[base + i - 1]]
				sat[j * w + i] = sat[(j - 1) * w + i] + row
		v = sat
	if _mild_chunks.size() >= MILD_CACHE_MAX:
		_mild_chunks.clear()
		_mild_mixed.clear()
	_mild_chunks[k] = v
	return v

static var _id256 := PackedByteArray()
static func _id_table() -> PackedByteArray:
	if _id256.is_empty():
		_id256.resize(256)
		for i in 256:
			_id256[i] = i
	return _id256

## JOINBIOME: chunk (cx wrapped, cy) meets _mild_near's square (or there is none): make it with its terrain.
static func _mild_full(cx: int, cy: int) -> bool:
	if _mild_lazy:
		return false
	var r := _mild_near.z
	if r < 0:
		return true
	var n := Defs.CHUNK_SIZE
	if cy * n > _mild_near.y + r or cy * n + n - 1 < _mild_near.y - r:
		return false
	var d := posmod(cx * n - (_mild_near.x - r), Defs.WORLD_W)   # chunk's west edge east of the square's west edge
	return d <= 2 * r or d > Defs.WORLD_W - n

## Mild tiles (Biomes.land_mild_table) in the square of radius `rad` round (x, y), x wrapping and y clamped
## into the map exactly like World.biome: equals Sim._sat_count(Sim._temperate_sat(x, y, rad), rad, 0, 0, rad).
static func _mild_count(world, x: int, y: int, rad: int) -> int:
	_mild_bind(world)
	var h := Defs.WORLD_H
	var ya := y - rad
	var yb := y + rad
	var total := 0
	var k0 := maxi(0, mini(yb, -1) - ya + 1)     # rows above the map read row 0
	if k0 > 0:
		total += k0 * _mild_rect(world, x - rad, x + rad, 0, 0)
	var k1 := maxi(0, yb - maxi(ya, h) + 1)      # rows below it read row h - 1
	if k1 > 0:
		total += k1 * _mild_rect(world, x - rad, x + rad, h - 1, h - 1)
	var ia := maxi(ya, 0)
	var ib := mini(yb, h - 1)
	if ia <= ib:
		total += _mild_rect(world, x - rad, x + rad, ia, ib)
	return total

## Mild tiles in columns xa..xb (unwrapped; xb - xa < WORLD_W) and rows ya..yb (inside the map).
static func _mild_rect(world, xa: int, xb: int, ya: int, yb: int) -> int:
	var n := Defs.CHUNK_SIZE
	var w := n + 1
	var total := 0
	for ccy in range(ya >> 5, (yb >> 5) + 1):
		var ly0 := maxi(ya, ccy * n) - ccy * n
		var ly1 := mini(yb, ccy * n + n - 1) - ccy * n
		for ccx in range(xa >> 5, (xb >> 5) + 1):
			var lx0 := maxi(xa, ccx * n) - ccx * n
			var lx1 := mini(xb, ccx * n + n - 1) - ccx * n
			var v = _mild_chunk(world, posmod(ccx, Defs.WORLD_WIDTH_CHUNKS), ccy)
			if v is int:
				total += int(v) * (lx1 - lx0 + 1) * (ly1 - ly0 + 1)
			else:
				var s: PackedInt32Array = v
				total += s[(ly1 + 1) * w + lx1 + 1] - s[ly0 * w + lx1 + 1] - s[(ly1 + 1) * w + lx0] + s[ly0 * w + lx0]
	return total

## The chunk cache belongs to one WorldGen: a different one (a new game, another world) starts it afresh.
static func _mild_bind(world) -> void:
	if _mild_gen == null or _mild_gen.get_ref() != world.gen:
		_mild_chunks.clear()
		_mild_mixed.clear()
		_mild_gen = weakref(world.gen)

## Sim._rect_sat(x0, y0, w, h, false)'s table (mild tiles; x wraps, rows off the map read the edge row) from the
## chunk cache: no chunk generated unless mixed. (Tests and tools; _land_site counts per tile.)
static func _mild_sat(world, x0: int, y0: int, w: int, h: int) -> PackedInt32Array:
	_mild_bind(world)
	var n := Defs.CHUNK_SIZE
	var cw := n + 1
	var sw := w + 1
	var sat := PackedInt32Array()
	sat.resize(sw * (h + 1))
	for j in h:
		var yy := clampi(y0 + j, 0, Defs.WORLD_H - 1)
		var cy := yy / n
		var ly := yy % n
		var up := j * sw
		var at := up + sw
		var row := 0
		var i := 0
		while i < w:
			var wx := posmod(x0 + i, Defs.WORLD_W)
			var lx := wx % n
			var stop := i + mini(n - lx, w - i)
			var v = _mild_chunk(world, wx / n, cy)
			if v is int:
				var m: int = v
				while i < stop:
					row += m
					i += 1
					sat[at + i] = sat[up + i] + row
			else:
				var cs: PackedInt32Array = v
				var r0 := ly * cw
				var r1 := r0 + cw
				while i < stop:
					row += cs[r1 + lx + 1] - cs[r0 + lx + 1] - cs[r1 + lx] + cs[r0 + lx]
					lx += 1
					i += 1
					sat[at + i] = sat[up + i] + row
	return sat

## JOINPERF: World.biome(x, y) is mild (y clamped like it): a uniform chunk answers without generating it.
static func _mild_at(world, x: int, y: int, _mild: PackedByteArray) -> bool:
	var wx := posmod(x, Defs.WORLD_W)
	var yy := clampi(y, 0, Defs.WORLD_H - 1)
	var n := Defs.CHUNK_SIZE
	var v = _mild_chunk(world, wx / n, yy / n)
	if _ls != null:   # JOINSPREAD: counted here, never in _mild_chunk (which chunks it tables depends on the cache);
		# uniform or mixed is the world's, not the cache's
		_ls_touch((yy / n) * Defs.WORLD_WIDTH_CHUNKS + wx / n + _LS_MILD, SPREAD_W_MILD if v is int else SPREAD_W_MILD_FULL)
	if v is int:
		return int(v) == 1
	var s: PackedInt32Array = v   # JOINBIOME: the tile's own cell of the chunk's table (== mild[world.biome(wx, yy)])
	var w := n + 1
	var lx := wx % n
	var ly := yy % n
	return s[(ly + 1) * w + lx + 1] - s[ly * w + lx + 1] - s[(ly + 1) * w + lx] + s[ly * w + lx] == 1

## JOINPERF: Terrain FOREST tiles in the square of radius `rad` round (x, y) (x wraps; rows off the map have none, as
## World.tile's ICE): the count Sim._sat_count(_forest_sat) gives there, from per-chunk tables of World.get_chunk
## bytes (edits included) kept in `fch` (one _land_site call), so only the chunks round the tested tiles are made.
static func _forest_count(world, fch: Dictionary, x: int, y: int, rad: int) -> int:
	var n := Defs.CHUNK_SIZE
	var cw := n + 1
	var ya := maxi(y - rad, 0)
	var yb := mini(y + rad, Defs.WORLD_H - 1)
	if ya > yb:
		return 0
	var xa := x - rad
	var xb := x + rad
	var total := 0
	for ccy in range(ya / n, yb / n + 1):
		var ly0 := maxi(ya, ccy * n) - ccy * n
		var ly1 := mini(yb, ccy * n + n - 1) - ccy * n
		for ccx in range(xa >> 5, (xb >> 5) + 1):
			var wcx := posmod(ccx, Defs.WORLD_WIDTH_CHUNKS)
			var k := ccy * Defs.WORLD_WIDTH_CHUNKS + wcx
			var s = fch.get(k)
			if s == null:
				var c: PackedByteArray = _gchunk(world, wcx, ccy, "forest")
				var fs := PackedInt32Array()
				fs.resize(cw * cw)
				for j in range(1, cw):
					var row := 0
					var base := (j - 1) * n
					for i in range(1, cw):
						if c[base + i - 1] == Defs.Terrain.FOREST:
							row += 1
						fs[j * cw + i] = fs[(j - 1) * cw + i] + row
				fch[k] = fs
				s = fs
			var lx0 := maxi(xa, ccx * n) - ccx * n
			var lx1 := mini(xb, ccx * n + n - 1) - ccx * n
			var t: PackedInt32Array = s
			total += t[(ly1 + 1) * cw + lx1 + 1] - t[ly0 * cw + lx1 + 1] - t[(ly1 + 1) * cw + lx0] + t[ly0 * cw + lx0]
	return total

## JOINPERF: 0 / 1 when every tile of chunk (cx, cy) has that mildness (from the climate cells and the hotspot disc
## alone, as _mild_chunk), 2 when it may hold both. Never generates the chunk.
static func _mild_kind(world, cx: int, cy: int) -> int:
	var n := Defs.CHUNK_SIZE
	var mild := Biomes.land_mild_table()
	var cl = world.gen.climate
	var x0 := cx * n
	var y0 := cy * n
	var luts: PackedByteArray = cl.luts
	var cells: PackedByteArray = cl.cell_chunk(x0, y0)
	var seen := PackedByteArray()
	seen.resize(256)
	var m := -1
	for c: int in cells:
		if seen[c] == 1:
			continue
		seen[c] = 1
		for lb: int in [luts[c], luts[24 + c], luts[48 + c]]:
			if m < 0:
				m = mild[lb]
			elif mild[lb] != m:
				m = 2
	var sp: Array = cl.hotspot(x0, y0)
	if not sp.is_empty() and m != 2:
		var spx: int = sp[0]
		var spy: int = sp[1]
		var r: int = sp[2]
		if not (spx + r < x0 or spx - r > x0 + n - 1 or spy + r < y0 or spy - r > y0 + n - 1):
			if mild[int(sp[3])] != m:
				m = 2
	return m

## JOINPERF: bounds (lo, hi) on _mild_count(world, x, y, rad) that never generate a chunk: uniform chunks and mixed
## ones already tabled count exactly; a mixed chunk not yet tabled counts 0 to its whole overlap. _land_site uses
## them only where they settle the share test, so the outcome is the exact count's whatever a peer has cached.
static func _mild_bounds(world, x: int, y: int, rad: int) -> Vector2i:
	_mild_bind(world)
	var h := Defs.WORLD_H
	var ya := y - rad
	var yb := y + rad
	var tot := Vector2i.ZERO
	var k0 := maxi(0, mini(yb, -1) - ya + 1)     # rows above the map read row 0
	if k0 > 0:
		tot += k0 * _mild_rect_bounds(world, x - rad, x + rad, 0, 0)
	var k1 := maxi(0, yb - maxi(ya, h) + 1)      # rows below it read row h - 1
	if k1 > 0:
		tot += k1 * _mild_rect_bounds(world, x - rad, x + rad, h - 1, h - 1)
	var ia := maxi(ya, 0)
	var ib := mini(yb, h - 1)
	if ia <= ib:
		tot += _mild_rect_bounds(world, x - rad, x + rad, ia, ib)
	return tot

## _mild_rect's bounds (same columns and rows), generating nothing.
static func _mild_rect_bounds(world, xa: int, xb: int, ya: int, yb: int) -> Vector2i:
	var n := Defs.CHUNK_SIZE
	var w := n + 1
	var lo := 0
	var hi := 0
	for ccy in range(ya >> 5, (yb >> 5) + 1):
		var ly0 := maxi(ya, ccy * n) - ccy * n
		var ly1 := mini(yb, ccy * n + n - 1) - ccy * n
		for ccx in range(xa >> 5, (xb >> 5) + 1):
			var lx0 := maxi(xa, ccx * n) - ccx * n
			var lx1 := mini(xb, ccx * n + n - 1) - ccx * n
			var area := (lx1 - lx0 + 1) * (ly1 - ly0 + 1)
			var wcx := posmod(ccx, Defs.WORLD_WIDTH_CHUNKS)
			var ck := ccy * Defs.WORLD_WIDTH_CHUNKS + wcx
			var v = _mild_chunks.get(ck)
			if v == null:
				var mixed := _mild_mixed.has(ck)
				if not mixed:
					var m := _mild_kind(world, wcx, ccy)
					mixed = m != 0 and m != 1
					if mixed:
						_mild_mixed[ck] = true
				if mixed:
					hi += area
					# JOINSITE (speed only): table first a chunk whose biome bytes are cached, then the biggest overlap
					var sc := area + (1 << 20 if world._bcache.has(ck) else 0)
					if sc > _mild_pick.z:
						_mild_pick = Vector3i(wcx, ccy, sc)
					continue
				v = _mild_chunk(world, wcx, ccy)   # uniform: cached as its int, nothing generated
			if v is int:
				lo += int(v) * area
				hi += int(v) * area
			else:
				var sat: PackedInt32Array = v
				var c := sat[(ly1 + 1) * w + lx1 + 1] - sat[ly0 * w + lx1 + 1] - sat[(ly1 + 1) * w + lx0] + sat[ly0 * w + lx0]
				lo += c
				hi += c
	return Vector2i(lo, hi)
