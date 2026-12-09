extends RefCounted
## Civic buildings (lane charter): the Town Hall, where the colony signs its town charter.
## Same canvas / origin / outline conventions as buildings.gd (whose helpers this file reuses through B):
## canvas = W*32 + 2*M wide, `rise` px of headroom above the footprint, origin = bottom-centre of the
## footprint. Sprites:
##   building/town_hall (+ .shadow)   3x3, canvas 104 x 141, origin (52, 139)
##   icon/town_hall                   16x16, origin (8, 8)
## Night: the hall's window glass (FIRE[2..4], as buildings.gd `_window` paints it) is registered in
## `s.windows` like buildings.gd LIT_KINDS, so the glass glows at night. No ground light pool: that needs a
## night_overlay LIT entry (outside this file).
## Look: the stage 2 house style (chunky parts, each outlined in INK, light from the top-left, 3-4 tones per
## material). Signature: a symmetric pale-stone hall under a timber-shingle hip roof, a columned portico
## with a pediment and a brass crest, a clock tower with a teal colony flag, teal banners, wide steps.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const I = preload("res://game/art/recipes/icons.gd")
const IFX = preload("res://game/art/recipes/industry_fx.gd")

const ICON_ORIGIN := Vector2i(8, 8)

static func build(s, seed: int) -> void:
	B._add(s, "building/town_hall", _town_hall(seed), 3, 3, B.R3, 50)
	s.windows["building/town_hall"] = B._window_band(s.images["building/town_hall"], s.origins["building/town_hall"])
	s.add("icon/town_hall", IFX._ink(_town_hall_icon()), ICON_ORIGIN)

# --- Shared bits ---------------------------------------------------------------------------------------

## Pale dressed stone (ashlar): the STONE ramp one step lighter, for columns, cornices, the pediment.
static func _ashlar() -> Array:
	return [P.STONE[1], P.STONE[2], P.STONE[3], P.STONE[4], P.WHITE]

## Shaded stone (the recessed portico wall), same brick layout rules as _masonry.
static func _stone_dark() -> Array:
	return [P.STONE[0], P.STONE[0], P.STONE[1], P.STONE[2], P.STONE[2]]

## Teal colony banner hanging from a brass rod: lit left column, swallow-tail foot, brass roundel.
static func _banner(im: Image, x: int, y: int, w: int, h: int) -> void:
	Px.rect(im, x, y + 1, w, h - 1, P.CLOTH_TEAL[2])
	Px.rect(im, x, y + 1, 1, h - 1, P.CLOTH_TEAL[3])
	Px.rect(im, x + w - 1, y + 1, 1, h - 1, P.CLOTH_TEAL[1])
	Px.rect(im, x, y + 3, w, 1, P.BRASS[2])
	# swallow-tail: cut a V out of the foot
	var mid := x + w / 2
	im.fill_rect(Rect2i(mid - 1, y + h - 2, 2, 1), Color(0, 0, 0, 0))
	im.fill_rect(Rect2i(mid - 2, y + h - 1, 4, 1), Color(0, 0, 0, 0))
	# roundel
	Px.rect(im, mid - 1, y + 7, 2, 3, P.BRASS[2])
	Px.put(im, mid - 1, y + 7, P.BRASS[3])
	# rod
	Px.rect(im, x - 1, y, w + 2, 1, P.BRASS[2])
	Px.put(im, x - 1, y, P.BRASS[3])

## Stone column: capital + base blocks, a lit-left shaft with one flute line.
static func _column(im: Image, x: int, y: int, h: int) -> void:
	var a := _ashlar()
	B._post(im, x, y + 3, 5, h - 6, a)
	Px.rect(im, x + 2, y + 4, 1, h - 8, a[1])
	B._box(im, x - 1, y, 7, 3, a[4], a[3], a[1])
	B._box(im, x - 1, y + h - 3, 7, 3, a[3], a[2], a[1])

# --- Town hall (3x3) -----------------------------------------------------------------------------------

