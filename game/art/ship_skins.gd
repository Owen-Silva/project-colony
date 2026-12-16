extends RefCounted
## Lane navy-art (N7a): the navy's art shim. The one place army_art.gd (and any other layer) asks for warship art,
## so the hulls can change without touching the army code. Names are the army unit ids ("patrol_boat",
## "destroyer", "landing_craft"); any other name (a new or misspelt naval unit, null, a number) falls back to the
## patrol boat, so it always draws something and never crashes. Facings wrap (posmod, vessel_art's 8 facings:
## 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE); every era gets the navy's era-2 art (no navy exists before it).
##
## A skin is the shared, baked-once texture set {"body", "flag", "glow", "shadow", "org", "sh_org"}:
##   body    the hull (draw at the unit's position minus org)
##   flag    greys to tint with the owner's colour (modulate = army_art.team_tint(pid)), drawn over body
##   glow    night: lit windows and mast lamps, alpha = the night grade's darkness (like the port glows)
##   shadow  the dark water and bow foam round the hull, drawn under it at position minus sh_org
## night_lights(kind, facing) are the grade's warm pools [[offset from the unit's position, radius tiles,
## strength], ...], the shape transport_building_art.lamps uses for the docks.

const SA = preload("res://game/art/ship_art.gd")
const VA = preload("res://game/art/vessel_art.gd")

const FALLBACK := SA.FALLBACK
const ERA := SA.ERA

static func kinds() -> Array:
	return SA.kinds()

static func has_kind(kind_name) -> bool:
	return kind_name != null and SA.has_kind(str(kind_name))

## The art kind drawn for a unit id: itself when known, else the FALLBACK.
static func kind_of(kind_name) -> String:
	return str(kind_name) if has_kind(kind_name) else FALLBACK

## The baked textures of a kind at a facing (any int; wraps). `_era` is accepted for the army API and ignored:
## every era draws the era-2 navy.
static func texture_for(kind_name, facing: int, _era: int = ERA) -> Dictionary:
	var arr: Array = SA.textures(kind_of(kind_name))
	return arr[posmod(facing, SA.FACINGS)]

## The warm night light pools for a kind at a facing: [[Vector2 offset, radius tiles, strength], ...].
static func night_lights(kind_name, facing: int) -> Array:
	return SA.lights(kind_of(kind_name), facing)

## The hover box round the anchor (px).
static func hit_of(kind_name, facing: int = 0) -> Rect2:
	return SA.hit_of(kind_of(kind_name), facing)

## The funnel top relative to the anchor (destroyer; Vector2.ZERO for hulls without one), for vessel_art's smoke.
static func stack_of(kind_name, facing: int) -> Vector2:
	return SA.stack_of(kind_of(kind_name), facing)

## The facing for a map heading, with vessel_art's hysteresis (`cur` = the facing shown now, -1 = none).
static func facing_of(head: Vector2, cur: int = -1) -> int:
	return VA.facing_of(head, cur)

## Bake every hull now (e.g. behind a loading screen) instead of on first sight. Returns the bake report
## {"ms", "per", "bytes"}.
static func prebake() -> Dictionary:
	return SA.bake_all()

## The CPU half of the bake only (every hull's 8 facings: body, flag, wake, glow images; no textures), so it can run
## on army_art's bake worker (_build). The textures upload lazily on the main thread at the first texture_for
## (SA.tex_ms, a few ms per hull). Returns the ms spent (0 when already baked).
static func bake_images() -> float:
	var t0 := Time.get_ticks_usec()
	for k: String in SA.kinds():
		SA.facings(k)
	return (Time.get_ticks_usec() - t0) / 1000.0
