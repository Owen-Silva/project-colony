extends RefCounted
## Exploration memory + waypoints (DESIGN "Map: explored only" and "Waypoints"; lane mapfog, 2026-12-05).
## Sim-side: deterministic, saved per world, part of the state hash. Never touches nodes or wall-clock.
##
## The map and minimap show only explored land, as it looked the last time you saw it:
##   unexplored  = fog;  live = inside the vision of the hero, a colonist or one of your buildings (current world);
##   remembered  = explored but out of vision: the terrain as it was when that bit of land last left vision.
##
## Storage (scales to the whole 20480 x 10240 planet; nothing per tile over the world):
## - CELL x CELL tiles (4x4) = one vision cell; a chunk (32x32 tiles) = 8x8 cells = one 64-bit int.
##   masks[chunk key] = bits of explored cells (an entry only for chunks with something explored: ~50 bytes each).
##   live[chunk key]  = bits of cells some source sees now; counts[cell key] = how many sources see that cell.
## - Last-seen terrain: seen[chunk key] = {tile key: terrain id} = the world diffs of a cell's tiles copied when the
##   cell leaves vision (sparse: only tiles the world had changed). A remembered tile shows its seen entry, else the
##   generated terrain; a live tile shows the current world. Entries of a cell are dropped when it comes into view.
## - Sources: hero (key -1), colonists and buildings (colony ids; one id space). A source that moves to a new cell
##   stamps only the ring that changed (precomputed per radius and unit step). Colonists are checked every
##   AGENT_STRIDE ticks (round robin), buildings reconciled every SWEEP_TICKS when the colony's ids change.
## The sources' registered cells are saved, so a loaded game continues bit-identically.
##
## View contract (game/map_view.gd, game/minimap.gd): fog_dirty / view_chunks are chunk-key sets the view drains
## (never saved or hashed); chunk_bits(ck) -> [explored, live]; seen_patch(world, ck) -> [local index, terrain, ...]
## to lay over World.get_chunk bytes for remembered tiles. Later lanes (other civilizations): show a foreign thing
## only where is_live(); remember what you saw of it yourself (e.g. on enter/leave of its cell).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")

# --- Tunables (kept here, not in defs.gd, per the lane brief) -------------------------
const CELL := 4                       # tiles per vision cell side (chunk = 8x8 cells = 64 bits)
const HERO_VISION := 40               # tiles (about the screen at the default zoom on 1080p)
const COLONIST_VISION := 14           # tiles
const ARMY_VISION := COLONIST_VISION  # tiles: my own army units (foot, riders, vehicles) see like colonists (lane world-fog)
const AKEY_R := 64                    # navy-n10 g: army source key = cell key * 64 + radius (a flying plane's AD.air_vision < 64)
const BUILDING_VISION := 12           # tiles from the building's edge (half its footprint is added)
const KIND_VISION := {"campfire": 16}  # per-kind override of BUILDING_VISION (later: watchtowers)
const COURIER_VISION := 6            # tiles: a courier on the road reveals a strip along its path (v0.21, sender only)
const COURIER_STRIDE := 4             # couriers re-checked every 4 ticks (a courier crosses a 4-tile cell in >= 64)
const AGENT_STRIDE := 8               # each colonist's cell is checked every 8 ticks (round robin; < 1 cell of walking)
const SWEEP_TICKS := 15               # buildings / gone colonists reconciled this often (when ids changed)
const OLD_SAVE_COLONY_REVEAL := 64    # tiles revealed round the colony when a save has no exploration data

const CELLS_W := Defs.WORLD_W / CELL
const CELLS_H := Defs.WORLD_H / CELL
const CPC := Defs.CHUNK_SIZE / CELL   # cells per chunk side (8)
const SUB_CELL := Defs.SUB * CELL     # fixed-point units per cell side

# --- Waypoints ------------------------------------------------------------------------
const WP_MAX := 200
const WP_NAME_MAX := 32
## Swatch palette (index stored in the sim; hex so sim/ stays node-free). Picked to read on the map's terrain.
const WP_COLORS := ["e8483c", "f08a24", "f2c53d", "8bd34a", "2fb67c", "35c4d8", "3f7fe0", "8a5be0", "e05bb5", "f2efe6"]
const WP_KO_NAME := "Last knocked out"
const WP_KO_COLOR := 0
## Built-in Home waypoint (lane qol-wp; DESIGN "Home marker"): auto "home", at the landing crate (colony.home),
## moved to a finished town hall when there is one, "Capital" once the town is chartered. Hide / recolour /
## rename yes, delete never (apply_cmd ignores it). Kept in step by sync_home (Sim.step every HOME_SYNC_TICKS).
const WP_HOME_NAME := "Home"
const WP_CAPITAL_NAME := "Capital"
const WP_HOME_COLOR := 2
const HOME_HALL_KINDS := ["town_hall"]   # building kinds the Home marker moves to (none on main yet: stage 4 Town Hall)
const HOME_SYNC_TICKS := 30
## The tech that shows coordinates (HUD, map, the dialog's X / Y boxes).
const SURVEY_TECH := "surveying"

