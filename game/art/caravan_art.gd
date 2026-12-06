extends RefCounted
## Trade caravan art (lane colony-trade-art): other civilizations' traders walking to the player's
## storage with pack animals and a cart. House style (palette.gd): ONE INK outline per sprite, INK_SOFT
## seams where a part crosses parts already painted, light from the top-left, cel tones from palette
## ramps (plus the hive civ's chitin for the beetle). Everything faces RIGHT; the layer mirrors for left.
## Naming contract (the trade lane's caravan layer draws these; origins in each sprite's own pixels):
##   caravan/trader/<v>/<f>  v 0 hooded trader with a walking staff, 1 trader with a back pack,
##                           2 alien trader (hunched, long skull, one big eye, crooked staff); f 0..1 walk
##                           (0 stride, 1 passing, body 1 px higher). 19x25 canvas, origin (9, 24) = feet.
##                           Fixed colours, no cloak.
##   caravan/cloak/<v>/<f>   overlay for the same v/f, same canvas and origin: only the cloak + hood (alien:
##                           mantle + collar) in a LIGHT neutral grey ramp with its own outline (INK on the
##                           silhouette, INK_SOFT where it crosses the trader), cut where the trader's
##                           face / arm / staff / pack sit in front. Draw it over the trader with
##                           modulate = civ colour.
##   caravan/ox/<f>          f 0..3 walk (lateral sequence): pack ox, near + far side bundle, rolled
##                           blanket on its back. 34x26, origin (17, 25) = bottom centre of the feet line.
##   caravan/beetle/<f>      f 0..3 tripod gait: alien pack beetle, six legs, chitin shell, two sacks
##                           roped on. 34x22, origin (17, 21).
##   caravan/cart/<f>        f 0..1 (wheel spokes turned 30 degrees): two-wheeled cart, crate + sacks under
##                           a tied tarp, shafts pointing right. 40x28, origin (14, 27) = ground under the axle.
##   caravan/shadow/s|m|l    soft SHADOW ground ellipses (trader / ox or beetle / cart), origin = centre.
## Deterministic: the seed only picks a tarp patch and a sack tone through Px.hash3.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const CLEAR := Color(0, 0, 0, 0)
## Cloak overlay ramp: light NEUTRAL greys so modulate = civ colour tints it (dark -> light).
const GREY := [Color("#606064"), Color("#8e8e92"), Color("#bcbcbe"), Color("#e6e6e6")]
## Alien trader skin: cool teal shadows -> warm green lights.
const ALIEN := [Color("#2c3a4c"), Color("#3f6468"), Color("#62937f"), Color("#a6c99a")]
## Pack ox hide.
const OX := [Color("#3a2230"), Color("#603a36"), Color("#8c5c44"), Color("#b8865c"), Color("#d6aa78")]
const HOOF := Color("#2b1c24")
## The hive civ's chitin (same values as civ_art.CHITIN, copied so this recipe never loads civ_art) and
## its eye green (civ_art.CHITIN_GLOW[1]).
const CHITIN := [Color("#1b1030"), Color("#352052"), Color("#55357e"), Color("#8a5bc4"), Color("#bb98e8")]
const BUG_EYE := Color("#6fc040")

const TW := 19
const TH := 25
const TX := 9
const TB := 24
const OW := 34
const OH := 26
const BW := 34
const BH := 22
const CW := 40
const CH := 28
const CART_AX := 14

## Quadruped walk: foot x offset / lift per leg phase (phase = (frame + leg offset) % 4).
const LEG_DX := [2, 0, -2, 0]
const LEG_LIFT := [0, 0, 0, 1]

static func build(s, seed: int) -> void:
	for v in 3:
		for f in 2:
			var t: Array = _alien(f) if v == 2 else _human(v, f)
			s.add("caravan/trader/%d/%d" % [v, f], t[0], Vector2i(TX, TB))
			s.add("caravan/cloak/%d/%d" % [v, f], t[1], Vector2i(TX, TB))
	for f in 4:
		s.add("caravan/ox/%d" % f, _ox(f), Vector2i(OW / 2, OH - 1))
		s.add("caravan/beetle/%d" % f, _beetle(f, seed), Vector2i(BW / 2, BH - 1))
	for f in 2:
		s.add("caravan/cart/%d" % f, _cart(f, seed), Vector2i(CART_AX, CH - 1))
	var sizes := {"s": Vector2(5.5, 2.0), "m": Vector2(13.0, 3.5), "l": Vector2(17.0, 4.5)}
	for k: String in sizes:
		var r: Vector2 = sizes[k]
		var w := ceili(r.x * 2.0) + 2
		var h := ceili(r.y * 2.0) + 2
		var im := Px.img(w, h)
		Px.ground_shadow(im, w / 2.0, h / 2.0, r.x, r.y)
		s.add("caravan/shadow/" + k, im, Vector2i(w / 2, h / 2))

