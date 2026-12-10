extends RefCounted
## Civilizations: pure generation (lane civs, 2026-12-05). Static functions only, no state:
##  - civ_params(seed, id): who a civ is (species, style, names, tech curve), independent of where it lives;
##  - place(...): where every civ's capital and satellite settlements stand (from the seed, the landing and,
##    for old saves, the explored land);
##  - pop_at / tech_at / size_tier: growth as a pure integer function of the sim tick (no ticking, ever);
##  - plan_new / plan_fill + stage(...): a settlement's building layout. The plan orders every building
##    slot once and checks land only as far as a stage needs; stage() is the layout at a tick: a prefix
##    of the plan, so buildings never move as a settlement grows, it only gains more.
## All hashing is our own integer hash (WorldGen._ihash/_mix), never Godot's hash()/randi, so worlds stay
## the same across engine versions. Coordinates are tiles; x wraps east-west (WORLD_W).

const CD = preload("res://sim/civs/civ_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Names = preload("res://sim/names.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const T = Defs.Terrain

## Cell grid of a settlement plan: each cell holds one building in its CELL_BUILD sub-area; the last
## column and row of a cell are the street (towns pave them), so buildings never touch.
const CELL := Vector2i(5, 4)
const CELL_BUILD := Vector2i(4, 3)

static func h3(seed: int, a: int, b: int, salt: int) -> int:
	return WorldGen._ihash(a, b, WorldGen._mix(seed, salt))

static func open_land(t: int) -> bool:
	return t == T.GRASS or t == T.FOREST or t == T.BUSH or t == T.BOULDER

static func isqrt(n: int) -> int:
	if n <= 0:
		return 0
	var r := int(sqrt(float(n)))
	while r * r > n:
		r -= 1
	while (r + 1) * (r + 1) <= n:
		r += 1
	return r

# --- Who a civ is -----------------------------------------------------------------------------

## Static facts of civ `id` (pure function of seed + id). Variety is guaranteed by placement order:
## civ 0 = a stone-age human camp, civ 1 = aliens, civ 2 = a human town beyond the player's start;
## the rest are drawn from the weights.
static func civ_params(seed: int, id: int) -> Dictionary:
	var r0 := h3(seed, id, 0, 101)
	var alien := r0 % 100 < CD.ALIEN_SHARE_PCT
	if id == 0 or id == 2:
		alien = false
	elif id == 1:
		alien = true
	var pool: Array = CD.ALIEN_STYLES if alien else CD.HUMAN_STYLES
	var style: int = pool[(r0 / 100) % pool.size()]
	var tech := _weighted(h3(seed, id, 1, 101), CD.TECH_WEIGHTS)
	if id == 0:
		tech = 0
	elif id == 2:
		tech = 3 + h3(seed, id, 2, 101) % 2
	var steps: Array = []          # tick at which each later tech tier arrives
	var at := 0
	for k in range(tech + 1, CD.TECH_MAX + 1):
		at += CD.TECH_STEP_TICKS * (100 + h3(seed, id, 10 + k, 101) % 100) / 100
		steps.append(at)
	var p: Array = CD.POP[tech]
	return {
		"id": id, "species": CD.STYLES[style].species, "style": style, "tech0": tech, "tech_steps": steps,
		"color": CD.STYLES[style].map,
		"pop0": _range(h3(seed, id, 3, 101), p[0], p[1]), "cap": _range(h3(seed, id, 4, 101), p[2], p[3]),
		"half": _range(h3(seed, id, 5, 101), CD.HALF_MIN, CD.HALF_MAX),
	}

static func _weighted(h: int, weights: Array) -> int:
	var total := 0
	for w in weights:
		total += int(w)
	var roll := h % total
	for i in weights.size():
		roll -= int(weights[i])
		if roll < 0:
			return i
	return 0

static func _range(h: int, lo: int, hi: int) -> int:
	return lo + h % (hi - lo + 1)

## A name from the shared generator (sim/names.gd), not in `used` (lower-case names already taken).
static func unique_name(seed: int, id: int, salt: int, used: Dictionary) -> String:
	for v in 16:
		var n := Names.planet_name(h3(seed, id, salt, 102), v)
		if not used.has(n.to_lower()):
			used[n.to_lower()] = true
			return n
	return Names.planet_name(h3(seed, id, salt, 102), 99)

# --- Growth: pure functions of the tick ---------------------------------------------------------

## Population of a settlement at tick t: pop0 + (cap - pop0) * t / (t + half). Integer, monotonic,
## saturating; computing at t then t2 is the same as computing t2 directly (no state).
static func pop_at(s: Dictionary, t: int) -> int:
	var tt := maxi(t, 0)
	return int(s.pop0) + (int(s.cap) - int(s.pop0)) * tt / (tt + int(s.half))

static func tech_at(c: Dictionary, t: int) -> int:
	var tech: int = c.tech0
	for at in c.tech_steps:
		if t >= int(at):
			tech += 1
	return mini(tech, CD.TECH_MAX)

static func size_tier(pop: int) -> int:
	var s := 0
	for i in CD.SIZE_POP.size():
		if pop >= int(CD.SIZE_POP[i]):
			s = i
	return s

static func buildings_for(pop: int) -> int:
	return clampi(2 + pop * 10 / (CD.PEOPLE_PER_HOME * 8), 2, CD.MAX_BUILDINGS)

static func fields_for(pop: int, tech: int) -> int:
	return 0 if tech <= 0 else pop / CD.PEOPLE_PER_FIELD

## Site radius (tiles) of a settlement that grows to `cap`: its cleared, owned land (fixed for life).
static func site_radius(cap: int) -> int:
	var n := buildings_for(cap)
	return CD.SITE_BASE_R + isqrt(n * CELL.x * CELL.y * 100 / 314) + CD.FIELD_SIZE.x + 2

static func territory_radius(site_r: int) -> int:
	return clampi(site_r * CD.TERRITORY_MUL, CD.TERRITORY_MIN, CD.TERRITORY_MAX)

## Role of the i-th building of a plan (fixed by index, so a slot's footprint never changes).
static func role_of(seed: int, sid: int, i: int) -> String:
	if i == 0:
		return "hall"
	if i == 6 or i == 30 or i == 75 or i == 150:
		return "temple"
	if i % 9 == 0:
		return "work" if (i / 9) % 2 == 1 else "store"
	return "house" if h3(seed, sid, i, 103) % 3 == 0 else "hut"

# --- Placement ----------------------------------------------------------------------------------

## Place every civ. `gen` = the WorldGen (its civ_sites must still be empty: placement reads raw terrain).
## `landing` = the colony's landing tile. `explored` (old saves only, else empty) = chunk key -> true of
## land the player has seen; `seen_pts` = [Vector2i] centres of OLD_SAVE_EXPLORED_R circles (colony, hero).
## `bands` = distance bands (tests squeeze them). Returns {"civs": {id: civ dict}, "settlements":
## {sid: settlement dict}}. Deterministic.
static func place(seed: int, gen, landing: Vector2i, explored: Dictionary = {}, seen_pts: Array = [], bands: Array = CD.BANDS) -> Dictionary:
	var count := CD.COUNT_MIN + h3(seed, 0, 0, 104) % (CD.COUNT_MAX - CD.COUNT_MIN + 1)
	var civs := {}
	var sets := {}
	var terr: Array = []          # placed territories [x, y, r]
	var sites: Array = []         # placed sites [x, y, r]
	var used_names := {}
	for id in count:
		var c := civ_params(seed, id)
		var cap_r := site_radius(int(c.cap))
		var tr := territory_radius(cap_r)
		var band: Array = bands[0]
		for b in bands:
			if id >= int(b[0]):
				band = b
		var dmin := maxi(int(band[1]), CD.LANDING_CLEAR + tr)
		var dmax := maxi(int(band[2]), dmin + 50)
		var spot := Vector2i(-1, -1)
		for k in CD.PLACE_TRIES:
			var hh := h3(seed, id, k, 105)
			var dx := (hh % (2 * dmax + 1)) - dmax
			var dy := ((hh / (2 * dmax + 1)) % (2 * dmax + 1)) - dmax
			if maxi(absi(dx), absi(dy)) < dmin:
				continue
			var p := Vector2i(posmod(landing.x + dx, Defs.WORLD_W), landing.y + dy)
			if p.y < CD.LAT_MARGIN or p.y >= Defs.WORLD_H - CD.LAT_MARGIN:
				continue
			if not _clear_of(p, tr, terr, CD.SITE_GAP):
				continue
			if not _site_ok(gen, p, cap_r, explored, seen_pts):
				continue
			spot = p
			break
		if spot.x < 0:
			continue              # no room for this civ on this planet (ids may have gaps)
		c["name"] = unique_name(seed, id, 1, used_names)
		c["territory"] = [spot.x, spot.y, tr]
		terr.append([spot.x, spot.y, tr])
		sites.append([spot.x, spot.y, cap_r])
		var sids: Array = []
		var cap_sid := id * 8
		sets[cap_sid] = _settlement(seed, c, cap_sid, 0, spot, int(c.pop0), int(c.cap), int(c.half), used_names)
		sids.append(cap_sid)
		# Satellites: bigger civs (cap >= 200) have 1-3 villages inside their territory.
		var n_sat := 0 if int(c.cap) < 200 else 1 + h3(seed, id, 6, 105) % 3
		for j in n_sat:
			var sid := id * 8 + 1 + j
			var sp := h3(seed, sid, 0, 106)
			var pop0 := maxi(6, int(c.pop0) / 5)
			var cap := maxi(pop0 + 20, int(c.cap) / 4)
			var sr := site_radius(cap)
			for k in 24:
				var hk := h3(seed, sid, k, 107)
				var rr := tr * (50 + hk % 25) / 100
				var ox := (hk / 100) % (2 * rr + 1) - rr
				var oy := (hk / 100000) % (2 * rr + 1) - rr
				if ox * ox + oy * oy > rr * rr or ox * ox + oy * oy < (cap_r + sr + 6) * (cap_r + sr + 6):
					continue
				var q := Vector2i(posmod(spot.x + ox, Defs.WORLD_W), spot.y + oy)
				if maxi(absi(Defs.wrap_dx(q.x, landing.x)), absi(q.y - landing.y)) < CD.LANDING_CLEAR + sr:
					continue
				if not _clear_of(q, sr, sites, 6):
					continue
				if not _site_ok(gen, q, sr, explored, seen_pts):
					continue
				sets[sid] = _settlement(seed, c, sid, 1 + j, q, pop0, cap, int(c.half) * (110 + sp % 60) / 100, used_names)
				sids.append(sid)
				sites.append([q.x, q.y, sr])
				break
		c["settlements"] = sids
		c["capital"] = cap_sid
		civs[id] = c
	return {"civs": civs, "settlements": sets}

static func _settlement(seed: int, c: Dictionary, sid: int, idx: int, p: Vector2i, pop0: int, cap: int, half: int, used: Dictionary) -> Dictionary:
	return {"id": sid, "civ": int(c.id), "idx": idx, "name": unique_name(seed, sid, 2, used),
		"x": p.x, "y": p.y, "r": site_radius(cap), "pop0": pop0, "cap": cap, "half": half}

static func _clear_of(p: Vector2i, r: int, circles: Array, gap: int) -> bool:
	for o in circles:
		var dx := Defs.wrap_dx(p.x, int(o[0]))
		var dy := p.y - int(o[1])
		var need := r + int(o[2]) + gap
		if dx * dx + dy * dy < need * need:
			return false
	return true

## Open land under most of the site; the centre (plaza + hall) fully open; nothing explored (old saves).
static func _site_ok(gen, p: Vector2i, r: int, explored: Dictionary, seen_pts: Array) -> bool:
	var gv = gen.get("gen_ver")   # test stand-ins (terrain_at only) have no gen_ver: no landmass rule
	if gv != null and int(gv) >= 2 and gen.home_land >= 0 and gen.land_label(p.x, p.y) != gen.home_land:
		return false   # OCEANS (gen 2): AI colonies only on the players' landmass (no boats before v0.2.1)
	for sp: Vector2i in seen_pts:
		var dx := Defs.wrap_dx(p.x, sp.x)
		var dy := p.y - sp.y
		var need := CD.OLD_SAVE_EXPLORED_R + r
		if dx * dx + dy * dy < need * need:
			return false
	if not explored.is_empty():
		var n := Defs.CHUNK_SIZE
		for cy in range(floori(float(p.y - r) / n), floori(float(p.y + r) / n) + 1):
			for cx in range(floori(float(p.x - r) / n), floori(float(p.x + r) / n) + 1):
				if explored.has(cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)):
					return false
	for o in [Vector2i(0, 0), Vector2i(-3, -3), Vector2i(3, -3), Vector2i(-3, 2), Vector2i(3, 2)]:
		if not open_land(gen.terrain_at(p.x + o.x, p.y + o.y)):
			return false
	var ok := 0
	var total := 0
	var step := maxi(2, r / 3)
	for dy in range(-r, r + 1, step):
		for dx in range(-r, r + 1, step):
			if dx * dx + dy * dy > r * r:
				continue
			total += 1
			if open_land(gen.terrain_at(p.x + dx, p.y + dy)):
				ok += 1
	return ok * 100 >= total * CD.LAND_MIN_PCT

