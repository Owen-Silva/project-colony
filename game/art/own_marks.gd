extends RefCounted
## Lane pub-priv: one look for who owns a thing in a citizens world, shared by the world marks, the command-mode
## overlay, the tooltips and the menus. BRASS = public (the government's: the works crew work there); the family
## CREST = private (that family's: the government can't use it). The shape differs too, not only the colour, so it
## reads colour-blind and next to the wheat / fire crests: the public mark is a slate standard hanging square from a
## brass crossbar, brass-bordered, a brass pillared hall on it, cut to a point below; a family's is the sideways
## swallowtail pennant with its number (CitArt.banner). Same pole, same foot, same corner of the footprint: one
## place to look. All drawn in code (DESIGN.md), cached per process.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const CitArt = preload("res://game/art/citizens_art.gd")

const STANDARD_SIZE := Vector2i(14, 24)
const STANDARD_ORIGIN := Vector2i(1, 23)    # the pole's foot (as CitArt.BANNER_ORIGIN)
const CHIP_SIZE := Vector2i(11, 13)         # menu chips (public seal banner / family pennant), outline included

const PUBLIC_WORD := "Public"
const FAMILY_WORD := "Family"
const PUBLIC_LINE := "Public - the government's. Your works crew work here."
const PUBLIC_LINE_NO_JOBS := "Public - the government's."   # lane simp-b: a finished store / crate has no crew places
# polish-1210 (lead: one clear line on a private building: it is private, who runs it, the government can't set its work)
const SITE_LINE := "Family %d is building this. The government can't set its work."   # map-1222: not finished yet
const PRIVATE_LINE := "Private - run by Family %d. The government can't set its work."
const PRIVATE_GONE_LINE := "Private - its family is gone. The government can't set its work."   # own != 0, household dissolved
const CREW_NO_LINE := "Your works crew can't work here: it's Family %d's."                # crew selected, private thing
const CREW_NO_GONE_LINE := "Your works crew can't work here: it's private."
# Lane owner-panel: the economy's buildings (OwnershipView.owner_kind). The "_NO_NAME" lines: the company has left the
# books (its number may already be another company's), so no name is shown rather than a wrong one.
const COMPANY_LINE := "Company: %s. It hires its own staff."
const COMPANY_LINE_NO_NAME := "Company building. The company hires its own staff."
const CLOSED_LINE := "Closed company: %s. You can remove it, with no refund."
const CLOSED_LINE_NO_NAME := "Closed company. You can remove it, with no refund."
const STATE_WORK_LINE := "Public work: the government ordered it. No crew can be sent here."
const COMPANY_TEXT := Color("#474e69")   # a company has no crest: its line is plain stone, no chip (palette STONE[1])
const CREW_NO_COMPANY_LINE := "Your works crew can't work here: a company runs it."
const CREW_NO_CLOSED_LINE := "Your works crew can't work here: the company closed."
const CREW_NO_STATE_WORK_LINE := "Your works crew can't work here."
const PUBLIC_TEXT := Color("#a3632a")       # BRASS[1]: the word on parchment
const PUBLIC_TEXT_DARK := Color("#ffd86b")  # BRASS[3]: the word on dark wood / in the world
const PUBLIC_LINE_COLOR := Color("#dc9e36") # BRASS[2]: footprint outline in command mode
const FAMILY_TEXT := Color("#8c2438")       # CLOTH_RED[1]: the generic family word on parchment

static var _std: ImageTexture
static var _pub_chip: ImageTexture
static var _fam_chips := {}

