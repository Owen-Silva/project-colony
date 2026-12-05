extends RefCounted
## Stage 3 industry buildings (lane s3view): research hut, mine, smelter, machine shop, coal generator,
## wind turbine, power pole, well. Same canvas / origin / outline conventions as buildings.gd (whose
## helpers this file reuses through B): canvas = W*32 + 2*M wide, `rise` px of headroom above the
## footprint, origin = bottom-centre of the footprint. Every building/<kind> also gets building/<kind>.shadow.
## Extra sprites (naming contract, the stage 3 view codes against these):
##   building/smelter.glow, building/coal_generator.glow: same canvas + origin as the building, ONLY the
##     emissive pixels (opaque; everything else transparent). The night pass draws them over the darkness.
##   fx/turbine_rotor: looping anim (8-blade wind wheel, 6 frames = 1/8 turn, 8 fps), origin = hub.
##     Draw it at building/wind_turbine's origin + TURBINE_HUB; the view scales its speed by the wind.
##   fx/ore_pile/iron, fx/ore_pile/coal: small heaps, origin = heap foot; at the mine origin + MINE_PILE.
## Consts: LIGHTS (night_overlay LIT format), POLE_TOP / POLE_TOPS, WIRE_ANCHOR, TURBINE_HUB, MINE_PILE.
## Look: the stage 2 house style (chunky parts, each outlined in INK, light from the top-left, 3-4 tones
## per material). Signatures: blue observatory dome + brass telescope (research hut), timbered adit in a
## rocky knoll + ore cart (mine), tapering stone furnace with a glowing mouth + bellows (smelter), brick
## shop under a sawtooth roof + brass cog sign (machine shop), riveted boiler drum + brick stack + gauge
## (coal generator), wooden lattice tower + tail vane (wind turbine).

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const B = preload("res://game/art/recipes/buildings.gd")

const R_TURB := 72      # wind turbine: canvas 40 x 105, footprint rows 72..103, origin (20, 103)
const R_POLE := 36      # power pole: canvas 40 x 69, footprint rows 36..67, origin (20, 67)
const R_WELL := 24      # well: canvas 40 x 57, footprint rows 24..55, origin (20, 55)

## fx/turbine_rotor origin relative to building/wind_turbine's origin (art px).
const TURBINE_HUB := Vector2i(-4, -87)
## Wire attach point on building/power_pole relative to its origin: top of the left insulator.
const POLE_TOP := Vector2i(-10, -56)
## Both insulator tops (left, right), for a view that hangs two wires.
const POLE_TOPS := [Vector2i(-10, -56), Vector2i(10, -56)]
## Where a wire meets each powered kind, relative to building/<kind>'s origin (an insulator drawn there).
const WIRE_ANCHOR := {
	"power_pole": Vector2i(-10, -56),
	"coal_generator": Vector2i(-25, -65),
	"wind_turbine": Vector2i(10, -60),
	"machine_shop": Vector2i(47, -53),
}
## fx/ore_pile/<res> foot relative to building/mine's origin. y = +1: the pile y-sorts in front of the mine;
## the mine keeps that corner clear.
const MINE_PILE := Vector2i(22, 1)
## Night lights, night_overlay LIT format: kind -> [radius tiles, strength, flicker, light point in tiles
## from the footprint's top-left].
const LIGHTS := {
	"smelter": [2.6, 0.75, 0.10, Vector2(1.0, 1.6)],
	"coal_generator": [1.8, 0.5, 0.06, Vector2(1.4, 1.8)],
}

static func build(s, seed: int) -> void:
	B._add(s, "building/research_hut", _research_hut(seed), 2, 2, B.R2, 32)
	B._add(s, "building/mine", _mine(seed), 2, 2, B.R2, 40)
	var sm := _smelter(seed)
	B._add(s, "building/smelter", sm[0], 2, 2, B.R2, 30)
	s.add("building/smelter.glow", _glow(sm[0], sm[1]), B._origin(2, 2, B.R2))
	B._add(s, "building/machine_shop", _machine_shop(seed), 3, 3, B.R3, 50)
	var gen := _coal_generator(seed)
	B._add(s, "building/coal_generator", gen[0], 2, 2, B.R2, 30)
	s.add("building/coal_generator.glow", _glow(gen[0], gen[1]), B._origin(2, 2, B.R2))
	B._add(s, "building/wind_turbine", _wind_turbine(seed), 1, 1, R_TURB, 10)
	B._add(s, "building/power_pole", _power_pole(seed), 1, 1, R_POLE, 6)
	B._add(s, "building/well", _well(seed), 1, 1, R_WELL, 14)
	s.add_anim("fx/turbine_rotor", _rotor_frames(), 8.0, true, Vector2i(16, 16))
	s.add("fx/ore_pile/iron", _ore_pile(_iron_ramp(), P.ROOF[3], seed + 1), Vector2i(11, 12))
	s.add("fx/ore_pile/coal", _ore_pile(_coal_ramp(), P.METAL[3], seed + 2, P.INK), Vector2i(11, 12))

# --- Shared bits ---------------------------------------------------------------------------------------

static func _iron_ramp() -> Array:
	return [P.LEATHER[0], P.LEATHER[1], P.LEATHER[2], P.LEATHER[3]]

static func _coal_ramp() -> Array:
	return [P.INK_SOFT, P.MOUNTAIN[0], P.MOUNTAIN[1], P.MOUNTAIN[2]]

## Stone ramp one step darker (the shaded side of a stone body, same brick layout via the same rng).
static func _stone_dark() -> Array:
	return [P.STONE[0], P.STONE[0], P.STONE[1], P.STONE[2], P.STONE[2]]

## Brick ramp one step darker.
static func _brick_dark() -> Array:
	return [P.ROOF[0], P.ROOF[0], P.ROOF[1], P.ROOF[2], P.ROOF[2]]

## Glow sprite: the building's final pixels where the emissive layer drew (and nothing covered it).
static func _glow(final: Image, em: Image) -> Image:
	var g := Px.img(final.get_width(), final.get_height())
	var u := em.get_used_rect()
	for y in range(u.position.y, u.end.y):
		for x in range(u.position.x, u.end.x):
			var c := em.get_pixel(x, y)
			if c.a > 0.5 and final.get_pixel(x, y).is_equal_approx(c):
				g.set_pixel(x, y, c)
	return g

## Heap of lumps (ore, coal): rows of small cel-shaded lumps, each ringed in INK_SOFT so the pile reads
## as separate stones; the heap is one outlined part. (cx, by) = foot centre, w x h = size.
static func _heap(im: Image, cx: float, by: float, w: float, h: float, ramp: Array, speck: Color, seed: int, ring: Color = P.INK_SOFT) -> void:
	var l := B._lay(im)
	Px.ellipse(l, cx, by - h * 0.32, w * 0.5, h * 0.36, ramp[1])
	var lr := clampf(w / 8.0, 2.0, 3.2)
	var rows := maxi(2, int(h / (lr * 1.5)))
	for row in rows:
		var t := float(row) / float(rows - 1)
		var y := by - h + lr + t * (h - 2.0 * lr) - 0.5
		var half := (w * 0.5 - lr - 0.5) * (0.35 + 0.65 * t)
		var n := maxi(1, roundi(half * 2.0 / (lr * 1.7)) + 1)
		for i in n:
			var x := cx if n == 1 else cx - half + 2.0 * half * i / (n - 1)
			x += float(Px.hash3(row, i, seed) % 3) - 1.0
			var yy := y + float(Px.hash3(i, row, seed + 7) % 2)
			Px.ellipse(l, x, yy, lr + 0.9, lr * 0.8 + 0.9, ring)
			Px.shaded_ellipse(l, x, yy, lr, lr * 0.8, ramp, 0, ramp.size() - 1)
	for k in int(w * h / 22.0):
		var sx := int(cx - w * 0.4) + Px.hash3(k, seed, 5) % maxi(int(w * 0.8), 1)
		var sy := int(by - h * 0.85) + Px.hash3(k, seed, 6) % maxi(int(h * 0.7), 1)
		if Px.get_a(l, sx, sy) > 0.5 and Px.get_a(l, sx, sy - 1) > 0.5:
			Px.put(l, sx, sy, speck)
	B._stamp(im, l)

