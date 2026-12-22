extends RefCounted
## Levels 6 and 7 of the building ladder, drawn by hand (briefs/towers-t2.md): each family has a top of its own, so a
## downtown tells the works from the farm at half zoom. L6 = blue curtain glass and steel; L7 = white ceramic ribs,
## violet glass and gardens. Homes L6/L7, the farm spire and the storage hub stay in levels_art.gd.
##   works    a wide glass block, steam pipes up its side into the kind's own plant, stacks and a big product sign on top
##   farm     stepped tray floors of crops under an arched greenhouse
##   storage  a squat rack hall with three big doors and a crane on the roof
## Same canvas, light (top left) and keyed night glass as levels_art.gd. Images come back without the outer outline and
## with spare rows on top; LevelsLadder.image_for() finishes them.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const LA = preload("res://game/art/levels_art.gd")
const WA = preload("res://game/art/works_art.gd")

const W := 104
const GLASS = P.GLASS
const METAL = P.METAL
const CONCRETE = P.CONCRETE
const CERAMIC = P.CERAMIC
const LIT = P.LIT
const LIT_HI = P.LIT_HI

const DRAWN := {"works": [6]}

static func drawn(fam: String, l: int) -> bool:
	return (DRAWN.get(fam, []) as Array).has(l)

static func image(fam: String, l: int, kind: String, seed: int, acc: Array) -> Image:
	match "%s_%d" % [fam, l]:
		"works_6": return _works6(kind, seed, acc)
	return null

# ---------- shared parts ----------

## A glass wall in whole rows and panes: the same slanted sheen as levels_art._curtain at a tenth of its cost.
static func _wall(im: Image, x: int, y: int, w: int, h: int, ramp: Array, mx: int, fy: int, pct: int, seed: int, shade: int = 4) -> void:
	Px.rect(im, x, y, w, h, ramp[2])
	for dy in h:
		for k in (2 * w + h) / 170 + 1:
			_sheen(im, x, y + dy, w, (170 * k - dy) / 2, 13, ramp[3])
			_sheen(im, x, y + dy, w, (170 * k - dy) / 2 + 13, 3, ramp[4])
			_sheen(im, x, y + dy, w, (170 * k + 92 - dy) / 2, 4, ramp[3])
	Px.rect(im, x + w - shade, y, shade, h, ramp[1])
	for i in range(mx, w, mx):
		Px.rect(im, x + i, y, 1, h, ramp[1])
	for j in range(0, h, fy):
		Px.rect(im, x, y + j, w, 1, ramp[1])
	Px.rect(im, x, y, 1, h, ramp[4])
	for j in h / fy:
		for i in w / mx:
			if LA._lit(seed, 61, i, j, pct):
				var cx := x + i * mx + 1
				var cw := mini(mx - 1, x + w - shade - cx)
				if cw >= 2:
					Px.rect(im, cx, y + j * fy + 1, cw, fy - 1, LIT)
					Px.rect(im, cx, y + j * fy + 1, cw, 1, LIT_HI)

static func _sheen(im: Image, x: int, y: int, w: int, dx: int, n: int, c: Color) -> void:
	var a := maxi(dx, 0)
	var b := mini(dx + n, w)
	if b > a:
		Px.rect(im, x + a, y, b - a, 1, c)

## A steel (or ceramic) floor edge: lit on top, dark below.
static func _band(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x, y, w, h, ramp[2])
	Px.rect(im, x, y, w, 1, ramp[4])
	Px.rect(im, x, y + h - 1, w, 1, ramp[1])

## A round pipe standing up (w px wide), a flange every 22 px.
static func _pipe(im: Image, x: int, y0: int, y1: int, w: int, ramp: Array) -> void:
	Px.rect(im, x, y0, w, y1 - y0, ramp[2])
	Px.rect(im, x + 1, y0, 1, y1 - y0, ramp[4])
	Px.rect(im, x + w - 1, y0, 1, y1 - y0, ramp[1])
	for k in range(y0 + 9, y1 - 2, 22):
		Px.rect(im, x - 1, k, w + 2, 2, ramp[3])
		Px.rect(im, x - 1, k + 1, w + 2, 1, ramp[1])

