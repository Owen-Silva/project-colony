extends RefCounted
## Levels 6 and 7 of the building ladder, drawn by hand (briefs/towers-t2.md): each family has a top of its own, so a
## downtown tells the works from the farm at half zoom. L6 = blue curtain glass and steel; L7 = white ceramic ribs,
## violet glass and gardens. Homes L6/L7 stay in levels_art.gd.
##   works    a wide glass block, steam pipes up its side into the kind's own plant, stacks and a big product sign on top
##   farm     stepped tray floors of crops under an arched greenhouse; then a pointed garden spire
##   storage  a squat rack hall with three big doors and a crane on the roof; then a drone hub under a round deck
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
## Level 7's glass: between the blue of level 6 and a true violet, so it reads as its own stage by day.
const VIOLET := [Color("#1f1a48"), Color("#35307c"), Color("#5148a8"), Color("#746cca"), Color("#a9a6ec"), Color("#e6e2ff")]
const LIT = P.LIT
const LIT_HI = P.LIT_HI

const DRAWN := {"works": [6, 7], "farm": [6, 7], "storage": [6, 7], "power": [6, 7], "research": [6, 7], "ranch": [6, 7], "mine": [6, 7]}

static func drawn(fam: String, l: int) -> bool:
	return (DRAWN.get(fam, []) as Array).has(l)

static func image(fam: String, l: int, kind: String, seed: int, acc: Array) -> Image:
	match "%s_%d" % [fam, l]:
		"works_6": return _works6(kind, seed, acc)
		"farm_6": return _farm6(seed)
		"farm_7": return _farm7(seed)
		"storage_6": return _storage6(seed)
		"storage_7": return _storage7(seed)
		"works_7": return _works7(kind, seed, acc)
		"power_6": return _power6(seed)
		"power_7": return _power7(seed)
		"research_6": return _research6(seed)
		"research_7": return _research7(seed)
		"ranch_6": return _ranch6(seed)
		"ranch_7": return _ranch7(seed)
		"mine_6": return _mine6(seed)
		"mine_7": return _mine7(seed)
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
	var fur := kind == "smelter"                 # its smoke spot is fixed in industry_view.gd: 33 right, 93 up
	LA.works_sig(im, kind, 85 if fur else 90, fb + 2, 85 if fur else 104, 6, acc)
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

# ---------- farm ----------

## Tray floors that step in as they climb, a different crop on each, and a greenhouse vault on top.
static func _farm6(seed: int) -> Image:
	var by := 203
	var im := LA._cv(by)
	var fb := by - 10
	WA._apron(im, by, fb, CONCRETE, seed)
	var r := Px.rng(seed, 606)
	var y0 := fb - 28                          # the top of the market hall
	var top := y0 - 8 * 14
	# the vault
	var g := B._lay(im)
	_vault(g, 52, top + 2, 27, 42, seed)
	B._stamp(im, g)
	var fin := B._lay(im)
	Px.rect(fin, 51, top - 48, 2, 9, METAL[3])
	Px.ellipse(fin, 52.0, float(top - 48), 2.5, 2.5, METAL[4])
	B._stamp(im, fin)
	# the water tank beside it
	var tk := B._lay(im)
	LA._legs(tk, 82, 88, top - 2, top + 13, METAL)
	LA._cyl(tk, 80, top - 14, 12, 14, METAL)
	LA._hump(tk, 86, top - 13, 6.0, 5, METAL)
	Px.rect(tk, 80, top - 8, 12, 2, P.WATER[3])
	for i in 8:
		var f := 7 - i                         # 0 = the lowest floor, drawn last
		var hw := 45 - f * 2
		if f == 6:
			B._stamp(im, tk)
		_tray(im, 52 - hw, y0 - (f + 1) * 14, hw * 2, f, seed, r)
	# two downpipes
	var dp := B._lay(im)
	Px.rect(dp, 5, y0 - 6, 2, 34, METAL[3])
	Px.rect(dp, 97, y0 - 6, 2, 34, METAL[1])
	B._stamp(im, dp)
	# the market hall
	var m := B._lay(im)
	LA._face(m, 8, y0, 88, 28, CONCRETE, 3)
	_band(m, 7, y0, 90, 4, METAL)
	Px.rect(m, 8, fb - 2, 88, 2, CONCRETE[1])
	B._stamp(im, m)
	for k in 4:
		var x := 11 + k * 21
		if k == 1:
			var dr := B._lay(im)
			Px.rect(dr, x, y0 + 8, 19, 20, METAL[1])
			Px.rect(dr, x + 1, y0 + 9, 8, 19, LIT)
			Px.rect(dr, x + 10, y0 + 9, 8, 19, LIT)
			Px.rect(dr, x + 1, y0 + 9, 17, 2, LIT_HI)
			Px.rect(dr, x + 9, y0 + 9, 1, 19, METAL[1])
			B._stamp(im, dr)
		else:
			var st := B._lay(im)
			Px.rect(st, x, y0 + 10, 19, 12, GLASS[1])
			Px.rect(st, x + 1, y0 + 14, 17, 5, LIT)
			B._stamp(im, st)
			LA._veg_crate(im, x + 1, y0 + 19, 17, 8, r, [[P.BERRY[2]], [P.LEAF[3]], [P.WHEAT[2]], [P.ROOF[3]]][k])
		var aw := B._lay(im)                   # striped awnings
		for s in 5:
			Px.rect(aw, x - 1 + s * 4, y0 + 6, 5 if s == 4 else 4, 6, P.LEAF[3] if s % 2 == 0 else P.WHITE)
			Px.rect(aw, x - 1 + s * 4, y0 + 11, 5 if s == 4 else 4, 1, P.LEAF[2] if s % 2 == 0 else P.WOOL[1])
		B._stamp(im, aw)
	for k in 3:
		LA._veg_crate(im, 14 + k * 13, by - 9, 11, 8, r, [[P.BERRY[2]], [P.WHEAT[2]], [P.LEAF[3]]][k])
	LA._tree(im, 88, by - 2, 6)
	return im

## The garden spire: bright tray floors of crops hung in a white ceramic frame that closes to a point, two belts of
## trees round it, and a greenhouse garden under the tip.
const SPIRE_HW := 37            # half the shaft's width
const SPIRE_TIP := 128          # rows from the shoulder to the point

## Half the width of the frame k rows above its shoulder: two arcs that meet in a point.
static func _spire_hw(k: int) -> int:
	if k <= 0:
		return SPIRE_HW
	var hw := float(SPIRE_HW)
	var h := float(SPIRE_TIP)
	var arc := (h * h + hw * hw) / (2.0 * hw)
	return maxi(0, roundi(hw - arc + sqrt(maxf(0.0, arc * arc - float(k * k)))))

static func _farm7(seed: int) -> Image:
	var by := 386
	var im := LA._cv(by)
	var fb := by - 8
	WA._apron(im, by, fb, CERAMIC, seed)
	var foot := fb - 40                          # the shaft stands on the market's roof garden
	var sh := foot - 11 * 17                     # the shoulder: straight below it, closing above
	var tip := sh - SPIRE_TIP
	var ms := B._lay(im)                         # the mast with a double-helix wind turbine
	Px.rect(ms, 51, tip - 22, 2, 34, CERAMIC[2])
	for y in range(tip - 20, tip + 2):
		var g := float(y) * 0.29
		Px.rect(ms, 51 + roundi(sin(g) * 6.0), y, 2, 1, CERAMIC[4])
		Px.rect(ms, 51 + roundi(sin(g + PI) * 6.0), y, 2, 1, CERAMIC[2])
	B._stamp(im, ms)
	Px.rect(im, 51, tip - 24, 2, 3, P.BEACON)
	# everything inside the frame, row by row, so the panes close with the point
	var t := B._lay(im)
	for y in range(tip, foot):
		var hw := _spire_hw(sh - y)
		if hw < 1:
			continue
		Px.rect(t, 52 - hw, y, hw * 2, 1, VIOLET[3])
		Px.rect(t, 52 - hw, y, maxi(1, hw * 2 / 5), 1, VIOLET[4])
		Px.rect(t, 52 + hw * 3 / 5, y, hw - hw * 3 / 5, 1, VIOLET[2])
	for f in 14:                                 # tray floors, 17 px each, three of them in the narrowing part
		var y := foot - f * 17
		var hw := _spire_hw(sh - (y - 14))
		_spire_tray(t, 52 - hw + 2, y, hw * 2 - 4, f, seed)
	_spire_garden(t, foot - 14 * 17, tip, sh)
	B._stamp(im, t)
	_spire_ribs(im, tip, sh, foot)
	for k: int in [5, 10]:                       # two belts of trees round the shaft
		var y := foot - k * 17
		var hw := _spire_hw(sh - y) + 8
		_ledge(im, 52 - hw, 52 + hw, y - 3, seed + k, [52 - hw + 5, 52 - hw + 15, 52 - 9, 52 + 9, 52 + hw - 16, 52 + hw - 6])
	_market(im, fb, seed)
	return im

## One tray floor of the spire: violet panes (a few lit, some under pink grow lamps), a tall row of crop, a white planter
## with green hanging over it. foot = the row under the planter.
static func _spire_tray(t: Image, x: int, foot: int, w: int, f: int, seed: int) -> void:
	for i in w / 12 + 1:
		var px := x + i * 12
		var pw := mini(11, x + w - px)
		if pw < 4:
			break
		var h := Px.hash3(i, f, seed + 71) % 10
		if h < 2:
			Px.rect(t, px, foot - 15, pw, 10, LIT)
			Px.rect(t, px, foot - 15, pw, 1, LIT_HI)
		elif h < 5:
			Px.rect(t, px, foot - 15, pw, 1, P.GROW)
	_crop(t, x, foot - 4, w, [0, 1, 2, 3, 5][(f * 2 + 1) % 5], seed + f)
	Px.rect(t, x - 1, foot - 5, w + 2, 5, CERAMIC[3])
	Px.rect(t, x - 1, foot - 5, w + 2, 1, CERAMIC[4])
	Px.rect(t, x - 1, foot - 1, w + 2, 1, CERAMIC[1])
	for i in w / 4:                              # leaves and vines over the planter's edge
		var h := Px.hash3(i, f, seed + 72)
		if h % 3 > 0:
			Px.rect(t, x + i * 4, foot - 5, 3, 1 + h % 3, P.LEAF[3 if i % 2 == 0 else 2])
		if h % 11 == 0:
			Px.rect(t, x + i * 4 + 1, foot - 4, 1, 7, P.LEAF[2])