static func _ore_pile(ramp: Array, speck: Color, seed: int, ring: Color = P.INK_SOFT) -> Image:
	var im := Px.img(22, 14)
	_heap(im, 11.0, 13.0, 18.0, 10.0, ramp, speck, seed, ring)
	return im

## Small white ceramic insulator (bell on a brass pin); (x, y) = top-left of the bell, 5 x 5.
static func _insulator(im: Image, x: int, y: int) -> void:
	var l := B._lay(im)
	Px.rect(l, x + 1, y, 3, 2, P.CANVAS[3])
	Px.rect(l, x, y + 2, 5, 2, P.CANVAS[2])
	Px.rect(l, x, y + 2, 2, 1, P.WHITE)
	Px.put(l, x + 1, y, P.WHITE)
	Px.rect(l, x + 3, y + 2, 2, 2, P.CANVAS[1])
	Px.rect(l, x + 2, y + 4, 1, 2, P.BRASS[2])
	B._stamp(im, l)

# --- Research hut (2x2) --------------------------------------------------------------------------------

## Research hut: honey clapboard hut under a blue observatory dome with an open slit, a brass telescope
## poking out to the sky, a chalkboard easel with a planet sketch and a stack of books + a scroll.
static func _research_hut(seed: int) -> Image:
	var r := Px.rng(seed, 130)
	var im := B._canvas(2, 2, B.R2)          # 72 x 98, footprint rows 33..96, origin (36, 96)
	var wall := B._lay(im)
	B._hboards(wall, 13, 60, 46, 30, P.PLANK, 2, 4, r)
	Px.rect(wall, 13, 60, 46, 3, P.PLANK[0])
	B._post(wall, 13, 60, 4, 30, P.WOOD)
	B._post(wall, 55, 60, 4, 30, P.WOOD)
	B._stone_course(wall, 12, 89, 48, 7, r)
	# door
	Px.rect(wall, 19, 69, 13, 21, P.WOOD[1])
	B._vboards(wall, 21, 71, 9, 19, P.WOOD, 2, 3, r)
	Px.rect(wall, 27, 80, 2, 2, P.BRASS[3])
	# round window, warm glow
	Px.ellipse(wall, 44.0, 75.0, 7.0, 7.0, P.WOOD[1])
	Px.ellipse(wall, 44.0, 75.0, 5.5, 5.5, P.FIRE[2])
	Px.ellipse(wall, 43.0, 74.0, 4.0, 4.0, P.FIRE[3])
	Px.rect(wall, 43, 69, 2, 12, P.WOOD[1])
	Px.rect(wall, 38, 74, 12, 2, P.WOOD[1])
	Px.put(wall, 40, 72, P.FIRE[4])
	Px.put(wall, 41, 71, P.FIRE[4])
	B._stamp(im, wall)
	# dome: painted wooden ribs (cel-shaded half sphere), open slit
	var dome := B._lay(im)
	Px.shaded_ellipse(dome, 36.0, 61.0, 24.0, 27.0, P.WATER, 1, 3)
	dome.fill_rect(Rect2i(0, 61, 72, 37), Color(0, 0, 0, 0))
	for y in range(34, 61):
		var dy := (y + 0.5 - 61.0) / 27.0
		var hw := 24.0 * sqrt(maxf(1.0 - dy * dy, 0.0))
		for k: float in [-0.74, -0.4, 0.4, 0.74]:
			Px.put(dome, roundi(36.0 + k * hw), y, P.WATER[0])
	for y in range(36, 56):
		Px.rect(dome, 33, y, 7, 1, P.INK_SOFT)
	Px.rect(dome, 33, 36, 1, 20, P.WATER[3])
	Px.rect(dome, 39, 36, 1, 20, P.WATER[0])
	Px.rect(dome, 10, 58, 52, 4, P.WOOD[2])
	Px.rect(dome, 10, 58, 52, 1, P.WOOD[3])
	Px.rect(dome, 10, 61, 52, 1, P.WOOD[1])
	B._stamp(im, dome)
	var fin := B._lay(im)
	Px.rect(fin, 35, 30, 2, 5, P.BRASS[1])
	Px.ellipse(fin, 36.0, 30.0, 2.0, 2.0, P.BRASS[3])
	B._stamp(im, fin)
	# telescope out of the slit, pointing to the upper right
	var tl := B._lay(im)
	var a := Vector2(37.0, 51.0)
	var e := Vector2(57.0, 31.0)
	var d := (e - a).normalized()
	var n := Vector2(-d.y, d.x)
	Px.poly(tl, PackedVector2Array([a + n * 2.5, e + n * 2.5, e - n * 2.5, a - n * 2.5]), P.BRASS[2])
	Px.poly(tl, PackedVector2Array([a - n * 2.5, e - n * 2.5, e - n * 1.2, a - n * 1.2]), P.BRASS[3])
	var h0 := a + d * 20.0
	Px.poly(tl, PackedVector2Array([h0 + n * 3.5, e + n * 3.5, e - n * 3.5, h0 - n * 3.5]), P.BRASS[1])
	Px.poly(tl, PackedVector2Array([h0 - n * 3.5, e - n * 3.5, e - n * 2.0, h0 - n * 2.0]), P.BRASS[2])
	var b0 := a + d * 9.0
	Px.line(tl, roundi(b0.x + n.x * 2.5), roundi(b0.y + n.y * 2.5), roundi(b0.x - n.x * 2.5), roundi(b0.y - n.y * 2.5), P.BRASS[0])
	B._stamp(im, tl)
	var lens := B._lay(im)
	Px.ellipse(lens, e.x + 0.5, e.y - 0.5, 3.0, 3.0, P.BRASS[3])
	Px.ellipse(lens, e.x + 0.5, e.y - 0.5, 1.8, 1.8, P.ICE[1])
	Px.put(lens, int(e.x), int(e.y) - 1, P.ICE[3])
	B._stamp(im, lens)
	# chalkboard easel (left front)
	var ea := B._lay(im)
	Px.line(ea, 4, 95, 8, 66, P.WOOD[2], 2)
	Px.line(ea, 17, 95, 13, 66, P.WOOD[2], 2)
	B._stamp(im, ea)
	var cb := B._lay(im)
	B._box(cb, 2, 69, 17, 14, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(cb, 4, 71, 13, 10, P.STONE[0])
	Px.ellipse(cb, 8.0, 76.0, 2.5, 2.5, P.CANVAS[3])
	Px.ellipse(cb, 8.0, 76.0, 1.4, 1.4, P.STONE[0])
	Px.line(cb, 4, 78, 12, 74, P.CANVAS[2])
	Px.rect(cb, 12, 72, 4, 1, P.CANVAS[3])
	Px.rect(cb, 12, 76, 3, 1, P.CANVAS[2])
	Px.rect(cb, 12, 79, 4, 1, P.CANVAS[2])
	Px.rect(cb, 2, 82, 17, 2, P.WOOD[2])
	B._stamp(im, cb)
	# books + scroll (right front)
	for bk in [[56, 91, 13, 4, P.CLOTH_RED], [57, 87, 11, 4, P.CLOTH_TEAL], [56, 84, 12, 3, P.LEATHER]]:
		var l := B._lay(im)
		var ramp: Array = bk[4]
		Px.rect(l, bk[0], bk[1], bk[2], bk[3], ramp[2])
		Px.rect(l, bk[0], bk[1], bk[2], 1, ramp[3])
		Px.rect(l, bk[0] + bk[2] - 3, bk[1] + 1, 3, bk[3] - 1, P.CANVAS[3])
		Px.rect(l, bk[0] + bk[2] - 3, bk[1] + bk[3] - 1, 3, 1, P.CANVAS[1])
		Px.rect(l, bk[0] + 2, bk[1] + 1, 1, bk[3] - 1, P.BRASS[3])
		B._stamp(im, l)
	var sc := B._lay(im)
	Px.rect(sc, 58, 80, 9, 3, P.CANVAS[2])
	Px.rect(sc, 58, 80, 9, 1, P.CANVAS[3])
	Px.ellipse(sc, 67.0, 81.5, 1.6, 1.6, P.CANVAS[1])
	Px.rect(sc, 61, 80, 1, 3, P.CLOTH_RED[2])
	B._stamp(im, sc)
	return im

# --- Mine (2x2) ----------------------------------------------------------------------------------------

## Rocky outcrop (mountain stone): body, lit top facet, shaded right facet, a highlight along the crest.
static func _rock(im: Image, body: Array, top: Array, side: Array) -> void:
	var l := B._lay(im)
	Px.poly(l, B._pv(body), P.MOUNTAIN[2])
	Px.poly(l, B._pv(top), P.MOUNTAIN[3])
	Px.poly(l, B._pv(side), P.MOUNTAIN[1])
	for i in range(0, top.size() - 6, 2):
		Px.line(l, top[i], top[i + 1], top[i + 2], top[i + 3], P.MOUNTAIN[4])
	B._stamp(im, l)

## Mine: a timbered adit cut into a grassy rocky knoll, rails running out of the dark tunnel, an ore cart,
## a hanging lantern and a pickaxe. The right front corner stays clear for fx/ore_pile (MINE_PILE).
static func _mine(seed: int) -> Image:
	var r := Px.rng(seed, 131)
	var im := B._canvas(2, 2, B.R2)
	# knoll: big back mound + two shoulder rocks
	_rock(im, [7, 86, 9, 58, 19, 42, 33, 33, 48, 33, 60, 42, 66, 58, 66, 86],
		[9, 58, 19, 42, 33, 33, 48, 33, 43, 41, 29, 45, 17, 56], [48, 33, 60, 42, 66, 58, 66, 86, 57, 86, 56, 56, 50, 42])
	var gr := B._lay(im)
	Px.poly(gr, B._pv([19, 43, 33, 32, 48, 32, 59, 42, 52, 44, 41, 40, 27, 44]), P.GRASS[2])
	Px.poly(gr, B._pv([22, 41, 33, 33, 46, 33, 41, 36, 30, 38]), P.GRASS[3])
	# grass blades poking up from the crown's edge (attached, so no floating tufts)
	for tx in [25, 30, 36, 43, 49, 54]:
		var ty := 30
		while ty < 50 and Px.get_a(gr, tx, ty) < 0.5:
			ty += 1
		Px.rect(gr, tx, ty - 2, 1, 2, P.GRASS[3])
		Px.put(gr, tx + 1, ty - 1, P.GRASS[2])
	B._stamp(im, gr)
	_rock(im, [2, 92, 3, 74, 9, 64, 18, 62, 23, 72, 23, 92], [3, 74, 9, 64, 18, 62, 15, 70, 6, 77],
		[18, 62, 23, 72, 23, 92, 18, 92, 18, 72])
	_rock(im, [49, 84, 51, 68, 58, 60, 67, 63, 70, 72, 70, 84], [51, 68, 58, 60, 67, 63, 62, 67, 54, 71],
		[67, 63, 70, 72, 70, 84, 64, 84, 63, 69])
	# dirt apron + rails out of the tunnel (left of the pile corner)
	var gnd := B._lay(im)
	B._dirt_pad(gnd, 22, 80, 30, 17, seed)
	im.blend_rect(gnd, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	var tun := B._lay(im)
	Px.rect(tun, 26, 50, 20, 34, P.INK)
	Px.rect(tun, 26, 50, 20, 3, P.INK_SOFT)
	# inner timber set (depth cue)
	Px.rect(tun, 29, 56, 2, 28, P.WOOD[0])
	Px.rect(tun, 41, 56, 2, 28, P.WOOD[0])
	Px.rect(tun, 29, 55, 14, 2, P.WOOD[1])
	B._stamp(im, tun)
	var rl := B._lay(im)
	for sy in [84, 88, 92]:
		var spread: int = (sy - 80) / 4
		Px.rect(rl, 30 - spread, sy, 13 + 2 * spread, 2, P.PLANK[1])
		Px.rect(rl, 30 - spread, sy, 13 + 2 * spread, 1, P.PLANK[2])
	Px.line(rl, 32, 82, 28, 96, P.METAL[3])
	Px.line(rl, 33, 82, 29, 96, P.METAL[1])
	Px.line(rl, 40, 82, 44, 96, P.METAL[3])
	Px.line(rl, 41, 82, 45, 96, P.METAL[1])
	B._stamp(im, rl)
	# timber frame: two posts + lintel, knee braces
	var fr := B._lay(im)
	B._post(fr, 22, 50, 5, 38, P.WOOD)
	B._post(fr, 45, 50, 5, 38, P.WOOD)
	B._box(fr, 19, 45, 34, 6, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	Px.rect(fr, 21, 47, 30, 1, P.WOOD[2])
	B._stamp(im, fr)
	var kb := B._lay(im)
	Px.line(kb, 27, 56, 31, 52, P.WOOD[2], 2)
	Px.line(kb, 44, 56, 40, 52, P.WOOD[2], 2)
	B._stamp(im, kb)
	# lantern on a hook under the lintel
	var ln := B._lay(im)
	Px.rect(ln, 51, 51, 1, 3, P.METAL[1])
	Px.rect(ln, 49, 54, 5, 2, P.METAL[1])
	Px.rect(ln, 49, 56, 5, 5, P.FIRE[3])
	Px.rect(ln, 51, 57, 2, 2, P.FIRE[4])
	Px.rect(ln, 52, 56, 1, 5, P.FIRE[2])
	Px.rect(ln, 49, 61, 5, 1, P.METAL[1])
	B._stamp(im, ln)
	# ore cart on the rails
	var ore := B._lay(im)
	for k in 6:
		var ox := 28.0 + (k % 3) * 6.0 + (k / 3) * 3.0
		var oy := 74.0 - (k / 3) * 3.0
		Px.ellipse(ore, ox, oy, 3.3, 2.9, P.INK_SOFT)
		Px.shaded_ellipse(ore, ox, oy, 2.6, 2.2, _iron_ramp() if k % 2 == 0 else [P.MOUNTAIN[1], P.MOUNTAIN[2], P.MOUNTAIN[3], P.MOUNTAIN[4]], 0, 3)
	B._stamp(im, ore)
	var ct := B._lay(im)
	Px.poly(ct, B._pv([24, 75, 48, 75, 46, 89, 26, 89]), P.METAL[2])
	Px.poly(ct, B._pv([24, 75, 27, 75, 28, 89, 26, 89]), P.METAL[3])
	Px.poly(ct, B._pv([45, 75, 48, 75, 46, 89, 43, 89]), P.METAL[1])
	Px.rect(ct, 24, 75, 24, 2, P.METAL[3])
	Px.rect(ct, 25, 81, 22, 2, P.METAL[1])
	for rx in [28, 34, 40]:
		Px.put(ct, rx, 77, P.METAL[4])
		Px.put(ct, rx, 86, P.METAL[1])
	B._stamp(im, ct)
	for wx in [30.0, 42.0]:
		var wl := B._lay(im)
		Px.ellipse(wl, wx, 90.0, 3.0, 3.0, P.METAL[0])
		Px.ellipse(wl, wx - 0.4, 89.6, 1.5, 1.5, P.METAL[2])
		B._stamp(im, wl)
	# pickaxe leaning on the left rock
	var pk := B._lay(im)
	Px.line(pk, 13, 95, 18, 74, P.WOOD[3], 2)
	Px.line(pk, 14, 95, 19, 75, P.WOOD[1], 1)
	Px.line(pk, 12, 77, 18, 73, P.METAL[2], 2)
	Px.line(pk, 18, 73, 24, 76, P.METAL[2], 2)
	Px.put(pk, 12, 77, P.METAL[4])
	Px.put(pk, 17, 72, P.METAL[4])
	B._stamp(im, pk)
	# a couple of loose stones by the rails
	for st in [[22.0, 94.0, 2.4, 1.8], [50.0, 93.5, 2.0, 1.5]]:
		var l := B._lay(im)
		Px.shaded_ellipse(l, st[0], st[1], st[2], st[3], P.MOUNTAIN, 1, 4)
		B._stamp(im, l)
	return im

# --- Smelter (2x2) -------------------------------------------------------------------------------------

## Smelter: squat tapering stone bloomery furnace hooped with iron, a brick stack on top, a big glowing
## arched mouth (lit by day too), a peephole, leather bellows on the left, coal + iron ore heaps on the
## right and fresh iron bars in front. Returns [image, emissive layer].
static func _smelter(seed: int) -> Array:
	var r := Px.rng(seed, 132)
	var im := B._canvas(2, 2, B.R2)
	var em := B._lay(im)
	# brick stack
	var ch := B._lay(im)
	B._masonry(ch, 29, 10, 14, 34, Px.rng(seed, 133), 4, P.ROOF)
	B._masonry(ch, 39, 10, 4, 34, Px.rng(seed, 133), 4, _brick_dark())
	Px.rect(ch, 29, 10, 1, 34, P.ROOF[3])
	Px.rect(ch, 30, 22, 13, 2, P.METAL[1])
	Px.rect(ch, 30, 22, 13, 1, P.METAL[2])
	B._stamp(im, ch)
	var cap := B._lay(im)
	B._box(cap, 27, 6, 18, 5, P.STONE[4], P.STONE[3], P.STONE[1])
	Px.rect(cap, 29, 6, 14, 1, P.INK_SOFT)
	B._stamp(im, cap)
	# furnace body: tapering stone, shaded right side
	var mask := B._lay(im)
	Px.poly(mask, B._pv([22, 38, 50, 38, 59, 93, 13, 93]), P.STONE[2])
	var side := B._lay(im)
	Px.poly(side, B._pv([42, 38, 50, 38, 59, 93, 48, 93]), P.STONE[2])
	var lit := B._lay(im)
	B._masonry(lit, 12, 38, 48, 56, Px.rng(seed, 134), 6)
	var drk := B._lay(im)
	B._masonry(drk, 12, 38, 48, 56, Px.rng(seed, 134), 6, _stone_dark())
	var fb := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	fb.blit_rect_mask(lit, mask, full, Vector2i.ZERO)
	fb.blit_rect_mask(drk, side, full, Vector2i.ZERO)
	# rim round the top + iron hoops following the taper
	Px.rect(fb, 21, 38, 30, 3, P.STONE[3])
	Px.rect(fb, 21, 38, 30, 1, P.STONE[4])
	for hy in [50, 64]:
		var xl := roundi(22.0 - 9.0 * (hy - 38) / 55.0)
		var xr := roundi(50.0 + 9.0 * (hy - 38) / 55.0)
		Px.rect(fb, xl, hy, xr - xl, 3, P.METAL[1])
		Px.rect(fb, xl, hy, xr - xl, 1, P.METAL[2])
		for rx in range(xl + 3, xr - 1, 6):
			Px.put(fb, rx, hy + 1, P.METAL[3])
	# mouth: dark arch, sooty rim, fire inside
	Px.ellipse(fb, 36.0, 79.0, 10.5, 9.0, P.STONE[1])
	Px.rect(fb, 25, 79, 22, 13, P.STONE[1])
	Px.ellipse(fb, 36.0, 79.0, 8.5, 7.5, P.INK)
	Px.rect(fb, 27, 79, 18, 13, P.INK)
	var fire := B._lay(im)
	Px.ellipse(fire, 36.0, 86.0, 7.5, 5.0, P.FIRE[1])
	Px.poly(fire, B._pv([29, 86, 32, 75, 35, 84, 37, 72, 40, 84, 42, 77, 44, 86]), P.FIRE[1])
	Px.ellipse(fire, 36.0, 87.0, 6.0, 3.5, P.FIRE[2])
	Px.poly(fire, B._pv([32, 86, 34, 80, 36, 85, 38, 78, 40, 86]), P.FIRE[2])
	Px.ellipse(fire, 36.0, 88.0, 4.0, 2.5, P.FIRE[3])
	Px.rect(fire, 34, 88, 4, 2, P.FIRE[4])
	Px.rect(fire, 27, 90, 18, 2, P.FIRE[2])
	# peephole up the front
	Px.ellipse(fire, 36.0, 57.5, 2.5, 2.5, P.FIRE[2])
	Px.rect(fire, 35, 57, 2, 2, P.FIRE[4])
	fb.blend_rect(fire, full, Vector2i.ZERO)
	em.blend_rect(fire, full, Vector2i.ZERO)
	Px.rect(fb, 33, 54, 6, 1, P.STONE[1])
	# sill
	Px.rect(fb, 24, 92, 24, 2, P.STONE[3])
	Px.rect(fb, 24, 92, 24, 1, P.FIRE[2])
	B._stamp(im, fb)
	# bellows (left) on a low stand: pleated leather body, paddle-shaped top board, iron nozzle, handle
	var st := B._lay(im)
	B._box(st, 2, 88, 19, 3, P.WOOD[3], P.WOOD[2], P.WOOD[1])
	Px.rect(st, 3, 91, 2, 5, P.WOOD[1])
	Px.rect(st, 18, 91, 2, 5, P.WOOD[1])
	B._stamp(im, st)
	var nz := B._lay(im)
	Px.poly(nz, B._pv([17, 79, 24, 81, 24, 83, 17, 85]), P.METAL[2])
	Px.line(nz, 17, 79, 24, 81, P.METAL[3])
	Px.line(nz, 17, 84, 24, 83, P.METAL[1])
	B._stamp(im, nz)
	var bw := B._lay(im)
	Px.poly(bw, B._pv([2, 78, 18, 80, 18, 85, 2, 86]), P.LEATHER[2])
	Px.line(bw, 3, 81, 17, 81, P.LEATHER[3])
	Px.line(bw, 3, 82, 17, 82, P.LEATHER[1])
	Px.line(bw, 3, 84, 17, 83, P.LEATHER[1])
	Px.line(bw, 2, 86, 18, 85, P.WOOD[1], 2)
	B._stamp(im, bw)
	var hd := B._lay(im)
	Px.line(hd, 3, 76, 1, 70, P.WOOD[2], 2)
	B._stamp(im, hd)
	var pd := B._lay(im)
	Px.ellipse(pd, 8.5, 77.0, 7.0, 3.5, P.WOOD[3])
	Px.poly(pd, B._pv([8, 73.5, 19, 77.5, 19, 80, 8, 80.5]), P.WOOD[3])
	Px.rect(pd, 4, 74, 9, 1, P.WOOD[4])
	Px.line(pd, 3, 80, 18, 79, P.WOOD[1])
	Px.rect(pd, 9, 76, 2, 2, P.BRASS[3])
	B._stamp(im, pd)
	# heaps: coal behind, iron ore in front; iron bars by the mouth
	_heap(im, 63.0, 88.0, 15.0, 10.0, _coal_ramp(), P.METAL[3], seed + 21, P.INK)
	_heap(im, 60.0, 96.0, 17.0, 10.0, _iron_ramp(), P.ROOF[3], seed + 22)
	for ib in [[42, 92, 8], [45, 90, 8]]:
		var l := B._lay(im)
		Px.poly(l, B._pv([ib[0] + 1, ib[1], ib[0] + ib[2] - 1, ib[1], ib[0] + ib[2], ib[1] + 3, ib[0], ib[1] + 3]), P.METAL[2])
		Px.rect(l, ib[0] + 1, ib[1], ib[2] - 2, 1, P.METAL[4])
		Px.rect(l, ib[0], ib[1] + 2, ib[2], 1, P.METAL[1])
		B._stamp(im, l)
	return [im, em]

# --- Machine shop (3x3) --------------------------------------------------------------------------------

## Machine shop: big brick workshop with a plank-clad sawtooth front (three corrugated-iron roof teeth with
## clerestory windows), wide strapped double doors, a brass cog sign, factory windows, a crate of gears
## and a stack of iron pipes. A wire insulator on the right wall top (WIRE_ANCHOR).
static func _machine_shop(seed: int) -> Image:
	var r := Px.rng(seed, 135)
	var im := B._canvas(3, 3, B.R3)          # 104 x 141, footprint rows 44..139, origin (52, 139)
	var ye := 94                              # eave line (top of the plain wall)
	var th := 20                              # tooth height at the front
	var dp := 38                              # roof depth on screen (front edge -> back edge)
	# roof teeth (right to left: each tooth's ridge overlaps the next one's valley); skylight in each slope
	for k in [2, 1, 0]:
		var xa: int = 4 + 32 * k
		var xb: int = xa + 32
		var rf := B._lay(im)
		Px.poly(rf, B._pv([xa, ye, xb, ye - th, xb, ye - th - dp, xa, ye - dp]), P.METAL[2])
		for j in range(0, dp, 4):
			Px.line(rf, xa, ye - j, xb, ye - th - j, P.METAL[1])
			if j % 8 == 4:
				Px.line(rf, xa, ye - j - 1, xb, ye - th - j - 1, P.METAL[3])
		Px.line(rf, xa, ye - dp, xb, ye - th - dp, P.METAL[4])
		Px.rect(rf, xb - 2, ye - th - dp, 2, dp, P.METAL[1])
		B._stamp(im, rf)
		# skylight: narrow glazed strip along the ridge, iron glazing bars across it
		var sl := B._lay(im)
		var q := PackedVector2Array()
		for uv: Vector2 in [Vector2(0.62, 0.1), Vector2(0.88, 0.1), Vector2(0.88, 0.9), Vector2(0.62, 0.9)]:
			q.append(Vector2(xa + 32.0 * uv.x, ye - th * uv.x - dp * uv.y))
		Px.poly(sl, q, P.ICE[1])
		Px.poly(sl, PackedVector2Array([q[0], q[0] + Vector2(3, -0.6), q[3] + Vector2(3, -0.6), q[3]]), P.ICE[2])
		for vb in [0.3, 0.5, 0.7]:
			var p0 := Vector2(xa + 32.0 * 0.62, ye - th * 0.62 - dp * vb)
			var p1 := Vector2(xa + 32.0 * 0.88, ye - th * 0.88 - dp * vb)
			Px.line(sl, roundi(p0.x), roundi(p0.y), roundi(p1.x), roundi(p1.y), P.METAL[1])
		Px.put(sl, roundi(q[3].x) + 1, roundi(q[3].y) - 3, P.ICE[3])
		B._stamp(im, sl)
	# front wall: plank gable teeth + band, brick below, stone footing
	var wall := B._lay(im)
	var face := B._lay(im)
	for k in 3:
		var xa: int = 4 + 32 * k
		Px.poly(face, B._pv([xa + 2, ye + 1, xa + 32, ye - th + 1, xa + 32, ye + 1]), P.WOOD[2])
	Px.rect(face, 6, ye, 92, 10, P.WOOD[2])
	var boards := B._lay(im)
	B._vboards(boards, 6, ye - th - 1, 92, th + 11, P.WOOD, 2, 5, r)
	wall.blit_rect_mask(boards, face, Rect2i(Vector2i.ZERO, im.get_size()), Vector2i.ZERO)
	Px.rect(wall, 6, ye + 8, 92, 2, P.WOOD[1])
	B._masonry(wall, 6, ye + 10, 92, 31, r, 4, P.ROOF)
	Px.rect(wall, 6, ye + 10, 92, 1, P.ROOF[3])
	B._post(wall, 6, ye, 4, 41, P.WOOD)
	B._post(wall, 94, ye, 4, 41, P.WOOD)
	B._stone_course(wall, 5, 133, 94, 7, r)
	# clerestory windows in the outer teeth
	for wx in [25, 89]:
		Px.rect(wall, wx - 1, 83, 8, 10, P.INK_SOFT)
		Px.rect(wall, wx, 84, 6, 8, P.ICE[1])
		Px.rect(wall, wx, 84, 3, 8, P.ICE[2])
		Px.put(wall, wx + 1, 85, P.ICE[3])
		Px.rect(wall, wx, 88, 6, 1, P.WOOD[1])
		Px.rect(wall, wx + 3, 84, 1, 8, P.WOOD[1])
	# factory windows: iron grid, warm panes
	for wx in [13, 73]:
		Px.rect(wall, wx - 1, 109, 20, 14, P.INK_SOFT)
		Px.rect(wall, wx, 110, 18, 12, P.FIRE[3])
		Px.rect(wall, wx + 9, 110, 9, 12, P.FIRE[2])
		Px.put(wall, wx + 1, 111, P.FIRE[4])
		Px.put(wall, wx + 2, 111, P.FIRE[4])
		for gx in range(wx + 4, wx + 18, 5):
			Px.rect(wall, gx, 110, 1, 12, P.METAL[1])
		Px.rect(wall, wx, 115, 18, 1, P.METAL[1])
		Px.rect(wall, wx - 2, 123, 22, 2, P.STONE[3])
		Px.rect(wall, wx - 2, 124, 22, 1, P.STONE[2])
	# double doors: plank leaves, iron straps, warm crack between them
	Px.rect(wall, 37, 104, 30, 30, P.WOOD[0])
	for lx in [39, 53]:
		B._vboards(wall, lx, 106, 12, 28, P.PLANK, 1, 4, r)
		Px.rect(wall, lx, 106, 12, 1, P.PLANK[2])
		for sy in [110, 127]:
			Px.rect(wall, lx, sy, 12, 2, P.METAL[1])
			Px.rect(wall, lx, sy, 12, 1, P.METAL[2])
			Px.put(wall, lx + 1, sy, P.METAL[4])
			Px.put(wall, lx + 10, sy, P.METAL[4])
		Px.line(wall, lx + 1, 126, lx + 10, 112, P.PLANK[0])
	Px.rect(wall, 51, 106, 2, 28, P.FIRE[2])
	Px.rect(wall, 51, 112, 1, 12, P.FIRE[3])
	Px.rect(wall, 48, 118, 2, 3, P.METAL[3])
	Px.rect(wall, 54, 118, 2, 3, P.METAL[3])
	B._stamp(im, wall)
	# brass cog sign on the middle tooth
	var cog := B._lay(im)
	var cc := Vector2(52.0, 87.0)
	for i in 8:
		var ang := TAU * i / 8.0 + 0.2
		var dv := Vector2(cos(ang), sin(ang))
		var nv := Vector2(-dv.y, dv.x)
		Px.poly(cog, PackedVector2Array([cc + dv * 5.0 - nv * 1.8, cc + dv * 9.0 - nv * 1.5, cc + dv * 9.0 + nv * 1.5, cc + dv * 5.0 + nv * 1.8]),
			P.BRASS[3] if dv.x + dv.y < 0.0 else P.BRASS[2])
	Px.shaded_ellipse(cog, cc.x, cc.y, 7.0, 7.0, P.BRASS, 1, 4)
	Px.ellipse(cog, cc.x, cc.y, 2.6, 2.6, P.BRASS[0])
	Px.ellipse(cog, cc.x - 0.4, cc.y - 0.4, 1.4, 1.4, P.WOOD[1])
	B._stamp(im, cog)
	# wire insulator on an iron bracket, right wall top
	var bk := B._lay(im)
	Px.rect(bk, 96, 92, 2, 8, P.METAL[1])
	Px.rect(bk, 96, 92, 6, 2, P.METAL[1])
	Px.rect(bk, 96, 92, 6, 1, P.METAL[2])
	B._stamp(im, bk)
	_insulator(im, 97, 86)
	# crate of gears (left front)
	var cr := B._lay(im)
	B._crate_box(cr, 1, 121, 16, 15, 5, r)
	B._stamp(im, cr)
	# one big iron gear standing on the lid (8 teeth; the ink pass fills the gaps between them)
	var gr := B._lay(im)
	var gc := Vector2(9.5, 114.5)
	for i in 8:
		var ang := TAU * i / 8.0
		var dv := Vector2(cos(ang), sin(ang))
		var nv := Vector2(-dv.y, dv.x)
		Px.poly(gr, PackedVector2Array([gc + dv * 4.0 - nv * 1.3, gc + dv * 7.0 - nv * 1.1, gc + dv * 7.0 + nv * 1.1, gc + dv * 4.0 + nv * 1.3]),
			P.METAL[3] if dv.x + dv.y < 0.0 else P.METAL[1])
	Px.shaded_ellipse(gr, gc.x, gc.y, 5.5, 5.5, P.METAL, 1, 3)
	Px.ellipse(gr, gc.x, gc.y, 2.6, 2.6, P.METAL[1])
	Px.ellipse(gr, gc.x, gc.y, 1.5, 1.5, P.INK_SOFT)
	B._stamp(im, gr)
	# iron pipes stacked end-on (right front): a 3-2-1 pyramid of rings
	var pi := B._lay(im)
	for pe in [[85.0, 134.5], [91.0, 134.5], [97.0, 134.5], [88.0, 129.5], [94.0, 129.5], [91.0, 124.5]]:
		Px.ellipse(pi, pe[0], pe[1], 3.2, 3.0, P.METAL[1])
		Px.ellipse(pi, pe[0] - 0.4, pe[1] - 0.4, 2.4, 2.2, P.METAL[3])
		Px.ellipse(pi, pe[0], pe[1], 1.2, 1.1, P.INK_SOFT)
	B._stamp(im, pi)
	return im

# --- Coal generator (2x2) ------------------------------------------------------------------------------

## Coal generator: small brick boiler house under corrugated iron (bolt sign over the door), a riveted
## boiler drum on a brick firebox (glowing slit), a pressure gauge on a pipe, a tall brick smokestack
## and a coal heap with a shovel. Wire insulator on the roof ridge. Returns [image, emissive layer].
static func _coal_generator(seed: int) -> Array:
	var r := Px.rng(seed, 136)
	var im := B._canvas(2, 2, B.R2)
	var em := B._lay(im)
	var full := Rect2i(Vector2i.ZERO, im.get_size())
	# smokestack (back right)
	var sk := B._lay(im)
	B._masonry(sk, 46, 8, 12, 60, Px.rng(seed, 137), 4, P.ROOF)
	B._masonry(sk, 55, 8, 3, 60, Px.rng(seed, 137), 4, _brick_dark())
	Px.rect(sk, 46, 8, 1, 60, P.ROOF[3])
	for by in [18, 40]:
		Px.rect(sk, 46, by, 12, 2, P.METAL[1])
		Px.rect(sk, 46, by, 12, 1, P.METAL[2])
	B._stamp(im, sk)
	var skc := B._lay(im)
	B._box(skc, 44, 4, 16, 5, P.ROOF[3], P.ROOF[2], P.ROOF[1])
	Px.rect(skc, 46, 4, 12, 1, P.INK_SOFT)
	B._stamp(im, skc)
	# boiler house: corrugated roof, brick walls
	var rf := B._lay(im)
	Px.poly(rf, B._pv([9, 42, 33, 42, 41, 62, 1, 62]), P.METAL[2])
	for x in range(2, 41, 3):
		Px.line(rf, 21 + (x - 21) * 3 / 5, 43, x, 61, P.METAL[3])
		Px.line(rf, 22 + (x - 21) * 3 / 5, 43, x + 1, 61, P.METAL[1])
	Px.rect(rf, 1, 60, 40, 2, P.METAL[1])
	Px.rect(rf, 9, 42, 24, 1, P.METAL[4])
	B._stamp(im, rf)
	var wall := B._lay(im)
	B._masonry(wall, 4, 62, 34, 31, r, 4, P.ROOF)
	Px.rect(wall, 4, 62, 34, 2, P.ROOF[0])
	B._stone_course(wall, 3, 90, 36, 6, r)
	Px.rect(wall, 20, 71, 13, 20, P.WOOD[0])
	B._vboards(wall, 21, 72, 11, 19, P.PLANK, 1, 4, r)
	for sy in [75, 85]:
		Px.rect(wall, 21, sy, 11, 2, P.METAL[1])
		Px.rect(wall, 21, sy, 11, 1, P.METAL[2])
	Px.rect(wall, 29, 80, 2, 2, P.BRASS[3])
	B._window(wall, 8, 70, 7, 6)
	B._stamp(im, wall)
	var sg := B._lay(im)
	B._box(sg, 21, 64, 11, 6, P.WOOD[1], P.INK_SOFT, P.WOOD[0])
	Px.line(sg, 27, 64, 24, 67, P.BRASS[3])
	Px.line(sg, 24, 67, 28, 67, P.BRASS[3])
	Px.line(sg, 28, 67, 25, 70, P.BRASS[3])
	B._stamp(im, sg)
	# firebox plinth (brick) with a glowing slit
	var fx := B._lay(im)
	B._masonry(fx, 32, 84, 36, 12, Px.rng(seed, 138), 4, P.ROOF)
	Px.rect(fx, 32, 84, 36, 1, P.ROOF[3])
	Px.rect(fx, 41, 86, 15, 9, P.METAL[1])
	Px.rect(fx, 41, 86, 15, 1, P.METAL[2])
	Px.rect(fx, 42, 88, 13, 3, P.INK)
	var glow := B._lay(im)
	Px.rect(glow, 43, 88, 11, 2, P.FIRE[2])
	Px.rect(glow, 45, 88, 7, 1, P.FIRE[3])
	Px.rect(glow, 47, 88, 3, 1, P.FIRE[4])
	for gx in range(43, 54, 3):
		Px.put(glow, gx, 90, P.FIRE[1])
	fx.blend_rect(glow, full, Vector2i.ZERO)
	em.blend_rect(glow, full, Vector2i.ZERO)
	Px.rect(fx, 42, 92, 13, 1, P.METAL[2])
	B._stamp(im, fx)
	# boiler drum: riveted cylinder, end cap on the right
	var dr := B._lay(im)
	Px.rect(dr, 30, 64, 34, 22, P.METAL[2])
	Px.rect(dr, 30, 64, 34, 4, P.METAL[3])
	Px.rect(dr, 30, 67, 30, 1, P.METAL[4])
	Px.rect(dr, 30, 78, 34, 5, P.METAL[1])
	Px.rect(dr, 30, 83, 34, 3, P.METAL[0])
	for sx in [38, 52]:
		Px.rect(dr, sx, 64, 2, 22, P.METAL[1])
		for ry in range(66, 84, 3):
			Px.put(dr, sx + 3, ry, P.METAL[4] if ry < 76 else P.METAL[3])
	Px.ellipse(dr, 64.0, 75.0, 4.5, 11.0, P.METAL[1])
	Px.ellipse(dr, 64.5, 75.0, 3.0, 9.0, P.METAL[2])
	Px.ellipse(dr, 64.0, 70.0, 1.5, 3.0, P.METAL[3])
	for ry in [67, 72, 78, 83]:
		Px.put(dr, 66, ry, P.METAL[0])
	B._stamp(im, dr)
	# steam dome + valve
	var sd := B._lay(im)
	Px.shaded_ellipse(sd, 49.0, 63.0, 5.0, 4.0, P.METAL, 1, 4)
	Px.rect(sd, 44, 63, 11, 2, P.METAL[2])
	Px.rect(sd, 48, 56, 2, 5, P.BRASS[2])
	Px.rect(sd, 47, 55, 4, 2, P.BRASS[3])
	B._stamp(im, sd)
	# pressure gauge on a pipe (face lit at night)
	var gp := B._lay(im)
	Px.rect(gp, 36, 56, 2, 9, P.BRASS[1])
	Px.rect(gp, 36, 56, 1, 9, P.BRASS[2])
	B._stamp(im, gp)
	var gg := B._lay(im)
	Px.ellipse(gg, 37.0, 52.0, 6.0, 6.0, P.BRASS[2])
	Px.ellipse(gg, 36.5, 51.5, 5.4, 5.4, P.BRASS[3])
	var face := B._lay(im)
	Px.ellipse(face, 37.0, 52.0, 4.2, 4.2, P.CANVAS[3])
	Px.rect(face, 36, 48, 2, 1, P.CANVAS[1])
	Px.rect(face, 33, 51, 1, 2, P.CANVAS[1])
	Px.rect(face, 40, 51, 1, 2, P.CANVAS[1])
	Px.line(face, 37, 52, 39, 49, P.CLOTH_RED[2])
	Px.put(face, 37, 52, P.INK_SOFT)
	gg.blend_rect(face, full, Vector2i.ZERO)
	em.blend_rect(face, full, Vector2i.ZERO)
	B._stamp(im, gg)
	# wire insulator on the roof ridge
	var ip := B._lay(im)
	Px.rect(ip, 10, 36, 2, 7, P.WOOD[1])
	B._stamp(im, ip)
	_insulator(im, 9, 31)
	# coal heap + shovel (left front)
	_heap(im, 11.0, 96.0, 19.0, 10.0, _coal_ramp(), P.METAL[3], seed + 31, P.INK)
	var sv := B._lay(im)
	Px.line(sv, 15, 89, 20, 76, P.WOOD[3], 2)
	Px.rect(sv, 18, 74, 4, 2, P.WOOD[2])
	B._stamp(im, sv)
	var bl := B._lay(im)
	Px.poly(bl, B._pv([12, 88, 17, 89, 16, 94, 11, 93]), P.METAL[2])
	Px.line(bl, 12, 88, 17, 89, P.METAL[4])
	B._stamp(im, bl)
	return [im, em]

# --- Wind turbine (1x1) --------------------------------------------------------------------------------

## Wind turbine: tapered wooden lattice tower on stone footings, a plank platform, a small housing and a
## painted tail vane on a boom (the wind wheel is fx/turbine_rotor, drawn on top at TURBINE_HUB).
## A wire insulator on a bracket at about power-pole height (WIRE_ANCHOR).
static func _wind_turbine(_seed: int) -> Image:
	var im := B._canvas(1, 1, R_TURB)        # 40 x 105, footprint rows 72..103, origin (20, 103)
	# back legs (darker, behind the front pair)
	var bk := B._lay(im)
	Px.line(bk, 11, 94, 17, 26, P.WOOD[1], 2)
	Px.line(bk, 29, 94, 23, 26, P.WOOD[1], 2)
	B._stamp(im, bk)
	# bracing between the front legs: girts + X braces
	var br := B._lay(im)
	var gy := [92, 74, 57, 41, 27]
	for i in gy.size():
		var y: int = gy[i]
		var xl := roundi(6.0 + 10.0 * (100 - y) / 76.0)
		var xr := roundi(34.0 - 10.0 * (100 - y) / 76.0)
		Px.rect(br, xl, y, xr - xl, 2, P.WOOD[2])
		Px.rect(br, xl, y, xr - xl, 1, P.WOOD[3])
		if i + 1 < gy.size() and i < 3:
			var y2: int = gy[i + 1]
			var xl2 := roundi(6.0 + 10.0 * (100 - y2) / 76.0)
			var xr2 := roundi(34.0 - 10.0 * (100 - y2) / 76.0)
			Px.line(br, xl + 1, y, xr2 - 2, y2 + 1, P.WOOD[2])
			Px.line(br, xr - 2, y, xl2 + 1, y2 + 1, P.WOOD[2])
	B._stamp(im, br)
	# front legs
	var lg := B._lay(im)
	B._beam(lg, 7, 100, 16, 24, P.WOOD)
	B._beam(lg, 33, 100, 24, 24, P.WOOD)
	B._stamp(im, lg)
	for fx in [3, 29]:
		var l := B._lay(im)
		B._box(l, fx, 98, 8, 4, P.STONE[4], P.STONE[3], P.STONE[1])
		B._stamp(im, l)
	# ladder rungs up the middle
	var ld := B._lay(im)
	Px.rect(ld, 18, 44, 1, 54, P.WOOD[1])
	Px.rect(ld, 22, 44, 1, 54, P.WOOD[1])
	for ry in range(47, 98, 5):
		Px.rect(ld, 18, ry, 5, 1, P.WOOD[3])
	B._stamp(im, ld)
	# platform, housing, tail boom + vane
	var pf := B._lay(im)
	B._box(pf, 10, 22, 20, 4, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	B._stamp(im, pf)
	var tb := B._lay(im)
	Px.line(tb, 22, 17, 33, 12, P.WOOD[2], 2)
	Px.line(tb, 22, 19, 33, 17, P.WOOD[1], 1)
	B._stamp(im, tb)
	var vn := B._lay(im)
	Px.poly(vn, B._pv([30, 4, 38, 2, 38, 22, 30, 19]), P.CANVAS[2])
	Px.poly(vn, B._pv([30, 4, 32, 3.5, 32, 19.5, 30, 19]), P.CANVAS[3])
	Px.poly(vn, B._pv([30, 9, 38, 8, 38, 14, 30, 14]), P.CLOTH_RED[2])
	Px.rect(vn, 30, 9, 2, 5, P.CLOTH_RED[3])
	Px.rect(vn, 37, 3, 1, 19, P.CANVAS[1])
	B._stamp(im, vn)
	var hs := B._lay(im)
	B._box(hs, 11, 12, 13, 10, P.PLANK[3], P.PLANK[2], P.PLANK[1])
	Px.rect(hs, 10, 10, 15, 3, P.METAL[2])
	Px.rect(hs, 10, 10, 15, 1, P.METAL[3])
	B._stamp(im, hs)
	# wire bracket + insulator on the right leg
	var wb := B._lay(im)
	Px.rect(wb, 26, 47, 6, 2, P.METAL[1])
	Px.rect(wb, 26, 47, 6, 1, P.METAL[2])
	B._stamp(im, wb)
	_insulator(im, 28, 43)
	return im

## Wind wheel: 8 sheet-iron blades between an inner and an outer ring. 6 frames = 1/8 turn (8-fold
## symmetry, seamless loop). Frame 32 x 32, origin = hub (16, 16).
static func _rotor_frames() -> Array:
	var frames: Array = []
	var c := Vector2(16.0, 16.0)
	for f in 6:
		var im := Px.img(32, 32)
		var a0 := (TAU / 8.0) * f / 6.0 + 0.15
		for i in 8:
			var a := a0 + i * TAU / 8.0
			var d := Vector2(cos(a), sin(a))
			var n := Vector2(-sin(a), cos(a))
			var q := PackedVector2Array([c + d * 4.5 - n * 1.0, c + d * 13.5 - n * 1.5, c + d * 13.5 + n * 3.5, c + d * 4.5 + n * 1.2])
			Px.poly(im, q, P.METAL[3] if sin(a + 0.8) < 0.0 else P.METAL[2])
			var e0 := c + d * 5.0 + n * 1.0
			var e1 := c + d * 13.0 + n * 3.0
			Px.line(im, roundi(e0.x), roundi(e0.y), roundi(e1.x), roundi(e1.y), P.METAL[1])
		for k in 56:
			var t0 := TAU * k / 56.0
			var t1 := TAU * (k + 1) / 56.0
			Px.line(im, roundi(c.x + cos(t0) * 13.5), roundi(c.y + sin(t0) * 13.5), roundi(c.x + cos(t1) * 13.5), roundi(c.y + sin(t1) * 13.5), P.METAL[1])
		Px.shaded_ellipse(im, c.x, c.y, 4.0, 4.0, P.METAL, 1, 4)
		Px.ellipse(im, c.x, c.y, 1.5, 1.5, P.METAL[0])
		B._outline(im, P.INK)
		frames.append(im)
	return frames

# --- Power pole (1x1) ----------------------------------------------------------------------------------

## Power pole: tall wooden pole with step pegs, a crossarm on iron braces and two white ceramic insulators
## (POLE_TOP = the left one's top), set in a ring of stones.
static func _power_pole(_seed: int) -> Image:
	var im := B._canvas(1, 1, R_POLE)        # 40 x 69, footprint rows 36..67, origin (20, 67)
	var pl := B._lay(im)
	B._post(pl, 18, 12, 4, 55, P.WOOD)
	Px.rect(pl, 18, 11, 4, 1, P.WOOD[3])
	for gy in [30, 44, 55]:
		Px.put(pl, 20, gy, P.WOOD[1])
		Px.put(pl, 20, gy + 1, P.WOOD[1])
	B._stamp(im, pl)
	for pg in [[22, 34], [16, 42], [22, 50]]:
		var l := B._lay(im)
		Px.rect(l, pg[0], pg[1], 2, 1, P.METAL[2])
		B._stamp(im, l)
	var arm := B._lay(im)
	B._box(arm, 6, 17, 28, 4, P.WOOD[4], P.WOOD[3], P.WOOD[1])
	B._stamp(im, arm)
	var bc := B._lay(im)
	Px.line(bc, 11, 21, 17, 27, P.METAL[1])
	Px.line(bc, 28, 21, 22, 27, P.METAL[1])
	B._stamp(im, bc)
	_insulator(im, 8, 11)
	_insulator(im, 28, 11)
	for st in [[15.0, 66.0, 3.0, 2.0], [25.5, 66.0, 2.6, 1.8], [20.0, 67.0, 2.4, 1.4]]:
		var l := B._lay(im)
		Px.shaded_ellipse(l, st[0], st[1], st[2], st[3], P.STONE, 1, 4)
		B._stamp(im, l)
	return im

# --- Well (1x1) ----------------------------------------------------------------------------------------

## Well: round stone well with dark water, two posts, a little shingle roof, a rope drum with an iron
## crank and a wooden bucket hanging over the water.
static func _well(seed: int) -> Image:
	var r := Px.rng(seed, 139)
	var im := B._canvas(1, 1, R_WELL)        # 40 x 57, footprint rows 24..55, origin (20, 55)
	var rg := B._lay(im)
	Px.ellipse(rg, 20.0, 49.5, 14.0, 4.5, P.STONE[1])
	B._masonry(rg, 6, 38, 28, 12, r, 4)
	Px.ellipse(rg, 20.0, 38.5, 14.0, 5.5, P.STONE[4])
	Px.ellipse(rg, 20.0, 38.5, 13.0, 4.5, P.STONE[3])
	Px.ellipse(rg, 20.0, 39.0, 10.0, 3.3, P.INK_SOFT)
	Px.ellipse(rg, 20.0, 39.5, 8.5, 2.4, P.WATER[1])
	Px.rect(rg, 15, 39, 4, 1, P.WATER[3])
	Px.rect(rg, 30, 41, 4, 8, P.STONE[1])
	B._stamp(im, rg)
	var ps := B._lay(im)
	B._post(ps, 6, 15, 3, 28, P.WOOD)
	B._post(ps, 31, 15, 3, 28, P.WOOD)
	B._stamp(im, ps)
	var dr := B._lay(im)
	Px.rect(dr, 9, 21, 22, 3, P.WOOD[2])
	Px.rect(dr, 9, 21, 22, 1, P.WOOD[3])
	Px.rect(dr, 15, 19, 10, 7, P.ROPE[1])
	for rx in range(15, 25, 2):
		Px.rect(dr, rx, 19, 1, 7, P.ROPE[0])
	Px.rect(dr, 15, 19, 10, 1, P.ROPE[2])
	B._stamp(im, dr)
	var ck := B._lay(im)
	Px.rect(ck, 34, 22, 3, 2, P.METAL[2])
	Px.rect(ck, 36, 22, 2, 7, P.METAL[2])
	Px.rect(ck, 36, 22, 1, 7, P.METAL[3])
	Px.rect(ck, 36, 28, 3, 2, P.WOOD[3])
	B._stamp(im, ck)
	Px.rect(im, 20, 26, 1, 4, P.ROPE[1])
	var bu := B._lay(im)
	Px.poly(bu, B._pv([16, 30, 25, 30, 24, 37, 17, 37]), P.WOOD[2])
	Px.rect(bu, 17, 31, 2, 6, P.WOOD[3])
	Px.rect(bu, 16, 30, 9, 1, P.WOOD[1])
	Px.rect(bu, 16, 32, 9, 1, P.METAL[1])
	Px.rect(bu, 17, 35, 7, 1, P.METAL[1])
	B._stamp(im, bu)
	var rf := B._lay(im)
	B._shingles(rf, B._pv([12, 5, 28, 5, 38, 18, 2, 18]), P.WOOD, 2, 4, 5, seed + 41)
	Px.rect(rf, 2, 17, 36, 2, P.WOOD[1])
	Px.rect(rf, 2, 17, 36, 1, P.WOOD[3])
	B._stamp(im, rf)
	var ri := B._lay(im)
	Px.rect(ri, 11, 3, 18, 3, P.WOOD[1])
	Px.rect(ri, 11, 3, 18, 1, P.WOOD[3])
	B._stamp(im, ri)
	return im
