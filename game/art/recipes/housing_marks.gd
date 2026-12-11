extends RefCounted
## v0.2.1 housing marks (H2 art, research/housing-plan.md section 2.6): the little signs and plaques that
## tell you at a glance who owns a house and whether it is on the market. Not a registered recipe: the
## view (H3) calls these at runtime with the owner's / tenant's crest ramp (CitizensArt.ramp(n), 4 tones
## dark -> light) and caches the result per family.
##   sale_sign(ramp, number)   "For sale": a yard sign on an upright post, a big brass COIN on top with a
##                             little house stamped in it, the owner's crest board with the family number
##   rent_sign(ramp, number)   "For rent": a gallows post with the owner's crest board hanging from the
##                             arm and a big brass KEY dangling at the arm's tip (a different silhouette)
##   door_crest(ramp)          the tenant's crest: a small brass-rimmed shield on the house door
## Pass number <= 0 (and PUBLIC_RAMP) for a public house: a slate board with a brass hall glyph instead
## of a family number (housing-plan 2.7: public = the government's brass).
## Same art rules as the buildings: chunky parts each outlined in INK, light from the top-left.
## Anchors: put a sign's origin (its post foot) at building origin + SIGN_AT[kind]; put the crest's
## origin (its top-centre) at building origin + CREST_AT[kind]. The front-left corner of every footprint
## stays free for the flag pole (own_marks), so the signs stand front-right.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")

const SALE_SIZE := Vector2i(15, 27)
const SALE_ORIGIN := Vector2i(7, 25)        # post foot
const RENT_SIZE := Vector2i(23, 27)
const RENT_ORIGIN := Vector2i(3, 25)        # post foot
const CREST_SIZE := Vector2i(9, 10)
const CREST_ORIGIN := Vector2i(4, 0)        # top-centre (the outline row above the brass rim)
## Sign post foot relative to the building's origin: out on the lawn just past the front-right wall corner,
## so the sign's silhouette reads against the ground instead of the wall.
const SIGN_AT := {"house": Vector2i(30, 3), "stone_house": Vector2i(46, 3), "shelter": Vector2i(30, 3)}
## Crest top-centre relative to the building's origin: over the door arch, like arms over a doorway.
const CREST_AT := {"house": Vector2i(0, -34), "stone_house": Vector2i(0, -38)}
## The government's slate for public houses (use with number <= 0).
const PUBLIC_RAMP := [Color("#2c2f45"), Color("#474e69"), Color("#6b7690"), Color("#98a6b8")]
const CLEAR := Color(0, 0, 0, 0)
## 3x5 digits, one int per row, bit 2 = left column (same font as CitizensArt.DIGITS).
const DIGITS := [
	[7, 5, 5, 5, 7], [2, 6, 2, 2, 7], [7, 1, 7, 4, 7], [7, 1, 3, 1, 7], [5, 5, 7, 1, 1],
	[7, 4, 7, 1, 7], [7, 4, 7, 5, 7], [7, 1, 1, 2, 2], [7, 5, 7, 5, 7], [7, 5, 7, 1, 7],
]
## Brass hall (pediment and columns) for the public board, 7 x 5.
const HALL := ["...X...", ".XXXXX.", ".X.X.X.", ".X.X.X.", "XXXXXXX"]

## "For sale": coin on top, crest board with the family number, wooden post.
static func sale_sign(ramp: Array, number: int) -> Image:
	var im := Px.img(SALE_SIZE.x, SALE_SIZE.y)
	var post := B._lay(im)
	B._post(post, 6, 10, 3, 16, P.WOOD)
	Px.rect(post, 6, 24, 3, 2, P.WOOD[1])
	B._stamp(im, post)
	var board := B._lay(im)
	_board(board, 1, 13, 13, 9, ramp, number)
	B._stamp(im, board)
	var coin := B._lay(im)
	_coin(coin, 2, 1)
	B._stamp(im, coin)
	return im

