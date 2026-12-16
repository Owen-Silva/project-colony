extends RefCounted
## v0.2.2 transport (lane v022-tr-core, plan lane B): the vessel record and its analytic movement.
## A vessel is a plain Dictionary (saved as is by transport.gd). While it sails, its position is a pure function of
## (pts, t0, tpt, tick): leg i of the polyline takes len_i * tpt ticks, len_i = wrapped Chebyshev tiles. No pathing,
## no per-tick state, so a save / load mid-route puts it back exactly. Docked vessels hold pts = [berth].
## Integer helpers (cum_of, sub_of, tile_of) are for the sim; pos_of / heading_of (floats) are for views only.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

const ST_SLEEPING := 0
const ST_LOADING := 1
const ST_SAILING := 2
const ST_UNLOADING := 3
const ST_NAMES := ["sleeping", "loading", "sailing", "unloading"]
const FAR := 1 << 50            # "never" (exact as a JSON double)

## A new vessel docked at port `at` (berth tile `berth`).
static func make(id: int, pid: int, kind: int, line_id: int, at: int, berth: Vector2i, now: int) -> Dictionary:
	return {"id": id, "pid": pid, "kind": kind, "line": line_id, "home": at, "at": at, "to": 0,
		"st": ST_SLEEPING, "t0": now, "t1": FAR, "pts": [berth], "tpt": int(DT.vdef(kind).get("tpt", 10)),
		"hold": Defs.zeros(), "hero": 0, "wait": 0, "w0": now}

## Tiles of one leg: wrapped Chebyshev distance.
static func leg_len(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(Defs.wrap_dx(b.x, a.x)), absi(b.y - a.y))

static func route_len(pts: Array) -> int:
	var n := 0
	for i in range(1, pts.size()):
		n += leg_len(pts[i - 1], pts[i])
	return n

## Cumulative ticks at each waypoint (cum[0] = 0). PURE read (v0.2.3 lane v023-wire, for views): uses the "_cum" cache
## when the sim already made it, else computes, and never writes into the record. Same numbers as _cum_cached.
static func cum_of(v: Dictionary) -> PackedInt32Array:
	var c = v.get("_cum")
	if c != null:
		return c
	return _cum_make(v)

## Sim side: cum_of, cached on the record under "_cum" (derived; never saved or hashed; `forget` drops it).
static func _cum_cached(v: Dictionary) -> PackedInt32Array:
	var c = v.get("_cum")
	if c != null:
		return c
	var out := _cum_make(v)
	v["_cum"] = out
	return out

static func _cum_make(v: Dictionary) -> PackedInt32Array:
	var pts: Array = v.pts
	var tpt := int(v.tpt)
	var out := PackedInt32Array()
	out.resize(pts.size())
	var acc := 0
	for i in pts.size():
		if i > 0:
			acc += leg_len(pts[i - 1], pts[i]) * tpt
		out[i] = acc
	return out

## v0.2.3 (lane v023-wire, read helper for the view / UI lanes): people aboard. A hero aboard counts 1 (`hero` = pid + 1);
## an optional "people" count (passenger planes, not flown yet) adds to it. 0 for a cargo-only vessel.
static func riders(v: Dictionary) -> int:
	return (1 if int(v.get("hero", 0)) != 0 else 0) + maxi(0, int(v.get("people", 0)))

## Drop the derived cache (call after changing pts or tpt).
static func forget(v: Dictionary) -> void:
	v.erase("_cum")

## Ticks for the whole leg.
static func leg_ticks(v: Dictionary) -> int:
	var c := _cum_cached(v)
	return c[c.size() - 1] if c.size() > 0 else 0

## Load or unload time for `units`: LOAD_TICKS per LOAD_UNIT, rounded up.
static func load_ticks(units: int) -> int:
	if units <= 0:
		return 0
	return (units + DT.LOAD_UNIT - 1) / DT.LOAD_UNIT * DT.LOAD_TICKS

## Index of the segment the vessel is on at elapsed time dt (0 .. size-2); clamped.
static func _seg(c: PackedInt32Array, dt: int) -> int:
	var lo := 0
	var hi := c.size() - 2
	if hi < 0:
		return 0
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if c[mid] <= dt:
			lo = mid
		else:
			hi = mid - 1
	return lo

