extends RefCounted
## v0.2.1 jobs (J3b art): the School, the University and the Clinic, the public buildings where citizens
## learn and get healed (research/jobs-plan.md section 7). J3a adds the kinds; this file only draws them.
## Same canvas / origin / outline conventions as buildings.gd (helpers reused through B, IA and C):
## canvas = W*32 + 2*M wide, `rise` px of headroom above the footprint, origin = bottom-centre of the
## footprint. Sprites (each kind ages with the era like the homes: game/art/art.gd STAGE_SUFFIX / aged_key):
##   building/<kind>     (+ .shadow)   stage 0, era 0: timber, thatch, shakes and rubble stone (this file)
##   building/<kind>.t   (+ .shadow)   stage 1, era 1: the brick-and-plaster town looks (this file; the pre-lk1
##                                     base look, pixel for pixel)
##   building/<kind>.m   (+ .shadow)   stage 2, era 2+: modern_civ.gd
##   school 2x2, canvas 72 x 98, origin (36, 96); university 3x3, canvas 104 x 153, origin (52, 151);
##   clinic 2x2, canvas 72 x 98, origin (36, 96); every stage keeps the canvas, origin and flag pole
##   icon/school, icon/university, icon/clinic   16x16, origin (8, 8)
## Night: window glass (FIRE[2..4], as buildings.gd `_window` paints it) is registered in `s.windows` like
## civic.gd's town hall, so it glows at night.
## Flags: each building carries a bare wooden pole on its back-left roof, like the workshops (industry.gd
## FLAG_POLE). FLAG_POLE[kind] = the pole-top pixel (top of the right wood column) relative to the origin;
## draw a flag (own_marks: brass standard = public, swallow-tail family banner = private, 20 x 17) with its
## top-left at origin + FLAG_POLE[kind] - FLAG_HOIST. The 20 x 17 rect right of each pole top is kept clear
## of the bell-cote, the dome and the green cross.
## Looks, stage 0 (era 0: what a young colony could raise with hand tools):
##   school      oak-framed parish schoolhouse: limewashed infill, riven oak shakes, an open oak bell-frame
##               with the brass bell astride the front apex, unglazed hearth-lit openings, a plank door
##               under the chalkboard, a rubble footing, the bench
##   university  medieval stone college: rubble sandstone wings under oak shakes, a crenellated tower rising
##               behind the ridge with louvred belfry lancets and a glazed lancet, a gabled stone porch with a
##               pointed oak door and the brass open book, lancet windows, crimson book banners
##   clinic      thatched infirmary: limewash in an oak frame under a deep golden thatch, a half-hipped
##               thatched cross gable whose limewashed gable carries the painted GREEN cross roundel, a
##               green plank door, iron lanterns, herb boxes, the mortar and pestle and a potted herb
## Looks, stage 1 (".t", the stage 2 house style: chunky parts each outlined in INK, light from the top-left):
##   school      little red clapboard schoolhouse: cream trim, slate roof, a white bell-cote with a brass
##               bell on the front apex, a chalkboard over the door, tall many-paned windows, a bench
##   university  honey sandstone two-storey wings under slate, a pale columned portico and pediment with a
##               brass open book, a drum and teal-patina dome with a lantern, crimson book banners
##   clinic      clean white walls over a pale-blue dado, pale-blue roof, a cross gable carrying a big GREEN
##               cross roundel (never the red cross emblem), green door, lamps, herb planters, a mortar and
##               pestle and a potted herb

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const IA = preload("res://game/art/recipes/industry.gd")
const C = preload("res://game/art/recipes/civic.gd")
const I = preload("res://game/art/recipes/icons.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")

const KINDS := ["school", "university", "clinic"]
## [footprint w, footprint h, rise] per kind.
const SPEC := {
	"school": [2, 2, 33],         # canvas 72 x 98,   origin (36, 96)
	"university": [3, 3, 56],     # canvas 104 x 153, origin (52, 151)
	"clinic": [2, 2, 33],         # canvas 72 x 98,   origin (36, 96)
}
const SHADOW_DEPTH := {"school": 32, "university": 52, "clinic": 34}
## Pole-top pixel (top of the right wood column) relative to building/<kind>'s origin.
const FLAG_POLE := {
	"school": Vector2i(-28, -84),        # pole top (8, 12)
	"university": Vector2i(-38, -103),   # pole top (14, 48)
	"clinic": Vector2i(-24, -90),        # pole top (12, 6)
}
## Hoist point inside a flag image: draw the flag at origin + FLAG_POLE[kind] - FLAG_HOIST.
const FLAG_HOIST := Vector2i(0, 1)
## The flag rect kept clear of each building's signature (own_marks.FLAG_SIZE).
const FLAG_SIZE := Vector2i(20, 17)
const ICON_ORIGIN := Vector2i(8, 8)
const CLEAR := Color(0, 0, 0, 0)

static func build(s, seed: int) -> void:
	for kind: String in KINDS:
		var sp: Array = SPEC[kind]
		for stage in 2:
			var name := "building/" + kind
			if stage == 1:
				name += B.TOWN_SUFFIX
			B._add(s, name, draw(kind, seed, stage), sp[0], sp[1], sp[2], SHADOW_DEPTH[kind])
			s.windows[name] = B._window_band(s.images[name], s.origins[name])
			B._glass_safe(s.images[name], s.origins[name], s.windows[name])
		s.add("icon/" + kind, IFX._ink(icon(kind)), ICON_ORIGIN)
	B._tones.clear()   # the clinic's thatch tones: drop them, the next build starts cold

## The un-outlined building image (B._add outlines it and makes the shadow): stage 0 = the era-0 look
## (building/<kind>), stage 1 = the town look (building/<kind>.t).
static func draw(kind: String, seed: int, stage: int = 0) -> Image:
	match kind:
		"school":
			return _school(seed) if stage >= 1 else _school0(seed)
		"university":
			return _university(seed) if stage >= 1 else _university0(seed)
		"clinic":
			return _clinic(seed) if stage >= 1 else _clinic0(seed)
	return Px.img(1, 1)

static func icon(kind: String) -> Image:
	match kind:
		"school":
			return _school_icon()
		"university":
			return _university_icon()
		"clinic":
			return _clinic_icon()
	return Px.img(16, 16)

static func origin(kind: String) -> Vector2i:
	var sp: Array = SPEC[kind]
	return B._origin(sp[0], sp[1], sp[2])

# --- Shared bits ---------------------------------------------------------------------------------------

