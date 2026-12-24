class_name Outposts
extends RefCounted
## v0.2.3 outposts (lane out-core; design: research/outposts-design.md rules 1-10, API CONTRACT).
##
## The claims are DERIVED from the outpost building rows (blueprints included): no new saved state. Each colony keeps
## a cache `col.ocl` (PackedInt32Array, stride STRIDE: centre x, centre y, radius, building id; id order) that is never
## hashed or saved; `col.ocl_ok` false means "rebuild on the next query". The colony hooks drop it on place, complete,
## cancel / remove and load. Lookups (claim_owner, land_owner, outpost_at) walk the cache: O(claims), no allocation.
##
## The store is an optional `ostore` key on the outpost's row ({good:int -> amount:int}, keys in ascending order,
## no zero entries, removed when empty), so worlds without outposts hash and save exactly as before.
##
## Reach (rule 2), checked once at placement: the site is fine when colonists can walk to it from the crate (the
## home test, Colony._cut_off). Otherwise an outpost may still go on a COAST: a water tile in the ring of tiles round
## its footprint (12 tiles for 2x2; a ship can reach it). A building in a claim whose outpost is itself not
## land-connected (an island outpost) is accepted the same way. Cheap: the memoised _cut_off plus a 12-tile ring.

const Defs = preload("res://sim/defs.gd")

const KIND := "outpost"
const STRIDE := 4               # cache stride: cx, cy, r, bid

const ALLOWED := {               # rule 4: gatherers, ports, roads and bridges
	"woodcutter": true, "quarry": true, "forager": true, "farm": true, "mine": true, "well": true,
	"dock": true, "harbour": true, "airport": true, "road": true,
	"bridge_wood": true, "bridge_stone": true, "bridge_steel": true,
}

const E_TOO_FAR := "too far from the colony"
const E_HELD := "soldiers of a civilization hold that outpost; win it back first"   # war-l5
const E_KIND := "only gatherers, ports and roads can go on an outpost's land"
const E_UNEXPLORED := "not explored yet"
const E_HOME := "an outpost goes outside your home land"
const E_OVERLAP_OTHER := "its land would overlap another colony's land"
const E_OVERLAP_OWN := "its land would overlap your other outpost's land"
const E_REACH := "colonists can't reach it (no land path, and not on a coast)"

# --- Cache ---------------------------------------------------------------------------------------------------------

## The colony's claim cache, rebuilt (one pass over its buildings, id order) when the hooks dropped it.
static func _cache(col) -> PackedInt32Array:
	if not col.ocl_ok:
		var a := PackedInt32Array()
		for b in col.buildings:
			if String(b.kind) == KIND:
				a.append(posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W))
				a.append(int(b.y) + int(b.h) / 2)
				a.append(Defs.OUTPOST_R)
				a.append(int(b.id))
		col.ocl = a
		col.ocl_ok = true
	return col.ocl

## Index (into the cache) of the claim holding t, else -1.
static func _hit(a: PackedInt32Array, t: Vector2i) -> int:
	var i := 0
	var n := a.size()
	while i < n:
		var dx := Defs.wrap_dx(t.x, a[i])
		var dy := t.y - a[i + 1]
		if dx * dx + dy * dy <= a[i + 2] * a[i + 2]:
			return i
		i += STRIDE
	return -1

static func _entry(col, a: PackedInt32Array, i: int) -> Dictionary:
	var b = col.building(a[i + 3])
	return {"pid": int(col.pid), "bid": a[i + 3], "c": Vector2i(a[i], a[i + 1]), "r": a[i + 2],
		"done": b != null and bool(b.done) and not b.has("held")}

static func _home_hit(col, t: Vector2i) -> bool:
	return Defs.tile_dist(Vector2i(posmod(t.x, Defs.WORLD_W), t.y), col.home) <= Defs.COLONY_RADIUS

# --- Contract -------------------------------------------------------------------------------------------------------

