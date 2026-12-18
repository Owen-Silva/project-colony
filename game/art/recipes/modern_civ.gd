extends RefCounted
## v0.2.3 (lane v023-art-civ): the town ages with the colony. Modern ("clean and bright") variants of the homes and
## the public buildings, shown once the owner colony reaches the modern era (Tech.era_of >= 2; the renderer picks
## them, game/colony_view.gd _sprite_key). Art only: the sim, saves and every pre-modern sprite stay as they were.
##   building/shelter.m, building/house.m, building/stone_house.m      (+ .shadow; window glass registered)
##   building/school.m, building/university.m, building/clinic.m       (+ .shadow; window glass registered)
## Each variant keeps its base sprite's canvas size and origin, so everything anchored on the base stays put: the
## flag poles (civic_jobs.FLAG_POLE: the same pole-top pixel, now pale steel; the flag rect right of it kept clear),
## the housing signs and door crests (housing_marks.SIGN_AT / CREST_AT: the crest lands on a plain wall panel over
## the front door), the planted flag-pole height (colony_view.flag_spot) and the night window glow (s.windows).
## Look (industry.gd's modern block): near-white precast walls, pale steel, ICE day glass with a share of warm lit
## panes (FIRE glass: glows at night), crisp parapets, one bright accent per building; light from the top-left.
##   shelter      prefab cabin: ribbed pale-steel unit on a plinth, red standing-seam shed roof, deck, AC box
##   house        white two-storey house, timber bay, teal door under a steel canopy, pale standing-seam roof
##                with solar panels and a steel flue
##   stone_house  three-storey flats: terracotta brick bays with glass balconies, white stair core, roof garden
##   school       low white block with primary-colour spandrels and a red fascia, a red clock tower entrance
##   university   concrete colonnade with crimson book banners, ribbon-glass wings, a glass atrium and dome
##   clinic       white block over a pale-blue dado, green fascia, glazed sliding entrance, lit green-cross box

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const IA = preload("res://game/art/recipes/industry.gd")
const CJ = preload("res://game/art/recipes/civic_jobs.gd")

const SUFFIX := ".m"
const KINDS := ["shelter", "house", "stone_house", "school", "university", "clinic"]
## [footprint w, footprint h, rise, shadow depth]: the base sprite's (buildings.gd build / civic_jobs.gd SPEC).
const SPEC := {
	"shelter": [2, 2, 33, 34], "house": [2, 2, 33, 34], "stone_house": [3, 3, 44, 50],
	"school": [2, 2, 33, 32], "university": [3, 3, 56, 52], "clinic": [2, 2, 33, 34],
}

static func build(s, seed: int) -> void:
	for kind: String in KINDS:
		var sp: Array = SPEC[kind]
		var name := "building/" + kind + SUFFIX
		B._add(s, name, draw(kind, seed), sp[0], sp[1], sp[2], sp[3])
		s.windows[name] = B._window_band(s.images[name], s.origins[name])
		B._glass_safe(s.images[name], s.origins[name], s.windows[name])

## The un-outlined image (B._add outlines it and makes the shadow).
static func draw(kind: String, seed: int) -> Image:
	match kind:
		"shelter":
			return _shelter(seed)
		"house":
			return _house(seed)
		"stone_house":
			return _stone_house(seed)
		"school":
			return _school(seed)
		"university":
			return _university(seed)
		"clinic":
			return _clinic(seed)
	return Px.img(1, 1)

# --- Shared bits ---------------------------------------------------------------------------------------

## Pale steel flag pole at civic_jobs.FLAG_POLE[kind] (same geometry as civic_jobs._pole, steel not wood).
static func _pole(im: Image, kind: String, foot_y: int) -> void:
	var t: Vector2i = CJ.origin(kind) + CJ.FLAG_POLE[kind]
	var l := B._lay(im)
	Px.rect(l, t.x - 1, t.y, 1, foot_y - t.y, P.METAL[4])
	Px.rect(l, t.x, t.y, 1, foot_y - t.y, P.METAL[2])
	Px.rect(l, t.x - 1, t.y - 2, 2, 2, P.METAL[4])
	Px.put(l, t.x, t.y - 1, P.METAL[3])
	B._stamp(im, l)

