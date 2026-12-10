extends RefCounted
## Courier art (lane letters, 2026-12-10): the letter carrier who walks a letter (and maybe a gift) to another
## colony and home again. Owen: "it needs to be obvious it is a courier though and what colony its from".
## So the courier is not a plain colonist: a tabard and messenger cap in the SENDER's colour, a white letter
## with a red seal held out in front, a leather satchel on the hip, a banner on a pole over the back (sender's
## colour, white envelope emblem) and, when goods ride along, a ribboned gift parcel on the back.
##
## Built on demand by game/courier_layer.gd (not in the shared atlas: nothing is built until the first courier
## walks). House style and helpers from game/art/caravan_art.gd (one INK outline, INK_SOFT seams where parts
## cross, top-left light, cel ramps). Faces RIGHT; the origin is the feet. `build(s, seed)` keeps the art
## recipe contract (s.add(name, Image, origin)) so the set could move into the atlas later:
##   courier/body/<e>/<f>   e 1 = carrying (letter held out), 0 = walking home (arm swings); f 0..3 walk cycle
##   courier/tabard/<e>/<f> tabard + messenger cap for that pose, light grey: modulated to the sender's colour
##   courier/bundle/<f>     the gift parcel on the back (shown while the courier carries goods)
## plus `banner(tint, f)`: the sender's banner on its pole, one image per colour and flap frame (f 0..1).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CA = preload("res://game/art/caravan_art.gd")

const CW := 21
const CH := 28
const CX := 10                     # foot x in the canvas
const CB := 27                     # foot row (the last row)
const FRAMES := 4
## Walk cycle (4 frames, a step every 2): leg x per frame (2 px legs; 0 = under the hip), passing frames rise
## 1 px, the free arm swings against the near leg.
const NEAR_X := [2, 0, -4, -2]
const FAR_X := [-4, -2, 2, 0]
const BOB := [0, -1, 0, -1]
const SWING := [-2, -1, 1, 0]
## The banner: a pole (right column) with a swallowtail cloth streaming back (left) and a white envelope on it.
const BANNER_W := 11
const BANNER_H := 27
## Pole foot from the courier's feet (behind the back; mirrored with the walker). The cloth flies above the cap.
const BANNER_FOOT := Vector2i(-5, -10)
## Gift parcel colours: cream wrap, red ribbon (a gift, never a trade pack).
const WRAP := P.CLOTH_CREAM
const RIBBON := P.CLOTH_RED

static func build(s, _seed: int = 0) -> void:
	for f in FRAMES:
		for e in 2:
			s.add("courier/body/%d/%d" % [e, f], body(f, e), Vector2i(CX, CB))
			s.add("courier/tabard/%d/%d" % [e, f], tabard(f, e), Vector2i(CX, CB))
		s.add("courier/bundle/%d" % f, bundle(f), Vector2i(CX, CB))

static func _img() -> Image:
	return Px.img(CW, CH)

## Leg (2 px) from `top` to the feet, boot with the toe forward.
static func _leg(im: Image, x: int, top: int, R: Array) -> void:
	Px.rect(im, x, top, 2, CB - 1 - top, R[2])
	Px.rect(im, x + 1, top, 1, CB - 1 - top, R[1])
	Px.rect(im, x, CB - 1, 2, 2, P.HAIR[1])
	Px.put(im, x + 2, CB, P.HAIR[1])
	Px.put(im, x, CB - 1, P.HAIR[2])

## The letter: white, a soft V flap, a red wax seal at its point. w x h from (x, y).
static func letter(im: Image, x: int, y: int, w: int = 6, h: int = 4) -> void:
	Px.rect(im, x, y, w, h, P.WHITE)
	Px.rect(im, x, y + h - 1, w, 1, P.PARCHMENT[3])
	var half := w / 2
	for i in range(1, half):
		var r := y + mini(i, h - 2)
		Px.put(im, x + i, r, P.PARCHMENT[1])
		Px.put(im, x + w - 1 - i, r, P.PARCHMENT[1])
	Px.rect(im, x + half - 1, y + mini(half, h - 2), 2, 1, RIBBON[2])

## Body frame f (with the letter held out when e == 1), INK outline baked in.
static func body(f: int, e: int) -> Image:
	return _body(f, e)[0]

