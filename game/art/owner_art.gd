extends RefCounted
## MP-VIEW (lane mp-view-a): whose colony it is, in a shared world. One owner standard per colony, planted at the
## left edge of its landing tile (colony.home, the crate): a tall pole with a plain flag in the owner's colour
## (Player.COLORS, the same colour as the owner's name over their hero and their marks on the map). Taller than the
## family pennants (CitArt.banner, 22 px) and the public standard (OwnMarks.standard, 24 px), no number or emblem,
## the fly end dipping a row as if in wind: a colony flag, not another ownership mark on a building. Drawn in code
## (DESIGN.md), the outline and pole in the shared palette so it sits in the art; cached per colour.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")

const BANNER_SIZE := Vector2i(17, 34)
const BANNER_ORIGIN := Vector2i(2, 33)      # the pole's foot (Sprite2D offset = -BANNER_ORIGIN, centered off)

static var _cache := {}                     # Color.to_rgba32() -> ImageTexture

static func banner(col: Color) -> ImageTexture:
	var key := col.to_rgba32()
	var t = _cache.get(key)
	if t != null:
		return t
	var im := Px.img(BANNER_SIZE.x, BANNER_SIZE.y)
	for y in range(3, BANNER_SIZE.y):       # the pole, lit on its left
		im.set_pixel(2, y, P.WOOD[3] if y < BANNER_SIZE.y - 2 else P.WOOD[1])
		im.set_pixel(3, y, P.WOOD[1])
	Px.rect(im, 2, 1, 2, 2, P.BRASS[3])     # brass finial
	im.set_pixel(3, 2, P.BRASS[1])
	var hi := col.lightened(0.32)
	var mid := col
	var lo := col.darkened(0.38)
	for x in range(4, 15):                  # the flag: 11 x 9, the fly half one row lower
		var dip := 1 if x >= 10 else 0
		for y in range(3 + dip, 12 + dip):
			var c := mid
			if y == 3 + dip:
				c = hi
			elif y >= 10 + dip or x == 4 or (x == 9 and y > 4 + dip):
				c = lo                      # hem, hoist and the fold where the cloth dips
			im.set_pixel(x, y, c)
	Px.outline(im, P.INK)
	t = ImageTexture.create_from_image(im)
	_cache[key] = t
	return t
