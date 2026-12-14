extends RefCounted
## Lane v022-tr-views: PLACEHOLDER vessel art (river barge, cargo ship, cargo / passenger plane), code-drawn in the
## game's ink-outlined style. The art lane replaces these: ONE function per kind, each returning a look dictionary
##   {"img": Image, "flag": Image (same size; white pixels the layer tints with the owner's colour), "org": Vector2i}
## where "org" is the sprite's anchor (boats: the waterline under the hull's middle; planes: the body centre).
## Boats are drawn side-on facing RIGHT (the layer mirrors them); planes are drawn top-down nose UP (the layer turns
## them to the heading). Nothing in game/vessel_layer.gd depends on a drawing's size beyond "org" and HIT_* below,
## so a new drawing only has to keep its anchor where these do.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const DT = preload("res://sim/transport/defs_transport.gd")

## Hover hit boxes around the anchor (px, facing right / nose up). Keep them in step with the drawings.
const HIT_BOAT_SMALL := Rect2(-18.0, -18.0, 36.0, 20.0)
const HIT_BOAT_BIG := Rect2(-28.0, -40.0, 56.0, 42.0)
const HIT_PLANE := Rect2(-22.0, -20.0, 44.0, 40.0)

## Every kind's look, by DT.V_* id (built once per layer).
static func build() -> Dictionary:
	return {DT.V_BARGE: draw_barge(), DT.V_SHIP: draw_ship(),
		DT.V_CARGO_PLANE: draw_cargo_plane(), DT.V_PASSENGER_PLANE: draw_passenger_plane()}

static func hit_of(kind: int) -> Rect2:
	match kind:
		DT.V_BARGE:
			return HIT_BOAT_SMALL
		DT.V_SHIP:
			return HIT_BOAT_BIG
	return HIT_PLANE

static func is_air(kind: int) -> bool:
	return bool(DT.vdef(kind).get("air", false))

# --- Boats ---------------------------------------------------------------------------------------------------

## River barge: a flat plank hull, a stack of cargo crates and a short pole with the owner's pennant. 38 x 22.
static func draw_barge() -> Dictionary:
	var w := 38
	var h := 22
	var im := Px.img(w, h)
	var fl := Px.img(w, h)
	# hull: a flat-bottomed tray, bow raked up on the right
	Px.poly(im, PackedVector2Array([Vector2(2, 13), Vector2(33, 13), Vector2(37, 9), Vector2(36, 17), Vector2(31, 20),
		Vector2(5, 20), Vector2(1, 16)]), P.PLANK[1])
	Px.rect(im, 3, 13, 31, 2, P.PLANK[3])
	Px.rect(im, 4, 16, 28, 1, P.PLANK[0])
	Px.rect(im, 5, 19, 26, 1, P.WOOD[0])
	# cargo: two crates and a sack
	Px.rect(im, 7, 7, 8, 6, P.WOOD[2])
	Px.rect(im, 7, 7, 8, 1, P.WOOD[4])
	Px.line(im, 7, 7, 14, 12, P.WOOD[1])
	Px.rect(im, 16, 9, 7, 4, P.WOOD[3])
	Px.rect(im, 16, 9, 7, 1, P.WOOD[4])
	Px.ellipse(im, 26.5, 11.0, 3.5, 2.5, P.CANVAS[2])
	# pole + pennant (the pennant is the flag layer)
	Px.rect(im, 4, 1, 1, 12, P.WOOD[1])
	Px.poly(fl, PackedVector2Array([Vector2(5, 1), Vector2(11, 3), Vector2(5, 5)]), Color.WHITE)
	Px.outline(im)
	_flag_ink(fl)
	return {"img": im, "flag": fl, "org": Vector2i(19, 19)}

## Cargo ship: a deep hull with a white stripe, a cabin aft, a mast with a canvas sail and the owner's flag. 58 x 44.
static func draw_ship() -> Dictionary:
	var w := 58
	var h := 44
	var im := Px.img(w, h)
	var fl := Px.img(w, h)
	# hull
	Px.poly(im, PackedVector2Array([Vector2(1, 29), Vector2(50, 29), Vector2(57, 24), Vector2(54, 34), Vector2(47, 41),
		Vector2(8, 41), Vector2(2, 35)]), P.WOOD[1])
	Px.rect(im, 2, 29, 50, 3, P.WOOD[3])
	Px.rect(im, 3, 33, 48, 2, P.WHITE)
	Px.rect(im, 6, 38, 42, 1, P.WOOD[0])
	for x in range(8, 48, 9):
		Px.put(im, x, 36, P.INK_SOFT)
	# cabin aft (left: the ship faces right)
	Px.rect(im, 5, 21, 12, 8, P.PLANK[2])
	Px.rect(im, 5, 21, 12, 1, P.PLANK[3])
	Px.rect(im, 4, 19, 14, 2, P.WOOD[2])
	Px.rect(im, 8, 23, 3, 3, P.WATER[3])
	Px.rect(im, 12, 23, 3, 3, P.WATER[3])
	# cargo hatch
	Px.rect(im, 34, 25, 10, 4, P.CANVAS[1])
	Px.rect(im, 34, 25, 10, 1, P.CANVAS[3])
	# mast + sail
	Px.rect(im, 26, 3, 2, 26, P.WOOD[1])
	Px.poly(im, PackedVector2Array([Vector2(28, 5), Vector2(44, 9), Vector2(45, 22), Vector2(28, 24)]), P.CANVAS[2])
	Px.line(im, 29, 14, 44, 15, P.CANVAS[1])
	Px.line(im, 30, 6, 30, 23, P.CANVAS[3])
	Px.poly(fl, PackedVector2Array([Vector2(28, 0), Vector2(36, 2), Vector2(28, 4)]), Color.WHITE)
	Px.outline(im)
	_flag_ink(fl)
	return {"img": im, "flag": fl, "org": Vector2i(29, 40)}

