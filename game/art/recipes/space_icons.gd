extends RefCounted
## SPACE: two HUD icons. Naming contract:
##   icon/launch_pad (Build dock, map, tech card), icon/rocket (Space flight's tech card)      16x16, origin (8, 8)
## Same rules as levels_icons.gd. Appended last in Art.RECIPES, so every sprite drawn before stays identical.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const I = preload("res://game/art/recipes/icons.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")

const N := 16
const ORIGIN := Vector2i(8, 8)

static func build(s, seed: int) -> void:
	var _unused := seed
	s.add("icon/launch_pad", IFX._ink(_pad_icon()), ORIGIN)
	s.add("icon/rocket", IFX._ink(_rocket_icon()), ORIGIN)

## The launch pad: a small rocket beside its red tower on a slab of concrete.
static func _pad_icon() -> Image:
	var im := Px.img(N, N)
	var slab := Px.img(N, N)
	Px.rect(slab, 1, 11, 14, 3, P.GRAVEL[2])
	Px.rect(slab, 1, 11, 14, 1, P.GRAVEL[3])
	Px.rect(slab, 1, 13, 14, 1, P.GRAVEL[1])
	I._layer(im, slab)
	var tower := Px.img(N, N)
	Px.rect(tower, 11, 2, 3, 10, P.ROOF[2])
	Px.rect(tower, 11, 2, 1, 10, P.ROOF[3])
	for y in [4, 7, 10]:
		Px.put(tower, 12, y, P.ROOF[0])
	Px.rect(tower, 9, 5, 2, 1, P.ROOF[2])          # the arm to the rocket
	I._layer(im, tower)
	I._layer(im, _body(3, 1, 5, 11))
	return im

## Space flight: one big rocket with its fire under it.
static func _rocket_icon() -> Image:
	var im := Px.img(N, N)
	var fire := Px.img(N, N)
	Px.rect(fire, 6, 11, 4, 2, P.FIRE[3])
	Px.rect(fire, 7, 13, 2, 1, P.FIRE[2])
	Px.rect(fire, 7, 11, 2, 1, P.FIRE[4])
	I._layer(im, fire)
	var fins := Px.img(N, N)
	Px.poly(fins, I._pts([5, 7, 5, 11, 2, 11, 2, 10]), P.ROOF[2])
	Px.poly(fins, I._pts([10, 7, 10, 11, 13, 11, 13, 10]), P.ROOF[1])
	I._layer(im, fins)
	I._layer(im, _body(5, 1, 6, 10))
	return im

## A white rocket: pointed red nose, a round window, the right side in shade.
static func _body(x: int, y: int, w: int, h: int) -> Image:
	var b := Px.img(N, N)
	Px.rect(b, x, y + 3, w, h - 3, P.METAL[4])
	Px.rect(b, x + w - 2, y + 3, 2, h - 3, P.METAL[3])
	Px.rect(b, x + 1, y + 1, w - 2, 2, P.ROOF[2])
	Px.rect(b, x + 2, y, w - 4, 1, P.ROOF[3])
	Px.rect(b, x + w / 2 - 1, y + 4, 2, 2, P.ICE[2])
	return b