## [body, body before its outline, front mask] (the tabard overlay is cut where front parts sit).
static func _body(f: int, e: int) -> Array:
	var x := CX
	var by := CB
	var b: int = BOB[f]
	var pants: Array = P.LEATHER
	var c := _img()
	var front := _img()
	var L := _img()
	# legs: far (darker) then near
	_leg(L, x + FAR_X[f], by - 7 + b, [pants[0], pants[0], pants[1]])
	CA._layer(c, L)
	L = _img()
	_leg(L, x + NEAR_X[f], by - 7 + b, pants)
	CA._layer(c, L)
	# shirt (cream; the tabard covers most of it, the sleeves stay cream)
	L = _img()
	CA._box(L, x - 4, by - 15 + b, 8, 9, P.CLOTH_CREAM, 2)
	CA._layer(c, L)
	# head: hair at the back, eye, nose
	L = _img()
	var hy := by - 21 + b
	CA._box(L, x - 2, hy, 6, 6, P.SKIN, 2)
	Px.put(L, x + 4, hy + 3, P.SKIN[2])
	Px.rect(L, x - 2, hy, 2, 4, P.HAIR[1])
	Px.put(L, x - 2, hy + 4, P.HAIR[0])
	Px.put(L, x + 2, hy + 3, P.INK)
	CA._layer(c, L)
	var face := _img()
	Px.rect(face, x, hy + 2, 4, 4, P.WHITE)
	Px.put(face, x + 4, hy + 3, P.WHITE)
	CA._mask(front, face)
	# cap feather (the cap itself is on the tabard overlay): white quill up the back of the cap
	L = _img()
	Px.put(L, x - 2, hy - 2, P.WHITE)
	Px.put(L, x - 3, hy - 3, P.WHITE)
	Px.put(L, x - 4, hy - 3, P.CLOTH_CREAM[2])
	Px.put(L, x - 4, hy - 4, P.WHITE)
	Px.put(L, x - 5, hy - 4, P.CLOTH_CREAM[2])
	CA._layer(c, L)
	CA._mask(front, L)
	# satchel strap: over the near shoulder down to the bag on the back hip
	L = _img()
	Px.line(L, x + 2, by - 15 + b, x - 3, by - 10 + b, P.LEATHER[1])
	CA._layer(c, L)
	CA._mask(front, L)
	# belt
	L = _img()
	Px.rect(L, x - 4, by - 9 + b, 8, 1, P.LEATHER[1])
	Px.put(L, x + 2, by - 9 + b, P.BRASS[3])
	CA._layer(c, L)
	CA._mask(front, L)
	# the satchel: a big leather bag on the hip, flap with a brass buckle
	L = _img()
	CA._box(L, x - 6, by - 10 + b, 6, 5, P.LEATHER, 2)
	Px.rect(L, x - 6, by - 10 + b, 6, 2, P.LEATHER[3])
	Px.rect(L, x - 6, by - 8 + b, 6, 1, P.LEATHER[1])
	Px.put(L, x - 3, by - 8 + b, P.BRASS[3])
	CA._layer(c, L)
	CA._mask(front, L)
	if e == 1:
		# the near arm held out in front, the letter up in the hand
		L = _img()
		Px.rect(L, x - 1, by - 14 + b, 2, 3, P.CLOTH_CREAM[1])
		Px.put(L, x - 1, by - 14 + b, P.CLOTH_CREAM[2])
		Px.rect(L, x, by - 12 + b, 4, 2, P.CLOTH_CREAM[1])
		Px.rect(L, x, by - 12 + b, 4, 1, P.CLOTH_CREAM[2])
		Px.rect(L, x + 4, by - 13 + b, 2, 2, P.SKIN[2])
		Px.put(L, x + 4, by - 13 + b, P.SKIN[3])
		CA._layer(c, L)
		CA._mask(front, L)
		L = _img()
		letter(L, x + 4, by - 17 + b)
		CA._layer(c, L)
		CA._mask(front, L)
		L = _img()                          # the thumb over the letter's corner
		Px.put(L, x + 5, by - 14 + b, P.SKIN[3])
		CA._layer(c, L)
		CA._mask(front, L)
	else:
		# walking home: the near arm swings against the near leg
		var sw: int = SWING[f]
		L = _img()
		Px.rect(L, x - 1 + sw, by - 14 + b, 2, 4, P.CLOTH_CREAM[1])
		Px.put(L, x - 1 + sw, by - 14 + b, P.CLOTH_CREAM[2])
		Px.rect(L, x - 1 + sw, by - 10 + b, 2, 2, P.SKIN[2])
		CA._layer(c, L)
		CA._mask(front, L)
	var raw := c.duplicate() as Image
	CA._outline(c)
	return [c, raw, front]