# --- Shared helpers --------------------------------------------------------------------------------

## Per-pixel passes are native Image blits (seams, outline) or loops over the raw RGBA8 bytes (alpha =
## byte 3, opaque = > 127) within the used rect, so the recipe stays a few ms.

## Paste `src` over `dst`; INK_SOFT seam on dst pixels just outside src's silhouette where dst already
## has art (a part crossing parts painted before it).
static func _layer(dst: Image, src: Image) -> void:
	var u := src.get_used_rect()
	if u.size.x <= 0:
		return
	var ring := _ring(src, u, P.INK_SOFT)
	dst.blend_rect_mask(ring, dst.duplicate(), Rect2i(Vector2i.ZERO, dst.get_size()), Vector2i.ZERO)
	dst.blend_rect(src, u, u.position)

## Solid `ink` on every pixel 4-adjacent to src's silhouette (and under it): four masked blits of a
## flat ink image, all native. Ink images are cached per size and colour.
static var _inks := {}

static func _ring(src: Image, u: Rect2i, ink: Color) -> Image:
	var size := src.get_size()
	var key := "%dx%d/%s" % [size.x, size.y, ink.to_html()]
	if not _inks.has(key):
		var flat := Px.img(size.x, size.y)
		flat.fill(ink)
		_inks[key] = flat
	var flat: Image = _inks[key]
	var ring := Px.img(size.x, size.y)
	for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		ring.blit_rect_mask(flat, src, u, u.position + d)
	return ring

## Is any 4-neighbour of byte index i (pixel x, y) opaque in `b`?
static func _near(b: PackedByteArray, i: int, x: int, y: int, w: int, h: int) -> bool:
	var row := w * 4
	return (x > 0 and b[i - 1] > 127) or (x < w - 1 and b[i + 7] > 127) 		or (y > 0 and b[i - row + 3] > 127) or (y < h - 1 and b[i + row + 3] > 127)

static func _pc(b: PackedByteArray, i: int, c: Color) -> void:
	b[i] = c.r8; b[i + 1] = c.g8; b[i + 2] = c.b8; b[i + 3] = c.a8

## Mask-only copy (front parts for the cloak cut).
static func _mask(dst: Image, src: Image) -> void:
	dst.blend_rect(src, Rect2i(Vector2i.ZERO, src.get_size()), Vector2i.ZERO)

## Rect with a lit top/left rim and a shaded bottom/right rim.
static func _box(im: Image, x: int, y: int, w: int, h: int, R: Array, i: int) -> void:
	var hi: Color = R[mini(i + 1, R.size() - 1)]
	var lo: Color = R[maxi(i - 1, 0)]
	Px.rect(im, x, y, w, h, R[i])
	Px.rect(im, x + w - 1, y, 1, h, lo)
	Px.rect(im, x, y + h - 1, w, 1, lo)
	Px.rect(im, x, y, w - 1, 1, hi)
	Px.rect(im, x, y, 1, h - 1, hi)

## Rim light on one layer (Px.edge_light on bytes): opaque pixels with an empty pixel below/right get
## `lo`, else with an empty pixel above/left get `hi`. `base` (alpha > 0) first fills every opaque pixel.
static func _rim(im: Image, hi: Color, lo: Color, base: Color = CLEAR) -> void:
	var u := im.get_used_rect()
	if u.size.x <= 0:
		return
	var w := im.get_width()
	var h := im.get_height()
	var row := w * 4
	var src := im.get_data()
	var b := src.duplicate()
	for y in range(u.position.y, u.end.y):
		var i := (y * w + u.position.x) * 4
		for x in range(u.position.x, u.end.x):
			if src[i + 3] > 127:
				if (y == h - 1 or src[i + row + 3] < 128) or (x == w - 1 or src[i + 7] < 128):
					_pc(b, i, lo)
				elif (y == 0 or src[i - row + 3] < 128) or (x == 0 or src[i - 1] < 128):
					_pc(b, i, hi)
				elif base.a > 0.0:
					_pc(b, i, base)
			i += 4
	im.set_data(w, h, false, Image.FORMAT_RGBA8, b)

## Fill every opaque pixel with R[i], rim-lit (top/left R[i+1], bottom/right R[i-1]).
static func _cel(im: Image, R: Array, i: int) -> void:
	_rim(im, R[mini(i + 1, R.size() - 1)], R[maxi(i - 1, 0)], R[i])

