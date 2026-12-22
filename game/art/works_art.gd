extends RefCounted
## works-art: the works family's small workshops (L1) and its L2, L3 and L5 looks, so every kind climbs: a one-room
## shop, a guild house, a brick mill with a clock tower, (L4: levels_art's factory), a white modern plant, (L6-L7:
## towers). levels_ladder.gd asks for them by "lv/works_<l>:<kind>"; canvas and origin follow its contract.
## Same rules as the other level art: INK outline, light from the top-left, cel bands, lit glass in palette.KEYED
## colours only. Pure static functions on their own Images: safe on a WorkerThreadPool task, same seed = same pixels.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const LA = preload("res://game/art/levels_art.gd")
const IA = preload("res://game/art/recipes/industry.gd")

const W := 104
## Two roof ramps mixed from palette colours: dyed violet and blue steel sheet.
const VIOLET := [P.STALKER[1], P.STALKER[2], P.STALKER[3], P.WOOL[1], P.WOOL[2]]
const STEEL_BLUE := [P.SLATE[1], P.SIDING_BLUE[0], P.SIDING_BLUE[1], P.SIDING_BLUE[2], P.SIDING_BLUE[3]]
## Roof tiles of a kind's L2 guild house (5 steps): the colour that tells the kinds apart from afar.
const ROOFS := {"sawmill": P.SHAKE, "mill": P.THATCH, "bakery": P.ROOF, "weaver": VIOLET, "mason": P.SLATE,
	"smelter": P.ROOF_CHARCOAL, "machine_shop": P.METAL, "kiln": P.TILE_OCHRE, "cement_works": P.STONE,
	"glassworks": P.TEAL, "steel_mill": STEEL_BLUE, "electronics_plant": P.LEAF, "alloy_foundry": P.TILE_BROWN}
## Plaster of its upper storey (4 steps).
const PLASTER := {"bakery": P.DAUB, "mill": P.DAUB, "weaver": P.LIMEWASH, "sawmill": P.PLANK, "kiln": P.PLASTER_ROSE,
	"glassworks": P.LIMEWASH, "electronics_plant": P.PLASTER_SAGE, "machine_shop": P.SIDING_BLUE}
## The trade sign: 9 x 7 dots, "." = the board. Letters: see _ink.
const ICONS := {
	"sawmill": ["..m.m.m..", ".mmmmmmm.", "mmmwwmmmm", ".mmwkmmm.", "mmmmmmmmm", ".mmmmmmm.", "..m.m.m.."],
	"mill": ["....y....", "..y.y.y..", "..yyyyy..", "..y.y.y..", "..yyyyy..", "....t....", "....t...."],
	"bakery": [".........", "..yyyyy..", ".yytytyy.", "yyytytyyy", "ytttttttt", ".ttttttt.", "........."],
	"weaver": [".ttttttt.", "..ccccc..", "..cwwcc..", "..ccccc..", "..cwwcc..", "..ccccc..", ".ttttttt."],
	"mason": [".........", "...sssss.", "..ssssss.", ".wwwwwsk.", ".sssssk..", ".sssssk..", "........."],
	"smelter": ["....f....", "...ff....", "..fff.f..", "..ffyff..", ".ffyyyff.", ".ffyyyff.", "..fffff.."],
	"machine_shop": [".m.mmm.m.", "..mmmmm..", "mmm...mmm", ".mm...mm.", "mmm...mmm", "..mmmmm..", ".m.mmm.m."],
	"kiln": ["...rrr...", "....r....", "..rrrrr..", ".rryrrrr.", ".rryrrrr.", "..rrrrr..", "...rrr..."],
	"cement_works": ["..sssss..", "...sss...", "..swsss..", ".swssssk.", ".swssssk.", ".sssssk..", "..kkkkk.."],
	"glassworks": ["....g....", "....g....", "...ggg...", "..gwggg..", "..gwggg..", "..ggggg..", "...ggg..."],
	"steel_mill": [".mmmmmmm.", ".kmmmmmk.", "...mmk...", "...mmk...", "...mmk...", ".mmmmmmm.", ".kkkkkkk."],
	"electronics_plant": ["..l.l.l..", ".lllllll.", "..lkkkl..", ".llkwkll.", "..lkkkl..", ".lllllll.", "..l.l.l.."],
	"alloy_foundry": ["....w....", "...vwv...", "..vvwvv..", ".vvvwvvv.", "..vvvvv..", "...vvv...", "....v...."],
}

