extends RefCounted
## Building levels art (lane levels, 2026-12-05). Plan: ~/.claude/engineering/project-colony/research/building-levels.md.
## STANDALONE for now: not in Art.RECIPES and not in the atlas. It draws the new levels of the first four
## families on a 3x3 lot (every level from L2 up is 3x3; L1 is today's 2x2 sprite):
##   home      L3 Brick townhouse, L4 Apartment block, L5 High-rise, L6 Glass skyscraper, L7 Megatower
##   farm      L4 Greenhouse, L7 Agri-spire
##   workshop  L4 Factory, L7 Fabricator (accent ramp = the recipe's colour on the sign / stripe)
##   storage   L4 Distribution centre, L7 Megahub
## L1/L2 art is today's sprite (EXISTING). Same look rules as recipes/buildings.gd: chunky parts, each part
## outlined in INK (B._stamp), light from the top-left, 3-5 tones per material, seams in INK_SOFT.
## Canvas: 104 px wide (the 96 px lot + 4 px each side, like buildings.gd 3x3), height = art height + 2.
## Origin = (52, height - 2) = bottom-centre of the lot's front row (buildings.gd contract).
## Night: lit glass, light strips, grow lights and beacons use ONLY the reserved colours in KEYED (no other
## art may use them), so the grade pass can light them with a global colour key instead of the 24 window
## boxes it has today (a downtown has hundreds of lit facades). New ramps live here until wiring moves them
## into palette.gd.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")

const W := 104
const SEED := 20261205

# --- Ramps and reserved light colours: palette.gd (moved there by LV-E) --------------------------------
const BRICK = P.BRICK
const TAN = P.TAN
const CONCRETE = P.CONCRETE
const SLATE = P.SLATE
const GLASS = P.GLASS
const SCIFI = P.SCIFI
const CERAMIC = P.CERAMIC
const SOLAR = P.SOLAR
const LIT = P.LIT
const LIT_HI = P.LIT_HI
const NEON_LO = P.NEON_LO
const NEON_MID = P.NEON_MID
const NEON_HI = P.NEON_HI
const NEON := [P.NEON_LO, P.NEON_MID, P.NEON_HI]
const GROW = P.GROW
const BEACON = P.BEACON
const KEYED = P.KEYED

## Ladder names, from the plan's level tables (the source of truth; workshops use "<Product> factory" etc. per kind).
const NAMES := {
	"home": ["Wood house", "Stone house", "Brick townhouse", "Apartment block", "High-rise", "Glass skyscraper", "Megatower"],
	"farm": ["Farm", "Farmstead", "Irrigated farm", "Greenhouse", "Hydroponic farm", "Vertical farm", "Agri-spire"],
	"workshop": ["Workshop", "Stone workshop", "Powered workshop", "Factory", "Large factory", "Automated plant", "Fabricator"],
	"storage": ["Storage", "Warehouse", "Brick depot", "Distribution centre", "Automated warehouse", "Logistics hub", "Megahub"],
}
## Levels that already have art today.
const EXISTING := {
	"home": {1: "building/house", 2: "building/stone_house"},
	"farm": {1: "building/farm"},
	"workshop": {1: "building/sawmill"},
	"storage": {1: "building/storage", 2: "building/warehouse"},
}
const DRAWN := {"home": [3, 4, 5, 6, 7], "farm": [4, 7], "workshop": [4, 7], "storage": [4, 7]}

static func drawn(family: String) -> Array:
	return DRAWN.get(family, [])

## One level's sprite (outlined), or null when this file does not draw it.
## kind: a works kind, drawn with its own signature plant and goods (works_sig / works_goods); "" = the generic hall.
static func image(family: String, level: int, seed: int = SEED, accent: Array = [], kind: String = "") -> Image:
	var acc: Array = accent if not accent.is_empty() else P.CLOTH_TEAL
	var im: Image = null
	match "%s%d" % [family, level]:
		"home3": im = _townhouse(seed)
		"home4": im = _apartments(seed)
		"home5": im = _highrise(seed)
		"home6": im = _skyscraper(seed)
		"home7": im = _megatower(seed)
		"farm4": im = _greenhouse(seed)
		"farm7": im = _agrispire(seed)
		"workshop4": im = _factory(seed, acc, kind)
		"workshop7": im = _autoplant(seed, acc, kind)
		"storage4": im = _depot(seed)
		"storage7": im = _hub(seed, acc)
	if im != null:
		B._outline(im, P.INK)
	return im

static func origin(im: Image) -> Vector2i:
	return Vector2i(W / 2, im.get_height() - 2)

## Long cast shadow, light from the top-left: the lot's base swept to the lower right by a length that grows
## with the sprite's height (capped at 110 px), flat SHADOW tones (darker core under the base). Same origin.
static func shadow(im: Image) -> Image:
	var o := origin(im)
	var dx := clampi(o.y * 3 / 10, 10, 110)
	var dy := maxi(dx / 3, 1)
	var sh := Px.img(W + dx + 8, o.y + dy + 8)
	var c := P.SHADOW
	var ya := o.y - 86
	var yb := o.y + 3
	var xa := 10
	var xb := 98
	for y in range(ya, yb + dy + 1):
		var t0 := clampf(float(y - yb) / float(dy), 0.0, 1.0)
		var t1 := clampf(float(y - ya) / float(dy), 0.0, 1.0)
		var x0 := xa + roundi(t0 * dx)
		var x1 := xb + roundi(t1 * dx)
		if x1 > x0 and y >= 0 and y < sh.get_height():
			sh.fill_rect(Rect2i(x0, y, x1 - x0, 1), Color(c.r, c.g, c.b, c.a * 0.8))
	for y in range(o.y - 10, o.y + 5):
		if y >= 0 and y < sh.get_height():
			sh.fill_rect(Rect2i(xa + 2, y, xb - xa + 2, 1), Color(c.r, c.g, c.b, minf(c.a * 1.3, 1.0)))
	return sh

# --- Helpers -------------------------------------------------------------------------------------------

static func _cv(by: int) -> Image:
	return Px.img(W, by + 2)

## Wall face: base tone, lit left column, shaded right two columns.
static func _face(im: Image, x: int, y: int, w: int, h: int, ramp: Array, base: int = 2) -> void:
	Px.rect(im, x, y, w, h, ramp[base])
	Px.rect(im, x, y, 1, h, ramp[mini(base + 1, ramp.size() - 1)])
	Px.rect(im, x + w - 2, y, 2, h, ramp[maxi(base - 1, 0)])

## Flat roof from above: lit parapet ring round a darker deck (parapet shadow on its back edge), speckles.
static func _deck(im: Image, x: int, y: int, w: int, d: int, rim: Array, deck: Array, seed: int) -> void:
	Px.rect(im, x, y, w, d, rim[3])
	Px.rect(im, x, y, w, 1, rim[2])
	Px.rect(im, x + 2, y + 2, w - 4, d - 4, deck[1])
	Px.rect(im, x + 2, y + 2, w - 4, 1, deck[0])
	Px.rect(im, x, y + d - 2, w, 2, rim[4])
	for i in (w * d) / 45:
		var px := x + 3 + Px.hash3(i, seed, 11) % maxi(1, w - 6)
		var py := y + 3 + Px.hash3(i, seed, 12) % maxi(1, d - 6)
		Px.put(im, px, py, deck[2])

static func _lit(seed: int, salt: int, i: int, j: int, pct: int) -> bool:
	return Px.hash3(i * 977 + j, seed, salt) % 100 < pct

## One window: frame, then warm lit glass (KEYED) or dark sky-reflecting glass with a glint.
static func _win(im: Image, x: int, y: int, w: int, h: int, lit: bool, frame: Color) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 2, frame)
	if lit:
		Px.rect(im, x, y, w, h, LIT)
		Px.rect(im, x, y, w, 1, LIT_HI)
		Px.put(im, x, y + 1, LIT_HI)
	else:
		Px.rect(im, x, y, w, h, GLASS[1])
		Px.rect(im, x, y + h - 1, w, 1, GLASS[0])
		Px.put(im, x, y, GLASS[4])
		Px.put(im, x + 1, y, GLASS[3])
		Px.put(im, x, y + 1, GLASS[3])
		if w >= 5 and h >= 6:
			Px.line(im, x + w - 2, y + 1, x + w - 4, y + 3, GLASS[2])

