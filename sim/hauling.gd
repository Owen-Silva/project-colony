extends RefCounted
## Hauling: big things lie on the ground until someone carries them to storage (lane hauling, 2026-12-05;
## DESIGN "Hauling (real carrying)": "when it falls down you then have to carry or transport it to storage").
## Pure sim state + rules (no nodes, Input or wall-clock). The colony owns one (`colony.ground`, also `sim.ground`).
##
## What lands on the ground: a felled tree = a TRUNK (cut into logs with a few more hits: BUCK_TICKS for a
## colonist, HERO_BUCK_TICKS by hand), logs, stone chunks (rock, boulders), iron ore and coal (mines). Light
## things (berries, crops, wool, cloth, flour, food) still go into the pack / the building as before.
## Who carries it:
##   - gatherer workers (woodcutter, quarry, mine) leave their output on the ground by the tree / rock / mine and
##     haul their own piles to storage once OUTPUT_CAP units of theirs lie there (Colony._think_worker);
##   - idle colonists haul the nearest pile inside HAUL_RADIUS of the crate (Colony._think_idle, after sites,
##     building and building outputs; before feeding workshops) to the nearest storage, if storage has room;
##   - ordered people (work areas, "chop this") cut, buck, pick their yield up and carry it as before;
##   - the hero, holding a tree: fell -> buck -> pick the logs up into the pack (as many as fit) in one go.
## Heavy loads slow the carrier (WEIGHT per resource; colonists COL_SLOW_*, the hero's pack HERO_*). Hand carts
## (tech node "carts", sim/tech.gd) multiply what a colonist takes off the ground per trip (CART_PCT) and carry
## most of the weight (CART_WEIGHT_PCT). TRUCKS (economy / army stages, on roads): carry_cap() and carry_pct()
## are the only places a vehicle changes; give the agent a vehicle field and branch there.
##
## Storage is colony-wide (Colony.stock + capacity): "nearest storage with room" = Colony._nearest_storage while
## room_for(res) > 0 (v0.2.2 storage: in a jobs-on citizens town before the charter, a family's load goes to its own
## or rented store first when one is near). With no room, piles a Storage / Warehouse site still needs are carried
## straight to that site (v021-nostore: Colony.store_site_for / store_site_need); every other pile waits on the
## ground. With ports (v0.2.3), a pile far from storage may go to an outpost dock's buffer instead (start_haul,
## Transport.haul_target).
##
## State: piles per chunk (`chunks`: chunk key -> {tile key -> pile}), never one world-wide per-tile dict. A pile
## is an Array [kind, n, res, owner, dir, skip]: kind = a Defs.Res index (LOGS, STONE, COAL, IRON_ORE) or TRUNK;
## n units; res = units promised to haulers on their way; owner = the building whose workers made it (0 none);
## dir = 0..7 the way a trunk fell (E, SE, S, SW, W, NW, N, NE; 0 for other piles); skip = tick until which
## haulers ignore it (no path). One pile per tile, at most PILE_MAX units; drops spill to the nearest free tile.
## Derived indexes (rebuilt on load): `open` (chunk -> piles with unpromised units: the haul queue, so finding
## a job reads only chunks that hold work) and `by_owner` (building id -> its piles).
## Saved as the optional "ground" key of Sim.to_dict (no save version bump; older saves load with nothing on the
## ground); hashed (Sim.state_array) only when not empty. Decisions never depend on Dictionary order: ties go
## to the lower tile key, so a loaded game picks exactly what the running one would.

const Defs = preload("res://sim/defs.gd")
const R = Defs.Res
const T = Defs.Terrain
const Cargo = preload("res://sim/transport/cargo.gd")   # v0.2.3 transport: buf_room (outpost dock hauls)
const Outp = preload("res://sim/outposts.gd")   # v0.2.3 outposts (lane out-colony): piles in a claim go to its store

const TRUNK := 100                       # pile kind of a felled tree not yet cut into logs (not a resource)
const GROUND_RES := [R.LOGS, R.STONE, R.COAL, R.IRON_ORE]   # what lands on the ground instead of the pack
# pile fields
const K := 0
const N := 1
const RS := 2
const OWN := 3
const DIR := 4
const SKIP := 5
const DIRS := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1),
	Vector2i(0, -1), Vector2i(1, -1)]