static func _ink(c: String) -> Color:
	match c:
		"m": return P.METAL[1]
		"w": return P.WHITE
		"k": return P.INK_SOFT
		"y": return P.WHEAT[2]
		"t": return P.WOOD[2]
		"c": return P.CLOTH_TEAL[2]
		"s": return P.STONE[1]
		"f": return P.CLOTH_RED[2]
		"r": return P.ROOF[2]
		"g": return LA.GLASS[2]
		"l": return P.STAMINA[1]
	return LA.SCIFI[2]

## The trade's hanging sign: a cream board in an accent frame, 13 x 11, centred on (cx, cy).
static func sign_board(im: Image, kind: String, cx: int, cy: int, acc: Array) -> void:
	var s := B._lay(im)
	B._box(s, cx - 7, cy - 6, 15, 13, acc[3], acc[2], acc[1])
	Px.rect(s, cx - 6, cy - 5, 13, 11, P.WOOL[3])
	Px.rect(s, cx - 6, cy + 5, 13, 1, P.WOOL[2])
	var rows: Array = ICONS.get(kind, [])
	for j in rows.size():
		var row: String = rows[j]
		for i in row.length():
			if row[i] != ".":
				Px.put(s, cx - 4 + i, cy - 3 + j, _ink(row[i]))
	B._stamp(im, s)

## A building/ recipe's warm glass and fire cores in the level art's lit colours, so the night grade lights them.
static func relight(im: Image) -> void:
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c == P.FIRE[3]:
				im.set_pixel(x, y, P.LIT)
			elif c == P.FIRE[4]:
				im.set_pixel(x, y, P.LIT_HI)

## A dormer: a small gabled window standing on a roof, w x (w + 5) px, bottom row y.
static func _dormer(im: Image, x: int, y: int, w: int, ramp: Array, lit: bool) -> void:
	var d := B._lay(im)
	Px.rect(d, x, y - w, w, w, P.WOOL[2])
	Px.rect(d, x + w - 1, y - w, 1, w, P.WOOL[1])
	Px.poly(d, B._pv([x - 2, y - w + 1, x + w + 2, y - w + 1, x + w / 2 + 1, y - w - 5, x + w / 2 - 1, y - w - 5]), ramp[2])
	Px.line(d, x - 2, y - w, x + w / 2 - 1, y - w - 5, ramp[4])
	B._stamp(im, d)
	LA._win(im, x + 2, y - w + 2, w - 4, w - 3, lit, P.WOOD[1])

# --- L1 -----------------------------------------------------------------------------------------------------------

## The one-room shop of the kinds that had a building/ sprite (levels_ladder draws the other five), or null.
static func l1(kind: String, seed: int, acc: Array) -> Image:
	var im: Image = null
	match kind:
		"sawmill":
			im = B._sawmill(seed)
			LA._win(im, 10, 61, 8, 7, true, P.WOOD[1])
		"mill":
			im = B._mill(seed)
			LA._win(im, 33, 48, 6, 7, true, P.WOOD[1])       # its two windows, lit whole
			LA._win(im, 45, 70, 5, 6, true, P.WOOD[1])
		"bakery":
			im = B._bakery(seed)
		"weaver":
			im = B._weaver(seed)
			_dormer(im, 21, 46, 10, P.THATCH_OLD, true)
		"mason":
			im = B._mason(seed)
			_dormer(im, 28, 52, 11, P.SLATE, true)
		"smelter":
			im = IA._smelter(seed)[0]
		"machine_shop", "steel_mill":
			im = _shed(kind, seed, acc)
		_:
			return null
	relight(im)
	return im