# --- State ----------------------------------------------------------------------------
var giving: Array = []   # not saved here: the copies being made of this map (sim/deals.gd _watch)
var masks := {}       # chunk key -> int: explored cell bits (true from old code/tests = all 64)
var live := {}        # chunk key -> int: cells in vision now (non-zero entries only)
var counts := {}      # cell key -> int sources seeing it (> 0 only)
var seen := {}        # chunk key -> {tile key: terrain id} last-seen diffs of remembered cells
var hero_src := Vector3i(-1, -1, 0)   # registered (cell x, cell y, radius tiles); x -1 = none
var src_a := {}       # colonist id -> Vector3i(cell x, cell y, radius)
var src_b := {}       # building id -> Vector3i(cell x, cell y, radius)
var src_k := {}       # courier id -> Vector3i(cell x, cell y, radius): this player's couriers on the road (v0.21)
var src_c := {}       # army unit row -> Vector3i(cell x, cell y, radius): this player's own units in the field (lane world-fog)
## lane world-fog2: army sources are stamped once per occupied cell, not once per unit (a marching block puts a dozen
## units in each cell, so most cell steps only move a unit between two cells that stay lit). counts then holds, per
## cell, the hero + colonists + buildings + one per distinct army cell whose disc covers it; the set of cells seen
## (counts' keys, live, masks, the hash) is exactly the same as stamping every unit.
var _acell := {}      # army source key (cell key * AKEY_R + radius) -> number of my units registered there (> 0 only)
var _akey := PackedInt32Array()   # army row -> its src_c cell key, -1 = no source (mirror of src_c for the skip test)
var _amir := false    # _akey/_acell built from src_c (false after a load)
var _ahi := 0         # every src_c row is below this (the high-water scan only runs when the army shrank under it)
var waypoints: Array = []   # Dicts {id, name, color, x, y, hidden, auto ("", "ko" or "home")}, id order
var wp_next := 1
var ko_auto := true         # lane qol-wp: death waypoints on (Options "Death waypoint"; op "ko_auto")
## MP-CORE: the hero is a vision source only while on (not saved: Sim sets it from the player's `present`; the next
## `step` removes or re-adds the source, so Sim runs `step` for offline players too: their colonies still see).
var hero_on := true
## lane worldview2: the M map's memory of other settlements (game/civ_marks.gd writes it, the view only): settlement id
## -> [size, ruins, people, size name, mood, cause, seen tick], as the player last saw it. Saved (optional key
## "civ_seen": absent = nothing remembered, as before) so a reload keeps what the map showed; never hashed or read by
## the sim, so the same game hashes the same with or without a view.
var civ_seen := {}

# View-only (drained by the map/minimap; never saved or hashed).
var fog_dirty := {}   # chunk key -> true: explored or live bits changed
var view_chunks := {} # chunk key -> true: its remembered terrain changed (re-blit)
var version := 0      # bumped whenever anything the map shows changed (cheap "anything new?" check)

var _before := {}     # chunk key -> live bits at the first change this step
var _b_count := -1
var _a_count := -1
var _next_seen := -1

static var _circles := {}   # radius tiles -> PackedInt32Array [dx, dy, ...] (cell offsets)
static var _rings := {}     # radius * 16 + step index -> [PackedInt32Array leave, PackedInt32Array enter]

# --- Queries --------------------------------------------------------------------------

static func cell_key(cx: int, cy: int) -> int:
	return cy * CELLS_W + posmod(cx, CELLS_W)

static func chunk_of_cell(cx: int, cy: int) -> int:
	return (cy / CPC) * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, CELLS_W) / CPC

static func cell_bit(cx: int, cy: int) -> int:
	return 1 << ((cy % CPC) * CPC + posmod(cx, CELLS_W) % CPC)

static func _mask(v) -> int:
	if typeof(v) == TYPE_BOOL:
		return -1 if v else 0
	return int(v)

## [explored bits, live bits] of a chunk (bit (cell y % 8) * 8 + cell x % 8).
func chunk_bits(ck: int) -> Array:
	return [_mask(masks.get(ck, 0)), int(live.get(ck, 0))]

func is_explored(tx: int, ty: int) -> bool:
	if ty < 0 or ty >= Defs.WORLD_H:
		return false
	var cx := posmod(tx, Defs.WORLD_W) / CELL
	var cy := ty / CELL
	return _mask(masks.get(chunk_of_cell(cx, cy), 0)) & cell_bit(cx, cy) != 0

## Anything explored in the 16 x 16 tiles from (tx, ty), both multiples of 16 (stone-dry).
func seen_block(tx: int, ty: int) -> bool:
	if ty < 0 or ty >= Defs.WORLD_H:
		return false
	var cx := posmod(tx, Defs.WORLD_W) / CELL
	var cy := ty / CELL
	return _mask(masks.get(chunk_of_cell(cx, cy), 0)) & (0x0F0F0F0F << ((cy % CPC) * CPC + cx % CPC)) != 0

func is_live(tx: int, ty: int) -> bool:
	if ty < 0 or ty >= Defs.WORLD_H:
		return false
	return counts.has(cell_key(posmod(tx, Defs.WORLD_W) / CELL, ty / CELL))

## 0 = unexplored, 1 = remembered, 2 = live.
func tile_state(tx: int, ty: int) -> int:
	if is_live(tx, ty):
		return 2
	return 1 if is_explored(tx, ty) else 0

## Terrain the player last saw at a tile (-1 = never explored). Live tiles = the world now.
func seen_tile(world, tx: int, ty: int) -> int:
	if not is_explored(tx, ty):
		return -1
	if is_live(tx, ty):
		return world.tile(tx, ty)
	var tk := Defs.tkey(tx, ty)
	var sc = seen.get(_chunk_of_tile(tk))
	if sc != null and sc.has(tk):
		return sc[tk]
	return world.base_tile(tx, ty)