## The public standard (STANDARD_SIZE, pin it at STANDARD_ORIGIN): wood pole, brass finial and crossbar, slate cloth
## with a brass border and a brass pillared hall (the Government icon's hall), cut to a point below.
static func standard() -> ImageTexture:
	if _std != null:
		return _std
	var im := Px.img(STANDARD_SIZE.x, STANDARD_SIZE.y)
	for y in range(3, 24):
		im.set_pixel(1, y, P.WOOD[3] if y < 23 else P.WOOD[1])
		im.set_pixel(2, y, P.WOOD[1])
	Px.rect(im, 1, 1, 2, 2, P.BRASS[3])
	im.set_pixel(2, 2, P.BRASS[1])
	_cloth(im, 3, 5, 10, 13)
	Px.rect(im, 1, 3, 12, 1, P.BRASS[3])        # crossbar, lit top
	Px.rect(im, 3, 4, 10, 1, P.BRASS[1])
	im.set_pixel(12, 3, P.BRASS[4])
	_hall(im, 5, 7)
	Px.outline(im, P.INK)
	_std = ImageTexture.create_from_image(im)
	return _std

## Menu chip for public works: the standard's cloth alone (crossbar, slate, brass border, the hall).
static func public_chip() -> ImageTexture:
	if _pub_chip != null:
		return _pub_chip
	var im := Px.img(CHIP_SIZE.x, CHIP_SIZE.y)
	_cloth(im, 1, 2, 9, 6)
	Px.rect(im, 1, 1, 9, 1, P.BRASS[3])
	# a small hall: apex, roof, lintel, three columns, base
	im.set_pixel(5, 3, P.BRASS[4])
	Px.rect(im, 4, 4, 3, 1, P.BRASS[3])
	Px.rect(im, 3, 5, 5, 1, P.BRASS[2])
	for x in [3, 5, 7]:
		Px.rect(im, x, 6, 1, 2, P.BRASS[3])
	Px.rect(im, 3, 8, 5, 1, P.BRASS[2])
	Px.outline(im, P.INK)
	_pub_chip = ImageTexture.create_from_image(im)
	return _pub_chip

## Menu chip for family-built / family-owned things: a short pole and a swallowtail pennant in a crest (n > 0: that
## family's crest; 0: a generic heraldic red, for "families" in general).
static func family_chip(n: int = 0) -> ImageTexture:
	if _fam_chips.has(n):
		return _fam_chips[n]
	var r: Array = CitArt.ramp(n) if n > 0 else P.CLOTH_RED
	var im := Px.img(CHIP_SIZE.x, CHIP_SIZE.y)
	for y in range(2, 12):
		im.set_pixel(1, y, P.WOOD[3] if y < 11 else P.WOOD[1])
	im.set_pixel(1, 1, P.BRASS[3])
	for y in range(2, 9):
		for x in range(2, 10):
			if (x == 9 and y >= 4 and y <= 6) or (x == 8 and y == 5):
				continue                                  # the swallowtail notch
			var tone := 2
			if y == 2:
				tone = 3
			elif y >= 8 or x == 2:
				tone = 1
			im.set_pixel(x, y, r[tone])
	Px.outline(im, P.INK)
	var t := ImageTexture.create_from_image(im)
	_fam_chips[n] = t
	return t

## Lane pub-priv: the world mark of a private thing whose family is gone (own != 0, the household dissolved): the
## family pennant's shape (CitArt.banner, BANNER_SIZE, pin it at BANNER_ORIGIN) in faded stone, no number.
static var _vacant: ImageTexture
static func vacant_banner() -> ImageTexture:
	if _vacant != null:
		return _vacant
	var im := Px.img(CitArt.BANNER_SIZE.x, CitArt.BANNER_SIZE.y)
	for y in range(3, 22):
		im.set_pixel(1, y, P.WOOD[3] if y < 21 else P.WOOD[1])
		im.set_pixel(2, y, P.WOOD[1])
	Px.rect(im, 1, 1, 2, 2, P.BRASS[3])
	im.set_pixel(2, 2, P.BRASS[1])
	for y in range(3, 13):
		for x in range(3, 13):
			if (x == 12 and y >= 6 and y <= 9) or (x == 11 and y >= 7 and y <= 8):
				continue                              # the swallowtail notch
			var tone := 2
			if y == 3:
				tone = 3
			elif y >= 11 or x == 3:
				tone = 1
			im.set_pixel(x, y, P.STONE[tone])
	Px.outline(im, P.INK)
	_vacant = ImageTexture.create_from_image(im)
	return _vacant