# --- Layout -------------------------------------------------------------------------------------

## Generated terrain for layouts, read a chunk at a time (pure: never sees the player's diffs). Uses the
## World's cached chunk when that chunk has no diffs (the streamer has usually loaded it already), else
## its own generated copy. Same terrain_at() as WorldGen (site clearing included), ~40x cheaper per tile.
class Land:
	var world
	var _own := {}
	var _last_k := -1
	var _last := PackedByteArray()
	func _init(w) -> void:
		world = w
	func terrain_at(x: int, y: int) -> int:
		if y < 0 or y >= Defs.WORLD_H:
			return Defs.Terrain.ICE
		var n := Defs.CHUNK_SIZE
		var wx := posmod(x, Defs.WORLD_W)
		var k := (y / n) * Defs.WORLD_WIDTH_CHUNKS + wx / n
		if k != _last_k:
			_last_k = k
			if world._diff_by_chunk.has(k):
				if not _own.has(k):
					_own[k] = world.gen.generate_chunk(wx / n, y / n)
				_last = _own[k]
			else:
				_last = world.get_chunk(wx / n, y / n)
		return _last[(y % n) * n + (wx % n)]

## A settlement's plan: its building slots in growth order, filled lazily. plan_new() only orders the
## candidate cells and field slots (no terrain read); plan_fill() checks land for as many cells as a
## stage needs, in order, so a prefix computed bit by bit equals one computed at once (pure function of
## the tick). {"cand", "ci" (next candidate), "idx" (next role index), "cells": [[role, x, y, dx, dy]],
##  "fcand": [[x, y, dx, dy]] field slots nearest first, "fok": slot index -> open (cache)}.
static func plan_new(seed: int, s: Dictionary) -> Dictionary:
	var sid: int = s.id
	var r: int = s.r - CD.FIELD_SIZE.x - 2          # buildings stay inside this (fields + wall outside)
	var cand: Array = []
	var rc := r / mini(CELL.x, CELL.y) + 1
	for j in range(-rc, rc + 1):
		for i in range(-rc, rc + 1):
			if i == 0 and (j == 0 or j == -1):
				continue                              # plaza (0,0) and hall (0,-1) come first
			var px := i * CELL.x
			var py := j * CELL.y
			var d2 := px * px + py * py
			if d2 > r * r:
				continue
			var jit := h3(seed, sid * 4096 + i + 2048, j, 108) % 40   # organic growth order
			cand.append([d2 * 10 + jit * 30, i, j])
	cand.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]))))
	# Field slots (FIELD_SIZE + 1 gap), nearest first, all over the site (stage() keeps those outside town).
	var fields: Array = []
	var fw := CD.FIELD_SIZE.x + 1
	var fh := CD.FIELD_SIZE.y + 1
	var sr: int = s.r
	for fy in range(-sr / fh, sr / fh + 1):
		for fx in range(-sr / fw, sr / fw + 1):
			var mx := fx * fw + CD.FIELD_SIZE.x / 2
			var my := fy * fh + CD.FIELD_SIZE.y / 2
			if mx * mx + my * my > (sr - 3) * (sr - 3):
				continue
			fields.append([mx * mx + my * my, fx * fw - 2, fy * fh - 1])
	fields.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]))))
	var fc: Array = []
	for f in fields:
		fc.append([posmod(int(s.x) + int(f[1]), Defs.WORLD_W), int(s.y) + int(f[2]), f[1], f[2]])
	return {"cand": cand, "ci": 0, "idx": 1, "cells": [], "fcand": fc, "fok": {}, "hall": false}