# --- Planes ----------------------------------------------------------------------------------------------------

## Cargo plane, top-down, nose up: a fat fuselage, straight wings with two engines, the owner's colour on the tail. 44 x 40.
static func draw_cargo_plane() -> Dictionary:
	return _plane(P.METAL, false)

## Passenger plane: the same frame in light paint with a row of windows (not flown yet: the core ships cargo only).
static func draw_passenger_plane() -> Dictionary:
	return _plane([P.METAL[1], P.METAL[2], P.METAL[3], P.METAL[4], P.WHITE], true)

static func _plane(ramp: Array, windows: bool) -> Dictionary:
	var w := 44
	var h := 40
	var im := Px.img(w, h)
	var fl := Px.img(w, h)
	var cx := 22
	# wings (behind the fuselage)
	Px.poly(im, PackedVector2Array([Vector2(1, 19), Vector2(20, 13), Vector2(24, 13), Vector2(43, 19), Vector2(43, 22),
		Vector2(24, 20), Vector2(20, 20), Vector2(1, 22)]), ramp[2])
	Px.rect(im, 2, 19, 40, 1, ramp[3])
	# engines
	for ex in [9, 33]:
		Px.rect(im, ex - 2, 13, 4, 7, ramp[1])
		Px.rect(im, ex - 1, 12, 2, 1, P.INK_SOFT)
	# tail plane
	Px.poly(im, PackedVector2Array([Vector2(13, 35), Vector2(20, 31), Vector2(24, 31), Vector2(31, 35), Vector2(31, 37),
		Vector2(13, 37)]), ramp[2])
	# fuselage
	Px.ellipse(im, float(cx), 20.0, 4.5, 18.0, ramp[3])
	Px.rect(im, cx + 2, 6, 1, 28, ramp[2])
	Px.rect(im, cx - 3, 6, 1, 28, ramp[4])
	# cockpit
	Px.rect(im, cx - 2, 4, 4, 3, P.WATER[2])
	Px.rect(im, cx - 1, 4, 2, 1, P.WATER[4])
	if windows:
		for y in range(10, 30, 3):
			Px.put(im, cx, y, P.WATER[1])
	# tail fin in the owner's colour
	Px.rect(fl, cx - 1, 30, 2, 8, Color.WHITE)
	Px.outline(im)
	_flag_ink(fl)
	return {"img": im, "flag": fl, "org": Vector2i(cx, 20)}

# --- Shared --------------------------------------------------------------------------------------------------

## The look's silhouette in the ground-shadow colour (planes' shadow on the ground or sea).
static func shadow_of(look: Dictionary) -> Image:
	var src: Image = look.img
	var fl: Image = look.flag
	var out := Px.img(src.get_width(), src.get_height())
	for y in src.get_height():
		for x in src.get_width():
			if src.get_pixel(x, y).a > 0.0 or fl.get_pixel(x, y).a > 0.0:
				out.set_pixel(x, y, P.SHADOW)
	return out

## A boat's water shadow: a flat dark ellipse as wide as the hull, anchored like the hull (org = its centre).
static func wake(width: int) -> Image:
	var w := width + 4
	var im := Px.img(w, 8)
	var deep: Color = P.WATER[0]
	Px.ellipse(im, float(w) * 0.5, 4.0, float(w) * 0.5 - 1.0, 3.0, Color(deep, 0.45))
	Px.ellipse(im, float(w) * 0.5 + float(w) * 0.3, 4.0, 3.0, 1.5, Color(P.FOAM, 0.55))
	return im

## Ink round the flag pixels so a pale owner colour still reads (drawn into the flag layer, so it tints too: dark
## tints of white stay dark only where the ink is, which keeps the edge).
static func _flag_ink(fl: Image) -> void:
	Px.outline(fl)
