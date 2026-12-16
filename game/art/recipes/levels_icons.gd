extends RefCounted
## v0.2.4 building levels (LV-B): HUD icons for the five goods the level recipes added. Naming contract:
##   icon/bricks, icon/concrete, icon/glass, icon/electronics, icon/space alloy
##                                                           16x16, origin (8, 8)   (Defs.RES_NAMES 22..26)
## Same rules as icons.gd / modern_icons.gd: palette colours only, one INK outline per silhouette, INK_SOFT
## seams between parts, light from the top-left, art inside the 14x14 box (pixels 1..14).
## Appended last in Art.RECIPES, so every sprite drawn before stays identical.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const I = preload("res://game/art/recipes/icons.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")

const N := 16
const ORIGIN := Vector2i(8, 8)

static func build(s, seed: int) -> void:
	var _unused := seed
	s.add("icon/bricks", IFX._ink(_bricks_icon()), ORIGIN)
	s.add("icon/concrete", IFX._ink(_concrete_icon()), ORIGIN)
	s.add("icon/glass", IFX._ink(_glass_icon()), ORIGIN)
	s.add("icon/electronics", IFX._ink(_electronics_icon()), ORIGIN)
	s.add("icon/space alloy", IFX._ink(_space_alloy_icon()), ORIGIN)

## One fired brick seen from the front-top: a lit top face, the face, a darker end. Rows are 3 px tall.
static func _brick(x: int, y: int, w: int) -> Image:
	var b := Px.img(N, N)
	Px.rect(b, x, y, w, 3, P.ROOF[2])
	Px.rect(b, x, y, w, 1, P.ROOF[3])             # lit top edge
	Px.rect(b, x, y + 2, w, 1, P.ROOF[1])         # shadowed lower edge
	Px.rect(b, x + w - 1, y, 1, 3, P.ROOF[1])     # right end in shade
	Px.put(b, x, y, P.ROOF[4])                    # catch-light on the corner
	return b

## Bricks: a little bonded stack, three courses, the middle course offset by half a brick.
static func _bricks_icon() -> Image:
	var im := Px.img(N, N)
	for c in [[1, 11, 7], [8, 11, 7], [4, 8, 7], [11, 8, 3], [1, 8, 3], [3, 5, 7], [10, 5, 4]]:
		I._layer(im, _brick(c[0], c[1], c[2]))
	Px.put(im, 6, 13, P.ROOF[0])                  # a chip in the bottom course
	return im

## Concrete: a grey cinder block with two dark cores, standing on a lighter cast top face.
static func _concrete_icon() -> Image:
	var im := Px.img(N, N)
	var top := Px.img(N, N)
	Px.poly(top, I._pts([3, 3, 14, 3, 12, 6, 1, 6]), P.GRAVEL[3])
	Px.rect(top, 4, 4, 3, 1, P.GRAVEL[2])         # the cores seen from above
	Px.rect(top, 9, 4, 3, 1, P.GRAVEL[2])
	I._layer(im, top)
	var face := Px.img(N, N)
	Px.rect(face, 1, 6, 11, 8, P.GRAVEL[2])
	Px.rect(face, 1, 6, 11, 1, P.GRAVEL[3])
	Px.rect(face, 1, 13, 11, 1, P.GRAVEL[1])
	Px.rect(face, 3, 8, 3, 4, P.STONE[0])         # two dark cores
	Px.rect(face, 8, 8, 3, 4, P.STONE[0])
	Px.rect(face, 3, 8, 3, 1, P.STONE[1])
	Px.rect(face, 8, 8, 3, 1, P.STONE[1])
	Px.put(face, 2, 12, P.GRAVEL[1])              # pitted cast surface
	Px.put(face, 10, 7, P.GRAVEL[1])
	I._layer(im, face)
	var side := Px.img(N, N)
	Px.poly(side, I._pts([12, 6, 14, 3, 14, 11, 12, 13]), P.GRAVEL[1])
	I._layer(im, side)
	return im

## Glass: a pale blue pane in a thin brass frame, leaning, with two white glints across it.
static func _glass_icon() -> Image:
	var im := Px.img(N, N)
	var frame := Px.img(N, N)
	Px.rect(frame, 2, 1, 12, 14, P.BRASS[1])
	Px.rect(frame, 2, 1, 12, 1, P.BRASS[3])
	Px.rect(frame, 2, 1, 1, 14, P.BRASS[2])
	I._layer(im, frame)
	var pane := Px.img(N, N)
	Px.rect(pane, 4, 3, 8, 10, P.ICE[1])
	Px.rect(pane, 4, 3, 8, 2, P.ICE[2])
	Px.rect(pane, 10, 3, 2, 10, P.ICE[0])         # shaded right side of the pane
	Px.line(pane, 5, 9, 9, 5, P.ICE[3])           # glints
	Px.line(pane, 6, 11, 10, 7, P.ICE[3])
	Px.put(pane, 5, 4, P.WHITE)
	Px.put(pane, 9, 5, P.WHITE)
	I._layer(im, pane)
	return im

## Electronics: a black chip with silver legs on a green circuit board edge, one brass trace lit.
static func _electronics_icon() -> Image:
	var im := Px.img(N, N)
	var board := Px.img(N, N)
	Px.rect(board, 1, 9, 14, 6, P.LEAF[1])
	Px.rect(board, 1, 9, 14, 1, P.LEAF[2])
	Px.rect(board, 1, 14, 14, 1, P.LEAF[0])
	Px.line(board, 2, 12, 13, 12, P.BRASS[2])     # copper trace
	Px.put(board, 2, 12, P.BRASS[3])
	Px.put(board, 13, 12, P.BRASS[1])
	I._layer(im, board)
	var legs := Px.img(N, N)
	for x in [4, 6, 8, 10]:
		Px.rect(legs, x, 1, 1, 2, P.METAL[3])
		Px.rect(legs, x, 10, 1, 2, P.METAL[2])
	I._layer(im, legs)
	var chip := Px.img(N, N)
	Px.rect(chip, 3, 3, 9, 7, P.STALKER[1])
	Px.rect(chip, 3, 3, 9, 1, P.STALKER[2])
	Px.rect(chip, 3, 3, 1, 7, P.STALKER[2])
	Px.rect(chip, 11, 3, 1, 7, P.STALKER[0])
	Px.put(chip, 5, 5, P.METAL[3])                # pin-one dot
	Px.rect(chip, 7, 6, 3, 1, P.STALKER[3])       # printed mark
	I._layer(im, chip)
	return im

## Space alloy: a bevelled ingot with a cold violet-silver sheen and a four-point star glint.
static func _space_alloy_icon() -> Image:
	var im := Px.img(N, N)
	var body := Px.img(N, N)
	Px.rect(body, 1, 9, 14, 5, P.STALKER[2])
	Px.rect(body, 1, 13, 14, 1, P.STALKER[1])
	Px.rect(body, 14, 9, 1, 5, P.STALKER[1])
	I._layer(im, body)
	var top := Px.img(N, N)
	Px.poly(top, I._pts([4, 5, 12, 5, 14, 8, 1, 8]), P.ICE[2])
	Px.rect(top, 4, 5, 9, 1, P.METAL[4])
	Px.rect(top, 3, 7, 4, 1, P.ICE[3])
	I._layer(im, top)
	var star := Px.img(N, N)
	Px.rect(star, 11, 1, 1, 5, P.WHITE)
	Px.rect(star, 9, 3, 5, 1, P.WHITE)
	Px.put(star, 11, 3, P.ICE[3])
	I._layer(im, star)
	return im