## Town hall: symmetric hall of coursed stone under a timber-shingle hip roof. Centre: a columned portico
## (4 columns, double door with a lit fanlight, teal banners in the outer bays) under a pediment with a
## brass crest, a clock tower behind it flying the teal colony flag. Wings: quoins, two lit windows each.
## Wide steps in front, clipped shrubs in planters at the corners.
static func _town_hall(seed: int) -> Image:
	var r := Px.rng(seed, 160)
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, footprint rows 44..139, origin (52, 139)
	var a := _ashlar()
	# hip roof (timber shingles), ridge
	var roof := B._lay(im)
	B._shingles(roof, B._pv([18, 46, 86, 46, 101, 89, 3, 89]), P.WOOD, 2, 5, 7, seed + 11)
	Px.line(roof, 17, 47, 4, 88, P.WOOD[4])
	Px.line(roof, 87, 47, 100, 88, P.WOOD[1])
	Px.rect(roof, 3, 88, 98, 3, P.WOOD[1])
	Px.rect(roof, 4, 88, 96, 1, P.WOOD[3])
	Px.rect(roof, 3, 90, 98, 1, P.WOOD[0])
	B._stamp(im, roof)
	var ridge := B._lay(im)
	Px.rect(ridge, 17, 42, 70, 5, P.WOOD[2])
	Px.rect(ridge, 17, 42, 70, 1, P.WOOD[4])
	Px.rect(ridge, 17, 46, 70, 1, P.WOOD[1])
	for i in range(21, 84, 7):
		Px.rect(ridge, i, 43, 1, 3, P.WOOD[1])
	B._stamp(im, ridge)
	B._chimney(im, 14, 50, 8, 22)
	B._chimney(im, 82, 50, 8, 22)
	# clock tower: stone shaft, cornice, clock face, louvred belfry slit, pyramid roof, flag
	var tw := B._lay(im)
	B._masonry(tw, 43, 20, 18, 36, r, 4, a)
	Px.rect(tw, 43, 20, 1, 36, a[4])
	Px.rect(tw, 60, 20, 1, 36, a[1])
	Px.rect(tw, 43, 20, 18, 3, P.STONE[1])                        # shade under the cornice
	B._stamp(im, tw)
	var clk := B._lay(im)
	Px.shaded_ellipse(clk, 51.5, 33.5, 6.5, 6.5, P.BRASS, 1, 3)
	Px.ellipse(clk, 51.5, 33.5, 5.0, 5.0, P.CANVAS[3])
	Px.ellipse(clk, 52.0, 34.0, 4.0, 4.0, P.CANVAS[2])
	for t in [[51, 29], [51, 38], [47, 34], [56, 34]]:
		Px.put(clk, t[0], t[1], P.INK_SOFT)
	Px.rect(clk, 51, 30, 1, 4, P.INK)                               # hands: ten past twelve-ish
	Px.rect(clk, 52, 33, 3, 1, P.INK)
	Px.put(clk, 51, 33, P.BRASS[3])
	B._stamp(im, clk)
	var lv := B._lay(im)
	for lx in [46, 54]:
		Px.rect(lv, lx, 43, 4, 9, P.INK_SOFT)
		for ly in range(44, 51, 2):
			Px.rect(lv, lx, ly, 4, 1, P.WOOD[2])
		Px.ellipse(lv, lx + 1.5, 43.0, 2.0, 1.5, P.INK_SOFT)
	B._stamp(im, lv)
	var cn := B._lay(im)
	B._box(cn, 41, 17, 22, 4, a[4], a[3], a[1])
	B._stamp(im, cn)
	var tr := B._lay(im)
	B._shingles(tr, B._pv([51.5, 6, 63, 18, 40, 18]), P.WOOD, 2, 3, 4, seed + 12)
	B._shingles(tr, B._pv([51.5, 6, 51.5, 18, 40, 18]), [P.WOOD[1], P.WOOD[2], P.WOOD[3], P.WOOD[4]], 2, 3, 4, seed + 13)
	B._stamp(im, tr)
	var pole := B._lay(im)
	Px.rect(pole, 51, 0, 2, 8, P.METAL[2])
	Px.rect(pole, 51, 0, 1, 8, P.METAL[3])
	B._stamp(im, pole)
	var flag := B._lay(im)
	Px.poly(flag, B._pv([53, 1, 66, 1, 63, 3.5, 66, 6.5, 53, 6.5]), P.CLOTH_TEAL[2])
	Px.rect(flag, 53, 1, 12, 1, P.CLOTH_TEAL[3])
	Px.rect(flag, 53, 6, 10, 1, P.CLOTH_TEAL[1])
	Px.rect(flag, 56, 2, 3, 3, P.BRASS[3])
	Px.put(flag, 58, 4, P.BRASS[2])
	B._stamp(im, flag)
	# wings: coursed stone, quoins, plinth, two lit windows each under stone lintels
	var wall := B._lay(im)
	B._masonry(wall, 8, 91, 88, 41, r)
	Px.rect(wall, 8, 91, 88, 3, P.STONE[0])                       # eave shadow
	for k in 7:
		var qy := 94 + k * 5
		var wide := 6 if k % 2 == 0 else 4
		for qx in [8, 96 - wide]:
			B._box(wall, qx, qy, wide, 5, a[3], a[2], a[1])
	Px.rect(wall, 8, 110, 88, 2, a[3])                            # string course
	Px.rect(wall, 8, 111, 88, 1, a[1])
	Px.rect(wall, 7, 129, 90, 5, P.STONE[1])                      # plinth
	Px.rect(wall, 7, 129, 90, 1, P.STONE[3])
	for wx in [15, 81]:
		B._window(wall, wx, 98, 8, 9)
		B._box(wall, wx - 2, 95, 12, 3, a[4], a[3], a[1])
		B._window(wall, wx, 116, 8, 9)
		B._box(wall, wx - 2, 113, 12, 3, a[4], a[3], a[1])
	B._stamp(im, wall)
	# portico: shaded back wall, double door with a lit fanlight
	var back := B._lay(im)
	B._masonry(back, 29, 79, 46, 50, r, 5, _stone_dark())
	Px.rect(back, 29, 79, 46, 4, P.STONE[0])
	# arched doorway: pale voussoir surround, glazed sunburst fanlight over the door
	Px.ellipse(back, 51.5, 104.0, 9.5, 8.5, P.STONE[3])
	Px.rect(back, 42, 104, 20, 25, P.STONE[3])
	for k in 7:
		var va := PI + PI * (k + 0.5) / 7.0
		Px.line(back, 51 + roundi(cos(va) * 7.0), 104 + roundi(sin(va) * 6.0), 51 + roundi(cos(va) * 9.5), 104 + roundi(sin(va) * 8.5), P.STONE[1])
	Px.ellipse(back, 51.5, 104.0, 7.5, 6.5, P.INK_SOFT)
	Px.rect(back, 44, 104, 16, 1, P.INK_SOFT)
	Px.ellipse(back, 51.5, 104.5, 6.0, 5.0, P.FIRE[3])
	for gy in range(98, 105):
		for gx in range(52, 59):
			if back.get_pixel(gx, gy).is_equal_approx(P.FIRE[3]):
				back.set_pixel(gx, gy, P.FIRE[2])
	Px.put(back, 47, 101, P.FIRE[4])
	Px.put(back, 48, 100, P.FIRE[4])
	Px.rect(back, 51, 99, 2, 6, P.WOOD[1])
	Px.line(back, 50, 104, 46, 101, P.WOOD[1])
	Px.line(back, 53, 104, 57, 101, P.WOOD[1])
	Px.rect(back, 45, 104, 14, 1, P.WOOD[1])
	B._stamp(im, back)
	var door := B._lay(im)
	Px.rect(door, 45, 105, 14, 24, P.WOOD[1])
	for lx in [45, 52]:
		B._vboards(door, lx, 106, 7, 23, P.CLOTH_TEAL, 2, 3, r)
		Px.rect(door, lx, 106, 7, 1, P.CLOTH_TEAL[3])
		B._box(door, lx + 1, 109, 5, 7, P.CLOTH_TEAL[3], P.CLOTH_TEAL[2], P.CLOTH_TEAL[0])
		B._box(door, lx + 1, 119, 5, 7, P.CLOTH_TEAL[3], P.CLOTH_TEAL[2], P.CLOTH_TEAL[0])
	Px.rect(door, 51, 106, 1, 23, P.INK_SOFT)
	Px.rect(door, 49, 117, 2, 2, P.BRASS[3])
	Px.rect(door, 53, 117, 2, 2, P.BRASS[3])
	B._stamp(im, door)
	# banners in the outer bays
	for bx in [33, 65]:
		var bn := B._lay(im)
		_banner(bn, bx, 84, 6, 22)
		B._stamp(im, bn)
	# columns
	for cx in [28, 39, 60, 71]:
		var col := B._lay(im)
		_column(col, cx, 80, 49)
		B._stamp(im, col)
	# entablature + pediment with a brass crest
	var ent := B._lay(im)
	B._box(ent, 25, 74, 54, 6, a[4], a[3], a[1])
	Px.rect(ent, 25, 77, 54, 1, a[2])
	for dx in range(28, 77, 4):
		Px.put(ent, dx, 78, a[1])
	B._stamp(im, ent)
	var ped := B._lay(im)
	Px.poly(ped, B._pv([24, 74, 51.5, 51, 79, 74]), a[3])
	Px.poly(ped, B._pv([30, 72, 51.5, 55, 73, 72]), a[2])
	Px.rect(ped, 30, 71, 43, 2, a[1])
	B._stamp(im, ped)
	var cor := B._lay(im)
	B._beam(cor, 22, 75, 51, 50, a)
	B._beam(cor, 52, 50, 81, 75, [a[0], a[1], a[2], a[3]])
	B._stamp(im, cor)
	var crest := B._lay(im)
	Px.shaded_ellipse(crest, 51.5, 64.5, 4.5, 4.5, P.BRASS, 1, 4)
	Px.ellipse(crest, 51.5, 64.5, 2.5, 2.5, P.CLOTH_TEAL[2])
	Px.put(crest, 50, 63, P.CLOTH_TEAL[3])
	Px.put(crest, 51, 64, P.BRASS[3])
	Px.put(crest, 52, 64, P.BRASS[3])
	B._stamp(im, crest)
	# steps: three wide treads
	var st := B._lay(im)
	B._box(st, 26, 129, 52, 3, a[4], a[3], a[1])
	B._box(st, 22, 132, 60, 3, a[4], a[3], a[1])
	B._box(st, 18, 135, 68, 5, a[4], a[3], a[1])
	Px.rect(st, 19, 138, 66, 1, a[2])
	B._stamp(im, st)
	# clipped shrubs in stone planters at the front corners
	for sx in [5, 87]:
		var pl := B._lay(im)
		B._box(pl, sx, 131, 12, 7, a[3], a[2], a[1])
		Px.rect(pl, sx, 133, 12, 1, a[1])
		B._stamp(im, pl)
		var bu := B._lay(im)
		Px.shaded_ellipse(bu, sx + 5.5, 126.5, 6.0, 5.5, P.LEAF, 1, 4)
		for i in 5:
			Px.put(bu, sx + 2 + (Px.hash3(i, sx, seed) % 8), 123 + (Px.hash3(i, sx, seed + 1) % 6), P.LEAF[1])
		B._stamp(im, bu)
	return im

