extends RefCounted
## v0.2.3 outposts art (lane v023-outart, 2026-12-14). The 2x2 outpost (sim kind "outpost") was the last building
## with no sprite of its own. It is a trading / supply post that ages with the town like the Art.AGED kinds
## (Art.AGED_MORE; colony_view._sprite_key picks building/outpost.m once the owner colony is modern, Tech.era_of >= 2):
##   building/outpost      eras 0-1: a log palisade round a packed-earth yard, a log storehouse under a red shingle
##                         roof with a lit window, an open gate between two lantern posts, barrels, a crate and
##                         sacks, and a tall pole flying a gold claim standard (the gold of its claim ring).
##   building/outpost.m    era 2+: a terracotta brick depot (lit office glass, a teal roll-up loading bay half up over
##                         a concrete dock with a hazard edge) in a pale concrete yard behind a steel mesh fence, a
##                         yellow tower jib crane lowering a crate, a street lamp at the front, drums and sacks, and the
##                         same gold standard on a pale steel pole on the depot roof.
## Both share the 2x2 canvas 72 x 98 (footprint x 4..67, rows 33..96, origin (36, 96)), so the claim ring, the planted
## family pennant (colony_view.flag_spot, front-left) and the selection box sit the same on either. Each registers its
## FIRE window glass (s.windows; the grade shader makes it glow at night) and night_overlay LIT["outpost"] lays the
## lantern / street-lamp pool in front of the gate. Light from the top-left, 1 px INK part outlines (buildings.gd).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")
const IA = preload("res://game/art/recipes/industry.gd")
const MC = preload("res://game/art/recipes/modern_civ.gd")

const KIND := "outpost"
const DEPTH := 34          # ground-shadow depth (as the 2x2 homes)

static func build(s, seed: int) -> void:
	var base := "building/" + KIND
	B._add(s, base, _trading_post(seed), 2, 2, B.R2, DEPTH)
	s.windows[base] = B._window_band(s.images[base], s.origins[base])
	var mod := base + MC.SUFFIX
	B._add(s, mod, _depot(seed), 2, 2, B.R2, DEPTH)
	s.windows[mod] = B._window_band(s.images[mod], s.origins[mod])

# --- Shared bits ---------------------------------------------------------------------------------------

## One sharpened palisade log, (x, base) = left foot, w wide, h tall: wood body lit left / dark right, a pale cut
## point on top, the odd knot. Its own layer, so neighbouring logs keep an ink line between them.
static func _pale(im: Image, x: int, base: int, w: int, h: int, k: int) -> void:
	var l := B._lay(im)
	var top := base - h
	# look-lk2: unpeeled stakes (bark ramp: lit left, shaded right) with a hewn point, so the palisade frames the
	# peeled-log storehouse instead of melting into it
	Px.rect(l, x, top + 2, w, h - 2, P.BARK[2])
	Px.rect(l, x, top + 2, 1, h - 2, P.BARK[3])
	Px.rect(l, x + w - 1, top + 2, 1, h - 2, P.BARK[1])
	Px.rect(l, x + 1, top, w - 2, 1, P.PLANK[3])
	Px.rect(l, x, top + 1, w, 1, P.PLANK[2])
	Px.put(l, x, top + 1, P.PLANK[3])
	Px.put(l, x + w - 1, top + 1, P.PLANK[1])
	Px.rect(l, x, top + 2, w, 1, P.BARK[1])               # bark lip under the hewn point
	if h > 12:
		var ky := top + 5 + (k * 7) % (h - 9)
		Px.put(l, x + 1 + k % maxi(w - 2, 1), ky, P.BARK[0])
		Px.put(l, x + 1 + (k + 1) % maxi(w - 2, 1), ky + 6 - (k % 3), P.BARK[3])
	B._stamp(im, l)

## Horizontal rail (2 px) across a run of logs, outlined.
static func _rail(im: Image, x0: int, x1: int, y: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x0, y, x1 - x0, 2, P.WOOD[1])
	Px.rect(l, x0, y, x1 - x0, 1, P.WOOD[2])
	B._stamp(im, l)