## Bare wooden flag pole with a brass cap, from FLAG_POLE[kind] down to `foot_y` (canvas px).
static func _pole(im: Image, kind: String, foot_y: int) -> void:
	var t: Vector2i = origin(kind) + FLAG_POLE[kind]
	var l := B._lay(im)
	Px.rect(l, t.x - 1, t.y, 1, foot_y - t.y, P.WOOD[3])
	Px.rect(l, t.x, t.y, 1, foot_y - t.y, P.WOOD[1])
	Px.rect(l, t.x - 1, t.y - 2, 2, 2, P.BRASS[3])
	Px.put(l, t.x, t.y - 1, P.BRASS[1])
	B._stamp(im, l)

## Honey sandstone (the university), same 5-step layout as P.STONE for B._masonry / B._post.
static func _sandstone() -> Array:
	return [P.SAND[0], P.SAND[1], P.SAND[2], P.SAND[3], P.WHITE]

## Shaded sandstone (the recessed portico wall).
static func _sand_dark() -> Array:
	return [P.SAND[0], P.SAND[0], P.SAND[1], P.SAND[2], P.SAND[2]]

## Clean white plaster for posts / boxes: body CANVAS[3], lit WHITE, shade CANVAS[1].
static func _plaster() -> Array:
	return [P.CANVAS[0], P.CANVAS[1], P.CANVAS[3], P.WHITE]

## Pale-blue slate (the clinic roof).
static func _blue_slate() -> Array:
	return [P.STONE[0], P.STONE[1], P.ICE[0], P.ICE[1], P.ICE[2]]

static func _stamped(im: Image, lay: Image) -> void:
	B._stamp(im, lay)

## Crimson university banner on a brass rod: lit left column, two brass bands, a cream open book, a
## pointed foot. (x, y) = rod row; w odd (7) keeps the book centred.
static func _uni_banner(im: Image, x: int, y: int, w: int, h: int) -> void:
	var red: Array = P.CLOTH_RED
	Px.rect(im, x, y + 1, w, h - 1, red[1])
	Px.rect(im, x, y + 1, 1, h - 1, red[2])
	Px.rect(im, x + w - 1, y + 1, 1, h - 1, red[0])
	Px.rect(im, x, y + 3, w, 1, P.BRASS[2])
	Px.rect(im, x, y + h - 7, w, 1, P.BRASS[2])
	for k in 3:
		im.fill_rect(Rect2i(x, y + h - 3 + k, k + 1, 1), CLEAR)
		im.fill_rect(Rect2i(x + w - 1 - k, y + h - 3 + k, k + 1, 1), CLEAR)
	# open book: two pages and a spine
	var bx := x + (w - 5) / 2
	var by := y + 7
	Px.rect(im, bx, by, 2, 1, P.CLOTH_CREAM[3])
	Px.rect(im, bx + 3, by, 2, 1, P.CLOTH_CREAM[3])
	Px.rect(im, bx, by + 1, 5, 2, P.CLOTH_CREAM[3])
	Px.rect(im, bx + 3, by + 1, 2, 2, P.CLOTH_CREAM[2])
	Px.rect(im, bx + 2, by + 1, 1, 2, P.CLOTH_CREAM[1])
	Px.rect(im, x - 1, y, w + 2, 1, P.BRASS[2])
	Px.put(im, x - 1, y, P.BRASS[3])

# --- School (2x2) ---------------------------------------------------------------------------------------

## Little red schoolhouse, gable to the front. Bell-cote astride the front apex; the flag flies back-left.
static func _school(seed: int) -> Image:
	var r := Px.rng(seed, 401)
	var im := B._canvas(2, 2, B.R2)
	var slate := IA._stone_dark()
	# roof slopes behind the gable face: slate, the ridge running back from the front apex
	var rl := B._lay(im)
	B._shingles(rl, B._pv([36, 14, 36, 34, 6, 66, 6, 50]), slate, 3, 4, 6, seed)
	B._stamp(im, rl)
	var rr := B._lay(im)
	B._shingles(rr, B._pv([36, 14, 66, 50, 66, 66, 36, 34]), slate, 2, 4, 6, seed + 1)
	B._stamp(im, rr)
	_pole(im, "school", 56)
	# gable face: red clapboard clipped to the face shape
	var face := B._lay(im)
	Px.poly(face, B._pv([36, 34, 61, 59, 61, 89, 11, 89, 11, 59]), P.WHITE)
	var boards := B._lay(im)
	B._hboards(boards, 11, 30, 50, 60, P.ROOF, 2, 4, r)
	var wall := B._lay(im)
	wall.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	# cream trim: frieze at the eaves, corner boards
	Px.rect(wall, 11, 59, 50, 3, P.CANVAS[2])
	Px.rect(wall, 11, 59, 50, 1, P.CANVAS[3])
	Px.rect(wall, 11, 61, 50, 1, P.CANVAS[1])
	B._post(wall, 11, 59, 3, 30, P.CANVAS)
	B._post(wall, 58, 59, 3, 30, P.CANVAS)
	# round gable light (rect-built so it stays symmetric), split by a single mullion
	Px.rect(wall, 33, 42, 6, 8, P.CANVAS[3])
	Px.rect(wall, 32, 43, 8, 6, P.CANVAS[3])
	Px.rect(wall, 34, 43, 4, 6, P.FIRE[3])
	Px.rect(wall, 33, 44, 6, 4, P.FIRE[3])
	Px.rect(wall, 36, 43, 2, 6, P.FIRE[2])
	Px.rect(wall, 35, 43, 2, 6, P.WOOD[1])   # one mullion only: a crossed light would read as the clinic's cross
	Px.put(wall, 34, 44, P.FIRE[4])
	# tall many-paned windows with cream heads and sills
	for wx: int in [16, 48]:
		B._window(wall, wx, 65, 8, 14)
		Px.rect(wall, wx, 69, 8, 1, P.WOOD[1])
		Px.rect(wall, wx, 75, 8, 1, P.WOOD[1])
		B._box(wall, wx - 1, 62, 10, 2, P.CANVAS[3], P.CANVAS[2], P.CANVAS[1])
		Px.rect(wall, wx - 2, 80, 12, 2, P.CANVAS[2])
		Px.rect(wall, wx - 2, 80, 12, 1, P.CANVAS[3])
	# door: cream casing, transom light, two braced leaves
	B._box(wall, 28, 70, 16, 19, P.CANVAS[3], P.CANVAS[2], P.CANVAS[1])
	Px.rect(wall, 30, 72, 12, 3, P.INK_SOFT)
	Px.rect(wall, 31, 72, 10, 2, P.FIRE[3])
	Px.rect(wall, 36, 72, 5, 2, P.FIRE[2])
	Px.rect(wall, 35, 72, 2, 2, P.WOOD[1])
	B._vboards(wall, 30, 75, 12, 14, P.WOOD, 2, 6, r)
	Px.rect(wall, 35, 75, 2, 14, P.INK_SOFT)
	Px.rect(wall, 30, 75, 12, 1, P.WOOD[3])
	Px.put(wall, 34, 82, P.BRASS[3])
	Px.put(wall, 37, 82, P.BRASS[3])
	# stone plinth
	B._stone_course(wall, 11, 89, 50, 5, r)
	B._stamp(im, wall)
	# bargeboards (cream) up the gable
	var bb := B._lay(im)
	B._beam(bb, 36, 32, 8, 61, P.CANVAS)
	B._beam(bb, 35, 32, 63, 61, P.CANVAS)
	B._stamp(im, bb)
	_chalkboard(im)
	# bell-cote: white base astride the apex, an open belfry, slate cap, brass finial
	var cote := B._lay(im)
	B._box(cote, 30, 25, 12, 9, P.WHITE, P.CANVAS[3], P.CANVAS[1])
	Px.rect(cote, 30, 25, 12, 1, P.CANVAS[2])
	B._post(cote, 30, 14, 3, 11, _plaster())
	B._post(cote, 39, 14, 3, 11, _plaster())
	Px.rect(cote, 33, 14, 6, 11, P.INK_SOFT)
	Px.rect(cote, 30, 13, 12, 2, P.CANVAS[2])
	Px.rect(cote, 30, 13, 12, 1, P.WHITE)
	B._stamp(im, cote)
	_bell(im)
	var cap := B._lay(im)
	Px.poly(cap, B._pv([28, 14, 36, 5, 44, 14]), P.STONE[2])
	Px.poly(cap, B._pv([36, 5, 44, 14, 36, 14]), P.STONE[1])
	Px.line(cap, 29, 13, 35, 6, P.STONE[3])
	Px.rect(cap, 28, 13, 16, 1, P.STONE[0])
	B._stamp(im, cap)
	var fin := B._lay(im)
	Px.rect(fin, 35, 1, 2, 4, P.BRASS[2])
	Px.put(fin, 35, 1, P.BRASS[3])
	B._stamp(im, fin)
	_steps(im, 90)
	_bench(im)
	return im