# --- Tunables (BALANCE: hauling lane; tests/test_hauling.gd + tools/haul_measure.gd) -------------------------
const PILE_MAX := 15                     # units on one tile; more spills to the nearest free tile
const DROP_RINGS := 4                    # how far a drop looks for room (tiles)
## Weight per unit, Res order (0 = light: never slows anyone). logs stone food planks wheat flour bread wool
## cloth meat cut_stone coal iron_ore iron parts; v0.2.1 saltpeter steel oil fuel gunpowder explosive engine (bulk: 1)
## v0.2.4 LV-B: bricks concrete glass electronics space alloy (brick and concrete as heavy as stone).
const WEIGHT := [3, 3, 0, 2, 0, 0, 0, 0, 0, 0, 3, 2, 4, 4, 2, 1, 1, 1, 1, 1, 1, 1, 3, 3, 2, 1, 2]
## Felling + cutting keep the old effort per tree: a colonist fells in GATHER ticks - BUCK_TICKS, then bucks; the
## hero's fell + buck + pick-up = Defs.HERO_WORK_TICKS (rock: mine + pick-up), so hand income is unchanged.
const BUCK_TICKS := 60                   # a colonist cuts a trunk into logs (2 s of the tree's 4 s, x productivity and tools)
const HERO_BUCK_TICKS := 30              # the hero by hand: a few hits (1 s of the 2.5 s, x tools)
const HERO_PICKUP_TICKS := 9             # the hero picks a pile up (0.3 s)
const COL_SLOW_PER_W := 100              # colonists: hundredths of a % slower per weight unit carried (5 logs = 15 %)
const COL_SLOW_MAX := 40                 # ... at most this % slower
const HERO_LOAD_FREE := 30               # the hero carries this much weight without slowing (10 logs)
const HERO_SLOW_PER_W := 25              # ... then hundredths of a % per unit (a full pack of logs: 22 %)
const HERO_SLOW_MAX := 35
const CART_PCT := 300                    # hand carts: x3 per trip off the ground (Tech EFFECT_PCT "carts")
const CART_WEIGHT_PCT := 35              # ... and the carrier feels this % of the load's weight
const HAUL_RADIUS := Defs.COLONY_RADIUS  # idle colonists haul piles this close to the crate
const GRAB_RADIUS := 3                   # a hauler with room tops up from same-kind piles this close
const GRAB_MAX := 3                      # piles per trip
const SKIP_TICKS := 1800                 # a pile nobody can reach is ignored for a minute
const REGROW_DELAY := 1800               # a stump under a pile waits before the tree grows back

var chunks := {}      # chunk key -> {tile key -> pile}
var open := {}        # derived: chunk key -> {tile key -> true}, piles with unpromised units
var by_owner := {}    # derived: building id -> {tile key -> true}
var piles := 0
var units := 0
var version := 0      # view only (not saved or hashed): bumped on every change
var dirty := {}       # view only: chunk keys changed since game/ground_items_layer.gd last drained them

# --- Reading ---------------------------------------------------------------------------------------------

static func ckey(tk: int) -> int:
	var n := Defs.CHUNK_SIZE
	return ((tk / Defs.WORLD_W) / n) * Defs.WORLD_WIDTH_CHUNKS + (tk % Defs.WORLD_W) / n

static func is_ground_res(r: int) -> bool:
	return GROUND_RES.has(r)

## The resource a pile turns into (a trunk = logs).
static func res_of(kind: int) -> int:
	return R.LOGS if kind == TRUNK else kind

static func weight(r: int) -> int:
	return int(WEIGHT[r]) if r >= 0 and r < WEIGHT.size() else 0

func is_empty() -> bool:
	return piles == 0

func pile_count() -> int:
	return piles

func unit_count() -> int:
	return units

## The pile on a tile (Array, see the header) or null.
func get_pile(tk: int):
	var ch = chunks.get(ckey(tk))
	return null if ch == null else ch.get(tk)

func pile_at(x: int, y: int):
	return get_pile(Defs.tkey(x, y))