## Gold claim standard (the colour of the claim ring) waving right from a pole whose right edge is at x - 2: brass
## cloth with a lit top hem, folds shaded by the wave, a red roundel. BRASS[4] stays out of it (it reads as lit glass
## to the grade shader, and the flag must not glow).
static func _standard(im: Image, x: int, y: int, w: int, h: int) -> void:
	var l := B._lay(im)
	for cx in w:
		var dy := roundi(sin(cx * 0.62) * 1.3)
		var body: Color = P.BRASS[2] if cos(cx * 0.62) < -0.35 else P.BRASS[3]
		Px.rect(l, x + cx, y + dy, 1, h, body)
		Px.put(l, x + cx, y + dy + h - 1, P.BRASS[1])
		if cx < w - 1:
			Px.put(l, x + cx, y + dy, P.WOOL[3] if body == P.BRASS[3] else P.BRASS[3])
	var mx := x + w / 2
	var my := y + roundi(sin((w / 2) * 0.62) * 1.3) + h / 2
	Px.rect(l, mx - 1, my - 1, 3, 3, P.CLOTH_RED[2])
	Px.put(l, mx - 1, my - 1, P.CLOTH_RED[3])
	Px.put(l, mx + 1, my + 1, P.CLOTH_RED[1])
	B._stamp(im, l)

# --- Eras 0-1: the trading post ------------------------------------------------------------------------

## Log trading post inside a palisade (see the file header).
static func _trading_post(seed: int) -> Image:
	var r := Px.rng(seed, 140)
	var im := B._canvas(2, 2, B.R2)
	# packed-earth yard + two wheel ruts in from the gate
	B._dirt_pad(im, 6, 54, 60, 41, seed + 7)
	for rx in [29, 39]:
		Px.rect(im, rx, 86, 1, 8, P.DIRT[1])
		Px.rect(im, rx + 1, 87, 1, 6, P.DIRT[3])
	# back palisade (seen from inside: the rail shows), 13 logs
	for i in 13:
		_pale(im, 4 + i * 5, 58, 4, 25 + Px.hash3(i, seed, 61) % 3, i)
	_rail(im, 4, 68, 46)
	# side palisades running to the front: overlapping logs, back to front
	for side in [4, 63]:
		for k in 7:
			_pale(im, side, 62 + k * 4, 4, 21 + Px.hash3(k, side, seed) % 3, k + side)
	# flag pole (back-right of the yard) + the gold claim standard
	var pole := B._lay(im)
	Px.rect(pole, 56, 6, 1, 66, P.WOOD[3])
	Px.rect(pole, 57, 6, 1, 66, P.WOOD[1])
	Px.rect(pole, 55, 3, 3, 3, P.BRASS[3])
	Px.put(pole, 55, 3, P.WOOL[3])
	Px.put(pole, 57, 5, P.BRASS[1])
	B._stamp(im, pole)
	_standard(im, 59, 7, 10, 9)
	# storehouse: walls of peeled logs (6 courses), stone footing, plank door with iron straps, lit window
	var wall := B._lay(im)
	# look-lk2: peeled logs in the wood ramp (lit crown, body, shaded underside, a check crack and knots)
	for i in 6:
		var y := 60 + i * 4
		Px.rect(wall, 11, y, 35, 4, P.WOOD[2])
		Px.rect(wall, 11, y, 35, 1, P.WOOD[4])
		Px.rect(wall, 11, y + 1, 35, 1, P.WOOD[3])
		Px.rect(wall, 11, y + 3, 35, 1, P.WOOD[1])
		var cx := 13 + Px.hash3(i, 9, seed) % 20
		Px.rect(wall, cx, y + 2, 5 + i % 3, 1, P.WOOD[1])
		for k in 2:
			Px.put(wall, 14 + Px.hash3(i, k, seed) % 29, y + 1 + k % 2, P.WOOD[0])
	B._stone_course(wall, 10, 84, 37, 3, r)
	Px.rect(wall, 27, 67, 12, 17, P.WOOD[0])
	B._vboards(wall, 28, 68, 10, 16, P.PLANK, 2, 5, r)
	Px.rect(wall, 28, 71, 10, 1, P.METAL[1])
	Px.rect(wall, 28, 79, 10, 1, P.METAL[1])
	Px.put(wall, 35, 75, P.METAL[3])
	Px.rect(wall, 26, 86, 14, 2, P.PLANK[2])
	Px.rect(wall, 26, 86, 14, 1, P.PLANK[3])
	B._window(wall, 16, 68, 7, 6)
	for i in 6:
		B._log_end(wall, 11.0, 62.0 + i * 4, 2.2)
		B._log_end(wall, 45.0, 62.0 + i * 4, 2.2)
	B._stamp(im, wall)
	# red shingle hip roof, ridge cap, stone chimney
	var roof := B._lay(im)
	B._shingles(roof, B._pv([18, 24, 39, 24, 48, 63, 9, 63]), P.ROOF, 2, 4, 5, seed + 3)
	Px.line(roof, 17, 25, 9, 62, P.ROOF[3])
	Px.line(roof, 40, 25, 48, 62, P.ROOF[1])
	Px.rect(roof, 9, 61, 40, 3, P.WOOD[2])
	Px.rect(roof, 9, 61, 40, 1, P.WOOD[3])
	Px.rect(roof, 9, 63, 40, 1, P.WOOD[1])
	B._stamp(im, roof)
	var ridge := B._lay(im)
	Px.rect(ridge, 17, 21, 23, 4, P.ROOF[1])
	Px.rect(ridge, 17, 21, 23, 1, P.ROOF[3])
	for i in range(21, 38, 5):
		Px.rect(ridge, i, 22, 1, 3, P.ROOF[0])
	B._stamp(im, ridge)
	B._chimney(im, 31, 10, 6, 14)
	# yard: barrel, crate, sacks
	var b1 := B._lay(im)
	B._barrel(b1, 47, 69, 9, 12)
	B._stamp(im, b1)
	var c1 := B._lay(im)
	B._crate_box(c1, 52, 72, 10, 10, 4, r)
	B._stamp(im, c1)
	var sk := B._lay(im)
	B._sack(sk, 43.5, 91.0, 8.0, 8.0)
	B._stamp(im, sk)
	# front: low palisade stubs left and right of the open gate, two square gate posts with lanterns
	for i in 3:
		_pale(im, 4 + i * 5, 95, 4, 14 + Px.hash3(i, seed, 63) % 3, i + 3)
		_pale(im, 53 + i * 5, 95, 4, 14 + Px.hash3(i, seed, 64) % 3, i + 9)
	for gx in [19, 47]:
		var gp := B._lay(im)
		B._post(gp, gx, 71, 5, 24, P.WOOD)
		Px.rect(gp, gx - 1, 69, 7, 2, P.WOOD[3])
		Px.rect(gp, gx - 1, 70, 7, 1, P.WOOD[1])
		B._stamp(im, gp)
		_lantern(im, gx + 2, 63)
	_pelt(im, 11, 86)
	return im