## Standing-seam roof plane (a shed roof falling to the front): seams every 4 px, lit left verge, dark fascia.
static func _seam_roof(im: Image, x0: int, y0: int, x1: int, y1: int, ramp: Array) -> void:
	var l := B._lay(im)
	var n := ramp.size()
	Px.poly(l, B._pv([x0 + 1, y0, x1 - 1, y0, x1, y1, x0, y1]), ramp[n - 2])
	for sx in range(x0 + 4, x1 - 2, 4):
		Px.rect(l, sx, y0 + 1, 1, y1 - y0 - 3, ramp[n - 3])
	Px.rect(l, x0 + 1, y0, x1 - x0 - 2, 1, ramp[n - 1])
	Px.line(l, x0 + 1, y0, x0, y1, ramp[n - 1])
	Px.line(l, x1 - 1, y0, x1, y1, ramp[n - 3])
	Px.rect(l, x0, y1 - 2, x1 - x0 + 1, 3, ramp[n - 4])
	Px.rect(l, x0, y1 - 2, x1 - x0 + 1, 1, ramp[n - 3])
	B._stamp(im, l)

## Solar panel lying on a roof: dark cells on a steel frame, a pale glint top-left.
static func _solar(im: Image, x: int, y: int, w: int, h: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x, y, w, h, P.METAL[1])
	for cx in range(x + 4, x + w - 1, 4):
		Px.rect(l, cx, y + 1, 1, h - 2, P.METAL[0])
	Px.rect(l, x + 1, y + h / 2, w - 2, 1, P.METAL[0])
	Px.rect(l, x, y, w, 1, P.METAL[3])
	Px.rect(l, x, y, 1, h, P.METAL[3])
	Px.put(l, x + 2, y + 2, P.ICE[2])
	Px.put(l, x + 3, y + 2, P.ICE[1])
	Px.put(l, x + 2, y + 3, P.ICE[1])
	B._stamp(im, l)

## Vertical timber cladding (warm wood boards, lit left).
static func _timber(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x, y, w, h, P.WOOD[3])
	for bx in range(x + 3, x + w - 1, 3):
		Px.rect(im, bx, y, 1, h, P.WOOD[2])
	Px.rect(im, x, y, 1, h, P.WOOD[4])
	Px.rect(im, x + w - 1, y, 1, h, P.WOOD[2])
	Px.rect(im, x, y + h - 1, w, 1, P.WOOD[1])

## Terracotta brick panel: coursed every 3 px with staggered joints, lit left edge.
static func _brick(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x, y, w, h, P.ROOF[3])
	var k := 0
	for yy in range(y + 2, y + h, 3):
		Px.rect(im, x, yy, w, 1, P.ROOF[2])
		var off := 1 if k % 2 == 0 else 4
		for xx in range(x + off, x + w - 1, 6):
			Px.rect(im, xx, yy - 2, 1, 2, P.ROOF[2])
		k += 1
	Px.rect(im, x, y, 1, h, P.ROOF[4])
	Px.rect(im, x + w - 1, y, 1, h, P.ROOF[2])

## Front door: pale steel frame, an accent leaf with a slim glass light and a steel pull. (x, y) = leaf top-left.
static func _door(im: Image, x: int, y: int, w: int, h: int, ramp: Array) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 1, P.METAL[2])
	Px.rect(im, x - 1, y - 1, w + 2, 1, P.METAL[4])
	Px.rect(im, x, y, w, h, ramp[2])
	Px.rect(im, x, y, 1, h, ramp[3])
	Px.rect(im, x + w - 1, y, 1, h, ramp[1])
	Px.rect(im, x + 2, y + 2, 2, h - 5, P.ICE[1])
	Px.rect(im, x + 2, y + 2, 2, 1, P.ICE[2])
	Px.rect(im, x + w - 3, y + h / 2 - 1, 1, 3, P.METAL[4])