## The greenhouse in the point: trees on a lawn behind pale panes.
static func _spire_garden(t: Image, foot: int, tip: int, sh: int) -> void:
	for y in range(tip, foot):
		var hw := _spire_hw(sh - y)
		if hw < 1:
			continue
		Px.rect(t, 52 - hw, y, hw * 2, 1, GLASS[4])
		Px.rect(t, 52 - hw / 4, y, hw + hw / 4, 1, GLASS[3])
	var hw := _spire_hw(sh - foot)
	Px.rect(t, 52 - hw, foot - 4, hw * 2, 4, P.GRASS[2])
	Px.rect(t, 52 - hw, foot - 4, hw * 2, 1, P.GRASS[3])
	for q: Array in [[-12, 9, 6], [12, 8, 6], [1, 17, 9]]:   # x from the middle, trunk height, crown radius
		Px.rect(t, 52 + q[0], foot - q[1], 2, q[1] - 3, P.WOOD[1])
		Px.shaded_ellipse(t, 53.0 + q[0], float(foot - q[1] - 3), float(q[2]), q[2] + 1.0, P.LEAF, 1, 4)
	for x: int in [46, 59]:                      # two garden lamps on the lawn
		Px.rect(t, x, foot - 9, 1, 6, P.INK_SOFT)
		Px.rect(t, x - 1, foot - 12, 3, 3, LIT)
		Px.rect(t, x - 1, foot - 12, 3, 1, LIT_HI)

## The white frame: two edge ribs and two inner ones that follow the outline up to the point.
static func _spire_ribs(im: Image, tip: int, sh: int, foot: int) -> void:
	var r := B._lay(im)
	for y in range(tip - 2, foot):
		var hw := _spire_hw(sh - maxi(y, tip))
		var a := hw * 2 / 5
		Px.rect(r, 52 - a - 1, y, 2, 1, CERAMIC[4])
		Px.rect(r, 52 + a, y, 2, 1, CERAMIC[2])
		Px.rect(r, 52 - hw - 2, y, 4, 1, CERAMIC[3])
		Px.rect(r, 52 - hw - 2, y, 2, 1, CERAMIC[4])
		Px.rect(r, 52 + hw - 2, y, 4, 1, CERAMIC[2])
		Px.rect(r, 52 + hw + 1, y, 1, 1, CERAMIC[1])
	B._stamp(im, r)

## The market at the foot of the spire: a roof garden over four striped stalls and a glass door.
static func _market(im: Image, fb: int, seed: int) -> void:
	_ledge(im, 3, 101, fb - 36, seed + 9, [9, 18, 87, 95])
	var r := Px.rng(seed, 607)
	var m := B._lay(im)
	LA._face(m, 4, fb - 32, 96, 32, CERAMIC, 3)
	Px.rect(m, 4, fb - 3, 96, 3, CERAMIC[1])
	B._stamp(im, m)
	for k in 4:
		var x: int = [7, 26, 60, 79][k]
		var st := B._lay(im)
		Px.rect(st, x, fb - 21, 18, 18, VIOLET[1])
		Px.rect(st, x + 1, fb - 17, 16, 7, LIT)
		Px.rect(st, x + 1, fb - 17, 16, 1, LIT_HI)
		B._stamp(im, st)
		LA._veg_crate(im, x + 1, fb - 11, 16, 9, r, [[P.BERRY[2]], [P.LEAF[3]], [P.WHEAT[2]], [P.ROOF[3]]][k])
		var aw := B._lay(im)
		var c: Array = P.LEAF if k % 2 == 0 else P.BERRY
		for s in 5:
			Px.rect(aw, x - 1 + s * 4, fb - 25, 4, 7, c[2] if s % 2 == 0 else P.WHITE)
			Px.rect(aw, x - 1 + s * 4, fb - 19, 4, 1, c[1] if s % 2 == 0 else P.WOOL[1])
		B._stamp(im, aw)
	_glass_door(im, 52, fb, CERAMIC)

## One tray floor, 14 px: glass behind, a row of crop, the steel planter in front.
static func _tray(im: Image, x: int, y: int, w: int, f: int, seed: int, r: RandomNumberGenerator) -> void:
	var t := B._lay(im)
	Px.rect(t, x + 3, y, w - 6, 10, GLASS[1])
	for i in (w - 8) / 7:
		var px := x + 4 + i * 7
		if LA._lit(seed, 66, i, f, 34):
			Px.rect(t, px, y + 1, 6, 8, LIT)
			Px.rect(t, px, y + 1, 6, 1, LIT_HI)
		else:
			Px.rect(t, px, y + 1, 6, 8, GLASS[2])
			Px.rect(t, px, y + 1, 3, 3, GLASS[3])
	_crop(t, x + 1, y + 9, w - 2, f, seed)
	Px.rect(t, x, y + 9, w, 5, METAL[3])
	Px.rect(t, x, y + 9, w, 1, METAL[4])
	Px.rect(t, x, y + 12, w, 2, METAL[1])
	Px.rect(t, x + w - 3, y + 9, 3, 4, METAL[2])
	for k in range(x + 9, x + w - 4, 12):
		Px.rect(t, k, y + 10, 1, 2, METAL[2])
	B._stamp(im, t)

## A row of crop standing on row foot - 1: six kinds, one per floor.
static func _crop(t: Image, x: int, foot: int, w: int, f: int, seed: int) -> void:
	match f % 6:
		0, 4:                                      # lettuces
			for k in range(x + 2, x + w - 3, 7):
				Px.shaded_ellipse(t, k + 2.5, foot - 2.0, 3.6, 3.2, P.LEAF, 2, 4)
		1:                                         # tomatoes on canes
			for k in range(x + 1, x + w - 4, 6):
				Px.shaded_ellipse(t, k + 2.0, foot - 3.5, 3.2, 4.4, P.LEAF, 1, 3)
				Px.rect(t, k + 1, foot - 5, 2, 2, P.CLOTH_RED[2])
				Px.rect(t, k + 3, foot - 3, 2, 2, P.CLOTH_RED[3])
		2:                                         # wheat
			Px.rect(t, x, foot - 5, w, 5, P.WHEAT[1])
			for k in w:
				var h := 5 + Px.hash3(k, seed, 662) % 4
				if k % 2 == 0:
					Px.rect(t, x + k, foot - h, 1, h, P.WHEAT[2])
					Px.rect(t, x + k, foot - h, 1, 3, P.WHEAT[3])
		3:                                         # strawberries hanging over the edge
			for k in range(x + 1, x + w - 4, 5):
				Px.shaded_ellipse(t, k + 2.0, foot - 1.5, 3.0, 2.6, P.LEAF, 2, 4)
				Px.rect(t, k + 1, foot - 1, 2, 2, P.BERRY[2])
		_:                                         # tall maize
			for k in range(x + 1, x + w - 2, 4):
				Px.rect(t, k + 1, foot - 8, 1, 8, P.LEAF[2])
				Px.rect(t, k, foot - 6, 1, 3, P.LEAF[3])
				Px.rect(t, k + 2, foot - 7, 1, 4, P.LEAF[4])
				if k % 8 < 4:
					Px.rect(t, k + 1, foot - 5, 2, 3, P.WHEAT[3])

## A half-round greenhouse, hw px to each side, h px tall, its foot row at foot: panes, ribs, green inside.
static func _vault(g: Image, cx: int, foot: int, hw: int, h: int, seed: int) -> void:
	var wall := h - hw + 4                      # straight sides, then the arch
	for k in h:
		var yy := foot - 1 - k
		var half := hw
		if k > wall:
			var f := float(k - wall) / float(h - wall)
			half = roundi(sqrt(maxf(0.0, 1.0 - f * f)) * hw)
		if half < 1:
			continue
		Px.rect(g, cx - half, yy, half * 2, 1, GLASS[3])
		Px.rect(g, cx - half, yy, maxi(1, half / 3), 1, GLASS[4])
		Px.rect(g, cx + half * 2 / 3, yy, half - half * 2 / 3, 1, GLASS[2])
	Px.rect(g, cx - hw + 3, foot - 9, hw * 2 - 6, 2, P.GROW)
	for i in 5:                                 # small trees and vines behind the panes
		var tx := cx - hw + 7 + i * 10
		Px.shaded_ellipse(g, float(tx), foot - 12.0 - (i % 2) * 5, 5.0, 6.0, P.LEAF, 1, 4)
	Px.rect(g, cx - hw, foot - 5, hw * 2, 3, P.LEAF[2])
	for i in range(cx - hw + 2, cx + hw - 2, 4):
		Px.rect(g, i, foot - 7, 2, 3, P.LEAF[3])
	for n in range(-2, 3):                      # ribs fan to the crown
		var bx := cx + n * (hw * 2 / 5)
		Px.rect(g, bx, foot - wall, 1, wall, METAL[4])
		var last := bx
		for k in range(wall, h):
			var f := float(k - wall) / float(h - wall)
			var x := cx + roundi(sqrt(maxf(0.0, 1.0 - f * f)) * n * hw * 2.0 / 5.0)
			Px.rect(g, mini(x, last), foot - 1 - k, absi(x - last) + 1, 1, METAL[4])
			last = x
	Px.rect(g, cx - hw, foot - wall, hw * 2, 1, METAL[4])
	Px.rect(g, cx - hw, foot - 2, hw * 2, 2, METAL[2])

# ---------- storage ----------

const RACK := [P.WOOD, P.WHEAT, P.CLOTH_TEAL, P.ROOF, P.WOOD, P.CANVAS, P.CLOTH_RED, P.WOOD]