func has_pile(tk: int) -> bool:
	return get_pile(tk) != null

## Units nobody has promised to carry yet.
func free_units(tk: int) -> int:
	var p = get_pile(tk)
	return 0 if p == null else int(p[N]) - int(p[RS])

## Piles in one chunk (tile key -> pile; do not modify). The view draws per chunk.
func piles_in_chunk(ck: int) -> Dictionary:
	return chunks.get(ck, {})

## View: chunk keys that changed since the last call.
func drain_dirty() -> Array:
	var out := dirty.keys()
	dirty.clear()
	return out

## Units of a building's piles nobody has promised to carry (its "output" lying on the ground).
## rock-idle: `now` = the tick: without piles a hauler found no way to a short while ago (SKIP).
func owned_free(bid: int, now: int = 1 << 60) -> int:
	var n := 0
	for tk in by_owner.get(bid, {}):
		if int(get_pile(tk)[SKIP]) <= now:
			n += free_units(tk)
	return n

# --- Changing ----------------------------------------------------------------------------------------------

func _put(tk: int, p: Array) -> void:
	var ck := ckey(tk)
	if not chunks.has(ck):
		chunks[ck] = {}
	chunks[ck][tk] = p
	piles += 1
	if int(p[OWN]) != 0:
		var o: int = p[OWN]
		if not by_owner.has(o):
			by_owner[o] = {}
		by_owner[o][tk] = true
	_touch(tk, p)

func _remove(tk: int) -> void:
	var ck := ckey(tk)
	var ch = chunks.get(ck)
	if ch == null or not ch.has(tk):
		return
	var p: Array = ch[tk]
	units -= int(p[N])
	piles -= 1
	ch.erase(tk)
	if ch.is_empty():
		chunks.erase(ck)
	var o: int = p[OWN]
	if o != 0 and by_owner.has(o):
		by_owner[o].erase(tk)
		if by_owner[o].is_empty():
			by_owner.erase(o)
	var oc = open.get(ck)
	if oc != null:
		oc.erase(tk)
		if oc.is_empty():
			open.erase(ck)
	_changed(ck)

## Keep the haul queue in step with a pile's free units.
func _touch(tk: int, p: Array) -> void:
	var ck := ckey(tk)
	if int(p[N]) - int(p[RS]) > 0:
		if not open.has(ck):
			open[ck] = {}
		open[ck][tk] = true
	elif open.has(ck):
		open[ck].erase(tk)
		if open[ck].is_empty():
			open.erase(ck)
	_changed(ck)

func _changed(ck: int) -> void:
	version += 1
	dirty[ck] = true

## A tile a drop may use: passable, no building, nothing growing or standing there, and no other kind of pile.
func _can_drop(c, x: int, y: int, kind: int) -> bool:
	var tk := Defs.tkey(x, y)
	if not c.world.passable(x, y) or c.world.blocked.has(tk):
		return false
	var cur: int = c.world.tile(x, y)
	if Defs.GATHER.has(cur) or cur in [T.FARMLAND, T.CROP, T.RIPE, T.BUSH_PICKED]:
		return false
	var p = get_pile(tk)
	return p == null or (int(p[K]) == kind and int(p[N]) < PILE_MAX)

## Put n units of `kind` (a ground res or TRUNK) on the ground at `at`, or the nearest tiles with room (rings
## out to DROP_RINGS; past that, on `at` itself). A same-kind, same-owner pile with room takes them first.
## Returns the tile key of the first pile used.
func drop(c, kind: int, n: int, at: Vector2i, owner: int = 0, dir: int = 0) -> int:
	var first := -1
	var x0 := posmod(at.x, Defs.WORLD_W)
	for off: Vector2i in c._rings(DROP_RINGS):
		if n <= 0:
			break
		var x := posmod(x0 + off.x, Defs.WORLD_W)
		var y := at.y + off.y
		if not _can_drop(c, x, y, kind):
			continue
		var tk := Defs.tkey(x, y)
		var p = get_pile(tk)
		var put := mini(n, PILE_MAX) if p == null else mini(n, PILE_MAX - int(p[N]))
		if kind == TRUNK and p != null:
			continue                       # one trunk per tile
		if p == null:
			_put(tk, [kind, 0, 0, owner, dir, 0])
			p = get_pile(tk)
		p[N] = int(p[N]) + put
		units += put
		_touch(tk, p)
		n -= put
		if first < 0:
			first = tk
	if n > 0:                              # nowhere with room nearby: it all lands on the spot
		var tk := Defs.tkey(x0, at.y)
		var p = get_pile(tk)
		if p == null:
			_put(tk, [kind, 0, 0, owner, dir, 0])
			p = get_pile(tk)
		p[N] = int(p[N]) + n
		units += n
		_touch(tk, p)
		if first < 0:
			first = tk
	return first