## Slate cloth x0..x0+w-1, body rows y0..y0+h-1, then cut to a point below; a brass border on its edge.
static func _cloth(im: Image, x0: int, y0: int, w: int, h: int) -> void:
	var cells := {}
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			cells[Vector2i(x, y)] = true
	var inset := 1
	var y := y0 + h
	while inset * 2 < w:
		for x in range(x0 + inset, x0 + w - inset):
			cells[Vector2i(x, y)] = true
		inset += 1
		y += 1
	for c in cells:
		var edge := false
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, 1)]:
			if not cells.has(c + d):
				edge = true
		var col: Color
		if edge:
			col = P.BRASS[3] if c.x == x0 else P.BRASS[2]
		else:
			col = P.STONE[2] if c.x == x0 + 1 else (P.STONE[0] if not cells.has(c + Vector2i(0, 2)) else P.STONE[1])
		im.set_pixel(c.x, c.y, col)

## The pillared hall, 6 x 8 px at (x, y): apex, roof, lintel, three columns, base.
static func _hall(im: Image, x: int, y: int) -> void:
	Px.rect(im, x + 2, y, 2, 1, P.BRASS[4])
	Px.rect(im, x + 1, y + 1, 4, 1, P.BRASS[3])
	Px.rect(im, x, y + 2, 6, 1, P.BRASS[2])
	for cx in [x, x + 2, x + 3, x + 5]:
		Px.rect(im, cx, y + 3, 1, 3, P.BRASS[3] if cx != x + 3 else P.BRASS[2])
	Px.rect(im, x, y + 6, 6, 1, P.BRASS[2])
	Px.rect(im, x - 1, y + 7, 8, 1, P.BRASS[1])

# --- v0.2.1 pennant: the big family flag, flown high (lane v021-pennant) --------------------------------------------
## Owen: "there needs to be an obvious thing so you can tell public stuff from private stuff the government cant use".
## A private building flies its family's flag from the TOP of a pole above its roofline: the workshop art's own bare
## pole (IndustryArt.FLAG_POLE), or flag_pole(h) planted at the footprint's front-left corner for other art. The flag
## is the family swallowtail at ~1.7x the old pennant (cloth 18 x 15 vs 10 x 10), its number in double-size digits,
## an INK rim all round. Same image, size and spot with citizens on (citizen_view) and off (colony_view).
##   flag image top-left = pole top - FLAG_HOIST (as IndustryArt.FLAG_HOIST: the cloth's top-left pixel sits right
##   beside the pole's top); column 0 stays clear so the pole shows through. Scale pivot = FLAG_ANCHOR (the hoist's
##   lower end), so zoomed out the flag grows up and out from the pole, off the roof.
const FLAG_SIZE := Vector2i(20, 17)        # cloth x 1..18, y 1..15; INK rim at x 19 and rows 0 / 16
const FLAG_HOIST := Vector2i(0, 1)
const FLAG_ANCHOR := Vector2i(0, 16)
const POLE_W := 4                          # flag_pole image width: INK, lit wood, dark wood, INK
const STANDARD_TOP := Vector2i(2, 3)       # standard()'s pole-top pixel (right wood column): pinned on a pole's top
static var _flags := {}
static var _vacant_flag: ImageTexture
static var _poles := {}

static func pole_foot(h: int) -> Vector2i:
	return Vector2i(1, maxi(h, 8) + 1)