## The ONE silhouette outline (Px.outline result, 4-neighbour): ink ring under the sprite, native.
static func _outline(im: Image, ink: Color = P.INK) -> void:
	var u := im.get_used_rect()
	if u.size.x <= 0:
		return
	var ring := _ring(im, u, ink)
	ring.blend_rect(im, u, u.position)
	im.copy_from(ring)

## Recolour already-opaque pixels along a line (folds and straps inside a silhouette).
static func _tline(im: Image, x0: int, y0: int, x1: int, y1: int, c: Color) -> void:
	var dx := absi(x1 - x0)
	var dy := -absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	while true:
		if Px.get_a(im, x0, y0) > 0.5:
			im.set_pixel(x0, y0, c)
		if x0 == x1 and y0 == y1:
			break
		var e2 := 2 * err
		if e2 >= dy:
			err += dy; x0 += sx
		if e2 <= dx:
			err += dx; y0 += sy

static func _timg() -> Image:
	return Px.img(TW, TH)

## The cloak overlay: cut where front parts sit, INK_SOFT seam on the cloak's own pixels along them,
## then its outline: INK_SOFT over the trader's body, INK on the open ground.
static func _overlay(k: Image, body: Image, front: Image) -> Image:
	var w := k.get_width()
	var h := k.get_height()
	var kb := k.get_data()
	var fb := front.get_data()
	var bb := body.get_data()
	for i in range(0, kb.size(), 4):
		if fb[i + 3] > 127:
			kb[i] = 0; kb[i + 1] = 0; kb[i + 2] = 0; kb[i + 3] = 0
	var ob := kb.duplicate()
	var i := 0
	for y in h:
		for x in w:
			if kb[i + 3] > 127:
				if _near(fb, i, x, y, w, h):
					_pc(ob, i, P.INK_SOFT)
			elif fb[i + 3] < 128 and _near(kb, i, x, y, w, h):
				_pc(ob, i, P.INK_SOFT if bb[i + 3] > 127 else P.INK)
			i += 4
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, ob)

# --- Traders ---------------------------------------------------------------------------------------

## Human leg (2 px) from `top` to the ground with a boot, toe forward.
static func _leg(im: Image, x: int, top: int, R: Array) -> void:
	Px.rect(im, x, top, 2, TB - 2 - top, R[2])
	Px.rect(im, x + 1, top, 1, TB - 2 - top, R[1])
	Px.rect(im, x, TB - 2, 2, 2, P.HAIR[1])
	Px.put(im, x + 2, TB - 1, P.HAIR[1])
	Px.put(im, x, TB - 2, P.HAIR[2])