## The two kinds with a 3 x 3 lot at L1: a long, low shed, brick below and boards above, one wide open bay with the
## work in lamp light, and the trade's own machine in the yard beside it.
static func _shed(kind: String, seed: int, acc: Array) -> Image:
	var steel := kind == "steel_mill"
	var r := Px.rng(seed, 1801 + int(steel))
	var by := 139
	var im := Px.img(W, by + 2)
	var fb := by - 10
	_apron(im, by, fb, P.GRAVEL, seed)
	var ch := B._lay(im)
	B._masonry(ch, 14, fb - 72, 10, 40, r, 4, P.BRICK)
	Px.rect(ch, 14, fb - 72, 1, 40, P.BRICK[4])
	B._box(ch, 12, fb - 75, 14, 4, P.STONE[4], P.STONE[3], P.STONE[1])
	B._stamp(im, ch)
	var wl := B._lay(im)
	B._masonry(wl, 7, fb - 32, 62, 32, r, 4, P.BRICK)
	Px.rect(wl, 7, fb - 32, 62, 8, P.PLANK[2])
	for k in range(7, 69, 4):
		Px.rect(wl, k, fb - 32, 1, 8, P.PLANK[1])
	Px.rect(wl, 7, fb - 24, 62, 1, P.WOOD[1])
	B._stamp(im, wl)
	_bay(im, kind, 26, fb, 28, 23, acc)
	LA._win(im, 12, fb - 19, 8, 9, true, P.WOOD[1])
	LA._sill(im, 11, fb - 10, 10, P.STONE)
	LA._win(im, 58, fb - 19, 7, 9, not steel, P.WOOD[1])
	LA._sill(im, 57, fb - 10, 9, P.STONE)
	_tiles(im, 7, 69, fb - 32, 24, ROOFS[kind], seed + 3)
	_dormer(im, 48, fb - 37, 11, ROOFS[kind], steel)
	sign_board(im, kind, 34, fb - 41, acc)
	LA.works_sig(im, kind, 86, fb + 2, 58 if steel else 40, 2, acc)
	if not steel:                       # the power line lands on the gantry (industry.gd WIRE_ANCHOR: 42, -53)
		IA._insulator2(im, 92, by - 53)
	_goods(im, kind, [3, 56], by, acc)
	return im

# --- L2, L3, L5 ----------------------------------------------------------------------------------------------------

static func block(l: int, kind: String, seed: int, acc: Array) -> Image:
	match l:
		2: return _guild(kind, seed, acc)
		3: return _brick_mill(kind, seed, acc)
		5: return _plant(kind, seed, acc)
	return null

## The paved strip in front of the walls.
static func _apron(im: Image, by: int, fb: int, pave: Array, seed: int) -> void:
	var g := B._lay(im)
	Px.rect(g, 4, fb - 2, 96, by - fb + 1, pave[2])
	Px.rect(g, 4, fb - 2, 96, 1, pave[3])
	for i in 26:
		Px.rect(g, 5 + Px.hash3(i, seed, 1811) % 92, fb + Px.hash3(i, seed, 1812) % maxi(1, by - fb - 1), 2, 1, pave[1])
	B._stamp(im, g)

static func _goods(im: Image, kind: String, xs: Array, by: int, acc: Array) -> void:
	for gx: int in xs:
		var g := B._lay(im)
		LA.works_goods(g, kind, gx, by - 1, acc)
		B._stamp(im, g)