## Pairs [local index, terrain id, ...] to lay over World.get_chunk(cx, cy) so remembered tiles of the chunk show
## what was last seen. Empty for most chunks (only tiles the world changed out of sight differ).
func seen_patch(world, ck: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var rem := _mask(masks.get(ck, 0)) & ~int(live.get(ck, 0))
	if rem == 0:
		return out
	var sc: Dictionary = seen.get(ck, {})
	var dk = world._diff_by_chunk.get(ck)
	var n := Defs.CHUNK_SIZE
	for tk in sc:
		if rem & _tile_bit(tk) != 0 and int(world._diff.get(tk, -1)) != int(sc[tk]):
			out.append(((tk / Defs.WORLD_W) % n) * n + (tk % Defs.WORLD_W) % n)
			out.append(sc[tk])
	if dk != null:
		for tk in dk:
			if rem & _tile_bit(tk) != 0 and not sc.has(tk):
				var x: int = tk % Defs.WORLD_W
				var y: int = tk / Defs.WORLD_W
				out.append((y % n) * n + x % n)
				out.append(world.base_tile(x, y))    # seen before the change: the generated terrain
	return out

static func _tile_bit(tk: int) -> int:
	var x: int = tk % Defs.WORLD_W
	var y: int = tk / Defs.WORLD_W
	return 1 << (((y / CELL) % CPC) * CPC + (x / CELL) % CPC)

static func _chunk_of_tile(tk: int) -> int:
	return ((tk / Defs.WORLD_W) / Defs.CHUNK_SIZE) * Defs.WORLD_WIDTH_CHUNKS + (tk % Defs.WORLD_W) / Defs.CHUNK_SIZE

## Shortest east-west difference b - a in tiles on the wrapped world, in [-W/2, W/2).
static func wrap_dx(dx: float) -> float:
	var w := float(Defs.WORLD_W)
	return fposmod(dx + w * 0.5, w) - w * 0.5

## Offset (tiles) from (fx, fy) to waypoint wp's tile centre, the shortest way round the wrap.
static func wp_offset(fx: float, fy: float, wp: Dictionary) -> Vector2:
	return Vector2(wrap_dx(float(wp.x) + 0.5 - fx), float(wp.y) + 0.5 - fy)

static func wp_color_hex(i: int) -> String:
	return WP_COLORS[posmod(i, WP_COLORS.size())]

# --- Per tick -------------------------------------------------------------------------

## Called once per tick by Sim.step (after the colony moved).
func step(sim) -> void:
	_sync_hero(sim)
	if sim.colony != null:   # SPACE: null = the player has no colony on this world
		var ag: Array = sim.colony.agents
		for i in range(sim.tick % AGENT_STRIDE, ag.size(), AGENT_STRIDE):
			_sync_agent(ag[i])
	var army = sim.get("army")
	if army != null and army.get("n") != null and (army.n > 0 or not src_c.is_empty()):
		_sync_army(army, _faction(sim), sim.tick % AGENT_STRIDE, AGENT_STRIDE)
	if sim.tick % COURIER_STRIDE == 0:
		_sync_couriers(sim)
	if sim.tick % SWEEP_TICKS == 0:
		_sweep(sim, false)
	if not _before.is_empty():
		_settle(sim.world)

## SPACE: he sees nothing here and nothing is left to put away: step() would do nothing for a player without a colony.
func blind(sim) -> bool:
	return not hero_on and hero_src.x < 0 and src_a.is_empty() and src_b.is_empty() and src_c.is_empty() and src_k.is_empty() \
			and _before.is_empty() and sim.army.n == 0 and (sim.letters == null or sim.letters.couriers.is_empty())

## Every source registered at its current cell now (new game, teleport, load).
func reveal_now(sim) -> void:
	_sync_hero(sim)
	if sim.colony != null:
		for a in sim.colony.agents:
			_sync_agent(a)
	var army = sim.get("army")
	if army != null and army.get("n") != null and (army.n > 0 or not src_c.is_empty()):
		_sync_army(army, _faction(sim), 0, 1)
	_sync_couriers(sim)
	_sweep(sim, true)
	_settle(sim.world)

func _sync_hero(sim) -> void:
	if not hero_on:              # MP-CORE: an offline hero sees nothing (its source comes back when it is on again)
		if hero_src.x >= 0:
			_move(hero_src, Vector3i(-1, -1, 0))
			hero_src = Vector3i(-1, -1, 0)
		return
	var t: Vector2i = sim.hero_tile()
	var c := Vector3i(posmod(t.x, Defs.WORLD_W) / CELL, clampi(t.y, 0, Defs.WORLD_H - 1) / CELL, HERO_VISION)
	if c != hero_src:
		_move(hero_src, c)
		hero_src = c

func _sync_agent(a: Dictionary) -> void:
	var cx: int = a["x"] / SUB_CELL           # hot (every colonist every AGENT_STRIDE ticks): kept minimal
	var cy: int = a["y"] / SUB_CELL
	var old = src_a.get(a["id"])
	if old == null:
		old = Vector3i(-1, -1, 0)
	elif old.x == cx and old.y == cy:
		return
	cx = posmod(cx, CELLS_W)
	cy = clampi(cy, 0, CELLS_H - 1)
	var c := Vector3i(cx, cy, COLONIST_VISION)
	_move(old, c)
	src_a[a.id] = c

## v0.21: the acting player's couriers (letters, either leg) are vision sources at the tile they stand on
## (Letters.tile_at, integer ticks), so the sender's map fills in along the road there and back; another player's
## couriers never touch this map. A courier that is gone (home, killed, restart) drops its source.
func _sync_couriers(sim) -> void:
	var lt = sim.get("letters")
	if lt == null:
		if not src_k.is_empty():
			for id in src_k.keys():
				_move(src_k[id], Vector3i(-1, -1, 0))
			src_k.clear()
		return
	var pid = sim.get("_acting")
	var me := int(pid) if pid != null else 0
	var tick: int = sim.tick
	var n := 0
	for c in lt.couriers:
		if int(c.pid) != me:
			continue
		n += 1
		var id := int(c.id)
		var t: Vector2i = lt.tile_at(c, tick)
		var cc := Vector3i(posmod(t.x, Defs.WORLD_W) / CELL, clampi(t.y, 0, Defs.WORLD_H - 1) / CELL, COURIER_VISION)
		var old = src_k.get(id)
		if old == null:
			old = Vector3i(-1, -1, 0)
		elif old == cc:
			continue
		_move(old, cc)
		src_k[id] = cc
	if src_k.size() > n:
		var have := {}
		for c in lt.couriers:
			if int(c.pid) == me:
				have[int(c.id)] = true
		for id in src_k.keys():
			if not have.has(id):
				_move(src_k[id], Vector3i(-1, -1, 0))
				src_k.erase(id)

## The army faction whose units are this explore's sources: the player acting now (Sim enters each player before
## its explore.step; one player = pid 0).
static func _faction(sim) -> int:
	var pid = sim.get("_acting")
	return AD.player_faction(int(pid) if pid != null else 0)

## lane world-fog: my army units are vision sources, checked round robin like colonists (rows first + k * stride).
## A row counts while it is one of my units standing in the field (not free, downed or garrisoned); anything else
## (another faction now: rows are reused) drops its source. Rows past the high-water mark go too.
func _sync_army(army, fac: int, first: int, stride: int) -> void:
	var n: int = army.n
	if not _amir:
		_army_mirror()
	if _akey.size() < n:
		var o := _akey.size()
		_akey.resize(n)
		for i in range(o, n):
			_akey[i] = -1
	var fa: PackedInt32Array = army.faction
	var st: PackedInt32Array = army.state
	var ax: PackedInt32Array = army.x
	var ay: PackedInt32Array = army.y
	var afl: PackedInt32Array = army.flags
	var akd: PackedInt32Array = army.kind
	var f_air: int = AD.F_AIRBORNE
	# the hot loop (every stride-th row each tick): locals only, no calls on the common path (unit still in its cell)
	var s_free: int = AD.St.FREE
	var s_down: int = AD.St.DOWNED
	var s_gar: int = AD.St.GARRISON
	var sc := SUB_CELL
	var cw := CELLS_W
	var ch1 := CELLS_H - 1
	var ak := _akey                   # local (writes stay in it; no copy: the member lets go until the loop ends)
	_akey = PackedInt32Array()
	for u in range(first, n, stride):
		var had: int = ak[u]
		var s: int = st[u]
		if fa[u] != fac or s == s_free or s == s_down or s == s_gar:
			if had >= 0:
				_amove(src_c[u], Vector3i(-1, -1, 0))
				src_c.erase(u)
				ak[u] = -1
			continue
		var cy: int = ay[u] / sc
		if cy < 0:
			cy = 0
		elif cy > ch1:
			cy = ch1
		var cx: int = ax[u] / sc
		if cx < 0 or cx >= cw:
			cx = posmod(cx, cw)
		# navy-n10 g: a flying plane sees its kind's vision (AD.air_vision), everything else ARMY_VISION; the key holds
		# the radius too, so a take-off or landing inside one cell re-stamps
		var r := ARMY_VISION
		if (afl[u] & f_air) != 0:
			r = AD.air_vision(akd[u])
			if r <= 0:
				r = ARMY_VISION
		var k: int = (cy * cw + cx) * AKEY_R + r
		if k == had:
			continue
		var c := Vector3i(cx, cy, r)
		_amove(src_c[u] if had >= 0 else Vector3i(-1, -1, 0), c)
		src_c[u] = c
		ak[u] = k
		if u >= _ahi:
			_ahi = u + 1
	_akey = ak
	if n < _ahi and first == 0:       # once per round: rows above the high-water mark (army shrank)
		for u in src_c.keys():
			if u >= n:
				_amove(src_c[u], Vector3i(-1, -1, 0))
				src_c.erase(u)
				if u < _akey.size():
					_akey[u] = -1
		_ahi = n

## One army unit's source from cell a to cell b (x -1 = none): the disc is stamped only when a cell gets its first
## unit and unstamped when it loses its last.
func _amove(a: Vector3i, b: Vector3i) -> void:
	if a.x >= 0:
		var ka: int = (a.y * CELLS_W + a.x) * AKEY_R + a.z
		var m: int = _acell.get(ka, 1) - 1
		if m > 0:
			_acell[ka] = m
			a = Vector3i(-1, -1, 0)
		else:
			_acell.erase(ka)
	if b.x >= 0:
		var kb: int = (b.y * CELLS_W + b.x) * AKEY_R + b.z
		var m2: int = _acell.get(kb, 0)
		_acell[kb] = m2 + 1
		if m2 > 0:
			b = Vector3i(-1, -1, 0)
	if a.x >= 0 or b.x >= 0:
		_move(a, b)

## Rebuild the row mirror (and the high-water mark) from src_c. The cells are already stamped (load_dict uses _amove).
func _army_mirror() -> void:
	_amir = true
	_ahi = 0
	for i in _akey.size():
		_akey[i] = -1
	for u in src_c:
		if u >= _akey.size():
			var o := _akey.size()
			_akey.resize(u + 1)
			for i in range(o, u + 1):
				_akey[i] = -1
		_akey[u] = (src_c[u].y * CELLS_W + src_c[u].x) * AKEY_R + src_c[u].z
		_ahi = maxi(_ahi, u + 1)

static func building_vision(b: Dictionary) -> int:
	return int(KIND_VISION.get(b.kind, BUILDING_VISION)) + maxi(int(b.w), int(b.h)) / 2

## Buildings in / out; colonists that left the colony (died, removed) out. Only when the colony's ids changed.
func _sweep(sim, force: bool) -> void:
	var col = sim.colony
	if col == null:
		return
	if not force and col.buildings.size() == _b_count and col.agents.size() == _a_count and col.next_id == _next_seen:
		return
	_b_count = col.buildings.size()
	_a_count = col.agents.size()
	_next_seen = col.next_id
	var have := {}
	for b in col.buildings:
		have[b.id] = true
		if not src_b.has(b.id):
			var ct: Vector2i = col.center(b)
			var c := Vector3i(ct.x / CELL, clampi(ct.y, 0, Defs.WORLD_H - 1) / CELL, building_vision(b))
			_move(Vector3i(-1, -1, 0), c)
			src_b[b.id] = c
	for id in src_b.keys():
		if not have.has(id):
			_move(src_b[id], Vector3i(-1, -1, 0))
			src_b.erase(id)
	have.clear()
	for a in col.agents:
		have[a.id] = true
	for id in src_a.keys():
		if not have.has(id):
			_move(src_a[id], Vector3i(-1, -1, 0))
			src_a.erase(id)

## Move a source from cell a to cell b (x -1 = none). Unit steps with the same radius use precomputed rings.
func _move(a: Vector3i, b: Vector3i) -> void:
	if a.x >= 0 and b.x >= 0 and a.z == b.z:
		var dx := posmod(b.x - a.x + CELLS_W / 2, CELLS_W) - CELLS_W / 2
		var dy := b.y - a.y
		if absi(dx) <= 1 and absi(dy) <= 1:
			var ring: Array = _ring(a.z, dx, dy)
			_stamp(a.x, a.y, ring[0], false)
			_stamp(b.x, b.y, ring[1], true)
			return
	if a.x >= 0:
		_stamp(a.x, a.y, _circle(a.z), false)
	if b.x >= 0:
		_stamp(b.x, b.y, _circle(b.z), true)

## Add (or remove) one source's view of the cells (bx, by) + offsets: the hot loop, kept call-free per cell.
func _stamp(bx: int, by: int, offs: PackedInt32Array, add: bool) -> void:
	for i in range(0, offs.size(), 2):
		var cy := by + offs[i + 1]
		if cy < 0 or cy >= CELLS_H:
			continue
		var cx := bx + offs[i]
		if cx < 0:
			cx += CELLS_W
		elif cx >= CELLS_W:
			cx -= CELLS_W
		var k := cy * CELLS_W + cx
		var c: int = counts.get(k, 0)
		if add:
			counts[k] = c + 1
			if c == 0:
				_flip(cx, cy, true)
		elif c > 1:
			counts[k] = c - 1
		else:
			counts.erase(k)
			_flip(cx, cy, false)

## A cell came into (on) or went out of vision: update its chunk's live bits (first change this step remembered).
func _flip(cx: int, cy: int, on: bool) -> void:
	var ck := (cy / CPC) * Defs.WORLD_WIDTH_CHUNKS + cx / CPC
	var lm: int = live.get(ck, 0)
	if not _before.has(ck):
		_before[ck] = lm
	var bit := 1 << ((cy % CPC) * CPC + cx % CPC)
	if on:
		live[ck] = lm | bit
	elif lm & ~bit == 0:
		live.erase(ck)
	else:
		live[ck] = lm & ~bit

## Apply this step's live changes: cells that came into view are explored and drop their memory; cells that
## left view remember the world's diffs on their tiles as they are now.
func _settle(world) -> void:
	for ck in _before:
		var prev: int = _before[ck]
		var now: int = live.get(ck, 0)
		var entered := now & ~prev
		var left := prev & ~now
		if entered == 0 and left == 0:
			continue
		fog_dirty[ck] = true
		version += 1
		if entered != 0:
			var m := _mask(masks.get(ck, 0))
			if m | entered != m:
				if not giving.is_empty():
					_keep_given(ck, m)
				masks[ck] = m | entered
			var sc = seen.get(ck)
			if sc != null:
				for tk in sc.keys():
					if entered & _tile_bit(tk) != 0:
						sc.erase(tk)
				if sc.is_empty():
					seen.erase(ck)
				view_chunks[ck] = true
			if world._diff_by_chunk.has(ck):
				view_chunks[ck] = true
		if left != 0:
			var dk = world._diff_by_chunk.get(ck)
			if dk != null and not dk.is_empty():
				var sc2: Dictionary = seen.get(ck, {})
				for tk in dk:
					if left & _tile_bit(tk) != 0:
						sc2[tk] = world._diff[tk]
				if not sc2.is_empty():
					seen[ck] = sc2
	_before.clear()

## Cell offsets of a vision disc of r tiles (cell centres within r of the source cell's centre).
static func _circle(r: int) -> PackedInt32Array:
	var c = _circles.get(r)
	if c != null:
		return c
	var out := PackedInt32Array()
	var rc := r / CELL + 1
	var r2 := r * r
	for dy in range(-rc, rc + 1):
		for dx in range(-rc, rc + 1):
			if (dx * dx + dy * dy) * CELL * CELL <= r2:
				out.append(dx)
				out.append(dy)
	_circles[r] = out
	return out

## [leave offsets relative to the old cell, enter offsets relative to the new cell] for a unit step (dx, dy).
static func _ring(r: int, dx: int, dy: int) -> Array:
	var key := r * 16 + (dy + 1) * 3 + (dx + 1)
	var ring = _rings.get(key)
	if ring != null:
		return ring
	var circ := _circle(r)
	var inside := {}
	for i in range(0, circ.size(), 2):
		inside[Vector2i(circ[i], circ[i + 1])] = true
	var lv := PackedInt32Array()
	var en := PackedInt32Array()
	for i in range(0, circ.size(), 2):
		var o := Vector2i(circ[i], circ[i + 1])
		if not inside.has(o - Vector2i(dx, dy)):     # old cell + o is outside the new disc
			lv.append(o.x)
			lv.append(o.y)
		if not inside.has(o + Vector2i(dx, dy)):     # new cell + o was outside the old disc
			en.append(o.x)
			en.append(o.y)
	ring = [lv, en]
	_rings[key] = ring
	return ring

## Mark a disc explored without vision (old-save fallback; tests). Remembered at the world's current state.
func reveal_disc(world, tx: int, ty: int, r: int) -> void:
	var circ := _circle(r)
	var ccx := posmod(tx, Defs.WORLD_W) / CELL
	var ccy := clampi(ty, 0, Defs.WORLD_H - 1) / CELL
	var touched := {}
	for i in range(0, circ.size(), 2):
		var cx := posmod(ccx + circ[i], CELLS_W)
		var cy := ccy + circ[i + 1]
		if cy < 0 or cy >= CELLS_H:
			continue
		var ck := chunk_of_cell(cx, cy)
		var m := _mask(masks.get(ck, 0))
		var bit := cell_bit(cx, cy)
		if m & bit == 0:
			if not giving.is_empty():
				_keep_given(ck, m)
			masks[ck] = m | bit
			touched[ck] = bit | int(touched.get(ck, 0))
	for ck in touched:
		_remember(world, ck, touched[ck] & ~int(live.get(ck, 0)))
		fog_dirty[ck] = true
	version += 1   # every call, even with no change: sim/trade.gd rescans contact when this moves (skipping it drifted lockstep fixtures)

## This map is being given away (sim/deals.gd copies it over ticks) and chunk ck is about to grow: each copy keeps the
## bits as they were. Only a chunk whose turn is still to come gets a row: one found after the deal is in no copy, and one
## already handed over is done.
func _keep_given(ck: int, bits: int) -> void:
	if bits == 0:
		return
	for m: Dictionary in giving:
		if m.was.has(ck):
			continue
		var ks: PackedInt64Array = m.keys         # sorted
		var i := ks.bsearch(ck)
		if i >= int(m.i) and i < ks.size() and ks[i] == ck:
			m.was[ck] = bits

## civs-b1 (sim/deals.gd): a one-time copy of another player's map, for the chunks ks[a .. b - 1] (Deals spreads a large
## map over ticks). Every cell `from` has explored and this player has not becomes explored, remembered as `from` last saw
## it (its own memory; the world now where `from` is looking). Cells explored here keep this player's memory, unless
## `from` is looking at them now and this player is not. Nothing of `from`'s live view carries over: masks and terrain
## memory only.
## `was` (chunk key -> bits) = chunks that changed since the map was given, as they were then: nothing newer comes along.
func copy_chunks(world, from, ks: PackedInt64Array, a: int, b: int, was := {}) -> void:
	var changed := not was.is_empty()
	var gm: Dictionary = from.masks
	var gs: Dictionary = from.seen
	var gl: Dictionary = from.live
	for i in range(a, b):
		var ck := ks[i]
		var theirs := _mask(gm.get(ck, 0))
		var now := int(gl.get(ck, 0))
		if changed and was.has(ck):
			theirs = was[ck]
			now &= theirs
		var mine := _mask(masks.get(ck, 0))
		var add := theirs & ~mine
		if add != 0:
			if not giving.is_empty():
				_keep_given(ck, mine)
			masks[ck] = theirs | mine
			fog_dirty[ck] = true
			var fs = gs.get(ck)
			if fs != null:
				if add == -1:            # the whole chunk is new here: no tile to look at
					seen[ck] = fs.duplicate()
				else:
					var sc: Dictionary = seen.get(ck, {})
					for tk in fs:
						if add & _tile_bit(tk) != 0:
							sc[tk] = fs[tk]
					if not sc.is_empty():
						seen[ck] = sc
				view_chunks[ck] = true
		if now != 0:
			now &= ~int(live.get(ck, 0))
		if now == 0:
			continue
		var sm = seen.get(ck)
		if sm != null:
			for tk in sm.keys():
				if now & _tile_bit(tk) != 0:
					sm.erase(tk)
			if sm.is_empty():
				seen.erase(ck)
			view_chunks[ck] = true
		if world._diff_by_chunk.has(ck):
			_remember(world, ck, now)
			view_chunks[ck] = true
	version += 1

## Remembered cells (bits) of a chunk take the world's diffs as they are now.
func _remember(world, ck: int, bits: int) -> void:
	if bits == 0:
		return
	var dk = world._diff_by_chunk.get(ck)
	if dk == null or dk.is_empty():
		return
	var sc: Dictionary = seen.get(ck, {})
	for tk in dk:
		if bits & _tile_bit(tk) != 0:
			sc[tk] = world._diff[tk]
	if not sc.is_empty():
		seen[ck] = sc

# --- Waypoints ------------------------------------------------------------------------

func waypoint(id: int) -> Dictionary:
	for w in waypoints:
		if w.id == id:
			return w
	return {}

static func clean_name(s: String) -> String:
	s = s.strip_edges().replace("\n", " ").replace("\t", " ")
	return s.substr(0, WP_NAME_MAX)

## The "waypoint" command (Commands.waypoint_*): op add / edit / hide / delete. Bad input is ignored.
func apply_cmd(sim, cmd: Dictionary) -> void:
	var op := String(cmd.get("op", ""))
	match op:
		"add":
			if waypoints.size() >= WP_MAX:
				sim.event("Too many waypoints (%d)." % WP_MAX)
				return
			var nm := clean_name(String(cmd.get("name", "")))
			if nm == "":
				nm = "Waypoint %d" % wp_next
			waypoints.append({"id": wp_next, "name": nm, "color": posmod(int(cmd.get("color", 0)), WP_COLORS.size()),
				"x": posmod(int(cmd.get("x", 0)), Defs.WORLD_W), "y": clampi(int(cmd.get("y", 0)), 0, Defs.WORLD_H - 1),
				"hidden": false, "auto": ""})
			wp_next += 1
			version += 1
		"edit", "hide", "delete":
			var w := waypoint(int(cmd.get("id", 0)))
			if w.is_empty():
				return
			if op == "delete":
				if w.auto == "home":
					return               # lane qol-wp: the Home marker can be hidden, never deleted
				waypoints.erase(w)
			elif op == "hide":
				w.hidden = bool(cmd.get("on", true))
			else:
				var nm := clean_name(String(cmd.get("name", w.name)))
				if nm != "":
					w.name = nm
				w.color = posmod(int(cmd.get("color", w.color)), WP_COLORS.size())
				if cmd.has("hidden"):
					w.hidden = bool(cmd.hidden)
				if cmd.has("x") and cmd.has("y") and w.auto != "home":   # lane qol-wp: move (Surveying's X / Y boxes)
					w.x = posmod(int(cmd.x), Defs.WORLD_W)
					w.y = clampi(int(cmd.y), 0, Defs.WORLD_H - 1)
			version += 1
		"ko_auto":                       # lane qol-wp: death waypoints on / off; off removes the current one
			ko_auto = bool(cmd.get("on", true))
			if not ko_auto:
				for w in waypoints:
					if w.auto == "ko":
						waypoints.erase(w)
						break
			version += 1

## The hero went down at (tx, ty): move (or make) the automatic "Last knocked out" waypoint there.
func knocked_out(tx: int, ty: int) -> void:
	if not ko_auto:
		return                           # lane qol-wp: death waypoints switched off in Options
	for w in waypoints:
		if w.auto == "ko":
			w.x = posmod(tx, Defs.WORLD_W)
			w.y = clampi(ty, 0, Defs.WORLD_H - 1)
			w.hidden = false
			version += 1
			return
	waypoints.append({"id": wp_next, "name": WP_KO_NAME, "color": WP_KO_COLOR, "x": posmod(tx, Defs.WORLD_W),
		"y": clampi(ty, 0, Defs.WORLD_H - 1), "hidden": false, "auto": "ko"})
	wp_next += 1
	version += 1

# --- Home marker (lane qol-wp) ------------------------------------------------------------

func home_wp() -> Dictionary:
	for w in waypoints:
		if w.auto == "home":
			return w
	return {}

## Where the Home marker belongs: the first finished town hall's centre (id order), else the landing crate.
static func home_target(sim) -> Vector2i:
	var c = sim.colony
	for b in c.buildings:
		if b.done and HOME_HALL_KINDS.has(b.kind):
			return Vector2i(posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W), clampi(int(b.y) + int(b.h) / 2, 0, Defs.WORLD_H - 1))
	var h: Vector2i = c.home
	return Vector2i(posmod(h.x, Defs.WORLD_W), clampi(h.y, 0, Defs.WORLD_H - 1))