## Glass double doors (shops, schools, the clinic): steel frame, ICE leaves, a centre stile and pulls.
static func _glass_doors(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x - 1, y - 1, w + 2, h + 1, P.METAL[2])
	Px.rect(im, x - 1, y - 1, w + 2, 1, P.METAL[4])
	Px.rect(im, x, y, w, h, P.ICE[1])
	Px.rect(im, x, y + h - 2, w, 2, P.ICE[0])
	Px.rect(im, x + w / 2, y, 1, h, P.METAL[2])
	Px.line(im, x + 1, y + 4, x + 4, y + 1, P.ICE[3])
	Px.line(im, x + w / 2 + 2, y + 4, x + w / 2 + 5, y + 1, P.ICE[2])
	Px.rect(im, x + w / 2 - 2, y + h / 2, 1, 3, P.METAL[4])
	Px.rect(im, x + w / 2 + 2, y + h / 2, 1, 3, P.METAL[4])

## Slim steel canopy (outlined layer) over a door, (x, y) = top-left, 3 px deep.
static func _canopy(im: Image, x: int, y: int, w: int, ramp: Array = P.METAL) -> void:
	var l := B._lay(im)
	Px.rect(l, x, y, w, 3, ramp[2])
	Px.rect(l, x, y, w, 1, ramp[3])
	Px.rect(l, x, y + 2, w, 1, ramp[1])
	B._stamp(im, l)

## Concrete planter with a clipped shrub, (x, y) = top-left of the planter box (w x 5); the shrub sits on it.
static func _planter(im: Image, x: int, y: int, w: int) -> void:
	var l := B._lay(im)
	var c := float(x) + w * 0.5
	Px.ellipse(l, c, y - 1.5, w * 0.5 - 0.5, 3.5, P.LEAF[2])
	Px.ellipse(l, c - 1.0, y - 2.5, w * 0.5 - 2.0, 2.5, P.LEAF[3])
	Px.rect(l, int(c) - 2, y - 5, 2, 1, P.LEAF[4])
	B._box(l, x, y, w, 5, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, l)

## Street tree on a lawn corner: slim trunk, round two-tone crown. (x, y) = trunk foot.
static func _tree(im: Image, x: int, y: int, h: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x, y - h + 6, 2, h - 6, P.BARK[2])
	Px.rect(l, x, y - h + 6, 1, h - 6, P.BARK[3])
	Px.ellipse(l, x + 1.0, y - h + 3.0, 5.5, 5.0, P.LEAF[2])
	Px.ellipse(l, x - 0.5, y - h + 1.5, 3.5, 3.0, P.LEAF[3])
	Px.rect(l, x - 2, y - h - 1, 2, 1, P.LEAF[4])
	B._stamp(im, l)

## Glass balcony: a pale slab under a steel-capped glass rail, across (x, w) at slab row y.
static func _balcony(im: Image, x: int, y: int, w: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x, y - 5, w, 5, P.ICE[2])
	Px.rect(l, x, y - 5, w, 1, P.METAL[4])
	Px.rect(l, x, y - 4, 1, 4, P.METAL[3])
	Px.rect(l, x + w - 1, y - 4, 1, 4, P.METAL[2])
	Px.put(l, x + 2, y - 3, P.ICE[3])
	Px.put(l, x + 3, y - 4, P.ICE[3])
	B._box(l, x - 1, y, w + 2, 2, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, l)

## A roof-top box (stair core, plant room): pale walls, its own little flat top. (x, y) = top-left of the top.
static func _roof_box(im: Image, x: int, y: int, w: int, top: int, face: int) -> void:
	var l := B._lay(im)
	IA._wall(l, x, y + top, w, face, 0)
	Px.rect(l, x, y, w, top, P.GRAVEL[3])
	Px.rect(l, x, y, w, 1, P.WOOL[3])
	Px.rect(l, x, y, 1, top, P.WOOL[3])
	Px.rect(l, x, y + top - 1, w, 1, P.WOOL[1])
	B._stamp(im, l)