## A round pipe lying flat (h px high).
static func _pipe_h(im: Image, x0: int, x1: int, y: int, h: int, ramp: Array) -> void:
	Px.rect(im, x0, y, x1 - x0, h, ramp[2])
	Px.rect(im, x0, y + 1, x1 - x0, 1, ramp[4])
	Px.rect(im, x0, y + h - 1, x1 - x0, 1, ramp[1])

## A slim round stack with accent bands and a dark mouth.
static func _slim_stack(im: Image, x: int, y0: int, y1: int, w: int, ramp: Array, acc: Array) -> void:
	var s := B._lay(im)
	LA._cyl(s, x, y0 + 2, w, y1 - y0 - 2, ramp)
	for k: int in [y0 + 6, y0 + 14]:
		Px.rect(s, x, k, w, 4, acc[2])
		Px.rect(s, x, k, 2, 4, acc[3])
		Px.rect(s, x + w - 1, k, 1, 4, acc[1])
	B._box(s, x - 1, y0, w + 2, 3, ramp[4], ramp[3], ramp[1])
	Px.rect(s, x, y0, w, 1, P.INK_SOFT)
	B._stamp(im, s)

## The product itself, about 17 x 13 px round (cx, cy): the big sign every tall works carries on its roof.
static func product(s: Image, kind: String, cx: int, cy: int) -> void:
	var c := float(cx)
	var d := float(cy)
	match kind:
		"sawmill":                                     # a round saw blade
			for a in 12:
				var g := float(a) * TAU / 12.0
				Px.rect(s, cx - 1 + roundi(cos(g) * 6.0), cy - 1 + roundi(sin(g) * 6.0), 2, 2, METAL[1])
			Px.ellipse(s, c, d, 5.5, 5.5, METAL[2])
			Px.ellipse(s, c - 1.0, d - 1.0, 3.6, 3.6, METAL[3])
			Px.ellipse(s, c, d, 1.6, 1.6, P.INK_SOFT)
		"mill":                                        # an ear of wheat
			Px.rect(s, cx, cy - 1, 1, 8, P.WHEAT[1])
			for k in 4:
				var y := cy - 5 + k * 3
				Px.poly(s, B._pv([cx - 1, y + 3, cx - 5, y + 1, cx - 4, y - 2, cx, y + 1]), P.WHEAT[2])
				Px.poly(s, B._pv([cx + 1, y + 3, cx + 5, y + 1, cx + 4, y - 2, cx, y + 1]), P.WHEAT[1])
			Px.rect(s, cx - 1, cy - 7, 2, 4, P.WHEAT[2])
		"bakery":                                      # a loaf with three cuts
			Px.ellipse(s, c, d + 1.0, 8.0, 5.0, P.WOOD[2])
			Px.ellipse(s, c, d, 7.4, 4.2, P.WHEAT[2])
			for k in 3:
				Px.line(s, cx - 5 + k * 4, cy + 1, cx - 3 + k * 4, cy - 3, P.WOOD[1], 1)
			Px.rect(s, cx - 5, cy - 3, 5, 1, P.WHEAT[3])
		"weaver":                                      # a fat spool of thread
			Px.rect(s, cx - 5, cy - 4, 10, 9, P.CLOTH_TEAL[2])
			for k in range(cy - 3, cy + 5, 2):
				Px.rect(s, cx - 5, k, 10, 1, P.CLOTH_TEAL[1])
			Px.rect(s, cx - 4, cy - 4, 2, 9, P.CLOTH_TEAL[3])
			for k: int in [cy - 7, cy + 5]:
				B._box(s, cx - 7, k, 14, 3, P.WOOD[4], P.WOOD[3], P.WOOD[1])
		"mason":                                       # a dressed block
			Px.poly(s, B._pv([cx - 8, cy - 2, cx - 3, cy - 6, cx + 8, cy - 6, cx + 3, cy - 2]), P.STONE[4])
			Px.rect(s, cx - 8, cy - 2, 11, 8, P.STONE[3])
			Px.poly(s, B._pv([cx + 3, cy - 2, cx + 8, cy - 6, cx + 8, cy + 2, cx + 3, cy + 6]), P.STONE[1])
			Px.rect(s, cx - 6, cy + 1, 3, 1, P.STONE[2])
			Px.rect(s, cx - 2, cy + 3, 3, 1, P.STONE[2])
		"smelter":                                     # a flame
			Px.poly(s, B._pv([cx, cy - 8, cx + 4, cy - 2, cx + 6, cy - 4, cx + 7, cy + 3, cx + 3, cy + 7, cx - 3, cy + 7, cx - 7, cy + 3, cx - 5, cy - 2, cx - 3, cy]), P.FIRE[1])
			Px.poly(s, B._pv([cx, cy - 2, cx + 4, cy + 3, cx + 2, cy + 7, cx - 2, cy + 7, cx - 4, cy + 3]), P.FIRE[2])
			Px.ellipse(s, c, d + 5.0, 2.0, 2.4, P.WHEAT[3])
		"machine_shop":                                # a gear
			for a in 8:
				var g := float(a) * TAU / 8.0
				Px.rect(s, cx - 1 + roundi(cos(g) * 6.0), cy - 1 + roundi(sin(g) * 6.0), 3, 3, METAL[1])
			Px.ellipse(s, c, d, 5.5, 5.5, METAL[1])
			Px.ellipse(s, c - 0.6, d - 0.6, 4.2, 4.2, METAL[2])
			Px.ellipse(s, c, d, 2.2, 2.2, P.WOOL[3])
		"kiln":                                        # a clay jar
			Px.ellipse(s, c, d + 2.0, 6.0, 5.4, P.ROOF[2])
			Px.ellipse(s, c - 2.0, d + 1.0, 2.6, 3.4, P.ROOF[3])
			Px.rect(s, cx - 2, cy - 5, 5, 4, P.ROOF[1])
			Px.rect(s, cx - 4, cy - 7, 9, 2, P.ROOF[3])
			Px.rect(s, cx - 6, cy + 3, 12, 1, P.ROOF[4])
		"cement_works":                                # a tied sack
			Px.poly(s, B._pv([cx - 2, cy - 4, cx + 2, cy - 4, cx + 7, cy + 1, cx + 6, cy + 7, cx - 6, cy + 7, cx - 7, cy + 1]), P.STONE[2])
			Px.poly(s, B._pv([cx - 2, cy - 3, cx, cy - 3, cx - 2, cy + 6, cx - 6, cy + 6, cx - 6, cy + 1]), P.STONE[3])
			Px.poly(s, B._pv([cx - 4, cy - 7, cx + 4, cy - 7, cx + 1, cy - 4, cx - 1, cy - 4]), P.STONE[3])
			Px.rect(s, cx - 2, cy - 5, 4, 1, P.CLOTH_RED[2])
			Px.rect(s, cx - 3, cy + 2, 7, 3, P.WOOL[3])
		"glassworks":                                  # a round flask
			Px.ellipse(s, c, d + 2.0, 6.0, 5.2, GLASS[2])
			Px.ellipse(s, c - 1.0, d + 1.0, 4.0, 3.6, GLASS[3])
			Px.rect(s, cx - 2, cy - 7, 4, 6, GLASS[3])
			Px.rect(s, cx - 3, cy - 8, 6, 2, P.WOOD[2])
			Px.rect(s, cx - 4, cy, 1, 4, GLASS[5])
			Px.rect(s, cx - 3, cy - 1, 2, 1, GLASS[5])
		"steel_mill":                                  # an I-beam, end on
			Px.rect(s, cx - 7, cy - 6, 14, 3, METAL[2])
			Px.rect(s, cx - 7, cy - 6, 14, 1, METAL[3])
			Px.rect(s, cx - 2, cy - 3, 4, 7, METAL[1])
			Px.rect(s, cx - 2, cy - 3, 1, 7, METAL[2])
			Px.rect(s, cx - 7, cy + 4, 14, 3, METAL[1])
			Px.rect(s, cx - 7, cy + 4, 14, 1, METAL[2])
		"electronics_plant":                           # a chip on its pins
			for k in range(-5, 6, 3):
				Px.rect(s, cx - 7, cy + k, 14, 1, P.BRASS[2])
				Px.rect(s, cx + k, cy - 7, 1, 14, P.BRASS[2])
			Px.rect(s, cx - 5, cy - 5, 11, 11, P.STAMINA[0])
			Px.rect(s, cx - 5, cy - 5, 11, 1, P.STAMINA[2])
			Px.rect(s, cx - 2, cy - 2, 5, 5, P.INK_SOFT)
			Px.rect(s, cx - 1, cy - 1, 2, 1, P.WOOL[3])
		"alloy_foundry":                               # a cut crystal of alloy
			Px.poly(s, B._pv([cx - 4, cy - 6, cx + 4, cy - 6, cx + 8, cy - 2, cx, cy + 8, cx - 8, cy - 2]), LA.SCIFI[2])
			Px.poly(s, B._pv([cx - 4, cy - 6, cx, cy - 2, cx - 8, cy - 2]), LA.SCIFI[4])
			Px.poly(s, B._pv([cx - 8, cy - 2, cx - 2, cy - 2, cx, cy + 8]), LA.SCIFI[3])
			Px.rect(s, cx - 2, cy - 5, 5, 2, LA.SCIFI[5])