## All claims, pid order then building id order; includes blueprints. Entry: {pid, bid, c: Vector2i, r, done}.
static func claims(sim) -> Array:
	var out: Array = []
	for p in sim.players:
		if p.colony != null:
			out.append_array(claims_of(p.colony))
	return out

## The same entries for one colony (its pid).
static func claims_of(col) -> Array:
	var out: Array = []
	var a := _cache(col)
	var i := 0
	while i < a.size():
		out.append(_entry(col, a, i))
		i += STRIDE
	return out

## pid whose claim holds t, else -1.
static func claim_owner(sim, t: Vector2i) -> int:
	for p in sim.players:
		if p.colony != null and _hit(_cache(p.colony), t) >= 0:
			return int(p.pid)
	return -1

## bid of THIS colony's outpost whose claim holds t, else -1.
static func outpost_at(col, t: Vector2i) -> int:
	var a := _cache(col)
	var i := _hit(a, t)
	return -1 if i < 0 else a[i + 3]

## Home square OR claim; replaces Sim.land_owner's body. Home squares first (pid order), then claims (pid order), so
## a world without outposts answers exactly as before.
static func land_owner(sim, t: Vector2i) -> int:
	var w := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	for p in sim.players:
		if p.colony != null and Defs.tile_dist(w, p.colony.home) <= Defs.COLONY_RADIUS:
			return int(p.pid)
	return claim_owner(sim, w)

## Rule 4: kinds that may stand in an own claim.
static func allowed_in_claim(kind: String) -> bool:
	return ALLOWED.has(kind)

## Rules 1-3 for placing the outpost itself with its top-left at (x, y); "" = ok. sim may be null (a bare colony in
## tests): then only the colony's own checks run (lock, home, own claims, cap). Reach is checked after the colony's
## terrain checks (Colony.placement_error -> site_reach_error). Order: lock, explored, home, other land / AI civ,
## overlap with other players' land, overlap with own claims, cap. `locked` false: whatever the research says (stone-dry).
static func outpost_error(sim, col, x: int, y: int, locked := true) -> String:
	var d: Dictionary = Defs.bdef(KIND)
	var lock := String(d.tech)
	if locked and not col.tech.unlocked(lock):
		return "locked: research %s first" % col.tech.name_of(lock)
	var s: Vector2i = d.size
	var ex = null
	if sim != null:
		var me = sim.player(int(col.pid))
		ex = me.explore if me != null else null
	for oy in s.y:
		for ox in s.x:
			var t := Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
			if ex != null and not ex.is_explored(t.x, t.y):
				return E_UNEXPLORED
			if _home_hit(col, t):
				return E_HOME
			if sim != null:
				var lo := land_owner(sim, t)
				if lo >= 0 and lo != int(col.pid):
					var civ := String(sim.player(lo).civ)
					return ("that land belongs to the %s" % civ) if civ != "" else "that land belongs to another colony"
				if sim.civs != null and sim.civs.owner_at(t.x, t.y) >= 0:
					return "belongs to %s" % sim.civs.civ_name(sim.civs.owner_at(t.x, t.y))
	var c := Vector2i(posmod(x + s.x / 2, Defs.WORLD_W), y + s.y / 2)
	var r := Defs.OUTPOST_R
	if sim != null:
		for p in sim.players:
			if p.colony == null or int(p.pid) == int(col.pid):
				continue
			if _circle_square(c, r, p.colony.home, Defs.COLONY_RADIUS) or _circle_claims(c, r, _cache(p.colony)):
				return E_OVERLAP_OTHER
	var own := _cache(col)
	if _circle_claims(c, r, own):
		return E_OVERLAP_OWN
	if at_cap(col):
		return "the colony already has %d outposts (the most for now)" % (Defs.OUTPOST_MAX + int(col.tech.era()))
	return ""

## The colony has as many outposts (blueprints too) as it may have now.
static func at_cap(col) -> bool:
	return _cache(col).size() / STRIDE >= Defs.OUTPOST_MAX + int(col.tech.era())

## An outpost with its centre at c would overlap one of the colony's own.
static func near_own(col, c: Vector2i) -> bool:
	return _circle_claims(c, Defs.OUTPOST_R, _cache(col))