## An open work bay, w x h on row foot: a warm lit room behind a timber frame, a bench and the trade's goods inside.
static func _bay(im: Image, kind: String, x: int, foot: int, w: int, h: int, acc: Array) -> void:
	var b := B._lay(im)
	Px.rect(b, x, foot - h, w, h, P.WOOD[1])
	Px.rect(b, x, foot - h, w, 1, P.WOOD[3])
	Px.rect(b, x + 2, foot - h + 3, w - 4, h - 3, P.WOOD[0])
	Px.rect(b, x + 2, foot - 3, w - 4, 3, P.DIRT[2])
	Px.rect(b, x + 2, foot - h + 3, w - 4, 1, P.INK_SOFT)
	B._stamp(im, b)
	for k in range(x + 5, x + w - 4, 8):               # hanging lamps, their light on the back wall
		Px.rect(im, k - 1, foot - h + 6, 4, 3, P.LIT)
		Px.rect(im, k, foot - h + 6, 2, 1, P.LIT_HI)
		Px.rect(im, k, foot - h + 4, 2, 2, P.INK_SOFT)
	var g := B._lay(im)
	LA.works_goods(g, kind, x + w / 2 - 7, foot - 1, acc)
	B._stamp(im, g)

## A hipped tile roof over walls x0..x1 whose top row is y, h tall, with ridge and eaves boards.
static func _tiles(im: Image, x0: int, x1: int, y: int, h: int, ramp: Array, seed: int) -> void:
	var rl := B._lay(im)
	B._shingles(rl, B._pv([x0 - 4, y + 2, x1 + 4, y + 2, x1 - 7, y - h, x0 + 7, y - h]), ramp, 2, 4, 6, seed)
	Px.line(rl, x0 + 7, y - h, x0 - 4, y + 1, ramp[4])
	Px.line(rl, x1 - 8, y - h, x1 + 3, y + 1, ramp[0])
	Px.rect(rl, x0 + 6, y - h - 2, x1 - x0 - 12, 3, ramp[1])
	Px.rect(rl, x0 + 6, y - h - 2, x1 - x0 - 12, 1, ramp[4])
	Px.rect(rl, x0 - 4, y + 2, x1 - x0 + 8, 2, P.WOOD[2])
	Px.rect(rl, x0 - 4, y + 3, x1 - x0 + 8, 1, P.WOOD[1])
	B._stamp(im, rl)