## Remove up to n units from a pile (the caller settles reservations). Returns what came off.
func take(tk: int, n: int) -> int:
	var p = get_pile(tk)
	if p == null or n <= 0:
		return 0
	var got := mini(n, int(p[N]))
	p[N] = int(p[N]) - got
	if int(p[N]) <= 0:
		units -= got                       # _remove subtracts what is left (0)
		_remove(tk)
		return got
	units -= got
	_touch(tk, p)
	return got

func reserve(tk: int, n: int) -> void:
	var p = get_pile(tk)
	if p != null:
		p[RS] = int(p[RS]) + n
		_touch(tk, p)

func unreserve(tk: int, n: int) -> void:
	var p = get_pile(tk)
	if p != null:
		p[RS] = maxi(0, int(p[RS]) - n)
		_touch(tk, p)

## A trunk is cut into logs where it lies (reservations stay). False if there is no trunk.
func buck(tk: int) -> bool:
	var p = get_pile(tk)
	if p == null or int(p[K]) != TRUNK:
		return false
	p[K] = R.LOGS
	_touch(tk, p)
	return true

## A building is gone: its piles stay on the ground for anyone to haul.
func disown(bid: int) -> void:
	var own: Dictionary = by_owner.get(bid, {})
	for tk in own:
		var p = get_pile(tk)
		if p != null:
			p[OWN] = 0
	by_owner.erase(bid)

## A building now stands on these tiles: haulers headed for piles there give up, and the piles move to the
## nearest free ground (same kind, owner and fall direction).
func displace(c, keys: Array) -> void:
	var moved: Array = []
	for tk in keys:
		var p = get_pile(tk)
		if p != null:
			moved.append([tk, p])
	if moved.is_empty():
		return
	for a in c.agents:
		var t: Dictionary = a.task
		var on_pile: bool = t.has("g") and ((t.get("k", "") == "haul" and int(t.get("from", 0)) == -2) \
			or (t.get("k", "") == "gather" and t.get("s", "") == "buck"))   # hauling it / cutting the trunk
		if on_pile:
			for m in moved:
				if int(t.g) == int(m[0]):
					c._release(a)
					break
	for m in moved:                        # (re-dropped piles start with no promises: every holder was released)
		var p: Array = m[1]
		_remove(m[0])
		var n: int = p[N]
		drop(c, int(p[K]), n, Defs.key_tile(m[0]), int(p[OWN]), int(p[DIR]))

## Way a tree falls when chopped from `from`: straight away from the chopper (0..7, DIRS order).
static func fall_dir(from: Vector2i, tree: Vector2i) -> int:
	var dx := signi(Defs.wrap_dx(tree.x, from.x))
	var dy := signi(tree.y - from.y)
	if dx == 0 and dy == 0:
		dx = 1
	return DIRS.find(Vector2i(dx, dy))

# --- Carrying ----------------------------------------------------------------------------------------------

## How many units a colonist takes off the ground per trip (hand carts multiply it).
## TRUCKS: the economy / army stages add a vehicle on the agent and multiply here (roads only).
static func carry_cap(c, _a: Dictionary) -> int:
	return Defs.CARRY_MAX * c.tech.bonus_pct("carts") / 100

static func has_carts(c) -> bool:
	return c.tech.bonus_pct("carts") > 100