## The outpost's store {good_id -> amount} (a copy: read only; empty when none yet). Use store_add / store_take.
static func store_of(col, bid: int) -> Dictionary:
	var b = _op(col, bid)
	if b == null or not b.has("ostore"):
		return {}
	return (b.ostore as Dictionary).duplicate()

## Room left (OUTPOST_STORE - total); 0 for a blueprint or an unknown id.
static func store_room(col, bid: int) -> int:
	var b = _op(col, bid)
	if b == null or not bool(b.done):
		return 0
	return maxi(0, Defs.OUTPOST_STORE - _total(b))

## Puts up to n of good in the store; returns the amount accepted.
static func store_add(col, bid: int, good: int, n: int) -> int:
	if n <= 0 or good < 0 or good >= Defs.RES_COUNT:
		return 0
	var k := mini(n, store_room(col, bid))
	if k <= 0:
		return 0
	var b: Dictionary = _op(col, bid)
	var st: Dictionary = b.get("ostore", {})
	if st.has(good):
		st[good] = int(st[good]) + k
	else:
		st[good] = k
		var keys := st.keys()
		keys.sort()
		var sorted := {}
		for g in keys:
			sorted[g] = st[g]
		st = sorted
	b["ostore"] = st
	return k

## Takes up to n of good out of the store; returns the amount taken.
static func store_take(col, bid: int, good: int, n: int) -> int:
	var b = _op(col, bid)
	if n <= 0 or b == null or not b.has("ostore"):
		return 0
	var st: Dictionary = b.ostore
	var have := int(st.get(good, 0))
	var k := mini(n, have)
	if k <= 0:
		return 0
	if k == have:
		st.erase(good)
		if st.is_empty():
			b.erase("ostore")
	else:
		st[good] = have - k
	return k

# --- Extra hooks (not in the contract table; colony.gd / sim.gd call these) ----------------------------------------

## Colony.placement_error, per footprint tile OUTSIDE the home square (non-outpost kinds): "" when (tx, ty) is in an
## own claim and the kind may stand there.
static func claim_tile_error(col, kind: String, tx: int, ty: int) -> String:
	if outpost_at(col, Vector2i(posmod(tx, Defs.WORLD_W), ty)) < 0:
		return E_TOO_FAR
	if not allowed_in_claim(kind):
		return E_KIND
	var ob = col.building(outpost_at(col, Vector2i(posmod(tx, Defs.WORLD_W), ty)))
	if ob != null and ob.has("held"):
		return E_HELD
	return ""

## Colony.placement_error for a site outside the home square (in a claim, or the outpost itself): the reach test that
## replaces the home rule (see the file header).
static func site_reach_error(col, kind: String, x: int, y: int, s: Vector2i) -> String:
	var wx := posmod(x, Defs.WORLD_W)
	if col._enclosed(wx, y, s):
		return "colonists can't reach it"
	if not col._cut_off(wx, y, s):
		return ""
	if kind == KIND:
		return "" if _coastal(col.world, wx, y, s) else E_REACH
	# A building in a claim: fine when the claim's outpost is itself off the land network (an island outpost).
	for oy in s.y:
		for ox in s.x:
			var ob = col.building(outpost_at(col, Vector2i(posmod(wx + ox, Defs.WORLD_W), y + oy)))
			if ob != null:
				var osz := Vector2i(int(ob.w), int(ob.h))
				return "" if col._cut_off(int(ob.x), int(ob.y), osz) else "colonists can't reach it"
	return "colonists can't reach it"