## L2, the guild house: a stone ground floor with an open bay, a timbered upper storey that juts out over it, a
## coloured tile roof with a gabled front and a dormer, a stone chimney, the kind's machine in the yard.
static func _guild(kind: String, seed: int, acc: Array) -> Image:
	var r := Px.rng(seed, 1820 + hash(kind) % 97)
	var roof: Array = ROOFS.get(kind, P.ROOF)
	var pl: Array = PLASTER.get(kind, P.LIMEWASH)
	var by := 128
	var im := Px.img(W, by + 2)
	var fb := by - 10
	var up := fb - 26                       # foot of the upper storey
	var eave := up - 20
	_apron(im, by, fb, P.GRAVEL, seed)
	var ch := B._lay(im)
	B._masonry(ch, 58, eave - 46, 11, 40, r, 4, P.STONE)
	Px.rect(ch, 58, eave - 46, 1, 40, P.STONE[4])
	B._box(ch, 56, eave - 49, 15, 4, P.STONE[4], P.STONE[3], P.STONE[1])
	B._stamp(im, ch)
	var wl := B._lay(im)
	B._masonry(wl, 7, up, 64, 26, r, 5, P.STONE)
	Px.rect(wl, 7, up, 1, 26, P.STONE[4])
	B._stamp(im, wl)
	var tl := B._lay(im)
	Px.rect(tl, 4, eave, 70, 21, pl[2])
	Px.rect(tl, 4, eave, 70, 3, pl[1])
	for px: int in [4, 17, 38, 54, 71]:
		Px.rect(tl, px, eave, 3, 21, P.WOOD[2])
		Px.rect(tl, px, eave, 1, 21, P.WOOD[3])
	Px.line(tl, 57, up - 2, 70, eave + 3, P.WOOD[2], 2)
	Px.rect(tl, 4, up - 2, 70, 3, P.WOOD[2])
	Px.rect(tl, 4, up - 2, 70, 1, P.WOOD[3])
	B._stamp(im, tl)
	_tiles(im, 5, 73, eave, 30, roof, seed + 5)
	# the gabled front bay: its own plaster gable with the trade sign, windows under it
	var gb := B._lay(im)
	Px.rect(gb, 14, eave - 2, 30, 21, pl[3])
	Px.rect(gb, 14, eave - 2, 2, 21, P.WOOD[3])
	Px.rect(gb, 42, eave - 2, 2, 21, P.WOOD[1])
	Px.poly(gb, B._pv([14, eave - 1, 44, eave - 1, 30, eave - 21, 28, eave - 21]), pl[3])
	Px.rect(gb, 14, up - 3, 30, 3, P.WOOD[2])
	B._stamp(im, gb)
	var ge := B._lay(im)
	Px.line(ge, 11, eave + 2, 28, eave - 22, roof[3], 3)
	Px.line(ge, 11, eave + 1, 28, eave - 23, roof[4])
	Px.line(ge, 46, eave + 2, 29, eave - 22, roof[1], 3)
	B._stamp(im, ge)
	sign_board(im, kind, 29, eave - 6, acc)
	LA._win(im, 19, eave + 5, 7, 9, true, P.WOOD[1])
	LA._win(im, 32, eave + 5, 7, 9, LA._lit(seed, 1821, hash(kind) % 7, 0, 50), P.WOOD[1])
	LA._win(im, 60, eave + 5, 7, 8, hash(kind) % 2 == 0, P.WOOD[1])
	_dormer(im, 52, eave - 9, 11, roof, hash(kind) % 3 != 0)
	_bay(im, kind, 12, fb, 32, 22, acc)
	# a plank door beside the bay under a small accent awning
	Px.rect(im, 52, fb - 16, 11, 16, P.INK_SOFT)
	Px.rect(im, 53, fb - 15, 9, 15, P.WOOD[2])
	for k in range(55, 62, 3):
		Px.rect(im, k, fb - 15, 1, 15, P.WOOD[1])
	Px.put(im, 60, fb - 7, P.BRASS[3])
	var aw := B._lay(im)
	for k in 15:
		Px.rect(aw, 50 + k, fb - 21, 1, 5, acc[2] if (k / 3) % 2 == 0 else P.WOOL[3])
	Px.rect(aw, 50, fb - 21, 15, 1, acc[3])
	B._stamp(im, aw)
	LA.works_sig(im, kind, 88, fb + 2, 66, 2, acc)
	_goods(im, kind, [1, 63], by, acc)
	return im