## Look-lk2: a beaver pelt laced into a willow hoop, leaning on the front-left palisade (furs are what the
## post trades in). Bark pales behind it, so the pale hide reads at 1x.
static func _pelt(im: Image, cx: int, cy: int) -> void:
	var l := B._lay(im)
	Px.ellipse(l, cx + 0.5, cy + 0.5, 5.0, 6.0, P.WOOD[3])          # hoop
	Px.ellipse(l, cx + 0.5, cy + 0.5, 4.0, 5.0, P.WOOD[1])
	Px.ellipse(l, cx + 0.5, cy + 0.5, 3.2, 4.2, P.LEATHER[2])       # hide (flesh side)
	Px.rect(l, cx - 2, cy - 3, 3, 1, P.LEATHER[3])
	Px.rect(l, cx - 3, cy - 2, 1, 4, P.LEATHER[3])
	Px.rect(l, cx + 3, cy, 1, 3, P.LEATHER[1])
	Px.rect(l, cx - 1, cy + 4, 3, 1, P.LEATHER[1])
	for d in [Vector2i(0, -5), Vector2i(-4, 0), Vector2i(4, 0), Vector2i(0, 5)]:
		Px.put(l, cx + d.x, cy + d.y, P.PLANK[3])                       # lacing
	B._stamp(im, l)

static var _mesh_img: Image = null

## Look-lk2: the depot's chain-link mesh (x 6..66, y 37..51 diamonds), built once and blended: same pixels as the
## old per-pixel put loop, a fraction of the build time.
static func _mesh() -> Image:
	if _mesh_img == null:
		var m := Px.img(61, 15)
		for xx in range(6, 67):
			for yy in range(37, 52):
				if (xx + yy) % 4 == 0 or (xx - yy + 400) % 4 == 0:
					Px.put(m, xx - 6, yy - 37, P.METAL[2])
		_mesh_img = m
	return _mesh_img