## Rule 8: why building b may not be removed / cancelled ("" = it may). An outpost stays while any other building
## of the colony has a footprint tile outside the home square inside its claim.
static func removal_error(col, b: Dictionary) -> String:
	if String(b.kind) != KIND:
		return ""
	if b.has("held"):
		return E_HELD
	var c := Vector2i(posmod(int(b.x) + int(b.w) / 2, Defs.WORLD_W), int(b.y) + int(b.h) / 2)
	var r := Defs.OUTPOST_R
	var n := 0
	for o in col.buildings:
		if o == b or String(o.kind) == KIND:
			continue
		var hit := false
		for oy in int(o.h):
			for ox in int(o.w):
				var t := Vector2i(posmod(int(o.x) + ox, Defs.WORLD_W), int(o.y) + oy)
				var dx := Defs.wrap_dx(t.x, c.x)
				var dy := t.y - c.y
				if dx * dx + dy * dy <= r * r and not _home_hit(col, t):
					hit = true
					break
			if hit:
				break
		if hit:
			n += 1
	if n == 0:
		return ""
	return "%d of your buildings stand on its land; remove them first" % n

## Colony hooks: an outpost row was added / completed / removed, or the colony loaded. Drop the claim cache.
static func on_change(col, b: Dictionary) -> void:
	col.ocl_ok = false

## The claim goes; the store's goods are lost (rule 8).
static func on_removed(col, b: Dictionary) -> void:
	col.ocl_ok = false
	var lost := _total(b)
	if lost > 0:
		col._event("Outpost removed: %d goods in its store were lost." % lost)

## After Colony.from_dict: JSON turned the store's int keys into strings; put them back (ascending), drop the cache.
static func on_loaded(col) -> void:
	col.ocl_ok = false
	for b in col.buildings:
		if String(b.kind) == KIND and b.has("ostore"):
			var src: Dictionary = b.ostore
			var keys: Array = []
			for k in src:
				keys.append(int(k))
			keys.sort()
			var st := {}
			for k in keys:
				var v = src.get(k, src.get(str(k), 0))
				if int(v) > 0:
					st[k] = int(v)
			if st.is_empty():
				b.erase("ostore")
			else:
				b["ostore"] = st

## Home square or an own claim.
static func in_land(col, t: Vector2i) -> bool:
	return _home_hit(col, t) or outpost_at(col, Vector2i(posmod(t.x, Defs.WORLD_W), t.y)) >= 0

# --- Helpers --------------------------------------------------------------------------------------------------------

## The outpost row whose store may be used: null for one that civ soldiers hold ("held" = civ id + 1, sim/civs/civ_siege.gd).
static func _op(col, bid: int):
	var b = col.building(bid)
	return b if b != null and String(b.kind) == KIND and not b.has("held") else null

static func _total(b: Dictionary) -> int:
	var n := 0
	var st = b.get("ostore")
	if st != null:
		for g in st:
			n += int(st[g])
	return n

## True when the circle (c, r) shares a tile with the Chebyshev square (h, half) (wrap-aware; exact on tiles).
static func _circle_square(c: Vector2i, r: int, h: Vector2i, half: int) -> bool:
	var ex := maxi(0, absi(Defs.wrap_dx(c.x, h.x)) - half)
	var ey := maxi(0, absi(c.y - h.y) - half)
	return ex * ex + ey * ey <= r * r

## True when the circle (c, r) overlaps any claim in the cache: centres no further apart than r + r2 (conservative:
## circles further apart can't share a tile; at exactly r + r2 they share the midpoint on an axis). Claims whose
## centres are further apart only touch, which is fine.
static func _circle_claims(c: Vector2i, r: int, a: PackedInt32Array) -> bool:
	var i := 0
	while i < a.size():
		var dx := Defs.wrap_dx(c.x, a[i])
		var dy := c.y - a[i + 1]
		var rr := r + a[i + 2]
		if dx * dx + dy * dy <= rr * rr:
			return true
		i += STRIDE
	return false

## A water tile in the ring round the footprint (rule 2: a ship can reach it).
static func _coastal(world, x: int, y: int, s: Vector2i) -> bool:
	for oy in range(-1, s.y + 1):
		for ox in range(-1, s.x + 1):
			if ox >= 0 and ox < s.x and oy >= 0 and oy < s.y:
				continue
			if world.tile(x + ox, y + oy) == Defs.Terrain.WATER:
				return true
	return false