## Walking speed % of a colonist carrying its load (100 = unslowed). A cart takes most of the weight.
static func carry_pct(a: Dictionary) -> int:
	var r: int = a.carry
	if r < 0:
		return 100
	var w := weight(r) * int(a.amt)
	if w <= 0:
		return 100
	var t: Dictionary = a.task
	if t.get("cart", false):
		w = w * CART_WEIGHT_PCT / 100
	return 100 - mini(COL_SLOW_MAX, w * COL_SLOW_PER_W / 100)

## Walking speed % of the hero with this pack (res id -> n).
static func hero_pct(pack: Dictionary) -> int:
	var w := 0
	for k in pack:
		w += weight(Defs.res_index(k)) * int(pack[k])
	w -= HERO_LOAD_FREE
	if w <= 0:
		return 100
	return 100 - mini(HERO_SLOW_MAX, w * HERO_SLOW_PER_W / 100)

# --- Haul jobs ---------------------------------------------------------------------------------------------

## The nearest pile a colonist could haul now: units nobody has promised, storage room for them, not marked
## unreachable. owner > 0: only that building's piles (its workers); else any pile within HAUL_RADIUS of the
## crate. Reads only chunks that hold open piles (the haul queue), never the whole ground. -1 = none.
func find_haul(c, a: Dictionary, owner: int = 0) -> int:
	if open.is_empty():
		return -1
	var need := 0                          # lane v021-nostore: 0 = any pile (to storage)
	if c.room_for(R.LOGS) <= 0:            # every ground res is non-food: one room check
		need = c.store_site_need(a)        # no room: only piles a Storage / Warehouse site still needs
		if need == 0:
			return -1
	var at := Vector2i(int(a.x) / Defs.SUB, int(a.y) / Defs.SUB)
	var best := -1
	var best_d := 1 << 30
	if owner > 0:
		for tk in by_owner.get(owner, {}):
			var d := _haul_d(c, tk, at, false, need)
			if d < best_d or (d == best_d and d < (1 << 30) and tk < best):
				best_d = d
				best = tk
		return best
	var home: Vector2i = c.home
	var rch := HAUL_RADIUS / Defs.CHUNK_SIZE + 1
	var hcx := home.x / Defs.CHUNK_SIZE
	var hcy := home.y / Defs.CHUNK_SIZE
	for ck in open:
		var cy: int = ck / Defs.WORLD_WIDTH_CHUNKS
		var cx: int = ck % Defs.WORLD_WIDTH_CHUNKS
		var dcx := absi(posmod(cx - hcx + Defs.WORLD_WIDTH_CHUNKS / 2, Defs.WORLD_WIDTH_CHUNKS) - Defs.WORLD_WIDTH_CHUNKS / 2)
		if dcx > rch or absi(cy - hcy) > rch:
			continue                       # a whole chunk out of range (piles the hero left far away)
		for tk in open[ck]:
			var d := _haul_d(c, tk, at, true, need)
			if d < best_d or (d == best_d and d < (1 << 30) and tk < best):
				best_d = d
				best = tk
	return best

func _haul_d(c, tk: int, at: Vector2i, ranged: bool, need: int = 0) -> int:
	var p = get_pile(tk)
	if p == null or int(p[N]) - int(p[RS]) <= 0 or int(p[SKIP]) > c.tick:
		return 1 << 30
	if need != 0 and ((need >> res_of(int(p[K]))) & 1) == 0:
		return 1 << 30                     # lane v021-nostore: no store site wants this good
	var pos := Defs.key_tile(tk)
	if ranged and Defs.tile_dist(pos, c.home) > HAUL_RADIUS:
		return 1 << 30
	return Defs.tile_dist(pos, at)

## Units of resource r lying on the ground (every pile; for tests and panels, not per tick).
func count_res(r: int) -> int:
	var n := 0
	for ck in chunks:
		for tk in chunks[ck]:
			var p: Array = chunks[ck][tk]
			if res_of(int(p[K])) == r:
				n += int(p[N])
	return n