## Integer position in SUB units at an integer tick (x wrapped to [0, WORLD_W_SUB)); tile centres are at +SUB/2.
static func sub_of(v: Dictionary, tick: int) -> Vector2i:
	var pts: Array = v.pts
	if pts.is_empty():
		return Vector2i.ZERO
	var a: Vector2i = pts[0]
	if pts.size() == 1 or int(v.st) != ST_SAILING:
		var e: Vector2i = pts[pts.size() - 1]
		return Vector2i(posmod(e.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2, e.y * Defs.SUB + Defs.SUB / 2)
	var c := _cum_cached(v)
	var dt := clampi(tick - int(v.t0), 0, c[c.size() - 1])
	var i := _seg(c, dt)
	a = pts[i]
	var b: Vector2i = pts[i + 1]
	var den := c[i + 1] - c[i]
	var num := dt - c[i]
	var dx := Defs.wrap_dx(b.x, a.x) * Defs.SUB
	var dy := (b.y - a.y) * Defs.SUB
	var x := a.x * Defs.SUB + Defs.SUB / 2
	var y := a.y * Defs.SUB + Defs.SUB / 2
	if den > 0:
		x += dx * num / den
		y += dy * num / den
	return Vector2i(posmod(x, Defs.WORLD_W_SUB), y)

static func tile_of(v: Dictionary, tick: int) -> Vector2i:
	var s := sub_of(v, tick)
	return Vector2i(s.x / Defs.SUB, s.y / Defs.SUB)

## Index of the first waypoint the vessel has not yet reached at `tick` (1 .. size-1), for "finish to the next
## waypoint, then turn back".
static func next_wp(v: Dictionary, tick: int) -> int:
	var c := _cum_cached(v)
	if c.size() < 2:
		return 0
	var dt := clampi(tick - int(v.t0), 0, c[c.size() - 1])
	var i := _seg(c, dt)
	if c[i] == dt and i > 0:
		return i
	return i + 1

## View position in tiles (float; x wrapped to [0, WORLD_W)). Same path as sub_of, fractional ticks allowed.
static func pos_of(v: Dictionary, tick: float) -> Vector2:
	var pts: Array = v.pts
	if pts.is_empty():
		return Vector2.ZERO
	if pts.size() == 1 or int(v.st) != ST_SAILING:
		var e: Vector2i = pts[pts.size() - 1]
		return Vector2(float(posmod(e.x, Defs.WORLD_W)) + 0.5, float(e.y) + 0.5)
	var c := cum_of(v)
	var dt := clampf(tick - float(v.t0), 0.0, float(c[c.size() - 1]))
	var i := _seg(c, int(floor(dt)))
	var a: Vector2i = pts[i]
	var b: Vector2i = pts[i + 1]
	var den := float(c[i + 1] - c[i])
	var f := clampf((dt - float(c[i])) / den, 0.0, 1.0) if den > 0.0 else 1.0
	var dx := float(Defs.wrap_dx(b.x, a.x))
	var p := Vector2(float(a.x) + dx * f + 0.5, lerpf(float(a.y), float(b.y), f) + 0.5)
	p.x = fposmod(p.x, float(Defs.WORLD_W))
	return p

## Unit direction of travel at `tick` (ZERO when docked).
static func heading_of(v: Dictionary, tick: float) -> Vector2:
	var pts: Array = v.pts
	if pts.size() < 2 or int(v.st) != ST_SAILING:
		return Vector2.ZERO
	var c := cum_of(v)
	var dt := clampi(int(floor(tick - float(v.t0))), 0, c[c.size() - 1])
	var i := _seg(c, dt)
	var a: Vector2i = pts[i]
	var b: Vector2i = pts[i + 1]
	return Vector2(float(Defs.wrap_dx(b.x, a.x)), float(b.y - a.y)).normalized()

static func hold_units(v: Dictionary) -> int:
	var n := 0
	for x in v.hold:
		n += int(x)
	return n

static func cap_of(v: Dictionary) -> int:
	return int(DT.vdef(int(v.kind)).get("cap", 0))

# --- Freight manifest (v0.2.3 lane v023-freight1, round 1: the record only; nothing books yet) -----------------------
## A trip's booked slots, flat [payer, res, crates, booking] entries under "mf" (payer = the econ ledger account that
## booked, booking = its econ freight booking id, -1 = none). ABSENT when empty, so a vessel that never carried freight
## saves and hashes exactly as before. Round 3 (transport.gd): booked at departure, delivered when the trip ends
## (_after_unload), refunded when the vessel is lost or turned back to the port it left; then cleared.
const MF_W := 4

## fix13: a saved manifest in today's 4-wide form loads as is; a 3-wide one ([payer, res, crates], from before the
## booking id was added) gains bk = -1 per entry instead of being dropped (manifest_bookings skips -1). A size both
## widths divide (12, 24, ...) is read as 4-wide, the only width any release wrote. Anything else loads empty.
static func mf_upgrade(mf: Array) -> Array:
	if mf.is_empty() or mf.size() % MF_W == 0:
		return mf
	if mf.size() % 3 != 0:
		return []
	var out: Array = []
	for i in range(0, mf.size(), 3):
		out.append_array([mf[i], mf[i + 1], mf[i + 2], -1])
	return out

static func manifest(v: Dictionary) -> Array:
	return v.get("mf", [])

## Slots a crate count takes: whole LOAD_UNIT slots, rounded up.
static func slots_for(crates: int) -> int:
	return (maxi(0, crates) + DT.LOAD_UNIT - 1) / DT.LOAD_UNIT

## Slots booked on this trip (each entry rounds up on its own: two 10-crate bookings take 2 slots).
static func manifest_slots(v: Dictionary) -> int:
	var mf := manifest(v)
	var n := 0
	for i in range(0, mf.size() - MF_W + 1, MF_W):
		n += slots_for(int(mf[i + 2]))
	return n

## Free slots left on this trip.
static func slots_free(v: Dictionary) -> int:
	return maxi(0, DT.slot_cap(int(v.kind)) - manifest_slots(v))

## Book `crates` of res for payer on this trip (bk = the econ booking id). False (nothing changes) when sailing, the good is not one this vessel
## carries (planes: light goods only), or the slots do not fit.
static func book(v: Dictionary, payer: int, res: int, crates: int, bk: int = -1) -> bool:
	if crates <= 0 or res < 0 or res >= Defs.RES_COUNT or int(v.st) == ST_SAILING:
		return false
	if bool(DT.vdef(int(v.kind)).get("light_only", false)) and not DT.is_light(res):
		return false
	if slots_for(crates) > slots_free(v):
		return false
	var mf: Array = manifest(v).duplicate()
	mf.append_array([payer, res, crates, bk])
	v["mf"] = mf
	return true

## Booking ids on this trip's manifest (entries without one are skipped).
static func manifest_bookings(v: Dictionary) -> Array:
	var mf := manifest(v)
	var out: Array = []
	for i in range(0, mf.size() - MF_W + 1, MF_W):
		if int(mf[i + 3]) >= 0:
			out.append(int(mf[i + 3]))
	return out

## End of a trip: the manifest is spent.
static func manifest_clear(v: Dictionary) -> void:
	v.erase("mf")