# --- Icon -----------------------------------------------------------------------------------------------

## Town hall icon: pale columned front under a pediment with a brass crest, steps, teal flag on top.
static func _town_hall_icon() -> Image:
	var n := 16
	var im := Px.img(n, n)
	var front := Px.img(n, n)
	Px.rect(front, 2, 8, 12, 5, P.STONE[1])
	for cx in [2, 5, 10, 13]:
		Px.rect(front, cx, 8, 1, 5, P.STONE[4])
		if cx != 13:
			Px.rect(front, cx + 1, 8, 1, 5, P.STONE[3])
	Px.rect(front, 7, 9, 2, 4, P.CLOTH_TEAL[2])
	Px.put(front, 7, 9, P.CLOTH_TEAL[3])
	I._layer(im, front)
	var steps := Px.img(n, n)
	Px.rect(steps, 1, 13, 14, 2, P.STONE[3])
	Px.rect(steps, 1, 13, 14, 1, P.STONE[4])
	Px.rect(steps, 1, 14, 14, 1, P.STONE[2])
	I._layer(im, steps)
	var ped := I._poly_layer([0.5, 8, 8, 3.5, 15.5, 8], P.STONE[3])
	Px.rect(ped, 1, 7, 14, 1, P.STONE[2])
	Px.edge_light(ped, P.STONE[4], Color(0, 0, 0, 0))
	Px.put(ped, 7, 6, P.BRASS[3])
	Px.put(ped, 8, 6, P.BRASS[2])
	I._layer(im, ped)
	var flag := Px.img(n, n)
	Px.rect(flag, 7, 1, 1, 3, P.METAL[3])
	Px.rect(flag, 8, 1, 4, 2, P.CLOTH_TEAL[2])
	Px.rect(flag, 8, 1, 4, 1, P.CLOTH_TEAL[3])
	I._layer(im, flag)
	return im