## Squat and wide: crates on racks behind blue glass, three big doors, a gantry crane over the containers on the roof.
static func _storage6(seed: int) -> Image:
	var by := 166
	var im := LA._cv(by)
	var fb := by - 9
	var top := fb - 88                          # 46 px of racks over 42 px of doors
	WA._apron(im, by, fb, CONCRETE, seed)
	var rf := B._lay(im)
	LA._deck(rf, 5, top - 22, 94, 24, METAL, CONCRETE, seed + 5)
	B._stamp(im, rf)
	_crane(im, 9, 94, top - 58, top - 8)
	_container(im, 14, top - 6, 24, 11, P.CLOTH_TEAL)
	_container(im, 40, top - 6, 24, 11, P.WHEAT)
	_container(im, 19, top - 17, 24, 11, P.CLOTH_RED)
	_container(im, 68, top - 5, 24, 11, P.ROOF)
	var bl := B._lay(im)
	Px.rect(bl, 5, top, 94, 88, METAL[1])
	for j in 4:                                 # racks: crates in every bay, a lamp in some
		for i in 10:
			var x := 9 + i * 9
			var y := top + 5 + j * 10
			var lit := LA._lit(seed, 67, i, j, 30)
			Px.rect(bl, x, y, 8, 9, LIT if lit else GLASS[1])
			if lit:
				Px.rect(bl, x, y, 8, 1, LIT_HI)
			else:
				Px.rect(bl, x, y, 8, 1, GLASS[3])
				Px.rect(bl, x, y, 1, 5, GLASS[3])
			var c: Array = RACK[Px.hash3(i, j, seed + 3) % RACK.size()]
			var h := 4 + Px.hash3(i, j, seed + 4) % 3
			if Px.hash3(i, j, seed + 5) % 8 > 0:
				Px.rect(bl, x + 1, y + 9 - h, 6, h, c[2])
				Px.rect(bl, x + 1, y + 9 - h, 6, 1, c[3])
				Px.rect(bl, x + 6, y + 9 - h, 1, h, c[1])
	for k: int in [5, 34, 63, 96]:              # the big steel frame in front of the glass
		Px.rect(bl, k, top, 3, 88, METAL[3])
		Px.rect(bl, k, top, 1, 88, METAL[4])
		Px.rect(bl, k + 2, top, 1, 88, METAL[1])
	_band(bl, 5, top, 94, 4, METAL)
	_band(bl, 5, top + 45, 94, 5, P.WHEAT + [P.WHEAT[3]])
	B._stamp(im, bl)
	for i in 3:
		_dock_door(im, 9 + i * 29, fb, 25, 34, i, seed)
	_truck(im, 41, by - 1)
	return im

## The drone hub: two stacked rack blocks in a white frame, containers behind violet glass, a glass lift up the middle,
## drone decks on both sides and a round landing deck on top.
static func _storage7(seed: int) -> Image:
	var by := 274
	var im := LA._cv(by)
	var fb := by - 8
	WA._apron(im, by, fb, CERAMIC, seed)
	var pod := fb - 42                           # top of the podium, of the wide block, of the narrow one
	var low := pod - 100
	var up := low - 66
	_hub_deck(im, up - 6)
	_hub_block(im, 19, up, 66, 4, seed + 1)
	_drone_deck(im, 1, 20, low - 20, P.CLOTH_RED)
	_drone_deck(im, 84, 103, low - 38, P.WHEAT)
	_ledge(im, 5, 99, low - 3, seed + 2, [10, 92, 99])
	_hub_block(im, 8, low + 4, 88, 6, seed + 3)
	_ledge(im, 2, 102, pod - 3, seed + 4, [7, 18, 86, 97])
	var lf := B._lay(im)                         # the lift: a glass shaft and its lit car with a crate
	Px.rect(lf, 46, up + 2, 12, pod - up - 4, GLASS[3])
	Px.rect(lf, 48, up + 2, 3, pod - up - 4, GLASS[4])
	Px.rect(lf, 46, up + 2, 2, pod - up - 4, CERAMIC[4])
	Px.rect(lf, 56, up + 2, 2, pod - up - 4, CERAMIC[2])
	for y in range(up + 10, pod - 6, 16):
		Px.rect(lf, 48, y, 8, 1, GLASS[2])
	Px.rect(lf, 47, low + 40, 10, 13, LIT)
	Px.rect(lf, 47, low + 40, 10, 1, LIT_HI)
	Px.rect(lf, 49, low + 46, 6, 6, P.CLOTH_TEAL[2])
	Px.rect(lf, 49, low + 46, 6, 1, P.CLOTH_TEAL[3])
	Px.rect(lf, 46, low + 52, 12, 2, CERAMIC[4])
	B._stamp(im, lf)
	var m := B._lay(im)                          # the podium: three doors, the middle one open
	LA._face(m, 5, pod + 4, 94, fb - pod - 4, CERAMIC, 3)
	_band(m, 5, pod + 4, 94, 3, VIOLET)
	B._stamp(im, m)
	for i in 3:
		_dock_door(im, 9 + i * 29, fb, 25, 30, i, seed)
	_truck(im, 41, by - 1)
	return im

## One block of the hub: rows of 16 px, each bay a container on a white shelf behind violet glass; some bays are lit.
static func _hub_block(im: Image, x: int, y: int, w: int, rows: int, seed: int) -> void:
	var t := B._lay(im)
	var h := rows * 16
	Px.rect(t, x, y, w, h, VIOLET[2])
	var n := (w - 4) / 14
	var x0 := x + (w - n * 14) / 2
	for j in rows:
		for i in n:
			var bx := x0 + i * 14
			var yy := y + j * 16
			var lit := LA._lit(seed, 68, i, j, 26)
			Px.rect(t, bx + 1, yy, 12, 14, LIT if lit else VIOLET[3])
			Px.rect(t, bx + 1, yy, 12, 1, LIT_HI if lit else VIOLET[4])
			if not lit:
				Px.rect(t, bx + 1, yy, 3, 6, VIOLET[4])
			var c: Array = RACK[Px.hash3(i, j, seed + 6) % RACK.size()]
			var ch := 7 + Px.hash3(i, j, seed + 7) % 4
			if Px.hash3(i, j, seed + 8) % 7 > 0:     # a container with a lit top edge and two seams
				Px.rect(t, bx + 2, yy + 14 - ch, 10, ch, c[2])
				Px.rect(t, bx + 2, yy + 14 - ch, 10, 1, c[3])
				Px.rect(t, bx + 5, yy + 15 - ch, 1, ch - 1, c[1])
				Px.rect(t, bx + 8, yy + 15 - ch, 1, ch - 1, c[1])
				Px.rect(t, bx + 11, yy + 14 - ch, 1, ch, c[1])
			Px.rect(t, bx, yy, 1, 16, CERAMIC[3])
		Px.rect(t, x, y + j * 16 + 14, w, 2, CERAMIC[3])
		Px.rect(t, x, y + j * 16 + 14, w, 1, CERAMIC[4])
	Px.rect(t, x, y, 4, h, CERAMIC[4])
	Px.rect(t, x + w - 4, y, 4, h, CERAMIC[2])
	B._stamp(im, t)

## A deck held out from the wall on a strut, with a parked drone. y = its floor.
static func _drone_deck(im: Image, x0: int, x1: int, y: int, crate: Array) -> void:
	var d := B._lay(im)
	var wall := x1 if x0 < 52 else x0
	var out := x0 + 6 if x0 < 52 else x1 - 6
	Px.line(d, out, y + 3, wall, y + 11, CERAMIC[2], 2)
	Px.rect(d, x0, y, x1 - x0, 4, CERAMIC[3])
	Px.rect(d, x0, y, x1 - x0, 1, P.WHITE)
	Px.rect(d, x0, y + 3, x1 - x0, 1, CERAMIC[1])
	B._stamp(im, d)
	Px.rect(im, x0 + 1, y + 2, x1 - x0 - 2, 1, P.NEON_MID)
	_container(im, (x0 + x1) / 2 - 6, y - 1, 12, 7, crate)
	LA._drone(im, clampi((x0 + x1) / 2, 11, 92), y - 13, [])

## The round landing deck: a white saucer on a flared neck, a control cab, two pads and drones coming and going.
static func _hub_deck(im: Image, y: int) -> void:
	var n := B._lay(im)
	Px.poly(n, B._pv([22, y + 2, 82, y + 2, 74, y + 12, 30, y + 12]), CERAMIC[2])
	Px.poly(n, B._pv([22, y + 2, 46, y + 2, 46, y + 12, 30, y + 12]), CERAMIC[3])
	B._stamp(im, n)
	var d := B._lay(im)
	Px.ellipse(d, 52.0, y - 1.0, 48.0, 8.0, CERAMIC[1])
	Px.ellipse(d, 52.0, y - 3.0, 48.0, 8.0, CERAMIC[3])
	Px.ellipse(d, 52.0, y - 5.0, 48.0, 8.0, P.WHITE)
	Px.ellipse(d, 52.0, y - 5.0, 45.0, 6.5, CERAMIC[2])
	for cx: int in [24, 81]:                     # two pads with a cyan ring
		Px.ellipse(d, float(cx), y - 5.0, 14.0, 4.0, P.NEON_MID)
		Px.ellipse(d, float(cx), y - 5.0, 12.0, 3.0, VIOLET[2])
	B._stamp(im, d)
	var c := B._lay(im)                          # the cab: a glass ring under a white cap
	Px.rect(c, 42, y - 26, 20, 21, CERAMIC[3])
	Px.rect(c, 42, y - 26, 6, 21, CERAMIC[4])
	Px.rect(c, 57, y - 26, 5, 21, CERAMIC[2])
	Px.rect(c, 49, y - 14, 6, 9, VIOLET[1])
	B._stamp(im, c)
	var g := B._lay(im)
	Px.rect(g, 38, y - 28, 28, 8, VIOLET[3])
	Px.rect(g, 38, y - 28, 9, 8, VIOLET[4])
	Px.rect(g, 48, y - 26, 8, 6, LIT)
	Px.rect(g, 48, y - 26, 8, 1, LIT_HI)
	Px.rect(g, 36, y - 31, 32, 3, CERAMIC[3])
	Px.rect(g, 36, y - 31, 32, 1, P.WHITE)
	Px.rect(g, 36, y - 20, 32, 2, CERAMIC[2])
	B._stamp(im, g)
	Px.rect(im, 51, y - 41, 2, 10, METAL[1])
	Px.rect(im, 51, y - 43, 2, 3, P.BEACON)
	_container(im, 17, y - 5, 14, 8, P.CLOTH_TEAL)
	LA._drone(im, 24, y - 18, [])
	LA._drone(im, 82, y - 30, P.WHEAT)