## Fill the plan up to n buildings (or until the candidates run out).
static func plan_fill(seed: int, land, s: Dictionary, p: Dictionary, n: int) -> void:
	var sid: int = s.id
	var cx: int = s.x
	var cy: int = s.y
	var cells: Array = p.cells
	if not p.hall:
		p.hall = true
		var hall := _fit(seed, land, sid, "hall", cx, cy, 0, -1)
		if not hall.is_empty():
			cells.append(hall)
	var cand: Array = p.cand
	while cells.size() < mini(n, CD.MAX_BUILDINGS) and int(p.ci) < cand.size():
		var c: Array = cand[p.ci]
		p.ci = int(p.ci) + 1
		var role := role_of(seed, sid, p.idx)
		var b := _fit(seed, land, sid, role, cx, cy, int(c[1]), int(c[2]))
		if b.is_empty() and role != "hut":
			b = _fit(seed, land, sid, "hut", cx, cy, int(c[1]), int(c[2]))
		if b.is_empty():
			continue
		cells.append(b)
		p.idx = int(p.idx) + 1

## A building of `role` in cell (i, j) of the plan, or [] if the land under it is not open.
## Returns [role, x (wrapped), y, dx, dy] with dx, dy relative to the site centre.
static func _fit(seed: int, gen, sid: int, role: String, cx: int, cy: int, i: int, j: int) -> Array:
	var sz: Vector2i = CD.ROLE_SIZE[role]
	var hh := h3(seed, sid * 4096 + i + 2048, j, 109)
	var jx := hh % (CELL_BUILD.x - sz.x + 1)
	var jy := (hh / 7) % (CELL_BUILD.y - sz.y + 1)
	var dx := i * CELL.x - 2 + jx
	var dy := j * CELL.y - 1 + jy + (CELL_BUILD.y - sz.y if role == "hall" else 0)
	if not _all_open(gen, cx + dx, cy + dy, sz):
		return []
	# Street tiles of this cell (open land only), read once: its own right column and bottom row; left /
	# top are the neighbours' streets, paved by this cell only while that neighbour cell is empty.
	var ox := i * CELL.x - 2
	var oy := j * CELL.y - 1
	var col: Array = []
	var row: Array = []
	var left: Array = []
	var top: Array = []
	for t in CELL.y:
		_street(gen, col, cx + ox + CELL.x - 1, cy + oy + t)
	for t in CELL_BUILD.x:
		_street(gen, row, cx + ox + t, cy + oy + CELL.y - 1)
	for t in range(-1, CELL.y):
		_street(gen, left, cx + ox - 1, cy + oy + t)
	for t in CELL_BUILD.x:
		_street(gen, top, cx + ox + t, cy + oy - 1)
	return [role, posmod(cx + dx, Defs.WORLD_W), cy + dy, dx, dy, i, j, col, row, left, top]

