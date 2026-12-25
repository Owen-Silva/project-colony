extends RefCounted
## Where a ship may set down. The home planet keeps its own first landing (Sim._ocean_landing); every other planet
## uses find() below, and report() answers "may I land on this tile?" on any planet (Sim.landing_report).
##
## A spot MUST have: a clear 5 x 5, the 13 x 13 round it on one landmass (the crate lands up to 6 tiles away) and
## ROOM tiles on foot. It SHOULD have, in this order: water within WALK steps, WOOD forest tiles by the crate, the
## mildest land this planet offers (HARSHNESS only ranks a planet's own ground: on a harsh planet the least harsh wins).
##
## Integers only, no RNG, fixed order. Never edits the world; `looked` counts tiles by what was asked, not by what the
## chunk cache held, so LOOK_CAP stops every machine at the same candidate.

const Defs = preload("res://sim/defs.gd")
const Biomes = preload("res://sim/biomes/biome_defs.gd")
const Climate = preload("res://sim/biomes/climate.gd")
const T = Defs.Terrain

const WALK := 64                                  # steps on foot to the water's edge
const ROOM := Defs.LANDING_MIN_AREA               # tiles on foot a landing needs
const ROOM_SHOWN := Defs.LANDING_FLOOD_MAX        # report() counts the room up to here
const WOOD := Defs.LANDING_FOREST_MIN
const WOOD_R := Defs.LANDING_FOREST_RADIUS - Defs.LANDING_CRATE_SLACK
const EDGE := Defs.LANDING_CRATE_SLACK
const BIG := 900                                  # nodes of a landmass worth starting on (as WorldGen.coast_starts gets)
const PASSES := [[16, 12], [64, 16]]              # [tiles between candidates, rings round each start point]
const NO_HINT_MAX := 12                           # candidates per harshness with no water in the coarse grid, tried early
const LOOK_CAP := 600000                          # tiles one find() may look at (a chunk made for it counts whole)
const HARSH_FROM := 6

## 0 = gentle .. 9 = deadly, by biome id: cold nights, poor crops, bare ground (Biomes.COLD_GRACE, CROP, FOREST_DT).
const HARSHNESS := [
	0, 1, 7, 2, 3, 3, 8, 3, 9, 7, 2, 1, 1, 1,     # temperate .. blossom
	3, 5, 4, 6, 7, 6, 5, 8, 2, 2, 5, 2,           # fungal .. amber
	8,                                            # barren
]

## True for any planet but the home one. A neutral planet has no settings to tell it by, so its biomes are compared
## with the two sets a home planet can have rolled from its seed.
static func is_away(gen) -> bool:
	if gen.gen_ver < 2:
		return false
	if not gen.params.is_empty():
		return true
	var set_b: PackedByteArray = gen.climate.biomes
	return set_b != Climate.roll_start_set_wide(gen.seed) and set_b != Climate.roll_start_set(gen.seed)