## "For rent": gallows post, crest board on two chains, a brass key hanging from the arm's tip.
static func rent_sign(ramp: Array, number: int) -> Image:
	var im := Px.img(RENT_SIZE.x, RENT_SIZE.y)
	var post := B._lay(im)
	B._post(post, 2, 1, 3, 25, P.WOOD)
	Px.rect(post, 2, 24, 3, 2, P.WOOD[1])
	B._box(post, 2, 1, 20, 3, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(post, 21, 1, 1, 3, P.WOOD[1])
	B._stamp(im, post)
	var chain := B._lay(im)
	for cx: int in [6, 14]:
		Px.rect(chain, cx, 4, 1, 2, P.METAL[2])
	Px.rect(chain, 19, 4, 1, 2, P.METAL[2])
	B._stamp(im, chain)
	var board := B._lay(im)
	_board(board, 5, 6, 11, 9, ramp, number)
	B._stamp(im, board)
	var key := B._lay(im)
	_key(key, 17, 6)
	B._stamp(im, key)
	return im

## The tenant's crest: a 7 x 8 shield in the family's colour with a brass rim (+ INK outline).
static func door_crest(ramp: Array) -> Image:
	var im := Px.img(CREST_SIZE.x, CREST_SIZE.y)
	var l := B._lay(im)
	var b: Array = P.BRASS
	# brass shield: square top, pointed foot
	Px.rect(l, 1, 1, 7, 5, b[2])
	Px.rect(l, 2, 6, 5, 1, b[2])
	Px.rect(l, 3, 7, 3, 1, b[2])
	Px.put(l, 4, 8, b[2])
	Px.rect(l, 1, 1, 7, 1, b[3])
	Px.rect(l, 1, 1, 1, 5, b[3])
	Px.rect(l, 7, 2, 1, 4, b[1])
	Px.put(l, 6, 6, b[1])
	Px.put(l, 5, 7, b[1])
	# the family's field: lit left, shaded right
	Px.rect(l, 2, 2, 5, 4, ramp[2])
	Px.rect(l, 3, 6, 3, 1, ramp[2])
	Px.put(l, 4, 7, ramp[2])
	Px.rect(l, 2, 2, 1, 4, ramp[3])
	Px.rect(l, 3, 2, 3, 1, ramp[3])
	Px.rect(l, 6, 3, 1, 3, ramp[1])
	Px.put(l, 5, 6, ramp[1])
	B._stamp(im, l)
	return im

# --- parts -------------------------------------------------------------------------------------------------

## Crest board (w x h at x, y): lit top/left, dark bottom/right, brass nails, the family number (or the
## brass hall for a public board) centred.
static func _board(im: Image, x: int, y: int, w: int, h: int, ramp: Array, number: int) -> void:
	B._box(im, x, y, w, h, ramp[3], ramp[2], ramp[0])
	Px.rect(im, x + 1, y + h - 2, w - 2, 1, ramp[1])
	if number <= 0:
		Px.rect(im, x, y, w, 1, P.BRASS[3])
		Px.rect(im, x, y + h - 1, w, 1, P.BRASS[1])
		_glyph(im, x + (w - 7) / 2, y + 2, HALL, P.BRASS[3])
		return
	Px.put(im, x + 1, y + 1, P.BRASS[3])
	Px.put(im, x + w - 2, y + 1, P.BRASS[3])
	var ink: Color = P.WHITE if _lum(ramp[2]) < 0.55 else P.INK
	var s := str(number)
	if s.length() * 4 - 1 > w - 2:
		s = s.substr(s.length() - 2)
	var tw := s.length() * 4 - 1
	var dx := x + (w - tw) / 2
	for i in s.length():
		_digit(im, dx + i * 4, y + 2, int(s[i]), ink)

## 11 x 11 brass coin with a little house stamped in it, top-left at (x, y).
static func _coin(im: Image, x: int, y: int) -> void:
	var b: Array = P.BRASS
	Px.rect(im, x + 3, y, 5, 11, b[2])
	Px.rect(im, x + 2, y + 1, 7, 9, b[2])
	Px.rect(im, x + 1, y + 2, 9, 7, b[2])
	Px.rect(im, x, y + 3, 11, 5, b[2])
	# rim: lit top-left, dark bottom-right
	Px.rect(im, x + 3, y, 5, 1, b[3])
	Px.put(im, x + 2, y + 1, b[3])
	Px.put(im, x + 1, y + 2, b[3])
	Px.rect(im, x, y + 3, 1, 5, b[3])
	Px.rect(im, x + 3, y + 10, 5, 1, b[1])
	Px.put(im, x + 8, y + 9, b[1])
	Px.put(im, x + 9, y + 8, b[1])
	Px.rect(im, x + 10, y + 3, 1, 5, b[1])
	Px.put(im, x + 2, y + 3, b[4])
	Px.put(im, x + 3, y + 2, b[4])
	# stamped house: roof, walls, door
	Px.put(im, x + 5, y + 2, b[0])
	Px.rect(im, x + 4, y + 3, 3, 1, b[0])
	Px.rect(im, x + 3, y + 4, 5, 1, b[0])
	Px.rect(im, x + 4, y + 5, 3, 3, b[1])
	Px.rect(im, x + 5, y + 6, 1, 2, b[0])

## Brass key hanging bow-up: ring 5 x 5 at (x, y), shaft down the middle, two teeth to the left.
static func _key(im: Image, x: int, y: int) -> void:
	var b: Array = P.BRASS
	Px.rect(im, x + 1, y, 3, 5, b[2])
	Px.rect(im, x, y + 1, 5, 3, b[2])
	im.set_pixel(x + 2, y + 2, CLEAR)
	Px.rect(im, x + 1, y, 3, 1, b[3])
	Px.rect(im, x, y + 1, 1, 3, b[3])
	Px.rect(im, x + 4, y + 1, 1, 3, b[1])
	Px.rect(im, x + 1, y + 4, 3, 1, b[1])
	# shaft and bit
	Px.rect(im, x + 2, y + 5, 2, 9, b[2])
	Px.rect(im, x + 2, y + 5, 1, 9, b[3])
	Px.rect(im, x, y + 10, 2, 2, b[2])
	Px.rect(im, x, y + 13, 2, 1, b[1])
	Px.rect(im, x + 1, y + 13, 1, 1, b[2])
	Px.rect(im, x, y + 10, 2, 1, b[3])

static func _digit(im: Image, x: int, y: int, d: int, c: Color) -> void:
	var rows: Array = DIGITS[clampi(d, 0, 9)]
	for ry in 5:
		for k in 3:
			if (int(rows[ry]) >> (2 - k)) & 1:
				Px.put(im, x + k, y + ry, c)

static func _glyph(im: Image, x: int, y: int, rows: Array, c: Color) -> void:
	for ry in rows.size():
		var row: String = rows[ry]
		for rx in row.length():
			if row[rx] == "X":
				Px.put(im, x + rx, y + ry, c)

static func _lum(c: Color) -> float:
	return c.r * 0.299 + c.g * 0.587 + c.b * 0.114