# --- Homes ---------------------------------------------------------------------------------------------
# 2x2 canvas 72 x 98: footprint x 4..67, rows 33..96 (96 = ground line), origin (36, 96).

## Prefab cabin: ribbed pale-steel unit on a concrete plinth under a red standing-seam shed roof; a deck and steps
## to the door, one big window, an AC box on the right wall.
static func _shelter(seed: int) -> Image:
	var im := B._canvas(2, 2, B.R2)
	var deck := B._lay(im)
	Px.rect(deck, 6, 86, 30, 6, P.WOOD[3])
	for bx in range(9, 36, 4):
		Px.rect(deck, bx, 86, 1, 6, P.WOOD[2])
	Px.rect(deck, 6, 86, 30, 1, P.WOOD[4])
	Px.rect(deck, 6, 91, 30, 1, P.WOOD[1])
	B._stamp(im, deck)
	var wall := B._lay(im)
	IA._clad(wall, 10, 62, 54, 26)
	Px.rect(wall, 9, 87, 56, 4, P.GRAVEL[2])
	Px.rect(wall, 9, 87, 56, 1, P.GRAVEL[3])
	IA._glass(wall, 16, 67, 14, 10, 7, 0.7, seed + 21)
	_door(wall, 36, 69, 8, 18, P.CLOTH_TEAL)
	Px.put(wall, 46, 70, P.METAL[1])
	Px.rect(wall, 46, 71, 1, 2, P.FIRE[4])
	IA._glass(wall, 51, 67, 8, 7, 8, 0.0, seed + 22)
	B._stamp(im, wall)
	var ac := B._lay(im)
	B._box(ac, 55, 77, 9, 8, P.METAL[4], P.METAL[3], P.METAL[2])
	Px.ellipse(ac, 59.5, 81.0, 2.5, 2.5, P.METAL[1])
	Px.ellipse(ac, 59.5, 81.0, 1.0, 1.0, P.METAL[2])
	B._stamp(im, ac)
	_seam_roof(im, 6, 34, 66, 64, P.ROOF)
	var flue := B._lay(im)
	IA._cyl(flue, 52, 24, 3, 12, P.METAL)
	Px.rect(flue, 51, 23, 5, 2, P.METAL[2])
	B._stamp(im, flue)
	var st := B._lay(im)
	B._box(st, 34, 92, 12, 2, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, st)
	_planter(im, 58, 90, 9)
	return im

## White two-storey house: timber bay upper right, ribbon glass, teal door under a steel canopy, pale
## standing-seam shed roof with two solar panels and a steel flue. The crest panel (CREST_AT) is the plain wall
## above the canopy.
static func _house(seed: int) -> Image:
	var im := B._canvas(2, 2, B.R2)
	var wall := B._lay(im)
	IA._wall(wall, 9, 55, 54, 37, 0)
	_timber(wall, 44, 55, 19, 18)
	Px.rect(wall, 9, 73, 54, 1, P.WOOL[1])
	Px.rect(wall, 9, 74, 54, 1, P.WOOL[3])
	IA._glass(wall, 13, 59, 16, 8, 6, 0.5, seed + 11)
	IA._glass(wall, 48, 59, 11, 8, 6, 0.7, seed + 12)
	IA._glass(wall, 13, 78, 15, 10, 5, 0.6, seed + 13)
	IA._glass(wall, 47, 78, 12, 9, 6, 0.3, seed + 14)
	_door(wall, 32, 77, 9, 14, P.CLOTH_TEAL)
	Px.put(wall, 43, 78, P.METAL[1])
	Px.rect(wall, 43, 79, 1, 2, P.FIRE[4])
	B._stamp(im, wall)
	var step := B._lay(im)
	B._box(step, 29, 91, 15, 3, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, step)
	_canopy(im, 29, 73, 15)
	var flue := B._lay(im)
	IA._cyl(flue, 56, 4, 4, 14, P.METAL)
	Px.rect(flue, 55, 3, 6, 2, P.METAL[2])
	Px.rect(flue, 55, 3, 6, 1, P.METAL[4])
	B._stamp(im, flue)
	_seam_roof(im, 4, 14, 68, 57, P.METAL)
	_solar(im, 10, 21, 21, 15)
	_solar(im, 34, 21, 17, 15)
	_planter(im, 60, 90, 9)
	return im

