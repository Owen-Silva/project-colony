extends RefCounted
## Lane navy-n7b: the air force's art shim. The one place army_art.gd (and any other layer) asks for warplane art,
## so the planes can change without touching the army code. Names are the army unit ids ("scout_plane", "fighter",
## "bomber", "air_transport"); any other name (a new or misspelt plane, null, a number) falls back to the fighter,
## so it always draws something and never crashes. Facings wrap (posmod, vessel_art's 8 facings: 0 E, 1 SE, 2 S,
## 3 SW, 4 W, 5 NW, 6 N, 7 NE); every era gets the same art (planes exist only from the army era on).
##
## A skin is the shared, baked-once texture set {"body", "flag", "glow", "shadow", "org", "sh_org"}:
##   body    the plane (draw at the unit's position minus org, lifted by its flying height)
##   flag    greys to tint with the owner's colour (modulate = army_art.team_tint(pid)), drawn over body
##   glow    night: the red / green / white nav lights and lit cabin windows, alpha = the night grade's darkness
##   shadow  the soft silhouette on the ground, drawn at the ground point (plus the sun offset times height) minus
##           sh_org
## night_lights(kind, facing) are the grade's warm pools [[offset from the plane's drawn anchor, radius tiles,
## strength], ...], the shape ship_skins.night_lights uses.

const AA = preload("res://game/art/air_art.gd")
const VA = preload("res://game/art/vessel_art.gd")

const FALLBACK := AA.FALLBACK

static func kinds() -> Array:
	return AA.kinds()

static func has_kind(kind_name) -> bool:
	return (kind_name is String or kind_name is StringName) and AA.has_kind(str(kind_name))

## The art kind drawn for a unit id: itself when known, else the FALLBACK.
static func kind_of(kind_name) -> String:
	return str(kind_name) if has_kind(kind_name) else FALLBACK

## The baked textures of a kind at a facing (any int; wraps). `_era` is accepted for the army API and ignored.
static func texture_for(kind_name, facing: int, _era: int = 0) -> Dictionary:
	var arr: Array = AA.textures(kind_of(kind_name))
	return arr[posmod(facing, AA.FACINGS)]

## Same as texture_for (the brief's name for it).
static func look(kind_name, facing: int) -> Dictionary:
	return texture_for(kind_name, facing)

## The warm night light pools for a kind at a facing: [[Vector2 offset, radius tiles, strength], ...].
static func night_lights(kind_name, facing: int) -> Array:
	return AA.lights(kind_of(kind_name), posmod(facing, AA.FACINGS))

## The hover box round the anchor (px), unlifted.
static func hit_of(kind_name, facing: int = 0) -> Rect2:
	return AA.hit_of(kind_of(kind_name), posmod(facing, AA.FACINGS))

## The burnt look of a shot-down plane at a facing: {"tex": Texture2D, "org": Vector2} (baked on first use).
static func wreck(kind_name, facing: int) -> Dictionary:
	return AA.wreck(kind_of(kind_name), posmod(facing, AA.FACINGS))

## The facing for a map heading, with vessel_art's hysteresis (`cur` = the facing shown now, -1 = none).
static func facing_of(head: Vector2, cur: int = -1) -> int:
	return VA.facing_of(head, cur)

## Bake every plane now instead of on first sight. Returns the bake report {"ms", "per", "bytes"}.
static func prebake() -> Dictionary:
	return AA.bake_all()

## The CPU half of the bake only (every plane's 8 facings: body, flag, shadow, glow images; no textures), so it can
## run on army_art's bake worker (_build). Textures upload lazily on the main thread at the first texture_for.
## Returns the ms spent (0 when already baked).
static func bake_images() -> float:
	var t0 := Time.get_ticks_usec()
	for k: String in AA.kinds():
		AA.facings(k)
	return (Time.get_ticks_usec() - t0) / 1000.0