static func _container(im: Image, x: int, foot: int, w: int, h: int, ramp: Array) -> void:
	var c := B._lay(im)
	Px.rect(c, x, foot - h, w, h, ramp[2])
	Px.rect(c, x, foot - h, w, 2, ramp[3])
	for k in range(x + 3, x + w - 1, 3):
		Px.rect(c, k, foot - h + 3, 1, h - 4, ramp[1])
	Px.rect(c, x, foot - 1, w, 1, ramp[1])
	B._stamp(im, c)

## A yellow gantry from x0 to x1: two legs, a deep beam, a trolley with a container on its cable.
static func _crane(im: Image, x0: int, x1: int, y: int, foot: int) -> void:
	var y4: Array = P.WHEAT
	var s := B._lay(im)
	for k: int in [x0, x1 - 4]:
		Px.rect(s, k, y + 6, 4, foot - y - 6, y4[2])
		Px.rect(s, k, y + 6, 1, foot - y - 6, y4[3])
		Px.rect(s, k + 3, y + 6, 1, foot - y - 6, y4[1])
	Px.line(s, x0 + 4, y + 18, x0 + 14, y + 8, y4[1], 2)
	Px.line(s, x1 - 5, y + 18, x1 - 15, y + 8, y4[1], 2)
	Px.rect(s, x0 - 3, y, x1 - x0 + 6, 8, y4[2])
	Px.rect(s, x0 - 3, y, x1 - x0 + 6, 2, y4[3])
	Px.rect(s, x0 - 3, y + 7, x1 - x0 + 6, 1, y4[1])
	for k in range(x0 + 2, x1 - 4, 8):
		Px.line(s, k, y + 6, k + 4, y + 2, y4[0])
		Px.line(s, k + 4, y + 2, k + 8, y + 6, y4[0])
	B._stamp(im, s)
	var t := B._lay(im)
	B._box(t, 62, y - 3, 16, 7, METAL[4], METAL[3], METAL[1])
	Px.rect(t, 65, y + 4, 1, 16, P.INK_SOFT)
	Px.rect(t, 74, y + 4, 1, 16, P.INK_SOFT)
	B._stamp(im, t)
	_container(im, 58, y + 30, 24, 11, P.CLOTH_TEAL)
	Px.rect(im, x0 - 2, y - 3, 3, 3, P.BEACON)
	Px.rect(im, x1 - 1, y - 3, 3, 3, P.BEACON)

static func _dock_door(im: Image, x: int, foot: int, w: int, h: int, i: int, seed: int) -> void:
	var d := B._lay(im)
	Px.rect(d, x, foot - h, w, h, METAL[2])
	Px.rect(d, x + 2, foot - h + 2, w - 4, h - 2, P.SLATE[1])
	if i == 1:                                  # the open one: lamps and crates inside
		Px.rect(d, x + 2, foot - h + 2, w - 4, 6, METAL[3])
		Px.rect(d, x + 2, foot - h + 4, w - 4, 1, METAL[1])
		Px.rect(d, x + 2, foot - h + 8, w - 4, h - 8, LIT)
		Px.rect(d, x + 2, foot - h + 8, w - 4, 2, LIT_HI)
	else:
		for k in range(foot - h + 2, foot - 2, 4):
			Px.rect(d, x + 2, k, w - 4, 3, METAL[3])
			Px.rect(d, x + 2, k, w - 4, 1, METAL[4])
		Px.rect(d, x + 7, foot - h + 9, w - 14, 9, P.WHITE)
	B._stamp(im, d)
	if i != 1:                                  # its number
		var cx := x + w / 2
		if i == 0:
			Px.rect(im, cx, foot - h + 11, 1, 5, P.INK_SOFT)
			Px.rect(im, cx - 1, foot - h + 12, 1, 1, P.INK_SOFT)
		else:
			for k in 3:
				Px.rect(im, cx - 1, foot - h + 11 + k * 2, 3, 1, P.INK_SOFT)
			Px.rect(im, cx + 1, foot - h + 11, 1, 5, P.INK_SOFT)
	for k: int in [x, x + w - 2]:               # striped jambs
		for y in range(foot - 12, foot, 4):
			Px.rect(im, k, y, 2, 2, P.WHEAT[2])
			Px.rect(im, k, y + 2, 2, 2, P.INK_SOFT)

## A truck backed up to the open door.
static func _truck(im: Image, x: int, foot: int) -> void:
	var t := B._lay(im)
	Px.rect(t, x, foot - 22, 19, 17, P.WOOL[2])
	Px.rect(t, x, foot - 22, 19, 2, P.WOOL[3])
	Px.rect(t, x + 17, foot - 22, 2, 17, P.WOOL[1])
	Px.rect(t, x + 2, foot - 17, 14, 3, P.CLOTH_TEAL[2])
	Px.rect(t, x + 1, foot - 10, 17, 6, P.CLOTH_TEAL[2])
	Px.rect(t, x + 3, foot - 10, 13, 3, GLASS[1])
	Px.rect(t, x + 4, foot - 10, 5, 1, GLASS[4])
	Px.rect(t, x + 1, foot - 5, 17, 2, METAL[1])
	Px.rect(t, x + 2, foot - 3, 4, 3, P.INK_SOFT)
	Px.rect(t, x + 13, foot - 3, 4, 3, P.INK_SOFT)
	Px.rect(t, x + 1, foot - 6, 3, 2, LIT_HI)
	Px.rect(t, x + 15, foot - 6, 3, 2, LIT_HI)
	B._stamp(im, t)

# ---------- works, level 7 ----------

## A violet glass block in a white ceramic frame: ribs every rib px, the trade's colour in a thin line under the coping.
static func _violet(im: Image, x: int, y: int, w: int, h: int, rib: int, pct: int, seed: int, acc: Array) -> void:
	var b := B._lay(im)
	_wall(b, x, y, w, h, VIOLET, 6, 7, pct, seed, 5)
	for k in range(x + rib, x + w - 4, rib):
		Px.rect(b, k, y, 2, h, CERAMIC[3])
		Px.rect(b, k + 1, y, 1, h, CERAMIC[2])
	Px.rect(b, x, y, 3, h, CERAMIC[4])
	Px.rect(b, x + 2, y, 1, h, CERAMIC[2])
	Px.rect(b, x + w - 3, y, 3, h, CERAMIC[2])
	Px.rect(b, x + w - 1, y, 1, h, CERAMIC[1])
	Px.rect(b, x, y, w, 4, CERAMIC[3])
	Px.rect(b, x, y, w, 1, CERAMIC[4])
	if not acc.is_empty():
		Px.rect(b, x + 3, y + 4, w - 6, 2, acc[2])
	B._stamp(im, b)

## A planted roof edge: grass, a ceramic lip, bushes and small trees. y = the lip's row.
static func _ledge(im: Image, x0: int, x1: int, y: int, seed: int, trees: Array) -> void:
	var g := B._lay(im)
	Px.rect(g, x0, y - 7, x1 - x0, 8, P.GRASS[2])
	Px.rect(g, x0, y - 7, x1 - x0, 1, P.GRASS[3])
	for i in (x1 - x0) / 3:
		Px.put(g, x0 + 1 + Px.hash3(i, seed, 71) % maxi(1, x1 - x0 - 2), y - 6 + Px.hash3(i, seed, 72) % 5, P.GRASS[3])
	B._box(g, x0, y, x1 - x0, 4, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, g)
	for i in trees.size():
		if i % 3 == 1:
			LA._bush(im, trees[i], y, 4)
		else:
			LA._tree(im, trees[i], y, 5 + i % 2, P.PINE if i % 4 == 2 else P.LEAF)

## The product in a white ring on the skyline, 35 px across.
static func _medal(im: Image, kind: String, cx: int, cy: int, acc: Array) -> void:
	var s := B._lay(im)
	Px.shaded_ellipse(s, float(cx), float(cy), 17.0, 17.0, CERAMIC, 2, 4)
	Px.ellipse(s, float(cx), float(cy), 14.0, 14.0, acc[2])
	Px.ellipse(s, float(cx), float(cy), 12.0, 12.0, P.WOOL[3])
	product(s, kind, cx, cy)
	B._stamp(im, s)
	for a in range(0, 360, 12):                  # a dotted ring of light in the rim
		var g := deg_to_rad(float(a))
		Px.put(im, cx + roundi(cos(g) * 15.4), cy + roundi(sin(g) * 15.4), P.NEON_MID if a % 24 == 0 else CERAMIC[1])

static func _works7(kind: String, seed: int, acc: Array) -> Image:
	var by := 216
	var im := LA._cv(by)
	var fb := by - 6
	var hall := fb - 50
	WA._apron(im, by, fb, CERAMIC, seed)
	# the top: the product ring on its mast over the upper block
	var ms := B._lay(im)
	Px.rect(ms, 64, 2, 2, 60, CERAMIC[3])
	Px.rect(ms, 65, 2, 1, 60, CERAMIC[1])
	Px.poly(ms, B._pv([56, hall - 98, 60, hall - 118, 70, hall - 118, 74, hall - 98]), CERAMIC[2])
	Px.poly(ms, B._pv([56, hall - 98, 60, hall - 118, 63, hall - 118, 61, hall - 98]), CERAMIC[4])
	B._stamp(im, ms)
	Px.rect(im, 64, 0, 2, 3, P.BEACON)
	_ledge(im, 38, 95, hall - 96, seed + 1, [43, 49, 82, 90])
	_medal(im, kind, 65, hall - 128, acc)
	_violet(im, 40, hall - 92, 53, 38, 13, 28, seed + 3, acc)
	_ledge(im, 27, 100, hall - 56, seed + 2, [32, 98, 37])
	_violet(im, 29, hall - 52, 69, 54, 11, 26, seed + 9, acc)
	# the works' own plant on the terrace, its pipe into the block
	var pp := B._lay(im)
	_pipe_h(pp, 16, 31, hall - 42, 4, CERAMIC)
	_pipe_h(pp, 16, 31, hall - 34, 4, CERAMIC)
	B._stamp(im, pp)
	_ledge(im, 3, 101, hall, seed + 4, [])
	var fur := kind == "smelter"                 # its smoke spot is fixed in industry_view.gd: 30 left, 120 up
	LA.works_sig(im, kind, 22 if fur else 15, hall - 2, 60 if fur else 88, 7, acc)
	for k: int in [34, 47, 60, 73, 86, 96]:
		LA._bush(im, k, hall, 4 - k % 2)
	# the hall: ceramic, the arms at work behind one long window, two doors
	var hl := B._lay(im)
	LA._face(hl, 4, hall + 4, 96, fb - hall - 4, CERAMIC, 3)
	Px.rect(hl, 4, hall + 4, 96, 4, acc[2])
	Px.rect(hl, 4, hall + 4, 96, 1, acc[3])
	for k in range(hall + 16, fb - 4, 8):
		Px.rect(hl, 5, k, 93, 1, CERAMIC[2])
	Px.rect(hl, 4, fb - 3, 96, 3, CERAMIC[1])
	B._stamp(im, hl)
	_arms(im, 9, hall + 13, 58, 25, seed, acc)
	_roller(im, 73, fb, 20, 30)
	WA._goods(im, kind, [5, 48], by, acc)
	LA._drone(im, 31, hall - 124, acc)
	return im