## The first landing on an away planet, from the start point (sx, sy): {spot, water (steps, -1 none), wood, harsh (0-9
## mean round it), mildest (the lowest harsh a candidate had), looked}. spot (-1, -1) = nothing passed the musts.
## `stop` (Books.Stop, on a worker): looked at once per row and per candidate; on = nobody reads the answer, it just ends.
static func find(world, sx: int, sy: int, stop = null) -> Dictionary:
	var g = world.gen
	var best := {"spot": Vector2i(-1, -1), "water": -1, "wood": 0, "harsh": 9, "mildest": 9, "looked": 0}
	if stop != null and stop.on:
		return best
	var starts: Array = [Vector2i(sx, sy)]
	starts.append_array(g.coast_starts(sx, sy, 6, BIG, 1280, 3))
	var big: int = mini(BIG, g.land_size(g.land_biggest()))
	var top := -1
	var chunks := {}
	for p: Array in PASSES:
		var step: int = p[0]
		var rings: int = p[1]
		var span := 2 * rings + 1
		var keys := PackedInt64Array()
		for i in starts.size():
			best.looked += _candidates(g, starts[i], i, step, rings, big, keys, stop)
			if stop != null and stop.on:
				return best
		keys.sort()
		if not keys.is_empty():
			best.mildest = mini(best.mildest, keys[0] >> 40)
		var early := PackedInt32Array()
		early.resize(10)
		var late := PackedInt64Array()
		var n := keys.size()
		var k := 0
		while k < n + late.size():
			var key: int = keys[k] if k < n else late[k - n]
			k += 1
			var harsh: int = key >> 40
			if k <= n and (key >> 39) & 1 == 1:
				early[harsh] += 1
				if early[harsh] > NO_HINT_MAX:
					late.append(key)
					continue
			if best.looked >= LOOK_CAP or (stop != null and stop.on):
				return best
			var at: Vector2i = starts[(key >> 24) & 7]
			var cell := key & 0xffffff
			var x := posmod(at.x + (cell % span - rings) * step, Defs.WORLD_W)
			var y: int = at.y + (cell / span - rings) * step
			best.looked += _touch(chunks, x, y, WOOD_R) + 25
			if not _clear5(world, x, y):
				continue
			best.looked += (2 * WOOD_R + 1) * (2 * WOOD_R + 1)
			var wood := _wood(world, x, y)
			if wood < WOOD and top >= 2:
				continue
			var w := _walk(world, x, y, ROOM)
			best.looked += w.x + _touch(chunks, x, y, w.z)
			if w.x < ROOM:
				continue
			var tier := (2 if w.y >= 0 else 0) + (1 if wood >= WOOD else 0)
			if tier > top or (tier == top and harsh < best.harsh):
				top = tier
				best.spot = Vector2i(x, y)
				best.water = w.y
				best.wood = wood
				best.harsh = harsh
			if top == 3:
				return best
	return best

## Append start `i`'s candidates to `keys`: every `step` tiles in `rings` square rings round `at`, on dry ground whose
## 13 x 13 lies on one big landmass. Sorted keys go: mildest first, water in the coarse grid first, then nearest.
## Key bits: harshness 40+, no water seen 39, ring 32-38, start 24-26, grid cell 0-23. Returns the tiles sampled.
static func _candidates(g, at: Vector2i, i: int, step: int, rings: int, big: int, keys: PackedInt64Array, stop = null) -> int:
	var m := maxi(1, WALK / step)            # the land judged round a candidate: WALK tiles each way
	var mw := maxi(1, m / 2)
	var half := rings + m
	var side := 2 * half + 1
	var w := side + 1
	var harsh := PackedInt32Array()          # three summed-area tables: harshness of land, land, water
	var land := PackedInt32Array()
	var wet := PackedInt32Array()
	harsh.resize(w * w)
	land.resize(w * w)
	wet.resize(w * w)
	var dry := PackedByteArray()
	dry.resize(side * side)
	for j in side:
		if stop != null and stop.on:
			return 0
		var y := at.y + (j - half) * step
		var rh := 0
		var rl := 0
		var rw := 0
		for c in side:
			var v := T.ICE << 8 | Biomes.B.TUNDRA
			if y >= 0 and y < Defs.WORLD_H:
				v = g._tile2(posmod(at.x + (c - half) * step, Defs.WORLD_W), y)
			if v >> 8 == T.WATER:
				rw += 1
			else:
				rl += 1
				rh += HARSHNESS[v & 255]
				if Defs.PASSABLE[v >> 8]:
					dry[j * side + c] = 1
			var k := (j + 1) * w + c + 1
			harsh[k] = harsh[k - w] + rh
			land[k] = land[k - w] + rl
			wet[k] = wet[k - w] + rw
	var span := 2 * rings + 1
	for j in span:
		if stop != null and stop.on:
			return 0
		var y := at.y + (j - rings) * step
		if y < EDGE or y >= Defs.WORLD_H - EDGE:
			continue
		for c in span:
			if dry[(j + m) * side + c + m] == 0:
				continue
			var x := posmod(at.x + (c - rings) * step, Defs.WORLD_W)
			var lab := _one_land(g, x, y)
			if lab < 0 or g.land_size(lab) < big:
				continue
			var hv := _box(harsh, w, c + m, j + m, m) / _box(land, w, c + m, j + m, m)
			var hint := 0 if _box(wet, w, c + m, j + m, mw) > 0 else 1
			var ring := maxi(absi(c - rings), absi(j - rings))
			keys.append(hv << 40 | hint << 39 | ring << 32 | i << 24 | (j * span + c))
	return side * side