## Give colonist `a` the job of hauling pile `tk` to storage: a trunk is cut into logs there first. Promises
## the units on the pile and the storage room (storage_incoming), like every other haul. False if nothing fits.
## Lane v021-nostore: with no storage room, to a Storage / Warehouse site that still needs the good instead
## (Colony.store_site_for; promised on the site's `incoming`, delivered by _deliver like any site haul).
func start_haul(c, a: Dictionary, tk: int) -> bool:
	var p = get_pile(tk)
	if p == null:
		return false
	var r := res_of(int(p[K]))
	var free := int(p[N]) - int(p[RS])
	var room: int = c.room_for(r)
	var site = null
	var port := 0
	# v0.2.3 outposts (lane out-colony, design rule 4): a pile inside an own claim goes to that outpost's store
	# (porters carry it home); with the store full it stays on the ground. No outposts = old path untouched.
	if c.op_count() > 0:
		var op: int = c.claim_op_at(Defs.key_tile(tk))
		if op > 0:
			return _start_haul_op(c, a, tk, p, r, free, op)
	var ph = c.port_host
	if ph != null and ph.transport != null and not ph.transport.ports.is_empty():
		# v0.2.3 transport (API.md 6, outpost model): a pile far from storage (or with none reachable) goes to an
		# outpost dock's buffer when a live line carries it away; it is in stock only once a vessel delivers it.
		var pt := Defs.key_tile(tk)
		port = ph.transport.haul_target(ph, int(c.pid), pt, r, c.store_dist(pt))
		if port != 0:
			var pr: Dictionary = ph.transport.port(port)
			var bb = c.building(int(pr.get("bid", 0)))
			room = Cargo.buf_room(pr) if bb != null and bb.done else 0
			if room <= 0:
				port = 0
				room = c.room_for(r)
	if port == 0 and room <= 0:
		site = c.store_site_for(a, r)
		if site == null:
			return false
		room = c.site_short(site, r)
	var n := mini(carry_cap(c, a), mini(free, room))
	if n <= 0:
		return false
	var rs := n
	var t := {"k": "haul", "s": "src", "from": -2, "g": tk, "to": 0 if site == null else int(site.id), "r": r, "n": n, "rs": n}
	if port != 0:
		t.to = int(ph.transport.port(port).bid)
		t.port = port
	if int(p[K]) == TRUNK:
		if int(p[RS]) > 0:
			return false                   # someone is already cutting it
		rs = int(p[N])                     # the whole trunk is ours to cut
		t.rs = rs
		t.buck = true
	if has_carts(c):
		t.cart = true
	reserve(tk, rs)
	if port != 0:
		pass                               # v0.2.3: an outpost buffer holds no reservation (buffer_add caps it)
	elif site == null:
		c.storage_incoming += n
	else:
		site.incoming[r] += n
	a.task = t
	return true

## v0.2.3 outposts: start_haul for a pile inside claim `op`: to the outpost store (task key "ost"; no reservation
## on the store, Outposts.store_add caps it on delivery). False if the store is full or nothing fits.
func _start_haul_op(c, a: Dictionary, tk: int, p, r: int, free: int, op: int) -> bool:
	var room: int = Outp.store_room(c, op)
	var n := mini(carry_cap(c, a), mini(free, room))
	if n <= 0:
		return false
	var rs := n
	var t := {"k": "haul", "s": "src", "from": -2, "g": tk, "to": op, "r": r, "n": n, "rs": n, "ost": op}
	if int(p[K]) == TRUNK:
		if int(p[RS]) > 0:
			return false
		rs = int(p[N])
		t.rs = rs
		t.buck = true
	if has_carts(c):
		t.cart = true
	reserve(tk, rs)
	a.task = t
	return true