static func chartered(sim) -> bool:
	var e = sim.colony.econ if sim.colony != null else null
	return e != null and e.chartered()

## Make the Home marker if it is missing (new game, older save); unless create_only, also move it to the
## town hall / back to the crate and swap the default name Home <-> Capital with the charter (a name the
## player typed stays). Deterministic (sim state only); bumps version only on a change.
func sync_home(sim, create_only := false) -> void:
	if sim.colony == null:
		return   # no colony here, no Home marker
	var w := home_wp()
	var cap := chartered(sim)
	if w.is_empty():
		if waypoints.size() >= WP_MAX + 1:
			return
		var t := home_target(sim)
		waypoints.append({"id": wp_next, "name": WP_CAPITAL_NAME if cap else WP_HOME_NAME, "color": WP_HOME_COLOR,
			"x": t.x, "y": t.y, "hidden": false, "auto": "home"})
		wp_next += 1
		version += 1
		return
	if create_only:
		return
	var t := home_target(sim)
	var changed := false
	if int(w.x) != t.x or int(w.y) != t.y:
		w.x = t.x
		w.y = t.y
		changed = true
	if cap and w.name == WP_HOME_NAME:
		w.name = WP_CAPITAL_NAME
		changed = true
	elif not cap and w.name == WP_CAPITAL_NAME:
		w.name = WP_HOME_NAME
		changed = true
	if changed:
		version += 1