static func _street(gen, out: Array, x: int, y: int) -> void:
	if open_land(gen.terrain_at(x, y)):
		out.append([posmod(x, Defs.WORLD_W), y])

static func _all_open(gen, x0: int, y0: int, sz: Vector2i) -> bool:
	for y in range(y0, y0 + sz.y):
		for x in range(x0, x0 + sz.x):
			if not open_land(gen.terrain_at(x, y)):
				return false
	return true

## Layout of a settlement at a growth stage (`gen` = a Land or the WorldGen): n buildings at tech `tech`,
## size tier `size`, `nf` fields. Cheap when the plan is filled: streets come from the cells, walls are
## cached per box, field land checks are cached per slot.
## {"buildings": [[role, x, y]], "walls": [[x, y, part]] (part "h"/"v"/"post"), "wall_kind": k,
##  "gates": [[x, y]], "fields": [[x, y, growth 0..2]], "roads": [[x, y]], "props": [[prop, x, y]],
##  "plaza": [x, y, w, h] + "plaza_paved", "roads_drawn" (camps only wear paths; walkers still use them),
##  "rect": [x0, y0, w, h] (the walled box; unwrapped x0, may be < 0 or >= WORLD_W)}.
static func stage(seed: int, gen, s: Dictionary, p: Dictionary, n: int, tech: int, size: int, nf: int, alien: bool = false) -> Dictionary:
	plan_fill(seed, gen, s, p, n)
	var cx: int = s.x
	var cy: int = s.y
	var cells: Array = p.cells
	var nb := mini(n, cells.size())
	var blds: Array = []
	# Box round the occupied cells and their streets (relative coords); the wall runs one tile outside it.
	var mnx := -2            # the plaza (0,0) and hall (0,-1) cells are always inside
	var mny := -CELL.y - 1
	var mxx := -2
	var mxy := -1
	var occ := {0: true}     # cell (i, j) -> true; key i * 1024 + j; the plaza counts
	for k in nb:
		var c: Array = cells[k]
		blds.append([c[0], c[1], c[2]])
		var ox: int = int(c[5]) * CELL.x - 2
		var oy: int = int(c[6]) * CELL.y - 1
		mnx = mini(mnx, ox); mny = mini(mny, oy)
		mxx = maxi(mxx, ox); mxy = maxi(mxy, oy)
		occ[int(c[5]) * 1024 + int(c[6])] = true
	var x0 := mnx - 2
	var y0 := mny - 2
	var x1 := mxx + CELL.x
	var y1 := mxy + CELL.y
	var wk := CD.wall_kind(size, tech)
	var walls: Array = []
	var gates: Array = []
	if wk > 0:
		var wkey := [x0, y0, x1, y1, wk >= 3]
		var wc = p.get("walls")
		if wc == null or wc[0] != wkey:
			wc = [wkey] + _walls(gen, cx, cy, x0, y0, x1, y1, wk >= 3)
			p["walls"] = wc
		walls = wc[1]
		gates = wc[2]
		blds.append_array(wc[3])
	# Fields: outside the walled box (+1), nearest first; land checked lazily (cached in the plan).
	var fl: Array = []
	if nf > 0:
		var fc: Array = p.fcand
		var fok: Dictionary = p.fok
		for fi in fc.size():
			if fl.size() >= nf:
				break
			var f: Array = fc[fi]
			var fx: int = f[2]
			var fy: int = f[3]
			if fx + CD.FIELD_SIZE.x > x0 - 1 and fx < x1 + 2 and fy + CD.FIELD_SIZE.y > y0 - 1 and fy < y1 + 2:
				continue
			if not fok.has(fi):
				fok[fi] = _all_open(gen, cx + fx, cy + fy, CD.FIELD_SIZE)
			if not fok[fi]:
				continue
			fl.append([f[0], f[1], h3(seed, int(s.id), fx * 64 + fy, 110) % 3])
	# Roads: human towns (tech >= 2) pave streets round blocks of 2x2 cells (even street columns / rows,
	# through the plaza); villages, camps and aliens tread two paths through the plaza to the gates.
	# Camps (tech 0) only wear them (roads_drawn false: walk routes, not drawn).
	var roads: Array = []
	if tech >= 2 and not alien:
		roads.append_array(_plaza_streets(gen, cx, cy, p))
		for k in nb:
			var c: Array = cells[k]
			var ci: int = c[5]
			var cj: int = c[6]
			if posmod(ci, 2) == 0:
				roads.append_array(c[7])
			if posmod(cj, 2) == 0:
				roads.append_array(c[8])
			if posmod(ci - 1, 2) == 0 and not occ.has((ci - 1) * 1024 + cj):
				roads.append_array(c[9])
			if posmod(cj - 1, 2) == 0 and not occ.has(ci * 1024 + cj - 1):
				roads.append_array(c[10])
	else:
		for x in range(x0 + 1, x1):
			_street(gen, roads, cx + x, cy + 2)
		for y in range(y0 + 1, y1):
			if y != 2:
				_street(gen, roads, cx + 2, cy + y)
	# Plaza props (cell (0,0)) and a prop beside each store / workshop when there is room.
	var props: Array = []
	if tech == 0:
		props.append(["fire", posmod(cx, Defs.WORLD_W), cy + 1])
		props.append(["totem", posmod(cx + 1, Defs.WORLD_W), cy])
	else:
		props.append(["well", posmod(cx, Defs.WORLD_W), cy + 1])
		props.append(["banner", posmod(cx + 1, Defs.WORLD_W), cy])
		if tech >= 3:
			props.append(["totem", posmod(cx - 1, Defs.WORLD_W), cy])
	for k in nb:
		var c: Array = cells[k]
		if c[0] == "store" or c[0] == "work":
			var sz: Vector2i = CD.ROLE_SIZE[c[0]]
			var px := int(c[3]) + sz.x
			if px < int(c[5]) * CELL.x - 2 + CELL_BUILD.x:
				props.append(["hay" if c[0] == "store" else "crates", posmod(cx + px, Defs.WORLD_W), cy + int(c[4]) + sz.y - 1])
	return {"buildings": blds, "walls": walls, "wall_kind": wk, "gates": gates, "fields": fl, "roads": roads,
		"props": props, "plaza": [posmod(cx - 2, Defs.WORLD_W), cy - 1, CELL_BUILD.x, CELL_BUILD.y],
		"plaza_paved": tech >= 2 or (alien and tech >= 1), "roads_drawn": tech >= 1,
		"rect": [cx + x0, cy + y0, x1 - x0 + 1, y1 - y0 + 1]}