## L3, the brick mill: two tall storeys of arched windows between brick piers, stone bands, a slate roof with a glass
## lantern along its ridge, a clock tower with the trade sign, a round chimney, the kind's machine.
static func _brick_mill(kind: String, seed: int, acc: Array) -> Image:
	var r := Px.rng(seed, 1830 + hash(kind) % 97)
	var by := 144
	var im := Px.img(W, by + 2)
	var fb := by - 10
	var top := fb - 56
	_apron(im, by, fb, P.GRAVEL, seed)
	var ch := B._lay(im)
	LA._taper(ch, 67, top - 58, top - 4, 7.0, 11.0, P.BRICK)
	for k in range(top - 50, top - 6, 6):
		Px.rect(ch, 62, k, 10, 1, P.BRICK[1])
	Px.rect(ch, 63, top - 50, 8, 3, acc[2])
	B._box(ch, 61, top - 61, 13, 4, LA.CONCRETE[4], LA.CONCRETE[3], LA.CONCRETE[1])
	B._stamp(im, ch)
	_tiles(im, 8, 75, top, 20, P.SLATE, seed + 7)
	var gl := B._lay(im)                               # the lantern: a strip of roof glass under an accent cap
	Px.rect(gl, 28, top - 27, 34, 8, P.METAL[1])
	for k in 5:
		var on := LA._lit(seed, 1831, k, hash(kind) % 11, 60) or k == 2
		Px.rect(gl, 29 + k * 7, top - 26, 5, 6, P.LIT if on else LA.GLASS[3])
		Px.rect(gl, 29 + k * 7, top - 26, 5, 1, P.LIT_HI if on else LA.GLASS[4])
	B._box(gl, 26, top - 31, 38, 4, acc[3], acc[2], acc[1])
	B._stamp(im, gl)
	var wl := B._lay(im)
	B._masonry(wl, 6, top, 70, 56, r, 4, P.BRICK)
	for qx: int in [22, 40, 58, 73]:
		LA._face(wl, qx, top, 3, 56, P.BRICK, 2)
	for yb: int in [top - 1, top + 27]:
		Px.rect(wl, 5, yb, 72, 3, P.SANDSTONE[3])
		Px.rect(wl, 5, yb, 72, 1, P.SANDSTONE[4])
		Px.rect(wl, 5, yb + 2, 72, 1, P.SANDSTONE[1])
	Px.rect(wl, 6, fb - 4, 70, 4, P.STONE[2])
	Px.rect(wl, 6, fb - 4, 70, 1, P.STONE[4])
	B._stamp(im, wl)
	for i in 3:
		_arch(im, 28 + i * 18, top + 24, 9, 17, i != hash(kind) % 3)
	_arch(im, 64, fb - 6, 9, 16, hash(kind) % 2 == 0)
	_bay(im, kind, 26, fb, 30, 22, acc)
	var cn := B._lay(im)                               # an iron canopy over the bay
	Px.rect(cn, 24, fb - 25, 34, 3, acc[2])
	Px.rect(cn, 24, fb - 25, 34, 1, acc[3])
	Px.rect(cn, 24, fb - 23, 34, 1, acc[1])
	B._stamp(im, cn)
	# the clock tower at the left corner
	var tw := B._lay(im)
	B._masonry(tw, 4, top - 24, 18, 80, r, 4, P.BRICK)
	Px.rect(tw, 4, top - 24, 2, 80, P.BRICK[4])
	Px.rect(tw, 20, top - 24, 2, 80, P.BRICK[1])
	for yb: int in [top - 25, top - 1, top + 27]:
		Px.rect(tw, 3, yb, 20, 3, P.SANDSTONE[3])
		Px.rect(tw, 3, yb, 20, 1, P.SANDSTONE[4])
	B._stamp(im, tw)
	var cap := B._lay(im)
	B._shingles(cap, B._pv([1, top - 24, 25, top - 24, 14, top - 42, 12, top - 42]), P.SLATE, 2, 4, 5, seed + 9)
	Px.line(cap, 1, top - 25, 12, top - 42, P.SLATE[4])
	Px.rect(cap, 12, top - 47, 2, 6, P.BRASS[3])
	B._stamp(im, cap)
	sign_board(im, kind, 13, top - 13, acc)
	_arch(im, 9, top + 22, 8, 15, true)
	Px.rect(im, 8, fb - 18, 10, 18, P.INK_SOFT)
	Px.rect(im, 9, fb - 17, 8, 17, acc[1])
	Px.rect(im, 9, fb - 17, 1, 17, acc[3])
	Px.rect(im, 9, fb - 17, 8, 4, P.LIT)
	LA.works_sig(im, kind, 90, fb + 2, 82, 3, acc)
	_goods(im, kind, [1, 60], by, acc)
	return im

## A round-headed window, w x h, bottom row foot: sandstone head and sill, a cross of glazing bars.
static func _arch(im: Image, x: int, foot: int, w: int, h: int, lit: bool) -> void:
	var c := float(x) + float(w) / 2.0 - 0.5
	Px.ellipse(im, c, float(foot - h + 4), w / 2.0 + 1.5, 5.0, P.SANDSTONE[3])
	Px.rect(im, x - 1, foot - h + 4, w + 2, h - 3, P.INK_SOFT)
	var g: Color = P.LIT if lit else LA.GLASS[1]
	Px.ellipse(im, c, float(foot - h + 5), w / 2.0, 4.0, g)
	Px.rect(im, x, foot - h + 5, w, h - 5, g)
	Px.rect(im, x, foot - h + 5, 2, h / 3, P.LIT_HI if lit else LA.GLASS[3])
	Px.rect(im, x + w / 2, foot - h + 2, 1, h - 2, P.INK_SOFT)
	Px.rect(im, x, foot - h / 2, w, 1, P.INK_SOFT)
	Px.rect(im, x - 1, foot, w + 2, 2, P.SANDSTONE[3])
	Px.rect(im, x - 1, foot + 1, w + 2, 1, P.SANDSTONE[1])