## The roof billboard: a cream board in the trade's colour with the product on it, 25 x 21, its foot row at foot.
static func _billboard(im: Image, kind: String, cx: int, foot: int, acc: Array) -> void:
	var s := B._lay(im)
	B._box(s, cx - 12, foot - 21, 25, 21, acc[3], acc[2], acc[1])
	Px.rect(s, cx - 10, foot - 19, 21, 17, P.WOOL[3])
	Px.rect(s, cx - 10, foot - 3, 21, 1, P.WOOL[1])
	product(s, kind, cx, foot - 11)
	B._stamp(im, s)

# ---------- works ----------

static func _works6(kind: String, seed: int, acc: Array) -> Image:
	var by := 180
	var im := LA._cv(by)
	var fb := by - 10
	var top := fb - 116                       # the roof line: 82 px of glass over a 34 px ground floor
	WA._apron(im, by, fb, CONCRETE, seed)
	_slim_stack(im, 9, by - 178, top, 7, METAL, acc)
	_slim_stack(im, 20, by - 168, top, 7, METAL, acc)
	# the roof, then the sign on its steel frame
	var rf := B._lay(im)
	LA._deck(rf, 4, top - 11, 76, 13, METAL, CONCRETE, seed + 5)
	B._box(rf, 65, top - 16, 11, 9, METAL[4], METAL[3], METAL[1])
	Px.rect(rf, 67, top - 13, 7, 1, METAL[1])
	Px.rect(rf, 67, top - 11, 7, 1, METAL[1])
	B._stamp(im, rf)
	var gy := B._lay(im)
	for gx: int in [38, 56]:
		Px.rect(gy, gx, top - 18, 2, 15, METAL[1])
	Px.line(gy, 39, top - 5, 56, top - 16, METAL[1])
	Px.line(gy, 39, top - 16, 56, top - 5, METAL[1])
	B._stamp(im, gy)
	_billboard(im, kind, 48, top - 14, acc)
	for k: int in [40, 48, 56]:                # lamps under the board
		Px.rect(im, k - 1, top - 12, 3, 1, LIT_HI)
	# the pipes: out of the plant, up the wall and over the roof edge
	var pp := B._lay(im)
	_pipe(pp, 81, top + 5, fb, 4, METAL)
	_pipe(pp, 87, top + 14, fb, 4, METAL)
	_pipe_h(pp, 72, 85, top + 2, 4, METAL)
	_pipe_h(pp, 74, 91, top + 11, 4, METAL)
	B._stamp(im, pp)
	var bl := B._lay(im)
	_wall(bl, 4, top, 75, 82, GLASS, 6, 7, 26, seed + 7, 5)
	for k: int in [28, 56]:                    # steel floors every fourth storey
		_band(bl, 4, top + k - 1, 75, 3, METAL)
	Px.rect(bl, 4, top, 6, 82, acc[2])         # the trade's colour up the corner
	Px.rect(bl, 4, top, 1, 82, acc[3])
	Px.rect(bl, 9, top, 1, 82, acc[1])
	_band(bl, 4, top, 75, 3, METAL)
	B._stamp(im, bl)
	# the ground floor: an open bay with the work in it, a lit hall and a roller door
	var gf := B._lay(im)
	LA._face(gf, 3, fb - 34, 78, 34, CONCRETE, 3)
	Px.rect(gf, 3, fb - 34, 78, 4, acc[2])
	Px.rect(gf, 3, fb - 34, 78, 1, acc[3])
	Px.rect(gf, 3, fb - 31, 78, 1, acc[1])
	Px.rect(gf, 3, fb - 2, 78, 2, CONCRETE[1])
	B._stamp(im, gf)
	_shop_bay(im, kind, 7, fb, 26, 26, acc)
	_shop_hall(im, 37, fb - 25, 21, 17, seed, acc)
	_roller(im, 62, fb, 15, 24)
	LA.works_sig(im, kind, 90, fb + 2, 104, 6, acc)
	WA._goods(im, kind, [2, 44], by, acc)
	return im