## The family flag for crest / family number n (number % 100 shown).
static func family_flag(n: int) -> ImageTexture:
	if _flags.has(n):
		return _flags[n]
	var im := Px.img(FLAG_SIZE.x, FLAG_SIZE.y)
	var r: Array = CitArt.ramp(n)
	_flag_cloth(im, r)
	var num := posmod(n, 100)
	var white: bool = CitArt._lum(r[2]) < 0.55
	var ink: Color = P.WHITE if white else P.INK
	var xs: Array = [6] if num < 10 else [3, 10]
	var ds: Array = [num] if num < 10 else [num / 10, num % 10]
	if white:                                    # a dark drop shadow under white digits: they read on any crest
		for i in ds.size():
			_digit2(im, int(ds[i]), int(xs[i]) + 1, 4, r[0])
	for i in ds.size():
		_digit2(im, int(ds[i]), int(xs[i]), 3, ink)
	_finish(im)
	var t := ImageTexture.create_from_image(im)
	_flags[n] = t
	return t

## The same flag in faded stone, no number: a private thing whose family is gone.
static func vacant_flag() -> ImageTexture:
	if _vacant_flag != null:
		return _vacant_flag
	var im := Px.img(FLAG_SIZE.x, FLAG_SIZE.y)
	_flag_cloth(im, [P.STONE[0], P.STONE[1], P.STONE[2], P.STONE[3]])
	_finish(im)
	_vacant_flag = ImageTexture.create_from_image(im)
	return _vacant_flag

## A bare flag pole h px tall: INK rim, lit and dark wood columns, a brass knob, like the workshop art's pole.
## pole_foot(h) (its lowest lit-wood pixel) goes on the ground; its top pixel (right wood column) is that + (1, 2 - h).
static func flag_pole(h: int) -> ImageTexture:
	h = maxi(h, 8)
	if _poles.has(h):
		return _poles[h]
	var im := Px.img(POLE_W, h + 3)
	Px.rect(im, 1, 3, 1, h - 1, P.WOOD[3])
	Px.rect(im, 2, 3, 1, h - 1, P.WOOD[1])
	Px.rect(im, 1, 1, 2, 2, P.BRASS[3])
	im.set_pixel(2, 2, P.BRASS[1])
	Px.outline(im, P.INK)
	var t := ImageTexture.create_from_image(im)
	_poles[h] = t
	return t

## war-l6: the plain flag of a player, in his own colour: it flies over a town he keeps.
static func player_flag(c: Color) -> ImageTexture:
	var key := "p" + c.to_html(false)
	if _flags.has(key):
		return _flags[key]
	var im := Px.img(FLAG_SIZE.x, FLAG_SIZE.y)
	_flag_cloth(im, [c.darkened(0.5), c.darkened(0.25), c, c.lightened(0.3)])
	_finish(im)
	var t := ImageTexture.create_from_image(im)
	_flags[key] = t
	return t

## Swallow-tailed cloth x 1..18, y 1..15 in a 4-tone ramp (lit top row, shaded hoist column and bottom rows).
static func _flag_cloth(im: Image, r: Array) -> void:
	for y in range(1, 16):
		for x in range(1, 19):
			var d := absi(y - 8)                     # the notch in the fly end, 4 px deep
			if (x == 18 and d <= 2) or (x == 17 and d <= 1) or (x == 16 and d == 0):
				continue
			var tone := 2
			if y == 1:
				tone = 3
			elif y >= 14 or x == 1:
				tone = 1
			im.set_pixel(x, y, r[tone])

## One 3x5 digit drawn at double size (6 x 10) with its top-left at x, y.
static func _digit2(im: Image, d: int, x: int, y: int, c: Color) -> void:
	var rows: Array = CitArt.DIGITS[clampi(d, 0, 9)]
	for ry in 5:
		for k in 3:
			if (int(rows[ry]) >> (2 - k)) & 1:
				Px.rect(im, x + k * 2, y + ry * 2, 2, 2, c)

## INK rim, then column 0 cleared (the pole shows there).
static func _finish(im: Image) -> void:
	Px.outline(im, P.INK)
	for y in im.get_height():
		im.set_pixel(0, y, Color(0, 0, 0, 0))