## Tabard and messenger cap overlay, frame f of pose e (light grey ramp; the layer modulates it to the sender's
## colour). Cut where that pose's front parts sit (face, feather, strap, belt, satchel, arm, letter).
static func tabard(f: int, e: int) -> Image:
	var x := CX
	var by := CB
	var b: int = BOB[f]
	var hy := by - 21 + b
	var k := _img()
	# tabard: shoulders to the thigh, a split hem
	Px.rect(k, x - 4, by - 15 + b, 8, 8, CA.GREY[2])
	Px.rect(k, x - 3, by - 7 + b, 2, 1, CA.GREY[2])
	Px.rect(k, x + 1, by - 7 + b, 2, 1, CA.GREY[2])
	# messenger cap: a round crown with a brim out over the brow
	Px.ellipse(k, x + 0.5, hy - 0.5, 3.6, 2.2, CA.GREY[2])
	Px.rect(k, x - 3, hy, 7, 2, CA.GREY[2])
	Px.rect(k, x + 2, hy + 1, 4, 1, CA.GREY[2])
	CA._cel(k, CA.GREY, 2)
	CA._tline(k, x - 2, by - 14 + b, x - 2, by - 8 + b, CA.GREY[1])   # a fold down the back
	var parts: Array = _body(f, e)
	return CA._overlay(k, parts[1], parts[2])

## Gift parcel on the back, frame f (bobs with the body). Cream wrap, red ribbon cross, a bow on top.
static func bundle(f: int) -> Image:
	var x := CX
	var by := CB
	var b: int = BOB[f]
	var im := _img()
	var px0 := x - 10
	var py0 := by - 19 + b
	CA._box(im, px0, py0, 7, 7, WRAP, 2)
	Px.rect(im, px0 + 3, py0, 1, 7, RIBBON[2])
	Px.rect(im, px0, py0 + 3, 7, 1, RIBBON[2])
	Px.put(im, px0 + 3, py0 + 3, RIBBON[3])
	# the bow
	Px.put(im, px0 + 1, py0 - 2, RIBBON[2])
	Px.put(im, px0 + 2, py0 - 1, RIBBON[2])
	Px.put(im, px0 + 1, py0 - 1, RIBBON[1])
	Px.put(im, px0 + 3, py0 - 1, RIBBON[3])
	Px.put(im, px0 + 4, py0 - 1, RIBBON[2])
	Px.put(im, px0 + 5, py0 - 2, RIBBON[2])
	Px.put(im, px0 + 5, py0 - 1, RIBBON[1])
	CA._outline(im)
	return im

## The sender's banner on its pole, frame f 0..1 (the cloth flaps as the courier walks). Pole = the right
## column, foot = the bottom row; the swallowtail cloth streams left; a white envelope on the colour field.
static func banner(tint: Color, f: int) -> Image:
	var im := Image.create(BANNER_W, BANNER_H, false, Image.FORMAT_RGBA8)
	var px := BANNER_W - 1
	for y in range(1, BANNER_H):
		im.set_pixel(px, y, P.WOOD[1] if y > 1 else P.WOOD[2])
	im.set_pixel(px, 0, P.BRASS[3])            # finial
	var lit := tint.lightened(0.18)
	var dark := tint.darkened(0.32)
	var top := 2
	var rows := 9
	for r in rows:
		var y := top + r
		var len := px - 1 + (f if r % 2 == 1 else 0)
		if r >= 3 and r <= 5:                  # the swallowtail notch
			len -= 2 - absi(r - 4)
		var x0 := px - len
		for x in range(x0, px):
			var c := lit if r < 3 else (tint if r < 6 else dark)
			if x == x0 or r == 0 or r == rows - 1:
				c = P.INK
			im.set_pixel(x, y, c)
	# the envelope emblem: 5 x 4, centred on the field's solid part
	var ex := px - 7
	var ey := top + 2
	for yy in 4:
		for xx in 5:
			im.set_pixel(ex + xx, ey + yy, P.WHITE)
	im.set_pixel(ex + 1, ey + 1, P.INK_SOFT)
	im.set_pixel(ex + 3, ey + 1, P.INK_SOFT)
	im.set_pixel(ex + 2, ey + 2, RIBBON[2])
	for xx in 5:
		im.set_pixel(ex + xx, ey + 3, P.PARCHMENT[3])
	return im