# 3x3 canvas 104 x 141: footprint x 4..99, rows 44..139, origin (52, 139).

## Three-storey flats: terracotta brick bays with glass balconies either side of a white stair core; the door
## (canopy) at the core's foot, the crest panel (CREST_AT) above it; a flat roof with a stair box, a roof garden,
## an HVAC box and solar panels.
static func _stone_house(seed: int) -> Image:
	var im := B._canvas(3, 3, B.R3)
	var wall := B._lay(im)
	IA._wall(wall, 8, 62, 88, 74, 0)
	_brick(wall, 8, 62, 30, 72)
	_brick(wall, 66, 62, 30, 72)
	for fy in [86, 110]:
		Px.rect(wall, 8, fy, 88, 2, P.WOOL[3])
		Px.rect(wall, 8, fy + 2, 88, 1, P.GRAVEL[3])
	Px.rect(wall, 8, 133, 88, 3, P.GRAVEL[3])
	Px.rect(wall, 8, 135, 88, 1, P.GRAVEL[2])
	var i := 0
	for fy in [66, 90, 114]:
		for wx in [13, 71]:
			IA._glass(wall, wx, fy, 20, 12, 5, 0.55, seed + 30 + i)
			i += 1
		if fy < 110:
			IA._glass(wall, 41, fy + 1, 5, 14, 5, 0.6, seed + 40 + i)
			IA._glass(wall, 58, fy + 1, 5, 14, 5, 0.6, seed + 41 + i)
	_door(wall, 47, 118, 10, 16, P.CLOTH_TEAL)
	IA._glass(wall, 40, 119, 4, 10, 4, 1.0, seed + 50)
	IA._glass(wall, 60, 119, 4, 10, 4, 1.0, seed + 51)
	B._stamp(im, wall)
	for fy in [80, 104]:
		_balcony(im, 11, fy, 24)
		_balcony(im, 69, fy, 24)
	_canopy(im, 42, 113, 20)
	var steps := B._lay(im)
	B._box(steps, 42, 134, 20, 3, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._box(steps, 39, 137, 26, 2, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, steps)
	var roof := B._lay(im)
	IA._roof_flat(roof, 4, 30, 96, 34, P.METAL)
	B._stamp(im, roof)
	_roof_box(im, 64, 14, 22, 6, 16)
	_solar(im, 12, 36, 18, 11)
	_solar(im, 33, 36, 18, 11)
	IA._hvac(im, 70, 40, 12, 9)
	for k in 4:
		_planter(im, 12 + k * 20, 56, 13)
	return im

# --- Public buildings ----------------------------------------------------------------------------------

## School: a low white block with ribbon windows over primary-colour spandrels and a red fascia; a red clock tower
## over the glass entrance with three letter blocks on its canopy. Steel pole back-left (flag rect kept clear).
static func _school(seed: int) -> Image:
	var im := B._canvas(2, 2, B.R2)
	_pole(im, "school", 44)
	var wall := B._lay(im)
	IA._wall(wall, 5, 58, 62, 34, 0)
	var acc := [P.BRASS[3], P.CLOTH_TEAL[2], P.CLOTH_RED[2], P.STAMINA[2]]
	var i := 0
	for wx in [8, 48]:
		IA._glass(wall, wx, 61, 16, 8, 4, 0.5, seed + 60 + i)
		IA._glass(wall, wx, 78, 16, 9, 4, 0.6, seed + 62 + i)
		for k in 4:
			Px.rect(wall, wx + k * 4, 71, 4, 4, acc[(k + i) % 4])
		Px.rect(wall, wx, 71, 16, 1, P.WOOL[3])
		i += 1
	B._stamp(im, wall)
	var roof := B._lay(im)
	IA._roof_flat(roof, 2, 38, 68, 22, P.CLOTH_RED)
	B._stamp(im, roof)
	IA._hvac(im, 52, 42, 11, 8)
	# clock tower entrance
	var tw := B._lay(im)
	Px.rect(tw, 25, 30, 22, 6, P.GRAVEL[3])
	Px.rect(tw, 25, 30, 22, 1, P.WOOL[3])
	Px.rect(tw, 25, 30, 1, 6, P.WOOL[3])
	Px.rect(tw, 26, 36, 20, 56, P.CLOTH_RED[2])
	Px.rect(tw, 26, 36, 1, 56, P.CLOTH_RED[3])
	Px.rect(tw, 45, 36, 1, 56, P.CLOTH_RED[1])
	Px.rect(tw, 26, 36, 20, 1, P.CLOTH_RED[3])
	Px.rect(tw, 26, 58, 20, 34, P.WOOL[2])
	Px.rect(tw, 26, 58, 1, 34, P.WOOL[3])
	Px.rect(tw, 45, 58, 1, 34, P.GRAVEL[3])
	_glass_doors(tw, 29, 74, 14, 18)
	IA._glass(tw, 29, 61, 14, 7, 7, 1.0, seed + 64)
	B._stamp(im, tw)
	var ck := B._lay(im)
	Px.ellipse(ck, 36.0, 46.5, 7.0, 7.0, P.METAL[2])
	Px.ellipse(ck, 36.0, 46.5, 6.0, 6.0, P.WOOL[3])
	for k in 4:
		var a := k * PI * 0.5
		Px.put(ck, 36 + roundi(cos(a) * 5.0), 46 + roundi(sin(a) * 5.0), P.METAL[1])
	Px.rect(ck, 36, 42, 1, 5, P.INK)
	Px.rect(ck, 36, 46, 4, 1, P.INK)
	B._stamp(im, ck)
	_canopy(im, 27, 70, 18, P.CLOTH_RED)
	var abc := B._lay(im)
	for k in 3:
		B._box(abc, 29 + k * 5, 66, 4, 4, acc[k], acc[k], P.INK_SOFT)
		Px.put(abc, 30 + k * 5, 67, P.WOOL[3])
	B._stamp(im, abc)
	var step := B._lay(im)
	B._box(step, 26, 92, 20, 3, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, step)
	_planter(im, 6, 91, 11)
	_planter(im, 55, 91, 11)
	return im

# University 3x3: canvas 104 x 153, footprint rows 56..151, origin (52, 151).

## University: ribbon-glass concrete wings over a pale colonnade (crimson book banners on the two entrance
## columns), a glass atrium in the middle rising to a ribbed glass dome. Steel pole back-left, flag rect clear.
static func _university(seed: int) -> Image:
	var im := B._canvas(3, 3, 56)
	_pole(im, "university", 82)
	var wall := B._lay(im)
	IA._wall(wall, 5, 92, 94, 56, 0)
	for fy in [96, 113]:
		IA._glass(wall, 9, fy, 26, 10, 4, 0.5, seed + 70 + fy)
		IA._glass(wall, 69, fy, 26, 10, 4, 0.5, seed + 71 + fy)
		Px.rect(wall, 5, fy + 13, 94, 1, P.WOOL[1])
	# colonnade: a recessed dark glass ground floor behind pale columns
	Px.rect(wall, 5, 128, 94, 18, P.GRAVEL[1])
	IA._glass(wall, 8, 132, 88, 12, 6, 0.45, seed + 75)
	Px.rect(wall, 5, 127, 94, 2, P.WOOL[3])
	B._stamp(im, wall)
	var cols := B._lay(im)
	for cx in [6, 18, 30, 68, 80, 92]:
		B._post(cols, cx, 129, 5, 18, [P.GRAVEL[2], P.GRAVEL[3], P.WOOL[2], P.WOOL[3]])
	B._stamp(im, cols)
	var roof := B._lay(im)
	IA._roof_flat(roof, 2, 64, 100, 30, P.CLOTH_RED)
	B._stamp(im, roof)
	IA._hvac(im, 80, 70, 13, 9)
	_solar(im, 12, 70, 20, 11)
	# atrium: a glass box through the roof, its own parapet, the dome on top
	var at := B._lay(im)
	Px.rect(at, 36, 70, 32, 6, P.GRAVEL[3])
	Px.rect(at, 36, 70, 32, 1, P.WOOL[3])
	Px.rect(at, 36, 70, 1, 6, P.WOOL[3])
	Px.rect(at, 37, 76, 30, 71, P.METAL[2])
	IA._glass(at, 39, 78, 26, 46, 5, 0.35, seed + 76)
	for gy in range(86, 124, 9):
		Px.rect(at, 39, gy, 26, 1, P.METAL[2])
	_glass_doors(at, 44, 129, 16, 18)
	B._stamp(im, at)
	var dome := B._lay(im)
	Px.ellipse(dome, 52.0, 70.0, 14.0, 13.0, P.ICE[1])
	Px.rect(dome, 37, 70, 31, 14, CJ.CLEAR)
	Px.ellipse(dome, 48.0, 64.0, 7.0, 5.0, P.ICE[2])
	Px.ellipse(dome, 46.0, 62.0, 3.0, 2.0, P.ICE[3])
	for k in 5:
		var t := (k + 1) / 6.0
		var a := PI + PI * t
		Px.line(dome, 52, 70, 52 + roundi(cos(a) * 13.0), 70 + roundi(sin(a) * 12.0), P.METAL[3])
	Px.rect(dome, 38, 68, 29, 2, P.METAL[3])
	Px.rect(dome, 50, 55, 4, 3, P.METAL[4])
	Px.rect(dome, 51, 52, 2, 3, P.METAL[3])
	B._stamp(im, dome)
	CJ._uni_banner(im, 31, 112, 7, 15)
	CJ._uni_banner(im, 66, 112, 7, 15)
	var step := B._lay(im)
	B._box(step, 28, 147, 48, 3, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, step)
	return im

## Clinic: white block over a pale-blue dado, green fascia, ribbon glass, a glazed sliding entrance under a green
## canopy, a lit green-cross box on a steel pylon at the front-right of the roof. Pole back-left, flag rect clear.
static func _clinic(seed: int) -> Image:
	var im := B._canvas(2, 2, B.R2)
	_pole(im, "clinic", 40)
	var wall := B._lay(im)
	IA._wall(wall, 6, 56, 60, 36, 0)
	Px.rect(wall, 6, 80, 60, 10, P.ICE[2])
	Px.rect(wall, 6, 80, 60, 1, P.ICE[3])
	Px.rect(wall, 6, 89, 60, 1, P.ICE[1])
	IA._glass(wall, 9, 60, 54, 9, 6, 0.5, seed + 80)
	IA._glass(wall, 9, 74, 14, 9, 7, 0.6, seed + 81)
	IA._glass(wall, 49, 74, 14, 9, 7, 0.6, seed + 82)
	_glass_doors(wall, 27, 74, 18, 18)
	B._stamp(im, wall)
	var roof := B._lay(im)
	IA._roof_flat(roof, 3, 34, 66, 24, P.STAMINA)
	B._stamp(im, roof)
	IA._hvac(im, 10, 38, 12, 9)
	_canopy(im, 24, 70, 24, P.STAMINA)
	var pyl := B._lay(im)
	Px.rect(pyl, 56, 34, 2, 14, P.METAL[3])
	Px.rect(pyl, 57, 34, 1, 14, P.METAL[2])
	B._box(pyl, 47, 18, 19, 18, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, pyl)
	CJ._green_cross(im, 56.5, 26.5)
	var st := B._lay(im)
	B._box(st, 24, 92, 24, 3, P.WOOL[3], P.WOOL[2], P.GRAVEL[3])
	B._stamp(im, st)
	_planter(im, 7, 91, 11)
	_planter(im, 54, 91, 11)
	return im