## Iron lantern standing on a post top: cap + ring, FIRE glass (glows at night), base plate. (cx, top) = cap centre.
static func _lantern(im: Image, cx: int, top: int) -> void:
	var l := B._lay(im)
	Px.put(l, cx, top - 1, P.METAL[2])
	Px.rect(l, cx - 2, top, 5, 1, P.METAL[1])
	Px.rect(l, cx - 2, top + 1, 5, 4, P.METAL[1])
	Px.rect(l, cx - 1, top + 1, 3, 4, P.FIRE[3])
	Px.put(l, cx - 1, top + 1, P.FIRE[4])
	Px.put(l, cx, top + 2, P.FIRE[4])
	Px.rect(l, cx - 1, top + 4, 3, 1, P.FIRE[2])
	Px.rect(l, cx - 2, top + 5, 5, 1, P.METAL[2])
	B._stamp(im, l)

# --- Era 2+: the supply depot --------------------------------------------------------------------------

## Brick supply depot with a crane (see the file header).
static func _depot(seed: int) -> Image:
	var r := Px.rng(seed, 141)
	var im := B._canvas(2, 2, B.R2)
	# pale concrete yard with saw-cut joints and a yellow loading line
	B._rrect(im, 5, 50, 62, 46, 3.0, P.GRAVEL[2])
	B._rrect(im, 6, 51, 60, 44, 2.0, P.GRAVEL[3])
	for jx in [21, 37, 53]:
		Px.rect(im, jx, 52, 1, 42, P.GRAVEL[2])
	Px.rect(im, 7, 74, 58, 1, P.GRAVEL[2])
	Px.rect(im, 8, 52, 1, 42, P.WOOL[3])
	Px.rect(im, 22, 93, 26, 1, P.BRASS[3])
	# steel mesh fence along the back
	im.blend_rect(_mesh(), Rect2i(0, 0, 61, 15), Vector2i(6, 37))
	Px.rect(im, 6, 36, 61, 1, P.METAL[3])
	for fx in range(6, 67, 10):
		var fp := B._lay(im)
		Px.rect(fp, fx, 35, 2, 18, P.METAL[3])
		Px.rect(fp, fx + 1, 35, 1, 18, P.METAL[2])
		B._stamp(im, fp)
	# depot: flat roof (teal fascia), brick front, concrete lintel band
	var roof := B._lay(im)
	IA._roof_flat(roof, 5, 30, 46, 29, P.CLOTH_TEAL)
	B._stamp(im, roof)
	MC._roof_box(im, 10, 36, 9, 3, 4)
	MC._roof_box(im, 34, 40, 7, 2, 3)
	var wall := B._lay(im)
	MC._brick(wall, 5, 59, 46, 27)
	Px.rect(wall, 5, 59, 46, 2, P.WOOL[2])
	Px.rect(wall, 5, 59, 46, 1, P.WOOL[3])
	Px.rect(wall, 5, 84, 46, 2, P.GRAVEL[2])
	# office glass (some panes lit), side door
	IA._glass(wall, 9, 66, 11, 7, 5, 0.75, seed + 5)
	Px.rect(wall, 8, 74, 13, 1, P.WOOL[2])
	MC._door(wall, 43, 69, 6, 15, P.CLOTH_TEAL)
	# roll-up loading bay, half up: dark interior with a pallet of boxes
	Px.rect(wall, 24, 66, 16, 20, P.INK_SOFT)
	Px.rect(wall, 24, 76, 16, 10, P.STONE[0])
	Px.rect(wall, 27, 79, 9, 6, P.WOOD[1])
	Px.rect(wall, 27, 79, 9, 1, P.WOOD[2])
	Px.rect(wall, 31, 79, 1, 6, P.WOOD[0])
	IA._rollup(wall, 24, 66, 16, 10, P.CLOTH_TEAL)
	B._stamp(im, wall)
	# concrete dock in front of the bay: lit top, shaded face, hazard edge, two black bumpers
	var dock := B._lay(im)
	Px.rect(dock, 21, 85, 22, 3, P.WOOL[2])
	Px.rect(dock, 21, 85, 22, 1, P.WOOL[3])
	Px.rect(dock, 21, 88, 22, 4, P.GRAVEL[2])
	IA._hazard(dock, 21, 88, 22, 1)
	Px.rect(dock, 25, 89, 2, 3, P.INK_SOFT)
	Px.rect(dock, 37, 89, 2, 3, P.INK_SOFT)
	B._stamp(im, dock)
	# gold claim standard on a pale steel pole planted on the roof
	var pole := B._lay(im)
	Px.rect(pole, 27, 6, 1, 30, P.METAL[4])
	Px.rect(pole, 28, 6, 1, 30, P.METAL[2])
	Px.rect(pole, 27, 4, 2, 2, P.METAL[4])
	B._stamp(im, pole)
	_standard(im, 30, 7, 9, 8)
	# tower jib crane: yellow lattice mast on a concrete footing, jib + counter-jib, cab, trolley, hook, crate
	var foot := B._lay(im)
	Px.rect(foot, 54, 87, 11, 6, P.WOOL[2])
	Px.rect(foot, 54, 87, 11, 1, P.WOOL[3])
	Px.rect(foot, 54, 91, 11, 2, P.GRAVEL[2])
	B._stamp(im, foot)
	var mast := B._lay(im)
	Px.rect(mast, 57, 17, 5, 71, P.BRASS[3])
	Px.rect(mast, 57, 17, 1, 71, P.WOOL[3])
	Px.rect(mast, 61, 17, 1, 71, P.BRASS[1])
	for my in range(19, 86, 5):
		Px.line(mast, 58, my, 60, my + 4, P.BRASS[1])
		Px.rect(mast, 58, my, 3, 1, P.BRASS[2])
	B._stamp(im, mast)
	var jib := B._lay(im)
	Px.rect(jib, 40, 13, 27, 4, P.BRASS[3])
	Px.rect(jib, 40, 13, 27, 1, P.WOOL[3])
	Px.rect(jib, 40, 16, 27, 1, P.BRASS[1])
	for jx in range(42, 66, 4):
		Px.line(jib, jx, 14, jx + 2, 15, P.BRASS[2])
	Px.rect(jib, 56, 9, 7, 4, P.BRASS[3])        # cab on the slewing ring
	Px.rect(jib, 56, 9, 7, 1, P.WOOL[3])
	Px.rect(jib, 60, 10, 2, 2, P.ICE[1])
	Px.put(jib, 60, 10, P.ICE[3])
	B._stamp(im, jib)
	var cw := B._lay(im)
	B._box(cw, 63, 17, 5, 6, P.WOOL[3], P.WOOL[2], P.GRAVEL[2])
	B._stamp(im, cw)
	var tr := B._lay(im)
	Px.rect(tr, 44, 17, 4, 2, P.METAL[1])
	Px.put(tr, 44, 17, P.METAL[3])
	B._stamp(im, tr)
	Px.rect(im, 45, 20, 1, 40, P.METAL[0])       # hoist cable (no outline: a thin line)
	var hook := B._lay(im)
	Px.rect(hook, 44, 60, 3, 2, P.METAL[2])
	Px.put(hook, 44, 60, P.METAL[3])
	B._stamp(im, hook)
	Px.line(im, 45, 62, 40, 66, P.METAL[0])     # slings
	Px.line(im, 45, 62, 50, 66, P.METAL[0])
	var crate := B._lay(im)
	IA._crate(crate, 39, 66, 13, 10)
	B._stamp(im, crate)
	# drums (front-left) and sacks on a pallet (front, by the crane)
	for i in 2:
		var d := B._lay(im)
		IA._cyl(d, 8 + i * 6, 82 + i * 3, 6, 10, P.CLOTH_TEAL)
		Px.rect(d, 8 + i * 6, 82 + i * 3, 6, 1, P.CLOTH_TEAL[3])
		Px.rect(d, 8 + i * 6, 86 + i * 3, 6, 1, P.CLOTH_TEAL[1])
		B._stamp(im, d)
	var pal := B._lay(im)
	Px.rect(pal, 44, 91, 11, 3, P.WOOD[2])
	Px.rect(pal, 44, 91, 11, 1, P.WOOD[3])
	B._stamp(im, pal)
	var sk := B._lay(im)
	B._sack(sk, 47.0, 91.0, 7.0, 7.0)
	B._sack(sk, 52.0, 91.0, 7.0, 7.0, 0)
	B._stamp(im, sk)
	# street lamp at the front (FIRE glass: glows at night)
	var lamp := B._lay(im)
	Px.rect(lamp, 20, 67, 2, 28, P.METAL[2])
	Px.rect(lamp, 20, 67, 1, 28, P.METAL[3])
	Px.rect(lamp, 19, 93, 4, 2, P.METAL[1])
	Px.rect(lamp, 20, 65, 6, 2, P.METAL[2])
	Px.rect(lamp, 23, 64, 4, 2, P.METAL[1])
	Px.rect(lamp, 23, 66, 4, 1, P.FIRE[3])
	Px.put(lamp, 24, 66, P.FIRE[4])
	B._stamp(im, lamp)
	return im