## Arrived at the pile (task leg "src" from -2): pick up what was promised, then top up from same-kind piles
## within GRAB_RADIUS (up to GRAB_MAX piles a trip), then head for storage ("dst").
func pickup(c, a: Dictionary) -> void:
	var t: Dictionary = a.task
	var tk: int = t.g
	var want: int = t.rs
	var room := int(t.n) - int(a.amt)       # what storage was promised for this trip, minus what is in hand
	var p = get_pile(tk)
	var got := 0
	unreserve(tk, want)
	t.rs = 0
	if p != null and res_of(int(p[K])) == int(t.r) and int(p[K]) != TRUNK:
		if c.cit != null:
			a.co = credit_of(c, p)         # citizens: the pile's building owner gets the credit in storage
			a.cl = 0                       # (lane cit1b) a pile is new goods: levy due in storage
		got = take(tk, mini(room, int(p[N])))
	if got < room:
		c._unreserve_dest(t, room - got)   # storage_incoming, or (lane v021-nostore) the store site's incoming
	if got > 0:
		a.carry = t.r
		a.amt = int(a.amt) + got
	t.n = int(a.amt)
	var cap := carry_cap(c, a)
	if int(a.amt) < cap and int(t.get("grab", 0)) < GRAB_MAX - 1 and int(a.amt) > 0 and int(t.to) == 0:   # v021-nostore: a site trip takes what it promised
		var nk := _near_same(c, tk, int(t.r), int(a.get("co", 0)) if c.cit != null else -1)
		if nk >= 0:
			var extra := mini(cap - int(a.amt), mini(free_units(nk), c.room_for(int(t.r))))
			if extra > 0:
				reserve(nk, extra)
				c.storage_incoming += extra
				t.g = nk
				t.rs = extra
				t.n = int(a.amt) + extra
				t.grab = int(t.get("grab", 0)) + 1
				return                     # stay on "src": _go walks to the next pile
	if int(a.amt) <= 0:
		a.carry = -1
		a.amt = 0
		c._end(a)
		return
	t.from = -1                            # source settled
	t.s = "dst"

## Nearest same-resource pile (not a trunk) with free units within GRAB_RADIUS of tile key `tk`. -1 = none.
func _near_same(c, tk: int, r: int, co: int = -1) -> int:
	var at := Defs.key_tile(tk)
	var best := -1
	var best_d := 1 << 30
	for off: Vector2i in c._rings(GRAB_RADIUS):
		var k := Defs.tkey(at.x + off.x, at.y + off.y)
		if k == tk:
			continue
		var p = get_pile(k)
		if p == null or int(p[K]) != r or int(p[N]) - int(p[RS]) <= 0 or int(p[SKIP]) > c.tick:
			continue
		if co >= 0 and credit_of(c, p) != co:
			continue                       # citizens: one owner per load
		var d := maxi(absi(off.x), absi(off.y))
		if d < best_d:
			best = k
			best_d = d
		elif d > best_d:
			break                          # rings are nearest first
	return best

## Citizens (lane cit1): who is credited when this pile reaches storage: its building's owner (0 = public).
static func credit_of(c, p: Array) -> int:
	var o := int(p[OWN])
	if o == 0:
		return 0
	var b = c.building(o)
	return int(b.get("own", 0)) if b != null else 0

## A haul whose pile has no path: haulers ignore it for SKIP_TICKS.
func mark_skip(c, tk: int) -> void:
	var p = get_pile(tk)
	if p != null:
		p[SKIP] = c.tick + SKIP_TICKS

# --- Saves -------------------------------------------------------------------------------------------------

## [[x, y, kind, n, res, owner, dir, skip], ...] sorted by tile key.
func to_dict() -> Array:
	var keys: Array = []
	for ck in chunks:
		for tk in chunks[ck]:
			keys.append(tk)
	keys.sort()
	var out: Array = []
	for tk in keys:
		var p: Array = get_pile(tk)
		var pos := Defs.key_tile(tk)
		out.append([pos.x, pos.y, int(p[K]), int(p[N]), int(p[RS]), int(p[OWN]), int(p[DIR]), int(p[SKIP])])
	return out

func from_dict(d) -> void:
	chunks.clear()
	open.clear()
	by_owner.clear()
	piles = 0
	units = 0
	if not (d is Array):
		return
	for e in d:
		if not (e is Array) or e.size() < 4:
			continue
		var n := int(e[3])
		if n <= 0:
			continue
		var tk := Defs.tkey(int(e[0]), int(e[1]))
		_put(tk, [int(e[2]), n, int(e[4]) if e.size() > 4 else 0, int(e[5]) if e.size() > 5 else 0,
			int(e[6]) if e.size() > 6 else 0, int(e[7]) if e.size() > 7 else 0])
		units += n
	dirty.clear()
	for ck in chunks:
		dirty[ck] = true

func canonical() -> String:
	return JSON.stringify(to_dict())