## L5, the modern plant: white walls, a sawtooth roof of glass, a glazed office tower with the trade sign, steel
## stacks, roller doors. The steel mill keeps its big white melt shop and blast furnace, which used to be its L1.
## The image `add` px taller: everything moves down but columns x0..x1-1, where rows above `cut` stay at the top and
## the `add` rows before it repeat (the twin stacks: one more joint of pipe).
static func _taller(im: Image, x0: int, x1: int, cut: int, add: int) -> Image:
	var w := im.get_width()
	var out := Px.img(w, im.get_height() + add)
	out.blit_rect(im, Rect2i(0, 0, w, im.get_height()), Vector2i(0, add))
	out.fill_rect(Rect2i(x0, 0, x1 - x0, cut), Color(0, 0, 0, 0))
	out.blit_rect(im, Rect2i(x0, 0, x1 - x0, cut), Vector2i(x0, 0))
	return out

static func _plant(kind: String, seed: int, acc: Array) -> Image:
	if kind == "steel_mill":
		var sm := _taller(IA._steel_mill(seed)[0], 26, 50, 51, 9)
		sign_board(sm, kind, 13, 107, acc)
		relight(sm)
		return sm
	var trim: Array = [acc[0], acc[1], acc[2], acc[3]]
	var by := 168
	var im := Px.img(W, by + 2)
	var fb := by - 10
	var top := fb - 58
	_apron(im, by, fb, LA.CONCRETE, seed)
	IA._band_stack(im, 58, top - 88, 7, 64)
	IA._band_stack(im, 68, top - 78, 7, 54)
	IA._saw2(im, 24, 3, 17, top, 14, 32, trim, 0.4, seed + 5)
	var wl := B._lay(im)
	IA._wall(wl, 22, top, 55, 58, 11)
	Px.rect(wl, 22, top, 55, 2, trim[2])
	Px.rect(wl, 22, top + 2, 55, 1, trim[1])
	IA._glass(wl, 27, top + 8, 46, 7, 6, 0.55, seed + 3)
	IA._glass(wl, 27, top + 21, 46, 7, 6, 0.45, seed + 4)
	Px.rect(wl, 22, top + 33, 55, 2, trim[2])
	for dx: int in [27, 52]:                            # two roller doors with lamps over them
		Px.rect(wl, dx - 1, fb - 20, 22, 20, P.METAL[1])
		for k in range(fb - 19, fb, 3):
			Px.rect(wl, dx, k, 20, 2, P.METAL[3])
			Px.rect(wl, dx, k, 20, 1, P.METAL[4])
		Px.rect(wl, dx + 7, fb - 23, 6, 2, P.FIRE[4])
	IA._hazard(wl, 48, fb - 8, 3, 8)
	B._stamp(im, wl)
	# the office tower: glass from top to bottom at the left corner
	var of := B._lay(im)
	IA._wall(of, 4, top - 36, 21, 94, 0)
	for k in 6:
		IA._glass(of, 7, top - 16 + k * 12, 15, 8, 5, 0.5, seed + 20 + k)
	Px.rect(of, 4, top - 38, 21, 3, trim[2])
	Px.rect(of, 4, top - 38, 21, 1, trim[3])
	B._stamp(im, of)
	IA._hvac(im, 8, top - 46, 12, 7)
	sign_board(im, kind, 14, top - 26, acc)
	Px.rect(im, 9, fb - 1, 11, 1, P.INK_SOFT)
	LA.works_sig(im, kind, 90, fb + 2, 98, 5, acc)
	_goods(im, kind, [2, 46], by, acc)
	relight(im)
	return im