## Sash bars across a window.
static func _sash(im: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	Px.rect(im, x, y + h / 2, w, 1, c)
	Px.rect(im, x + w / 2, y, 1, h, c)

## Stone lintel / sill strip (2 px).
static func _sill(im: Image, x: int, y: int, w: int, ramp: Array) -> void:
	Px.rect(im, x, y, w, 1, ramp[4])
	Px.rect(im, x, y + 1, w, 1, ramp[2])

## Round tree standing at (cx, by): trunk + cel-shaded crown, each outlined.
static func _tree(im: Image, cx: int, by: int, r: int, ramp: Array = P.LEAF) -> void:
	var t := B._lay(im)
	Px.rect(t, cx - 1, by - r, 2, r, P.BARK[2])
	Px.rect(t, cx - 1, by - r, 1, r, P.BARK[3])
	B._stamp(im, t)
	var c := B._lay(im)
	Px.shaded_ellipse(c, float(cx), float(by - r) - r * 0.55, float(r), float(r) * 0.85, ramp, 1, 4)
	B._stamp(im, c)

## Low bush (no trunk).
static func _bush(im: Image, cx: int, by: int, r: int) -> void:
	var c := B._lay(im)
	Px.shaded_ellipse(c, float(cx), float(by) - r * 0.7, float(r), float(r) * 0.7, P.LEAF, 1, 4)
	B._stamp(im, c)

## Light strip (KEYED): bright pixels with a highlight every 4th.
static func _neon(im: Image, x: int, y: int, w: int) -> void:
	Px.rect(im, x, y, w, 1, NEON[1])
	for k in range(x + 1, x + w, 4):
		Px.put(im, k, y, NEON[2])

## Translucent colour over the opaque pixels of a rect (glass tint over what is behind it).
static func _glaze(im: Image, x: int, y: int, w: int, h: int, c: Color, a: float) -> void:
	for yy in range(maxi(y, 0), mini(y + h, im.get_height())):
		for xx in range(maxi(x, 0), mini(x + w, im.get_width())):
			var o := im.get_pixel(xx, yy)
			if o.a > 0.5:
				im.set_pixel(xx, yy, Color(lerpf(o.r, c.r, a), lerpf(o.g, c.g, a), lerpf(o.b, c.b, a), o.a))

## Curtain wall: glass with mullions every `mx` px and floor lines every `fy` px, cel reflection bands rising
## to the right, a lit left edge and a shaded right strip `shade` px wide; ~pct % of the cells are lit offices.
static func _curtain(im: Image, x: int, y: int, w: int, h: int, ramp: Array, mx: int, fy: int, pct: int, seed: int, shade: int) -> void:
	var top := ramp.size() - 1
	for yy in range(y, y + h):
		for xx in range(x, x + w):
			var t := 2
			var u := posmod(2 * (xx - x) + (yy - y), 170)
			if u < 26:
				t = 3
			elif u < 31:
				t = 4
			elif u >= 92 and u < 100:
				t = 3
			if xx >= x + w - shade:
				t -= 1
			if (xx - x) % mx == 0 or (yy - y) % fy == 0:
				t -= 1
			if xx == x:
				t = top - 1
			im.set_pixel(xx, yy, ramp[clampi(t, 0, top)])
	for j in h / fy:
		for i in w / mx:
			if _lit(seed, 61, i, j, pct):
				var cx := x + i * mx + 1
				var cy := y + j * fy + 1
				var cw := mini(mx - 1, x + w - shade - cx)
				if cw >= 2:
					Px.rect(im, cx, cy, cw, fy - 1, LIT)
					Px.rect(im, cx, cy, cw, 1, LIT_HI)

## Mid-century ribbon facade: concrete slab lines, ribbon windows (6 px panes, some lit), teal spandrels,
## white fins every 18 px.
static func _ribbons(im: Image, x: int, y: int, w: int, h: int, fh: int, seed: int, salt: int) -> void:
	_face(im, x, y, w, h, CONCRETE, 3)
	for f in h / fh:
		var fy := y + f * fh
		Px.rect(im, x + 1, fy + 1, w - 3, 3, P.CLOTH_TEAL[2])
		Px.rect(im, x + 1, fy + 1, w - 3, 1, P.CLOTH_TEAL[3])
		for c in (w - 4) / 6:
			var wx := x + 2 + c * 6
			var wy := fy + 4
			var wh := fh - 5
			if _lit(seed, salt, c, f, 30):
				Px.rect(im, wx, wy, 5, wh, LIT)
				Px.rect(im, wx, wy, 5, 1, LIT_HI)
			else:
				Px.rect(im, wx, wy, 5, wh, GLASS[1])
				Px.rect(im, wx, wy + wh - 1, 5, 1, GLASS[0])
				Px.put(im, wx, wy, GLASS[4])
				Px.put(im, wx + 1, wy, GLASS[3])
		Px.rect(im, x, fy, w, 1, CONCRETE[4])
	for fx in range(x + 8, x + w - 4, 18):
		Px.rect(im, fx, y, 2, h, CONCRETE[4])
		Px.rect(im, fx + 2, y, 1, h, CONCRETE[1])
	Px.rect(im, x, y, 1, h, CONCRETE[4])
	Px.rect(im, x + w - 2, y, 2, h, CONCRETE[1])

## Wooden crate of produce (lid heaped with veg), outlined.
static func _veg_crate(im: Image, x: int, y: int, w: int, h: int, r: RandomNumberGenerator, veg: Array) -> void:
	var l := B._lay(im)
	B._crate_box(l, x, y, w, h, 3, r)
	for k in range(x + 1, x + w - 1, 2):
		Px.rect(l, k, y - 2, 2, 2, veg[(k / 2) % veg.size()])
	B._stamp(im, l)

## Cargo drone: body, four rotor arms, an underglow; optional crate hanging below.
static func _drone(im: Image, cx: int, cy: int, crate: Array) -> void:
	var l := B._lay(im)
	Px.rect(l, cx - 9, cy - 1, 18, 1, CERAMIC[1])
	for rx: int in [cx - 10, cx + 5]:
		Px.rect(l, rx, cy - 3, 6, 1, P.METAL[3])
		Px.rect(l, rx + 2, cy - 2, 2, 1, P.METAL[1])
	Px.shaded_ellipse(l, float(cx), float(cy), 5.0, 3.0, CERAMIC, 1, 4)
	B._stamp(im, l)
	Px.rect(im, cx - 2, cy + 3, 4, 1, NEON[1])
	if not crate.is_empty():
		Px.rect(im, cx, cy + 4, 1, 3, P.INK_SOFT)
		var c := B._lay(im)
		B._box(c, cx - 4, cy + 7, 9, 6, crate[3], crate[2], crate[1])
		B._stamp(im, c)

# --- Home L3: Brick townhouse (stage 3) ------------------------------------------------------------------

## Two brick row houses under a slate mansard with four dormers, chimney stacks with clay pots, white sash
## windows with stone lintels, a teal and a red door with lit fanlights, a balcony and flower boxes.
static func _townhouse(seed: int) -> Image:
	var r := Px.rng(seed, 301)
	var by := 145
	var im := _cv(by)
	var chim := B._lay(im)
	for cx: int in [9, 47, 85]:
		_face(chim, cx, by - 136, 10, 26, BRICK)
		for k in range(by - 133, by - 112, 4):
			Px.rect(chim, cx + 1, k, 7, 1, BRICK[1])
		B._box(chim, cx - 1, by - 138, 12, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
		for px: int in [cx + 1, cx + 6]:
			B._box(chim, px, by - 142, 3, 4, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	B._stamp(im, chim)
	var roof := B._lay(im)
	B._shingles(roof, B._pv([7, by - 81, 97, by - 81, 91, by - 111, 13, by - 111]), SLATE, 2, 5, 6, seed + 7)
	Px.line(roof, 13, by - 111, 7, by - 82, SLATE[4])
	Px.line(roof, 91, by - 111, 97, by - 82, SLATE[0])
	B._stamp(im, roof)
	var top := B._lay(im)
	Px.rect(top, 13, by - 119, 78, 8, SLATE[3])
	Px.rect(top, 13, by - 119, 78, 1, SLATE[2])
	Px.rect(top, 13, by - 112, 78, 1, SLATE[4])
	B._stamp(im, top)
	for k in range(15, 90, 4):
		Px.put(im, k, by - 121, P.METAL[1])
	for cx: int in [21, 39, 65, 83]:
		var d := B._lay(im)
		Px.rect(d, cx - 6, by - 102, 12, 18, CONCRETE[3])
		Px.rect(d, cx - 6, by - 102, 1, 18, CONCRETE[4])
		Px.rect(d, cx + 5, by - 102, 1, 18, CONCRETE[1])
		Px.poly(d, B._pv([cx - 8, by - 101, cx, by - 110, cx + 8, by - 101]), SLATE[2])
		Px.poly(d, B._pv([cx - 8, by - 101, cx, by - 110, cx, by - 101]), SLATE[3])
		B._stamp(im, d)
		_win(im, cx - 3, by - 98, 6, 11, _lit(seed, 31, cx, 0, 50), P.INK_SOFT)
		_sash(im, cx - 3, by - 98, 6, 11, CONCRETE[4])
	var wall := B._lay(im)
	B._masonry(wall, 8, by - 76, 88, 72, r, 4, BRICK)
	for sy: int in [by - 32, by - 54]:
		Px.rect(wall, 8, sy - 1, 88, 3, CONCRETE[3])
		Px.rect(wall, 8, sy - 1, 88, 1, CONCRETE[4])
		Px.rect(wall, 8, sy + 1, 88, 1, CONCRETE[1])
	for qx: int in [8, 50, 92]:
		_face(wall, qx, by - 76, 4, 72, BRICK, 3)
	B._box(wall, 7, by - 5, 90, 5, CONCRETE[3], CONCRETE[2], CONCRETE[1])
	B._stamp(im, wall)
	var cor := B._lay(im)
	B._box(cor, 5, by - 81, 94, 5, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	for k in range(7, 97, 3):
		Px.put(cor, k, by - 78, CONCRETE[1])
	B._stamp(im, cor)
	for row in 2:
		var wy := by - 50 - row * 22
		for wx: int in [16, 34, 60, 78]:
			_sill(im, wx - 2, wy - 3, 14, CONCRETE)
			_win(im, wx, wy, 10, 14, _lit(seed, 32, wx, row, 45), P.INK_SOFT)
			_sash(im, wx, wy, 10, 14, CONCRETE[4])
			_sill(im, wx - 2, wy + 15, 14, CONCRETE)
	for wx: int in [32, 60]:
		_sill(im, wx - 2, by - 30, 16, CONCRETE)
		_win(im, wx, by - 27, 12, 16, _lit(seed, 33, wx, 0, 60), P.INK_SOFT)
		_sash(im, wx, by - 27, 12, 16, CONCRETE[4])
		_sill(im, wx - 2, by - 10, 16, CONCRETE)
	for d: Array in [[14, P.CLOTH_TEAL], [80, P.CLOTH_RED]]:
		var dx: int = d[0]
		var ramp: Array = d[1]
		var sur := B._lay(im)
		Px.rect(sur, dx - 2, by - 29, 14, 25, CONCRETE[3])
		Px.rect(sur, dx - 2, by - 29, 14, 1, CONCRETE[4])
		B._stamp(im, sur)
		Px.rect(im, dx, by - 27, 10, 3, LIT)
		Px.put(im, dx + 1, by - 27, LIT_HI)
		Px.rect(im, dx, by - 24, 10, 1, CONCRETE[1])
		Px.rect(im, dx, by - 23, 10, 18, ramp[1])
		for py: int in [by - 22, by - 13]:
			Px.rect(im, dx + 1, py, 3, 7, ramp[2])
			Px.rect(im, dx + 6, py, 3, 7, ramp[2])
			Px.put(im, dx + 1, py, ramp[3])
			Px.put(im, dx + 6, py, ramp[3])
		Px.put(im, dx + 8, by - 14, P.BRASS[3])
		var st := B._lay(im)
		B._box(st, dx - 3, by - 5, 16, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
		B._box(st, dx - 4, by - 2, 18, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
		B._stamp(im, st)
	var bal := B._lay(im)
	Px.rect(bal, 12, by - 34, 36, 2, CONCRETE[3])
	Px.rect(bal, 12, by - 34, 36, 1, CONCRETE[4])
	B._stamp(im, bal)
	Px.rect(im, 12, by - 40, 36, 1, P.METAL[0])
	for k in range(13, 48, 3):
		Px.rect(im, k, by - 39, 1, 5, P.METAL[0])
	for wx: int in [60, 78]:
		var fb := B._lay(im)
		B._box(fb, wx - 1, by - 34, 12, 3, P.WOOD[3], P.WOOD[2], P.WOOD[1])
		B._stamp(im, fb)
		for k in range(wx, wx + 10, 2):
			Px.rect(im, k, by - 37, 2, 2, P.LEAF[3])
			Px.put(im, k + (k / 2) % 2, by - 37, P.FLOWER[(k / 2) % 3])
	var lamp := B._lay(im)
	Px.rect(lamp, 51, by - 24, 2, 22, P.METAL[0])
	Px.rect(lamp, 49, by - 30, 6, 6, P.METAL[1])
	B._stamp(im, lamp)
	Px.rect(im, 50, by - 29, 4, 4, LIT)
	Px.put(im, 50, by - 29, LIT_HI)
	return im

# --- Home L4: Apartment block (stage 4) ------------------------------------------------------------------

## Five floors of tan brick over a tiled shop floor: striped awning over a lit shop window, a glass lobby
## door, balconies, a fire escape, a cornice, and on the roof a wooden water tank and a stair bulkhead.
static func _apartments(seed: int) -> Image:
	var r := Px.rng(seed, 302)
	var by := 184
	var im := _cv(by)
	var deck := B._lay(im)
	_deck(deck, 8, by - 151, 88, 30, CONCRETE, P.GRAVEL, seed)
	B._stamp(im, deck)
	var legs := B._lay(im)
	for lx: int in [15, 23, 31]:
		Px.rect(legs, lx, by - 153, 2, 15, P.WOOD[1])
	B._stamp(im, legs)
	Px.line(im, 17, by - 141, 30, by - 151, P.WOOD[0])
	Px.line(im, 17, by - 151, 30, by - 141, P.WOOD[0])
	var barrel := B._lay(im)
	B._vboards(barrel, 12, by - 171, 24, 19, P.WOOD, 2, 3, r)
	Px.rect(barrel, 12, by - 171, 1, 19, P.WOOD[3])
	Px.rect(barrel, 34, by - 171, 2, 19, P.WOOD[1])
	for hy: int in [by - 167, by - 158]:
		Px.rect(barrel, 12, hy, 24, 1, P.METAL[1])
	B._stamp(im, barrel)
	var cone := B._lay(im)
	Px.poly(cone, B._pv([10, by - 170, 24, by - 182, 38, by - 170]), P.WOOD[1])
	Px.poly(cone, B._pv([10, by - 170, 24, by - 182, 24, by - 170]), P.WOOD[2])
	B._stamp(im, cone)
	var bulk := B._lay(im)
	_face(bulk, 64, by - 158, 22, 19, CONCRETE)
	B._box(bulk, 62, by - 162, 26, 4, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	Px.rect(bulk, 70, by - 152, 8, 13, P.WOOD[1])
	Px.rect(bulk, 70, by - 152, 1, 13, P.WOOD[2])
	B._stamp(im, bulk)
	Px.rect(im, 81, by - 177, 1, 15, P.METAL[1])
	Px.rect(im, 77, by - 175, 9, 1, P.METAL[1])
	Px.rect(im, 78, by - 171, 7, 1, P.METAL[1])
	var wall := B._lay(im)
	B._masonry(wall, 8, by - 118, 88, 90, r, 4, TAN)
	for qx: int in [8, 31, 54, 75, 92]:
		_face(wall, qx, by - 118, 4, 90, TAN, 3)
	for f in 6:
		var fy := by - 28 - f * 18
		Px.rect(wall, 8, fy - 2, 88, 2, CONCRETE[3])
		Px.rect(wall, 8, fy - 2, 88, 1, CONCRETE[4])
	_face(wall, 8, by - 28, 88, 28, P.CLOTH_TEAL, 1)
	Px.rect(wall, 8, by - 28, 88, 1, P.CLOTH_TEAL[3])
	B._box(wall, 7, by - 3, 90, 3, CONCRETE[3], CONCRETE[2], CONCRETE[1])
	B._stamp(im, wall)
	var cor := B._lay(im)
	B._box(cor, 6, by - 123, 92, 5, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	for k in range(8, 96, 3):
		Px.put(cor, k, by - 120, CONCRETE[1])
	B._stamp(im, cor)
	for f in 5:
		var wy := by - 28 - (f + 1) * 18 + 3
		for bx: int in [21, 43, 65, 85]:
			_win(im, bx - 5, wy, 10, 11, _lit(seed, 41, bx, f, 40), P.INK_SOFT)
			_sash(im, bx - 5, wy, 10, 11, CONCRETE[4])
			_sill(im, bx - 6, wy + 12, 12, CONCRETE)
	for f: int in [1, 3]:
		var wy := by - 28 - (f + 1) * 18 + 3
		var bal := B._lay(im)
		for c: int in [43, 65]:
			Px.rect(bal, c - 9, wy + 13, 18, 2, CONCRETE[3])
			Px.rect(bal, c - 9, wy + 13, 18, 1, CONCRETE[4])
		B._stamp(im, bal)
		for c: int in [43, 65]:
			Px.rect(im, c - 9, wy + 7, 18, 1, P.METAL[0])
			for k in range(c - 8, c + 9, 3):
				Px.rect(im, k, wy + 8, 1, 5, P.METAL[0])
	for f in 5:
		var py := by - 28 - f * 18 - 3
		Px.rect(im, 77, py, 19, 2, P.METAL[1])
		Px.rect(im, 77, py, 19, 1, P.METAL[2])
		Px.rect(im, 77, py - 6, 19, 1, P.METAL[0])
		for k in range(77, 96, 3):
			Px.rect(im, k, py - 5, 1, 5, P.METAL[0])
		if f < 4:
			if f % 2 == 0:
				Px.line(im, 79, py - 1, 93, py - 17, P.METAL[0], 2)
			else:
				Px.line(im, 93, py - 1, 79, py - 17, P.METAL[0], 2)
	Px.rect(im, 12, by - 23, 44, 18, P.INK_SOFT)
	Px.rect(im, 13, by - 22, 42, 16, LIT)
	Px.rect(im, 13, by - 22, 42, 1, LIT_HI)
	Px.rect(im, 13, by - 14, 42, 1, P.WOOD[1])
	Px.rect(im, 13, by - 8, 42, 2, P.WOOD[1])
	var goods := [P.BERRY[2], P.WHEAT[2], P.CLOTH_TEAL[2], P.ROOF[3], P.LEAF[3]]
	for k in range(14, 54, 3):
		var gc: Color = goods[Px.hash3(k, seed, 43) % goods.size()]
		Px.rect(im, k, by - 17, 2, 3, gc)
		Px.rect(im, k + 1, by - 11, 2, 3, goods[(k + 2) % goods.size()])
	for mx: int in [27, 41]:
		Px.rect(im, mx, by - 22, 1, 16, P.INK_SOFT)
	var aw := B._lay(im)
	Px.poly(aw, B._pv([10, by - 28, 58, by - 28, 61, by - 21, 7, by - 21]), P.CLOTH_CREAM[3])
	for k in range(10, 58, 8):
		Px.poly(aw, B._pv([k, by - 28, k + 4, by - 28, k + 4.5, by - 21, k - 0.5, by - 21]), P.CLOTH_RED[2])
	for k in range(7, 61, 4):
		Px.rect(aw, k + 1, by - 21, 2, 1, P.CLOTH_RED[1] if (k / 4) % 2 == 0 else P.CLOTH_CREAM[2])
	B._stamp(im, aw)
	var door := B._lay(im)
	Px.rect(door, 67, by - 25, 21, 22, CONCRETE[3])
	Px.rect(door, 67, by - 25, 21, 1, CONCRETE[4])
	B._stamp(im, door)
	_win(im, 70, by - 22, 7, 19, true, P.INK_SOFT)
	_win(im, 78, by - 22, 7, 19, true, P.INK_SOFT)
	var can := B._lay(im)
	B._box(can, 65, by - 28, 25, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	B._stamp(im, can)
	Px.rect(im, 91, by - 22, 2, 3, LIT)
	return im

# --- Home L5: High-rise (stage 4, later tech) ------------------------------------------------------------

## A mid-century slab: thirteen floors of ribbon windows over teal spandrels and white fins, a setback
## crown of three floors, a penthouse and a radio mast with a beacon; a two-storey glass lobby podium with a
## canopy and planted corners.
static func _highrise(seed: int) -> Image:
	var by := 285
	var im := _cv(by)
	Px.rect(im, 51, by - 280, 2, 30, P.METAL[1])
	Px.rect(im, 51, by - 280, 1, 30, P.METAL[3])
	for k: int in [by - 272, by - 264]:
		Px.rect(im, 47, k, 10, 1, P.METAL[1])
	Px.rect(im, 50, by - 283, 4, 3, BEACON)
	var deck := B._lay(im)
	_deck(deck, 24, by - 239, 56, 16, CONCRETE, P.GRAVEL, seed + 3)
	B._stamp(im, deck)
	var ph := B._lay(im)
	_face(ph, 36, by - 250, 32, 17, CONCRETE)
	B._box(ph, 34, by - 253, 36, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	for k in range(by - 246, by - 236, 3):
		Px.rect(ph, 40, k, 24, 1, CONCRETE[1])
	B._stamp(im, ph)
	var crown := B._lay(im)
	_ribbons(crown, 24, by - 224, 56, 36, 12, seed, 52)
	B._stamp(im, crown)
	var ptop := B._lay(im)
	Px.rect(ptop, 8, by - 38, 88, 8, CONCRETE[3])
	Px.rect(ptop, 8, by - 38, 88, 1, CONCRETE[2])
	Px.rect(ptop, 8, by - 32, 88, 2, CONCRETE[4])
	B._stamp(im, ptop)
	var slab := B._lay(im)
	_ribbons(slab, 16, by - 186, 72, 156, 12, seed, 51)
	B._stamp(im, slab)
	var ledge := B._lay(im)
	Px.rect(ledge, 16, by - 190, 72, 4, CONCRETE[3])
	Px.rect(ledge, 16, by - 187, 72, 1, CONCRETE[4])
	B._stamp(im, ledge)
	_bush(im, 12, by - 31, 4)
	_bush(im, 92, by - 31, 4)
	var pod := B._lay(im)
	_face(pod, 8, by - 30, 88, 30, CONCRETE, 2)
	B._box(pod, 7, by - 3, 90, 3, CONCRETE[3], CONCRETE[2], CONCRETE[1])
	B._stamp(im, pod)
	for gx in range(12, 92, 10):
		if gx >= 42 and gx < 62:
			continue
		_win(im, gx, by - 25, 7, 19, _lit(seed, 53, gx, 0, 55), P.INK_SOFT)
		Px.rect(im, gx, by - 16, 7, 1, P.INK_SOFT)
	Px.rect(im, 44, by - 26, 16, 23, P.INK_SOFT)
	Px.rect(im, 45, by - 25, 14, 22, LIT)
	Px.rect(im, 45, by - 25, 14, 1, LIT_HI)
	Px.rect(im, 51, by - 25, 2, 22, P.INK_SOFT)
	var can := B._lay(im)
	B._box(can, 38, by - 30, 28, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	Px.rect(can, 39, by - 27, 2, 24, P.METAL[1])
	Px.rect(can, 63, by - 27, 2, 24, P.METAL[1])
	B._stamp(im, can)
	return im

# --- Home L6: Glass skyscraper (stage 6) -----------------------------------------------------------------

## A blue curtain-wall tower: 24 floors of glass with cel reflection bands and scattered lit offices, two
## stepped setbacks with light strips on their ledges, a slanted glass crown, a steel spire with a beacon,
## and a stone-and-glass podium with a revolving door and corner trees.
static func _skyscraper(seed: int) -> Image:
	var by := 386
	var im := _cv(by)
	Px.rect(im, 50, by - 382, 3, 44, P.METAL[2])
	Px.rect(im, 50, by - 382, 1, 44, P.METAL[4])
	Px.rect(im, 52, by - 382, 1, 44, P.METAL[1])
	Px.rect(im, 50, by - 385, 3, 3, BEACON)
	var wedge := B._lay(im)
	Px.poly(wedge, B._pv([32, by - 316, 72, by - 316, 72, by - 326, 32, by - 344]), GLASS[3])
	Px.poly(wedge, B._pv([32, by - 330, 72, by - 320, 72, by - 323, 32, by - 337]), GLASS[4])
	Px.line(wedge, 32, by - 344, 72, by - 326, GLASS[5])
	B._stamp(im, wedge)
	var s2 := B._lay(im)
	_curtain(s2, 32, by - 316, 40, 16, GLASS, 5, 8, 10, seed + 2, 4)
	B._stamp(im, s2)
	var l2 := B._lay(im)
	Px.rect(l2, 24, by - 300, 56, 4, P.METAL[3])
	Px.rect(l2, 24, by - 300, 56, 1, P.METAL[2])
	B._stamp(im, l2)
	_neon(im, 25, by - 297, 54)
	var s1 := B._lay(im)
	_curtain(s1, 24, by - 296, 56, 20, GLASS, 6, 10, 10, seed + 1, 6)
	B._stamp(im, s1)
	var l1 := B._lay(im)
	Px.rect(l1, 18, by - 276, 68, 4, P.METAL[3])
	Px.rect(l1, 18, by - 276, 68, 1, P.METAL[2])
	B._stamp(im, l1)
	_neon(im, 19, by - 273, 66)
	var ptop := B._lay(im)
	Px.rect(ptop, 6, by - 39, 92, 8, CONCRETE[3])
	Px.rect(ptop, 6, by - 39, 92, 1, CONCRETE[2])
	Px.rect(ptop, 6, by - 33, 92, 2, CONCRETE[4])
	B._stamp(im, ptop)
	var shaft := B._lay(im)
	_curtain(shaft, 18, by - 272, 68, 240, GLASS, 6, 10, 14, seed, 8)
	B._stamp(im, shaft)
	var pod := B._lay(im)
	_face(pod, 6, by - 32, 92, 32, CONCRETE, 3)
	B._box(pod, 5, by - 3, 94, 3, CONCRETE[3], CONCRETE[2], CONCRETE[1])
	B._stamp(im, pod)
	for gx in range(11, 94, 12):
		if gx >= 40 and gx < 64:
			continue
		_win(im, gx, by - 27, 8, 22, _lit(seed, 63, gx, 0, 45), P.INK_SOFT)
		Px.rect(im, gx, by - 17, 8, 1, P.INK_SOFT)
	Px.rect(im, 42, by - 29, 20, 26, P.INK_SOFT)
	Px.rect(im, 43, by - 28, 18, 25, GLASS[2])
	Px.ellipse(im, 52.0, by - 14.0, 7.0, 11.0, LIT)
	Px.rect(im, 52, by - 25, 1, 22, P.INK_SOFT)
	Px.rect(im, 46, by - 15, 12, 1, P.INK_SOFT)
	var can := B._lay(im)
	B._box(can, 38, by - 32, 28, 3, P.METAL[3], P.METAL[2], P.METAL[1])
	B._stamp(im, can)
	_tree(im, 10, by, 6)
	_tree(im, 94, by, 6)
	return im

# --- Home L7: Megatower / arcology (stage 8) -------------------------------------------------------------

## Tapered glass tier: half-width hw0 at the bottom row -> hw1 at the top, six white ribs that lean in with
## the taper, floor lines every 8 px, cylinder shading, reflection bands, lit cells between the ribs.
static func _tier(im: Image, cx: int, y_bot: int, h: int, hw0: float, hw1: float, seed: int, salt: int) -> void:
	for k in h:
		var yy := y_bot - k
		var f := float(k) / float(h)
		var hw := lerpf(hw0, hw1, f)
		var x0 := cx - roundi(hw)
		var x1 := cx + roundi(hw)
		for xx in range(x0, x1):
			var s := (float(xx - cx) + 0.5) / hw
			var rr := (s + 1.0) * 3.5
			var ri := roundi(rr)
			var c: Color
			if ri >= 1 and ri <= 6 and absf(rr - ri) * hw / 3.5 < 1.2:
				c = CERAMIC[3] if s < 0.45 else CERAMIC[2]
			else:
				var t := 2
				if s < -0.6:
					t = 3
				elif s > 0.55:
					t = 1
				var u := posmod(2 * xx + yy, 150)
				if u < 20:
					t += 1
				elif u < 24:
					t += 2
				var fl := k % 8
				if fl == 0:
					t -= 1
				c = SCIFI[clampi(t, 0, 5)]
				if fl >= 2 and fl <= 5 and _lit(seed, salt, k / 8, floori(rr), 24):
					c = LIT_HI if fl == 5 else LIT
			im.set_pixel(xx, yy, c)
		if x0 >= 0:
			im.set_pixel(x0, yy, CERAMIC[4])

## Sky garden ledge: grass deck with trees, ceramic lip, a light strip under the lip.
static func _garden(im: Image, cx: int, y: int, hw: int, seed: int, trees: int) -> void:
	var g := B._lay(im)
	Px.rect(g, cx - hw, y - 8, 2 * hw, 8, P.GRASS[2])
	Px.rect(g, cx - hw, y - 8, 2 * hw, 1, P.GRASS[1])
	for i in hw:
		Px.put(g, cx - hw + 1 + Px.hash3(i, seed, 81) % (2 * hw - 2), y - 7 + Px.hash3(i, seed, 82) % 6, P.GRASS[3])
	B._box(g, cx - hw, y, 2 * hw, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, g)
	_neon(im, cx - hw + 2, y + 4, 2 * hw - 4)
	for i in trees:
		var tx := cx - hw + 5 + i * (2 * hw - 10) / maxi(trees - 1, 1)
		_tree(im, tx, y - 1 - (i % 2) * 3, 4 + Px.hash3(i, seed, 83) % 3, P.LEAF if i % 3 != 1 else P.PINE)

## Solarpunk arcology: three tapering glass tiers with white ribs, two sky gardens with light strips, a
## ceramic dome crown with a light ring, a needle spire inside a floating halo, a docked flyer, and an arched
## ceramic podium with a roof garden.
static func _megatower(seed: int) -> Image:
	var by := 448
	var cx := 52
	var im := _cv(by)
	var ry := by - 412
	for a in range(180, 360, 3):
		var t := deg_to_rad(float(a))
		Px.rect(im, cx + roundi(cos(t) * 27.0), ry + roundi(sin(t) * 6.0), 2, 1, NEON[0])
	var sp := B._lay(im)
	for k in 62:
		var y := by - 384 - k
		var w := 3 if k < 30 else (2 if k < 50 else 1)
		Px.rect(sp, cx - w / 2 - (1 if w == 2 else 0), y, w, 1, CERAMIC[3])
	B._stamp(im, sp)
	Px.rect(im, cx - 1, by - 447, 2, 2, NEON[2])
	for a in range(0, 181, 3):
		var t := deg_to_rad(float(a))
		var c: Color = NEON[2] if a > 120 else NEON[1]
		Px.rect(im, cx + roundi(cos(t) * 27.0), ry + roundi(sin(t) * 6.0), 2, 1, c)
	var dome := B._lay(im)
	Px.shaded_ellipse(dome, float(cx), float(by - 366), 18.0, 18.0, CERAMIC, 1, 4)
	B._stamp(im, dome)
	for k in 5:
		Px.rect(im, cx - 9 + k * 4, by - 380 + absi(k - 2) * 2, 2, 2, LIT)
	var t3 := B._lay(im)
	_tier(t3, cx, by - 288, 80, 23.0, 16.0, seed, 73)
	B._stamp(im, t3)
	_neon(im, cx - 15, by - 368, 30)
	var t2 := B._lay(im)
	_tier(t2, cx, by - 180, 108, 31.0, 25.0, seed, 72)
	B._stamp(im, t2)
	var t1 := B._lay(im)
	_tier(t1, cx, by - 54, 127, 44.0, 31.0, seed, 71)
	B._stamp(im, t1)
	var pad := B._lay(im)
	B._box(pad, 78, by - 232, 22, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	Px.line(pad, 80, by - 229, 78, by - 224, CERAMIC[1], 2)
	B._stamp(im, pad)
	var car := B._lay(im)
	Px.shaded_ellipse(car, 90.0, by - 236.0, 7.0, 3.5, CERAMIC, 1, 4)
	Px.shaded_ellipse(car, 89.0, by - 239.0, 3.5, 2.0, GLASS, 2, 5)
	B._stamp(im, car)
	Px.rect(im, 86, by - 233, 8, 1, NEON[1])
	_garden(im, cx, by - 288, 30, seed + 2, 6)
	_garden(im, cx, by - 180, 40, seed + 1, 9)
	var pg := B._lay(im)
	Px.rect(pg, 4, by - 54, 96, 10, P.GRASS[2])
	Px.rect(pg, 4, by - 54, 96, 1, P.GRASS[1])
	B._stamp(im, pg)
	for bx: int in [8, 15, 89, 96]:
		_bush(im, bx, by - 45, 4)
	var pod := B._lay(im)
	_face(pod, 4, by - 44, 96, 44, CERAMIC, 3)
	for ax: int in [22, 52, 82]:
		Px.rect(pod, ax - 11, by - 28, 22, 26, SCIFI[1])
		Px.ellipse(pod, float(ax), by - 28.0, 11.0, 11.0, SCIFI[1])
	B._box(pod, 3, by - 3, 98, 3, CERAMIC[3], CERAMIC[2], CERAMIC[1])
	B._stamp(im, pod)
	for ax: int in [22, 52, 82]:
		for gy in range(by - 36, by - 4, 6):
			for gx in range(ax - 10, ax + 10, 5):
				if im.get_pixel(gx + 2, gy + 2) == SCIFI[1] and _lit(seed, 74, gx, gy, 40):
					Px.rect(im, gx + 1, gy + 1, 3, 4, LIT)
		for a in range(180, 361, 6):
			var t := deg_to_rad(float(a))
			Px.put(im, ax + roundi(cos(t) * 11.0), by - 28 + roundi(sin(t) * 11.0), CERAMIC[4])
		Px.rect(im, ax - 10, by - 15, 20, 1, P.INK_SOFT)
		Px.rect(im, ax, by - 38, 1, 35, P.INK_SOFT)
	_neon(im, 6, by - 42, 92)
	_tree(im, 37, by, 5)
	_tree(im, 67, by, 5)
	return im

# --- Farm L4: Greenhouse (stage 4) -----------------------------------------------------------------------

## A Victorian glasshouse: brick knee wall, glass walls with white frames over rows of crops and tomatoes,
## a glass roof with a vent lantern, a water tank and a boiler chimney behind, produce crates in front.
static func _greenhouse(seed: int) -> Image:
	var r := Px.rng(seed, 401)
	var by := 104
	var im := _cv(by)
	var tank := B._lay(im)
	_face(tank, 11, by - 98, 14, 16, P.WOOD, 2)
	Px.rect(tank, 11, by - 94, 14, 1, P.METAL[1])
	Px.rect(tank, 11, by - 86, 14, 1, P.METAL[1])
	Px.rect(tank, 13, by - 82, 2, 10, P.WOOD[1])
	Px.rect(tank, 21, by - 82, 2, 10, P.WOOD[1])
	B._stamp(im, tank)
	var ch := B._lay(im)
	_face(ch, 84, by - 100, 7, 34, BRICK)
	B._box(ch, 83, by - 101, 9, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	B._stamp(im, ch)
	var lan := B._lay(im)
	Px.poly(lan, B._pv([32, by - 81, 72, by - 81, 67, by - 87, 37, by - 87]), GLASS[4])
	Px.rect(lan, 34, by - 81, 36, 10, GLASS[3])
	for k in range(36, 70, 6):
		var lit := (k / 6) % 2 == 0                    # every other clerestory pane glows at night (KEYED)
		Px.rect(lan, k, by - 80, 4, 4, LIT if lit else GLASS[1])
		if lit:
			Px.rect(lan, k, by - 80, 4, 1, LIT_HI)
	B._stamp(im, lan)
	var roof := B._lay(im)
	Px.poly(roof, B._pv([6, by - 40, 98, by - 40, 88, by - 70, 16, by - 70]), GLASS[3])
	for k in 12:
		var xb := 6 + k * 92 / 11
		var xt := 16 + k * 72 / 11
		Px.line(roof, xb, by - 41, xt, by - 69, CERAMIC[3])
	for k in range(by - 66, by - 41, 8):
		Px.rect(roof, 8, k, 88, 1, CERAMIC[2])
	for y in range(by - 69, by - 41):
		for x in range(8, 96):
			var u := posmod(2 * x + y, 90)
			if u < 6 and roof.get_pixel(x, y) == GLASS[3]:
				roof.set_pixel(x, y, GLASS[5])
	B._box(roof, 15, by - 73, 74, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, roof)
	var body := B._lay(im)
	Px.rect(body, 8, by - 40, 88, 32, GLASS[0])
	for k in range(9, 95, 4):
		var hgt := 8 + Px.hash3(k, seed, 402) % 6
		Px.rect(body, k, by - 8 - hgt, 3, hgt, P.LEAF[2])
		Px.rect(body, k, by - 8 - hgt, 1, hgt, P.LEAF[3])
		Px.shaded_ellipse(body, k + 1.5, by - 9.0 - hgt, 2.5, 2.0, P.LEAF, 2, 4)
		if k % 8 == 1:
			Px.rect(body, k + 1, by - 6 - hgt + 3, 2, 2, P.BERRY[2])
			Px.put(body, k + 1, by - 6 - hgt + 3, P.BERRY[3])
	for k in range(12, 94, 10):
		Px.rect(body, k, by - 37, 1, 6, P.ROPE[1])
		Px.shaded_ellipse(body, float(k), by - 30.0, 3.0, 2.5, P.LEAF, 1, 4)
	B._stamp(im, body)
	_glaze(im, 8, by - 40, 88, 32, GLASS[4], 0.28)
	for k in range(8, 97, 8):
		Px.rect(im, k, by - 40, 1, 32, CERAMIC[3])
	Px.rect(im, 8, by - 26, 88, 1, CERAMIC[3])
	Px.rect(im, 8, by - 40, 88, 1, CERAMIC[4])
	for y in range(by - 39, by - 8):
		for x in range(9, 96):
			if posmod(2 * x + y, 70) < 3 and x % 8 != 0:
				im.set_pixel(x, y, GLASS[5])
	var kw := B._lay(im)
	B._masonry(kw, 8, by - 8, 88, 8, r, 4, BRICK)
	B._box(kw, 7, by - 10, 90, 2, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	B._stamp(im, kw)
	var door := B._lay(im)
	Px.rect(door, 45, by - 25, 14, 25, CERAMIC[3])
	Px.rect(door, 47, by - 23, 4, 21, GLASS[3])
	Px.rect(door, 53, by - 23, 4, 21, GLASS[3])
	Px.put(door, 47, by - 23, GLASS[5])
	Px.put(door, 53, by - 23, GLASS[5])
	B._stamp(im, door)
	_veg_crate(im, 14, by - 9, 13, 9, r, [P.BERRY[2], P.BERRY[3], P.LEAF[3]])
	_veg_crate(im, 76, by - 9, 13, 9, r, [P.LEAF[3], P.LEAF[4], P.WHEAT[3]])
	return im

# --- Farm L7: Agri-spire (stage 8) -----------------------------------------------------------------------

## A vertical farm: eighteen open floors of crops (lettuce, wheat, tomatoes, herbs) under pink grow lights,
## white slabs and posts, vines spilling over the edges, a roof garden with a water tank and a helix wind
## turbine, and a market arcade podium with striped awnings and produce.
static func _agrispire(seed: int) -> Image:
	var r := Px.rng(seed, 402)
	var by := 388
	var im := _cv(by)
	var tb := B._lay(im)
	Px.rect(tb, 51, by - 384, 2, 44, CERAMIC[2])
	for y in range(by - 382, by - 346):
		var a := float(y) * 0.22
		Px.rect(tb, 52 + roundi(sin(a) * 9.0), y, 2, 1, CERAMIC[4])
		Px.rect(tb, 52 + roundi(sin(a + PI) * 9.0), y, 2, 1, CERAMIC[2])
	B._box(tb, 48, by - 386, 8, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._box(tb, 48, by - 346, 8, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, tb)
	var deck := B._lay(im)
	Px.rect(deck, 16, by - 345, 72, 13, P.GRASS[2])
	Px.rect(deck, 16, by - 345, 72, 1, P.GRASS[1])
	B._box(deck, 16, by - 334, 72, 2, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, deck)
	var tank := B._lay(im)
	Px.shaded_ellipse(tank, 26.0, by - 350.0, 7.0, 4.0, CERAMIC, 1, 4)
	_face(tank, 19, by - 350, 14, 12, CERAMIC, 3)
	B._stamp(im, tank)
	_bush(im, 72, by - 335, 4)
	_bush(im, 80, by - 336, 3)
	var crops := [[P.LEAF, 0], [P.WHEAT, 1], [P.LEAF, 2], [P.PINE, 3]]
	var tw := B._lay(im)
	for f in 18:
		var yb := by - 44 - f * 16
		Px.rect(tw, 16, yb - 16, 72, 13, GLASS[0])
		Px.rect(tw, 16, yb - 16, 72, 1, GROW)
		for k in range(18, 86, 4):
			Px.put(tw, k, yb - 15, GROW)
		var kind: int = crops[f % 4][1]
		var ramp: Array = crops[f % 4][0]
		for x in range(18, 86, 3):
			var h := 3 + Px.hash3(x, f, seed) % 4
			match kind:
				0:
					Px.shaded_ellipse(tw, x + 1.0, yb - 5.0, 2.0, 2.0, ramp, 2, 4)
				1:
					Px.rect(tw, x, yb - 3 - h - 2, 1, h + 2, ramp[2])
					Px.rect(tw, x, yb - 4 - h - 2, 2, 2, ramp[3])
				2:
					Px.rect(tw, x, yb - 3 - h - 3, 1, h + 3, P.LEAF[2])
					Px.put(tw, x + 1, yb - 4 - h, P.LEAF[3])
					if (x / 3) % 2 == 0:
						Px.rect(tw, x + 1, yb - 3 - h / 2 - 2, 2, 2, P.BERRY[2])
				3:
					Px.rect(tw, x, yb - 3 - h, 2, h, ramp[3])
					Px.put(tw, x, yb - 3 - h, ramp[4])
					Px.put(tw, x + 1, yb - 3, P.ROOF[3])
		Px.rect(tw, 16, yb - 3, 72, 3, CERAMIC[3])
		Px.rect(tw, 16, yb - 3, 72, 1, CERAMIC[4])
		Px.rect(tw, 16, yb - 1, 72, 1, CERAMIC[1])
	for px: int in [16, 51, 86]:
		Px.rect(tw, px, by - 332, 2, 288, CERAMIC[3])
		Px.rect(tw, px, by - 332, 1, 288, CERAMIC[4])
	B._stamp(im, tw)
	for f in 18:
		var yb := by - 44 - f * 16
		for side in 2:
			if Px.hash3(f, side, seed + 9) % 3 != 0:
				var vx := 18 + side * 66 + Px.hash3(f, side, seed + 10) % 4
				var vl := 3 + Px.hash3(f, side, seed + 11) % 6
				Px.rect(im, vx, yb, 1, vl, P.LEAF[2])
				Px.put(im, vx + 1, yb + vl - 1, P.LEAF[3])
	var ptop := B._lay(im)
	Px.rect(ptop, 6, by - 44, 92, 8, P.GRASS[2])
	Px.rect(ptop, 6, by - 44, 92, 1, P.GRASS[1])
	B._stamp(im, ptop)
	for bx: int in [10, 92]:
		_bush(im, bx, by - 37, 4)
	var pod := B._lay(im)
	_face(pod, 6, by - 36, 92, 36, CERAMIC, 3)
	B._box(pod, 5, by - 3, 94, 3, CERAMIC[3], CERAMIC[2], CERAMIC[1])
	for i in 4:
		var ax := 10 + i * 22
		Px.rect(pod, ax, by - 26, 18, 23, CERAMIC[0])
	B._stamp(im, pod)
	for i in 4:
		var ax := 10 + i * 22
		Px.rect(im, ax + 1, by - 25, 16, 10, LIT)
		Px.rect(im, ax + 1, by - 25, 16, 1, LIT_HI)
		var aw := B._lay(im)
		var stripe: Array = P.CLOTH_RED if i % 2 == 0 else P.CLOTH_TEAL
		Px.poly(aw, B._pv([ax - 1, by - 30, ax + 19, by - 30, ax + 21, by - 24, ax - 3, by - 24]), P.CLOTH_CREAM[3])
		for k in range(ax, ax + 18, 6):
			Px.poly(aw, B._pv([k, by - 30, k + 3, by - 30, k + 3.5, by - 24, k - 0.5, by - 24]), stripe[2])
		B._stamp(im, aw)
		_veg_crate(im, ax + 2, by - 10, 14, 8, r, [P.BERRY[2], P.LEAF[3], P.WHEAT[3], P.ROOF[3]])
	return im

# --- Workshop L4: Factory (stage 4) ----------------------------------------------------------------------

## A brick works hall: arched multi-pane windows, a big braced sliding door under the recipe's sign (accent
## board with a cog), a three-row sawtooth roof with north-light glazing, a tall round chimney, barrels and
## crates outside.
static func _factory(seed: int, acc: Array, kind: String = "") -> Image:
	var r := Px.rng(seed, 501)
	var by := 156
	var im := _cv(by)
	var ch := B._lay(im)
	_face(ch, 78, by - 150, 11, 70, BRICK)
	for k in range(by - 146, by - 82, 5):
		Px.rect(ch, 79, k, 8, 1, BRICK[1])
	Px.rect(ch, 78, by - 142, 11, 3, BRICK[0])
	B._box(ch, 76, by - 153, 15, 4, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	B._stamp(im, ch)
	for k in 3:
		var row := 2 - k
		var yb := by - 50 - row * 16
		var x0 := 6 + row * 2
		var x1 := 98 - row * 2
		var gl := B._lay(im)
		Px.rect(gl, x0 + 2, yb - 16, x1 - x0 - 4, 6, GLASS[3])
		Px.rect(gl, x0 + 2, yb - 16, x1 - x0 - 4, 1, GLASS[4])
		for gx in range(x0 + 2, x1 - 2, 6):
			Px.rect(gl, gx, yb - 16, 1, 6, P.METAL[1])
			if _lit(seed, 502, gx, row, 30):
				Px.rect(gl, gx + 1, yb - 15, 5, 5, LIT)
		B._stamp(im, gl)
		var sl := B._lay(im)
		B._shingles(sl, B._pv([x0, yb, x1, yb, x1 - 2, yb - 10, x0 + 2, yb - 10]), SLATE, 2, 4, 6, seed + row)
		B._stamp(im, sl)
	var wall := B._lay(im)
	B._masonry(wall, 8, by - 50, 88, 48, r, 4, BRICK)
	for qx: int in [8, 30, 64, 92]:
		_face(wall, qx, by - 50, 4, 48, BRICK, 3)
	B._box(wall, 7, by - 3, 90, 3, CONCRETE[3], CONCRETE[2], CONCRETE[1])
	B._box(wall, 6, by - 52, 92, 3, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	B._stamp(im, wall)
	for wx: int in [14, 69, 80]:
		var ww := 9
		Px.ellipse(im, wx + ww / 2.0, by - 38.0, ww / 2.0 + 1.0, 4.5, CONCRETE[3])
		Px.rect(im, wx - 1, by - 38, ww + 2, 27, P.INK_SOFT)
		var lit := _lit(seed, 503, wx, 0, 50)
		Px.rect(im, wx, by - 37, ww, 25, LIT if lit else GLASS[1])
		Px.ellipse(im, wx + ww / 2.0, by - 37.0, ww / 2.0, 3.5, LIT if lit else GLASS[1])
		for gy in range(by - 34, by - 12, 5):
			Px.rect(im, wx, gy, ww, 1, P.INK_SOFT)
		Px.rect(im, wx + ww / 2, by - 40, 1, 28, P.INK_SOFT)
		if not lit:
			Px.put(im, wx, by - 37, GLASS[4])
			Px.put(im, wx + 1, by - 37, GLASS[3])
		_sill(im, wx - 1, by - 11, ww + 2, CONCRETE)
	var sg := B._lay(im)
	B._box(sg, 36, by - 49, 26, 9, acc[3], acc[2], acc[1])
	B._stamp(im, sg)
	Px.ellipse(im, 49.0, by - 45.0, 3.5, 3.5, P.INK_SOFT)
	Px.ellipse(im, 49.0, by - 45.0, 1.5, 1.5, acc[3])
	for a in range(0, 360, 45):
		var t := deg_to_rad(float(a))
		Px.put(im, 49 + roundi(cos(t) * 4.5), by - 45 + roundi(sin(t) * 4.5), P.INK_SOFT)
	var door := B._lay(im)
	Px.rect(door, 36, by - 38, 26, 35, P.METAL[1])
	for k in range(37, 61, 5):
		Px.rect(door, k, by - 37, 1, 33, P.METAL[0])
	Px.rect(door, 36, by - 38, 26, 1, P.METAL[3])
	Px.line(door, 37, by - 5, 60, by - 36, P.METAL[2], 2)
	Px.line(door, 37, by - 36, 60, by - 5, P.METAL[2], 2)
	B._stamp(im, door)
	Px.rect(im, 34, by - 40, 30, 1, P.METAL[0])
	if WORKS_GOODS.has(kind):                    # the kind's plant on the front roof, its goods either side of the door
		works_sig(im, kind, 26, by - 58, 54, 4, acc)
		for gx: int in [12, 74]:
			var g := B._lay(im)
			works_goods(g, kind, gx, by - 1, acc)
			B._stamp(im, g)
		return im
	var props := B._lay(im)
	B._barrel(props, 13, by - 12, 8, 12)
	B._barrel(props, 21, by - 11, 8, 11)
	B._stamp(im, props)
	var cr := B._lay(im)
	B._crate_box(cr, 72, by - 10, 11, 10, 3, r)
	B._crate_box(cr, 83, by - 9, 10, 9, 3, r)
	B._crate_box(cr, 77, by - 19, 10, 9, 3, r)
	B._stamp(im, cr)
	return im

# --- Workshop L7: Fabricator (stage 8) --------------------------------------------------------------

## A white automated plant: a long window onto orange robot arms over a conveyor, a light strip, a hazard-
## striped shutter, an accent stripe, solar panels and a silo on the roof deck, a control tower with a glass
## cab, dish and beacon, and a cargo drone carrying a crate.
static func _autoplant(seed: int, acc: Array, kind: String = "") -> Image:
	var by := 216
	var im := _cv(by)
	var deck := B._lay(im)
	_deck(deck, 8, by - 82, 88, 26, CERAMIC, CERAMIC, seed + 5)
	B._stamp(im, deck)
	for row in 2:
		var sy := by - 77 + row * 9
		var sp := B._lay(im)
		Px.rect(sp, 38, sy, 30, 7, SOLAR[1])
		for k in range(38, 68, 5):
			Px.rect(sp, k, sy, 1, 7, SOLAR[0])
		Px.rect(sp, 38, sy + 3, 30, 1, SOLAR[0])
		Px.rect(sp, 38, sy, 30, 1, SOLAR[2])
		B._stamp(im, sp)
	var own := WORKS_GOODS.has(kind)             # a works kind: its own plant stands on the deck where the silo was
	var silo := B._lay(im)
	Px.shaded_ellipse(silo, 21.0, by - 112.0, 11.0, 6.0, P.METAL, 1, 4)
	for x in range(10, 32):
		var f := float(x - 10) / 22.0
		var c: Color = P.METAL[3] if f < 0.3 else (P.METAL[2] if f < 0.75 else P.METAL[1])
		Px.rect(silo, x, by - 112, 1, 46, c)
	for k in range(by - 104, by - 68, 12):
		Px.rect(silo, 10, k, 22, 1, P.METAL[0])
	if not own:
		B._stamp(im, silo)
	var tower := B._lay(im)
	_face(tower, 70, by - 172, 20, 108, CERAMIC, 3)
	for k in range(by - 164, by - 70, 10):
		Px.rect(tower, 73, k, 5, 4, SCIFI[1])
		Px.rect(tower, 82, k, 5, 4, SCIFI[1])
	B._stamp(im, tower)
	_neon(im, 79, by - 170, 2)
	Px.rect(im, 79, by - 170, 1, 104, NEON[1])
	var cab := B._lay(im)
	Px.rect(cab, 62, by - 196, 36, 24, SCIFI[2])
	for k in range(62, 98, 6):
		Px.rect(cab, k, by - 196, 1, 24, CERAMIC[3])
	for y in range(by - 195, by - 172):
		for x in range(63, 97):
			if posmod(2 * x + y, 60) < 8 and x % 6 != 2:
				cab.set_pixel(x, y, SCIFI[4])
	Px.rect(cab, 64, by - 184, 6, 5, LIT)
	Px.rect(cab, 82, by - 186, 10, 6, LIT)
	B._box(cab, 60, by - 200, 40, 4, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._box(cab, 62, by - 172, 36, 3, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._stamp(im, cab)
	_neon(im, 63, by - 169, 34)
	var dish := B._lay(im)
	Px.rect(dish, 70, by - 206, 2, 6, P.METAL[1])
	Px.shaded_ellipse(dish, 71.0, by - 208.0, 5.0, 3.0, P.METAL, 1, 4)
	Px.rect(dish, 90, by - 212, 1, 12, P.METAL[1])
	B._stamp(im, dish)
	Px.rect(im, 89, by - 214, 3, 2, BEACON)
	var hall := B._lay(im)
	_face(hall, 8, by - 56, 88, 54, CERAMIC, 3)
	for k in range(by - 48, by - 4, 8):
		Px.rect(hall, 9, k, 85, 1, CERAMIC[2])
	Px.rect(hall, 8, by - 56, 88, 3, acc[2])
	Px.rect(hall, 8, by - 56, 88, 1, acc[3])
	B._box(hall, 7, by - 3, 90, 3, CERAMIC[2], CERAMIC[1], CERAMIC[0])
	B._stamp(im, hall)
	Px.rect(im, 13, by - 45, 59, 27, P.INK_SOFT)
	Px.rect(im, 14, by - 44, 57, 25, SCIFI[0])
	Px.rect(im, 14, by - 44, 57, 1, LIT)
	for ax: int in [26, 56]:
		Px.rect(im, ax - 3, by - 26, 7, 4, P.METAL[1])
		Px.line(im, ax, by - 26, ax + 4, by - 38, P.ROOF[3], 2)
		Px.line(im, ax + 4, by - 38, ax + 11, by - 33, P.ROOF[3], 2)
		Px.rect(im, ax + 4, by - 39, 2, 2, P.ROOF[1])
		Px.rect(im, ax + 11, by - 33, 3, 2, P.METAL[3])
	Px.rect(im, 14, by - 22, 57, 3, P.METAL[1])
	for k in range(15, 71, 3):
		Px.put(im, k, by - 21, P.METAL[3])
	for cxp: int in [20, 40, 64]:
		Px.rect(im, cxp, by - 25, 5, 3, acc[2])
		Px.rect(im, cxp, by - 25, 5, 1, acc[3])
	for y in range(by - 44, by - 19):
		for x in range(14, 71):
			if posmod(2 * x + y, 64) < 4:
				im.set_pixel(x, y, SCIFI[3])
	for mx: int in [33, 52]:
		Px.rect(im, mx, by - 44, 1, 25, CERAMIC[2])
	_neon(im, 14, by - 17, 57)
	var sh := B._lay(im)
	Px.rect(sh, 76, by - 41, 17, 4, P.WHEAT[3])
	for k in range(76, 93, 4):
		Px.line(sh, k, by - 38, k + 2, by - 41, P.INK_SOFT, 2)
	Px.rect(sh, 77, by - 37, 15, 34, P.METAL[2])
	for k in range(by - 36, by - 3, 3):
		Px.rect(sh, 77, k, 15, 1, P.METAL[1])
	B._stamp(im, sh)
	if own:
		works_sig(im, kind, 22, by - 64, 56, 7, acc)
		for gx: int in [3, 58]:
			var g := B._lay(im)
			works_goods(g, kind, gx, by - 1, acc)
			B._stamp(im, g)
	_drone(im, 42 if not own else 48, by - 112, acc)
	return im

# --- Storage L4: Distribution centre (stage 4) -----------------------------------------------------------------

## A barrel-vault goods shed: corrugated metal vault, brick gable with a lunette window, a closed and an open
## roll-up door on a loading dock with yellow bumpers, and two stacked shipping containers.
static func _depot(seed: int) -> Image:
	var r := Px.rng(seed, 601)
	var by := 100
	var im := _cv(by)
	var vault := B._lay(im)
	B._rrect(vault, 8, by - 94, 88, 40, 8.0, P.METAL[2])
	for x in range(8, 96):
		var f := float(x - 8) / 88.0
		var t := 3 if f < 0.28 else (2 if f < 0.72 else 1)
		if x % 3 == 0:
			t -= 1
		for y in range(by - 94, by - 54):
			if vault.get_pixel(x, y).a > 0.5:
				vault.set_pixel(x, y, P.METAL[t])
	Px.rect(vault, 8, by - 82, 88, 1, P.METAL[0])
	Px.rect(vault, 8, by - 68, 88, 1, P.METAL[0])
	B._stamp(im, vault)
	var gable := B._lay(im)
	B._masonry(gable, 8, by - 70, 88, 64, r, 4, BRICK)
	for y in range(by - 70, by - 44):
		for x in range(8, 96):
			var nx := (x + 0.5 - 52.0) / 44.0
			var ny := (y + 0.5 - (by - 44.0)) / 26.0
			if nx * nx + ny * ny > 1.0:
				gable.set_pixel(x, y, Color(0, 0, 0, 0))
	B._stamp(im, gable)
	var ring := B._lay(im)
	Px.ellipse(ring, 52.0, by - 46.0, 22.0, 16.0, CONCRETE[3])
	Px.ellipse(ring, 52.0, by - 46.0, 19.0, 13.0, GLASS[1])
	ring.fill_rect(Rect2i(28, by - 46, 48, 18), Color(0, 0, 0, 0))
	B._stamp(im, ring)
	for a in range(200, 341, 28):
		var t := deg_to_rad(float(a))
		Px.line(im, 52, by - 47, 52 + roundi(cos(t) * 19.0), by - 47 + roundi(sin(t) * 13.0), CONCRETE[3])
	for y in range(by - 58, by - 47):
		for x in range(36, 70):
			if im.get_pixel(x, y) == GLASS[1] and _lit(seed, 602, x / 6, 0, 50):
				im.set_pixel(x, y, LIT)
	Px.rect(im, 31, by - 47, 42, 2, CONCRETE[4])
	for dx: int in [36, 66]:
		Px.rect(im, dx - 1, by - 37, 28, 31, P.INK_SOFT)
	for k in range(by - 36, by - 7, 2):
		Px.rect(im, 36, k, 26, 1, P.METAL[2] if k % 4 == 0 else P.METAL[3])
	Px.rect(im, 36, by - 9, 26, 2, P.METAL[1])
	Px.rect(im, 66, by - 36, 26, 29, P.WOOD[0])
	Px.rect(im, 66, by - 36, 26, 4, P.METAL[2])
	var inside := B._lay(im)
	B._crate_box(inside, 68, by - 20, 11, 11, 3, r)
	B._crate_box(inside, 80, by - 17, 10, 8, 3, r)
	B._sack(inside, 84.0, by - 17.0, 7.0, 9.0)
	B._stamp(im, inside)
	var dock := B._lay(im)
	B._box(dock, 34, by - 7, 62, 7, CONCRETE[4], CONCRETE[3], CONCRETE[1])
	for bx: int in [40, 56, 72, 88]:
		Px.rect(dock, bx, by - 5, 4, 3, P.WHEAT[3])
		Px.rect(dock, bx, by - 3, 4, 1, P.WHEAT[1])
	B._stamp(im, dock)
	for row in 2:
		var cy := by - 13 - row * 12
		var ramp: Array = P.CLOTH_RED if row == 0 else P.CLOTH_TEAL
		var c := B._lay(im)
		Px.rect(c, 4, cy, 30, 12, ramp[2])
		for k in range(5, 33, 2):
			Px.rect(c, k, cy + 1, 1, 10, ramp[1])
		Px.rect(c, 4, cy, 30, 1, ramp[3])
		Px.rect(c, 4, cy, 2, 12, ramp[3])
		Px.rect(c, 31, cy + 1, 2, 10, P.METAL[1])
		B._stamp(im, c)
	return im

# --- Storage L7: Megahub (stage 8) -----------------------------------------------------------------

## An automated high-bay store: a ceramic frame around a glass front onto racks of coloured crates, a
## glowing lift rail with its car, drone ports, a landing pad roof with a parked and a hovering drone,
## and loading bays with light frames and a self-driving truck.
static func _hub(seed: int, acc: Array) -> Image:
	var by := 276
	var im := _cv(by)
	var pad := B._lay(im)
	_deck(pad, 12, by - 258, 80, 26, CERAMIC, CERAMIC, seed + 7)
	B._stamp(im, pad)
	for a in range(0, 360, 10):
		var t := deg_to_rad(float(a))
		Px.put(im, 52 + roundi(cos(t) * 16.0), by - 245 + roundi(sin(t) * 7.0), P.WHEAT[3])
	Px.rect(im, 14, by - 257, 2, 2, BEACON)
	Px.rect(im, 88, by - 257, 2, 2, BEACON)
	_drone(im, 52, by - 248, [])
	_drone(im, 30, by - 266, P.CLOTH_RED)
	var fr := B._lay(im)
	_face(fr, 12, by - 232, 80, 202, CERAMIC, 3)
	Px.rect(fr, 16, by - 226, 72, 192, P.METAL[3])        # a bright rack hall (L7 solarpunk, never a dark tower)
	B._stamp(im, fr)
	var colors := [P.PLANK[2], P.CLOTH_RED[2], P.CLOTH_TEAL[2], P.WHEAT[2], P.CANVAS[2], P.BERRY[2]]
	for row in range(0, 19):
		var ry := by - 226 + row * 10
		Px.rect(im, 16, ry + 9, 72, 1, P.METAL[2])
		for col in 6:
			var rx := 16 + col * 12
			Px.rect(im, rx, ry, 1, 10, P.METAL[2])
			var hv := Px.hash3(row, col, seed + 61)
			if hv % 5 == 0:
				continue
			var bw := 4 + hv % 5
			var bh := 4 + (hv >> 4) % 4
			var c: Color = colors[(hv >> 8) % colors.size()]
			Px.rect(im, rx + 2, ry + 9 - bh, bw, bh, c)
			Px.rect(im, rx + 2, ry + 9 - bh, bw, 1, c.lightened(0.25))
			if (hv >> 12) % 3 == 0 and bw < 7:
				Px.rect(im, rx + 3 + bw, ry + 6, 3, 3, colors[(hv >> 14) % colors.size()])
	Px.rect(im, 51, by - 226, 3, 192, NEON[0])
	Px.rect(im, 52, by - 226, 1, 192, NEON[1])
	var lift := B._lay(im)
	B._box(lift, 46, by - 152, 13, 9, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	B._box(lift, 48, by - 157, 9, 5, acc[3], acc[2], acc[1])
	B._stamp(im, lift)
	for y in range(by - 226, by - 34):
		for x in range(16, 88):
			var u := posmod(2 * x + y, 140)
			if u < 16:
				var o := im.get_pixel(x, y)
				im.set_pixel(x, y, o.lerp(SCIFI[4], 0.35))
			elif u < 19:
				var o2 := im.get_pixel(x, y)
				im.set_pixel(x, y, o2.lerp(SCIFI[5], 0.6))
	for row in range(0, 19):                # a strip lamp over every rack bay: the hall glows at night
		var ly := by - 225 + row * 10
		for col in 6:
			var lx := 16 + col * 12 + 6
			if lx + 3 > 44 and lx < 61 and ly > by - 159 and ly < by - 142:
				continue                       # behind the lift car
			Px.rect(im, lx, ly, 4, 1, LIT_HI if Px.hash3(row, col, seed + 67) % 3 == 0 else LIT)
	for p: Vector2i in [Vector2i(14, by - 190), Vector2i(90, by - 120), Vector2i(14, by - 80)]:
		var port := B._lay(im)
		Px.ellipse(port, float(p.x), float(p.y), 6.0, 6.0, CERAMIC[3])
		Px.ellipse(port, float(p.x), float(p.y), 3.5, 3.5, SCIFI[0])
		B._stamp(im, port)
		for a in range(0, 360, 30):
			var t := deg_to_rad(float(a))
			Px.put(im, p.x + roundi(cos(t) * 4.5), p.y + roundi(sin(t) * 4.5), NEON[1])
	var base := B._lay(im)
	_face(base, 6, by - 32, 92, 30, CERAMIC, 3)
	B._box(base, 5, by - 3, 94, 3, CERAMIC[2], CERAMIC[1], CERAMIC[0])
	for bx: int in [12, 40, 68]:
		Px.rect(base, bx, by - 26, 24, 23, SCIFI[0])
	B._stamp(im, base)
	for bx: int in [12, 40, 68]:
		_neon(im, bx, by - 27, 24)
		Px.rect(im, bx, by - 26, 1, 23, NEON[0])
		Px.rect(im, bx + 23, by - 26, 1, 23, NEON[0])
		Px.rect(im, bx + 2, by - 10, 8, 7, P.PLANK[2])
		Px.rect(im, bx + 12, by - 8, 6, 5, P.CLOTH_TEAL[2])
	var truck := B._lay(im)
	B._box(truck, 66, by - 15, 20, 12, acc[3], acc[2], acc[1])
	B._box(truck, 86, by - 12, 9, 9, CERAMIC[4], CERAMIC[3], CERAMIC[1])
	Px.rect(truck, 88, by - 11, 5, 3, SCIFI[3])
	Px.ellipse(truck, 71.0, by - 2.0, 2.5, 2.5, P.INK_SOFT)
	Px.ellipse(truck, 89.0, by - 2.0, 2.5, 2.5, P.INK_SOFT)
	B._stamp(im, truck)
	Px.rect(im, 67, by - 4, 18, 1, NEON[1])
	return im

# --- Works identity (v0.2.4 LV-E2) -------------------------------------------------------------------------
## Each works kind reads apart at every level, at 1x zoom, by two things drawn into its sprite: a signature
## piece of plant with its own silhouette (works_sig) and the goods it makes stacked in the yard (works_goods).
## Both are plain pixels baked into the lazily drawn level sprite: no per-frame cost.

## Wall material of a works signature by level: stone, brick, concrete, steel, ceramic.
static func works_mat(l: int) -> Array:
	if l <= 2:
		return P.STONE
	if l <= 4:
		return BRICK
	if l == 5:
		return CONCRETE
	return P.METAL if l == 6 else CERAMIC

## One row of a round body, shaded by column: lit left quarter, mid, dark right third.
static func _row(im: Image, x: int, y: int, w: int, ramp: Array) -> void:
	for i in w:
		var f := float(i) / float(maxi(1, w - 1))
		Px.put(im, x + i, y, ramp[3] if f < 0.25 else (ramp[2] if f < 0.7 else ramp[1]))

## An upright cylinder (x, y = top-left), shaded by column.
static func _cyl(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	for yy in range(y, y + h):
		_row(im, x, yy, w, ramp)
	if w >= 6:
		Px.rect(im, x + 1, y, 1, h, ramp[mini(4, ramp.size() - 1)])

## A round body whose width runs from w_top (row y0) to w_bot (row y1 - 1), centred on cx.
static func _taper(im: Image, cx: int, y0: int, y1: int, w_top: float, w_bot: float, ramp: Array) -> void:
	var n := maxi(1, y1 - y0 - 1)
	for y in range(y0, y1):
		var w := roundi(lerpf(w_top, w_bot, float(y - y0) / float(n)))
		_row(im, cx - w / 2, y, w, ramp)

## The upper half of a dome (rx wide each side, ry tall) standing on row `foot`.
static func _hump(im: Image, cx: int, foot: int, rx: float, ry: int, ramp: Array) -> void:
	for y in range(foot - ry, foot):
		var dy := float(foot - y) / float(ry)
		var w := roundi(2.0 * rx * sqrt(maxf(0.0, 1.0 - dy * dy)))
		if w > 0:
			_row(im, cx - w / 2, y, w, ramp)

## An arched fire mouth (w x h) on row `foot`: dark rim, glowing (KEYED) inside, a hot core.
static func _mouth(im: Image, cx: int, foot: int, w: int, h: int) -> void:
	Px.rect(im, cx - w / 2 - 1, foot - h + 1, w + 2, h - 1, P.INK_SOFT)
	Px.ellipse(im, float(cx) - 0.5 + float(w % 2) * 0.5, float(foot - h + 2), w / 2.0 + 1.0, 2.5, P.INK_SOFT)
	Px.rect(im, cx - w / 2, foot - h + 2, w, h - 2, LIT)
	Px.ellipse(im, float(cx) - 0.5 + float(w % 2) * 0.5, float(foot - h + 2), w / 2.0, 1.5, LIT)
	Px.rect(im, cx - w / 2 + 1, foot - h / 2, maxi(1, w - 2), h / 2 - 1, LIT_HI)

## Two legs and a cross brace from row y down to `foot`, x0 / x1 = the legs' left columns.
static func _legs(im: Image, x0: int, x1: int, y: int, foot: int, ramp: Array) -> void:
	B._post(im, x0, y, 2, foot - y, ramp)
	B._post(im, x1, y, 2, foot - y, ramp)
	Px.line(im, x0 + 1, foot - 2, x1, y + 2, ramp[1])

## A works kind's signature plant, standing on row `foot` centred on cx, h tall, about 22 px wide (l = level, for
## the wall material). Anything not listed draws nothing.
static func works_sig(im: Image, kind: String, cx: int, foot: int, h: int, l: int, acc: Array) -> void:
	var m := works_mat(l)
	var t := foot - h
	var s := B._lay(im)
	match kind:
		"sawmill":                                    # a dust cyclone on legs, its duct running back to the saw hall
			var mt := P.METAL
			var cb := t + 3 + h * 3 / 10              # cylinder bottom
			var kb := t + h * 6 / 10                  # cone bottom
			_legs(s, cx - 7, cx + 5, kb - 2, foot, P.WOOD if l <= 3 else mt)
			Px.line(s, cx - 8, t + 6, cx - 17, t + 15, mt[1], 3)
			Px.line(s, cx - 8, t + 5, cx - 17, t + 14, mt[3])
			_cyl(s, cx - 7, t + 3, 14, cb - t - 3, mt)
			for k in range(t + 7, cb, 5):
				Px.rect(s, cx - 7, k, 14, 1, mt[1])
			_taper(s, cx, cb, kb, 14, 4, mt)
			Px.rect(s, cx - 2, kb, 4, 3, mt[1])
			B._box(s, cx - 8, t, 16, 4, mt[4], mt[3], mt[1])
			Px.rect(s, cx - 2, t - 4, 4, 4, mt[2])
		"mill":                                       # a grain elevator: tall bin, head house, spout to the hall
			var bt := t + 10
			if l <= 3:
				B._box(s, cx - 7, bt, 14, foot - bt, P.PLANK[3], P.PLANK[2], P.PLANK[1])
				for yy in range(bt + 3, foot - 1, 3):
					Px.rect(s, cx - 6, yy, 12, 1, P.PLANK[1])
			else:
				_cyl(s, cx - 9, bt, 9, foot - bt, m)
				_cyl(s, cx, bt, 9, foot - bt, m)
			Px.rect(s, cx - 7, bt + 6, 14, 3, acc[2])
			Px.rect(s, cx - 7, bt + 6, 14, 1, acc[3])
			B._box(s, cx - 5, t + 2, 10, 9, m[3], m[2], m[1])
			Px.poly(s, B._pv([cx - 7, t + 3, cx + 7, t + 3, cx, t - 3]), P.ROOF[2] if l <= 4 else m[3])
			Px.line(s, cx - 7, t + 3, cx, t - 3, P.ROOF[3] if l <= 4 else m[4])
			Px.rect(s, cx - 2, t + 5, 3, 3, LIT)
			Px.line(s, cx - 6, t + 9, cx - 19, t + 24, P.METAL[2], 2)
		"bakery":                                     # a domed bread oven, its tall chimney and a loaf sign
			_cyl(s, cx + 3, t + 4, 6, h - 10, BRICK)
			B._box(s, cx + 2, t, 8, 4, CONCRETE[4], CONCRETE[3], CONCRETE[1])
			_hump(s, cx - 3, foot, 11.0, mini(18, h / 2), BRICK)
			for yy in range(foot - mini(18, h / 2) + 3, foot - 1, 4):
				for xx in range(cx - 13, cx + 8, 3):
					if s.get_pixel(xx, yy).a > 0.5:
						Px.put(s, xx, yy, BRICK[1])
			_mouth(s, cx - 3, foot, 8, 8)
			Px.rect(s, cx - 10, t + 12, 14, 1, P.METAL[1])
			Px.rect(s, cx - 8, t + 13, 1, 3, P.METAL[1])
			B._loaf(s, cx - 7.0, t + 19.0, 7.0, 4.0)
		"weaver":                                     # a tenter frame drying long dyed cloths
			var fr: Array = P.WOOD if l <= 4 else P.METAL
			B._post(s, cx - 11, t, 2, h, fr)
			B._post(s, cx + 9, t, 2, h, fr)
			B._box(s, cx - 12, t, 24, 3, fr[4] if fr.size() > 4 else fr[3], fr[3], fr[1])
			var cols: Array = [acc, P.CLOTH_RED, P.WHEAT]
			for k in 3:
				var c: Array = cols[k]
				var sx := cx - 8 + k * 6
				var ln := h * (52 + k * 12) / 100
				Px.rect(s, sx, t + 3, 5, ln, c[2])
				Px.rect(s, sx, t + 3, 1, ln, c[3])
				Px.rect(s, sx + 4, t + 3, 1, ln, c[1])
				Px.put(s, sx + 1, t + 3 + ln, c[2])
				Px.put(s, sx + 3, t + 3 + ln, c[1])
		"mason":                                      # a derrick swinging a dressed block over the yard
			B._post(s, cx + 5, t, 3, h, P.WOOD)
			Px.line(s, cx + 6, t, cx + 11, foot - 1, P.ROPE[1])
			Px.line(s, cx + 6, foot - 8, cx - 12, t + 6, P.WOOD[2], 2)
			Px.line(s, cx + 6, t + 1, cx - 12, t + 6, P.ROPE[1])
			Px.rect(s, cx - 12, t + 7, 1, h * 4 / 10, P.ROPE[1])
			B._box(s, cx - 16, t + 7 + h * 4 / 10, 9, 7, P.STONE[4], P.STONE[3], P.STONE[1])
			B._box(s, cx - 3, foot - 8, 10, 8, P.STONE[4], P.STONE[3], P.STONE[1])
			B._box(s, cx - 1, foot - 14, 7, 6, P.STONE[4], P.STONE[3], P.STONE[2])
		"smelter":                                    # a squat bloomery furnace with a stack and a glowing mouth
			var fh := h * 55 / 100
			_cyl(s, cx - 3, t + 2, 6, h - fh, m)
			B._box(s, cx - 4, t, 8, 3, m[4], m[3], m[1])
			_taper(s, cx, foot - fh, foot, 12, 22, m)
			for k in range(foot - fh + 4, foot - 1, 5):
				var hw := roundi(lerpf(12.0, 22.0, float(k - (foot - fh)) / float(fh))) / 2
				Px.rect(s, cx - hw, k, hw * 2, 1, m[1])
			B._box(s, cx - 7, foot - fh - 2, 14, 3, P.METAL[3], P.METAL[2], P.METAL[1])
			_mouth(s, cx, foot, 7, 8)
		"machine_shop":                               # a yellow gantry crane lifting a gear over a lathe
			var y: Array = P.WHEAT
			B._post(s, cx - 11, t + 4, 3, h - 4, y)
			B._post(s, cx + 8, t + 4, 3, h - 4, y)
			B._box(s, cx - 12, t, 24, 5, y[3], y[2], y[1])
			for k in range(cx - 11, cx + 11, 4):
				Px.line(s, k, t + 3, k + 2, t + 1, P.INK_SOFT)
			B._box(s, cx - 3, t + 5, 6, 3, P.METAL[3], P.METAL[2], P.METAL[1])
			var gy := t + 8 + h / 3
			Px.rect(s, cx, t + 8, 1, gy - t - 12, P.METAL[1])
			for a in 8:
				var ang := float(a) * TAU / 8.0
				Px.rect(s, cx - 1 + roundi(cos(ang) * 5.0), gy - 1 + roundi(sin(ang) * 5.0), 2, 2, P.METAL[2])
			Px.ellipse(s, float(cx), float(gy), 4.0, 4.0, P.METAL[3])
			Px.ellipse(s, float(cx), float(gy), 1.5, 1.5, P.METAL[0])
			B._box(s, cx - 8, foot - 8, 16, 8, P.METAL[3], P.METAL[2], P.METAL[1])
			Px.rect(s, cx - 6, foot - 6, 12, 2, acc[2])
		"kiln":                                       # a bottle kiln: a broad round base, a curving neck, a glowing door
			var km: Array = BRICK if l <= 4 else m
			var nb := t + h * 25 / 100
			var sb := t + h * 55 / 100
			_taper(s, cx, t + 3, nb, 8, 9, km)
			_taper(s, cx, nb, sb - 4, 9, 18, km)
			_taper(s, cx, sb - 4, sb, 18, 21, km)
			_cyl(s, cx - 10, sb, 21, foot - sb, km)
			B._box(s, cx - 5, t, 10, 3, km[4], km[3], km[1])
			for k in range(sb + 4, foot - 2, 6):
				Px.rect(s, cx - 10, k, 21, 1, km[1])
			Px.rect(s, cx - 10, sb, 21, 1, P.METAL[1])
			_mouth(s, cx, foot, 7, 9)
		"cement_works":                               # twin hopper silos on legs, a conveyor up to their tops
			var sh := h * 55 / 100
			Px.line(s, cx + 12, foot - 2, cx + 3, t + 5, P.METAL[1], 2)
			Px.line(s, cx + 12, foot - 3, cx + 3, t + 4, P.METAL[3])
			for k in 2:
				var sx := cx - 11 + k * 11
				var cb := t + 4 + sh
				Px.rect(s, sx + 1, cb + 5, 1, foot - cb - 5, P.METAL[1])
				Px.rect(s, sx + 7, cb + 5, 1, foot - cb - 5, P.METAL[1])
				Px.line(s, sx + 1, foot - 2, sx + 7, cb + 6, P.METAL[1])
				_cyl(s, sx, t + 4, 9, sh, CONCRETE)
				_hump(s, sx + 4, t + 5, 4.5, 3, CONCRETE)
				_taper(s, sx + 4, cb, cb + 7, 9, 3, CONCRETE)
				Px.rect(s, sx, t + 10, 9, 1, CONCRETE[1])
			Px.rect(s, cx - 12, t + 4, 23, 1, P.METAL[1])
			Px.rect(s, cx - 11, t + 14, 20, 2, acc[2])
		"glassworks":                                 # a tall brick glass cone, glowing at its crown and door
			var gm: Array = BRICK if l <= 4 else m
			_taper(s, cx, t + 3, foot, 8, 23, gm)
			for k in range(t + 10, foot - 2, 7):
				var hw := roundi(lerpf(8.0, 23.0, float(k - t - 3) / float(h - 3))) / 2
				Px.rect(s, cx - hw, k, hw * 2, 1, gm[1])
			var gy := t + h * 3 / 5                   # a glass-green band and crown: apart from the kiln's brick bottle
			var ghw := roundi(lerpf(8.0, 23.0, float(gy - t - 3) / float(h - 3))) / 2
			Px.rect(s, cx - ghw, gy, ghw * 2, 2, GLASS[3])
			Px.rect(s, cx - ghw, gy, maxi(1, ghw / 2), 2, GLASS[4])
			B._box(s, cx - 5, t, 10, 3, GLASS[4], GLASS[3], GLASS[1])
			Px.rect(s, cx - 3, t, 6, 1, LIT_HI)
			Px.rect(s, cx - 2, t + h / 3, 4, 5, P.INK_SOFT)
			Px.rect(s, cx - 1, t + h / 3 + 1, 2, 3, LIT)
			_mouth(s, cx, foot, 7, 11)
		"steel_mill":                                 # a blast furnace: shaft, downcomer to its hot-blast stove, skip hoist
			Px.line(s, cx + 12, foot - 1, cx + 4, t + 10, P.METAL[1], 2)
			_cyl(s, cx - 14, t + 16, 8, foot - t - 16, m)
			_hump(s, cx - 10, t + 16, 4.0, 4, m)
			_taper(s, cx + 2, t + 4, t + 10, 5, 10, P.METAL)
			_cyl(s, cx - 3, t + 10, 10, foot - t - 22, P.METAL)
			_taper(s, cx + 2, foot - 12, foot, 10, 15, P.METAL)
			for k in range(t + 14, foot - 12, 6):
				Px.rect(s, cx - 3, k, 10, 1, P.METAL[1])
			Px.line(s, cx + 1, t + 5, cx - 10, t + 9, P.METAL[2], 2)
			Px.rect(s, cx - 11, t + 9, 2, 8, P.METAL[2])
			Px.rect(s, cx - 4, t + 18, 12, 2, acc[2])
			_mouth(s, cx + 2, foot, 5, 6)
		"electronics_plant":                          # a lattice mast with a dish and a beacon, a chiller box at its foot
			var bm: Array = CERAMIC if l >= 7 else P.METAL
			var mb := foot - 12
			Px.rect(s, cx - 3, t + 2, 1, mb - t - 2, P.METAL[1])
			Px.rect(s, cx + 3, t + 2, 1, mb - t - 2, P.METAL[1])
			for y in range(t + 2, mb - 5, 6):
				Px.line(s, cx - 3, y, cx + 3, y + 6, P.METAL[2])
				Px.line(s, cx + 3, y, cx - 3, y + 6, P.METAL[2])
			Px.shaded_ellipse(s, float(cx - 7), float(t + h / 3), 5.0, 5.0, P.METAL, 1, 4)
			Px.line(s, cx - 7, t + h / 3, cx - 3, t + h / 3 - 2, P.METAL[1])
			B._box(s, cx - 11, mb, 22, 12, bm[3], bm[2], bm[1])
			for fx: int in [cx - 6, cx + 5]:
				Px.ellipse(s, float(fx), float(mb + 5), 3.5, 3.0, P.METAL[0])
				Px.line(s, fx - 2, mb + 5, fx + 2, mb + 5, P.METAL[2])
			Px.rect(s, cx - 11, mb + 9, 22, 2, acc[2])
			Px.rect(s, cx - 1, t, 3, 2, BEACON)
		"alloy_foundry":                              # an induction vessel: brass coils round a ribbed pot, its crucible glowing
			var pm: Array = m if l >= 5 else CONCRETE
			B._box(s, cx - 11, foot - 6, 22, 6, pm[3], pm[2], pm[1])
			_cyl(s, cx - 8, t + 7, 16, foot - 6 - t - 7, SCIFI)
			for y in range(t + 11, foot - 8, 5):
				Px.rect(s, cx - 9, y, 18, 2, P.BRASS[3])
				Px.rect(s, cx - 9, y + 1, 18, 1, P.BRASS[1])
			Px.ellipse(s, float(cx), float(t + 7), 8.0, 3.0, SCIFI[1])
			Px.ellipse(s, float(cx), float(t + 7), 5.0, 1.8, GROW)
			Px.line(s, cx + 8, t + 13, cx + 12, foot - 6, P.METAL[1], 2)
			Px.line(s, cx - 3, t + 4, cx - 7, t - 2, P.METAL[2], 2)
			Px.line(s, cx - 7, t - 2, cx - 12, t - 2, P.METAL[2], 2)
	B._stamp(im, s)

const WORKS_GOODS := ["sawmill", "mill", "bakery", "weaver", "mason", "smelter", "machine_shop", "kiln", "cement_works",
	"glassworks", "steel_mill", "electronics_plant", "alloy_foundry"]

## A works recipe's goods in the yard (x = left, foot = ground row, about 14 x 12 px), so each kind reads apart at
## every level, not only by its sign colour. False for a kind with no goods of its own (the caller draws a crate).
static func works_goods(im: Image, kind: String, x: int, foot: int, acc: Array) -> bool:
	match kind:
		"sawmill":                                     # a plank stack on two bearers, a log on top
			Px.rect(im, x + 1, foot - 1, 2, 1, P.BARK[1])
			Px.rect(im, x + 10, foot - 1, 2, 1, P.BARK[1])
			for j in 3:
				Px.rect(im, x, foot - 3 - j * 2, 14, 2, P.PLANK[2] if j % 2 == 0 else P.PLANK[3])
				Px.rect(im, x, foot - 2 - j * 2, 14, 1, P.PLANK[1])
			Px.rect(im, x + 1, foot - 11, 12, 4, P.BARK[2])
			Px.rect(im, x + 1, foot - 11, 12, 1, P.BARK[3])
			Px.ellipse(im, float(x + 12), float(foot - 9), 2.0, 2.0, P.PLANK[3])
			Px.put(im, x + 12, foot - 9, P.PLANK[1])
		"mill":                                        # tied grain sacks
			_sacks(im, x, foot, P.WHEAT)
		"bakery":                                      # loaves cooling on a rack, a flour sack beside
			Px.rect(im, x, foot - 6, 10, 1, P.WOOD[3])
			Px.rect(im, x + 1, foot - 5, 1, 5, P.WOOD[1])
			Px.rect(im, x + 8, foot - 5, 1, 5, P.WOOD[1])
			B._loaf(im, x + 2.5, foot - 8.0, 2.5, 1.8)
			B._loaf(im, x + 7.5, foot - 8.0, 2.5, 1.8)
			B._loaf(im, x + 5.0, foot - 10.5, 2.5, 1.8)
			Px.rect(im, x + 10, foot - 6, 4, 6, P.WOOL[2])
			Px.rect(im, x + 10, foot - 6, 1, 6, P.WOOL[3])
			Px.rect(im, x + 11, foot - 7, 2, 1, P.WOOL[2])
			Px.rect(im, x + 10, foot - 5, 4, 1, P.ROPE[1])
		"weaver":                                      # cloth bolts in the house colour, ends rolled
			for j in 3:
				var bx := x + (j % 2) * 3
				var byy := foot - 4 - j * 3
				Px.rect(im, bx, byy, 11, 3, acc[2])
				Px.rect(im, bx, byy, 11, 1, acc[3])
				Px.ellipse(im, float(bx + 11), float(byy + 1), 1.5, 1.5, acc[1])
		"mason":                                       # dressed stone blocks, one on top
			B._box(im, x, foot - 6, 6, 6, P.STONE[4], P.STONE[3], P.STONE[1])
			B._box(im, x + 7, foot - 6, 6, 6, P.STONE[4], P.STONE[3], P.STONE[1])
			B._box(im, x + 3, foot - 12, 6, 6, P.STONE[4], P.STONE[3], P.STONE[2])
		"smelter":                                     # an ingot pyramid
			_ingots(im, x, foot, P.METAL)
		"machine_shop":                                # a cog on a parts crate
			B._box(im, x, foot - 6, 12, 6, P.METAL[3], P.METAL[2], P.METAL[1])
			Px.ellipse(im, float(x + 6), float(foot - 10), 4.0, 4.0, P.METAL[3])
			for a in 8:
				var ang := float(a) * TAU / 8.0
				Px.rect(im, x + 5 + int(round(cos(ang) * 5.0)), foot - 11 + int(round(sin(ang) * 5.0)), 2, 2, P.METAL[2])
			Px.ellipse(im, float(x + 6), float(foot - 10), 1.5, 1.5, P.METAL[0])
		"kiln":                                        # a pallet of red bricks
			_pallet(im, x, foot)
			for j in 3:
				var yy := foot - 5 - j * 3
				Px.rect(im, x + 1, yy, 12, 3, BRICK[2])
				Px.rect(im, x + 1, yy, 12, 1, BRICK[3])
				for i in range(x + 2 + (j % 2) * 2, x + 12, 4):
					Px.rect(im, i, yy + 1, 1, 2, BRICK[0])
		"cement_works":                                # grey cement bags on a pallet
			_pallet(im, x, foot)
			for b: Array in [[x, foot - 6], [x + 7, foot - 6], [x + 3, foot - 10]]:
				Px.rect(im, b[0], b[1], 7, 4, CONCRETE[3])
				Px.rect(im, b[0], b[1], 7, 1, CONCRETE[4])
				Px.rect(im, b[0] + 6, b[1], 1, 4, CONCRETE[1])
				Px.rect(im, b[0] + 1, b[1] + 2, 4, 1, CONCRETE[2])
		"glassworks":                                  # glass panes leaning on an A-frame rack
			Px.rect(im, x, foot - 1, 14, 1, P.WOOD[1])
			Px.line(im, x + 7, foot - 12, x + 3, foot - 1, P.WOOD[2])
			Px.line(im, x + 7, foot - 12, x + 11, foot - 1, P.WOOD[2])
			for k in 2:
				var px := x + 1 + k * 7
				Px.rect(im, px, foot - 10, 5, 9, GLASS[3] if k == 0 else GLASS[2])
				Px.rect(im, px, foot - 10, 1, 9, GLASS[4])
				Px.line(im, px + 1, foot - 3, px + 3, foot - 8, GLASS[5])
		"steel_mill":                                  # I-beams with a steel coil on them
			for j in 2:
				var yy := foot - 1 - j * 3
				Px.rect(im, x, yy, 14, 1, P.METAL[1])
				Px.rect(im, x + 1, yy - 1, 12, 1, P.METAL[2])
				Px.rect(im, x, yy - 2, 14, 1, P.METAL[3])
			Px.shaded_ellipse(im, x + 7.0, foot - 11.0, 5.0, 5.0, P.METAL, 1, 4)
			Px.ellipse(im, x + 7.0, foot - 11.0, 2.0, 2.0, P.INK_SOFT)
		"electronics_plant":                           # a cable drum and a stack of green circuit boards
			Px.shaded_ellipse(im, x + 4.5, foot - 5.0, 4.5, 5.0, P.PLANK, 1, 3)
			Px.ellipse(im, x + 4.5, foot - 5.0, 3.0, 3.5, P.INK_SOFT)
			Px.ellipse(im, x + 4.5, foot - 5.0, 1.2, 1.2, P.PLANK[2])
			for j in 3:
				var yy := foot - 2 - j * 2
				Px.rect(im, x + 9, yy, 6, 2, P.LEAF[2])
				Px.rect(im, x + 9, yy, 6, 1, P.LEAF[3])
				Px.put(im, x + 10 + j, yy, P.METAL[4])
		"alloy_foundry":                               # strapped alloy bars
			_ingots(im, x, foot, SCIFI)
			Px.rect(im, x + 4, foot - 9, 1, 9, P.BRASS[2])
			Px.rect(im, x + 9, foot - 9, 1, 9, P.BRASS[2])
		_:
			return false
	return true

static func _sacks(im: Image, x: int, foot: int, sack: Array) -> void:
	for j in 3:
		var sx := x + j * 5
		var sy := foot - 7 - (2 if j == 1 else 0)
		Px.rect(im, sx, sy + 1, 5, foot - sy - 1, sack[2])
		Px.rect(im, sx + 1, sy, 3, 1, sack[2])
		Px.rect(im, sx, sy + 1, 1, foot - sy - 1, sack[3])
		Px.rect(im, sx + 4, sy + 1, 1, foot - sy - 1, sack[1])
		Px.rect(im, sx + 1, sy + 2, 3, 1, P.ROPE[1])

static func _ingots(im: Image, x: int, foot: int, ramp: Array) -> void:
	for j in 3:
		for i in 3 - j:
			var ix := x + 1 + j * 2 + i * 4
			var iy := foot - 3 - j * 3
			Px.rect(im, ix, iy, 4, 3, ramp[2])
			Px.rect(im, ix, iy, 4, 1, ramp[4])
			Px.put(im, ix + 3, iy + 2, ramp[1])

static func _pallet(im: Image, x: int, foot: int) -> void:
	Px.rect(im, x, foot - 2, 14, 1, P.PLANK[2])
	Px.rect(im, x, foot - 1, 2, 1, P.PLANK[1])
	Px.rect(im, x + 6, foot - 1, 2, 1, P.PLANK[1])
	Px.rect(im, x + 12, foot - 1, 2, 1, P.PLANK[1])
