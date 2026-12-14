extends RefCounted
## v0.2.2 transport (lane v022-tr-core, plan lane B): air routes. A plane flies a straight line between two airports,
## the short way round the world (x-wrap). Length = wrapped Chebyshev tiles (same metric as Vessel.leg_len, so the
## flight time is len * tpt). Range and fuel are the only checks: no terrain, bridges or weather.

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")

const R_OK := 0
const R_AIR_FAR := 17           # same number as Lines.R_AIR_FAR

static func route(a: Vector2i, b: Vector2i) -> Array:
	return [a, b]

static func length(a: Vector2i, b: Vector2i) -> int:
	return Vessel.leg_len(a, b)

## R_OK or R_AIR_FAR (longer than the plane's range).
static func check(a: Vector2i, b: Vector2i, kind: int) -> int:
	var rng := int(DT.vdef(kind).get("range", 0))
	return R_OK if length(a, b) <= rng else R_AIR_FAR

## Fuel a plane burns for a flight of `tiles`: 1 per FUEL_TILES, rounded up, at least 1.
static func fuel_for(tiles: int) -> int:
	return maxi(1, (tiles + DT.FUEL_TILES - 1) / DT.FUEL_TILES)

static func flight_ticks(a: Vector2i, b: Vector2i, kind: int) -> int:
	return length(a, b) * int(DT.vdef(kind).get("tpt", 3))