static func _human(v: int, f: int) -> Array:
	var x := TX
	var by := TB
	var b := -1 if f == 1 else 0
	var tunic: Array = P.CLOTH_CREAM if v == 0 else P.GRAVEL
	var pants: Array = P.LEATHER if v == 0 else P.DIRT
	var c := _timg()
	var front := _timg()
	var L := _timg()
	# legs: far (darker) then near; stride on f0, crossing on f1
	_leg(L, x - 4 if f == 0 else x - 2, by - 6 + b, [pants[0], pants[0], pants[1]])
	_layer(c, L)
	L = _timg()
	_leg(L, x + 2 if f == 0 else x, by - 6 + b, pants)
	_layer(c, L)
	# pack frame + bedroll behind the body (v1)
	if v == 1:
		L = _timg()
		_box(L, x - 8, by - 17 + b, 5, 10, P.LEATHER, 2)
		Px.rect(L, x - 8, by - 16 + b, 5, 3, P.LEATHER[1])
		Px.rect(L, x - 8, by - 17 + b, 5, 1, P.LEATHER[3])
		Px.put(L, x - 6, by - 14 + b, P.BRASS[3])
		Px.rect(L, x - 7, by - 10 + b, 3, 1, P.LEATHER[1])
		_layer(c, L)
		_mask(front, L)
		L = _timg()
		Px.rect(L, x - 9, by - 20 + b, 7, 3, P.CLOTH_RED[2])
		Px.rect(L, x - 9, by - 20 + b, 7, 1, P.CLOTH_RED[3])
		Px.rect(L, x - 9, by - 18 + b, 7, 1, P.CLOTH_RED[1])
		Px.rect(L, x - 6, by - 20 + b, 1, 3, P.CLOTH_CREAM[2])
		Px.put(L, x - 9, by - 19 + b, P.CLOTH_RED[0])
		_layer(c, L)
		_mask(front, L)
	# tunic with belt
	L = _timg()
	_box(L, x - 4, by - 14 + b, 8, 9, tunic, 2)
	Px.rect(L, x - 4, by - 9 + b, 8, 1, P.LEATHER[1])
	Px.put(L, x + 2, by - 9 + b, P.BRASS[3])
	_layer(c, L)
	# head: hair at the back, eye, nose (v1 beard)
	L = _timg()
	var hy := by - 20 + b
	_box(L, x - 2, hy, 6, 6, P.SKIN, 2)
	Px.put(L, x + 4, hy + 3, P.SKIN[2])
	Px.rect(L, x - 2, hy - 1, 5, 2, P.HAIR[1])
	Px.rect(L, x - 2, hy, 2, 4, P.HAIR[1])
	Px.put(L, x - 1, hy - 1, P.HAIR[2])
	Px.put(L, x + 2, hy + 2, P.INK)
	if v == 1:
		Px.rect(L, x + 1, hy + 4, 3, 2, P.HAIR[2])
		Px.put(L, x + 3, hy + 5, P.HAIR[1])
	_layer(c, L)
	var face := _timg()
	Px.rect(face, x + 1, hy + 1, 3, 5, P.WHITE)
	Px.put(face, x + 4, hy + 3, P.WHITE)
	_mask(front, face)
	if v == 0:
		# walking staff, planted forward on the stride; the near hand grips it
		L = _timg()
		Px.line(L, x + 6 if f == 0 else x + 5, by - 1, x + 5, by - 21 + b, P.WOOD[2])
		Px.rect(L, x + 5, by - 23 + b, 2, 2, P.WOOD[3])
		Px.put(L, x + 6, by - 22 + b, P.WOOD[2])
		_layer(c, L)
		_mask(front, L)
		L = _timg()
		Px.rect(L, x - 1, by - 13 + b, 2, 3, tunic[1])
		Px.rect(L, x, by - 11 + b, 4, 2, tunic[1])
		Px.rect(L, x, by - 11 + b, 4, 1, tunic[2])
		Px.rect(L, x + 4, by - 12 + b, 2, 2, P.SKIN[2])
		Px.put(L, x + 4, by - 12 + b, P.SKIN[3])
		_layer(c, L)
		_mask(front, L)
	else:
		# chest strap, then the near arm swinging opposite the near leg
		L = _timg()
		Px.line(L, x + 1, by - 14 + b, x - 2, by - 10 + b, P.LEATHER[1])
		_layer(c, L)
		_mask(front, L)
		var sw := -1 if f == 0 else 1
		L = _timg()
		Px.rect(L, x - 1 + sw, by - 13 + b, 2, 4, tunic[1])
		Px.put(L, x - 1 + sw, by - 13 + b, tunic[2])
		Px.rect(L, x - 1 + sw, by - 9 + b, 2, 2, P.SKIN[2])
		_layer(c, L)
		_mask(front, L)
	# cloak overlay: hood + cloak (v0 long, v1 a shoulder cape the pack sits over)
	var k := _timg()
	var hem := 1 if f == 0 else 0
	if v == 0:
		Px.poly(k, PackedVector2Array([Vector2(x - 3, by - 16 + b), Vector2(x + 3, by - 16 + b),
			Vector2(x + 3, by - 4 + b), Vector2(x - 6 - hem, by - 3), Vector2(x - 5, by - 11 + b)]), GREY[2])
	else:
		Px.poly(k, PackedVector2Array([Vector2(x - 3, by - 16 + b), Vector2(x + 3, by - 16 + b),
			Vector2(x + 3, by - 11 + b), Vector2(x - 5, by - 10 + b)]), GREY[2])
	Px.ellipse(k, x + 0.5, by - 18.5 + b, 4.5, 4.5, GREY[2])
	Px.rect(k, x - 5, by - 19 + b, 2, 2, GREY[2])
	_cel(k, GREY, 2)
	if v == 0:
		_tline(k, x - 2, by - 13 + b, x - 3 - hem, by - 5, GREY[1])
		_tline(k, x, by - 13 + b, x, by - 6 + b, GREY[1])
		_tline(k, x - 3, by - 13 + b, x - 4 - hem, by - 6, GREY[3])
	_tline(k, x - 2, by - 21 + b, x - 3, by - 17 + b, GREY[1])
	var body := c.duplicate() as Image
	_outline(c)
	return [c, _overlay(k, body, front)]