## Surveying researched: coordinates show on the HUD, the map and in the waypoint dialog.
## MP-CORE: `pid` -1 = the sim's colony (today's); else that player's colony (`sim.players[pid]`, false when out of
## range; pid 0 falls back to the sim's colony on a Sim without players).
static func coords_on(sim, pid := -1) -> bool:
	if sim == null:
		return false
	var col = sim.get("colony")
	if pid >= 0:
		var ps = sim.get("players")
		if typeof(ps) == TYPE_ARRAY:
			var p = ps[pid] if pid < (ps as Array).size() else null
			col = p.get("colony") if p != null else null
		elif pid != 0:
			return false
	if col == null:
		return false
	var tech = col.get("tech")
	return tech != null and tech.unlocked(SURVEY_TECH)

# --- Save / hash ----------------------------------------------------------------------

func canonical() -> Array:
	var msum := 0
	for ck in masks:                    # order-independent (a loaded save inserts in another order)
		msum += hash([ck, _mask(masks[ck])])
	var ssum := 0
	for ck in seen:
		for tk in seen[ck]:
			ssum += hash([tk, seen[ck][tk]])
	return [masks.size(), msum, live.size(), counts.size(), ssum, hero_src, src_a.size(), src_b.size(),
		JSON.stringify(waypoints), wp_next] + ([] if ko_auto else ["ko_off"]) \
		+ ([] if src_c.is_empty() else ["army", src_c.size()]) \
		+ ([] if src_k.is_empty() else ["courier", src_k.size()])   # lane qol-wp / world-fog / v0.21: defaults = old hash shape