static func _box(sat: PackedInt32Array, w: int, c: int, j: int, r: int) -> int:
	return sat[(j + r + 1) * w + c + r + 1] - sat[(j - r) * w + c + r + 1] - sat[(j + r + 1) * w + c - r] + sat[(j - r) * w + c - r]

## Tiles of the chunks within r of (x, y) that this search had not touched yet.
static func _touch(chunks: Dictionary, x: int, y: int, r: int) -> int:
	var n := Defs.CHUNK_SIZE
	var was := chunks.size()
	for cy in range(maxi(y - r, 0) / n, mini(y + r, Defs.WORLD_H - 1) / n + 1):
		for cx in range((x - r + Defs.WORLD_W) / n, (x + r + Defs.WORLD_W) / n + 1):
			chunks[cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)] = true
	return (chunks.size() - was) * n * n

## The landmass under the whole 13 x 13 round (x, y), or -1 (as Sim._land_ring_same).
static func _one_land(g, x: int, y: int) -> int:
	var lab: int = g.land_label(x, y)
	if lab < 0:
		return -1
	for k in 4:
		if g.land_label(x + (EDGE if k & 1 else -EDGE), y + (EDGE if k & 2 else -EDGE)) != lab:
			return -1
	return lab

static func _clear5(world, x: int, y: int) -> bool:
	for oy in range(-2, 3):
		for ox in range(-2, 3):
			if not world.passable(x + ox, y + oy):
				return false
	return true

static func _wood(world, x: int, y: int) -> int:
	var n := 0
	for oy in range(-WOOD_R, WOOD_R + 1):
		for ox in range(-WOOD_R, WOOD_R + 1):
			if world.tile(x + ox, y + oy) == T.FOREST:
				n += 1
	return n

## On foot from (x, y), at most WALK steps: (tiles reached, steps to the first water's edge or -1, farthest step).
## Stops once water is found and `room` tiles are reached.
static func _walk(world, x: int, y: int, room: int) -> Vector3i:
	var side := 2 * WALK + 3                 # one spare tile each way: the edge is never expanded
	var seen := PackedByteArray()
	seen.resize(side * side)
	var mid := WALK + 1
	seen[mid * side + mid] = 1
	var q := PackedInt32Array([mid * side + mid])
	var i := 0
	var wet := -1
	var d := 0
	var ring_end := 1                        # q's size when step d was complete
	while i < q.size():
		if i == ring_end:
			d += 1
			ring_end = q.size()
		if (wet >= 0 and q.size() >= room) or d > WALK:
			break
		var k := q[i]
		i += 1
		for o: int in [1, -1, side, -side]:
			var nk := k + o
			if seen[nk] == 1:
				continue
			seen[nk] = 1
			var nx := x + nk % side - mid
			var ny := y + nk / side - mid
			if world.passable(nx, ny):
				if d < WALK:
					q.append(nk)
			elif wet < 0 and world.tile(nx, ny) == T.WATER:
				wet = d
	return Vector3i(q.size(), wet, mini(d, WALK))

## Mean HARSHNESS (0-9) of the land within WALK tiles of (x, y); 9 = open sea.
static func harshness(g, x: int, y: int) -> int:
	var sum := 0
	var n := 0
	for oy in range(-WALK, WALK + 1, 16):
		if y + oy < 0 or y + oy >= Defs.WORLD_H:
			continue
		for ox in range(-WALK, WALK + 1, 16):
			var v: int = g._tile2(posmod(x + ox, Defs.WORLD_W), y + oy)
			if v >> 8 != T.WATER:
				sum += HARSHNESS[v & 255]
				n += 1
	return sum / n if n > 0 else 9