## The long window of the hall: three arms over a belt, pale light behind them.
static func _arms(im: Image, x: int, y: int, w: int, h: int, seed: int, acc: Array) -> void:
	var b := B._lay(im)
	Px.rect(b, x, y, w, h, CERAMIC[1])
	Px.rect(b, x + 2, y + 2, w - 4, h - 4, VIOLET[1])
	Px.rect(b, x + 2, y + 2, w - 4, 1, LIT_HI)
	Px.rect(b, x + 2, y + 3, w - 4, 2, LIT)
	Px.rect(b, x + 2, y + h - 7, w - 4, 4, METAL[1])
	Px.rect(b, x + 2, y + h - 7, w - 4, 1, METAL[3])
	B._stamp(im, b)
	for i in 3:
		var ax := x + 8 + i * 18
		Px.rect(im, ax - 2, y + h - 10, 6, 3, METAL[2])
		Px.line(im, ax, y + h - 10, ax + 2, y + 9, P.ROOF[3], 2)
		Px.line(im, ax + 2, y + 9, ax + 9, y + 12, P.ROOF[3], 2)
		Px.rect(im, ax + 8, y + 13, 3, 2, METAL[4])
		Px.rect(im, ax + 6, y + h - 10, 6, 3, acc[2])
		Px.rect(im, ax + 6, y + h - 10, 6, 1, acc[3])
	for k: int in [x + 20, x + 38]:
		Px.rect(im, k, y + 2, 1, h - 4, CERAMIC[2])

# ---------- power ----------

## A field of mirrors round a tower that burns white at the top.
static func _power6(seed: int) -> Image:
	var by := 178
	var im := LA._cv(by)
	var fb := by - 44
	var g := B._lay(im)
	Px.rect(g, 3, fb - 4, 98, by - fb + 3, P.SAND[2])
	Px.rect(g, 3, fb - 4, 98, 1, P.SAND[3])
	for i in 60:
		Px.rect(g, 4 + Px.hash3(i, seed, 31) % 94, fb + Px.hash3(i, seed, 32) % (by - fb - 4), 2, 1, P.SAND[1])
	B._stamp(im, g)
	# the tower: a tall concrete cone, the receiver, a steel cap
	var t := B._lay(im)
	LA._taper(t, 52, 34, fb, 13, 27, CONCRETE)
	for k in range(48, fb - 30, 16):
		var hw := roundi(lerpf(13.0, 27.0, float(k - 34) / float(fb - 34))) / 2
		Px.rect(t, 52 - hw, k, hw * 2, 2, METAL[3] if k % 32 == 16 else CONCRETE[1])
	B._stamp(im, t)
	var c := B._lay(im)
	B._box(c, 42, 30, 20, 5, METAL[4], METAL[3], METAL[1])
	Px.rect(c, 44, 12, 16, 18, LIT)
	Px.rect(c, 44, 12, 9, 18, LIT_HI)
	for k in range(47, 60, 4):
		Px.rect(c, k, 12, 1, 18, METAL[2])
	B._box(c, 42, 8, 20, 5, METAL[4], METAL[3], METAL[1])
	Px.rect(c, 51, 1, 2, 7, METAL[2])
	B._stamp(im, c)
	Px.rect(im, 51, 0, 2, 2, P.BEACON)
	for k: int in [-1, 1]:                       # short rays either side of the receiver
		for j in 3:
			Px.line(im, 52 + k * 13, 15 + j * 6, 52 + k * (19 - absi(j - 1) * 2), 13 + j * 8, P.WHEAT[3])
	# the turbine hall under it, blue glass between steel frames, and the switchyard
	var h := B._lay(im)
	LA._deck(h, 6, fb - 50, 62, 12, METAL, CONCRETE, seed + 2)
	_wall(h, 6, fb - 38, 62, 38, GLASS, 7, 9, 30, seed + 11, 4)
	for k: int in [6, 25, 45, 65]:
		Px.rect(h, k, fb - 38, 3, 38, METAL[3])
		Px.rect(h, k + 2, fb - 38, 1, 38, METAL[1])
	_band(h, 6, fb - 38, 62, 4, METAL)
	Px.rect(h, 6, fb - 3, 62, 3, METAL[1])
	B._stamp(im, h)
	var vent := B._lay(im)                       # the steam pipe: industry_view.gd smokes 16 right, 92 up
	_pipe(vent, 66, by - 91, fb, 5, METAL)
	B._box(vent, 65, by - 92, 7, 4, METAL[4], METAL[3], METAL[1])
	B._stamp(im, vent)
	for k in 3:                                 # roof fans
		var fan := B._lay(im)
		Px.shaded_ellipse(fan, 16.0 + k * 20, fb - 44.0, 7.0, 4.0, METAL, 1, 4)
		Px.ellipse(fan, 16.0 + k * 20, fb - 44.0, 4.0, 2.0, P.INK_SOFT)
		B._stamp(im, fan)
	for k in 2:
		var tr := B._lay(im)
		var x := 73 + k * 14
		B._box(tr, x, fb - 17, 11, 17, METAL[3], METAL[2], METAL[1])
		for j in range(fb - 13, fb - 3, 3):
			Px.rect(tr, x + 1, j, 9, 1, METAL[1])
		for j: int in [x + 2, x + 7]:
			Px.rect(tr, j, fb - 24, 2, 7, P.ROOF[2])
			Px.rect(tr, j, fb - 24, 1, 7, P.ROOF[3])
		B._stamp(im, tr)
	# the mirrors, rows turned to the tower
	for row in 3:
		var n := 5 + row % 2
		for i in n:
			var x := 52 + (2 * i - n + 1) * 8
			_mirror(im, x, fb + 9 + row * 14, signi(52 - x))
	return im

## One heliostat, 13 x 9, on its post: blue glass that shows the sky.
static func _mirror(im: Image, cx: int, foot: int, lean: int) -> void:
	var m := B._lay(im)
	Px.rect(m, cx, foot - 4, 2, 4, METAL[1])
	Px.poly(m, B._pv([cx - 6 + lean, foot - 11, cx + 7 + lean, foot - 11, cx + 7 - lean, foot - 3, cx - 6 - lean, foot - 3]), GLASS[3])
	Px.poly(m, B._pv([cx - 4 + lean, foot - 10, cx + 1 + lean, foot - 10, cx - 3, foot - 4, cx - 6, foot - 4]), GLASS[5])
	Px.line(m, cx + 5, foot - 10, cx + 1, foot - 4, GLASS[4])
	B._stamp(im, m)