## Chalkboard over the school door: wooden frame, slate, chalk letters.
static func _chalkboard(im: Image) -> void:
	var sign := B._lay(im)
	B._box(sign, 26, 62, 20, 8, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(sign, 27, 63, 18, 6, P.STONE[0])
	_chalk(sign, 28, 64)
	B._stamp(im, sign)

## The school's brass bell, hung in the cote / bell-frame on the front apex.
static func _bell(im: Image) -> void:
	var bell := B._lay(im)
	Px.rect(bell, 35, 16, 2, 1, P.BRASS[2])
	Px.rect(bell, 34, 17, 4, 4, P.BRASS[2])
	Px.rect(bell, 33, 21, 6, 2, P.BRASS[2])
	Px.rect(bell, 34, 17, 1, 4, P.BRASS[3])
	Px.rect(bell, 33, 21, 1, 1, P.BRASS[3])
	Px.put(bell, 35, 18, P.BRASS[4])
	Px.rect(bell, 37, 17, 1, 4, P.BRASS[1])
	Px.rect(bell, 33, 22, 6, 1, P.BRASS[1])
	Px.rect(bell, 35, 23, 2, 1, P.BRASS[0])
	B._stamp(im, bell)

## Two stone steps up to a 2x2 front door, the top one at row y.
static func _steps(im: Image, y: int) -> void:
	var steps := B._lay(im)
	B._box(steps, 27, y, 18, 3, P.STONE[4], P.STONE[3], P.STONE[1])
	B._box(steps, 25, y + 3, 22, 3, P.STONE[4], P.STONE[3], P.STONE[1])
	B._stamp(im, steps)

## Schoolyard bench, front-left.
static func _bench(im: Image) -> void:
	var bench := B._lay(im)
	Px.rect(bench, 3, 89, 1, 6, P.WOOD[1])
	Px.rect(bench, 12, 89, 1, 6, P.WOOD[1])
	B._box(bench, 1, 87, 14, 3, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	B._stamp(im, bench)

## Chalk "ABC" (3x4 letters) at (x, y), with a faint underline.
static func _chalk(im: Image, x: int, y: int) -> void:
	var glyphs := [
		[".X.", "X.X", "XXX", "X.X"],
		["XX.", "XX.", "X.X", "XX."],
		[".XX", "X..", "X..", ".XX"],
	]
	for g in glyphs.size():
		var rows: Array = glyphs[g]
		for ry in rows.size():
			var row: String = rows[ry]
			for rx in row.length():
				if row[rx] == "X":
					Px.put(im, x + g * 4 + rx, y + ry, P.WHITE)
	Px.rect(im, x + 12, y + 1, 4, 1, P.STONE[3])
	Px.rect(im, x + 12, y + 3, 3, 1, P.STONE[3])

# --- University (3x3) -----------------------------------------------------------------------------------

## Honey-sandstone college: wings under a slate hip roof, a pale columned portico with a pediment (brass
## open book), a drum and teal-patina dome with a lantern, crimson book banners. Flag flies back-left.
static func _university(seed: int) -> Image:
	var r := Px.rng(seed, 402)
	var sp: Array = SPEC["university"]
	var im := B._canvas(sp[0], sp[1], sp[2])
	var sand := _sandstone()
	var a: Array = C._ashlar()
	var slate := IA._stone_dark()
	# wing roof: slate hip, ridge
	var roof := B._lay(im)
	B._shingles(roof, B._pv([16, 78, 88, 78, 100, 100, 4, 100]), slate, 3, 4, 6, seed)
	Px.rect(roof, 15, 76, 74, 3, P.STONE[2])
	Px.rect(roof, 15, 76, 74, 1, P.STONE[3])
	B._stamp(im, roof)
	_pole(im, "university", 88)
	# dome (teal patina) behind the drum, ribs
	var dome := B._lay(im)
	Px.shaded_ellipse(dome, 52.0, 57.0, 15.0, 15.0, P.CLOTH_TEAL, 0, -1, true)
	dome.fill_rect(Rect2i(0, 57, dome.get_width(), dome.get_height() - 57), CLEAR)
	_dome_rib(dome, 50, 43, 46, 56)
	_dome_rib(dome, 53, 43, 57, 56)
	_dome_rib(dome, 47, 45, 41, 56)
	_dome_rib(dome, 56, 45, 62, 56)
	B._stamp(im, dome)
	# lantern on the dome: pale box with a lit opening, teal cap, brass finial
	var lan := B._lay(im)
	B._box(lan, 47, 34, 10, 9, a[4], a[3], a[1])
	Px.rect(lan, 50, 36, 4, 6, P.INK_SOFT)
	Px.rect(lan, 51, 37, 2, 5, P.FIRE[3])
	Px.rect(lan, 52, 37, 1, 5, P.FIRE[2])
	B._stamp(im, lan)
	var lcap := B._lay(im)
	Px.shaded_ellipse(lcap, 52.0, 34.0, 6.0, 4.0, P.CLOTH_TEAL)
	lcap.fill_rect(Rect2i(0, 34, lcap.get_width(), lcap.get_height() - 34), CLEAR)
	B._stamp(im, lcap)
	var fin := B._lay(im)
	Px.rect(fin, 51, 23, 2, 8, P.BRASS[2])
	Px.rect(fin, 51, 23, 1, 8, P.BRASS[3])
	Px.shaded_ellipse(fin, 52.0, 27.0, 2.0, 2.0, P.BRASS, 1, 4)
	B._stamp(im, fin)
	# drum: sandstone ring with three arched lights, pale cornice and pilasters
	var drum := B._lay(im)
	B._masonry(drum, 38, 60, 28, 24, r, 4, sand)
	for wx: int in [42, 50, 58]:
		IA._arch_window(drum, wx, 64, 4, 10)
	B._post(drum, 38, 60, 3, 24, a)
	B._post(drum, 63, 60, 3, 24, a)
	B._box(drum, 36, 57, 32, 3, a[4], a[3], a[1])
	B._stamp(im, drum)
	# wings: two storeys of sandstone, cornice, string course, plinth, corner quoins
	var wing := B._lay(im)
	B._masonry(wing, 8, 100, 88, 46, r, 5, sand)
	Px.rect(wing, 8, 120, 88, 2, a[3])
	Px.rect(wing, 8, 120, 88, 1, a[4])
	Px.rect(wing, 8, 122, 88, 1, a[1])
	B._post(wing, 8, 101, 3, 45, a)
	B._post(wing, 93, 101, 3, 45, a)
	for wx: int in [13, 85]:
		IA._arch_window(wing, wx, 104, 6, 12)
		IA._arch_window(wing, wx, 125, 6, 14)
	B._box(wing, 6, 98, 92, 3, a[4], a[3], a[1])
	B._box(wing, 6, 145, 92, 4, a[3], a[2], a[1])
	B._stamp(im, wing)
	# crimson banners between the windows and the portico
	for bx: int in [24, 73]:
		var ban := B._lay(im)
		_uni_banner(ban, bx, 101, 7, 28)
		B._stamp(im, ban)
	# portico: shaded back wall with an arched door and a fanlight
	var back := B._lay(im)
	B._masonry(back, 34, 103, 36, 42, r, 5, _sand_dark())
	IA._arch(back, 46, 116, 12, 28, P.WOOD[1])
	Px.ellipse(back, 51.5, 122.0, 4.0, 4.0, P.FIRE[3])
	Px.rect(back, 52, 118, 4, 5, P.FIRE[2])
	Px.rect(back, 47, 123, 10, 1, P.WOOD[0])
	B._vboards(back, 47, 124, 10, 20, P.WOOD, 2, 5, r)
	Px.rect(back, 51, 124, 2, 20, P.INK_SOFT)
	Px.put(back, 50, 133, P.BRASS[3])
	Px.put(back, 53, 133, P.BRASS[3])
	B._stamp(im, back)
	# four pale columns
	for cx: int in [35, 44, 55, 64]:
		var col := B._lay(im)
		C._column(col, cx, 103, 41)
		B._stamp(im, col)
	# entablature + pediment with the brass open book
	var ped := B._lay(im)
	Px.poly(ped, B._pv([30, 98, 52, 79, 74, 98]), a[3])
	Px.poly(ped, B._pv([37, 96, 52, 84, 67, 96]), a[2])
	Px.line(ped, 31, 97, 51, 80, a[4], 1)
	_book(ped, 46, 89)
	B._box(ped, 32, 97, 40, 6, a[4], a[3], a[1])
	Px.rect(ped, 33, 100, 38, 1, a[2])
	B._stamp(im, ped)
	# wide steps
	var st := B._lay(im)
	B._box(st, 30, 143, 44, 3, a[4], a[3], a[1])
	B._box(st, 26, 146, 52, 4, a[4], a[3], a[1])
	B._stamp(im, st)
	return im

static func _dome_rib(im: Image, x0: int, y0: int, x1: int, y1: int) -> void:
	Px.line(im, x0, y0, x1, y1, P.CLOTH_TEAL[1], 1)

## Brass open book, 12 x 6 at (x, y): two pages, a spine, page lines.
static func _book(im: Image, x: int, y: int) -> void:
	Px.rect(im, x + 1, y, 4, 1, P.BRASS[3])
	Px.rect(im, x + 7, y, 4, 1, P.BRASS[2])
	Px.rect(im, x, y + 1, 6, 4, P.BRASS[3])
	Px.rect(im, x + 6, y + 1, 6, 4, P.BRASS[2])
	Px.rect(im, x + 5, y, 2, 6, P.BRASS[1])
	Px.rect(im, x + 1, y + 5, 4, 1, P.BRASS[1])
	Px.rect(im, x + 7, y + 5, 4, 1, P.BRASS[1])
	Px.rect(im, x + 1, y + 2, 3, 1, P.BRASS[1])
	Px.rect(im, x + 8, y + 2, 3, 1, P.BRASS[1])
	Px.put(im, x + 1, y + 1, P.BRASS[4])

# --- Clinic (2x2) ---------------------------------------------------------------------------------------

## Clean white clinic: pale-blue hip roof, a cross gable with the big green cross roundel, green door,
## lamps, herb planters, a mortar and pestle. Flag flies back-left.
static func _clinic(seed: int) -> Image:
	var r := Px.rng(seed, 403)
	var im := B._canvas(2, 2, B.R2)
	var blue := _blue_slate()
	var pl := _plaster()
	# main hip roof: pale-blue slate, ridge cap
	var roof := B._lay(im)
	B._shingles(roof, B._pv([15, 24, 57, 24, 70, 61, 2, 61]), blue, 2, 4, 6, seed)
	Px.rect(roof, 14, 22, 44, 3, P.ICE[1])
	Px.rect(roof, 14, 22, 44, 1, P.ICE[2])
	B._stamp(im, roof)
	_pole(im, "clinic", 40)
	# main walls: white plaster over a pale-blue dado, stone plinth
	var wall := B._lay(im)
	Px.rect(wall, 8, 61, 56, 28, P.CANVAS[3])
	Px.rect(wall, 8, 61, 56, 2, P.CANVAS[1])
	Px.rect(wall, 8, 79, 56, 10, P.ICE[2])
	Px.rect(wall, 8, 79, 56, 1, P.ICE[3])
	Px.rect(wall, 8, 78, 56, 1, P.CANVAS[1])
	B._post(wall, 8, 63, 3, 26, pl)
	B._post(wall, 61, 63, 3, 26, pl)
	for wx: int in [11, 53]:
		B._window(wall, wx, 65, 8, 8)
		Px.rect(wall, wx - 1, 63, 10, 1, P.ICE[1])
	B._stone_course(wall, 8, 89, 56, 5, r)
	B._stamp(im, wall)
	# cross gable roof over the entrance bay
	var groof := B._lay(im)
	B._shingles(groof, B._pv([36, 14, 60, 54, 12, 54]), blue, 3, 4, 6, seed + 2)
	B._stamp(im, groof)
	# entrance bay: white gable face + walls, green cross roundel, hood, green door, lamps
	var bay := B._lay(im)
	Px.poly(bay, B._pv([36, 23, 52, 51, 20, 51]), P.CANVAS[3])
	Px.rect(bay, 21, 51, 30, 38, P.CANVAS[3])
	Px.rect(bay, 21, 51, 1, 38, P.WHITE)
	Px.rect(bay, 50, 51, 1, 38, P.CANVAS[2])
	Px.rect(bay, 21, 79, 30, 10, P.ICE[2])
	Px.rect(bay, 21, 79, 30, 1, P.ICE[3])
	Px.rect(bay, 21, 51, 30, 2, P.CANVAS[1])
	_green_cross(bay, 36.0, 42.0)
	# door: white casing, glazed upper panel, green boards
	B._box(bay, 29, 68, 14, 21, P.WHITE, P.CANVAS[2], P.CANVAS[1])
	B._vboards(bay, 31, 70, 10, 19, P.STAMINA, 1, 5, r)
	Px.rect(bay, 32, 72, 8, 5, P.INK_SOFT)
	Px.rect(bay, 33, 73, 6, 3, P.FIRE[3])
	Px.rect(bay, 36, 73, 3, 3, P.FIRE[2])
	Px.rect(bay, 35, 70, 2, 19, P.STAMINA[0])
	Px.put(bay, 34, 80, P.BRASS[3])
	Px.put(bay, 37, 80, P.BRASS[3])
	# wall lamps either side of the door
	for lx: int in [24, 45]:
		Px.rect(bay, lx, 68, 3, 1, P.BRASS[2])
		Px.rect(bay, lx, 69, 3, 4, P.FIRE[3])
		Px.rect(bay, lx + 2, 69, 1, 4, P.FIRE[2])
		Px.rect(bay, lx, 73, 3, 1, P.BRASS[1])
		Px.put(bay, lx + 1, 67, P.BRASS[1])
	B._stamp(im, bay)
	# hood over the door
	var hood := B._lay(im)
	B._box(hood, 27, 64, 18, 3, P.ICE[2], P.ICE[1], P.ICE[0])
	B._stamp(im, hood)
	# herb planters under the windows
	for hx: int in [9, 51]:
		var herbs := B._lay(im)
		_herb_box(herbs, hx, 80, seed + hx)
		B._stamp(im, herbs)
	_steps(im, 89)
	_apothecary(im)
	return im

## Mortar and pestle (front right) and a potted herb (front left), both clinic stages.
static func _apothecary(im: Image) -> void:
	var mortar := B._lay(im)
	Px.line(mortar, 63, 89, 68, 82, P.WOOD[2], 2)
	Px.put(mortar, 68, 81, P.WOOD[3])
	B._stamp(im, mortar)
	var bowl := B._lay(im)
	Px.rect(bowl, 59, 88, 10, 2, P.STONE[4])
	Px.rect(bowl, 60, 88, 8, 1, P.STONE[1])
	Px.rect(bowl, 59, 90, 10, 3, P.STONE[3])
	Px.rect(bowl, 60, 93, 8, 1, P.STONE[2])
	Px.rect(bowl, 59, 90, 1, 3, P.STONE[4])
	Px.rect(bowl, 68, 90, 1, 3, P.STONE[2])
	Px.rect(bowl, 62, 94, 4, 2, P.STONE[2])
	Px.rect(bowl, 62, 94, 1, 2, P.STONE[3])
	B._stamp(im, bowl)
	var pot := B._lay(im)
	_leaf_clump(pot, 5.0, 84.0, 4.0, 4.0)
	B._box(pot, 2, 88, 7, 6, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	Px.rect(pot, 2, 88, 7, 1, P.ROOF[4])
	B._stamp(im, pot)

## Big green cross on a white roundel ringed in dark green, centred on (cx, cy) (pixel edges, so a
## 10-px arm spans cx-5 .. cx+4).
static func _green_cross(im: Image, cx: float, cy: float) -> void:
	Px.ellipse(im, cx, cy, 6.5, 6.5, P.STAMINA[1])
	Px.ellipse(im, cx, cy, 5.5, 5.5, P.WHITE)
	var x := int(cx)
	var y := int(cy)
	var g: Array = P.STAMINA
	Px.rect(im, x - 2, y - 5, 4, 10, g[2])
	Px.rect(im, x - 5, y - 2, 10, 4, g[2])
	Px.rect(im, x - 2, y - 5, 4, 1, g[3])
	Px.rect(im, x - 5, y - 2, 4, 1, g[3])
	Px.rect(im, x + 2, y - 2, 3, 1, g[3])
	Px.rect(im, x - 2, y - 5, 1, 10, g[3])
	Px.rect(im, x - 5, y - 2, 1, 4, g[3])
	Px.rect(im, x + 1, y - 5, 1, 3, g[1])
	Px.rect(im, x + 4, y - 2, 1, 4, g[1])
	Px.rect(im, x + 1, y + 2, 1, 3, g[1])
	Px.rect(im, x - 5, y + 1, 3, 1, g[1])
	Px.rect(im, x + 1, y + 1, 4, 1, g[1])
	Px.rect(im, x - 2, y + 4, 4, 1, g[1])

static func _leaf_clump(im: Image, cx: float, cy: float, rx: float, ry: float) -> void:
	Px.shaded_ellipse(im, cx, cy, rx, ry, P.LEAF, 1, 4)

## Planter box (wood) with a row of leafy herbs and a few pale-green tips, 12 px wide at (x, y).
static func _herb_box(im: Image, x: int, y: int, seed: int) -> void:
	for k in 4:
		var hx := x + 2 + k * 3
		var hh := 3 + (Px.hash3(k, seed, 7) % 2)
		Px.shaded_ellipse(im, hx + 0.5, float(y - hh + 2), 2.0, float(hh), P.LEAF, 1, 4)
	for k in 3:
		Px.put(im, x + 3 + k * 3, y - 3 - (Px.hash3(k, seed, 9) % 2), P.STAMINA[3])
	B._box(im, x, y, 12, 5, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(im, x, y + 2, 12, 1, P.WOOD[1])

# --- Stage 0 (era 0) -------------------------------------------------------------------------------------

## Oak-framed parish schoolhouse (stage 0): the same gable-front massing as the stage-1 school.
static func _school0(seed: int) -> Image:
	var r := Px.rng(seed, 411)
	var im := B._canvas(2, 2, B.R2)
	var lw: Array = P.LIMEWASH
	var w: Array = P.WOOD
	# riven oak shakes, the ridge running back from the front apex
	var rl := B._lay(im)
	B._shingles(rl, B._pv([36, 14, 36, 34, 6, 66, 6, 50]), P.SHAKE, 3, 4, 5, seed)
	B._stamp(im, rl)
	var rr := B._lay(im)
	B._shingles(rr, B._pv([36, 14, 66, 50, 66, 66, 36, 34]), P.SHAKE, 2, 4, 5, seed + 1)
	B._stamp(im, rr)
	_pole(im, "school", 56)
	# gable face: limewashed daub in an oak frame
	var wall := B._lay(im)
	Px.poly(wall, B._pv([36, 34, 61, 59, 61, 89, 11, 89, 11, 59]), lw[2])
	for _i in 30:
		Px.put(wall, r.randi_range(15, 55), r.randi_range(62, 86), lw[3])
	for _i in 12:
		Px.put(wall, r.randi_range(15, 55), r.randi_range(62, 86), lw[1])
	B._box(wall, 11, 59, 50, 3, w[3], w[2], w[1])
	B._post(wall, 11, 59, 3, 30, w)
	B._post(wall, 58, 59, 3, 30, w)
	B._post(wall, 27, 62, 3, 27, w)
	B._post(wall, 43, 62, 3, 27, w)
	Px.rect(wall, 11, 86, 50, 3, w[2])
	Px.rect(wall, 11, 86, 50, 1, w[3])
	B._box(wall, 14, 77, 13, 2, w[3], w[2], w[1])
	B._box(wall, 46, 77, 12, 2, w[3], w[2], w[1])
	Px.line(wall, 15, 86, 24, 79, w[2], 2)
	Px.line(wall, 57, 86, 48, 79, w[2], 2)
	for wx: int in [17, 48]:
		B._window0(wall, wx, 65, 7, 8, 0)
	# gable: collar beam, two queen struts, a small light between them
	B._box(wall, 19, 52, 35, 2, w[3], w[2], w[1])
	Px.line(wall, 24, 51, 31, 44, w[2], 2)
	Px.line(wall, 48, 51, 41, 44, w[2], 2)
	B._window0(wall, 33, 43, 6, 6, 0)
	# plank door under an oak lintel, iron strap hinges and latch
	B._box(wall, 27, 70, 19, 2, w[3], w[2], w[1])
	B._vboards(wall, 30, 72, 13, 17, w, 2, 4, r)
	Px.rect(wall, 30, 75, 8, 1, P.METAL[1])
	Px.rect(wall, 30, 84, 8, 1, P.METAL[1])
	Px.put(wall, 40, 80, P.METAL[3])
	B._rubble(wall, 10, 89, 52, 5, r)
	B._stamp(im, wall)
	# oak bargeboards up the gable
	var bb := B._lay(im)
	B._beam(bb, 36, 32, 8, 61, w)
	B._beam(bb, 35, 32, 63, 61, w)
	B._stamp(im, bb)
	_chalkboard(im)
	# open oak bell-frame astride the apex: boarded base, two posts, a head beam, a shake cap, an oak knob
	var cote := B._lay(im)
	B._hboards(cote, 30, 25, 12, 9, w, 2, 3, r)
	B._post(cote, 30, 14, 3, 11, w)
	B._post(cote, 39, 14, 3, 11, w)
	Px.rect(cote, 33, 14, 6, 11, P.INK_SOFT)
	Px.rect(cote, 30, 13, 12, 2, w[2])
	Px.rect(cote, 30, 13, 12, 1, w[3])
	B._stamp(im, cote)
	_bell(im)
	var cap := B._lay(im)
	Px.poly(cap, B._pv([28, 14, 36, 5, 44, 14]), P.SHAKE[3])
	Px.poly(cap, B._pv([36, 5, 44, 14, 36, 14]), P.SHAKE[2])
	Px.line(cap, 29, 13, 35, 6, P.SHAKE[4])
	Px.rect(cap, 28, 13, 16, 1, P.SHAKE[1])
	B._stamp(im, cap)
	var fin := B._lay(im)
	Px.rect(fin, 35, 2, 2, 3, w[2])
	Px.put(fin, 35, 2, w[3])
	B._stamp(im, fin)
	_steps(im, 90)
	_bench(im)
	return im

## Thatched infirmary (stage 0): limewash in an oak frame under a deep thatch with a half-hipped
## cross gable over the entrance bay, the painted green cross roundel in its gable.
static func _clinic0(seed: int) -> Image:
	var r := Px.rng(seed, 413)
	var im := B._canvas(2, 2, B.R2)
	var lw: Array = P.LIMEWASH
	var w: Array = P.WOOD
	# main walls first: the thatch eave hangs over their top
	var wall := B._lay(im)
	Px.rect(wall, 8, 61, 56, 28, lw[2])
	for _i in 20:
		Px.put(wall, r.randi_range(10, 60), r.randi_range(66, 86), lw[3])
	for _i in 8:
		Px.put(wall, r.randi_range(10, 60), r.randi_range(66, 86), lw[1])
	B._post(wall, 8, 61, 3, 28, w)
	B._post(wall, 61, 61, 3, 28, w)
	Px.rect(wall, 8, 86, 56, 3, w[2])
	Px.rect(wall, 8, 86, 56, 1, w[3])
	for wx: int in [12, 53]:
		B._window0(wall, wx, 67, 7, 6, 0)
	B._rubble(wall, 7, 89, 58, 5, r)
	B._stamp(im, wall)
	B._thatch_roof(im, B._pv([15, 24, 57, 24, 70, 61, 2, 61]), P.THATCH, seed)
	_pole(im, "clinic", 40)
	B._thatch_roof(im, B._pv([33, 17, 39, 17, 60, 54, 12, 54]), P.THATCH, seed + 2)
	# entrance bay: limewashed gable (clipped by the half-hip) and walls, oak frame, the green cross
	var bay := B._lay(im)
	Px.poly(bay, B._pv([33, 28, 39, 28, 52, 51, 20, 51]), lw[2])
	Px.rect(bay, 21, 51, 30, 38, lw[2])
	Px.rect(bay, 21, 51, 1, 38, lw[3])
	Px.rect(bay, 50, 51, 1, 38, lw[1])
	B._post(bay, 21, 51, 3, 38, w)
	B._post(bay, 48, 51, 3, 38, w)
	B._box(bay, 21, 51, 30, 3, w[3], w[2], w[1])
	Px.rect(bay, 21, 86, 30, 3, w[2])
	Px.rect(bay, 21, 86, 30, 1, w[3])
	_green_cross(bay, 36.0, 42.0)
	# door: oak casing, green planks, iron hinges and latch
	B._box(bay, 29, 68, 14, 21, w[3], w[2], w[1])
	B._vboards(bay, 31, 70, 10, 19, P.STAMINA, 1, 5, r)
	Px.rect(bay, 31, 73, 6, 1, P.METAL[1])
	Px.rect(bay, 31, 84, 6, 1, P.METAL[1])
	Px.put(bay, 39, 79, P.METAL[3])
	# iron lanterns either side of the door
	for lx: int in [24, 45]:
		Px.rect(bay, lx, 68, 3, 1, P.METAL[2])
		Px.rect(bay, lx, 69, 3, 4, P.FIRE[3])
		Px.rect(bay, lx + 2, 69, 1, 4, P.FIRE[2])
		Px.rect(bay, lx, 73, 3, 1, P.METAL[1])
		Px.put(bay, lx + 1, 67, P.METAL[1])
	B._stamp(im, bay)
	# shake hood over the door
	var hood := B._lay(im)
	B._box(hood, 27, 64, 18, 3, P.SHAKE[3], P.SHAKE[2], P.SHAKE[1])
	B._stamp(im, hood)
	for hx: int in [9, 51]:
		var herbs := B._lay(im)
		_herb_box(herbs, hx, 80, seed + hx)
		B._stamp(im, herbs)
	_steps(im, 89)
	_apothecary(im)
	return im

## Medieval stone college (stage 0): rubble sandstone wings under oak shakes, a crenellated tower behind
## the ridge, a gabled porch with a pointed oak door and the brass open book, lancets, crimson banners.
static func _university0(seed: int) -> Image:
	var r := Px.rng(seed, 412)
	var sp: Array = SPEC["university"]
	var im := B._canvas(sp[0], sp[1], sp[2])
	var s: Array = P.SANDSTONE
	# the tower, drawn first so the wing roof covers its foot
	var tw := B._lay(im)
	B._masonry(tw, 38, 40, 28, 40, r, 4, s)
	B._post(tw, 38, 40, 3, 40, s)
	B._post(tw, 63, 40, 3, 40, s)
	Px.rect(tw, 37, 38, 30, 2, s[1])
	for cx in range(37, 67, 3):
		Px.rect(tw, cx, 38, 2, 1, s[3])
	B._box(tw, 36, 32, 32, 6, s[4], s[3], s[1])
	for mx: int in [36, 45, 54, 63]:
		B._box(tw, mx, 27, 5, 5, s[4], s[3], s[1])
	# louvred belfry lancets, a string course, a glazed lancet below
	for lx: int in [44, 55]:
		_pointed(tw, lx - 1, 43, 7, 14, s[4])
		_pointed(tw, lx, 44, 5, 12, P.INK_SOFT)
		for ly in range(48, 56, 2):
			Px.rect(tw, lx, ly, 5, 1, P.WOOD[1])
	Px.rect(tw, 38, 57, 28, 1, s[4])
	Px.rect(tw, 38, 58, 28, 1, s[1])
	_lancet(tw, 47, 60, 10, 14)
	B._stamp(im, tw)
	# wing roof: oak shakes, ridge
	var roof := B._lay(im)
	B._shingles(roof, B._pv([16, 78, 88, 78, 100, 100, 4, 100]), P.SHAKE, 3, 4, 5, seed)
	Px.rect(roof, 15, 76, 74, 3, P.SHAKE[2])
	Px.rect(roof, 15, 76, 74, 1, P.SHAKE[4])
	B._stamp(im, roof)
	_pole(im, "university", 88)
	# wings: rubble sandstone, dressed quoins, a string course, lancets, eaves and plinth
	var wing := B._lay(im)
	B._rubble(wing, 8, 100, 88, 46, r, s)
	for k in 11:
		var qw: int = 4 if k % 2 == 0 else 2
		B._box(wing, 8, 101 + k * 4, qw, 4, s[4], s[3], s[1])
		B._box(wing, 96 - qw, 101 + k * 4, qw, 4, s[4], s[3], s[1])
	Px.rect(wing, 8, 120, 88, 2, s[3])
	Px.rect(wing, 8, 120, 88, 1, s[4])
	Px.rect(wing, 8, 122, 88, 1, s[1])
	for wx: int in [13, 85]:
		_lancet(wing, wx, 104, 6, 12)
		_lancet(wing, wx, 125, 6, 14)
	B._box(wing, 6, 98, 92, 3, s[4], s[3], s[1])
	B._box(wing, 6, 145, 92, 4, s[3], s[2], s[1])
	B._stamp(im, wing)
	for bx: int in [24, 73]:
		var ban := B._lay(im)
		_uni_banner(ban, bx, 101, 7, 28)
		B._stamp(im, ban)
	# gabled porch: coped gable with the brass open book, a moulded pointed doorway, oak door
	var po := B._lay(im)
	Px.poly(po, B._pv([33, 99, 52, 81, 71, 99]), s[2])
	Px.line(po, 34, 98, 51, 82, s[4])
	Px.poly(po, B._pv([36, 99, 52, 84, 68, 99]), s[3])
	_book(po, 46, 91)
	B._masonry(po, 36, 99, 32, 45, r, 5, s)
	_pointed(po, 43, 108, 18, 36, s[1])
	_pointed(po, 44, 109, 16, 35, s[4])
	_pointed(po, 45, 110, 14, 34, P.INK_SOFT)
	B._vboards(po, 46, 111, 12, 33, P.WOOD, 2, 4, r)
	_pointed(po, 46, 111, 12, 33, P.INK_SOFT, true)
	Px.rect(po, 46, 119, 8, 1, P.METAL[1])
	Px.rect(po, 46, 136, 8, 1, P.METAL[1])
	Px.put(po, 55, 127, P.METAL[3])
	Px.put(po, 56, 128, P.METAL[3])
	Px.put(po, 55, 129, P.METAL[2])
	B._stamp(im, po)
	var st := B._lay(im)
	B._box(st, 34, 143, 36, 3, s[4], s[3], s[1])
	B._box(st, 30, 146, 44, 4, s[4], s[3], s[1])
	B._stamp(im, st)
	return im

## Equilateral pointed (Gothic) arch, w wide and h tall at (x, y): the two arcs of radius w meet at the
## top centre. outside = paint only the two corners above the springing that lie OUTSIDE the arch
## (to trim a rectangle into the arch shape).
static func _pointed(im: Image, x: int, y: int, w: int, h: int, col: Color, outside: bool = false) -> void:
	var hh := int(round(w * 0.866))
	for k in hh:
		var dy := float(hh - k) - 0.5
		var inset := int(round(w - sqrt(maxf(w * w - dy * dy, 0.0))))
		if outside:
			Px.rect(im, x, y + k, inset, 1, col)
			Px.rect(im, x + w - inset, y + k, inset, 1, col)
		elif w - 2 * inset > 0:
			Px.rect(im, x + inset, y + k, w - 2 * inset, 1, col)
	if not outside:
		Px.rect(im, x, y + hh, w, h - hh, col)

## Glazed lancet at (x, y), w x h: dark reveal, lit glass with a shaded right half and a glint, a
## two-pixel mullion when 8+ wide, a sandstone sill.
static func _lancet(im: Image, x: int, y: int, w: int, h: int) -> void:
	_pointed(im, x - 1, y - 1, w + 2, h + 1, P.INK_SOFT)
	_pointed(im, x, y, w, h, P.FIRE[3])
	var hh := int(round(w * 0.866))
	Px.rect(im, x + w / 2, y + hh, w - w / 2, h - hh, P.FIRE[2])
	Px.put(im, x + 1, y + hh, P.FIRE[4])
	if w >= 8:
		Px.rect(im, x + w / 2 - 1, y + 2, 2, h - 2, P.WOOD[1])
		Px.rect(im, x, y + hh + (h - hh) / 2, w, 1, P.WOOD[1])
	Px.rect(im, x - 2, y + h, w + 4, 1, P.SANDSTONE[3])
	Px.rect(im, x - 2, y + h + 1, w + 4, 1, P.SANDSTONE[1])

# --- Icons (16x16) ----------------------------------------------------------------------------------------

static func _school_icon() -> Image:
	var n := 16
	var im := Px.img(n, n)
	var roof := I._poly_layer([1.5, 9.5, 8, 4, 14.5, 9.5], P.STONE[2])
	I._layer(im, roof)
	var body := Px.img(n, n)
	Px.rect(body, 3, 9, 10, 6, P.ROOF[2])
	Px.rect(body, 3, 9, 10, 1, P.ROOF[3])
	Px.rect(body, 3, 12, 10, 1, P.ROOF[1])
	Px.rect(body, 7, 11, 2, 4, P.WOOD[1])
	Px.rect(body, 4, 10, 2, 2, P.FIRE[3])
	Px.rect(body, 10, 10, 2, 2, P.FIRE[3])
	I._layer(im, body)
	var cote := Px.img(n, n)
	Px.rect(cote, 6, 2, 4, 5, P.WHITE)
	Px.rect(cote, 7, 3, 2, 3, P.BRASS[2])
	Px.put(cote, 7, 3, P.BRASS[3])
	Px.rect(cote, 6, 1, 4, 1, P.STONE[1])
	I._layer(im, cote)
	return im

static func _university_icon() -> Image:
	var n := 16
	var im := Px.img(n, n)
	var dome := Px.img(n, n)
	Px.shaded_ellipse(dome, 8.0, 8.0, 4.0, 4.0, P.CLOTH_TEAL)
	dome.fill_rect(Rect2i(0, 8, n, n - 8), CLEAR)
	Px.rect(dome, 7, 2, 2, 2, P.BRASS[2])
	I._layer(im, dome)
	var body := Px.img(n, n)
	Px.rect(body, 2, 8, 12, 5, P.SAND[2])
	Px.rect(body, 2, 8, 12, 1, P.STONE[4])
	for cx: int in [4, 7, 10]:
		Px.rect(body, cx, 9, 2, 4, P.STONE[4])
		Px.rect(body, cx + 1, 9, 1, 4, P.STONE[3])
	Px.rect(body, 2, 9, 1, 3, P.CLOTH_RED[1])
	Px.rect(body, 13, 9, 1, 3, P.CLOTH_RED[1])
	I._layer(im, body)
	var steps := Px.img(n, n)
	Px.rect(steps, 1, 13, 14, 2, P.STONE[3])
	Px.rect(steps, 1, 13, 14, 1, P.STONE[4])
	I._layer(im, steps)
	return im

static func _clinic_icon() -> Image:
	var n := 16
	var im := Px.img(n, n)
	var tile := Px.img(n, n)
	B._rrect(tile, 2, 2, 12, 12, 2.0, P.WHITE)
	Px.rect(tile, 3, 13, 10, 1, P.CANVAS[2])
	Px.rect(tile, 13, 3, 1, 10, P.CANVAS[2])
	I._layer(im, tile)
	var cross := Px.img(n, n)
	var g: Array = P.STAMINA
	Px.rect(cross, 6, 3, 4, 10, g[2])
	Px.rect(cross, 3, 6, 10, 4, g[2])
	Px.rect(cross, 6, 3, 4, 1, g[3])
	Px.rect(cross, 3, 6, 3, 1, g[3])
	Px.rect(cross, 10, 6, 3, 1, g[3])
	Px.rect(cross, 9, 3, 1, 10, g[1])
	Px.rect(cross, 3, 9, 10, 1, g[1])
	I._layer(im, cross)
	return im