## An open bay in steel: lamps, a pale back wall, the trade's goods on the floor.
static func _shop_bay(im: Image, kind: String, x: int, foot: int, w: int, h: int, acc: Array) -> void:
	var b := B._lay(im)
	Px.rect(b, x, foot - h, w, h, METAL[2])
	Px.rect(b, x, foot - h, w, 1, METAL[4])
	Px.rect(b, x + 2, foot - h + 3, w - 4, h - 3, P.SLATE[1])
	Px.rect(b, x + 2, foot - 3, w - 4, 3, P.SLATE[3])
	B._stamp(im, b)
	for k in range(x + 5, x + w - 4, 8):
		Px.rect(im, k - 1, foot - h + 5, 4, 2, LIT_HI)
		Px.rect(im, k - 2, foot - h + 7, 6, 3, LIT)
	var g := B._lay(im)
	LA.works_goods(g, kind, x + w / 2 - 7, foot - 1, acc)
	B._stamp(im, g)

## The hall window: a robot arm over a belt of parts, lit from behind.
static func _shop_hall(im: Image, x: int, y: int, w: int, h: int, seed: int, acc: Array) -> void:
	var b := B._lay(im)
	Px.rect(b, x, y, w, h, METAL[2])
	Px.rect(b, x, y, w, 1, METAL[4])
	Px.rect(b, x + 2, y + 2, w - 4, h - 4, LIT)
	Px.rect(b, x + 2, y + 2, w - 4, 2, LIT_HI)
	Px.rect(b, x + 2, y + h - 5, w - 4, 3, METAL[1])
	B._stamp(im, b)
	var ax := x + w / 2 - 3
	Px.rect(im, ax - 1, y + h - 7, 4, 2, P.INK_SOFT)
	Px.line(im, ax, y + h - 7, ax + 1, y + 5, P.ROOF[2], 2)
	Px.line(im, ax + 1, y + 5, ax + 6, y + 7, P.ROOF[2], 2)
	for k in range(x + 3, x + w - 4, 6):
		Px.rect(im, k, y + h - 7, 3, 2, acc[2])

static func _roller(im: Image, x: int, foot: int, w: int, h: int) -> void:
	var b := B._lay(im)
	Px.rect(b, x - 1, foot - h - 1, w + 2, h + 1, METAL[1])
	for k in range(foot - h, foot - 1, 3):
		Px.rect(b, x, k, w, 2, METAL[3])
		Px.rect(b, x, k, w, 1, METAL[4])
	Px.rect(b, x, foot - 4, w, 2, P.WHEAT[2])
	for k in range(x + 1, x + w - 1, 4):
		Px.rect(b, k, foot - 4, 2, 2, P.INK_SOFT)
	B._stamp(im, b)