## May player `who` land on tile (x, y)? {ok, why (one sentence, always there), water (steps, -1 none in reach),
## wood (forest tiles by the crate), room (tiles on foot, counted to ROOM_SHOWN), harsh}. Read only.
static func report(sim, x: int, y: int, who) -> Dictionary:
	var world = sim.world
	x = posmod(x, Defs.WORLD_W)
	var out := {"ok": false, "why": "", "water": -1, "wood": 0, "room": 0, "harsh": false}
	if y < EDGE or y >= Defs.WORLD_H - EDGE:
		out.why = "This is the edge of the map."
		return out
	if world.gen_ver >= 2:
		out.harsh = harshness(world.gen, x, y) >= HARSH_FROM
	var t: int = world.tile(x, y)
	out.wood = _wood(world, x, y)
	if world.passable(x, y):
		var w := _walk(world, x, y, ROOM_SHOWN)
		out.room = w.x
		out.water = w.y
	var claim: String = sim._land_error(x - EDGE, y - EDGE, Vector2i(2 * EDGE + 1, 2 * EDGE + 1), who)
	if claim != "":
		out.why = claim.left(1).to_upper() + claim.substr(1) + "."
	elif t == T.WATER:
		out.why = "This is water: pick dry land."
	elif not _clear5(world, x, y):
		out.why = "The ground is not clear: a landing needs 5 by 5 open tiles."
	elif _one_land(world.gen, x, y) < 0:
		out.why = "This is too close to the shore, or the island is too small."
	elif out.room < ROOM:
		out.why = "There is no room to build here: only %d tiles can be reached on foot." % out.room
	elif out.water < 0 and has_water(world.gen):
		out.why = "There is no water within a walk of %d tiles." % WALK
	else:
		out.ok = true
		if out.water < 0:
			out.why = "No landing spot on this planet has water in reach: the first ship must bring it."
		elif out.wood < WOOD:
			out.why = "You can land here, but there are few trees nearby."
		elif out.harsh:
			out.why = "You can land here, but the land is harsh."
		else:
			out.why = "Good ground: water and trees are in reach."
	return out

const NEAR_CHUNKS := 3                           # each way: WALK and a little more

## The chunks a landing on `at` reads (report, the new town, its first step), so that a worker can make them before.
static func make_near(world, at: Vector2i) -> void:
	var n := Defs.CHUNK_SIZE
	for cy in range(maxi(at.y / n - NEAR_CHUNKS, 0), mini(at.y / n + NEAR_CHUNKS, Defs.WORLD_H / n - 1) + 1):
		for cx in range(at.x / n - NEAR_CHUNKS, at.x / n + NEAR_CHUNKS + 1):
			world.get_chunk(cx, cy)

static var _water_known := {}

## Whether find() reaches water on this planet. Asked of a fresh, unedited copy, so every machine gets the same answer
## whatever has been built or dug; kept per planet (one search each).
static func has_water(gen) -> bool:
	if gen.gen_ver < 2:
		return true
	var key := _water_key(gen)
	if not _water_known.has(key):
		var w = load("res://sim/world.gd").new(gen.seed, 2, _set_of(gen), gen.params)
		var p: Vector2i = load("res://sim/player.gd").land_point(gen.seed, 0, w.gen)
		know_water(gen, find(w, p.x, p.y).water >= 0)
	return _water_known[key]

## The answer of the same search, when making the planet has done it already (Sim.planet_ground).
static func know_water(gen, wet: bool) -> void:
	if _water_known.size() >= 64:
		_water_known.clear()
	_water_known[_water_key(gen)] = wet

static func _set_of(gen) -> PackedByteArray:
	return gen.climate.biomes if gen.climate != null else PackedByteArray()

static func _water_key(gen) -> String:
	return "%d %s %s" % [gen.seed, _set_of(gen).hex_encode(), gen.params_to_save()]