static func _b64(a: PackedInt64Array) -> String:
	if a.is_empty():
		return ""
	return Marshalls.raw_to_base64(a.to_byte_array())

static func _unb64(s: String) -> PackedInt64Array:
	if s == "":
		return PackedInt64Array()
	return Marshalls.base64_to_raw(s).to_int64_array()

static func _b64_32(a: PackedInt32Array) -> String:
	return "" if a.is_empty() else Marshalls.raw_to_base64(a.to_byte_array())

static func _unb64_32(s: String) -> PackedInt32Array:
	return PackedInt32Array() if s == "" else Marshalls.base64_to_raw(s).to_int32_array()

## Optional "explore" key of the sim dict. Bit arrays are base64 int64 pairs (compact in a pretty-printed save).
func to_dict() -> Dictionary:
	var full := PackedInt32Array()      # fully explored chunks: just the key (4 bytes)
	var pk := PackedInt32Array()        # partly explored: key + 64-bit mask (12 bytes)
	var pm := PackedInt64Array()
	for ck in masks:
		var mv := _mask(masks[ck])
		if mv == -1:
			full.append(ck)
		else:
			pk.append(ck)
			pm.append(mv)
	var s := PackedInt64Array()
	for ck in seen:
		var sc: Dictionary = seen[ck]
		for tk in sc:
			s.append(tk)
			s.append(sc[tk])
	var src := PackedInt64Array([hero_src.x, hero_src.y, hero_src.z])
	for id in src_a:
		src.append_array(PackedInt64Array([0, id, src_a[id].x, src_a[id].y, src_a[id].z]))
	for id in src_b:
		src.append_array(PackedInt64Array([1, id, src_b[id].x, src_b[id].y, src_b[id].z]))
	for u in src_c:                     # lane world-fog: army unit rows (type 2)
		src.append_array(PackedInt64Array([2, u, src_c[u].x, src_c[u].y, src_c[u].z]))
	for id in src_k:                    # v0.21: courier ids (type 3)
		src.append_array(PackedInt64Array([3, id, src_k[id].x, src_k[id].y, src_k[id].z]))
	var wps: Array = []
	for w in waypoints:
		wps.append(w.duplicate())
	var out := {"v": 1, "cell": CELL, "full": _b64_32(full), "part_k": _b64_32(pk), "part_m": _b64(pm), "seen": _b64(s), "src": _b64(src),
		"counts": [_b_count, _a_count, _next_seen], "waypoints": wps, "wp_next": wp_next, "ko_auto": ko_auto}
	if not civ_seen.is_empty():           # lane worldview2 (optional key)
		var cs: Array = []
		var ids := civ_seen.keys()
		ids.sort()
		for sid in ids:
			cs.append([int(sid)] + (civ_seen[sid] as Array))
		out["civ_seen"] = cs
	return out