## The plaza cell's own streets (its right column and bottom row), read once per plan.
static func _plaza_streets(gen, cx: int, cy: int, p: Dictionary) -> Array:
	if not p.has("plaza_roads"):
		var out: Array = []
		for t in CELL.y:
			_street(gen, out, cx + 2, cy - 1 + t)
		for t in CELL_BUILD.x:
			_street(gen, out, cx - 2 + t, cy + 2)
		p["plaza_roads"] = out
	return p.plaza_roads

## Wall ring round the box (relative x0..x1, y0..y1): [walls, gates, towers]. Gates are 2-tile gaps on
## the plaza's main streets (relative x = 1..2, y = 1..2); towers (great walls) stand on the corners.
static func _walls(gen, cx: int, cy: int, x0: int, y0: int, x1: int, y1: int, towers: bool) -> Array:
	var walls: Array = []
	var gates: Array = []
	var tw: Array = []
	var skip := {}
	if towers:
		for corner: Vector2i in [Vector2i(x0 - 1, y0 - 1), Vector2i(x1, y0 - 1), Vector2i(x0 - 1, y1), Vector2i(x1, y1)]:
			if _all_open(gen, cx + corner.x, cy + corner.y, Vector2i(2, 2)):
				tw.append(["tower", posmod(cx + corner.x, Defs.WORLD_W), cy + corner.y])
				for oy in 2:
					for ox in 2:
						skip[(corner.y + oy) * 4096 + corner.x + ox] = true
	for x in range(x0, x1 + 1):
		for y in [y0, y1]:
			if x == 1 or x == 2:
				if x == 2:
					gates.append([posmod(cx + x, Defs.WORLD_W), cy + y])
				continue
			if not skip.has(y * 4096 + x):
				_wall(gen, walls, cx + x, cy + y, "post" if x == x0 or x == x1 else "h")
	for y in range(y0 + 1, y1):
		for x in [x0, x1]:
			if y == 1 or y == 2:
				if y == 2:
					gates.append([posmod(cx + x, Defs.WORLD_W), cy + y])
				continue
			if not skip.has(y * 4096 + x):
				_wall(gen, walls, cx + x, cy + y, "v")
	return [walls, gates, tw]

static func _wall(gen, out: Array, x: int, y: int, part: String) -> void:
	var t: int = gen.terrain_at(x, y)
	if Defs.is_passable(t):
		out.append([posmod(x, Defs.WORLD_W), y, part])