static func _alien(f: int) -> Array:
	var x := TX
	var by := TB
	var b := -1 if f == 1 else 0
	var c := _timg()
	var front := _timg()
	var L: Image
	# digitigrade legs: hip -> knee forward -> ankle back -> toes forward
	var off: Array = [[-2, 2], [1, -1]][f]
	for leg in 2:
		var s: int = off[leg]
		var col: Color = ALIEN[1] if leg == 0 else ALIEN[2]
		L = _timg()
		var kx := x + 1 + s
		var ky := by - 6 + b
		Px.line(L, x - 1, by - 9 + b, kx, ky, col, 2)
		Px.line(L, kx, ky, x - 1 + s, by - 2, col)
		Px.line(L, kx + 1, ky, x + s, by - 2, col)
		Px.rect(L, x - 1 + s, by - 1, 3, 1, ALIEN[0])
		_layer(c, L)
	# hunched body in a leather wrap, hip cloth
	L = _timg()
	Px.shaded_ellipse(L, x - 0.5, by - 11.5 + b, 4.5, 4.5, P.LEATHER, 1)
	Px.rect(L, x - 4, by - 9 + b, 7, 1, P.LEATHER[0])
	_layer(c, L)
	# head: tall skull leaning back, long face forward, one big eye, mouth tendrils
	L = _timg()
	Px.shaded_ellipse(L, x + 2.0, by - 18.0 + b, 3.5, 3.0, ALIEN, 1)
	Px.shaded_ellipse(L, x + 4.5, by - 15.0 + b, 2.5, 2.0, ALIEN, 1)
	Px.rect(L, x + 3, by - 18 + b, 2, 2, P.WHITE)
	Px.put(L, x + 4, by - 17 + b, P.INK)
	Px.rect(L, x + 3, by - 19 + b, 2, 1, ALIEN[0])
	Px.put(L, x, by - 20 + b, ALIEN[3])
	var tw := 1 if f == 0 else 0
	Px.line(L, x + 4, by - 13 + b, x + 4 - tw, by - 11 + b, ALIEN[1])
	Px.line(L, x + 6, by - 14 + b, x + 6 - tw, by - 12 + b, ALIEN[1])
	_layer(c, L)
	_mask(front, L)
	# crooked staff, then the long arm gripping it
	L = _timg()
	Px.line(L, x + 8 if f == 0 else x + 7, by - 1, x + 7, by - 16 + b, P.BARK[2])
	Px.put(L, x + 8, by - 17 + b, P.BARK[3])
	Px.put(L, x + 8, by - 18 + b, P.BARK[3])
	Px.put(L, x + 7, by - 19 + b, P.BARK[3])
	Px.put(L, x + 8, by - 8 + b, P.BARK[1])
	_layer(c, L)
	_mask(front, L)
	L = _timg()
	Px.line(L, x, by - 13 + b, x + 4, by - 10 + b, ALIEN[2], 2)
	Px.rect(L, x + 6, by - 11 + b, 2, 2, ALIEN[3])
	Px.put(L, x + 6, by - 9 + b, ALIEN[2])
	_layer(c, L)
	_mask(front, L)
	# mantle overlay: shawl over the hump + a raised collar behind the skull
	var k := _timg()
	var hem := 1 if f == 0 else 0
	Px.poly(k, PackedVector2Array([Vector2(x - 6 - hem, by - 14 + b), Vector2(x - 3, by - 17 + b),
		Vector2(x + 1, by - 17 + b), Vector2(x + 3, by - 13 + b), Vector2(x + 1, by - 9 + b),
		Vector2(x - 6 - hem, by - 7 + b)]), GREY[2])
	Px.ellipse(k, x - 0.5, by - 18.0 + b, 2.0, 2.5, GREY[2])
	_cel(k, GREY, 2)
	_tline(k, x - 3, by - 14 + b, x - 4 - hem, by - 8 + b, GREY[1])
	_tline(k, x - 1, by - 14 + b, x - 1, by - 9 + b, GREY[1])
	var body := c.duplicate() as Image
	_outline(c)
	return [c, _overlay(k, body, front)]

# --- Pack ox ---------------------------------------------------------------------------------------