## The fusion plant: a white ring as wide as the lot, a small sun held in the middle, on a violet hall.
static func _power7(seed: int) -> Image:
	var by := 196
	var im := LA._cv(by)
	var fb := by - 8
	var hall := fb - 52
	var cy := hall - 52
	WA._apron(im, by, fb, CERAMIC, seed)
	for sx: int in [-1, 1]:                      # two buttresses hold the ring
		var bt := B._lay(im)
		Px.poly(bt, B._pv([52 + sx * 49, hall + 2, 52 + sx * 30, hall + 2, 52 + sx * 42, cy - 2, 52 + sx * 48, cy - 8]), CERAMIC[3 if sx < 0 else 2])
		Px.line(bt, 52 + sx * 49, hall, 52 + sx * 48, cy - 6, CERAMIC[4 if sx < 0 else 1], 1)
		B._stamp(im, bt)
	var ring := B._lay(im)
	Px.shaded_ellipse(ring, 52.0, float(cy), 46.0, 46.0, CERAMIC, 1, 4)
	Px.ellipse(ring, 52.0, float(cy), 34.0, 34.0, CERAMIC[1])
	Px.ellipse(ring, 52.0, float(cy), 32.0, 32.0, VIOLET[0])
	Px.ellipse(ring, 52.0, float(cy), 26.0, 26.0, VIOLET[1])
	Px.ellipse(ring, 52.0, float(cy), 18.0, 18.0, VIOLET[2])
	Px.ellipse(ring, 52.0, float(cy), 12.0, 12.0, VIOLET[3])
	for a in 12:                                 # copper coils round the ring
		var g := (float(a) + 0.5) * TAU / 12.0
		var u := Vector2(cos(g), sin(g))
		var v := Vector2(-u.y, u.x)
		var c := Vector2(52.0, float(cy))
		Px.poly(ring, PackedVector2Array([c + u * 33.0 - v * 4.0, c + u * 33.0 + v * 4.0, c + u * 47.0 + v * 5.0, c + u * 47.0 - v * 5.0]), P.BRASS[2] if u.x + u.y < 0.3 else P.BRASS[1])
		Px.poly(ring, PackedVector2Array([c + u * 33.0 - v * 4.0, c + u * 33.0 - v * 2.0, c + u * 47.0 - v * 3.0, c + u * 47.0 - v * 5.0]), P.BRASS[3] if u.x + u.y < 0.3 else P.BRASS[2])
	B._stamp(im, ring)
	var core := Vector2(52.0, float(cy))
	for a in 6:                                  # threads of plasma from the core to the wall
		var g := float(a) * TAU / 6.0 + 0.35
		var p := core
		for k in range(1, 6):
			var q := core + Vector2(cos(g + (0.16 if k % 2 == 0 else -0.16)), sin(g + (0.16 if k % 2 == 0 else -0.16))) * float(k) * 6.0
			Px.line(im, int(p.x), int(p.y), int(q.x), int(q.y), VIOLET[4] if k < 4 else VIOLET[3])
			p = q
	Px.ellipse(im, 52.0, float(cy), 9.0, 9.0, P.NEON_MID)
	Px.ellipse(im, 52.0, float(cy), 6.0, 6.0, P.NEON_HI)
	Px.ellipse(im, 51.0, float(cy - 1), 3.0, 3.0, LIT_HI)
	var cap := B._lay(im)                        # the crown: a cooling head with three masts
	B._box(cap, 40, cy - 52, 24, 8, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	for k: int in [44, 51, 58]:
		Px.rect(cap, k, cy - 62 - (8 if k == 51 else 0), 2, 10 + (8 if k == 51 else 0), METAL[3])
	B._stamp(im, cap)
	Px.rect(im, 51, cy - 72, 2, 2, P.BEACON)
	_ledge(im, 3, 101, hall, seed + 4, [9, 16, 23, 81, 88, 95])
	var cr := B._lay(im)                         # the cradle under the ring
	Px.poly(cr, B._pv([30, hall + 3, 36, hall - 10, 68, hall - 10, 74, hall + 3]), CERAMIC[3])
	Px.rect(cr, 36, hall - 10, 32, 2, CERAMIC[4])
	Px.rect(cr, 36, hall - 5, 32, 2, P.BRASS[2])
	B._stamp(im, cr)
	_violet(im, 5, hall + 4, 94, fb - hall - 4, 14, 30, seed + 5, P.BRASS)
	var dr := B._lay(im)
	B._box(dr, 39, fb - 26, 26, 26, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	Px.rect(dr, 42, fb - 21, 20, 21, LIT)
	Px.rect(dr, 42, fb - 21, 20, 3, LIT_HI)
	Px.rect(dr, 51, fb - 21, 2, 21, CERAMIC[2])
	B._stamp(im, dr)
	for k: int in [10, 94]:
		LA._tree(im, k, by - 2, 5)
	return im

# ---------- research ----------

## A radio dish that looks up and to the left, seen from the side so nobody takes it for a clock: a the radius of its rim,
## its receiver out in front on three struts, the yoke standing on row foot.
static func _big_dish(im: Image, cx: int, cy: int, a: float, foot: int, ramp: Array) -> void:
	var d := Vector2(-0.62, -0.785)              # where it looks: up and to the left, into the light
	var v := Vector2(-d.y, d.x)                  # along the rim
	var b := a * 0.46                            # the rim seen from the side
	var deep := a * 0.74                         # the bowl bulging out behind it
	var m := B._lay(im)                          # the turning base and the two arms of the yoke
	Px.poly(m, B._pv([cx - 9, foot - 20, cx + 15, foot - 20, cx + 20, foot, cx - 14, foot]), METAL[2])
	Px.poly(m, B._pv([cx - 9, foot - 20, cx - 5, foot - 20, cx - 9, foot, cx - 14, foot]), METAL[4])
	Px.poly(m, B._pv([cx + 11, foot - 20, cx + 15, foot - 20, cx + 20, foot, cx + 15, foot]), METAL[1])
	B._box(m, cx - 12, foot - 23, 30, 4, METAL[4], METAL[3], METAL[1])
	B._stamp(im, m)
	var o := B._lay(im)
	var r := int(a) + 1
	for y in range(-r, r + 1):
		for x in range(-r, r + 1):
			var q := Vector2(x, y)
			var u := q.dot(d)
			var w := q.dot(v) / a
			if absf(w) > 1.0:
				continue
			var rim := u / b
			if rim * rim + w * w <= 1.0:
				var in_u := u / (b - 2.6)
				var in_w := w * a / (a - 2.6)
				var k := in_u * in_u + in_w * in_w
				if k > 1.0:
					Px.put(o, cx + x, cy + y, ramp[4])              # the bright lip
					continue
				var s := in_u * 0.75 + in_w * 0.35 + 0.1          # hollow: the side by the light is the shaded one
				Px.put(o, cx + x, cy + y, ramp[1] if s > 0.62 else (ramp[2] if s > 0.22 else (ramp[3] if s > -0.3 else ramp[4])))
			elif u < 0.0 and (u / deep) * (u / deep) + w * w <= 1.0:
				var g := (u / deep) * 0.8 + w * 0.6
				Px.put(o, cx + x, cy + y, ramp[1] if g > -0.7 else ramp[0])
	for n in range(-2, 3):                       # panel seams, bent with the bowl
		var last := Vector2.ZERO
		for i in 9:
			var f := float(i) / 8.0 * 2.0 - 1.0
			var wv := float(n) * 0.33 * sqrt(maxf(0.0, 1.0 - f * f))
			var at := v * wv * (a - 3.0) + d * (f * (b - 3.0) - (1.0 - f * f) * 2.0)
			if i > 0:
				Px.line(o, cx + roundi(last.x), cy + roundi(last.y), cx + roundi(at.x), cy + roundi(at.y), ramp[2] if n < 1 else ramp[1])
			last = at
	B._stamp(im, o)
	var f := B._lay(im)                          # the receiver on three struts, out in front of the bowl
	var tip := d * (a * 0.86)
	for e: Vector2 in [v * (a - 3.0), v * -(a - 3.0), d * -(b - 3.0)]:
		Px.line(f, cx + roundi(e.x), cy + roundi(e.y), cx + roundi(tip.x), cy + roundi(tip.y), METAL[1])
	Px.ellipse(f, cx + tip.x, cy + tip.y, 4.0, 4.0, P.ROOF[2])
	Px.rect(f, cx + roundi(tip.x) - 2, cy + roundi(tip.y) - 2, 2, 2, P.ROOF[4])
	B._stamp(im, f)
	Px.rect(im, cx + roundi(tip.x), cy + roundi(tip.y), 2, 2, P.BEACON)

static func _research6(seed: int) -> Image:
	var by := 180
	var im := LA._cv(by)
	var fb := by - 8
	WA._apron(im, by, fb, CONCRETE, seed)
	var tw := B._lay(im)                         # the tower: three glass storeys in a steel frame
	LA._deck(tw, 22, 70, 60, 14, METAL, CONCRETE, seed + 2)
	B._stamp(im, tw)
	_big_dish(im, 54, 38, 35.0, 80, P.WOOL + [P.WHITE])
	var t := B._lay(im)
	_wall(t, 22, 82, 60, 50, GLASS, 6, 8, 30, seed + 21, 5)
	for k: int in [82, 98, 114]:
		_band(t, 21, k, 62, 4, METAL)
	B._stamp(im, t)
	var st := B._lay(im)                         # a stair tower of white steel on its left side
	LA._face(st, 14, 74, 11, 58, METAL, 3)
	for k in range(80, 128, 8):
		Px.rect(st, 17, k, 5, 4, LIT if k % 3 == 0 else GLASS[1])
	B._stamp(im, st)
	# the lab wings, their roofs planted with instruments
	var w := B._lay(im)
	LA._deck(w, 4, 122, 96, 12, METAL, CONCRETE, seed + 3)
	B._stamp(im, w)
	var dm := B._lay(im)                         # a small observatory on the right wing
	Px.shaded_ellipse(dm, 88.0, 125.0, 10.0, 10.0, P.WOOL, 1, 3)
	Px.rect(dm, 77, 125, 23, 11, Color(0, 0, 0, 0))
	B._box(dm, 78, 124, 20, 6, METAL[4], METAL[3], METAL[1])
	B._stamp(im, dm)
	Px.line(im, 84, 116, 88, 123, P.INK_SOFT, 3)
	var wl := B._lay(im)
	_wall(wl, 4, 133, 96, fb - 133, GLASS, 8, 10, 40, seed + 23, 4)
	_band(wl, 4, 133, 96, 4, METAL)
	for k: int in [4, 34, 67, 97]:
		Px.rect(wl, k, 133, 3, fb - 133, METAL[3])
		Px.rect(wl, k + 2, 133, 1, fb - 133, METAL[1])
	Px.rect(wl, 4, fb - 3, 96, 3, METAL[1])
	B._stamp(im, wl)
	_glass_door(im, 52, fb, METAL)
	for k in 2:
		LA._tree(im, 11 + k * 82, by - 2, 6)
	return im

static func _glass_door(im: Image, cx: int, foot: int, ramp: Array) -> void:
	var d := B._lay(im)
	B._box(d, cx - 13, foot - 25, 26, 4, ramp[4], ramp[3], ramp[1])
	Px.rect(d, cx - 9, foot - 21, 18, 21, ramp[2])
	Px.rect(d, cx - 8, foot - 19, 7, 19, LIT)
	Px.rect(d, cx + 1, foot - 19, 7, 19, LIT)
	Px.rect(d, cx - 8, foot - 19, 7, 3, LIT_HI)
	Px.rect(d, cx + 1, foot - 19, 7, 3, LIT_HI)
	B._stamp(im, d)

## Three white pylons carry a glass globe with a planet's rings: the academy.
static func _research7(seed: int) -> Image:
	var by := 299
	var im := LA._cv(by)
	var fb := by - 8
	var cy := 82
	WA._apron(im, by, fb, CERAMIC, seed)
	var ms := B._lay(im)
	Px.rect(ms, 51, 2, 2, 50, CERAMIC[3])
	for k: int in [14, 24]:
		Px.rect(ms, 47, k, 10, 1, METAL[2])
	B._stamp(im, ms)
	Px.rect(im, 51, 0, 2, 3, P.BEACON)
	_orbit(im, 52, cy, false)
	# the shaft of labs up the middle
	_violet(im, 36, cy + 30, 32, fb - cy - 60, 9, 34, seed + 5, [])
	for k in 3:                                  # planted rings between the storeys
		_ledge(im, 31, 73, cy + 78 + k * 40, seed + 6 + k, [36, 42, 63, 69])
	for sx: int in [-1, 1]:                      # the outer pylons lean in to the globe
		var py := B._lay(im)
		var x0 := 52 + sx * 46
		var x1 := 52 + sx * 25
		Px.poly(py, B._pv([x0, fb - 34, x0 - sx * 13, fb - 34, x1 - sx * 6, cy + 20, x1 + sx * 3, cy + 14]), CERAMIC[3 if sx < 0 else 2])
		Px.line(py, x0 - (0 if sx < 0 else 1), fb - 35, x1 + sx * 3 - (0 if sx < 0 else 1), cy + 16, CERAMIC[4 if sx < 0 else 1], 2)
		B._stamp(im, py)
		for k in 9:
			var f := float(k + 1) / 10.0
			var px := roundi(lerpf(float(x0) - sx * 6.5, float(x1) - sx * 1.5, f))
			var yy := roundi(lerpf(float(fb - 34), float(cy + 18), f))
			Px.rect(im, px - 1, yy, 3, 4, LIT if k % 3 != 1 else VIOLET[1])
	# the globe
	var gl := B._lay(im)
	Px.shaded_ellipse(gl, 52.0, float(cy), 33.0, 33.0, VIOLET, 1, 4)
	B._stamp(im, gl)
	for k in range(-2, 3):                       # its frame: parallels and meridians
		var yy := cy + k * 12
		var hw := int(sqrt(maxf(0.0, 33.0 * 33.0 - float(k * k * 144)))) - 1
		Px.rect(im, 52 - hw, yy, hw * 2, 1, CERAMIC[3] if k < 1 else CERAMIC[2])
	for m: float in [-0.75, -0.3, 0.3, 0.75]:
		var last := 52
		for dy in range(-32, 33):
			var x := 52 + roundi(m * sqrt(33.0 * 33.0 - float(dy * dy)))
			if dy > -32:
				Px.rect(im, mini(x, last), cy + dy, maxi(1, absi(x - last)), 1, CERAMIC[3] if m < 0.5 else CERAMIC[2])
			last = x
	for i in 26:                                 # lit rooms behind the panes
		var g := float(Px.hash3(i, seed, 91) % 360)
		var d := 6.0 + float(Px.hash3(i, seed, 92) % 22)
		var x := 52 + roundi(cos(deg_to_rad(g)) * d)
		var y := cy + roundi(sin(deg_to_rad(g)) * d)
		Px.rect(im, x, y, 4, 2, LIT)
		Px.rect(im, x, y, 4, 1, LIT_HI)
	Px.ellipse(im, 39.0, cy - 17.0, 5.0, 3.0, VIOLET[5])
	_orbit(im, 52, cy, true)
	# the base: arches of glass under a garden
	_ledge(im, 3, 101, fb - 36, seed + 9, [8, 15, 22, 82, 89, 96])
	var bs := B._lay(im)
	LA._face(bs, 4, fb - 32, 96, 32, CERAMIC, 3)
	Px.rect(bs, 4, fb - 3, 96, 3, CERAMIC[1])
	for cx: int in [19, 85]:
		Px.ellipse(bs, float(cx), float(fb - 16), 10.0, 10.0, VIOLET[1])
		Px.rect(bs, cx - 10, fb - 16, 20, 13, VIOLET[1])
		for i in 3:
			for j in 3:
				Px.rect(bs, cx - 8 + i * 6, fb - 20 + j * 6, 4, 4, LIT if LA._lit(seed, 93 + cx, i, j, 55) else VIOLET[2])
	B._stamp(im, bs)
	_glass_door(im, 52, fb, CERAMIC)
	return im

## A tilted ring round the globe: its far half first, its near half after the globe.
static func _orbit(im: Image, cx: int, cy: int, near: bool) -> void:
	var o := B._lay(im)
	for a in range(0, 360, 2):
		var g := deg_to_rad(float(a))
		if (sin(g) > 0.0) != near:
			continue
		var x := cx + roundi(cos(g) * 47.0)
		var y := cy + roundi(sin(g) * 11.0 - cos(g) * 9.0)
		Px.rect(o, x - 1, y - 1, 3, 3, CERAMIC[4] if a % 180 > 40 else CERAMIC[2])
	B._stamp(im, o)
	for a in range(0, 360, 9):
		var g := deg_to_rad(float(a))
		if (sin(g) > 0.0) == near:
			Px.put(im, cx + roundi(cos(g) * 47.0), cy + roundi(sin(g) * 11.0 - cos(g) * 9.0), P.NEON_MID)
	if near:
		var s := B._lay(im)
		Px.shaded_ellipse(s, cx + 30.0, cy + 2.0, 4.0, 4.0, P.BRASS, 1, 4)
		B._stamp(im, s)

# ---------- ranch ----------

static func _cow(im: Image, x: int, foot: int, brown: bool, left: bool) -> void:
	var c := B._lay(im)
	var body: Array = P.LEATHER if brown else P.WOOL
	Px.rect(c, x + 1, foot - 3, 1, 3, P.INK_SOFT)
	Px.rect(c, x + 3, foot - 2, 1, 2, P.INK_SOFT)
	Px.rect(c, x + 7, foot - 2, 1, 2, P.INK_SOFT)
	Px.rect(c, x + 9, foot - 3, 1, 3, P.INK_SOFT)
	Px.rect(c, x, foot - 8, 11, 6, body[2])
	Px.rect(c, x, foot - 8, 11, 1, body[3])
	Px.rect(c, x, foot - 3, 11, 1, body[1])
	if brown:
		Px.rect(c, x + 5, foot - 6, 3, 2, P.WOOL[2])
	else:
		Px.rect(c, x + 2, foot - 8, 3, 3, P.INK_SOFT)
		Px.rect(c, x + 7, foot - 6, 3, 2, P.INK_SOFT)
	var hx := x - 3 if left else x + 10
	Px.rect(c, hx, foot - 10, 4, 5, body[2])
	Px.rect(c, hx, foot - 6, 4, 2, P.BERRY[3])
	Px.put(c, hx + (1 if left else 2), foot - 8, P.INK)
	Px.put(c, hx, foot - 11, P.WOOL[3])
	Px.put(c, hx + 3, foot - 11, P.WOOL[3])
	B._stamp(im, c)

## One pasture floor: a lit stable behind, grass seen from above, cows, a rail along the edge.
static func _pasture(im: Image, x: int, y: int, w: int, f: int, seed: int, ramp: Array, glass: Array) -> void:
	var s := B._lay(im)
	Px.rect(s, x + 4, y, w - 8, 9, glass[1])
	for i in (w - 10) / 9:
		var lit := LA._lit(seed, 68, i, f, 38)
		Px.rect(s, x + 5 + i * 9, y + 2, 8, 7, LIT if lit else glass[2])
		Px.rect(s, x + 5 + i * 9, y + 2, 8 if lit else 3, 1 if lit else 4, LIT_HI if lit else glass[3])
	Px.rect(s, x, y + 9, w, 13, P.GRASS[2])
	Px.rect(s, x, y + 9, w, 1, P.GRASS[1])
	for i in w / 3:
		Px.rect(s, x + 1 + Px.hash3(i, seed + f, 41) % (w - 4), y + 11 + Px.hash3(i, seed + f, 42) % 10, 2, 1, P.GRASS[3] if i % 3 > 0 else P.GRASS[1])
	_band(s, x, y + 22, w, 5, ramp)
	B._stamp(im, s)
	for i in 3:
		var cx := x + 9 + i * (w - 18) / 3 + Px.hash3(i, seed + f, 43) % 7
		_cow(im, cx, y + 19 + (i + f) % 2, (i + f) % 3 == 1, Px.hash3(i, f, seed) % 2 == 0)
	for k in range(x + 1, x + w - 1, 7):
		Px.rect(im, k, y + 17, 1, 6, ramp[4])
	Px.rect(im, x + 1, y + 18, w - 2, 1, ramp[4])

## A gambrel barn end: ramp for its roof edge, glass for its face.
static func _barn(im: Image, cx: int, foot: int, hw: int, h: int, ramp: Array, glass: Array, wall: Array) -> void:
	var b := B._lay(im)
	var kx := hw * 7 / 10                        # the roof's knee
	Px.poly(b, B._pv([cx - hw, foot - h * 45 / 100, cx - kx, foot - h * 80 / 100, cx, foot - h, cx + kx, foot - h * 80 / 100, cx + hw, foot - h * 45 / 100, cx + hw, foot, cx - hw, foot]), wall[2])
	Px.poly(b, B._pv([cx - kx + 3, foot - h * 76 / 100, cx, foot - h + 5, cx + kx - 3, foot - h * 76 / 100, cx + hw - 6, foot - h * 48 / 100, cx - hw + 6, foot - h * 48 / 100]), glass[2])
	Px.poly(b, B._pv([cx - kx + 3, foot - h * 76 / 100, cx - 4, foot - h + 7, cx - 12, foot - h * 48 / 100, cx - hw + 6, foot - h * 48 / 100]), glass[3])
	Px.rect(b, cx, foot - h + 4, 1, h / 2, wall[3])
	for sx: int in [-1, 1]:
		var r3: Color = ramp[4] if sx < 0 else ramp[2]
		Px.line(b, cx + sx * (hw + 2), foot - h * 42 / 100, cx + sx * (kx + 1), foot - h * 82 / 100, r3, 3)
		Px.line(b, cx + sx * (kx + 1), foot - h * 82 / 100, cx, foot - h - 1, r3, 3)
	Px.rect(b, cx - 10, foot - h * 38 / 100, 20, h * 38 / 100, wall[3])
	Px.rect(b, cx - 9, foot - h * 38 / 100 + 1, 18, h * 38 / 100 - 1, LIT)
	Px.rect(b, cx - 9, foot - h * 38 / 100 + 1, 18, 2, LIT_HI)
	Px.rect(b, cx - 1, foot - h * 38 / 100, 2, h * 38 / 100, wall[3])
	B._stamp(im, b)

static func _silo(im: Image, x: int, y0: int, foot: int, w: int, ramp: Array, acc: Array) -> void:
	var s := B._lay(im)
	LA._cyl(s, x, y0 + 7, w, foot - y0 - 7, ramp)
	LA._hump(s, x + w / 2, y0 + 8, w / 2.0, 8, acc)
	for k in range(y0 + 16, foot - 2, 10):
		Px.rect(s, x, k, w, 1, ramp[1])
	B._stamp(im, s)

static func _ranch6(seed: int) -> Image:
	var by := 143
	var im := LA._cv(by)
	var fb := by - 6
	WA._apron(im, by, fb, CONCRETE, seed)
	_silo(im, 84, 14, fb, 15, METAL, P.CLOTH_RED + [P.ROOF[4]])
	_barn(im, 44, fb - 81, 28, 48, METAL, GLASS, P.CLOTH_RED)
	for f in 3:
		_pasture(im, 5 + (2 - f) * 2, fb - 27 * (3 - f), 80 - (2 - f) * 4, f, seed, METAL, GLASS)
	return im

static func _ranch7(seed: int) -> Image:
	var by := 226
	var im := LA._cv(by)
	var fb := by - 6
	WA._apron(im, by, fb, CERAMIC, seed)
	_silo(im, 3, 40, fb, 14, CERAMIC, VIOLET)
	_silo(im, 87, 58, fb, 14, CERAMIC, VIOLET)
	var fin := B._lay(im)
	Px.rect(fin, 51, 2, 2, 20, CERAMIC[3])
	Px.poly(fin, B._pv([53, 4, 64, 7, 53, 11]), P.CLOTH_RED[2])
	B._stamp(im, fin)
	_barn(im, 52, fb - 27 * 5 - 26, 30, 45, CERAMIC, VIOLET, P.CLOTH_RED)
	_ledge(im, 16, 88, fb - 27 * 5 - 24, seed + 3, [21, 28, 77, 83])
	_violet(im, 18, fb - 27 * 5 - 20, 68, 21, 11, 40, seed + 7, [])
	for f in 5:
		_pasture(im, 12 - f * 2, fb - 27 * (5 - f), 80 + f * 4, f, seed, CERAMIC, VIOLET)
	return im

# ---------- mine ----------

## A headframe: two raked legs, cross bracing and the winding wheel(s) at the top.
static func _winder(im: Image, cx: int, foot: int, top: int, spread: int, r: float, twin: bool, ramp: Array) -> void:
	var t := B._lay(im)
	Px.line(t, cx + 2, top, cx + spread + 14, foot, ramp[1], 4)         # the raking back leg
	for sx: int in [-1, 1]:
		Px.line(t, cx + sx * spread, foot, cx + sx * 7, top, ramp[4 if sx < 0 else 2], 4)
		Px.line(t, cx + sx * spread + 2, foot, cx + sx * 7 + 2, top, ramp[2 if sx < 0 else 1], 2)
	var n := (foot - top) / 18
	for k in n:
		var a := float(k) / float(n)
		var b := float(k + 1) / float(n)
		var ya := roundi(lerpf(float(top), float(foot), a))
		var yb := roundi(lerpf(float(top), float(foot), b))
		var ha := roundi(lerpf(7.0, float(spread), a))
		var hb := roundi(lerpf(7.0, float(spread), b))
		Px.line(t, cx - ha, ya, cx + hb, yb, ramp[2])
		Px.line(t, cx + ha, ya, cx - hb, yb, ramp[2])
		Px.rect(t, cx - hb, yb, hb * 2, 2, ramp[3])
	B._box(t, cx - 12, top + int(r), 24, 4, ramp[4], ramp[3], ramp[1])
	B._stamp(im, t)
	for k in (2 if twin else 1):
		var wx := cx + (k * 2 - 1) * int(r) if twin else cx
		var wh := B._lay(im)
		Px.ellipse(wh, float(wx), float(top), r, r, P.CLOTH_RED[2])
		Px.ellipse(wh, wx - 1.0, top - 1.0, r - 1.5, r - 1.5, P.CLOTH_RED[3])
		Px.ellipse(wh, float(wx), float(top), r - 3.0, r - 3.0, P.INK_SOFT)
		for a in 4:
			var g := float(a) * PI / 4.0
			Px.line(wh, wx - roundi(cos(g) * (r - 3.0)), top - roundi(sin(g) * (r - 3.0)), wx + roundi(cos(g) * (r - 3.0)), top + roundi(sin(g) * (r - 3.0)), METAL[3])
		Px.ellipse(wh, float(wx), float(top), 2.5, 2.5, METAL[4])
		B._stamp(im, wh)

## A heap of ore with bright lumps in it.
static func _ore(im: Image, cx: int, foot: int, rx: int, ry: int, seed: int) -> void:
	var o := B._lay(im)
	LA._hump(o, cx, foot, float(rx), ry, P.STONE)
	for i in rx:
		var x := cx - rx + 3 + Px.hash3(i, seed, 51) % maxi(1, rx * 2 - 6)
		var y := foot - 2 - Px.hash3(i, seed, 52) % maxi(1, ry - 3)
		if o.get_pixel(x, y).a > 0.5:
			Px.rect(o, x, y, 2, 2, [P.STONE[4], P.STONE[1], P.BRASS[2]][i % 3])
	B._stamp(im, o)

static func _belt(im: Image, x0: int, y0: int, x1: int, y1: int, ramp: Array, seed: int) -> void:
	var b := B._lay(im)
	Px.line(b, x0, y0, x1, y1, ramp[2], 5)
	Px.line(b, x0, y0 - 1, x1, y1 - 1, P.INK_SOFT, 2)
	for i in 7:
		var f := float(i) / 7.0
		Px.rect(b, roundi(lerpf(float(x0), float(x1), f)), roundi(lerpf(float(y0), float(y1), f)) - 3, 3, 3, P.STONE[3] if i % 3 else P.BRASS[2])
	B._stamp(im, b)

static func _mine6(seed: int) -> Image:
	var by := 142
	var im := LA._cv(by)
	var fb := by - 10
	WA._apron(im, by, fb, P.GRAVEL, seed)
	_winder(im, 36, fb - 30, 16, 24, 14.0, false, METAL)
	Px.rect(im, 35, 0, 2, 3, P.BEACON)
	var bk := B._lay(im)                         # the ore bunker on its legs
	LA._legs(bk, 78, 97, fb - 22, fb, METAL)
	B._box(bk, 76, fb - 62, 24, 34, METAL[4], METAL[3], METAL[1])
	Px.poly(bk, B._pv([76, fb - 28, 100, fb - 28, 92, fb - 18, 84, fb - 18]), METAL[2])
	for k in range(fb - 56, fb - 28, 8):
		Px.rect(bk, 77, k, 22, 1, METAL[1])
	Px.rect(bk, 76, fb - 48, 24, 5, P.WHEAT[2])
	B._stamp(im, bk)
	_belt(im, 60, fb - 26, 84, fb - 62, METAL, seed)
	var h := B._lay(im)
	LA._deck(h, 5, fb - 52, 66, 13, METAL, CONCRETE, seed + 3)
	_wall(h, 5, fb - 40, 66, 40, GLASS, 8, 9, 34, seed + 31, 4)
	for k: int in [5, 26, 47, 68]:
		Px.rect(h, k, fb - 40, 3, 40, METAL[3])
		Px.rect(h, k + 2, fb - 40, 1, 40, METAL[1])
	_band(h, 5, fb - 40, 66, 4, METAL)
	_band(h, 5, fb - 36, 66, 3, P.WHEAT + [P.WHEAT[3]])
	B._stamp(im, h)
	_adit(im, 38, fb, METAL)
	_ore(im, 87, by - 1, 14, 13, seed)
	return im

## The way in: a lit mouth, rails and a loaded cart.
static func _adit(im: Image, cx: int, foot: int, ramp: Array) -> void:
	var a := B._lay(im)
	B._box(a, cx - 13, foot - 26, 26, 26, ramp[4], ramp[3], ramp[1])
	Px.rect(a, cx - 10, foot - 22, 20, 22, P.INK_SOFT)
	Px.rect(a, cx - 10, foot - 22, 20, 3, LIT_HI)
	Px.rect(a, cx - 8, foot - 19, 16, 3, LIT)
	B._stamp(im, a)
	Px.rect(im, cx - 6, foot - 1, 1, 9, METAL[1])
	Px.rect(im, cx + 5, foot - 1, 1, 9, METAL[1])
	for k in range(foot, foot + 8, 3):
		Px.rect(im, cx - 8, k, 16, 1, P.WOOD[1])
	var c := B._lay(im)
	Px.shaded_ellipse(c, float(cx), float(foot - 7), 6.0, 4.0, P.STONE, 2, 4)
	Px.rect(c, cx - 2, foot - 11, 2, 2, P.BRASS[3])
	B._box(c, cx - 7, foot - 7, 14, 8, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	Px.rect(c, cx - 5, foot + 1, 3, 2, P.INK_SOFT)
	Px.rect(c, cx + 2, foot + 1, 3, 2, P.INK_SOFT)
	B._stamp(im, c)

static func _mine7(seed: int) -> Image:
	var by := 156
	var im := LA._cv(by)
	var fb := by - 8
	WA._apron(im, by, fb, CERAMIC, seed)
	var ms := B._lay(im)
	Px.rect(ms, 43, 1, 2, 16, CERAMIC[3])
	B._stamp(im, ms)
	Px.rect(im, 43, 0, 2, 3, P.BEACON)
	_winder(im, 44, fb - 44, 17, 32, 13.0, true, CERAMIC)
	var bk := B._lay(im)                         # two ceramic ore silos
	for k in 2:
		LA._cyl(bk, 77 + k * 12, fb - 88 + k * 14, 11, 88 - k * 14, CERAMIC)
		LA._hump(bk, 82 + k * 12, fb - 87 + k * 14, 5.5, 5, VIOLET)
		Px.rect(bk, 77 + k * 12, fb - 74 + k * 14, 11, 3, P.WHEAT[2])
	B._stamp(im, bk)
	_belt(im, 58, fb - 44, 80, fb - 84, CERAMIC, seed)
	_ledge(im, 3, 78, fb - 50, seed + 2, [8, 14, 68, 74])
	_violet(im, 5, fb - 46, 71, 46, 12, 34, seed + 5, P.WHEAT)
	var bay := B._lay(im)
	LA._face(bay, 74, fb - 34, 27, 34, CERAMIC, 3)
	Px.rect(bay, 74, fb - 34, 27, 3, P.WHEAT[2])
	Px.rect(bay, 78, fb - 25, 19, 25, VIOLET[1])
	Px.rect(bay, 78, fb - 25, 19, 3, LIT_HI)
	Px.rect(bay, 78, fb - 22, 19, 4, LIT)
	B._stamp(im, bay)
	_ore(im, 88, by - 1, 12, 16, seed)
	_adit(im, 40, fb, CERAMIC)
	return im