## Fill from a sim dict (after the colony, creatures and hero are loaded). Saves without "explore" (older saves):
## the old chunk list ("explored", 1B..L1a: 5x5 chunks round the hero's path) stays explored, plus
## OLD_SAVE_COLONY_REVEAL tiles round the colony and what the hero, colonists and buildings see now; all of it
## remembered as the world is at load.
func load_dict(sim, d: Dictionary) -> void:
	var e = d.get("explore")
	if typeof(e) == TYPE_DICTIONARY and int(e.get("cell", CELL)) == CELL:
		for ck in _unb64_32(String(e.get("full", ""))):
			masks[ck] = -1
		var pk := _unb64_32(String(e.get("part_k", "")))
		var pm := _unb64(String(e.get("part_m", "")))
		for i in mini(pk.size(), pm.size()):
			masks[pk[i]] = pm[i]
		var s := _unb64(String(e.get("seen", "")))
		for i in range(0, s.size() - 1, 2):
			var ck := _chunk_of_tile(s[i])
			if not seen.has(ck):
				seen[ck] = {}
			seen[ck][s[i]] = int(s[i + 1])
		var src := _unb64(String(e.get("src", "")))
		if src.size() >= 3:
			hero_src = Vector3i(src[0], src[1], src[2])
			_move(Vector3i(-1, -1, 0), hero_src)
			for i in range(3, src.size() - 4, 5):
				var c := Vector3i(src[i + 2], src[i + 3], src[i + 4])
				if src[i] == 0:
					src_a[src[i + 1]] = c
				elif src[i] == 3:
					src_k[src[i + 1]] = c
				elif src[i] == 2:
					src_c[src[i + 1]] = c
					_amove(Vector3i(-1, -1, 0), c)
					_amir = false
					continue
				else:
					src_b[src[i + 1]] = c
				_move(Vector3i(-1, -1, 0), c)
		var cn: Array = e.get("counts", [-1, -1, -1])
		if cn.size() >= 3:
			_b_count = int(cn[0]); _a_count = int(cn[1]); _next_seen = int(cn[2])
		_settle(sim.world)
		for w in e.get("waypoints", []):
			if typeof(w) != TYPE_DICTIONARY:
				continue
			waypoints.append({"id": int(w.get("id", 0)), "name": clean_name(String(w.get("name", "Waypoint"))),
				"color": posmod(int(w.get("color", 0)), WP_COLORS.size()), "x": posmod(int(w.get("x", 0)), Defs.WORLD_W),
				"y": clampi(int(w.get("y", 0)), 0, Defs.WORLD_H - 1), "hidden": bool(w.get("hidden", false)),
				"auto": String(w.get("auto", ""))})
		wp_next = maxi(int(e.get("wp_next", 1)), 1)
		ko_auto = bool(e.get("ko_auto", true))     # lane qol-wp: older saves = death waypoints on
		for w in waypoints:
			wp_next = maxi(wp_next, int(w.id) + 1)
		for r in e.get("civ_seen", []):      # lane worldview2 (optional key; older saves: nothing remembered)
			if typeof(r) == TYPE_ARRAY and (r as Array).size() >= 8:
				civ_seen[int(r[0])] = [clampi(int(r[1]), 0, 3), bool(r[2]), int(r[3]), String(r[4]), String(r[5]),
					String(r[6]), int(r[7])]
		version += 1
		return
	# Older save: no exploration data.
	for k in d.get("explored", []):
		masks[int(k)] = -1
	reveal_now(sim)
	var home: Vector2i = sim.colony.home if sim.colony != null else sim.hero_tile()
	reveal_disc(sim.world, home.x, home.y, OLD_SAVE_COLONY_REVEAL)
	for ck in masks:
		_remember(sim.world, ck, _mask(masks[ck]) & ~int(live.get(ck, 0)))
		fog_dirty[ck] = true
	version += 1