## Quadruped leg: 3 px at the hip tapering to 2, hoof on the ground (lifted 1 px when swinging).
static func _qleg(c: Image, hx: int, hy: int, phase: int, R: Array, i: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var gy := c.get_height() - 2
	var fx := hx + int(LEG_DX[phase])
	var fy := gy - int(LEG_LIFT[phase])
	Px.poly(L, PackedVector2Array([Vector2(hx - 1, hy), Vector2(hx + 2, hy), Vector2(fx + 1, fy - 1),
		Vector2(fx - 1, fy - 1)]), R[i])
	Px.rect(L, fx - 1, fy - 2, 2, 1, R[i])
	_rim(L, R[i + 1], R[i - 1])
	Px.rect(L, fx - 1, fy - 1, 2, 2, HOOF)
	_layer(c, L)

static func _ox(f: int) -> Image:
	var c := Px.img(OW, OH)
	var b := 0 if f % 2 == 0 else -1
	var L := Px.img(OW, OH)
	# far legs, tail, far horn, far side bundle (all behind the body)
	_qleg(c, 23, 17 + b, (f + 3) % 4, OX, 1)
	_qleg(c, 11, 17 + b, (f + 2) % 4, OX, 1)
	var ts: int = [0, 1, 0, -1][f]
	Px.line(L, 6, 11 + b, 4 + ts, 17 + b, OX[1])
	Px.rect(L, 3 + ts, 17 + b, 2, 3, P.HAIR[1])
	Px.put(L, 3 + ts, 17 + b, P.HAIR[2])
	_layer(c, L)
	L = Px.img(OW, OH)
	Px.shaded_ellipse(L, 20.5, 8.5 + b, 3.5, 3.0, P.CANVAS, 0, 2)
	_layer(c, L)
	L = Px.img(OW, OH)
	Px.line(L, 26, 11 + b, 25, 9 + b, P.CANVAS[1])
	Px.put(L, 24, 8 + b, P.CANVAS[1])
	_layer(c, L)
	# body: shoulder hump first, barrel over it, dewlap
	L = Px.img(OW, OH)
	Px.shaded_ellipse(L, 21.0, 11.0 + b, 4.5, 4.0, OX, 0)
	Px.shaded_ellipse(L, 15.5, 13.0 + b, 10.5, 5.5, OX, 0, 3)
	Px.shaded_ellipse(L, 24.5, 15.5 + b, 2.5, 2.5, OX, 0, 2)
	_layer(c, L)
	# near legs over the body
	_qleg(c, 9, 15 + b, f % 4, OX, 2)
	_qleg(c, 21, 15 + b, (f + 1) % 4, OX, 2)
	# head (lowered), pale muzzle, ear, eye, near horn
	L = Px.img(OW, OH)
	Px.shaded_ellipse(L, 27.5, 14.0 + b, 3.5, 3.0, OX, 0)
	Px.shaded_ellipse(L, 30.0, 16.0 + b, 2.2, 1.8, P.CANVAS, 0, 2)
	Px.put(L, 31, 15 + b, P.INK_SOFT)
	Px.put(L, 28, 13 + b, P.INK)
	Px.rect(L, 24, 12 + b, 2, 1, OX[1])
	_layer(c, L)
	L = Px.img(OW, OH)
	Px.rect(L, 26, 10 + b, 2, 2, P.CANVAS[2])
	Px.put(L, 26, 10 + b, P.CANVAS[3])
	Px.put(L, 28, 9 + b, P.CANVAS[3])
	Px.put(L, 29, 8 + b, P.CANVAS[3])
	Px.put(L, 29, 7 + b, P.CANVAS[1])
	_layer(c, L)
	# rolled blanket on the back with two ties; near bundle on the flank, rope over it, girth strap
	L = Px.img(OW, OH)
	Px.rect(L, 9, 4 + b, 10, 4, P.CLOTH_RED[2])
	Px.rect(L, 9, 4 + b, 10, 1, P.CLOTH_RED[3])
	Px.rect(L, 9, 7 + b, 10, 1, P.CLOTH_RED[1])
	Px.rect(L, 12, 4 + b, 1, 4, P.CLOTH_CREAM[2])
	Px.rect(L, 16, 4 + b, 1, 4, P.CLOTH_CREAM[2])
	Px.rect(L, 9, 5 + b, 1, 2, P.CLOTH_RED[0])
	Px.rect(L, 10, 4 + b, 1, 4, P.ROPE[1])
	Px.rect(L, 18, 4 + b, 1, 4, P.ROPE[0])
	_layer(c, L)
	L = Px.img(OW, OH)
	Px.line(L, 19, 8 + b, 19, 18 + b, P.ROPE[0])
	_layer(c, L)
	L = Px.img(OW, OH)
	Px.shaded_ellipse(L, 13.5, 13.5 + b, 4.0, 4.5, P.CANVAS, 0)
	Px.rect(L, 12, 9 + b, 3, 1, P.ROPE[0])
	Px.put(L, 13, 8 + b, P.CANVAS[2])
	_tline(L, 11, 11 + b, 16, 16 + b, P.ROPE[0])
	_tline(L, 16, 11 + b, 11, 16 + b, P.ROPE[0])
	Px.put(L, 13, 13 + b, P.ROPE[2])
	_layer(c, L)
	_outline(c)
	return c

# --- Pack beetle -----------------------------------------------------------------------------------

## Insect leg: thick femur from the attach point up/out to the knee, tibia down to the foot on the
## ground; LEG_DX/LEG_LIFT shift the foot (and half that the knee) per gait phase.
static func _bleg(c: Image, ax: int, ay: int, kdx: int, kdy: int, fdx: int, phase: int, R: Array, i: int) -> void:
	var L := Px.img(c.get_width(), c.get_height())
	var gy := c.get_height() - 2
	var fx := ax + fdx + int(LEG_DX[phase])
	var fy := gy - int(LEG_LIFT[phase])
	var kx := ax + kdx + int(LEG_DX[phase]) / 2
	var ky := ay + kdy - int(LEG_LIFT[phase])
	Px.line(L, ax, ay, kx, ky, R[i], 2)
	Px.line(L, kx, ky + 1, fx, fy, R[i - 1])
	Px.line(L, kx + (1 if fdx >= 0 else 0), ky + 1, fx + (1 if fdx >= 0 else -1), fy, R[i - 1])
	Px.put(L, kx, ky, R[i + 1])
	_layer(c, L)

static func _beetle(f: int, seed: int) -> Image:
	var c := Px.img(BW, BH)
	var b := 0 if f % 2 == 0 else -1
	var R: Array = CHITIN
	# tripod A = near front, near hind, far middle; tripod B the other three, half a cycle later
	var pa := f % 4
	var pb := (f + 2) % 4
	_bleg(c, 25, 13 + b, 3, -1, 5, pb, R, 1)
	_bleg(c, 18, 14 + b, 1, 1, 2, pa, R, 1)
	_bleg(c, 11, 13 + b, -3, -1, -5, pb, R, 1)
	# underbody, shell, neck plate, head
	var L := Px.img(BW, BH)
	Px.shaded_ellipse(L, 16.0, 14.5 + b, 10.0, 2.5, R, 0, 1)
	_layer(c, L)
	L = Px.img(BW, BH)
	Px.shaded_ellipse(L, 14.5, 10.5 + b, 11.0, 5.5, R, 1)
	for x in range(5, 25):
		var y := 13 + b - roundi(1.5 * sin(PI * (x - 5) / 19.0))
		Px.tint(L, x, y, P.INK_SOFT)
		Px.tint(L, x, y - 1, R[3])
	Px.put(L, 9, 7 + b, R[4])
	Px.put(L, 10, 7 + b, R[4])
	_layer(c, L)
	L = Px.img(BW, BH)
	Px.shaded_ellipse(L, 24.5, 11.5 + b, 2.8, 3.5, R, 1)
	_layer(c, L)
	L = Px.img(BW, BH)
	Px.shaded_ellipse(L, 28.0, 13.0 + b, 3.0, 2.8, R, 1)
	Px.put(L, 29, 12 + b, BUG_EYE)
	Px.put(L, 28, 12 + b, R[0])
	_layer(c, L)
	L = Px.img(BW, BH)
	var aw: int = [0, 1, 0, -1][f]
	Px.line(L, 28, 10 + b, 30, 7 + b, R[3])
	Px.line(L, 30, 7 + b, 32, 5 + b + aw, R[3])
	Px.line(L, 30, 14 + b, 32, 15 + b, R[3])
	Px.line(L, 30, 15 + b, 31, 16 + b, R[2])
	_layer(c, L)
	# near legs over the body
	_bleg(c, 21, 15 + b, 3, -1, 6, pa, R, 3)
	_bleg(c, 14, 16 + b, 1, 1, 1, pb, R, 3)
	_bleg(c, 7, 15 + b, -3, -1, -5, pa, R, 3)
	# rope straps around the shell, then two sacks on top (one tone picked by the seed)
	L = Px.img(BW, BH)
	Px.line(L, 9, 6 + b, 8, 15 + b, P.ROPE[1])
	Px.line(L, 19, 5 + b, 20, 15 + b, P.ROPE[1])
	_layer(c, L)
	var tone := 3 if Px.hash3(seed, 41, 7) % 2 == 0 else 2
	L = Px.img(BW, BH)
	Px.shaded_ellipse(L, 10.0, 4.5 + b, 4.0, 3.0, P.CANVAS, 0, tone)
	Px.put(L, 7, 2 + b, P.ROPE[1])
	Px.put(L, 8, 2 + b, P.ROPE[2])
	_layer(c, L)
	L = Px.img(BW, BH)
	Px.shaded_ellipse(L, 18.5, 4.0 + b, 4.5, 3.5, P.CANVAS, 0)
	Px.rect(L, 18, 1 + b, 1, 7, P.ROPE[1])
	_layer(c, L)
	_outline(c)
	return c

# --- Cart ------------------------------------------------------------------------------------------

static func _cart(f: int, seed: int) -> Image:
	var c := Px.img(CW, CH)
	var wc := Vector2(CART_AX + 0.5, 20.5)
	# far shaft (behind everything)
	var L := Px.img(CW, CH)
	Px.line(L, 25, 13, 39, 14, P.WOOD[1])
	_layer(c, L)
	# back crate sticking out of the tarp
	L = Px.img(CW, CH)
	_box(L, 2, 6, 7, 6, P.PLANK, 2)
	Px.rect(L, 2, 8, 7, 1, P.PLANK[1])
	Px.line(L, 3, 7, 7, 10, P.PLANK[1])
	Px.put(L, 2, 6, P.METAL[3])
	_layer(c, L)
	# sack peeking out at the front, tied neck
	L = Px.img(CW, CH)
	Px.shaded_ellipse(L, 25.5, 9.5, 3.0, 2.8, P.CANVAS, 0)
	Px.rect(L, 25, 6, 2, 1, P.ROPE[1])
	Px.put(L, 25, 5, P.CANVAS[2])
	Px.put(L, 26, 5, P.CANVAS[1])
	_layer(c, L)
	# tarp over the load: lumpy mound, folds, a patch, criss-cross ropes
	L = Px.img(CW, CH)
	Px.poly(L, PackedVector2Array([Vector2(7, 13), Vector2(7, 7), Vector2(9, 5), Vector2(12, 4),
		Vector2(16, 3), Vector2(19, 4), Vector2(22, 5), Vector2(24, 8), Vector2(25, 13)]), P.CANVAS[1])
	_cel(L, P.CANVAS, 1)
	_tline(L, 12, 6, 11, 12, P.CANVAS[0])
	_tline(L, 20, 6, 22, 12, P.CANVAS[0])
	_tline(L, 13, 5, 12, 11, P.CANVAS[2])
	_tline(L, 9, 6, 10, 9, P.CANVAS[2])
	var px := 16 + Px.hash3(seed, 5, 3) % 3
	Px.rect(L, px, 9, 3, 2, P.CANVAS[2])
	Px.put(L, px + 2, 10, P.CANVAS[0])
	_layer(c, L)
	# ropes tied over the tarp down to the rail (pasted without seams: 1 px cords)
	L = Px.img(CW, CH)
	Px.line(L, 9, 6, 16, 12, P.ROPE[0])
	Px.line(L, 22, 6, 15, 12, P.ROPE[0])
	Px.line(L, 16, 3, 16, 11, P.ROPE[0])
	Px.put(L, 12, 8, P.ROPE[2])
	Px.put(L, 19, 8, P.ROPE[2])
	Px.put(L, 16, 5, P.ROPE[2])
	_mask(c, L)
	# bed side panel with an iron band, tail post
	L = Px.img(CW, CH)
	_box(L, 2, 12, 26, 5, P.PLANK, 2)
	Px.rect(L, 3, 14, 24, 1, P.PLANK[1])
	Px.rect(L, 2, 12, 26, 1, P.PLANK[3])
	Px.rect(L, 22, 12, 1, 5, P.METAL[1])
	Px.put(L, 22, 12, P.METAL[3])
	Px.rect(L, 2, 10, 2, 7, P.WOOD[2])
	Px.put(L, 2, 10, P.WOOD[3])
	_layer(c, L)
	# near shaft, lit top edge
	L = Px.img(CW, CH)
	Px.line(L, 26, 15, 39, 17, P.WOOD[2], 2)
	Px.line(L, 26, 15, 39, 17, P.WOOD[3])
	Px.put(L, 38, 18, P.METAL[2])
	_layer(c, L)
	# wheel: iron tyre, dark inside, six spokes (turned 30 degrees on f1), hub
	L = Px.img(CW, CH)
	Px.ellipse(L, wc.x, wc.y, 6.5, 6.5, P.METAL[1])
	Px.ellipse(L, wc.x, wc.y, 5.5, 5.5, P.WOOD[1])
	Px.ellipse(L, wc.x, wc.y, 4.5, 4.5, P.WOOD[0])
	for k in 3:
		var a := deg_to_rad(30.0 * f + 60.0 * k)
		var d := Vector2(cos(a), sin(a)) * 4.6
		Px.line(L, roundi(wc.x - 0.5 - d.x), roundi(wc.y - 0.5 - d.y), roundi(wc.x - 0.5 + d.x),
			roundi(wc.y - 0.5 + d.y), P.WOOD[3])
	Px.put(L, CART_AX - 3, 15, P.METAL[3])
	Px.put(L, CART_AX - 4, 16, P.METAL[3])
	Px.put(L, CART_AX - 5, 17, P.METAL[2])
	Px.put(L, CART_AX - 2, 14, P.METAL[2])
	Px.rect(L, CART_AX - 1, 19, 3, 3, P.METAL[2])
	Px.put(L, CART_AX - 1, 19, P.METAL[4])
	Px.put(L, CART_AX + 1, 21, P.METAL[1])
	_layer(c, L)
	_outline(c)
	return c
